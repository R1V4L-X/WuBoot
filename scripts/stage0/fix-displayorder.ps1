$secPwd = ConvertTo-SecureString 'WuBoot123!' -AsPlainText -Force
$cred = New-Object System.Management.Automation.PSCredential('WuBoot', $secPwd)
$r = Invoke-Command -VMName 'WuBoot-Spike-Win11' -Credential $cred -ScriptBlock {
    $guid = '{d0e9feaf-050d-11f2-a69b-8c888be006ea}'
    $r1 = & bcdedit /displayorder $guid /addlast 2>&1
    $r2 = & bcdedit /enum '{bootmgr}' 2>&1
    return @("displayorder add: $r1", "") + $r2
}
$r | Out-File -FilePath "D:\WuBoot\scripts\stage0\spike1-results.log" -Encoding utf8
