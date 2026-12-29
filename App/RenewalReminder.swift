import DictationCore
import Foundation
import UserNotifications

/// Reminds the user before iPadOS stops opening this copy of the app. Each time the app is opened the
/// reminders are set again, so they move along after a renewal.
@MainActor enum RenewalReminder {
    private static let ids = (0..<3).map { "renewal-\($0)" }

    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: "remindsToRenew") }
        set { UserDefaults.standard.set(newValue, forKey: "remindsToRenew") }
    }

    enum Outcome: Equatable {
        case off, notAllowed, tooLate
        case planned(Date)
    }

    /// Sets the reminders, and says when the first one comes.
    @discardableResult
    static func plan() async -> Outcome {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        guard isOn, let end = SigningEnd.date else { return .off }
        let dates = Renewal.reminders(until: end, now: .now)
        guard !dates.isEmpty else { return .tooLate }
        guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
        else { return .notAllowed }
        var first: Date?
        for (id, date) in zip(ids, dates) {
            let content = UNMutableNotificationContent()
            content.title = "Renew Saywell"
            content.body = "It works until \(SigningEnd.long(end)). Turn on your computer, so that Sideloadly can renew it. If that is done already, open Saywell once."
            content.sound = .default
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let request = UNNotificationRequest(
                identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
            do {
                try await UNUserNotificationCenter.current().add(request)
                first = first ?? date
            } catch {}
        }
        return first.map(Outcome.planned) ?? .notAllowed
    }
}
