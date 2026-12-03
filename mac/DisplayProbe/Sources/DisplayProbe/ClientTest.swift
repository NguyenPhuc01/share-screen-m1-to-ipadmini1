import AppKit
import CoreVideo
import Foundation
import VideoToolbox

/// Chạy client giả lập iPad: chờ khung đầu tiên, đo fps nhận và giải mã trong `seconds` giây,
/// rồi lưu khung cuối ra PNG để kiểm chứng.
func runClientTest(host: String, port: UInt16, frameRate: FrameRate, seconds: Double) {
    let client = StreamClient(host: host, port: port, fps: frameRate.rawValue)
    client.start()

    // Đợi khung đầu tiên (phiên phía host cần vài giây để khởi động).
    let waitDeadline = Date().addingTimeInterval(20)
    while client.stats().decoded == 0 {
        if Date() > waitDeadline {
            log("client: hết thời gian chờ khung đầu tiên")
            client.stop()
            exit(1)
        }
        Thread.sleep(forTimeInterval: 0.1)
    }

    let startDecoded = client.stats().decoded
    let startTime = Date()
    Thread.sleep(forTimeInterval: seconds)
    let end = client.stats()
    let elapsed = Date().timeIntervalSince(startTime)
    let decodedInWindow = end.decoded - startDecoded

    log(String(format: "client: trong %.1fs nhận tổng %d khung, giải mã %d khung -> %.1f fps (mục tiêu %d)",
               elapsed, end.received, end.decoded, Double(decodedInWindow) / elapsed, frameRate.rawValue))

    if let pixelBuffer = end.lastFrame {
        var cgImage: CGImage?
        if VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &cgImage) == noErr,
           let cgImage,
           let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: "/tmp/client_last_frame.png"))
            log("client: khung giải mã cuối -> /tmp/client_last_frame.png")
        }
    }

    client.stop()
}
