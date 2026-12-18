import Foundation

public final class Arguments {
    private let values: [String: Value]
    private let calendar: Calendar

    public private(set) var notices: [String] = []

    public init(_ values: [String: Value]?, calendar: Calendar) {
        self.values = values ?? [:]
        self.calendar = calendar
    }

    public func refuseUnknown(allowed: [String]) throws {
        let unknown = values.keys.filter { !allowed.contains($0) }.sorted()
        guard let first = unknown.first else { return }
        throw ToolError.unknownArgument(name: first, allowed: allowed)
    }

    private func given(_ name: String) -> Value? {
        guard let raw = values[name], !raw.isNull else { return nil }
        return raw
    }

    public func optionalString(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func wholeNumber(_ name: String) throws -> Int? {
        guard let raw = given(name) else { return nil }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        return number
    }

    public func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws
        -> Int
    {
        guard let number = try wholeNumber(name) else { return fallback }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }

    public func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int)
    {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: ToolCatalog.offsetRange)
        )
    }

    public func requiredID(_ name: String, in range: ClosedRange<Int>) throws -> Int64 {
        guard let number = try wholeNumber(name) else { throw ToolError.missingArgument(name) }
        guard range.contains(number) else {
            throw ToolError.badArgument(
                name: name,
                reason: "a whole number from \(range.lowerBound) to \(range.upperBound) was "
                    + "expected, as returned by phone_list_calls")
        }
        return Int64(number)
    }

    public func optionalChoice(_ name: String, from choices: [String]) throws -> String? {
        guard let value = try optionalString(name)?.lowercased() else { return nil }
        guard choices.contains(value) else {
            throw ToolError.badArgument(
                name: name,
                reason: "expected one of \(choices.map { "\"\($0)\"" }.joined(separator: ", "))")
        }
        return value
    }

    public func optionalDate(_ name: String, inclusiveEnd: Bool = false) throws
        -> (date: Date, written: String)?
    {
        guard let raw = try optionalString(name) else { return nil }
        let parsed = try DateParsing.parse(raw, argument: name, calendar: calendar)
        return (inclusiveEnd ? parsed.endExclusive(calendar: calendar) : parsed.date, raw)
    }
}
