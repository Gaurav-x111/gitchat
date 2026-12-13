// apps/client/rust/src/core/e2e_crypto.rs
//! X25519 + ML-KEM-768 + HKDF-SHA256 + ChaCha20-Poly1305 envelope encryption
//! for offline D1 inbox payloads with backward-compatible versioning.

use anyhow::{Context, Result};
use base64::engine::general_purpose::STANDARD;
use base64::Engine as _;
use chacha20poly1305::{ChaCha20Poly1305, Key, KeyInit, Nonce, aead::Aead};
use getrandom::getrandom;
use hkdf::Hkdf;
use ml_kem::{
    Decapsulate, DecapsulationKey768, Encapsulate, EncapsulationKey768, TryKeyInit,
    ml_kem_768::Ciphertext,
};
use serde::{Deserialize, Serialize};
use sha2::Sha256;
use x25519_dalek::{EphemeralSecret, PublicKey, StaticSecret};

pub const HYBRID_ALG: &str = "X25519-MLKEM768-ChaCha20-Poly1305";
pub const CLASSICAL_ALG: &str = "X25519-ChaCha20-Poly1305";

/// JSON envelope stored in `offline_inbox.encrypted_payload`.
/// `v` defaults to 1 so pre-PQ messages without the field still decrypt.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct Envelope {
    #[serde(default = "classical_version")]
    pub v: u8,
    #[serde(default)]
    pub alg: String,
    pub epk: String,
    #[serde(default)]
    pub pq_ct: Option<String>,
    pub nonce: String,
    pub ct: String,
}

fn classical_version() -> u8 {
    1
}

/// Best-effort zeroization of a mutable byte buffer (secret material).
fn wipe(buf: &mut [u8]) {
    buf.fill(0);
}

/// Combine the classical and post-quantum shared secrets with HKDF-SHA256.
fn derive_aead_key(
    ss_classical: &[u8],
    ss_pq: &[u8],
    ephemeral_x25519_pk: &[u8],
    recipient_x25519_pk: &[u8],
) -> Result<[u8; 32]> {
    let mut ikm = Vec::with_capacity(ss_classical.len() + ss_pq.len());
    ikm.extend_from_slice(ss_classical);
    ikm.extend_from_slice(ss_pq);

    let mut info = Vec::with_capacity(20 + ephemeral_x25519_pk.len() + recipient_x25519_pk.len());
    info.extend_from_slice(b"devchat-pq-hybrid-v2");
    info.extend_from_slice(ephemeral_x25519_pk);
    info.extend_from_slice(recipient_x25519_pk);

    let hkdf = Hkdf::<Sha256>::new(None, &ikm);
    let mut key = [0u8; 32];
    let expanded = hkdf.expand(&info, &mut key);
    // Shared secrets must not linger on the heap after key derivation.
    let mut ikm = ikm;
    wipe(&mut ikm);
    expanded.map_err(|_| anyhow::anyhow!("HKDF-SHA256 expand failed"))?;
    Ok(key)
}

/// Encrypt a plaintext for a recipient. A non-empty ML-KEM-768 encapsulation
/// key selects the hybrid v2 envelope; otherwise the legacy v1 path is used.
pub fn encrypt_offline_payload(
    recipient_x25519_pub_b64: &str,
    recipient_mlkem768_pub_b64: Option<&str>,
    plaintext: &str,
) -> Result<String> {
    let raw = STANDARD
        .decode(recipient_x25519_pub_b64)
        .context("invalid recipient X25519 public key")?;
    let recipient_pk: [u8; 32] = raw
        .try_into()
        .map_err(|_| anyhow::anyhow!("recipient X25519 public key must be 32 bytes"))?;

    let ephemeral = EphemeralSecret::random();
    let ephemeral_public = PublicKey::from(&ephemeral);
    let ephemeral_pk = *ephemeral_public.as_bytes();
    let mut ss_classical = *ephemeral
        .diffie_hellman(&PublicKey::from(recipient_pk))
        .as_bytes();

    let mut nonce_bytes = [0u8; 12];
    getrandom(&mut nonce_bytes).map_err(|e| anyhow::anyhow!("nonce generation failed: {e}"))?;

    let (v, alg, pq_ct, mut aead_key) = match recipient_mlkem768_pub_b64.filter(|s| !s.is_empty()) {
        Some(pq_pub) => {
            let ek_bytes = STANDARD
                .decode(pq_pub)
                .context("invalid recipient ML-KEM-768 public key")?;
            let ek = EncapsulationKey768::new_from_slice(&ek_bytes)
                .map_err(|_| anyhow::anyhow!("invalid ML-KEM-768 encapsulation key"))?;
            let mut ek_bytes = ek_bytes;
            wipe(&mut ek_bytes);
            let (ct, ss_pq) = ek.encapsulate();
            let mut ss_pq_copy = [0u8; 32];
            ss_pq_copy.copy_from_slice(ss_pq.as_slice());
            let key = derive_aead_key(&ss_classical, &ss_pq_copy, &ephemeral_pk, &recipient_pk)?;
            wipe(&mut ss_pq_copy);
            (
                2,
                HYBRID_ALG.to_string(),
                Some(STANDARD.encode(ct.as_slice())),
                key,
            )
        }
        None => (1, CLASSICAL_ALG.to_string(), None, ss_classical),
    };

    let cipher = ChaCha20Poly1305::new(Key::from_slice(&aead_key));
    let ciphertext = cipher
        .encrypt(Nonce::from_slice(&nonce_bytes), plaintext.as_bytes())
        .map_err(|_| anyhow::anyhow!("encryption failed"))?;
    wipe(&mut aead_key);
    wipe(&mut ss_classical);

    Ok(serde_json::to_string(&Envelope {
        v,
        alg,
        epk: STANDARD.encode(ephemeral_pk),
        pq_ct,
        nonce: STANDARD.encode(nonce_bytes),
        ct: STANDARD.encode(ciphertext),
    })?)
}

