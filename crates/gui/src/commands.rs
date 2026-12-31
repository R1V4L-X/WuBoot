use serde::Serialize;
use std::path::PathBuf;

use wuboot_boot::{BootBackend, Grub4dosBackend, GuestInfo, InstallConfig, select_backend};
use wuboot_core::{Journal, SystemInfo};
use wuboot_image::{MountedIso, VhdFormat, create_vhd};

#[derive(Serialize)]
pub struct SystemInfoResponse {
    pub firmware: String,
    pub secure_boot: bool,
    pub bitlocker_active: bool,
    pub bitlocker_volumes: Vec<String>,
    pub os_version: String,
    pub architecture: String,
}

#[derive(Serialize)]
pub struct IsoInfoResponse {
    pub path: String,
    pub editions: Vec<EditionResponse>,
    pub architecture: String,
    pub size_bytes: u64,
}

#[derive(Serialize)]
pub struct EditionResponse {
    pub index: u32,
    pub name: String,
    pub description: String,
    pub size_bytes: u64,
    pub version_major: u32,
}

#[derive(Serialize)]
pub struct DiskSpace {
    pub drive: String,
    pub free_bytes: u64,
    pub total_bytes: u64,
}

#[derive(Serialize)]
pub struct InstallationResponse {
    pub id: String,
    pub label: String,
    pub edition: String,
    pub vhd_path: String,
    pub method: String,
    pub created: String,
}

#[tauri::command]
pub fn get_version() -> String {
    wuboot_core::version().to_string()
}

