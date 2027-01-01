# Dismount all VHDs that might be holding the file
$w7Disk = "I:\WuBoot-VMs\Disks\WuBoot-Spike-Win7_C8DBACB3-C38C-4FDB-899F-67D84D5D6D35.avhdx"
$mainDisk = (Get-VMHardDiskDrive -VMName 'WuBoot-Spike-Win7').Path
Get-Disk | Where-Object { $_.Location -and $_.Location -ne '' } | ForEach-Object {
    Write-Output "Mounted: $($_.Location)"
    try { Dismount-VHD -Path $_.Location -ErrorAction Stop; Write-Output "  Dismounted" } catch { Write-Output "  Skip: $_" }
}
Start-Sleep 2
Start-VM -Name 'WuBoot-Spike-Win7'
Write-Output "VM started"
