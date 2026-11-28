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

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@main
struct GateSparrowApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appDelegate.store)
                .tint(Palette.accent)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            appDelegate.store.takeSharedStayLink()
            Task { await appDelegate.store.refresh() }
        }
    }
}

private struct RootView: View {
    @Environment(FlightStore.self) private var store

    var body: some View {
        @Bindable var store = store
        TabView {
            Tab("trip.tab", systemImage: "suitcase") { TripTab() }
            Tab("list.title", systemImage: "airplane") { FlightListView() }
            Tab("past.tab", systemImage: "clock.arrow.circlepath") { PastFlightsView() }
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
