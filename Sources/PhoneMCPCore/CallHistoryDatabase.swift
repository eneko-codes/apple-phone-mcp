import Foundation
import SQLite3

final class CallHistoryDatabase {

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static var defaultPath: String {
        (UserHome.path as NSString).appendingPathComponent(
            "Library/Application Support/CallHistoryDB/CallHistory.storedata")
    }

    private let handle: OpaquePointer

    private var presentColumns: [String: Set<String>] = [:]

    static func uri(forPath path: String, immutable: Bool = false) -> String {
        let unreserved = CharacterSet(
            charactersIn:
                "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/:@!$&'()*+,;=")
        let encoded = path.addingPercentEncoding(withAllowedCharacters: unreserved) ?? path
        return "file:\(encoded)?mode=ro" + (immutable ? "&immutable=1" : "")
    }

    static func hasJournalSidecars(path: String) -> Bool {
        FileManager.default.fileExists(atPath: path + "-wal")
            && FileManager.default.fileExists(atPath: path + "-shm")
    }

    static func openingURI(forPath path: String) -> String {
        uri(forPath: path, immutable: !hasJournalSidecars(path: path))
    }

    static func probeAccess(path: String) -> DatabaseAccess {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        if descriptor >= 0 {
            close(descriptor)
            return .granted
        }
        return classify(errno: errno, path: path)
    }

    static func classify(errno code: Int32, path: String) -> DatabaseAccess {
        switch code {
        case EPERM, EACCES: return .denied
        case ENOENT, ENOTDIR: return .missing(path: path)
        default: return .failed(String(cString: strerror(code)))
        }
    }

    static func isPermissionDenied(code: Int32, systemErrno: Int32) -> Bool {
        let primary = code & 0xFF
        return primary == SQLITE_AUTH || primary == SQLITE_PERM
            || systemErrno == EPERM || systemErrno == EACCES
    }

    init(path: String) throws {
        var pointer: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        let code = sqlite3_open_v2(Self.openingURI(forPath: path), &pointer, flags, nil)
        guard code == SQLITE_OK, let pointer else {
            let detail = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "code \(code)"
            let systemErrno = pointer.map { sqlite3_system_errno($0) } ?? 0
            if pointer != nil { sqlite3_close(pointer) }
            if Self.isPermissionDenied(code: code, systemErrno: systemErrno) {
                throw ToolError.notAuthorized(.denied)
            }
            throw ToolError.notAuthorized(
                code & 0xFF == SQLITE_CANTOPEN ? Self.probeAccess(path: path) : .failed(detail))
        }
        self.handle = pointer
        try execute("PRAGMA query_only = ON")
        sqlite3_progress_handler(
            handle, Self.progressInterval, { _ in Task.isCancelled ? 1 : 0 }, nil)
        guard
            sqlite3_create_function_v2(
                handle, "address_key", 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC, nil,
                Self.addressKeyFunction, nil, nil, nil) == SQLITE_OK
        else {
            throw ToolError.storeFailure(String(cString: sqlite3_errmsg(handle)))
        }
    }

    private static let progressInterval: Int32 = 1_000

    private static let addressKeyFunction:
        @convention(c) (OpaquePointer?, Int32, UnsafeMutablePointer<OpaquePointer?>?) -> Void = {
            context, count, values in
            guard count == 1, let argument = values?[0],
                sqlite3_value_type(argument) != SQLITE_NULL,
                let raw = sqlite3_value_text(argument),
                let key = AddressKey(String(cString: raw))
            else {
                sqlite3_result_null(context)
                return
            }
            sqlite3_result_text(context, key.value, -1, CallHistoryDatabase.transient)
        }

    deinit { sqlite3_close(handle) }

