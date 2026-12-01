# Motorola moto g play 2026 (XT2615-3 / AT&T Prepaid) — Unlock & Root Guide

[![Device](https://img.shields.io/badge/Device-moto%20g%20play%202026%20(XT2615--3)-blue)](#supported-device)
[![Android](https://img.shields.io/badge/Android-16%20(GKI%20init__boot)-green)](#supported-device)
[![Root](https://img.shields.io/badge/Root-Magisk%20v31.1-orange)](#prerequisites--downloads)
[![License: MIT](https://img.shields.io/badge/License-MIT-lightgrey.svg)](LICENSE)

A complete, ready-to-use guide and toolkit for taking a carrier-locked **AT&T Prepaid Motorola moto g play 2026 (`XT2615-3`, codename `nevada`, MediaTek MT6835, Android 16)** from stock and locked to **bootloader-unlocked and persistently rooted with Magisk** — using only free, open-source tools and your own phone's firmware dumps.

> [!IMPORTANT]
> **Read Before Starting**
> - **Back up your data:** Unlocking the bootloader performs a full factory wipe of userdata.
> - **Never flash another phone's dumps:** Always dump and patch **your own phone's** `lk_a` and `init_boot_a` partitions. Mixing firmware across builds or units can brick the device.
> - **Lawful owner use:** This repository is for unlocking and administering hardware you own. Keep your own serial numbers, unlock keys, and backups private — never commit them to Git.

---

## Table of Contents

- [Supported Device](#supported-device)
- [What You Get](#what-you-get)
- [Prerequisites & Downloads](#prerequisites--downloads)
- [Step-by-Step Guide](#step-by-step-guide)
  - [Phase 0: Initial Phone Setup & ADB Access](#phase-0-initial-phone-setup--adb-access)
  - [Phase 1: Temporary Root & Full Stock Partition Backups](#phase-1-temporary-root--full-stock-partition-backups)
  - [Phase 2: Unlock the Bootloader (Val Protocol)](#phase-2-unlock-the-bootloader-val-protocol)
  - [Phase 3: Post-Wipe Setup (Getting Past AT&T & Motorola Screens)](#phase-3-post-wipe-setup-getting-past-att--motorola-screens)
  - [Phase 4: Build Your Patched & Padded Magisk `init_boot` Image](#phase-4-build-your-patched--padded-magisk-init_boot-image)
  - [Phase 5: Flash `init_boot_a` in AP Fastboot Mode](#phase-5-flash-init_boot_a-in-ap-fastboot-mode)
  - [Phase 6: First Boot, Clear Carrier Restrictions & Protect Root](#phase-6-first-boot-clear-carrier-restrictions--protect-root)
- [Should You Install System Updates (OTAs)?](#should-you-install-system-updates-otas)
- [Repository Layout](#repository-layout)
- [Additional Guides](#additional-guides)
- [Credits & License](#credits--license)

---

## Supported Device

| Property | Tested Value |
| --- | --- |
| **Retail Model** | Motorola moto g play - 2026 |
| **SKU / Carrier** | `XT2615-3` / AT&T Prepaid (`ro.oem.key1=attpre`) |
| **Codename / SoC** | `nevada` / MediaTek MT6835 (`arm64-v8a`) |
| **Android Version** | Android 16 (SDK 36), Virtual A/B, GKI `init_boot` (8 MiB) |
| **Tested Firmware** | `W1WN36.18-111` (slot `a`) |

> [!NOTE]
> Other `nevada` variants (such as `XT2615V` / `XT2615-1`) follow the same core architecture, but **always verify your exact SKU, build ID, active slot, and `PREINITDEVICE`** on your own device before flashing anything.

---

## What You Get

| Capability | End State |
| --- | --- |
| **Bootloader** | `securestate: flashing_unlocked` (free — bypasses Motorola's "Not qualified" carrier portal block) |
| **Persistent Root** | Magisk v31.1 in `init_boot_a` (`su -c id` → `uid=0(root)` across reboots) |
| **Carrier Debug Block Removed** | AT&T base restriction `no_debugging_features` cleared via Android's own API; survives reboot |
| **USB Debugging** | Enabled, persistent, and pre-authorized with your PC's ADB key (no RSA nag prompt) |
| **OTA Protection** | Automatic updates disabled so an overnight OTA cannot switch slots or wipe root |

---

## Prerequisites & Downloads

Download these tools onto a **Linux PC** (Ubuntu/Debian/Fedora/Arch, `x86_64` or `arm64`) with a reliable USB-C data cable:

| Tool | Purpose | Source |
| --- | --- | --- |
| **Android Platform-Tools** | `adb` and `fastboot` binaries | [Google Platform-Tools](https://developer.android.com/tools/releases/platform-tools) |
| **Magisk v31.1 APK** | Root framework + host-side `magiskboot` & `boot_patch.sh` | [topjohnwu/Magisk v31.1](https://github.com/topjohnwu/Magisk/releases/tag/v31.1) |
| **DFRoot v4.7 APK** | One-shot temporary root on locked bootloader (for stock backups) | [diabl0w/DFRoot v4.7](https://github.com/diabl0w/DFRoot/releases/tag/v4.7) |
| **KernelSU v3.3.1 APK** | Grants Shell root during the DFRoot temporary-root session | [tiann/KernelSU v3.3.1](https://github.com/tiann/KernelSU/releases/tag/v3.3.1) |
| **Val Protocol** | Patches your own `lk_a` dump for bootloader unlock (`dc7f41f9b1a3`) | [Maikyxd/val-protocol](https://github.com/Maikyxd/val-protocol) *(GUI wrapper: [Valhalla](https://github.com/crabcakes97/Valhalla))* |
| **Python 3 + `pyusb`** | Required only if using `scripts/flash-fastboot-direct.py` | `pip install pyusb` |

Also ensure `unzip`, `sha256sum`, and `python3` are installed on your Linux host, and clone this repository:

```bash
git clone https://github.com/bderkhan/motorola-att-prepaid-unlock-root.git
cd motorola-att-prepaid-unlock-root
```

---

## Step-by-Step Guide

### Phase 0: Initial Phone Setup & ADB Access

1. Complete the initial out-of-box setup on the phone (connect to Wi-Fi; Google sign-in is optional).
2. Enable Developer Options and USB Debugging:
   - Open **Settings → About phone → Device identifiers** (or **Build number**) and tap **Build number** 7 times.
   - Open **Settings → System → Developer options** and enable **USB debugging** (and **OEM unlocking** if available).
3. Plug the phone into your PC, run `adb devices`, and tap **Allow** on the phone's RSA prompt.
4. Confirm your device identity and active slot:

```bash
adb shell getprop ro.product.device        # expected: nevada
adb shell getprop ro.boot.hardware.sku     # expected: XT2615-3
adb shell getprop ro.oem.key1              # expected: attpre
adb shell getprop ro.build.display.id
adb shell getprop ro.boot.slot_suffix      # expected: _a
```

> [!TIP]
> **Check Motorola's official unlock portal first** (just in case your SKU qualifies): boot into Fastboot (`adb reboot bootloader`), run `fastboot oem get_unlock_data`, and check [Motorola's Bootloader Unlock Portal](https://en-us.support.motorola.com/app/standalone/bootloader/unlock-your-device-b). AT&T Prepaid (`attpre`) SKUs normally return *"Not qualified"* — continue to Phase 1 for the free Val Protocol method.

---

### Phase 1: Temporary Root & Full Stock Partition Backups

Before modifying anything, dump **this phone's own** stock partitions while the bootloader is still locked.

1. Install DFRoot and KernelSU onto the phone:
   ```bash
   adb install DFRoot_4.7.apk
   adb install KernelSU_v3.3.1_32680-release.apk
   ```
2. On the phone, open **DFRoot** and run it once to obtain temporary root.
   - If the one-shot exploit fails, **reboot the phone cleanly** before trying again — never blind-retry in a half-modified boot.
3. Open **KernelSU → Superuser** and grant root to **Shell** (`com.android.shell`).
4. Run our backup script — it dumps `lk_a/b`, `init_boot_a/b`, `boot_a/b`, and `vbmeta_a/b` and verifies phone-vs-host SHA-256 hashes for every single file:
   ```bash
   ./scripts/dump-stock-partitions.sh
   ```
   Backups are saved under `./backups/<YOUR_SERIAL>/` (gitignored). **Copy this folder somewhere safe before proceeding.**

---

### Phase 2: Unlock the Bootloader (Val Protocol)

1. Clone [Maikyxd/val-protocol](https://github.com/Maikyxd/val-protocol) (tested at commit `dc7f41f9b1a32da1a78ef327bb62d2bef17d7bd0`).
2. Patch **your own** `backups/<SERIAL>/lk_a.img` with the `unlock-serial` preset and generate your matching per-device unlock key (keep your secret and generated key private):
   ```bash
   python3 /path/to/val-protocol/lk_auto_patch.py \
     backups/<SERIAL>/lk_a.img \
     -o backups/<SERIAL>/lk_a.unlock-serial.img \
     --preset unlock-serial \
     --key-token-secret "<YOUR_PRIVATE_SECRET>"

   python3 /path/to/val-protocol/lk_keygen.py \
     --serial "<YOUR_SERIAL>" \
     --key-token-secret "<YOUR_PRIVATE_SECRET>"
   ```
3. Boot the phone into **AP Fastboot Flash Mode** (`adb reboot bootloader`, or physically: power off → hold **Volume Down + Power** — see [`docs/SETUP-AND-FASTBOOT-GUIDE.md`](docs/SETUP-AND-FASTBOOT-GUIDE.md)).
4. Flash your patched `lk_a` to **slot `a` only** (never overwrite `lk_b`):
   ```bash
   # Standard fastboot CLI:
   fastboot flash lk_a backups/<SERIAL>/lk_a.unlock-serial.img

   # Or if stock fastboot hangs on your host, use our guarded direct-USB flasher:
   python3 scripts/flash-fastboot-direct.py \
     --image backups/<SERIAL>/lk_a.unlock-serial.img \
     --partition lk_a \
     --allow-locked
   ```
5. Reboot directly back into the bootloader so the patched `lk_a` is active:
   ```bash
   fastboot reboot-bootloader
   ```
6. Send the unlock command with the key generated in step 2:
   ```bash
   fastboot oem unlock <YOUR_GENERATED_UNLOCK_KEY>
   ```
7. **On the phone screen:** an unlock confirmation prompt appears. Press **Volume Up** to confirm.
   - The phone wipes userdata and reboots.
   - Confirm `securestate: flashing_unlocked` on the AP Fastboot screen or via `fastboot getvar securestate`.

---

### Phase 3: Post-Wipe Setup (Getting Past AT&T & Motorola Screens)

After the bootloader unlock wipe, Android boots back into the AT&T Prepaid / Motorola setup wizard — and **AT&T re-applies `no_debugging_features`**, which makes tapping **Build number** in Settings do nothing.

Follow [`docs/SETUP-AND-FASTBOOT-GUIDE.md`](docs/SETUP-AND-FASTBOOT-GUIDE.md) for the exact screen-by-screen walkthrough:
1. **Connect to Wi-Fi during setup** (required so the AT&T Device Unlock / carrier setup page doesn't stall on *Next*).
2. Skip Google sign-in / extra Motorola setup prompts until you reach the **home screen**.
3. **Do not waste time tapping Build number** — it is carrier-blocked until Phase 6 clears `no_debugging_features`.
4. Power the phone off and enter **AP Fastboot Flash Mode** (**Volume Down + Power**).

---

### Phase 4: Build Your Patched & Padded Magisk `init_boot` Image

Because Developer Options is blocked after the wipe, our turnkey host-side script builds a Magisk `init_boot` image from **your own** stock `init_boot_a.img` that:
- Patches `init_boot` with Magisk v31.1 (`KEEPVERITY=true`, `KEEPFORCEENCRYPT=true`, `PREINITDEVICE=sdc18`),
- Embeds an `overlay.d` first-boot hook that pre-authorizes your PC's `~/.android/adbkey.pub`, enables USB ADB, and pre-seeds root (`uid=2000`) in Magisk's SQLite policy table,
- Adds a **768 KiB incompressible random ramdisk pad** (`overlay.d/.pad`) required to pass Motorola MediaTek LK's `mot_sec` AVB preflash check (see [`docs/TECHNICAL-NOTES.md`](docs/TECHNICAL-NOTES.md)), and
- Automatically verifies exact image size, AVB footer bounds, and every injected file!

Run `adb start-server` once if you don't yet have `~/.android/adbkey.pub`, then build:

```bash
./scripts/build-patched-init-boot.sh \
  --stock-init-boot backups/<SERIAL>/init_boot_a.img \
  --magisk-apk /path/to/Magisk-v31.1.apk \
  --output backups/<SERIAL>/init_boot_a.magisk-bootstrap.img
```

Wait for `BUILD & VERIFICATION COMPLETE` and note the printed SHA-256.

---

### Phase 5: Flash `init_boot_a` in AP Fastboot Mode

> [!WARNING]
> **Stay in bootloader AP Fastboot Flash Mode** (black screen with Android/Motorola bootloader text and `flashing_unlocked`). Do **not** switch into `fastbootd` — `fastbootd` enforces the same preflash validation and is slower/less reliable for `init_boot_a`.

With the phone in **AP Fastboot Flash Mode** (**Volume Down + Power** from powered off):

```bash
# Option A: Standard fastboot CLI
fastboot flash init_boot_a backups/<SERIAL>/init_boot_a.magisk-bootstrap.img
fastboot reboot

# Option B: Guarded direct-USB flasher (use if stock fastboot hangs at "Fetching super" or "< waiting for any device >")
python3 scripts/flash-fastboot-direct.py \
  --image backups/<SERIAL>/init_boot_a.magisk-bootstrap.img \
  --partition init_boot_a \
  --expect-sha256 <SHA256_FROM_PHASE_4> \
  --reboot
```

Wait ~60–90 seconds for Android to finish booting to the home screen. Your PC should automatically see the phone in `adb devices` with **no RSA prompt**.

---

### Phase 6: First Boot, Clear Carrier Restrictions & Protect Root

Run the turnkey post-boot setup script — it verifies root (`uid=0`), clears AT&T's `no_debugging_features` restriction permanently, installs the Magisk Manager app, persists Developer Options + USB Debugging, and disables automatic OTA updates:

```bash
./scripts/post-boot-setup.sh \
  --magisk-apk /path/to/Magisk-v31.1.apk \
  --reboot
```

After the phone finishes rebooting:
1. Verify persistent ADB, root, and cleared restrictions:
   ```bash
   adb shell /debug_ramdisk/su -c id          # expected: uid=0(root) ... u:r:magisk:s0
   adb shell settings get global adb_enabled  # expected: 1
   adb shell dumpsys user | grep no_debugging_features || echo "Cleared!"
   ```
2. Open the **Magisk** app on the phone:
   - If Magisk asks for *"Additional setup"* and offers to re-patch/reboot, **decline** while you are still on the custom bootstrap `init_boot` (or switch to a clean Magisk image first — see step 3 below).
   - Check **Superuser** to confirm Shell is granted.
3. *(Optional, recommended cleanup)* Now that `no_debugging_features` is permanently cleared and Magisk is installed, you can optionally build and flash a **clean** Magisk `init_boot` (without the one-shot bootstrap hook, still keeping the required random pad for fastboot flashing):
   ```bash
   ./scripts/build-patched-init-boot.sh \
     --mode clean \
     --stock-init-boot backups/<SERIAL>/init_boot_a.img \
     --magisk-apk /path/to/Magisk-v31.1.apk \
     --output backups/<SERIAL>/init_boot_a.magisk-clean.img
   ```
   Flash it in AP Fastboot Mode just like Phase 5.

---

## Should You Install System Updates (OTAs)?

> [!CAUTION]
> **Short answer: NO — do NOT install routine or automatic OTA updates if you want to stay rooted and avoid boot problems.**

1. **Single-slot patched bootloader (`lk_a` vs. stock `lk_b`):** Only slot `a`'s bootloader (`lk_a`) is unlock-patched; `lk_b` is still stock. On Virtual A/B devices, an OTA writes to slot `b` and switches the active slot to `b` on reboot — booting the unpatched stock `lk_b` against an unlocked/modified device.
2. **Overwrites `init_boot` (loses Magisk root):** An OTA flashes a stock `init_boot` into the new slot, wiping out Magisk unless you catch it before rebooting and patch the inactive slot.
3. **Newer patches can close temp-root exploits & re-tighten carrier locks:** Future security updates can break DFRoot or re-enable carrier restrictions (`com.motorola.paks`, `com.motorola.omadm.att`).

**Read the full guide in [`docs/OTA-AND-UPDATES.md`](docs/OTA-AND-UPDATES.md)** for:
- How to keep OTAs blocked (`ota_disable_automatic_update=1` + optional reversible Magisk whiteout module for `com.motorola.ccc.ota`), and
- The exact manual procedure to follow if you ever deliberately decide to take an update later.

---

## Repository Layout

| Path | Description |
| --- | --- |
| [`README.md`](README.md) | End-to-end quickstart guide |
| [`docs/SETUP-AND-FASTBOOT-GUIDE.md`](docs/SETUP-AND-FASTBOOT-GUIDE.md) | Hands-on phone walkthrough: AT&T/Motorola screens, AP Fastboot buttons, unlock prompt |
| [`docs/OTA-AND-UPDATES.md`](docs/OTA-AND-UPDATES.md) | Complete OTA policy, blocking OTAs, and safe manual update procedure |
| [`docs/TECHNICAL-NOTES.md`](docs/TECHNICAL-NOTES.md) | Concise technical explanation of Moto `mot_sec` AVB padding, Android 16 two-stage init, ABX XML, and Magisk SQLite pre-seeding |
| [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) | Fixes for common fastboot, USB udev, ADB, Magisk, and rollback issues |
| [`scripts/dump-stock-partitions.sh`](scripts/dump-stock-partitions.sh) | Dumps & SHA-256-verifies your phone's own stock partitions via temporary root |
| [`scripts/build-patched-init-boot.sh`](scripts/build-patched-init-boot.sh) | Host-side Magisk `init_boot` patcher + `overlay.d` injector + random padder + verifier |
| [`scripts/flash-fastboot-direct.py`](scripts/flash-fastboot-direct.py) | Guarded direct-USB `pyusb` fastboot flasher for hosts where stock `fastboot` hangs |
| [`scripts/post-boot-setup.sh`](scripts/post-boot-setup.sh) | Verifies root, clears `no_debugging_features`, installs Magisk APK, disables auto-OTA |
| [`templates/overlay.d/`](templates/overlay.d/) | Clean Magisk `overlay.d` init `.rc` and first-boot ADB/root bootstrap script |

---

## Additional Guides

- **[Phone Setup & Fastboot Button Guide](docs/SETUP-AND-FASTBOOT-GUIDE.md)** — Getting past AT&T Prepaid screens and using physical Fastboot menus.
- **[OTA Updates & Staying Rooted](docs/OTA-AND-UPDATES.md)** — What happens if the phone gets an update, how to block it, and how to update safely if you choose to.
- **[Technical Notes](docs/TECHNICAL-NOTES.md)** — Why each step (random padding, `overlay.d`, SQLite pre-seeding, `pm set-user-restriction`) works on Android 16.
- **[Troubleshooting & Rollback](docs/TROUBLESHOOTING.md)** — Fixing `Preflash validation failed`, USB permissions, hung fastboot, and restoring stock `init_boot`.

---

## Credits & License

- **[Magisk](https://github.com/topjohnwu/Magisk)** (topjohnwu) — Root framework & `magiskboot`
- **[Val Protocol](https://github.com/Maikyxd/val-protocol)** (Maikyxd) & **[Valhalla](https://github.com/crabcakes97/Valhalla)** — Motorola MediaTek LK bootloader unlock research
- **[DFRoot](https://github.com/diabl0w/DFRoot)** (diabl0w) & **[KernelSU](https://github.com/tiann/KernelSU)** (tiann) — Temporary root for locked-bootloader partition backups

All scripts and documentation in this repository are released under the [MIT License](LICENSE). Upstream tools retain their own licenses.
