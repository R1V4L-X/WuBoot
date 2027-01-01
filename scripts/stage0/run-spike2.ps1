#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Spike 2: grub4dos + SVBus VHD boot on Windows 7.
    Uses offline registry edit to auto-run script at next login.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName  = 'WuBoot-Spike-Win7'
$isoPath = 'I:\ISOs\Win7.iso'
$log = @()

try {
    # Stop VM
    $vm = Get-VM -Name $vmName
    if ($vm.State -ne 'Off') {
        Stop-VM -Name $vmName -TurnOff -Force
        Start-Sleep 3
    }
    $log += "VM stopped"

    # Mount VM disk
    $mainDisk = (Get-VMHardDiskDrive -VMName $vmName).Path
    try { Dismount-VHD -Path $mainDisk -ErrorAction Stop } catch {}
    Mount-VHD -Path $mainDisk
    $diskNum = (Get-Disk | Where-Object { $_.Location -eq $mainDisk }).Number
    $vmLetter = (Get-Partition -DiskNumber $diskNum | Where-Object { $_.DriveLetter }).DriveLetter
    $log += "VM disk mounted as ${vmLetter}:"

    # Ensure files are there
    if (-not (Test-Path "${vmLetter}:\WuBoot-Spike\run-spike2.ps1")) {
        $log += "ERROR: spike script not on disk"
        throw "files missing"
    }
    $log += "Spike files confirmed on disk"

    # Make sure DVD is attached
    $dvd = Get-VMDvdDrive -VMName $vmName -ErrorAction SilentlyContinue
    if (-not $dvd) { Add-VMDvdDrive -VMName $vmName -Path $isoPath }
    elseif (-not $dvd.Path) { Set-VMDvdDrive -VMName $vmName -Path $isoPath }

    # Create a startup batch that runs the spike as SYSTEM via Task Scheduler
    $startupBat = @'
@echo off
echo Running WuBoot Spike 2...
schtasks /create /tn "WuBootSpike2" /tr "powershell -ExecutionPolicy Bypass -File C:\WuBoot-Spike\run-spike2.ps1" /sc once /st 00:00 /ru SYSTEM /f
schtasks /run /tn "WuBootSpike2"
echo Spike 2 scheduled. Results will be in C:\spike2-results.txt
timeout /t 5
'@
    [IO.File]::WriteAllText("${vmLetter}:\WuBoot-Spike\startup.bat", $startupBat)

    # Load VM's SOFTWARE registry hive
    $hivePath = "${vmLetter}:\Windows\System32\config\SOFTWARE"
    & reg load "HKLM\VM_SOFTWARE" $hivePath 2>&1 | Out-Null
    $log += "Registry hive loaded"

    # Add RunOnce key to run the startup batch as admin
    & reg add "HKLM\VM_SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce" /v "WuBootSpike2" /t REG_SZ /d "C:\WuBoot-Spike\startup.bat" /f 2>&1 | Out-Null
    $log += "RunOnce entry added"

    # Unload hive
    [GC]::Collect()
    Start-Sleep 2
    & reg unload "HKLM\VM_SOFTWARE" 2>&1 | Out-Null
    $log += "Registry hive unloaded"

    # Dismount
    Dismount-VHD -Path $mainDisk
    $log += "VM disk dismounted"

    # Start VM
    Start-VM -Name $vmName
    $log += "VM started — spike will run at next login"
    $log += ""
    $log += "Waiting for spike to complete (up to 10 minutes)..."
    $log | Out-File -FilePath "I:\WuBoot\scripts\stage0\spike2-results.log" -Encoding utf8

    # Open console
    vmconnect.exe localhost $vmName

    # Wait for the spike to complete
    # Win7 boot + login + DISM apply = ~5-8 minutes
    Start-Sleep 480

    $log += "Checking results..."

    # Stop VM and read results
    Stop-VM -Name $vmName -TurnOff -Force
    Start-Sleep 3

    Mount-VHD -Path $mainDisk
    $diskNum2 = (Get-Disk | Where-Object { $_.Location -eq $mainDisk }).Number
    $vmLetter2 = (Get-Partition -DiskNumber $diskNum2 | Where-Object { $_.DriveLetter }).DriveLetter

    if (Test-Path "${vmLetter2}:\spike2-results.txt") {
        $innerLog = Get-Content "${vmLetter2}:\spike2-results.txt"
        $log += ""
        $log += "=== Inner script results ==="
        $log += $innerLog
    } else {
        $log += "WARNING: No results yet"
        # Check what's on disk
        if (Test-Path "${vmLetter2}:\spike-test.vhd") { $log += "  spike-test.vhd EXISTS ($('{0:N0} MB' -f ((Get-Item "${vmLetter2}:\spike-test.vhd").Length / 1MB)))" }
        if (Test-Path "${vmLetter2}:\menu.lst") { $log += "  menu.lst EXISTS" }
        if (Test-Path "${vmLetter2}:\grldr") { $log += "  grldr EXISTS" }
        if (Test-Path "${vmLetter2}:\grldr.mbr") { $log += "  grldr.mbr EXISTS" }
    }

    Dismount-VHD -Path $mainDisk
    $log += "Done"

} catch {
    $log += "ERROR: $_"
    $log += $_.ScriptStackTrace
}

$log | Out-File -FilePath "I:\WuBoot\scripts\stage0\spike2-results.log" -Encoding utf8
Write-Output ($log -join "`n")
