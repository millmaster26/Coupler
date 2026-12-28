import AppKit
import UserNotifications

/// Tells you a run is over when you are not looking at it. Clicking the message opens the run.
@MainActor final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    weak var store: Store?

    func start(_ store: Store) { self.store = store; UNUserNotificationCenter.current().delegate = self }

    /// Asked at the first run, when it is clear what the messages are for.
    func ask() { Task { try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } }

    func finished(_ sim: Simulation, _ text: String) {
        if NSApp.isActive, store?.open == sim.id { return }
        let c = UNMutableNotificationContent()
        c.title = sim.rec.title; c.body = text; c.sound = .default
        c.userInfo = ["id": sim.id.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: sim.id.uuidString, content: c, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let id = r.notification.request.content.userInfo["id"] as? String
        await MainActor.run {
            guard let store, let s = store.sims.first(where: { $0.id.uuidString == id }) else { return }
            store.choosingProblem = false; store.show(s)
            NSApp.activate()
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
    }
}
