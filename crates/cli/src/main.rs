use std::path::PathBuf;
use std::process;

use clap::{Parser, Subcommand};

use wuboot_boot::{BootBackend, Grub4dosBackend, GuestInfo, InstallConfig, select_backend};
use wuboot_core::{Journal, SystemInfo};
use wuboot_image::{MountedIso, VhdFormat, create_vhd};

#[derive(Parser)]
#[command(name = "wuboot", version, about = "Install Windows into a file — no repartitioning needed")]
struct Cli {
    #[command(subcommand)]
    command: Commands,
}

#[derive(Subcommand)]
enum Commands {
    /// Show system info and what WuBoot can do
    Probe,

    /// Install Windows from an ISO into a VHD file
    Install {
        /// Path to Windows ISO
        iso: PathBuf,

        /// Edition index (from `wuboot probe` or DISM)
        #[arg(short, long, default_value = "1")]
        edition: u32,

        /// VHD size in GB
        #[arg(short, long, default_value = "64")]
        size: u32,

        /// Where to create the VHD file
        #[arg(short, long, default_value = "C:\\WuBoot\\windows.vhdx")]
        path: PathBuf,

        /// Boot menu label
        #[arg(short, long, default_value = "WuBoot Windows")]
        label: String,
    },

    /// List WuBoot installations
    List,

    /// Remove a WuBoot installation
    Uninstall {
        /// Installation ID (from `wuboot list`)
        id: String,
    },
}

fn main() {
    let cli = Cli::parse();

    if !wuboot_core::system::is_elevated() {
        eprintln!("Error: WuBoot requires administrator privileges.");
        eprintln!("Run this command from an elevated (Admin) terminal.");
        process::exit(1);
    }

    let result = match cli.command {
        Commands::Probe => cmd_probe(),
        Commands::Install {
            iso,
            edition,
            size,
            path,
            label,
        } => cmd_install(iso, edition, size, path, label),
        Commands::List => cmd_list(),
        Commands::Uninstall { id } => cmd_uninstall(id),
    };

    if let Err(e) = result {
        eprintln!("Error: {e}");
        process::exit(1);
    }
}

fn cmd_probe() -> wuboot_core::Result<()> {
    let system = SystemInfo::detect()?;

    println!("=== WuBoot System Probe ===");
    println!("Firmware:     {}", system.firmware);
    println!("Architecture: {}", system.arch);
    println!("Secure Boot:  {}", if system.secure_boot { "On" } else { "Off" });
    println!("OS Version:   {}", system.os_version);

    if system.bitlocker_volumes.is_empty() {
        println!("BitLocker:    Not active");
    } else {
        println!(
            "BitLocker:    Active on {}",
            system.bitlocker_volumes.join(", ")
        );
    }

    println!();
    println!("Supported install methods:");
    println!("  - Win 8/8.1/10/11:          Native VHDX boot");
    println!("  - Win 7 Ultimate/Enterprise: Native VHD boot");
    println!("  - Win 7 Home/Pro, Vista:     grub4dos + SVBus");
    println!("  - XP/2000/2003:               grub4dos + SVBus");
    println!("  - 9x (95/98/ME), NT4:         grub4dos (experimental)");

    Ok(())
}

