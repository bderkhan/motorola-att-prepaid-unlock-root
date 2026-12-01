#!/usr/bin/env bash
# Post-boot setup after flashing the bootstrapped Magisk init_boot image.
#
# Performs:
#   1. Verifies persistent Magisk root via ADB shell (pre-seeded uid 2000 policy).
#   2. Clears the AT&T Prepaid carrier restriction `no_debugging_features` on user 0.
#   3. Optionally installs the Magisk Manager APK as root.
#   4. Persists Developer Options + USB Debugging in Settings.Global.
#   5. Disables automatic OTA updates (`ota_disable_automatic_update=1`) to protect
#      the single-slot unlock-patched bootloader and Magisk root.
set -euo pipefail

SERIAL=""
MAGISK_APK=""
DISABLE_OTA=1
REBOOT_AFTER=0

usage() {
  cat <<'EOF'
Usage: post-boot-setup.sh [options]

Options:
  --serial <id>          ADB device serial (required if multiple devices are connected)
  --magisk-apk <path>    Install Magisk Manager APK onto the phone as root
  --skip-ota-disable     Do not set ota_disable_automatic_update=1
  --reboot               Reboot the phone after completing setup
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --serial) SERIAL="${2:?missing value}"; shift 2 ;;
    --magisk-apk) MAGISK_APK="${2:?missing value}"; shift 2 ;;
    --skip-ota-disable) DISABLE_OTA=0; shift ;;
    --reboot) REBOOT_AFTER=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

command -v adb >/dev/null 2>&1 || { echo "Error: adb not found in PATH" >&2; exit 1; }

if [[ -z "$SERIAL" ]]; then
  mapfile -t devs < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
  if [[ ${#devs[@]} -ne 1 ]]; then
    echo "Error: expected exactly 1 connected ADB device, found ${#devs[@]}. Pass --serial <id>." >&2
    adb devices -l >&2
    exit 1
  fi
  SERIAL="${devs[0]}"
fi

ADB=(adb -s "$SERIAL")

echo "[1/5] Locating Magisk su binary on $SERIAL..."
SU_BIN=""
for candidate in /debug_ramdisk/su /system/bin/su su; do
  if "${ADB[@]}" shell "$candidate -c id" 2>/dev/null | grep -q "uid=0"; then
    SU_BIN="$candidate"
    break
  fi
done

if [[ -z "$SU_BIN" ]]; then
  echo "Error: root shell not available on $SERIAL." >&2
  echo "       Check /sdcard/Download/unlock-bootstrap.log on the phone for bootstrap diagnostics." >&2
  exit 1
fi
echo "      Root verified via $SU_BIN: $("${ADB[@]}" shell "$SU_BIN -c id" | tr -d '\r')"

echo "[2/5] Clearing carrier base restriction (no_debugging_features) on user 0..."
"${ADB[@]}" shell "$SU_BIN -c 'pm set-user-restriction --user 0 no_debugging_features 0'"

echo "[3/5] Persisting Developer Options and USB Debugging..."
"${ADB[@]}" shell "$SU_BIN -c 'settings put global development_settings_enabled 1 && settings put global adb_enabled 1'"

if [[ -n "$MAGISK_APK" ]]; then
  [[ -f "$MAGISK_APK" ]] || { echo "Error: Magisk APK not found: $MAGISK_APK" >&2; exit 1; }
  echo "[4/5] Installing $(basename "$MAGISK_APK") as root..."
  "${ADB[@]}" push "$MAGISK_APK" /data/local/tmp/Magisk.apk >/dev/null
  "${ADB[@]}" shell "$SU_BIN -c 'pm install -r /data/local/tmp/Magisk.apk && rm -f /data/local/tmp/Magisk.apk'"
else
  echo "[4/5] Skipping Magisk APK install (--magisk-apk not provided)."
fi

if [[ "$DISABLE_OTA" -eq 1 ]]; then
  echo "[5/5] Disabling automatic OTA updates (ota_disable_automatic_update=1)..."
  "${ADB[@]}" shell "$SU_BIN -c 'settings put global ota_disable_automatic_update 1'"
else
  echo "[5/5] Skipping OTA disable (--skip-ota-disable)."
fi

echo ""
echo "=== Verification Summary ==="
echo "  Magisk version:       $("${ADB[@]}" shell "$SU_BIN -c 'magisk -v'" 2>/dev/null | tr -d '\r' || echo unknown)"
echo "  dev_settings_enabled: $("${ADB[@]}" shell settings get global development_settings_enabled | tr -d '\r')"
echo "  adb_enabled:          $("${ADB[@]}" shell settings get global adb_enabled | tr -d '\r')"
echo "  ota_disable_auto:     $("${ADB[@]}" shell settings get global ota_disable_automatic_update | tr -d '\r')"
echo "  active_slot:          $("${ADB[@]}" shell getprop ro.boot.slot_suffix | tr -d '\r')"
echo "  verifiedbootstate:    $("${ADB[@]}" shell getprop ro.boot.verifiedbootstate | tr -d '\r')"
echo "  no_debugging_features still active?"
if "${ADB[@]}" shell dumpsys user | grep -q "no_debugging_features"; then
  echo "    WARNING: no_debugging_features still appears in dumpsys user"
else
  echo "    NO (cleared!)"
fi

if [[ "$REBOOT_AFTER" -eq 1 ]]; then
  echo ""
  echo "Rebooting $SERIAL..."
  "${ADB[@]}" reboot
fi
