# Third-Party Components

WuBoot uses several open-source components as separate binaries.
They are NOT included in this repository. Download them yourself:

## grub4dos (GPLv2)
- **Source:** https://github.com/chenall/grub4dos
- **Releases:** https://github.com/chenall/grub4dos/releases
- **What to get:** `grldr` and `grub.exe` from the latest release
- **Used for:** chain-loading legacy Windows from VHD files

## SVBus (GPLv3)
- **Source:** https://github.com/grub4dos/svbus
- **Releases:** https://sourceforge.net/projects/svbus/
- **What to get:** the driver `.sys` and `.inf` files
- **Used for:** exposing a VHD as a SCSI disk so Windows can boot from it
- **Note:** unsigned driver — requires test signing mode on 64-bit Windows

## ReBIOS (GPL-2.0)
- **Source:** https://github.com/ReBIOS-Project/ReBIOS
- **What to get:** the EFI binary from releases
- **Used for:** running SeaBIOS over a minimal hypervisor on UEFI-only PCs
- **Requires:** VT-x/EPT or AMD-V/NPT, IOMMU, Secure Boot disabled

## UefiSeven (license TBD)
- **Used for:** Windows 7 x64 on pure UEFI without CSM
- **Status:** license needs verification before bundling
