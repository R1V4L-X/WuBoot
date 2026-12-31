#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName = "WuBoot-Spike-Win11"

Write-Host "=== Fixing $vmName ===" -ForegroundColor Cyan

# Stop VM
Write-Host "Stopping VM..."
Stop-VM -Name $vmName -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 3

# Restore to clean snapshot
Write-Host "Restoring clean snapshot..."
Restore-VMSnapshot -Name "Clean - before OS install" -VMName $vmName -Confirm:$false
Start-Sleep -Seconds 2

# Remove premature "OS installed" snapshot
$snap = Get-VMSnapshot -VMName $vmName -Name "OS installed" -ErrorAction SilentlyContinue
if ($snap) { Remove-VMSnapshot -VMSnapshot $snap -Confirm:$false; Write-Host "Removed old 'OS installed' snapshot" }

# Add TPM (Win11 requires it)
Write-Host "Adding TPM..."
Set-VMKeyProtector -VMName $vmName -NewLocalKeyProtector
Enable-VMTPM -VMName $vmName
Write-Host "  TPM: OK" -ForegroundColor Green

# Enable Secure Boot (Win11 requires it)
Set-VMFirmware -VMName $vmName -EnableSecureBoot On -SecureBootTemplate "MicrosoftUEFICertificateAuthority"
Write-Host "  Secure Boot: ON" -ForegroundColor Green

# Resize disk to 64GB (Win11 minimum)
$vhd = (Get-VMHardDiskDrive -VMName $vmName).Path
Resize-VHD -Path $vhd -SizeBytes 64GB
Write-Host "  Disk: 64GB" -ForegroundColor Green

# Verify DVD and boot order
$dvd = Get-VMDvdDrive -VMName $vmName
Set-VMFirmware -VMName $vmName -FirstBootDevice $dvd
Write-Host "  Boot order: DVD first" -ForegroundColor Green
Write-Host "  ISO: $($dvd.Path)"

# Disable Enhanced Session for this VM (fixes keyboard issues)
Set-VM -Name $vmName -EnhancedSessionTransportType None
Write-Host "  Enhanced Session: disabled (fixes keyboard)" -ForegroundColor Green

# Start VM
Write-Host "`nStarting VM..." -ForegroundColor Cyan
Start-VM -Name $vmName

Write-Host "`n=== Done ===" -ForegroundColor Green
Write-Host "VM is starting. Open Hyper-V Manager, right-click the VM, Connect."
Write-Host "If keyboard still doesn't work: View menu -> uncheck 'Enhanced Session'"

vmconnect.exe localhost $vmName
