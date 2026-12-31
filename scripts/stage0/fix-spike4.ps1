#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName = 'WuBoot-Spike-ReBIOS'
$rebios = 'D:\WuBoot\third-party\bin\rebios\rebios.efi'

# Stop VM
$vm = Get-VM -Name $vmName
if ($vm.State -ne 'Off') { Stop-VM -Name $vmName -TurnOff -Force; Start-Sleep 2 }

$vhdPath = (Get-VMHardDiskDrive -VMName $vmName).Path
$out = @()
$out += "VHD: $vhdPath"

# Check rebios.efi
$out += "rebios.efi size: $([math]::Round((Get-Item $rebios).Length / 1KB)) KB"
$header = [System.IO.File]::ReadAllBytes($rebios)
if ($header[0] -eq 0x4D -and $header[1] -eq 0x5A) { $out += "rebios.efi: Valid PE/EFI binary (MZ header)" }
else { $out += "rebios.efi: NOT a valid PE! First bytes: $($header[0..3] -join ',')" }

# Mount and check
try { Dismount-VHD -Path $vhdPath -ErrorAction Stop } catch {}
Mount-VHD -Path $vhdPath
$diskNum = (Get-Disk | Where-Object { $_.Location -eq $vhdPath }).Number
$out += "Disk $diskNum partitions:"
Get-Partition -DiskNumber $diskNum | ForEach-Object {
    $out += "  #$($_.PartitionNumber): Type=$($_.GptType) Size=$([math]::Round($_.Size/1MB))MB Letter=$($_.DriveLetter)"
}

# Check EFI partition
$efiPart = Get-Partition -DiskNumber $diskNum | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' }
if (-not $efiPart) {
    $out += "ERROR: No EFI partition found!"
} else {
    if (-not $efiPart.DriveLetter) {
        $efiPart | Add-PartitionAccessPath -AssignDriveLetter
        $efiPart = Get-Partition -DiskNumber $diskNum -PartitionNumber $efiPart.PartitionNumber
    }
    $efiLetter = $efiPart.DriveLetter
    $out += "EFI partition: ${efiLetter}:"

    # List files
    $out += "EFI partition contents:"
    Get-ChildItem "${efiLetter}:\" -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
        $out += "  $($_.FullName) ($([math]::Round($_.Length/1KB)) KB)"
    }

    # Verify bootx64.efi
    $bootFile = "${efiLetter}:\EFI\Boot\bootx64.efi"
    if (Test-Path $bootFile) {
        $out += "bootx64.efi EXISTS: $([math]::Round((Get-Item $bootFile).Length/1KB)) KB"
    } else {
        $out += "bootx64.efi MISSING - recreating..."
        New-Item -ItemType Directory -Path "${efiLetter}:\EFI\Boot" -Force | Out-Null
        Copy-Item $rebios "${efiLetter}:\EFI\Boot\bootx64.efi" -Force
        $out += "bootx64.efi copied"
    }
}

Dismount-VHD -Path $vhdPath
Start-VM -Name $vmName
$out += "VM restarted"
$out | Out-File "D:\WuBoot\scripts\stage0\spike4-check.txt" -Encoding utf8
