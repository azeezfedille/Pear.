import SwiftUI

/// Apple TV-style episode card: the still fades into a dark, softly tinted panel with
/// "EPISODE 1", the title, a short description, the runtime and a "..." menu.
/// The tint is the still's average colour (cached by ImagePipeline), so each card gets its own mood for one tiny request.
struct EpisodeCard<Actions: View>: View {
    let ep: EpisodeItem
    let selected: Bool
    let watched: Bool
    var upNext = false
    /// Download state for this episode (nil = not downloaded): drives the badge.
    var download: DownloadRecord? = nil
    /// Films in a franchise use this card too: "FILM 2" instead of "EPISODE 2", and release wording instead of airing.
    var isFilm = false
    /// The film whose page you are on.
    var current = false
    /// When set, a tap opens this title's page instead of calling `onTap`.
    var link: MetaPreview? = nil
    let onTap: () -> Void
    @ViewBuilder let actions: () -> Actions
    @Environment(ThemeStore.self) private var theme
    @Environment(\.wideLayout) private var wideLayout
    @State private var tint: Color?

    static var baseWidth: CGFloat { 250 }
    static var baseHeight: CGFloat { 292 }
    static var wideScale: CGFloat { 1.33 }

    private var scale: CGFloat { wideLayout ? Self.wideScale : 1 }
    var width: CGFloat { Self.baseWidth * scale }
    var height: CGFloat { Self.baseHeight * scale }
    private var radius: CGFloat { 22 * scale }

    /// Not aired yet: the artwork is greyed out and the card says when it comes out.
    private var upcoming: Bool { ep.isUpcoming || unannounced }
    /// A film that is in the set but has no release date yet.
    private var unannounced: Bool { isFilm && (ep.airDate ?? "").isEmpty }

    private var kicker: String {
        guard isFilm else { return "EPISODE \(ep.id)" }
        return current ? "FILM \(ep.id) · THIS ONE" : "FILM \(ep.id)"
    }

    /// The bottom line: the runtime, and for a film the release year before it.
    private var facts: String? {
        guard isFilm, let d = ep.airDate, d.count >= 4 else { return runtime }
        return [String(d.prefix(4)), runtime].compactMap { $0 }.joined(separator: " · ")
    }

