#Requires -RunAsAdministrator
$out = @()
$w7 = Get-VM -Name 'WuBoot-Spike-Win7'
$out += "Win7 VM: $($w7.State)"
$xp = Get-VM -Name 'WuBoot-Spike-XP' -ErrorAction SilentlyContinue
if ($xp) { $out += "XP VM: $($xp.State)" }

if ($w7.State -eq 'Running') {
    $out += "Win7 VM is running - spike3 prep likely succeeded"
} else {
    # Mount and check
    $disk = (Get-VMHardDiskDrive -VMName 'WuBoot-Spike-Win7').Path
    try { Dismount-VHD -Path $disk -ErrorAction Stop } catch {}
    Mount-VHD -Path $disk
    $dn = (Get-Disk | Where-Object { $_.Location -eq $disk }).Number
    $dl = (Get-Partition -DiskNumber $dn | Where-Object { $_.DriveLetter }).DriveLetter
    $out += "Drive: ${dl}:"
    foreach ($f in @('spike-test-xp.vhd','spike-test.vhd','grldr','grldr.mbr','menu.lst')) {
        $p = "${dl}:\$f"
        if (Test-Path $p) { $out += "  OK: $f" } else { $out += "  MISSING: $f" }
    }
    Dismount-VHD -Path $disk
    Start-VM -Name 'WuBoot-Spike-Win7'
    $out += "VM started"
}
$out | Out-File "I:\WuBoot\scripts\stage0\spike3-check.txt" -Encoding utf8
