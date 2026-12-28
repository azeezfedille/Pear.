import Foundation
import Network
import Observation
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

enum NetworkCategory: String, Codable, CaseIterable, Identifiable {
    case home, work, travel, hotspot, other
    var id: Self { self }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .work: "briefcase.fill"
        case .travel: "suitcase.fill"
        case .hotspot: "personalhotspot"
        case .other: "wifi"
        }
    }
}

/// A network the user named. `key` is what pins and the quality filter are saved under.
struct SavedNetwork: Codable, Identifiable, Equatable {
    let key: String
    var name: String
    var category: NetworkCategory
    var id: String { key }
}

/// The user's networks, and which one they picked for each detected connection. iOS gives no reliable way to tell
/// two routers with the same address apart, so the pick is the user's and is remembered until they change it.
@MainActor @Observable
final class SavedNetworks {
    static let shared = SavedNetworks()
    private(set) var networks: [SavedNetwork] = []
    /// Detected network key -> saved network key.
    private var choices: [String: String] = [:]

    private init() { reload() }

    func reload() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "network.saved") {
            networks = (try? JSONDecoder().decode([SavedNetwork].self, from: data)) ?? []
        } else {
            // Names given before networks had categories were one JSON string: key -> name.
            let old = d.string(forKey: "network.names")?.data(using: .utf8)
                .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            networks = old.map { SavedNetwork(key: $0.key, name: $0.value, category: .other) }
        }
        choices = d.data(forKey: "network.choices")
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    /// Cellular and offline are never ambiguous, so there is nothing to pick there.
    static func canChoose(_ n: NetworkIdentity) -> Bool { n.kind == .wifi || n.kind == .hotspot || n.kind == .wired }

    func network(for key: String) -> SavedNetwork? { networks.first { $0.key == key } }

    /// The identity the rest of the app uses: the user's pick, else a saved network with the detected key.
    func resolve(_ detected: NetworkIdentity) -> NetworkIdentity {
        let picked = Self.canChoose(detected) ? choices[detected.key].flatMap { network(for: $0) } : nil
        guard let n = picked ?? network(for: detected.key) else { return detected }
        return NetworkIdentity(key: n.key, name: n.name, kind: detected.kind)
    }

    func choose(_ key: String?, for detected: NetworkIdentity) {
        guard Self.canChoose(detected) else { return }
        choices[detected.key] = key
        persist()
    }

    /// Edits the network with `key`, or adds one when `key` is nil. A new network takes over the detected key if it
    /// is still free, so whatever was already saved on this connection stays with it.
    func save(key: String?, name: String, category: NetworkCategory, detected: NetworkIdentity) {
        let k = key ?? (network(for: detected.key) == nil ? detected.key : "net:\(UUID().uuidString)")
        let entry = SavedNetwork(key: k, name: name, category: category)
        if let i = networks.firstIndex(where: { $0.key == k }) { networks[i] = entry } else { networks.append(entry) }
        if key == nil, Self.canChoose(detected) { choices[detected.key] = k }
        persist()
    }

    func remove(_ key: String) {
        networks.removeAll { $0.key == key }
        choices = choices.filter { $0.value != key }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(networks), forKey: "network.saved")
        UserDefaults.standard.set(try? JSONEncoder().encode(choices), forKey: "network.choices")
    }
}

/// The "Remember per network" switch (Settings -> Playback). On by default. Read from UserDefaults so non-view code,
/// like the pins and the quality filter, sees the same answer as the Settings toggle that writes it.
enum PerNetwork {
    static let key = "pinned.perNetwork"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}
