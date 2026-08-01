import Foundation
import MultipeerConnectivity

enum PeerTransferPhase: Equatable, Sendable {
    case idle
    case advertising
    case browsing
    case connecting
    case connected
    case transferring
    case finished
    case failed(String)
}

enum PeerTransferEvent: Sendable {
    case phase(PeerTransferPhase)
    case peersChanged(Int)
    case transferProgress(Double)
    case fileReceived(URL, String)
    case fileSent
    case log(String)
}

/// MultipeerConnectivity transport (Wi‑Fi / peer‑to‑peer / Bluetooth as available).
@Observable
final class PeerTransferSession: NSObject {
    private(set) var phase: PeerTransferPhase = .idle
    private(set) var connectedPeerCount = 0
    private(set) var transferProgress: Double = 0
    private(set) var lastMessage: String = ""

    var onEvent: ((PeerTransferEvent) -> Void)?

    private let myPeerID: MCPeerID
    private var session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private let stateLock = NSLock()
    private var _sessionCode: String = ""
    private var outgoingFileURL: URL?
    private var progressObservation: NSKeyValueObservation?
    private var didAutoSend = false

    private var sessionCode: String {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _sessionCode }
        set { stateLock.lock(); defer { stateLock.unlock() }; _sessionCode = newValue }
    }

    override init() {
        let name = ProcessInfo.processInfo.hostName
        let trimmed = String(name.prefix(40))
        myPeerID = MCPeerID(displayName: trimmed.isEmpty ? "OpticalFT" : trimmed)
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        session.delegate = self
    }

    deinit {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session.disconnect()
    }

    /// Recreate MCSession — required after disconnect for a clean second attempt.
    private func recreateSession() {
        progressObservation = nil
        session.disconnect()
        let fresh = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        fresh.delegate = self
        session = fresh
        didAutoSend = false
        transferProgress = 0
        connectedPeerCount = 0
    }

    @MainActor
    func startHosting(sessionCode: String, role: HandshakeRole, fileURL: URL? = nil) {
        stopBrowsingAdvertisingOnly()
        recreateSession()
        self.sessionCode = sessionCode.uppercased()
        self.outgoingFileURL = fileURL

        let info = [
            "sid": self.sessionCode,
            "role": role.rawValue
        ]
        let adv = MCNearbyServiceAdvertiser(
            peer: myPeerID,
            discoveryInfo: info,
            serviceType: TransferConstants.mpcServiceType
        )
        adv.delegate = self
        adv.startAdvertisingPeer()
        advertiser = adv
        setPhase(.advertising)
        emit(.log("已广播会话 \(self.sessionCode)，等待对方扫码连接（Wi‑Fi/蓝牙）"))
    }

    @MainActor
    func startJoining(sessionCode: String) {
        stopBrowsingAdvertisingOnly()
        recreateSession()
        self.sessionCode = sessionCode.uppercased()

        let br = MCNearbyServiceBrowser(peer: myPeerID, serviceType: TransferConstants.mpcServiceType)
        br.delegate = self
        br.startBrowsingForPeers()
        browser = br
        setPhase(.browsing)
        emit(.log("正在查找会话 \(self.sessionCode)…"))
    }

    @MainActor
    func sendFile(at url: URL) {
        outgoingFileURL = url
        trySendOutgoingFileIfPossible()
    }

    @MainActor
    func stop() {
        progressObservation = nil
        stopBrowsingAdvertisingOnly()
        session.disconnect()
        didAutoSend = false
        connectedPeerCount = 0
        transferProgress = 0
        setPhase(.idle)
    }

    private func stopBrowsingAdvertisingOnly() {
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser = nil
    }

    @MainActor
    private func setPhase(_ phase: PeerTransferPhase) {
        self.phase = phase
        emit(.phase(phase))
    }

    @MainActor
    private func emit(_ event: PeerTransferEvent) {
        if case .log(let message) = event {
            lastMessage = message
        }
        onEvent?(event)
    }

    @MainActor
    private func trySendOutgoingFileIfPossible() {
        guard let url = outgoingFileURL else { return }
        let peers = session.connectedPeers
        guard !peers.isEmpty, !didAutoSend else { return }
        didAutoSend = true
        setPhase(.transferring)
        emit(.log("开始通过局域网/蓝牙发送 \(url.lastPathComponent)"))

        for peer in peers {
            let progress = session.sendResource(
                at: url,
                withName: url.lastPathComponent,
                toPeer: peer
            ) { [weak self] error in
                Task { @MainActor in
                    guard let self else { return }
                    if let error {
                        self.didAutoSend = false
                        self.setPhase(.failed(error.localizedDescription))
                        self.emit(.log("发送失败：\(error.localizedDescription)"))
                    } else {
                        self.transferProgress = 1
                        self.setPhase(.finished)
                        self.emit(.fileSent)
                        self.emit(.log("发送完成"))
                    }
                }
            }
            if let progress {
                progressObservation = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] prog, _ in
                    Task { @MainActor in
                        self?.transferProgress = prog.fractionCompleted
                        self?.emit(.transferProgress(prog.fractionCompleted))
                    }
                }
            }
        }
    }
}

