mod native;
pub mod grub4dos;

use std::path::Path;
use wuboot_core::{Installation, ProbeResult, Result, SystemInfo};

pub use native::NativeBcdBackend;
pub use grub4dos::Grub4dosBackend;

pub struct GuestInfo {
    pub edition_name: String,
    pub version_major: u32,
    pub arch: wuboot_core::Arch,
}

pub struct InstallConfig<'a> {
    pub system: &'a SystemInfo,
    pub guest: &'a GuestInfo,
    pub vhd_path: &'a Path,
    pub label: &'a str,
}

pub trait BootBackend {
    fn name(&self) -> &str;
    fn probe(&self, system: &SystemInfo, guest: &GuestInfo) -> ProbeResult;
    fn install(&self, config: &InstallConfig) -> Result<Installation>;
    fn uninstall(&self, installation: &Installation) -> Result<()>;
}

pub fn select_backend(system: &SystemInfo, guest: &GuestInfo) -> Box<dyn BootBackend> {
    // Try native BCD first (Win8+ VHDX, Win7 Ultimate/Enterprise VHD)
    let native = NativeBcdBackend;
    let probe = native.probe(system, guest);
    if probe.can_install {
        return Box::new(native);
    }

    // Fall back to grub4dos (Win7 Home/Pro, Vista)
    let g4d = Grub4dosBackend;
    let probe = g4d.probe(system, guest);
    if probe.can_install {
        return Box::new(g4d);
    }

    // No suitable backend — return native so probe explains why
    Box::new(native)
}
