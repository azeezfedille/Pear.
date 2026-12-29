import SwiftUI

/// The Library's calendar: the next release up front, a month of little posters, and the days listed below.
struct LibraryCalendar: View {
    let shows: [MetaPreview]
    let movies: [MetaPreview]

    @Environment(ThemeStore.self) private var theme
    @State private var month = Self.monthStart(.now)
    @State private var selected: Date?
    private var model: ReleaseCalendar { .shared }

    private static func monthStart(_ date: Date) -> Date {
        Calendar.current.dateInterval(of: .month, for: date)?.start ?? date
    }

    var body: some View {
        let byDay = Dictionary(grouping: model.releases, by: \.date)
        LazyVStack(alignment: .leading, spacing: 18) {
            if let next = model.releases.first(where: { $0.daysAway >= 0 }) { spotlight(next) }
            monthCard(byDay)
            agenda(byDay)
            if !model.unscheduled.isEmpty { someday }
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .sensoryFeedback(.selection, trigger: selected)
        .sensoryFeedback(.selection, trigger: month)
        .task(id: ReleaseCalendar.key(shows: shows, movies: movies)) {
            await model.load(shows: shows, movies: movies)
        }
        .task(id: [month.timeIntervalSinceReferenceDate, Double(model.releases.count)]) { await prefetchArtwork() }
    }

    /// Decodes the posters of the shown month and its neighbours ahead of time, so a flip lands with its artwork
    /// already in memory instead of popping in cell by cell during the transition.
    private func prefetchArtwork() async {
        try? await Task.sleep(for: .milliseconds(350))     // let a flip that is under way finish first
        for offset in [0, 1, -1] {
            guard let target = Calendar.current.date(byAdding: .month, value: offset, to: month).map({ Self.monthStart($0) }) else { continue }
            for release in model.releases where Self.monthStart(release.date) == target {
                if Task.isCancelled { return }
                guard let url = ArtworkRotation.shared.url(for: release.item, role: .poster) else { continue }
                _ = await ImagePipeline.shared.image(for: url, maxPixel: 120)     // grid
                _ = await ImagePipeline.shared.image(for: url, maxPixel: 240)     // agenda
            }
        }
    }

    // MARK: Next up

    private func spotlight(_ r: Release) -> some View {
        PosterLink(item: r.item) {
            DiscoverArt(url: ArtworkRotation.shared.url(for: r.item, role: .backdrop))
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.item.name).font(.archivo(.title2, weight: .heavy)).lineLimit(1)
                        Text(r.detail).font(.archivo(.subheadline, weight: .medium)).lineLimit(1).opacity(0.85)
                    }
                    .foregroundStyle(.white)
                    .padding(16)
                }
                .overlay(alignment: .topLeading) {
                    Label(r.countdown, systemImage: r.season == nil ? "popcorn.fill" : "sparkles.tv.fill")
                        .font(.archivo(.subheadline, weight: .heavy))
                        .foregroundStyle(theme.onAccent)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(theme.accent, in: Capsule())
                        .rotationEffect(.degrees(-4))
                        .padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .zoomSource(cornerRadius: 16)
                .hoverEffect(.lift)
        }
        .buttonStyle(PressableStyle())
        .posterContextMenu(r.item)
    }

    // MARK: Month

    private func monthCard(_ byDay: [Date: [Release]]) -> some View {
        let cal = Calendar.current
        let now = Self.monthStart(.now)
        let first = min(model.releases.first.map { Self.monthStart($0.date) } ?? now, now)
        let last = max(model.releases.last.map { Self.monthStart($0.date) } ?? now, now)
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        let length = cal.range(of: .day, in: .month, for: month)?.count ?? 30

        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.archivo(.title3, weight: .heavy))
                    .contentTransition(.numericText())
                if model.isLoading { ProgressView().controlSize(.small) }
                Spacer()
                if month != now {
                    Button("Today") { show(now) }
                        .font(.archivo(.footnote, weight: .semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
                arrow("chevron.left", "Previous month", enabled: month > first) { step(-1) }
                arrow("chevron.right", "Next month", enabled: month < last) { step(1) }
            }
            monthGrid(byDay, symbols: symbols, lead: lead, length: length)
            // Flattened first, so the blur transition filters one layer per month rather than every cell and poster.
            .compositingGroup()
            .id(month)
            .transition(.blurReplace)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    /// Plain stacks, not a lazy grid: there are never more than 49 cells, and they all need to be there at once for
    /// the month transition.
    private func monthGrid(_ byDay: [Date: [Release]], symbols: [String], lead: Int, length: Int) -> some View {
        let cal = Calendar.current
        let weeks = (lead + length + 6) / 7
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    Text(symbols[(cal.firstWeekday - 1 + i) % 7])
                        .font(.archivo(.caption2, weight: .bold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<weeks, id: \.self) { week in
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { weekday in
                        let i: Int = week * 7 + weekday - lead
                        if i >= 0, i < length, let date = cal.date(byAdding: .day, value: i, to: month) {
                            cell(date, byDay[date] ?? [])
                        } else {
                            Color.clear.frame(height: 62)
                        }
                    }
                }
            }
        }
    }

    private func arrow(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).frame(width: 22, height: 22)
        }
        .buttonStyle(.bordered).buttonBorderShape(.circle)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func step(_ by: Int) {
        if let next = Calendar.current.date(byAdding: .month, value: by, to: month) { show(next) }
    }

    private func show(_ target: Date) {
        withAnimation(.snappy(duration: 0.3)) { month = target; selected = nil }
    }

    /// One day: its number, and a tilted poster (stacked when there is more than one title).
    private func cell(_ date: Date, _ releases: [Release]) -> some View {
        let on = selected == date
        let today = Calendar.current.isDateInToday(date)
        let number = Calendar.current.component(.day, from: date)
        return Button {
            withAnimation(.bouncy(duration: 0.35)) { selected = on ? nil : date }
        } label: {
            VStack(spacing: 3) {
                Text("\(number)")
                    .font(.archivo(.caption, weight: today || !releases.isEmpty ? .heavy : .medium))
                    .foregroundStyle(on ? theme.onAccent : today ? theme.accent : releases.isEmpty ? Color.secondary : Color.primary)
                if let lead = releases.first {
                    ZStack {
                        if releases.count > 1 { poster(releases[1].item).rotationEffect(.degrees(10)).offset(x: 4) }
                        poster(lead.item).rotationEffect(.degrees(number.isMultiple(of: 2) ? 5 : -5))
                    }
                    .scaleEffect(on ? 1.12 : 1)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 5)
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(on ? theme.accent : Color.secondary.opacity(releases.isEmpty ? 0.06 : 0.16),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                if today { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.accent, lineWidth: 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(releases.isEmpty)
        .accessibilityLabel(Text(date, format: .dateTime.month(.wide).day()))
        .accessibilityValue(releases.map(\.item.name).joined(separator: ", "))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func poster(_ item: MetaPreview) -> some View {
        DiscoverPoster(url: ArtworkRotation.shared.url(for: item, role: .poster), pixel: 120)
            .frame(width: 24, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    // MARK: Agenda

    @ViewBuilder private func agenda(_ byDay: [Date: [Release]]) -> some View {
        let days = byDay.keys
            .filter { day in selected.map { $0 == day } ?? (Self.monthStart(day) == month) }
            .sorted()
        if days.isEmpty {
            if !model.isLoading {
                ContentUnavailableView(
                    model.releases.isEmpty ? "Nothing on the horizon" : "A quiet month",
                    systemImage: "moon.stars.fill",
                    description: Text(model.releases.isEmpty
                        ? "Save a show or a movie that isn't out yet and its dates land here."
                        : "Flip ahead to see what's coming."))
            }
        } else {
            ForEach(days, id: \.self) { day in
                VStack(alignment: .leading, spacing: 8) {
                    Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.archivo(.headline, weight: .bold))
                    ForEach(byDay[day] ?? []) { row($0) }
                }
            }
        }
    }

    private func row(_ r: Release) -> some View {
        PosterLink(item: r.item) {
            HStack(spacing: 14) {
                DiscoverPoster(url: ArtworkRotation.shared.url(for: r.item, role: .poster), pixel: 240)
                    .zoomSource(cornerRadius: 12)
                    .frame(width: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.item.name).font(.archivo(.headline, weight: .heavy)).lineLimit(2)
                    Text(r.detail).font(.archivo(.caption, weight: .semibold)).foregroundStyle(.secondary).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(r.countdown)
                    .font(.archivo(.caption, weight: .heavy))
                    .foregroundStyle(r.daysAway == 0 ? theme.onAccent : theme.accent)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(theme.accent.opacity(r.daysAway == 0 ? 1 : 0.16), in: Capsule())
                    .fixedSize()
            }
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .posterContextMenu(r.item)
    }

    // MARK: No date yet

    private var someday: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Someday soon", systemImage: "hourglass").font(.archivo(.headline, weight: .bold))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(model.unscheduled) { PosterCard(item: $0, showsTitle: true) }
                }
                .pointerDragScroll()
            }
            .scrollIndicators(.hidden)
            .reportsRowDrag(id: "library-someday")
        }
    }
}
