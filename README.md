# Allwinner H618 Android 12 USB Wi-Fi Toolkit (Kernel 5.4.125)

Tools, ABI patches, and build scripts to compile and load out-of-tree USB Wi-Fi drivers (such as **Ralink RT5370 `rt2800usb`** and **AIC8800DC**) on rooted **Allwinner H618 / Vontar H618** Android 12 TV boxes running `5.4.125` — without needing the vendor's full kernel source tree.

## Key Kernel ABI Findings (`5.4.125` Allwinner H618 Android 12)

Compiling loadable `.ko` modules for these TV boxes fails or panics unless you match these exact binary quirks:

1. **Exact `Module.symvers` (`CONFIG_MODVERSIONS=y`, no `FORCE_LOAD`)**: `scripts/extract_symvers.py` extracts all 11,000+ exported symbol CRCs directly from the uncompressed ARM64 kernel `Image` inside `boot.img`.
2. **Shadow Call Stack (`CONFIG_SHADOW_CALL_STACK=y`)**: Must compile with `CC=clang LLVM=1` so function prologues emit `str x30, [x18], #8`.
3. **64-bit `ksymtab` (no PREL32)**: The stock kernel uses 24-byte 64-bit `struct kernel_symbol` entries rather than 12-byte PREL32 offsets; `CONFIG_HAVE_ARCH_PREL32_RELOCATIONS` must be disabled.
4. **Android GKI 5.4 Struct Offsets** (base tag `ASB-2021-07-05_12-5.4`):
   - `sizeof(struct module)` = `832` bytes
   - `struct device`: `+16` bytes padding at end (`sizeof(struct device)` = `936`, placing `usb_device->descriptor` at `+1096` and `actconfig` at `+1136`)
   - `struct wiphy`: `wiphy_priv()` offset = `0x580` (`1408` bytes)
   - `struct cfg80211_ops`: `904` bytes (`+32` bytes KABI padding)
   - `struct ieee80211_conf`: `+8` bytes padding (`hw->priv` at `+88`, `hw->wiphy` at `+72`)
   - `cfg80211.h`: uses `ieee80211_channel_to_frequency`, `ieee80211_frequency_to_channel`, and `ieee80211_get_channel` directly (without the 6 GHz `_khz` / `freq_offset` backport).
5. **Stock `bcmdhd.ko` Notifier Crash**: The built-in Broadcom `bcmdhd` driver's `wl_cfg80211_netdev_notifier_call` panics if a second `wlan*` netdev registers while `bcmdhd` is loaded. You must disable built-in Wi-Fi (`svc wifi disable` / `rmmod bcmdhd`) **before** `insmod rt2800usb.ko`.

## Repository Contents

- `scripts/extract_symvers.py` — Extracts `Image` and generates exact `Module.symvers` from `boot.img`
- `scripts/build_rt2800usb.sh` — Clones `ASB-2021-07-05_12-5.4`, applies the exact ABI patches, and cross-compiles `rt2x00lib.ko`, `rt2x00usb.ko`, `rt2800lib.ko`, and `rt2800usb.ko`
- `scripts/start_usb_wifi.sh` — Safely swaps `wlan0` on the TV box from `bcmdhd` to `rt2800usb` with `wpa_supplicant` and automatic fallback to built-in Wi-Fi
- `tools/eject_usb.c` — Static ARM64 helper to flip AIC8800 (`a69c:5722`) out of ZeroCD virtual storage mode into Wi-Fi mode (`a69c:88dd`)
- `tools/wpa_kick.c` — Static ARM64 helper to send `ENABLE_NETWORK` / `SCAN` / `RECONNECT` / `SIGNAL_POLL` to Android's `wpa_supplicant` control socket

## Quick Start (WSL / Ubuntu Linux)

1. Pull `/proc/config.gz`, `boot.img`, and one stock `.ko` (e.g., `/vendor/lib/modules/aic8800_fdrv.ko`) from your rooted TV box via ADB.
2. Run `python3 scripts/extract_symvers.py boot.img aic8800_fdrv.ko Module.symvers`.
3. Run `bash scripts/build_rt2800usb.sh` to build the 4 `rt2800usb` modules.
4. Push the `.ko` files, `rt2870.bin` firmware, `wpa_kick`, and `start_usb_wifi.sh` to `/data/local/tmp/` on the TV box, set your SSID/password in `wpa_usb.conf`, and run `start_usb_wifi.sh` as root.

## Status

- **Ralink RT5370 (`148f:5370`)**: Loads cleanly, initializes `rt2870.bin` firmware `v0.36`, registers `wlan0`, scans networks, and authenticates via `wpa_supplicant`.
- **AIC8800DC (`a69c:5722` -> `a69c:88dd`)**: Mode-switches cleanly with `eject_usb`, loads `aic_load_fw.ko` + `aic8800_fdrv.ko` without crashing, and talks to the chip over USB (WIP on EHCI `cmd:1037` firmware stack-start timeout).

## License

MIT
