// apps/client/rust/src/core/transport.rs
//! iroh endpoint, chat ALPN accept loop, online checks and peer messaging.

use std::{path::PathBuf, str::FromStr, sync::OnceLock, time::Duration};

use anyhow::{Context, Result};
use iroh::{
    Endpoint, EndpointAddr, EndpointId, RelayMode,
    endpoint::{Connection, presets},
    protocol::{AcceptError, ProtocolHandler, Router},
};
use iroh_blobs::{BlobsProtocol, store::fs::FsStore};
use ml_kem::Seed;
use serde::Serialize;
use tokio::sync::broadcast;
use x25519_dalek::StaticSecret;

use super::identity::{IdentityInfo, identity_info, load_or_create_identity};
use super::protocol::{CHAT_ALPN, MessagePacket, read_frame, write_frame};
use crate::frb_generated::StreamSink;

const SEND_TIMEOUT: Duration = Duration::from_secs(4);
const PING_TIMEOUT: Duration = Duration::from_secs(2);

/// Event pushed to Flutter when a peer sends us a packet.
#[derive(Clone, Debug, Serialize)]
pub struct IncomingP2PEvent {
    pub from_node_id: String,
    pub packet: MessagePacket,
}

/// Result of an outbound send attempt.
#[derive(Clone, Debug, Serialize, PartialEq, Eq)]
pub enum SendOutcome {
    DeliveredP2P,
    PeerOffline,
}

#[derive(Clone, Debug)]
struct ChatProtocol {
    events: broadcast::Sender<IncomingP2PEvent>,
}

impl ProtocolHandler for ChatProtocol {
    async fn accept(&self, connection: Connection) -> std::result::Result<(), AcceptError> {
        let from = connection.remote_id().to_string();
        let (mut send, mut recv) = connection.accept_bi().await?;
        while let Ok(packet) = read_frame(&mut recv).await {
            let _ = self.events.send(IncomingP2PEvent {
                from_node_id: from.clone(),
                packet: packet.clone(),
            });
            if let MessagePacket::DeliveryAck { .. } = packet {
                continue;
            }
            let ack = MessagePacket::DeliveryAck {
                message_id: packet_id(&packet),
            };
            if write_frame(&mut send, &ack).await.is_err() {
                break;
            }
        }
        let _ = send.finish();
        Ok(())
    }
}

fn packet_id(packet: &MessagePacket) -> String {
    match packet {
        MessagePacket::DirectMessage { id, .. }
        | MessagePacket::GroupMessage { id, .. }
        | MessagePacket::BlobOffer { id, .. } => id.clone(),
        MessagePacket::DeliveryAck { message_id } => message_id.clone(),
        MessagePacket::TypingIndicator { sender_username, .. } => sender_username.clone(),
    }
}

/// Long-lived runtime guarded by a global singleton.
pub struct NodeRuntime {
    pub endpoint: Endpoint,
    pub router: Router,
    pub events: broadcast::Sender<IncomingP2PEvent>,
    pub app_data_dir: PathBuf,
    pub secret: StaticSecret,
    pub mlkem_seed: Seed,
    pub blobs_dir: PathBuf,
}

static RUNTIME: OnceLock<std::sync::Arc<NodeRuntime>> = OnceLock::new();

pub fn runtime() -> Result<std::sync::Arc<NodeRuntime>> {
    RUNTIME
        .get()
        .cloned()
        .context("iroh node is not initialized; call init_node first")
}

