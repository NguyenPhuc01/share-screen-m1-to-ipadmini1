import Network
import CoreMedia

/// Đóng gói khung H.264 và gửi qua kết nối.
/// Nếu mạng nghẽn (quá nhiều gói chưa gửi xong) thì bỏ các khung P cho tới keyframe kế tiếp,
/// để độ trễ không tích lũy. Mọi thao tác chạy trên một queue tuần tự.
final class PacketSink {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "packet.sink")
    // USB usbmux đủ nhanh: đệm vừa phải. Tránh tích giây (SSH cũ) nhưng không thrash chờ key.
    private let maxPendingPackets = 8
    private let maxPendingBytes = 320 * 1024
    private var pending = 0
    private var pendingBytes = 0
    private var waitingForKeyframe = false
    private var lastKeyframeRequest = ContinuousClock.now.advanced(by: .seconds(-10))
    private var droppedFrames = 0
    private var stats = Stats()

    /// Gọi khi bắt đầu bỏ khung do nghẽn, để bộ mã hóa tạo keyframe ngay thay vì chờ chu kỳ.
    /// Phải gán trước khi gọi submit lần đầu.
    var onNeedKeyframe: (() -> Void)?

    /// Số liệu trong một khoảng đo, để tìm nguyên nhân giật.
    private struct Stats {
        var frames = 0
        var keyframes = 0
        var bytes = 0
        var maxDeltaFrame = 0
        var maxKeyframe = 0
        var dropped = 0
        var maxPending = 0
        var maxPendingBytes = 0
    }

    init(connection: NWConnection) {
        self.connection = connection
    }

    func submit(_ sample: CMSampleBuffer) {
        queue.async { [self] in
            let key = isKeyframe(sample)

            if waitingForKeyframe && !key {
                droppedFrames += 1
                stats.dropped += 1
                // Tiếp tục ép key — tránh kẹt vĩnh viễn nếu lần request trước bị mất.
                let now = ContinuousClock.now
                if now - lastKeyframeRequest > .milliseconds(500) {
                    lastKeyframeRequest = now
                    onNeedKeyframe?()
                }
                return
            }
            let congested = pending >= maxPendingPackets || pendingBytes >= maxPendingBytes
            if !key && congested {
                waitingForKeyframe = true
                // Debounce: tránh ép key liên tục → key xấu + tunnel tắc vòng.
                let now = ContinuousClock.now
                if now - lastKeyframeRequest > .milliseconds(500) {
                    lastKeyframeRequest = now
                    onNeedKeyframe?()
                }
                droppedFrames += 1
                stats.dropped += 1
                return
            }
            // Keyframe luôn được gửi (kể cả khi nghẽn) để iPad bắt lại; khung P sau đó bị bỏ nếu vẫn đầy.
            waitingForKeyframe = false

            if key, let format = CMSampleBufferGetFormatDescription(sample),
               let config = configPayload(format) {
                send(makePacket(.config, config))
            }
            guard let frame = framePayload(sample, keyframe: key) else { return }
            send(makePacket(.frame, frame))

            stats.frames += 1
            stats.bytes += frame.count
            if key {
                stats.keyframes += 1
                stats.maxKeyframe = max(stats.maxKeyframe, frame.count)
            } else {
                stats.maxDeltaFrame = max(stats.maxDeltaFrame, frame.count)
            }
        }
    }

    private func send(_ packet: Data) {
        let size = packet.count
        pending += 1
        pendingBytes += size
        stats.maxPending = max(stats.maxPending, pending)
        stats.maxPendingBytes = max(stats.maxPendingBytes, pendingBytes)
        connection.send(content: packet, completion: .contentProcessed { [weak self] _ in
            self?.queue.async {
                guard let self else { return }
                self.pending = max(0, self.pending - 1)
                self.pendingBytes = max(0, self.pendingBytes - size)
            }
        })
    }

    var dropped: Int {
        queue.sync { droppedFrames }
    }

    /// Capture/encode có thể bỏ khung khi đang chờ key sau nghẽn — tránh lãng phí CPU/tunnel.
    var isDropping: Bool {
        queue.sync { waitingForKeyframe }
    }

    /// Trả về chuỗi số liệu của khoảng vừa qua và bắt đầu khoảng mới.
    func takeStats() -> String {
        queue.sync {
            let s = stats
            stats = Stats()
            return "gửi \(s.frames) khung (\(s.keyframes) key), \(s.bytes / 1024) KB, "
                + "P lớn nhất \(s.maxDeltaFrame / 1024) KB, key lớn nhất \(s.maxKeyframe / 1024) KB, "
                + "bỏ \(s.dropped), pending max \(s.maxPending)/\(s.maxPendingBytes / 1024)KB"
        }
    }
}
