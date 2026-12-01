#!/usr/bin/env python3
"""Guarded direct-USB Fastboot flasher for Motorola devices (via pyusb).

Use this when the stock `fastboot` CLI hangs (e.g. at "Fetching super" or
"< waiting for any device >") or when you want strict pre-flash guards
(serial, product, lock state, partition size, and SHA-256 verification)
before any write is attempted.

Safety guarantees:
  - Verifies image size matches `partition-size:<partition>` on the device.
  - Verifies product, lock state, and optional serial/SHA-256 before downloading.
  - Drains stale USB packets on connect to prevent off-by-one protocol replies.
  - Checks every 16 KiB USB write for short writes before issuing `flash:`.
  - Never reboots on failure (only reboots if `--reboot` is passed AND flash returns OKAY).
"""
import argparse
import hashlib
import re
import sys
import time
from pathlib import Path

try:
    import usb.core
    import usb.util
except ImportError as exc:
    raise SystemExit(
        "Error: pyusb is required. Install it with: pip install pyusb"
    ) from exc

MOTOROLA_VID = 0x22B8
GOOGLE_VID = 0x18D1


class FastbootDirect:
    def __init__(self, vid=MOTOROLA_VID):
        devs = list(usb.core.find(find_all=True, idVendor=vid))
        if not devs and vid == MOTOROLA_VID:
            devs = list(usb.core.find(find_all=True, idVendor=GOOGLE_VID))
        if len(devs) != 1:
            raise RuntimeError(
                f"Expected exactly 1 Fastboot USB device, found {len(devs)}. "
                "Confirm the phone is in AP Fastboot Flash Mode and your user has USB access (udev/plugdev)."
            )

        self.dev = devs[0]
        cfg = self.dev.get_active_configuration()

        # Prefer standard Fastboot interface (0xFF/0x42/0x03), fall back to single vendor interface.
        target_itf = None
        vendor_itfs = []
        for itf in cfg:
            if (itf.bInterfaceClass, itf.bInterfaceSubClass, itf.bInterfaceProtocol) == (0xFF, 0x42, 0x03):
                target_itf = itf
                break
            if itf.bInterfaceClass == 0xFF:
                vendor_itfs.append(itf)

        if target_itf is None:
            if len(vendor_itfs) == 1:
                target_itf = vendor_itfs[0]
            else:
                raise RuntimeError(f"Could not locate a unique Fastboot USB interface (found {len(vendor_itfs)} vendor interfaces).")

        self.interface = target_itf.bInterfaceNumber
        usb.util.claim_interface(self.dev, self.interface)

        endpoints = list(target_itf)
        self.ep_in = next(
            e.bEndpointAddress for e in endpoints
            if usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_IN
        )
        self.ep_out = next(
            e.bEndpointAddress for e in endpoints
            if usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_OUT
        )

        # Drain any stale unread packets left in the device TX FIFO from prior interrupted tools.
        for _ in range(20):
            try:
                self.dev.read(self.ep_in, 4096, timeout=200)
            except usb.core.USBTimeoutError:
                break

    def command(self, cmd: str, quiet: bool = False, timeout: int = 20, allow_data: bool = False):
        payload = cmd.encode("ascii")
        if len(payload) > 64:
            raise RuntimeError(f"Fastboot command exceeds 64-byte limit: {cmd}")
        self.dev.write(self.ep_out, payload, timeout=5000)
        return self.read_response(quiet=quiet, timeout=timeout, allow_data=allow_data)

    def read_response(self, quiet: bool = False, timeout: int = 20, allow_data: bool = False):
        deadline = time.monotonic() + timeout
        infos = []
        while time.monotonic() < deadline:
            try:
                packet = bytes(self.dev.read(self.ep_in, 4096, timeout=1000))
            except usb.core.USBTimeoutError:
                continue
            status = packet[:4]
            body = packet[4:].decode("ascii", errors="replace").rstrip("\x00").strip()
            if status in (b"INFO", b"TEXT"):
                infos.append(body)
                if not quiet:
                    print(f"  (bootloader) {body}", flush=True)
            elif status == b"OKAY":
                return body, infos
            elif status == b"DATA" and allow_data:
                if not re.fullmatch(r"[0-9a-fA-F]{8}", body):
                    raise RuntimeError(f"Invalid Fastboot DATA length: {body!r}")
                return int(body, 16), infos
            elif status == b"FAIL":
                info_txt = f" (info: {'; '.join(infos)})" if infos else ""
                raise RuntimeError(f"Fastboot FAIL: {body!r}{info_txt}")
            else:
                raise RuntimeError(f"Unexpected Fastboot response: {status!r} {body!r}")
        raise TimeoutError(f"Timed out after {timeout}s waiting for Fastboot response")

    def getvar(self, name: str, timeout: int = 15) -> str:
        ok, infos = self.command(f"getvar:{name}", quiet=True, timeout=timeout)
        if ok and ok.lower() != "done":
            return ok
        # Some modes return INFO lines like `name: value` or `name[0]: value` followed by OKAY.
        vals = []
        for line in infos:
            if ":" in line:
                vals.append(line.split(":", 1)[1].strip())
            else:
                vals.append(line.strip())
        return "".join(vals)

    def close(self):
        try:
            usb.util.release_interface(self.dev, self.interface)
        finally:
            usb.util.dispose_resources(self.dev)


