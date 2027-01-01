#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Spike 2: Windows 7 Home boot from VHD via grub4dos + SVBus.
.DESCRIPTION
    Run INSIDE the Win7 Hyper-V VM (Gen1/BIOS) after installing Win7.
    Creates a fixed VHD, applies Win7 image, injects SVBus driver,
    installs grub4dos, and configures chain-loading to VHD.

    WHAT WE'RE VALIDATING:
    - [de testat] Win7 Home boots from VHD with SVBus (license check?)
    - [de testat] grub4dos chain-loading from fixed VHD
    - [de testat] grub4dos requires contiguous file
    - SVBus driver injection into offline Windows image
    - Whether test signing mode is needed for SVBus on Win7 x64
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$VhdPath     = "C:\WuBoot-Test\Win7-guest.vhd"
$VhdSize     = 20GB
$IsoPath     = "D:\Win7.iso"   # Copy ISO into VM
$ToolsDir    = "C:\WuBoot-Test\tools"
$Grub4dosDir = "$ToolsDir\grub4dos"
$SVBusDir    = "$ToolsDir\svbus"

Write-Host "=== Spike 2: Win7 Home + SVBus + grub4dos ===" -ForegroundColor Cyan

# Step 0: Verify tools are present
Write-Host "`n[0] Checking tools..."
$missing = @()
if (-not (Test-Path "$Grub4dosDir\grldr"))    { $missing += "grub4dos (grldr)" }
if (-not (Test-Path "$SVBusDir\svbus.sys"))    { $missing += "SVBus (svbus.sys)" }
if (-not (Test-Path "$SVBusDir\svbus.inf"))    { $missing += "SVBus (svbus.inf)" }
if ($missing.Count -gt 0) {
    Write-Host "  Missing tools:" -ForegroundColor Red
    $missing | ForEach-Object { Write-Host "    - $_" -ForegroundColor Red }
    Write-Host "  Copy grub4dos and SVBus to $ToolsDir" -ForegroundColor Yellow
    exit 1
}
Write-Host "  All tools found."

New-Item -ItemType Directory -Force -Path "C:\WuBoot-Test" | Out-Null

# Step 1: Backup MBR boot sector
Write-Host "`n[1] Backing up boot sector..."
$bcdBackup = "C:\WuBoot-Test\boot-backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
New-Item -ItemType Directory -Force -Path $bcdBackup | Out-Null
bcdedit /export "$bcdBackup\bcd"
Write-Host "  BCD backed up to: $bcdBackup"

# Step 2: Create FIXED VHD (grub4dos needs fixed, not dynamic)
Write-Host "`n[2] Creating fixed VHD: $VhdPath ($([math]::Round($VhdSize/1GB))GB)..."
Write-Host "  NOTE: Fixed VHD — this will take a while and use full disk space."
if (Test-Path $VhdPath) { Remove-Item $VhdPath -Force }
New-VHD -Path $VhdPath -SizeBytes $VhdSize -Fixed | Out-Null
Write-Host "  VHD created."

# Step 3: Mount, partition, format
Write-Host "`n[3] Mounting and formatting VHD..."
$vhd = Mount-VHD -Path $VhdPath -Passthru
$disk = $vhd | Get-Disk
Initialize-Disk -Number $disk.Number -PartitionStyle MBR
$winPart = New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter -IsActive
$winPart | Format-Volume -FileSystem NTFS -NewFileSystemLabel "Win7-VHD" -Confirm:$false | Out-Null
$winLetter = $winPart.DriveLetter
Write-Host "  Mounted at ${winLetter}:"

# Step 4: Apply Win7 image
Write-Host "`n[4] Applying Windows 7 image..."
$isoMounted = $false
if (Test-Path $IsoPath) {
    $isoDrive = (Mount-DiskImage -ImagePath $IsoPath -PassThru | Get-Volume).DriveLetter
    $isoMounted = $true
} else {
    Write-Host "  ISO not found at $IsoPath — copy it into the VM" -ForegroundColor Red
    Dismount-VHD -Path $VhdPath
    exit 1
}

