#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName = 'WuBoot-Spike-Win11'
$log = @()

try {
    # Restart VM
    Stop-VM -Name $vmName -Force -ErrorAction SilentlyContinue
    Start-Sleep 2
    Start-VM -Name $vmName
    $log += "VM restarted"

    # Get VM's virtual keyboard via WMI
    $vmObj = Get-WmiObject -Namespace 'root\virtualization\v2' `
        -Class 'Msvm_ComputerSystem' `
        -Filter "ElementName='$vmName'"
    $kb = $vmObj.GetRelated('Msvm_Keyboard')
    $log += "Got virtual keyboard"

    # Spam Enter key for 15 seconds to catch "Press any key" prompt
    $log += "Pressing Enter repeatedly for 15 seconds..."
    $end = (Get-Date).AddSeconds(15)
    $presses = 0
    while ((Get-Date) -lt $end) {
        $kb.PressKey(0x0D) | Out-Null  # Enter key scancode
        Start-Sleep -Milliseconds 200
        $kb.ReleaseKey(0x0D) | Out-Null
        Start-Sleep -Milliseconds 300
        $presses++
    }
    $log += "Pressed Enter $presses times"

    # Wait a moment then check state
    Start-Sleep 5
    $state = (Get-VM -Name $vmName).State
    $log += "VM state: $state"
    $log += "If Windows setup started, you should see it in vmconnect"

    # Open vmconnect
    vmconnect.exe localhost $vmName

} catch {
    $log += "ERROR: $_"
}

$log | Out-File -FilePath "D:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8
