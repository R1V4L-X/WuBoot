use std::fs;
use std::path::PathBuf;
use std::process::Command;

use wuboot_core::{
    BootMethod, Error, Firmware, Installation, ProbeResult, Result, SystemInfo, Journal,
};
use wuboot_drivers::svbus;

use crate::{BootBackend, GuestInfo, InstallConfig};

const GRUB4DOS_DIR: &str = "third-party\\bin\\grub4dos";

pub struct Grub4dosBackend;

impl Grub4dosBackend {
    fn is_9x(guest: &GuestInfo) -> bool {
        let lower = guest.edition_name.to_lowercase();
        lower.contains("95") || lower.contains("98") || lower.contains(" me")
            || lower.contains("9x")
    }

    fn needs_svbus(guest: &GuestInfo) -> bool {
        // 9x is DOS-based — no SVBus (NT driver)
        if Self::is_9x(guest) {
            return false;
        }
        // NT5 (XP/2000/2003) and NT4 always need SVBus
        if guest.version_major < 6 {
            return true;
        }
        // Win7 Home/Pro and Vista lack native VHD boot driver
        guest.version_major == 6
            && !guest.edition_name.contains("Ultimate")
            && !guest.edition_name.contains("Enterprise")
    }

    pub fn is_experimental(guest: &GuestInfo) -> bool {
        // 9x and NT4 are experimental
        Self::is_9x(guest) || (guest.version_major == 4 && !Self::is_9x(guest))
    }

    pub fn inject_svbus_if_needed(vhd_drive: &str, guest: &GuestInfo) -> Result<()> {
        if Self::needs_svbus(guest) {
            svbus::inject_svbus_offline(vhd_drive, guest.arch)?;
        }
        Ok(())
    }
}

impl BootBackend for Grub4dosBackend {
    fn name(&self) -> &str {
        "grub4dos"
    }

    fn probe(&self, system: &SystemInfo, guest: &GuestInfo) -> ProbeResult {
        let mut warnings = Vec::new();
        let needs_svbus = Self::needs_svbus(guest);

        let method = if Self::is_9x(guest) {
            BootMethod::Grub4dos9x
        } else if needs_svbus {
            BootMethod::Grub4dosSvbus
        } else {
            BootMethod::Grub4dos
        };

        // Check grub4dos files exist
        let grldr = PathBuf::from(GRUB4DOS_DIR).join("grldr");
        if !grldr.exists() {
            return ProbeResult {
                can_install: false,
                method,
                reason: Some("grub4dos files not found in third-party/bin/grub4dos".into()),
                warnings,
            };
        }

        if needs_svbus && !svbus::svbus_available(system.arch) {
            return ProbeResult {
                can_install: false,
                method,
                reason: Some("SVBus driver not found in third-party/bin/svbus".into()),
                warnings,
            };
        }

        if system.firmware == Firmware::Uefi {
            let uefi_efi = PathBuf::from(GRUB4DOS_DIR).join("grub4dos-uefi-x64.efi");
            if !uefi_efi.exists() {
                return ProbeResult {
                    can_install: false,
                    method,
                    reason: Some("grub4dos UEFI binary not found".into()),
                    warnings,
                };
            }
            warnings.push("UEFI system: grub4dos UEFI will be used".into());
        }

        if !system.bitlocker_volumes.is_empty() {
            warnings.push(format!(
                "BitLocker active on: {}. BCD changes may trigger recovery.",
                system.bitlocker_volumes.join(", ")
            ));
        }

        if Self::is_experimental(guest) {
            warnings.push(
                "EXPERIMENTAL: Windows 9x/NT4 support is experimental and may not work on all systems.".into(),
            );
        }

        if needs_svbus {
            warnings.push(
                "SVBus driver will be injected offline. Test signing may be required.".into(),
            );
        }

        ProbeResult {
            can_install: true,
            method,
            reason: None,
            warnings,
        }
    }

    fn install(&self, config: &InstallConfig) -> Result<Installation> {
        // Back up BCD
        let bcd_backup = backup_bcd()?;

        // Install grub4dos files to system drive
        install_grub4dos_files(config.system.firmware)?;

        // Create/update menu.lst with VHD entry
        let vhd_filename = config
            .vhd_path
            .file_name()
            .unwrap_or_default()
            .to_string_lossy();
        update_menu_lst(&vhd_filename, config.label)?;

        // Add grub4dos BCD entry (if not already present)
        let bcd_id = ensure_grub4dos_bcd_entry(config.system.firmware)?;

        let installation = Installation {
            id: Journal::generate_id(),
            label: config.label.to_string(),
            vhd_path: config.vhd_path.to_path_buf(),
            edition: config.guest.edition_name.clone(),
            method: if Self::is_9x(config.guest) {
                BootMethod::Grub4dos9x
            } else if Self::needs_svbus(config.guest) {
                BootMethod::Grub4dosSvbus
            } else {
                BootMethod::Grub4dos
            },
            firmware: config.system.firmware,
            bcd_id,
            bcd_backup,
            created: chrono_now(),
        };

        Ok(installation)
    }

    fn uninstall(&self, installation: &Installation) -> Result<()> {
        // Remove VHD entry from menu.lst
        let vhd_filename = installation
            .vhd_path
            .file_name()
            .unwrap_or_default()
            .to_string_lossy()
            .to_string();
        remove_from_menu_lst(&vhd_filename)?;

        // Remove VHD file
        if installation.vhd_path.exists() {
            fs::remove_file(&installation.vhd_path)?;
        }

        // Check if menu.lst still has entries; if not, remove grub4dos entirely
        let menu_path = system_drive_path("menu.lst");
        if let Ok(content) = fs::read_to_string(&menu_path) {
            if !content.contains("title ") {
                // No more entries — remove grub4dos BCD entry and files
                let _ = Command::new("bcdedit")
                    .args(["/delete", &installation.bcd_id])
                    .output();
                let _ = fs::remove_file(&menu_path);
                let _ = fs::remove_file(system_drive_path("grldr"));
                let _ = fs::remove_file(system_drive_path("grldr.mbr"));
            }
        }

        Ok(())
    }
}

