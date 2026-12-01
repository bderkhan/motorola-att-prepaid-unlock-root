#!/usr/bin/env bash
# Host-side Magisk patcher for Motorola GKI init_boot images (e.g. XT2615-3 / nevada).
#
# What this script does:
#   1. Extracts magiskboot (host arch), magisk/magiskinit/init-ld (arm64-v8a), and
#      boot_patch.sh directly from your Magisk APK.
#   2. Patches your phone's own stock init_boot.img using Magisk's boot_patch.sh
#      (KEEPVERITY=true, KEEPFORCEENCRYPT=true, PREINITDEVICE=sdc18 by default).
#   3. In --mode bootstrap (default), injects overlay.d/init.bootstrap.rc,
#      overlay.d/sbin/bootstrap_adb.sh, and your host ~/.android/adbkey.pub so
#      first boot automatically enables USB/TCP ADB and pre-seeds root for shell.
#   4. Adds an incompressible random ramdisk pad (overlay.d/.pad) so the repacked
#      AVB footer's original_image_size >= the stock AVB hash descriptor image_size
#      (required by Motorola MediaTek LK's mot_sec preflash validation).
#   5. Verifies exact image size, AVB footer/descriptor bounds, and extracts
#      every injected overlay.d entry back out of the final image to confirm.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

STOCK_IMG=""
MAGISK_APK=""
OUTPUT_IMG=""
ADB_PUBKEY="$HOME/.android/adbkey.pub"
INCLUDE_ADB_KEY=1
MODE="bootstrap"
PREINIT_DEVICE="sdc18"
PAD_KB="768"

usage() {
  cat <<'EOF'
Usage: build-patched-init-boot.sh --stock-init-boot <img> --magisk-apk <apk> --output <img_out> [options]

Required:
  --stock-init-boot <path>   Path to THIS phone's own stock init_boot_a.img dump
  --magisk-apk <path>        Path to Magisk APK (e.g. Magisk-v31.1.apk)
  --output <path>            Destination path for the patched, padded init_boot image

Options:
  --mode <bootstrap|clean>   bootstrap (default): inject ADB/root first-boot overlay.d hook
                             clean: stock-clean Magisk image (still padded for fastboot flashing)
  --adb-pubkey <path>        Host ADB public key to pre-authorize (default: ~/.android/adbkey.pub)
  --no-adb-key               Skip embedding adbkey.pub (bootstrap mode only)
  --preinit-device <name>    Magisk PREINITDEVICE partition name (default: sdc18 for nevada/MT6835)
  --pad-kb <int>             Random incompressible ramdisk pad in KiB (default: 768; 0 disables)
  -h, --help                 Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stock-init-boot) STOCK_IMG="${2:?missing value}"; shift 2 ;;
    --magisk-apk) MAGISK_APK="${2:?missing value}"; shift 2 ;;
    --output) OUTPUT_IMG="${2:?missing value}"; shift 2 ;;
    --mode) MODE="${2:?missing value}"; shift 2 ;;
    --adb-pubkey) ADB_PUBKEY="${2:?missing value}"; INCLUDE_ADB_KEY=1; shift 2 ;;
    --no-adb-key) INCLUDE_ADB_KEY=0; shift ;;
    --preinit-device) PREINIT_DEVICE="${2:?missing value}"; shift 2 ;;
    --pad-kb) PAD_KB="${2:?missing value}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$STOCK_IMG" || -z "$MAGISK_APK" || -z "$OUTPUT_IMG" ]]; then
  echo "Error: --stock-init-boot, --magisk-apk, and --output are required." >&2
  usage >&2
  exit 2
fi

if [[ "$MODE" != "bootstrap" && "$MODE" != "clean" ]]; then
  echo "Error: --mode must be 'bootstrap' or 'clean'." >&2
  exit 2
fi

[[ -f "$STOCK_IMG" ]] || { echo "Error: stock image not found: $STOCK_IMG" >&2; exit 1; }
[[ -f "$MAGISK_APK" ]] || { echo "Error: Magisk APK not found: $MAGISK_APK" >&2; exit 1; }

STOCK_IMG="$(realpath "$STOCK_IMG")"
MAGISK_APK="$(realpath "$MAGISK_APK")"
mkdir -p "$(dirname "$OUTPUT_IMG")"
OUTPUT_IMG="$(realpath -m "$OUTPUT_IMG")"

for cmd in unzip python3 sha256sum dd stat; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Error: required command not found: $cmd" >&2; exit 1; }
done

HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  x86_64) HOST_LIB_ABI="x86_64" ;;
  aarch64|arm64) HOST_LIB_ABI="arm64-v8a" ;;
  *) echo "Error: unsupported host architecture: $HOST_ARCH (need x86_64 or aarch64)" >&2; exit 1 ;;
esac

