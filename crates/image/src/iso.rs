use std::path::{Path, PathBuf};
use std::process::Command;

use serde::{Deserialize, Serialize};
use wuboot_core::{Error, Result};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Edition {
    pub index: u32,
    pub name: String,
    pub description: String,
    pub size_bytes: u64,
    pub version_major: u32,
}

#[derive(Debug, Clone)]
pub struct IsoInfo {
    pub path: PathBuf,
    pub editions: Vec<Edition>,
}

pub struct MountedIso {
    pub drive_letter: String,
    pub path: PathBuf,
}

impl MountedIso {
    pub fn mount(iso_path: &Path) -> Result<Self> {
        if !iso_path.exists() {
            return Err(Error::IsoNotFound(iso_path.to_path_buf()));
        }

        let script = format!(
            "$vol = Mount-DiskImage -ImagePath '{}' -PassThru | Get-Volume; $vol.DriveLetter",
            iso_path.to_string_lossy()
        );
        let output = Command::new("powershell")
            .args(["-NoProfile", "-Command", &script])
            .output()?;

        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            return Err(Error::Command(format!("mount ISO failed: {stderr}")));
        }

        let drive = String::from_utf8_lossy(&output.stdout).trim().to_string();
        if drive.is_empty() {
            return Err(Error::Command("mount returned no drive letter".into()));
        }

        Ok(MountedIso {
            drive_letter: drive,
            path: iso_path.to_path_buf(),
        })
    }

    pub fn wim_path(&self) -> PathBuf {
        let install_wim = PathBuf::from(format!("{}:\\sources\\install.wim", self.drive_letter));
        if install_wim.exists() {
            return install_wim;
        }
        PathBuf::from(format!("{}:\\sources\\install.esd", self.drive_letter))
    }

    pub fn list_editions(&self) -> Result<Vec<Edition>> {
        let wim = self.wim_path();
        let output = Command::new("dism")
            .args([
                "/Get-ImageInfo",
                &format!("/ImageFile:{}", wim.to_string_lossy()),
            ])
            .output()?;

        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            return Err(Error::Dism(format!("get image info failed: {stderr}")));
        }

        let stdout = String::from_utf8_lossy(&output.stdout);
        let editions = parse_dism_image_info(&stdout)?;
        if editions.is_empty() {
            return Err(Error::NoEditions);
        }
        Ok(editions)
    }

    pub fn unmount(&self) -> Result<()> {
        let script = format!(
            "Dismount-DiskImage -ImagePath '{}'",
            self.path.to_string_lossy()
        );
        Command::new("powershell")
            .args(["-NoProfile", "-Command", &script])
            .output()?;
        Ok(())
    }
}

impl Drop for MountedIso {
    fn drop(&mut self) {
        let _ = self.unmount();
    }
}

fn parse_dism_image_info(text: &str) -> Result<Vec<Edition>> {
    let mut editions = Vec::new();
    let mut current_index: Option<u32> = None;
    let mut current_name = String::new();
    let mut current_desc = String::new();
    let mut current_size: u64 = 0;
    let mut current_version = String::new();

    for line in text.lines() {
        let line = line.trim();

        if let Some(val) = line.strip_prefix("Index : ") {
            if let Some(idx) = current_index {
                editions.push(Edition {
                    index: idx,
                    name: std::mem::take(&mut current_name),
                    description: std::mem::take(&mut current_desc),
                    size_bytes: current_size,
                    version_major: parse_major_version(&current_version),
                });
            }
            current_index = val.trim().parse().ok();
            current_size = 0;
            current_version.clear();
        } else if let Some(val) = line.strip_prefix("Name : ") {
            current_name = val.trim().to_string();
        } else if let Some(val) = line.strip_prefix("Description : ") {
            current_desc = val.trim().to_string();
        } else if let Some(val) = line.strip_prefix("Size : ") {
            current_size = val
                .trim()
                .replace([',', ' '], "")
                .split_whitespace()
                .next()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
        } else if let Some(val) = line.strip_prefix("Version : ") {
            current_version = val.trim().to_string();
        }
    }

    if let Some(idx) = current_index {
        editions.push(Edition {
            index: idx,
            name: current_name,
            description: current_desc,
            size_bytes: current_size,
            version_major: parse_major_version(&current_version),
        });
    }

    Ok(editions)
}

fn parse_major_version(version: &str) -> u32 {
    version
        .split('.')
        .next()
        .and_then(|s| s.parse().ok())
        .unwrap_or(10)
}
