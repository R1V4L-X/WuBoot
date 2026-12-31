#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$w7VmName = 'WuBoot-Spike-Win7'
$xpVhd    = 'D:\Hyper-V\WuBoot-Spike-XP\XP-Disk.vhd'
$svbusDir = 'D:\WuBoot\third-party\bin\svbus'

# Stop VMs
foreach ($vm in @($w7VmName, 'WuBoot-Spike-XP')) {
    $v = Get-VM -Name $vm -ErrorAction SilentlyContinue
    if ($v -and $v.State -ne 'Off') { Stop-VM -Name $vm -TurnOff -Force; Start-Sleep 2 }
}
Write-Output "VMs stopped"

# Mount Win7 disk
$w7Disk = (Get-VMHardDiskDrive -VMName $w7VmName).Path
try { Dismount-VHD -Path $w7Disk -ErrorAction Stop } catch {}
Mount-VHD -Path $w7Disk
$w7Dn = (Get-Disk | Where-Object { $_.Location -eq $w7Disk }).Number
$w7Dl = (Get-Partition -DiskNumber $w7Dn | Where-Object { $_.DriveLetter }).DriveLetter
Write-Output "Win7 disk: ${w7Dl}:"

# Delete old fragmented dynamic VHD
$destPath = "${w7Dl}:\spike-test-xp.vhd"
if (Test-Path $destPath) { Remove-Item $destPath -Force; Write-Output "Old VHD deleted" }

# Create small FIXED VHD directly on Win7 disk (contiguous allocation)
Write-Output "Creating 3GB fixed VHD on Win7 disk..."
New-VHD -Path $destPath -SizeBytes 3GB -Fixed | Out-Null
$fSize = [math]::Round((Get-Item $destPath).Length / 1MB)
Write-Output "Fixed VHD created: ${fSize} MB"

# Mount and partition the new VHD
Mount-VHD -Path $destPath
$newDn = (Get-Disk | Where-Object { $_.Location -eq $destPath }).Number
Initialize-Disk -Number $newDn -PartitionStyle MBR
$newPart = New-Partition -DiskNumber $newDn -UseMaximumSize -IsActive -AssignDriveLetter
$newDl = $newPart.DriveLetter
Format-Volume -DriveLetter $newDl -FileSystem NTFS -NewFileSystemLabel "SpikeXP" -Confirm:$false | Out-Null
Write-Output "New VHD partitioned: ${newDl}:"

# Mount original XP VHD to copy files
try { Dismount-VHD -Path $xpVhd -ErrorAction Stop } catch {}
Mount-VHD -Path $xpVhd
$xpDn = (Get-Disk | Where-Object { $_.Location -eq $xpVhd }).Number
$xpDl = (Get-Partition -DiskNumber $xpDn | Where-Object { $_.DriveLetter }).DriveLetter
Write-Output "Original XP disk: ${xpDl}:"

# Copy all XP files
Write-Output "Copying XP files (this takes a minute)..."
& robocopy "${xpDl}:\" "${newDl}:\" /E /COPYALL /DCOPY:T /R:0 /W:0 /NFL /NDL /NP /XJ 2>&1 | Select-Object -Last 10 | ForEach-Object { Write-Output "  $_" }
Write-Output "Files copied"

# Copy SVBus driver
Copy-Item "$svbusDir\svbusx86.sys" "${newDl}:\WINDOWS\system32\drivers\svbusx86.sys" -Force
Write-Output "SVBus driver copied"

# Install SVBus in registry
$hivePath = "${newDl}:\WINDOWS\system32\config\system"
$regKey   = "HKLM\WUBOOT_XP_SYS"
& reg load $regKey $hivePath 2>&1 | Out-Null

$selectKey = & reg query "$regKey\Select" /v Current 2>&1
$cs = "ControlSet001"
if ("$selectKey" -match 'Current\s+REG_DWORD\s+0x0*2') { $cs = "ControlSet002" }

$svcKey = "$regKey\$cs\Services\svbusx86"
& reg add $svcKey /v Type        /t REG_DWORD /d 1 /f 2>&1 | Out-Null
& reg add $svcKey /v Start       /t REG_DWORD /d 0 /f 2>&1 | Out-Null
& reg add $svcKey /v ErrorControl /t REG_DWORD /d 1 /f 2>&1 | Out-Null
& reg add $svcKey /v ImagePath   /t REG_EXPAND_SZ /d "system32\DRIVERS\svbusx86.sys" /f 2>&1 | Out-Null
& reg add $svcKey /v Group       /t REG_SZ /d "SCSI Miniport" /f 2>&1 | Out-Null
& reg add $svcKey /v Tag         /t REG_DWORD /d 25 /f 2>&1 | Out-Null
Write-Output "SVBus registered in $cs"

[gc]::Collect(); Start-Sleep 1
& reg unload $regKey 2>&1 | Out-Null

# Dismount XP source
Dismount-VHD -Path $xpVhd
# Dismount new VHD
Dismount-VHD -Path $destPath
Write-Output "VHDs dismounted"

# Update menu.lst — remove --mem (fixed VHD should be contiguous)
$menu = @"
timeout 10
default 0

title WuBoot Spike 3 - XP VHD Boot (grub4dos + SVBus)
find --set-root /spike-test-xp.vhd
map /spike-test-xp.vhd (hd0)
map --hook
chainloader (hd0)+1
boot

title WuBoot Spike 2 - Win7 VHD Boot (grub4dos)
find --set-root /spike-test.vhd
map /spike-test.vhd (hd0)
map --hook
chainloader (hd0)+1
boot

title Boot normally (Windows 7)
find --set-root /bootmgr
chainloader /bootmgr
"@
[IO.File]::WriteAllText("${w7Dl}:\menu.lst", $menu)
Write-Output "menu.lst updated (no --mem)"

# Dismount Win7 disk
Dismount-VHD -Path $w7Disk
Write-Output "Win7 disk dismounted"

# Reset RAM back to 2GB (don't need 4GB without --mem)
Set-VM -Name $w7VmName -MemoryStartupBytes 2GB

Start-VM -Name $w7VmName
Write-Output ""
Write-Output "=== DONE ==="
Write-Output "Fixed 3GB VHD should be contiguous - no fragment errors"
