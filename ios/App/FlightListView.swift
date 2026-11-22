import SwiftUI

struct FlightListView: View {
    @Environment(FlightStore.self) private var store
    @State private var isAdding = false
    @State private var isEditingSettings = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("list.title")
                .navigationDestination(for: Int.self) { FlightDetailView(flightId: $0) }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("settings.title", systemImage: "gearshape") { isEditingSettings = true }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("add.title", systemImage: "plus") { isAdding = true }
                            .disabled(store.client == nil)
                    }
                }
                .refreshable { await store.refresh() }
                .task { await store.refresh() }
                .sheet(isPresented: $isAdding) { AddFlightView() }
                .sheet(isPresented: $isEditingSettings) { SettingsView() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.client == nil {
            ContentUnavailableView {
                Label("list.setup.title", systemImage: "server.rack")
            } description: {
                Text("list.setup.description")
            } actions: {
                Button("settings.title") { isEditingSettings = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if store.flights.isEmpty && !store.isLoading {
            ContentUnavailableView {
                Label("list.empty.title", systemImage: "airplane")
            } description: {
                Text(store.errorMessage ?? String(localized: "list.empty.description"))
            } actions: {
                Button("add.title") { isAdding = true }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            List {
                if let error = store.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.flights) { flight in
                    NavigationLink(value: flight.id) { FlightRow(flight: flight) }
                        .swipeActions {
                            Button("action.delete", systemImage: "trash", role: .destructive) {
                                Task { await store.delete(flight) }
                            }
                        }
                }
            }
        }
    }
}

private struct FlightRow: View {
    let flight: Flight

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(flight.attributes?.ident ?? flight.ident).font(.headline)
                if let p = flight.presentation {
                    Text("\(p.attributes.originIata) – \(p.attributes.destinationIata)")
                        .font(.subheadline)
                    HStack(spacing: 6) {
                        if let time = p.departure.display {
                            Text(localDateTime(time, in: p.departure.timeZone))
                                .monospacedDigit()
                        }
                        Text(p.status).foregroundStyle(p.tone == .normal ? Color.secondary : p.tone.color)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                } else {
                    Text("list.pending \(flight.date)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let p = flight.presentation, let gate = p.gate {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("label.gate").font(.caption).foregroundStyle(.secondary)
                    Text(gate)
                        .font(.title2.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(p.gateChanged ? .orange : .primary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
