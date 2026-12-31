use serde::{Deserialize, Serialize};
use std::process::Command;

use crate::{Error, Result};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum Firmware {
    Uefi,
    Bios,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum Arch {
    X64,
    X86,
    Arm64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BootMethod {
    NativeVhdx,
    NativeVhd,
    Grub4dos,
    Grub4dosSvbus,
    Grub4dos9x,
    ReBios,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SystemInfo {
    pub firmware: Firmware,
    pub arch: Arch,
    pub secure_boot: bool,
    pub os_version: String,
    pub bitlocker_volumes: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct ProbeResult {
    pub can_install: bool,
    pub method: BootMethod,
    pub reason: Option<String>,
    pub warnings: Vec<String>,
}

impl std::fmt::Display for Firmware {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Firmware::Uefi => write!(f, "UEFI"),
            Firmware::Bios => write!(f, "Legacy BIOS"),
        }
    }
}

impl std::fmt::Display for Arch {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Arch::X64 => write!(f, "x64"),
            Arch::X86 => write!(f, "x86"),
            Arch::Arm64 => write!(f, "ARM64"),
        }
    }
}

impl std::fmt::Display for BootMethod {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            BootMethod::NativeVhdx => write!(f, "Native VHDX boot"),
            BootMethod::NativeVhd => write!(f, "Native VHD boot"),
            BootMethod::Grub4dos => write!(f, "grub4dos"),
            BootMethod::Grub4dosSvbus => write!(f, "grub4dos + SVBus"),
            BootMethod::Grub4dos9x => write!(f, "grub4dos (9x, experimental)"),
            BootMethod::ReBios => write!(f, "ReBIOS"),
        }
    }
}

impl SystemInfo {
    pub fn detect() -> Result<Self> {
        let firmware = detect_firmware()?;
        let arch = detect_arch();
        let secure_boot = detect_secure_boot();
        let os_version = detect_os_version();
        let bitlocker_volumes = detect_bitlocker();

        Ok(SystemInfo {
            firmware,
            arch,
            secure_boot,
            os_version,
            bitlocker_volumes,
        })
    }
}

fn detect_firmware() -> Result<Firmware> {
    let output = Command::new("bcdedit")
        .args(["/enum", "{current}"])
        .output()?;

    let text = String::from_utf8_lossy(&output.stdout);
    if text.contains("\\EFI\\") || text.contains("\\efi\\") {
        Ok(Firmware::Uefi)
    } else {
        Ok(Firmware::Bios)
    }
}

fn detect_arch() -> Arch {
    if cfg!(target_arch = "x86_64") {
        Arch::X64
    } else if cfg!(target_arch = "x86") {
        Arch::X86
    } else if cfg!(target_arch = "aarch64") {
        Arch::Arm64
    } else {
        Arch::X64
    }
}

fn detect_secure_boot() -> bool {
    let output = Command::new("powershell")
        .args(["-NoProfile", "-Command", "Confirm-SecureBootUEFI"])
        .output();

    match output {
        Ok(o) => {
            let text = String::from_utf8_lossy(&o.stdout).trim().to_string();
            text == "True"
        }
        Err(_) => false,
    }
}

fn detect_os_version() -> String {
    let output = Command::new("cmd")
        .args(["/c", "ver"])
        .output();

    match output {
        Ok(o) => String::from_utf8_lossy(&o.stdout).trim().to_string(),
        Err(_) => "Unknown".to_string(),
    }
}

fn detect_bitlocker() -> Vec<String> {
    let output = Command::new("powershell")
        .args([
            "-NoProfile",
            "-Command",
            "Get-BitLockerVolume | Where-Object { $_.ProtectionStatus -eq 'On' } | Select-Object -ExpandProperty MountPoint",
        ])
        .output();

    match output {
        Ok(o) => {
            let text = String::from_utf8_lossy(&o.stdout);
            text.lines()
                .map(|l| l.trim().to_string())
                .filter(|l| !l.is_empty())
                .collect()
        }
        Err(_) => Vec::new(),
    }
}

pub fn is_elevated() -> bool {
    let output = Command::new("net")
        .args(["session"])
        .output();

    matches!(output, Ok(o) if o.status.success())
}

pub fn get_free_space_gb(drive: &str) -> Result<u64> {
    let script = format!(
        "(Get-PSDrive -Name '{}').Free / 1GB",
        drive.trim_end_matches([':', '\\'])
    );
    let output = Command::new("powershell")
        .args(["-NoProfile", "-Command", &script])
        .output()?;

    let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
    text.parse::<f64>()
        .map(|v| v as u64)
        .map_err(|_| Error::Command(format!("cannot read free space for {drive}")))
}
