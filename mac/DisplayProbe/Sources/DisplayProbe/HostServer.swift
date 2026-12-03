import Network

/// Lắng nghe kết nối từ iPad (Wi‑Fi), hoặc chủ động nối USB qua iproxy.
@MainActor
final class HostServer {
    /// Thông báo trạng thái để hiển thị (menu bar hoặc log).
    var onStateChange: ((String) -> Void)?

    private var listener: NWListener?
    private var session: StreamSession?
    private var sessionConnection: NWConnection?
    private var usbRetryTask: Task<Void, Never>?
    /// Giữ màn ảo xuyên suốt các lần kết nối để nhớ vị trí / cửa sổ đã kéo.
    private var mirrorDisplay: VirtualDisplay?
    /// Ưu tiên USB: tự iproxy + dial khi chưa có phiên (không cần bấm menu).
    private(set) var usbAutoEnabled = true

    func start() throws {
        let listener = try NWListener(
            using: lowLatencyTCPParameters(),
            on: NWEndpoint.Port(rawValue: StreamProtocol.port)!
        )
        listener.service = NWListener.Service(type: StreamProtocol.bonjourType)
        listener.stateUpdateHandler = { state in
            log("listener: \(state)")
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        listener.start(queue: .main)
        self.listener = listener
        log("đang chờ kết nối trên cổng \(StreamProtocol.port)")
        onStateChange?("USB tự động + Wi‑Fi cổng \(StreamProtocol.port)")
        startUSBAutoLoop()
    }

    func setUSBAutoEnabled(_ enabled: Bool) {
        usbAutoEnabled = enabled
        if enabled {
            startUSBAutoLoop()
            onStateChange?("USB tự động: đang bật")
        } else {
            usbRetryTask?.cancel()
            usbRetryTask = nil
            onStateChange?("USB tự động: tắt — chờ Wi‑Fi cổng \(StreamProtocol.port)")
        }
    }

    /// Vòng USB nền: có cáp + iPad listen là tự nối, khỏi thao tác Mac.
    private func startUSBAutoLoop() {
        usbRetryTask?.cancel()
        guard usbAutoEnabled else { return }

        usbRetryTask = Task { @MainActor in
            log("USB auto: bắt đầu vòng tự nối")
            while !Task.isCancelled {
                if !self.usbAutoEnabled { break }
                USBProxyLauncher.ensureRunning()

                if self.session == nil {
                    self.onStateChange?("USB tự động: chờ iPad (cắm cáp + mở app)…")
                    if USBProxyLauncher.ensureRunning() {
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                    let connection = NWConnection(
                        host: NWEndpoint.Host("127.0.0.1"),
                        port: NWEndpoint.Port(rawValue: StreamProtocol.usbProxyPort)!,
                        using: lowLatencyTCPParameters()
                    )
                    let ok = await self.dialAndStart(connection)
                    if !ok {
                        try? await Task.sleep(for: .milliseconds(800))
                    }
                } else {
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    /// Ép nối lại USB ngay (dọn phiên cũ).
    func connectOverUSB() {
        usbAutoEnabled = true
        usbRetryTask?.cancel()
        onStateChange?("USB: đang nối lại…")
        log("USB: dial thủ công 127.0.0.1:\(StreamProtocol.usbProxyPort)")

        usbRetryTask = Task { @MainActor in
            await self.endSession()
            try? await Task.sleep(for: .milliseconds(600))
            self.startUSBAutoLoop()
        }
    }

    private func dialAndStart(_ connection: NWConnection) async -> Bool {
        if session != nil {
            connection.cancel()
            return true
        }

        enum DialResult { case ready, failed }
        let ready = await withCheckedContinuation { (cont: CheckedContinuation<DialResult, Never>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.stateUpdateHandler = nil
                    cont.resume(returning: .ready)
                case .failed, .cancelled:
                    connection.stateUpdateHandler = nil
                    cont.resume(returning: .failed)
                default:
                    break
                }
            }
            connection.start(queue: .main)
        }
        guard ready == .ready else {
            connection.cancel()
            return false
        }

        // Gắn vào luồng phiên giống accept() (đọc hello → StreamSession).
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            self.sessionConnection = connection
            connection.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    guard self.sessionConnection === connection else { return }
                    switch state {
                    case .failed(let error):
                        log("USB kết nối lỗi: \(error)")
                        await self.endSession()
                    case .cancelled:
                        log("USB kết nối bị hủy")
                        await self.endSession()
                    default:
                        break
                    }
                }
            }

            connection.receive(
                minimumIncompleteLength: StreamProtocol.helloSize,
                maximumLength: StreamProtocol.helloSize
            ) { [weak self] data, _, isComplete, error in
                Task { @MainActor in
                    defer { cont.resume() }
                    guard let self else { return }
                    guard self.sessionConnection === connection else { return }
                    if let error {
                        log("USB không đọc hello: \(error)")
                        connection.cancel()
                        return
                    }
                    guard let data, let fps = parseHello(data) else {
                        let hex = data?.map { String(format: "%02x", $0) }.joined() ?? "nil"
                        log("USB hello không hợp lệ (complete=\(isComplete), bytes=\(hex))")
                        connection.cancel()
                        return
                    }
                    let frameRate = FrameRate(rawValue: fps) ?? .thirty
                    log("USB hello ok, fps=\(frameRate.rawValue)")
                    await self.startSession(connection, frameRate: frameRate, transport: .usb)
                }
            }
        }
        return session != nil
    }

    private func accept(_ connection: NWConnection) {
        // Phiên cũ còn giữ chỗ nhưng socket đã chết → giải phóng để nhận kết nối mới.
        if session != nil, let existing = sessionConnection {
            switch existing.state {
            case .failed, .cancelled:
                log("phiên cũ đã chết, dọn rồi nhận kết nối mới")
                Task { @MainActor in
                    await self.endSession()
                    self.accept(connection)
                }
                return
            default:
                break
            }
        }

        if session != nil {
            log("đã có phiên đang chạy, từ chối kết nối mới")
            // Không gắn state handler — tránh cancel nhầm làm endSession() phiên đang chạy.
            connection.cancel()
            return
        }

        sessionConnection = connection
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                // Chỉ phản ứng khi đúng connection của phiên hiện tại.
                guard self.sessionConnection === connection else { return }
                switch state {
                case .failed(let error):
                    log("kết nối lỗi: \(error)")
                    await self.endSession()
                case .cancelled:
                    log("kết nối bị hủy")
                    await self.endSession()
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)

        connection.receive(
            minimumIncompleteLength: StreamProtocol.helloSize,
            maximumLength: StreamProtocol.helloSize
        ) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                guard self.sessionConnection === connection else { return }
                if let error {
                    log("không đọc được hello: \(error)")
                    connection.cancel()
                    return
                }
                guard let data, let fps = parseHello(data) else {
                    log("hello không hợp lệ (\(data?.count ?? -1) byte, complete=\(isComplete)), ngắt kết nối")
                    connection.cancel()
                    return
                }
                let frameRate = FrameRate(rawValue: fps) ?? .sixty
                log("hello ok, fps=\(frameRate.rawValue)")
                await self.startSession(connection, frameRate: frameRate, transport: .wifi)
            }
        }
    }