$wimPath = "${isoDrive}:\sources\install.wim"
if (-not (Test-Path $wimPath)) {
    Write-Host "  No install.wim found!" -ForegroundColor Red
    Dismount-DiskImage -ImagePath $IsoPath
    Dismount-VHD -Path $VhdPath
    exit 1
}

Write-Host "  Available editions:"
$images = Get-WindowsImage -ImagePath $wimPath
$images | ForEach-Object { Write-Host "    [$($_.ImageIndex)] $($_.ImageName)" }

# Pick Home edition
$homeIdx = ($images | Where-Object { $_.ImageName -match 'Home Premium|Home Basic' } | Select-Object -First 1).ImageIndex
if (-not $homeIdx) { $homeIdx = 1 }
Write-Host "  Using index $homeIdx"

Expand-WindowsImage -ImagePath $wimPath -Index $homeIdx -ApplyPath "${winLetter}:\"
Write-Host "  Image applied."

if ($isoMounted) { Dismount-DiskImage -ImagePath $IsoPath }

# Step 5: Inject SVBus driver
Write-Host "`n[5] Injecting SVBus driver into offline image..."
Add-WindowsDriver -Path "${winLetter}:\" -Driver "$SVBusDir\svbus.inf" -ForceUnsigned
Write-Host "  SVBus driver injected (ForceUnsigned)."

# Step 6: Enable test signing in the VHD's BCD (for 64-bit)
Write-Host "`n[6] Setting up boot config for VHD..."
# Create a minimal BCD for the VHD so it can boot standalone
bcdboot "${winLetter}:\Windows" /s "${winLetter}:" /f BIOS
Write-Host "  BCD written to VHD."

# Step 7: Install grub4dos
Write-Host "`n[7] Installing grub4dos..."
# Copy grldr to C:\ root (the host OS partition)
Copy-Item "$Grub4dosDir\grldr" "C:\grldr" -Force

# Create grub4dos menu
$grubMenu = @"
timeout 10
default 0

title Windows 7 (host — normal boot)
chainloader /bootmgr

title Windows 7 Home from VHD (SVBus spike)
find --set-root /WuBoot-Test/Win7-guest.vhd
map /WuBoot-Test/Win7-guest.vhd (hd0)
map --hook
chainloader (hd0)+1
rootnoverify (hd0)
"@
Set-Content -Path "C:\menu.lst" -Value $grubMenu -Encoding ASCII
Write-Host "  grub4dos menu written to C:\menu.lst"

# Add grub4dos to Windows boot menu via bcdedit
$guid = (bcdedit /create /d "grub4dos (SVBus spike)" /application bootsector).ToString()
$guidMatch = [regex]::Match($guid, '\{[^}]+\}')
if ($guidMatch.Success) {
    $entryGuid = $guidMatch.Value
    bcdedit /set $entryGuid device "partition=C:"
    bcdedit /set $entryGuid path "\grldr"
    bcdedit /displayorder $entryGuid /addlast
    Write-Host "  grub4dos added to boot menu: $entryGuid"
} else {
    Write-Host "  [WARN] Could not parse BCD GUID — add grub4dos entry manually" -ForegroundColor Yellow
}

# Unmount VHD
Write-Host "`n[8] Unmounting VHD..."
Dismount-VHD -Path $VhdPath

# Step 8: Check contiguity
Write-Host "`n[9] Checking file contiguity..."
Write-Host "  Run 'fsutil file queryextents $VhdPath' to check"
Write-Host "  If fragmented, use 'contig.exe $VhdPath' (from Sysinternals)"

Write-Host "`n=== Spike 2 Setup Complete ===" -ForegroundColor Green
Write-Host "Reboot the VM. Select 'grub4dos (SVBus spike)' from the boot menu."
Write-Host ""
Write-Host "OBSERVE AND RECORD:"
Write-Host "  - Does grub4dos load?"
Write-Host "  - Does the VHD map correctly?"
Write-Host "  - Does Win7 Home start booting?"
Write-Host "  - Does SVBus driver load? (check Device Manager)"
Write-Host "  - Any license restriction errors?"
Write-Host "  - Is test signing mode needed?"
Write-Host ""
Write-Host "To undo: bcdedit /import $bcdBackup\bcd"
Write-Host "Then delete: C:\grldr, C:\menu.lst, $VhdPath"
