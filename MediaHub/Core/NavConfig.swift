import SwiftUI
import Observation

/// Which four destinations sit in the tab bar, and in what order. Device-local, like the sidebar style: it is stored
/// under `ui.navTabs` but is not on Pear.pair's list of shared settings, so another device keeps its own bar.
/// (It is part of a settings backup.)
///
/// The default is the bar the app always had: Home, Explore, Library, Settings. Search is not one of the four: it
/// stays on the right as the system search tab.
@MainActor @Observable
final class NavConfig {
    static let shared = NavConfig()

    static let storageKey = "ui.navTabs"
    static let slotCount = 4
    /// Everything a slot can hold.
    static let pool: [AppTab] = [.home, .explore, .library, .live, .downloads, .settings]
    static let defaultSlots: [AppTab] = [.home, .explore, .library, .settings]

    /// Always exactly `slotCount` different destinations from `pool`.
    private(set) var slots: [AppTab]

    private init() { slots = Self.read() }

    func slot(_ index: Int) -> AppTab {
        slots.indices.contains(index) ? slots[index] : Self.defaultSlots[min(max(index, 0), Self.defaultSlots.count - 1)]
    }

    func contains(_ tab: AppTab) -> Bool { slots.contains(tab) }

    /// The wide layout's rows: Search, then the four in the user's order. Settings is added when it isn't one of
    /// the four, so it can always be reached.
    var sidebarOrder: [AppTab] {
        [.search] + slots + (slots.contains(.settings) ? [] : [.settings])
    }

    func set(_ new: [AppTab]) {
        let clean = Self.sanitize(new)
        guard clean != slots else { return }
        slots = clean
        UserDefaults.standard.set(clean.map(\.rawValue), forKey: Self.storageKey)
    }

    func reset() { set(Self.defaultSlots) }

    /// Re-reads storage (after a settings import).
    func reload() { slots = Self.read() }

    private static func read() -> [AppTab] {
        let saved = UserDefaults.standard.stringArray(forKey: storageKey) ?? []
        return sanitize(saved.compactMap { AppTab(rawValue: $0) })
    }

    /// Drops anything that can't sit in a slot and repeats, then fills any gap from the default bar and the rest of
    /// the pool, so a stale or hand-edited value can never leave the bar short or with a doubled tab.
    private static func sanitize(_ input: [AppTab]) -> [AppTab] {
        var out: [AppTab] = []
        for t in input where pool.contains(t) && !out.contains(t) && out.count < slotCount { out.append(t) }
        for t in defaultSlots + pool where out.count < slotCount && !out.contains(t) { out.append(t) }
        return out
    }
}

/// The page behind a tab, used by the phone's tab bar and the wide layout's sidebar alike.
struct TabPage: View {
    let tab: AppTab

    var body: some View {
        switch tab {
        case .home: HomeView()
        case .explore: ExploreView()
        case .library: LibraryView()
        case .settings: SettingsView()
        case .search: SearchView()
        case .live: LiveView()
        case .downloads: DownloadsTab()
        }
    }
}

/// Downloads as a tab of its own: the same page Library and the profile sheet push, with its own navigation stack.
struct DownloadsTab: View {
    @Environment(ShellNav.self) private var shellNav

    var body: some View {
        NavigationStack(path: shellNav.binding(for: .downloads)) {
            DownloadsView()
                .shellDestinations()
                .profileToolbar()
        }
    }
}