    private func startSession(
        _ connection: NWConnection,
        frameRate: FrameRate,
        transport: StreamTransport
    ) async {
        do {
            let display = try await ensureMirrorDisplay()
            let newSession = StreamSession(
                connection: connection,
                frameRate: frameRate,
                transport: transport,
                virtualDisplay: display
            )
            session = newSession
            let path = transport == .usb ? "USB" : "Wi‑Fi"
            onStateChange?("Đang phát \(frameRate.rawValue) fps (\(path)) tới iPad")
            try await newSession.start()
        } catch {
            log("không bắt đầu được phiên: \(error)")
            onStateChange?("Lỗi: \(error)")
            await endSession()
            connection.cancel()
        }
    }

    /// Tạo màn ảo một lần; lần sau chỉ tái sử dụng + khôi phục vị trí đã lưu.
    private func ensureMirrorDisplay() async throws -> VirtualDisplay {
        if let existing = mirrorDisplay {
            existing.restorePreferredPlacement()
            return existing
        }
        let display = try VirtualDisplay(width: 1024, height: 768, name: "iPad Mini Display")
        // Đợi macOS nhận màn hình rồi đặt vị trí.
        try await Task.sleep(for: .seconds(2))
        display.restorePreferredPlacement()
        try await Task.sleep(for: .seconds(1))
        mirrorDisplay = display
        return display
    }

    private func endSession() async {
        let current = session
        let conn = sessionConnection
        session = nil
        sessionConnection = nil
        conn?.cancel()
        if let current {
            await current.stop()
        }
        if usbAutoEnabled {
            onStateChange?("USB tự động: chờ iPad (cắm cáp + mở app)…")
        } else {
            onStateChange?("Đang chờ iPad (cổng \(StreamProtocol.port))")
        }
    }
}
