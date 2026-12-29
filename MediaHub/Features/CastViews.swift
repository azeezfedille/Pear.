import SwiftUI

/// The full list behind the "Cast & Crew" heading.
struct CastList: Hashable { let title: String; let people: [CastMember] }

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
    var body: some View {
        NavigationLink(value: person) {
            VStack(spacing: 4) {
                Portrait(url: person.photo, size: 104)
                Text(person.name).font(.archivo(.footnote)).lineLimit(2).padding(.top, 4)
                Text(person.role).font(.archivo(.caption)).foregroundStyle(.secondary).lineLimit(2)
            }
            .multilineTextAlignment(.center).frame(width: 108).frame(maxHeight: .infinity, alignment: .top)
        }
        .buttonStyle(PressableStyle())
    }
}

struct CastSection: View {
    let item: MetaPreview
    @State private var people: [CastMember] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !people.isEmpty {
                NavigationLink(value: CastList(title: item.name, people: people)) {
                    HStack(spacing: 6) {
                        Text("Cast & Crew").font(.archivo(.title3, weight: .bold))
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain).padding(.horizontal, 20)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) { ForEach(people) { CastCircle(person: $0) } }
                        .padding(.horizontal, 20).pointerDragScroll()
                }
                .frame(height: 185)
                .scrollIndicators(.hidden).reportsRowDrag(id: "detail-cast")
            }
        }
        .task(id: item.id) { people = await TMDBClient.shared.castAndCrew(for: item.id, type: item.type) ?? [] }
    }
}

struct CastGridView: View {
    let list: CastList
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 12, alignment: .top)], spacing: 18) {
                ForEach(list.people) { CastCircle(person: $0) }
            }
            .padding(16)
        }
        .navigationTitle("Cast & Crew")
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
                NavigationLink(value: work.item) {
                    VStack(alignment: .leading, spacing: 3) {
                        DiscoverPoster(url: ArtworkRotation.shared.url(for: work.item, role: .poster))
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
