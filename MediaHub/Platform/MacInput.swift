#if os(macOS)
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

// The Mac's versions of what UIKit does on iOS: pointer and wheel on the player, the keyboard, the system volume and
// the file picker. Each type here has the same name and signature as its iOS twin, so the call sites do not change.

// MARK: - Pointer scrolling

/// A Mac scrolls with the wheel and trackpad natively; there is nothing to install.
struct PointerInputHost: View {
    var body: some View { Color.clear }
}

// MARK: - Player surface

/// Transparent surface under the player controls: a click plays / pauses, moving the mouse brings the controls back,
/// and the wheel / trackpad adjusts the volume (vertical) or seeks (horizontal). Ignored while a panel is open so its
/// lists scroll normally.
struct PlayerPointerSurface: NSViewRepresentable {
    var onTouchTap: () -> Void
    var onClick: () -> Void
    var onPointerMoved: () -> Void
    var onVolumeStep: (Int) -> Void
    var onSeekStep: (Int) -> Void
    var panelOpen: Bool

    func makeNSView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.parent = self
        return view
    }

    func updateNSView(_ view: SurfaceView, context: Context) {
        view.parent = self
    }

    final class SurfaceView: NSView {
        var parent: PlayerPointerSurface?
        private var tracking: NSTrackingArea?

        private enum Axis { case none, horizontal, vertical }
        private var axis: Axis = .none
        private var axisX: CGFloat = 0
        private var axisY: CGFloat = 0
        private var accX: CGFloat = 0
        private var accY: CGFloat = 0

        private static let axisThreshold: CGFloat = 6
        private static let seekStep: CGFloat = 40
        private static let volumeStep: CGFloat = 24

        override var acceptsFirstResponder: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero,
                                      options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseMoved(with event: NSEvent) {
            parent?.onPointerMoved()
        }

        override func mouseDown(with event: NSEvent) {
            parent?.onClick()
        }

        override func scrollWheel(with event: NSEvent) {
            guard let parent, !parent.panelOpen else { super.scrollWheel(with: event); return }
            // Momentum after the fingers lift would keep stepping the volume.
            guard event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) { reset() }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) { reset(); return }

            // A mouse wheel reports lines, a trackpad reports points.
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            let dx = event.scrollingDeltaX * scale
            let dy = event.scrollingDeltaY * scale

            if axis == .none {
                axisX += dx
                axisY += dy
                guard max(abs(axisX), abs(axisY)) >= Self.axisThreshold else { return }
                axis = abs(axisX) >= abs(axisY) ? .horizontal : .vertical
            }
            switch axis {
            case .horizontal:
                accX += dx
                while abs(accX) >= Self.seekStep {
                    let step = accX > 0 ? 1 : -1
                    parent.onSeekStep(step)
                    accX -= CGFloat(step) * Self.seekStep
                }
            case .vertical:
                accY += dy
                while abs(accY) >= Self.volumeStep {
                    // Content moving up (fingers up) raises the volume, as on iPad.
                    let step = accY < 0 ? 1 : -1
                    parent.onVolumeStep(step)
                    accY += CGFloat(step) * Self.volumeStep
                }
            case .none:
                break
            }
            // A wheel has no begin / end phases: the next notch starts a fresh gesture.
            if event.phase.isEmpty { axis = .none; axisX = 0; axisY = 0; accX = 0; accY = 0 }
        }

        private func reset() {
            axis = .none
            axisX = 0
            axisY = 0
            accX = 0
            accY = 0
        }
    }
}

// MARK: - Player keyboard

