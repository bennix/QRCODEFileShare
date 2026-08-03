import Foundation

enum HandshakeRole: String, Codable, Sendable {
    case sender = "S"
    case receiver = "R"
}

enum InitialTransferRoute: Equatable, Sendable {
    case lan
    case ble
    case unavailable
}

enum TransferRoutePolicy {
    static func choose(
        payload: HandshakePayload,
        isSameSubnet: Bool,
        localSSID: String?,
        hasLocalLAN: Bool
    ) -> InitialTransferRoute {
        let hasLAN = payload.hostIPv4 != nil && (payload.hostPort ?? 0) > 0
        let sameSSID = payload.ssid != nil && payload.ssid == localSSID
        // OFT4 is intentionally strict: only an exact SSID match may select LAN.
        // Missing SSID permission/data is treated as a mismatch and uses BLE.
        if hasLAN && sameSSID { return .lan }
        return payload.supportsBLE ? .ble : .unavailable
    }
}

/// Compact QR handshake.
/// OFT4 = OFT3 fixed fields + base64url length(2 hex) + UTF-8 SSID base64url.
/// OFT3 = session(8) + role(1) + capabilities(1) + IPv4(8) + port(4) + SSID hash(6).
/// Capability bits: 0 = LAN endpoint, 1 = BLE service, 2 = SSID fingerprint.
/// OFT2 = legacy session(8) + role(1) + ipv4Hex(8) + portHex(4).
/// OFT1 legacy = session(8) + role(1) + sync(2).
struct HandshakePayload: Equatable, Sendable {
    let sessionCode: String
    let role: HandshakeRole
    let syncCounter: UInt16
    let hostIPv4: String?
    let hostPort: UInt16?
    var ssid: String? = nil
    var ssidFingerprint: String? = nil
    var supportsBLE: Bool = true

    var wireString: String {
        let sid = sessionCode.padding(toLength: 8, withPad: "0", startingAt: 0).prefix(8)
        let normalizedSSID = ssid.flatMap(WiFiNetworkIdentity.normalizedSSID)
        if hostIPv4 != nil || normalizedSSID != nil {
            let hasLAN = hostIPv4 != nil && (hostPort ?? 0) > 0
            var capabilities = hasLAN ? 0x1 : 0
            if supportsBLE { capabilities |= 0x2 }
            if normalizedSSID != nil { capabilities |= 0x4 }
            let ipHex = hasLAN ? (LocalIPAddress.ipv4ToHex(hostIPv4!) ?? "00000000") : "00000000"
            let portHex = hasLAN ? String(format: "%04X", hostPort!) : "0000"
            let encodedSSID = normalizedSSID.map(Self.encodeSSID) ?? ""
            let lengthHex = String(format: "%02X", encodedSSID.utf8.count)
            return "OFT4" + sid + role.rawValue + String(capabilities, radix: 16, uppercase: true)
                + ipHex + portHex + lengthHex + encodedSSID
        }
        if let ip = hostIPv4, let port = hostPort, let ipHex = LocalIPAddress.ipv4ToHex(ip) {
            let ssid = Self.normalizedSSIDFingerprint(ssidFingerprint) ?? "000000"
            var capabilities = 0x1
            if supportsBLE { capabilities |= 0x2 }
            if ssidFingerprint != nil { capabilities |= 0x4 }
            let portHex = String(format: "%04X", port)
            return "OFT3" + sid + role.rawValue + String(capabilities, radix: 16, uppercase: true)
                + ipHex + portHex + ssid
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
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if original.uppercased().hasPrefix("OFT4") {
            let body = String(original.dropFirst(4))
            guard body.count >= 24 else { return nil }
            let fixed = body.prefix(24)
            let upperFixed = fixed.uppercased()
            let roleChar = upperFixed[upperFixed.index(upperFixed.startIndex, offsetBy: 8)]
            guard
                let role = HandshakeRole(rawValue: String(roleChar)),
                let capabilities = Int(String(upperFixed.dropFirst(9).prefix(1)), radix: 16),
                let encodedLength = Int(String(upperFixed.dropFirst(22).prefix(2)), radix: 16)
            else { return nil }

            let encodedSSID = String(body.dropFirst(24))
            guard encodedSSID.utf8.count == encodedLength else { return nil }
            let hasLAN = capabilities & 0x1 != 0
            let hasBLE = capabilities & 0x2 != 0
            let hasSSID = capabilities & 0x4 != 0
            let ipHex = String(upperFixed.dropFirst(10).prefix(8))
            let portHex = String(upperFixed.dropFirst(18).prefix(4))
            let ip = hasLAN ? LocalIPAddress.hexToIPv4(ipHex) : nil
            let port = hasLAN ? UInt16(portHex, radix: 16) : nil
            let decodedSSID = hasSSID ? decodeSSID(encodedSSID) : nil
            guard !hasLAN || (ip != nil && port != nil && port != 0) else { return nil }
            guard !hasSSID || decodedSSID != nil else { return nil }

            return HandshakePayload(
                sessionCode: String(upperFixed.prefix(8)),
                role: role,
                syncCounter: 0,
                hostIPv4: ip,
                hostPort: port,
                ssid: decodedSSID,
                ssidFingerprint: decodedSSID.flatMap { WiFiNetworkIdentity.fingerprint(for: $0) },
                supportsBLE: hasBLE
            )
        }

        let text = original.uppercased()
        if text.hasPrefix("OFT3") {
            let body = String(text.dropFirst(4))
            guard body.count >= 28 else { return nil }
            let roleChar = body[body.index(body.startIndex, offsetBy: 8)]
            guard
                let role = HandshakeRole(rawValue: String(roleChar)),
                let capabilities = Int(String(body.dropFirst(9).prefix(1)), radix: 16)
            else { return nil }

            let hasLAN = capabilities & 0x1 != 0
            let hasBLE = capabilities & 0x2 != 0
            let hasSSID = capabilities & 0x4 != 0
            let ipHex = String(body.dropFirst(10).prefix(8))
            let portHex = String(body.dropFirst(18).prefix(4))
            let ssid = String(body.dropFirst(22).prefix(6))
            let ip = hasLAN ? LocalIPAddress.hexToIPv4(ipHex) : nil
            let port = hasLAN ? UInt16(portHex, radix: 16) : nil
            guard !hasLAN || (ip != nil && port != nil && port != 0) else { return nil }
            guard !hasSSID || normalizedSSIDFingerprint(ssid) != nil else { return nil }

            return HandshakePayload(
                sessionCode: String(body.prefix(8)),
                role: role,
                syncCounter: 0,
                hostIPv4: ip,
                hostPort: port,
                ssidFingerprint: hasSSID ? ssid : nil,
                supportsBLE: hasBLE
            )
        }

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

    private static func normalizedSSIDFingerprint(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.uppercased()
        let allowed = CharacterSet(charactersIn: "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        guard normalized.count == 6,
              normalized.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return normalized
    }

    static func encodeSSID(_ ssid: String) -> String {
        Data(ssid.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decodeSSID(_ encoded: String) -> String? {
        let base64 = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padded = base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: padded),
              let value = String(data: data, encoding: .utf8) else { return nil }
        return WiFiNetworkIdentity.normalizedSSID(value)
    }
}
