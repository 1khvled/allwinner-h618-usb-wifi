# Allwinner H618 Android 12 — USB Wi-Fi Driver Toolkit

![Platform](https://img.shields.io/badge/SoC-Allwinner%20H618-blue)
![Android](https://img.shields.io/badge/Android-12%20(GKI%205.4.125)-green)
![Arch](https://img.shields.io/badge/Arch-ARM64%20(aarch64)-orange)
![License](https://img.shields.io/badge/License-MIT-lightgrey)

Everything you need to reverse-engineer the exact kernel ABI, cross-compile out-of-tree USB Wi-Fi drivers, and load them on rooted **Allwinner H618** Android 12 TV boxes (Vontar H618, Transpeed H618, T95Z Plus, etc.) — **without needing the manufacturer's kernel source tree**.

---

## Why This Exists

Cheap Allwinner H618 TV boxes ship with:
- Zero USB Wi-Fi drivers compiled into the kernel (`CONFIG_RT2X00`, `CONFIG_RTL8XXXU`, `CONFIG_MT7601U` are all disabled).
- Strict `CONFIG_MODVERSIONS=y` with `CONFIG_MODULE_FORCE_LOAD` disabled — any mismatched CRC fails `insmod`.
- **No public kernel source** matching the exact vendor ABI (stock modules use Clang Shadow Call Stack, 64-bit `ksymtab` without PREL32, and custom struct padding).
- A stock Broadcom `bcmdhd.ko` driver that **panics the kernel** if a second `wlan*` interface is registered while it's loaded.

This repo solves all four problems from scratch using only `boot.img`, `/proc/config.gz`, and one stock `.ko` pulled from the TV box.

---

## Tested Hardware

| USB Adapter | Chipset | USB ID | Status |
| :--- | :--- | :--- | :--- |
| Generic 802.11n USB Wi-Fi | **Ralink RT5370** | `148f:5370` | **Working** — loads `rt2870.bin` v0.36, registers `wlan0`, scans & connects via `wpa_supplicant` |
| Wi-Fi 6 USB Dongle (ZeroCD) | **AIC8800DC** | `a69c:5722` → `a69c:88dd` | **Partial (WIP)** — `eject_usb` flips storage mode → Wi-Fi mode cleanly; `aic_load_fw` + `aic8800_fdrv` load without crashing; EHCI `cmd:1037` firmware start timeout WIP |

---

## Reverse-Engineered H618 Kernel ABI (`5.4.125`)

If you're compiling any other `.ko` for an Allwinner H618 Android 12 (`5.4.125`) box, these are the exact binary details verified against stock `/vendor/lib/modules/aic8800_fdrv.ko` and `gspca_main.ko`:

| Component | Stock TV Box Value | Fix Applied |
| :--- | :--- | :--- |
| Base Kernel Tree | Android 12 GKI `5.4.125` | Checkout tag `ASB-2021-07-05_12-5.4` |
| Compiler / SCS | Clang + `CONFIG_SHADOW_CALL_STACK=y` (`str x30, [x18], #8`) | Build with `CC=clang LLVM=1` |
| Symbol Table Format | 24-byte 64-bit `__ksymtab` (no PREL32) | Disable `CONFIG_HAVE_ARCH_PREL32_RELOCATIONS` |
| `sizeof(struct module)` | `832` bytes | Matches `ASB-2021-07-05_12-5.4` natively |
| `sizeof(struct device)` | `936` bytes (`+16B` vs GKI) | Pad `struct device` by `u64[2]` (`usb_device->actconfig` = `+1136`) |
| `wiphy_priv()` offset | `0x580` (`1408` bytes) | Pad `struct wiphy` by `u64[2]` before `priv[]` |
| `sizeof(struct cfg80211_ops)` | `904` bytes (`+32B` vs GKI) | Pad `struct cfg80211_ops` by `u64[4]` |
| `hw->wiphy` / `hw->priv` | `+72` / `+88` | Pad `struct ieee80211_conf` by `u64` |
| `cfg80211.h` freq helpers | Pre-6GHz (`ieee80211_channel_to_frequency`, `ieee80211_get_channel`) | Remove `freq_offset` / `freq1_offset` and `_khz` wrappers |
| Built-in `bcmdhd.ko` | Panics in `wl_cfg80211_netdev_notifier_call` on 2nd `wlan*` | Run `svc wifi disable && rmmod bcmdhd` before `insmod` |

---

## Repository Layout

```text
├── scripts/
│   ├── extract_symvers.py   # Extracts ARM64 Image from boot.img & builds verified Module.symvers
│   ├── build_rt2800usb.sh   # Patches ACK 5.4 ABI & cross-compiles rt2x00/rt2800usb .ko modules
│   └── start_usb_wifi.sh    # Unloads bcmdhd, loads rt2800usb, connects via wpa_supplicant (+ auto-fallback)
└── tools/
    ├── eject_usb.c          # Static ARM64 SCSI/CDROM eject helper to switch AIC8800 out of ZeroCD mode
    └── wpa_kick.c           # Static ARM64 wpa_supplicant control-socket client (ENABLE/SCAN/STATUS/SIGNAL_POLL)
```

---

## Step-by-Step Guide

### Prerequisites
- A **rooted** Allwinner H618 Android 12 TV box with ADB enabled
- Linux or **Windows WSL 2 (Ubuntu)** with build tools:
  ```bash
  sudo apt update
  sudo apt install -y build-essential bc bison flex libssl-dev libelf-dev \
      gcc-aarch64-linux-gnu clang lld llvm python3 git curl kmod
  ```

### 1. Pull Kernel Files from the TV Box
```bash
adb connect <TV_BOX_IP>:5555

# Pull kernel config, active boot partition, and a stock module for CRC verification
adb shell 'su -c "cp /proc/config.gz /data/local/tmp/config.gz && chmod 644 /data/local/tmp/config.gz"'
adb shell 'su -c "dd if=/dev/block/by-name/boot$(getprop ro.boot.slot_suffix) of=/data/local/tmp/boot.img bs=1M && chmod 644 /data/local/tmp/boot.img"'

adb pull /data/local/tmp/config.gz .
adb pull /data/local/tmp/boot.img .
adb pull /vendor/lib/modules/aic8800_fdrv.ko .
```

### 2. Extract Exact `Module.symvers`
```bash
python3 scripts/extract_symvers.py boot.img aic8800_fdrv.ko Module.symvers
# Expected: Extracted 11124 symbols -> Module.symvers (verified: 217 matched, 0 mismatched)
```

### 3. Cross-Compile the Ralink RT5370 (`rt2800usb`) Modules & Helpers
```bash
bash scripts/build_rt2800usb.sh ./build ./config.gz ./Module.symvers

# Download Ralink firmware
curl -sL -o rt2870.bin https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/rt2870.bin

# Build static ARM64 helpers
aarch64-linux-gnu-gcc -static -O2 tools/wpa_kick.c -o wpa_kick
aarch64-linux-gnu-gcc -static -O2 tools/eject_usb.c -o eject_usb   # only needed for AIC8800 ZeroCD dongles
```

### 4. Push & Run on the TV Box
Create `wpa_usb.conf` with your Wi-Fi credentials:
```ini
ctrl_interface=/data/local/tmp/wpa_ctrl
ap_scan=1
network={
    ssid="YOUR_WIFI_SSID"
    psk="YOUR_WIFI_PASSWORD"
    key_mgmt=WPA-PSK
    scan_ssid=1
}
```

Push everything and launch (the script automatically falls back to built-in Wi-Fi if ping fails):
```bash
adb shell "mkdir -p /data/local/tmp/rt2800"
adb push build/ack-5.4/drivers/net/wireless/ralink/rt2x00/*.ko rt2870.bin /data/local/tmp/rt2800/
adb push wpa_kick wpa_usb.conf scripts/start_usb_wifi.sh /data/local/tmp/
adb shell "chmod 755 /data/local/tmp/wpa_kick /data/local/tmp/start_usb_wifi.sh"
adb shell "su -c 'nohup /data/local/tmp/start_usb_wifi.sh </dev/null >/dev/null 2>&1 &'"
```

Check `/data/local/tmp/usb_wifi.log` after ~25 seconds to see scan results, signal strength, and ping status.

---

## Real-World Notes & Safety

- **Non-destructive**: Nothing is flashed to your TV box or your USB adapters. A simple reboot restores stock Wi-Fi completely.
- **Range reality check**: Mini/nano USB Wi-Fi dongles (like tiny RT5370 sticks without an external high-gain antenna) often have *weaker* reception than the box's internal antenna. Only expect a real range boost if your USB adapter has a proper external dipole antenna (and a powered USB hub if needed).

## License

[MIT](LICENSE)
