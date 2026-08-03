import Foundation
import SwiftUI

#if os(macOS)
import AppKit
#endif

@Observable
@MainActor
final class ReceiveController: CameraBarcodeScannerDelegate {
    var isScanning = false
    var statusText = "扫描对方握手二维码，连通后通过局域网/蓝牙接收文件"
    var errorMessage: String?
    var phaseText = "空闲"
    var sessionCode: String?
    var transferProgress: Double = 0
    var isComplete = false
    var savedFileURL: URL?
    var savedPathText: String?
    var savedByteCount = 0
    var fileName: String?
    var lastRejectReason: String?
    var receivedFileCount = 0
    var localSSID: String?
    var remoteSSID: String?
    var ssidMatchText = "尚未核验"

    let scanner = CameraBarcodeScanner()
    private let peer = PeerTransferSession()
    private let lan = LANFileClient()
    private let ble = BLEFileClient()
    private var didJoin = false
    private var pendingPayload: HandshakePayload?
    /// "lan" | "peer" | "ble"
    private var activeTransport: String?
    /// Cancels delayed Multipeer tasks from a previous scan/switch.
    private var joinEpoch: UInt64 = 0

    init() {
        scanner.delegate = self
        peer.onEvent = { [weak self] event in
            Task { @MainActor in self?.handlePeer(event) }
        }
        lan.onLog = { [weak self] message in
            Task { @MainActor in
                guard let self, !self.isComplete, self.activeTransport == nil || self.activeTransport == "lan" else { return }
                self.statusText = message
            }
        }
        lan.onProgress = { [weak self] value in
            Task { @MainActor in self?.acceptProgress(value, transport: "lan", label: "局域网") }
        }
        lan.onFinished = { [weak self] url, name in
            Task { @MainActor in self?.finish(url: url, name: name, transport: "lan", label: "局域网") }
        }
        lan.onFailed = { [weak self] message in
            Task { @MainActor in
                guard let self, !self.isComplete, self.activeTransport == nil else { return }
                self.errorMessage = nil
                if self.pendingPayload?.supportsBLE == true, let sid = self.sessionCode {
                    let epoch = self.joinEpoch
                    self.statusText = "\(message) 继续尝试点对点 Wi-Fi…"
                    self.phaseText = "点对点 Wi-Fi 连接中"
                    self.peer.startJoining(sessionCode: sid)
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 7_000_000_000)
                        guard self.joinEpoch == epoch,
                              !self.isComplete,
                              self.activeTransport == nil else { return }
                        self.peer.stop()
                        self.phaseText = "低功耗蓝牙连接中"
                        self.statusText = "IP 与点对点 Wi-Fi 均不可达，最后尝试低功耗蓝牙…"
                        self.ble.connect(sessionCode: sid)
                    }
                } else {
                    self.statusText = message
                    self.phaseText = "Wi-Fi 连接失败"
                    self.errorMessage = message
                }
            }
        }

        ble.onLog = { [weak self] message in
            Task { @MainActor in
                guard let self, !self.isComplete else { return }
                if self.activeTransport == nil || self.activeTransport == "ble" {
                    self.statusText = message
                }
            }
        }
        ble.onProgress = { [weak self] value in
            Task { @MainActor in self?.acceptProgress(value, transport: "ble", label: "低功耗蓝牙") }
        }
        ble.onFinished = { [weak self] url, name in
            Task { @MainActor in self?.finish(url: url, name: name, transport: "ble", label: "低功耗蓝牙") }
        }
        ble.onFailed = { [weak self] message in
            Task { @MainActor in
                guard let self, !self.isComplete, self.activeTransport == nil else { return }
                self.statusText = message
                self.phaseText = "全部通道不可用"
                self.didJoin = false
                self.errorMessage = message
            }
        }

        try? ReceivedFileStore.ensureRootDirectory()
        refreshReceivedCount()
    }

    func refreshReceivedCount() {
        receivedFileCount = ReceivedFileStore.storedFileCount()
    }

    func refreshLocalSSID() async {
        localSSID = await WiFiNetworkIdentity.currentSSID()
    }

    func deleteAllReceivedFiles() {
        do {
            let count = try ReceivedFileStore.deleteAll()
            savedFileURL = nil
            savedPathText = nil
            savedByteCount = 0
            fileName = nil
            if isComplete {
                isComplete = false
                transferProgress = 0
                phaseText = "空闲"
            }
            refreshReceivedCount()
            errorMessage = nil
            statusText = count == 0 ? "没有可删除的接收文件" : "已删除全部 \(count) 个接收文件"
        } catch {
            errorMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    func start() {
        joinEpoch &+= 1
        tearDownTransports()
        scanner.clearAcceptanceState()

        isComplete = false
        errorMessage = nil
        didJoin = false
        pendingPayload = nil
        activeTransport = nil
        sessionCode = nil
        transferProgress = 0
        savedFileURL = nil
        savedPathText = nil
        savedByteCount = 0
        fileName = nil
        lastRejectReason = nil
        localSSID = nil
        remoteSSID = nil
        ssidMatchText = "尚未核验"
        phaseText = "扫描中"
        isScanning = true
        statusText = "扫描握手二维码… 通道切换后请扫最新二维码"
        scanner.start()
        Task { @MainActor in
            let ssid = await WiFiNetworkIdentity.currentSSID()
            guard self.isScanning, self.sessionCode == nil else { return }
            self.localSSID = ssid
        }
    }

    func stop() {
        joinEpoch &+= 1
        scanner.stop()
        isScanning = false
        if !isComplete {
            statusText = "已停止"
            phaseText = "空闲"
        }
    }

    func reset() {
        joinEpoch &+= 1
        stop()
        tearDownTransports()
        scanner.clearAcceptanceState()
        didJoin = false
        pendingPayload = nil
        activeTransport = nil
        sessionCode = nil
        transferProgress = 0
        isComplete = false
        savedFileURL = nil
        savedPathText = nil
        savedByteCount = 0
        fileName = nil
        lastRejectReason = nil
        localSSID = nil
        remoteSSID = nil
        ssidMatchText = "尚未核验"
        errorMessage = nil
        phaseText = "空闲"
        statusText = "已重置，可重新扫码握手"
    }

    func rescan() {
        start()
    }

    private func tearDownTransports() {
        lan.stop()
        peer.stop()
        ble.stop()
    }

    func revealSavedFile() {
        guard let url = savedFileURL else {
            errorMessage = "没有可显示的已保存文件"
            return
        }
#if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url.absoluteURL])
#else
        statusText = "请使用「查看文件」预览，或通过分享导出"
#endif
    }

    func openSavedFile() {
        guard let url = savedFileURL else {
            errorMessage = "没有可打开的已保存文件"
            return
        }
#if os(macOS)
        if !NSWorkspace.shared.open(url) {
            errorMessage = "无法用默认应用打开该文件"
        }
#else
        statusText = "请使用「查看文件」预览"
#endif
    }

    func markExported(to url: URL) {
        statusText = "已另存为：\(url.lastPathComponent)"
    }

    nonisolated func scanner(_ scanner: CameraBarcodeScanner, didDecode data: Data) {
        Task { @MainActor in
            self.handleScanned(data)
        }
    }

    nonisolated func scanner(_ scanner: CameraBarcodeScanner, didFail error: Error) {
        Task { @MainActor in
            self.errorMessage = error.localizedDescription
            self.isScanning = false
        }
    }

    private func handleScanned(_ data: Data) {
        guard !didJoin else { return }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        guard let payload = HandshakePayload.parse(text) else {
            lastRejectReason = "不是握手码：\(text.prefix(28))"
            return
        }
        guard payload.role == .sender else {
            lastRejectReason = "请扫描发送端二维码"
            return
        }

        joinEpoch &+= 1
        let epoch = joinEpoch

        didJoin = true
        pendingPayload = payload
        remoteSSID = payload.ssid
        sessionCode = payload.sessionCode
        activeTransport = nil
        transferProgress = 0
        lastRejectReason = nil
        errorMessage = nil
        scanner.stop()
        isScanning = false

        // Always tear down leftovers from the previous BLE/Wi‑Fi attempt.
        tearDownTransports()

        phaseText = "正在确认 Wi-Fi"
        statusText = "正在比较网段与 SSID…"
        Task { @MainActor in
            let localSSID = await WiFiNetworkIdentity.currentSSID()
            guard self.joinEpoch == epoch, !self.isComplete else { return }
            self.localSSID = localSSID
            self.ssidMatchText = payload.ssid != nil && payload.ssid == localSSID
                ? "一致 · 使用局域网"
                : "不一致 · 使用蓝牙"
            self.connect(payload, localSSID: localSSID)
        }
    }

    private func connect(_ payload: HandshakePayload, localSSID: String?) {
        let hasLAN = payload.hostIPv4 != nil && (payload.hostPort ?? 0) > 0
        let ip = payload.hostIPv4
        let port = payload.hostPort
        let sameSubnet = ip.map(LocalIPAddress.isOnLocalLANSubnet) ?? false
        let hasLocalLAN = LocalIPAddress.primaryIPv4() != nil
        let route = TransferRoutePolicy.choose(
            payload: payload,
            isSameSubnet: sameSubnet,
            localSSID: localSSID,
            hasLocalLAN: hasLocalLAN
        )
        print(
            "[OFT-ROUTE] remote=\(ip ?? "nil"):\(port.map { String($0) } ?? "nil") "
                + "local=\(LocalIPAddress.primaryIPv4() ?? "nil") subnet=\(sameSubnet) "
                + "localSSID=\(localSSID ?? "nil") remoteSSID=\(payload.ssid ?? "nil") "
                + "ssidMatch=\(payload.ssid != nil && payload.ssid == localSSID) "
                + "route=\(String(describing: route))"
        )

        switch route {
        case .lan:
            if let ip, let port {
                phaseText = "Wi-Fi 优先连接中"
                statusText = "双方 SSID 一致（\(localSSID ?? "未知")），连接局域网 \(ip):\(port)…"
                lan.connect(
                    host: ip,
                    port: port,
                    sessionCode: payload.sessionCode,
                    localSSID: localSSID
                )
            }
        case .ble:
            phaseText = "低功耗蓝牙连接中"
            statusText = hasLAN
                ? "SSID 不一致（本机：\(localSSID ?? "未读取")；对端：\(payload.ssid ?? "未提供")），使用蓝牙…"
                : "二维码没有可核验的 Wi-Fi 端点，使用蓝牙 OFT\(payload.sessionCode)…"
            ble.connect(sessionCode: payload.sessionCode)
        case .unavailable:
            phaseText = "无法连接"
            errorMessage = "双方不在同一 Wi-Fi，且发送端未提供蓝牙通道"
            statusText = errorMessage ?? "无法连接"
            didJoin = false
        }
    }

    private func lockTransport(_ name: String, hard: Bool) {
        if let active = activeTransport, active != name { return }
        if activeTransport == nil {
            activeTransport = name
        }
        guard hard else { return }
        joinEpoch &+= 1 // cancel delayed Multipeer from this join
        if name != "lan" { lan.stop() }
        if name != "peer" { peer.stop() }
        if name != "ble" { ble.stop() }
    }

    private func acceptProgress(_ value: Double, transport: String, label: String) {
        guard !isComplete else { return }
        if let active = activeTransport, active != transport { return }
        // Soft-prefer a channel early; only hard-stop others after real progress
        // so a flaky LAN probe doesn't kill BLE during Wi‑Fi switch.
        lockTransport(transport, hard: value >= 0.2)
        transferProgress = max(transferProgress, value)
        phaseText = "\(label)接收中"
        errorMessage = nil
    }

    private func finish(url: URL, name: String, transport: String, label: String) {
        guard !isComplete else { return }
        if let active = activeTransport, active != transport { return }
        lockTransport(transport, hard: true)
        transferProgress = 1
        isComplete = true
        savedFileURL = url
        fileName = name
        savedByteCount = (try? Data(contentsOf: url).count) ?? 0
        savedPathText = ReceivedFileStore.displayPath(for: url)
        statusText = "已通过\(label)保存 \(name)。再扫请等发送端显示“可再次扫码”。"
        phaseText = "完成"
        errorMessage = nil
        refreshReceivedCount()
        tearDownTransports()
    }

    private func handlePeer(_ event: PeerTransferEvent) {
        switch event {
        case .phase(let phase):
            if isComplete || (activeTransport != nil && activeTransport != "peer") { return }
            if activeTransport == nil, phase == .browsing || phase == .idle { return }
            phaseText = describe(phase)
            if case .connected = phase {
                acceptProgress(0.02, transport: "peer", label: "点对点")
            }
            if case .transferring = phase {
                acceptProgress(max(transferProgress, 0.05), transport: "peer", label: "点对点")
            }
            if case .failed = phase {
                if activeTransport == nil {
                    statusText = "点对点不可用，继续局域网/蓝牙…"
                }
            }
        case .transferProgress(let value):
            acceptProgress(value, transport: "peer", label: "点对点")
        case .fileReceived(let url, let name):
            finish(url: url, name: name, transport: "peer", label: "点对点")
        case .log(let message):
            if !isComplete, activeTransport == "peer" {
                statusText = message
            }
        case .fileSent, .peersChanged:
            break
        }
    }

    private func describe(_ phase: PeerTransferPhase) -> String {
        switch phase {
        case .idle: "空闲"
        case .advertising: "广播中"
        case .browsing: "点对点查找中"
        case .connecting: "点对点连接中"
        case .connected: "已连接（点对点）"
        case .transferring: "点对点接收中"
        case .finished: "完成"
        case .failed: "点对点失败"
        }
    }
}
