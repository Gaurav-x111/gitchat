// apps/client/rust/tests/p2p_integration.rs
//! Two live iroh nodes, framed message/ACK exchange, iroh-blobs transfer,
//! offline E2E crypto and encrypted ZIP backup round-trips.

use anyhow::Result;
use base64::engine::general_purpose::STANDARD;
use base64::Engine as _;
use futures_lite::StreamExt;
use gitchat_rust_core::core::{
    e2e_crypto::{Envelope, decrypt_offline_payload, encrypt_offline_payload},
    protocol::{CHAT_ALPN, MessagePacket, read_frame, write_frame},
    zip_backup::{create_encrypted_backup, restore_encrypted_backup},
};
use iroh::{
    Endpoint,
    endpoint::{Connection, presets},
    protocol::{AcceptError, ProtocolHandler, Router},
};
use iroh_blobs::{BlobsProtocol, store::fs::FsStore, ticket::BlobTicket};
use ml_kem::{DecapsulationKey768, KeyExport, Seed};
use x25519_dalek::{PublicKey, StaticSecret};

fn pq_recipient(
    x_secret: &StaticSecret,
    seed: [u8; 64],
) -> (DecapsulationKey768, String, String) {
    let dk = DecapsulationKey768::from_seed(Seed::from(seed));
    let ek_b64 = STANDARD.encode(dk.encapsulation_key().to_bytes().as_slice());
    let x_b64 = STANDARD.encode(PublicKey::from(x_secret).as_bytes());
    (dk, x_b64, ek_b64)
}

async fn endpoint() -> Result<Endpoint> {
    Ok(Endpoint::bind(presets::Minimal).await?)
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

#[derive(Debug, Clone)]
struct AckProtocol;

impl ProtocolHandler for AckProtocol {
    async fn accept(&self, connection: Connection) -> std::result::Result<(), AcceptError> {
        let (mut send, mut recv) = connection.accept_bi().await?;
        while let Ok(packet) = read_frame(&mut recv).await {
            let ack = MessagePacket::DeliveryAck {
                message_id: packet_id(&packet),
            };
            if write_frame(&mut send, &ack).await.is_err() {
                break;
            }
        }
        let _ = send.finish();
        connection.closed().await;
        Ok(())
    }
}

#[tokio::test]
async fn two_iroh_endpoints_and_framed_ack() -> Result<()> {
    let alice = endpoint().await?;
    let bob = endpoint().await?;
    assert_ne!(alice.id(), bob.id(), "each node must have a unique EndpointId");

    let router = Router::builder(bob.clone())
        .accept(CHAT_ALPN, AckProtocol)
        .spawn();

    let connection = alice.connect(router.endpoint().addr(), CHAT_ALPN).await?;
    let (mut send, mut recv) = connection.open_bi().await?;
    let packet = MessagePacket::DirectMessage {
        id: "msg-1".into(),
        sender_username: "alice".into(),
        text: "hello from A".into(),
        code_lang: None,
        timestamp_ms: 1_000,
    };
    write_frame(&mut send, &packet).await?;
    let _ = send.finish();

    let ack = read_frame(&mut recv).await?;
    assert_eq!(
        ack,
        MessagePacket::DeliveryAck {
            message_id: "msg-1".into(),
        }
    );
    Ok(())
}

#[tokio::test]
async fn real_iroh_nodes_transfer_blobs() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let lookup = iroh::address_lookup::memory::MemoryLookup::new();
    let builder = || {
        iroh::Endpoint::builder(presets::Minimal)
            .relay_mode(iroh::RelayMode::Disabled)
            .address_lookup(lookup.clone())
            .bind_addr("127.0.0.1:0")
    };
    let alice = builder()?.bind().await?;
    let bob = builder()?.bind().await?;

    let alice_local = iroh::EndpointAddr::new(alice.id()).with_ip_addr(
        alice
            .bound_sockets()
            .iter()
            .find(|addr| addr.is_ipv4())
            .map(|addr| std::net::SocketAddr::from(([127, 0, 0, 1], addr.port())))
            .ok_or_else(|| anyhow::anyhow!("no IPv4 socket"))?,
    );
    lookup.add_endpoint_info(alice_local.clone());

    let alice_store = FsStore::load(&dir.path().join("alice-blobs")).await?;
    let bob_store = FsStore::load(&dir.path().join("bob-blobs")).await?;

    let alice_blobs = BlobsProtocol::new(&alice_store, None);
    let _alice_router = Router::builder(alice.clone())
        .accept(iroh_blobs::ALPN, alice_blobs)
        .spawn();

    let source = dir.path().join("photo.txt");
    std::fs::write(&source, b"blob payload")?;
    let tag = alice_store.blobs().add_path(&source).await?;
    let ticket = BlobTicket::new(alice_local, tag.hash, tag.format);

    let download = bob_store.downloader(&bob).download(tag.hash, vec![alice.id()]);
    tokio::time::timeout(std::time::Duration::from_secs(20), async {
        let mut progress = download.stream().await.map_err(|e| anyhow::anyhow!("{e}"))?;
        while let Some(event) = progress.next().await {
            if let iroh_blobs::api::downloader::DownloadProgressItem::Error(err) = event {
                return Err(anyhow::anyhow!("download failed: {err}"));
            }
        }
        Ok::<_, anyhow::Error>(())
    })
    .await
    .map_err(|_| anyhow::anyhow!("blob download timed out"))??;

    let target = dir.path().join("received.txt");
    let export = bob_store.blobs().export(tag.hash, &target);
    let mut export_progress = export.stream().await;
    while let Some(event) = export_progress.next().await {
        if let iroh_blobs::api::proto::ExportProgressItem::Error(err) = event {
            return Err(anyhow::anyhow!("export failed: {err}"));
        }
    }
    assert_eq!(std::fs::read(&target)?, b"blob payload");
    assert!(!ticket.to_string().is_empty());
    Ok(())
}

