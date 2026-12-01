#!/usr/bin/env bash
# Dump this phone's own stock partitions over ADB with temporary root (DFRoot + KernelSU)
# and verify phone-vs-host SHA-256 checksums for every image.
set -euo pipefail

SERIAL=""
OUT_DIR=""
SU_CMD="su"
PARTITIONS=(lk_a lk_b init_boot_a init_boot_b boot_a boot_b vbmeta_a vbmeta_b)

usage() {
  cat <<'EOF'
Usage: dump-stock-partitions.sh [options]

Dumps stock partitions from the connected phone using temporary root over ADB
and verifies matching SHA-256 hashes between the phone and host copies.

Options:
  --serial <id>       ADB device serial (required if multiple ADB devices are connected)
  --out-dir <dir>     Output directory (default: ./backups/<serial>)
  --su-cmd <cmd>      Root binary on phone (default: su; e.g. /debug_ramdisk/su)
  -h, --help          Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --serial) SERIAL="${2:?missing value for --serial}"; shift 2 ;;
    --out-dir) OUT_DIR="${2:?missing value for --out-dir}"; shift 2 ;;
    --su-cmd) SU_CMD="${2:?missing value for --su-cmd}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

command -v adb >/dev/null 2>&1 || { echo "Error: adb not found in PATH" >&2; exit 1; }
command -v sha256sum >/dev/null 2>&1 || { echo "Error: sha256sum not found in PATH" >&2; exit 1; }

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
OUT_DIR="${OUT_DIR:-./backups/$SERIAL}"
mkdir -p "$OUT_DIR"

echo "[1/4] Checking root access on $SERIAL via '$SU_CMD'..."
ID_OUT="$("${ADB[@]}" shell "$SU_CMD -c id" | tr -d '\r')"
echo "      $ID_OUT"
if [[ "$ID_OUT" != *"uid=0"* ]]; then
  echo "Error: root shell not available (got: $ID_OUT). Run DFRoot and grant Shell in KernelSU first." >&2
  exit 1
fi

echo "[2/4] Recording device identity to $OUT_DIR/device-info.txt..."
{
  echo "serial=$SERIAL"
  for prop in \
    ro.product.model \
    ro.product.device \
    ro.boot.hardware.sku \
    ro.oem.key1 \
    ro.build.display.id \
    ro.build.version.release \
    ro.build.version.security_patch \
    ro.build.fingerprint \
    ro.boot.slot_suffix \
    ro.boot.verifiedbootstate \
    gsm.version.baseband; do
    val="$("${ADB[@]}" shell getprop "$prop" | tr -d '\r')"
    echo "${prop}=${val}"
  done
} > "$OUT_DIR/device-info.txt"
cat "$OUT_DIR/device-info.txt"

REMOTE_TMP="/data/local/tmp/stock-dump-$$"
cleanup() {
  "${ADB[@]}" shell "$SU_CMD -c 'rm -rf $REMOTE_TMP'" >/dev/null 2>&1 || true
}
trap cleanup EXIT

"${ADB[@]}" shell "$SU_CMD -c 'mkdir -p $REMOTE_TMP && chmod 700 $REMOTE_TMP'"

MANIFEST="$OUT_DIR/manifest.sha256"
: > "$MANIFEST"

echo "[3/4] Dumping and verifying partitions..."
for part in "${PARTITIONS[@]}"; do
  blk="/dev/block/by-name/$part"
  if ! "${ADB[@]}" shell "$SU_CMD -c '[ -e $blk ]'" >/dev/null 2>&1; then
    echo "  - Skipping $part (not present on this device)"
    continue
  fi

  echo "  - Dumping $part..."
  "${ADB[@]}" shell "$SU_CMD -c 'dd if=$blk of=$REMOTE_TMP/$part.img bs=4M status=none && chmod 644 $REMOTE_TMP/$part.img'"
  phone_sha="$("${ADB[@]}" shell "$SU_CMD -c 'sha256sum $REMOTE_TMP/$part.img'" | awk '{print $1}' | tr -d '\r')"

  "${ADB[@]}" pull "$REMOTE_TMP/$part.img" "$OUT_DIR/$part.img" >/dev/null
  host_sha="$(sha256sum "$OUT_DIR/$part.img" | awk '{print $1}')"

  if [[ -z "$phone_sha" || "$phone_sha" != "$host_sha" ]]; then
    echo "Error: SHA-256 mismatch for $part (phone=$phone_sha host=$host_sha)" >&2
    exit 1
  fi

  size_bytes="$(stat -c%s "$OUT_DIR/$part.img")"
  echo "    OK: $part.img ($size_bytes bytes, sha256=${host_sha:0:16}...)"
  echo "$host_sha  $part.img" >> "$MANIFEST"

  "${ADB[@]}" shell "$SU_CMD -c 'rm -f $REMOTE_TMP/$part.img'"
done

echo "[4/4] Making backup directory read-only check summary:"
echo "      Saved verified backups to: $OUT_DIR"
echo "      Manifest: $MANIFEST"
echo "      KEEP THESE ORIGINALS SAFE AND IMMUTABLE."
