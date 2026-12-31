use serde::{Deserialize, Serialize};
use std::path::PathBuf;

use wuboot_boot::{BootBackend, Grub4dosBackend, GuestInfo, InstallConfig, select_backend};
use wuboot_core::{Journal, SystemInfo};
use wuboot_image::{MountedIso, VhdFormat, create_vhd};

#[derive(Serialize)]
pub struct IpcResponse {
    pub ok: bool,
    pub data: serde_json::Value,
    pub error: Option<String>,
}

fn ok(data: impl Serialize) -> IpcResponse {
    IpcResponse {
        ok: true,
        data: serde_json::to_value(data).unwrap_or_default(),
        error: None,
    }
}

fn err(msg: String) -> IpcResponse {
    IpcResponse {
        ok: false,
        data: serde_json::Value::Null,
        error: Some(msg),
    }
}

#[derive(Deserialize)]
struct IpcRequest {
    cmd: String,
    #[serde(default)]
    args: serde_json::Value,
}

pub fn handle_ipc(body: &str) -> IpcResponse {
    let req: IpcRequest = match serde_json::from_str(body) {
        Ok(r) => r,
        Err(e) => return err(format!("Invalid IPC request: {e}")),
    };

    match req.cmd.as_str() {
        "get_version" => get_version(),
        "get_system_info" => get_system_info(),
        "browse_iso" => browse_iso(),
        "read_iso_info" => {
            let path = req.args["path"].as_str().unwrap_or_default().to_string();
            read_iso_info(path)
        }
        "browse_vhd_location" => browse_vhd_location(),
        "get_disk_space" => {
            let path = req.args["path"].as_str().unwrap_or_default().to_string();
            get_disk_space(path)
        }
        "start_install" => {
            let iso_path = req.args["isoPath"].as_str().unwrap_or_default().to_string();
            let edition_index = req.args["editionIndex"].as_u64().unwrap_or(1) as u32;
            let vhd_path = req.args["vhdPath"].as_str().unwrap_or_default().to_string();
            let vhd_size_gb = req.args["vhdSizeGb"].as_u64().unwrap_or(64) as u32;
            let label = req.args["label"].as_str().unwrap_or_default().to_string();
            start_install(iso_path, edition_index, vhd_path, vhd_size_gb, label)
        }
        "list_installations" => list_installations(),
        "uninstall" => {
            let id = req.args["id"].as_str().unwrap_or_default().to_string();
            uninstall(id)
        }
        _ => err(format!("Unknown command: {}", req.cmd)),
    }
}

fn get_version() -> IpcResponse {
    ok(wuboot_core::version())
}

fn get_system_info() -> IpcResponse {
    match SystemInfo::detect() {
        Ok(info) => ok(serde_json::json!({
            "firmware": info.firmware.to_string(),
            "secure_boot": info.secure_boot,
            "bitlocker_active": !info.bitlocker_volumes.is_empty(),
            "bitlocker_volumes": info.bitlocker_volumes,
            "os_version": info.os_version,
            "architecture": info.arch.to_string(),
        })),
        Err(e) => err(e.to_string()),
    }
}

fn browse_iso() -> IpcResponse {
    #[cfg(windows)]
    {
        use std::ptr;
        use std::ffi::OsString;
        use std::os::windows::ffi::OsStringExt;

        unsafe {
            let _ = CoInitializeEx(ptr::null_mut(), 0);

            let mut ofn: OPENFILENAMEW = std::mem::zeroed();
            let mut buf = [0u16; 260];

            let filter: Vec<u16> = "Windows ISO\0*.iso\0All Files\0*.*\0\0"
                .encode_utf16()
                .collect();
            let title: Vec<u16> = "Select Windows ISO\0".encode_utf16().collect();

            ofn.lStructSize = std::mem::size_of::<OPENFILENAMEW>() as u32;
            ofn.lpstrFilter = filter.as_ptr();
            ofn.lpstrFile = buf.as_mut_ptr();
            ofn.nMaxFile = buf.len() as u32;
            ofn.lpstrTitle = title.as_ptr();
            ofn.Flags = 0x00000800 | 0x00001000; // OFN_PATHMUSTEXIST | OFN_FILEMUSTEXIST

            if GetOpenFileNameW(&mut ofn) != 0 {
                let len = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
                let path = OsString::from_wide(&buf[..len]);
                ok(path.to_string_lossy().to_string())
            } else {
                ok(serde_json::Value::Null)
            }
        }
    }
    #[cfg(not(windows))]
    {
        ok(serde_json::Value::Null)
    }
}

