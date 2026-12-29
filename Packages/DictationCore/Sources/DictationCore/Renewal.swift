import Foundation

/// A copy of the app that was signed with a free Apple ID stops opening after seven days, unless it is
/// signed again. The profile inside it says when that is.
public enum Renewal {
    public static func end(ofProfile data: Data) -> Date? { AppGroup.profile(data)?["ExpirationDate"] as? Date }

    /// Time to do something about it.
    public static func isSoon(_ end: Date, now: Date) -> Bool { end.timeIntervalSince(now) < 48 * 3600 }

    /// When to remind: at ten in the morning, two days before, one day before and on the day itself. When
    /// none of those fits any more, two hours before the end.
    public static func reminders(until end: Date, now: Date, calendar: Calendar = .current) -> [Date] {
        let mornings = [-2, -1, 0].compactMap { days in
            calendar.date(byAdding: .day, value: days, to: end).flatMap { calendar.date(bySettingHour: 10, minute: 0, second: 0, of: $0) }
        }
        let fitting = mornings.filter { $0 > now && $0 <= end - 3600 }
        return fitting.isEmpty && end - 7200 > now ? [end - 7200] : fitting
    }
}
