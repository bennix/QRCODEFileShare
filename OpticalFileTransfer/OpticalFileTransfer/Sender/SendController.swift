import Foundation
import SwiftUI

@Observable
@MainActor
final class SendController {
    var selectedFileName: String?
    var fileByteCount: Int = 0
    var isHosting = false
    var statusText = "选择文件后，用二维码握手；连通后走局域网/蓝牙传文件"
    var errorMessage: String?
    var currentQRImage: Image?
    var sessionCode: String = ""
    var phaseText = "空闲"
    var transferProgress: Double = 0
    var syncCounter: UInt16 = 0
    var endpointText = ""
    var channelText = ""
    var localSSID: String?
    var remoteSSID: String?
    var ssidMatchText = "等待对端核验"

    private var sourceURL: URL?
    private var securityScoped = false
    private let peer = PeerTransferSession()
    private let lan = LANFileServer()
    private let ble = BLEFileServer()
    private var hostIPv4: String?
    private var hostPort: UInt16 = 0
    private var qrTimer: Timer?
    /// "lan" | "peer" | "ble"
    private var activeTransport: String?
    /// Invalidates delayed start/rearm tasks across transport switches.
    private var epoch: UInt64 = 0

    init() {
        peer.onEvent = { [weak self] event in
            Task { @MainActor in self?.handlePeer(event) }
        }
        lan.onLog = { [weak self] message in
            Task { @MainActor in
                guard let self, self.activeTransport == nil, self.transferProgress < 1 else { return }
                self.statusText = message
            }
        }
        lan.onProgress = { [weak self] value in
            Task { @MainActor in self?.acceptProgress(value, transport: "lan", label: "局域网") }
        }
        lan.onFinished = { [weak self] in
            Task { @MainActor in self?.finish(transport: "lan", label: "局域网") }
        }
        lan.onFailed = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.activeTransport == nil else { return }
                self.statusText = "局域网不可用，继续等待蓝牙…"
            }
        }
        lan.onSSIDVerified = { [weak self] ssid in
            Task { @MainActor in
                guard let self else { return }
                self.remoteSSID = ssid
                self.ssidMatchText = ssid == self.localSSID
                    ? "一致 · 使用局域网"
                    : "不一致 · 拒绝局域网"
            }
        }

        ble.onLog = { [weak self] message in
            Task { @MainActor in
                guard let self, self.activeTransport == nil || self.activeTransport == "ble" else { return }
                if self.transferProgress < 1 { self.statusText = message }
            }
        }
        ble.onProgress = { [weak self] value in
            Task { @MainActor in self?.acceptProgress(value, transport: "ble", label: "低功耗蓝牙") }
        }
        ble.onFinished = { [weak self] in
            Task { @MainActor in self?.finish(transport: "ble", label: "低功耗蓝牙") }
        }
        ble.onFailed = { [weak self] message in
            Task { @MainActor in
                guard let self, self.activeTransport == nil else { return }
                self.statusText = "蓝牙通道：\(message)"
            }
        }
    }

    func refreshLocalSSID() async {
        localSSID = await WiFiNetworkIdentity.currentSSID()
    }

    func load(fileURL: URL) {
        stop()
        if securityScoped {
            sourceURL?.stopAccessingSecurityScopedResource()
            securityScoped = false
        }
        securityScoped = fileURL.startAccessingSecurityScopedResource()
        sourceURL = fileURL
        selectedFileName = fileURL.lastPathComponent
        fileByteCount = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        sessionCode = HandshakePayload.makeSessionCode()
        statusText = "已选 \(selectedFileName ?? "")。点击「开始握手发送」显示二维码。"
        errorMessage = nil
        // Do not expose a BLE-only handshake before the LAN listener has an endpoint.
        currentQRImage = nil
    }

    func start() {
        guard let sourceURL else {
            errorMessage = "请先选择文件"
            return
        }
        epoch &+= 1
        let startEpoch = epoch

        if sessionCode.isEmpty {
            sessionCode = HandshakePayload.makeSessionCode()
        }
        isHosting = true
        transferProgress = 0
        errorMessage = nil
        activeTransport = nil
        channelText = ""
        currentQRImage = nil
        hostIPv4 = LocalIPAddress.primaryIPv4()
        hostPort = 0
        localSSID = nil
        remoteSSID = nil
        ssidMatchText = "等待对端核验"

        // Hard reset all stacks before every host session.
        ble.stop()
        peer.stop()
        lan.stop()

        Task { @MainActor in
            self.localSSID = await WiFiNetworkIdentity.currentSSID()
            guard self.isCurrent(epoch: startEpoch), self.activeTransport == nil else { return }
            do {
                try self.lan.start(
                    sessionCode: self.sessionCode,
                    fileURL: sourceURL,
                    expectedSSID: self.localSSID
                )
            } catch {
                self.statusText = "局域网未启动，依赖蓝牙：\(error.localizedDescription)"
            }
            await self.waitForLANPort(epoch: startEpoch)
            guard self.isCurrent(epoch: startEpoch), self.activeTransport == nil else { return }
            self.publishEndpointStatus(prefix: "出示二维码。")
            self.startQRTimer()
            self.renderHandshakeQR()
            self.phaseText = "等待扫码握手"
            self.startPreferredTransports(epoch: startEpoch, fileURL: sourceURL)
        }
    }

    func stop() {
        epoch &+= 1
        stopQRTimer()
        lan.stop()
        peer.stop()
        ble.stop()
        isHosting = false
        activeTransport = nil
        phaseText = "空闲"
        endpointText = ""
        channelText = ""
        currentQRImage = nil
        hostPort = 0
        remoteSSID = nil
        ssidMatchText = "等待对端核验"
        if selectedFileName != nil {
            statusText = "已停止。可重新开始握手发送。"
        }
    }

    private func isCurrent(epoch: UInt64) -> Bool {
        isHosting && self.epoch == epoch
    }

    private func waitForLANPort(epoch: UInt64) async {
        for _ in 0..<40 {
            guard isCurrent(epoch: epoch) else { return }
            if lan.port > 0 { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard isCurrent(epoch: epoch) else { return }
        hostPort = lan.port
        // Refresh IP in case Wi‑Fi appeared after the previous transfer.
        hostIPv4 = LocalIPAddress.primaryIPv4()
    }

    /// Give Apple peer-to-peer Wi-Fi/AWDL an exclusive discovery window before
    /// enabling BLE. Running Multipeer and BLE advertising together is unreliable.
    private func startPreferredTransports(epoch: UInt64, fileURL: URL) {
        guard localSSID != nil, hostPort > 0 else {
            peer.stop()
            ble.start(sessionCode: sessionCode, fileURL: fileURL)
            statusText = "无法读取本机 SSID，按规则不启用局域网，已使用蓝牙备用。"
            return
        }
        ble.stop()
        peer.startHosting(sessionCode: sessionCode, role: .sender, fileURL: fileURL)
        statusText = "等待扫码：IP Wi-Fi 优先，随后尝试点对点 Wi-Fi；蓝牙最后备用。"

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 18_000_000_000)
            guard self.isCurrent(epoch: epoch), self.activeTransport == nil else { return }
            self.peer.stop()
            self.ble.start(sessionCode: self.sessionCode, fileURL: fileURL)
            self.phaseText = "等待扫码握手"
            self.statusText = "Wi-Fi 等待窗口结束，已开启低功耗蓝牙备用；二维码仍然有效。"
        }
    }

    private func publishEndpointStatus(prefix: String) {
        if let ip = hostIPv4, hostPort > 0 {
            print("[OFT-HANDSHAKE] publish host=\(ip) port=\(hostPort) ssid=\(localSSID ?? "none") ble=true")
            endpointText = "\(ip):\(hostPort)"
            channelText = "SSID 一致走局域网 · 不一致走蓝牙"
            statusText = "\(prefix)对方 SSID 与“\(localSSID ?? "未读取")”一致时走局域网，否则走蓝牙。"
        } else {
            endpointText = ""
            channelText = "低功耗蓝牙"
            statusText = "\(prefix)请保持前台，直到显示“蓝牙广播中 OFT…”再让对方扫码。"
        }
    }

    private func lockTransport(_ name: String, hard: Bool) {
        if let active = activeTransport, active != name { return }
        if activeTransport == nil {
            activeTransport = name
            stopQRTimer()
            // The endpoint becomes stale as soon as one receiver claims this session.
            currentQRImage = nil
        }
        guard hard else { return }
        if name != "lan" { lan.stop() }
        if name != "peer" { peer.stop() }
        if name != "ble" { ble.stop() }
    }

    private func acceptProgress(_ value: Double, transport: String, label: String) {
        if let active = activeTransport, active != transport { return }
        lockTransport(transport, hard: value >= 0.2)
        transferProgress = max(transferProgress, value)
        phaseText = "\(label)传输中"
        channelText = label
        errorMessage = nil
    }

    private func finish(transport: String, label: String) {
        if let active = activeTransport, active != transport { return }
        lockTransport(transport, hard: true)
        transferProgress = 1
        phaseText = "完成"
        channelText = label
        statusText = "已通过\(label)发送完成。正在切换通道并重新等待…"
        stopQRTimer()

        let finishEpoch = epoch
        Task { @MainActor in
            // Let the completed client connection close before accepting another scan.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard self.isCurrent(epoch: finishEpoch) else { return }
            self.rearmForNextReceiver(
                expectedEpoch: finishEpoch,
                completedTransport: transport
            )
        }
    }

    private func rearmForNextReceiver(expectedEpoch: UInt64, completedTransport: String) {
        guard isCurrent(epoch: expectedEpoch), let sourceURL, !sessionCode.isEmpty else { return }

        epoch &+= 1
        let rearmEpoch = epoch

        activeTransport = nil
        transferProgress = 0
        errorMessage = nil
        phaseText = "通道重置中"
        currentQRImage = nil
        remoteSSID = nil
        ssidMatchText = "等待对端核验"
        hostIPv4 = LocalIPAddress.primaryIPv4()

        // BLE must be restarted after every transfer. A healthy LAN listener already
        // supports sequential clients, so preserve its port after a LAN transfer.
        ble.stop()
        peer.stop()

        let canReuseLAN = completedTransport == "lan" && lan.isRunning && lan.port > 0
        if !canReuseLAN {
            hostPort = 0
            lan.stop()
        }

        Task { @MainActor in
            self.localSSID = await WiFiNetworkIdentity.currentSSID()
            guard self.isCurrent(epoch: rearmEpoch), self.activeTransport == nil else { return }
            if canReuseLAN {
                self.hostPort = self.lan.port
            } else {
                do {
                    try self.lan.start(
                        sessionCode: self.sessionCode,
                        fileURL: sourceURL,
                        expectedSSID: self.localSSID
                    )
                } catch {
                    self.statusText = "局域网重开失败，仍可走蓝牙：\(error.localizedDescription)"
                }
            }
            await self.waitForLANPort(epoch: rearmEpoch)
            guard self.isCurrent(epoch: rearmEpoch), self.activeTransport == nil else { return }
            self.publishEndpointStatus(prefix: "可再次扫码。")
            self.phaseText = "等待下一台扫码"
            self.startQRTimer()
            self.renderHandshakeQR()
            self.startPreferredTransports(epoch: rearmEpoch, fileURL: sourceURL)
        }
    }

    private func handlePeer(_ event: PeerTransferEvent) {
        switch event {
        case .phase(let phase):
            if transferProgress >= 1 || (activeTransport != nil && activeTransport != "peer") { return }
            phaseText = describe(phase)
            switch phase {
            case .connected, .transferring:
                acceptProgress(max(transferProgress, 0.02), transport: "peer", label: "点对点")
            case .finished:
                finish(transport: "peer", label: "点对点")
            case .failed:
                if activeTransport == nil {
                    statusText = "点对点不可用，继续等待局域网/蓝牙…"
                }
            default:
                break
            }
        case .transferProgress(let value):
            acceptProgress(value, transport: "peer", label: "点对点")
        case .fileSent:
            finish(transport: "peer", label: "点对点")
        case .log(let message):
            if transferProgress < 1, activeTransport == nil || activeTransport == "peer" {
                statusText = message
            }
        case .peersChanged, .fileReceived:
            break
        }
    }

    private func describe(_ phase: PeerTransferPhase) -> String {
        switch phase {
        case .idle: "空闲"
        case .advertising: "点对点 Wi-Fi 等待扫码"
        case .browsing: "查找中"
        case .connecting: "点对点连接中"
        case .connected: "已连接（点对点）"
        case .transferring: "点对点传输中"
        case .finished: "完成"
        case .failed: "点对点失败"
        }
    }

    private func startQRTimer() {
        stopQRTimer()
        let interval = 1.0 / TransferConstants.handshakeFrameRate
        qrTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isHosting, self.activeTransport == nil else { return }
                self.syncCounter &+= 1
                if self.lan.port > 0 { self.hostPort = self.lan.port }
                if self.hostIPv4 == nil {
                    self.hostIPv4 = LocalIPAddress.primaryIPv4()
                }
                self.renderHandshakeQR()
            }
        }
    }

    private func stopQRTimer() {
        qrTimer?.invalidate()
        qrTimer = nil
    }

    private func renderHandshakeQR() {
        if sessionCode.isEmpty {
            sessionCode = HandshakePayload.makeSessionCode()
        }
        let payload = HandshakePayload(
            sessionCode: sessionCode,
            role: .sender,
            syncCounter: syncCounter,
            hostIPv4: hostIPv4,
            hostPort: hostPort > 0 ? hostPort : nil,
            ssid: localSSID,
            ssidFingerprint: localSSID.flatMap { WiFiNetworkIdentity.fingerprint(for: $0) },
            supportsBLE: true
        )
        currentQRImage = QRCodeRenderer.handshakeImage(for: payload.wireString)
    }
}
