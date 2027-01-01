#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Creates a data disk with autounattend.xml and attaches it to the VM.
    Windows Setup reads autounattend.xml automatically from any attached drive.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vmName = 'WuBoot-Spike-Win11'
$answerDisk = 'I:\WuBoot-VMs\Disks\WuBoot-AnswerFile.vhdx'
$log = @()

$autounattendXml = @'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">

  <!-- Windows PE pass: language, disk, image selection -->
  <settings pass="windowsPE">
    <component name="Microsoft-Windows-International-Core-WinPE"
               processorArchitecture="amd64"
               publicKeyToken="31bf3856ad364e35"
               language="neutral" versionScope="nonSxS"
               xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
      <SetupUILanguage>
        <UILanguage>en-US</UILanguage>
      </SetupUILanguage>
      <InputLocale>en-US</InputLocale>
      <SystemLocale>en-US</SystemLocale>
      <UILanguage>en-US</UILanguage>
      <UserLocale>en-US</UserLocale>
    </component>

    <component name="Microsoft-Windows-Setup"
               processorArchitecture="amd64"
               publicKeyToken="31bf3856ad364e35"
               language="neutral" versionScope="nonSxS"
               xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">

      <DiskConfiguration>
        <Disk wcm:action="add">
          <DiskID>0</DiskID>
          <WillWipeDisk>true</WillWipeDisk>
          <CreatePartitions>
            <!-- EFI System Partition -->
            <CreatePartition wcm:action="add">
              <Order>1</Order>
              <Size>260</Size>
              <Type>EFI</Type>
            </CreatePartition>
            <!-- MSR -->
            <CreatePartition wcm:action="add">
              <Order>2</Order>
              <Size>128</Size>
              <Type>MSR</Type>
            </CreatePartition>
            <!-- Windows -->
            <CreatePartition wcm:action="add">
              <Order>3</Order>
              <Extend>true</Extend>
              <Type>Primary</Type>
            </CreatePartition>
          </CreatePartitions>
          <ModifyPartitions>
            <ModifyPartition wcm:action="add">
              <Order>1</Order>
              <PartitionID>1</PartitionID>
              <Format>FAT32</Format>
              <Label>System</Label>
            </ModifyPartition>
            <ModifyPartition wcm:action="add">
              <Order>2</Order>
              <PartitionID>2</PartitionID>
            </ModifyPartition>
            <ModifyPartition wcm:action="add">
              <Order>3</Order>
              <PartitionID>3</PartitionID>
              <Format>NTFS</Format>
              <Label>Windows</Label>
              <Letter>C</Letter>
            </ModifyPartition>
          </ModifyPartitions>
        </Disk>
      </DiskConfiguration>

      <ImageInstall>
        <OSImage>
          <InstallFrom>
            <MetaData wcm:action="add">
              <Key>/IMAGE/NAME</Key>
              <Value>Windows 11 Pro</Value>
            </MetaData>
          </InstallFrom>
          <InstallTo>
            <DiskID>0</DiskID>
            <PartitionID>3</PartitionID>
          </InstallTo>
        </OSImage>
      </ImageInstall>

      <UserData>
        <ProductKey>
          <WillShowUI>Never</WillShowUI>
        </ProductKey>
        <AcceptEula>true</AcceptEula>
      </UserData>

    </component>
  </settings>

  <!-- OOBE pass: skip as much as possible -->
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core"
               processorArchitecture="amd64"
               publicKeyToken="31bf3856ad364e35"
               language="neutral" versionScope="nonSxS">
      <InputLocale>en-US</InputLocale>
      <SystemLocale>en-US</SystemLocale>
      <UILanguage>en-US</UILanguage>
      <UserLocale>en-US</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup"
               processorArchitecture="amd64"
               publicKeyToken="31bf3856ad364e35"
               language="neutral" versionScope="nonSxS"
               xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
      <UserAccounts>
        <LocalAccounts>
          <LocalAccount wcm:action="add">
            <Name>WuBoot</Name>
            <Group>Administrators</Group>
            <Password>
              <Value>WuBoot123!</Value>
              <PlainText>true</PlainText>
            </Password>
          </LocalAccount>
        </LocalAccounts>
      </UserAccounts>
      <AutoLogon>
        <Enabled>true</Enabled>
        <Username>WuBoot</Username>
        <Password>
          <Value>WuBoot123!</Value>
          <PlainText>true</PlainText>
        </Password>
        <LogonCount>3</LogonCount>
      </AutoLogon>
    </component>
  </settings>

