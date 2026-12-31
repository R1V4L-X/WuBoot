#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod commands;

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_shell::init())
        .invoke_handler(tauri::generate_handler![
            commands::get_version,
            commands::browse_iso,
            commands::read_iso_info,
            commands::browse_vhd_location,
            commands::get_system_info,
            commands::get_disk_space,
            commands::start_install,
            commands::list_installations,
            commands::uninstall,
        ])
        .run(tauri::generate_context!())
        .expect("failed to run WuBoot");
}
