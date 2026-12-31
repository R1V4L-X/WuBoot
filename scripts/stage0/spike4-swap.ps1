$vmName = 'WuBoot-Spike-ReBIOS'
Stop-VM -Name $vmName -TurnOff -Force -ErrorAction SilentlyContinue; Start-Sleep 2
$vhdPath = (Get-VMHardDiskDrive -VMName $vmName).Path
try { Dismount-VHD -Path $vhdPath -ErrorAction Stop } catch {}
Mount-VHD -Path $vhdPath
$dn = (Get-Disk | Where-Object { $_.Location -eq $vhdPath }).Number
$efi = Get-Partition -DiskNumber $dn | Where-Object { $_.GptType -eq "{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}" }
if (-not $efi.DriveLetter) { Add-PartitionAccessPath -DiskNumber $dn -PartitionNumber $efi.PartitionNumber -AssignDriveLetter; $efi = Get-Partition -DiskNumber $dn -PartitionNumber $efi.PartitionNumber }
$el = $efi.DriveLetter

# Save rebios as backup, use grub4dos UEFI as bootx64.efi
Rename-Item "${el}:\EFI\Boot\bootx64.efi" "${el}:\EFI\Boot\rebios.efi.bak" -Force
Copy-Item "${el}:\EFI\Boot\grubx64.efi" "${el}:\EFI\Boot\bootx64.efi" -Force
"Swapped: bootx64.efi is now grub4dos UEFI"
Dismount-VHD -Path $vhdPath
Start-VM -Name $vmName
"VM started with grub4dos UEFI as default boot"
