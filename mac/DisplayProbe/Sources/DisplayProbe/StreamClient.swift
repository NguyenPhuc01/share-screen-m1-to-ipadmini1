import Network
import CoreVideo

/// Client mô phỏng iPad: kết nối, gửi hello, nhận gói, giải mã.
/// Mọi trạng thái được truy cập qua `queue` để tránh race.
final class StreamClient {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "stream.client")
    private let fps: Int
    private var reader = PacketReader()
    private var parameterSets: ParameterSets?
    private var decoder: H264Decoder?
    private var framesReceived = 0
    private var framesDecoded = 0
    private var lastFrame: CVPixelBuffer?

    init(host: String, port: UInt16, fps: Int) {
        self.fps = fps
        self.connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port)!,
            using: lowLatencyTCPParameters()
        )
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                log("client: đã kết nối, gửi hello fps=\(fps)")
                connection.send(content: makeHello(fps: fps), completion: .contentProcessed { _ in })
                receive()
            case .failed(let error):
                log("client: lỗi kết nối \(error)")
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func stop() {
        connection.cancel()
    }

    struct Stats {
        let received: Int
        let decoded: Int
        let lastFrame: CVPixelBuffer?
    }

    func stats() -> Stats {
        queue.sync { Stats(received: framesReceived, decoded: framesDecoded, lastFrame: lastFrame) }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data {
                reader.append(data)
                while let packet = reader.next() {
                    handle(packet)
                }
            }
            if error == nil && !isComplete {
                receive()
            } else {
                log("client: kết nối đóng")
            }
        }
    }

    private func handle(_ packet: Packet) {
        switch packet.type {
        case .config:
            guard let sets = parseConfig(packet.payload) else { return }
            // Chỉ tạo lại decoder khi SPS/PPS thay đổi.
            if sets != parameterSets {
                parameterSets = sets
                decoder = try? H264Decoder(parameterSets: sets, fps: fps) { [weak self] pixelBuffer in
                    self?.framesDecoded += 1
                    self?.lastFrame = pixelBuffer
                }
            }
        case .frame:
            guard let frame = parseFrame(packet.payload) else { return }
            framesReceived += 1
            decoder?.decode(frame)
        }
    }
}