</unattend>
'@

try {
    # Stop VM
    Stop-VM -Name $vmName -Force -ErrorAction SilentlyContinue
    Start-Sleep 3
    $log += "VM stopped"

    # Remove old answer disk if exists
    if (Test-Path $answerDisk) { Remove-Item $answerDisk -Force }

    # Create small VHDX for answer file
    New-VHD -Path $answerDisk -SizeBytes 100MB -Dynamic | Out-Null
    $log += "Answer disk created"

    # Mount and format
    Mount-VHD -Path $answerDisk
    $disk = Get-VHD -Path $answerDisk
    $diskNum = (Get-Disk | Where-Object { $_.Location -eq $answerDisk }).Number
    Initialize-Disk -Number $diskNum -PartitionStyle GPT
    $part = New-Partition -DiskNumber $diskNum -UseMaximumSize -AssignDriveLetter
    Format-Volume -Partition $part -FileSystem NTFS -NewFileSystemLabel "AnswerFile" -Confirm:$false | Out-Null
    $driveLetter = $part.DriveLetter
    $log += "Answer disk formatted as ${driveLetter}:"

    # Write autounattend.xml
    $autounattendXml | Out-File -FilePath "${driveLetter}:\autounattend.xml" -Encoding utf8
    $log += "autounattend.xml written"

    # Dismount
    Dismount-VHD -Path $answerDisk
    $log += "Answer disk dismounted"

    # Restore clean snapshot (fresh start)
    Restore-VMSnapshot -Name "Clean - before OS install" -VMName $vmName -Confirm:$false
    Start-Sleep 3
    $log += "Restored clean snapshot"

    # Attach answer disk to VM
    Add-VMHardDiskDrive -VMName $vmName -Path $answerDisk
    $log += "Answer disk attached to VM"

    # Make sure DVD is first boot device
    $dvd = Get-VMDvdDrive -VMName $vmName
    Set-VMFirmware -VMName $vmName -FirstBootDevice $dvd
    $log += "Boot order set: DVD first"

    # Start VM
    Start-VM -Name $vmName
    $log += "VM started"

    # Send Enter to catch "Press any key" prompt
    Start-Sleep 2
    $vm = Get-WmiObject -Namespace 'root\virtualization\v2' `
        -Class 'Msvm_ComputerSystem' -Filter "ElementName='$vmName'"
    $kb = $vm.GetRelated('Msvm_Keyboard')
    $end = (Get-Date).AddSeconds(15)
    $presses = 0
    while ((Get-Date) -lt $end) {
        $kb.PressKey(0x0D) | Out-Null
        Start-Sleep -Milliseconds 200
        $kb.ReleaseKey(0x0D) | Out-Null
        Start-Sleep -Milliseconds 300
        $presses++
    }
    $log += "Pressed Enter $presses times"

    # Open console
    vmconnect.exe localhost $vmName
    $log += "Console opened"
    $log += ""
    $log += "=== Unattended install should run automatically ==="
    $log += "Local admin: WuBoot / WuBoot123!"
    $log += "Installation takes 15-30 minutes"

} catch {
    $log += "ERROR: $_"
}

$log | Out-File -FilePath "I:\WuBoot\scripts\stage0\fix-verify.log" -Encoding utf8
