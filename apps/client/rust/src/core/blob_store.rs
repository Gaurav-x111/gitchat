// apps/client/rust/src/core/blob_store.rs
//! iroh-blobs file sharing and chunked downloads with progress callbacks.

use std::{path::PathBuf, str::FromStr};

use anyhow::{Context, Result};
use futures_lite::StreamExt;
use iroh_blobs::{
    api::downloader::DownloadProgressItem,
    api::proto::ExportProgressItem,
    store::fs::FsStore,
    ticket::BlobTicket,
};
use serde::Serialize;

use super::transport::runtime;
use crate::frb_generated::StreamSink;

#[derive(Clone, Debug, Serialize)]
pub struct BlobShareResult {
    pub ticket: String,
    pub size_bytes: u64,
    pub hash: String,
}

#[derive(Clone, Debug, Serialize)]
pub struct DownloadProgress {
    pub bytes_downloaded: u64,
    pub total_bytes: u64,
    pub is_complete: bool,
}

/// Import a file into the local blob store and return a shareable ticket.
pub async fn share_file_blob(file_path: String) -> Result<BlobShareResult> {
    let current = runtime()?;
    let path = PathBuf::from(&file_path);
    if !path.is_file() {
        anyhow::bail!("file does not exist: {file_path}");
    }
    let size_bytes = std::fs::metadata(&path)?.len();
    let local = FsStore::load(&current.blobs_dir).await?;
    let tag = local.blobs().add_path(&path).await.context("importing blob")?;

    let ticket = BlobTicket::new(current.endpoint.addr(), tag.hash, tag.format);
    Ok(BlobShareResult {
        ticket: ticket.to_string(),
        size_bytes,
        hash: tag.hash.to_string(),
    })
}

/// Download a blob ticket directly from the sender and write it to `output_path`.
pub async fn download_file_blob(
    ticket_string: String,
    output_path: String,
    sink: StreamSink<DownloadProgress>,
) -> Result<()> {
    let current = runtime()?;
    let ticket = BlobTicket::from_str(&ticket_string).context("invalid blob ticket")?;
    let local = FsStore::load(&current.blobs_dir).await?;

    let download = local
        .downloader(&current.endpoint)
        .download(ticket.hash(), vec![ticket.addr().id]);
    let mut stream = download.stream().await.map_err(|e| anyhow::anyhow!("{e}"))?;
    let mut downloaded = 0u64;
    while let Some(event) = stream.next().await {
        match event {
            DownloadProgressItem::Progress(delta) => {
                downloaded += delta;
                let _ = sink.add(DownloadProgress {
                    bytes_downloaded: downloaded,
                    total_bytes: 0,
                    is_complete: false,
                });
            }
            DownloadProgressItem::Error(e) => {
                return Err(anyhow::anyhow!("download failed: {e}"));
            }
            _ => {}
        }
    }

    let export = local.blobs().export(ticket.hash(), &output_path);
    let mut stream = export.stream().await;
    while let Some(event) = stream.next().await {
        if let ExportProgressItem::Error(e) = event {
            return Err(anyhow::anyhow!("export failed: {e}"));
        }
    }
    let _ = sink.add(DownloadProgress {
        bytes_downloaded: downloaded,
        total_bytes: downloaded,
        is_complete: true,
    });
    Ok(())
}
