# WuBoot — Universal Windows-in-File Installer

Install any version of Windows into a virtual disk file, with a boot menu entry, **no repartitioning**. Uninstall = delete the entry and the file.

> **Status:** Alpha — CLI and GUI functional for Windows 95 through Windows 11. Download from [Releases](https://github.com/R1V4L-X/WuBoot/releases).

## What is this?

WuBoot lets you install a second (or third, or tenth) copy of Windows alongside your current one, stored entirely in a single VHD/VHDX file on your existing partition. No shrinking volumes, no partition table surgery — just a file and a boot entry.

Think [Wubi](https://en.wikipedia.org/wiki/Wubi_(installer)) for the modern era, covering every Windows version from 2000 to 11.

## How it works

There are three separate problems, not one:

1. **Image creation** — getting Windows into a virtual disk file (DISM for Vista+, alternative methods for XP and older).
2. **Boot** — getting the kernel to start from that file (native VHD boot for 7 Ultimate+ and 8+, grub4dos + SVBus for older editions, ReBIOS for legacy BIOS guests on UEFI-only hardware).
3. **Continuity** — after boot, the kernel needs a driver that keeps reading from the file (SVBus for versions without native support).

The right method depends on the combination of **host firmware × guest version × architecture × disk controller**, not just the Windows version. WuBoot detects the combination and either handles it or explains clearly why it can't.

## Version support

| Guest | Method | Format |
|---|---|---|
| Windows 8, 8.1, 10, 11 | Native VHD boot | VHDX |
| Windows 7 Ultimate/Enterprise | Native VHD boot | VHD |
| Windows 7 Home/Pro/Starter | grub4dos + SVBus | Fixed VHD |
| Vista, Server 2008 | grub4dos + SVBus | Fixed VHD |
| 2000, XP, Server 2003 | grub4dos + SVBus | Fixed VHD |
| 95, 98, ME, NT4 | grub4dos (experimental) | Fixed VHD (FAT32) |

UEFI-only PCs with legacy guests: **ReBIOS** (SeaBIOS over a minimal hypervisor).

## Roadmap

| Stage | Content | Status |
|---|---|---|
| 0 | Spike in VMs: validate each boot method with reproducible steps | Done |
| 1 | CLI with probe/install/list/uninstall | Done |
| 2 | GUI (WebView2 via wry) | Done |
| 3 | Windows 7 Home/Pro, Vista (grub4dos + SVBus) | Done |
| 4 | XP, 2000, 2003 (grub4dos + SVBus) | Done |
| 5 | 9x (95/98/ME), NT4 (experimental) | Done |

## Building

Requires [Rust](https://rustup.rs/) (stable) and Windows 10/11 with WebView2 runtime.

```
cargo build --release
```

Produces two binaries in `target/release/`:
- `wuboot.exe` — command-line interface
- `wuboot-gui.exe` — graphical installer wizard (WebView2)

## Project structure

```
crates/
  core/      — host detection, compatibility matrix, journal + rollback
  image/     — ISO/WIM reading, edition listing, VHD/VHDX creation, DISM
  boot/      — backends: native (BCD), grub4dos, rebios
  drivers/   — offline driver injection (SVBus, AHCI, NVMe)
  cli/       — command-line interface
  gui/       — graphical interface (WebView2 via wry)
scripts/
  stage0/    — Hyper-V spike scripts for Stage 0
third-party/ — instructions for obtaining SVBus, grub4dos, ReBIOS
```

## Safety

- **Never** modifies your PC's BCD or disks without explicit confirmation.
- Backs up BCD before any change (`bcdedit /export`).
- Detects BitLocker / device encryption and warns before boot changes.
- All operations are reversible and journaled; a failure mid-way triggers rollback.
- First runs are always in Hyper-V VMs, never on the host PC.

## Credits and attribution

**Original author and concept:** Valentin Rizea ([R1V4L-X](https://github.com/R1V4L-X))

This project builds on the work of several open-source projects (see [NOTICE](NOTICE) for full details):

- **[grub4dos](https://github.com/chenall/grub4dos)** (GPLv2) — boot loader for legacy Windows
- **[SVBus](https://github.com/grub4dos/svbus)** (GPLv3) — virtual SCSI bus driver for VHD boot
- **[ReBIOS](https://github.com/ReBIOS-Project/ReBIOS)** (GPL-2.0) — legacy BIOS on UEFI-only PCs
- **SeaBIOS** (LGPL-3.0) — open-source BIOS implementation (used by ReBIOS)

GPL-licensed components are bundled as **separate binaries** with source offered, not linked into WuBoot itself.

## License

[Apache License 2.0](LICENSE) — you are free to use, modify and distribute this software. Derivative works **must** include the [NOTICE](NOTICE) file, which credits the original author and all projects this work builds on.

See [NOTICE](NOTICE) for required attribution details.
