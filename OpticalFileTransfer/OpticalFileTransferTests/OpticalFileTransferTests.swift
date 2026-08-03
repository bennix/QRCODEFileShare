import Foundation
import CoreBluetooth
import Testing
@testable import OpticalFileTransfer

struct OpticalFileTransferTests {

    @Test func handshakePayloadRoundTripWithNetworkAndBLEMetadata() {
        var payload = HandshakePayload(
            sessionCode: "ABC12345",
            role: .sender,
            syncCounter: 0,
            hostIPv4: "192.168.1.10",
            hostPort: 8080
        )
        payload.ssid = "Office WiFi"
        payload.ssidFingerprint = WiFiNetworkIdentity.fingerprint(for: "Office WiFi")
        payload.supportsBLE = true
        let wire = payload.wireString
        #expect(wire.hasPrefix("OFT4"))

        let parsed = HandshakePayload.parse(wire)
        #expect(parsed?.sessionCode == "ABC12345")
        #expect(parsed?.role == .sender)
        #expect(parsed?.hostIPv4 == "192.168.1.10")
        #expect(parsed?.hostPort == 8080)
        #expect(parsed?.ssid == "Office WiFi")
        #expect(parsed?.ssidFingerprint == payload.ssidFingerprint)
        #expect(parsed?.supportsBLE == true)
    }

    @Test func handshakeQRStaysWithinModuleBudget() {
        var payload = HandshakePayload(
            sessionCode: HandshakePayload.makeSessionCode(),
            role: .sender,
            syncCounter: 1,
            hostIPv4: "10.0.0.2",
            hostPort: 51234
        )
        payload.ssid = "12345678901234567890123456789012"
        #expect(QRCodeRenderer.estimatedModuleCount(forText: payload.wireString) <= TransferConstants.maxQRModules)
        #expect(QRCodeRenderer.handshakeImage(for: payload.wireString) != nil)
    }

    @Test func ipv4HexRoundTrip() {
        #expect(LocalIPAddress.ipv4ToHex("192.168.0.1") == "C0A80001")
        #expect(LocalIPAddress.hexToIPv4("C0A80001") == "192.168.0.1")
    }

    @Test func ssidFingerprintIsStableAndPrivacyPreserving() {
        let first = WiFiNetworkIdentity.fingerprint(for: "Office WiFi")
        #expect(first?.count == 6)
        #expect(first == WiFiNetworkIdentity.fingerprint(for: "Office WiFi"))
        #expect(first != WiFiNetworkIdentity.fingerprint(for: "Guest WiFi"))
        #expect(first != "Office WiFi")
    }

    @Test func handshakePayloadRoundTripsUnicodeSSID() {
        var payload = HandshakePayload(
            sessionCode: "UNICODE1",
            role: .sender,
            syncCounter: 0,
            hostIPv4: "10.0.0.2",
            hostPort: 54321
        )
        payload.ssid = "办公室 WiFi 📶"

        let parsed = HandshakePayload.parse(payload.wireString)
        #expect(parsed?.ssid == "办公室 WiFi 📶")
    }

