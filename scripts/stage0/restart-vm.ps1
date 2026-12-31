$secPwd = ConvertTo-SecureString 'WuBoot123!' -AsPlainText -Force
$cred = New-Object System.Management.Automation.PSCredential('WuBoot', $secPwd)
Invoke-Command -VMName 'WuBoot-Spike-Win11' -Credential $cred -ScriptBlock {
    # Restart to test VHD boot
    shutdown /r /t 3 /f
}
Write-Output "VM restarting in 3 seconds..."
