import Foundation
import VideoToolbox
import CoreMedia
import CoreVideo

/// Mã hóa H.264 cấu hình cho luồng tới iPad: baseline, không B-frame, độ trễ thấp.
final class H264Encoder {
    private var session: VTCompressionSession?
    private let fps: Int
    private let onEncoded: (CMSampleBuffer) -> Void
    private(set) var encodedCount = 0
    private let keyframeLock = NSLock()
    private var keyframeRequested = false

    // 2s: ít key lớn hơn; khi nghẽn PacketSink vẫn ép key (có debounce).
    static let keyframeIntervalSeconds = 2

    init(width: Int, height: Int, fps: Int, bitrate: Int, onEncoded: @escaping (CMSampleBuffer) -> Void) throws {
        self.fps = fps
        self.onEncoded = onEncoded

        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(width),
            height: Int32(height),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &created
        )
        guard status == noErr, let session = created else { throw ProbeError.encoderFailed(status) }
        self.session = session

        setProperty(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        setProperty(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Baseline_AutoLevel)
        setProperty(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        setProperty(kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: fps * Self.keyframeIntervalSeconds))
        setProperty(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, NSNumber(value: Self.keyframeIntervalSeconds))
        setProperty(kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: fps))
        setProperty(kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: bitrate))
        // Burst đủ lớn để keyframe không bị “bóp” thành hình vỡ/nhòe.
        let window = 0.5
        let bytesPerWindow = Double(bitrate) / 8 * window * 2.5
        setProperty(kVTCompressionPropertyKey_DataRateLimits, [NSNumber(value: bytesPerWindow), NSNumber(value: window)] as CFArray)
        setProperty(kVTCompressionPropertyKey_MoreFramesBeforeStart, kCFBooleanFalse)
        setProperty(kVTCompressionPropertyKey_MoreFramesAfterEnd, kCFBooleanFalse)
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    private func setProperty(_ key: CFString, _ value: CFTypeRef) {
        guard let session else { return }
        let status = VTSessionSetProperty(session, key: key, value: value)
        if status != noErr { log("cảnh báo: không đặt được \(key) (\(status))") }
    }

    /// Khung kế tiếp sẽ là keyframe. Gọi được từ bất kỳ thread nào.
    func requestKeyframe() {
        keyframeLock.lock()
        keyframeRequested = true
        keyframeLock.unlock()
    }

    private func takeKeyframeRequest() -> Bool {
        keyframeLock.lock()
        defer { keyframeLock.unlock() }
        let requested = keyframeRequested
        keyframeRequested = false
        return requested
    }

    func encode(_ pixelBuffer: CVPixelBuffer, pts: CMTime) {
        guard let session else { return }
        let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
        let frameProperties: CFDictionary? = takeKeyframeRequest()
            ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary
            : nil
        VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: duration,
            frameProperties: frameProperties,
            infoFlagsOut: nil
        ) { [weak self] status, _, sample in
            guard status == noErr, let sample, let self else { return }
            self.encodedCount += 1
            self.onEncoded(sample)
        }
    }

    /// Xả hết khung đang chờ rồi hủy session.
    func finish() {
        guard let session else { return }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
        self.session = nil
    }
}
