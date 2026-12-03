import ScreenCaptureKit
import CoreMedia
import CoreVideo
import CoreGraphics

/// Chụp khung hình của một màn hình bằng ScreenCaptureKit.
/// Chỉ chuyển tiếp các khung có trạng thái `.complete`.
final class DisplayCapture: NSObject, SCStreamOutput {
    typealias FrameHandler = (CVPixelBuffer, CMTime) -> Void

    private let width: Int
    private let height: Int
    private let fps: Int
    private let onFrame: FrameHandler
    private let queue = DispatchQueue(label: "display.capture")
    private var stream: SCStream?
    private(set) var frameCount = 0

    init(width: Int, height: Int, fps: Int, onFrame: @escaping FrameHandler) {
        self.width = width
        self.height = height
        self.fps = fps
        self.onFrame = onFrame
    }

    func start(displayID: CGDirectDisplayID) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ProbeError.screenNotFound
        }

        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        // Gửi kèm con trỏ để iPad thấy chuột khi di sang màn ảo.
        configuration.showsCursor = true
        // Hàng đợi ngắn: ưu tiên khung mới, tránh tích latency khi encode/tunnel chậm.
        configuration.queueDepth = 2

        let stream = SCStream(
            filter: SCContentFilter(display: display, excludingWindows: []),
            configuration: configuration,
            delegate: nil
        )
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async throws {
        try await stream?.stopCapture()
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              rawStatus == SCFrameStatus.complete.rawValue,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }

        frameCount += 1
        onFrame(pixelBuffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }
}
