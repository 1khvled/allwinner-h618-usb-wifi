#!/system/bin/sh
# Safely switch wlan0 from built-in bcmdhd to Ralink RT5370 (rt2800usb) on H618 TV box.
# Includes automatic fallback to built-in Wi-Fi if internet ping fails.
#
# Place rt2x00lib.ko, rt2x00usb.ko, rt2800lib.ko, rt2800usb.ko, and rt2870.bin in /data/local/tmp/rt2800/
# Place wpa_kick in /data/local/tmp/wpa_kick
# Place your wpa_supplicant config in /data/local/tmp/wpa_usb.conf:
#   ctrl_interface=/data/local/tmp/wpa_ctrl
#   ap_scan=1
#   network={
#       ssid="YOUR_WIFI_SSID"
#       psk="YOUR_WIFI_PASSWORD"
#       key_mgmt=WPA-PSK
#       scan_ssid=1
#   }

STATIC_IP="192.168.1.99/24"
GATEWAY="192.168.1.1"

exec > /data/local/tmp/usb_wifi.log 2>&1
echo 0 > /proc/sys/kernel/panic_on_oops

# 1. Disable built-in Wi-Fi so bcmdhd unloads cleanly (avoids bcmdhd netdev notifier crash)
svc wifi disable
sleep 3
rmmod bcmdhd 2>/dev/null

# 2. Load Ralink RT5370 driver + rt2870.bin firmware
echo -n /data/local/tmp/rt2800 > /sys/module/firmware_class/parameters/path
insmod /data/local/tmp/rt2800/rt2x00lib.ko
insmod /data/local/tmp/rt2800/rt2x00usb.ko
insmod /data/local/tmp/rt2800/rt2800lib.ko
insmod /data/local/tmp/rt2800/rt2800usb.ko nohwcrypt=1
sleep 2

# 3. Bring up wlan0 and connect via wpa_supplicant
ip link set wlan0 up
sleep 1
killall wpa_supplicant 2>/dev/null
rm -rf /data/local/tmp/wpa_ctrl
mkdir -p /data/local/tmp/wpa_ctrl
/vendor/bin/hw/wpa_supplicant -i wlan0 -D nl80211 -c /data/local/tmp/wpa_usb.conf &
WPA_PID=$!
sleep 2

/data/local/tmp/wpa_kick /data/local/tmp/wpa_ctrl/wlan0 "ENABLE_NETWORK 0" "SCAN" "RECONNECT"

for i in 1 2 3 4 5 6 7 8; do
  sleep 3
  ST=$(/data/local/tmp/wpa_kick /data/local/tmp/wpa_ctrl/wlan0 "STATUS")
  if echo "$ST" | grep -q "wpa_state=COMPLETED"; then
    echo "Connected on attempt $i"
    break
  fi
done

/data/local/tmp/wpa_kick /data/local/tmp/wpa_ctrl/wlan0 "SCAN_RESULTS" "STATUS" "SIGNAL_POLL"

# 4. Configure IP, route, and DNS
ip addr flush dev wlan0
ip addr add "$STATIC_IP" dev wlan0
ip route replace default via "$GATEWAY" dev wlan0
ip rule add from all lookup main pref 100 2>/dev/null || true
setprop net.dns1 8.8.8.8
setprop net.dns2 1.1.1.1

ping -c 4 -W 2 8.8.8.8
PING_RC=$?
echo "PING_RC=$PING_RC"

# 5. Fallback to built-in Wi-Fi if connection failed
if [ "$PING_RC" != "0" ]; then
  echo "Falling back to built-in Wi-Fi..."
  kill $WPA_PID 2>/dev/null
  killall wpa_supplicant 2>/dev/null
  ip link set wlan0 down 2>/dev/null
  rmmod rt2800usb 2>/dev/null
  rmmod rt2800lib 2>/dev/null
  rmmod rt2x00usb 2>/dev/null
  rmmod rt2x00lib 2>/dev/null
  svc wifi enable
fi
sync