pub async fn init_node(app_data_dir: String) -> Result<IdentityInfo> {
    if RUNTIME.get().is_some() {
        let current = runtime()?;
        return Ok(identity_info(
            current.endpoint.id().to_string(),
            &current.secret,
            &current.mlkem_seed,
        ));
    }

    let dir = PathBuf::from(&app_data_dir);
    let identity = load_or_create_identity(&dir)?;
    let endpoint = Endpoint::builder(presets::N0)
        .secret_key(identity.secret_key)
        .relay_mode(RelayMode::Default)
        .bind()
        .await?;

    let (events, _) = broadcast::channel(256);
    let chat = ChatProtocol {
        events: events.clone(),
    };

    let blobs_dir = dir.join("blobs");
    std::fs::create_dir_all(&blobs_dir)?;
    let store = FsStore::load(&blobs_dir).await?;
    let blobs = BlobsProtocol::new(&store, None);

    let router = Router::builder(endpoint.clone())
        .accept(CHAT_ALPN, chat)
        .accept(iroh_blobs::ALPN, blobs)
        .spawn();

    let info = identity_info(endpoint.id().to_string(), &identity.x_secret, &identity.mlkem_seed);
    RUNTIME
        .set(std::sync::Arc::new(NodeRuntime {
            endpoint,
            router,
            events,
            app_data_dir: dir,
            secret: identity.x_secret,
            mlkem_seed: identity.mlkem_seed,
            blobs_dir,
        }))
        .map_err(|_| anyhow::anyhow!("node already initializing"))?;
    Ok(info)
}

/// Shut the router and endpoint down. The singleton remains set; re-init is a
/// no-op by design because a process only needs one node.
pub async fn shutdown_node() -> Result<()> {
    if let Some(current) = RUNTIME.get() {
        let _ = current.router.shutdown().await;
        let _ = current.endpoint.close().await;
    }
    Ok(())
}

/// Subscribe to incoming packets. Multiple sinks are supported.
pub fn subscribe_events(sink: StreamSink<IncomingP2PEvent>) -> Result<()> {
    let current = runtime()?;
    let mut receiver = current.events.subscribe();
    tokio::spawn(async move {
        while let Ok(event) = receiver.recv().await {
            if sink.add(event).is_err() {
                break;
            }
        }
    });
    Ok(())
}

/// Send a packet directly to a peer. Returns `PeerOffline` on timeout/failure.
pub async fn send_p2p_message(
    target_node_id: String,
    packet: MessagePacket,
) -> Result<SendOutcome> {
    let current = runtime()?;
    let id = match EndpointId::from_str(&target_node_id) {
        Ok(id) => id,
        Err(_) => return Ok(SendOutcome::PeerOffline),
    };

    let connect = tokio::time::timeout(
        SEND_TIMEOUT,
        current.endpoint.connect(EndpointAddr::from(id), CHAT_ALPN),
    )
    .await;

    let Ok(Ok(connection)) = connect else {
        return Ok(SendOutcome::PeerOffline);
    };

    let (mut send, mut recv) = match connection.open_bi().await {
        Ok(streams) => streams,
        Err(_) => return Ok(SendOutcome::PeerOffline),
    };
    if write_frame(&mut send, &packet).await.is_err() {
        return Ok(SendOutcome::PeerOffline);
    }
    let _ = send.finish();

    match tokio::time::timeout(SEND_TIMEOUT, read_frame(&mut recv)).await {
        Ok(Ok(MessagePacket::DeliveryAck { message_id })) if message_id == packet_id(&packet) =>
            Ok(SendOutcome::DeliveredP2P),
        _ => Ok(SendOutcome::PeerOffline),
    }
}

/// Lightweight connectivity probe used by the green P2P status dot.
pub async fn ping_peer(target_node_id: String) -> Result<bool> {
    let current = runtime()?;
    let id = match EndpointId::from_str(&target_node_id) {
        Ok(id) => id,
        Err(_) => return Ok(false),
    };
    let result = tokio::time::timeout(
        PING_TIMEOUT,
        current.endpoint.connect(EndpointAddr::from(id), CHAT_ALPN),
    )
    .await;
    Ok(matches!(result, Ok(Ok(_))))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn packet_id_covers_all_variants() {
        let ack = MessagePacket::DeliveryAck {
            message_id: "m".into(),
        };
        assert_eq!(packet_id(&ack), "m");
        let typing = MessagePacket::TypingIndicator {
            sender_username: "bob".into(),
            is_typing: true,
        };
        assert_eq!(packet_id(&typing), "bob");
    }
}