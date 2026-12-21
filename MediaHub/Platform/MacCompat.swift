#if os(macOS)
import SwiftUI
import AppKit
import WebKit
import IOKit.pwr_mgt

// Native macOS build of Pear.
//
// The app is written against UIKit names in a handful of places (UIImage, UIColor, UIPasteboard, ...) and uses a few
// SwiftUI modifiers that only exist on iOS. This file gives those names a macOS meaning, so the shared code keeps
// compiling unchanged for both targets. Anything with real behaviour (pointer, keyboard, volume) is in MacInput.swift.

// MARK: - Images and colours

typealias UIImage = NSImage
typealias UIColor = NSColor

extension NSImage {
    convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, size: .zero)
    }

    var cgImage: CGImage? {
        self.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

extension Image {
    init(uiImage: NSImage) { self.init(nsImage: uiImage) }
}

extension Color {
    init(uiColor: NSColor) { self.init(nsColor: uiColor) }
}

extension NSColor {
    /// iOS's page background: pure black in dark appearance, white in light.
    static var systemBackground: NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.black : NSColor.white }
    }
}

// MARK: - UIKit objects the shared code talks to

/// Key names the player's shortcut settings store. Same strings as UIKit, so a Pear.pair backup moves between devices.
enum UIKeyCommand {
    static let inputUpArrow = "UIKeyInputUpArrow"
    static let inputDownArrow = "UIKeyInputDownArrow"
    static let inputLeftArrow = "UIKeyInputLeftArrow"
    static let inputRightArrow = "UIKeyInputRightArrow"
    static let inputEscape = "UIKeyInputEscape"
    static let inputPageUp = "UIKeyInputPageUp"
    static let inputPageDown = "UIKeyInputPageDown"
    static let inputHome = "UIKeyInputHome"
    static let inputEnd = "UIKeyInputEnd"
}

final class UIPasteboard {
    static let general = UIPasteboard()

    struct OptionsKey: Hashable {
        let rawValue: String
        static let expirationDate = OptionsKey(rawValue: "expirationDate")
        static let localOnly = OptionsKey(rawValue: "localOnly")
    }

    var string: String? {
        get { NSPasteboard.general.string(forType: .string) }
        set {
            NSPasteboard.general.clearContents()
            if let newValue { NSPasteboard.general.setString(newValue, forType: .string) }
        }
    }

    func setItems(_ items: [[String: Any]], options: [OptionsKey: Any] = [:]) {
        NSPasteboard.general.clearContents()
        for item in items {
            for (type, value) in item {
                if let text = value as? String {
                    NSPasteboard.general.setString(text, forType: NSPasteboard.PasteboardType(type))
                }
            }
        }
    }
}

class UIResponder: NSObject {
    @objc func resignFirstResponder() -> Bool { false }
}

struct UIBackgroundTaskIdentifier: Equatable, Hashable {
    var rawValue: Int
    static let invalid = UIBackgroundTaskIdentifier(rawValue: 0)
}

/// What the app asks of `UIApplication`, with a Mac meaning. A Mac app is not suspended in the background the way an
/// iPhone app is, so background tasks have nothing to extend.
final class UIApplication: NSObject {
    static let shared = UIApplication()
    static let didReceiveMemoryWarningNotification = Notification.Name("pear.macMemoryPressure")

    private var sleepAssertion: IOPMAssertionID = 0
    private var memorySource: DispatchSourceMemoryPressure?

    override init() {
        super.init()
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.critical], queue: .main)
        source.setEventHandler {
            NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        }
        source.resume()
        memorySource = source
    }

    /// True keeps the display awake (while a video plays).
    var isIdleTimerDisabled: Bool = false {
        didSet {
            guard isIdleTimerDisabled != oldValue else { return }
            if isIdleTimerDisabled {
                guard sleepAssertion == 0 else { return }
                var id: IOPMAssertionID = 0
                let result = IOPMAssertionCreateWithName(kIOPMAssertionTypeNoDisplaySleep as CFString,
                                                         IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                         "Pear. is playing a video" as CFString,
                                                         &id)
                if result == kIOReturnSuccess { sleepAssertion = id }
            } else if sleepAssertion != 0 {
                IOPMAssertionRelease(sleepAssertion)
                sleepAssertion = 0
            }
        }
    }

    @discardableResult
    func sendAction(_ action: Selector, to target: Any?, from sender: Any?, for event: Any?) -> Bool {
        if action == #selector(UIResponder.resignFirstResponder) {
            NSApp.keyWindow?.makeFirstResponder(nil)
            return true
        }
        return NSApp.sendAction(action, to: target, from: sender)
    }

    func beginBackgroundTask(withName name: String?, expirationHandler: (() -> Void)? = nil) -> UIBackgroundTaskIdentifier {
        .invalid
    }

    func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) {}
}

final class UIDevice {
    static let current = UIDevice()
    static let orientationDidChangeNotification = Notification.Name("pear.macOrientationDidChange")

    enum Idiom { case phone, pad, mac }

    /// The Mac always gets the wide (iPad) layout.
    var userInterfaceIdiom: Idiom { .pad }
    var name: String { Host.current().localizedName ?? ProcessInfo.processInfo.hostName }
}

