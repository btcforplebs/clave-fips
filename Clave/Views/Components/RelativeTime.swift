import Foundation

/// "2 min ago" style labels for activity, requests and pairings. A time at
/// or just past now (the clocks of the writing and reading process differ by
/// a few ms) reads "now", never "in 0 sec" (issue 33).
enum RelativeTime {
    static func label(_ timestamp: Double, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince1970 - timestamp
        if seconds < 5 { return "now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: Date(timeIntervalSince1970: timestamp), relativeTo: now)
    }
}
