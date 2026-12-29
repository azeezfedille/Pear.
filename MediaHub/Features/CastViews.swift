import SwiftUI

/// The full list behind the "Cast & Crew" heading.
struct CastList: Hashable { let item: MetaPreview; let people: [CastMember] }

/// Works out each person's "also in …" line from the profile's own history.
private struct SeenNotes: ViewModifier {
    /// The title whose cast this is: it never counts as somewhere else you've seen them.
    let item: MetaPreview
    let people: [CastMember]
    @Binding var notes: [Int: String]
    @Environment(WatchHistory.self) private var history
    @Environment(LocalLibrary.self) private var library
    @Environment(SimklStore.self) private var simkl
    @Environment(LibraryPrefs.self) private var prefs

    /// Titles you've watched or started, most recent first.
    private var seen: [MetaPreview] {
        var dated: [(MetaPreview, Date)] = history.allEntries
            .filter { $0.isTitleWatched || $0.isInProgress }
            .map { ($0.item, $0.updated) }
        dated += library.entries.filter { $0.status == .watched }.map { ($0.item, $0.added) }
        var out = dated.sorted { $0.1 > $1.1 }.map { $0.0 }
        if prefs.usesSimkl(simkl) {
            out += simkl.library.filter { $0.id == "simkl-completed" || $0.id == "simkl-watching" }.flatMap(\.items)
        }
        var ids = Set<String>()
        return Array(out.filter { ids.insert($0.id).inserted }.prefix(200))
    }

    func body(content: Content) -> some View {
        let titles = seen
        content.task(id: "\(people.count)|\(titles.map(\.id).hashValue)") { await match(titles) }
    }

    private func match(_ titles: [MetaPreview]) async {
        guard !people.isEmpty, !titles.isEmpty else { notes = [:]; return }
        let own = await CastIndex.shared.key(for: item)
        var matched: [(name: String, credits: CastIndex.Credits)] = []
        var counted = Set<String>()
        var start = 0
        // In small batches, so the first lines appear while a long history is still being read the first time.
        while start < titles.count {
            let batch = Array(titles[start..<min(start + 6, titles.count)])
            start += 6
            for (title, credits) in await CastIndex.shared.credits(for: batch)
            where title.id != item.id && credits.title != own && counted.insert(credits.title).inserted {
                matched.append((title.name, credits))
            }
            guard !Task.isCancelled else { return }
            var next: [Int: String] = [:]
            for person in people {
                var lead = "also in"
                var names = matched.filter { $0.credits.cast.contains(person.id) }.map { $0.name }
                if names.isEmpty {
                    lead = "also made"
                    names = matched.filter { $0.credits.crew.contains(person.id) }.map { $0.name }
                }
                guard let first = names.first else { continue }
                next[person.id] = "\(lead) \(first)" + (names.count > 1 ? " +\(names.count - 1)" : "")
            }
            notes = next
        }
    }
}

private struct Portrait: View {
    let url: URL?
    let size: CGFloat
    var body: some View {
        Group {
            if let url { RemoteImage(url: url, size: size) }
            else { Color.secondary.opacity(0.2).overlay { Image(systemName: "person.fill").font(.title).foregroundStyle(.secondary) } }
        }
        .frame(width: size, height: size).clipShape(Circle())
    }
}

private struct CastCircle: View {
    let person: CastMember
    /// "also in Dark", when you've seen them before.
    var note: String? = nil
    @Environment(ThemeStore.self) private var theme
    var body: some View {
        NavigationLink(value: person) {
            VStack(spacing: 4) {
                Portrait(url: person.photo, size: 104)
                Text(person.name).font(.archivo(.footnote)).lineLimit(2).padding(.top, 4)
                Text(person.role).font(.archivo(.caption)).foregroundStyle(.secondary).lineLimit(2)
                if let note {
                    Text(note).font(.archivo(.caption2, weight: .semibold)).foregroundStyle(theme.accent).lineLimit(2)
                }
            }
            .multilineTextAlignment(.center).frame(width: 108).frame(maxHeight: .infinity, alignment: .top)
        }
        .buttonStyle(PressableStyle())
    }
}