if [[ "$MODE" == "bootstrap" ]]; then
  RC_SRC="$REPO_ROOT/templates/overlay.d/init.bootstrap.rc"
  SH_SRC="$REPO_ROOT/templates/overlay.d/sbin/bootstrap_adb.sh"
  [[ -f "$RC_SRC" ]] || { echo "Error: missing template: $RC_SRC" >&2; exit 1; }
  [[ -f "$SH_SRC" ]] || { echo "Error: missing template: $SH_SRC" >&2; exit 1; }
  if [[ "$INCLUDE_ADB_KEY" -eq 1 ]]; then
    if [[ ! -f "$ADB_PUBKEY" ]]; then
      echo "Error: ADB public key not found at $ADB_PUBKEY" >&2
      echo "       Run 'adb start-server' once to generate it, pass --adb-pubkey <path>, or pass --no-adb-key." >&2
      exit 1
    fi
    ADB_PUBKEY="$(realpath "$ADB_PUBKEY")"
  fi
fi

# Create a working directory resilient to restricted /tmp setups
TMP_BASE="${TMPDIR:-/tmp}"
if ! WORKDIR="$(mktemp -d -p "$TMP_BASE" magisk-initboot.XXXXXX 2>/dev/null)"; then
  WORKDIR="$(mktemp -d -p /var/tmp magisk-initboot.XXXXXX)"
fi
cleanup() { rm -rf "$WORKDIR"; }
trap cleanup EXIT

PATCHDIR="$WORKDIR/patch"
VERIFYDIR="$WORKDIR/verify"
mkdir -p "$PATCHDIR" "$VERIFYDIR"

STOCK_SIZE="$(stat -c%s "$STOCK_IMG")"
echo "[1/5] Extracting Magisk tooling from $(basename "$MAGISK_APK") (host ABI: $HOST_LIB_ABI)..."
unzip -o -q "$MAGISK_APK" \
  "assets/boot_patch.sh" \
  "assets/util_functions.sh" \
  "lib/$HOST_LIB_ABI/libmagiskboot.so" \
  "lib/arm64-v8a/libmagisk.so" \
  "lib/arm64-v8a/libmagiskinit.so" \
  "lib/arm64-v8a/libinit-ld.so" \
  -d "$WORKDIR/apk"

cp "$WORKDIR/apk/assets/boot_patch.sh" "$PATCHDIR/boot_patch.sh"
cp "$WORKDIR/apk/assets/util_functions.sh" "$PATCHDIR/util_functions.sh"
cp "$WORKDIR/apk/lib/$HOST_LIB_ABI/libmagiskboot.so" "$PATCHDIR/magiskboot"
cp "$WORKDIR/apk/lib/arm64-v8a/libmagisk.so" "$PATCHDIR/magisk"
cp "$WORKDIR/apk/lib/arm64-v8a/libmagiskinit.so" "$PATCHDIR/magiskinit"
cp "$WORKDIR/apk/lib/arm64-v8a/libinit-ld.so" "$PATCHDIR/init-ld"
chmod +x "$PATCHDIR/boot_patch.sh" "$PATCHDIR/magiskboot" "$PATCHDIR/magisk" "$PATCHDIR/magiskinit" "$PATCHDIR/init-ld"

echo "[2/5] Running Magisk boot_patch.sh (KEEPVERITY=true, KEEPFORCEENCRYPT=true, PREINITDEVICE=$PREINIT_DEVICE)..."
(
  cd "$PATCHDIR"
  BOOTMODE=true \
  KEEPVERITY=true \
  KEEPFORCEENCRYPT=true \
  PATCHVBMETAFLAG=false \
  RECOVERYMODE=false \
  LEGACYSAR=false \
  PREINITDEVICE="$PREINIT_DEVICE" \
  bash ./boot_patch.sh "$STOCK_IMG"
)

[[ -f "$PATCHDIR/new-boot.img" ]] || { echo "Error: boot_patch.sh did not produce new-boot.img" >&2; exit 1; }

echo "[3/5] Injecting overlay.d entries (mode=$MODE, random pad=${PAD_KB} KiB)..."
(
  cd "$PATCHDIR"
  cp new-boot.img stage-base.img
  ./magiskboot unpack stage-base.img

  if [[ "$MODE" == "bootstrap" ]]; then
    ./magiskboot cpio ramdisk.cpio "add 0644 overlay.d/init.bootstrap.rc $RC_SRC"
    ./magiskboot cpio ramdisk.cpio "add 0755 overlay.d/sbin/bootstrap_adb.sh $SH_SRC"
    if [[ "$INCLUDE_ADB_KEY" -eq 1 ]]; then
      ./magiskboot cpio ramdisk.cpio "add 0644 overlay.d/sbin/adbkey.pub $ADB_PUBKEY"
    fi
  fi

  if [[ "$PAD_KB" -gt 0 ]]; then
    dd if=/dev/urandom of=pad.bin bs=1024 count="$PAD_KB" status=none
    ./magiskboot cpio ramdisk.cpio "add 0644 overlay.d/.pad pad.bin"
  fi

  ./magiskboot repack stage-base.img "$OUTPUT_IMG"
)

