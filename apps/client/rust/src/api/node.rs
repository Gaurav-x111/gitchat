// apps/client/rust/src/api/node.rs
//! FFI surface for node lifecycle and identity.

use anyhow::Result;
use flutter_rust_bridge::frb;

use crate::core::{identity::IdentityInfo, transport};

/// Initialize the local iroh node and return identity info for D1 registration.
#[frb]
pub async fn init_node(app_data_dir: String) -> Result<IdentityInfo> {
    transport::init_node(app_data_dir).await
}

/// Shut down the router and endpoint gracefully.
#[frb]
pub async fn shutdown_node() -> Result<()> {
    transport::shutdown_node().await
}
