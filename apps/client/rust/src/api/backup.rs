// apps/client/rust/src/api/backup.rs
//! FFI surface for encrypted local backups.

use std::path::PathBuf;

use anyhow::Result;
use flutter_rust_bridge::frb;

use crate::core::zip_backup::{
    BackupStats, create_encrypted_backup as core_create, restore_encrypted_backup as core_restore,
};

#[frb]
pub fn create_encrypted_backup(
    source_dir: String,
    output_file: String,
    passphrase: String,
) -> Result<BackupStats> {
    core_create(
        &PathBuf::from(source_dir),
        &PathBuf::from(output_file),
        &passphrase,
    )
}

#[frb]
pub fn restore_encrypted_backup(
    backup_file: String,
    target_dir: String,
    passphrase: String,
) -> Result<usize> {
    core_restore(
        &PathBuf::from(backup_file),
        &PathBuf::from(target_dir),
        &passphrase,
    )
}
