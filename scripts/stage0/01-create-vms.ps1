#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Creates Hyper-V VMs for all Stage 0 spikes.
.DESCRIPTION
    Creates four VMs:
      - Win11 (Gen2/UEFI) for native VHDX boot spike
      - Win7  (Gen1/BIOS) for SVBus spike
      - WinXP (Gen1/BIOS) for SVBus spike
      - ReBIOS (Gen2/UEFI + nested virt) for ReBIOS spike
    Each VM gets a snapshot after creation so you can reset easily.
    Does NOT install Windows — that's a manual step (attach ISO, boot, install).
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\config.ps1"

# Create directories
New-Item -ItemType Directory -Force -Path $VMPath | Out-Null
New-Item -ItemType Directory -Force -Path $VHDPath | Out-Null

# Create internal switch if missing
$sw = Get-VMSwitch -Name $VMSwitch -ErrorAction SilentlyContinue
if (-not $sw) {
    Write-Host "Creating internal switch: $VMSwitch"
    New-VMSwitch -Name $VMSwitch -SwitchType Internal
}

function New-SpikeVM {
    param(
        [string]$Name,
        [int64]$Ram,
        [int64]$DiskSize,
        [int]$Generation,
        [string]$IsoPath,
        [switch]$NestedVirt
    )

    if (Get-VM -Name $Name -ErrorAction SilentlyContinue) {
        Write-Host "VM '$Name' already exists — skipping" -ForegroundColor Yellow
        return
    }

    Write-Host "`nCreating VM: $Name (Gen$Generation, $([math]::Round($Ram/1GB))GB RAM)" -ForegroundColor Cyan

    $vhdFile = Join-Path $VHDPath "$Name.vhdx"
    New-VHD -Path $vhdFile -SizeBytes $DiskSize -Dynamic | Out-Null

    $vm = New-VM -Name $Name -Generation $Generation -MemoryStartupBytes $Ram `
        -VHDPath $vhdFile -SwitchName $VMSwitch -Path $VMPath

    Set-VM -VM $vm -ProcessorCount 2 -DynamicMemory

    if ($Generation -eq 2) {
        Set-VMFirmware -VM $vm -EnableSecureBoot Off
    }

    if ($NestedVirt) {
        Write-Host "  Enabling nested virtualization"
        Set-VMProcessor -VM $vm -ExposeVirtualizationExtensions $true
    }

    if ($IsoPath -and (Test-Path $IsoPath)) {
        Write-Host "  Attaching ISO: $IsoPath"
        if ($Generation -eq 1) {
            Set-VMDvdDrive -VMName $Name -Path $IsoPath
        } else {
            Add-VMDvdDrive -VMName $Name -Path $IsoPath
            $dvd = Get-VMDvdDrive -VMName $Name
            Set-VMFirmware -VMName $Name -FirstBootDevice $dvd
        }
    } elseif ($IsoPath) {
        Write-Host "  [WARN] ISO not found: $IsoPath — attach manually" -ForegroundColor Yellow
    }

    Checkpoint-VM -VM $vm -SnapshotName "Clean — before OS install"
    Write-Host "  Created with snapshot 'Clean'" -ForegroundColor Green
}

# --- Spike 1: Windows 11 (Gen2 / UEFI) ---
New-SpikeVM -Name $VM_Win11 -Ram $RAM_Win11 -DiskSize $Disk_Win11 `
    -Generation 2 -IsoPath $ISO_Win11

# --- Spike 2: Windows 7 (Gen1 / BIOS) ---
New-SpikeVM -Name $VM_Win7 -Ram $RAM_Win7 -DiskSize $Disk_Win7 `
    -Generation 1 -IsoPath $ISO_Win7

# --- Spike 3: Windows XP (Gen1 / BIOS) ---
New-SpikeVM -Name $VM_WinXP -Ram $RAM_WinXP -DiskSize $Disk_WinXP `
    -Generation 1 -IsoPath $ISO_WinXP

# --- Spike 4: ReBIOS (Gen2 / UEFI + nested virt) ---
# This VM will host a Windows/Linux that runs ReBIOS internally.
# Nested virt lets ReBIOS's hypervisor run inside Hyper-V.
New-SpikeVM -Name $VM_ReBIOS -Ram $RAM_ReBIOS -DiskSize $Disk_ReBIOS `
    -Generation 2 -IsoPath $ISO_Win11 -NestedVirt

Write-Host "`n=== All VMs created ===" -ForegroundColor Green
Write-Host "Next steps:"
Write-Host "  1. Start each VM and install the OS from the attached ISO"
Write-Host "  2. After OS install, take a snapshot 'OS installed'"
Write-Host "  3. Run the spike script for each VM"
Write-Host ""
