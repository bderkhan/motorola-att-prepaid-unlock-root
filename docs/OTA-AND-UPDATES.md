# System Updates (OTAs) & Keeping Root

## Short Answer: Should You Update the Phone?

> [!CAUTION]
> **NO — do NOT accept automatic or routine Android / Motorola / AT&T OTA updates** if you want to keep root and avoid boot trouble.

Disable automatic system updates immediately after rooting (`scripts/post-boot-setup.sh` does this for you automatically).

---

## Why Routine OTAs Are Risky on This Setup

Three concrete things happen when a stock Virtual A/B OTA installs on this phone:

### 1. Single-Slot Patched Bootloader (`lk_a` vs. Stock `lk_b`)
- During Phase 2, only **`lk_a`** (active slot `a`) was patched with Val Protocol; **`lk_b`** remains completely stock.
- Because the moto g play 2026 uses **Virtual A/B seamless updates**, an OTA installs the new firmware to the **inactive slot (`b`)** and switches the active boot slot to **`b`** on the next reboot.
- Booting slot `b` runs the **unpatched stock `lk_b`** (or a newly overwritten OTA `lk_b`), which has not been qualified with your unlock state and can cause unexpected boot behavior or lock-state issues.

### 2. Overwrites `init_boot` (Loses Magisk Root)
- Every full/incremental OTA replaces the target slot's `init_boot` partition with a stock unpatched image.
- If the phone reboots into the updated slot without Magisk patched into that slot's `init_boot`, **you lose root** (and if carrier restrictions re-apply, you lose ADB debugging too).

### 3. Security Patches Can Break Exploits & Re-Assert Carrier Locks
- Newer firmware releases can patch the **DFRoot** temporary-root kernel vulnerability used in Phase 1 (meaning if you ever needed to re-dump partitions from a locked state, that route could be gone).
- Carrier OTA packages can also re-trigger AT&T Prepaid provisioning (`com.motorola.paks`, `com.motorola.omadm.att`).

---

## How to Keep OTAs Safely Blocked

### Level 1: Disable Automatic System Updates (Included in `post-boot-setup.sh`)

Run via ADB (already applied automatically by `scripts/post-boot-setup.sh`):

```bash
adb shell /debug_ramdisk/su -c "settings put global ota_disable_automatic_update 1"
```

Verify the setting is active:

```bash
adb shell settings get global ota_disable_automatic_update
# Expected output: 1
```

You can also confirm in **Settings → System → Developer options → Automatic system updates** that the toggle is **OFF**.

### Level 2 (Optional, Stronger & 100% Reversible): Hide the Motorola Updater via a Magisk Module

Setting `ota_disable_automatic_update=1` stops silent background reboots, but Motorola's updater (`com.motorola.ccc.ota`, located at `/system_ext/priv-app/3c_ota/3c_ota.apk`) can still nag you with update notifications.

If you want to silence and block Motorola's OTA client cleanly **without ever modifying `/system` or `/system_ext`**, install a tiny, 100% reversible Magisk module that overlays an empty directory over `/system/system_ext/priv-app/3c_ota`:

1. Create a folder `moto-ota-guard/` with two files:

   **`moto-ota-guard/module.prop`**
   ```ini
   id=moto_ota_guard
   name=Motorola OTA Guard (nevada)
   version=1.0
   versionCode=1
   author=owner
   description=Reversibly hides the Motorola OTA updater APK via Magisk overlay without modifying system partitions.
   ```

   **`moto-ota-guard/customize.sh`**
   ```sh
   [ "$(getprop ro.product.device)" = "nevada" ] || abort "Wrong device (expected nevada)"
   [ "$(getprop ro.boot.flash.locked)" = "0" ] || abort "Bootloader is not unlocked"
   [ -f /system_ext/priv-app/3c_ota/3c_ota.apk ] || abort "Updater APK not found at expected path"

   REPLACE="
   /system/system_ext/priv-app/3c_ota
   "
   ui_print "- Reversibly hiding Motorola OTA updater (com.motorola.ccc.ota)"
   ```

2. Zip the contents (`cd moto-ota-guard && zip -r ../moto-ota-guard.zip .`), transfer `moto-ota-guard.zip` to the phone, and install it in **Magisk Manager → Modules → Install from storage**, then reboot.
3. **To undo at any time:** Simply disable or remove `Motorola OTA Guard` in Magisk Manager and reboot — the original stock APK is untouched.

*(Note: On AT&T Prepaid builds, `com.motorola.omadm.att` also handles carrier OMA-DM checks. Leave it untouched unless it interferes, or disable it reversibly via `pm disable-user --user 0 com.motorola.omadm.att` as root.)*

---

## What If You Deliberately Want to Update Later?

If a future Android update is truly worth taking, **never let the phone auto-reboot into an OTA**. Follow this manual checklist instead:

1. **Back up everything first:**
   - Copy personal data off the phone.
   - Ensure you still have verified copies of your original stock `lk_a`, `lk_b`, `init_boot_a`, and `init_boot_b` backups.
2. **Audit whether the OTA touches `lk`:**
   - Inspect the OTA payload (or community reports for `nevada` / `XT2615-3`) before installing.
   - **If the OTA updates `lk`:** Do **not** blindly switch to the inactive slot until you have confirmed how the updated `lk` behaves with `flashing_unlocked` (and have a safe plan for the target slot's `lk`).
3. **Disable any OTA-guard Magisk module** (and restore stock `init_boot` on the active slot via **Magisk → Uninstall → Restore Images**, **without rebooting**) if the OTA requires stock `init_boot` verification.
4. **Download and install the OTA, but DO NOT TAP "RESTART NOW":**
   - Wait until the Android updater finishes Step 2 (optimizing / post-install) and prompts you to reboot.
5. **Patch the inactive slot before rebooting:**
   - Open **Magisk Manager → Install → Install to Inactive Slot (After OTA)**.
   - Wait for Magisk to report success.
   - *(Alternatively, if you prefer host-side patching with the `mot_sec` pad, dump the newly written inactive slot's `init_boot_<inactive>` over root ADB, patch it with `scripts/build-patched-init-boot.sh`, and write it back before rebooting.)*
6. **Reboot and verify:**
   - Confirm `adb shell su -c id` still returns `uid=0(root)`, check `getprop ro.boot.slot_suffix`, and verify `no_debugging_features` did not return (`dumpsys user | grep no_debugging_features`).
   - Re-enable `ota_disable_automatic_update=1` (and your OTA guard module if used).

> [!TIP]
> **Play Store apps and Google Play System Updates** are separate from full Android firmware OTAs:
> - **Google Play Store app updates** are completely safe and will not affect root or your bootloader.
> - **Google Play System Updates** (Mainline APEX modules under *Settings → Security & privacy → System & updates*) do not overwrite `lk` or `init_boot`, though rebooting cleanly after one is still good practice.
