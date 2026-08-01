import Foundation

enum TransferConstants {
    /// Handshake QR only. Version-1 QR is 21×21 = 441 modules (≤ 512).
    static let maxQRModules = 512
    static let qrVersionSide = 21
    static let qrModules = qrVersionSide * qrVersionSide // 441

    /// Handshake QR refresh rate while waiting for peer.
    static let handshakeFrameRate: Double = 30

    /// MultipeerConnectivity service type (≤ 15 ASCII chars). Fallback transport.
    static let mpcServiceType = "oft-xfer"
}
