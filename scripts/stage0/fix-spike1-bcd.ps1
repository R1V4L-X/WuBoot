#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName = 'WuBoot-Spike-Win11'
$secPwd = ConvertTo-SecureString 'WuBoot123!' -AsPlainText -Force
$cred = New-Object System.Management.Automation.PSCredential('WuBoot', $secPwd)

$result = Invoke-Command -VMName $vmName -Credential $cred -ScriptBlock {
    $out = @()
    $guid = '{d0e9feaf-050d-11f2-a69b-8c888be006ea}'

    # Correct syntax: vhd=[C:]\path\to\file.vhdx
    $r1 = & bcdedit /set $guid device "vhd=[C:]\spike-test.vhdx" 2>&1
    $out += "device: $r1"
    $r2 = & bcdedit /set $guid osdevice "vhd=[C:]\spike-test.vhdx" 2>&1
    $out += "osdevice: $r2"

    # Verify
    $entry = & bcdedit /enum $guid 2>&1
    $out += ""
    $out += "Updated BCD entry:"
    $entry | ForEach-Object { $out += "  $_" }

    # Also list boot menu entries
    $out += ""
    $out += "Boot menu entries:"
    $bootMgr = & bcdedit /enum '{bootmgr}' 2>&1
    $bootMgr | Where-Object { $_ -match 'displayorder|timeout' } | ForEach-Object { $out += "  $_" }

    # Set timeout so boot menu shows
    & bcdedit /timeout 10 2>&1 | Out-Null
    $out += "Boot menu timeout set to 10 seconds"

    return $out
}

$result | Out-File -FilePath "D:\WuBoot\scripts\stage0\spike1-results.log" -Encoding utf8
$result | ForEach-Object { Write-Output $_ }
