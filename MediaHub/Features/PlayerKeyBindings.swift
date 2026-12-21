import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Keys

/// One key press: a character or a named key (arrows, space), with or without Shift.
struct KeyStroke: Codable, Hashable {
    /// What `UIKeyCommand` takes as its input: a lowercase character, or one of its `inputXxx` names.
    let input: String
    let shift: Bool

    init(_ input: String, shift: Bool = false) {
        self.input = input
        self.shift = shift
    }

    /// How the key is written in Settings.
    var display: String {
        let name: String
        switch input {
        case " ": name = "Space"
        case UIKeyCommand.inputLeftArrow: name = "←"
        case UIKeyCommand.inputRightArrow: name = "→"
        case UIKeyCommand.inputUpArrow: name = "↑"
        case UIKeyCommand.inputDownArrow: name = "↓"
        case UIKeyCommand.inputPageUp: name = "Page Up"
        case UIKeyCommand.inputPageDown: name = "Page Down"
        case UIKeyCommand.inputHome: name = "Home"
        case UIKeyCommand.inputEnd: name = "End"
        case UIKeyCommand.inputEscape: name = "Esc"
        case "\r": name = "Return"
        case "\t": name = "Tab"
        default: name = input.uppercased()
        }
        return shift ? "Shift + \(name)" : name
    }
}

/// Everything the keyboard can do while a video is playing. Escape (close the player) is not in here: it always works.
enum PlayerShortcut: String, CaseIterable, Identifiable {
    case togglePlay, seekBack, seekForward, seekBackLong, seekForwardLong
    case volumeUp, volumeDown, mute, subtitles, nextEpisode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .togglePlay: "Play / pause"
        case .seekBack: "Back 10 seconds"
        case .seekForward: "Forward 10 seconds"
        case .seekBackLong: "Back 30 seconds"
        case .seekForwardLong: "Forward 30 seconds"
        case .volumeUp: "Volume up"
        case .volumeDown: "Volume down"
        case .mute: "Mute"
        case .subtitles: "Subtitles on / off"
        case .nextEpisode: "Next episode"
        }
    }

    var symbol: String {
        switch self {
        case .togglePlay: "playpause"
        case .seekBack: "gobackward.10"
        case .seekForward: "goforward.10"
        case .seekBackLong: "gobackward.30"
        case .seekForwardLong: "goforward.30"
        case .volumeUp: "speaker.plus"
        case .volumeDown: "speaker.minus"
        case .mute: "speaker.slash"
        case .subtitles: "captions.bubble"
        case .nextEpisode: "forward.end.fill"
        }
    }

    /// The keys the player has out of the box.
    var defaults: [KeyStroke] {
        switch self {
        case .togglePlay: [KeyStroke(" "), KeyStroke("k")]
        case .seekBack: [KeyStroke(UIKeyCommand.inputLeftArrow), KeyStroke("j")]
        case .seekForward: [KeyStroke(UIKeyCommand.inputRightArrow), KeyStroke("l")]
        case .seekBackLong: [KeyStroke(UIKeyCommand.inputLeftArrow, shift: true)]
        case .seekForwardLong: [KeyStroke(UIKeyCommand.inputRightArrow, shift: true)]
        case .volumeUp: [KeyStroke(UIKeyCommand.inputUpArrow)]
        case .volumeDown: [KeyStroke(UIKeyCommand.inputDownArrow)]
        case .mute: [KeyStroke("m")]
        case .subtitles: [KeyStroke("c")]
        case .nextEpisode: [KeyStroke("n", shift: true)]
        }
    }
}

// MARK: - Storage

/// The player's key bindings. Saved as one JSON string: shortcut -> its keys. A shortcut that isn't in it has its
/// default keys; one with an empty list is unbound on purpose.
enum PlayerKeyBindings {
    static let storageKey = "player.keybindings"
    /// Off hands every key back to the system (Escape still closes the player).
    static let enabledKey = "player.keysEnabled"

    static let escape = KeyStroke(UIKeyCommand.inputEscape)

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    private static func decode(_ raw: String) -> [String: [KeyStroke]] {
        guard let data = raw.data(using: .utf8),
              let d = try? JSONDecoder().decode([String: [KeyStroke]].self, from: data) else { return [:] }
        return d
    }

    private static func encode(_ d: [String: [KeyStroke]]) -> String {
        guard !d.isEmpty, let data = try? JSONEncoder().encode(d), let s = String(data: data, encoding: .utf8) else { return "" }
        return s
    }

