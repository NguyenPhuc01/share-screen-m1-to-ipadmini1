import AVFoundation
import CoreMedia

/// Ghi các khung H.264 đã mã hóa vào file .mp4 (passthrough, không mã hóa lại).
/// Input được tạo ở khung đầu tiên để lấy `sourceFormatHint` từ format description thật.
final class MP4Writer {
    private let writer: AVAssetWriter
    private var input: AVAssetWriterInput?
    private let queue = DispatchQueue(label: "mp4.writer")
    private var started = false
    private var appended = 0
    private var dropped = 0

    init(path: String) throws {
        try? FileManager.default.removeItem(atPath: path)
        writer = try AVAssetWriter(outputURL: URL(fileURLWithPath: path), fileType: .mp4)
    }

    private func prepare(with sample: CMSampleBuffer) throws {
        guard let format = CMSampleBufferGetFormatDescription(sample) else {
            throw ProbeError.writerFailed("khung đầu tiên không có format description")
        }
        // outputSettings = nil: giữ nguyên dữ liệu H.264 đã mã hóa.
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw ProbeError.writerFailed("không thêm được input") }
        writer.add(input)
        self.input = input
    }

    func append(_ sample: CMSampleBuffer) {
        queue.async { [self] in
            do {
                if !started {
                    try prepare(with: sample)
                    guard writer.startWriting() else {
                        log("writer không bắt đầu được: \(writer.error?.localizedDescription ?? "?")")
                        return
                    }
                    writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sample))
                    started = true
                }
            } catch {
                log("\(error)")
                return
            }
            guard let input else { return }
            if input.isReadyForMoreMediaData {
                input.append(sample)
                appended += 1
            } else {
                dropped += 1
            }
        }
    }

    func finish() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                input?.markAsFinished()
                writer.finishWriting { continuation.resume() }
            }
        }
        let error = writer.error?.localizedDescription ?? "không"
        log("MP4: ghi \(appended) khung, bỏ \(dropped) khung, lỗi: \(error)")
    }
}
