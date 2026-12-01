# Troubleshooting & Rollback

## Fastboot & Flashing Issues

### `FAILED (remote: '')` or `(bootloader) Preflash validation failed`
- **Cause:** The Magisk-patched `init_boot` ramdisk compressed smaller than stock, making `footer.original_image_size < hash_desc.image_size` and tripping Motorola LK's `mot_sec` check.
- **Fix:**
  1. Build your image with `scripts/build-patched-init-boot.sh` (which adds a 768 KiB `/dev/urandom` pad and verifies the AVB footer bounds automatically).
  2. If your stock ramdisk is unusually large, increase the pad size: `--pad-kb 1024`.
  3. Make sure you are flashing from **bootloader AP Fastboot Flash Mode**, not `fastbootd`.

### `fastboot` hangs at `< waiting for any device >` or `Fetching super`
- **Cause 1 (Linux USB permissions):** Your user doesn't have write permission on the Motorola USB device node (`/dev/bus/usb/...`).
  - Add a udev rule for Motorola (`22b8`) and Google (`18d1`):
    ```bash
    echo 'SUBSYSTEM=="usb", ATTR{idVendor}=="22b8", MODE="0666", GROUP="plugdev"' | sudo tee /etc/udev/rules.d/51-android-motorola.rules
    echo 'SUBSYSTEM=="usb", ATTR{idVendor}=="18d1", MODE="0666", GROUP="plugdev"' | sudo tee -a /etc/udev/rules.d/51-android-motorola.rules
    sudo udevadm control --reload-rules && sudo udevadm trigger
    ```
    Then unplug and replug the phone.
- **Cause 2 (Stock CLI `Fetching super` stall):** Some versions of `fastboot` stall querying dynamic partition metadata on MediaTek Virtual A/B devices.
  - **Fix:** Use `scripts/flash-fastboot-direct.py`, which speaks the Fastboot USB protocol directly without fetching `super`:
    ```bash
    python3 scripts/flash-fastboot-direct.py \
      --image backups/<SERIAL>/init_boot_a.magisk-bootstrap.img \
      --partition init_boot_a \
      --reboot
    ```

### Never reboot after a failed flash
- If a flash returns `FAIL`, the phone is still safely in AP Fastboot Flash Mode. Do not run `fastboot reboot` until a flash succeeds — inspect the error and fix the image first so you don't have to physically re-enter fastboot.

---

## ADB & First-Boot Issues

### Phone boots normally, but `adb devices` shows nothing (or `unauthorized`)
1. Check `lsusb | grep -i motorola`:
   - `22b8:2e82` = MTP-only (ADB function is off).
   - `22b8:2e76` or `22b8:2e81` = ADB function is active.
2. Check the bootstrap log on the phone:
   - Open **Files → Downloads → `unlock-bootstrap.log`** on the phone (or switch USB mode to **File transfer** and read it from your PC).
   - If the file does not exist, verify `fastboot getvar current-slot` is `a` and that the flash of `init_boot_a` returned `OKAY`.
   - If `adb devices` shows `unauthorized`, confirm you passed the matching `~/.android/adbkey.pub` from the **same PC** running `adb` when building the image (`--adb-pubkey ~/.android/adbkey.pub`).
3. You can also try the Wi-Fi ADB fallback started by the bootstrap hook:
   - Check the phone's IP in **Settings → Network & internet → Wi-Fi → (your network) → IP address**, then run:
     ```bash
     adb connect <PHONE_IP>:5555
     ```

### `adb shell su` says `inaccessible or not found` or `Permission denied`
- On first boot (before the Magisk Manager APK is installed and `/system/bin/su` is on your default `PATH`), call Magisk's binary directly:
  ```bash
  adb shell /debug_ramdisk/su -c id
  ```
- If you already installed Magisk Manager and `su` is denied, open **Magisk → Superuser** and explicitly enable **Shell** (Android 16 blocks background auto-popups from `magiskd`).

### `adb install` fails with `SecurityException: Shell does not have permission to access user 0`
- **Cause:** AT&T Prepaid's `no_debugging_features` base user restriction is still active.
- **Fix:** Run `scripts/post-boot-setup.sh --magisk-apk /path/to/Magisk-v31.1.apk`, or clear it manually as root:
  ```bash
  adb shell /debug_ramdisk/su -c "pm set-user-restriction --user 0 no_debugging_features 0"
  ```

---

## Rollback: Restoring Stock `init_boot_a`

If a patched `init_boot_a` ever misbehaves or fails to boot:

1. Power the phone off (if stuck in a bootloop, hold **Power + Volume Down** for ~10–15 seconds until it resets directly into **AP Fastboot Flash Mode**).
2. Flash **your own** verified stock `init_boot_a.img` backup from Phase 1:
   ```bash
   fastboot flash init_boot_a backups/<SERIAL>/init_boot_a.img
   fastboot reboot
   ```

> [!CAUTION]
> **Do NOT blindly relock the bootloader (`fastboot oem lock`) or flash stock `lk_a`** while modified partitions or an unlocked state are present. Restoring stock `init_boot_a` alone cleanly removes Magisk and restores stock boot behavior without touching the bootloader.