    static func strokes(for shortcut: PlayerShortcut, in raw: String) -> [KeyStroke] {
        decode(raw)[shortcut.rawValue] ?? shortcut.defaults
    }

    static func isCustomised(_ shortcut: PlayerShortcut, in raw: String) -> Bool {
        guard let own = decode(raw)[shortcut.rawValue] else { return false }
        return own != shortcut.defaults
    }

    /// The saved string after `shortcut` gets exactly `strokes`. Back to the default list means no entry.
    static func setting(_ strokes: [KeyStroke], for shortcut: PlayerShortcut, in raw: String) -> String {
        var d = decode(raw)
        d[shortcut.rawValue] = strokes == shortcut.defaults ? nil : strokes
        return encode(d)
    }

    /// Gives `stroke` to `shortcut`. A key does one thing, so any other shortcut that had it loses it; those are
    /// returned so the screen can say so.
    static func assigning(_ stroke: KeyStroke, to shortcut: PlayerShortcut, in raw: String)
        -> (raw: String, displaced: [PlayerShortcut]) {
        var out = raw
        var displaced: [PlayerShortcut] = []
        for other in PlayerShortcut.allCases where other != shortcut {
            let current = strokes(for: other, in: out)
            if current.contains(stroke) {
                out = setting(current.filter { $0 != stroke }, for: other, in: out)
                displaced.append(other)
            }
        }
        var own = strokes(for: shortcut, in: out)
        if !own.contains(stroke) { own.append(stroke) }
        return (setting(own, for: shortcut, in: out), displaced)
    }

    /// Key -> what it does, for the player.
    static func lookup(in raw: String) -> [KeyStroke: PlayerShortcut] {
        guard isEnabled else { return [:] }
        var out: [KeyStroke: PlayerShortcut] = [:]
        for shortcut in PlayerShortcut.allCases {
            for stroke in strokes(for: shortcut, in: raw) where stroke != escape && out[stroke] == nil {
                out[stroke] = shortcut
            }
        }
        return out
    }

    static func currentLookup() -> [KeyStroke: PlayerShortcut] {
        lookup(in: UserDefaults.standard.string(forKey: storageKey) ?? "")
    }
}

// MARK: - Recording a key

#if canImport(UIKit)
/// An invisible view that takes the keyboard and reports the next key press. Needs a hardware keyboard.
struct KeyRecorder: UIViewRepresentable {
    var onStroke: (KeyStroke) -> Void
    var onCancel: () -> Void
    var onReject: (String) -> Void

    func makeUIView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.backgroundColor = .clear
        apply(to: view)
        return view
    }

    func updateUIView(_ uiView: RecorderView, context: Context) { apply(to: uiView) }

    private func apply(to view: RecorderView) {
        view.onStroke = onStroke
        view.onCancel = onCancel
        view.onReject = onReject
    }

    final class RecorderView: UIView {
        var onStroke: ((KeyStroke) -> Void)?
        var onCancel: (() -> Void)?
        var onReject: ((String) -> Void)?

        override var canBecomeFirstResponder: Bool { true }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var consumed = false
            for press in presses {
                guard let key = press.key else { continue }
                consumed = true
                handle(key)
            }
            if !consumed { super.pressesBegan(presses, with: event) }
        }

        private func handle(_ key: UIKey) {
            let code = key.keyCode.rawValue
            // Shift, Control, Option, Command and Caps Lock on their own are not keys to bind.
            if (0xE0...0xE7).contains(code) || key.keyCode == .keyboardCapsLock { return }
            if key.keyCode == .keyboardEscape { onCancel?(); return }
            let flags = key.modifierFlags
            if flags.contains(.command) || flags.contains(.control) || flags.contains(.alternate) {
                onReject?("Shortcuts can only use Shift, not ⌘, ⌃ or ⌥.")
                return
            }
            let input: String
            switch key.keyCode {
            case .keyboardLeftArrow: input = UIKeyCommand.inputLeftArrow
            case .keyboardRightArrow: input = UIKeyCommand.inputRightArrow
            case .keyboardUpArrow: input = UIKeyCommand.inputUpArrow
            case .keyboardDownArrow: input = UIKeyCommand.inputDownArrow
            case .keyboardPageUp: input = UIKeyCommand.inputPageUp
            case .keyboardPageDown: input = UIKeyCommand.inputPageDown
            case .keyboardHome: input = UIKeyCommand.inputHome
            case .keyboardEnd: input = UIKeyCommand.inputEnd
            case .keyboardSpacebar: input = " "
            case .keyboardReturnOrEnter: input = "\r"
            case .keyboardTab: input = "\t"
            default:
                let characters = key.charactersIgnoringModifiers
                guard characters.count == 1 else {
                    onReject?("That key can't be used for a shortcut.")
                    return
                }
                input = characters.lowercased()
            }
            onStroke?(KeyStroke(input, shift: flags.contains(.shift)))
        }
    }
}
#endif

