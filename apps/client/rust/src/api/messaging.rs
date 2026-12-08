// apps/client/rust/src/api/messaging.rs
//! FFI surface for direct/group messaging and peer status.

use anyhow::Result;
use flutter_rust_bridge::frb;

use crate::{
    core::{
        protocol::MessagePacket,
        transport::{
            IncomingP2PEvent, SendOutcome, ping_peer as core_ping_peer,
            send_p2p_message, subscribe_events,
        },
    },
    frb_generated::StreamSink,
};

#[frb]
pub fn subscribe_message_events(sink: StreamSink<IncomingP2PEvent>) -> Result<()> {
    subscribe_events(sink)
}

#[frb]
pub async fn send_direct_message(
    target_node_id: String,
    packet: MessagePacket,
) -> Result<SendOutcome> {
    send_p2p_message(target_node_id, packet).await
}

#[frb]
pub async fn ping_peer(target_node_id: String) -> Result<bool> {
    core_ping_peer(target_node_id).await
}
