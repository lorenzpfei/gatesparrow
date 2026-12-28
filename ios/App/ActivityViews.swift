import CoreLocation
import SwiftUI

struct ActivityImage: View {
    let activity: TripActivity

    var body: some View {
        CachedImage(key: activity.imageKey, isAvailable: activity.hasImage) { try await $0.activityImage(id: activity.id) }
    }
}

struct ActivityForm {
    var tripId: Int
    var name = ""
    var url: String?
    var address = ""
    var city: String?
    var countryCode: String?
    var latitude: Double?
    var longitude: Double?
    var timeZone: String?
    var isScheduled: Bool
    var date: Date
    var startTime: Date
    var durationMinutes = 60
    var durationFromSite = false
    var openingHours: [OpeningHours] = []
    var notes = ""
    var imageUrl: String?
    var imageUrls: [String] = []
    var imageData: Data?
    var sessions: [ActivitySession] = []
    var session: ActivitySession?

    init(trip: Trip, day: String?, time: String?, scheduled: Bool) {
        tripId = trip.id
        isScheduled = scheduled
        date = day.flatMap(StayDay.date) ?? Self.defaultDay(trip)
        startTime = StayDay.time(time ?? "10:00") ?? .now
    }

    init(activity: TripActivity, trip: Trip) {
        self.init(trip: trip, day: activity.date, time: activity.startTime, scheduled: !activity.isIdea)
        name = activity.name
        url = activity.url
        address = activity.address ?? ""
        city = activity.city
        countryCode = activity.countryCode
        latitude = activity.latitude
        longitude = activity.longitude
        timeZone = activity.timeZone
        durationMinutes = activity.durationMinutes
        openingHours = activity.openingHours
        notes = activity.notes ?? ""
    }

    mutating func apply(_ preview: ActivityPreview) {
        name = preview.name ?? name
        url = preview.url
        address = preview.address ?? address
        city = preview.city
        countryCode = preview.countryCode
        latitude = preview.latitude
        longitude = preview.longitude
        imageUrl = preview.imageUrl
        imageUrls = preview.imageUrls ?? [preview.imageUrl].compactMap { $0 }
        openingHours = preview.openingHours
        if let minutes = preview.durationMinutes {
            durationMinutes = minutes
            durationFromSite = true
        }
        if let day = preview.date.flatMap(StayDay.date) {
            date = day
            isScheduled = true
        }
        if let time = StayDay.time(preview.startTime) { startTime = time }
    }

    var needsSession: Bool { sessions.count > 1 && session == nil && address.isEmpty }

    mutating func offer(_ sessions: [ActivitySession], in trip: Trip, on day: String?) {
        self.sessions = sessions.filter { trip.startDate <= $0.date && $0.date <= trip.endDate }
        let sameDay = self.sessions.filter { $0.date == day }
        if let only = sameDay.count == 1 ? sameDay.first : self.sessions.count == 1 ? self.sessions.first : nil {
            choose(only)
        }
    }

    mutating func choose(_ session: ActivitySession) {
        self.session = session
        date = StayDay.date(session.date) ?? date
        startTime = StayDay.time(session.startTime) ?? startTime
        isScheduled = true
        if let minutes = session.durationMinutes {
            durationMinutes = minutes
            durationFromSite = true
        }
        guard session.address != nil || session.city != nil else { return }
        address = session.address ?? ""
        city = session.city
        latitude = nil
        longitude = nil
        timeZone = nil
    }

    mutating func locate(near center: CLLocationCoordinate2D?) async {
        if let latitude, let longitude {
            guard address.isEmpty, !name.isEmpty,
                  let match = await PlaceSearch.first(name, near: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), within: 2_000, orUpTo: 2_000)
            else { return }
            address = match.address ?? ""
            city = city ?? match.city
            countryCode = match.countryCode ?? countryCode
            timeZone = match.timeZone ?? timeZone
            return
        }
        let byName = ([name] + [city].compactMap { $0 }).filter { !$0.isEmpty }.joined(separator: ", ")
        for query in [address, byName] where !query.isEmpty {
            guard let match = await PlaceSearch.first(query, near: center), match.fits(address) else { continue }
            latitude = match.latitude
            longitude = match.longitude
            if address.isEmpty { address = match.address ?? "" }
            city = city ?? match.city
            countryCode = match.countryCode ?? countryCode
            timeZone = match.timeZone ?? timeZone
            return
        }
    }

    private static func defaultDay(_ trip: Trip) -> Date {
        let today = Calendar.current.startOfDay(for: .now)
        guard let start = trip.start, let end = trip.end else { return today }
        return (start...end).contains(today) ? today : start
    }
}

