import SwiftUI

/// Light tap for actions the user takes on a title. Call it from button handlers only, never from the stores,
/// so sync and playback stay silent. A no-op on the Mac.
@MainActor
enum Haptics {
    #if os(iOS)
    private static let generator = UIImpactFeedbackGenerator(style: .light)
    #endif

    static func tap() {
        #if os(iOS)
        generator.impactOccurred()
        #endif
    }
}
