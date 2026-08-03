import CoreLocation
import CryptoKit
import Foundation

#if os(macOS)
import CoreWLAN
#elseif os(iOS)
import NetworkExtension
#endif

/// Reads and normalizes the current Wi-Fi network identity used by OFT4.
@MainActor
enum WiFiNetworkIdentity {
    private static let authorization = WiFiLocationAuthorization()

    static func currentSSID() async -> String? {
        guard await authorization.ensureAuthorized() else { return nil }

#if os(macOS)
        guard let ssid = CWWiFiClient.shared().interface()?.ssid() else { return nil }
        return normalizedSSID(ssid)
#elseif os(iOS)
        let ssid = await withCheckedContinuation { continuation in
            NEHotspotNetwork.fetchCurrent { network in
                continuation.resume(returning: network?.ssid)
            }
        }
        return ssid.flatMap(normalizedSSID)
#else
        return nil
#endif
    }

    static func currentFingerprint() async -> String? {
        guard let ssid = await currentSSID() else { return nil }
        return fingerprint(for: ssid)
    }

    nonisolated static func normalizedSSID(_ ssid: String) -> String? {
        let normalized = ssid.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .controlCharacters)
        guard !normalized.isEmpty, Data(normalized.utf8).count <= 32 else { return nil }
        return normalized
    }

    nonisolated static func fingerprint(for ssid: String) -> String? {
        let normalized = ssid.precomposedStringWithCanonicalMapping
        guard !normalized.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data(normalized.utf8))
        let value = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let modulus = UInt32(36 * 36 * 36 * 36 * 36 * 36)
        let encoded = String(value % modulus, radix: 36, uppercase: true)
        return String(repeating: "0", count: max(0, 6 - encoded.count)) + encoded
    }
}

@MainActor
private final class WiFiLocationAuthorization: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiters: [CheckedContinuation<Bool, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
    }

    func ensureAuthorized() async -> Bool {
#if os(macOS)
        switch manager.authorizationStatus {
        case .authorizedAlways:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await requestAuthorization()
        @unknown default:
            return false
        }
#else
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                waiters.append(continuation)
                if waiters.count == 1 {
                    manager.requestWhenInUseAuthorization()
                }
            }
        @unknown default:
            return false
        }
#endif
    }

    private func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
            if waiters.count == 1 {
                manager.requestWhenInUseAuthorization()
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined else { return }
#if os(macOS)
        let allowed = manager.authorizationStatus == .authorizedAlways
#else
        let allowed = manager.authorizationStatus == .authorizedAlways
            || manager.authorizationStatus == .authorizedWhenInUse
#endif
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume(returning: allowed) }
    }
}