extension PeerTransferSession: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            self.connectedPeerCount = session.connectedPeers.count
            self.emit(.peersChanged(self.connectedPeerCount))
            switch state {
            case .connecting:
                self.setPhase(.connecting)
                self.emit(.log("正在连接 \(peerID.displayName)…"))
            case .connected:
                self.setPhase(.connected)
                self.emit(.log("已连接 \(peerID.displayName)。后续走局域网/蓝牙，不再依赖二维码"))
                self.stopBrowsingAdvertisingOnly()
                self.trySendOutgoingFileIfPossible()
            case .notConnected:
                if session.connectedPeers.isEmpty, self.phase != .finished {
                    self.emit(.log("对端断开（若传输未完成可重新扫码握手）"))
                    if self.phase != .finished {
                        self.setPhase(.idle)
                    }
                }
            @unknown default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {}

    nonisolated func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {
        Task { @MainActor in
            self.setPhase(.transferring)
            self.emit(.log("开始接收 \(resourceName)"))
            self.progressObservation = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] prog, _ in
                Task { @MainActor in
                    self?.transferProgress = prog.fractionCompleted
                    self?.emit(.transferProgress(prog.fractionCompleted))
                }
            }
        }
    }

    nonisolated func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: Error?
    ) {
        Task { @MainActor in
            self.progressObservation = nil
            if let error {
                self.setPhase(.failed(error.localizedDescription))
                self.emit(.log("接收失败：\(error.localizedDescription)"))
                return
            }
            guard let localURL else {
                self.setPhase(.failed("未获得临时文件"))
                return
            }
            do {
                let saved = try ReceivedFileStore.save(
                    fileName: resourceName,
                    data: Data(contentsOf: localURL)
                )
                self.transferProgress = 1
                self.setPhase(.finished)
                self.emit(.fileReceived(saved, resourceName))
                self.emit(.log("接收完成并已保存 \(resourceName)"))
            } catch {
                self.setPhase(.failed(error.localizedDescription))
                self.emit(.log("保存失败：\(error.localizedDescription)"))
            }
        }
    }

    nonisolated func session(
        _ session: MCSession,
        didReceive stream: InputStream,
        withName streamName: String,
        fromPeer peerID: MCPeerID
    ) {}
}

extension PeerTransferSession: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        if let context, let text = String(data: context, encoding: .utf8) {
            let code = self.sessionCode
            let ok = text.uppercased().contains(code)
            invitationHandler(ok, ok ? session : nil)
            return
        }
        invitationHandler(true, session)
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in
            self.setPhase(.failed(error.localizedDescription))
            self.emit(.log("广播失败：\(error.localizedDescription)"))
        }
    }
}

extension PeerTransferSession: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        foundPeer peerID: MCPeerID,
        withDiscoveryInfo info: [String: String]?
    ) {
        let sid = info?["sid"]?.uppercased()
        let expected = sessionCode
        guard sid == expected else { return }
        Task { @MainActor in
            self.setPhase(.connecting)
            self.emit(.log("发现对端 \(peerID.displayName)，正在加入…"))
        }
        let context = Data(expected.utf8)
        browser.invitePeer(peerID, to: session, withContext: context, timeout: 30)
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in
            self.setPhase(.failed(error.localizedDescription))
            self.emit(.log("查找失败：\(error.localizedDescription)"))
        }
    }
}
