import Foundation
import CoreBluetooth
import Testing
@testable import OpticalFileTransfer

struct OpticalFileTransferTests {

    @Test func handshakePayloadRoundTripWithLANEndpoint() {
        let payload = HandshakePayload(
            sessionCode: "ABC12345",
            role: .sender,
            syncCounter: 0,
            hostIPv4: "192.168.1.10",
            hostPort: 8080
        )
        let wire = payload.wireString
        #expect(wire.hasPrefix("OFT2"))
        #expect(wire.count == 25)

        let parsed = HandshakePayload.parse(wire)
        #expect(parsed?.sessionCode == "ABC12345")
        #expect(parsed?.role == .sender)
        #expect(parsed?.hostIPv4 == "192.168.1.10")
        #expect(parsed?.hostPort == 8080)
    }

    @Test func handshakeQRStaysWithinModuleBudget() {
        let payload = HandshakePayload(
            sessionCode: HandshakePayload.makeSessionCode(),
            role: .sender,
            syncCounter: 1,
            hostIPv4: "10.0.0.2",
            hostPort: 51234
        )
        #expect(QRCodeRenderer.estimatedModuleCount(forText: payload.wireString) <= TransferConstants.maxQRModules)
        #expect(QRCodeRenderer.handshakeImage(for: payload.wireString) != nil)
    }

    @Test func ipv4HexRoundTrip() {
        #expect(LocalIPAddress.ipv4ToHex("192.168.0.1") == "C0A80001")
        #expect(LocalIPAddress.hexToIPv4("C0A80001") == "192.168.0.1")
    }

    @Test func transferByteFormatting() {
        #expect(TransferByteFormatter.string(from: 0) == "0 B")
        #expect(TransferByteFormatter.string(from: 1_024) == "1 KB")
        #expect(TransferByteFormatter.string(from: 1_572_864) == "1.5 MB")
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
