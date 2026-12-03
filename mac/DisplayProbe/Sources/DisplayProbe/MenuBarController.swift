import AppKit
import CoreGraphics
import ServiceManagement

/// Giao diện menu bar: hiển thị trạng thái, bật tự khởi động khi đăng nhập, và thoát.
/// Không có cửa sổ, app chạy nền với biểu tượng iPad trên thanh menu.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let statusMenuItem = NSMenuItem(title: "Đang khởi động...", action: nil, keyEquivalent: "")
    private let loginMenuItem = NSMenuItem(
        title: "Tự khởi động khi đăng nhập",
        action: #selector(toggleLaunchAtLogin),
        keyEquivalent: ""
    )
    private let server = HostServer()

    func start() {
        if let icon = NSImage(named: "AppIcon") ?? Bundle.main.image(forResource: "AppIcon") {
            icon.isTemplate = false
            icon.size = NSSize(width: 18, height: 18)
            statusItem.button?.image = icon
        } else {
            statusItem.button?.image = NSImage(
                systemSymbolName: "ipad.landscape",
                accessibilityDescription: "IPadMirror"
            )
        }

        let menu = NSMenu()
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        let usbAutoItem = NSMenuItem(
            title: "Ưu tiên USB tự động",
            action: #selector(toggleUSBAuto),
            keyEquivalent: ""
        )
        usbAutoItem.target = self
        usbAutoItem.state = .on
        menu.addItem(usbAutoItem)

        let usbItem = NSMenuItem(
            title: "Nối lại USB ngay",
            action: #selector(connectUSB),
            keyEquivalent: "u"
        )
        usbItem.target = self
        menu.addItem(usbItem)
        menu.addItem(.separator())

        loginMenuItem.target = self
        menu.addItem(loginMenuItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Thoát", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu

        refreshLaunchAtLoginState()

        // Yêu cầu quyền Ghi màn hình ngay khi mở, để lần đầu có hộp thoại của macOS.
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }

        server.onStateChange = { [weak self] text in
            self?.statusMenuItem.title = text
        }
        do {
            try server.start()
        } catch {
            statusMenuItem.title = "Lỗi mở cổng: \(error.localizedDescription)"
        }
    }

    private func refreshLaunchAtLoginState() {
        loginMenuItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            statusMenuItem.title = "Không đổi được tự khởi động: \(error.localizedDescription)"
        }
        refreshLaunchAtLoginState()
    }

    @objc private func toggleUSBAuto(_ sender: NSMenuItem) {
        let enabled = sender.state != .on
        sender.state = enabled ? .on : .off
        server.setUSBAutoEnabled(enabled)
    }

    @objc private func connectUSB() {
        server.connectOverUSB()
    }

    @objc private func quit() {
        USBProxyLauncher.stopIfStarted()
        NSApp.terminate(nil)
    }
}
