import Foundation
import Darwin

/// Giữ `iproxy 17373:7373` chạy để Mac dial USB usbmux tới iPad:7373.
enum USBProxyLauncher {
    private static var process: Process?
    private static let queue = DispatchQueue(label: "usb.proxy.launcher")

    /// Đảm bảo iproxy listen. Trả về true nếu vừa spawn process mới.
    @discardableResult
    static func ensureRunning() -> Bool {
        queue.sync {
            if isListening(port: StreamProtocol.usbProxyPort) { return false }
            if let process, process.isRunning { return false }

            guard let path = iproxyPath() else {
                log("USB: không tìm thấy iproxy (brew install libusbmuxd)")
                return false
            }

            let kill = Process()
            kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            kill.arguments = ["-f", "iproxy.*\(StreamProtocol.usbProxyPort):\(StreamProtocol.port)"]
            try? kill.run()
            kill.waitUntilExit()

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.arguments = ["\(StreamProtocol.usbProxyPort):\(StreamProtocol.port)"]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                process = proc
                log("USB: đã chạy iproxy \(StreamProtocol.usbProxyPort)→\(StreamProtocol.port)")
                return true
            } catch {
                log("USB: không chạy được iproxy: \(error)")
                return false
            }
        }
    }

    static func stopIfStarted() {
        queue.sync {
            process?.terminate()
            process = nil
        }
    }

    private static func iproxyPath() -> String? {
        let candidates = [
            "/opt/homebrew/bin/iproxy",
            "/usr/local/bin/iproxy",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func isListening(port: UInt16) -> Bool {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }
        defer { close(sock) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port.bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }
}