    private var runtime: String? {
        guard let m = ep.runtime, m > 0 else { return nil }
        return m >= 60 ? (m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m") : "\(m)m"
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color(white: 0.09)
            if let tint { tint.opacity(0.3).transition(.opacity) }
            // Still across the top ~60%, dissolving into the panel instead of ending at an edge.
            StillImage(url: ep.image, size: height * 0.62 * 16 / 9)
                // Only the artwork fades: the panel stays dark so the white text keeps its contrast.
                .saturation(upcoming ? 0.1 : 1)
                .opacity(upcoming ? 0.5 : 1)
                .frame(width: width, height: height * 0.62)
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.5),
                                           .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                }
        }
        .frame(width: width, height: height)
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                if watched { badge("checkmark.circle.fill", "Watched") }
                else if upNext { badge(nil, "UP NEXT", fill: theme.accent, text: theme.onAccent) }
                if let download { DownloadBadge(record: download, scale: scale, below: watched || upNext) }
            }
        }
        .overlay(alignment: .topTrailing) {
            VStack(alignment: .trailing, spacing: 0) {
                if let r = ep.rating, r > 0 { ratingBadge(r) }
            }
        }
        .overlay(alignment: .bottomLeading) { text }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
        }
        // Deliberately faint: the card is already busy with artwork and text, so the selection should whisper.
        .selectionRing(selected, radius: radius, width: 1, intensity: 0.35)
        // Whole card opens the sources sheet; the "..." sits on top so it takes its own taps.
        .overlay {
            if let link {
                NavigationLink(value: link) { Color.clear.contentShape(Rectangle()) }.buttonStyle(PressableStyle())
            } else {
                Button(action: onTap) { Color.clear.contentShape(Rectangle()) }.buttonStyle(PressableStyle())
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Menu { actions() } label: {
                Image(systemName: "ellipsis").font(.system(size: 16 * scale, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44 * scale, height: 40 * scale).contentShape(Rectangle())
            }
            .padding(.trailing, 6 * scale).padding(.bottom, 6 * scale)
        }
        .contextMenu { actions() }
        .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .hoverEffect(.lift)
        .animation(.easeOut(duration: 0.3), value: tint == nil)
        .task(id: ep.image) {
            tint = nil
            guard let u = ep.image, let c = await ImagePipeline.shared.averageColor(for: u), !Task.isCancelled else { return }
            tint = Color(uiColor: c)
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            HStack(spacing: 6 * scale) {
                Text(kicker).font(.archivo(size: 12 * scale, weight: .semibold)).tracking(0.8 * scale)
                    .foregroundStyle(.white.opacity(0.65))
                if ep.isTopRated {
                    Text("·").font(.archivo(size: 12 * scale, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                    ShimmerText(text: "TOP RATED", symbol: "star.fill", color: Color(red: 1.0, green: 0.78, blue: 0.2),
                                size: 12 * scale)
                }
            }
            .lineLimit(1)
            Text(ep.name).font(.archivo(size: 18 * scale, weight: .bold)).lineLimit(1)
                .opacity(upcoming ? 0.7 : 1)
            if let o = ep.overview, !o.isEmpty {
                Text(o).font(.archivo(size: 13 * scale)).foregroundStyle(.white.opacity(upcoming ? 0.5 : 0.7)).lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            Group {
                if unannounced {
                    Label("Date to be announced", systemImage: "calendar")
                        .font(.archivo(size: 14 * scale, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                } else if let airs = ep.airsOn {
                    Label("\(isFilm ? "Releases" : "Airs on") \(airs)", systemImage: "calendar")
                        .font(.archivo(size: 14 * scale, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                } else {
                    // New episodes announce themselves in words until you've watched them, like "Airs on" does.
                    let fresh = watched ? nil : ep.freshness
                    HStack(spacing: 6 * scale) {
                        if let f = fresh {
                            ShimmerText(text: isFilm && f == .justAired ? "Just released" : f.text, symbol: "sparkles", color: Color(red: 1.0, green: 0.55, blue: 0.5),
                                        size: 14 * scale, weight: .semibold, tracking: 0)
                            if facts != nil {
                                Text("·").font(.archivo(size: 17 * scale)).foregroundStyle(.white.opacity(0.4))
                            }
                        }
                        Text(facts ?? (fresh == nil ? " " : "")).font(.archivo(size: 14 * scale, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .lineLimit(1)
                }
            }
            .padding(.top, 6 * scale)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16 * scale).padding(.bottom, 14 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(false)
    }

    /// Episode ratings come from TMDB, so the badge carries the TMDB mark.
    private func ratingBadge(_ r: Double) -> some View {
        HStack(spacing: 5 * scale) {
            RatingLogo(label: "TMDB", height: 11 * scale)
            Text(String(format: "%.1f", r)).monospacedDigit()
        }
        .font(.archivo(size: 11 * scale, weight: .bold)).foregroundStyle(.white)
        .padding(.horizontal, 8 * scale).padding(.vertical, 4 * scale)
        .background(.black.opacity(0.55), in: Capsule())
        .padding(10 * scale)
        .allowsHitTesting(false)
    }

    private func badge(_ symbol: String?, _ label: String, fill: Color = .black.opacity(0.55), text: Color = .white) -> some View {
        HStack(spacing: 4 * scale) {
            if let symbol { Image(systemName: symbol) }
            Text(label)
        }
        .font(.archivo(size: 11 * scale, weight: .bold)).foregroundStyle(text)
        .padding(.horizontal, 8 * scale).padding(.vertical, 4 * scale)
        .background(fill, in: Capsule())
        .padding(10 * scale)
        .allowsHitTesting(false)
    }
}

/// A short label whose colour carries a soft highlight that sweeps across it now and then. One long linear animation
/// handed to Core Animation (no timeline, no per-frame SwiftUI work), and it holds still under Reduce Motion, in Low
/// Power Mode or when hot, on a page that isn't showing, and while the app is in the background.
private struct ShimmerText: View {
    let text: String
    var symbol: String? = nil
    let color: Color
    var size: CGFloat = 12
    var weight: Font.Weight = .bold
    var tracking: CGFloat = 0.8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageActive) private var pageActive
    @Environment(\.scenePhase) private var scenePhase
    @State private var sweep = false

    private var animating: Bool {
        !reduceMotion && !PowerMode.shared.saving && pageActive && scenePhase == .active && !LayoutState.shared.pagesCovered
    }

    private var label: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.archivo(size: size, weight: weight)).tracking(tracking)
    }

    var body: some View {
        label
            .foregroundStyle(color)
            .overlay {
                if animating {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .white.opacity(0.95), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.5)
                            // Travels well past the label, so most of each cycle is a calm pause between sweeps.
                            .offset(x: sweep ? g.size.width * 2.5 : -g.size.width * 0.5)
                    }
                    .mask { label }
                    .allowsHitTesting(false)
                }
            }
            .task(id: animating) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { sweep = false }
                guard animating else { return }
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: 3.4).repeatForever(autoreverses: false)) { sweep = true }
            }
            .accessibilityLabel(text.capitalized)
    }
}

/// Saved / saving state. Solid accent once the file is on the device. A view of its own, so a progress tick redraws
/// the badge and not the card or the page.
private struct DownloadBadge: View {
    @Environment(DownloadManager.self) private var downloads
    @Environment(ThemeStore.self) private var theme
    let record: DownloadRecord
    let scale: CGFloat
    /// Whether another badge sits above this one.
    let below: Bool

    var body: some View {
        let d = downloads.current(record)
        let symbol: String, label: String
        switch d.state {
        case .done: symbol = "arrow.down.circle.fill"; label = "Downloaded"
        case .downloading: symbol = "arrow.down.circle"; label = "\(Int(d.progress * 100))%"
        case .paused: symbol = "pause.circle"; label = "Paused"
        case .queued: symbol = "clock"; label = "Queued"
        case .failed: symbol = "exclamationmark.triangle.fill"; label = "Failed"
        }
        let done = d.state == .done
        return HStack(spacing: 4 * scale) { Image(systemName: symbol); Text(label).monospacedDigit() }
            .font(.archivo(size: 11 * scale, weight: .bold)).foregroundStyle(done ? theme.onAccent : .white)
            .padding(.horizontal, 8 * scale).padding(.vertical, 4 * scale)
            .background(done ? theme.accent : Color.black.opacity(0.55), in: Capsule())
            .padding(.leading, 10 * scale).padding(.top, below ? 0 : 10 * scale)
            .allowsHitTesting(false)
    }
}
