/// Tần số khung hình có thể chọn cho luồng gửi tới iPad.
/// Bitrate đi kèm để chất lượng cân đối với tốc độ khung.
enum FrameRate: Int, CaseIterable {
    case thirty = 30
    case sixty = 60

    /// Bitrate theo đường truyền: Wi‑Fi công ty dễ nghẽn hơn USB usbmux.
    func bitrate(for transport: StreamTransport) -> Int {
        switch (self, transport) {
        case (.thirty, .usb): return 4_000_000
        case (.sixty, .usb): return 5_500_000
        case (.thirty, .wifi): return 1_800_000
        case (.sixty, .wifi): return 2_500_000
        }
    }

    /// Giữ cho chỗ gọi cũ / test — mặc định mức USB.
    var bitrate: Int { bitrate(for: .usb) }

    /// Đọc từ tham số `--fps 30` hoặc `--fps 60`. Mặc định là 60.
    static func fromArguments(_ arguments: [String]) -> FrameRate {
        guard let value = argumentValue("--fps", in: arguments).flatMap({ Int($0) }),
              let rate = FrameRate(rawValue: value)
        else { return .sixty }
        return rate
    }
}

/// Trả về giá trị đi sau một cờ, ví dụ `--host 127.0.0.1`.
func argumentValue(_ flag: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
    return arguments[index + 1]
}