    func read<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            _ = sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw ToolError.storeFailure(String(cString: sqlite3_errmsg(handle)))
        }
    }

    static let recordTable = "ZCALLRECORD"
    static let handleTable = "ZHANDLE"
    static let participantTable = "Z_2REMOTEPARTICIPANTHANDLES"

    static let callKeyColumn = "Z_2REMOTEPARTICIPANTCALLS"
    static let handleKeyColumn = "Z_4REMOTEPARTICIPANTHANDLES"

    static let requiredColumns: [String: [String]] = [
        recordTable: CallColumn.required.map(\.rawValue),
        handleTable: ["Z_PK"] + HandleColumn.required.map(\.rawValue),
        participantTable: [callKeyColumn, handleKeyColumn],
    ]

    func columns(of table: String) throws -> Set<String> {
        if let cached = presentColumns[table] { return cached }
        var names: Set<String> = []
        try query("PRAGMA table_info(\(table))") { statement in
            if let name = Self.text(statement, 1) { names.insert(name) }
        }
        presentColumns[table] = names
        return names
    }

    func verifySchema() throws {
        for (table, required) in Self.requiredColumns.sorted(by: { $0.key < $1.key }) {
            let present = try columns(of: table)
            guard !present.isEmpty else {
                throw ToolError.schemaUnsupported(table: table, missing: required)
            }
            let missing = required.filter { !present.contains($0) }
            guard missing.isEmpty else {
                throw ToolError.schemaUnsupported(table: table, missing: missing)
            }
        }
    }

    func missingColumns() throws -> [String] {
        let call = try columns(of: Self.recordTable)
        let handle = try columns(of: Self.handleTable)
        return CallColumn.allCases.map(\.rawValue).filter { !call.contains($0) }
            + HandleColumn.allCases.map(\.rawValue).filter { !handle.contains($0) }
            .map { "\(Self.handleTable).\($0)" }
    }

    private func query(
        _ sql: String, bind: (OpaquePointer) throws -> Void = { _ in },
        row: (OpaquePointer) throws -> Void
    ) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
            let statement
        else {
            throw ToolError.storeFailure(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        try bind(statement)
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            case SQLITE_INTERRUPT where Task.isCancelled: throw CancellationError()
            default: throw ToolError.storeFailure(String(cString: sqlite3_errmsg(handle)))
            }
        }
    }

    private static func text(_ statement: OpaquePointer, _ index: Int32) -> String? {
        sqlite3_column_text(statement, index).map { String(cString: $0) }
    }

    private static func value(
        _ statement: OpaquePointer, _ index: Int32, as type: StoredType
    ) -> StoredValue {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return .null }
        switch type {
        case .integer: return .integer(sqlite3_column_int64(statement, index))
        case .real: return .real(sqlite3_column_double(statement, index))
        case .text:
            guard let stored = text(statement, index), !stored.isEmpty else { return .null }
            return .text(stored)
        case .date:
            return .date(
                Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, index)))
        }
    }

    func callCount() throws -> Int {
        try count("SELECT COUNT(*) FROM \(Self.recordTable)")
    }

    private func count(
        _ sql: String, bind: (OpaquePointer) throws -> Void = { _ in }
    ) throws -> Int {
        var total = 0
        try query(sql, bind: bind) { total = Int(sqlite3_column_int64($0, 0)) }
        return total
    }

    func dateRange() throws -> (oldest: Date?, newest: Date?) {
        func date(_ statement: OpaquePointer, _ index: Int32) -> Date? {
            guard case .date(let date) = Self.value(statement, index, as: .date) else { return nil }
            return date
        }
        var range: (Date?, Date?) = (nil, nil)
        try query("SELECT MIN(ZDATE), MAX(ZDATE) FROM \(Self.recordTable)") { statement in
            range = (date(statement, 0), date(statement, 1))
        }
        return range
    }

    private func remoteParticipantHandles(forCalls calls: [Int64]) throws -> [Int64: [CallHandle]] {
        guard !calls.isEmpty else { return [:] }
        let present = try columns(of: Self.handleTable)
        let selected = HandleColumn.allCases.filter { present.contains($0.rawValue) }
        let placeholders = Array(repeating: "?", count: calls.count).joined(separator: ",")
        var byCall: [Int64: [CallHandle]] = [:]
        try query(
            """
            SELECT j.\(Self.callKeyColumn), \(selected.map { "h.\($0.rawValue)" }.joined(separator: ", "))
            FROM \(Self.participantTable) j
            JOIN \(Self.handleTable) h ON h.Z_PK = j.\(Self.handleKeyColumn)
            WHERE j.\(Self.callKeyColumn) IN (\(placeholders))
            ORDER BY j.\(Self.callKeyColumn), h.Z_PK
            """,
            bind: { statement in
                for (index, call) in calls.enumerated() {
                    sqlite3_bind_int64(statement, Int32(index + 1), call)
                }
            }
        ) { statement in
            let values = selected.enumerated().map { index, column in
                (column, Self.value(statement, Int32(index + 1), as: .text))
            }
            byCall[sqlite3_column_int64(statement, 0), default: []].append(
                CallHandle(values: Dictionary(uniqueKeysWithValues: values)))
        }
        return byCall
    }

    private func records(
        _ wanted: [CallColumn], _ clause: String, bind: (OpaquePointer) throws -> Void
    ) throws -> [StoredCall] {
        let present = try columns(of: Self.recordTable)
        let selected = wanted.filter { present.contains($0.rawValue) }
        let expressions = selected.map { "r.\($0.rawValue)" }
        var rows: [(id: Int64, values: [CallColumn: StoredValue])] = []
        try query(
            "SELECT r.Z_PK, \(expressions.joined(separator: ", ")) FROM \(Self.recordTable) r \(clause)",
            bind: bind
        ) { statement in
            let values = selected.enumerated().map { index, column in
                (column, Self.value(statement, Int32(index + 1), as: column.storedType))
            }
            rows.append(
                (sqlite3_column_int64(statement, 0), Dictionary(uniqueKeysWithValues: values)))
        }
        let handles = try remoteParticipantHandles(forCalls: rows.map(\.id))
        return rows.map {
            StoredCall(
                id: $0.id, values: $0.values, remoteParticipantHandles: handles[$0.id] ?? [])
        }
    }

    private func restriction(_ filter: CallFilter)
        -> (sql: String, binds: [(OpaquePointer, Int32) -> Void])
    {
        var clauses: [String] = []
        var binds: [(OpaquePointer, Int32) -> Void] = []

        if let from = filter.from {
            clauses.append("r.ZDATE >= ?")
            binds.append { sqlite3_bind_double($0, $1, from.timeIntervalSinceReferenceDate) }
        }
        if let before = filter.before {
            clauses.append("r.ZDATE < ?")
            binds.append { sqlite3_bind_double($0, $1, before.timeIntervalSinceReferenceDate) }
        }
        if let kind = filter.kind {
            clauses.append("r.ZCALLTYPE = ?")
            binds.append { sqlite3_bind_int64($0, $1, kind.callType) }
        }
        switch filter.direction {
        case .outgoing?: clauses.append("COALESCE(r.ZORIGINATED, 0) = 1")
        case .incoming?: clauses.append("COALESCE(r.ZORIGINATED, 0) = 0")
        case .missed?:
            clauses.append("COALESCE(r.ZORIGINATED, 0) = 0 AND COALESCE(r.ZANSWERED, 0) = 0")
        case nil: break
        }
        if let address = filter.address {
            clauses.append(
                """
                (address_key(r.ZADDRESS) = ? OR EXISTS (
                    SELECT 1 FROM \(Self.participantTable) j
                    JOIN \(Self.handleTable) h ON h.Z_PK = j.\(Self.handleKeyColumn)
                    WHERE j.\(Self.callKeyColumn) = r.Z_PK AND address_key(h.ZVALUE) = ?))
                """)
            for _ in 1...2 {
                binds.append { sqlite3_bind_text($0, $1, address.value, -1, Self.transient) }
            }
        }
        return (clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND "), binds)
    }

    func page(_ filter: CallFilter, limit: Int, offset: Int) throws -> CallPage {
        let (clause, binds) = restriction(filter)
        func bindFilter(_ statement: OpaquePointer) {
            for (index, bind) in binds.enumerated() { bind(statement, Int32(index + 1)) }
        }
        let total = try count(
            "SELECT COUNT(*) FROM \(Self.recordTable) r \(clause)", bind: bindFilter)
        let calls = try records(
            CallColumn.listed, "\(clause) ORDER BY r.ZDATE DESC, r.Z_PK DESC LIMIT ? OFFSET ?"
        ) { statement in
            bindFilter(statement)
            sqlite3_bind_int64(statement, Int32(binds.count + 1), Int64(limit))
            sqlite3_bind_int64(statement, Int32(binds.count + 2), Int64(offset))
        }
        return CallPage(calls: calls, total: total)
    }

    func record(id: Int64) throws -> StoredCall? {
        try records(CallColumn.allCases, "WHERE r.Z_PK = ?") { sqlite3_bind_int64($0, 1, id) }.first
    }
}
