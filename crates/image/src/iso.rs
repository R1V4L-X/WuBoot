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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IsoType {
    /// NT6+ (Vista, 7, 8, 10, 11) — has sources\install.wim or .esd
    Nt6,
    /// NT5 (XP, 2000, 2003) — has i386 folder
    Nt5,
    /// Windows 9x (95, 98, ME) — DOS-based, has WIN9x CAB folder
    Win9x,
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

    pub fn iso_type(&self) -> IsoType {
        let sources = PathBuf::from(format!("{}:\\sources", self.drive_letter));
        if sources.exists() {
            return IsoType::Nt6;
        }

        // Check for Win9x CAB folders
        if self.win9x_setup_path().is_some() {
            return IsoType::Win9x;
        }

        // Check if i386 txtsetup.sif indicates NT4
        let i386 = self.i386_path();
        let sif = i386.join("txtsetup.sif");
        if let Ok(content) = std::fs::read_to_string(&sif) {
            let lower = content.to_lowercase();
            if lower.contains("windows nt") && !lower.contains("windows nt 5")
                && !lower.contains("windows xp") && !lower.contains("windows 2000")
                && !lower.contains("windows server 2003")
            {
                return IsoType::Nt5; // NT4 uses same flow as NT5
            }
        }

        IsoType::Nt5
    }

    pub fn win9x_setup_path(&self) -> Option<PathBuf> {
        for folder in &["WIN98", "WIN9X", "WIN95", "WINME"] {
            let p = PathBuf::from(format!("{}:\\{folder}", self.drive_letter));
            if p.exists() {
                return Some(p);
            }
        }
        None
    }

    pub fn wim_path(&self) -> PathBuf {
        let install_wim = PathBuf::from(format!("{}:\\sources\\install.wim", self.drive_letter));
        if install_wim.exists() {
            return install_wim;
        }
        PathBuf::from(format!("{}:\\sources\\install.esd", self.drive_letter))
    }

    pub fn i386_path(&self) -> PathBuf {
        let amd64 = PathBuf::from(format!("{}:\\AMD64", self.drive_letter));
        if amd64.exists() {
            return amd64;
        }
        PathBuf::from(format!("{}:\\I386", self.drive_letter))
    }

    pub fn list_editions(&self) -> Result<Vec<Edition>> {
        match self.iso_type() {
            IsoType::Nt6 => self.list_editions_nt6(),
            IsoType::Nt5 => self.list_editions_nt5(),
            IsoType::Win9x => self.list_editions_9x(),
        }
    }

    fn list_editions_nt6(&self) -> Result<Vec<Edition>> {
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

    fn list_editions_9x(&self) -> Result<Vec<Edition>> {
        let setup_path = self
            .win9x_setup_path()
            .ok_or(Error::NoEditions)?;
        let (name, version) = detect_9x_version(&setup_path);

        Ok(vec![Edition {
            index: 1,
            name,
            description: "DOS-based, FAT32".to_string(),
            size_bytes: 0,
            version_major: version,
        }])
    }

    fn list_editions_nt5(&self) -> Result<Vec<Edition>> {
        let i386 = self.i386_path();
        if !i386.exists() {
            return Err(Error::NoEditions);
        }

        let is_amd64 = i386.to_string_lossy().contains("AMD64");
        let (name, version) = detect_nt5_version(&i386);

        Ok(vec![Edition {
            index: 1,
            name,
            description: if is_amd64 {
                "64-bit".to_string()
            } else {
                "32-bit".to_string()
            },
            size_bytes: 0,
            version_major: version,
        }])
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

fn detect_9x_version(setup_path: &Path) -> (String, u32) {
    let folder = setup_path
        .file_name()
        .unwrap_or_default()
        .to_string_lossy()
        .to_uppercase();

    match folder.as_str() {
        "WIN95" => ("Windows 95".to_string(), 4),
        "WIN98" => ("Windows 98".to_string(), 4),
        "WINME" => ("Windows ME".to_string(), 4),
        "WIN9X" => {
            // Try to distinguish 95 vs 98 from SETUP.TXT or VERSION.TXT
            let setup_txt = setup_path.join("SETUP.TXT");
            if let Ok(content) = std::fs::read_to_string(&setup_txt) {
                let lower = content.to_lowercase();
                if lower.contains("windows 98") {
                    return ("Windows 98".to_string(), 4);
                }
                if lower.contains("windows 95") {
                    return ("Windows 95".to_string(), 4);
                }
            }
            ("Windows 9x".to_string(), 4)
        }
        _ => ("Windows 9x".to_string(), 4),
    }
}

fn detect_nt5_version(i386_path: &Path) -> (String, u32) {
    // Try to read the product name from txtsetup.sif
    let sif = i386_path.join("txtsetup.sif");
    if let Ok(content) = std::fs::read_to_string(&sif) {
        for line in content.lines() {
            let lower = line.to_lowercase();
            if lower.contains("productname") || lower.contains("product name") {
                if lower.contains("xp") || lower.contains("experience") {
                    return ("Windows XP".to_string(), 5);
                }
                if lower.contains("2003") || lower.contains("server 2003") {
                    return ("Windows Server 2003".to_string(), 5);
                }
                if lower.contains("2000") {
                    return ("Windows 2000".to_string(), 5);
                }
            }
        }
    }

    // Fallback: check for XP-era marker files
    let setupp = i386_path.join("setupp.ini");
    if setupp.exists() {
        if let Ok(content) = std::fs::read_to_string(&setupp) {
            // XP Pro PID has specific patterns
            if content.contains("69712") || content.contains("55034") {
                return ("Windows XP Professional".to_string(), 5);
            }
            if content.contains("55274") || content.contains("69713") {
                return ("Windows XP Home".to_string(), 5);
            }
        }
    }

    // Check for NT4 in txtsetup.sif
    if let Ok(content) = std::fs::read_to_string(&sif) {
        let lower = content.to_lowercase();
        if lower.contains("windows nt") && !lower.contains("windows nt 5") {
            return ("Windows NT 4.0".to_string(), 4);
        }
    }

    ("Windows NT5".to_string(), 5)
}