#[tauri::command]
pub fn get_system_info() -> Result<SystemInfoResponse, String> {
    let info = SystemInfo::detect().map_err(|e| e.to_string())?;

    Ok(SystemInfoResponse {
        firmware: info.firmware.to_string(),
        secure_boot: info.secure_boot,
        bitlocker_active: !info.bitlocker_volumes.is_empty(),
        bitlocker_volumes: info.bitlocker_volumes.clone(),
        os_version: info.os_version,
        architecture: info.arch.to_string(),
    })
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
pub async fn read_iso_info(path: String) -> Result<IsoInfoResponse, String> {
    let p = PathBuf::from(&path);
    let metadata = std::fs::metadata(&p).map_err(|e| e.to_string())?;

    let iso = MountedIso::mount(&p).map_err(|e| e.to_string())?;
    let editions = iso.list_editions().map_err(|e| e.to_string())?;

    let arch = editions
        .first()
        .map(|_| "x64".to_string())
        .unwrap_or_default();

    let response = IsoInfoResponse {
        path,
        editions: editions
            .into_iter()
            .map(|e| EditionResponse {
                index: e.index,
                name: e.name,
                description: e.description,
                size_bytes: e.size_bytes,
                version_major: e.version_major,
            })
            .collect(),
        architecture: arch,
        size_bytes: metadata.len(),
    };

    Ok(response)
}

#[tauri::command]
pub async fn browse_vhd_location(app: tauri::AppHandle) -> Result<Option<String>, String> {
    use tauri_plugin_dialog::DialogExt;

    let file = app
        .dialog()
        .file()
        .add_filter("Virtual Hard Disk", &["vhdx", "vhd"])
        .set_title("Choose VHD save location")
        .set_file_name("windows.vhdx")
        .blocking_save_file();

    Ok(file.map(|f| f.to_string()))
}

#[tauri::command]
pub fn get_disk_space(path: String) -> Result<DiskSpace, String> {
    let drive = if path.len() >= 2 && path.as_bytes()[1] == b':' {
        format!("{}:\\", &path[..1])
    } else {
        "C:\\".to_string()
    };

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
    app: tauri::AppHandle,
    iso_path: String,
    edition_index: u32,
    vhd_path: String,
    vhd_size_gb: u32,
    label: String,
) -> Result<String, String> {
    use tauri::Emitter;

    let emit = |stage: &str, pct: u32, msg: &str| {
        let _ = app.emit("install-progress", serde_json::json!({
            "stage": stage,
            "percent": pct,
            "message": msg,
        }));
    };

    if !wuboot_core::system::is_elevated() {
        return Err("WuBoot requires administrator privileges".into());
    }

    let system = SystemInfo::detect().map_err(|e| e.to_string())?;

    // Mount ISO
    emit("iso", 5, "Mounting Windows ISO...");
    let iso = MountedIso::mount(&PathBuf::from(&iso_path)).map_err(|e| e.to_string())?;
    let editions = iso.list_editions().map_err(|e| e.to_string())?;

    let edition = editions
        .iter()
        .find(|e| e.index == edition_index)
        .ok_or_else(|| format!("Edition index {} not found", edition_index))?;

    let guest = GuestInfo {
        edition_name: edition.name.clone(),
        version_major: edition.version_major,
        arch: system.arch,
    };

    // Probe compatibility — auto-select grub4dos for Win7 Home/Pro, Vista
    let backend = select_backend(&system, &guest);
    let probe = backend.probe(&system, &guest);
    if !probe.can_install {
        return Err(probe.reason.unwrap_or_else(|| "Not supported".into()));
    }

    // grub4dos requires fixed-size VHD to avoid fragmentation errors
    let format = match backend.name() {
        "grub4dos" => VhdFormat::Vhd,
        _ if edition.version_major >= 10 => VhdFormat::Vhdx,
        _ => VhdFormat::Vhd,
    };

    let vhd = PathBuf::from(&vhd_path);

    // Create VHD
    emit("vhd", 15, "Creating virtual hard disk...");
    create_vhd(&vhd, vhd_size_gb, format).map_err(|e| e.to_string())?;

    // Initialize VHD
    // 9x needs FAT32
    emit("init", 25, "Initializing and formatting...");
    let vhd_drive = if iso.iso_type() == wuboot_image::IsoType::Win9x {
        wuboot_image::vhd::init_vhd_disk_fat32(&vhd).map_err(|e| e.to_string())?
    } else {
        wuboot_image::vhd::init_vhd_disk(&vhd).map_err(|e| e.to_string())?
    };

    // Deploy image based on ISO type
    match iso.iso_type() {
        wuboot_image::IsoType::Win9x => {
            emit("apply", 35, "Deploying Windows 9x setup files (experimental)...");
            let setup_path = iso.win9x_setup_path()
                .ok_or_else(|| "No Win9x setup folder found".to_string())?;
            wuboot_image::win9x::deploy_9x(&iso.drive_letter, &setup_path, &vhd_drive)
                .map_err(|e| e.to_string())?;
        }
        wuboot_image::IsoType::Nt5 => {
            emit("apply", 35, "Deploying NT5 setup files...");
            let i386 = iso.i386_path();
            wuboot_image::nt5::deploy_nt5(&i386, &vhd_drive)
                .or_else(|_| {
                    emit("apply", 40, "Falling back to file copy...");
                    wuboot_image::nt5::copy_i386_to_vhd(&i386, &vhd_drive)
                })
                .map_err(|e| e.to_string())?;
        }
        wuboot_image::IsoType::Nt6 => {
            emit("apply", 35, "Applying Windows image (this may take several minutes)...");
            let wim = iso.wim_path();
            wuboot_image::apply_image(&wim, edition.index, &vhd_drive)
                .map_err(|e| e.to_string())?;

            emit("boot", 75, "Setting up boot files...");
            wuboot_image::dism::setup_boot(&vhd_drive).map_err(|e| e.to_string())?;
        }
    }

    // Inject SVBus driver if needed (XP/2000, Win7 Home/Pro, Vista)
    if backend.name() == "grub4dos" {
        emit("svbus", 80, "Injecting SVBus driver...");
        Grub4dosBackend::inject_svbus_if_needed(&vhd_drive, &guest)
            .map_err(|e| e.to_string())?;
    }

    // Dismount VHD
    emit("dismount", 85, "Dismounting VHD...");
    wuboot_image::vhd::dismount_vhd(&vhd).map_err(|e| e.to_string())?;

    // BCD entry
    emit("bcd", 90, "Adding boot menu entry...");
    let install_label = if label.is_empty() {
        format!("WuBoot {}", edition.name)
    } else {
        label
    };

    let config = InstallConfig {
        system: &system,
        guest: &guest,
        vhd_path: &vhd,
        label: &install_label,
    };
    let installation = backend.install(&config).map_err(|e| e.to_string())?;

    // Journal
    emit("journal", 95, "Saving installation record...");
    let mut journal = Journal::load().map_err(|e| e.to_string())?;
    journal
        .add(installation.clone())
        .map_err(|e| e.to_string())?;

    emit("done", 100, "Installation complete!");

    Ok(serde_json::to_string(&InstallationResponse {
        id: installation.id,
        label: installation.label,
        edition: installation.edition,
        vhd_path: installation.vhd_path.to_string_lossy().to_string(),
        method: installation.method.to_string(),
        created: installation.created,
    })
    .unwrap_or_default())
}

#[tauri::command]
pub fn list_installations() -> Result<Vec<InstallationResponse>, String> {
    let journal = Journal::load().map_err(|e| e.to_string())?;

    Ok(journal
        .installations
        .iter()
        .map(|i| InstallationResponse {
            id: i.id.clone(),
            label: i.label.clone(),
            edition: i.edition.clone(),
            vhd_path: i.vhd_path.to_string_lossy().to_string(),
            method: i.method.to_string(),
            created: i.created.clone(),
        })
        .collect())
}

#[tauri::command]
pub fn uninstall(id: String) -> Result<String, String> {
    if !wuboot_core::system::is_elevated() {
        return Err("WuBoot requires administrator privileges".into());
    }

    let mut journal = Journal::load().map_err(|e| e.to_string())?;
    let installation = journal.remove(&id).map_err(|e| e.to_string())?;

    let backend: Box<dyn BootBackend> = match installation.method {
        wuboot_core::BootMethod::Grub4dos
        | wuboot_core::BootMethod::Grub4dosSvbus
        | wuboot_core::BootMethod::Grub4dos9x => Box::new(Grub4dosBackend),
        _ => Box::new(wuboot_boot::NativeBcdBackend),
    };
    backend
        .uninstall(&installation)
        .map_err(|e| e.to_string())?;

    Ok(format!("Removed: {}", installation.label))
}
