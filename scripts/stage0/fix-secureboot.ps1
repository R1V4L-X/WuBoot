#Requires -RunAsAdministrator
$vmName = 'WuBoot-Spike-Win11'
$log = @()

try {
    # Stop VM
    Stop-VM -Name $vmName -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    $log += "VM stopped"

    # Fix Secure Boot template: MicrosoftWindows is needed for Windows ISOs
    Set-VMFirmware -VMName $vmName -EnableSecureBoot On -SecureBootTemplate "MicrosoftWindows"
    $log += "SecureBoot template: MicrosoftWindows"

    # Verify DVD is first boot device
    $dvd = Get-VMDvdDrive -VMName $vmName
    Set-VMFirmware -VMName $vmName -FirstBootDevice $dvd
    $log += "Boot order: DVD first (ISO: $($dvd.Path))"

    # Start VM
    Start-VM -Name $vmName
    Start-Sleep -Seconds 3
    $vm = Get-VM -Name $vmName
    $log += "VM State: $($vm.State)"

    # Open console
    vmconnect.exe localhost $vmName
    $log += "Console opened"
} catch {
    $log += "ERROR: $_"
}

$log | Out-File -FilePath "D:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8
