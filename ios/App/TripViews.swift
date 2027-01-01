import PhotosUI
import SwiftUI

struct TripTab: View {
    @Environment(FlightStore.self) private var store
    @State private var path = NavigationPath()
    @State private var didOpenCurrent = false

    var body: some View {
        NavigationStack(path: $path) {
            AllTripsView()
                .navigationDestination(for: TripRoute.self) { TripTimelineView(tripId: $0.id) }
                .navigationDestination(for: ActivityRoute.self) { ActivityDetailView(activityId: $0.id) }
                .navigationDestination(for: StayRoute.self) { StayDetailView(stayId: $0.id) }
                .navigationDestination(for: Int.self) { FlightDetailView(flightId: $0) }
        }
        .onChange(of: store.trips.map(\.id), initial: true) {
            guard !didOpenCurrent, let current = store.currentTrip else { return }
            didOpenCurrent = true
            path.append(TripRoute(id: current.id))
        }
    }
}

struct AllTripsView: View {
    @Environment(FlightStore.self) private var store
    @State private var isCreating = false

    private var today: String { StayDay.string(.now) }

    var body: some View {
        content
            .navigationTitle("trips.title")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("trip.new", systemImage: "plus") { isCreating = true }
                        .disabled(store.client == nil)
                }
            }
            .refreshable { await store.refresh() }
            .sheet(isPresented: $isCreating) {
                NavigationStack { TripEditorView(existing: nil) { isCreating = false } }
            }
    }

    @ViewBuilder
    private var content: some View {
        if store.trips.isEmpty {
            ContentUnavailableView("trips.empty.title", systemImage: "suitcase", description: Text("trips.empty.description"))
        } else {
            List {
                if store.isOffline {
                    OfflineNotice(since: APIClient.cachedAt("trips"))
                }
                section("trips.current", store.trips.filter { $0.startDate <= today && today <= $0.endDate })
                section("trips.upcoming", store.trips.filter { $0.startDate > today })
                section("trips.past", Array(store.trips.filter { $0.endDate < today }.reversed()))
            }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ trips: [Trip]) -> some View {
        if !trips.isEmpty {
            Section(title) {
                ForEach(trips) { trip in
                    NavigationLink(value: TripRoute(id: trip.id)) { TripRow(contents: store.contents(of: trip)) }
                        .swipeActions {
                            Button(LocalizedStringKey(trip.isShared ? "trip.leave.action" : "action.delete"), systemImage: trip.isShared ? "rectangle.portrait.and.arrow.right" : "trash", role: .destructive) {
                                Task { await store.delete(trip) }
                            }
                        }
                }
            }
        }
    }
}

private struct TripRow: View {
    let contents: TripContents

