pub mod system;
mod error;
mod journal;

pub use error::{Error, Result};
pub use system::{Arch, BootMethod, Firmware, ProbeResult, SystemInfo};
pub use journal::{Installation, Journal};

pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}
