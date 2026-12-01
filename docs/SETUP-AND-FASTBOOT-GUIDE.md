# Phone Setup, AT&T Screens & AP Fastboot Button Guide

This guide covers every physical button press and on-screen step on the **Motorola moto g play 2026 (`XT2615-3`, AT&T Prepaid)** so you know exactly what to expect on the phone itself.

---

## 1. Getting Past the AT&T Prepaid & Motorola Setup Screens

After the bootloader unlock factory-wipes the phone (Phase 2), Android boots into the out-of-box setup wizard with AT&T Prepaid overlays (`com.motorola.setup.overlay.att`, `com.aura.oobe.att`).

### Recommended path through the wizard

1. **Language & Start:** Tap **Start** (skip inserting a SIM card if you don't want to activate AT&T prepaid service).
2. **Connect to Wi-Fi (Important):** Connect to a working Wi-Fi network during setup.
   - **Why:** The AT&T setup flow includes an **AT&T Device Unlock / carrier setup** screen. Without Wi-Fi, tapping **Next** on that screen often stalls or loops because it tries to initialize its carrier helper. Once Wi-Fi is connected, **Next** advances cleanly.
3. **Copy apps & data:** Tap **Don't copy**.
4. **Google sign-in:** Tap **Skip** (you can sign in later after rooting).
5. **Screen lock / PIN:** Tap **Skip** for now (makes first-boot verification faster; add your PIN/biometrics after Phase 6).
6. **Motorola / AT&T extra screens:** Decline/skip optional AT&T app bundles, personalization, and diagnostic prompts until you land on the **Android home screen**.

> [!TIP]
> **If the AT&T screen pops back up right after a reboot:** Let Wi-Fi connect (check for the Wi-Fi icon in the status bar), then tap **Next** to finish the remaining prompts all the way to the home screen.

### Why "Build number" taps do nothing after unlock

If you open **Settings → About phone → Device identifiers** (or **Build number**) after the post-unlock wipe and tap **Build number** 7 times, **nothing happens** — no *"You are now X steps away from being a developer"* toast appears.

- **Cause:** AT&T Prepaid carrier provisioning sets the base user restriction `no_debugging_features` on user `0`. That blocks Developer Options, disables USB Debugging in Settings, and blocks `adb install` from shell.
- **You do NOT need to fight Settings:** Simply power off the phone, enter AP Fastboot Flash Mode (below), and flash the Magisk bootstrap `init_boot` from Phase 4. It enables ADB and pre-seeds root automatically at boot, and Phase 6 clears `no_debugging_features` permanently so Developer Options works normally again.

---

## 2. Entering AP Fastboot Flash Mode (Physical Buttons)

Use this whenever you need to flash `lk_a` or `init_boot_a` (or restore a stock backup):

1. **Power the phone completely OFF:**
   - Hold **Power + Volume Up** (or hold **Power** if configured for power menu) → tap **Power off**.
   - Wait ~5 seconds until the screen is completely black and the phone vibrates off.
2. **Hold `Volume Down + Power` together:**
   - Press and hold **Volume Down** first, then press and hold **Power**.
   - Keep holding both buttons until the **AP Fastboot Flash Mode** screen appears (black background with small colored text and a green Android robot / menu box).
   - Release both buttons.
3. **Plug in your USB-C cable** to your Linux PC.

### Reading the AP Fastboot Flash Mode screen

Look at the lines printed on the screen to confirm you are in the right state:

| Line on Screen | What It Means |
| --- | --- |
| `AP Fastboot Flash Mode (Secure)` | You are in the **LK bootloader** — the right place to flash `lk_a` and `init_boot_a`. |
| `Product/Variant: nevada ...` | Confirms the device codename (`nevada`). |
| `oem_locked` | Bootloader is still locked (before Phase 2). |
| `flashing_unlocked` | Bootloader is unlocked (after Phase 2 — ready for Phase 5). |
| `USB connected` / `Transfer Mode: USB Connected` | Cable and USB connection are active. |

### Navigating the bootloader menu

- **Volume Up / Volume Down:** Cycles the highlighted option (`START`, `RESTART BOOTLOADER`, `RECOVERY MODE`, `POWER OFF`, `BARCODES`, etc.).
- **Power button:** Selects the currently highlighted option.

> [!WARNING]
> **Stay in bootloader AP Fastboot Mode — do NOT select `fastbootd` for flashing `init_boot_a`.**
> Userspace `fastbootd` runs the same preflash validation and does not bypass Motorola's AVB size check. Flashing the padded Magisk image directly from bootloader AP Fastboot Mode is faster and more reliable.

---

## 3. Confirming Bootloader Unlock on the Phone

When you run `fastboot oem unlock <YOUR_KEY>` in Phase 2:

1. The phone displays a warning screen asking you to confirm unlocking the bootloader (and warning that userdata will be erased).
2. Press **Volume Up** to accept and unlock (or **Volume Down** to cancel).
3. Wait for the phone to format userdata and reboot automatically.
4. On every boot afterward, you will see Motorola's normal **unlocked bootloader warning screen** (*"Your device has been unlocked and can't be trusted"* — orange verified boot state) for a few seconds before Android boots normally. This is expected on every bootloader-unlocked Android device.

---

## 4. Reading the Bootstrap Log on the Phone (If Needed)

If your PC does not detect ADB after flashing the Phase 4 bootstrap image:

1. Boot to the home screen and open the **Files** app (usually inside the Google folder).
2. Tap **Downloads** and open **`unlock-bootstrap.log`**.
3. You can also plug in USB, pull down the notification shade, tap **Charging this device via USB → File transfer (MTP)**, and copy `Download/unlock-bootstrap.log` to your PC to see exact diagnostic output from the boot hook.