fn system_drive_path(filename: &str) -> PathBuf {
    let drive = std::env::var("SystemDrive").unwrap_or_else(|_| "C:".to_string());
    PathBuf::from(format!("{drive}\\{filename}"))
}

fn install_grub4dos_files(firmware: Firmware) -> Result<()> {
    let grldr_src = PathBuf::from(GRUB4DOS_DIR).join("grldr");
    let grldr_mbr_src = PathBuf::from(GRUB4DOS_DIR).join("grldr.mbr");

    let grldr_dst = system_drive_path("grldr");
    let grldr_mbr_dst = system_drive_path("grldr.mbr");

    if !grldr_dst.exists() {
        fs::copy(&grldr_src, &grldr_dst)?;
    }
    if !grldr_mbr_dst.exists() {
        fs::copy(&grldr_mbr_src, &grldr_mbr_dst)?;
    }

    if firmware == Firmware::Uefi {
        let efi_src = PathBuf::from(GRUB4DOS_DIR).join("grub4dos-uefi-x64.efi");
        let efi_dir = system_drive_path("EFI\\grub4dos");
        fs::create_dir_all(&efi_dir)?;
        let efi_dst = efi_dir.join("grubx64.efi");
        if !efi_dst.exists() {
            fs::copy(&efi_src, &efi_dst)?;
        }
    }

    Ok(())
}

fn update_menu_lst(vhd_filename: &str, label: &str) -> Result<()> {
    let menu_path = system_drive_path("menu.lst");

    let mut content = if menu_path.exists() {
        fs::read_to_string(&menu_path)?
    } else {
        "timeout 10\ndefault 0\n\n".to_string()
    };

    // Check if entry already exists
    if content.contains(vhd_filename) {
        return Ok(());
    }

    let entry = format!(
        "\ntitle {label}\nfind --set-root /{vhd_filename}\nmap /{vhd_filename} (hd0)\nmap --hook\nchainloader (hd0)+1\nboot\n"
    );

    content.push_str(&entry);
    fs::write(&menu_path, &content)?;

    Ok(())
}

fn remove_from_menu_lst(vhd_filename: &str) -> Result<()> {
    let menu_path = system_drive_path("menu.lst");
    if !menu_path.exists() {
        return Ok(());
    }

    let content = fs::read_to_string(&menu_path)?;
    let mut result = String::new();
    let mut skip = false;

    for line in content.lines() {
        if line.starts_with("title ") {
            skip = false;
        }
        if line.contains(vhd_filename) {
            skip = true;
            // Also remove the preceding "title" line
            if let Some(pos) = result.rfind("title ") {
                result.truncate(pos);
            }
            continue;
        }
        if !skip {
            result.push_str(line);
            result.push('\n');
        }
    }

    fs::write(&menu_path, result.trim_end())?;
    Ok(())
}

fn ensure_grub4dos_bcd_entry(firmware: Firmware) -> Result<String> {
    // Check if grub4dos entry already exists
    let output = Command::new("bcdedit")
        .args(["/enum", "all"])
        .output()
        .map_err(|e| Error::Bcd(e.to_string()))?;

    let bcd_text = String::from_utf8_lossy(&output.stdout);
    if let Some(guid) = find_grub4dos_guid(&bcd_text) {
        return Ok(guid);
    }

    // Create new bootsector entry for grub4dos
    let output = Command::new("bcdedit")
        .args(["/create", "/d", "WuBoot (grub4dos)", "/application", "bootsector"])
        .output()
        .map_err(|e| Error::Bcd(e.to_string()))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Bcd(format!("create grub4dos entry: {stderr}")));
    }

    let stdout = String::from_utf8_lossy(&output.stdout);
    let guid = extract_guid(&stdout)
        .ok_or_else(|| Error::Bcd(format!("cannot parse GUID from: {stdout}")))?;

    let sys_drive = std::env::var("SystemDrive").unwrap_or_else(|_| "C:".to_string());

    if firmware == Firmware::Bios {
        run_bcdedit(&["/set", &guid, "device", &format!("partition={sys_drive}")])?;
        run_bcdedit(&["/set", &guid, "path", "\\grldr.mbr"])?;
    } else {
        run_bcdedit(&["/set", &guid, "device", &format!("partition={sys_drive}")])?;
        run_bcdedit(&["/set", &guid, "path", "\\EFI\\grub4dos\\grubx64.efi"])?;
    }

    run_bcdedit(&["/displayorder", &guid, "/addlast"])?;
    run_bcdedit(&["/timeout", "10"])?;

    Ok(guid)
}

fn find_grub4dos_guid(bcd_text: &str) -> Option<String> {
    let mut current_guid = None;
    for line in bcd_text.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("identifier") {
            current_guid = extract_guid(rest);
        }
        if trimmed.contains("grub4dos") || trimmed.contains("grldr") {
            if let Some(ref guid) = current_guid {
                return Some(guid.clone());
            }
        }
    }
    None
}

fn backup_bcd() -> Result<PathBuf> {
    let backup_dir = PathBuf::from("C:\\WuBoot\\bcd-backups");
    fs::create_dir_all(&backup_dir)?;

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
    let start = text.find('{')?;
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
