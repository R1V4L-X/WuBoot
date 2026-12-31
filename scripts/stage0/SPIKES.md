# Stage 0 — Spike Testing Guide

## Overview

Stage 0 validates whether each boot method actually works before writing product code.
All testing happens inside Hyper-V VMs — **never on the host PC**.

## Prerequisites

Run `00-check-prereqs.ps1` (as admin) to verify everything is in place.

### Required software
- **Hyper-V** enabled on the host PC (Windows 10/11 Pro or Enterprise)
- **ISOs**: Windows 11, Windows 7, Windows XP (place in `I:\ISOs\`)
- **Third-party tools** (see `third-party/README.md`):
  - grub4dos (grldr, grub.exe)
  - SVBus (svbus.sys, svbus.inf)
  - ReBIOS (EFI binary)

### Enable Hyper-V
```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V -All -Restart
```

## Spike execution order

Run spikes in order — each builds on lessons from the previous one.

---

### Spike 1: Windows 11 Native Boot from VHDX

**Goal:** Validate the "happy path" — native VHD boot that WuBoot will use for Win 8+.

**VM:** Gen2 (UEFI), 4GB RAM, 60GB disk

**Steps:**
1. Create VM with `01-create-vms.ps1`
2. Install Windows 11 from ISO (manual)
3. Take snapshot "OS installed"
4. Copy `inner/spike1-win11-native-boot.ps1` and Win11 ISO into the VM
5. Run the script inside the VM (as admin)
6. Reboot — select the VHD entry in boot menu

**What to record:**
- [ ] VHDX created and formatted successfully
- [ ] Image applied with DISM
- [ ] BCD entry added with `/d` (default preserved)
- [ ] Boot menu shows two entries
- [ ] VHD Windows boots to desktop
- [ ] Dynamic VHDX expanded correctly (check actual file size)
- [ ] Undo works (bcdedit /import + delete VHDX)

**Expected result:** Should work. This is well-documented Microsoft functionality.

---

### Spike 2: Windows 7 Home + SVBus

**Goal:** Validate SVBus boot for a Windows edition without native VHD boot.

**VM:** Gen1 (BIOS), 2GB RAM, 40GB disk

**Steps:**
1. Create VM with `01-create-vms.ps1`
2. Install Windows 7 from ISO (manual)
3. Take snapshot "OS installed"
4. Copy tools (grub4dos, SVBus) and Win7 ISO into the VM
5. Run `inner/spike2-win7-svbus.ps1` inside the VM
6. Reboot — select grub4dos entry

**What to record:**
- [ ] Fixed VHD created (note: takes a while for 20GB)
- [ ] Win7 Home image applied
- [ ] SVBus driver injected (ForceUnsigned)
- [ ] grub4dos installs and shows menu
- [ ] VHD maps correctly in grub4dos
- [ ] Win7 Home boots — any license restriction?
- [ ] SVBus visible in Device Manager
- [ ] Was test signing mode needed? (testsigning on/off)
- [ ] Contiguity matters? (test with fragmented file)

**Expected result:** Uncertain. The license check for Home editions is the main unknown.

---

### Spike 3: Windows XP + SVBus

**Goal:** Validate that XP can boot from VHD via SVBus.

**VM:** Gen1 (BIOS), 1-2GB RAM, 20GB disk  
**Alternative:** Run from inside the Win7 spike VM (has better tools).

**Steps:**
1. Create VM with `01-create-vms.ps1`
2. The XP spike is more manual — read the script's instructions
3. Main challenge: getting XP installed INTO a VHD (no DISM)
4. Options: winnt32, nested VM install, pre-built image

**What to record:**
- [ ] How was XP installed into the VHD? (which method worked)
- [ ] SVBus driver registered in XP's offline registry
- [ ] grub4dos maps VHD and finds NTLDR
- [ ] XP boots — any BSOD? What stop code?
- [ ] SVBus listed in Device Manager
- [ ] HAL issues? (ACPI PC vs Standard PC)
- [ ] XP reaches desktop and is usable

**Expected result:** Likely to need multiple iterations. SVBus claims 2000+ support but real-world testing is thin.

---

### Spike 4: XP via ReBIOS (UEFI-only)

**Goal:** Validate the full chain: UEFI → ReBIOS → SeaBIOS → grub4dos → VHD → XP.

**VM:** Gen2 (UEFI), 4GB RAM, 60GB disk, **nested virtualization ON**

**Steps:**
1. Create VM with `01-create-vms.ps1`
2. Install Windows 10/11 as host OS (manual)
3. Take snapshot "OS installed"
4. Copy tools (ReBIOS, grub4dos, SVBus) and XP VHD into the VM
5. Run `inner/spike4-xp-rebios.ps1` inside the VM
6. Reboot into ReBIOS

**What to record:**
- [ ] ReBIOS boots in Gen2 VM (SeaBIOS POST visible?)
- [ ] Does nested virt work? (VT-x exposed to VM)
- [ ] What disks does SeaBIOS see?
- [ ] Can grub4dos access the GPT host disk from SeaBIOS?
- [ ] VHD mapping works through the full chain?
- [ ] XP boots all the way to desktop?
- [ ] What hardware does XP see? (emulated vs real)
- [ ] Performance acceptable?

**Expected result:** Most experimental spike. ReBIOS is new and this is an unusual configuration. Multiple iterations expected.

---

## After all spikes

Create a results document (`RESULTS.md`) with:
1. What worked, what didn't, what was surprising
2. Exact steps that succeeded (reproducible)
3. Blockers found
4. Decisions for Stage 1 architecture

This document drives the design of the `boot` crate's trait implementations.
