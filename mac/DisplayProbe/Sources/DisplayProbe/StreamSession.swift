import AppKit
import Network

/// Đường truyền: USB chịu bitrate cao hơn Wi‑Fi LAN/công ty.
enum StreamTransport {
    case usb
    case wifi
}

/// Một phiên gửi: dùng màn hình ảo dùng chung, chụp, mã hóa, và gửi qua kết nối.
@MainActor
final class StreamSession {
    private let width = 1024
    private let height = 768
    private let frameRate: FrameRate
    private let transport: StreamTransport
    private let sink: PacketSink
    private let virtualDisplay: VirtualDisplay
    private var capture: DisplayCapture?
    private var encoder: H264Encoder?
    private var statsTimer: Timer?
    private var placementTimer: Timer?
    private var lastCaptureCount = 0

    init(
        connection: NWConnection,
        frameRate: FrameRate,
        transport: StreamTransport,
        virtualDisplay: VirtualDisplay
    ) {
        self.frameRate = frameRate
        self.transport = transport
        self.sink = PacketSink(connection: connection)
        self.virtualDisplay = virtualDisplay
    }

    func start() async throws {
        // Màn ảo để trống: bạn kéo cửa sổ thật sang đó để iPad hiển thị.
        let fps = frameRate.rawValue
        let bitrate = frameRate.bitrate(for: transport)
        let sink = self.sink
        let encoder = try H264Encoder(
            width: width, height: height, fps: fps, bitrate: bitrate
        ) { sample in
            sink.submit(sample)
        }
        self.encoder = encoder
        sink.onNeedKeyframe = { [weak encoder] in encoder?.requestKeyframe() }
        // Bắt buộc keyframe ngay — nếu không iPad sẽ "chờ key" đến chu kỳ 10s.
        encoder.requestKeyframe()

        let capture = DisplayCapture(width: width, height: height, fps: fps) { pixelBuffer, pts in
            // Luôn encode: nếu bỏ encode khi isDropping thì không bao giờ có key mới → đơ hình.
            // PacketSink vẫn bỏ khung P khi nghẽn; ForceKeyFrame sẽ tới qua encode.
            if sink.isDropping {
                encoder.requestKeyframe()
            }
            encoder.encode(pixelBuffer, pts: pts)
        }
        self.capture = capture
        try await capture.start(displayID: virtualDisplay.displayID)
        let path = transport == .usb ? "USB" : "Wi‑Fi"
        log("phiên bắt đầu: \(width)x\(height)@\(fps)fps, \(path), bitrate \(bitrate / 1_000) kbps")

        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.logStats() }
        }
        // Định kỳ ghi vị trí nếu bạn kéo lại trong System Settings.
        placementTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.virtualDisplay.savePreferredPlacement() }
        }
    }

    private func logStats() {
        let captured = capture?.frameCount ?? 0
        log("stats: chụp \(captured - lastCaptureCount) | \(sink.takeStats())")
        lastCaptureCount = captured
    }

    func stop() async {
        placementTimer?.invalidate()
        placementTimer = nil
        virtualDisplay.savePreferredPlacement()
        statsTimer?.invalidate()
        statsTimer = nil
        try? await capture?.stop()
        encoder?.finish()
        capture = nil
        encoder = nil
        // Không hủy màn ảo — giữ vị trí + cửa sổ đã kéo sang.
        log("phiên kết thúc, khung bị bỏ do nghẽn: \(sink.dropped)")
    }
}
