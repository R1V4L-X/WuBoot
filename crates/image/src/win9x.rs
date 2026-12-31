use std::path::Path;
use std::process::Command;

use wuboot_core::{Error, Result};

/// Deploy a Windows 9x (95/98/ME) image into a FAT32 VHD.
/// The VHD must already be initialized as FAT32 and mounted at `vhd_drive`.
/// `setup_path` is the WIN95/WIN98/WIN9X/WINME folder on the mounted ISO.
///
/// Copies system boot files and setup CABs. First boot via grub4dos
/// starts DOS which runs SETUP.EXE from AUTOEXEC.BAT.
pub fn deploy_9x(iso_drive: &str, setup_path: &Path, vhd_drive: &str) -> Result<()> {
    let target = format!("{vhd_drive}:");

    // Copy DOS boot files from ISO root
    copy_boot_files(iso_drive, &target)?;

    // Copy the setup folder (CABs) to VHD
    let setup_folder = setup_path
        .file_name()
        .unwrap_or_default()
        .to_string_lossy()
        .to_string();
    let target_setup = format!("{target}\\{setup_folder}");

    let src = setup_path.to_string_lossy().to_string();
    let output = Command::new("robocopy")
        .args([
            &src,
            &target_setup,
            "/E", "/NFL", "/NDL", "/NJH", "/NJS",
        ])
        .output()
        .map_err(|e| Error::Command(format!("robocopy failed: {e}")))?;

    let code = output.status.code().unwrap_or(16);
    if code >= 8 {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Command(format!(
            "robocopy setup files failed (exit {code}): {stderr}"
        )));
    }

    // Create AUTOEXEC.BAT to run setup on first boot
    let autoexec = format!("{target}\\AUTOEXEC.BAT");
    let setup_cmd = format!(
        "@echo off\r\n\
         echo WuBoot: Starting Windows Setup...\r\n\
         {setup_folder}\\SETUP.EXE /IS /IW\r\n"
    );
    std::fs::write(&autoexec, &setup_cmd)?;

    // Create minimal CONFIG.SYS
    let config_sys = format!("{target}\\CONFIG.SYS");
    std::fs::write(
        &config_sys,
        "DOS=HIGH,UMB\r\nFILES=60\r\nBUFFERS=20\r\n",
    )?;

    // Create MSDOS.SYS with boot options
    let msdos_sys = format!("{target}\\MSDOS.SYS");
    if !Path::new(&msdos_sys).exists() {
        std::fs::write(
            &msdos_sys,
            "[Paths]\r\nWinDir=C:\\WINDOWS\r\nWinBootDir=C:\\WINDOWS\r\n\
             [Options]\r\nBootGUI=0\r\nLogo=0\r\n",
        )?;
    }

    Ok(())
}

fn copy_boot_files(iso_drive: &str, target: &str) -> Result<()> {
    let iso_root = format!("{iso_drive}:");

    // Essential DOS boot files
    for file in &[
        "IO.SYS",
        "MSDOS.SYS",
        "COMMAND.COM",
        "AUTOEXEC.BAT",
        "CONFIG.SYS",
    ] {
        let src = format!("{iso_root}\\{file}");
        if Path::new(&src).exists() {
            let dst = format!("{target}\\{file}");
            std::fs::copy(&src, &dst)?;
        }
    }

    // IO.SYS must be the first file on the disk and have system+hidden attrs.
    // On a freshly formatted FAT32 volume it's the first file written.
    let io_sys = format!("{target}\\IO.SYS");
    if Path::new(&io_sys).exists() {
        let _ = Command::new("attrib")
            .args(["+r", "+s", "+h", &io_sys])
            .output();
    }

    let msdos_sys = format!("{target}\\MSDOS.SYS");
    if Path::new(&msdos_sys).exists() {
        let _ = Command::new("attrib")
            .args(["+r", "+s", "+h", &msdos_sys])
            .output();
    }

    Ok(())
}