fn cmd_install(
    iso: PathBuf,
    edition_index: u32,
    size_gb: u32,
    vhd_path: PathBuf,
    label: String,
) -> wuboot_core::Result<()> {
    let system = SystemInfo::detect()?;

    // Check free space
    let drive = vhd_path
        .to_string_lossy()
        .chars()
        .next()
        .unwrap_or('C')
        .to_string();
    let free = wuboot_core::system::get_free_space_gb(&drive)?;
    if free < size_gb as u64 {
        return Err(wuboot_core::Error::InsufficientSpace {
            drive,
            need_gb: size_gb as u64,
            free_gb: free,
        });
    }

    // Mount ISO and read editions
    println!("Mounting ISO...");
    let iso_mounted = MountedIso::mount(&iso)?;
    let editions = iso_mounted.list_editions()?;

    let edition = editions
        .iter()
        .find(|e| e.index == edition_index)
        .ok_or(wuboot_core::Error::EditionNotFound(edition_index))?;

    println!("Edition: {} (index {})", edition.name, edition.index);

    // Check compatibility
    let guest = GuestInfo {
        edition_name: edition.name.clone(),
        version_major: edition.version_major,
        arch: system.arch,
    };

    let backend = select_backend(&system, &guest);
    let probe = backend.probe(&system, &guest);

    if !probe.can_install {
        if let Some(reason) = &probe.reason {
            eprintln!("Cannot install: {reason}");
        }
        return Ok(());
    }

    for warning in &probe.warnings {
        println!("WARNING: {warning}");
    }

    println!("Boot method: {}", probe.method);

    // grub4dos requires fixed-size VHD to avoid fragmentation
    let format = match backend.name() {
        "grub4dos" => VhdFormat::Vhd,
        _ if edition.version_major >= 10 => VhdFormat::Vhdx,
        _ => VhdFormat::Vhd,
    };

    // Create VHD
    println!("Creating {} ({size_gb} GB)...", vhd_path.display());
    create_vhd(&vhd_path, size_gb, format)?;

    // Initialize and mount VHD — 9x needs FAT32
    println!("Initializing virtual disk...");
    let vhd_drive = if iso_mounted.iso_type() == wuboot_image::IsoType::Win9x {
        wuboot_image::vhd::init_vhd_disk_fat32(&vhd_path)?
    } else {
        wuboot_image::vhd::init_vhd_disk(&vhd_path)?
    };

    // Deploy image based on ISO type
    match iso_mounted.iso_type() {
        wuboot_image::IsoType::Win9x => {
            println!("Deploying Windows 9x setup files (experimental)...");
            let setup_path = iso_mounted.win9x_setup_path()
                .ok_or(wuboot_core::Error::NoEditions)?;
            wuboot_image::win9x::deploy_9x(&iso_mounted.drive_letter, &setup_path, &vhd_drive)?;
            println!("9x setup prepared. First boot will run Windows Setup.");
        }
        wuboot_image::IsoType::Nt5 => {
            println!("Deploying NT5 setup files...");
            let i386 = iso_mounted.i386_path();
            wuboot_image::nt5::deploy_nt5(&i386, &vhd_drive)
                .or_else(|_| {
                    println!("winnt32 failed, falling back to file copy...");
                    wuboot_image::nt5::copy_i386_to_vhd(&i386, &vhd_drive)
                })?;
            println!("Setup prepared. First boot will run Windows Setup.");
        }
        wuboot_image::IsoType::Nt6 => {
            println!("Applying Windows image (this may take several minutes)...");
            let wim = iso_mounted.wim_path();
            wuboot_image::apply_image(&wim, edition.index, &vhd_drive)?;

            println!("Setting up boot files...");
            wuboot_image::dism::setup_boot(&vhd_drive)?;
        }
    }

    // Inject SVBus driver if needed (XP/2000, Win7 Home/Pro, Vista)
    if backend.name() == "grub4dos" {
        Grub4dosBackend::inject_svbus_if_needed(&vhd_drive, &guest)?;
    }

    // Dismount VHD before BCD changes
    println!("Dismounting VHD...");
    wuboot_image::vhd::dismount_vhd(&vhd_path)?;

    // Create boot entry
    println!("Adding boot menu entry...");
    let config = InstallConfig {
        system: &system,
        guest: &guest,
        vhd_path: &vhd_path,
        label: &label,
    };
    let installation = backend.install(&config)?;

    // Save to journal
    let mut journal = Journal::load()?;
    journal.add(installation.clone())?;

    println!();
    println!("Installation complete!");
    println!("  ID:    {}", installation.id);
    println!("  Label: {}", installation.label);
    println!("  VHD:   {}", installation.vhd_path.display());
    println!("  BCD:   {}", installation.bcd_id);
    println!();
    println!("Restart your PC to see '{}' in the boot menu.", label);

    Ok(())
}

fn cmd_list() -> wuboot_core::Result<()> {
    let journal = Journal::load()?;

    if journal.installations.is_empty() {
        println!("No WuBoot installations found.");
        return Ok(());
    }

    println!("=== WuBoot Installations ===");
    for inst in &journal.installations {
        println!();
        println!("  ID:      {}", inst.id);
        println!("  Label:   {}", inst.label);
        println!("  Edition: {}", inst.edition);
        println!("  VHD:     {}", inst.vhd_path.display());
        println!("  Method:  {}", inst.method);
        println!("  Created: {}", inst.created);
    }

    Ok(())
}

fn cmd_uninstall(id: String) -> wuboot_core::Result<()> {
    let mut journal = Journal::load()?;

    let installation = journal
        .find(&id)
        .ok_or_else(|| wuboot_core::Error::InstallationNotFound(id.clone()))?
        .clone();

    println!("Removing installation: {} ({})", installation.label, installation.id);

    let backend: Box<dyn BootBackend> = match installation.method {
        wuboot_core::BootMethod::Grub4dos
        | wuboot_core::BootMethod::Grub4dosSvbus
        | wuboot_core::BootMethod::Grub4dos9x => Box::new(Grub4dosBackend),
        _ => Box::new(wuboot_boot::NativeBcdBackend),
    };
    backend.uninstall(&installation)?;

    journal.remove(&id)?;

    println!("Uninstalled successfully.");
    println!("  Removed BCD entry: {}", installation.bcd_id);
    println!("  Deleted VHD: {}", installation.vhd_path.display());

    Ok(())
}