struct CastSection: View {
    let item: MetaPreview
    @State private var people: [CastMember] = []
    @State private var notes: [Int: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !people.isEmpty {
                NavigationLink(value: CastList(item: item, people: people)) {
                    HStack(spacing: 6) {
                        Text("Cast & Crew").font(.archivo(.title3, weight: .bold))
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain).padding(.horizontal, 20)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) { ForEach(people) { CastCircle(person: $0, note: notes[$0.id]) } }
                        .padding(.horizontal, 20).pointerDragScroll()
                }
                .frame(height: notes.isEmpty ? 185 : 218)
                .scrollIndicators(.hidden).reportsRowDrag(id: "detail-cast")
            }
        }
        .task(id: item.id) { people = await TMDBClient.shared.castAndCrew(for: item.id, type: item.type) ?? [] }
        .modifier(SeenNotes(item: item, people: people, notes: $notes))
    }
}

struct CastGridView: View {
    let list: CastList
    @State private var notes: [Int: String] = [:]
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 12, alignment: .top)], spacing: 18) {
                ForEach(list.people) { CastCircle(person: $0, note: notes[$0.id]) }
            }
            .padding(16)
        }
        .navigationTitle("Cast & Crew")
        .modifier(SeenNotes(item: list.item, people: list.people, notes: $notes))
    }
}

struct PersonView: View {
    let person: CastMember
    @Environment(ContentPrefs.self) private var contentPrefs
    @State private var profile: PersonProfile?
    @State private var works: [PersonProfile.Work] = []
    @State private var loading = true
    @State private var type = ""
    @State private var expanded = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Portrait(url: profile?.photo ?? person.photo, size: 160)
                Text(person.name).font(.archivo(.title, weight: .bold)).multilineTextAlignment(.center)
                if let profile {
                    Text(facts(profile)).font(.archivo(.footnote)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if let bio = profile.biography, !bio.isEmpty {
                        Text(bio).font(.archivo(.subheadline)).lineLimit(expanded ? nil : 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onTapGesture { withAnimation { expanded.toggle() } }
                    }
                    Picker("Type", selection: $type) {
                        Text("All").tag(""); Text("Movies").tag("movie"); Text("Shows").tag("series")
                    }
                    .pickerStyle(.segmented)
                    grid(works.filter { type.isEmpty || $0.item.type == type })
                } else if loading {
                    ProgressView().padding(24)
                } else {
                    Text("Couldn’t load this profile.").foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .navigationTitle(person.name)
        .task(id: person.id) {
            guard profile == nil else { return }
            let found = await TMDBClient.shared.person(person.id)
            let all = found?.works ?? []
            let allowed = Set(await TitleClassifier.shared.filter(all.map(\.item), rules: contentPrefs.rules).map(\.id))
            guard !Task.isCancelled else { return }
            works = all.filter { allowed.contains($0.id) }
            profile = found; loading = false
        }
    }

    private func grid(_ list: [PersonProfile.Work]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 180), spacing: 10, alignment: .top)], spacing: 14) {
            ForEach(list) { work in
                PosterLink(item: work.item) {
                    VStack(alignment: .leading, spacing: 3) {
                        DiscoverPoster(url: ArtworkRotation.shared.url(for: work.item, role: .poster))
                            .zoomSource(cornerRadius: 12)
                        Text(work.item.name).font(.archivo(.caption, weight: .semibold)).lineLimit(1)
                        Text([String(work.date.prefix(4)), work.role].filter { !$0.isEmpty }.joined(separator: ", "))
                            .font(.archivo(.caption2)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(PressableStyle()).posterContextMenu(work.item)
            }
        }
    }

    private func facts(_ p: PersonProfile) -> String {
        func day(_ s: String?) -> Date? { s.flatMap { try? Date($0, strategy: .iso8601.year().month().day()) } }
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = .gmt
        var lines = [p.department].compactMap { $0 }
        if let born = day(p.birthday) {
            let died = day(p.deathday)
            let age = Calendar.current.dateComponents([.year], from: born, to: died ?? .now).year ?? 0
            lines.append("Born \(born.formatted(style))" + (died == nil ? " (age \(age))" : ""))
            if let died { lines.append("Died \(died.formatted(style)) (age \(age))") }
        }
        if let place = p.birthplace { lines.append(place) }
        return lines.joined(separator: "\n")
    }
}
