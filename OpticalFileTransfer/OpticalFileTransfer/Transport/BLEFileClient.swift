import CoreBluetooth
import CryptoKit
import Foundation

enum BLEAdvertisementSession {
    static func matches(
        serviceData: [CBUUID: Data],
        expectedSession: String
    ) -> Bool {
        guard let data = serviceData[BLETransferIDs.service],
              let advertised = String(data: data, encoding: .utf8)
        else {
            return false
        }
        return advertised.uppercased() == expectedSession.uppercased()
    }
}

/// Receiver-side BLE central. Matches sender by service UUID and/or local name OFT{session}.
final class BLEFileClient: NSObject {
    var onLog: ((String) -> Void)?
    var onProgress: ((Double) -> Void)?
    var onFinished: ((URL, String) -> Void)?
    var onFailed: ((String) -> Void)?

    private var manager: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var controlChar: CBCharacteristic?
    private var dataChar: CBCharacteristic?
    private var sessionCode = ""
    private var stream = Data()
    private var expectedSize: UInt64?
    private var fileName: String?
    private var expectedSHA: Data?
    private var headerParsed = false
    private var didTerminal = false
    private var sessionMatched = false
    private var notifyReady = false
    private var helloSent = false
    private var expectedSeq: UInt32 = 0
    private var rxBuffer = Data()
    private var ignoredIDs = Set<UUID>()
    private var probingIDs = Set<UUID>()
    private var scanTimeoutWork: DispatchWorkItem?
    private var aggressiveProbeWork: DispatchWorkItem?
    private var seenCount = 0
    private let queue = DispatchQueue(label: "oft.ble.client")