    @Test @MainActor func routePolicyRequiresExactSSIDThenFallsBackToBLE() {
        var payload = HandshakePayload(
            sessionCode: "ROUTE001",
            role: .sender,
            syncCounter: 0,
            hostIPv4: "192.168.10.2",
            hostPort: 8080
        )
        payload.ssid = "Office WiFi"
        payload.supportsBLE = true

        #expect(TransferRoutePolicy.choose(
            payload: payload,
            isSameSubnet: true,
            localSSID: nil,
            hasLocalLAN: true
        ) == .ble)
        #expect(TransferRoutePolicy.choose(
            payload: payload,
            isSameSubnet: false,
            localSSID: "Office WiFi",
            hasLocalLAN: true
        ) == .lan)
        #expect(TransferRoutePolicy.choose(
            payload: payload,
            isSameSubnet: true,
            localSSID: "Guest WiFi",
            hasLocalLAN: true
        ) == .ble)

        let bleOnly = HandshakePayload(
            sessionCode: "ROUTE002",
            role: .sender,
            syncCounter: 0,
            hostIPv4: nil,
            hostPort: nil
        )
        #expect(TransferRoutePolicy.choose(
            payload: bleOnly,
            isSameSubnet: false,
            localSSID: nil,
            hasLocalLAN: false
        ) == .ble)
    }

    @Test func localSubnetComparisonRespectsNetmask() {
        #expect(LocalIPAddress.isSameSubnet(
            local: "192.168.1.20",
            remote: "192.168.1.99",
            netmask: "255.255.255.0"
        ))
        #expect(!LocalIPAddress.isSameSubnet(
            local: "192.168.1.20",
            remote: "192.168.2.20",
            netmask: "255.255.255.0"
        ))
        #expect(LocalIPAddress.isSameSubnet(
            local: "10.20.1.5",
            remote: "10.20.200.8",
            netmask: "255.255.0.0"
        ))
        #expect(!LocalIPAddress.isSameSubnet(
            local: "not-an-ip",
            remote: "10.20.1.1",
            netmask: "255.255.255.0"
        ))
    }

    @Test @MainActor func lanServerAcceptsASecondClientOnTheSamePort() async throws {
        let sourceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("oft-repeat-\(UUID().uuidString).txt")
        try Data("repeatable transfer".utf8).write(to: sourceURL)

        let server = LANFileServer()
        let client = LANFileClient()
        var receivedURLs: [URL] = []
        var verifiedSSIDs: [String] = []
        var failure: String?
        client.onFinished = { url, _ in receivedURLs.append(url) }
        client.onFailed = { failure = $0 }
        server.onSSIDVerified = { verifiedSSIDs.append($0) }

        defer {
            server.stop()
            client.stop()
            try? FileManager.default.removeItem(at: sourceURL)
            for url in receivedURLs {
                try? FileManager.default.removeItem(at: url)
            }
        }

        // The test runner itself has no Local Network authorization, so keep
        // this loopback regression focused on listener reuse rather than Bonjour.
        try server.start(
            sessionCode: "REPEAT01",
            fileURL: sourceURL,
            expectedSSID: "Office WiFi",
            advertiseBonjour: false
        )
        for _ in 0..<200 where server.port == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        let originalPort = server.port
        #expect(originalPort > 0)

        client.connect(
            host: "127.0.0.1",
            port: originalPort,
            sessionCode: "REPEAT01",
            localSSID: "Office WiFi"
        )
        for _ in 0..<300 where receivedURLs.count < 1 && failure == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(failure == nil)
        #expect(receivedURLs.count == 1)

        client.connect(
            host: "127.0.0.1",
            port: originalPort,
            sessionCode: "REPEAT01",
            localSSID: "Office WiFi"
        )
        for _ in 0..<300 where receivedURLs.count < 2 && failure == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(failure == nil)
        #expect(receivedURLs.count == 2)
        #expect(verifiedSSIDs == ["Office WiFi", "Office WiFi"])
        #expect(server.port == originalPort)
    }

    @Test func transferByteFormatting() {
        #expect(TransferByteFormatter.string(from: 0) == "0 B")
        #expect(TransferByteFormatter.string(from: 1_024) == "1 KB")
        #expect(TransferByteFormatter.string(from: 1_572_864) == "1.5 MB")
    }

    @Test func bonjourSessionNameIsStableAndScopedToHandshake() {
        #expect(TransferConstants.lanBonjourType == "_oft-lan._tcp")
        #expect(TransferConstants.lanBonjourName(sessionCode: "ab12cd34") == "OFT-AB12CD34")
    }

    @Test func receivedFileNameCannotEscapeStorageDirectory() {
        #expect(ReceivedFileStore.safeFileName("../../outside.txt") == "outside.txt")
        #expect(ReceivedFileStore.safeFileName(" /folder/report.pdf ") == "report.pdf")
        #expect(ReceivedFileStore.safeFileName("..") == nil)
    }

    @Test func macScannerUsesVisionBackend() {
#if os(macOS)
        #expect(CameraBarcodeScanner.backend == .vision)
#else
        #expect(CameraBarcodeScanner.backend == .metadata)
#endif
    }

    @Test func visionScannerPrefersQRCodeTextOverBinaryPayload() {
        let binary = Data([0xCD, 0x47, 0x45, 0x4C])
        let text = "OFT1ABC12345S00"
        #expect(
            CameraBarcodeScanner.decodedPayload(binary: binary, string: text)
                == Data(text.utf8)
        )
    }

    @Test func androidBLEServiceDataMatchesExpectedSession() {
        let serviceData = [
            BLETransferIDs.service: Data("ABC12345".utf8)
        ]
        #expect(
            BLEAdvertisementSession.matches(
                serviceData: serviceData,
                expectedSession: "abc12345"
            )
        )
        #expect(
            !BLEAdvertisementSession.matches(
                serviceData: serviceData,
                expectedSession: "WRONG000"
            )
        )
    }
}
