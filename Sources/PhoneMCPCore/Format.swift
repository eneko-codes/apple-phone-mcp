import Foundation

public struct Format: Sendable {
    let calendar: Calendar

    public init(calendar: Calendar) {
        self.calendar = calendar
    }

    static func json(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    func date(_ date: Date) -> Value {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = calendar.timeZone
        return .string(formatter.string(from: date))
    }

    func value(_ stored: StoredValue) -> Value {
        switch stored {
        case .null: .null
        case .integer(let number): .int(Int(number))
        case .real(let number): .double(number)
        case .text(let text): .string(text)
        case .date(let moment): date(moment)
        }
    }

    func value(_ handle: CallHandle) -> Value {
        var fields: [String: Value] = Dictionary(
            uniqueKeysWithValues: HandleColumn.allCases.compactMap { column in
                handle.values[column].flatMap { stored in
                    stored == .null ? nil : (column.rawValue, value(stored))
                }
            })
        if let address = handle.value {
            fields["\(HandleColumn.value.rawValue) is"] = .string(InWords.addressKind(address))
        }
        return .object(fields)
    }

    func callDate(_ date: Date?) -> String {
        guard let date else { return "(no date)" }
        return self.date(date).stringValue ?? "(no date)"
    }

    func name(of record: StoredCall) -> String {
        "\(record.otherParty ?? InWords.missingParty), \(callDate(record.date))"
    }

    func touched(_ record: StoredCall) -> TouchedObject {
        let minute = DateFormatter()
        minute.calendar = calendar
        minute.timeZone = calendar.timeZone
        minute.locale = Locale(identifier: "en_US_POSIX")
        minute.dateFormat = "yyyy-MM-dd HH:mm"
        let when = record.date.map { minute.string(from: $0) } ?? "no date"
        return TouchedObject(name: "\(record.kindInWords), \(when)", identifier: String(record.id))
    }

    func value(_ record: StoredCall, columns: [CallColumn], participants: [CallHandle]) -> Value {
        var fields: [String: Value] = ["name": .string(name(of: record))]
        for column in columns {
            fields[column.rawValue] = record.values[column].map(value) ?? .null
            if let words = InWords.flag(column, record) {
                fields["\(column.rawValue) in words"] = .string(words)
            }
        }
        if let address = record.text(.address) {
            fields["\(CallColumn.address.rawValue) is"] = .string(InWords.addressKind(address))
        }
        fields[CallHistoryDatabase.participantTable] = .array(participants.map(value))
        return .object(fields)
    }

    public func status(_ status: StoreStatus, binaryPath: String) -> String {
        var fields: [String: Value] = [
            "server": .string("\(PhoneMCPServer.name) \(PhoneMCPServer.version)"),
            "access": .string(status.access.name),
            "database": .string(status.databasePath),
            "binary": .string(binaryPath),
            "callCount": status.callCount.map(Value.int) ?? .null,
            "oldestCall": status.oldestCall.map(date) ?? .null,
            "newestCall": status.newestCall.map(date) ?? .null,
            "writeAheadLogBytes": status.writeAheadLogBytes.map { .int(Int($0)) } ?? .null,
            "missingColumns": .array(status.missingColumns.map(Value.string)),
            "timeLimitSeconds": .int(Int(PhoneTools.defaultTimeout.components.seconds)),
        ]
        if !status.access.isUsable {
            fields["problem"] = .string(ToolError.accessMessage(status.access))
        }
        return Self.json(.object(fields))
    }

    static let contactsNotice =
        "The call history holds numbers, not contacts: look a number up with contacts_search_contacts."

    public func calls(
        _ rows: [StoredCall], total: Int, offset: Int, notices: [String]
    ) -> String {
        let position = Notice.page(offset: offset, count: rows.count, total: total, things: "calls")
        let nothing =
            total == 0
            ? "No call matched the filters given. The history reaches back only as far as the "
                + "system keeps, so an empty result does not prove that no call happened."
            : nil
        let body = Self.json(
            .object(
                [
                    "total": .int(total),
                    "calls": .array(
                        rows.map { value($0, columns: CallColumn.listed, participants: $0.remoteParticipantHandles) }),
                ].merging(total == 0 ? [:] : ["names": .string(Self.contactsNotice)]) { $1 }))
        return ToolStandard.withNotices(
            notices + [position, nothing].compactMap { $0 }, body)
    }

    public func call(
        _ record: StoredCall, participantOffset: Int, participantLimit: Int, notices: [String]
    ) -> String {
        let participants = Array(
            record.remoteParticipantHandles.dropFirst(participantOffset).prefix(participantLimit))
        let position = Notice.page(
            offset: participantOffset, count: participants.count,
            total: record.remoteParticipantHandles.count, things: "participants")
        return ToolStandard.withNotices(
            notices + [position].compactMap { $0 },
            Self.json(
                .object(
                    (value(record, columns: CallColumn.allCases, participants: participants).objectValue ?? [:])
                        .merging(["names": .string(Self.contactsNotice)]) { $1 })))
    }
}
