#!/usr/bin/env bash
# Cross-compile Ralink RT5370 (rt2800usb) modules for Allwinner H618 Android 12 (5.4.125)
# Prerequisites: clang lld llvm gcc-aarch64-linux-gnu bc bison flex libssl-dev libelf-dev git python3
set -euo pipefail

WORKDIR="${1:-$PWD/build}"
CONFIG_GZ="${2:-$PWD/config.gz}"
SYMVERS="${3:-$PWD/Module.symvers}"

mkdir -p "$WORKDIR"
cd "$WORKDIR"

if [ ! -d ack-5.4 ]; then
    git clone --depth=1 --branch ASB-2021-07-05_12-5.4 https://android.googlesource.com/kernel/common ack-5.4
fi

cd ack-5.4
sed -i '/select HAVE_ARCH_PREL32_RELOCATIONS/d' arch/arm64/Kconfig
touch .scmversion

# Apply Allwinner H618 Android 12 5.4.125 ABI fixes
python3 - << 'PY'
import re

# 1. include/linux/device.h: +16B at end of struct device (920 -> 936)
p = "include/linux/device.h"
s = open(p).read()
i = s.index("struct device {")
e = s.index("\n};", i)
if "_h618_dev_pad" not in s[i:e]:
    s = s[:e] + "\n\tu64 _h618_dev_pad[2];" + s[e:]
    open(p, "w").write(s)

# 2. include/net/cfg80211.h: restore 5.4.125 channel helpers + match wiphy (0x580) & cfg80211_ops (904)
p = "include/net/cfg80211.h"
s = open(p).read()
s = s.replace("\tu16 freq_offset;\n", "", 1)
s = s.replace("\tu16 freq1_offset;\n", "", 1)
s = s.replace("a->freq_offset == b->freq_offset", "true")
s = s.replace("+ chan->freq_offset", "")
s = s.replace("chandef1->freq1_offset == chandef2->freq1_offset", "true")
s = re.sub(r"static inline int\s+ieee80211_channel_to_frequency\([^)]*\)\s*\{[^}]*\}",
           "int ieee80211_channel_to_frequency(int chan, enum nl80211_band band);", s, count=1, flags=re.S)
s = re.sub(r"static inline int\s+ieee80211_frequency_to_channel\([^)]*\)\s*\{[^}]*\}",
           "int ieee80211_frequency_to_channel(int freq);", s, count=1, flags=re.S)
s = re.sub(r"static inline struct ieee80211_channel \*\s+ieee80211_get_channel\([^)]*\)\s*\{[^}]*\}",
           "struct ieee80211_channel *ieee80211_get_channel(struct wiphy *wiphy, int freq);", s, count=1, flags=re.S)

i1 = s.index("struct cfg80211_ops {")
e1 = s.index("\n};", i1)
if "_h618_cfgops_pad" not in s[i1:e1]:
    s = s[:e1] + "\n\tu64 _h618_cfgops_pad[4];" + s[e1:]

i2 = s.index("struct wiphy {")
e2 = s.index("char priv[", i2)
if "_h618_wiphy_pad" not in s[i2:e2]:
    s = s[:e2] + "u64 _h618_wiphy_pad[2];\n\t" + s[e2:]
open(p, "w").write(s)

# 3. include/net/mac80211.h: +8B in struct ieee80211_conf so hw->wiphy=+72 and hw->priv=+88
p = "include/net/mac80211.h"
s = open(p).read()
if "_h618_conf_pad" not in s:
    s = s.replace("\tenum ieee80211_smps_mode smps_mode;\n};",
                  "\tenum ieee80211_smps_mode smps_mode;\n\tu64 _h618_conf_pad;\n};", 1)
    open(p, "w").write(s)

# 4. drivers/net/wireless/ralink/rt2x00/rt2x00usb.c: skip usb_reset_device in probe on Allwinner EHCI
p = "drivers/net/wireless/ralink/rt2x00/rt2x00usb.c"
s = open(p).read()
s = s.replace("usb_reset_device(usb_dev);", "/* skipped on sunxi-ehci */", 1)
open(p, "w").write(s)
PY

zcat "$CONFIG_GZ" > .config
scripts/config --module CONFIG_RT2X00
scripts/config --module CONFIG_RT2800USB
scripts/config --enable CONFIG_RT2800USB_RT33XX
scripts/config --enable CONFIG_RT2800USB_RT35XX
scripts/config --enable CONFIG_RT2800USB_RT3573
scripts/config --enable CONFIG_RT2800USB_RT53XX
scripts/config --enable CONFIG_RT2800USB_RT55XX
scripts/config --enable CONFIG_RT2800USB_UNKNOWN
scripts/config --enable CONFIG_RT2X00_LIB_FIRMWARE
scripts/config --enable CONFIG_RT2X00_LIB_CRYPTO
scripts/config --disable CONFIG_LTO_CLANG
scripts/config --disable CONFIG_LTO
scripts/config --disable CONFIG_HAVE_ARCH_PREL32_RELOCATIONS

make ARCH=arm64 CC=clang LLVM=1 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION="" olddefconfig >/dev/null
cp "$SYMVERS" ./Module.symvers
make -j"$(nproc)" ARCH=arm64 CC=clang LLVM=1 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION="" modules_prepare
make -j"$(nproc)" ARCH=arm64 CC=clang LLVM=1 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION="" M=drivers/net/wireless/ralink/rt2x00 modules

ls -lh drivers/net/wireless/ralink/rt2x00/*.ko
