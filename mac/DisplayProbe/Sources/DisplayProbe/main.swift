import AppKit

// Các chế độ:
//   (không tham số) : app menu bar, chạy nền, dùng khi đóng gói thành .app
//   serve           : chạy host trong terminal, để kiểm thử (bước 3)
//   client          : client giả lập iPad để kiểm tra giải mã (bước 3)
//   record          : quay 5 giây ra file .mp4 (bước 2)
//
// Ví dụ:
//   .build/debug/DisplayProbe serve --fps 60
//   .build/debug/DisplayProbe client --host 127.0.0.1 --fps 60

let arguments = CommandLine.arguments
let mode = arguments.count > 1 ? arguments[1] : "menubar"
let frameRate = FrameRate.fromArguments(arguments)

/// Giữ các đối tượng sống suốt chương trình.
@MainActor var serverHolder: HostServer?
@MainActor var menuBarHolder: MenuBarController?

switch mode {
case "client":
    let host = argumentValue("--host", in: arguments) ?? "127.0.0.1"
    runClientTest(host: host, port: StreamProtocol.port, frameRate: frameRate, seconds: 5)
    exit(0)

case "serve":
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        let server = HostServer()
        server.onStateChange = { log("trạng thái: \($0)") }
        do {
            try server.start()
            serverHolder = server
        } catch {
            log("FAIL: \(error)")
            exit(1)
        }
    }
    app.run()

case "menubar":
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        let controller = MenuBarController()
        menuBarHolder = controller
        controller.start()
    }
    app.run()

case "record":
    let config = RecordingConfig(
        width: 1024,
        height: 768,
        frameRate: frameRate,
        seconds: 5,
        outputPath: "/tmp/ipad_capture.mp4"
    )
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        do {
            try await runRecordingTest(config)
            log("xong")
            exit(0)
        } catch {
            log("FAIL: \(error)")
            exit(1)
        }
    }
    app.run()

default:
    log("chế độ không hợp lệ: \(mode)")
    exit(1)
}
