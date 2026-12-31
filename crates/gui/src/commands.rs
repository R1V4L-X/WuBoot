use serde::Serialize;
use std::path::PathBuf;

#[derive(Serialize)]
pub struct SystemInfo {
    pub firmware: String,
    pub secure_boot: bool,
    pub bitlocker_active: bool,
    pub os_version: String,
    pub architecture: String,
}

#[derive(Serialize)]
pub struct IsoInfo {
    pub path: String,
    pub editions: Vec<String>,
    pub architecture: String,
    pub build_number: String,
    pub size_bytes: u64,
}

#[derive(Serialize)]
pub struct DiskSpace {
    pub drive: String,
    pub free_bytes: u64,
    pub total_bytes: u64,
}

#[derive(Serialize)]
pub struct InstallProgress {
    pub stage: String,
    pub percent: u32,
    pub message: String,
}

#[tauri::command]
pub fn get_version() -> String {
    wuboot_core::version().to_string()
}

#[tauri::command]
pub async fn browse_iso(app: tauri::AppHandle) -> Result<Option<String>, String> {
    use tauri_plugin_dialog::DialogExt;

    let file = app
        .dialog()
        .file()
        .add_filter("Windows ISO", &["iso"])
        .set_title("Select Windows ISO")
        .blocking_pick_file();

    Ok(file.map(|f| f.to_string()))
}

#[tauri::command]
pub async fn read_iso_info(path: String) -> Result<IsoInfo, String> {
    let p = PathBuf::from(&path);
    if !p.exists() {
        return Err("ISO file not found".into());
    }

    let metadata = std::fs::metadata(&p).map_err(|e| e.to_string())?;

    // Stub: real implementation will mount ISO and read install.wim/install.esd
    Ok(IsoInfo {
        path,
        editions: vec![
            "Windows 11 Pro".into(),
            "Windows 11 Home".into(),
            "Windows 11 Education".into(),
        ],
        architecture: "x64".into(),
        build_number: "22621".into(),
        size_bytes: metadata.len(),
    })
}

#[tauri::command]
pub async fn browse_vhd_location(app: tauri::AppHandle) -> Result<Option<String>, String> {
    use tauri_plugin_dialog::DialogExt;

    let file = app
        .dialog()
        .file()
        .add_filter("Virtual Hard Disk", &["vhdx", "vhd"])
        .set_title("Choose VHD save location")
        .blocking_pick_file();

    match file {
        Some(f) => Ok(Some(f.to_string())),
        None => {
            // Default location
            let mut default = dirs_next().unwrap_or_else(|| PathBuf::from("C:\\"));
            default.push("WuBoot");
            default.push("windows.vhdx");
            Ok(Some(default.to_string_lossy().to_string()))
        }
    }
}

fn dirs_next() -> Option<PathBuf> {
    std::env::var_os("USERPROFILE").map(PathBuf::from)
}

#[tauri::command]
pub fn get_system_info() -> Result<SystemInfo, String> {
    // Stub: real implementation will call wuboot-core detection
    Ok(SystemInfo {
        firmware: detect_firmware(),
        secure_boot: detect_secure_boot(),
        bitlocker_active: false,
        os_version: detect_os_version(),
        architecture: std::env::consts::ARCH.to_string(),
    })
}

#[tauri::command]
pub fn get_disk_space(path: String) -> Result<DiskSpace, String> {
    let drive = if path.len() >= 2 && path.as_bytes()[1] == b':' {
        format!("{}:\\", &path[..1])
    } else {
        "C:\\".to_string()
    };

    // Use GetDiskFreeSpaceExW on Windows
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        let wide: Vec<u16> = std::ffi::OsStr::new(&drive)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();

        let mut free: u64 = 0;
        let mut total: u64 = 0;
        let mut _total_free: u64 = 0;

        let ok = unsafe {
            windows_sys_get_disk_free(wide.as_ptr(), &mut free, &mut total, &mut _total_free)
        };
        if ok == 0 {
            return Err("Failed to query disk space".into());
        }
        Ok(DiskSpace {
            drive,
            free_bytes: free,
            total_bytes: total,
        })
    }
    #[cfg(not(windows))]
    {
        Ok(DiskSpace {
            drive,
            free_bytes: 100_000_000_000,
            total_bytes: 500_000_000_000,
        })
    }
}

#[cfg(windows)]
unsafe fn windows_sys_get_disk_free(
    path: *const u16,
    free_available: *mut u64,
    total: *mut u64,
    total_free: *mut u64,
) -> i32 {
    #[link(name = "kernel32")]
    extern "system" {
        fn GetDiskFreeSpaceExW(
            lpDirectoryName: *const u16,
            lpFreeBytesAvailableToCaller: *mut u64,
            lpTotalNumberOfBytes: *mut u64,
            lpTotalNumberOfFreeBytes: *mut u64,
        ) -> i32;
    }
    GetDiskFreeSpaceExW(path, free_available, total, total_free)
}

#[tauri::command]
pub async fn start_install(
    _app: tauri::AppHandle,
    iso_path: String,
    edition: String,
    vhd_path: String,
    vhd_size_gb: u32,
) -> Result<String, String> {
    // Stub: real implementation will call wuboot-image and wuboot-boot crates
    // For now, validate inputs and return success
    if iso_path.is_empty() {
        return Err("No ISO selected".into());
    }
    if edition.is_empty() {
        return Err("No edition selected".into());
    }
    if vhd_path.is_empty() {
        return Err("No VHD location selected".into());
    }
    if vhd_size_gb < 20 {
        return Err("VHD must be at least 20 GB".into());
    }

    // Log the planned operation (no actual disk modification yet)
    Ok(format!(
        "Install planned: {} ({}) -> {} ({}GB)",
        iso_path, edition, vhd_path, vhd_size_gb
    ))
}

fn detect_firmware() -> String {
    #[cfg(windows)]
    {
        // Check if EFI system partition exists as a heuristic
        let output = std::process::Command::new("bcdedit")
            .arg("/enum")
            .arg("firmware")
            .output();
        match output {
            Ok(o) if o.status.success() => "UEFI".to_string(),
            _ => "BIOS/Legacy".to_string(),
        }
    }
    #[cfg(not(windows))]
    {
        "Unknown".to_string()
    }
}

fn detect_secure_boot() -> bool {
    #[cfg(windows)]
    {
        let output = std::process::Command::new("powershell")
            .args(["-NoProfile", "-Command", "Confirm-SecureBootUEFI"])
            .output();
        match output {
            Ok(o) => {
                let stdout = String::from_utf8_lossy(&o.stdout);
                stdout.trim().eq_ignore_ascii_case("true")
            }
            Err(_) => false,
        }
    }
    #[cfg(not(windows))]
    {
        false
    }
}

fn detect_os_version() -> String {
    #[cfg(windows)]
    {
        let output = std::process::Command::new("cmd")
            .args(["/c", "ver"])
            .output();
        match output {
            Ok(o) => String::from_utf8_lossy(&o.stdout).trim().to_string(),
            Err(_) => "Unknown".to_string(),
        }
    }
    #[cfg(not(windows))]
    {
        "Non-Windows".to_string()
    }
}
