import AppKit

struct RecordingConfig {
    let width: Int
    let height: Int
    let frameRate: FrameRate
    let seconds: Double
    let outputPath: String
}

/// Luồng đầy đủ: màn hình ảo -> ScreenCaptureKit -> H.264 -> file .mp4 -> kiểm chứng.
@MainActor
func runRecordingTest(_ config: RecordingConfig) async throws {
    let virtualDisplay = try VirtualDisplay(width: config.width, height: config.height, name: "iPad Mini Display")
    log("màn hình ảo displayID = \(virtualDisplay.displayID)")

    // Đợi macOS cập nhật danh sách màn hình rồi đặt vị trí.
    try await Task.sleep(for: .seconds(2))
    virtualDisplay.placeRightOfAllDisplays()
    try await Task.sleep(for: .seconds(1))

    if let mode = CGDisplayCopyDisplayMode(virtualDisplay.displayID) {
        log("chế độ hiện tại: \(mode.width)x\(mode.height) @\(mode.refreshRate)Hz")
    }
    guard let screen = virtualDisplay.nsScreen() else { throw ProbeError.screenNotFound }
    let testWindow = TestWindow(on: screen)
    try await Task.sleep(for: .seconds(1))

    let fps = config.frameRate.rawValue
    let writer = try MP4Writer(path: config.outputPath)
    let encoder = try H264Encoder(
        width: config.width, height: config.height, fps: fps, bitrate: config.frameRate.bitrate
    ) { sample in
        writer.append(sample)
    }
    let capture = DisplayCapture(width: config.width, height: config.height, fps: fps) { pixelBuffer, pts in
        encoder.encode(pixelBuffer, pts: pts)
    }

    try await capture.start(displayID: virtualDisplay.displayID)
    log("đang ghi \(config.seconds)s ở \(config.width)x\(config.height)@\(fps)fps, bitrate \(config.frameRate.bitrate / 1_000_000) Mbps...")
    try await Task.sleep(for: .seconds(config.seconds))

    try await capture.stop()
    encoder.finish()
    await writer.finish()
    log("khung chụp: \(capture.frameCount), khung đã mã hóa: \(encoder.encodedCount)")

    testWindow.close()
    try await verifyOutput(config.outputPath)
    _ = virtualDisplay // giữ màn hình ảo sống tới cuối
}
