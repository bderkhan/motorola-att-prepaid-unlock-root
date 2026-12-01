#!/system/bin/sh
# Magisk overlay.d first-boot ADB & root bootstrap hook.
# Runs in u:r:magisk:s0 at sys.boot_completed=1.
# NOTE: Do not call `pm` or `cmd` from this hook; binder callbacks from the
# magisk domain can deadlock during boot. Clear restrictions from ADB after boot.

MAGISK_DIR="$1"
LOG=/data/media/0/Download/unlock-bootstrap.log

{
  echo "=== unlock bootstrap $(date) ==="
  id -Z

  # 1. Pre-seed Magisk superuser grant for ADB shell (uid 2000, policy 2 = allow).
  #    Setting logging=0 and notification=0 avoids IPC to a not-yet-installed manager APK.
  "$MAGISK_DIR/magisk" --sqlite     "INSERT OR REPLACE INTO policies (uid, policy, until, logging, notification) VALUES (2000, 2, 0, 0, 0);" 2>&1
  "$MAGISK_DIR/magisk" --sqlite "SELECT uid, policy FROM policies;" 2>&1

  # 2. Pre-authorize host ADB public key (works with ro.adb.secure=1, no RSA popup needed).
  mkdir -p /data/misc/adb
  chown 1000:2000 /data/misc/adb
  chmod 02750 /data/misc/adb
  if [ -f "$MAGISK_DIR/adbkey.pub" ]; then
    cp "$MAGISK_DIR/adbkey.pub" /data/misc/adb/adb_keys
    chown 1000:2000 /data/misc/adb/adb_keys
    chmod 0640 /data/misc/adb/adb_keys
    chcon u:object_r:adb_keys_file:s0 /data/misc/adb /data/misc/adb/adb_keys 2>/dev/null || true
  fi

  # 3. Attempt to enable Developer Options and ADB settings (timeout-wrapped;
  #    carrier restriction no_debugging_features may reject adb_enabled until cleared).
  timeout 20 settings put global development_settings_enabled 1 </dev/null 2>&1
  timeout 20 settings put global adb_enabled 1 </dev/null 2>&1

  # 4. Force USB ADB function and optional TCP:5555 fallback, then restart adbd.
  setprop persist.sys.usb.config mtp,adb
  setprop sys.usb.config mtp,adb
  setprop service.adb.tcp.port 5555
  setprop ctl.restart adbd

  sleep 2
  echo "su_paths: $(ls -la /system/bin/su 2>&1 | head -1) | $(ls -la "$MAGISK_DIR/su" 2>&1 | head -1)"
  echo "adb_enabled=$(timeout 10 settings get global adb_enabled </dev/null 2>&1)"
  echo "dev_enabled=$(timeout 10 settings get global development_settings_enabled </dev/null 2>&1)"
  echo "sys.usb.config=$(getprop sys.usb.config) sys.usb.state=$(getprop sys.usb.state)"
  echo "init.svc.adbd=$(getprop init.svc.adbd) verifiedbootstate=$(getprop ro.boot.verifiedbootstate)"
} > "$LOG" 2>&1

chown 1023:1023 "$LOG" 2>/dev/null || true
chmod 0644 "$LOG" 2>/dev/null || true
