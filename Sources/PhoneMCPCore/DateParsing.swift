import Foundation

public enum DatePrecision: Sendable, Equatable {
    case day
    case minute
    case second
    case fraction
}

public struct ParsedDate: Sendable, Equatable {
    public let date: Date
    public let precision: DatePrecision

    public init(date: Date, precision: DatePrecision) {
        self.date = date
        self.precision = precision
    }

    public func endExclusive(calendar: Calendar) -> Date {
        switch precision {
        case .day: calendar.date(byAdding: .day, value: 1, to: date) ?? date
        case .minute: date.addingTimeInterval(60)
        case .second: date.addingTimeInterval(1)
        case .fraction: date.addingTimeInterval(0.001)
        }
    }
}

public enum DateParsing {

    public static let acceptedForms = """
        - 2026-08-12                  a whole day, local time
        - 2026-08-12T09:00            local time
        - 2026-08-12T09:00:00+02:00   explicit offset
        """

    public static func parse(_ raw: String, argument: String, calendar: Calendar) throws
        -> ParsedDate
    {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if let components = dayComponents(text) {
            guard let day = existing(components, calendar: calendar) else {
                throw ToolError.badDate(argument: argument, value: text)
            }
            return ParsedDate(date: calendar.startOfDay(for: day), precision: .day)
        }

        if let (components, precision) = localComponents(text) {
            guard let moment = existing(components, calendar: calendar) else {
                throw ToolError.badDate(argument: argument, value: text)
            }
            return ParsedDate(date: moment, precision: precision)
        }

        let optionSets: [(ISO8601DateFormatter.Options, DatePrecision)] = [
            ([.withInternetDateTime], .second),
            ([.withInternetDateTime, .withFractionalSeconds], .fraction),
        ]
        for (options, precision) in optionSets {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let moment = formatter.date(from: text) {
                guard let day = dayComponents(String(text.prefix(10))),
                    existing(day, calendar: utc) != nil
                else { throw ToolError.badDate(argument: argument, value: text) }
                return ParsedDate(date: moment, precision: precision)
            }
        }

        throw ToolError.badDate(argument: argument, value: text)
    }

    private static func existing(_ components: DateComponents, calendar: Calendar) -> Date? {
        guard let date = calendar.date(from: components) else { return nil }
        let units: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let readBack = calendar.dateComponents(units, from: date)
        guard readBack.year == components.year, readBack.month == components.month,
            readBack.day == components.day,
            readBack.hour == (components.hour ?? 0),
            readBack.minute == (components.minute ?? 0),
            readBack.second == (components.second ?? 0)
        else { return nil }
        return date
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func dayComponents(_ text: String) -> DateComponents? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
            let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
            (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        return DateComponents(year: year, month: month, day: day)
    }

    private static func localComponents(_ text: String) -> (DateComponents, DatePrecision)? {
        let halves = text.split(separator: "T", omittingEmptySubsequences: false)
        guard halves.count == 2, var day = dayComponents(String(halves[0])) else { return nil }

        let time = halves[1]
        guard !time.contains("Z"), !time.contains("+"), time.filter({ $0 == "-" }).isEmpty
        else { return nil }

        let pieces = time.split(separator: ":")
        guard (2...3).contains(pieces.count), pieces.allSatisfy({ $0.count == 2 }),
            let hour = Int(pieces[0]), let minute = Int(pieces[1]),
            (0...23).contains(hour), (0...59).contains(minute)
        else { return nil }
        let second = pieces.count == 3 ? Int(pieces[2]) : 0
        guard let second, (0...59).contains(second) else { return nil }

        day.hour = hour
        day.minute = minute
        day.second = second
        return (day, pieces.count == 3 ? .second : .minute)
    }
}