/// iOS rotation masks. A Mac window has no orientation, so these only carry the player's "I am open" signal.
struct UIInterfaceOrientationMask: OptionSet, Equatable {
    let rawValue: Int
    static let portrait = UIInterfaceOrientationMask(rawValue: 1)
    static let landscape = UIInterfaceOrientationMask(rawValue: 2)
    static let allButUpsideDown = UIInterfaceOrientationMask(rawValue: 3)
    static let all = UIInterfaceOrientationMask(rawValue: 3)
}

// MARK: - SwiftUI modifiers that exist only on iOS

enum PearAutocapitalization { case never, words, sentences, characters }
enum PearNavigationTitleMode { case automatic, inline, large }

/// UIKit's keyboard types. A Mac has one keyboard, so they are accepted and ignored.
enum UIKeyboardType { case `default`, URL, emailAddress, numberPad, decimalPad, asciiCapable, webSearch }

struct HoverEffect {
    static let automatic = HoverEffect()
    static let highlight = HoverEffect()
    static let lift = HoverEffect()
}

extension View {
    func textInputAutocapitalization(_ value: PearAutocapitalization?) -> some View { self }
    func keyboardType(_ type: UIKeyboardType) -> some View { self }
    func navigationBarTitleDisplayMode(_ mode: PearNavigationTitleMode) -> some View { self }
    func statusBarHidden(_ hidden: Bool = true) -> some View { self }
    func persistentSystemOverlays(_ visibility: Visibility) -> some View { self }
    func hoverEffect(_ effect: HoverEffect = .automatic) -> some View { self }
}

extension ToolbarItemPlacement {
    static var topBarLeading: ToolbarItemPlacement { .navigation }
    static var topBarTrailing: ToolbarItemPlacement { .primaryAction }
}

extension ListStyle where Self == InsetListStyle {
    static var insetGrouped: InsetListStyle { .inset }
}

// MARK: - Full-screen covers

/// iOS shows `fullScreenCover` over the whole screen. A Mac has no such presentation, so covers are drawn by
/// `CoverHost` over the whole window instead (see MediaHubApp): the player and the setup flow fill the window,
/// sidebar included, and sheets keep using the system's own sheets.
@MainActor @Observable
final class CoverCenter {
    static let shared = CoverCenter()

    struct Entry: Identifiable {
        let id: UUID
        let view: AnyView
        let dismiss: () -> Void
    }

    private(set) var entries: [Entry] = []

    func present(_ id: UUID, view: AnyView, dismiss: @escaping () -> Void) {
        let entry = Entry(id: id, view: view, dismiss: dismiss)
        if let i = entries.firstIndex(where: { $0.id == id }) { entries[i] = entry } else { entries.append(entry) }
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }
}

private struct CoverDismissKey: EnvironmentKey { static let defaultValue: () -> Void = {} }

extension EnvironmentValues {
    /// Closes the cover the view is shown in. The Mac's in-window covers have no system dismiss, so views that need
    /// a close button (the trailer browser) call this.
    var coverDismiss: () -> Void {
        get { self[CoverDismissKey.self] }
        set { self[CoverDismissKey.self] = newValue }
    }
}

struct CoverHost: View {
    @State private var center = CoverCenter.shared

    var body: some View {
        ZStack {
            ForEach(center.entries) { entry in
                ZStack {
                    Color.black
                    entry.view
                }
                .environment(\.coverDismiss, entry.dismiss)
                .ignoresSafeArea()
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: center.entries.map(\.id))
        .allowsHitTesting(!center.entries.isEmpty)
    }
}

private struct ItemCover<Item: Identifiable, Cover: View>: ViewModifier {
    @Binding var item: Item?
    let onDismiss: (() -> Void)?
    let cover: (Item) -> Cover
    @State private var token = UUID()
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .onChange(of: item?.id, initial: true) { _, _ in sync() }
            .onDisappear { CoverCenter.shared.remove(token) }
    }

    private func sync() {
        if let current = item {
            shown = true
            CoverCenter.shared.present(token, view: AnyView(cover(current)), dismiss: { item = nil })
        } else {
            CoverCenter.shared.remove(token)
            if shown {
                shown = false
                onDismiss?()
            }
        }
    }
}

private struct FlagCover<Cover: View>: ViewModifier {
    @Binding var isPresented: Bool
    let onDismiss: (() -> Void)?
    let cover: () -> Cover
    @State private var token = UUID()
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, _ in sync() }
            .onDisappear { CoverCenter.shared.remove(token) }
    }

    private func sync() {
        if isPresented {
            shown = true
            CoverCenter.shared.present(token, view: AnyView(cover()), dismiss: { isPresented = false })
        } else {
            CoverCenter.shared.remove(token)
            if shown {
                shown = false
                onDismiss?()
            }
        }
    }
}

extension View {
    func fullScreenCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        modifier(ItemCover(item: item, onDismiss: onDismiss, cover: content))
    }

    func fullScreenCover<Content: View>(
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        modifier(FlagCover(isPresented: isPresented, onDismiss: onDismiss, cover: content))
    }
}

// MARK: - In-app web page (trailers)

struct PearWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero)
        web.load(URLRequest(url: url))
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {}
}
#endif
