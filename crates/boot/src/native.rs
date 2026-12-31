use std::path::PathBuf;
use std::process::Command;

use wuboot_core::{
    BootMethod, Error, Firmware, Installation, ProbeResult, Result, SystemInfo, Journal,
};

use crate::{BootBackend, GuestInfo, InstallConfig};

pub struct NativeBcdBackend;

impl NativeBcdBackend {
    fn supports(guest: &GuestInfo) -> (bool, BootMethod, Option<String>) {
        match guest.version_major {
            10 => (true, BootMethod::NativeVhdx, None),
            6 if guest.edition_name.contains("Ultimate")
                || guest.edition_name.contains("Enterprise") =>
            {
                // Win7 Ultimate/Enterprise support native VHD boot
                (true, BootMethod::NativeVhd, None)
            }
            6 => (
                false,
                BootMethod::Grub4dos,
                Some(format!(
                    "{} does not support native VHD boot — needs grub4dos (Stage 3)",
                    guest.edition_name
                )),
            ),
            v if v < 6 => (
                false,
                BootMethod::Grub4dosSvbus,
                Some(format!(
                    "{} requires grub4dos + SVBus (Stage 4)",
                    guest.edition_name
                )),
            ),
            _ => (true, BootMethod::NativeVhdx, None),
        }
    }
}

impl BootBackend for NativeBcdBackend {
    fn name(&self) -> &str {
        "Native BCD"
    }

    fn probe(&self, system: &SystemInfo, guest: &GuestInfo) -> ProbeResult {
        let (supported, method, reason) = Self::supports(guest);
        let mut warnings = Vec::new();

        if !system.bitlocker_volumes.is_empty() {
            warnings.push(format!(
                "BitLocker active on: {}. BCD changes may trigger recovery.",
                system.bitlocker_volumes.join(", ")
            ));
        }

        if system.secure_boot && guest.version_major < 10 {
            warnings.push(
                "Secure Boot is on — legacy Windows may not boot. Consider disabling it."
                    .to_string(),
            );
        }

        ProbeResult {
            can_install: supported,
            method,
            reason,
            warnings,
        }
    }

    fn install(&self, config: &InstallConfig) -> Result<Installation> {
        let vhd_path = config.vhd_path.to_string_lossy();

        // Back up BCD before any changes
        let bcd_backup = backup_bcd()?;

        // Create BCD entry
        let bcd_id = create_bcd_entry(&vhd_path, config.label, config.system.firmware)?;

        let installation = Installation {
            id: Journal::generate_id(),
            label: config.label.to_string(),
            vhd_path: config.vhd_path.to_path_buf(),
            edition: config.guest.edition_name.clone(),
            method: if config.guest.version_major >= 10 {
                BootMethod::NativeVhdx
            } else {
                BootMethod::NativeVhd
            },
            firmware: config.system.firmware,
            bcd_id,
            bcd_backup,
            created: chrono_now(),
        };

        Ok(installation)
    }

    fn uninstall(&self, installation: &Installation) -> Result<()> {
        // Remove BCD entry
        let output = Command::new("bcdedit")
            .args(["/delete", &installation.bcd_id])
            .output()
            .map_err(|e| Error::Bcd(e.to_string()))?;

        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            return Err(Error::Bcd(format!(
                "failed to delete BCD entry {}: {}",
                installation.bcd_id, stderr
            )));
        }

        // Remove VHD file
        if installation.vhd_path.exists() {
            std::fs::remove_file(&installation.vhd_path)?;
        }

        Ok(())
    }
}

fn backup_bcd() -> Result<PathBuf> {
    let backup_dir = PathBuf::from("C:\\WuBoot\\bcd-backups");
    std::fs::create_dir_all(&backup_dir)?;

    let timestamp = chrono_now().replace([':', '-', ' ', 'T'], "");
    let backup_path = backup_dir.join(format!("bcd-{timestamp}"));

    let output = Command::new("bcdedit")
        .args(["/export", &backup_path.to_string_lossy()])
        .output()
        .map_err(|e| Error::Bcd(e.to_string()))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Bcd(format!("BCD backup failed: {stderr}")));
    }

    Ok(backup_path)
}

fn create_bcd_entry(vhd_path: &str, label: &str, firmware: Firmware) -> Result<String> {
    // Create a new boot entry by copying the current one
    let output = Command::new("bcdedit")
        .args(["/copy", "{current}", "/d", label])
        .output()
        .map_err(|e| Error::Bcd(e.to_string()))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Bcd(format!("failed to create BCD entry: {stderr}")));
    }

    // Parse the new GUID from output like: "The entry was successfully copied to {guid}."
    let stdout = String::from_utf8_lossy(&output.stdout);
    let bcd_id = extract_guid(&stdout).ok_or_else(|| {
        Error::Bcd(format!("cannot parse BCD GUID from: {stdout}"))
    })?;

    // Set device to the VHD
    run_bcdedit(&["/set", &bcd_id, "device", &format!("vhd=[locate]\\{vhd_path}")])?;
    run_bcdedit(&["/set", &bcd_id, "osdevice", &format!("vhd=[locate]\\{vhd_path}")])?;

    // On UEFI, set the path to the Windows boot manager
    if firmware == Firmware::Uefi {
        run_bcdedit(&["/set", &bcd_id, "path", "\\Windows\\system32\\winload.efi"])?;
    }

    // Add to boot menu display order
    run_bcdedit(&["/displayorder", &bcd_id, "/addlast"])?;

    Ok(bcd_id)
}

fn run_bcdedit(args: &[&str]) -> Result<()> {
    let output = Command::new("bcdedit")
        .args(args)
        .output()
        .map_err(|e| Error::Bcd(e.to_string()))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Bcd(format!(
            "bcdedit {} failed: {}",
            args.join(" "),
            stderr
        )));
    }
    Ok(())
}

fn extract_guid(text: &str) -> Option<String> {
    let start = text.find('{')? ;
    let end = text[start..].find('}')? + start + 1;
    Some(text[start..end].to_string())
}

fn chrono_now() -> String {
    let output = Command::new("powershell")
        .args(["-NoProfile", "-Command", "Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'"])
        .output();

    match output {
        Ok(o) => String::from_utf8_lossy(&o.stdout).trim().to_string(),
        Err(_) => "unknown".to_string(),
    }
}
