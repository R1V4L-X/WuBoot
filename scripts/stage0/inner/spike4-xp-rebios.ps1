#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Spike 4: Windows XP via ReBIOS in a Gen2 (UEFI) VM.
.DESCRIPTION
    Run INSIDE the ReBIOS Hyper-V VM (Gen2/UEFI with nested virt).
    This VM runs Windows 10/11 as the host, which then uses ReBIOS
    to boot XP through a SeaBIOS layer.

    ReBIOS sits between UEFI and the guest: it runs SeaBIOS over a
    minimal hypervisor, giving legacy OS guests a BIOS environment
    on UEFI-only hardware.

    WHAT WE'RE VALIDATING:
    - [de testat] ReBIOS boots in a Hyper-V Gen2 VM (nested virt)
    - [de testat] XP from VHD via ReBIOS -> grub4dos -> VHD on GPT disk
    - ReBIOS requirements: VT-x/EPT, IOMMU, Secure Boot off
    - Whether ReBIOS + grub4dos + SVBus chain works end-to-end
    - Driver situation: ReBIOS emulates what hardware for the guest?

    PREREQUISITES:
    - Hyper-V Gen2 VM with nested virtualization enabled
    - Win10/11 installed as host OS in the VM
    - ReBIOS EFI binary downloaded
    - XP ISO and/or prepared XP VHD from Spike 3
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ReBIOSDir   = "C:\WuBoot-Test\tools\rebios"
$XpVhdPath   = "C:\WuBoot-Test\WinXP-guest.vhd"
$ToolsDir    = "C:\WuBoot-Test\tools"

Write-Host "=== Spike 4: XP via ReBIOS (UEFI -> SeaBIOS -> XP) ===" -ForegroundColor Cyan
Write-Host ""

# Step 0: Check environment
Write-Host "[0] Checking environment..." -ForegroundColor Cyan

# Check we're in a UEFI system
$firmware = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control" -Name PEFirmwareType -ErrorAction SilentlyContinue).PEFirmwareType
if ($firmware -eq 2) {
    Write-Host "  Firmware: UEFI (good)" -ForegroundColor Green
} else {
    Write-Host "  Firmware: BIOS or unknown ($firmware)" -ForegroundColor Yellow
    Write-Host "  ReBIOS requires UEFI. Make sure this is a Gen2 VM." -ForegroundColor Yellow
}

# Check Secure Boot is off
try {
    $sb = Confirm-SecureBootUEFI
    if ($sb) {
        Write-Host "  Secure Boot: ON — ReBIOS needs it OFF" -ForegroundColor Red
        Write-Host "  Shut down VM, disable Secure Boot in VM settings, restart" -ForegroundColor Yellow
        exit 1
    } else {
        Write-Host "  Secure Boot: OFF (good)" -ForegroundColor Green
    }
} catch {
    Write-Host "  Secure Boot: cannot determine (proceeding)" -ForegroundColor Yellow
}

# Check VT-x is exposed (nested virt)
$vmCompat = Get-CimInstance -ClassName Win32_Processor | Select-Object -ExpandProperty VirtualizationFirmwareEnabled
Write-Host "  VT-x exposed to VM: $vmCompat"
if (-not $vmCompat) {
    Write-Host "  [WARN] VT-x not exposed — ensure nested virt is enabled on the host" -ForegroundColor Yellow
    Write-Host "  On host: Set-VMProcessor -VMName <vm> -ExposeVirtualizationExtensions `$true" -ForegroundColor Yellow
}

# Step 1: Install ReBIOS to EFI System Partition
Write-Host "`n[1] Installing ReBIOS to EFI System Partition..." -ForegroundColor Cyan

$rebiosEfi = Get-ChildItem "$ReBIOSDir\*.efi" -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $rebiosEfi) {
    Write-Host "  ReBIOS EFI binary not found in $ReBIOSDir" -ForegroundColor Red
    Write-Host "  Download from: https://github.com/ReBIOS-Project/ReBIOS/releases" -ForegroundColor Yellow
    exit 1
}

Write-Host "  Found: $($rebiosEfi.Name)"

# Mount EFI partition
$efiLetter = $null
foreach ($letter in 'S','T','U','V') {
    if (-not (Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue)) {
        $efiLetter = $letter
        break
    }
}
if (-not $efiLetter) {
    Write-Host "  No free drive letter for EFI partition" -ForegroundColor Red
    exit 1
}

# mountvol to assign letter to EFI partition
$diskNum = (Get-Disk | Where-Object { $_.IsBoot }).Number
$efiPart = Get-Partition -DiskNumber $diskNum | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' }
if ($efiPart) {
    $efiPart | Set-Partition -NewDriveLetter $efiLetter
    Write-Host "  EFI partition mounted at ${efiLetter}:"
} else {
    Write-Host "  Could not find EFI partition" -ForegroundColor Red
    exit 1
}

