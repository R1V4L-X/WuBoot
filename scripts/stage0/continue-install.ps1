#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName = 'WuBoot-Spike-Win11'
$log = @()

function Get-VMKeyboard {
    param([string]$VMName)
    $vm = Get-WmiObject -Namespace 'root\virtualization\v2' `
        -Class 'Msvm_ComputerSystem' -Filter "ElementName='$VMName'"
    return $vm.GetRelated('Msvm_Keyboard')
}

function Press-Key {
    param($kb, [int]$scanCode, [int]$delayMs = 200)
    $kb.PressKey($scanCode) | Out-Null
    Start-Sleep -Milliseconds 100
    $kb.ReleaseKey($scanCode) | Out-Null
    Start-Sleep -Milliseconds $delayMs
}

$TAB   = 0x09
$ENTER = 0x0D
$SPACE = 0x20
$DOWN  = 0x28

try {
    $kb = Get-VMKeyboard -VMName $vmName
    $log += "Got keyboard"

    # Currently on Product Key screen
    # Need to Tab to "I don't have a product key" link and press Enter
    # The focus might be on the product key input field
    # Tab through: input field -> privacy statement -> "I don't have a product key" link
    $log += "Navigating Product Key screen..."
    for ($i = 0; $i -lt 8; $i++) {
        Press-Key $kb $TAB 400
        $log += "  Tab $($i+1)"
    }
    Press-Key $kb $ENTER 500
    $log += "  Pressed Enter (should hit 'I don't have a product key')"
    Start-Sleep 5

    # Take a moment to let the screen change, then try to continue
    # If we're now on edition selection, select Pro and continue
    $log += "Trying edition selection..."
    # Navigate down in list to Windows 11 Pro
    for ($i = 0; $i -lt 4; $i++) { Press-Key $kb $DOWN 300 }
    $log += "  Moved down 4 times in list"
    Start-Sleep 1

    # Tab to Next
    for ($i = 0; $i -lt 5; $i++) { Press-Key $kb $TAB 300 }
    Press-Key $kb $ENTER 500
    $log += "  Pressed Next on edition"
    Start-Sleep 5

    # License terms - check box and Next
    $log += "License terms..."
    # Tab to checkbox
    for ($i = 0; $i -lt 2; $i++) { Press-Key $kb $TAB 300 }
    Press-Key $kb $SPACE 300
    $log += "  Checked accept"
    Start-Sleep 1
    Press-Key $kb $TAB 300
    Press-Key $kb $ENTER 500
    $log += "  Pressed Next"
    Start-Sleep 5

    # Install type: Custom (second option)
    $log += "Install type..."
    Press-Key $kb $TAB 300  # First tab goes to Upgrade
    Press-Key $kb $TAB 300  # Second tab goes to Custom
    Press-Key $kb $ENTER 500
    $log += "  Selected Custom"
    Start-Sleep 5

    # Disk selection - just click Next
    $log += "Disk selection..."
    for ($i = 0; $i -lt 5; $i++) { Press-Key $kb $TAB 300 }
    Press-Key $kb $ENTER 500
    $log += "  Pressed Next"
    Start-Sleep 3

    $log += ""
    $log += "=== Done - check vmconnect ==="

} catch {
    $log += "ERROR: $_"
}

$log | Out-File -FilePath "I:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8
