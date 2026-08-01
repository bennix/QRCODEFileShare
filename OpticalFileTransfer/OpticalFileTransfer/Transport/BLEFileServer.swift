import CoreBluetooth
import CryptoKit
import Foundation

/// Sender-side BLE peripheral with stop-and-wait chunking (indicate + ACK).
final class BLEFileServer: NSObject {
    var onLog: ((String) -> Void)?
    var onProgress: ((Double) -> Void)?
    var onFinished: (() -> Void)?
    var onFailed: ((String) -> Void)?

    private(set) var isAdvertising = false

    private var manager: CBPeripheralManager?
    private var dataChar: CBMutableCharacteristic?
    private var sessionCode = ""
    private var fileURL: URL?
    private var payload: Data?
    private var sendOffset = 0
    private var nextSeq: UInt32 = 0
    private var awaitingAck = false
    private var currentChunk: Data?
    private var currentPayloadSize = 0
    private var maxChunkPayload = 20
    private var sending = false
    private var stopped = false
    private var subscribed = false
    private var helloOK = false
    private var subscribedCentral: CBCentral?
    private var ackTimeoutWork: DispatchWorkItem?
    private var advertiseRefreshWork: DispatchWorkItem?
    private let queue = DispatchQueue(label: "oft.ble.server")

    @MainActor
    func start(sessionCode: String, fileURL: URL) {
        stop()
        self.sessionCode = sessionCode.uppercased()
        self.fileURL = fileURL
        stopped = false
        sending = false
        sendOffset = 0
        nextSeq = 0
        awaitingAck = false
        currentChunk = nil
        currentPayloadSize = 0
        ackTimeoutWork?.cancel()
        ackTimeoutWork = nil
        subscribed = false
        helloOK = false
        subscribedCentral = nil
        payload = nil
        maxChunkPayload = 20
        isAdvertising = false
        manager = CBPeripheralManager(
            delegate: self,
            queue: queue,
            options: [CBPeripheralManagerOptionShowPowerAlertKey: true]
        )
        onLog?("蓝牙外设启动中，会话 \(self.sessionCode)")
    }

    @MainActor
    func stop() {
        stopped = true
        sending = false
        awaitingAck = false
        isAdvertising = false
        ackTimeoutWork?.cancel()
        ackTimeoutWork = nil
        advertiseRefreshWork?.cancel()
        advertiseRefreshWork = nil
        manager?.stopAdvertising()
        manager?.removeAllServices()
        manager = nil
        dataChar = nil
        payload = nil
        currentChunk = nil
        currentPayloadSize = 0
        subscribedCentral = nil
    }

    private func buildService() {
        guard let manager, !stopped else { return }
        manager.removeAllServices()
        let sessionChar = CBMutableCharacteristic(
            type: BLETransferIDs.session,
            properties: [.read],
            value: Data(sessionCode.utf8),
            permissions: [.readable]
        )
        let controlChar = CBMutableCharacteristic(
            type: BLETransferIDs.control,
            properties: [.write, .writeWithoutResponse],
            value: nil,
            permissions: [.writeable]
        )
        let dataCharacteristic = CBMutableCharacteristic(
            type: BLETransferIDs.data,
            properties: [.indicate, .notify],
            value: nil,
            permissions: [.readable]
        )
        dataChar = dataCharacteristic
        let service = CBMutableService(type: BLETransferIDs.service, primary: true)
        service.characteristics = [sessionChar, controlChar, dataCharacteristic]
        manager.add(service)
    }

    private func startAdvertisingIfReady() {
        guard let manager, manager.state == .poweredOn, !stopped, !sending else { return }
        if manager.isAdvertising {
            manager.stopAdvertising()
        }
        // Local name carries session so scanners can match even when 128-bit UUID
        // is moved to the scan-response overflow area (common on macOS).
        let name = "OFT" + sessionCode // 11 chars
        manager.startAdvertising([
            CBAdvertisementDataLocalNameKey: name,
            CBAdvertisementDataServiceUUIDsKey: [BLETransferIDs.service]
        ])
        scheduleAdvertiseRefresh()
    }

