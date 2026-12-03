#!/bin/bash
# USB thật qua usbmux (không Wi‑Fi, không SSH — hết lag hotspot ~400ms + mã hóa AES).
#
# Cách dùng:
#   1) Cắm cáp USB, mở IPadMirror trên Mac
#   2) Chạy script này (giữ cửa sổ mở):  ./usb_tunnel.sh
#   3) iPad: "Kết nối USB (dây)" → app listen cổng 7373
#   4) Mac menu bar → "Kết nối USB (cáp / iproxy)"
set -euo pipefail

IPROXY="$(command -v iproxy || true)"
if [ -z "$IPROXY" ]; then
    if [ -x /opt/homebrew/bin/iproxy ]; then
        IPROXY=/opt/homebrew/bin/iproxy
    else
        echo "Thiếu iproxy. Cài: brew install libusbmuxd"
        exit 1
    fi
fi

# Local 17373 → device 7373 (tránh đụng listener Wi‑Fi 7373 trên Mac).
LOCAL_PORT=17373
DEVICE_PORT=7373

pkill -f "iproxy.*${LOCAL_PORT}:${DEVICE_PORT}" 2>/dev/null || true
pkill -f "ssh .*7373" 2>/dev/null || true

echo "USB usbmux: 127.0.0.1:${LOCAL_PORT} → iPad:${DEVICE_PORT}"
echo "Giữ cửa sổ này mở. Trên Mac menu: Kết nối USB (cáp / iproxy)."
exec "$IPROXY" "${LOCAL_PORT}:${DEVICE_PORT}"
