// apps/client/rust/src/core/zip_backup.rs
//! Argon2id + ChaCha20-Poly1305 encrypted ZIP backups with Zip-Slip protection.

use std::{
    fs,
    io::{Cursor, Write},
    path::{Component, Path},
};

use anyhow::{bail, Context, Result};
use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::{
    ChaCha20Poly1305, Key, KeyInit, Nonce,
    aead::{Aead, OsRng},
};
use rand_core::RngCore;
use serde::Serialize;
use walkdir::WalkDir;
use zip::{write::FileOptions, CompressionMethod, ZipArchive, ZipWriter};

const MAGIC: &[u8; 8] = b"DEVCHAT1";
const SALT_LEN: usize = 16;
const NONCE_LEN: usize = 12;

#[derive(Debug, Serialize)]
pub struct BackupStats {
    pub files: usize,
    pub plaintext_bytes: u64,
    pub encrypted_bytes: u64,
}

fn derive_key(passphrase: &str, salt: &[u8; SALT_LEN]) -> Result<Key> {
    let argon = Argon2::new(
        Algorithm::Argon2id,
        Version::V0x13,
        Params::new(19_456, 2, 1, Some(32)).map_err(|e| anyhow::anyhow!("bad argon2 params: {e}"))?,
    );
    let mut key = [0u8; 32];
    argon
        .hash_password_into(passphrase.as_bytes(), salt, &mut key)
        .map_err(|e| anyhow::anyhow!("key derivation failed: {e}"))?;
    Ok(Key::from(key))
}

/// Create an encrypted archive of `source_dir` at `output_file`.
pub fn create_encrypted_backup(
    source_dir: &Path,
    output_file: &Path,
    passphrase: &str,
) -> Result<BackupStats> {
    if passphrase.is_empty() {
        bail!("passphrase must not be empty");
    }
    if !source_dir.is_dir() {
        bail!("source directory does not exist");
    }

    let mut buffer = Cursor::new(Vec::new());
    let mut files = 0usize;
    {
        let mut zip = ZipWriter::new(&mut buffer);
        let options: FileOptions<'static, ()> = FileOptions::default()
            .compression_method(CompressionMethod::Deflated)
            .unix_permissions(0o600);

        for entry in WalkDir::new(source_dir).follow_links(false) {
            let entry = entry?;
            if !entry.file_type().is_file() {
                continue;
            }
            let path = entry.path();
            let name = path
                .strip_prefix(source_dir)?
                .components()
                .filter_map(|c| match c {
                    Component::Normal(part) => Some(part.to_string_lossy().to_string()),
                    _ => None,
                })
                .collect::<Vec<_>>()
                .join("/");
            if name.is_empty() {
                continue;
            }
            zip.start_file(&name, options)?;
            let mut file = fs::File::open(path)?;
            let copied = std::io::copy(&mut file, &mut zip)?;
            files += 1;
            tracing::debug!(%name, copied, "added file to backup");
        }
        zip.finish()?;
    }

    let plaintext = buffer.into_inner();
    let mut salt = [0u8; SALT_LEN];
    let mut nonce_bytes = [0u8; NONCE_LEN];
    OsRng.fill_bytes(&mut salt);
    OsRng.fill_bytes(&mut nonce_bytes);

    let cipher = ChaCha20Poly1305::new(&derive_key(passphrase, &salt)?);
    let ciphertext = cipher
        .encrypt(Nonce::from_slice(&nonce_bytes), plaintext.as_slice())
        .map_err(|_| anyhow::anyhow!("backup encryption failed"))?;

    let mut out = fs::File::create(output_file)
        .with_context(|| format!("creating {}", output_file.display()))?;
    out.write_all(MAGIC)?;
    out.write_all(&salt)?;
    out.write_all(&nonce_bytes)?;
    out.write_all(&ciphertext)?;
    out.flush()?;

    Ok(BackupStats {
        files,
        plaintext_bytes: plaintext.len() as u64,
        encrypted_bytes: (MAGIC.len() + SALT_LEN + NONCE_LEN + ciphertext.len()) as u64,
    })
}

/// Restore an encrypted archive, refusing paths that escape `target_dir`.
pub fn restore_encrypted_backup(
    backup_file: &Path,
    target_dir: &Path,
    passphrase: &str,
) -> Result<usize> {
    let bytes = fs::read(backup_file)
        .with_context(|| format!("reading {}", backup_file.display()))?;
    let header = MAGIC.len() + SALT_LEN + NONCE_LEN;
    if bytes.len() < header || &bytes[..MAGIC.len()] != MAGIC {
        bail!("not a GitChat encrypted backup");
    }
    let salt: [u8; SALT_LEN] = bytes[MAGIC.len()..MAGIC.len() + SALT_LEN]
        .try_into()
        .map_err(|_| anyhow::anyhow!("bad salt"))?;
    let nonce = &bytes[MAGIC.len() + SALT_LEN..header];
    let ciphertext = &bytes[header..];

    let cipher = ChaCha20Poly1305::new(&derive_key(passphrase, &salt)?);
    let plaintext = cipher
        .decrypt(Nonce::from_slice(nonce), ciphertext)
        .map_err(|_| anyhow::anyhow!("wrong passphrase or corrupted backup"))?;

    let mut archive = ZipArchive::new(Cursor::new(plaintext))?;
    fs::create_dir_all(target_dir)?;
    let target = target_dir
        .canonicalize()
        .context("canonicalizing target directory")?;

    let mut restored = 0;
    for index in 0..archive.len() {
        let mut file = archive.by_index(index)?;
        let Some(name) = file.enclosed_name() else {
            bail!("unsafe path in backup: {}", file.name());
        };
        let destination = target.join(name);
        if !destination.starts_with(&target) {
            bail!("Zip Slip attempt detected: {}", file.name());
        }
        if file.is_dir() {
            fs::create_dir_all(&destination)?;
            continue;
        }
        if let Some(parent) = destination.parent() {
            fs::create_dir_all(parent)?;
        }
        let mut out = fs::File::create(&destination)?;
        std::io::copy(&mut file, &mut out)?;
        restored += 1;
    }
    Ok(restored)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn backup_roundtrip() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("source");
        fs::create_dir_all(&source).unwrap();
        fs::write(source.join("history.md"), "# chat").unwrap();
        let backup = dir.path().join("backup.enc");
        let out = dir.path().join("restored");

        let stats = create_encrypted_backup(&source, &backup, "hunter2").unwrap();
        assert_eq!(stats.files, 1);
        let count = restore_encrypted_backup(&backup, &out, "hunter2").unwrap();
        assert_eq!(count, 1);
        assert_eq!(fs::read_to_string(out.join("history.md")).unwrap(), "# chat");
    }

    #[test]
    fn wrong_passphrase_is_rejected() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("source");
        fs::create_dir_all(&source).unwrap();
        fs::write(source.join("a.txt"), "data").unwrap();
        let backup = dir.path().join("b.enc");
        create_encrypted_backup(&source, &backup, "right").unwrap();
        assert!(restore_encrypted_backup(&backup, &dir.path().join("out"), "wrong").is_err());
    }
}