fn browse_vhd_location() -> IpcResponse {
    #[cfg(windows)]
    {
        use std::ptr;
        use std::ffi::OsString;
        use std::os::windows::ffi::OsStringExt;

        unsafe {
            let _ = CoInitializeEx(ptr::null_mut(), 0);

            let mut ofn: OPENFILENAMEW = std::mem::zeroed();
            let mut buf = [0u16; 260];

            let default_name: Vec<u16> = "windows.vhdx\0".encode_utf16().collect();
            let filter: Vec<u16> = "Virtual Hard Disk\0*.vhdx;*.vhd\0All Files\0*.*\0\0"
                .encode_utf16()
                .collect();
            let title: Vec<u16> = "Choose VHD save location\0".encode_utf16().collect();

            for (i, &ch) in default_name.iter().enumerate() {
                if i < buf.len() {
                    buf[i] = ch;
                }
            }

            ofn.lStructSize = std::mem::size_of::<OPENFILENAMEW>() as u32;
            ofn.lpstrFilter = filter.as_ptr();
            ofn.lpstrFile = buf.as_mut_ptr();
            ofn.nMaxFile = buf.len() as u32;
            ofn.lpstrTitle = title.as_ptr();
            ofn.Flags = 0x00000002; // OFN_OVERWRITEPROMPT

            if GetSaveFileNameW(&mut ofn) != 0 {
                let len = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
                let path = OsString::from_wide(&buf[..len]);
                ok(path.to_string_lossy().to_string())
            } else {
                ok(serde_json::Value::Null)
            }
        }
    }
    #[cfg(not(windows))]
    {
        ok(serde_json::Value::Null)
    }
}

#[cfg(windows)]
#[repr(C)]
#[allow(non_snake_case)]
struct OPENFILENAMEW {
    lStructSize: u32,
    hwndOwner: *mut std::ffi::c_void,
    hInstance: *mut std::ffi::c_void,
    lpstrFilter: *const u16,
    lpstrCustomFilter: *mut u16,
    nMaxCustFilter: u32,
    nFilterIndex: u32,
    lpstrFile: *mut u16,
    nMaxFile: u32,
    lpstrFileTitle: *mut u16,
    nMaxFileTitle: u32,
    lpstrInitialDir: *const u16,
    lpstrTitle: *const u16,
    Flags: u32,
    nFileOffset: u16,
    nFileExtension: u16,
    lpstrDefExt: *const u16,
    lCustData: isize,
    lpfnHook: *mut std::ffi::c_void,
    lpTemplateName: *const u16,
    pvReserved: *mut std::ffi::c_void,
    dwReserved: u32,
    FlagsEx: u32,
}

#[cfg(windows)]
#[link(name = "comdlg32")]
extern "system" {
    fn GetOpenFileNameW(lpofn: *mut OPENFILENAMEW) -> i32;
    fn GetSaveFileNameW(lpofn: *mut OPENFILENAMEW) -> i32;
}

#[cfg(windows)]
#[link(name = "ole32")]
extern "system" {
    fn CoInitializeEx(pvReserved: *mut std::ffi::c_void, dwCoInit: u32) -> i32;
}

fn read_iso_info(path: String) -> IpcResponse {
    let p = PathBuf::from(&path);
    let metadata = match std::fs::metadata(&p) {
        Ok(m) => m,
        Err(e) => return err(e.to_string()),
    };

    let iso = match MountedIso::mount(&p) {
        Ok(i) => i,
        Err(e) => return err(e.to_string()),
    };

    let editions = match iso.list_editions() {
        Ok(e) => e,
        Err(e) => return err(e.to_string()),
    };

    let arch = editions
        .first()
        .map(|_| "x64".to_string())
        .unwrap_or_default();

    ok(serde_json::json!({
        "path": path,
        "editions": editions.iter().map(|e| serde_json::json!({
            "index": e.index,
            "name": e.name,
            "description": e.description,
            "size_bytes": e.size_bytes,
            "version_major": e.version_major,
        })).collect::<Vec<_>>(),
        "architecture": arch,
        "size_bytes": metadata.len(),
    }))
}

fn get_disk_space(path: String) -> IpcResponse {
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

        let result = unsafe {
            GetDiskFreeSpaceExW(wide.as_ptr(), &mut free, &mut total, &mut _total_free)
        };
        if result == 0 {
            return err("Failed to query disk space".into());
        }
        ok(serde_json::json!({
            "drive": drive,
            "free_bytes": free,
            "total_bytes": total,
        }))
    }
    #[cfg(not(windows))]
    {
        ok(serde_json::json!({
            "drive": drive,
            "free_bytes": 100_000_000_000u64,
            "total_bytes": 500_000_000_000u64,
        }))
    }
}

#[cfg(windows)]
#[link(name = "kernel32")]
extern "system" {
    fn GetDiskFreeSpaceExW(
        lpDirectoryName: *const u16,
        lpFreeBytesAvailableToCaller: *mut u64,
        lpTotalNumberOfBytes: *mut u64,
        lpTotalNumberOfFreeBytes: *mut u64,
    ) -> i32;
}

