import PhotosUI
import SwiftUI

/// Pick a title's poster or backdrop: an alternate from TMDB, a photo, or an image link.
struct ArtworkSheet: View {
    let item: MetaPreview
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeStore.self) private var theme
    @State private var role: ArtworkRole
    @State private var photo: PhotosPickerItem?
    @State private var link = ""
    @State private var loaded = false
    @State private var error: String?

    private var store: ArtworkRotation { .shared }

    init(item: MetaPreview, role: ArtworkRole = .poster) {
        self.item = item
        _role = State(initialValue: role)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("Artwork", selection: $role) {
                        Text("Poster").tag(ArtworkRole.poster); Text("Backdrop").tag(ArtworkRole.backdrop)
                    }
                    .pickerStyle(.segmented)

                    preview(store.url(for: item, role: role))
                        .frame(maxWidth: role == .poster ? 180 : 420)

                    HStack {
                        PhotosPicker(selection: $photo, matching: .images) { Label("Choose photo", systemImage: "photo") }
                        if store.hasCustom(item.id, role: role) {
                            Button("Reset", role: .destructive) { store.setCustom(nil, id: item.id, role: role) }
                        }
                    }
                    .buttonStyle(.bordered)

                    HStack {
                        TextField("Paste an image link", text: $link).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                        Button("Use", action: useLink).disabled(link.isEmpty)
                    }
                    if let error { Text(error).font(.archivo(.footnote)).foregroundStyle(.red) }

                    let options = loaded ? ArtworkPool.shared.candidates(for: item.id, role: role) : []
                    if !loaded { ProgressView() }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: role == .poster ? 100 : 160), spacing: 10)], spacing: 10) {
                        ForEach(options, id: \.path) { art in
                            Button {
                                let full = TMDBImage.url(path: art.path, role: role, pixelWidth: role == .poster ? 780 : 1280)
                                store.setCustom(full?.absoluteString, id: item.id, role: role)
                            } label: {
                                preview(TMDBImage.url(path: art.path, role: role, pixelWidth: 342))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Artwork")
            .toolbar { Button("Done") { dismiss() } }
        }
        .task {
            _ = await TMDBClient.shared.logo(for: item.id, type: item.type)   // fills the pool of alternates
            loaded = true
        }
        .onChange(of: photo) { Task { await importPhoto() } }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
    }

    private func preview(_ url: URL?) -> some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(role == .poster ? 2.0 / 3 : 16.0 / 9, contentMode: .fit)
            .overlay { RemoteImage(url: url, size: 420) }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func useLink() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            error = "That isn’t a web link."
            return
        }
        Task {
            guard await ImagePipeline.shared.image(for: url, maxPixel: 400) != nil else {
                error = "No image found at that link."
                return
            }
            store.setCustom(text, id: item.id, role: role)
            link = ""; error = nil
        }
    }

    private func importPhoto() async {
        guard let photo else { return }
        let target = role
        defer { self.photo = nil }
        guard let data = try? await photo.loadTransferable(type: Data.self), UIImage(data: data) != nil,
              let value = ArtworkRotation.saveCustomFile(data) else {
            error = "Couldn’t use that photo."
            return
        }
        store.setCustom(value, id: item.id, role: target)
        error = nil
    }
}
