#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$w7VmName = 'WuBoot-Spike-Win7'
$xpVhd    = 'D:\Hyper-V\WuBoot-Spike-XP\XP-Disk.vhd'
$svbusDir = 'D:\WuBoot\third-party\bin\svbus'

# Stop Win7 VM
$vm = Get-VM -Name $w7VmName
if ($vm.State -ne 'Off') { Stop-VM -Name $w7VmName -TurnOff -Force; Start-Sleep 3 }
Write-Output "Win7 VM stopped"

# Compact the original XP VHD (reduce actual file size)
Write-Output "Compacting XP VHD..."
$before = [math]::Round((Get-Item $xpVhd).Length / 1MB)
Optimize-VHD -Path $xpVhd -Mode Full
$after = [math]::Round((Get-Item $xpVhd).Length / 1MB)
Write-Output "  Before: ${before} MB -> After: ${after} MB"

# Mount Win7 disk
$w7Disk = (Get-VMHardDiskDrive -VMName $w7VmName).Path
try { Dismount-VHD -Path $w7Disk -ErrorAction Stop } catch {}
Mount-VHD -Path $w7Disk
$w7DiskNum = (Get-Disk | Where-Object { $_.Location -eq $w7Disk }).Number
$w7Letter  = (Get-Partition -DiskNumber $w7DiskNum | Where-Object { $_.DriveLetter }).DriveLetter
Write-Output "Win7 disk: ${w7Letter}:"

# Delete old fragmented VHD
$destVhd = "${w7Letter}:\spike-test-xp.vhd"
if (Test-Path $destVhd) {
    Remove-Item $destVhd -Force
    Write-Output "Old fragmented VHD deleted"
}

# Defrag the Win7 drive to consolidate free space
Write-Output "Defragmenting ${w7Letter}: drive..."
& defrag "${w7Letter}:" /U /V 2>&1 | Select-Object -Last 5 | ForEach-Object { Write-Output "  $_" }

# Copy compacted VHD (should be more contiguous now)
Write-Output "Copying compacted XP VHD..."
Copy-Item $xpVhd $destVhd
$sz = [math]::Round((Get-Item $destVhd).Length / 1MB)
Write-Output "  Copied: ${sz} MB"

# Check fragmentation of the copied file
$fragInfo = & defrag "${w7Letter}:" /A /V 2>&1 | Out-String
Write-Output "Drive analysis after copy done"

# Mount XP VHD to verify SVBus is still installed
Mount-VHD -Path $destVhd
$xpDiskNum = (Get-Disk | Where-Object { $_.Location -eq $destVhd }).Number
$xpLetter  = (Get-Partition -DiskNumber $xpDiskNum | Where-Object { $_.DriveLetter }).DriveLetter
Write-Output "XP VHD: ${xpLetter}:"

# Verify SVBus driver
$drvPath = "${xpLetter}:\WINDOWS\system32\drivers\svbusx86.sys"
if (Test-Path $drvPath) {
    Write-Output "SVBus driver: OK"
} else {
    Copy-Item "$svbusDir\svbusx86.sys" $drvPath -Force
    Write-Output "SVBus driver: re-copied"
}

# Re-install SVBus in registry (since we copied a fresh VHD)
$hivePath = "${xpLetter}:\WINDOWS\system32\config\system"
$regKey   = "HKLM\WUBOOT_XP_SYSTEM"
& reg load $regKey $hivePath 2>&1 | Out-Null

$selectKey = & reg query "$regKey\Select" /v Current 2>&1
$cs = "ControlSet001"
if ("$selectKey" -match 'Current\s+REG_DWORD\s+0x0*2') { $cs = "ControlSet002" }

$svcKey = "$regKey\$cs\Services\svbusx86"
$exists = & reg query $svcKey 2>&1
if ($LASTEXITCODE -ne 0) {
    & reg add $svcKey /v Type        /t REG_DWORD /d 1 /f 2>&1 | Out-Null
    & reg add $svcKey /v Start       /t REG_DWORD /d 0 /f 2>&1 | Out-Null
    & reg add $svcKey /v ErrorControl /t REG_DWORD /d 1 /f 2>&1 | Out-Null
    & reg add $svcKey /v ImagePath   /t REG_EXPAND_SZ /d "system32\DRIVERS\svbusx86.sys" /f 2>&1 | Out-Null
    & reg add $svcKey /v Group       /t REG_SZ /d "SCSI Miniport" /f 2>&1 | Out-Null
    & reg add $svcKey /v Tag         /t REG_DWORD /d 25 /f 2>&1 | Out-Null
    Write-Output "SVBus re-registered in $cs"
} else {
    Write-Output "SVBus already registered in $cs"
}

[gc]::Collect(); Start-Sleep 1
& reg unload $regKey 2>&1 | Out-Null

Dismount-VHD -Path $destVhd
Write-Output "XP VHD dismounted"

# Dismount Win7 disk
Dismount-VHD -Path $w7Disk
Write-Output "Win7 disk dismounted"

# Start Win7 VM
Start-VM -Name $w7VmName
Write-Output ""
Write-Output "=== DONE - VM started ==="
Write-Output "Restart VM, select grub4dos -> XP VHD Boot"
