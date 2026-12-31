#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName  = 'WuBoot-Spike-Win7'
$isoPath = 'I:\ISOs\Win7.iso'

# Stop VM
$vm = Get-VM -Name $vmName
if ($vm.State -ne 'Off') { Stop-VM -Name $vmName -TurnOff -Force; Start-Sleep 3 }

# Restore clean state
Restore-VMSnapshot -VMName $vmName -Name "OS installed" -Confirm:$false
Start-Sleep 3

# Mount disk
$mainDisk = (Get-VMHardDiskDrive -VMName $vmName).Path
try { Dismount-VHD -Path $mainDisk -ErrorAction Stop } catch {}
Mount-VHD -Path $mainDisk
$diskNum = (Get-Disk | Where-Object { $_.Location -eq $mainDisk }).Number
$vmLetter = (Get-Partition -DiskNumber $diskNum | Where-Object { $_.DriveLetter }).DriveLetter
Write-Output "VM disk: ${vmLetter}:"

# Create directories
New-Item -Path "${vmLetter}:\WuBoot-Spike\svbus" -ItemType Directory -Force | Out-Null
New-Item -Path "${vmLetter}:\WuBoot-Spike\grub4dos" -ItemType Directory -Force | Out-Null

# Copy SVBus + grub4dos
Copy-Item "D:\WuBoot\third-party\bin\svbus\*" "${vmLetter}:\WuBoot-Spike\svbus\" -Force
Copy-Item "D:\WuBoot\third-party\bin\grub4dos\grldr" "${vmLetter}:\WuBoot-Spike\grub4dos\" -Force
Copy-Item "D:\WuBoot\third-party\bin\grub4dos\grldr.mbr" "${vmLetter}:\WuBoot-Spike\grub4dos\" -Force
Copy-Item "D:\WuBoot\third-party\bin\grub4dos\grldr" "${vmLetter}:\grldr" -Force
Copy-Item "D:\WuBoot\third-party\bin\grub4dos\grldr.mbr" "${vmLetter}:\grldr.mbr" -Force

# Copy inner spike script
Copy-Item "D:\WuBoot\scripts\stage0\run-spike2-inner.ps1" "${vmLetter}:\WuBoot-Spike\run-spike2.ps1" -Force

# Attach DVD
$dvd = Get-VMDvdDrive -VMName $vmName -ErrorAction SilentlyContinue
if (-not $dvd) { Add-VMDvdDrive -VMName $vmName -Path $isoPath }
elseif (-not $dvd.Path) { Set-VMDvdDrive -VMName $vmName -Path $isoPath }

# Dismount
Dismount-VHD -Path $mainDisk

# Start VM
Start-VM -Name $vmName
vmconnect.exe localhost $vmName

Write-Output "Done! Files copied, VM started."
Write-Output "Login as WuBoot, open admin PowerShell, run:"
Write-Output "  powershell -ExecutionPolicy Bypass -File C:\WuBoot-Spike\run-spike2.ps1"
