import Foundation
import Network
#if os(iOS)
import NetworkExtension
#endif

/// Which network the device is on, as far as the app can tell without special entitlements.
///
/// Used to remember a different source per network (see `PinnedSources`): a lower quality on a phone hotspot, a
/// better one at home. The key is stable between launches; the name is only for display.
struct NetworkIdentity: Equatable, Sendable {
    enum Kind: String, Sendable { case wifi, hotspot, cellular, wired, other }

    let key: String
    let name: String
    let kind: Kind

    static let unknown = NetworkIdentity(key: "other", name: "Unknown network", kind: .other)

    /// What the path monitor can see on its own thread.
    struct Fingerprint: Sendable {
        var kind: Kind
        var gateway: String?
    }

    static func fingerprint(of path: Network.NWPath) -> Fingerprint {
        guard path.status == .satisfied else { return Fingerprint(kind: .other, gateway: nil) }
        let gateway = path.gateways.compactMap { endpoint -> String? in
            if case .hostPort(let host, _) = endpoint {
                // Drops the interface suffix ("fe80::1%en0" -> "fe80::1") so the key doesn't depend on it.
                return "\(host)".split(separator: "%").first.map(String.init)
            }
            return nil
        }.first
        if path.usesInterfaceType(.wifi) {
            // A phone's Personal Hotspot is reported as an expensive Wi-Fi link.
            return Fingerprint(kind: path.isExpensive ? .hotspot : .wifi, gateway: gateway)
        }
        if path.usesInterfaceType(.cellular) { return Fingerprint(kind: .cellular, gateway: nil) }
        if path.usesInterfaceType(.wiredEthernet) { return Fingerprint(kind: .wired, gateway: gateway) }
        return Fingerprint(kind: .other, gateway: gateway)
    }

    static func make(_ f: Fingerprint, ssid: String?) -> NetworkIdentity {
        switch f.kind {
        case .cellular:
            return NetworkIdentity(key: "cellular", name: "Cellular", kind: .cellular)
        case .hotspot:
            // Several hotspots look alike (same gateway), so they share one key unless the name is known.
            if let ssid { return NetworkIdentity(key: "ssid:\(ssid)", name: ssid, kind: .hotspot) }
            return NetworkIdentity(key: "hotspot", name: "Personal Hotspot", kind: .hotspot)
        case .wifi:
            if let ssid { return NetworkIdentity(key: "ssid:\(ssid)", name: ssid, kind: .wifi) }
            if let g = f.gateway { return NetworkIdentity(key: "wifi:\(g)", name: "Wi-Fi (\(g))", kind: .wifi) }
            return NetworkIdentity(key: "wifi", name: "Wi-Fi", kind: .wifi)
        case .wired:
            if let g = f.gateway { return NetworkIdentity(key: "wired:\(g)", name: "Ethernet (\(g))", kind: .wired) }
            return NetworkIdentity(key: "wired", name: "Ethernet", kind: .wired)
        case .other:
            return .unknown
        }
    }

    /// The Wi-Fi name, or nil when the system won't give it (no entitlement, no location access, or not on Wi-Fi).
    static func currentSSID() async -> String? {
        #if os(iOS)
        guard let net = await NEHotspotNetwork.fetchCurrent() else { return nil }
        let name = net.ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
        #else
        // A Mac cannot read the Wi-Fi name without location access; the gateway address identifies the network instead.
        return nil
        #endif
    }
}

/// Names the user gave to networks (the automatic ones read like "Wi-Fi (192.168.1.1)"), stored by network key.
/// Kept as one JSON string so Settings can watch it with `@AppStorage`.
enum NetworkNames {
    static let storageKey = "network.names"

    static func all() -> [String: String] {
        guard let raw = UserDefaults.standard.string(forKey: storageKey),
              let data = raw.data(using: .utf8),
              let d = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return d
    }

    static func name(for network: NetworkIdentity) -> String {
        all()[network.key] ?? network.name
    }

    static func name(forKey k: String) -> String? { all()[k] }

    static func set(_ name: String?, forKey k: String) {
        var d = all()
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { d[k] = nil } else { d[k] = trimmed }
        guard let data = try? JSONEncoder().encode(d), let out = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(out, forKey: storageKey)
    }
}

/// The "Remember per network" switch (Settings -> Playback). On by default. Read from UserDefaults so non-view code,
/// like the pins and the quality filter, sees the same answer as the Settings toggle that writes it.
enum PerNetwork {
    static let key = "pinned.perNetwork"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}
