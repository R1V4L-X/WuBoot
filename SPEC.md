# SPEC: instalator „Windows în fișier” (tip Wubi, pentru Windows)

Data: 30.12.2026, actualizat 31.12.2026. Stare: analiză, fără cod scris.

Marcaje: **[verificat]** = găsit într-o sursă (lista de la final); **[de testat]** = cunoștințe generale sau presupunere, de confirmat în VM înainte de a construi pe ele.

## 1. Cerința

Din Windows-ul curent, utilizatorul instalează alt Windows într-un fișier de disc virtual, cu intrare în meniul de boot, fără repartiționare. Dezinstalarea = șterge intrarea și fișierul.

- Cerut de autor: suport pentru **toate edițiile și versiunile** de Windows, cu bootloader propriu unde nu există suport nativ.
- Rust + WebView2 (wry). GUI: wizard în 5 pași, frontend HTML/CSS/JS embedded în binar.
- Licență: Apache 2.0. Suport complet de la Windows 95 la Windows 11.

## 2. Ideea centrală

Sunt trei probleme separate, nu una:

1. **Crearea imaginii**: cum ajunge Windows în fișier.
2. **Boot**: cum pornește kernelul din fișier.
3. **Continuitate**: după boot, kernelul are nevoie de un driver care să citească în continuare din fișier.

Un bootloader propriu rezolvă doar punctul 2. Punctele 1 și 3 sunt cel puțin la fel de grele.

Suportul depinde de combinația **firmware gazdă × versiune invitată × arhitectură × controler de disc**, nu doar de versiune. Programul trebuie să detecteze combinația și să refuze clar ce nu poate porni.

## 3. Matrice

| Invitat | Metodă | Format | Observații |
|---|---|---|---|
| 8, 8.1, 10, 11 | boot nativ | VHDX | calea de bază |
| 7 Ultimate/Enterprise, Server 2008 R2 | boot nativ | VHD | **[verificat]** |
| 7 Home/Pro/Starter | grub4dos + SVBus | VHD fix | boot nativ neacceptat oficial; dacă restricția de licență nu apare cu SVBus: **[de testat]** |
| Vista, Server 2008 | grub4dos + SVBus | VHD fix | fără boot nativ **[verificat]** |
| 2000, XP, 2003 | grub4dos + SVBus | VHD fix | SVBus declară suport de la 2000 în sus **[verificat]** |
| NT4 | cercetare | | în afara SVBus |
| 95, 98, ME | cercetare separată | | arhitectură DOS, SVBus nu se aplică |

ARM64: în afara scopului inițial.

## 4. Constrângeri care pot bloca proiectul

