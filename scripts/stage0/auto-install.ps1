#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Automates Windows 11 setup via Hyper-V WMI virtual keyboard only (Tab/Enter/Space).
    The VM must already be showing the Win11 setup "Select language settings" screen.
#>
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
    param($kb, [int]$scanCode, [int]$delayMs = 150)
    $kb.PressKey($scanCode) | Out-Null
    Start-Sleep -Milliseconds 100
    $kb.ReleaseKey($scanCode) | Out-Null
    Start-Sleep -Milliseconds $delayMs
}

# Scan codes
$TAB   = 0x09
$ENTER = 0x0D
$SPACE = 0x20
$DOWN  = 0x28  # VK_DOWN
$ESC   = 0x1B

try {
    $kb = Get-VMKeyboard -VMName $vmName
    $log += "Got VM keyboard"

    # ===== Step 1: Language Settings =====
    # Focus is on language dropdown. Tab to "Next" button and press Enter.
    $log += "Step 1: Language Settings - pressing Tab to Next, then Enter"
    # Tab past: Language dropdown, Time format dropdown, Keyboard dropdown, Next button
    for ($i = 0; $i -lt 5; $i++) { Press-Key $kb $TAB 300 }
    Press-Key $kb $ENTER 300
    Start-Sleep 3
    $log += "  Clicked Next"

    # ===== Step 2: Install Now =====
    $log += "Step 2: Install Now"
    # The "Install now" button should be focused or reachable via Tab
    Start-Sleep 2
    Press-Key $kb $ENTER 300
    Start-Sleep 8
    $log += "  Clicked Install Now"

    # ===== Step 3: Product Key =====
    $log += "Step 3: Product Key - selecting 'I don't have a product key'"
    # Tab to the "I don't have a product key" link
    for ($i = 0; $i -lt 3; $i++) { Press-Key $kb $TAB 300 }
    Press-Key $kb $ENTER 300
    Start-Sleep 5
    $log += "  Skipped product key"

    # ===== Step 4: Select Windows Edition =====
    $log += "Step 4: Select Windows edition"
    # List of editions, need to select Pro (usually 5th: Home, Home N, Education, Education N, Pro)
    # First item is selected by default, press Down to get to Pro
    for ($i = 0; $i -lt 4; $i++) { Press-Key $kb $DOWN 200 }
    Start-Sleep 1
    # Tab to Next button
    for ($i = 0; $i -lt 2; $i++) { Press-Key $kb $TAB 300 }
    Press-Key $kb $ENTER 300
    Start-Sleep 5
    $log += "  Selected edition and clicked Next"

    # ===== Step 5: License Terms =====
    $log += "Step 5: Accept license"
    # Tab to checkbox, Space to check, Tab to Next, Enter
    Press-Key $kb $TAB 300
    Press-Key $kb $SPACE 300
    Start-Sleep 1
    Press-Key $kb $TAB 300
    Press-Key $kb $ENTER 300
    Start-Sleep 5
    $log += "  Accepted license"

    # ===== Step 6: Installation Type =====
    $log += "Step 6: Custom install"
    # Two options: Upgrade / Custom. Tab to Custom and Enter
    Press-Key $kb $TAB 300
    Press-Key $kb $ENTER 300
    Start-Sleep 3
    $log += "  Selected Custom"

    # ===== Step 7: Disk Selection =====
    $log += "Step 7: Disk selection - clicking Next"
    # Single disk should be selected, Tab to Next
    for ($i = 0; $i -lt 3; $i++) { Press-Key $kb $TAB 300 }
    Press-Key $kb $ENTER 300
    Start-Sleep 3
    $log += "  Clicked Next on disk"

    $log += ""
    $log += "=== Automation complete ==="
    $log += "Windows should be installing now (15-30 min)"
    $log += "Check vmconnect to verify"

} catch {
    $log += "ERROR: $_"
}

$log | Out-File -FilePath "D:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8
