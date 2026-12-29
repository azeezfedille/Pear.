import Foundation
import Observation

/// One pinned source per show. A source is identified by add-on + its display name
/// (e.g. "PenguPlay 1080p"), because stream URLs change per episode.
struct Pin: Codable { let addonID: String; let signature: String }

/// Pins are remembered per network as well: on a phone hotspot a show can be pinned to a lighter source, and at home
/// to a better one. A show's pin for the network you are on wins; a pin made before this existed, or while
/// "Remember per network" is off, applies everywhere the network has no pin of its own.
@MainActor @Observable
final class PinnedSources {
    /// Pins that apply on every network.
    private var pins: [String: Pin] = [:]
    /// network key -> show -> pin.
    private var networkPins: [String: [String: Pin]] = [:]
    private let key = "pinned.sources"
    private let networkKey = "pinned.sources.network"

    init() { reload() }

    func reload() {
        let d = UserDefaults.standard
        pins = d.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Pin].self, from: $0) } ?? [:]
        networkPins = d.data(forKey: networkKey)
            .flatMap { try? JSONDecoder().decode([String: [String: Pin]].self, from: $0) } ?? [:]
    }

    /// Off means pins are shared by every network, as before.
    var perNetwork: Bool { PerNetwork.enabled }

    /// The network the device is on now. Reading it from `Connectivity` (observable) makes a view that asks for a pin
    /// refresh by itself when the network changes.
    var currentNetwork: NetworkIdentity { Connectivity.shared.network }

    func pin(for show: String) -> Pin? {
        if perNetwork, let p = networkPins[currentNetwork.key]?[show] { return p }
        return pins[show]
    }

    /// True when the pin that applies right now was made for this network specifically.
    func isNetworkPin(for show: String) -> Bool {
        perNetwork && networkPins[currentNetwork.key]?[show] != nil
    }

    func set(_ p: Pin, for show: String) {
        if perNetwork, currentNetwork.kind != .other {
            networkPins[currentNetwork.key, default: [:]][show] = p
            saveNetwork()
        } else {
            pins[show] = p
            save()
        }
    }

    /// Unpins on the network you are on. A pin made for this network goes first; if the show only has a general pin,
    /// that one is removed (it is the one being shown).
    func remove(for show: String) {
        if perNetwork, networkPins[currentNetwork.key]?[show] != nil {
            networkPins[currentNetwork.key]?[show] = nil
            if networkPins[currentNetwork.key]?.isEmpty == true { networkPins[currentNetwork.key] = nil }
            saveNetwork()
        } else {
            pins[show] = nil
            save()
        }
    }

    // MARK: Last played

    private var lastSources: [String: Pin] {
        UserDefaults.standard.data(forKey: "sources.last").flatMap { try? JSONDecoder().decode([String: Pin].self, from: $0) } ?? [:]
    }

    /// The source a show was last played with.
    func last(for show: String) -> Pin? { lastSources[show] }

    func remember(_ p: Pin, for show: String) {
        var all = lastSources
        all[show] = p
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: "sources.last")
    }

    // MARK: Per-network overview (Settings)

    /// Networks that have at least one pin, with how many.
    var networksWithPins: [(key: String, count: Int)] {
        networkPins.filter { !$0.value.isEmpty }
            .map { (key: $0.key, count: $0.value.count) }
            .sorted { $0.key < $1.key }
    }

    func clearPins(forNetwork k: String) {
        networkPins[k] = nil
        saveNetwork()
    }

    func clearAllNetworkPins() {
        networkPins = [:]
        saveNetwork()
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(pins), forKey: key) }
    private func saveNetwork() { UserDefaults.standard.set(try? JSONEncoder().encode(networkPins), forKey: networkKey) }
}

extension StreamItem {
    var signature: String { (name ?? title ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}
