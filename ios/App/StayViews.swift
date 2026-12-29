import MapKit
import SwiftUI

struct StayRoute: Hashable {
    let id: Int
}

struct StayForm {
    var name = ""
    var checkIn = Calendar.current.startOfDay(for: .now)
    var checkOut = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now)) ?? .now
    var address = ""
    var url: String?
    var provider: String?
    var city: String?
    var countryCode: String?
    var latitude: Double?
    var longitude: Double?
    var imageUrl: String?
    var imageData: Data?
    var hasDates = false
    var checkInTime: Date?
    var checkOutTime: Date?
    var directions = ""
    var checkInNotes = ""

    init() {}

    init(stay: Stay) {
        name = stay.name
        checkIn = stay.checkInDate ?? checkIn
        checkOut = stay.checkOutDate ?? checkOut
        checkInTime = StayDay.time(stay.checkInTime)
        checkOutTime = StayDay.time(stay.checkOutTime)
        directions = stay.directions ?? ""
        checkInNotes = stay.checkInNotes ?? ""
        address = stay.address ?? ""
        url = stay.url
        provider = stay.provider
        city = stay.city
        countryCode = stay.countryCode
        latitude = stay.latitude
        longitude = stay.longitude
    }

    init(preview: StayPreview) {
        name = preview.name ?? ""
        if let start = preview.checkIn.flatMap(StayDay.date), let end = preview.checkOut.flatMap(StayDay.date) {
            checkIn = start
            checkOut = end
            hasDates = true
        }
        address = preview.address ?? ""
        url = preview.url
        provider = preview.provider
        city = preview.city
        latitude = preview.latitude
        longitude = preview.longitude
        imageUrl = preview.imageUrl
    }

    mutating func apply(redirects: [URL]) {
        if !hasDates, let dates = redirects.lazy.compactMap(StayLinks.dates(in:)).first {
            checkIn = dates.checkIn
            checkOut = dates.checkOut
            hasDates = true
        }
        if let page = redirects.lazy.compactMap(StayLinks.bookingHotelPage(in:)).first {
            url = page.url.absoluteString
            provider = "booking"
            if name.isEmpty { name = page.slugName }
        }
    }

    mutating func apply(listing: ScrapedListing) {
        if let scraped = listing.name, !scraped.isEmpty, name.isEmpty || provider == "booking" { name = scraped }
        if let image = listing.image { imageUrl = imageUrl ?? image }
        let street = listing.street?.replacing(#/\s+/#, with: " ")
        let locality = listing.locality?.replacing(#/\s+/#, with: " ")
        let localityIsStreet = locality.map { street?.contains($0) == true } ?? false
        if !localityIsStreet { city = city ?? locality }
        if address.isEmpty, let street {
            let complete = [listing.postal, listing.country].compactMap { $0 }.contains { street.contains($0) }
            address = complete ? street : [street, [listing.postal, localityIsStreet ? nil : locality].compactMap { $0 }.joined(separator: " "), listing.country]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
        }
        checkInTime = checkInTime ?? StayDay.time(listing.checkInFrom)
        checkOutTime = checkOutTime ?? StayDay.time(listing.checkOutUntil)
        if latitude == nil, let lat = listing.lat, let lng = listing.lng {
            latitude = lat
            longitude = lng
        }
    }
}

struct StayEditorView: View {
    let existing: Stay?
    let tripId: Int?
    let onSaved: (Stay) -> Void
    let onCancel: () -> Void
    @Environment(FlightStore.self) private var store
    @State private var form: StayForm
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var farPlace: FarPlace?
    private let initialAddress: String

    init(form: StayForm, existing: Stay? = nil, tripId: Int? = nil, onSaved: @escaping (Stay) -> Void, onCancel: @escaping () -> Void) {
        self.existing = existing
        self.tripId = tripId
        self.onSaved = onSaved
        self.onCancel = onCancel
        _form = State(initialValue: form)
        initialAddress = form.address
    }

    private var nights: Int {
        Calendar.current.dateComponents([.day], from: form.checkIn, to: form.checkOut).day ?? 0
    }

    private var canSave: Bool {
        !form.name.trimmingCharacters(in: .whitespaces).isEmpty && nights >= 0 && !isSaving
    }

    var body: some View {
        Form {
            if form.imageData != nil || form.imageUrl != nil || existing?.hasImage == true {
                Section {
                    image
                        .frame(height: 180)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .listRowInsets(EdgeInsets())
                }
            }
            Section("stay.name") {
                TextField("stay.name_placeholder", text: $form.name)
            }
            Section {
                DatePicker("stay.check_in", selection: $form.checkIn, displayedComponents: .date)
                timeRow("stay.check_in_from", time: $form.checkInTime, fallback: "15:00")
                DatePicker("stay.check_out", selection: $form.checkOut, in: form.checkIn..., displayedComponents: .date)
                timeRow("stay.check_out_until", time: $form.checkOutTime, fallback: "11:00")
            } footer: {
                Text("stay.nights \(max(nights, 0))")
            }
            Section {
                TextField("stay.address_placeholder", text: $form.address, axis: .vertical)
                    .lineLimit(2...4)
            } header: {
                Text("stay.address")
            } footer: {
                if form.provider == "airbnb" && form.address.isEmpty {
                    Text("stay.address_airbnb_footer")
                }
            }
            Section("stay.directions") {
                TextField("stay.directions_placeholder", text: $form.directions, axis: .vertical)
                    .lineLimit(3...8)
            }
            Section("stay.check_in_notes") {
                TextField("stay.check_in_notes_placeholder", text: $form.checkInNotes, axis: .vertical)
                    .lineLimit(3...8)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
            }
        }
        .farPlaceConfirmation($farPlace) { Task { await save(confirmed: true) } }
        .navigationTitle(LocalizedStringKey(existing == nil ? "stay.add_title" : "stay.edit_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("action.cancel", action: onCancel)
            }
            ToolbarItem(placement: .confirmationAction) {
                if isSaving {
                    ProgressView()
                } else {
                    Button("action.save") { Task { await save() } }.disabled(!canSave)
                }
            }
        }
        .onChange(of: form.checkIn) { _, start in
            if form.checkOut < start { form.checkOut = start }
        }
    }

    @ViewBuilder
    private func timeRow(_ title: LocalizedStringKey, time: Binding<Date?>, fallback: String) -> some View {
        if let value = time.wrappedValue {
            DatePicker(title, selection: Binding(get: { value }, set: { time.wrappedValue = $0 }), displayedComponents: .hourAndMinute)
        } else {
            LabeledContent(title) {
                Button("stay.add_time") { time.wrappedValue = StayDay.time(fallback) }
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
            StayImage(stay: existing)
        }
    }

    private func isNearListing(latitude: Double?, longitude: Double?) -> Bool {
        guard existing == nil, let listedLatitude = form.latitude, let listedLongitude = form.longitude, let latitude, let longitude else { return true }
        return Place(latitude: latitude, longitude: longitude).distance(to: Place(latitude: listedLatitude, longitude: listedLongitude)) < 50_000
    }

    private var tripFlights: [Flight] {
        if let trip = store.trips.first(where: { $0.id == tripId }) { return store.contents(of: trip).flights }
        return (store.flights + store.pastFlights).filter { $0.shared != true && !$0.isFollowed && $0.state != "cancelled" }
    }

    private func save(confirmed: Bool = false) async {
        guard let client = store.client else { return }
        isSaving = true
        defer { isSaving = false }
        var form = form
        let address = form.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let lookUpAddress = !address.isEmpty && (address != initialAddress || form.latitude == nil)
        var located = !lookUpAddress
        if lookUpAddress || form.countryCode == nil,
           let place = await StayGeocoder.place(address: lookUpAddress ? address : nil, latitude: form.latitude, longitude: form.longitude),
           !lookUpAddress || PlaceSearch.place(postalCode: place.postalCode, city: place.city, countryCode: place.countryCode, fits: address) && isNearListing(latitude: place.latitude, longitude: place.longitude) {
            if lookUpAddress {
                form.latitude = place.latitude ?? form.latitude
                form.longitude = place.longitude ?? form.longitude
                located = true
            }
            form.city = form.city ?? place.city
            form.countryCode = place.countryCode ?? form.countryCode
        }
        if !located, address.contains(#/\b\d{5}\b/#) {
            let name = form.name.trimmingCharacters(in: .whitespaces)
            for query in [name, address] where !query.isEmpty {
                guard let match = await PlaceSearch.first(query, near: nil), match.fits(address), isNearListing(latitude: match.latitude, longitude: match.longitude) else { continue }
                form.latitude = match.latitude
                form.longitude = match.longitude
                form.city = form.city ?? match.city
                form.countryCode = match.countryCode ?? form.countryCode
                break
            }
        }
        if form.countryCode == nil, form.latitude != nil {
            form.countryCode = await StayGeocoder.place(address: nil, latitude: form.latitude, longitude: form.longitude)?.countryCode
        }
        if !confirmed, form.latitude != existing?.latitude, let latitude = form.latitude, let longitude = form.longitude,
           let far = FarPlace.stay(at: Place(latitude: latitude, longitude: longitude), checkIn: form.checkIn, after: tripFlights) {
            farPlace = far
            return
        }
        let draft = StayDraft(
            name: form.name.trimmingCharacters(in: .whitespaces),
            url: form.url,
            provider: form.provider,
            address: address.isEmpty ? nil : address,
            city: form.city,
            countryCode: form.countryCode,
            latitude: form.latitude,
            longitude: form.longitude,
            checkIn: StayDay.string(form.checkIn),
            checkOut: StayDay.string(form.checkOut),
            checkInTime: StayDay.timeString(form.checkInTime),
            checkOutTime: StayDay.timeString(form.checkOutTime),
            directions: form.directions.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            checkInNotes: form.checkInNotes.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            imageUrl: form.imageData == nil ? form.imageUrl : nil,
            imageBase64: form.imageData?.base64EncodedString(),
            tripId: tripId
        )
        do {
            let stay: Stay
            if let existing {
                stay = try await client.updateStay(id: existing.id, draft)
                if draft.imageUrl != nil || draft.imageBase64 != nil {
                    ImageCache.shared.forget(stay.imageKey)
                }
            } else {
                stay = try await client.addStay(draft)
            }
            await store.refreshStays()
            onSaved(stay)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct AddStayView: View {
    private enum Phase { case link, loading, edit(StayForm) }

    var initialLink: String?
    var tripId: Int?
    let onDone: () -> Void
    @Environment(FlightStore.self) private var store
    @State private var phase = Phase.link
    @State private var link = ""
    @State private var errorMessage: String?

    var body: some View {
        Group {
            switch phase {
            case .link:
                linkForm
            case .loading:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("stay.loading").foregroundStyle(Palette.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .edit(let form):
                StayEditorView(form: form, tripId: tripId, onSaved: { _ in onDone() }, onCancel: onDone)
            }
        }
        .navigationTitle("stay.add_title")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            guard let initialLink, link.isEmpty else { return }
            link = initialLink
            await load()
        }
    }

    private var linkForm: some View {
        Form {
            Section {
                TextField("stay.link_placeholder", text: $link, axis: .vertical)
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
                Text("stay.link_footer")
            }
            Section {
                Button("stay.continue") { Task { await load() } }
                    .disabled(StayLinks.firstURL(in: link) == nil)
                Button("stay.without_link") { phase = .edit(StayForm()) }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
            }
        }
    }

    private func load() async {
        guard let url = StayLinks.firstURL(in: link), let client = store.client else { return }
        phase = .loading
        var form = StayForm()
        form.url = url.absoluteString
        do {
            form = StayForm(preview: try await client.previewStay(url: url.absoluteString))
        } catch {
            errorMessage = error.localizedDescription
        }
        let page = await PageScraper().scrape(url)
        form.apply(redirects: page.urls)
        if let listing = page.listing { form.apply(listing: listing) }
        if let image = form.imageUrl.flatMap(URL.init(string:)) {
            form.imageData = await StayPhoto.download(image)
        }
        phase = .edit(form)
    }
}

struct StayDetailView: View {
    let stayId: Int
    @Environment(FlightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var isConfirmingDelete = false

    private var stay: Stay? { store.stays.first { $0.id == stayId } }

    var body: some View {
        List {
            if let stay {
                if stay.hasImage {
                    Section {
                        StayImage(stay: stay)
                            .frame(height: 220)
                            .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(stay.name).font(.title2.weight(.bold))
                        if let city = stay.city {
                            Text(city).foregroundStyle(Palette.inkSecondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                Section {
                    LabeledContent("stay.check_in") { moment(stay.checkInDate, time: stay.checkInTime.map { (time: String) -> LocalizedStringKey in "stay.from_time \(time)" }) }
                    LabeledContent("stay.check_out") { moment(stay.checkOutDate, time: stay.checkOutTime.map { (time: String) -> LocalizedStringKey in "stay.until_time \(time)" }) }
                    LabeledContent("stay.length") { Text("stay.nights \(stay.nights)") }
                }
                AddressSection(name: stay.name, address: stay.address, coordinate: stay.coordinate)
                if let directions = stay.directions {
                    Section("stay.directions") {
                        Text(directions).textSelection(.enabled)
                    }
                }
                if let notes = stay.checkInNotes {
                    Section("stay.check_in_notes") {
                        Text(notes).textSelection(.enabled)
                    }
                }
                if let url = stay.url.flatMap(URL.init(string:)) {
                    Section {
                        Link(destination: url) {
                            Label(LocalizedStringKey(listingLabel(stay)), systemImage: "arrow.up.right.square")
                        }
                    }
                }
            }
        }
        .navigationTitle(stay?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if stay != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("action.edit") { isEditing = true }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("action.delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                }
            }
        }
        .confirmationDialog("stay.delete.confirm", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("action.delete", role: .destructive) {
                guard let stay else { return }
                Task {
                    await store.delete(stay)
                    dismiss()
                }
            }
        } message: {
            if stay?.shared == true { Text("shared.delete_message") }
        }
        .sheet(isPresented: $isEditing) {
            if let stay {
                NavigationStack {
                    StayEditorView(form: StayForm(stay: stay), existing: stay, onSaved: { _ in isEditing = false }, onCancel: { isEditing = false })
                }
            }
        }
    }

    private func moment(_ date: Date?, time: LocalizedStringKey?) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(day(date))
            if let time {
                Text(time).font(.subheadline.weight(.semibold))
            }
        }
    }

    private func day(_ date: Date?) -> String {
        date?.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) ?? "–"
    }

    private func listingLabel(_ stay: Stay) -> String {
        switch stay.provider {
        case "airbnb": "stay.open_airbnb"
        case "booking": "stay.open_booking"
        default: "stay.open_link"
        }
    }
}

struct AddressSection: View {
    let name: String
    let address: String?
    let coordinate: CLLocationCoordinate2D?
    @Environment(\.openURL) private var openURL
    @State private var copiedAt: Date?

    var body: some View {
        if address != nil || coordinate != nil {
            Section("stay.address") {
                if let coordinate {
                    Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500)), interactionModes: []) {
                        Marker(name, coordinate: coordinate)
                    }
                    .frame(height: 180)
                    .listRowInsets(EdgeInsets())
                }
                if let address {
                    Text(address).textSelection(.enabled)
                }
                if let maps = mapsURL {
                    Button("stay.open_in_maps", systemImage: "map") { openURL(maps) }
                }
                if let google = googleMapsURL {
                    Button("stay.open_in_google_maps", systemImage: "globe") { openURL(google) }
                }
                if let text = copyableLocation {
                    Button {
                        UIPasteboard.general.string = text
                        copiedAt = .now
                    } label: {
                        Label(LocalizedStringKey(copiedAt == nil ? (address == nil ? "stay.copy_coordinates" : "stay.copy_address") : "stay.copied"),
                              systemImage: copiedAt == nil ? "doc.on.doc" : "checkmark")
                    }
                    .task(id: copiedAt) {
                        guard copiedAt != nil else { return }
                        try? await Task.sleep(for: .seconds(2))
                        copiedAt = nil
                    }
                }
            }
        }
    }

    private var copyableLocation: String? {
        address ?? coordinate.map { "\($0.latitude), \($0.longitude)" }
    }

    private var googleMapsURL: URL? {
        guard let query = copyableLocation else { return nil }
        var components = URLComponents(string: "https://www.google.com/maps/search/")
        components?.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: query)]
        return components?.url
    }

    private var mapsURL: URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        if let coordinate {
            components?.queryItems = [URLQueryItem(name: "q", value: name), URLQueryItem(name: "ll", value: "\(coordinate.latitude),\(coordinate.longitude)")]
        } else if let address {
            components?.queryItems = [URLQueryItem(name: "q", value: address)]
        }
        return components?.queryItems == nil ? nil : components?.url
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
