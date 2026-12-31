mod native;

use std::path::Path;
use wuboot_core::{Installation, ProbeResult, Result, SystemInfo};

pub use native::NativeBcdBackend;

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
    let native = NativeBcdBackend;
    let probe = native.probe(system, guest);
    if probe.can_install {
        return Box::new(native);
    }
    // Stage 1 only supports native BCD
    Box::new(native)
}
