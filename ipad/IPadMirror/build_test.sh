#!/bin/bash
# Biên dịch harness kiểm chứng logic iPad chạy trên macOS (không dùng được cho app iOS).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build/test"
mkdir -p "$OUT"

xcrun clang \
  -fobjc-arc \
  -O1 \
  -Wall \
  -I "$ROOT/Sources" \
  -framework Foundation \
  -framework AVFoundation \
  -framework CoreMedia \
  -framework CoreVideo \
  -framework QuartzCore \
  -framework CFNetwork \
  "$ROOT/tests/ReceiverTest/main.m" \
  "$ROOT/Sources/StreamReceiver.m" \
  "$ROOT/Sources/H264Renderer.m" \
  -o "$OUT/receiver_test"

echo "OK: $OUT/receiver_test"
