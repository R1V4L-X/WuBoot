use std::path::Path;
use std::process::Command;

use wuboot_core::{Error, Result};

#[derive(Debug, Clone, Copy)]
pub enum VhdFormat {
    Vhd,
    Vhdx,
}

impl VhdFormat {
    pub fn extension(&self) -> &str {
        match self {
            VhdFormat::Vhd => "vhd",
            VhdFormat::Vhdx => "vhdx",
        }
    }
}

pub fn create_vhd(path: &Path, size_gb: u32, format: VhdFormat) -> Result<()> {
    if path.exists() {
        return Err(Error::VhdExists(path.to_path_buf()));
    }

    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }

    let size_mb = size_gb as u64 * 1024;
    let vhd_type = match format {
        VhdFormat::Vhdx => "Dynamic",
        VhdFormat::Vhd => "Fixed",
    };

    let script = format!(
        "New-VHD -Path '{}' -SizeBytes {}MB -{}",
        path.to_string_lossy(),
        size_mb,
        vhd_type
    );
    let output = Command::new("powershell")
        .args(["-NoProfile", "-Command", &script])
        .output()?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Vhd(format!("create VHD failed: {stderr}")));
    }

    Ok(())
}

pub fn mount_vhd(path: &Path) -> Result<String> {
    let script = format!(
        "Mount-VHD -Path '{}' -Passthru | Get-Disk | Get-Partition | Where-Object {{ $_.Type -eq 'Basic' }} | Select-Object -ExpandProperty DriveLetter",
        path.to_string_lossy()
    );
    let output = Command::new("powershell")
        .args(["-NoProfile", "-Command", &script])
        .output()?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Vhd(format!("mount VHD failed: {stderr}")));
    }

    let drive = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if drive.is_empty() {
        return Err(Error::Vhd("mount returned no drive letter".into()));
    }
    Ok(drive)
}

pub fn init_vhd_disk(path: &Path) -> Result<String> {
    let script = format!(
        r#"
$vhd = Mount-VHD -Path '{}' -Passthru
$disk = $vhd | Get-Disk
Initialize-Disk -Number $disk.Number -PartitionStyle MBR
$part = New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter
Format-Volume -Partition $part -FileSystem NTFS -NewFileSystemLabel 'WuBoot' -Confirm:$false
$part.DriveLetter
"#,
        path.to_string_lossy()
    );
    let output = Command::new("powershell")
        .args(["-NoProfile", "-Command", &script])
        .output()?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Vhd(format!("init VHD disk failed: {stderr}")));
    }

    let drive = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if drive.is_empty() {
        return Err(Error::Vhd("init returned no drive letter".into()));
    }
    Ok(drive)
}

pub fn init_vhd_disk_fat32(path: &Path) -> Result<String> {
    let script = format!(
        r#"
$vhd = Mount-VHD -Path '{}' -Passthru
$disk = $vhd | Get-Disk
Initialize-Disk -Number $disk.Number -PartitionStyle MBR
$part = New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter
Format-Volume -Partition $part -FileSystem FAT32 -NewFileSystemLabel 'WuBoot' -Confirm:$false
$part.DriveLetter
"#,
        path.to_string_lossy()
    );
    let output = Command::new("powershell")
        .args(["-NoProfile", "-Command", &script])
        .output()?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(Error::Vhd(format!("init VHD disk (FAT32) failed: {stderr}")));
    }

    let drive = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if drive.is_empty() {
        return Err(Error::Vhd("init returned no drive letter".into()));
    }
    Ok(drive)
}

pub fn dismount_vhd(path: &Path) -> Result<()> {
    let script = format!("Dismount-VHD -Path '{}'", path.to_string_lossy());
    Command::new("powershell")
        .args(["-NoProfile", "-Command", &script])
        .output()?;
    Ok(())
}
