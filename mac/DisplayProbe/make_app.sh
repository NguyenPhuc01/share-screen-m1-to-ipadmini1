#!/bin/bash
# Đóng gói DisplayProbe thành IPadMirror.app (menu bar app) để bấm đúp chạy, không cần terminal.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

swift build -c release

BIN="$ROOT/.build/release/DisplayProbe"
APP="$ROOT/build/IPadMirror.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/IPadMirror"
cp "$ROOT/App/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/App/AppIcon.icns" ]; then
  cp "$ROOT/App/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ký bằng chứng chỉ tự ký cố định: ký ad hoc đổi chữ ký mỗi lần build
# nên macOS sẽ đòi cấp lại quyền Ghi màn hình sau mỗi lần build.
SIGN_ID="IPadMirror Local Signing"
if ! security find-certificate -c "$SIGN_ID" >/dev/null 2>&1; then
  echo "Tạo chứng chỉ ký '$SIGN_ID' (chỉ một lần)..."
  TMP="$(mktemp -d)"
  cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $SIGN_ID
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null
  openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -out "$TMP/id.p12" -passout pass:ipadmirror 2>/dev/null
  security import "$TMP/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
    -P ipadmirror -T /usr/bin/codesign -A
  rm -rf "$TMP"
fi
codesign --force --sign "$SIGN_ID" "$APP"

# Cài thẳng vào /Applications để bản đang dùng luôn là bản mới nhất.
pkill -x IPadMirror 2>/dev/null || true
sleep 1
rm -rf /Applications/IPadMirror.app
cp -R "$APP" /Applications/
open /Applications/IPadMirror.app

echo "OK: đã cài và mở /Applications/IPadMirror.app"