/// Decrypt an envelope using our local static X25519 secret and, for v2,
/// ML-KEM-768 decapsulation key.
pub fn decrypt_offline_payload(
    secret: &StaticSecret,
    mlkem_dk: Option<&DecapsulationKey768>,
    envelope_json: &str,
) -> Result<String> {
    let envelope: Envelope = serde_json::from_str(envelope_json).context("invalid envelope")?;

    let mut epk_bytes = STANDARD.decode(&envelope.epk).context("invalid envelope epk")?;
    let epk: [u8; 32] = epk_bytes.as_slice()
        .try_into()
        .map_err(|_| anyhow::anyhow!("envelope epk must be 32 bytes"))?;
    let shared = secret.diffie_hellman(&PublicKey::from(epk));

    let mut nonce = STANDARD.decode(&envelope.nonce).context("invalid envelope nonce")?;
    if nonce.len() != 12 {
        anyhow::bail!("envelope nonce must be 12 bytes");
    }
    let mut ciphertext = STANDARD
        .decode(&envelope.ct)
        .context("invalid envelope ciphertext")?;

    let mut aead_key = if envelope.v >= 2 {
        let pq_ct = envelope
            .pq_ct
            .as_deref()
            .filter(|s| !s.is_empty())
            .context("v2 envelope is missing pq_ct")?;
        let dk = mlkem_dk.context("ML-KEM-768 decapsulation key is unavailable")?;
        let mut pq_bytes = STANDARD.decode(pq_ct).context("invalid envelope pq_ct")?;
        let ct = Ciphertext::try_from(pq_bytes.as_slice())
            .map_err(|_| anyhow::anyhow!("envelope pq_ct must be 1088 bytes"))?;
        wipe(&mut pq_bytes);
        let ss_pq = dk.decapsulate(&ct);
        let our_pk = *PublicKey::from(secret).as_bytes();
        derive_aead_key(shared.as_bytes(), ss_pq.as_slice(), &epk, &our_pk)?
    } else {
        *shared.as_bytes()
    };

    let cipher = ChaCha20Poly1305::new(Key::from_slice(&aead_key));
    let plaintext = cipher
        .decrypt(Nonce::from_slice(&nonce), ciphertext.as_slice())
        .map_err(|_| anyhow::anyhow!("decryption failed: bad key or tampered payload"))?;
    wipe(&mut aead_key);
    wipe(&mut ciphertext);
    wipe(&mut nonce);
    wipe(&mut epk_bytes);
    String::from_utf8(plaintext).context("plaintext is not UTF-8")
}

#[cfg(test)]
mod tests {
    use super::*;
    use ml_kem::{DecapsulationKey768, KeyExport, Seed};

    fn keypair() -> (StaticSecret, DecapsulationKey768, String, String) {
        let x_secret = StaticSecret::from([11u8; 32]);
        let dk = DecapsulationKey768::from_seed(Seed::from([13u8; 64]));
        let ek_b64 = STANDARD.encode(dk.encapsulation_key().to_bytes().as_slice());
        let x_b64 = STANDARD.encode(PublicKey::from(&x_secret).as_bytes());
        (x_secret, dk, x_b64, ek_b64)
    }

    #[test]
    fn hybrid_envelope_version_and_roundtrip() -> Result<()> {
        let (secret, dk, x_b64, ek_b64) = keypair();
        let envelope = encrypt_offline_payload(&x_b64, Some(&ek_b64), "hello pq")?;
        let parsed: Envelope = serde_json::from_str(&envelope)?;
        assert_eq!(parsed.v, 2);
        assert_eq!(parsed.alg, HYBRID_ALG);
        assert_eq!(STANDARD.decode(parsed.pq_ct.as_deref().unwrap())?.len(), 1088);
        assert_eq!(decrypt_offline_payload(&secret, Some(&dk), &envelope)?, "hello pq");
        Ok(())
    }

    #[test]
    fn legacy_envelope_roundtrip_and_missing_version() -> Result<()> {
        let (secret, dk, x_b64, _) = keypair();
        let envelope = encrypt_offline_payload(&x_b64, None, "hello classical")?;
        let parsed: Envelope = serde_json::from_str(&envelope)?;
        assert_eq!(parsed.v, 1);
        assert_eq!(parsed.pq_ct, None);
        assert_eq!(
            decrypt_offline_payload(&secret, Some(&dk), &envelope)?,
            "hello classical"
        );

        let mut value: serde_json::Value = serde_json::from_str(&envelope)?;
        value.as_object_mut().unwrap().remove("v");
        let no_version = serde_json::to_string(&value)?;
        assert_eq!(
            decrypt_offline_payload(&secret, Some(&dk), &no_version)?,
            "hello classical"
        );
        Ok(())
    }

    #[test]
    fn tampered_pq_ciphertext_is_rejected() -> Result<()> {
        let (secret, dk, x_b64, ek_b64) = keypair();
        let envelope = encrypt_offline_payload(&x_b64, Some(&ek_b64), "do not tamper")?;
        let mut parsed: Envelope = serde_json::from_str(&envelope)?;
        let mut pq_ct = STANDARD.decode(parsed.pq_ct.as_deref().unwrap())?;
        pq_ct[0] ^= 1;
        parsed.pq_ct = Some(STANDARD.encode(pq_ct));
        let tampered = serde_json::to_string(&parsed)?;
        assert!(decrypt_offline_payload(&secret, Some(&dk), &tampered).is_err());
        Ok(())
    }
}
