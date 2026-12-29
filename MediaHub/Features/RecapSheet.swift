import SwiftUI

/// Offers the automatic recap when the title page opens, and presents whichever recap the page has set.
struct RecapPresentation: ViewModifier {
    let item: MetaPreview
    @Binding var recap: Recap?
    let offer: @MainActor () async -> Void
    let play: (Recap) -> Void
    let dismissed: () -> Void

    func body(content: Content) -> some View {
        content
            .task { await offer() }
            .sheet(item: $recap, onDismiss: dismissed) { r in
                RecapSheet(item: item, recap: r) { play(r) }
            }
    }
}

/// "Previously on…": the last episodes you watched, in their own summaries, and a button to carry on.
struct RecapSheet: View {
    let item: MetaPreview
    let recap: Recap
    let onPlay: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeStore.self) private var theme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("PREVIOUSLY ON").font(.archivo(.caption, weight: .bold)).tracking(1.2)
                            .foregroundStyle(theme.accent)
                        Text(item.name).font(.archivo(.title, weight: .bold))
                    }
                    if recap.episodes.isEmpty {
                        Text("No episode summaries are available for this show.")
                            .font(.archivo(.subheadline)).foregroundStyle(.secondary)
                    }
                    ForEach(recap.episodes) { row($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if recap.canPlay {
                    Button {
                        onPlay()
                        dismiss()
                    } label: {
                        Label("Play S\(recap.season):E\(recap.episode)", systemImage: "play.fill")
                            .font(.archivo(.headline)).frame(maxWidth: .infinity)
                            .foregroundStyle(theme.onAccent)
                    }
                    .buttonStyle(.glassProminent).controlSize(.large)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ r: RecapEpisode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                StillImage(url: r.episode.image, size: 112)
                    .frame(width: 112, height: 63)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("S\(r.season) · E\(r.episode.id)").font(.archivo(.caption, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(r.episode.name).font(.archivo(.subheadline, weight: .bold)).lineLimit(2)
                }
            }
            if let o = r.episode.overview, !o.isEmpty {
                Text(Recap.short(o)).font(.archivo(.subheadline)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No summary for this episode.").font(.archivo(.footnote)).foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
