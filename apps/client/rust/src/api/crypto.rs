// apps/client/rust/src/api/crypto.rs
//! FFI surface for hybrid post-quantum offline inbox E2E encryption.

use std::path::PathBuf;

use anyhow::Result;
use flutter_rust_bridge::frb;

use crate::core::{
    e2e_crypto::{
        decrypt_offline_payload as core_decrypt, encrypt_offline_payload as core_encrypt,
    },
    identity::{local_mlkem_decapsulation_key, local_x25519_secret},
};

/// Encrypt an offline payload. Pass the recipient's ML-KEM-768 public key
/// (base64) for hybrid v2; pass `None` for legacy classical v1.
#[frb]
pub fn encrypt_offline_payload(
    recipient_pub_b64: String,
    recipient_mlkem768_pub_b64: Option<String>,
    plaintext: String,
) -> Result<String> {
    core_encrypt(
        &recipient_pub_b64,
        recipient_mlkem768_pub_b64.as_deref(),
        &plaintext,
    )
}

/// Decrypt an offline envelope using the local X25519 + ML-KEM-768 keys.
#[frb]
pub fn decrypt_offline_payload(app_data_dir: String, envelope_b64: String) -> Result<String> {
    let dir = PathBuf::from(app_data_dir);
    let secret = local_x25519_secret(&dir)?;
    let dk = local_mlkem_decapsulation_key(&dir)?;
    core_decrypt(&secret, Some(&dk), &envelope_b64)
}