### Firmware
- Windows pe 32 de biți nu pornește din UEFI pe 64 de biți **[de testat]**. XP și Vista x86 au nevoie de BIOS/CSM.
- PC-urile noi nu mai au CSM. **ReBIOS** (GPL-2.0, succesorul CSMWrap) rulează SeaBIOS peste un hipervizor minimal și țintește Windows 98, ME, 2000, XP **[verificat: README și Tom's Hardware, neîncercat de noi]**. Cere UEFI x86-64, VT-x/EPT sau AMD-V/NPT, IOMMU activat și Secure Boot dezactivat (sau binar semnat de utilizator). E candidatul principal pentru boot pe hardware nou.
- ReBIOS rezolvă firmware-ul, nu driverele: invitatul are nevoie în continuare de drivere pentru hardware **[verificat]**. Pornirea dintr-un fișier prin ReBIOS → grub4dos → VHD, mai ales de pe un disc GPT, e **[de testat]**.
- **Idee de cercetare:** un fork ReBIOS care expune invitatului un disc IDE emulat, alimentat din fișier. Ar elimina SVBus și problema semnării, dar hipervizorul ar trebui să aibă propriile drivere NVMe/AHCI și să ascundă discul real. Fezabilitate neverificată, efort mare.
- Windows 7 x64 pe UEFI fără CSM poate avea nevoie de UefiSeven (întreruperea video) **[de testat]**.
- În conversația inițială s-a spus că XP din fișier merge pe UEFI doar din RAM. Sursa e un comentariu de forum; nu lua afirmația ca stabilită.

### Secure Boot și semnarea driverelor
- SVBus nesemnat e blocat de Windows x64 (Vista+). Variantele „semnate” din comunitate au proveniență neclară: **nu le distribui**.
- Semnarea unui driver propriu pentru Vista/7 x64 este azi probabil impracticabilă; pentru 10/11 cere certificat EV și semnare Microsoft **[de testat]**. Rămâne modul test sau F8 la fiecare boot.
- Boot managerul și loaderele vechi, grub4dos sau ReBIOS pot cere Secure Boot dezactivat **[de testat]**.
- Nu dezactiva automat Secure Boot sau verificarea semnăturilor. Explică și lasă utilizatorul să decidă.

### Drivere de hardware în invitat
- În modul fișier, invitatul are nevoie de driver pentru discul fizic. XP nu are AHCI din start **[verificat]**, iar NVMe cu atât mai puțin.
- Windows 7 are nevoie de drivere NVMe și USB 3 injectate pe hardware recent **[de testat]**.
- Testul în VM nu dovedește că merge pe PC real.

### Instalarea în fișier
- Vista și mai nou: `install.wim`/`.esd` aplicat cu DISM.
- XP și mai vechi: nu au WIM. Opțiuni: utilizatorul aduce un VHD pregătit; instalare într-o VM (Hyper-V Gen1 sau QEMU), apoi injectare driver; conversie tip XP2ESD. **Decizie deschisă.** Un XP instalat în VM poate avea HAL/drivere nepotrivite pe hardware real.
- grub4dos cere în general fișier contiguu **[de testat]**.

### Siguranța Windows-ului gazdă
- Salvează BCD (`bcdedit /export`) înainte de orice modificare.
- `bcdboot ... /d` păstrează intrarea implicită **[verificat]**.
- BitLocker / criptarea dispozitivului: modificările de boot pot cere cheia de recuperare. Detectează, avertizează, cere confirmare că utilizatorul are cheia. Fișierul nu trebuie pus pe un volum pe care loaderul nu îl poate citi.
- Fast Startup și hibernarea gazdei: risc de corupere dacă invitatul scrie pe volumul gazdei **[de testat]**.
- XP/2003 pot șterge punctele de restaurare ale volumelor Vista+ **[de testat]**. Ascunde volumul gazdei unde se poate.
- VHDX dinamic se extinde la boot nativ: verifică spațiul pentru dimensiunea maximă **[de testat]**.
- Operațiile trebuie să fie reversibile și jurnalizate; un eșec la mijloc face rollback.

### Licențe
- SVBus: GPLv3 **[verificat]**. grub4dos: GPLv2 **[verificat prin sursă terță]**. ReBIOS: GPL-2.0, cu SeaBIOS LGPL-3.0 ca program separat **[verificat]**. UefiSeven: de verificat.
- Ține-le ca binare separate, cu sursele oferite; nu lega cod GPL în programul propriu dacă va fi închis. De confirmat cu un jurist înainte de vânzare.
- Nu distribui ISO-uri sau chei Windows. Fiecare instalare are nevoie de licența ei.

## 5. Arhitectură propusă

```
crates/
  core/      model, detectare gazdă, matrice de compatibilitate, jurnal + rollback
  image/     citire ISO/WIM, listare ediții, creare VHD/VHDX, DISM
  boot/      backend-uri: native (BCD), grub4dos, rebios
  drivers/   injectare offline (SVBus, AHCI, NVMe)
  cli/       prima interfață
  gui/       după ce CLI-ul e stabil
```

`boot` expune un trait comun (`probe`, `install`, `uninstall`), ca versiunile vechi să se adauge fără să atingă calea nativă. `probe` întoarce motivul exact al refuzului.

## 6. Etape

| Etapă | Conținut | Gata când |
|---|---|---|
| 0 | Spike în VM: VHDX Win11 Home cu boot nativ; VHD Win7 Home cu SVBus; VHD XP cu SVBus; același XP prin ReBIOS în VM cu OVMF | se știe ce pornește, cu pași reproductibili |
| 1 | CLI pentru 8–11 și 7 Ultimate/Enterprise, cu dezinstalare | instalare + ștergere lasă BCD ca înainte |
| 2 | GUI | |
| 3 | 7 Home/Pro, Vista | |
| 4 | XP, 2000, 2003, inclusiv ReBIOS | |
| 5 | 9x, NT4 | doar dacă cercetarea arată o cale |

Etapa 0 vine prima pentru că poate schimba tot restul.

## 7. Testare

- VM-uri Hyper-V Gen1 (BIOS) și Gen2 (UEFI), cu snapshot; boot-ul nativ se testează **în interiorul** VM-ului gazdă.
- Niciodată prima rulare pe PC-ul de lucru.
- Apoi hardware real de probă: unul cu CSM, unul UEFI-only.

## 8. Întrebări deschise

1. Care versiune veche contează cel mai mult (XP, 7 Home, 98)?
2. Pe ce hardware trebuie să meargă?
3. Program gratuit/open source sau comercial?
4. E acceptabil să ceri utilizatorului să dezactiveze Secure Boot pentru versiunile vechi?

## 9. Prim mesaj pentru Claude Code

> Citește SPEC.md. Începe cu etapa 0: propune scripturile pentru cele trei spike-uri în Hyper-V. Nu modifica BCD-ul sau discurile PC-ului meu; lucrează doar în VM-uri. Pune-mi întâi întrebările din secțiunea 8 care blochează etapa 0.

## Surse

- https://github.com/grub4dos/svbus
- https://sourceforge.net/projects/svbus/
- https://technet.microsoft.com/library/gg318048(v=ws.10)
- https://techcommunity.microsoft.com/blog/virtualization/native-vhd-support-in-windows-7/381607
- https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/bcdboot-command-line-options-techref-di
- https://github.com/ReBIOS-Project/ReBIOS
- https://www.tomshardware.com/pc-components/motherboards/developer-brings-legacy-bios-back-to-uefi-only-pcs-with-open-source-tool-rebios-lets-modern-machines-boot-windows-98-xp-and-other-legacy-operating-systems
- https://en.wikipedia.org/wiki/Advanced_Host_Controller_Interface
- https://gr.transcend-info.com/Manual/OneTouchRecovery/statement_OTR.html
