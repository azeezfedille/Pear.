import SwiftUI

// The poster-to-page zoom. A card marks its artwork with `zoomSource`, and the page it opens zooms out of it and
// back into it. The system drives the animation, so nothing here runs per frame. iOS only; the Mac keeps its push.

/// A title opened from a poster. `source` is the tapped card, so the same title in two rows zooms from the right one.
struct ZoomRoute: Hashable {
    let item: MetaPreview
    let source: String
}

extension EnvironmentValues {
    /// Set by `shellDestinations()` for each navigation stack. Nil where zooming isn't available.
    @Entry var zoomNamespace: Namespace.ID? = nil
    @Entry var zoomSourceID: String? = nil
}

/// A link to a title page that zooms out of the `zoomSource` view inside its label.
struct PosterLink<Label: View>: View {
    let item: MetaPreview
    @ViewBuilder let label: Label
    @Environment(\.zoomNamespace) private var namespace
    @State private var id = UUID().uuidString

    var body: some View {
        #if os(iOS)
        if namespace != nil {
            NavigationLink(value: ZoomRoute(item: item, source: id)) { label.environment(\.zoomSourceID, id) }
        } else {
            NavigationLink(value: item) { label }
        }
        #else
        NavigationLink(value: item) { label }
        #endif
    }
}

private struct ZoomSource: ViewModifier {
    let cornerRadius: CGFloat
    let explicitID: String?
    @Environment(\.zoomNamespace) private var namespace
    @Environment(\.zoomSourceID) private var inheritedID

    func body(content: Content) -> some View {
        #if os(iOS)
        if let namespace, let id = explicitID ?? inheritedID {
            let radius = cornerRadius
            content.matchedTransitionSource(id: id, in: namespace) {
                $0.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Applied to the page or sheet being opened. A nil source leaves the system's default transition.
private struct ZoomDestination: ViewModifier {
    let source: String?
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        #if os(iOS)
        if let source {
            content.navigationTransition(.zoom(sourceID: source, in: namespace))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    /// The artwork a zoom starts from. `id` is only needed outside a `PosterLink`.
    func zoomSource(cornerRadius: CGFloat, id: String? = nil) -> some View {
        modifier(ZoomSource(cornerRadius: cornerRadius, explicitID: id))
    }

    func zoomDestination(_ source: String?, in namespace: Namespace.ID) -> some View {
        modifier(ZoomDestination(source: source, namespace: namespace))
    }
}
