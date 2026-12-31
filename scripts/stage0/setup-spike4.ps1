#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Spike 4: Test ReBIOS (SeaBIOS over hypervisor) on UEFI Gen2 VM.
    Chain: UEFI → rebios.efi → SeaBIOS → grub4dos → VHD boot
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName   = 'WuBoot-Spike-ReBIOS'
$vmDir    = 'D:\Hyper-V\WuBoot-Spike-ReBIOS'
$vhdPath  = "$vmDir\ReBIOS-Disk.vhdx"
$rebios   = 'D:\WuBoot\third-party\bin\rebios\rebios.efi'
$grubDir  = 'D:\WuBoot\third-party\bin\grub4dos'

# Clean up old VM
$old = Get-VM -Name $vmName -ErrorAction SilentlyContinue
if ($old) {
    if ($old.State -ne 'Off') { Stop-VM -Name $vmName -TurnOff -Force; Start-Sleep 2 }
    Remove-VM -Name $vmName -Force
}
if (Test-Path $vmDir) { Remove-Item $vmDir -Recurse -Force }
New-Item -ItemType Directory -Path $vmDir -Force | Out-Null

# Create VHDX
New-VHD -Path $vhdPath -SizeBytes 20GB -Dynamic | Out-Null
Write-Output "VHDX created"

# Create Gen2 VM (UEFI)
New-VM -Name $vmName -MemoryStartupBytes 2GB -VHDPath $vhdPath -Generation 2 -Path $vmDir | Out-Null
Set-VM -Name $vmName -ProcessorCount 2

# Enable nested virtualization (ReBIOS uses a hypervisor)
Set-VMProcessor -VMName $vmName -ExposeVirtualizationExtensions $true
Write-Output "Nested virtualization enabled"

# Disable Secure Boot (ReBIOS is not signed for Microsoft UEFI)
Set-VMFirmware -VMName $vmName -EnableSecureBoot Off
Write-Output "Secure Boot disabled"

# Mount VHDX and set up partitions
Mount-VHD -Path $vhdPath
$diskNum = (Get-Disk | Where-Object { $_.Location -eq $vhdPath }).Number
Initialize-Disk -Number $diskNum -PartitionStyle GPT

# EFI System Partition (100MB)
$efiPart = New-Partition -DiskNumber $diskNum -Size 100MB -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -AssignDriveLetter
Format-Volume -DriveLetter $efiPart.DriveLetter -FileSystem FAT32 -NewFileSystemLabel "EFI" -Confirm:$false | Out-Null
$efiLetter = $efiPart.DriveLetter
Write-Output "EFI partition: ${efiLetter}:"

# Data partition (rest)
$dataPart = New-Partition -DiskNumber $diskNum -UseMaximumSize -AssignDriveLetter
Format-Volume -DriveLetter $dataPart.DriveLetter -FileSystem NTFS -NewFileSystemLabel "Data" -Confirm:$false | Out-Null
$dataLetter = $dataPart.DriveLetter
Write-Output "Data partition: ${dataLetter}:"

# Place ReBIOS as default UEFI boot application
New-Item -ItemType Directory -Path "${efiLetter}:\EFI\Boot" -Force | Out-Null
Copy-Item $rebios "${efiLetter}:\EFI\Boot\bootx64.efi" -Force
Write-Output "ReBIOS installed as default UEFI boot"

# Place grub4dos on data partition (for after ReBIOS provides BIOS)
Copy-Item "$grubDir\grldr" "${dataLetter}:\grldr" -Force
Copy-Item "$grubDir\grldr.mbr" "${dataLetter}:\grldr.mbr" -Force

# Simple grub4dos menu — just test if we get to grub4dos prompt
$menu = @"
timeout 30
default 0

title Test: grub4dos is running on ReBIOS!
pause --wait=10 SUCCESS: grub4dos running via ReBIOS UEFI-to-BIOS chain!
halt

title Command line
commandline
"@
[IO.File]::WriteAllText("${dataLetter}:\menu.lst", $menu)
Write-Output "grub4dos files placed on data partition"

# Also place grub4dos UEFI version on EFI partition as fallback test
if (Test-Path "$grubDir\grub4dos-uefi-x64.efi") {
    Copy-Item "$grubDir\grub4dos-uefi-x64.efi" "${efiLetter}:\EFI\Boot\grubx64.efi" -Force
    Write-Output "grub4dos UEFI also placed as fallback"
}

Dismount-VHD -Path $vhdPath
Write-Output "VHDX dismounted"

# Start VM
Start-VM -Name $vmName
Write-Output ""
Write-Output "=== VM started ==="
Write-Output "Expected chain: UEFI -> rebios.efi -> SeaBIOS -> ???"
Write-Output "If ReBIOS works: SeaBIOS will try to boot from MBR"
Write-Output "Watch the VM console for SeaBIOS output"
