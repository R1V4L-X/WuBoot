#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Creates a small 3GB fixed VHD, makes a temp VM to install XP directly into it.
    After XP is installed, the VHD goes to Win7 VM for grub4dos boot test.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName  = 'WuBoot-XP-VHD-Install'
$isoPath = 'I:\ISOs\WinXP.iso'
$w7Vm    = 'WuBoot-Spike-Win7'

# Stop Win7 VM if running
$w7 = Get-VM -Name $w7Vm -ErrorAction SilentlyContinue
if ($w7 -and $w7.State -ne 'Off') { Stop-VM -Name $w7Vm -TurnOff -Force; Start-Sleep 2 }

# Clean up old temp VM
$old = Get-VM -Name $vmName -ErrorAction SilentlyContinue
if ($old) {
    if ($old.State -ne 'Off') { Stop-VM -Name $vmName -TurnOff -Force; Start-Sleep 2 }
    Remove-VM -Name $vmName -Force
}

# Get the fixed VHD from Win7 disk (or create new one)
$w7Disk = (Get-VMHardDiskDrive -VMName $w7Vm).Path
try { Dismount-VHD -Path $w7Disk -ErrorAction Stop } catch {}
Mount-VHD -Path $w7Disk
$w7Dn = (Get-Disk | Where-Object { $_.Location -eq $w7Disk }).Number
$w7Dl = (Get-Partition -DiskNumber $w7Dn | Where-Object { $_.DriveLetter }).DriveLetter

# Delete old VHD content and recreate clean
$spikeVhd = "${w7Dl}:\spike-test-xp.vhd"
if (Test-Path $spikeVhd) { Remove-Item $spikeVhd -Force }
Write-Output "Creating fresh 3GB fixed VHD..."
New-VHD -Path $spikeVhd -SizeBytes 3GB -Fixed | Out-Null
Write-Output "VHD created on Win7 disk"

# Copy VHD to temp location for XP installation
$tempVhd = 'I:\Hyper-V\xp-spike-temp.vhd'
if (Test-Path $tempVhd) { Remove-Item $tempVhd -Force }
Copy-Item $spikeVhd $tempVhd
Write-Output "VHD copied to temp location for install"

# Dismount Win7 disk
Dismount-VHD -Path $w7Disk
Write-Output "Win7 disk dismounted"

# Create temp Gen1 VM with the VHD
$tempDir = 'I:\Hyper-V\XP-VHD-Install'
if (Test-Path $tempDir) { Remove-Item $tempDir -Recurse -Force }
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
New-VM -Name $vmName -MemoryStartupBytes 512MB -VHDPath $tempVhd -Generation 1 -Path $tempDir | Out-Null
Set-VMDvdDrive -VMName $vmName -Path $isoPath
Set-VMBios -VMName $vmName -StartupOrder @('CD', 'IDE', 'LegacyNetworkAdapter', 'Floppy')
Write-Output "Temp VM created: $vmName"

Start-VM -Name $vmName
Write-Output ""
Write-Output "=== VM started ==="
Write-Output "Install XP on the 3GB disk. After install:"
Write-Output "  1. Shut down XP"
Write-Output "  2. Tell Claude - will copy VHD back to Win7 disk"
