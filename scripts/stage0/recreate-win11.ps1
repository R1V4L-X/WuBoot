#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName  = 'WuBoot-Spike-Win11'
$vmPath  = 'I:\WuBoot-VMs'
$vhdPath = 'I:\WuBoot-VMs\Disks'
$isoPath = 'I:\ISOs\Win11.iso'
$switch  = 'WuBoot-Internal'
$log = @()

try {
    # Remove old VM completely
    $old = Get-VM -Name $vmName -ErrorAction SilentlyContinue
    if ($old) {
        if ($old.State -ne 'Off') { Stop-VM -Name $vmName -Force; Start-Sleep 3 }
        # Remove all snapshots first
        Get-VMSnapshot -VMName $vmName | Remove-VMSnapshot -Confirm:$false
        Start-Sleep 2
        # Get VHD paths before removing VM
        $oldDisks = (Get-VMHardDiskDrive -VMName $vmName).Path
        Remove-VM -Name $vmName -Force
        # Clean up old disk files
        foreach ($d in $oldDisks) {
            if (Test-Path $d) { Remove-Item $d -Force }
        }
        # Clean up any remaining avhdx files
        Get-ChildItem "$vhdPath\$vmName*" -ErrorAction SilentlyContinue | Remove-Item -Force
        $log += "Old VM removed"
    }

    # Create fresh VHD - 64GB dynamic
    $vhdFile = Join-Path $vhdPath "$vmName.vhdx"
    New-VHD -Path $vhdFile -SizeBytes 64GB -Dynamic | Out-Null
    $log += "VHD created: 64GB dynamic"

    # Create VM - Gen2
    $vm = New-VM -Name $vmName -Generation 2 `
        -MemoryStartupBytes 4GB `
        -VHDPath $vhdFile `
        -SwitchName $switch `
        -Path $vmPath
    Set-VM -VM $vm -ProcessorCount 2 -DynamicMemory
    $log += "VM created: Gen2, 4GB RAM, 2 CPU"

    # Add TPM
    Set-VMKeyProtector -VMName $vmName -NewLocalKeyProtector
    Enable-VMTPM -VMName $vmName
    $log += "TPM enabled"

    # Secure Boot ON with MicrosoftWindows template
    Set-VMFirmware -VMName $vmName -EnableSecureBoot On -SecureBootTemplate "MicrosoftWindows"
    $log += "Secure Boot: ON (MicrosoftWindows template)"

    # Add DVD drive with ISO and set as first boot device
    Add-VMDvdDrive -VMName $vmName -Path $isoPath
    $dvd = Get-VMDvdDrive -VMName $vmName
    Set-VMFirmware -VMName $vmName -FirstBootDevice $dvd
    $log += "DVD added: $isoPath (first boot device)"

    # Take clean snapshot
    Checkpoint-VM -VM (Get-VM $vmName) -SnapshotName "Clean - before OS install"
    $log += "Snapshot created"

    # Start VM
    Start-VM -Name $vmName
    Start-Sleep 5
    $state = (Get-VM -Name $vmName).State
    $log += "VM started: $state"

    # Open console (non-elevated vmconnect)
    vmconnect.exe localhost $vmName
    $log += "Console opened"

} catch {
    $log += "ERROR: $_"
}

$log | Out-File -FilePath "I:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8
