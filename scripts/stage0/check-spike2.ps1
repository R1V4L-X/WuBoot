#Requires -RunAsAdministrator
$out = @()
$vmName = 'WuBoot-Spike-Win7'
$vm = Get-VM -Name $vmName
$out += "VM State: $($vm.State)"
$mainDisk = (Get-VMHardDiskDrive -VMName $vmName).Path

if ($vm.State -eq 'Running') {
    Stop-VM -Name $vmName -TurnOff -Force; Start-Sleep 3
    $out += "VM stopped for check"
}

try { Dismount-VHD -Path $mainDisk -ErrorAction Stop } catch {}
Mount-VHD -Path $mainDisk
$diskNum = (Get-Disk | Where-Object { $_.Location -eq $mainDisk }).Number
$vmLetter = (Get-Partition -DiskNumber $diskNum | Where-Object { $_.DriveLetter }).DriveLetter
$out += "Drive: ${vmLetter}:"
if (Test-Path "${vmLetter}:\spike-test.vhd") {
    $sz = [math]::Round((Get-Item "${vmLetter}:\spike-test.vhd").Length / 1MB)
    $out += "spike-test.vhd: ${sz} MB - EXISTS"
} else { $out += "spike-test.vhd: NOT FOUND" }
if (Test-Path "${vmLetter}:\grldr") { $out += "grldr: OK" }
if (Test-Path "${vmLetter}:\grldr.mbr") { $out += "grldr.mbr: OK" }
if (Test-Path "${vmLetter}:\menu.lst") { $out += "menu.lst: OK" }
if (Test-Path "${vmLetter}:\WuBoot-Spike\setup-boot.ps1") { $out += "setup-boot.ps1: OK" }
Dismount-VHD -Path $mainDisk
Start-VM -Name $vmName
$out += "VM restarted"
$out | Out-File "D:\WuBoot\scripts\stage0\spike2-check.txt" -Encoding utf8