// MARK: - Settings

/// Settings -> Playback -> Keyboard shortcuts.
struct PlayerKeybindingsSettingsView: View {
    @AppStorage(PlayerKeyBindings.storageKey) private var raw = ""
    @AppStorage(PlayerKeyBindings.enabledKey) private var enabled = true

    var body: some View {
        Form {
            Section {
                Toggle("Keyboard shortcuts", isOn: $enabled)
            } footer: {
                Text("Turn this off to give every key back to the system while a video plays. Esc always closes the player.")
            }

            if enabled {
                Section {
                    ForEach(PlayerShortcut.allCases) { shortcut in
                        NavigationLink {
                            PlayerShortcutEditor(shortcut: shortcut)
                        } label: {
                            HStack {
                                Label(shortcut.title, systemImage: shortcut.symbol)
                                Spacer()
                                Text(summary(shortcut))
                                    .font(.archivo(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                } header: {
                    Text("Player")
                } footer: {
                    Text("Tap a shortcut to change its keys, or to unbind it so the key is free for something else. A key does one thing: giving it to a shortcut takes it from the one that had it. Recording a key needs a hardware keyboard.")
                }

                Section {
                    Button("Reset all to default") { raw = "" }
                        .disabled(raw.isEmpty)
                }
            }
        }
        .navigationTitle("Keyboard shortcuts")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func summary(_ shortcut: PlayerShortcut) -> String {
        let keys = PlayerKeyBindings.strokes(for: shortcut, in: raw)
        return keys.isEmpty ? "Unbound" : keys.map(\.display).joined(separator: ", ")
    }
}

/// The keys of one shortcut: remove them, record new ones, or go back to the defaults.
private struct PlayerShortcutEditor: View {
    let shortcut: PlayerShortcut
    @AppStorage(PlayerKeyBindings.storageKey) private var raw = ""
    @State private var recording = false
    @State private var note: String?

    private var strokes: [KeyStroke] { PlayerKeyBindings.strokes(for: shortcut, in: raw) }

    var body: some View {
        Form {
            Section {
                if strokes.isEmpty {
                    Text("Unbound").foregroundStyle(.secondary)
                }
                ForEach(strokes, id: \.self) { stroke in
                    HStack {
                        Text(stroke.display).font(.archivo(.body, weight: .semibold))
                        Spacer()
                        Button {
                            remove(stroke)
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(stroke.display)")
                    }
                }
                if recording {
                    HStack {
                        Text("Press a key…").foregroundStyle(.tint)
                        Spacer()
                        Button("Cancel") { recording = false }.buttonStyle(.borderless)
                    }
                    .background {
                        KeyRecorder(onStroke: { add($0) },
                                    onCancel: { recording = false },
                                    onReject: { note = $0 })
                    }
                } else {
                    Button("Add a key", systemImage: "plus.circle") { note = nil; recording = true }
                }
            } header: {
                Text("Keys")
            } footer: {
                if let note { Text(note) }
            }

            Section {
                Button("Reset to default") { reset() }
                    .disabled(!PlayerKeyBindings.isCustomised(shortcut, in: raw))
            }
        }
        .navigationTitle(shortcut.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add(_ stroke: KeyStroke) {
        let result = PlayerKeyBindings.assigning(stroke, to: shortcut, in: raw)
        raw = result.raw
        recording = false
        note = result.displaced.isEmpty
            ? nil
            : "\(stroke.display) now belongs to this shortcut. It was taken from \(result.displaced.map(\.title).joined(separator: ", "))."
    }

    private func remove(_ stroke: KeyStroke) {
        raw = PlayerKeyBindings.setting(strokes.filter { $0 != stroke }, for: shortcut, in: raw)
        note = nil
    }

    private func reset() {
        raw = PlayerKeyBindings.setting(shortcut.defaults, for: shortcut, in: raw)
        note = nil
    }
}
