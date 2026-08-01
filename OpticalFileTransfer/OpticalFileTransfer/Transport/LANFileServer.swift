import CryptoKit
import Foundation
import Network

/// TCP file server started by the sender. Receiver connects using IP/port from QR.
@Observable
final class LANFileServer {
    private(set) var port: UInt16 = 0
    private(set) var isRunning = false
    private(set) var progress: Double = 0
    private(set) var lastError: String?

    var onLog: ((String) -> Void)?
    var onProgress: ((Double) -> Void)?
    var onFinished: (() -> Void)?
    var onFailed: ((String) -> Void)?

    private var listener: NWListener?
    private var connection: NWConnection?
    private var fileURL: URL?
    private var sessionCode: String = ""
    private let queue = DispatchQueue(label: "oft.lan.server")

    @MainActor
    func start(sessionCode: String, fileURL: URL) throws {
        stop()
        self.sessionCode = sessionCode.uppercased()
        self.fileURL = fileURL
        progress = 0
        lastError = nil
        port = 0

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    if let p = listener.port?.rawValue {
                        self.port = p
                        self.isRunning = true
                        self.onLog?("局域网服务已启动，端口 \(p)")
                    }
                case .failed(let error):
                    self.isRunning = false
                    self.lastError = error.localizedDescription
                    self.onFailed?(Self.friendlyError(error))
                default:
                    break
                }
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    @MainActor
    func stop() {
        connection?.cancel()
        connection = nil
        listener?.cancel()
        listener = nil
        isRunning = false
        port = 0
        progress = 0
    }

    private func accept(_ connection: NWConnection) {
        // One transfer at a time; drop extras while busy.
        if self.connection != nil {
            connection.cancel()
            return
        }
        self.connection = connection
        connection.start(queue: queue)
        receiveHello(on: connection)
    }

    private func releaseClientConnection() {
        connection?.cancel()
        connection = nil
        progress = 0
    }

    private func receiveHello(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 10, maximumLength: 64) { [weak self] data, _, _, error in
            guard let self else { return }
            if let error {
                self.fail(Self.friendlyError(error))
                return
            }
            guard
                let data,
                let text = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased(),
                text.hasPrefix("OFTC"),
                text.dropFirst(4).hasPrefix(self.sessionCode)
            else {
                self.lastError = "会话校验失败，请重新扫码"
                Task { @MainActor in
                    self.onLog?("会话校验失败，请重新扫码")
                }
                connection.cancel()
                if self.connection === connection {
                    self.connection = nil
                }
                return
            }
            self.sendFile(over: connection)
        }
    }

    private func sendFile(over connection: NWConnection) {
        guard let fileURL else {
            fail("未选择文件")
            return
        }
        do {
            let access = fileURL.startAccessingSecurityScopedResource()
            defer { if access { fileURL.stopAccessingSecurityScopedResource() } }
            let fileData = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
            let name = fileURL.lastPathComponent
            let nameData = Data(name.utf8)
            var header = Data()
            header.append(contentsOf: [0x4F, 0x46, 0x54, 0x53]) // OFTS
            header.append(contentsOf: UInt16(nameData.count).bigEndianBytes)
            header.append(nameData)
            header.append(contentsOf: UInt64(fileData.count).bigEndianBytes)
            header.append(Data(SHA256.hash(data: fileData)))

            Task { @MainActor in
                self.onLog?("对端已连接，开始局域网发送 \(name)")
                self.progress = 0.05
                self.onProgress?(0.05)
            }

            connection.send(content: header + fileData, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if let error {
                    self.fail(Self.friendlyError(error))
                    return
                }
                Task { @MainActor in
                    self.progress = 1
                    self.onProgress?(1)
                    self.onFinished?()
                    self.onLog?("局域网发送完成，可接受下一台设备")
                }
                // Critical: clear slot so the next receiver can connect (same listener).
                self.releaseClientConnection()
            })

            // Coarse progress while send buffers.
            Task { @MainActor in
                self.progress = 0.15
                self.onProgress?(0.15)
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func fail(_ message: String) {
        Task { @MainActor in
            self.lastError = message
            self.onFailed?(message)
            self.onLog?(message)
        }
        connection?.cancel()
        connection = nil
    }

    static func friendlyError(_ error: Error) -> String {
        let text = String(describing: error)
        let ns = error as NSError
        if ns.domain == "NSNetServicesErrorDomain" || text.contains("NSNetService") {
            return "本地网络发现失败。将改用蓝牙/点对点；也可两端连同一 Wi‑Fi 后重试。"
        }
        if let nw = error as? NWError, case .posix(let code) = nw {
            switch code {
            case .ENETDOWN, .ENETUNREACH, .EHOSTUNREACH, .EHOSTDOWN:
                return "当前无可用局域网（可能未开 Wi‑Fi）。将改用蓝牙/点对点。"
            case .ECONNREFUSED:
                return "对端拒绝连接。将改用蓝牙/点对点。"
            default:
                break
            }
        }
        if text.contains("error 50") || text.contains("Network is down") {
            return "当前无可用局域网（可能未开 Wi‑Fi）。将改用蓝牙/点对点。"
        }
        return error.localizedDescription
    }
}

private extension FixedWidthInteger {
    var bigEndianBytes: [UInt8] {
        withUnsafeBytes(of: bigEndian) { Array($0) }
    }
}
