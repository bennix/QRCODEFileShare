import Foundation

enum HandshakeRole: String, Codable, Sendable {
    case sender = "S"
    case receiver = "R"
}

/// Compact QR handshake.
/// OFT2 = session(8) + role(1) + ipv4Hex(8) + portHex(4) → 25 chars (QR v1 alphanumeric max).
/// OFT1 legacy = session(8) + role(1) + sync(2).
struct HandshakePayload: Equatable, Sendable {
    let sessionCode: String
    let role: HandshakeRole
    let syncCounter: UInt16
    let hostIPv4: String?
    let hostPort: UInt16?

    var wireString: String {
        let sid = sessionCode.padding(toLength: 8, withPad: "0", startingAt: 0).prefix(8)
        if let ip = hostIPv4, let port = hostPort, let ipHex = LocalIPAddress.ipv4ToHex(ip) {
            let portHex = String(format: "%04X", port)
            return "OFT2" + sid + role.rawValue + ipHex + portHex
        }
        let sync = String(syncCounter % 1296, radix: 36, uppercase: true)
        let sync2 = String(repeating: "0", count: max(0, 2 - sync.count)) + sync
        return "OFT1" + sid + role.rawValue + sync2
    }

    static func makeSessionCode(length: Int = 8) -> String {
        let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTUVWXYZ")
        return String((0..<length).map { _ in alphabet.randomElement()! })
    }

    static func parse(_ raw: String) -> HandshakePayload? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if text.hasPrefix("OFT2") {
            let body = String(text.dropFirst(4))
            // sid8 + role1 + ip8 + port4 = 21
            guard body.count >= 21 else { return nil }
            let session = String(body.prefix(8))
            let roleChar = body[body.index(body.startIndex, offsetBy: 8)]
            guard let role = HandshakeRole(rawValue: String(roleChar)) else { return nil }
            let ipHex = String(body.dropFirst(9).prefix(8))
            let portHex = String(body.dropFirst(17).prefix(4))
            guard let ip = LocalIPAddress.hexToIPv4(ipHex), let port = UInt16(portHex, radix: 16) else {
                return nil
            }
            return HandshakePayload(
                sessionCode: session,
                role: role,
                syncCounter: 0,
                hostIPv4: ip,
                hostPort: port
            )
        }

        guard text.hasPrefix("OFT1") else { return nil }
        let body = String(text.dropFirst(4))
        guard body.count >= 9 else { return nil }
        let session = String(body.prefix(8))
        let roleChar = body[body.index(body.startIndex, offsetBy: 8)]
        guard let role = HandshakeRole(rawValue: String(roleChar)) else { return nil }
        var sync: UInt16 = 0
        if body.count >= 11 {
            sync = UInt16(String(body.dropFirst(9).prefix(2)), radix: 36) ?? 0
        }
        return HandshakePayload(
            sessionCode: session,
            role: role,
            syncCounter: sync,
            hostIPv4: nil,
            hostPort: nil
        )
    }
}
