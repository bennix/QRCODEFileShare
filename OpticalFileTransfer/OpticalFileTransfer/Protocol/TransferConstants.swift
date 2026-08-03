import Foundation

enum TransferConstants {
    /// OFT4 with a maximum 32-byte SSID fits comfortably within a 41×41 QR.
    static let maxQRModules = 1_681
    static let qrVersion1Side = 21
    static let qrVersion2Side = 25
    static let qrVersion3Side = 29
    static let qrVersion4Side = 33
    static let qrVersion5Side = 37
    static let qrVersion6Side = 41

    /// Handshake QR refresh rate while waiting for peer.
    static let handshakeFrameRate: Double = 30

    /// MultipeerConnectivity service type (≤ 15 ASCII chars). Fallback transport.
    static let mpcServiceType = "oft-xfer"

    /// Bonjour TCP service used for Wi-Fi/AWDL discovery when the QR IP is not
    /// directly routable (for example, one SSID split across two subnets).
    static let lanBonjourType = "_oft-lan._tcp"

    static func lanBonjourName(sessionCode: String) -> String {
        "OFT-\(sessionCode.uppercased())"
    }
}
