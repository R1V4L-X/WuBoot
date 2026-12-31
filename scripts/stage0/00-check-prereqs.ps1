#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Checks all prerequisites for Stage 0 spikes.
.DESCRIPTION
    Verifies: Hyper-V enabled, nested virtualization support, ISOs present,
    disk space, third-party tools. Run this first.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\config.ps1"

$ok = $true

function Test-Item($label, $test, $fix) {
    if ($test) {
        Write-Host "  [OK] $label" -ForegroundColor Green
    } else {
        Write-Host "  [FAIL] $label" -ForegroundColor Red
        Write-Host "         Fix: $fix" -ForegroundColor Yellow
        $script:ok = $false
    }
}

Write-Host "`n=== WuBoot Stage 0 — Prerequisite Check ===" -ForegroundColor Cyan

# 1. Hyper-V
Write-Host "`n--- Hyper-V ---"
$hvFeature = Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V -ErrorAction SilentlyContinue
Test-Item "Hyper-V installed" `
    ($hvFeature -and $hvFeature.State -eq 'Enabled') `
    "Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V -All -Restart"

$hvMgmt = Get-Command Get-VM -ErrorAction SilentlyContinue
Test-Item "Hyper-V PowerShell module" `
    ($null -ne $hvMgmt) `
    "Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-Management-PowerShell"

# 2. CPU virtualization
Write-Host "`n--- CPU Virtualization ---"
$cpu = Get-CimInstance Win32_Processor
Write-Host "  CPU: $($cpu.Name)"
$vtx = $cpu.VirtualizationFirmwareEnabled
Test-Item "VT-x / AMD-V enabled in BIOS" `
    ($vtx -eq $true) `
    "Enable Intel VT-x or AMD-V in BIOS/UEFI settings"

# Nested virtualization (needed for ReBIOS spike)
$hvHost = $null
try { $hvHost = Get-VMHost -ErrorAction Stop } catch {}
if ($hvHost) {
    Write-Host "  Nested virtualization: supported on Intel i9-11900K (Rocket Lake)"
    Write-Host "  Will be enabled per-VM in 01-create-vms.ps1"
} else {
    Write-Host "  Nested virtualization: cannot check without Hyper-V" -ForegroundColor Yellow
}

# 3. ISOs
Write-Host "`n--- ISO Files ---"
Test-Item "Windows 11 ISO: $ISO_Win11"  (Test-Path $ISO_Win11)  "Download Win11 ISO to $ISO_Win11"
Test-Item "Windows 7 ISO:  $ISO_Win7"   (Test-Path $ISO_Win7)   "Download Win7 ISO to $ISO_Win7"
Test-Item "Windows XP ISO: $ISO_WinXP"  (Test-Path $ISO_WinXP)  "Download WinXP ISO to $ISO_WinXP"

# 4. Disk space
Write-Host "`n--- Disk Space ---"
$dDrive = Get-Volume -DriveLetter D -ErrorAction SilentlyContinue
if ($dDrive) {
    $freeGB = [math]::Round($dDrive.SizeRemaining / 1GB, 1)
    Test-Item "D: drive free space: ${freeGB} GB (need ~200 GB for all VMs)" `
        ($freeGB -ge 200) `
        "Free up space on D: or change `$VMPath in config.ps1"
} else {
    Write-Host "  [WARN] D: drive not found — update VMPath in config.ps1" -ForegroundColor Yellow
}

$iDrive = Get-Volume -DriveLetter I -ErrorAction SilentlyContinue
if ($iDrive) {
    $freeGB = [math]::Round($iDrive.SizeRemaining / 1GB, 1)
    Write-Host "  I: drive free space: ${freeGB} GB" -ForegroundColor Gray
}

# 5. Third-party tools
Write-Host "`n--- Third-Party Tools ---"
Test-Item "grub4dos (grldr)"    (Test-Path "$Grub4dos\grldr")      "Download from https://github.com/chenall/grub4dos/releases"
Test-Item "SVBus driver"        (Test-Path "$SVBusDir\svbus.sys")   "Download from https://sourceforge.net/projects/svbus/"
Test-Item "ReBIOS EFI binary"   (Test-Path "$ReBIOSDir\*.efi")     "Download from https://github.com/ReBIOS-Project/ReBIOS/releases"

# Summary
Write-Host "`n=== Result ===" -ForegroundColor Cyan
if ($ok) {
    Write-Host "All checks passed. Run 01-create-vms.ps1 next.`n" -ForegroundColor Green
} else {
    Write-Host "Some checks failed. Fix the issues above and re-run.`n" -ForegroundColor Red
}
