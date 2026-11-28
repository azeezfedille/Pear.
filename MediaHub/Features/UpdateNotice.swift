import SwiftUI

/// The update card (see `UpdateChecker`): a glass card that appears when a newer release exists. It downloads in the
/// background with a progress bar, then offers Update now / Later. It stays off the player, and a download keeps going
/// while it is hidden. On iPad and in the landscape layout it sits at the bottom right, like the desktop app's card;
/// on iPhone it floats above the tab bar.
struct UpdateNotice: View {
    let wide: Bool

    private let checker = UpdateChecker.shared
    @Environment(ThemeStore.self) private var theme
    @State private var layoutState = LayoutState.shared

    var body: some View {
        ZStack {
            if let phase = checker.phase, !layoutState.playerOpen {
                card(phase)
                    .padding(.horizontal, wide ? 20 : 16)
                    .padding(.bottom, wide ? 20 : 76)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth, value: checker.phase)
    }

    private func card(_ phase: UpdatePhase) -> some View {
        let update = phase.update
        let current = UpdateConfig.currentVersion
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: phase.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(theme.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(phase, version: update.version)).font(.archivo(.subheadline, weight: .semibold))
                    Text(detail(phase, current: current))
                        .font(.archivo(.footnote)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .downloading = phase, let fraction = checker.progress.fraction {
                    ProgressView(value: fraction).tint(theme.accent)
                }
                buttons(phase)
            }
        }
        .padding(16)
        .frame(maxWidth: 340, alignment: .leading)
        .pearGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder private func buttons(_ phase: UpdatePhase) -> some View {
        switch phase {
        case .available:
            HStack(spacing: 8) {
                Button("Download") { checker.downloadNow() }.pearGlassButton(prominent: true)
                Button("Later") { checker.later() }.pearGlassButton()
            }
            .font(.archivo(.subheadline, weight: .semibold))
        case .ready:
            HStack(spacing: 8) {
                Button("Update now") { checker.installNow() }.pearGlassButton(prominent: true)
                Button("Later") { checker.later() }.pearGlassButton()
            }
            .font(.archivo(.subheadline, weight: .semibold))
        case .downloading, .handedOver:
            EmptyView()
        }
    }

    private func title(_ phase: UpdatePhase, version: String) -> String {
        switch phase {
        case .available: return "Pear. \(version) is available"
        case .downloading: return "Downloading Pear. \(version)"
        case .ready: return "Pear. \(version) is ready"
        case .handedOver: return "Opening the installer…"
        }
    }

    private func detail(_ phase: UpdatePhase, current: String) -> String {
        switch phase {
        case .available(let u):
            let size = u.asset.size > 0 ? " (\(ByteCountFormatter.string(fromByteCount: u.asset.size, countStyle: .file)))" : ""
            return "You have \(current). Not downloaded on a cellular or Low Data connection\(size)."
        case .downloading:
            let p = checker.progress
            if let fraction = p.fraction { return "Downloading… \(Int(fraction * 100))%" }
            return "Downloading… \(ByteCountFormatter.string(fromByteCount: p.done, countStyle: .file))"
        case .ready:
            return "You have \(current). Update now hands the file to the app you install with."
        case .handedOver:
            return "Finish the install in the app you chose."
        }
    }
}

private extension UpdatePhase {
    var symbol: String {
        switch self {
        case .handedOver: return "arrow.up.right.square"
        default: return "arrow.down.circle"
        }
    }
}