# Create ReBIOS directory on ESP
$rebiosEspDir = "${efiLetter}:\EFI\rebios"
New-Item -ItemType Directory -Force -Path $rebiosEspDir | Out-Null
Copy-Item $rebiosEfi.FullName "$rebiosEspDir\rebios.efi" -Force
Write-Host "  ReBIOS copied to $rebiosEspDir\rebios.efi"

# Step 2: Add ReBIOS as a boot entry
Write-Host "`n[2] Adding ReBIOS to UEFI boot menu..." -ForegroundColor Cyan

# Backup BCD first
$bcdBackup = "C:\WuBoot-Test\bcd-backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
New-Item -ItemType Directory -Force -Path "C:\WuBoot-Test" | Out-Null
bcdedit /export $bcdBackup
Write-Host "  BCD backed up to: $bcdBackup"

# Create firmware boot entry for ReBIOS
bcdedit /copy "{bootmgr}" /d "ReBIOS (Legacy BIOS for XP)" | Out-Null
# Note: adding an EFI application to firmware boot order is complex.
# For the spike, we can use the UEFI shell or bcdedit /set path.

Write-Host @"

  MANUAL STEP REQUIRED:
  Adding a custom EFI boot entry requires either:
    a) bcdedit /set {fwbootmgr} ... (complex, firmware-specific)
    b) efibootmgr (Linux tool, not available on Windows)
    c) Renaming rebios.efi to bootx64.efi (overrides default boot)

  FOR THIS SPIKE, the safest approach:
    1. Copy rebios.efi to ${efiLetter}:\EFI\Boot\bootx64.efi
       (after backing up the original)
    2. ReBIOS will load on next boot instead of Windows Boot Manager
    3. Inside ReBIOS/SeaBIOS, it should show a BIOS boot menu

  ALTERNATIVE: Use UEFI firmware menu (press F2/Del at VM startup)
  to add rebios.efi as a boot option.
"@

Write-Host "Back up original bootx64.efi? (y/n)" -ForegroundColor Yellow
$resp = Read-Host
if ($resp -eq 'y') {
    $origBoot = "${efiLetter}:\EFI\Boot\bootx64.efi"
    if (Test-Path $origBoot) {
        Copy-Item $origBoot "${efiLetter}:\EFI\Boot\bootx64.efi.bak" -Force
        Write-Host "  Original backed up to bootx64.efi.bak"
    }
    Copy-Item "$rebiosEspDir\rebios.efi" $origBoot -Force
    Write-Host "  ReBIOS installed as default boot EFI"
}

Write-Host @"

=== Phase 2: Prepare XP VHD for ReBIOS ===

ReBIOS provides a BIOS environment. Inside it, the guest sees:
  - SeaBIOS POST
  - Standard BIOS INT13 disk access (but to WHAT disks?)
  - The question is: can grub4dos running under SeaBIOS
    access the host's GPT disk and find the VHD file?

This is the KEY UNKNOWN of this spike.

If you have a working XP VHD from Spike 3, copy it to:
  $XpVhdPath

Then inside the ReBIOS/SeaBIOS environment:
  1. grub4dos needs to be on a bootable device SeaBIOS can see
  2. grub4dos maps the VHD
  3. XP boots from the mapped VHD

APPROACH A — grub4dos on a USB/floppy image:
  Create a small FAT disk image with grldr and menu.lst,
  attach it to the VM as a floppy/second disk.

APPROACH B — ReBIOS disk passthrough:
  If ReBIOS passes the UEFI GOP disk through to SeaBIOS as
  an INT13 device, grub4dos can read the GPT disk directly.
  This needs testing.

APPROACH C — ReBIOS with embedded grub:
  Some ReBIOS configurations can chain-load grub4dos directly.
  Check ReBIOS documentation.

=== What to observe and record ===

1. Does ReBIOS boot in the Gen2 VM? (SeaBIOS POST screen?)
2. What disks does SeaBIOS see?
3. Can grub4dos access the host disk?
4. Can grub4dos find and map the VHD on a GPT disk?
5. Does XP boot through the full chain:
   UEFI -> ReBIOS -> SeaBIOS -> grub4dos -> VHD -> XP?
6. What hardware does XP see? (emulated by ReBIOS vs real)

This spike may require SIGNIFICANT EXPERIMENTATION.
Take VM snapshots frequently.

To undo:
  - Restore bootx64.efi from bootx64.efi.bak
  - Or: bcdedit /import $bcdBackup
"@
