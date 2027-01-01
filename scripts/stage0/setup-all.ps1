#Requires -RunAsAdministrator
<#
.SYNOPSIS
    All-in-one Stage 0 setup: creates VMs, configures networking, starts VMs.
.DESCRIPTION
    Run this script as Administrator. It will:
    1. Create an internal Hyper-V switch
    2. Create 4 VMs for spike testing
    3. Take clean snapshots
    4. Start the Win11 VM first (the simplest spike)
    Output is logged to setup-all.log in the same directory.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$logFile = Join-Path $PSScriptRoot "setup-all.log"
Start-Transcript -Path $logFile -Force

try {

# --- Configuration ---
$VMPath    = "I:\WuBoot-VMs"
$VHDPath   = "I:\WuBoot-VMs\Disks"
$VMSwitch  = "WuBoot-Internal"

$ISO_Win11 = "I:\ISOs\Win11.iso"
$ISO_Win7  = "I:\ISOs\Win7.iso"
$ISO_WinXP = "I:\ISOs\WinXP.iso"

$VMs = @(
    @{
        Name       = "WuBoot-Spike-Win11"
        Generation = 2
        Ram        = 4GB
        DiskSize   = 60GB
        ISO        = $ISO_Win11
        NestedVirt = $false
        Purpose    = "Spike 1: Win11 native VHDX boot"
    },
    @{
        Name       = "WuBoot-Spike-Win7"
        Generation = 1
        Ram        = 2GB
        DiskSize   = 40GB
        ISO        = $ISO_Win7
        NestedVirt = $false
        Purpose    = "Spike 2: Win7 Home + SVBus + grub4dos"
    },
    @{
        Name       = "WuBoot-Spike-WinXP"
        Generation = 1
        Ram        = 1GB
        DiskSize   = 20GB
        ISO        = $ISO_WinXP
        NestedVirt = $false
        Purpose    = "Spike 3: XP + SVBus + grub4dos"
    },
    @{
        Name       = "WuBoot-Spike-ReBIOS"
        Generation = 2
        Ram        = 4GB
        DiskSize   = 60GB
        ISO        = $ISO_Win11
        NestedVirt = $true
        Purpose    = "Spike 4: XP via ReBIOS (host: Win11, nested virt)"
    }
)

# --- Create directories ---
Write-Host "Creating directories..." -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $VMPath | Out-Null
New-Item -ItemType Directory -Force -Path $VHDPath | Out-Null

# --- Create switch ---
$sw = Get-VMSwitch -Name $VMSwitch -ErrorAction SilentlyContinue
if (-not $sw) {
    Write-Host "Creating internal switch: $VMSwitch" -ForegroundColor Cyan
    New-VMSwitch -Name $VMSwitch -SwitchType Internal | Out-Null
} else {
    Write-Host "Switch '$VMSwitch' already exists" -ForegroundColor Yellow
}

# --- Create VMs ---
foreach ($spec in $VMs) {
    $name = $spec.Name

    if (Get-VM -Name $name -ErrorAction SilentlyContinue) {
        Write-Host "`nVM '$name' already exists - skipping" -ForegroundColor Yellow
        continue
    }

    Write-Host "`n=== Creating: $name ===" -ForegroundColor Green
    Write-Host "  Purpose: $($spec.Purpose)"
    Write-Host "  Gen$($spec.Generation), $([math]::Round($spec.Ram/1GB))GB RAM, $([math]::Round($spec.DiskSize/1GB))GB disk"

    $vhdFile = Join-Path $VHDPath "$name.vhdx"
    New-VHD -Path $vhdFile -SizeBytes $spec.DiskSize -Dynamic | Out-Null

    $vm = New-VM -Name $name -Generation $spec.Generation `
        -MemoryStartupBytes $spec.Ram `
        -VHDPath $vhdFile `
        -SwitchName $VMSwitch `
        -Path $VMPath

    Set-VM -VM $vm -ProcessorCount 2 -DynamicMemory

    if ($spec.Generation -eq 2) {
        Set-VMFirmware -VM $vm -EnableSecureBoot Off
    }

    if ($spec.NestedVirt) {
        Write-Host "  Enabling nested virtualization..."
        Set-VMProcessor -VM $vm -ExposeVirtualizationExtensions $true
    }

    # Attach ISO
    $isoPath = $spec.ISO
    if ($isoPath -and (Test-Path $isoPath)) {
        Write-Host "  Attaching ISO: $isoPath"
        if ($spec.Generation -eq 1) {
            Set-VMDvdDrive -VMName $name -Path $isoPath
        } else {
            Add-VMDvdDrive -VMName $name -Path $isoPath
            $dvd = Get-VMDvdDrive -VMName $name
            Set-VMFirmware -VMName $name -FirstBootDevice $dvd
        }
    } elseif ($isoPath) {
        Write-Host "  [WARN] ISO not found: $isoPath" -ForegroundColor Yellow
    }

    # Snapshot
    Checkpoint-VM -VM $vm -SnapshotName "Clean - before OS install"
    Write-Host "  Snapshot 'Clean' created" -ForegroundColor Green
}

# --- Summary ---
Write-Host "`n`n=== VM Summary ===" -ForegroundColor Cyan
Get-VM | Where-Object { $_.Name -match 'WuBoot' } | Format-Table Name, Generation, State, @{N='RAM_GB';E={$_.MemoryStartup/1GB}}, @{N='Status';E={$_.Status}} -AutoSize

Write-Host "`n=== Next Steps ===" -ForegroundColor Green
Write-Host "1. Open Hyper-V Manager"
Write-Host "2. Connect to each VM and install the OS from the attached ISO"
Write-Host "3. After each OS install, take a snapshot named 'OS installed'"
Write-Host "4. Copy the spike scripts from I:\WuBoot\scripts\stage0\inner\ into each VM"
Write-Host "5. Run the corresponding spike script inside each VM"

} finally {
    Stop-Transcript
}
