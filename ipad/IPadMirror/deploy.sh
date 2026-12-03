#!/bin/bash
# Build rồi đẩy IPadMirror.app thẳng lên iPad qua SSH, không cần cài lại bằng 3uTools.
# Yêu cầu: iPad đã cài OpenSSH và cùng mạng Wi‑Fi với Mac.
#
# Dùng: ./deploy.sh 192.168.1.23
set -euo pipefail

IPAD_IP="${1:-${IPAD_IP:-}}"
if [ -z "$IPAD_IP" ]; then
    echo "Dùng: ./deploy.sh <IP của iPad>"
    exit 1
fi

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/IPadMirror.app"
TARGET="root@$IPAD_IP"
# OpenSSH trên iPad cũ chỉ dùng ssh-rsa và thuật toán trao đổi khóa cũ,
# macOS mới đã tắt mặc định, nên phải bật lại để kết nối được.
SSH_OPTS=(
    -o StrictHostKeyChecking=accept-new
    -o ConnectTimeout=5
    -o HostKeyAlgorithms=+ssh-rsa
    -o PubkeyAcceptedAlgorithms=+ssh-rsa
    -o KexAlgorithms=+diffie-hellman-group1-sha1
    -o Ciphers=+aes128-cbc,3des-cbc
    -i "$HOME/.ssh/ipad_rsa"
)

echo "1/3 build..."
"$ROOT/build.sh" > /dev/null

echo "2/3 đẩy app lên iPad..."
ssh "${SSH_OPTS[@]}" "$TARGET" "killall IPadMirror >/dev/null 2>&1 || true; rm -rf /Applications/IPadMirror.app"
# Dùng tar qua SSH thay vì scp để tránh lỗi giao thức scp mới trên iPad cũ.
# COPYFILE_DISABLE tránh file ._AppleDouble làm rối iOS 6.
COPYFILE_DISABLE=1 tar -C "$ROOT/build" -cf - IPadMirror.app | ssh "${SSH_OPTS[@]}" "$TARGET" "tar -xf - -C /Applications"

echo "3/3 làm mới icon..."
ssh "${SSH_OPTS[@]}" "$TARGET" "chmod 755 /Applications/IPadMirror.app/IPadMirror; \
    if command -v ldid >/dev/null 2>&1; then ldid -S /Applications/IPadMirror.app/IPadMirror >/dev/null 2>&1 || true; fi; \
    if [ -x /usr/bin/uicache ]; then su mobile -c /usr/bin/uicache >/dev/null 2>&1 || /usr/bin/uicache >/dev/null 2>&1 || true; fi"

echo "OK: đã cập nhật IPadMirror trên $IPAD_IP"
