import AppKit
import QuartzCore

/// Cửa sổ thử nghiệm có nội dung chuyển động liên tục.
/// Dùng Core Animation (chạy theo vsync) thay vì NSTimer, để nguồn tạo khung ổn định.
@MainActor
final class TestWindow {
    private let window: NSWindow

    init(on screen: NSScreen) {
        let rect = NSRect(x: screen.frame.minX + 80, y: screen.frame.minY + 80, width: 640, height: 400)
        window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Virtual display test"

        let content = NSView(frame: NSRect(origin: .zero, size: rect.size))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(red: 0.85, green: 0.35, blue: 0.9, alpha: 1).cgColor
        window.contentView = content

        // Hình vuông xoay liên tục: mỗi vòng 2 giây, mỗi khung là một thay đổi thật.
        let square = CALayer()
        square.frame = CGRect(x: 240, y: 120, width: 160, height: 160)
        square.backgroundColor = NSColor.black.cgColor
        content.layer?.addSublayer(square)

        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * Double.pi
        spin.duration = 2
        spin.repeatCount = .infinity
        square.add(spin, forKey: "spin")

        window.setFrame(rect, display: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window.close()
    }
}
