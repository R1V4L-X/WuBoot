$vmName = 'WuBoot-Spike-ReBIOS'
$vm = Get-VM -Name $vmName
if ($vm.State -ne 'Off') { Stop-VM -Name $vmName -TurnOff -Force; Start-Sleep 3 }
$vhdPath = (Get-VMHardDiskDrive -VMName $vmName).Path
try { Dismount-VHD -Path $vhdPath -ErrorAction Stop } catch {}
Mount-VHD -Path $vhdPath
$dn = (Get-Disk | Where-Object { $_.Location -eq $vhdPath }).Number
$parts = Get-Partition -DiskNumber $dn
$result = @("Partitions on disk $dn :")
foreach ($p in $parts) { $result += "  #$($p.PartitionNumber) Type=$($p.GptType) Size=$([math]::Round($p.Size/1MB))MB DL=$($p.DriveLetter)" }
$efi = $parts | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' }
if ($efi -and -not $efi.DriveLetter) {
    Add-PartitionAccessPath -DiskNumber $dn -PartitionNumber $efi.PartitionNumber -AssignDriveLetter
    $efi = Get-Partition -DiskNumber $dn -PartitionNumber $efi.PartitionNumber
}
if ($efi.DriveLetter) {
    $el = $efi.DriveLetter
    $result += "EFI drive: ${el}:"
    Get-ChildItem "${el}:\" -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object { $result += "  $($_.FullName)" }
}
Dismount-VHD -Path $vhdPath
$result | Out-File "I:\WuBoot\scripts\stage0\spike4-check.txt" -Encoding utf8
