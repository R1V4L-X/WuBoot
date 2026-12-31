#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName = 'WuBoot-Spike-Win11'
$vm = Get-WmiObject -Namespace 'root\virtualization\v2' -Class 'Msvm_ComputerSystem' -Filter "ElementName='$vmName'"
$kb = $vm.GetRelated('Msvm_Keyboard')

# Shift+F10 to open command prompt
$kb.PressKey(0x10) | Out-Null
Start-Sleep -Milliseconds 100
$kb.PressKey(0x79) | Out-Null
Start-Sleep -Milliseconds 100
$kb.ReleaseKey(0x79) | Out-Null
$kb.ReleaseKey(0x10) | Out-Null
Write-Output "Sent Shift+F10"
Start-Sleep 3

# Type: oobe\bypassnro
# Using TypeText method if available, otherwise key-by-key
foreach ($c in 'oobe\bypassnro'.ToCharArray()) {
    $vk = switch ($c) {
        '\' { 0xDC }
        default { [int][char]([char]::ToUpper($c)) }
    }
    $kb.PressKey($vk) | Out-Null
    Start-Sleep -Milliseconds 80
    $kb.ReleaseKey($vk) | Out-Null
    Start-Sleep -Milliseconds 80
}
Write-Output "Typed oobe\bypassnro"
Start-Sleep -Milliseconds 500

# Enter
$kb.PressKey(0x0D) | Out-Null
Start-Sleep -Milliseconds 100
$kb.ReleaseKey(0x0D) | Out-Null
Write-Output "Sent Enter - VM will restart OOBE with offline option"