    private func scheduleAdvertiseRefresh() {
        advertiseRefreshWork?.cancel()
        guard !stopped else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.stopped, !self.sending else { return }
            // macOS sometimes silently stops being discoverable; bounce advertising.
            self.startAdvertisingIfReady()
            Task { @MainActor in
                if self.isAdvertising {
                    self.onLog?("蓝牙广播刷新中（OFT\(self.sessionCode)）")
                }
            }
        }
        advertiseRefreshWork = work
        queue.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func preparePayload() -> Data? {
        if let payload { return payload }
        guard let fileURL else { return nil }
        do {
            let access = fileURL.startAccessingSecurityScopedResource()
            defer { if access { fileURL.stopAccessingSecurityScopedResource() } }
            let fileData = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
            let name = fileURL.lastPathComponent
            let nameData = Data(name.utf8)
            var header = Data()
            header.append(contentsOf: [0x4F, 0x46, 0x54, 0x53])
            header.append(contentsOf: UInt16(nameData.count).bigEndianBytes)
            header.append(nameData)
            header.append(contentsOf: UInt64(fileData.count).bigEndianBytes)
            header.append(Data(SHA256.hash(data: fileData)))
            let full = header + fileData
            payload = full
            return full
        } catch {
            fail(error.localizedDescription)
            return nil
        }
    }

    private func beginSendIfPossible() {
        guard !stopped, helloOK, subscribed, !sending else { return }
        guard preparePayload() != nil else { return }
        sending = true
        sendOffset = 0
        nextSeq = 0
        awaitingAck = false
        currentChunk = nil
        currentPayloadSize = 0
        advertiseRefreshWork?.cancel()
        manager?.stopAdvertising()
        isAdvertising = false
        Task { @MainActor in
            self.onLog?("蓝牙已连接，可靠分片发送中…")
            self.onProgress?(0.01)
        }
        sendNextChunk()
    }

    private func sendNextChunk() {
        guard !stopped, sending, !awaitingAck, let manager, let dataChar, let payload else { return }
        if sendOffset >= payload.count {
            finishSend()
            return
        }

        let room = max(1, maxChunkPayload - BLEChunk.headerSize)
        let end = min(sendOffset + room, payload.count)
        let piece = payload.subdata(in: sendOffset..<end)
        let isLast = end >= payload.count
        let frame = BLEChunk.encode(seq: nextSeq, isLast: isLast, payload: piece)
        currentChunk = frame
        currentPayloadSize = piece.count

        let centrals = subscribedCentral.map { [$0] }
        let ok = manager.updateValue(frame, for: dataChar, onSubscribedCentrals: centrals)
        if !ok { return }
        awaitingAck = true
        scheduleAckTimeout()
    }

    private func scheduleAckTimeout() {
        ackTimeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.retransmitCurrentChunk()
        }
        ackTimeoutWork = work
        queue.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func retransmitCurrentChunk() {
        guard !stopped, sending, awaitingAck, let manager, let dataChar, let chunk = currentChunk else { return }
        let centrals = subscribedCentral.map { [$0] }
        let ok = manager.updateValue(chunk, for: dataChar, onSubscribedCentrals: centrals)
        if ok { scheduleAckTimeout() }
    }

    private func handleAck(_ seq: UInt32) {
        guard sending, awaitingAck, seq == nextSeq, let payload else { return }
        ackTimeoutWork?.cancel()
        ackTimeoutWork = nil
        let end = min(sendOffset + currentPayloadSize, payload.count)
        sendOffset = end
        nextSeq &+= 1
        awaitingAck = false
        currentChunk = nil
        currentPayloadSize = 0

        let fraction = payload.isEmpty ? 1 : Double(sendOffset) / Double(payload.count)
        Task { @MainActor in
            self.onProgress?(min(0.99, fraction))
        }
        sendNextChunk()
    }

    private func finishSend() {
        sending = false
        awaitingAck = false
        currentChunk = nil
        currentPayloadSize = 0
        ackTimeoutWork?.cancel()
        ackTimeoutWork = nil
        Task { @MainActor in
            self.onProgress?(1)
            self.onFinished?()
            self.onLog?("蓝牙发送完成")
        }
        helloOK = false
        subscribed = false
        subscribedCentral = nil
        sendOffset = 0
        nextSeq = 0
        manager?.stopAdvertising()
        isAdvertising = false
    }

    private func fail(_ message: String) {
        guard !stopped else { return }
        stopped = true
        sending = false
        isAdvertising = false
        advertiseRefreshWork?.cancel()
        Task { @MainActor in
            self.onFailed?(message)
            self.onLog?(message)
        }
    }
}

