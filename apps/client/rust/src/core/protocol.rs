// apps/client/rust/src/core/protocol.rs
//! Length-prefixed JSON wire protocol for GitChat P2P messages.

use anyhow::{bail, Result};
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

pub const CHAT_ALPN: &[u8] = b"/devchat/msg/1";
pub const MAX_FRAME_BYTES: usize = 4 * 1024 * 1024;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum MessagePacket {
    DirectMessage {
        id: String,
        sender_username: String,
        text: String,
        code_lang: Option<String>,
        timestamp_ms: i64,
    },
    GroupMessage {
        id: String,
        group_id: String,
        sender_username: String,
        text: String,
        code_lang: Option<String>,
        timestamp_ms: i64,
    },
    BlobOffer {
        id: String,
        sender_username: String,
        group_id: Option<String>,
        filename: String,
        mime_type: String,
        size_bytes: u64,
        blob_ticket: String,
        timestamp_ms: i64,
    },
    DeliveryAck {
        message_id: String,
    },
    TypingIndicator {
        sender_username: String,
        is_typing: bool,
    },
}

impl MessagePacket {
    pub fn to_bytes(&self) -> Result<Vec<u8>> {
        Ok(serde_json::to_vec(self)?)
    }
}

/// Write a single `u32` big-endian length header followed by JSON.
pub async fn write_frame<W: AsyncWrite + Unpin>(writer: &mut W, packet: &MessagePacket) -> Result<()> {
    let payload = packet.to_bytes()?;
    if payload.len() > MAX_FRAME_BYTES {
        bail!("frame too large: {} bytes", payload.len());
    }
    let len = payload.len() as u32;
    writer.write_all(&len.to_be_bytes()).await?;
    writer.write_all(&payload).await?;
    writer.flush().await?;
    Ok(())
}

/// Read a single framed packet, rejecting oversized frames before allocating.
pub async fn read_frame<R: AsyncRead + Unpin>(reader: &mut R) -> Result<MessagePacket> {
    let mut header = [0u8; 4];
    reader.read_exact(&mut header).await?;
    let len = u32::from_be_bytes(header) as usize;
    if len == 0 || len > MAX_FRAME_BYTES {
        bail!("invalid frame length: {len}");
    }
    let mut payload = vec![0u8; len];
    reader.read_exact(&mut payload).await?;
    Ok(serde_json::from_slice(&payload)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn packet_roundtrip() {
        let packet = MessagePacket::DirectMessage {
            id: "m1".into(),
            sender_username: "alice".into(),
            text: "hello".into(),
            code_lang: Some("dart".into()),
            timestamp_ms: 1234,
        };
        let bytes = packet.to_bytes().unwrap();
        let decoded: MessagePacket = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(decoded, packet);
    }

    #[tokio::test]
    async fn framed_roundtrip() {
        let packet = MessagePacket::DeliveryAck {
            message_id: "m1".into(),
        };
        let mut buffer = Vec::new();
        write_frame(&mut buffer, &packet).await.unwrap();
        assert_eq!(buffer.len(), 4 + serde_json::to_vec(&packet).unwrap().len());
        let decoded = read_frame(&mut buffer.as_slice()).await.unwrap();
        assert_eq!(decoded, packet);
    }

    #[tokio::test]
    async fn oversized_frame_is_rejected() {
        let buffer = (MAX_FRAME_BYTES as u32 + 1).to_be_bytes().to_vec();
        assert!(read_frame(&mut buffer.as_slice()).await.is_err());
    }
}
