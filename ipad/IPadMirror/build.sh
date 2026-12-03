#!/bin/bash
# Build IPadMirror.app (armv7) bằng SDK iOS 9.3.
# Xcode mới không còn libarclite, nên link với min 9.0 rồi patch Mach-O xuống 6.1
# để chạy được trên iPad Mini 1 (iOS 6.1.3). VideoToolbox resolve bằng dlopen lúc chạy.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SDK="$ROOT/../../theos/sdks/iPhoneOS9.3.sdk"
OUT="$ROOT/build"
APP="$OUT/IPadMirror.app"
BIN="$APP/IPadMirror"

rm -rf "$OUT"
mkdir -p "$APP"

set +e
xcrun clang \
  -arch armv7 \
  -isysroot "$SDK" \
  -miphoneos-version-min=9.0 \
  -fobjc-runtime=ios-6.1 \
  -fobjc-arc \
  -O2 \
  -Wall \
  -framework UIKit \
  -framework Foundation \
  -framework CoreMedia \
  -framework CoreVideo \
  -framework QuartzCore \
  -framework CFNetwork \
  -framework OpenGLES \
  "$ROOT"/Sources/*.m \
  -o "$BIN" 2> "$OUT/clang.err"
STATUS=$?
set -e

if [ "$STATUS" -ne 0 ]; then
    grep -v "building for iOS, but linking in .tbd file" "$OUT/clang.err" >&2 || true
    exit "$STATUS"
fi
grep -v "building for iOS, but linking in .tbd file" "$OUT/clang.err" >&2 || true

test -x "$BIN"

# Hạ deployment target trong binary xuống 6.1 (Info.plist cũng là 6.1).
vtool -arch armv7 -set-build-version ios 6.1 9.3 -replace -output "$BIN" "$BIN"
# Một số clang còn ghi LC_VERSION_MIN_IPHONEOS — ghi đè nếu còn.
vtool -arch armv7 -set-version-min ios 6.1 9.3 -output "$BIN" "$BIN" 2>/dev/null || true

cp "$ROOT/Info.plist" "$APP/Info.plist"
# Icon SpringBoard (iPhone + iPad) — chỉ copy tên chuẩn, tránh file lỗi.
if [ -d "$ROOT/Resources" ]; then
  for f in Icon.png Icon@2x.png Icon-72.png Icon-72@2x.png \
           Icon-76.png Icon-76@2x.png Icon-Small.png Icon-Small@2x.png \
           Icon-Small-40.png Icon-Small-40@2x.png Icon-Small-50.png Icon-Small-50@2x.png; do
    if [ -f "$ROOT/Resources/$f" ]; then
      cp "$ROOT/Resources/$f" "$APP/$f"
    fi
  done
fi
printf 'APPL????' > "$APP/PkgInfo"

echo "OK: $APP"
file "$BIN"
echo "--- version load commands ---"
otool -l "$BIN" | grep -A5 -E "LC_BUILD_VERSION|LC_VERSION_MIN_IPHONEOS" || true
nm -u "$BIN" | grep -E "UIFontWeight|AVSampleBuffer|VTDecompression" || echo "OK: no hard-linked VT/ASBDL/UIFontWeight symbols"