    @MainActor
    func connect(sessionCode: String) {
        stop()
        self.sessionCode = sessionCode.uppercased()
        onLog?("蓝牙扫描中（目标 OFT\(self.sessionCode)）…")

        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.resetTransferState()
            self.didTerminal = false
            self.ignoredIDs.removeAll()
            self.probingIDs.removeAll()
            self.seenCount = 0
            self.manager = CBCentralManager(
                delegate: self,
                queue: self.queue,
                options: [CBCentralManagerOptionShowPowerAlertKey: true]
            )
            let timeout = DispatchWorkItem { [weak self] in
                self?.fail("蓝牙未找到发送端。请确认：1)两端蓝牙已开 2)发送端前台显示“蓝牙广播中 OFT…” 3)发送端先点开始再扫码")
            }
            self.scanTimeoutWork = timeout
            self.queue.asyncAfter(deadline: .now() + 35, execute: timeout)

            // After 8s, probe strong unknown connectable peripherals for our GATT service.
            let probe = DispatchWorkItem { [weak self] in
                self?.enterAggressiveProbeMode()
            }
            self.aggressiveProbeWork = probe
            self.queue.asyncAfter(deadline: .now() + 8, execute: probe)
        }
    }

    @MainActor
    func stop() {
        scanTimeoutWork?.cancel()
        scanTimeoutWork = nil
        aggressiveProbeWork?.cancel()
        aggressiveProbeWork = nil
        didTerminal = true
        if let peripheral {
            manager?.cancelPeripheralConnection(peripheral)
        }
        manager?.stopScan()
        manager = nil
        peripheral = nil
        controlChar = nil
        dataChar = nil
    }

    private func resetTransferState() {
        stream.removeAll(keepingCapacity: true)
        rxBuffer.removeAll(keepingCapacity: true)
        headerParsed = false
        sessionMatched = false
        notifyReady = false
        helloSent = false
        expectedSeq = 0
        expectedSize = nil
        fileName = nil
        expectedSHA = nil
        controlChar = nil
        dataChar = nil
        peripheral = nil
    }

    private var expectedLocalName: String { "OFT" + sessionCode }

    private func startScanIfReady() {
        guard let manager, manager.state == .poweredOn, !didTerminal else { return }
        manager.stopScan()
        // nil filter + active scan so overflow/scan-response UUIDs are delivered.
        manager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        Task { @MainActor in
            self.onLog?("正在扫描 \(self.expectedLocalName)…")
        }
    }

    private var aggressiveMode = false

    private func enterAggressiveProbeMode() {
        guard !didTerminal, peripheral == nil else { return }
        aggressiveMode = true
        Task { @MainActor in
            self.onLog?("扩大蓝牙搜索（已发现 \(self.seenCount) 个设备）…")
        }
    }

    private func advertisementLooksLikeOurs(
        _ advertisementData: [String: Any],
        peripheral: CBPeripheral,
        rssi: NSNumber
    ) -> Bool {
        let primary = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let overflow = advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []
        if primary.contains(BLETransferIDs.service) || overflow.contains(BLETransferIDs.service) {
            return true
        }
        let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
        if BLEAdvertisementSession.matches(serviceData: serviceData, expectedSession: sessionCode) {
            return true
        }

        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "").uppercased()
        let periName = (peripheral.name ?? "").uppercased()
        let expected = expectedLocalName
        if advName == expected || periName == expected { return true }
        if advName.hasPrefix("OFT"), advName.contains(sessionCode) { return true }
        if periName.hasPrefix("OFT"), periName.contains(sessionCode) { return true }
        // Partial name (macOS sometimes truncates).
        if advName.hasPrefix("OFT"), sessionCode.hasPrefix(String(advName.dropFirst(3))) { return true }

        if aggressiveMode {
            let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true
            let strong = rssi.intValue > -85
            if connectable, strong, !ignoredIDs.contains(peripheral.identifier), !probingIDs.contains(peripheral.identifier) {
                return true // probe GATT for our service
            }
        }
        return false
    }

    private func fail(_ message: String) {
        guard !didTerminal else { return }
        didTerminal = true
        scanTimeoutWork?.cancel()
        scanTimeoutWork = nil
        aggressiveProbeWork?.cancel()
        aggressiveProbeWork = nil
        manager?.stopScan()
        if let peripheral {
            manager?.cancelPeripheralConnection(peripheral)
        }
        Task { @MainActor in
            self.onFailed?(message)
            self.onLog?(message)
        }
    }

    private func resumeScanAfterReject(of peripheral: CBPeripheral) {
        ignoredIDs.insert(peripheral.identifier)
        probingIDs.remove(peripheral.identifier)
        manager?.cancelPeripheralConnection(peripheral)
        self.peripheral = nil
        sessionMatched = false
        notifyReady = false
        helloSent = false
        controlChar = nil
        dataChar = nil
        startScanIfReady()
    }

    private func sendHelloIfReady(on peripheral: CBPeripheral) {
        guard sessionMatched, notifyReady, !helloSent, let control = controlChar else { return }
        helloSent = true
        expectedSeq = 0
        stream.removeAll(keepingCapacity: true)
        rxBuffer.removeAll(keepingCapacity: true)
        headerParsed = false
        let hello = Data("OFTC\(sessionCode)\n".utf8)
        peripheral.writeValue(hello, for: control, type: .withResponse)
        Task { @MainActor in
            self.onLog?("蓝牙会话匹配，开始接收…")
        }
    }

    private func sendAck(_ seq: UInt32, on peripheral: CBPeripheral) {
        guard let control = controlChar else { return }
        print("[OFT-BLE] send ACK seq=\(seq)")
        peripheral.writeValue(BLEChunk.makeAck(seq), for: control, type: .withResponse)
    }

    private func handleDataValue(_ value: Data, from peripheral: CBPeripheral) {
        let prefix = value.prefix(4).map { String(format: "%02X", $0) }.joined()
        print("[OFT-BLE] data value bytes=\(value.count) prefix=\(prefix)")
        rxBuffer.append(value)
        while true {
            guard rxBuffer.count >= BLEChunk.headerSize else { return }
            guard rxBuffer.prefix(4).elementsEqual([0x4F, 0x46, 0x54, 0x42]) else {
                fail("蓝牙分片头无效，请两端都更新到最新版")
                return
            }
            let seq = UInt32(bigEndianBytes: rxBuffer[4..<8])
            let flags = rxBuffer[8]
            let len = Int(UInt16(bigEndianBytes: rxBuffer[9..<11]))
            let total = BLEChunk.headerSize + len
            guard len >= 0, len <= 1024, rxBuffer.count >= total else { return }

            let payload = Data(rxBuffer[BLEChunk.headerSize..<total])
            rxBuffer.removeSubrange(0..<total)
            print("[OFT-BLE] parsed chunk seq=\(seq) payload=\(payload.count)")

            if seq != expectedSeq {
                if seq < expectedSeq {
                    sendAck(seq, on: peripheral)
                }
                continue
            }

            stream.append(payload)
            sendAck(seq, on: peripheral)
            expectedSeq &+= 1
            consumeStream(isLast: flags == 0x01)
        }
    }

    private func consumeStream(isLast: Bool) {
        if !headerParsed {
            guard stream.count >= 6 else { return }
            guard stream.prefix(4).elementsEqual([0x4F, 0x46, 0x54, 0x53]) else {
                fail("蓝牙协议头无效")
                return
            }
            let nameLen = Int(UInt16(bigEndianBytes: stream[4..<6]))
            guard nameLen >= 0, nameLen < 1024 else {
                fail("蓝牙文件名长度异常")
                return
            }
            let headerLen = 4 + 2 + nameLen + 8 + 32
            guard stream.count >= headerLen else { return }
            let nameData = stream[6..<(6 + nameLen)]
            guard let name = String(data: nameData, encoding: .utf8) else {
                fail("文件名无效")
                return
            }
            let sizeStart = 6 + nameLen
            let size = UInt64(bigEndianBytes: stream[sizeStart..<(sizeStart + 8)])
            let sha = Data(stream[(sizeStart + 8)..<(sizeStart + 40)])
            fileName = name
            expectedSize = size
            expectedSHA = sha
            stream.removeSubrange(0..<headerLen)
            headerParsed = true
            Task { @MainActor in
                self.onLog?("蓝牙开始接收 \(name)（\(size) 字节）")
            }
        }

        guard let expectedSize, let fileName, let expectedSHA else { return }
        let have = stream.count
        let fraction = expectedSize == 0 ? 1 : min(0.99, Double(have) / Double(expectedSize))
        Task { @MainActor in
            self.onProgress?(fraction)
        }

        guard have >= Int(expectedSize) else {
            if isLast { fail("蓝牙分片结束但字节不足") }
            return
        }

        let fileData = Data(stream.prefix(Int(expectedSize)))
        let digest = Data(SHA256.hash(data: fileData))
        guard digest == expectedSHA else {
            fail("蓝牙传输校验失败，请再扫一次重试")
            return
        }
        do {
            let url = try ReceivedFileStore.save(fileName: fileName, data: fileData)
            guard !didTerminal else { return }
            didTerminal = true
            scanTimeoutWork?.cancel()
            aggressiveProbeWork?.cancel()
            manager?.stopScan()
            Task { @MainActor in
                self.onProgress?(1)
                self.onFinished?(url, fileName)
                self.onLog?("蓝牙接收完成并已保存")
            }
            if let peripheral {
                manager?.cancelPeripheralConnection(peripheral)
            }
        } catch {
            fail(error.localizedDescription)
        }
    }
}