fn start_install(
    iso_path: String,
    edition_index: u32,
    vhd_path: String,
    vhd_size_gb: u32,
    label: String,
) -> IpcResponse {
    if !wuboot_core::system::is_elevated() {
        return err("WuBoot requires administrator privileges".into());
    }

    let system = match SystemInfo::detect() {
        Ok(s) => s,
        Err(e) => return err(e.to_string()),
    };

    let iso = match MountedIso::mount(&PathBuf::from(&iso_path)) {
        Ok(i) => i,
        Err(e) => return err(e.to_string()),
    };

    let editions = match iso.list_editions() {
        Ok(e) => e,
        Err(e) => return err(e.to_string()),
    };

    let edition = match editions.iter().find(|e| e.index == edition_index) {
        Some(e) => e,
        None => return err(format!("Edition index {edition_index} not found")),
    };

    let guest = GuestInfo {
        edition_name: edition.name.clone(),
        version_major: edition.version_major,
        arch: system.arch,
    };

    let backend = select_backend(&system, &guest);
    let probe = backend.probe(&system, &guest);
    if !probe.can_install {
        return err(probe.reason.unwrap_or_else(|| "Not supported".into()));
    }

    let format = match backend.name() {
        "grub4dos" => VhdFormat::Vhd,
        _ if edition.version_major >= 10 => VhdFormat::Vhdx,
        _ => VhdFormat::Vhd,
    };

    let vhd = PathBuf::from(&vhd_path);

    if let Err(e) = create_vhd(&vhd, vhd_size_gb, format) {
        return err(e.to_string());
    }

    let vhd_drive = if iso.iso_type() == wuboot_image::IsoType::Win9x {
        match wuboot_image::vhd::init_vhd_disk_fat32(&vhd) {
            Ok(d) => d,
            Err(e) => return err(e.to_string()),
        }
    } else {
        match wuboot_image::vhd::init_vhd_disk(&vhd) {
            Ok(d) => d,
            Err(e) => return err(e.to_string()),
        }
    };

    let deploy_result = match iso.iso_type() {
        wuboot_image::IsoType::Win9x => {
            let setup_path = match iso.win9x_setup_path() {
                Some(p) => p,
                None => return err("No Win9x setup folder found".into()),
            };
            wuboot_image::win9x::deploy_9x(&iso.drive_letter, &setup_path, &vhd_drive)
        }
        wuboot_image::IsoType::Nt5 => {
            let i386 = iso.i386_path();
            wuboot_image::nt5::deploy_nt5(&i386, &vhd_drive)
                .or_else(|_| wuboot_image::nt5::copy_i386_to_vhd(&i386, &vhd_drive))
        }
        wuboot_image::IsoType::Nt6 => {
            let wim = iso.wim_path();
            wuboot_image::apply_image(&wim, edition.index, &vhd_drive)
                .and_then(|_| wuboot_image::dism::setup_boot(&vhd_drive))
        }
    };

    if let Err(e) = deploy_result {
        let _ = wuboot_image::vhd::dismount_vhd(&vhd);
        return err(e.to_string());
    }

    if backend.name() == "grub4dos" {
        if let Err(e) = Grub4dosBackend::inject_svbus_if_needed(&vhd_drive, &guest) {
            let _ = wuboot_image::vhd::dismount_vhd(&vhd);
            return err(e.to_string());
        }
    }

    if let Err(e) = wuboot_image::vhd::dismount_vhd(&vhd) {
        return err(e.to_string());
    }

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

    let installation = match backend.install(&config) {
        Ok(i) => i,
        Err(e) => return err(e.to_string()),
    };

    let mut journal = match Journal::load() {
        Ok(j) => j,
        Err(e) => return err(e.to_string()),
    };

    if let Err(e) = journal.add(installation.clone()) {
        return err(e.to_string());
    }

    ok(serde_json::json!({
        "id": installation.id,
        "label": installation.label,
        "edition": installation.edition,
        "vhd_path": installation.vhd_path.to_string_lossy().to_string(),
        "method": installation.method.to_string(),
        "created": installation.created,
    }))
}

fn list_installations() -> IpcResponse {
    match Journal::load() {
        Ok(journal) => ok(journal
            .installations
            .iter()
            .map(|i| {
                serde_json::json!({
                    "id": i.id,
                    "label": i.label,
                    "edition": i.edition,
                    "vhd_path": i.vhd_path.to_string_lossy().to_string(),
                    "method": i.method.to_string(),
                    "created": i.created,
                })
            })
            .collect::<Vec<_>>()),
        Err(e) => err(e.to_string()),
    }
}

fn uninstall(id: String) -> IpcResponse {
    if !wuboot_core::system::is_elevated() {
        return err("WuBoot requires administrator privileges".into());
    }

    let mut journal = match Journal::load() {
        Ok(j) => j,
        Err(e) => return err(e.to_string()),
    };

    let installation = match journal.remove(&id) {
        Ok(i) => i,
        Err(e) => return err(e.to_string()),
    };

    let backend: Box<dyn BootBackend> = match installation.method {
        wuboot_core::BootMethod::Grub4dos
        | wuboot_core::BootMethod::Grub4dosSvbus
        | wuboot_core::BootMethod::Grub4dos9x => Box::new(Grub4dosBackend),
        _ => Box::new(wuboot_boot::NativeBcdBackend),
    };

    match backend.uninstall(&installation) {
        Ok(_) => ok(format!("Removed: {}", installation.label)),
        Err(e) => err(e.to_string()),
    }
}
