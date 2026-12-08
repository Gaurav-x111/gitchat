// apps/client/rust/src/core/identity.rs
//! Persistent iroh Ed25519 identity, a derived X25519 static secret and a
//! persistent ML-KEM-768 seed. All I/O is fallible; nothing panics across FFI.

use std::{fs, path::Path};

use anyhow::{Context, Result};
use base64::engine::general_purpose::STANDARD;
use base64::Engine as _;
use iroh::SecretKey;
use ml_kem::{DecapsulationKey768, KeyExport, Seed};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use x25519_dalek::{PublicKey, StaticSecret};

pub const IDENTITY_FILE: &str = "identity.key";

/// Identity data exposed to Flutter for D1 phonebook registration.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct IdentityInfo {
    pub node_id: String,
    pub x25519_public_key_b64: String,
    pub mlkem768_public_key_b64: String,
    pub pq_enabled: bool,
}

/// Complete local identity used by transport and offline E2E decryption.
#[derive(Clone)]
pub struct LocalIdentity {
    pub secret_key: SecretKey,
    pub x_secret: StaticSecret,
    pub mlkem_seed: Seed,
}

/// On-disk representation. Keys are raw bytes, hex encoded. `mlkem_seed_hex`
/// is optional so identities created by classical-only versions migrate in place.
#[derive(Clone, Debug, Serialize, Deserialize)]
struct StoredIdentity {
    iroh_secret_hex: String,
    x25519_secret_hex: String,
    #[serde(default)]
    mlkem_seed_hex: Option<String>,
}

/// Derive a stable X25519 secret from the Ed25519 iroh secret bytes.
fn derive_x25519(seed: &[u8; 32]) -> StaticSecret {
    let mut hasher = Sha256::new();
    hasher.update(b"gitchat-x25519-v1");
    hasher.update(seed);
    let bytes: [u8; 32] = hasher.finalize().into();
    StaticSecret::from(bytes)
}

fn new_mlkem_seed() -> Result<Seed> {
    let mut bytes = [0u8; 64];
    getrandom::getrandom(&mut bytes).map_err(|e| anyhow::anyhow!("ML-KEM seed generation failed: {e}"))?;
    Ok(Seed::from(bytes))
}

