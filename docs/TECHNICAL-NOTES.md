# Technical Notes

Why each piece of this toolkit is built the way it is on the **Motorola moto g play 2026 (`XT2615-3`, `nevada`, MediaTek MT6835, Android 16)**.

---

## 1. Motorola LK `mot_sec` AVB Validation & the Random Ramdisk Pad

When flashing `init_boot_a` in AP Fastboot Flash Mode, Motorola's MediaTek Little Kernel (`lk`) runs an internal `mot_sec` validation pass over the image's AVB metadata before writing it to flash.

### Why a plain Magisk-patched `init_boot` gets rejected
- A stock `init_boot.img` (8 MiB) ends with an `AVBf` footer pointing to an embedded `AVB0` vbmeta block containing a **hash descriptor** whose `image_size` matches the stock payload length (e.g. `3,289,088` bytes).
- When `magiskboot repack` rebuilds a Magisk-patched image, it updates the **AVB footer's** `original_image_size` and `vbmeta_offset`, but leaves the embedded **hash descriptor's** `image_size` at the stock value.
- Because Magisk strips/recompresses the ramdisk *smaller* than stock (~2.8 MiB vs. ~3.3 MiB), the repacked image ends up with:
  ```text
  footer.original_image_size (2,801,664) < hash_desc.image_size (3,289,088)
  ```
- Motorola's `mot_sec` check rejects that condition (`mot_sec: %s: Hash descriptor image_size %llu is invalid.` logged internally in LK) and returns Fastboot `FAIL` with an **empty error body** (or `Preflash validation failed` in `fastbootd`, even with `--force`).

### Why incompressible random padding fixes it cleanly
- Adding ~768 KiB of `/dev/urandom` bytes (`overlay.d/.pad`) before `magiskboot repack` keeps the LZ4-compressed ramdisk **larger** than stock so `footer.original_image_size >= hash_desc.image_size`, while leaving the stock AVB descriptor untouched.
- **Zero-padding (`dd if=/dev/zero`) does NOT work** — LZ4 compresses all-zero blocks down to a few kilobytes, so `original_image_size` stays below the descriptor threshold.
- `scripts/build-patched-init-boot.sh` automatically adds the random pad and parses the output image's binary `AVBf` footer and `AVB0` hash descriptor to verify `original_image_size >= hash_desc.image_size` before succeeding.

---

## 2. Android 16 GKI Two-Stage Init & Magisk `overlay.d`

On Android 16 GKI devices with a separate `init_boot` partition:
- First-stage `/init` runs from `init_boot`, mounts `/system`, copies only a tiny whitelist (such as `system/etc/ramdisk/build.prop`) into `/second_stage_resources`, calls `SwitchRoot("/system")` + `FreeRamdisk()`, and hands off to second-stage `/system/bin/init`.
- Consequently, **plain `.rc` files or binaries placed directly in `init_boot` are deleted before second-stage `init` parses `.rc` files**, and properties added to `system/etc/ramdisk/build.prop` are overwritten by `/system`/`/vendor` `build.prop` (`ro.adb.secure=1`), `/data/property/persistent_properties`, and `UsbDeviceManager` (`adb_enabled=0`).
- **Magisk solves this** because `magiskinit` replaces first-stage `/init`, patches SELinux (`u:r:magisk:s0`), copies `overlay.d/sbin/*` into `${MAGISKTMP}`, and injects `overlay.d/*.rc` directly into second-stage `init.rc`.

---

## 3. Pre-Seeding Magisk Root for ADB Shell (`uid 2000`)

On Android 16, Background Activity Launch (BAL) restrictions and Cached App Freezer can prevent `magiskd` from popping up the interactive Superuser Grant dialog when `adb shell su` runs before the user has opened the Magisk app — resulting in immediate `su: request rejected`.

To guarantee reliable first-boot root without needing the Magisk Manager APK installed yet, `templates/overlay.d/sbin/bootstrap_adb.sh` pre-seeds Magisk's SQLite database directly at `sys.boot_completed=1`:

```sh
"$MAGISK_DIR/magisk" --sqlite \
  "INSERT OR REPLACE INTO policies (uid, policy, until, logging, notification) VALUES (2000, 2, 0, 0, 0);"
```

- `uid = 2000`: Android `shell` (`com.android.shell` / ADB shell).
- `policy = 2`: `ALLOW`.
- `until = 0`: permanent.
- `logging = 0, notification = 0`: avoids `content://com.topjohnwu.magisk.provider` IPC before the Magisk app is installed.

---

## 4. Avoiding Binder Hangs in Boot Hooks

In `u:r:magisk:s0` during `sys.boot_completed=1`, calling `pm` / `cmd package` (`ShellCallback` / `ResultReceiver` reverse Binder calls into `system_server`) can **deadlock indefinitely**.

- Our boot hook (`templates/overlay.d/sbin/bootstrap_adb.sh`) therefore performs **zero `pm`/`cmd` calls** and wraps `settings` calls with `timeout 20 ... </dev/null`.
- All `pm` commands (`pm set-user-restriction`, `pm install`) run cleanly afterward over ADB via `scripts/post-boot-setup.sh`.

---

## 5. Clearing Carrier Restrictions (`0.xml` Is Binary ABX)

On Android 16, `/data/system/users/0.xml` is stored in **Android Binary XML (`ABX\0`)**, not plain text. Never run `sed -i` on it — text edits silently fail to match binary tokens and can corrupt file ownership (`system:system`, `0600`) or SELinux context (`u:object_r:system_data_file:s0`).

Instead, once root is live, Android's own API clears the carrier base restriction cleanly and persists a valid ABX file through `UserManagerService`:

```bash
adb shell /debug_ramdisk/su -c "pm set-user-restriction --user 0 no_debugging_features 0"
```

---

## 6. Note on SIM / Network Lock Status

- Bootloader unlock and Magisk root are independent from carrier SIM-lock enforcement in the modem/baseband (`md1img`).
- On the tested AT&T Prepaid `XT2615-3`, Android Settings reported **Network Lock: Unlocked** after setup; always verify actual cellular behavior by testing with a non-AT&T SIM card if you intend to use another carrier.
