import CryptoKit
import Foundation
import Network

@Observable
final class LANFileClient {
    private(set) var progress: Double = 0
    private(set) var lastError: String?

    var onLog: ((String) -> Void)?
    var onProgress: ((Double) -> Void)?
    var onFinished: ((URL, String) -> Void)?
    var onFailed: ((String) -> Void)?

    /// Wi‑Fi association / DHCP after toggling radios can take a few seconds.
    var connectTimeout: TimeInterval = 6.0

    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "oft.lan.client")
    private var buffer = Data()
    private var expectedSize: UInt64?
    private var fileName: String?
    private var expectedSHA: Data?
    private var headerParsed = false
    private var didTerminal = false
    private var timeoutWork: DispatchWorkItem?

    @MainActor
    func connect(host: String, port: UInt16, sessionCode: String) {
        stop()
        progress = 0
        lastError = nil
        didTerminal = false
        buffer.removeAll(keepingCapacity: true)
        headerParsed = false
        expectedSize = nil
        fileName = nil
        expectedSHA = nil

        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? .any
        )
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection

        let timeout = DispatchWorkItem { [weak self] in
            self?.fail("局域网超时（可能无 Wi‑Fi）")
        }
        timeoutWork = timeout
        queue.asyncAfter(deadline: .now() + connectTimeout, execute: timeout)

        connection.stateUpdateHandler = { [weak self] state in
            guard let self, self.connection === connection else { return }
            switch state {
            case .ready:
                self.timeoutWork?.cancel()
                Task { @MainActor in
                    self.onLog?("已直连 \(host):\(port)，开始拉文件…")
                }
                let hello = Data("OFTC\(sessionCode.uppercased())\n".utf8)
                connection.send(content: hello, completion: .contentProcessed { [weak self] error in
                    guard let self, self.connection === connection else { return }
                    if let error {
                        self.fail(LANFileServer.friendlyError(error))
                        return
                    }
                    self.receiveLoop()
                })
            case .failed(let error):
                self.fail(LANFileServer.friendlyError(error))
            case .waiting(let error):
                // No Wi‑Fi / route down: don't sit in waiting forever.
                if Self.isUnreachable(error) {
                    self.fail(LANFileServer.friendlyError(error))
                } else {
                    Task { @MainActor in
                        self.onLog?("局域网等待中…")
                    }
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    @MainActor
    func stop() {
        timeoutWork?.cancel()
        timeoutWork = nil
        didTerminal = true
        let old = connection
        connection = nil
        old?.cancel()
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                self.fail(LANFileServer.friendlyError(error))
                return
            }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.consumeBuffer()
            }
            if isComplete {
                if !self.headerParsed || (self.expectedSize.map { self.buffer.count < Int($0) } ?? true) {
                    self.fail("连接已关闭，文件未收完")
                }
                return
            }
            self.receiveLoop()
        }
    }

    private func consumeBuffer() {
        if !headerParsed {
            guard buffer.count >= 6 else { return }
            guard buffer.prefix(4).elementsEqual([0x4F, 0x46, 0x54, 0x53]) else {
                fail("协议头无效")
                return
            }
            let nameLen = Int(UInt16(bigEndianBytes: buffer[4..<6]))
            let headerLen = 4 + 2 + nameLen + 8 + 32
            guard buffer.count >= headerLen else { return }
            let nameData = buffer[6..<(6 + nameLen)]
            guard let name = String(data: nameData, encoding: .utf8) else {
                fail("文件名无效")
                return
            }
            let sizeStart = 6 + nameLen
            let size = UInt64(bigEndianBytes: buffer[sizeStart..<(sizeStart + 8)])
            let sha = Data(buffer[(sizeStart + 8)..<(sizeStart + 40)])
            fileName = name
            expectedSize = size
            expectedSHA = sha
            buffer.removeSubrange(0..<headerLen)
            headerParsed = true
            Task { @MainActor in
                self.onLog?("开始接收 \(name)（\(size) 字节）")
            }
        }

        guard let expectedSize, let fileName, let expectedSHA else { return }
        let have = buffer.count
        let fraction = expectedSize == 0 ? 1 : min(1, Double(have) / Double(expectedSize))
        Task { @MainActor in
            self.progress = fraction
            self.onProgress?(fraction)
        }

        guard have >= Int(expectedSize) else { return }
        let payload = Data(buffer.prefix(Int(expectedSize)))
        let digest = Data(SHA256.hash(data: payload))
        guard digest == expectedSHA else {
            fail("SHA256 校验失败")
            return
        }
        do {
            let url = try ReceivedFileStore.save(fileName: fileName, data: payload)
            finish(url: url, name: fileName)
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func finish(url: URL, name: String) {
        guard !didTerminal else { return }
        didTerminal = true
        timeoutWork?.cancel()
        timeoutWork = nil
        Task { @MainActor in
            self.progress = 1
            self.onProgress?(1)
            self.onFinished?(url, name)
            self.onLog?("局域网接收完成并已保存")
        }
        connection?.cancel()
        connection = nil
    }

    private func fail(_ message: String) {
        guard !didTerminal else { return }
        didTerminal = true
        timeoutWork?.cancel()
        timeoutWork = nil
        Task { @MainActor in
            self.lastError = message
            self.onFailed?(message)
        }
        connection?.cancel()
        connection = nil
    }

    private static func isUnreachable(_ error: NWError) -> Bool {
        if case .posix(let code) = error {
            switch code {
            case .ENETDOWN, .ENETUNREACH, .EHOSTUNREACH, .ECONNREFUSED, .EHOSTDOWN, .ENOTCONN:
                return true
            default:
                break
            }
        }
        let text = String(describing: error)
        return text.contains("error 50") || text.contains("Network is down")
    }
}

private extension UInt16 {
    init(bigEndianBytes bytes: Data) {
        self = bytes.withUnsafeBytes { raw in
            raw.loadUnaligned(as: UInt16.self).bigEndian
        }
    }
}

private extension UInt64 {
    init(bigEndianBytes bytes: Data) {
        self = bytes.withUnsafeBytes { raw in
            raw.loadUnaligned(as: UInt64.self).bigEndian
        }
    }
}
