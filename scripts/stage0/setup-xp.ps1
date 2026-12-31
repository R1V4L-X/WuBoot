#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName  = 'WuBoot-Spike-XP'
$vhdPath = 'D:\Hyper-V\WuBoot-Spike-XP\XP-Disk.vhd'
$isoPath = 'I:\ISOs\WinXP.iso'
$vmDir   = 'D:\Hyper-V\WuBoot-Spike-XP'

# Clean up old VM if exists
$old = Get-VM -Name $vmName -ErrorAction SilentlyContinue
if ($old) {
    if ($old.State -ne 'Off') { Stop-VM -Name $vmName -TurnOff -Force; Start-Sleep 2 }
    Remove-VM -Name $vmName -Force
}
if (Test-Path $vmDir) { Remove-Item $vmDir -Recurse -Force }
New-Item -ItemType Directory -Path $vmDir -Force | Out-Null

# Create 20GB dynamic VHD (not VHDX — XP compatibility)
New-VHD -Path $vhdPath -SizeBytes 20GB -Dynamic | Out-Null
Write-Output "VHD created: $vhdPath"

# Create Gen1 VM (BIOS, IDE)
New-VM -Name $vmName -MemoryStartupBytes 1GB -VHDPath $vhdPath -Generation 1 -Path $vmDir | Out-Null
Set-VM -Name $vmName -ProcessorCount 2

# Attach XP ISO
Set-VMDvdDrive -VMName $vmName -Path $isoPath

# Boot order: CD first
$dvd = Get-VMDvdDrive -VMName $vmName
Set-VMFirmware -VMName $vmName -FirstBootDevice $dvd -ErrorAction SilentlyContinue
# Gen1 uses BIOS boot order — set CD first via Set-VMBios
Set-VMBios -VMName $vmName -StartupOrder @('CD', 'IDE', 'LegacyNetworkAdapter', 'Floppy')

Write-Output "VM created: $vmName (Gen1, 1GB RAM, 20GB VHD)"
Write-Output "ISO: $isoPath"

# Start VM
Start-VM -Name $vmName
Write-Output ""
Write-Output "=== VM started ==="
Write-Output "Install XP normally. After installation:"
Write-Output "  - We'll copy the VHD to Win7 VM for grub4dos test"
