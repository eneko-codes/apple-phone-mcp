import Foundation

@testable import PhoneMCPCore

actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

final class FakeCallStore: CallStore, @unchecked Sendable {

    var accessValue: DatabaseAccess = .granted
    var callsValue: [StoredCall] = []
    var missingColumnsValue: [String] = []
    var failure: (any Error)?

    private(set) var lastFilter: CallFilter?

    func access() -> DatabaseAccess { accessValue }

    func status() async throws -> StoreStatus {
        if let failure { throw failure }
        guard accessValue.isUsable else {
            return StoreStatus(access: accessValue, databasePath: "/invented/CallHistory.storedata")
        }
        return StoreStatus(
            access: accessValue,
            databasePath: "/invented/CallHistory.storedata",
            callCount: callsValue.count,
            oldestCall: callsValue.compactMap(\.date).min(),
            newestCall: callsValue.compactMap(\.date).max(),
            missingColumns: missingColumnsValue,
            writeAheadLogBytes: 4096)
    }

    func calls(_ filter: CallFilter, limit: Int, offset: Int) async throws -> CallPage {
        if let failure { throw failure }
        lastFilter = filter
        let matches = callsValue
            .filter { record in filter.from.map { (record.date ?? .distantPast) >= $0 } ?? true }
            .filter { record in filter.before.map { (record.date ?? .distantPast) < $0 } ?? true }
            .filter { record in filter.direction.map { record.matches($0) } ?? true }
            .filter { record in filter.kind.map { record.callType == $0.callType } ?? true }
            .filter { record in
                guard let wanted = filter.address else { return true }
                return record.addresses.contains { AddressKey($0) == wanted }
            }
            .sorted { (($0.date ?? .distantPast), $0.id) > (($1.date ?? .distantPast), $1.id) }
        return CallPage(calls: Array(matches.dropFirst(offset).prefix(limit)), total: matches.count)
    }

    func call(id: Int64) async throws -> StoredCall? {
        if let failure { throw failure }
        return callsValue.first { $0.id == id }
    }
}

extension StoredCall {
    var date: Date? {
        guard case .date(let date)? = values[.date] else { return nil }
        return date
    }

    var callType: Int64? {
        guard case .integer(let number)? = values[.callType] else { return nil }
        return number
    }

    var addresses: [String] {
        var found: [String] = []
        if case .text(let address)? = values[.address] { found.append(address) }
        return found + remoteParticipantHandles.compactMap(\.value)
    }

    func matches(_ wanted: CallDirection) -> Bool {
        direction == wanted || (wanted == .incoming && direction == .missed)
    }

    var direction: CallDirection {
        guard case .integer(let originated)? = values[.originated] else { return .incoming }
        guard originated == 0 else { return .outgoing }
        guard case .integer(let answered)? = values[.answered], answered == 1 else { return .missed }
        return .incoming
    }
}

enum Fixtures {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0)
        -> Date
    {
        calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static func call(
        id: Int64, at date: Date, direction: CallDirection = .incoming, kind: CallKind = .phone,
        duration: TimeInterval = 60, address: String = "+12125550101",
        participants: [String] = []
    ) -> StoredCall {
        StoredCall(
            id: id,
            values: [
                .primaryKey: .integer(id),
                .date: .date(date),
                .duration: .real(duration),
                .originated: .integer(direction == .outgoing ? 1 : 0),
                .answered: .integer(direction == .incoming ? 1 : 0),
                .callType: .integer(kind.callType),
                .address: .text(address),
                .read: .integer(1),
                .serviceProvider: .text(
                    kind == .phone ? "com.apple.Telephony" : "com.apple.FaceTime"),
                .countryCode: .text("us"),
                .uniqueID: .text("CALL-\(id)"),
            ],
            remoteParticipantHandles: participants.map {
                CallHandle(values: [.value: .text($0)])
            })
    }
}