    var body: some View {
        HStack(spacing: 12) {
            TripCover(trip: contents.trip, fallbackCode: contents.flights.first?.presentation?.attributes.destinationIata)
            VStack(alignment: .leading, spacing: 3) {
                Text(contents.trip.displayName).font(.headline).lineLimit(2)
                Text(verbatim: contents.trip.range).font(.subheadline).foregroundStyle(Palette.inkSecondary)
                if !contents.summary.isEmpty {
                    Text(verbatim: contents.summary).font(.subheadline).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct TripCover: View {
    let trip: Trip
    var fallbackCode: String?
    var size: CGFloat = 56

    var body: some View {
        Group {
            if trip.hasImage == true {
                CachedImage(key: trip.imageKey, isAvailable: true, symbol: "suitcase") { try await $0.tripImage(id: trip.id) }
            } else {
                Rectangle()
                    .fill(Palette.accentSoft)
                    .overlay {
                        if let emoji = trip.emoji {
                            Text(verbatim: emoji).font(.system(size: size * 0.5))
                        } else if let fallbackCode {
                            Text(verbatim: fallbackCode).font(.system(size: size * 0.26, weight: .bold, design: .rounded)).foregroundStyle(Palette.inkSecondary)
                        } else {
                            Image(systemName: "suitcase").foregroundStyle(Palette.inkSecondary)
                        }
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct TripEditorView: View {
    let existing: Trip?
    let onDone: () -> Void
    @Environment(FlightStore.self) private var store
    @State private var name: String
    @State private var start: Date
    @State private var end: Date
    @State private var excludedFlights: Set<Int>
    @State private var excludedStays: Set<Int>
    @State private var emoji: String
    @State private var photoItem: PhotosPickerItem?
    @State private var pickedImage: Data?
    @State private var removeImage = false
    @State private var isSaving = false
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    init(existing: Trip?, onDone: @escaping () -> Void) {
        self.existing = existing
        self.onDone = onDone
        let today = Calendar.current.startOfDay(for: .now)
        _name = State(initialValue: existing?.name ?? "")
        _start = State(initialValue: existing?.start ?? today)
        _end = State(initialValue: existing?.end ?? Calendar.current.date(byAdding: .day, value: 3, to: today) ?? today)
        _excludedFlights = State(initialValue: Set(existing?.excludedFlightIds ?? []))
        _excludedStays = State(initialValue: Set(existing?.excludedStayIds ?? []))
        _emoji = State(initialValue: existing?.emoji ?? "")
    }

    private var isShared: Bool { existing?.isShared == true }

    private var hasImage: Bool {
        pickedImage != nil || (existing?.hasImage == true && !removeImage)
    }

    private var preview: TripContents {
        store.contents(of: Trip(id: existing?.id ?? -1, ownerId: existing?.ownerId, shared: existing?.shared, name: nil, startDate: StayDay.string(start), endDate: StayDay.string(end), auto: false), includingExcluded: true)
    }

    var body: some View {
        Form {
            Section {
                TextField("trip.name_placeholder", text: $name)
            }
            Section {
                HStack(spacing: 14) {
                    coverPreview
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 10) {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label("trip.choose_photo", systemImage: "photo")
                        }
                        if hasImage {
                            Button("trip.remove_photo", systemImage: "trash", role: .destructive) {
                                pickedImage = nil
                                photoItem = nil
                                removeImage = true
                            }
                        }
                    }
                }
                TextField("trip.emoji_placeholder", text: $emoji)
                    .onChange(of: emoji) { _, value in
                        if value.count > 1 { emoji = String(value.suffix(1)) }
                    }
            } header: {
                Text("trip.cover")
            } footer: {
                Text("trip.cover_footer")
            }
            Section {
                DatePicker("trip.start", selection: $start, displayedComponents: .date)
                    .disabled(isShared)
                DatePicker("trip.end", selection: $end, in: start..., displayedComponents: .date)
                    .disabled(isShared)
            } footer: {
                Text("trip.range_footer")
            }
            let contents = preview
            if !isShared, !contents.flights.isEmpty || !contents.stays.isEmpty {
                Section {
                    ForEach(contents.flights) { flight in
                        toggleRow(
                            Text(verbatim: [flight.attributes?.ident ?? flight.ident, flight.presentation.map { "\($0.attributes.originIata)–\($0.attributes.destinationIata)" }].compactMap { $0 }.joined(separator: " · ")),
                            symbol: "airplane",
                            isIncluded: !excludedFlights.contains(flight.id)
                        ) { excludedFlights.formSymmetricDifference([flight.id]) }
                    }
                    ForEach(contents.stays) { stay in
                        toggleRow(Text(stay.name), symbol: "bed.double", isIncluded: !excludedStays.contains(stay.id)) {
                            excludedStays.formSymmetricDifference([stay.id])
                        }
                    }
                } header: {
                    Text("trip.contains")
                } footer: {
                    Text("trip.contains_footer")
                }
            }
            if existing != nil {
                Section {
                    Button(LocalizedStringKey(isShared ? "trip.leave" : "trip.delete"), role: .destructive) { isConfirmingDelete = true }
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
            }
        }
        .navigationTitle(LocalizedStringKey(existing == nil ? "trip.new" : "trip.edit"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("action.cancel", action: onDone)
            }
            ToolbarItem(placement: .confirmationAction) {
                if isSaving {
                    ProgressView()
                } else {
                    Button("action.save") { Task { await save() } }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .onChange(of: start) { _, value in
            if end < value { end = value }
        }
        .task(id: photoItem) {
            guard let photoItem, let data = try? await photoItem.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
            pickedImage = StayPhoto.uploadJPEG(image)
            removeImage = false
        }
        .confirmationDialog(LocalizedStringKey(isShared ? "trip.leave.confirm" : "trip.delete.confirm"), isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button(LocalizedStringKey(isShared ? "trip.leave.action" : "action.delete"), role: .destructive) {
                guard let existing else { return }
                Task {
                    await store.delete(existing)
                    onDone()
                }
            }
        }
    }

    @ViewBuilder
    private var coverPreview: some View {
        if let pickedImage, let image = UIImage(data: pickedImage) {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let existing, hasImage {
            TripCover(trip: existing, size: 64)
        } else {
            Rectangle()
                .fill(Palette.accentSoft)
                .overlay {
                    if emoji.isEmpty {
                        Image(systemName: "suitcase").foregroundStyle(Palette.inkSecondary)
                    } else {
                        Text(verbatim: emoji).font(.system(size: 32))
                    }
                }
        }
    }

    private func toggleRow(_ title: Text, symbol: String, isIncluded: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack {
                Label { title } icon: { Image(systemName: symbol) }
                    .foregroundStyle(isIncluded ? Color.primary : Palette.inkSecondary)
                Spacer()
                Image(systemName: isIncluded ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isIncluded ? Palette.accent : Palette.inkSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isIncluded ? .isSelected : [])
    }

    private func save() async {
        guard let client = store.client else { return }
        isSaving = true
        defer { isSaving = false }
        let contents = preview
        let draft = TripDraft(
            name: name.trimmingCharacters(in: .whitespaces),
            startDate: StayDay.string(start),
            endDate: StayDay.string(end),
            excludedFlightIds: isShared ? existing?.excludedFlightIds ?? [] : contents.flights.map(\.id).filter(excludedFlights.contains),
            excludedStayIds: isShared ? existing?.excludedStayIds ?? [] : contents.stays.map(\.id).filter(excludedStays.contains),
            emoji: emoji.trimmingCharacters(in: .whitespaces).nilIfEmpty,
            imageBase64: pickedImage?.base64EncodedString(),
            removeImage: removeImage
        )
        do {
            if let existing {
                _ = try await client.updateTrip(id: existing.id, draft)
                if pickedImage != nil || removeImage { ImageCache.shared.forget(existing.imageKey) }
            } else {
                _ = try await client.addTrip(draft)
            }
            await store.refreshTrips()
            onDone()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct TripTimelineView: View {
    let tripId: Int
    @Environment(FlightStore.self) private var store
    @State private var focusDay: String?
    @State private var isEditing = false
    @State private var isCreating = false
    @State private var adding: AddKind?
    @State private var isSharing = false
    @State private var showsIdeas = false
    @State private var gap: GapTarget?
    @State private var didScroll = false
    @AppStorage("timeline.hidesEmptyDays") private var hidesEmptyDays = false

    private enum AddKind: String, Identifiable {
        case activity, idea, flight, stay
        var id: String { rawValue }
    }

    var body: some View {
        if let trip = store.trips.first(where: { $0.id == tripId }) {
            timeline(store.contents(of: trip))
        } else {
            ContentUnavailableView("trips.empty.title", systemImage: "suitcase")
        }
    }

    private func timeline(_ contents: TripContents) -> some View {
        TimelineView(.everyMinute) { context in
            let timeline = TripTimeline(contents: contents, now: context.date, travel: { TravelTimes.shared.estimate($0) })
            let layout = TimelineLayout(timeline: timeline, hidesEmptyDays: hidesEmptyDays)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8, pinnedViews: .sectionHeaders) {
                        if store.isOffline {
                            OfflineNotice(since: APIClient.cachedAt("trips")).font(.subheadline)
                        }
                        ForEach(layout.leading) { row in
                            rowView(row, contents: contents).id(row.id)
                        }
                        ForEach(layout.stretches) { stretch in
                            if let stay = stretch.stay {
                                Section {
                                    days(stretch.days, contents: contents)
                                } header: {
                                    HotelCard(stay: stay, day: stretch.statusDay(focus: focusDay))
                                        .padding(.vertical, 6)
                                }
                            } else {
                                days(stretch.days, contents: contents)
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .background(Color(.systemGroupedBackground))
                .onScrollTargetVisibilityChange(idType: String.self) { ids in
                    let visible = ids.compactMap(TimelineLayout.day(of:))
                    if let day = visible.first(where: { $0 == layout.today }) ?? visible.first { focusDay = day }
                }
                .task {
                    guard !didScroll, timeline.scrollTarget != nil else { return }
                    didScroll = true
                    await Task.yield()
                    await scroll(proxy, timeline: timeline, layout: layout)
                }
                .onChange(of: store.tripTabEntries) {
                    guard timeline.todayInTrip else { return }
                    Task { await scroll(proxy, timeline: timeline, layout: layout) }
                }
                .task(id: timeline.legs) {
                    await TravelTimes.shared.request(timeline.legs)
                }
            }
        }
        .navigationTitle(contents.trip.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu {
            Button("trip.edit", systemImage: "pencil") { isEditing = true }
            Button("trip.ideas", systemImage: "lightbulb") { showsIdeas = true }
            if !contents.trip.isShared {
                Button("invite.title", systemImage: "person.badge.plus") { isSharing = true }
            }
            Button("trip.new", systemImage: "plus") { isCreating = true }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle("timeline.hide_empty_days", systemImage: hidesEmptyDays ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle", isOn: $hidesEmptyDays)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("trip.add", systemImage: "plus") {
                    Section {
                        Button("activity.add", systemImage: "figure.walk") { adding = .activity }
                        Button("idea.add", systemImage: "lightbulb") { adding = .idea }
                    }
                    Section {
                        Button("add.title", systemImage: "airplane") { adding = .flight }
                        Button("add.stay", systemImage: "bed.double") { adding = .stay }
                    }
                }
            }
        }
        .refreshable { await store.refresh() }
        .navigationDestination(isPresented: $showsIdeas) { IdeasView(tripId: contents.trip.id) }
        .sheet(isPresented: $isEditing) {
            NavigationStack { TripEditorView(existing: contents.trip) { isEditing = false } }
        }
        .sheet(isPresented: $isCreating) {
            NavigationStack { TripEditorView(existing: nil) { isCreating = false } }
        }
        .sheet(isPresented: $isSharing) {
            NavigationStack { TripShareView(trip: contents.trip) { isSharing = false } }
        }
        .sheet(item: $adding) { kind in
            switch kind {
            case .activity:
                NavigationStack { AddActivityView(trip: contents.trip, day: nil, time: nil, scheduled: true) { adding = nil } }
            case .idea:
                NavigationStack { AddActivityView(trip: contents.trip, day: nil, time: nil, scheduled: false) { adding = nil } }
            case .flight:
                AddFlightView(tripId: contents.trip.id)
            case .stay:
                NavigationStack { AddStayView(tripId: contents.trip.id) { adding = nil } }
            }
        }
        .sheet(item: $gap) { target in
            NavigationStack { GapIdeasView(contents: contents, target: target) { gap = nil } }
                .presentationDetents([.medium, .large])
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, timeline: TripTimeline, layout: TimelineLayout) async {
        guard let target = timeline.scrollTarget else { return }
        proxy.scrollTo(layout.anchor(for: target), anchor: .top)
        guard timeline.todayInTrip else { return }
        // The row only exists once the lazy stack has laid out its day, and the pinned hotel card covers the top.
        try? await Task.sleep(for: .milliseconds(50))
        proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: 0.2))
    }

    private func days(_ days: [TimelineDay], contents: TripContents) -> some View {
        ForEach(days) { day in
            DaySection(day: day.day, isToday: day.isToday, place: place(of: day.day, in: contents)) {
                ForEach(day.rows) { row in
                    rowView(row, contents: contents).id(row.id)
                }
            }
            .id(day.id)
        }
    }

    private func place(of day: String, in contents: TripContents) -> (city: String, arriving: Bool)? {
        guard let stay = contents.stays.first(where: { $0.checkIn <= day && day < $0.checkOut }), let city = stay.city else { return nil }
        return (city, stay.checkIn == day && day != contents.trip.startDate)
    }

    @ViewBuilder
    private func rowView(_ row: TimelineRow, contents: TripContents) -> some View {
        switch row {
        case .startsIn(let days):
            GapRow(text: Text("timeline.starts_in \(days)"), target: nil, onAdd: { _ in })
        case .header:
            EmptyView()
        case .item(let item, let muted):
            ItemRow(item: item)
                .opacity(muted ? 0.5 : 1)
        case .gap(_, _, let from, let to, let lead, let remaining, let travel, let target):
            GapRow(text: gapText(to.timeIntervalSince(from), lead: lead, remaining: remaining), target: target, travel: travel, isTight: (travel?.seconds ?? 0) > to.timeIntervalSince(from), height: gapHeight(to.timeIntervalSince(from))) { gap = $0 }
        case .tight(_, _, let available, let travel):
            Label {
                Text("timeline.tight \(TripClock.duration(available)) \(TripClock.duration(travel.seconds))")
            } icon: {
                Image(systemName: travel.mode.symbol)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.warning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Palette.warningSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case .morning(_, let until, let target):
            GapRow(text: Text("timeline.free_until \(TripClock.time(until, in: target.timeZone))"), target: target) { gap = $0 }
        case .evening(_, let from, let target):
            GapRow(text: Text("timeline.free_from \(TripClock.time(from, in: target.timeZone))"), target: target) { gap = $0 }
        case .freeDay(_, let target):
            GapRow(text: Text("timeline.free_day"), target: target) { gap = $0 }
        case .overlap(_, _, let seconds):
            Label {
                Text("timeline.overlap \(TripClock.duration(seconds))")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.warning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Palette.warningSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case .now(_, let date):
            NowMarker(time: TripClock.time(date, in: contents.timeZone(at: date)))
        }
    }

    private func gapText(_ seconds: TimeInterval, lead: GapLead, remaining: Bool) -> Text {
        let duration = TripClock.duration(seconds)
        return switch (lead, remaining) {
        case (.free, false): Text("timeline.free \(duration)")
        case (.free, true): Text("timeline.free_remaining \(duration)")
        case (.departure, false): Text("timeline.until_departure \(duration)")
        case (.departure, true): Text("timeline.until_departure_remaining \(duration)")
        }
    }

    private func gapHeight(_ seconds: TimeInterval) -> CGFloat {
        min(36 + CGFloat(seconds / 1800) * 6, 120)
    }
}

struct TimelineDay: Identifiable {
    let day: String
    let isToday: Bool
    var rows: [TimelineRow] = []

    var id: String { "day-\(day)" }
}

struct TimelineStretch: Identifiable {
    let stay: Stay?
    var days: [TimelineDay]

    var id: String { stay.map { "stay-\($0.id)-\(days.first?.day ?? "")" } ?? "open-\(days.first?.day ?? "")" }

    func statusDay(focus: String?) -> String {
        if let focus, days.contains(where: { $0.day == focus }) { return focus }
        return days.first?.day ?? stay?.checkIn ?? ""
    }
}

struct TimelineLayout {
    var leading: [TimelineRow] = []
    var stretches: [TimelineStretch] = []

    init(timeline: TripTimeline, hidesEmptyDays: Bool = false) {
        var days: [TimelineDay] = []
        for row in timeline.rows {
            if case .header(let day, let isToday) = row {
                days.append(TimelineDay(day: day, isToday: isToday))
            } else if days.isEmpty {
                leading.append(row)
            } else {
                days[days.count - 1].rows.append(row)
            }
        }
        if hidesEmptyDays {
            days.removeAll { day in !day.rows.contains { if case .item = $0 { true } else { false } } }
        }
        let stays = timeline.contents.stays
        for day in days {
            let stay = stays.first { $0.checkIn <= day.day && day.day < $0.checkOut }
            if let last = stretches.indices.last, stretches[last].stay?.id == stay?.id {
                stretches[last].days.append(day)
            } else {
                stretches.append(TimelineStretch(stay: stay, days: [day]))
            }
        }
    }

    var today: String? { stretches.lazy.flatMap(\.days).first(where: \.isToday)?.day }

    func anchor(for rowId: String) -> String {
        stretches.lazy.flatMap(\.days).first { $0.rows.contains { $0.id == rowId } }?.id ?? rowId
    }

    static func day(of id: String) -> String? {
        id.hasPrefix("day-") ? String(id.dropFirst(4)) : nil
    }
}

private struct DaySection<Content: View>: View {
    let day: String
    let isToday: Bool
    let place: (city: String, arriving: Bool)?
    @ViewBuilder var content: Content

    private static var badgeWidth: CGFloat { 40 }
    private static var indent: CGFloat { 52 }

    var body: some View {
        let date = StayDay.date(day)
        let weekday = date?.formatted(.dateTime.weekday(.wide)) ?? day
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Group {
                    if isToday {
                        Text("timeline.today \(weekday)")
                    } else {
                        Text(verbatim: weekday)
                    }
                }
                .font(.headline)
                if let place {
                    Text(verbatim: place.arriving ? "→ \(place.city)" : place.city)
                        .font(.subheadline)
                        .foregroundStyle(Palette.inkSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.top, 2)
            content
        }
        .padding(.leading, Self.indent)
        .padding(.top, 14)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topLeading) {
            Rectangle()
                .fill(Color(.systemGray4))
                .frame(width: 2)
                .padding(.top, 58)
                .padding(.leading, Self.badgeWidth / 2 - 1)
        }
        .overlay(alignment: .topLeading) {
            VStack(spacing: 0) {
                Text(verbatim: date?.formatted(.dateTime.day()) ?? "")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(isToday ? Palette.critical : .primary)
                Text(verbatim: date?.formatted(.dateTime.month(.abbreviated)).uppercased() ?? "")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Palette.inkSecondary)
            }
            .monospacedDigit()
            .frame(width: Self.badgeWidth)
            .padding(.top, 10)
            .accessibilityHidden(true)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(.systemGray4))
                .frame(height: 1)
                .padding(.horizontal, -16)
        }
    }
}

private struct GapRow: View {
    let text: Text
    let target: GapTarget?
    var travel: TravelEstimate?
    var isTight = false
    var height: CGFloat = 36
    let onAdd: (GapTarget) -> Void

    var body: some View {
        HStack(spacing: 12) {
            DottedLine()
                .stroke(Palette.inkSecondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1.5, 4]))
                .frame(width: 2)
                .padding(.leading, 22)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    text.foregroundStyle(Palette.inkSecondary)
                    if let travel, travel.seconds > 0 {
                        Text(verbatim: "·").foregroundStyle(Palette.inkSecondary)
                        TravelLabel(estimate: travel, isTight: isTight)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    text.foregroundStyle(Palette.inkSecondary)
                    if let travel, travel.seconds > 0 {
                        TravelLabel(estimate: travel, isTight: isTight)
                    }
                }
            }
            .font(.subheadline)
            .monospacedDigit()
            Spacer(minLength: 8)
            if let target {
                Button("timeline.fill_gap", systemImage: "plus") { onAdd(target) }
                    .labelStyle(.iconOnly)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.inkSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .frame(minHeight: height)
    }
}

private nonisolated struct DottedLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}

private struct NowMarker: View {
    let time: String

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: time)
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .frame(width: 44, alignment: .leading)
            Circle().frame(width: 7, height: 7)
            Rectangle().frame(height: 1.5)
        }
        .foregroundStyle(Palette.critical)
        .padding(.leading, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("timeline.now \(time)"))
    }
}

private struct ItemRow: View {
    let item: TimelineItem

    var body: some View {
        switch item.entry {
        case .flight(let flight, let p):
            NavigationLink(value: flight.id) {
                FlightCard(flight: p).card()
            }
            .buttonStyle(.plain)
        case .checkIn(let stay):
            NavigationLink(value: StayRoute(id: stay.id)) {
                TimedRow(start: item.start, end: nil, zone: item.timeZone, title: Text("stay.check_in"), subtitle: Text(verbatim: stay.name), symbol: "key")
            }
            .buttonStyle(.plain)
        case .checkOut(let stay):
            NavigationLink(value: StayRoute(id: stay.id)) {
                TimedRow(start: item.start, end: nil, zone: item.timeZone, title: Text("stay.check_out"), subtitle: Text(verbatim: stay.name), symbol: "door.left.hand.open")
            }
            .buttonStyle(.plain)
        case .activity(let activity):
            NavigationLink(value: ActivityRoute(id: activity.id)) {
                TimedRow(start: item.start, end: item.end, zone: item.timeZone, title: Text(activity.name), subtitle: Text(verbatim: activitySubtitle(activity)), symbol: nil) {
                    if activity.hasImage {
                        ActivityImage(activity: activity)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func activitySubtitle(_ activity: TripActivity) -> String {
        [activity.city, TripClock.duration(TimeInterval(activity.durationMinutes * 60))].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct TimedRow<Trailing: View>: View {
    let start: Date
    let end: Date?
    let zone: TimeZone
    let title: Text
    let subtitle: Text
    let symbol: String?
    @ViewBuilder var trailing: Trailing

    init(start: Date, end: Date?, zone: TimeZone, title: Text, subtitle: Text, symbol: String?, @ViewBuilder trailing: () -> Trailing) {
        self.start = start
        self.end = end
        self.zone = zone
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: TripClock.time(start, in: zone)).font(.body.weight(.semibold))
                if let end, end > start {
                    Text(verbatim: TripClock.time(end, in: zone)).font(.subheadline).foregroundStyle(Palette.inkSecondary)
                }
            }
            .monospacedDigit()
            .fixedSize()
            .frame(minWidth: 48, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                title.font(.body.weight(.semibold)).lineLimit(2)
                HStack(spacing: 4) {
                    if let symbol { Image(systemName: symbol) }
                    subtitle.lineLimit(1)
                }
                .font(.subheadline)
                .foregroundStyle(Palette.inkSecondary)
            }
            Spacer(minLength: 0)
            trailing
        }
        .card()
    }
}

private extension TimedRow where Trailing == EmptyView {
    init(start: Date, end: Date?, zone: TimeZone, title: Text, subtitle: Text, symbol: String?) {
        self.init(start: start, end: end, zone: zone, title: title, subtitle: subtitle, symbol: symbol) { EmptyView() }
    }
}

private struct HotelCard: View {
    let stay: Stay
    let day: String

    var body: some View {
        NavigationLink(value: StayRoute(id: stay.id)) {
            HStack(spacing: 10) {
                StayImage(stay: stay)
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(stay.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    status.font(.caption).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if stay.provider != nil {
                    ProviderIcon(provider: stay.provider)
                }
            }
            .padding(10)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
    }

    private var status: Text {
        let today = StayDay.string(.now)
        if day == stay.checkIn {
            let time = stay.checkInTime ?? "15:00"
            return day == today ? Text("hotel.check_in_today \(time)") : Text("hotel.check_in_on \(dayLabel(stay.checkIn)) \(time)")
        }
        if day == stay.checkOut {
            let time = stay.checkOutTime ?? "11:00"
            return day == today ? Text("hotel.check_out_today \(time)") : Text("hotel.check_out_on \(dayLabel(stay.checkOut)) \(time)")
        }
        if day < stay.checkIn {
            return Text("hotel.check_in_on \(dayLabel(stay.checkIn)) \(stay.checkInTime ?? "15:00")")
        }
        let night = (StayDay.date(stay.checkIn).flatMap { start in StayDay.date(day).map { Calendar.current.dateComponents([.day], from: start, to: $0).day ?? 0 } } ?? 0) + 1
        return Text("hotel.night \(night) \(stay.nights)")
    }

    private func dayLabel(_ day: String) -> String {
        StayDay.date(day)?.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) ?? day
    }
}

extension View {
    func card() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct TripShareView: View {
    let trip: Trip
    let onDone: () -> Void
    @Environment(FlightStore.self) private var store
    @State private var shares: [TripShare] = []
    @State private var label = ""
    @State private var created: TripShare?
    @State private var isCreating = false
    @State private var copiedAt: Date?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                TextField("invite.label_placeholder", text: $label)
                Button("invite.create", systemImage: "link.badge.plus") { Task { await create() } }
                    .disabled(isCreating)
            } footer: {
                Text("invite.create_footer")
            }
            if let url = created?.url.flatMap(URL.init(string:)) {
                Section("invite.new_link") {
                    ShareLink(item: url, message: Text("invite.message \(trip.displayName)")) {
                        Label("invite.send", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        UIPasteboard.general.url = url
                        copiedAt = .now
                    } label: {
                        Label(LocalizedStringKey(copiedAt == nil ? "invite.copy" : "stay.copied"), systemImage: copiedAt == nil ? "doc.on.doc" : "checkmark")
                    }
                    .task(id: copiedAt) {
                        guard copiedAt != nil else { return }
                        try? await Task.sleep(for: .seconds(2))
                        copiedAt = nil
                    }
                }
            }
            if !shares.isEmpty {
                Section {
                    ForEach(shares) { share in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(share.label ?? String(localized: "invite.unnamed"))
                            Group {
                                if let seen = share.lastSeenAt {
                                    Text("invite.last_seen \(seen.formatted(.relative(presentation: .named)))")
                                } else {
                                    Text("invite.not_opened")
                                }
                            }
                            .font(.subheadline)
                            .foregroundStyle(Palette.inkSecondary)
                        }
                        .swipeActions {
                            Button("invite.revoke", systemImage: "xmark.circle", role: .destructive) {
                                Task { await revoke(share) }
                            }
                        }
                    }
                } header: {
                    Text("invite.active")
                } footer: {
                    Text("invite.revoke_footer")
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
            }
        }
        .navigationTitle("invite.title")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("action.done", action: onDone)
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let client = store.client else { return }
        do {
            shares = try await client.shares(tripId: trip.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func create() async {
        guard let client = store.client else { return }
        isCreating = true
        defer { isCreating = false }
        do {
            created = try await client.createShare(tripId: trip.id, label: label.trimmingCharacters(in: .whitespaces).nilIfEmpty)
            label = ""
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func revoke(_ share: TripShare) async {
        guard let client = store.client else { return }
        do {
            try await client.revokeShare(id: share.id)
            shares.removeAll { $0.id == share.id }
            if created?.id == share.id { created = nil }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
