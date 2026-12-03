import VideoToolbox
import CoreMedia
import CoreVideo

/// Giải mã H.264 bằng VideoToolbox. Đây là cùng API có trên iOS 8 trở lên, nên logic có thể chuyển sang iPad.
final class H264Decoder {
    private var session: VTDecompressionSession?
    private let format: CMVideoFormatDescription
    private let fps: Int
    private let onFrame: (CVPixelBuffer) -> Void

    init(parameterSets: ParameterSets, fps: Int, onFrame: @escaping (CVPixelBuffer) -> Void) throws {
        self.fps = fps
        self.onFrame = onFrame
        self.format = try Self.makeFormat(parameterSets)

        let attributes: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA]
        var created: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: nil,
            formatDescription: format,
            decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &created
        )
        guard status == noErr, let created else { throw ProbeError.encoderFailed(status) }
        session = created
    }

    deinit {
        if let session {
            VTDecompressionSessionInvalidate(session)
        }
    }

    func decode(_ frame: FrameInfo) {
        guard let session, let sample = makeSampleBuffer(frame) else { return }
        VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sample,
            flags: [],
            infoFlagsOut: nil
        ) { [onFrame] status, _, imageBuffer, _, _ in
            guard status == noErr, let imageBuffer else { return }
            onFrame(imageBuffer)
        }
    }

    private static func makeFormat(_ sets: ParameterSets) throws -> CMVideoFormatDescription {
        var format: CMVideoFormatDescription?
        let status = sets.sps.withUnsafeBytes { spsBytes -> OSStatus in
            sets.pps.withUnsafeBytes { ppsBytes -> OSStatus in
                let pointers: [UnsafePointer<UInt8>] = [
                    spsBytes.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    ppsBytes.baseAddress!.assumingMemoryBound(to: UInt8.self),
                ]
                let sizes = [sets.sps.count, sets.pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: 2,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &format
                )
            }
        }
        guard status == noErr, let format else { throw ProbeError.encoderFailed(status) }
        return format
    }

    private func makeSampleBuffer(_ frame: FrameInfo) -> CMSampleBuffer? {
        let count = frame.nal.count
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: count,
            blockAllocator: nil,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: count,
            flags: 0,
            blockBufferOut: &block
        ) == kCMBlockBufferNoErr, let block else { return nil }

        let copied = frame.nal.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: count)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(fps)),
            presentationTimeStamp: CMTime(value: CMTimeValue(frame.ptsMicros), timescale: 1_000_000),
            decodeTimeStamp: .invalid
        )
        var size = count
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &size,
            sampleBufferOut: &sample
        )
        return status == noErr ? sample : nil
    }
}
