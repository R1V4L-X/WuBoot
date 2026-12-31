#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Spike 3: Windows XP boot from VHD via grub4dos + SVBus.
.DESCRIPTION
    Run INSIDE the WinXP Hyper-V VM (Gen1/BIOS).
    This spike is trickier than Win7 because XP has no WIM and no DISM.

    STRATEGY: We use a two-phase approach:
      Phase A: Install XP normally in the VM (the "host")
      Phase B: Install a second XP into a VHD using WinNTSetup or
               by installing XP in a nested VM that boots from the VHD

    For Phase B, the simplest approach for the SPIKE is:
      1. Install Win7 or Win10 as the host (for DISM/diskpart tools)
      2. Create a VHD, attach XP's i386 folder, run winnt32
    OR:
      1. Use the XP VM as host, manually create a second partition
         and use grub4dos to boot XP from VHD

    WHAT WE'RE VALIDATING:
    - [de testat] XP boots from VHD via SVBus (SVBus claims support from 2000+)
    - [de testat] grub4dos chain-loading XP from VHD
    - [verificat] XP lacks AHCI drivers out of the box
    - What HAL/driver issues appear booting from VHD
    - Whether textmode F6 driver loading is needed or offline injection suffices

    NOTE: This is an EXPLORATION spike. The goal is to learn what works,
    not to build an automated pipeline. Document everything.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$VhdPath     = "C:\WuBoot-Test\WinXP-guest.vhd"
$VhdSize     = 10GB
$ToolsDir    = "C:\WuBoot-Test\tools"
$Grub4dosDir = "$ToolsDir\grub4dos"
$SVBusDir    = "$ToolsDir\svbus"

Write-Host "=== Spike 3: Windows XP + SVBus + grub4dos ===" -ForegroundColor Cyan
Write-Host ""
Write-Host "This spike requires more manual work than the others." -ForegroundColor Yellow
Write-Host "XP has no WIM/DISM, so we cannot just apply an image." -ForegroundColor Yellow
Write-Host ""

# --- APPROACH A: Prepare VHD from a Win7+ host ---
# If this script runs on a Win7+ system (even inside the VM),
# we can create and mount a VHD, then install XP into it.

Write-Host "=== Phase 1: Create and prepare the VHD ===" -ForegroundColor Cyan
Write-Host "This phase requires a Windows 7+ OS with diskpart/PowerShell."
Write-Host ""

# Check if we have VHD-capable tools
$hasVhdTools = $null -ne (Get-Command Mount-VHD -ErrorAction SilentlyContinue)

if (-not $hasVhdTools) {
    Write-Host "Mount-VHD not available (running on XP?)." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "MANUAL APPROACH for XP-only VM:" -ForegroundColor Cyan
    Write-Host "  1. Create a second virtual hard disk in Hyper-V Manager"
    Write-Host "  2. Attach it to this VM"
    Write-Host "  3. Format it in Disk Management"
    Write-Host "  4. Install XP to it using winnt32.exe from the CD"
    Write-Host "  5. Install SVBus on the second disk's Windows"
    Write-Host "  6. Set up grub4dos to boot from it"
    Write-Host "  7. Convert the second disk to VHD later"
    Write-Host ""
    Write-Host "OR: Run this script inside the Win7 spike VM instead."
    Write-Host "    That VM has the tools to create and mount VHDs."
    exit 0
}

# We have VHD tools — proceed
Write-Host "`n[1] Creating fixed VHD..."
New-Item -ItemType Directory -Force -Path "C:\WuBoot-Test" | Out-Null
if (Test-Path $VhdPath) { Remove-Item $VhdPath -Force }
New-VHD -Path $VhdPath -SizeBytes $VhdSize -Fixed | Out-Null

Write-Host "`n[2] Mounting and formatting VHD..."
$vhd = Mount-VHD -Path $VhdPath -Passthru
$disk = $vhd | Get-Disk
Initialize-Disk -Number $disk.Number -PartitionStyle MBR
$part = New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter -IsActive
$part | Format-Volume -FileSystem NTFS -NewFileSystemLabel "WinXP-VHD" -Confirm:$false | Out-Null
$vhdLetter = $part.DriveLetter
Write-Host "  VHD mounted at ${vhdLetter}:"

Write-Host @"

=== Phase 2: Install XP into the VHD (MANUAL) ===

You have several options:

