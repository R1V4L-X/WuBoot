#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Install Windows 11 Pro to the VM disk using DISM (no interactive setup).
    Much faster than going through the setup wizard.
    Creates EFI + MSR + Windows partitions, applies image, sets up BCD.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName  = 'WuBoot-Spike-Win11'
$isoPath = 'I:\ISOs\Win11.iso'
$log = @()

try {
    # Stop VM
    $vm = Get-VM -Name $vmName -ErrorAction SilentlyContinue
    if ($vm -and $vm.State -ne 'Off') {
        Stop-VM -Name $vmName -TurnOff -Force
        Start-Sleep 3
    }
    $log += "VM stopped"

    # Remove all snapshots to get a clean base disk
    Get-VMSnapshot -VMName $vmName -ErrorAction SilentlyContinue | Remove-VMSnapshot -Confirm:$false
    Start-Sleep 5
    $log += "Snapshots removed"

    # Remove answer file disk if attached
    $drives = Get-VMHardDiskDrive -VMName $vmName
    foreach ($d in $drives) {
        if ($d.Path -match 'AnswerFile') {
            Remove-VMHardDiskDrive -VMName $vmName -ControllerType $d.ControllerType -ControllerNumber $d.ControllerNumber -ControllerLocation $d.ControllerLocation
            $log += "Removed answer file disk"
        }
    }

    # Get the main VHD path
    $mainDisk = (Get-VMHardDiskDrive -VMName $vmName | Where-Object { $_.Path -notmatch 'AnswerFile' }).Path
    $log += "Main disk: $mainDisk"

    # Dismount if still mounted from a previous run
    try { Dismount-VHD -Path $mainDisk -ErrorAction Stop } catch {}

    # Mount the VHD
    Mount-VHD -Path $mainDisk
    $diskNum = (Get-Disk | Where-Object { $_.Location -eq $mainDisk }).Number
    $log += "VHD mounted as disk $diskNum"

    # Clean and partition the disk (GPT for UEFI)
    try { Clear-Disk -Number $diskNum -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop } catch { $log += "Clear-Disk skipped (disk was raw)" }
    try { Initialize-Disk -Number $diskNum -PartitionStyle GPT -ErrorAction Stop } catch { $log += "Already initialized, re-initializing"; Set-Disk -Number $diskNum -PartitionStyle GPT }
    $log += "Disk initialized GPT"

    # Create EFI System Partition (260MB)
    $efiPart = New-Partition -DiskNumber $diskNum -Size 260MB -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -AssignDriveLetter
    $efiLetter = $efiPart.DriveLetter
    Format-Volume -DriveLetter $efiLetter -FileSystem FAT32 -NewFileSystemLabel "System" -Confirm:$false | Out-Null
    $log += "EFI partition: ${efiLetter}:"

    # Create MSR (128MB)
    New-Partition -DiskNumber $diskNum -Size 128MB -GptType '{e3c9e316-0b5c-4db8-817d-f92df00215ae}' | Out-Null
    $log += "MSR partition created"

    # Create Windows partition (rest of disk)
    $winPart = New-Partition -DiskNumber $diskNum -UseMaximumSize -AssignDriveLetter
    $winLetter = $winPart.DriveLetter
    Format-Volume -DriveLetter $winLetter -FileSystem NTFS -NewFileSystemLabel "Windows" -Confirm:$false | Out-Null
    $log += "Windows partition: ${winLetter}:"

    # Mount ISO
    $isoMount = Mount-DiskImage -ImagePath $isoPath -PassThru
    $isoLetter = ($isoMount | Get-Volume).DriveLetter
    $log += "ISO mounted as ${isoLetter}:"

    # Find install.wim and list images
    $wimPath = "${isoLetter}:\sources\install.wim"
    if (-not (Test-Path $wimPath)) {
        $wimPath = "${isoLetter}:\sources\install.esd"
    }
    $log += "Image: $wimPath"

    # List available images to find Pro
    $images = Get-WindowsImage -ImagePath $wimPath
    $log += "Available editions:"
    foreach ($img in $images) {
        $log += "  [$($img.ImageIndex)] $($img.ImageName)"
    }

    # Find Windows 11 Pro
    $proImage = $images | Where-Object { $_.ImageName -match 'Pro$' -or $_.ImageName -match 'Pro\s*$' } | Select-Object -First 1
    if (-not $proImage) {
        $proImage = $images | Where-Object { $_.ImageName -match 'Pro' } | Select-Object -First 1
    }
    if (-not $proImage) {
        $proImage = $images[0]
        $log += "WARNING: Pro not found, using first image: $($proImage.ImageName)"
    }
    $imageIndex = $proImage.ImageIndex
    $log += "Selected: [$imageIndex] $($proImage.ImageName)"

    # Apply image with DISM
    $log += "Applying image (this takes a few minutes)..."
    $log | Out-File -FilePath "I:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8

    Expand-WindowsImage -ImagePath $wimPath -Index $imageIndex -ApplyPath "${winLetter}:\" -Verify
    $log += "Image applied successfully"

    # Set up boot files on EFI partition
    $winDir = "${winLetter}:\Windows"
    $efiVol = "${efiLetter}:"
    $log += "Running: bcdboot $winDir /s $efiVol /f UEFI"
    $result = & bcdboot $winDir /s $efiVol /f UEFI 2>&1
    $log += "bcdboot result: $result"

    # Dismount ISO
    Dismount-DiskImage -ImagePath $isoPath | Out-Null
    $log += "ISO dismounted"

    # Dismount VHD
    Dismount-VHD -Path $mainDisk
    $log += "VHD dismounted"

    # Remove DVD drive (not needed anymore)
    Get-VMDvdDrive -VMName $vmName | Remove-VMDvdDrive -ErrorAction SilentlyContinue

    # Set disk as first boot device
    $hdd = Get-VMHardDiskDrive -VMName $vmName | Select-Object -First 1
    Set-VMFirmware -VMName $vmName -FirstBootDevice $hdd
    $log += "Boot order: HDD first"

    # Take snapshot
    Checkpoint-VM -Name $vmName -SnapshotName "Windows installed via DISM"
    $log += "Snapshot created"

    # Start VM
    Start-VM -Name $vmName
    $log += "VM started"

    vmconnect.exe localhost $vmName
    $log += "Console opened"
    $log += ""
    $log += "=== Windows 11 Pro applied via DISM ==="
    $log += "First boot will run specialize + OOBE"

} catch {
    $log += "ERROR: $_"
    $log += $_.ScriptStackTrace
}

# Always try to clean up mounts on error
try { Dismount-DiskImage -ImagePath $isoPath -ErrorAction SilentlyContinue } catch {}

$log | Out-File -FilePath "I:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8
