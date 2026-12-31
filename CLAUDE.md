# WuBoot — Project Instructions

## What this is
Universal Windows-in-file installer (Wubi-style). Installs any Windows version into a VHD/VHDX file with a boot menu entry, no repartitioning.

## Language and tooling
- Rust (stable), workspace in `crates/`
- Stage 0 spike scripts: PowerShell, targeting Hyper-V VMs only
- GUI: WebView2 (wry + tao), frontend embedded via include_str!

## Safety rules — NEVER violate
- Never modify the host PC's BCD, boot configuration, or disk layout
- All testing happens in Hyper-V VMs with snapshots
- Always back up BCD before modification (`bcdedit /export`)
- Detect BitLocker before boot changes; warn and require confirmation
- All operations must be reversible and journaled

## Third-party components
- grub4dos (GPLv2), SVBus (GPLv3), ReBIOS (GPL-2.0): kept as **separate binaries**, never linked into our code
- Do not redistribute Windows ISOs or license keys
- Do not distribute unsigned drivers from unverified sources

## Code style
- Rust: `cargo fmt`, `cargo clippy` clean
- PowerShell scripts: strict mode (`Set-StrictMode -Version Latest`)
- Error handling at system boundaries; trust internal code
- No comments unless the WHY is non-obvious

## Architecture
- `boot` crate exposes a trait (`probe`, `install`, `uninstall`) so backends are pluggable
- `probe` returns the exact reason for refusal, not just pass/fail
- Compatibility depends on: host firmware x guest version x architecture x disk controller
