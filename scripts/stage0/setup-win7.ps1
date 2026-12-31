#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Install Windows 7 to the Win7 spike VM using DISM (no interactive setup).
    Gen1 VM = BIOS/MBR layout.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName  = 'WuBoot-Spike-Win7'
$isoPath = 'I:\ISOs\Win7.iso'
$log = @()

try {
    # Check VM exists
    $vm = Get-VM -Name $vmName -ErrorAction Stop
    $log += "VM: $vmName (Gen $($vm.Generation), State: $($vm.State))"

    # Stop VM if running
    if ($vm.State -ne 'Off') {
        Stop-VM -Name $vmName -TurnOff -Force
        Start-Sleep 3
    }
    $log += "VM stopped"

    # Remove all snapshots
    Get-VMSnapshot -VMName $vmName -ErrorAction SilentlyContinue | Remove-VMSnapshot -Confirm:$false
    Start-Sleep 5
    $log += "Snapshots removed"

    # Get the main VHD path
    $mainDisk = (Get-VMHardDiskDrive -VMName $vmName).Path
    $log += "Main disk: $mainDisk"

    # Dismount if still mounted
    try { Dismount-VHD -Path $mainDisk -ErrorAction Stop } catch {}

    # Mount the VHD
    Mount-VHD -Path $mainDisk
    $diskNum = (Get-Disk | Where-Object { $_.Location -eq $mainDisk }).Number
    $log += "VHD mounted as disk $diskNum"

    # Clean and partition (MBR for BIOS/Gen1)
    try { Clear-Disk -Number $diskNum -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop } catch { $log += "Clear-Disk skipped (raw disk)" }
    try { Initialize-Disk -Number $diskNum -PartitionStyle MBR -ErrorAction Stop } catch { $log += "Already MBR" }
    $log += "Disk initialized MBR"

    # Create single partition (System + OS combined for MBR)
    $part = New-Partition -DiskNumber $diskNum -UseMaximumSize -IsActive -AssignDriveLetter
    $winLetter = $part.DriveLetter
    Format-Volume -DriveLetter $winLetter -FileSystem NTFS -NewFileSystemLabel "Windows" -Confirm:$false | Out-Null
    $log += "Windows partition: ${winLetter}:"

    # Mount ISO
    $isoMount = Mount-DiskImage -ImagePath $isoPath -PassThru
    $isoLetter = ($isoMount | Get-Volume).DriveLetter
    $log += "ISO mounted as ${isoLetter}:"

    # Find install.wim
    $wimPath = "${isoLetter}:\sources\install.wim"
    if (-not (Test-Path $wimPath)) {
        $wimPath = "${isoLetter}:\sources\install.esd"
    }
    $log += "Image: $wimPath"

    # List editions
    $images = Get-WindowsImage -ImagePath $wimPath
    $log += "Available editions:"
    foreach ($img in $images) {
        $log += "  [$($img.ImageIndex)] $($img.ImageName)"
    }

    # Find Ultimate or Professional (best for VHD boot testing)
    $targetImage = $images | Where-Object { $_.ImageName -match 'Ultimate' } | Select-Object -First 1
    if (-not $targetImage) {
        $targetImage = $images | Where-Object { $_.ImageName -match 'Professional|Enterprise' } | Select-Object -First 1
    }
    if (-not $targetImage) {
        $targetImage = $images[0]
        $log += "WARNING: Using first image"
    }
    $imageIndex = $targetImage.ImageIndex
    $log += "Selected: [$imageIndex] $($targetImage.ImageName)"

    # Apply image
    $log += "Applying image..."
    $log | Out-File -FilePath "D:\WuBoot\scripts\stage0\spike2-results.log" -Encoding utf8

    Expand-WindowsImage -ImagePath $wimPath -Index $imageIndex -ApplyPath "${winLetter}:\" -Verify
    $log += "Image applied successfully"

    # Set up boot files (BIOS)
    $winDir = "${winLetter}:\Windows"
    $result = & bcdboot $winDir /s ${winLetter}: /f BIOS 2>&1
    $log += "bcdboot: $result"

    # Dismount ISO
    Dismount-DiskImage -ImagePath $isoPath | Out-Null
    $log += "ISO dismounted"

    # Dismount VHD
    Dismount-VHD -Path $mainDisk
    $log += "VHD dismounted"

    # Attach ISO as DVD for drivers during first boot
    $dvd = Get-VMDvdDrive -VMName $vmName -ErrorAction SilentlyContinue
    if ($dvd) {
        Set-VMDvdDrive -VMName $vmName -Path $isoPath
    } else {
        Add-VMDvdDrive -VMName $vmName -Path $isoPath
    }

    # Set HDD as first boot device (Gen1 uses Set-VMBios)
    Set-VMBios -VMName $vmName -StartupOrder @('IDE', 'CD', 'LegacyNetworkAdapter', 'Floppy')
    $log += "Boot order: IDE first"

    # Take snapshot
    Checkpoint-VM -Name $vmName -SnapshotName "Windows installed via DISM"
    $log += "Snapshot created"

    # Start VM
    Start-VM -Name $vmName
    $log += "VM started"

    # Open console
    vmconnect.exe localhost $vmName

    $log += ""
    $log += "=== Windows 7 applied via DISM ==="
    $log += "First boot will run specialize + mini-setup"
    $log += "Edition: $($targetImage.ImageName)"

} catch {
    $log += "ERROR: $_"
    $log += $_.ScriptStackTrace
}

try { Dismount-DiskImage -ImagePath $isoPath -ErrorAction SilentlyContinue } catch {}

$log | Out-File -FilePath "D:\WuBoot\scripts\stage0\spike2-results.log" -Encoding utf8
Write-Output ($log -join "`n")