echo "[4/5] Verifying output size and Motorola LK mot_sec AVB footer bounds..."
OUT_SIZE="$(stat -c%s "$OUTPUT_IMG")"
if [[ "$OUT_SIZE" -ne "$STOCK_SIZE" ]]; then
  echo "Error: output size ($OUT_SIZE) does not match stock image size ($STOCK_SIZE)" >&2
  exit 1
fi

python3 - "$OUTPUT_IMG" "$STOCK_IMG" <<'PYEOF'
import struct, sys

def parse_avb(path):
    data = open(path, "rb").read()
    if data[-64:-60] != b"AVBf":
        raise SystemExit(f"Error: AVBf footer magic missing in {path}")
    _, _, orig_size, vbmeta_off, vbmeta_sz = struct.unpack(">IIQQQ", data[-60:-28])
    v = vbmeta_off
    if data[v:v+4] != b"AVB0":
        raise SystemExit(f"Error: AVB0 header missing at offset {v} in {path}")
    auth_sz, _ = struct.unpack(">QQ", data[v+12:v+28])
    desc_off, desc_sz = struct.unpack(">QQ", data[v+96:v+112])
    aux = v + 256 + auth_sz
    p = aux + desc_off
    desc_image_size = None
    while p < aux + desc_off + desc_sz:
        tag, nb = struct.unpack(">QQ", data[p:p+16])
        if tag == 2:
            desc_image_size = struct.unpack(">Q", data[p+16:p+24])[0]
            break
        p += 16 + nb
    if desc_image_size is None:
        raise SystemExit(f"Error: AVB hash descriptor not found in {path}")
    return orig_size, vbmeta_off, desc_image_size

out_orig, out_voff, out_desc = parse_avb(sys.argv[1])
stk_orig, _, stk_desc = parse_avb(sys.argv[2])
print(f"      Stock AVB:  original_image_size={stk_orig}, hash_desc.image_size={stk_desc}")
print(f"      Output AVB: original_image_size={out_orig}, hash_desc.image_size={out_desc}")
if out_orig < out_desc:
    raise SystemExit(
        f"ERROR: Output footer original_image_size ({out_orig}) < hash descriptor image_size ({out_desc}).\n"
        f"       Motorola LK mot_sec will reject this flash! Re-run with a larger --pad-kb (e.g. 900)."
    )
print("      AVB mot_sec check: PASS (footer original_image_size >= hash descriptor image_size)")
PYEOF

echo "[5/5] Unpacking output image to verify every embedded ramdisk file..."
(
  cd "$VERIFYDIR"
  cp "$PATCHDIR/magiskboot" ./magiskboot
  ./magiskboot unpack "$OUTPUT_IMG" >/dev/null 2>&1

  if [[ "$MODE" == "bootstrap" ]]; then
    ./magiskboot cpio ramdisk.cpio "extract overlay.d/init.bootstrap.rc check.rc" >/dev/null 2>&1
    ./magiskboot cpio ramdisk.cpio "extract overlay.d/sbin/bootstrap_adb.sh check.sh" >/dev/null 2>&1
    cmp -s "$RC_SRC" check.rc || { echo "Error: overlay.d/init.bootstrap.rc verification mismatch" >&2; exit 1; }
    cmp -s "$SH_SRC" check.sh || { echo "Error: overlay.d/sbin/bootstrap_adb.sh verification mismatch" >&2; exit 1; }
    if [[ "$INCLUDE_ADB_KEY" -eq 1 ]]; then
      ./magiskboot cpio ramdisk.cpio "extract overlay.d/sbin/adbkey.pub check.pub" >/dev/null 2>&1
      cmp -s "$ADB_PUBKEY" check.pub || { echo "Error: overlay.d/sbin/adbkey.pub verification mismatch" >&2; exit 1; }
    fi
  fi
  if [[ "$PAD_KB" -gt 0 ]]; then
    ./magiskboot cpio ramdisk.cpio "extract overlay.d/.pad check.pad" >/dev/null 2>&1
    pad_actual="$(stat -c%s check.pad)"
    [[ "$pad_actual" -eq $((PAD_KB * 1024)) ]] || { echo "Error: pad size mismatch ($pad_actual)" >&2; exit 1; }
  fi
)

OUT_SHA="$(sha256sum "$OUTPUT_IMG" | awk '{print $1}')"
echo ""
echo "BUILD & VERIFICATION COMPLETE"
echo "  Output:  $OUTPUT_IMG"
echo "  Size:    $OUT_SIZE bytes"
echo "  SHA-256: $OUT_SHA"
echo "  Mode:    $MODE"
