#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName = 'WuBoot-Spike-Win7'

# Stop VM
$vm = Get-VM -Name $vmName
if ($vm.State -ne 'Off') { Stop-VM -Name $vmName -TurnOff -Force; Start-Sleep 3 }

# Check XP VHD actual size
$xpVhd = 'D:\Hyper-V\WuBoot-Spike-XP\XP-Disk.vhd'
$xpSize = [math]::Round((Get-Item $xpVhd).Length / 1MB)
Write-Output "XP VHD actual size: ${xpSize} MB"

# Increase VM RAM to 4GB (need room for VHD in memory + OS)
Set-VM -Name $vmName -MemoryStartupBytes 4GB
Write-Output "VM RAM set to 4GB"

# Mount Win7 disk and update menu.lst with --mem option
$w7Disk = (Get-VMHardDiskDrive -VMName $vmName).Path
try { Dismount-VHD -Path $w7Disk -ErrorAction Stop } catch {}
Mount-VHD -Path $w7Disk
$dn = (Get-Disk | Where-Object { $_.Location -eq $w7Disk }).Number
$dl = (Get-Partition -DiskNumber $dn | Where-Object { $_.DriveLetter }).DriveLetter
Write-Output "Win7 disk: ${dl}:"

# Update menu.lst — add --mem to map command
$menu = @"
timeout 10
default 0

title WuBoot Spike 3 - XP VHD Boot (grub4dos + SVBus)
find --set-root /spike-test-xp.vhd
map --mem /spike-test-xp.vhd (hd0)
map --hook
chainloader (hd0)+1
boot

title WuBoot Spike 2 - Win7 VHD Boot (grub4dos)
find --set-root /spike-test.vhd
map --mem /spike-test.vhd (hd0)
map --hook
chainloader (hd0)+1
boot

title Boot normally (Windows 7)
find --set-root /bootmgr
chainloader /bootmgr
"@
[IO.File]::WriteAllText("${dl}:\menu.lst", $menu)
Write-Output "menu.lst updated with --mem option"

# Verify VHD exists
$vhdPath = "${dl}:\spike-test-xp.vhd"
if (Test-Path $vhdPath) {
    $sz = [math]::Round((Get-Item $vhdPath).Length / 1MB)
    Write-Output "spike-test-xp.vhd: ${sz} MB"
} else {
    Write-Output "ERROR: spike-test-xp.vhd not found!"
}

Dismount-VHD -Path $w7Disk
Start-VM -Name $vmName
Write-Output ""
Write-Output "=== VM started with 4GB RAM ==="
Write-Output "grub4dos will load VHD into memory (--mem), bypassing fragment limit"
