import SwiftUI

struct StayListView: View {
    @Environment(FlightStore.self) private var store
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("stays.title")
                .navigationDestination(for: StayRoute.self) { StayDetailView(stayId: $0.id) }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("stay.add_title", systemImage: "plus") { isAdding = true }
                            .disabled(store.client == nil)
                    }
                }
                .refreshable { await store.refresh() }
                .sheet(isPresented: $isAdding) {
                    NavigationStack { AddStayView { isAdding = false } }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        let stays = store.stays.filter { !$0.isPast }.sorted { ($0.checkIn, $0.id) < ($1.checkIn, $1.id) }
        if stays.isEmpty && !store.hasLoaded && store.client != nil {
            ProgressView()
        } else if stays.isEmpty {
            ContentUnavailableView("stays.empty.title", systemImage: "bed.double", description: Text("stays.empty.description"))
        } else {
            List {
                if store.isOffline {
                    OfflineNotice(since: APIClient.cachedAt("stays"))
                }
                ForEach(stays) { stay in
                    NavigationLink(value: StayRoute(id: stay.id)) { StayRow(stay: stay) }
                        .swipeActions {
                            if stay.shared != true {
                                Button("action.delete", systemImage: "trash", role: .destructive) {
                                    Task { await store.delete(stay) }
                                }
                            }
                        }
                }
            }
        }
    }
}
