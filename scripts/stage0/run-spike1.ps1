#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName = 'WuBoot-Spike-Win11'
$isoPath = 'I:\ISOs\Win11.iso'
$log = @()

try {
    # Take "OS installed" snapshot
    $existing = Get-VMSnapshot -VMName $vmName -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq "OS installed" }
    if (-not $existing) {
        Checkpoint-VM -Name $vmName -SnapshotName "OS installed"
        $log += "Snapshot 'OS installed' created"
    } else {
        $log += "Snapshot 'OS installed' already exists"
    }

    # Re-attach ISO as DVD (needed for install.wim source inside VM)
    $dvd = Get-VMDvdDrive -VMName $vmName -ErrorAction SilentlyContinue
    if (-not $dvd) {
        Add-VMDvdDrive -VMName $vmName -Path $isoPath
        $log += "DVD re-attached: $isoPath"
    } elseif (-not $dvd.Path) {
        Set-VMDvdDrive -VMName $vmName -Path $isoPath
        $log += "DVD path set: $isoPath"
    } else {
        $log += "DVD already attached: $($dvd.Path)"
    }

    # Create credentials
    $secPwd = ConvertTo-SecureString 'WuBoot123!' -AsPlainText -Force
    $cred = New-Object System.Management.Automation.PSCredential('WuBoot', $secPwd)

    # Test connection
    $log += "Testing PowerShell Direct..."
    $test = Invoke-Command -VMName $vmName -Credential $cred -ScriptBlock {
        "$env:COMPUTERNAME | $((Get-CimInstance Win32_OperatingSystem).Caption)"
    } -ErrorAction Stop
    $log += "Connected: $test"

    # Run Spike 1 inside VM
    $log += ""
    $log += "========================================="
    $log += "  SPIKE 1: Native VHDX Boot Test"
    $log += "========================================="
    $log += ""

    # Flush intermediate log
    $log | Out-File -FilePath "I:\WuBoot\scripts\stage0\spike1-results.log" -Encoding utf8

    $spikeResult = Invoke-Command -VMName $vmName -Credential $cred -ScriptBlock {
        $out = @()
        $vhdxPath = 'C:\spike-test.vhdx'

        try {
            # Step 1: Create VHDX using diskpart
            $out += "[1/5] Creating 20GB dynamic VHDX..."
            $dpScript = @"
create vdisk file=$vhdxPath maximum=20480 type=expandable
select vdisk file=$vhdxPath
attach vdisk
clean
convert gpt
create partition efi size=260
format fs=fat32 label=System quick
assign letter=S
create partition msr size=128
create partition primary
format fs=ntfs label=SpikeOS quick
assign letter=V
"@
            $dpScript | diskpart 2>&1 | Out-Null
            if (Test-Path $vhdxPath) {
                $out += "  OK: VHDX created ($('{0:N1} MB' -f ((Get-Item $vhdxPath).Length / 1MB)))"
            } else {
                $out += "  FAIL: VHDX not created"
                return $out
            }

            # Verify V: exists
            if (-not (Test-Path "V:\")) {
                $out += "  FAIL: V: drive not available"
                return $out
            }
            $out += "  Partitions: S: (EFI, FAT32), V: (OS, NTFS)"

            # Step 2: Find install.wim from DVD
            $out += "[2/5] Locating Windows image..."
            $wimPath = $null
            foreach ($drv in @('D','E','F','G')) {
                $p = "${drv}:\sources\install.wim"
                $e = "${drv}:\sources\install.esd"
                if (Test-Path $p) { $wimPath = $p; break }
                if (Test-Path $e) { $wimPath = $e; break }
            }
            if (-not $wimPath) {
                $out += "  WARN: No install.wim on DVD, capturing current OS instead..."
                $wimPath = "C:\spike-capture.wim"
                $out += "  Running DISM capture (this takes several minutes)..."
                $captureOutput = & dism /Capture-Image /ImageFile:$wimPath /CaptureDir:C:\ /Name:"Spike" /Compress:fast 2>&1
                $captureOutput | Where-Object { $_ -match '\d+%|Error' } | ForEach-Object { $out += "    $_" }
                if (-not (Test-Path $wimPath)) {
                    $out += "  FAIL: Capture failed"
                    return $out
                }
                $out += "  Captured: $('{0:N0} MB' -f ((Get-Item $wimPath).Length / 1MB))"
            } else {
                $out += "  Found: $wimPath"
                $images = & dism /Get-ImageInfo /ImageFile:$wimPath 2>&1
                $images | Where-Object { $_ -match 'Index|Name' } | ForEach-Object { $out += "    $_" }
            }

            # Step 3: Apply image to VHDX
            $out += "[3/5] Applying Windows image to VHDX..."
            # Find Pro index
            $imageInfo = & dism /Get-ImageInfo /ImageFile:$wimPath 2>&1
            $proIndex = 1
            $currentIndex = 0
            foreach ($line in $imageInfo) {
                if ($line -match 'Index\s*:\s*(\d+)') { $currentIndex = [int]$matches[1] }
                if ($line -match 'Name\s*:.*Pro\s*$') { $proIndex = $currentIndex }
            }
            $out += "  Using image index $proIndex"

            $applyOutput = & dism /Apply-Image /ImageFile:$wimPath /Index:$proIndex /ApplyDir:V:\ 2>&1
            $applyOutput | Where-Object { $_ -match '\d+%|Error|error|Successfully' } | ForEach-Object { $out += "    $_" }

            if (Test-Path "V:\Windows\System32") {
                $out += "  OK: Image applied successfully"
            } else {
                $out += "  FAIL: Image not applied"
                return $out
            }

            # Step 4: Set up boot files in VHDX EFI partition
            $out += "[4/5] Configuring boot (bcdboot)..."
            $bcdResult = & bcdboot V:\Windows /s S: /f UEFI 2>&1
            $out += "  bcdboot: $bcdResult"

            # Step 5: Add BCD entry for VHD boot on the HOST BCD (inside this VM)
            $out += "[5/5] Adding BCD entry for native VHD boot..."

            # Backup BCD
            & bcdedit /export C:\bcd-backup-spike1 2>&1 | Out-Null
            $out += "  BCD backed up to C:\bcd-backup-spike1"

            # Copy current boot entry
            $copyResult = & bcdedit /copy '{current}' /d "WuBoot Spike - VHDX Boot" 2>&1
            $out += "  bcdedit /copy: $copyResult"

            if ("$copyResult" -match '\{[0-9a-f-]+\}') {
                $newGuid = $matches[0]
                $out += "  New GUID: $newGuid"

                # Set device to VHD
                $r1 = & bcdedit /set $newGuid device "vhd=[$vhdxPath]" 2>&1
                $out += "  device: $r1"
                $r2 = & bcdedit /set $newGuid osdevice "vhd=[$vhdxPath]" 2>&1
                $out += "  osdevice: $r2"

                # Detach the VHDX (needed before reboot)
                $dpDetach = @"
select vdisk file=$vhdxPath
detach vdisk
"@
                $dpDetach | diskpart 2>&1 | Out-Null
                $out += "  VHDX detached"

                # Show BCD entry
                $entry = & bcdedit /enum $newGuid 2>&1
                $out += ""
                $out += "  BCD entry for VHD boot:"
                $entry | ForEach-Object { $out += "    $_" }

                $out += ""
                $out += "==========================================="
                $out += "  SPIKE 1 SETUP COMPLETE"
                $out += "==========================================="
                $out += "VHDX: $vhdxPath (20GB dynamic)"
                $out += "BCD entry: $newGuid"
                $out += ""
                $out += "NEXT: Restart VM and select 'WuBoot Spike - VHDX Boot'"
                $out += "from the Windows Boot Manager menu."
                $out += "If it boots, native VHDX boot works on Win11!"
            } else {
                $out += "  FAIL: Could not create BCD entry"
            }

            # Cleanup captured WIM if we made one
            if (Test-Path "C:\spike-capture.wim") {
                Remove-Item "C:\spike-capture.wim" -Force -ErrorAction SilentlyContinue
            }

        } catch {
            $out += "ERROR: $_"
            $out += $_.ScriptStackTrace
        }

        return $out
    } -ErrorAction Stop

    $log += $spikeResult

} catch {
    $log += "ERROR: $_"
    $log += $_.ScriptStackTrace
}

$log | Out-File -FilePath "I:\WuBoot\scripts\stage0\spike1-results.log" -Encoding utf8
Write-Output ($log -join "`n")