def main():
    parser = argparse.ArgumentParser(
        description="Guarded direct-USB Fastboot flasher for Motorola devices."
    )
    parser.add_argument("--image", required=True, help="Path to the image file to flash")
    parser.add_argument("--partition", required=True, help="Target partition (e.g. init_boot_a, lk_a)")
    parser.add_argument("--serial", default="", help="Optional expected device serial number")
    parser.add_argument("--product", default="nevada", help="Expected fastboot product (default: nevada; pass '' to skip)")
    parser.add_argument("--expect-sha256", default="", help="Optional expected SHA-256 hex digest of --image")
    parser.add_argument(
        "--allow-locked",
        action="store_true",
        help="Allow flashing when securestate is oem_locked (only for pre-unlock lk flash)",
    )
    parser.add_argument(
        "--reboot",
        action="store_true",
        help="Reboot device ONLY after a confirmed flash OKAY",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Run all image and device guards without downloading or flashing",
    )
    args = parser.parse_args()

    img_path = Path(args.image)
    if not img_path.is_file():
        raise SystemExit(f"Error: image file not found: {img_path}")

    payload = img_path.read_bytes()
    digest = hashlib.sha256(payload).hexdigest()
    print(f"Image:   {img_path} ({len(payload)} bytes)")
    print(f"SHA-256: {digest}")

    if args.expect_sha256 and digest.lower() != args.expect_sha256.lower():
        raise SystemExit(
            f"Error: SHA-256 mismatch! Expected {args.expect_sha256}, got {digest}"
        )

    fb = FastbootDirect()
    try:
        serial = fb.getvar("serialno")
        product = fb.getvar("product")
        securestate = fb.getvar("securestate")
        slot = fb.getvar("current-slot")
        psize_raw = fb.getvar(f"partition-size:{args.partition}")

        print(f"Device:  serial={serial} product={product} slot={slot} securestate={securestate}")
        print(f"Target:  partition={args.partition} partition-size={psize_raw}")

        if args.serial and serial != args.serial:
            raise RuntimeError(f"Serial guard failed: expected {args.serial!r}, got {serial!r}")
        if args.product and product != args.product:
            raise RuntimeError(f"Product guard failed: expected {args.product!r}, got {product!r}")

        if not args.allow_locked and securestate != "flashing_unlocked":
            raise RuntimeError(
                f"Lock-state guard failed: securestate is {securestate!r} (expected 'flashing_unlocked'). "
                "Pass --allow-locked only when intentionally flashing an unlock LK before unlocking."
            )

        if not psize_raw:
            raise RuntimeError(f"Partition {args.partition!r} did not report a partition-size")
        psize = int(psize_raw, 16)
        if len(payload) > psize:
            raise RuntimeError(
                f"Image ({len(payload)} bytes) is larger than partition {args.partition} ({psize} bytes)"
            )
        if args.partition.startswith("init_boot") and len(payload) != psize:
            raise RuntimeError(
                f"init_boot size guard failed: image is {len(payload)} bytes, expected exact {psize} bytes"
            )

        print("Guards:  PASSED")
        if args.dry_run:
            print("Dry run complete; nothing was written.")
            return

        print(f"Downloading {len(payload)} bytes to device RAM...")
        data_len, _ = fb.command(f"download:{len(payload):08x}", allow_data=True, timeout=30)
        if data_len != len(payload):
            raise RuntimeError(f"Download length mismatch: device requested {data_len}, image is {len(payload)}")

        chunk_size = 16384
        for offset in range(0, len(payload), chunk_size):
            chunk = payload[offset:offset + chunk_size]
            written = fb.dev.write(fb.ep_out, chunk, timeout=10000)
            if written != len(chunk):
                raise RuntimeError(f"Short USB write at offset {offset} ({written}/{len(chunk)}); aborting before flash")

        fb.read_response(timeout=60)
        print(f"Download OK. Flashing partition '{args.partition}'...")
        resp, _ = fb.command(f"flash:{args.partition}", quiet=False, timeout=120)
        print(f"FLASH OK: {resp or 'OKAY'}")

        if args.reboot:
            print("Rebooting device...")
            fb.command("reboot", quiet=True, timeout=20)
            print("Reboot command acknowledged.")
    finally:
        fb.close()


if __name__ == "__main__":
    main()
