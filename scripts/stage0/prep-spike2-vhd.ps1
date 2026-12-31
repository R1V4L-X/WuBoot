#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Creates the spike VHD on the Win7 VM disk and applies Win7 image from the host.
    Then sets up grub4dos + BCD entry. User just needs to install SVBus inside VM.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName  = 'WuBoot-Spike-Win7'
$isoPath = 'I:\ISOs\Win7.iso'

# Stop VM
$vm = Get-VM -Name $vmName
if ($vm.State -ne 'Off') { Stop-VM -Name $vmName -TurnOff -Force; Start-Sleep 3 }
Write-Output "VM stopped"

# Mount VM disk
$mainDisk = (Get-VMHardDiskDrive -VMName $vmName).Path
try { Dismount-VHD -Path $mainDisk -ErrorAction Stop } catch {}
Mount-VHD -Path $mainDisk
$diskNum = (Get-Disk | Where-Object { $_.Location -eq $mainDisk }).Number
$vmLetter = (Get-Partition -DiskNumber $diskNum | Where-Object { $_.DriveLetter }).DriveLetter
Write-Output "VM disk: ${vmLetter}:"

# Remove old spike VHD if exists
$spikeVhd = "${vmLetter}:\spike-test.vhd"
if (Test-Path $spikeVhd) { Remove-Item $spikeVhd -Force }

# Create spike VHD (20GB dynamic)
New-VHD -Path $spikeVhd -SizeBytes 20GB -Dynamic | Out-Null
Write-Output "Spike VHD created"

# Mount spike VHD
Mount-VHD -Path $spikeVhd
$spikeDiskNum = (Get-Disk | Where-Object { $_.Location -eq $spikeVhd }).Number
Initialize-Disk -Number $spikeDiskNum -PartitionStyle MBR
$spikePart = New-Partition -DiskNumber $spikeDiskNum -UseMaximumSize -IsActive -AssignDriveLetter
$spikeLetter = $spikePart.DriveLetter
Format-Volume -DriveLetter $spikeLetter -FileSystem NTFS -NewFileSystemLabel "SpikeOS" -Confirm:$false | Out-Null
Write-Output "Spike VHD partitioned as ${spikeLetter}:"

# Mount ISO
$isoMount = Mount-DiskImage -ImagePath $isoPath -PassThru
$isoLetter = ($isoMount | Get-Volume).DriveLetter
$wimPath = "${isoLetter}:\sources\install.wim"
Write-Output "ISO: ${isoLetter}:  WIM: $wimPath"

# List editions
$images = Get-WindowsImage -ImagePath $wimPath
foreach ($img in $images) { Write-Output "  [$($img.ImageIndex)] $($img.ImageName)" }

# Find Ultimate
$target = $images | Where-Object { $_.ImageName -match 'Ultimate' } | Select-Object -First 1
if (-not $target) { $target = $images[0] }
Write-Output "Selected: [$($target.ImageIndex)] $($target.ImageName)"

# Apply image (using HOST's modern DISM)
Write-Output "Applying image..."
Expand-WindowsImage -ImagePath $wimPath -Index $target.ImageIndex -ApplyPath "${spikeLetter}:\" -Verify
Write-Output "Image applied!"

# Set up boot files in spike VHD
$r = & bcdboot "${spikeLetter}:\Windows" /s ${spikeLetter}: /f BIOS 2>&1
Write-Output "bcdboot: $r"

# Dismount spike VHD
Dismount-VHD -Path $spikeVhd
Write-Output "Spike VHD dismounted"

# Dismount ISO
Dismount-DiskImage -ImagePath $isoPath | Out-Null

# Now set up grub4dos BCD entry on the VM's main disk
# Load VM's BCD registry to add grub4dos entry
# Actually easier: create a script to run inside VM that just does the BCD + SVBus part
$innerScript = @'
Set-StrictMode -Version Latest
$log = @()
try {
    $log += "=== SPIKE 2: SVBus + grub4dos setup ==="

    # Enable test signing for SVBus
    $log += "Enabling test signing..."
    & bcdedit /set testsigning on 2>&1 | Out-Null
    $log += "  OK"

    # Install SVBus driver
    $log += "Installing SVBus..."
    $r = & pnputil /add-driver "C:\WuBoot-Spike\svbus\svbus.inf" /install 2>&1
    $log += ($r | Out-String).Trim()

    # Create grub4dos menu
    $menu = @"
timeout 10
default 0

title WuBoot Spike - VHD Boot (grub4dos + SVBus)
find --set-root /spike-test.vhd
map /spike-test.vhd (hd0)
map --hook
chainloader (hd0)+1
boot

title Boot normally (Windows 7)
find --set-root /bootmgr
chainloader /bootmgr
"@
    [IO.File]::WriteAllText("C:\menu.lst", $menu)
    $log += "menu.lst created"

    # BCD entry for grub4dos
    & bcdedit /export C:\bcd-backup-spike2 2>&1 | Out-Null
    $r = & bcdedit /create /d "WuBoot Spike - grub4dos" /application bootsector 2>&1
    $log += "bcdedit /create: $r"
    if ("$r" -match '\{[0-9a-f-]+\}') {
        $g = $matches[0]
        & bcdedit /set $g device boot 2>&1 | Out-Null
        & bcdedit /set $g path \grldr.mbr 2>&1 | Out-Null
        & bcdedit /displayorder $g /addlast 2>&1 | Out-Null
        & bcdedit /timeout 10 2>&1 | Out-Null
        $log += "Boot entry added: $g"
    }

    $log += ""
    $log += "=== DONE - Restart and select grub4dos ==="
} catch {
    $log += "ERROR: $_"
}
$log | Tee-Object -FilePath C:\spike2-results.txt
'@
    $innerScript | Out-File -FilePath "${vmLetter}:\WuBoot-Spike\setup-boot.ps1" -Encoding utf8
    Write-Output "Boot setup script created"

# Dismount VM disk
Dismount-VHD -Path $mainDisk
Write-Output "VM disk dismounted"

# Start VM
Start-VM -Name $vmName
Write-Output ""
Write-Output "=== VM started ==="
Write-Output "Login, open admin CMD, run:"
Write-Output "  powershell -ExecutionPolicy Bypass -File C:\WuBoot-Spike\setup-boot.ps1"
