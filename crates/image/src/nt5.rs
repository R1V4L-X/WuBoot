use std::path::Path;
use std::process::Command;

use wuboot_core::{Error, Result};

/// Deploy an NT5 (XP/2000/2003) image into a VHD using winnt32.exe.
/// The VHD must already be initialized and mounted at `vhd_drive`.
/// `i386_path` is the path to the i386 (or AMD64) folder on the mounted ISO.
///
/// This prepares the VHD for first-boot setup: XP's text-mode setup
/// runs on the first boot into the VHD via grub4dos.
pub fn deploy_nt5(i386_path: &Path, vhd_drive: &str) -> Result<()> {
    let winnt32 = i386_path.join("winnt32.exe");
    if !winnt32.exists() {
        return Err(Error::Command(format!(
            "winnt32.exe not found in {}",
            i386_path.display()
        )));
    }

    let target = format!("{vhd_drive}:");

    // Run winnt32 to copy setup files to the VHD
    // /syspart — where to install boot sector and $WIN_NT$.~BT
    // /tempdrive — where to put temporary files ($WIN_NT$.~LS)
    // /makelocalsource — copy all files locally (no CD needed on reboot)
    // /noreboot — don't reboot after copy phase
    let output = Command::new(&winnt32)
        .args([
            &format!("/syspart:{target}"),
            &format!("/tempdrive:{target}"),
            "/makelocalsource",
            "/noreboot",
        ])
        .output()
        .map_err(|e| Error::Command(format!("winnt32.exe failed to start: {e}")))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        let stdout = String::from_utf8_lossy(&output.stdout);
        return Err(Error::Command(format!(
            "winnt32.exe failed:\n{stdout}\n{stderr}"
        )));
    }

    // Verify setup files were created
    let win_bt_str = format!("{target}\\$WIN_NT$.~BT");
    let win_ls_str = format!("{target}\\$WIN_NT$.~LS");
    let win_bt = Path::new(&win_bt_str);
    let win_ls = Path::new(&win_ls_str);
    if !win_bt.exists() && !win_ls.exists() {
        let target_i386_str = format!("{target}\\i386");
        let target_i386 = Path::new(&target_i386_str);
        if !target_i386.exists() {
            return Err(Error::Command(
                "winnt32 completed but setup files not found on target".into(),
            ));
        }
    }

    // Create boot.ini for NTLDR
    setup_boot_ini(vhd_drive)?;

    Ok(())
}

/// Create a minimal boot.ini on the VHD root.
/// grub4dos maps the VHD as (hd0), so NTLDR sees it as disk 0 partition 1.
fn setup_boot_ini(vhd_drive: &str) -> Result<()> {
    let boot_ini = format!("{vhd_drive}:\\boot.ini");

    let content = "[boot loader]\r\n\
                   timeout=5\r\n\
                   default=multi(0)disk(0)rdisk(0)partition(1)\\WINDOWS\r\n\
                   [operating systems]\r\n\
                   multi(0)disk(0)rdisk(0)partition(1)\\WINDOWS=\"Windows\" /fastdetect\r\n";

    std::fs::write(&boot_ini, content)?;

    // Remove read-only/system/hidden attributes so it's editable
    let _ = Command::new("attrib")
        .args(["-r", "-s", "-h", &boot_ini])
        .output();

    Ok(())
}

/// Copy the i386 folder directly to the VHD (alternative to winnt32).
/// Used when winnt32 isn't available or doesn't work from the host OS.
pub fn copy_i386_to_vhd(i386_path: &Path, vhd_drive: &str) -> Result<()> {
    let target_i386 = format!("{vhd_drive}:\\I386");

    let src = i386_path.to_string_lossy().to_string();
    let output = Command::new("robocopy")
        .args([
            &src,
            &target_i386,
            "/E",   // recurse
            "/NFL",  // no file list
            "/NDL",  // no dir list
            "/NJH",  // no job header
            "/NJS",  // no job summary
        ])
        .output()
        .map_err(|e| Error::Command(format!("robocopy failed: {e}")))?;

    // robocopy returns 0-7 for success, 8+ for errors
    let code = output.status.code().unwrap_or(16);
    if code >= 8 {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Command(format!("robocopy failed (exit {code}): {stderr}")));
    }

    // Copy NTLDR, NTDETECT.COM and bootfont.bin from i386 to root
    let root = format!("{vhd_drive}:");
    for file in &["NTLDR", "NTDETECT.COM", "bootfont.bin"] {
        let src = i386_path.join(file);
        if src.exists() {
            let dst = format!("{root}\\{file}");
            std::fs::copy(&src, &dst)?;
        }
    }

    setup_boot_ini(vhd_drive)?;

    Ok(())
}
