import SwiftUI

/// Settings -> Navigation bar: choose which four destinations sit in the tab bar, and in what order.
/// Edits are held as a draft and applied with Save, so the bar never changes under the page you are standing on.
struct NavBarSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var nav = NavConfig.shared
    @State private var draft: [AppTab] = NavConfig.shared.slots

    var body: some View {
        Form {
            Section {
                preview
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                    .listRowBackground(Color.clear)
            }

            Section {
                ForEach(0..<NavConfig.slotCount, id: \.self) { index in
                    Picker("Tab \(index + 1)", selection: binding(index)) {
                        ForEach(NavConfig.pool) { tab in
                            Label(tab.title, systemImage: tab.tabSymbol).tag(tab)
                        }
                    }
                }
            } header: {
                Text("Tabs")
            } footer: {
                Text("Pick what goes in each of the four tabs. Choosing something that is already in another tab swaps the two. Search always stays on the right. On iPad, and in the landscape layout, the sidebar follows the same order.\n\nIf Settings isn't one of the four, open it from your profile (tap your avatar).")
            }

            Section {
                Button("Reset to default") { draft = NavConfig.defaultSlots }
                    .disabled(draft == NavConfig.defaultSlots)
            } footer: {
                Text("The default is Home, Explore, Library and Settings.")
            }
        }
        .navigationTitle("Navigation bar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    nav.set(draft)
                    dismiss()
                }
                .disabled(draft == nav.slots)
            }
        }
    }

    /// A picker for one slot. Taking a destination that another slot holds swaps the two, so the bar never doubles up.
    private func binding(_ index: Int) -> Binding<AppTab> {
        Binding(
            get: { draft.indices.contains(index) ? draft[index] : NavConfig.defaultSlots[index] },
            set: { new in
                guard draft.indices.contains(index) else { return }
                if let other = draft.firstIndex(of: new), other != index {
                    draft.swapAt(index, other)
                } else {
                    draft[index] = new
                }
            }
        )
    }

    /// A small picture of the bar as it will look.
    private var preview: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(draft) { tab in
                    VStack(spacing: 3) {
                        Image(systemName: tab.tabSymbol).font(.system(size: 18, weight: .medium))
                        Text(tab.title).font(.archivo(.caption2)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.09), in: Capsule())

            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .frame(width: 50, height: 50)
                .background(Color.white.opacity(0.09), in: Circle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tab bar preview: " + draft.map(\.title).joined(separator: ", "))
    }
}
