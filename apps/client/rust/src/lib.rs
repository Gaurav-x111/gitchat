// apps/client/rust/src/lib.rs
//! GitChat Rust Core: iroh P2P transport, E2E crypto, blobs and backups.
//!
//! All FFI functions return `anyhow::Result<T>`; no panics cross the boundary.

#![allow(unexpected_cfgs)]

pub mod api;
pub mod core;
mod frb_generated;

pub use core::identity::IdentityInfo;
