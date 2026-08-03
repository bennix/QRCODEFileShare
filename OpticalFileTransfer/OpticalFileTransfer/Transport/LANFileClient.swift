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
    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "oft.lan.client")
    private var buffer = Data()
    private var expectedSize: UInt64?
    private var fileName: String?
    private var expectedSHA: Data?
    private var headerParsed = false
    private var didTerminal = false
    private var timeoutWork: DispatchWorkItem?
    private var connectionMode: ConnectionMode = .idle
    private var requestedSessionCode = ""
    private var requestedSSID: String?

    private enum ConnectionMode {
        case idle
        case direct
        case browsing
        case discovered
    }

    @MainActor
    func connect(host: String, port: UInt16, sessionCode: String, localSSID: String? = nil) {
        stop()
        print("[OFT-LAN] connect host=\(host) port=\(port) session=\(sessionCode)")
        progress = 0
        lastError = nil
        didTerminal = false
        buffer.removeAll(keepingCapacity: true)
        headerParsed = false
        expectedSize = nil
        fileName = nil
        expectedSHA = nil

        requestedSessionCode = sessionCode.uppercased()
        requestedSSID = localSSID.flatMap(WiFiNetworkIdentity.normalizedSSID)
        connectionMode = .direct
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? .any
        )
        startConnection(
            to: endpoint,
            sessionCode: requestedSessionCode,
            displayEndpoint: "\(host):\(port)",
            peerToPeer: false
        )
    }

    private func makeParameters(peerToPeer: Bool) -> NWParameters {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = peerToPeer
        return parameters
    }

    private func startConnection(
        to endpoint: NWEndpoint,
        sessionCode: String,
        displayEndpoint: String,
        peerToPeer: Bool
    ) {
        timeoutWork?.cancel()
        timeoutWork = nil
        let connection = NWConnection(to: endpoint, using: makeParameters(peerToPeer: peerToPeer))
        self.connection = connection

        let timeout = DispatchWorkItem { [weak self] in
            self?.connectionAttemptFailed("局域网连接超时")
        }
        timeoutWork = timeout
        queue.asyncAfter(deadline: .now() + connectTimeout, execute: timeout)

        connection.stateUpdateHandler = { [weak self] state in
            guard let self, self.connection === connection else { return }
            print("[OFT-LAN] state=\(String(describing: state))")
            switch state {
            case .ready:
                self.timeoutWork?.cancel()
                Task { @MainActor in
                    let prefix = self.connectionMode == .discovered ? "Wi-Fi 点对点" : "Wi-Fi 直连"
                    self.onLog?("已通过\(prefix)连接 \(displayEndpoint)，开始拉文件…")
                }
                let encodedSSID = self.requestedSSID.map(HandshakePayload.encodeSSID) ?? ""
                let hello = Data("OFTC\(sessionCode)|\(encodedSSID)\n".utf8)
                connection.send(content: hello, completion: .contentProcessed { [weak self] error in
                    guard let self, self.connection === connection else { return }
                    if let error {
                        self.connectionAttemptFailed(LANFileServer.friendlyError(error))
                        return
                    }
                    self.receiveLoop()
                })
            case .failed(let error):
                self.connectionAttemptFailed(LANFileServer.friendlyError(error))
            case .waiting(let error):
                // No Wi‑Fi / route down: don't sit in waiting forever.
                if Self.isUnreachable(error) {
                    self.connectionAttemptFailed(LANFileServer.friendlyError(error))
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

    private func connectionAttemptFailed(_ message: String) {
        guard !didTerminal else { return }
        timeoutWork?.cancel()
        timeoutWork = nil
        connection?.cancel()
        connection = nil

        if connectionMode == .direct {
            startBonjourDiscovery()
        } else {
            fail(message)
        }
    }

    private func startBonjourDiscovery() {
        connectionMode = .browsing
        let expectedName = TransferConstants.lanBonjourName(sessionCode: requestedSessionCode)
        print("[OFT-LAN] direct unavailable; browse bonjour=\(expectedName)")
        Task { @MainActor in
            self.onLog?("IP 直连不可达，继续通过 Wi-Fi 点对点发现发送端…")
        }

        let browser = NWBrowser(
            for: .bonjour(type: TransferConstants.lanBonjourType, domain: nil),
            using: makeParameters(peerToPeer: true)
        )
        self.browser = browser
        browser.stateUpdateHandler = { [weak self] state in
            guard let self, self.browser === browser, !self.didTerminal else { return }
            if case .failed(let error) = state {
                self.fail("Wi-Fi 点对点发现失败：\(LANFileServer.friendlyError(error))")
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.browser === browser, self.connectionMode == .browsing else { return }
            guard let result = results.first(where: { result in
                guard case .service(let name, _, _, _) = result.endpoint else { return false }
                return name.uppercased() == expectedName
            }) else { return }

            print("[OFT-LAN] bonjour matched endpoint=\(result.endpoint)")
            browser.cancel()
            self.browser = nil
            self.connectionMode = .discovered
            self.startConnection(
                to: result.endpoint,
                sessionCode: self.requestedSessionCode,
                displayEndpoint: expectedName,
                peerToPeer: true
            )
        }
        browser.start(queue: queue)

        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.connectionMode == .browsing else { return }
            self.fail("Wi-Fi 直连和点对点发现均超时")
        }
        timeoutWork = timeout
        queue.asyncAfter(deadline: .now() + connectTimeout, execute: timeout)
    }

    @MainActor
    func stop() {
        timeoutWork?.cancel()
        timeoutWork = nil
        didTerminal = true
        connectionMode = .idle
        requestedSessionCode = ""
        requestedSSID = nil
        browser?.cancel()
        browser = nil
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
        connectionMode = .idle
        browser?.cancel()
        browser = nil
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
        print("[OFT-LAN] failed=\(message)")
        didTerminal = true
        timeoutWork?.cancel()
        timeoutWork = nil
        connectionMode = .idle
        browser?.cancel()
        browser = nil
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
