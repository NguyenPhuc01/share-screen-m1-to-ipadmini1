import Foundation
import Network
import CoreMedia

// Giao thức dây giữa Mac (host) và iPad (client).
//
// Mỗi gói: [loại: 1 byte][độ dài payload: 4 byte big-endian][payload]
//
// Hello (client -> host), 6 byte: "IPDM" + version (1 byte) + fps (1 byte)
// config (host -> client): [len SPS: 2 byte][SPS][len PPS: 2 byte][PPS]
// frame  (host -> client): [cờ: 1 byte, bit0 = keyframe][pts micro-giây: 8 byte big-endian][NAL dạng AVCC]
//
// Phía iPad (ObjC) cần đọc đúng định dạng này.

enum StreamProtocol {
    static let port: UInt16 = 7373
    /// Cổng local của iproxy trên Mac → cổng 7373 trên iPad (USB usbmux).
    static let usbProxyPort: UInt16 = 17373
    static let bonjourType = "_ipadmirror._tcp"
    static let magic = Data("IPDM".utf8)
    static let version: UInt8 = 1
    static let helloSize = 6
}

enum PacketType: UInt8 {
    case config = 1
    case frame = 2
}

struct Packet {
    let type: PacketType
    let payload: Data
}

// MARK: - Hello

func makeHello(fps: Int) -> Data {
    StreamProtocol.magic + Data([StreamProtocol.version, UInt8(fps)])
}

/// Trả về fps mà client yêu cầu, hoặc nil nếu gói hello không hợp lệ.
func parseHello(_ data: Data) -> Int? {
    guard data.count == StreamProtocol.helloSize,
          data.prefix(4) == StreamProtocol.magic,
          data[data.startIndex + 4] == StreamProtocol.version
    else { return nil }
    return Int(data[data.startIndex + 5])
}

// MARK: - Đóng gói (host)

func makePacket(_ type: PacketType, _ payload: Data) -> Data {
    var packet = Data([type.rawValue])
    withUnsafeBytes(of: UInt32(payload.count).bigEndian) { packet.append(contentsOf: $0) }
    packet.append(payload)
    return packet
}

/// Lấy SPS và PPS từ format description của H.264.
func configPayload(_ format: CMFormatDescription) -> Data? {
    guard let sps = parameterSet(format, index: 0),
          let pps = parameterSet(format, index: 1)
    else { return nil }
    return uint16Bytes(sps.count) + sps + uint16Bytes(pps.count) + pps
}

private func parameterSet(_ format: CMFormatDescription, index: Int) -> Data? {
    var pointer: UnsafePointer<UInt8>?
    var size = 0
    let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
        format,
        parameterSetIndex: index,
        parameterSetPointerOut: &pointer,
        parameterSetSizeOut: &size,
        parameterSetCountOut: nil,
        nalUnitHeaderLengthOut: nil
    )
    guard status == noErr, let pointer else { return nil }
    return Data(bytes: pointer, count: size)
}

func framePayload(_ sample: CMSampleBuffer, keyframe: Bool) -> Data? {
    guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
    let length = CMBlockBufferGetDataLength(block)
    guard length > 0 else { return nil }

    var nal = Data(count: length)
    let status = nal.withUnsafeMutableBytes {
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
    }
    guard status == kCMBlockBufferNoErr else { return nil }

    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
    let micros = Int64((pts.seconds * 1_000_000).rounded())
    var header = Data([keyframe ? 1 : 0])
    withUnsafeBytes(of: micros.bigEndian) { header.append(contentsOf: $0) }
    return header + nal
}

/// Keyframe là khung không có cờ NotSync.
func isKeyframe(_ sample: CMSampleBuffer) -> Bool {
    guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[CFString: Any]],
          let first = attachments.first
    else { return true }
    return (first[kCMSampleAttachmentKey_NotSync] as? Bool) != true
}

private func uint16Bytes(_ value: Int) -> Data {
    Data([UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
}

// MARK: - Tách gói (client)

/// Ghép byte nhận từ TCP thành từng gói hoàn chỉnh.
struct PacketReader {
    private var buffer = Data()

    mutating func append(_ data: Data) {
        buffer.append(data)
    }

    mutating func next() -> Packet? {
        while buffer.count >= 5 {
            let start = buffer.startIndex
            let rawType = buffer[start]
            var length = 0
            for i in 0..<4 {
                length = (length << 8) | Int(buffer[start + 1 + i])
            }
            guard buffer.count >= 5 + length else { return nil }

            let payload = buffer.subdata(in: (start + 5)..<(start + 5 + length))
            buffer.removeSubrange(start..<(start + 5 + length))

            // Loại gói không biết: bỏ qua và đọc gói kế tiếp.
            if let type = PacketType(rawValue: rawType) {
                return Packet(type: type, payload: payload)
            }
        }
        return nil
    }
}

struct ParameterSets: Equatable {
    let sps: Data
    let pps: Data
}

func parseConfig(_ payload: Data) -> ParameterSets? {
    var offset = payload.startIndex
    func readChunk() -> Data? {
        guard offset + 2 <= payload.endIndex else { return nil }
        let length = Int(payload[offset]) << 8 | Int(payload[offset + 1])
        let start = offset + 2
        guard start + length <= payload.endIndex else { return nil }
        offset = start + length
        return payload.subdata(in: start..<(start + length))
    }
    guard let sps = readChunk(), let pps = readChunk() else { return nil }
    return ParameterSets(sps: sps, pps: pps)
}

struct FrameInfo {
    let keyframe: Bool
    let ptsMicros: Int64
    let nal: Data
}

func parseFrame(_ payload: Data) -> FrameInfo? {
    guard payload.count > 9 else { return nil }
    let start = payload.startIndex
    let keyframe = payload[start] & 1 == 1
    var pts: Int64 = 0
    for i in 0..<8 {
        pts = (pts << 8) | Int64(payload[start + 1 + i])
    }
    return FrameInfo(keyframe: keyframe, ptsMicros: pts, nal: payload.subdata(in: (start + 9)..<payload.endIndex))
}

// MARK: - TCP

/// TCP không trì hoãn gói nhỏ, giảm độ trễ cho luồng hình.
func lowLatencyTCPParameters() -> NWParameters {
    let parameters = NWParameters.tcp
    if let tcp = parameters.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
        tcp.noDelay = true
    }
    return parameters
}
