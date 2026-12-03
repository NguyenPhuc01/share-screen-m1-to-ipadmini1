import Foundation

private let logQueue = DispatchQueue(label: "log.file")
private let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/IPadMirror.log")
private let logTimeFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withTime, .withColonSeparatorInTime, .withFractionalSeconds]
    formatter.timeZone = .current
    return formatter
}()

/// In ra stdout và ghi thêm vào ~/Library/Logs/IPadMirror.log (app menu bar không có terminal).
func log(_ message: String) {
    print("[probe] \(message)")
    let line = "\(logTimeFormatter.string(from: Date())) \(message)\n"
    logQueue.async {
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}

enum ProbeError: Error, CustomStringConvertible {
    case virtualDisplayFailed
    case applyFailed
    case screenNotFound
    case encoderFailed(OSStatus)
    case writerFailed(String)

    var description: String {
        switch self {
        case .virtualDisplayFailed: return "không tạo được CGVirtualDisplay"
        case .applyFailed: return "apply(settings) trả về false"
        case .screenNotFound: return "ScreenCaptureKit không thấy màn hình ảo"
        case .encoderFailed(let s): return "VTCompressionSession lỗi \(s)"
        case .writerFailed(let m): return "AVAssetWriter lỗi: \(m)"
        }
    }
}
