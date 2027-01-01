#Requires -RunAsAdministrator
$vmName = 'WuBoot-Spike-Win11'
$log = @()
try {
    $vm = Get-VM -Name $vmName
    $log += "State: $($vm.State)"
    $log += "RAM: $($vm.MemoryStartup/1GB)GB"

    $fw = Get-VMFirmware -VMName $vmName
    $log += "SecureBoot: $($fw.SecureBoot)"

    # Check TPM via Get-VMSecurity
    try {
        $sec = Get-VMSecurity -VMName $vmName
        $log += "TPM Enabled: $($sec.TpmEnabled)"
        $log += "KeyProtector: $($sec.KpsEnabled)"
    } catch { $log += "Security Error: $_" }

    $vhd = (Get-VMHardDiskDrive -VMName $vmName).Path
    $info = Get-VHD -Path $vhd
    $log += "Disk: $([math]::Round($info.Size/1GB))GB"

    $dvd = Get-VMDvdDrive -VMName $vmName
    $log += "DVD: $($dvd.Path)"

    $snaps = Get-VMSnapshot -VMName $vmName
    $log += "Snapshots: $(($snaps | ForEach-Object { $_.Name }) -join ', ')"

    # Try to start the VM
    if ($vm.State -eq 'Off') {
        $log += "--- Starting VM ---"
        try {
            Start-VM -Name $vmName
            Start-Sleep -Seconds 3
            $vm2 = Get-VM -Name $vmName
            $log += "New State: $($vm2.State)"
        } catch {
            $log += "Start Error: $_"
        }
    }
} catch {
    $log += "ERROR: $_"
}
$log | Out-File -FilePath "I:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8
