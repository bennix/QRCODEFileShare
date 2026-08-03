import Darwin
import Foundation

enum LocalIPAddress {
    private struct InterfaceIPv4 {
        let name: String
        let address: String
        let netmask: String
    }

    /// Best-effort Wi‑Fi / Ethernet IPv4 for LAN handshake QR.
    static func primaryIPv4() -> String? {
        let candidates = lanInterfaces()
        let preferred = ["en0", "en1", "en2", "bridge100"]

        for name in preferred {
            if let match = candidates.first(where: { $0.name == name }) {
                return match.address
            }
        }
        return candidates.first?.address
    }

    /// True only when the remote address belongs to one of this device's active
    /// Wi-Fi/Ethernet IPv4 subnets. Cellular and peer-to-peer interfaces are excluded.
    static func isOnLocalLANSubnet(_ remoteIPv4: String) -> Bool {
        lanInterfaces().contains {
            isSameSubnet(local: $0.address, remote: remoteIPv4, netmask: $0.netmask)
        }
    }

    static func isSameSubnet(local: String, remote: String, netmask: String) -> Bool {
        guard
            let localValue = ipv4Value(local),
            let remoteValue = ipv4Value(remote),
            let maskValue = ipv4Value(netmask),
            maskValue != 0
        else { return false }

        return (localValue & maskValue) == (remoteValue & maskValue)
    }

    private static func lanInterfaces() -> [InterfaceIPv4] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var candidates: [InterfaceIPv4] = []

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let iface = ptr {
            defer { ptr = iface.pointee.ifa_next }
            let flags = Int32(iface.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            guard isUp, !isLoopback, let addr = iface.pointee.ifa_addr else { continue }
            guard addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: iface.pointee.ifa_name)
            guard isLANInterface(name), let netmask = iface.pointee.ifa_netmask else { continue }

            guard let ip = numericIPv4(addr), let mask = numericIPv4(netmask) else { continue }
            if !ip.hasPrefix("127.") {
                candidates.append(InterfaceIPv4(name: name, address: ip, netmask: mask))
            }
        }
        return candidates
    }

    private static func isLANInterface(_ name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("bridge")
    }

    private static func numericIPv4(_ address: UnsafePointer<sockaddr>) -> String? {
        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(
            address,
            socklen_t(MemoryLayout<sockaddr_in>.size),
            &hostname,
            socklen_t(hostname.count),
            nil,
            0,
            NI_NUMERICHOST
        ) == 0 else { return nil }
        return String(cString: hostname)
    }

    private static func ipv4Value(_ ip: String) -> UInt32? {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard let byte = UInt8(part) else { return nil }
            value = (value << 8) | UInt32(byte)
        }
        return value
    }

    static func ipv4ToHex(_ ip: String) -> String? {
        let parts = ip.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4 else { return nil }
        return parts.map { String(format: "%02X", $0) }.joined()
    }

    static func hexToIPv4(_ hex: String) -> String? {
        guard hex.count == 8, let value = UInt32(hex, radix: 16) else { return nil }
        let b1 = (value >> 24) & 0xFF
        let b2 = (value >> 16) & 0xFF
        let b3 = (value >> 8) & 0xFF
        let b4 = value & 0xFF
        return "\(b1).\(b2).\(b3).\(b4)"
    }
}