OPTION 1 — winnt32 from XP CD (recommended for spike):
  1. Mount the XP ISO in this VM
  2. Open command prompt as admin
  3. Run: <CD-drive>:\i386\winnt32.exe /syspart:${vhdLetter}: /tempdrive:${vhdLetter}: /noreboot
  4. This copies setup files. After reboot, XP setup continues on the VHD.
  5. NOTE: winnt32 /syspart may not work on all configurations — this is what we're testing.

OPTION 2 — ImageX / GImageX (if you have a captured XP WIM):
  If you've captured an XP image with ImageX:
  imagex /apply xp.wim 1 ${vhdLetter}:\

OPTION 3 — Install XP in a nested VM booting from this VHD:
  1. Keep the VHD mounted
  2. Create a new Hyper-V Gen1 VM inside this VM (needs nested virt)
  3. Attach this VHD as its primary disk
  4. Attach XP ISO
  5. Install XP normally
  6. After install, the VHD contains a working XP

After XP is installed on ${vhdLetter}:\, continue with Phase 3.
Press Enter when ready...
"@
Read-Host

# Phase 3: Inject SVBus
Write-Host "`n=== Phase 3: Inject SVBus driver ===" -ForegroundColor Cyan

if (Test-Path "${vhdLetter}:\Windows\System32\config\SYSTEM") {
    Write-Host "XP installation detected on ${vhdLetter}:"

    # For XP, driver injection is different from Vista+.
    # We need to add SVBus to the registry hive directly.
    Write-Host ""
    Write-Host "SVBus injection for XP (manual steps):" -ForegroundColor Yellow
    Write-Host "  1. Copy SVBus files to ${vhdLetter}:\Windows\System32\drivers\"
    Write-Host "     - svbus.sys"
    Write-Host "  2. Load the XP registry hive:"
    Write-Host "     reg load HKLM\XP-SYSTEM ${vhdLetter}:\Windows\System32\config\SYSTEM"
    Write-Host "  3. Add SVBus service entry:"
    Write-Host '     reg add HKLM\XP-SYSTEM\ControlSet001\Services\svbus /v Type /t REG_DWORD /d 1'
    Write-Host '     reg add HKLM\XP-SYSTEM\ControlSet001\Services\svbus /v Start /t REG_DWORD /d 0'
    Write-Host '     reg add HKLM\XP-SYSTEM\ControlSet001\Services\svbus /v ErrorControl /t REG_DWORD /d 1'
    Write-Host '     reg add HKLM\XP-SYSTEM\ControlSet001\Services\svbus /v ImagePath /t REG_EXPAND_SZ /d "System32\drivers\svbus.sys"'
    Write-Host "  4. Unload: reg unload HKLM\XP-SYSTEM"
    Write-Host ""

    # Copy SVBus driver
    if (Test-Path "$SVBusDir\svbus.sys") {
        Copy-Item "$SVBusDir\svbus.sys" "${vhdLetter}:\Windows\System32\drivers\" -Force
        Write-Host "  svbus.sys copied to ${vhdLetter}:\Windows\System32\drivers\"
    }
} else {
    Write-Host "No XP installation found on ${vhdLetter}: — install XP first" -ForegroundColor Red
}

Write-Host @"

=== Phase 4: Set up grub4dos ===" -ForegroundColor Cyan

# Same grub4dos setup as spike 2
Write-Host "
Setting up grub4dos (same approach as Spike 2)..."

if (Test-Path "$Grub4dosDir\grldr") {
    Copy-Item "$Grub4dosDir\grldr" "C:\grldr" -Force

    $grubMenu = @"

timeout 10
default 0

title Current OS (normal boot)
chainloader /bootmgr

title Windows XP from VHD (SVBus spike)
find --set-root /WuBoot-Test/WinXP-guest.vhd
map /WuBoot-Test/WinXP-guest.vhd (hd0)
map --hook
root (hd0,0)
chainloader /ntldr
"@
    Set-Content -Path "C:\menu.lst" -Value $grubMenu -Encoding ASCII
    Write-Host "  grub4dos menu written."
} else {
    Write-Host "  grldr not found in $Grub4dosDir" -ForegroundColor Red
}

Write-Host "`n[Unmounting VHD]"
Dismount-VHD -Path $VhdPath

Write-Host @"

=== Spike 3 Setup Complete ===

Reboot and select 'Windows XP from VHD (SVBus spike)'.

OBSERVE AND RECORD:
  - Does grub4dos map the VHD?
  - Does NTLDR load?
  - Does XP detect the virtual disk via SVBus?
  - Any BSOD? What stop code?
  - Does XP reach the desktop?
  - In Device Manager: is SVBus listed?

This spike may need MULTIPLE ITERATIONS. That's expected.
Take VM snapshots between attempts.
"@