extension BLEFileClient: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        queue.async { [weak self] in
            guard let self else { return }
            switch central.state {
            case .poweredOn:
                self.startScanIfReady()
            case .unauthorized:
                self.fail("未授权使用蓝牙，请在系统设置中允许")
            case .poweredOff:
                self.fail("请打开蓝牙")
            case .unsupported:
                self.fail("此设备不支持蓝牙")
            default:
                break
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        queue.async { [weak self] in
            guard let self, !self.didTerminal else { return }
            self.seenCount += 1
            if self.peripheral != nil { return }
            if self.ignoredIDs.contains(peripheral.identifier) { return }
            guard self.advertisementLooksLikeOurs(advertisementData, peripheral: peripheral, rssi: RSSI) else {
                return
            }

            let matchedByName: Bool = {
                let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "").uppercased()
                let periName = (peripheral.name ?? "").uppercased()
                return advName.contains(self.sessionCode) || periName.contains(self.sessionCode)
                    || advName == self.expectedLocalName || periName == self.expectedLocalName
            }()
            let matchedByService: Bool = {
                let primary = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
                let overflow = advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []
                return primary.contains(BLETransferIDs.service) || overflow.contains(BLETransferIDs.service)
            }()

            if !matchedByName && !matchedByService {
                self.probingIDs.insert(peripheral.identifier)
            }

            self.peripheral = peripheral
            peripheral.delegate = self
            central.stopScan()
            central.connect(peripheral, options: nil)
            let label = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
                ?? peripheral.name
                ?? String(peripheral.identifier.uuidString.prefix(8))
            Task { @MainActor in
                self.onLog?("发现候选 \(label)，正在连接…")
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        queue.async {
            peripheral.discoverServices(nil) // discover all, then look for ours
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.ignoredIDs.insert(peripheral.identifier)
            self.probingIDs.remove(peripheral.identifier)
            self.peripheral = nil
            self.startScanIfReady()
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        queue.async { [weak self] in
            guard let self, !self.didTerminal else { return }
            if self.headerParsed, let expectedSize, self.stream.count >= Int(expectedSize) {
                return
            }
            if self.sessionMatched {
                self.fail("蓝牙连接断开，文件未收完")
            } else {
                self.resumeScanAfterReject(of: peripheral)
            }
        }
    }
}

extension BLEFileClient: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        queue.async { [weak self] in
            guard let self else { return }
            if let error {
                self.resumeScanAfterReject(of: peripheral)
                Task { @MainActor in self.onLog?("服务发现失败：\(error.localizedDescription)") }
                return
            }
            guard let service = peripheral.services?.first(where: { $0.uuid == BLETransferIDs.service }) else {
                self.resumeScanAfterReject(of: peripheral)
                return
            }
            peripheral.discoverCharacteristics(
                [BLETransferIDs.session, BLETransferIDs.control, BLETransferIDs.data],
                for: service
            )
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            if let error {
                self.fail("发现特征失败：\(error.localizedDescription)")
                return
            }
            for char in service.characteristics ?? [] {
                switch char.uuid {
                case BLETransferIDs.session:
                    peripheral.readValue(for: char)
                case BLETransferIDs.control:
                    self.controlChar = char
                case BLETransferIDs.data:
                    self.dataChar = char
                    peripheral.setNotifyValue(true, for: char)
                default:
                    break
                }
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        queue.async { [weak self] in
            guard let self, !self.didTerminal else { return }
            if let error {
                self.fail("蓝牙读失败：\(error.localizedDescription)")
                return
            }
            if characteristic.uuid == BLETransferIDs.session {
                let remote = String(data: characteristic.value ?? Data(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased() ?? ""
                guard remote == self.sessionCode else {
                    self.resumeScanAfterReject(of: peripheral)
                    return
                }
                self.sessionMatched = true
                self.scanTimeoutWork?.cancel()
                self.aggressiveProbeWork?.cancel()
                self.sendHelloIfReady(on: peripheral)
                return
            }
            if characteristic.uuid == BLETransferIDs.data, let value = characteristic.value, !value.isEmpty {
                self.handleDataValue(value, from: peripheral)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        queue.async { [weak self] in
            if let error {
                self?.fail("蓝牙握手写入失败：\(error.localizedDescription)")
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            if let error {
                self.fail("蓝牙订阅失败：\(error.localizedDescription)")
                return
            }
            if characteristic.uuid == BLETransferIDs.data, characteristic.isNotifying {
                self.notifyReady = true
                self.sendHelloIfReady(on: peripheral)
            }
        }
    }
}

private extension UInt16 {
    init(bigEndianBytes bytes: Data) {
        self = bytes.withUnsafeBytes { raw in
            raw.loadUnaligned(as: UInt16.self).bigEndian
        }
    }
}

private extension UInt32 {
    init(bigEndianBytes bytes: Data) {
        self = bytes.withUnsafeBytes { raw in
            raw.loadUnaligned(as: UInt32.self).bigEndian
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