fn write_identity(path: &Path, stored: &StoredIdentity) -> Result<()> {
    let json = serde_json::to_string_pretty(stored)?;
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .open(path)
        .with_context(|| format!("writing {}", path.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        file.set_permissions(fs::Permissions::from_mode(0o600))?;
    }
    use std::io::Write;
    file.write_all(json.as_bytes())?;
    Ok(())
}

/// Load or create the persistent identity under `app_data_dir`.
pub fn load_or_create_identity(app_data_dir: &Path) -> Result<LocalIdentity> {
    fs::create_dir_all(app_data_dir)
        .with_context(|| format!("creating {}", app_data_dir.display()))?;
    let path = app_data_dir.join(IDENTITY_FILE);

    let mut stored = if path.exists() {
        let text = fs::read_to_string(&path)
            .with_context(|| format!("reading {}", path.display()))?;
        serde_json::from_str::<StoredIdentity>(&text)
            .with_context(|| format!("parsing {}", path.display()))?
    } else {
        let iroh_secret = SecretKey::generate();
        let iroh_bytes = iroh_secret.to_bytes();
        StoredIdentity {
            iroh_secret_hex: hex::encode(iroh_bytes),
            x25519_secret_hex: hex::encode(derive_x25519(&iroh_bytes).to_bytes()),
            mlkem_seed_hex: None,
        }
    };

    if stored.mlkem_seed_hex.is_none() {
        stored.mlkem_seed_hex = Some(hex::encode(new_mlkem_seed()?.as_slice()));
        write_identity(&path, &stored)?;
    }

    let iroh_bytes: [u8; 32] = hex::decode(&stored.iroh_secret_hex)
        .context("decoding iroh secret")?
        .try_into()
        .map_err(|_| anyhow::anyhow!("invalid iroh secret length"))?;
    let x_bytes: [u8; 32] = hex::decode(&stored.x25519_secret_hex)
        .context("decoding x25519 secret")?
        .try_into()
        .map_err(|_| anyhow::anyhow!("invalid x25519 secret length"))?;
    let seed_bytes: [u8; 64] = hex::decode(stored.mlkem_seed_hex.as_deref().unwrap_or_default())
        .context("decoding mlkem seed")?
        .try_into()
        .map_err(|_| anyhow::anyhow!("invalid mlkem seed length"))?;

    Ok(LocalIdentity {
        secret_key: SecretKey::from_bytes(&iroh_bytes),
        x_secret: StaticSecret::from(x_bytes),
        mlkem_seed: Seed::from(seed_bytes),
    })
}

/// Local X25519 secret used to decrypt offline inbox envelopes.
pub fn local_x25519_secret(app_data_dir: &Path) -> Result<StaticSecret> {
    Ok(load_or_create_identity(app_data_dir)?.x_secret)
}

/// Local ML-KEM-768 decapsulation key used to decrypt v2 envelopes.
pub fn local_mlkem_decapsulation_key(app_data_dir: &Path) -> Result<DecapsulationKey768> {
    let identity = load_or_create_identity(app_data_dir)?;
    Ok(DecapsulationKey768::from_seed(identity.mlkem_seed))
}

/// Build the info struct returned over FFI.
pub fn identity_info(
    node_id: impl Into<String>,
    secret: &StaticSecret,
    mlkem_seed: &Seed,
) -> IdentityInfo {
    let dk = DecapsulationKey768::from_seed(*mlkem_seed);
    let ek_bytes = dk.encapsulation_key().to_bytes();
    IdentityInfo {
        node_id: node_id.into(),
        x25519_public_key_b64: STANDARD.encode(PublicKey::from(secret).as_bytes()),
        mlkem768_public_key_b64: STANDARD.encode(ek_bytes.as_slice()),
        pq_enabled: true,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn identity_is_stable_across_loads() {
        let dir = tempfile::tempdir().unwrap();
        let first = load_or_create_identity(dir.path()).unwrap();
        let second = load_or_create_identity(dir.path()).unwrap();
        assert_eq!(first.secret_key.to_bytes(), second.secret_key.to_bytes());
        assert_eq!(first.x_secret.to_bytes(), second.x_secret.to_bytes());
        assert_eq!(first.mlkem_seed.as_slice(), second.mlkem_seed.as_slice());
    }

    #[test]
    fn different_dirs_produce_different_keys() {
        let a = tempfile::tempdir().unwrap();
        let b = tempfile::tempdir().unwrap();
        let sa = load_or_create_identity(a.path()).unwrap();
        let sb = load_or_create_identity(b.path()).unwrap();
        assert_ne!(sa.secret_key.to_bytes(), sb.secret_key.to_bytes());
        assert_ne!(sa.mlkem_seed.as_slice(), sb.mlkem_seed.as_slice());
    }

    #[test]
    fn legacy_identity_file_is_migrated_with_pq_seed() {
        let dir = tempfile::tempdir().unwrap();
        let legacy = StoredIdentity {
            iroh_secret_hex: hex::encode([7u8; 32]),
            x25519_secret_hex: hex::encode([9u8; 32]),
            mlkem_seed_hex: None,
        };
        std::fs::write(dir.path().join(IDENTITY_FILE), serde_json::to_string(&legacy).unwrap())
            .unwrap();
        let first = load_or_create_identity(dir.path()).unwrap();
        let second = load_or_create_identity(dir.path()).unwrap();
        assert_eq!(first.mlkem_seed.as_slice(), second.mlkem_seed.as_slice());
        assert_eq!(first.x_secret.to_bytes(), [9u8; 32]);

        let info = identity_info("node", &first.x_secret, &first.mlkem_seed);
        assert!(info.pq_enabled);
        assert_eq!(
            STANDARD.decode(&info.mlkem768_public_key_b64).unwrap().len(),
            1184
        );
    }
}
