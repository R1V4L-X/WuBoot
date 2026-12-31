#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Copies XP VHD to Win7 VM disk, installs SVBus offline, sets up grub4dos menu.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$xpVmName  = 'WuBoot-Spike-XP'
$w7VmName  = 'WuBoot-Spike-Win7'
$xpVhd     = 'D:\Hyper-V\WuBoot-Spike-XP\XP-Disk.vhd'
$svbusDir  = 'D:\WuBoot\third-party\bin\svbus'
$grubDir   = 'D:\WuBoot\third-party\bin\grub4dos'

# --- Stop both VMs ---
foreach ($vm in @($xpVmName, $w7VmName)) {
    $v = Get-VM -Name $vm -ErrorAction SilentlyContinue
    if ($v -and $v.State -ne 'Off') {
        Write-Output "Stopping $vm..."
        Stop-VM -Name $vm -TurnOff -Force; Start-Sleep 3
    }
}
Write-Output "Both VMs stopped"

# --- Mount Win7 disk ---
$w7Disk = (Get-VMHardDiskDrive -VMName $w7VmName).Path
try { Dismount-VHD -Path $w7Disk -ErrorAction Stop } catch {}
Mount-VHD -Path $w7Disk
$w7DiskNum = (Get-Disk | Where-Object { $_.Location -eq $w7Disk }).Number
$w7Letter  = (Get-Partition -DiskNumber $w7DiskNum | Where-Object { $_.DriveLetter }).DriveLetter
Write-Output "Win7 disk: ${w7Letter}:"

# --- Copy XP VHD to Win7 disk ---
$destVhd = "${w7Letter}:\spike-test-xp.vhd"
if (Test-Path $destVhd) { Remove-Item $destVhd -Force }
Write-Output "Copying XP VHD (~may take a minute)..."
Copy-Item $xpVhd $destVhd
$sz = [math]::Round((Get-Item $destVhd).Length / 1MB)
Write-Output "  Copied: ${sz} MB"

# --- Mount XP VHD (nested) to install SVBus offline ---
Mount-VHD -Path $destVhd
$xpDiskNum = (Get-Disk | Where-Object { $_.Location -eq $destVhd }).Number
$xpLetter  = (Get-Partition -DiskNumber $xpDiskNum | Where-Object { $_.DriveLetter }).DriveLetter
Write-Output "XP VHD: ${xpLetter}:"

# Copy SVBus x86 driver
$drvDest = "${xpLetter}:\WINDOWS\system32\drivers\svbusx86.sys"
Copy-Item "$svbusDir\svbusx86.sys" $drvDest -Force
Write-Output "SVBus driver copied to $drvDest"

# Install SVBus in XP registry offline
$hivePath = "${xpLetter}:\WINDOWS\system32\config\system"
$regKey   = "HKLM\WUBOOT_XP_SYSTEM"
& reg load $regKey $hivePath 2>&1 | Out-Null
Write-Output "XP SYSTEM hive loaded"

# Find current control set
$selectKey = & reg query "$regKey\Select" /v Current 2>&1
$cs = "ControlSet001"
if ("$selectKey" -match 'Current\s+REG_DWORD\s+0x0*2') { $cs = "ControlSet002" }
Write-Output "Current ControlSet: $cs"

# Create SVBus service entry
$svcKey = "$regKey\$cs\Services\svbusx86"
& reg add $svcKey /v Type        /t REG_DWORD /d 1 /f 2>&1 | Out-Null
& reg add $svcKey /v Start       /t REG_DWORD /d 0 /f 2>&1 | Out-Null
& reg add $svcKey /v ErrorControl /t REG_DWORD /d 1 /f 2>&1 | Out-Null
& reg add $svcKey /v ImagePath   /t REG_EXPAND_SZ /d "system32\DRIVERS\svbusx86.sys" /f 2>&1 | Out-Null
& reg add $svcKey /v Group       /t REG_SZ /d "SCSI Miniport" /f 2>&1 | Out-Null
& reg add $svcKey /v Tag         /t REG_DWORD /d 25 /f 2>&1 | Out-Null
Write-Output "SVBus service registered in $cs"

# Also add to the other ControlSet for safety
$cs2 = if ($cs -eq "ControlSet001") { "ControlSet002" } else { "ControlSet001" }
$svcKey2 = "$regKey\$cs2\Services\svbusx86"
$csExists = & reg query "$regKey\$cs2" 2>&1
if ($LASTEXITCODE -eq 0) {
    & reg add $svcKey2 /v Type        /t REG_DWORD /d 1 /f 2>&1 | Out-Null
    & reg add $svcKey2 /v Start       /t REG_DWORD /d 0 /f 2>&1 | Out-Null
    & reg add $svcKey2 /v ErrorControl /t REG_DWORD /d 1 /f 2>&1 | Out-Null
    & reg add $svcKey2 /v ImagePath   /t REG_EXPAND_SZ /d "system32\DRIVERS\svbusx86.sys" /f 2>&1 | Out-Null
    & reg add $svcKey2 /v Group       /t REG_SZ /d "SCSI Miniport" /f 2>&1 | Out-Null
    & reg add $svcKey2 /v Tag         /t REG_DWORD /d 25 /f 2>&1 | Out-Null
    Write-Output "SVBus service also registered in $cs2"
}

# Unload hive
[gc]::Collect()
Start-Sleep 1
& reg unload $regKey 2>&1 | Out-Null
Write-Output "XP SYSTEM hive unloaded"

# Dismount XP VHD
Dismount-VHD -Path $destVhd
Write-Output "XP VHD dismounted"

# --- Update grub4dos menu on Win7 disk ---
$menu = @"
timeout 10
default 0

title WuBoot Spike 3 - XP VHD Boot (grub4dos + SVBus)
find --set-root /spike-test-xp.vhd
map /spike-test-xp.vhd (hd0)
map --hook
chainloader (hd0)+1
boot

title WuBoot Spike 2 - Win7 VHD Boot (grub4dos)
find --set-root /spike-test.vhd
map /spike-test.vhd (hd0)
map --hook
chainloader (hd0)+1
boot

title Boot normally (Windows 7)
find --set-root /bootmgr
chainloader /bootmgr
"@
[IO.File]::WriteAllText("${w7Letter}:\menu.lst", $menu)
Write-Output "menu.lst updated with XP entry"

# Verify files
Write-Output ""
Write-Output "=== Verification ==="
foreach ($f in @("spike-test-xp.vhd", "spike-test.vhd", "grldr", "grldr.mbr", "menu.lst")) {
    $p = "${w7Letter}:\$f"
    if (Test-Path $p) {
        $s = [math]::Round((Get-Item $p).Length / 1MB)
        Write-Output "  OK: $f (${s} MB)"
    } else { Write-Output "  MISSING: $f" }
}

# Dismount Win7 disk
Dismount-VHD -Path $w7Disk
Write-Output ""
Write-Output "Win7 disk dismounted"

# Start Win7 VM
Start-VM -Name $w7VmName
Write-Output ""
Write-Output "=== Win7 VM started ==="
Write-Output "Login, then restart VM. At boot menu:"
Write-Output "  1. Select 'WuBoot Spike - grub4dos'"
Write-Output "  2. grub4dos menu: select 'WuBoot Spike 3 - XP VHD Boot'"
Write-Output "  3. XP should boot from VHD with SVBus"
