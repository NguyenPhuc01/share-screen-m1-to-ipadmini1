# IPadMirror iOS 6 + iOS 9 hardware mirror

## Goal
One app binary supporting iOS 6.1+ and iOS 9.x, 1024×768 @ 60 fps, hardware H.264 decode.

## Approach
Single render path for both OS versions:
- Resolve VideoToolbox at runtime via `dlopen`/`dlsym` (private on iOS 6, public on iOS 8+)
- Build `CMVideoFormatDescription` from SPS/PPS `avcC` (no `CreateFromH264ParameterSets` on iOS 6)
- Decode with `VTDecompressionSession` → `CVPixelBuffer`
- Display with OpenGL ES 2 + `CVOpenGLESTextureCache`

Remove `AVSampleBufferDisplayLayer` to avoid dyld missing-class crash on iOS 6.

## Non-goals
- Soft-decode/ffmpeg fallback
- Changing Mac stream protocol

## Build
`-miphoneos-version-min=6.1`, link OpenGLES/CoreMedia/CoreVideo/QuartzCore; do not link VideoToolbox.
