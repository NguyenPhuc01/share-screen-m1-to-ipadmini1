import AppKit
import CoreGraphics
import CGVirtualDisplayPrivate

/// Bọc màn hình ảo. Giữ tham chiếu `handle` để màn hình không bị hủy.
final class VirtualDisplay {
    private static let originXKey = "virtualDisplayOriginX"
    private static let originYKey = "virtualDisplayOriginY"

    private let handle: CGVirtualDisplay
    let displayID: CGDirectDisplayID

    init(width: Int, height: Int, name: String) throws {
        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.queue = DispatchQueue.main
        descriptor.name = name
        descriptor.maxPixelsWide = UInt32(width)
        descriptor.maxPixelsHigh = UInt32(height)
        descriptor.sizeInMillimeters = CGSize(width: 197, height: 147)
        descriptor.productID = 0x1234
        descriptor.vendorID = 0x3456
        descriptor.serialNum = 0x0001

        guard let display = CGVirtualDisplay(descriptor: descriptor) else {
            throw ProbeError.virtualDisplayFailed
        }

        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = 0
        settings.modes = [CGVirtualDisplayMode(width: UInt(width), height: UInt(height), refreshRate: 60)]
        guard display.apply(settings) else { throw ProbeError.applyFailed }

        handle = display
        displayID = display.displayID
    }

    /// Khôi phục vị trí đã lưu; lần đầu thì đặt bên phải tất cả màn hình.
    func restorePreferredPlacement() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.originXKey) != nil {
            let x = defaults.integer(forKey: Self.originXKey)
            let y = defaults.integer(forKey: Self.originYKey)
            setOrigin(x: Int32(x), y: Int32(y))
            log("khôi phục vị trí màn ảo tại x=\(x) y=\(y)")
            return
        }
        placeRightOfAllDisplays()
    }

    /// Ghi lại vị trí hiện tại (kéo trong System Settings).
    func savePreferredPlacement() {
        let bounds = CGDisplayBounds(displayID)
        let x = Int(bounds.origin.x.rounded())
        let y = Int(bounds.origin.y.rounded())
        let defaults = UserDefaults.standard
        defaults.set(x, forKey: Self.originXKey)
        defaults.set(y, forKey: Self.originYKey)
        log("đã lưu vị trí màn ảo x=\(x) y=\(y)")
    }

    /// Đặt màn hình ảo nằm bên phải tất cả màn hình đang có.
    func placeRightOfAllDisplays() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)

        var maxX: CGFloat = 0
        for id in ids.prefix(Int(count)) where id != displayID {
            maxX = max(maxX, CGDisplayBounds(id).maxX)
        }

        setOrigin(x: Int32(maxX), y: 0)
        savePreferredPlacement()
        log("đặt màn hình ảo tại x=\(Int(maxX))")
    }

    private func setOrigin(x: Int32, y: Int32) {
        var config: CGDisplayConfigRef?
        CGBeginDisplayConfiguration(&config)
        CGConfigureDisplayOrigin(config, displayID, x, y)
        CGCompleteDisplayConfiguration(config, .forSession)
    }

    func nsScreen() -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }
}
