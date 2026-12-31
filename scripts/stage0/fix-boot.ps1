#Requires -RunAsAdministrator
$vmName = 'WuBoot-Spike-Win11'
$isoPath = 'I:\ISOs\Win11.iso'
$log = @()

try {
    Stop-VM -Name $vmName -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
    $log += "VM stopped"

    # Disable Secure Boot (certificate mismatch with newer Win11 ISOs)
    Set-VMFirmware -VMName $vmName -EnableSecureBoot Off
    $log += "Secure Boot: OFF"

    # Remove all DVD drives and re-add fresh
    Get-VMDvdDrive -VMName $vmName | Remove-VMDvdDrive
    Add-VMDvdDrive -VMName $vmName -Path $isoPath
    $log += "DVD re-attached: $isoPath"

    # Set DVD as first boot device
    $dvd = Get-VMDvdDrive -VMName $vmName
    Set-VMFirmware -VMName $vmName -FirstBootDevice $dvd
    $log += "Boot order: DVD first"

    # Verify firmware boot order
    $fw = Get-VMFirmware -VMName $vmName
    foreach ($entry in $fw.BootOrder) {
        $log += "  Boot: $($entry.BootType) - $($entry.Device)"
    }

    # Start VM
    Start-VM -Name $vmName
    Start-Sleep -Seconds 3
    $vm = Get-VM -Name $vmName
    $log += "VM State: $($vm.State)"

    vmconnect.exe localhost $vmName
    $log += "Console opened"
} catch {
    $log += "ERROR: $_"
}

$log | Out-File -FilePath "D:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8
