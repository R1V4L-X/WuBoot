# Stage 0 spike configuration — edit paths here, not in individual scripts
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# --- ISO paths (download to I:\ if missing) ---
$Script:ISO_Win11   = "I:\ISOs\Win11.iso"
$Script:ISO_Win7    = "I:\ISOs\Win7.iso"
$Script:ISO_WinXP   = "I:\ISOs\WinXP.iso"

# --- Hyper-V VM settings ---
$Script:VMSwitch    = "WuBoot-Internal"
$Script:VMPath      = "D:\WuBoot-VMs"
$Script:VHDPath     = "D:\WuBoot-VMs\Disks"

# --- VM names ---
$Script:VM_Win11    = "WuBoot-Spike-Win11"
$Script:VM_Win7     = "WuBoot-Spike-Win7"
$Script:VM_WinXP    = "WuBoot-Spike-WinXP"
$Script:VM_ReBIOS   = "WuBoot-Spike-ReBIOS"

# --- VM specs ---
$Script:RAM_Win11   = 4GB
$Script:RAM_Win7    = 2GB
$Script:RAM_WinXP   = 1GB
$Script:RAM_ReBIOS  = 4GB

$Script:Disk_Win11  = 60GB
$Script:Disk_Win7   = 40GB
$Script:Disk_WinXP  = 20GB
$Script:Disk_ReBIOS = 60GB

# --- Third-party tools (download separately, see third-party/README.md) ---
$Script:ToolsDir    = "D:\WuBoot\third-party\bin"
$Script:Grub4dos    = "$ToolsDir\grub4dos"
$Script:SVBusDir    = "$ToolsDir\svbus"
$Script:ReBIOSDir   = "$ToolsDir\rebios"