private enum MacKey {
    /// A key event as a `KeyStroke`, or nil for a combination the player does not use (⌘, ⌃, ⌥).
    static func stroke(for event: NSEvent) -> KeyStroke? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) { return nil }
        let shift = flags.contains(.shift)
        switch event.keyCode {
        case 123: return KeyStroke(UIKeyCommand.inputLeftArrow, shift: shift)
        case 124: return KeyStroke(UIKeyCommand.inputRightArrow, shift: shift)
        case 125: return KeyStroke(UIKeyCommand.inputDownArrow, shift: shift)
        case 126: return KeyStroke(UIKeyCommand.inputUpArrow, shift: shift)
        case 116: return KeyStroke(UIKeyCommand.inputPageUp, shift: shift)
        case 121: return KeyStroke(UIKeyCommand.inputPageDown, shift: shift)
        case 115: return KeyStroke(UIKeyCommand.inputHome, shift: shift)
        case 119: return KeyStroke(UIKeyCommand.inputEnd, shift: shift)
        case 53: return KeyStroke(UIKeyCommand.inputEscape, shift: shift)
        case 49: return KeyStroke(" ", shift: shift)
        case 36, 76: return KeyStroke("\r", shift: shift)
        case 48: return KeyStroke("\t", shift: shift)
        default:
            guard let characters = event.charactersIgnoringModifiers, characters.count == 1 else { return nil }
            return KeyStroke(characters.lowercased(), shift: shift)
        }
    }
}

struct PlayerKeyInput: NSViewRepresentable {
    let actions: PlayerKeyActions
    let focusTick: Int

    func makeNSView(context: Context) -> PlayerKeyView {
        PlayerKeyView(actions: actions)
    }

    func updateNSView(_ view: PlayerKeyView, context: Context) {
        view.actions = actions
    }

    static func dismantleNSView(_ view: PlayerKeyView, coordinator: ()) {
        view.stopListening()
    }
}

/// Listens for the player's keys with a local event monitor, so they work whichever control last had focus.
final class PlayerKeyView: NSView {
    var actions: PlayerKeyActions
    private var bindings: [KeyStroke: PlayerShortcut] = PlayerKeyBindings.currentLookup()
    private var monitor: Any?

    init(actions: PlayerKeyActions) {
        self.actions = actions
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { startListening() } else { stopListening() }
    }

    private func startListening() {
        guard monitor == nil else { return }
        bindings = PlayerKeyBindings.currentLookup()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, self.window?.isKeyWindow == true else { return event }
            return self.handle(event) ? nil : event
        }
    }

    func stopListening() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    /// True when the key was used, so it does not also reach whatever has focus.
    private func handle(_ event: NSEvent) -> Bool {
        guard let stroke = MacKey.stroke(for: event) else { return false }
        if stroke == PlayerKeyBindings.escape {
            actions.escape()
            return true
        }
        guard let shortcut = bindings[stroke], actions.enabled() else { return false }
        switch shortcut {
        case .togglePlay: actions.togglePlay()
        case .seekBack: actions.seek(-10)
        case .seekForward: actions.seek(10)
        case .seekBackLong: actions.seek(-30)
        case .seekForwardLong: actions.seek(30)
        case .volumeUp: actions.volume(0.05)
        case .volumeDown: actions.volume(-0.05)
        case .mute: actions.mute()
        case .subtitles: actions.subtitles()
        case .nextEpisode: actions.nextEpisode()
        }
        return true
    }
}

// MARK: - Recording a key

/// An invisible view that takes the keyboard and reports the next key press.
struct KeyRecorder: NSViewRepresentable {
    var onStroke: (KeyStroke) -> Void
    var onCancel: () -> Void
    var onReject: (String) -> Void

    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        apply(to: view)
        return view
    }

    func updateNSView(_ view: RecorderView, context: Context) { apply(to: view) }

    private func apply(to view: RecorderView) {
        view.onStroke = onStroke
        view.onCancel = onCancel
        view.onReject = onReject
    }

    final class RecorderView: NSView {
        var onStroke: ((KeyStroke) -> Void)?
        var onCancel: (() -> Void)?
        var onReject: ((String) -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
            }
        }

        // Command combinations arrive here first; take them so they are rejected instead of beeping.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            keyDown(with: event)
            return true
        }

        override func keyDown(with event: NSEvent) {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 53 { onCancel?(); return }
            if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
                onReject?("Shortcuts can only use Shift, not ⌘, ⌃ or ⌥.")
                return
            }
            guard let stroke = MacKey.stroke(for: event) else {
                onReject?("That key can't be used for a shortcut.")
                return
            }
            onStroke?(stroke)
        }
    }
}

