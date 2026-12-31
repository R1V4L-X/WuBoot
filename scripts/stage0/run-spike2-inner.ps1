Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$log = @()
$vhdPath = 'C:\spike-test.vhd'

try {
    $log += "=== SPIKE 2: grub4dos + SVBus VHD Boot ==="
    $log += ""

    # Step 1: Create VHD
    $log += "[1/5] Creating 20GB VHD..."
    if (Test-Path $vhdPath) { Remove-Item $vhdPath -Force }
    $dpScript = "create vdisk file=$vhdPath maximum=20480 type=expandable`nselect vdisk file=$vhdPath`nattach vdisk`nclean`nconvert mbr`ncreate partition primary`nactive`nformat fs=ntfs label=SpikeOS quick`nassign letter=V"
    $dpScript | diskpart 2>&1 | Out-Null
    if (-not (Test-Path "V:\")) { $log += "FAIL: V: not available"; throw "diskpart failed" }
    $log += "  OK: VHD created as V:"

    # Step 2: Apply Win7 image
    $log += "[2/5] Applying Windows image..."
    $wimPath = $null
    foreach ($drv in @('D','E','F','G')) {
        $p = "${drv}:\sources\install.wim"
        if (Test-Path $p) { $wimPath = $p; break }
    }
    if (-not $wimPath) {
        $log += "  No DVD found, capturing current OS..."
        & dism /Capture-Image /ImageFile:C:\spike-capture.wim /CaptureDir:C:\ /Name:Spike /Compress:fast 2>&1 | Out-Null
        $wimPath = "C:\spike-capture.wim"
    }
    $log += "  Source: $wimPath"

    # Find Ultimate index
    $imageInfo = & dism /Get-ImageInfo /ImageFile:$wimPath 2>&1
    $idx = 1; $curIdx = 0
    foreach ($line in $imageInfo) {
        if ($line -match 'Index\s*:\s*(\d+)') { $curIdx = [int]$matches[1] }
        if ($line -match 'Name\s*:.*Ultimate') { $idx = $curIdx }
    }
    $log += "  Index: $idx"

    & dism /Apply-Image /ImageFile:$wimPath /Index:$idx /ApplyDir:V:\ 2>&1 | Out-Null
    if (Test-Path "V:\Windows\System32") { $log += "  OK: Image applied" } else { $log += "FAIL"; throw "dism" }

    # Boot files in VHD
    & bcdboot V:\Windows /s V: /f BIOS 2>&1 | Out-Null
    $log += "  Boot files created"

    # Step 3: Enable test signing
    $log += "[3/5] Enabling test signing..."
    & bcdedit /set testsigning on 2>&1 | Out-Null
    $log += "  OK"

    # Step 4: Install SVBus
    $log += "[4/5] Installing SVBus driver..."
    $r = & pnputil /add-driver "C:\WuBoot-Spike\svbus\svbus.inf" /install 2>&1
    $log += ($r | Out-String).Trim()

    # Step 5: Configure grub4dos
    $log += "[5/5] Configuring grub4dos..."

    $menuContent = "timeout 10`ndefault 0`n`ntitle WuBoot Spike - VHD Boot (grub4dos + SVBus)`nfind --set-root /spike-test.vhd`nmap /spike-test.vhd (hd0)`nmap --hook`nchainloader (hd0)+1`nboot`n`ntitle Boot normally (Windows 7)`nfind --set-root /bootmgr`nchainloader /bootmgr"
    [IO.File]::WriteAllText("C:\menu.lst", $menuContent)
    $log += "  menu.lst created"

    & bcdedit /export C:\bcd-backup-spike2 2>&1 | Out-Null
    $createResult = & bcdedit /create /d "WuBoot Spike - grub4dos" /application bootsector 2>&1
    $log += "  bcdedit /create: $createResult"

    if ("$createResult" -match '\{[0-9a-f-]+\}') {
        $newGuid = $matches[0]
        & bcdedit /set $newGuid device boot 2>&1 | Out-Null
        & bcdedit /set $newGuid path \grldr.mbr 2>&1 | Out-Null
        & bcdedit /displayorder $newGuid /addlast 2>&1 | Out-Null
        & bcdedit /timeout 10 2>&1 | Out-Null
        $log += "  Boot entry: $newGuid"
    }

    # Detach VHD
    "select vdisk file=$vhdPath`ndetach vdisk" | diskpart 2>&1 | Out-Null
    $log += "  VHD detached"

    $log += ""
    $log += "=== SPIKE 2 SETUP COMPLETE ==="
    $log += "Restart and select 'WuBoot Spike - grub4dos'"

    Remove-Item "C:\spike-capture.wim" -Force -ErrorAction SilentlyContinue

} catch {
    $log += "ERROR: $_"
}

$log | Tee-Object -FilePath "C:\spike2-results.txt"
