// apps/client/rust/src/api/blobs.rs
//! FFI surface for P2P file transfers.

use anyhow::Result;
use flutter_rust_bridge::frb;

use crate::{
    core::blob_store::{
        BlobShareResult, DownloadProgress, download_file_blob as core_download,
        share_file_blob as core_share,
    },
    frb_generated::StreamSink,
};

#[frb]
pub async fn share_file_blob(file_path: String) -> Result<BlobShareResult> {
    core_share(file_path).await
}

#[frb]
pub async fn download_file_blob(
    ticket: String,
    output_path: String,
    sink: StreamSink<DownloadProgress>,
) -> Result<()> {
    core_download(ticket, output_path, sink).await
}