extension BLEFileServer: CBPeripheralManagerDelegate {
    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        queue.async { [weak self] in
            guard let self else { return }
            switch peripheral.state {
            case .poweredOn:
                self.buildService()
            case .unauthorized:
                self.fail("未授权使用蓝牙，请在系统设置中允许")
            case .poweredOff:
                self.fail("请打开蓝牙")
            case .unsupported:
                self.fail("此设备不支持蓝牙外设模式")
            default:
                break
            }
        }
    }

    nonisolated func peripheralManager(
        _ peripheral: CBPeripheralManager,
        didAdd service: CBService,
        error: Error?
    ) {
        queue.async { [weak self] in
            if let error {
                self?.fail("蓝牙服务添加失败：\(error.localizedDescription)")
                return
            }
            self?.startAdvertisingIfReady()
        }
    }

    nonisolated func peripheralManagerDidStartAdvertising(
        _ peripheral: CBPeripheralManager,
        error: Error?
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            if let error {
                self.fail("蓝牙广播失败：\(error.localizedDescription)")
                return
            }
            self.isAdvertising = true
            Task { @MainActor in
                self.onLog?("蓝牙广播中 OFT\(self.sessionCode)（请保持发送端前台）")
            }
        }
    }

    nonisolated func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didSubscribeTo characteristic: CBCharacteristic
    ) {
        queue.async { [weak self] in
            guard let self, characteristic.uuid == BLETransferIDs.data else { return }
            self.subscribed = true
            self.subscribedCentral = central
            self.maxChunkPayload = max(20, central.maximumUpdateValueLength)
            self.beginSendIfPossible()
        }
    }

    nonisolated func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didUnsubscribeFrom characteristic: CBCharacteristic
    ) {
        queue.async { [weak self] in
            guard let self, characteristic.uuid == BLETransferIDs.data else { return }
            self.subscribed = false
            if self.subscribedCentral?.identifier == central.identifier {
                self.subscribedCentral = nil
            }
        }
    }

    nonisolated func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        queue.async { [weak self] in
            guard let self else { return }
            if self.awaitingAck, let chunk = self.currentChunk, let dataChar = self.dataChar {
                let centrals = self.subscribedCentral.map { [$0] }
                _ = peripheral.updateValue(chunk, for: dataChar, onSubscribedCentrals: centrals)
                self.scheduleAckTimeout()
            } else {
                self.sendNextChunk()
            }
        }
    }

    nonisolated func peripheralManager(
        _ peripheral: CBPeripheralManager,
        didReceiveWrite requests: [CBATTRequest]
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            for request in requests {
                defer { peripheral.respond(to: request, withResult: .success) }
                guard request.characteristic.uuid == BLETransferIDs.control, let data = request.value else {
                    continue
                }
                if let ack = BLEChunk.parseAck(data) {
                    self.handleAck(ack)
                    continue
                }
                let text = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased() ?? ""
                if text.hasPrefix("OFTC"), text.dropFirst(4).hasPrefix(self.sessionCode) {
                    self.helloOK = true
                    self.beginSendIfPossible()
                }
            }
        }
    }
}

enum BLETransferIDs {
    static let service = CBUUID(string: "A0F70001-0F71-4B8A-9C11-0F71D0010001")
    static let session = CBUUID(string: "A0F70002-0F71-4B8A-9C11-0F71D0010001")
    static let control = CBUUID(string: "A0F70003-0F71-4B8A-9C11-0F71D0010001")
    static let data = CBUUID(string: "A0F70004-0F71-4B8A-9C11-0F71D0010001")
}

enum BLEChunk {
    static let headerSize = 4 + 4 + 1 + 2

    static func encode(seq: UInt32, isLast: Bool, payload: Data) -> Data {
        var data = Data()
        data.append(contentsOf: [0x4F, 0x46, 0x54, 0x42])
        data.append(contentsOf: seq.bigEndianBytes)
        data.append(isLast ? 0x01 : 0x00)
        data.append(contentsOf: UInt16(payload.count).bigEndianBytes)
        data.append(payload)
        return data
    }

    static func parseAck(_ data: Data) -> UInt32? {
        guard data.count >= 8 else { return nil }
        guard data.prefix(4).elementsEqual([0x4F, 0x46, 0x54, 0x41]) else { return nil }
        return UInt32(bigEndianBytes: data[4..<8])
    }

    static func makeAck(_ seq: UInt32) -> Data {
        var data = Data([0x4F, 0x46, 0x54, 0x41])
        data.append(contentsOf: seq.bigEndianBytes)
        return data
    }
}

private extension FixedWidthInteger {
    var bigEndianBytes: [UInt8] {
        withUnsafeBytes(of: bigEndian) { Array($0) }
    }
}

private extension UInt32 {
    init(bigEndianBytes bytes: Data) {
        self = bytes.withUnsafeBytes { raw in
            raw.loadUnaligned(as: UInt32.self).bigEndian
        }
    }
}
