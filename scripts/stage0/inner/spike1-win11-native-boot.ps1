#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Spike 1: Windows 11 native boot from VHDX.
.DESCRIPTION
    Run INSIDE the Win11 Hyper-V VM after installing Windows 11.
    Creates a VHDX, applies the Win11 image to it, adds a BCD entry,
    and reboots into the VHD-based Windows.

    This tests the core "happy path" that WuBoot will use for Win 8-11.

    WHAT WE'RE VALIDATING:
    - [de testat] VHDX dynamic expansion at native boot
    - [de testat] BCD entry creation with bcdboot /d preserving default
    - Win11 Home boots natively from VHDX (expected: yes)
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$VhdxPath    = "C:\WuBoot-Test\Win11-guest.vhdx"
$VhdxSize    = 40GB
$MountLetter = "W"
$IsoPath     = "D:\Win11.iso"  # Copy ISO into VM or mount from host

Write-Host "=== Spike 1: Win11 Native Boot from VHDX ===" -ForegroundColor Cyan

# Step 0: Backup BCD
Write-Host "`n[0] Backing up BCD..."
$bcdBackup = "C:\WuBoot-Test\bcd-backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
New-Item -ItemType Directory -Force -Path "C:\WuBoot-Test" | Out-Null
bcdedit /export $bcdBackup
Write-Host "  BCD backed up to: $bcdBackup"

# Step 1: Create VHDX
Write-Host "`n[1] Creating VHDX: $VhdxPath ($([math]::Round($VhdxSize/1GB))GB dynamic)..."
if (Test-Path $VhdxPath) { Remove-Item $VhdxPath -Force }
New-VHD -Path $VhdxPath -SizeBytes $VhdxSize -Dynamic | Out-Null

# Step 2: Mount and format
Write-Host "`n[2] Mounting and formatting VHDX..."
$vhd = Mount-VHD -Path $VhdxPath -Passthru
$disk = $vhd | Get-Disk
Initialize-Disk -Number $disk.Number -PartitionStyle GPT

# EFI System Partition (100MB) + Windows partition
$efi = New-Partition -DiskNumber $disk.Number -Size 100MB -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
$efi | Format-Volume -FileSystem FAT32 -NewFileSystemLabel "EFI" -Confirm:$false | Out-Null

$winPart = New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter
$winPart | Format-Volume -FileSystem NTFS -NewFileSystemLabel "Win11-VHD" -Confirm:$false | Out-Null
$winLetter = $winPart.DriveLetter
Write-Host "  Windows partition mounted at ${winLetter}:"

# Step 3: Find install.wim/install.esd in the ISO
Write-Host "`n[3] Looking for Windows image..."
$isoMounted = $false
if (Test-Path $IsoPath) {
    $isoDrive = (Mount-DiskImage -ImagePath $IsoPath -PassThru | Get-Volume).DriveLetter
    $isoMounted = $true
} else {
    Write-Host "  ISO not found at $IsoPath" -ForegroundColor Yellow
    Write-Host "  Copy the Win11 ISO into the VM or change `$IsoPath" -ForegroundColor Yellow
    Dismount-VHD -Path $VhdxPath
    exit 1
}

$wimPath = "${isoDrive}:\sources\install.wim"
if (-not (Test-Path $wimPath)) {
    $wimPath = "${isoDrive}:\sources\install.esd"
}
if (-not (Test-Path $wimPath)) {
    Write-Host "  No install.wim or install.esd found!" -ForegroundColor Red
    Dismount-DiskImage -ImagePath $IsoPath
    Dismount-VHD -Path $VhdxPath
    exit 1
}

# List available editions
Write-Host "  Found: $wimPath"
Write-Host "  Available editions:"
$images = Get-WindowsImage -ImagePath $wimPath
$images | ForEach-Object { Write-Host "    [$($_.ImageIndex)] $($_.ImageName)" }

# Pick Home edition (or first available)
$homeIdx = ($images | Where-Object { $_.ImageName -match 'Home' -and $_.ImageName -notmatch 'Single|N$' } | Select-Object -First 1).ImageIndex
if (-not $homeIdx) { $homeIdx = 1 }
Write-Host "  Using index $homeIdx"

# Step 4: Apply image
Write-Host "`n[4] Applying Windows image to ${winLetter}:\ (this takes several minutes)..."
Expand-WindowsImage -ImagePath $wimPath -Index $homeIdx -ApplyPath "${winLetter}:\"
Write-Host "  Image applied."

# Step 5: Configure boot
Write-Host "`n[5] Configuring boot (bcdboot)..."
# Assign drive letter to EFI partition
$efiLetter = $null
foreach ($letter in 'S','T','U','V') {
    if (-not (Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue)) {
        $efi | Set-Partition -NewDriveLetter $letter
        $efiLetter = $letter
        break
    }
}
if (-not $efiLetter) {
    Write-Host "  Could not assign letter to EFI partition" -ForegroundColor Red
    exit 1
}

# bcdboot with /d to preserve the existing default boot entry
bcdboot "${winLetter}:\Windows" /s "${efiLetter}:" /f UEFI /d
Write-Host "  BCD entry added. /d flag preserves current default."

# Step 6: Show BCD entries
Write-Host "`n[6] Current BCD entries:"
bcdedit /v

# Cleanup mounts
Write-Host "`n[7] Unmounting..."
if ($isoMounted) { Dismount-DiskImage -ImagePath $IsoPath }
Dismount-VHD -Path $VhdxPath

Write-Host "`n=== Spike 1 Complete ===" -ForegroundColor Green
Write-Host "Reboot the VM. You should see two entries in the boot menu."
Write-Host "Select the VHD-based Windows to test native boot."
Write-Host ""
Write-Host "To undo: bcdedit /import $bcdBackup"
Write-Host "Then delete: $VhdxPath"
