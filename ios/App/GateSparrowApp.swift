import SwiftUI
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let store = FlightStore()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        store.observeLiveActivities()
        UNUserNotificationCenter.current().delegate = self
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            application.registerForRemoteNotifications()
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        store.didRegister(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task {
            await store.refresh()
            completionHandler(.newData)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@main
struct GateSparrowApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasInBackground = false

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appDelegate.store)
                .tint(Palette.accent)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { wasInBackground = true }
            guard phase == .active else { return }
            if wasInBackground {
                wasInBackground = false
                appDelegate.store.enterTripTab()
            }
            appDelegate.store.takeSharedStayLink()
            Task {
                await appDelegate.store.refresh()
                appDelegate.store.startDueLiveActivities()
                await appDelegate.store.updateLiveActivities()
            }
        }
    }
}

private enum RootTab {
    case trip, flights, stays, past
}

private struct RootView: View {
    @State private var tab = RootTab.trip
    @Environment(FlightStore.self) private var store
    @State private var pendingJoin: JoinLink?
    @State private var joinError: String?

    var body: some View {
        @Bindable var store = store
        TabView(selection: $tab) {
            Tab("trip.tab", systemImage: "suitcase", value: .trip) { TripTab() }
            Tab("flights.title", systemImage: "airplane", value: .flights) { FlightListView() }
            Tab("stays.title", systemImage: "bed.double", value: .stays) { StayListView() }
            Tab("past.tab", systemImage: "clock.arrow.circlepath", value: .past) { PastFlightsView() }
        }
        .onChange(of: tab) { _, tab in
            if tab == .trip { store.enterTripTab() }
        }
        .onOpenURL { url in
            guard let link = JoinLink(url) else { return }
            Task {
                do {
                    if try await store.join(link) == .belongsToOtherAccount { pendingJoin = link }
                } catch {
                    joinError = error.localizedDescription
                }
            }
        }
        .alert("join.error.title", isPresented: Binding(get: { joinError != nil }, set: { if !$0 { joinError = nil } }), presenting: joinError) { _ in
            Button("action.close", role: .cancel) {}
        } message: { error in
            Text(error)
        }
        .alert("join.replace.title", isPresented: Binding(get: { pendingJoin != nil }, set: { if !$0 { pendingJoin = nil } }), presenting: pendingJoin) { link in
            Button("join.replace.confirm") { store.connect(link) }
            Button("action.cancel", role: .cancel) {}
        } message: { _ in
            Text("join.replace.message")
        }
        .sheet(item: $store.pendingStayLink) { pending in
            NavigationStack {
                if StayLinks.isStayLink(pending.link) {
                    AddStayView(initialLink: pending.link) { store.pendingStayLink = nil }
                } else {
                    SharedLinkView(link: pending.link) { store.pendingStayLink = nil }
                }
            }
        }
    }
}
