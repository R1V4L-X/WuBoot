use std::path::PathBuf;

pub type Result<T> = std::result::Result<T, Error>;

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("requires administrator privileges")]
    NotElevated,

    #[error("unsupported firmware: expected UEFI or legacy BIOS")]
    UnsupportedFirmware,

    #[error("BitLocker is active on {volume} — disable it before modifying boot configuration")]
    BitLockerActive { volume: String },

    #[error("not enough disk space on {drive}: need {need_gb} GB, have {free_gb} GB")]
    InsufficientSpace {
        drive: String,
        need_gb: u64,
        free_gb: u64,
    },

    #[error("ISO not found: {0}")]
    IsoNotFound(PathBuf),

    #[error("no editions found in ISO")]
    NoEditions,

    #[error("edition index {0} not found in ISO")]
    EditionNotFound(u32),

    #[error("VHD already exists: {0}")]
    VhdExists(PathBuf),

    #[error("BCD operation failed: {0}")]
    Bcd(String),

    #[error("DISM operation failed: {0}")]
    Dism(String),

    #[error("VHD operation failed: {0}")]
    Vhd(String),

    #[error("journal corrupted: {0}")]
    Journal(String),

    #[error("installation not found: {0}")]
    InstallationNotFound(String),

    #[error("{0}")]
    Command(String),

    #[error(transparent)]
    Io(#[from] std::io::Error),

    #[error(transparent)]
    Json(#[from] serde_json::Error),
}
