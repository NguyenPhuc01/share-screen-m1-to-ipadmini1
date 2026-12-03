import AVFoundation
import AppKit

/// Đọc lại file .mp4 để kiểm chứng: codec, kích thước, thời lượng, và giải mã một khung ra PNG.
func verifyOutput(_ path: String) async throws {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let duration = try await asset.load(.duration)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
        throw ProbeError.writerFailed("file không có track video")
    }
    let size = try await track.load(.naturalSize)
    let formats = try await track.load(.formatDescriptions)
    let codec = formats.first.map { fourCC(CMFormatDescriptionGetMediaSubType($0)) } ?? "?"
    log("verify: \(Int(size.width))x\(Int(size.height)) codec=\(codec) thời lượng=\(String(format: "%.2f", duration.seconds))s")

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    let target = CMTime(seconds: min(2, duration.seconds / 2), preferredTimescale: 600)
    let (image, _) = try await generator.image(at: target)

    let rep = NSBitmapImageRep(cgImage: image)
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: "/tmp/ipad_capture_frame.png"))
        log("verify: khung giải mã -> /tmp/ipad_capture_frame.png")
    }
}

private func fourCC(_ value: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((value >> $0) & 0xFF) }
    return String(bytes: bytes, encoding: .ascii) ?? "\(value)"
}