struct AddActivityView: View {
    private enum Phase { case link, loading, edit(ActivityForm) }

    let trip: Trip
    let day: String?
    let time: String?
    let scheduled: Bool
    var initialLink: String?
    let onDone: () -> Void
    @Environment(FlightStore.self) private var store
    @State private var phase = Phase.link
    @State private var link = ""

    var body: some View {
        Group {
            switch phase {
            case .link:
                linkForm
            case .loading:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("activity.loading").foregroundStyle(Palette.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .edit(let form):
                ActivityEditorView(form: form, trip: trip, existing: nil, onDone: onDone)
            }
        }
        .navigationTitle("activity.add")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let initialLink, link.isEmpty else { return }
            link = initialLink
            await load()
        }
        .toolbar {
            if isLinkPhase {
                ToolbarItem(placement: .cancellationAction) {
                    Button("action.cancel", action: onDone)
                }
            }
        }
    }

    private var isLinkPhase: Bool {
        if case .link = phase { return true }
        return false
    }

    private var emptyForm: ActivityForm {
        ActivityForm(trip: trip, day: day, time: time, scheduled: scheduled)
    }

    private var linkForm: some View {
        Form {
            Section {
                TextField("activity.link_placeholder", text: $link, axis: .vertical)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                PasteButton(payloadType: String.self) { texts in
                    guard let text = texts.first else { return }
                    Task { @MainActor in
                        link = text
                        await load()
                    }
                }
            } footer: {
                Text("activity.link_footer")
            }
            Section {
                Button("stay.continue") { Task { await load() } }
                    .disabled(StayLinks.firstURL(in: link) == nil)
                Button("activity.without_link") { phase = .edit(emptyForm) }
            }
        }
    }

    private func load() async {
        guard let url = StayLinks.firstURL(in: link), let client = store.client else { return }
        phase = .loading
        var form = emptyForm
        form.url = url.absoluteString
        async let rendering = PageScraper.render(url)
        let loaded = await ActivityPage.load(url)
        var page = loaded
        if !ActivityPage.isMap(loaded?.url ?? url), let rendered = await rendering { page = rendered }
        let pageURL = page?.url ?? url
        if let preview = try? await client.previewActivity(url: pageURL.absoluteString, html: page?.html) {
            form.apply(preview)
            form.offer(preview.sessions ?? [], in: trip, on: day)
        }
        form.imageUrl = nil
        for candidate in form.imageUrls.compactMap({ URL(string: $0, relativeTo: pageURL)?.absoluteURL }) {
            guard let data = await StayPhoto.download(candidate) else { continue }
            form.imageUrl = candidate.absoluteString
            form.imageData = data
            break
        }
        if form.name.isEmpty || form.imageData == nil {
            let metadata = await LinkMetadata.load(pageURL)
            if form.name.isEmpty { form.name = metadata.title ?? "" }
            if form.imageData == nil { form.imageData = metadata.image }
        }
        if form.name.isEmpty {
            form.name = url.host()?.replacing(#/^www\./#, with: "") ?? ""
        } else if (form.latitude == nil || form.address.isEmpty) && !form.needsSession {
            await form.locate(near: store.contents(of: trip).searchCenter(on: form.date))
        }
        phase = .edit(form)
    }
}

struct ActivityEditorView: View {
    let trip: Trip
    let existing: TripActivity?
    let onDone: () -> Void
    @Environment(FlightStore.self) private var store
    @State private var form: ActivityForm
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var farPlace: FarPlace?
    private let initialAddress: String

    private static let durations = [15, 30, 45, 60, 75, 90, 120, 150, 180, 240, 300, 360, 480, 600]

    init(form: ActivityForm, trip: Trip, existing: TripActivity?, onDone: @escaping () -> Void) {
        self.trip = trip
        self.existing = existing
        self.onDone = onDone
        _form = State(initialValue: form)
        initialAddress = form.address
    }

    private var selectedTrip: Trip {
        store.trips.first { $0.id == form.tripId } ?? trip
    }

    private var selectableTrips: [Trip] {
        existing == nil ? store.trips : store.trips.filter { $0.ownerId == trip.ownerId }
    }

