import Foundation
import TypioCore

/// How stats read: "3 h 12 min", "45 min", "20 sec".
enum StatsFormat {
    static func time(forCharacters characters: Int) -> String {
        let seconds = TypingSavings.seconds(forCharacters: characters)
        if seconds == 0 { return String(localized: "0 min") }
        if seconds < 60 { return String(localized: "\(seconds) sec") }
        let minutes = seconds / 60
        if minutes < 60 { return String(localized: "\(minutes) min") }
        let (hours, remainder) = minutes.quotientAndRemainder(dividingBy: 60)
        // Past a few days of typing, the minutes are just noise.
        if hours >= 100 || remainder == 0 { return String(localized: "\(hours) h") }
        return String(localized: "\(hours) h \(remainder) min")
    }

    static func number(_ value: Int) -> String {
        value.formatted(.number)
    }

    static func title(of period: StatsPeriod) -> String {
        switch period {
        case .today: String(localized: "Today")
        case .week: String(localized: "This Week")
        case .month: String(localized: "This Month")
        case .year: String(localized: "This Year")
        case .allTime: String(localized: "All Time")
        }
    }

    /// The dates a period covers, such as "Nov 2 – 8".
    static func dates(of report: StatsReport) -> String {
        guard let interval = report.interval else { return String(localized: "Since you started using Typio") }
        switch report.period {
        case .today: return interval.lowerBound.formatted(date: .complete, time: .omitted)
        case .week: return (interval.lowerBound..<interval.upperBound).formatted(.interval.month().day())
        case .month: return interval.lowerBound.formatted(.dateTime.month(.wide).year())
        case .year, .allTime: return interval.lowerBound.formatted(.dateTime.year())
        }
    }
}