// MARK: - System volume

/// The Mac's output volume, the one the volume keys change. Readable and settable from SwiftUI.
/// Reads and writes the default output device's main volume through Core Audio and follows changes made elsewhere.
@MainActor @Observable
final class SystemVolume {
    /// 0...1
    private(set) var level: Float = 0.5
    /// True while a slider is being dragged: outside updates are ignored so they can't fight the drag.
    @ObservationIgnored var isAdjusting = false
    /// Last audible level, so tapping the speaker while muted brings the sound back to where it was.
    @ObservationIgnored private var restoreLevel: Float = 0.5
    @ObservationIgnored private var listenedDevice: AudioObjectID = 0
    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?

    init() { refresh() }

    func refresh() {
        guard let v = Self.readVolume() else { return }
        level = v
        if v > 0.001 { restoreLevel = v }
    }

    /// Follows the volume keys while the player is on screen.
    func startObserving() {
        refresh()
        guard listener == nil, let device = Self.defaultOutputDevice() else { return }
        var address = Self.volumeAddress
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.systemChanged() }
            }
        }
        if AudioObjectAddPropertyListenerBlock(device, &address, DispatchQueue.main, block) == noErr {
            listenedDevice = device
            listener = block
        }
    }

    func stopObserving() {
        guard let listener, listenedDevice != 0 else { return }
        var address = Self.volumeAddress
        AudioObjectRemovePropertyListenerBlock(listenedDevice, &address, DispatchQueue.main, listener)
        self.listener = nil
        listenedDevice = 0
    }

    private func systemChanged() {
        guard !isAdjusting, let v = Self.readVolume() else { return }
        level = v
        if v > 0.001 { restoreLevel = v }
    }

    func set(_ value: Float) {
        let v = min(max(value, 0), 1)
        level = v
        if v > 0.001 { restoreLevel = v }
        Self.writeVolume(v)
    }

    func toggleMute() {
        set(level > 0.001 ? 0 : max(restoreLevel, 0.1))
    }

    // MARK: Core Audio

    /// 'vmvc', kAudioHardwareServiceDeviceProperty_VirtualMainVolume: the volume the system slider shows.
    private static var volumeAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: AudioObjectPropertySelector(0x766D_7663),
                                   mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutputDevice() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != AudioObjectID(kAudioObjectUnknown) ? device : nil
    }

    private static func readVolume() -> Float? {
        guard let device = defaultOutputDevice() else { return nil }
        var address = volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func writeVolume(_ value: Float) {
        guard let device = defaultOutputDevice() else { return }
        var address = volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return }
        var v = Float32(value)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
    }
}

/// iOS needs a hidden volume view to reach its slider. The Mac talks to Core Audio directly.
struct SystemVolumeHost: View {
    let volume: SystemVolume
    var body: some View { Color.clear }
}

// MARK: - Settings backup picker

/// The open panel for a settings backup. The chosen file is copied into the temporary folder, like the iOS picker's
/// "copy" mode, so reading it needs nothing more.
enum BackupPicker {
    @MainActor
    static func present(_ done: @escaping (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList, .xml, .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { done(nil); return }
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
                let target = copy.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.copyItem(at: url, to: target)
                done(target)
            } catch {
                done(nil)
            }
        }
    }
}

// MARK: - Trailer browser

/// In-app browser for opening a trailer, with a close button (the Mac cover has no system one).
struct SafariView: View {
    let url: URL
    @Environment(\.coverDismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            PearWebView(url: url)
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 26))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.55))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .padding(16)
            .accessibilityLabel("Close")
        }
    }
}
#endif