    private var dateRange: ClosedRange<Date> {
        let start = min(selectedTrip.start ?? form.date, form.date)
        let end = max(selectedTrip.end ?? form.date, form.date)
        return start...end
    }

    var body: some View {
        Form {
            if form.imageData != nil || form.imageUrl != nil || existing?.hasImage == true {
                Section {
                    image
                        .frame(height: 180)
                        .clipped()
                        .listRowInsets(EdgeInsets())
                }
            }
            Section {
                TextField("activity.name_placeholder", text: $form.name)
                if selectableTrips.count > 1 {
                    Picker("activity.trip", selection: $form.tripId) {
                        ForEach(selectableTrips) { Text($0.displayName).tag($0.id) }
                    }
                }
            }
            if form.sessions.count > 1 {
                Section {
                    Picker("activity.session", selection: $form.session) {
                        if form.session == nil { Text("activity.session_none").tag(ActivitySession?.none) }
                        ForEach(form.sessions, id: \.self) { Text(verbatim: sessionLabel($0)).tag(Optional($0)) }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    Text("activity.sessions_footer")
                }
            }
            Section {
                Toggle("activity.scheduled", isOn: $form.isScheduled)
                if form.isScheduled {
                    DatePicker("activity.day", selection: $form.date, in: dateRange, displayedComponents: .date)
                    DatePicker("activity.start", selection: $form.startTime, displayedComponents: .hourAndMinute)
                }
                Picker("activity.duration", selection: $form.durationMinutes) {
                    ForEach(Set(Self.durations + [form.durationMinutes]).sorted(), id: \.self) { minutes in
                        Text(verbatim: TripClock.duration(TimeInterval(minutes * 60))).tag(minutes)
                    }
                }
            } footer: {
                if !form.isScheduled {
                    Text("activity.idea_footer")
                } else if form.durationFromSite {
                    Text("activity.duration_from_site")
                }
            }
            if !form.openingHours.isEmpty {
                Section("activity.opening_hours") {
                    OpeningHoursRows(hours: form.openingHours)
                }
            }
            Section("stay.address") {
                TextField("activity.address_placeholder", text: $form.address, axis: .vertical)
                    .lineLimit(2...4)
            }
            Section("activity.notes") {
                TextField("activity.notes_placeholder", text: $form.notes, axis: .vertical)
                    .lineLimit(3...8)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
            }
        }
        .onChange(of: form.session) { _, session in
            if let session { form.choose(session) }
        }
        .farPlaceConfirmation($farPlace) { Task { await save(confirmed: true) } }
        .navigationTitle(LocalizedStringKey(existing == nil ? "activity.add" : "activity.edit"))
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
                        .disabled(form.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    @ViewBuilder
    private var image: some View {
        if let data = form.imageData, let picture = UIImage(data: data) {
            Image(uiImage: picture).resizable().scaledToFill()
        } else if let url = form.imageUrl.flatMap(URL.init(string:)) {
            AsyncImage(url: url) { picture in
                picture.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(Palette.accentSoft)
            }
        } else if let existing {
            ActivityImage(activity: existing)
        }
    }

    private func sessionLabel(_ session: ActivitySession) -> String {
        let day = StayDay.date(session.date)?.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) ?? session.date
        return [[day, session.startTime].compactMap { $0 }.joined(separator: ", "), session.city].compactMap { $0 }.joined(separator: " · ")
    }

    private func save(confirmed: Bool = false) async {
        guard let client = store.client else { return }
        isSaving = true
        defer { isSaving = false }
        var form = form
        form.address = form.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !form.address.isEmpty && form.address != initialAddress {
            form.latitude = nil
            form.longitude = nil
        }
        if form.latitude == nil {
            await form.locate(near: store.contents(of: selectedTrip).searchCenter(on: form.date))
        }
        let address = form.address
        if form.timeZone == nil || form.latitude == nil,
           let place = await StayGeocoder.place(address: form.latitude == nil ? address.nilIfEmpty : nil, latitude: form.latitude, longitude: form.longitude),
           form.latitude != nil || PlaceSearch.place(postalCode: place.postalCode, city: place.city, countryCode: place.countryCode, fits: address) {
            form.latitude = form.latitude ?? place.latitude
            form.longitude = form.longitude ?? place.longitude
            form.city = form.city ?? place.city
            form.countryCode = place.countryCode ?? form.countryCode
            form.timeZone = place.timeZone ?? form.timeZone
        }
        let isMoved = form.latitude != existing?.latitude || (form.isScheduled ? StayDay.string(form.date) : nil) != existing?.date
        if !confirmed, isMoved, let latitude = form.latitude, let longitude = form.longitude,
           let far = FarPlace.activity(at: Place(latitude: latitude, longitude: longitude), on: form.isScheduled ? StayDay.string(form.date) : nil, in: store.contents(of: selectedTrip)) {
            farPlace = far
            return
        }
        let draft = ActivityDraft(
            tripId: form.tripId,
            name: form.name.trimmingCharacters(in: .whitespaces),
            url: form.url,
            address: address.nilIfEmpty,
            city: form.city,
            countryCode: form.countryCode,
            latitude: form.latitude,
            longitude: form.longitude,
            timeZone: form.timeZone,
            date: form.isScheduled ? StayDay.string(form.date) : nil,
            startTime: form.isScheduled ? StayDay.timeString(form.startTime) : nil,
            durationMinutes: form.durationMinutes,
            openingHours: form.openingHours,
            notes: form.notes.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            imageUrl: form.imageData == nil ? form.imageUrl : nil,
            imageBase64: form.imageData?.base64EncodedString()
        )
        do {
            if let existing {
                let saved = try await client.updateActivity(id: existing.id, draft)
                if draft.imageUrl != nil || draft.imageBase64 != nil {
                    ImageCache.shared.forget(saved.imageKey)
                }
            } else {
                _ = try await client.addActivity(draft)
            }
            await store.refreshTrips()
            onDone()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct OpeningHoursRows: View {
    let hours: [OpeningHours]

    var body: some View {
        ForEach(hours, id: \.self) { entry in
            LabeledContent(entry.dayLabel) {
                Text(verbatim: "\(entry.opens)–\(entry.closes)").monospacedDigit()
            }
        }
    }
}

struct ActivityDetailView: View {
    let activityId: Int
    @Environment(FlightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editing: EditingForm?
    @State private var isConfirmingDelete = false

    private var activity: TripActivity? { store.activities.first { $0.id == activityId } }
    private var trip: Trip? { activity.flatMap { activity in store.trips.first { $0.id == activity.tripId } } }

    var body: some View {
        List {
            if let activity {
                if activity.hasImage {
                    Section {
                        ActivityImage(activity: activity)
                            .frame(height: 220)
                            .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(activity.name).font(.title2.weight(.bold))
                        if let city = activity.city {
                            Text(city).foregroundStyle(Palette.inkSecondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                Section {
                    if let day = activity.date {
                        LabeledContent("activity.day") {
                            Text(verbatim: StayDay.date(day)?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? day)
                        }
                        if let start = activity.startTime {
                            LabeledContent("activity.time") {
                                Text(verbatim: "\(start)–\(endTime(activity) ?? "")").monospacedDigit()
                            }
                        }
                    } else {
                        Text("activity.unscheduled").foregroundStyle(Palette.inkSecondary)
                        if let trip {
                            Button("activity.schedule", systemImage: "calendar.badge.plus") {
                                var form = ActivityForm(activity: activity, trip: trip)
                                form.isScheduled = true
                                editing = EditingForm(form: form)
                            }
                        }
                    }
                    LabeledContent("activity.duration") {
                        Text(verbatim: TripClock.duration(TimeInterval(activity.durationMinutes * 60)))
                    }
                }
                if !activity.openingHours.isEmpty {
                    Section("activity.opening_hours") {
                        OpeningHoursRows(hours: activity.openingHours)
                    }
                }
                AddressSection(name: activity.name, address: activity.address, coordinate: activity.coordinate)
                if let notes = activity.notes {
                    Section("activity.notes") {
                        Text(notes).textSelection(.enabled)
                    }
                }
                if let url = activity.url.flatMap(URL.init(string:)) {
                    Section {
                        Link(destination: url) {
                            Label("activity.open_link", systemImage: "arrow.up.right.square")
                        }
                    }
                }
            }
        }
        .navigationTitle(activity?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let activity, let trip {
                ToolbarItem(placement: .primaryAction) {
                    Button("action.edit") { editing = EditingForm(form: ActivityForm(activity: activity, trip: trip)) }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("action.delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                }
            }
        }
        .confirmationDialog("activity.delete.confirm", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("action.delete", role: .destructive) {
                guard let activity else { return }
                Task {
                    await store.delete(activity)
                    dismiss()
                }
            }
        }
        .sheet(item: $editing) { item in
            if let trip {
                NavigationStack {
                    ActivityEditorView(form: item.form, trip: trip, existing: activity) { editing = nil }
                }
            }
        }
    }

    private func endTime(_ activity: TripActivity) -> String? {
        guard let start = StayDay.time(activity.startTime) else { return nil }
        return StayDay.timeString(start.addingTimeInterval(TimeInterval(activity.durationMinutes * 60)))
    }
}

private struct EditingForm: Identifiable {
    let id = UUID()
    let form: ActivityForm
}

private struct ActivityRow: View {
    let activity: TripActivity

    var body: some View {
        HStack(spacing: 12) {
            ActivityImage(activity: activity)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(activity.name).font(.headline).lineLimit(2)
                Text(verbatim: [activity.city, TripClock.duration(TimeInterval(activity.durationMinutes * 60))].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(Palette.inkSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

struct IdeasView: View {
    let tripId: Int
    @Environment(FlightStore.self) private var store
    @State private var isAdding = false

    private var trip: Trip? { store.trips.first { $0.id == tripId } }

    var body: some View {
        Group {
            if let trip {
                let ideas = store.contents(of: trip).ideas
                if ideas.isEmpty {
                    ContentUnavailableView("ideas.empty.title", systemImage: "lightbulb", description: Text("ideas.empty.description"))
                } else {
                    List {
                        Section {
                            ForEach(ideas) { idea in
                                NavigationLink(value: ActivityRoute(id: idea.id)) { ActivityRow(activity: idea) }
                                    .swipeActions {
                                        Button("action.delete", systemImage: "trash", role: .destructive) {
                                            Task { await store.delete(idea) }
                                        }
                                    }
                            }
                        } footer: {
                            Text("ideas.footer")
                        }
                    }
                }
            }
        }
        .navigationTitle("trip.ideas")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("activity.add", systemImage: "plus") { isAdding = true }
            }
        }
        .sheet(isPresented: $isAdding) {
            if let trip {
                NavigationStack { AddActivityView(trip: trip, day: nil, time: nil, scheduled: false) { isAdding = false } }
            }
        }
    }
}

struct IdeaFit: Identifiable, Hashable {
    enum Verdict: Hashable { case fits, tooLong, closedThatDay, closedDuringGap }

    let idea: TripActivity
    let start: Date
    let travelIn: TravelEstimate?
    let verdict: Verdict

    var id: Int { idea.id }

    init(idea: TripActivity, target: GapTarget, travel: (TravelLeg) -> TravelEstimate?) {
        self.idea = idea
        let zone = idea.timeZone.flatMap(TimeZone.init(identifier:)) ?? target.timeZone
        let place = Place(idea.coordinate)
        let travelIn = target.before.flatMap { from in place.map { TravelLeg(from: from, to: $0) } }.flatMap(travel)
        let travelOut = place.flatMap { from in target.after.map { TravelLeg(from: from, to: $0) } }.flatMap(travel)
        let duration = TimeInterval(idea.durationMinutes * 60)
        var start = TripClock.roundedUp(target.from.addingTimeInterval(travelIn?.seconds ?? 0))
        var verdict = Verdict.fits
        if !idea.openingHours.isEmpty, let weekday = TripClock.weekday(target.day) {
            let windows = idea.openingHours.filter { $0.days.contains(weekday) }.compactMap { hours -> (opens: Date, closes: Date)? in
                guard let opens = TripClock.moment(target.day, hours.opens, in: zone), let closes = TripClock.moment(target.day, hours.closes, in: zone) else { return nil }
                return (opens, closes > opens ? closes : closes.addingTimeInterval(86_400))
            }
            if windows.isEmpty {
                verdict = .closedThatDay
            } else if let window = windows.first(where: { max(start, $0.opens).addingTimeInterval(duration) <= $0.closes }) {
                start = max(start, window.opens)
            } else {
                verdict = .closedDuringGap
            }
        }
        if verdict == .fits, start.addingTimeInterval(duration + (travelOut?.seconds ?? 0)) > target.to {
            verdict = .tooLong
        }
        self.start = start
        self.travelIn = travelIn
        self.verdict = verdict
    }

    static func legs(_ ideas: [TripActivity], target: GapTarget) -> [TravelLeg] {
        ideas.compactMap { Place($0.coordinate) }.flatMap { place in
            [target.before.map { TravelLeg(from: $0, to: place) }, target.after.map { TravelLeg(from: place, to: $0) }].compactMap { $0 }
        }
    }
}

struct GapIdeasView: View {
    let contents: TripContents
    let target: GapTarget
    let onDone: () -> Void
    @State private var isAddingLink = false
    @State private var scheduling: IdeaFit?

    var body: some View {
        let fits = contents.ideas.map { IdeaFit(idea: $0, target: target, travel: { TravelTimes.shared.estimate($0) }) }
        let matching = fits.filter { $0.verdict == .fits }
        let other = fits.filter { $0.verdict != .fits }
        List {
            Section {
                Button("activity.add_from_link", systemImage: "link") { isAddingLink = true }
            } footer: {
                Text("gap.range \(TripClock.time(target.from, in: target.timeZone)) \(TripClock.time(target.to, in: target.timeZone)) \(TripClock.duration(target.to.timeIntervalSince(target.from)))")
            }
            if !matching.isEmpty {
                Section("gap.fits") {
                    ForEach(matching) { row($0) }
                }
            }
            if !other.isEmpty {
                Section("gap.does_not_fit") {
                    ForEach(other) { row($0) }
                }
            }
        }
        .navigationTitle(Text(verbatim: StayDay.date(target.day)?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? target.day))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("action.cancel", action: onDone)
            }
        }
        .task(id: target) {
            await TravelTimes.shared.request(IdeaFit.legs(contents.ideas, target: target))
        }
        .navigationDestination(isPresented: $isAddingLink) {
            AddActivityView(trip: contents.trip, day: target.day, time: target.time, scheduled: true, onDone: onDone)
        }
        .navigationDestination(item: $scheduling) { fit in
            ActivityEditorView(form: scheduled(fit), trip: contents.trip, existing: fit.idea, onDone: onDone)
        }
    }

    private func row(_ fit: IdeaFit) -> some View {
        Button { scheduling = fit } label: {
            HStack(spacing: 12) {
                ActivityImage(activity: fit.idea)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(fit.idea.name).font(.headline).lineLimit(2)
                    HStack(spacing: 6) {
                        verdictText(fit)
                        if fit.verdict == .fits, let travel = fit.travelIn, travel.seconds > 0 {
                            TravelLabel(estimate: travel)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Palette.inkSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func verdictText(_ fit: IdeaFit) -> Text {
        let zone = target.timeZone
        let end = fit.start.addingTimeInterval(TimeInterval(fit.idea.durationMinutes * 60))
        return switch fit.verdict {
        case .fits: Text(verbatim: "\(TripClock.time(fit.start, in: zone))–\(TripClock.time(end, in: zone))")
        case .tooLong: Text("gap.too_long \(TripClock.duration(TimeInterval(fit.idea.durationMinutes * 60)))")
        case .closedThatDay: Text("gap.closed_that_day")
        case .closedDuringGap: Text("gap.closed_during_gap")
        }
    }

    private func scheduled(_ fit: IdeaFit) -> ActivityForm {
        var form = ActivityForm(activity: fit.idea, trip: contents.trip)
        form.isScheduled = true
        form.date = StayDay.date(target.day) ?? form.date
        let start = fit.verdict == .fits ? TripClock.time(fit.start, in: target.timeZone) : target.time
        form.startTime = StayDay.time(start) ?? form.startTime
        return form
    }
}

struct SharedLinkView: View {
    let link: String
    let onDone: () -> Void
    @Environment(FlightStore.self) private var store

    var body: some View {
        List {
            Section {
                if let trip = store.currentTrip {
                    NavigationLink {
                        AddActivityView(trip: trip, day: nil, time: nil, scheduled: false, initialLink: link, onDone: onDone)
                    } label: {
                        Label("shared.as_activity", systemImage: "ticket")
                    }
                }
                NavigationLink {
                    AddStayView(initialLink: link, onDone: onDone)
                } label: {
                    Label("shared.as_stay", systemImage: "bed.double")
                }
            } footer: {
                if store.currentTrip == nil {
                    Text("shared.no_trip")
                }
            }
        }
        .navigationTitle("shared.title")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("action.cancel", action: onDone)
            }
        }
    }
}
