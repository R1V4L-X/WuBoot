use std::path::Path;
use std::process::Command;

use wuboot_core::{Error, Result};

pub fn apply_image(wim_path: &Path, index: u32, target_drive: &str) -> Result<()> {
    let target = format!("{target_drive}:\\");

    let output = Command::new("dism")
        .args([
            "/Apply-Image",
            &format!("/ImageFile:{}", wim_path.to_string_lossy()),
            &format!("/Index:{index}"),
            &format!("/ApplyDir:{target}"),
        ])
        .output()?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        let stdout = String::from_utf8_lossy(&output.stdout);
        return Err(Error::Dism(format!(
            "apply image failed:\n{stdout}\n{stderr}"
        )));
    }

    Ok(())
}

pub fn setup_boot(target_drive: &str) -> Result<()> {
    let bcd_boot = format!("{target_drive}:\\Windows");

    let output = Command::new("bcdboot")
        .args([&bcd_boot, "/s", &format!("{target_drive}:"), "/f", "ALL"])
        .output()?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Bcd(format!("bcdboot failed: {stderr}")));
    }

    Ok(())
}