#[test]
fn test_hybrid_pq_offline_roundtrip() -> Result<()> {
    let recipient = StaticSecret::from([3u8; 32]);
    let (dk, x_b64, ek_b64) = pq_recipient(&recipient, [7u8; 64]);
    let envelope = encrypt_offline_payload(&x_b64, Some(&ek_b64), r#"{"text":"offline"}"#)?;
    let parsed: Envelope = serde_json::from_str(&envelope)?;
    assert_eq!(parsed.v, 2);
    assert_eq!(parsed.alg, "X25519-MLKEM768-ChaCha20-Poly1305");
    let plain = decrypt_offline_payload(&recipient, Some(&dk), &envelope)?;
    assert_eq!(plain, r#"{"text":"offline"}"#);
    Ok(())
}

#[test]
fn test_hybrid_pq_tampered_ciphertext_fails() -> Result<()> {
    let recipient = StaticSecret::from([4u8; 32]);
    let (dk, x_b64, ek_b64) = pq_recipient(&recipient, [8u8; 64]);
    let envelope = encrypt_offline_payload(&x_b64, Some(&ek_b64), "secret")?;
    let mut parsed: Envelope = serde_json::from_str(&envelope)?;
    let mut pq_ct = STANDARD.decode(parsed.pq_ct.as_deref().unwrap())?;
    pq_ct[0] ^= 1;
    parsed.pq_ct = Some(STANDARD.encode(pq_ct));
    let tampered = serde_json::to_string(&parsed)?;
    let result = decrypt_offline_payload(&recipient, Some(&dk), &tampered);
    assert!(result.is_err(), "tampered ML-KEM ciphertext must fail authentication");
    Ok(())
}

#[test]
fn test_legacy_v1_fallback() -> Result<()> {
    let recipient = StaticSecret::from([5u8; 32]);
    let (dk, x_b64, _) = pq_recipient(&recipient, [9u8; 64]);
    let envelope = encrypt_offline_payload(&x_b64, None, "legacy message")?;
    let parsed: Envelope = serde_json::from_str(&envelope)?;
    assert_eq!(parsed.v, 1);
    assert!(parsed.pq_ct.is_none());
    let plain = decrypt_offline_payload(&recipient, Some(&dk), &envelope)?;
    assert_eq!(plain, "legacy message");
    Ok(())
}

#[test]
fn encrypted_backup_roundtrip() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let source = dir.path().join("data");
    std::fs::create_dir_all(&source)?;
    std::fs::write(source.join("history.md"), "# history")?;

    let backup = dir.path().join("backup.enc");
    let target = dir.path().join("restored");
    let stats = create_encrypted_backup(&source, &backup, "passphrase")?;
    assert_eq!(stats.files, 1);
    let restored = restore_encrypted_backup(&backup, &target, "passphrase")?;
    assert_eq!(restored, 1);
    assert_eq!(std::fs::read_to_string(target.join("history.md"))?, "# history");
    Ok(())
}
