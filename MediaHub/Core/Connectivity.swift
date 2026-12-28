import Foundation
import Network
import Observation
import os

/// Network state readable from any thread without hopping to the main actor (image loading, cache decisions).
/// Written by `Connectivity`'s path monitor, so there is still only one NWPathMonitor in the app.
enum NetworkConditions {
    struct Snapshot: Sendable, Equatable {
        var online = true
        var expensive = false       // cellular or personal hotspot
        var constrained = false     // Low Data Mode
    }

    private static let lock = OSAllocatedUnfairLock(initialState: Snapshot())
    static var current: Snapshot { lock.withLock { $0 } }
    fileprivate static func set(_ s: Snapshot) { lock.withLock { $0 = s } }

    /// Optional, bandwidth- or battery-hungry extras (rotated high-res artwork) are only worth it on an unrestricted
    /// connection with no power pressure.
    static var upgradesAllowed: Bool {
        let n = current, p = ProcessInfo.processInfo
        return n.online && !n.expensive && !n.constrained
            && !p.isLowPowerModeEnabled && p.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }
}

/// Always-on reachability for the offline start and the downloader.
/// `isOnline` is nil until the first path update arrives (a few ms after launch).
@MainActor @Observable
final class Connectivity {
    static let shared = Connectivity()
    private(set) var isOnline: Bool?
    /// Which network the device is on right now (see `NetworkIdentity`). Observable, so views that depend on
    /// per-network settings refresh when the user moves between Wi-Fi, a hotspot and cellular.
    var network: NetworkIdentity { SavedNetworks.shared.resolve(detected) }
    /// The connection as the system reports it, before the user's choice of saved network.
    private(set) var detected = NetworkIdentity.unknown
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let queue = DispatchQueue(label: "connectivity", qos: .utility)

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            NetworkConditions.set(.init(online: online, expensive: path.isExpensive, constrained: path.isConstrained))
            let fingerprint = NetworkIdentity.fingerprint(of: path)
            Task { @MainActor in
                self?.isOnline = online
                await self?.updateNetwork(fingerprint)
            }
        }
        monitor.start(queue: queue)
    }

    /// Resolves the Wi-Fi name when the system allows it, then publishes the identity. The name needs the Wi-Fi
    /// Information entitlement and location access, which unsigned / sideloaded builds don't have; without them
    /// the identity falls back to the router's address, so per-network settings still tell networks apart.
    private func updateNetwork(_ fingerprint: NetworkIdentity.Fingerprint) async {
        let hasWiFi = fingerprint.kind == .wifi || fingerprint.kind == .hotspot
        let ssid = hasWiFi ? await NetworkIdentity.currentSSID() : nil
        let next = NetworkIdentity.make(fingerprint, ssid: ssid)
        if next != detected { detected = next }
    }

    /// Waits (max ~1.5 s) for the first path so a fresh launch doesn't read "offline" by mistake.
    func ready() async -> Bool {
        var waited = 0
        while isOnline == nil && waited < 15 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
        return isOnline ?? true
    }
}
