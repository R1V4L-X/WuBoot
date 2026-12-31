use std::path::PathBuf;
use std::process::Command;

use wuboot_core::{Arch, Error, Result};

const SVBUS_DIR: &str = "third-party\\bin\\svbus";

pub fn inject_svbus_offline(vhd_drive: &str, arch: Arch) -> Result<()> {
    let driver_file = match arch {
        Arch::X64 => "svbusx64.sys",
        Arch::X86 | Arch::Arm64 => "svbusx86.sys",
    };

    let service_name = match arch {
        Arch::X64 => "svbusx64",
        Arch::X86 | Arch::Arm64 => "svbusx86",
    };

    // Copy driver file to target's drivers folder
    let source = PathBuf::from(SVBUS_DIR).join(driver_file);
    let target_drivers = format!("{vhd_drive}:\\Windows\\System32\\drivers");
    let target_file = format!("{target_drivers}\\{driver_file}");

    if !source.exists() {
        return Err(Error::Command(format!(
            "SVBus driver not found: {}",
            source.display()
        )));
    }

    std::fs::create_dir_all(&target_drivers)?;
    std::fs::copy(&source, &target_file)?;

    // Load the offline SYSTEM hive and add SVBus service entries
    let hive_path = format!("{vhd_drive}:\\Windows\\System32\\config\\SYSTEM");
    inject_svbus_registry(&hive_path, service_name, driver_file)?;

    Ok(())
}

fn inject_svbus_registry(hive_path: &str, service_name: &str, driver_file: &str) -> Result<()> {
    let key = "HKLM\\WUBOOT_SYSTEM".to_string();

    // Load the offline hive
    run_reg(&["load", &key, hive_path])?;

    let service_key = format!("{key}\\ControlSet001\\Services\\{service_name}");

    // Create service entry: kernel driver, boot start, SCSI Miniport
    run_reg(&["add", &service_key, "/v", "Type", "/t", "REG_DWORD", "/d", "1", "/f"])?;
    run_reg(&["add", &service_key, "/v", "Start", "/t", "REG_DWORD", "/d", "0", "/f"])?;
    run_reg(&["add", &service_key, "/v", "ErrorControl", "/t", "REG_DWORD", "/d", "1", "/f"])?;
    run_reg(&[
        "add",
        &service_key,
        "/v",
        "Group",
        "/t",
        "REG_SZ",
        "/d",
        "SCSI Miniport",
        "/f",
    ])?;
    run_reg(&[
        "add",
        &service_key,
        "/v",
        "ImagePath",
        "/t",
        "REG_SZ",
        "/d",
        &format!("system32\\DRIVERS\\{driver_file}"),
        "/f",
    ])?;
    run_reg(&[
        "add",
        &service_key,
        "/v",
        "DisplayName",
        "/t",
        "REG_SZ",
        "/d",
        "SVBus Virtual SCSI Adapter",
        "/f",
    ])?;

    // Unload the hive
    let _ = run_reg(&["unload", &key]);

    Ok(())
}

fn run_reg(args: &[&str]) -> Result<()> {
    let output = Command::new("reg")
        .args(args)
        .output()
        .map_err(|e| Error::Command(format!("reg.exe failed: {e}")))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Command(format!(
            "reg {} failed: {}",
            args.join(" "),
            stderr
        )));
    }
    Ok(())
}

pub fn svbus_driver_path(arch: Arch) -> PathBuf {
    let file = match arch {
        Arch::X64 => "svbusx64.sys",
        Arch::X86 | Arch::Arm64 => "svbusx86.sys",
    };
    PathBuf::from(SVBUS_DIR).join(file)
}

pub fn svbus_available(arch: Arch) -> bool {
    svbus_driver_path(arch).exists()
}
