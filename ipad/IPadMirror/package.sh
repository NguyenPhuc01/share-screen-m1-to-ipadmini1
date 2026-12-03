#!/bin/bash
# Đóng gói IPadMirror.app thành .deb để cài trên iPad đã jailbreak (AppSync).
# Chạy sau ./build.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/IPadMirror.app"
STAGE="$BUILD/deb"
VERSION="1.0-1"
DEB="$BUILD/com.nguyenphuc.ipadmirror_${VERSION}_iphoneos-arm.deb"

test -x "$APP/IPadMirror" || { echo "Chưa có app, chạy ./build.sh trước"; exit 1; }

rm -rf "$STAGE"
mkdir -p "$STAGE/data/Applications" "$STAGE/control"
cp -R "$APP" "$STAGE/data/Applications/"

cat > "$STAGE/control/control" <<EOF
Package: com.nguyenphuc.ipadmirror
Name: IPadMirror
Version: $VERSION
Architecture: iphoneos-arm
Description: Dùng iPad làm màn hình phụ cho Mac qua Wi-Fi
Maintainer: nguyenphuc
Section: Utilities
EOF

# postinst: ký giả nếu có ldid, và làm mới icon nếu có uicache.
cat > "$STAGE/control/postinst" <<'EOF'
#!/bin/sh
APP=/Applications/IPadMirror.app
if command -v ldid >/dev/null 2>&1; then
    ldid -S "$APP/IPadMirror" >/dev/null 2>&1 || true
fi
if [ -x /usr/bin/uicache ]; then
    /usr/bin/uicache >/dev/null 2>&1 || true
fi
exit 0
EOF
chmod 755 "$STAGE/control/postinst"

# Đóng gói tar: owner root, không có file ._ của macOS.
export COPYFILE_DISABLE=1
(cd "$STAGE/control" && tar --uid 0 --gid 0 -czf "$STAGE/control.tar.gz" .)
(cd "$STAGE/data" && tar --uid 0 --gid 0 -czf "$STAGE/data.tar.gz" .)
printf '2.0\n' > "$STAGE/debian-binary"

# Ghi archive ar theo định dạng GNU (dpkg yêu cầu thứ tự: debian-binary, control, data).
python3 - "$STAGE" "$DEB" <<'PY'
import os, sys, time

stage, out = sys.argv[1], sys.argv[2]
members = ["debian-binary", "control.tar.gz", "data.tar.gz"]

def header(name, size):
    mtime = str(int(time.time()))
    fields = [name.ljust(16), mtime.ljust(12), "0".ljust(6), "0".ljust(6),
              "100644".ljust(8), str(size).ljust(10), "`\n"]
    return "".join(fields).encode("ascii")

with open(out, "wb") as deb:
    deb.write(b"!<arch>\n")
    for name in members:
        path = os.path.join(stage, name)
        size = os.path.getsize(path)
        deb.write(header(name + "/", size))
        with open(path, "rb") as f:
            deb.write(f.read())
        if size % 2:
            deb.write(b"\n")
print(out)
PY

echo "OK: $DEB"
ls -la "$DEB"
