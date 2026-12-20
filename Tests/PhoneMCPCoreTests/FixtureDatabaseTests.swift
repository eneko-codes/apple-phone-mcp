import Foundation
import SQLite3
import Testing

@testable import PhoneMCPCore

private final class Fixture {
    let directory: URL
    private let writer: OpaquePointer

    var path: String { directory.appendingPathComponent("CallHistory.storedata").path }

    static func referenceSeconds(_ date: Date) -> Double { date.timeIntervalSinceReferenceDate }

    init(omitting omitted: Set<String> = []) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("apple-phone-mcp-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var pointer: OpaquePointer?
        let path = directory.appendingPathComponent("CallHistory.storedata").path
        guard sqlite3_open(path, &pointer) == SQLITE_OK, let pointer else {
            throw FixtureError.sqlite("open")
        }
        writer = pointer

        let recordColumns = [
            ("Z_PK", "INTEGER PRIMARY KEY"), ("Z_ENT", "INTEGER"), ("Z_OPT", "INTEGER"),
            ("ZANSWERED", "INTEGER"), ("ZCALLTYPE", "INTEGER"),
            ("ZDISCONNECTED_CAUSE", "INTEGER"), ("ZFACE_TIME_DATA", "INTEGER"),
            ("ZHANDLE_TYPE", "INTEGER"), ("ZORIGINATED", "INTEGER"), ("ZREAD", "INTEGER"),
            ("ZDATE", "TIMESTAMP"), ("ZDURATION", "FLOAT"), ("ZADDRESS", "VARCHAR"),
            ("ZISO_COUNTRY_CODE", "VARCHAR"), ("ZNAME", "VARCHAR"),
            ("ZORIGINATINGDEVICENAME", "VARCHAR"), ("ZSERVICE_PROVIDER", "VARCHAR"),
            ("ZUNIQUE_ID", "VARCHAR"), ("ZLOCATION", "VARCHAR"), ("ZJUNKCONFIDENCE", "INTEGER"),
        ].filter { !omitted.contains($0.0) }

        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA wal_autocheckpoint = 0")
        try execute(
            "CREATE TABLE ZCALLRECORD ("
                + recordColumns.map { "\($0.0) \($0.1)" }.joined(separator: ", ") + ")")
        try execute(
            "CREATE TABLE ZHANDLE (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, "
                + "ZTYPE INTEGER, ZNORMALIZEDVALUE VARCHAR, ZVALUE VARCHAR)")
        try execute(
            "CREATE TABLE Z_2REMOTEPARTICIPANTHANDLES (Z_2REMOTEPARTICIPANTCALLS INTEGER, "
                + "Z_4REMOTEPARTICIPANTHANDLES INTEGER, PRIMARY KEY (Z_2REMOTEPARTICIPANTCALLS, "
                + "Z_4REMOTEPARTICIPANTHANDLES))")
    }

    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(writer, sql, nil, nil, &error) == SQLITE_OK else {
            let detail = error.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(error)
            throw FixtureError.sqlite(detail)
        }
    }

    func closeWriterAndRemoveSidecars() {
        sqlite3_close(writer)
        closed = true
        try? FileManager.default.removeItem(atPath: path + "-wal")
        try? FileManager.default.removeItem(atPath: path + "-shm")
    }

    private var closed = false

    func checkpoint() throws {
        try execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    func insertCall(
        id: Int, at date: Date, originated: Int, answered: Int, type: Int = 1,
        duration: Double = 60, address: String? = "+12125550101",
        provider: String = "com.apple.Telephony"
    ) throws {
        let addressSQL = address.map { "'\($0)'" } ?? "NULL"
        try execute(
            """
            INSERT INTO ZCALLRECORD (Z_PK, ZDATE, ZDURATION, ZORIGINATED, ZANSWERED, ZCALLTYPE,
                                     ZADDRESS, ZSERVICE_PROVIDER, ZUNIQUE_ID)
            VALUES (\(id), \(Self.referenceSeconds(date)), \(duration), \(originated),
                    \(answered), \(type), \(addressSQL), '\(provider)', 'UNIQUE-\(id)')
            """)
    }

    func insertManyCalls(_ count: Int) throws {
        let start = Self.referenceSeconds(Fixtures.date(2026, 8, 1))
        try execute(
            """
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < \(count))
            INSERT INTO ZCALLRECORD (Z_PK, ZDATE, ZDURATION, ZORIGINATED, ZANSWERED, ZCALLTYPE,
                                     ZADDRESS)
            SELECT i, \(start) + i * 60, 60, 0, 1, 1, '+121255501' || printf('%02d', i % 100)
            FROM n
            """)
    }

    func insertParticipant(call: Int, handle: Int, value: String) throws {
        try execute("INSERT OR IGNORE INTO ZHANDLE (Z_PK, ZVALUE) VALUES (\(handle), '\(value)')")
        try execute(
            "INSERT INTO Z_2REMOTEPARTICIPANTHANDLES VALUES (\(call), \(handle))")
    }

    deinit {
        if !closed { sqlite3_close(writer) }
        try? FileManager.default.removeItem(at: directory)
    }
}

private enum FixtureError: Error {
    case sqlite(String)
}

extension StoredCall {
    func integer(_ column: CallColumn) -> Int64? {
        guard case .integer(let number)? = values[column] else { return nil }
        return number
    }

    func text(_ column: CallColumn) -> String? {
        guard case .text(let text)? = values[column] else { return nil }
        return text
    }

    var participantValues: [String] { remoteParticipantHandles.compactMap(\.value) }
}

@Suite("Call history database")
struct FixtureDatabaseTests {

    private func populated() throws -> Fixture {
        let fixture = try Fixture()
        try fixture.insertCall(
            id: 1, at: Fixtures.date(2026, 8, 10, 9, 0), originated: 0, answered: 1)
        try fixture.insertCall(
            id: 2, at: Fixtures.date(2026, 8, 11, 18, 30), originated: 0, answered: 0,
            duration: 0, address: "2125550102")
        try fixture.checkpoint()
        try fixture.insertCall(
            id: 3, at: Fixtures.date(2026, 8, 12, 20, 15), originated: 1, answered: 0, type: 8,
            duration: 754.6, address: "alex@example.com", provider: "com.apple.FaceTime")
        try fixture.insertCall(
            id: 4, at: Fixtures.date(2026, 8, 12, 21, 0), originated: 1, answered: 0, type: 16,
            address: "+12125550102", provider: "com.apple.FaceTime")
        try fixture.insertParticipant(call: 4, handle: 10, value: "+12125550102")
        try fixture.insertParticipant(call: 4, handle: 11, value: "+12125550103")
        return fixture
    }

    @Test("Calls still in the write-ahead log are read")
    func readsThroughTheWAL() async throws {
        let fixture = try populated()
        let walSize =
            (try FileManager.default.attributesOfItem(atPath: fixture.path + "-wal")[.size]
            as? NSNumber)?.intValue ?? 0
        #expect(walSize > 0, "the fixture should be holding rows in its WAL")

        let page = try await SystemCallStore(databasePath: fixture.path)
            .calls(CallFilter(), limit: 50, offset: 0)
        #expect(page.total == 4)
        #expect(page.calls.map(\.id) == [4, 3, 2, 1])
    }

    @Test("A database nobody has open any more is still read, and nothing is created beside it")
    func readsAfterTheWriterQuits() async throws {
        let fixture = try populated()
        fixture.closeWriterAndRemoveSidecars()

        let page = try await SystemCallStore(databasePath: fixture.path)
            .calls(CallFilter(), limit: 50, offset: 0)
        #expect(page.total == 4)
        #expect(!FileManager.default.fileExists(atPath: fixture.path + "-wal"))
        #expect(!FileManager.default.fileExists(atPath: fixture.path + "-shm"))
    }

    @Test("Columns decode into the stored names and types")
    func decodesColumns() async throws {
        let fixture = try populated()
        let store = SystemCallStore(databasePath: fixture.path)
        let calls = try await store.calls(CallFilter(), limit: 50, offset: 0).calls
        let byID = Dictionary(uniqueKeysWithValues: calls.map { ($0.id, $0) })

        #expect(byID[1]?.values[.date] == .date(Fixtures.date(2026, 8, 10, 9, 0)))
        #expect(byID[1]?.integer(.originated) == 0)
        #expect(byID[1]?.integer(.answered) == 1)
        #expect(byID[1]?.values[.duration] == .real(60))
        #expect(byID[2]?.integer(.answered) == 0)
        #expect(byID[2]?.text(.address) == "2125550102")
        #expect(byID[3]?.integer(.originated) == 1)
        #expect(byID[3]?.integer(.callType) == 8)
        #expect(byID[3]?.values[.duration] == .real(754.6))
        #expect(byID[3]?.values[.read] == .null)
        #expect(byID[4]?.integer(.callType) == 16)
        #expect(byID[4]?.participantValues == ["+12125550102", "+12125550103"])
        #expect(byID[1]?.participantValues == [])
    }

    @Test("A page holds the listed columns only, and one call holds every clear column")
    func columnSets() async throws {
        let fixture = try populated()
        let store = SystemCallStore(databasePath: fixture.path)
        let listed = try #require(try await store.calls(CallFilter(), limit: 1, offset: 0).calls.first)
        #expect(Set(listed.values.keys) == Set(CallColumn.listed))
        let whole = try #require(try await store.call(id: 3))
        #expect(whole.text(.serviceProvider) == "com.apple.FaceTime")
        #expect(whole.text(.uniqueID) == "UNIQUE-3")
        #expect(whole.values[.location] == .null)
        #expect(Set(whole.values.keys).isSubset(of: Set(CallColumn.allCases)))
    }

    @Test("A column whose meaning is not clear is never returned, by a page or by one call")
    func unclearColumnsAreNotReturned() async throws {
        let fixture = try populated()
        try fixture.execute("UPDATE ZCALLRECORD SET ZJUNKCONFIDENCE = 3, ZDISCONNECTED_CAUSE = 7, ZLOCATION = 'Invented City'")
        let tools = PhoneTools(
            store: SystemCallStore(databasePath: fixture.path), calendar: Fixtures.calendar)
        func object(_ name: String, _ arguments: [String: Value]) async throws -> [String: Any] {
            let text = await tools.handle(.init(name: name, arguments: arguments)).text
            let body = try #require(text.components(separatedBy: "\n\n").last)
            return try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        }
        let whole = try await object(ToolCatalog.getName, ["call_id": 3])
        #expect(whole["ZLOCATION"] as? String == "Invented City")
        #expect(Set(whole.keys.filter { !$0.hasSuffix(" in words") && !$0.hasSuffix(" is") && $0 != "name" && $0 != "names" }) == [
            "Z_PK", "ZDATE", "ZDURATION", "ZORIGINATED", "ZANSWERED", "ZCALLTYPE", "ZADDRESS", "ZREAD",
            "ZNAME", "ZLOCATION", "ZISO_COUNTRY_CODE", "ZSERVICE_PROVIDER", "ZORIGINATINGDEVICENAME",
            "ZUNIQUE_ID", "ZDIDENABLETRANSLATION", "ZWASEMERGENCYCALL", "ZUSEDEMERGENCYVIDEOSTREAMING",
            "Z_2REMOTEPARTICIPANTHANDLES",
        ])
        let page = try await object(ToolCatalog.listName, [:])
        let first = try #require((page["calls"] as? [[String: Any]])?.first)
        #expect(Set(first.keys.filter { !$0.hasSuffix(" in words") && !$0.hasSuffix(" is") && $0 != "name" && $0 != "names" }) == [
            "Z_PK", "ZDATE", "ZDURATION", "ZORIGINATED", "ZANSWERED", "ZCALLTYPE", "ZADDRESS", "ZREAD",
            "Z_2REMOTEPARTICIPANTHANDLES",
        ])
    }

    @Test("A date stored as a whole number is read as seconds since 2001, like one stored as a fraction")
    func integerDates() async throws {
        let fixture = try Fixture()
        try fixture.insertCall(id: 1, at: Fixtures.date(2026, 8, 10, 9, 0), originated: 0, answered: 1)
        let seconds = Int(Fixture.referenceSeconds(Fixtures.date(2026, 8, 10, 9, 0)))
        try fixture.execute("UPDATE ZCALLRECORD SET ZDATE = \(seconds) WHERE Z_PK = 1")
        let call = try #require(try await SystemCallStore(databasePath: fixture.path).call(id: 1))
        #expect(call.values[.date] == .date(Date(timeIntervalSinceReferenceDate: Double(seconds))))
    }

    @Test("A call with no address is listed with a null address, and no number filter matches it")
    func callWithoutAddress() async throws {
        let fixture = try Fixture()
        try fixture.insertCall(id: 1, at: Fixtures.date(2026, 8, 10, 9, 0), originated: 0, answered: 0, address: nil)
        let store = SystemCallStore(databasePath: fixture.path)
        let listed = try await store.calls(CallFilter(), limit: 5, offset: 0)
        #expect(listed.calls.first?.values[.address] == .null)
        var filter = CallFilter()
        filter.address = AddressKey("2125550101")!
        #expect(try await store.calls(filter, limit: 5, offset: 0).total == 0)
    }

    @Test("A participant carries its value and its normalised value under the stored names")
    func participantColumns() async throws {
        let fixture = try Fixture()
        try fixture.insertCall(id: 1, at: Fixtures.date(2026, 8, 10, 9, 0), originated: 1, answered: 0)
        try fixture.insertParticipant(call: 1, handle: 5, value: "+1 212 555 0105")
        try fixture.execute("UPDATE ZHANDLE SET ZNORMALIZEDVALUE = '+12125550105' WHERE Z_PK = 5")
        let tools = PhoneTools(
            store: SystemCallStore(databasePath: fixture.path), calendar: Fixtures.calendar)
        let text = await tools.handle(.init(name: ToolCatalog.getName, arguments: ["call_id": 1])).text
        let body = try #require(text.components(separatedBy: "\n\n").last)
        let record = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        let participants = try #require(record[CallHistoryDatabase.participantTable] as? [[String: String]])
        #expect(participants == [["ZVALUE": "+1 212 555 0105", "ZNORMALIZEDVALUE": "+12125550105", "ZVALUE is": "phone number"]])
    }

    @Test("Filters are applied in SQL and in the address match")
    func filters() async throws {
        let fixture = try populated()
        let store = SystemCallStore(databasePath: fixture.path)

        var missed = CallFilter()
        missed.direction = .missed
        #expect(try await store.calls(missed, limit: 50, offset: 0).calls.map(\.id) == [2])

        var range = CallFilter()
        range.from = Fixtures.date(2026, 8, 11)
        range.before = Fixtures.date(2026, 8, 12, 21, 0)
        #expect(try await store.calls(range, limit: 50, offset: 0).calls.map(\.id) == [3, 2])

        var number = CallFilter()
        number.address = AddressKey("+1 212 555 0102")!
        let page = try await store.calls(number, limit: 1, offset: 0)
        #expect(page.total == 2)
        #expect(page.calls.map(\.id) == [4])
    }

    @Test("The database pages at the source: a page, the total, and no tie between two calls")
    func pagesAtTheSource() async throws {
        let fixture = try Fixture()
        for id in 1...10 {
            try fixture.insertCall(id: id, at: Fixtures.date(2026, 8, 10, 9, 0), originated: 1, answered: 0)
        }
        let store = SystemCallStore(databasePath: fixture.path)
        var seen: [Int64] = []
        for offset in stride(from: 0, to: 10, by: 4) {
            let page = try await store.calls(CallFilter(), limit: 4, offset: offset)
            #expect(page.total == 10)
            seen += page.calls.map(\.id)
        }
        #expect(seen == Array((1...10).reversed()).map(Int64.init))
        #expect(try await store.calls(CallFilter(), limit: 4, offset: 10).calls.isEmpty)
        #expect(try await store.calls(CallFilter(), limit: 4, offset: 10).total == 10)
    }

    @Test("Each direction and kind is a predicate the database applies")
    func directionAndKindPredicates() async throws {
        let fixture = try populated()
        let store = SystemCallStore(databasePath: fixture.path)
        func ids(_ change: (inout CallFilter) -> Void) async throws -> [Int64] {
            var filter = CallFilter()
            change(&filter)
            let page = try await store.calls(filter, limit: 50, offset: 0)
            #expect(page.total == page.calls.count)
            return page.calls.map(\.id)
        }
        #expect(try await ids { $0.direction = .outgoing } == [4, 3])
        #expect(try await ids { $0.direction = .incoming } == [2, 1])
        #expect(try await ids { $0.direction = .missed } == [2])
        #expect(try await ids { $0.kind = .phone } == [2, 1])
        #expect(try await ids { $0.kind = .facetimeVideo } == [3])
        #expect(try await ids { $0.kind = .facetimeAudio } == [4])
    }

    @Test("An address filter combines with the date and the direction, and matches an email in any case")
    func addressCombinesWithOtherFilters() async throws {
        let fixture = try populated()
        let store = SystemCallStore(databasePath: fixture.path)
        let number = AddressKey("+1 212 555 0102")!

        var recent = CallFilter()
        recent.address = number
        recent.from = Fixtures.date(2026, 8, 12, 0, 0)
        #expect(try await store.calls(recent, limit: 50, offset: 0).calls.map(\.id) == [4])

        var missed = CallFilter()
        missed.address = number
        missed.direction = .missed
        let page = try await store.calls(missed, limit: 50, offset: 0)
        #expect(page.calls.map(\.id) == [2])
        #expect(page.total == 1)

        var email = CallFilter()
        email.address = AddressKey("ALEX@Example.com")!
        #expect(try await store.calls(email, limit: 50, offset: 0).calls.map(\.id) == [3])
    }

    @Test("A page under an address filter holds only the page, and the total counts every match")
    func addressFilterPages() async throws {
        let fixture = try Fixture()
        for id in 1...9 {
            let address = id.isMultiple(of: 3) ? "+12125550199" : "+12125550101"
            try fixture.insertCall(
                id: id, at: Fixtures.date(2026, 8, 10, 9, id), originated: 0, answered: 1,
                address: address)
        }
        var filter = CallFilter()
        filter.address = AddressKey("2125550101")!
        let store = SystemCallStore(databasePath: fixture.path)
        let first = try await store.calls(filter, limit: 4, offset: 0)
        #expect(first.total == 6)
        #expect(first.calls.map(\.id) == [8, 7, 5, 4])
        let second = try await store.calls(filter, limit: 4, offset: 4)
        #expect(second.calls.map(\.id) == [2, 1])
        #expect(second.total == 6)
    }

    @Test("An address filter finds a number held only by a participant, and keeps all of them")
    func addressFilterReadsParticipants() async throws {
        let fixture = try Fixture()
        for id in 1...4 {
            try fixture.insertCall(
                id: id, at: Fixtures.date(2026, 8, 10, 9, id), originated: 1, answered: 0,
                address: "+12125550101")
        }
        try fixture.insertParticipant(call: 2, handle: 20, value: "+12125550105")
        try fixture.insertParticipant(call: 2, handle: 21, value: "+12125550106")
        try fixture.insertParticipant(call: 4, handle: 20, value: "+12125550105")
        try fixture.insertParticipant(call: 3, handle: 22, value: "+12125550107")
        var filter = CallFilter()
        filter.address = AddressKey("2125550105")!
        let store = SystemCallStore(databasePath: fixture.path)
        let page = try await store.calls(filter, limit: 50, offset: 0)
        #expect(page.total == 2)
        #expect(page.calls.map(\.id) == [4, 2])
        #expect(
            page.calls.map(\.participantValues) == [
                ["+12125550105"], ["+12125550105", "+12125550106"],
            ])
    }

    @Test("A filter by date pages in SQL with its own total")
    func dateFilterPages() async throws {
        let fixture = try Fixture()
        for id in 1...6 {
            try fixture.insertCall(id: id, at: Fixtures.date(2026, 8, id, 9, 0), originated: 0, answered: 1)
        }
        var filter = CallFilter()
        filter.from = Fixtures.date(2026, 8, 2, 0, 0)
        filter.before = Fixtures.date(2026, 8, 5, 0, 0)
        let page = try await SystemCallStore(databasePath: fixture.path)
            .calls(filter, limit: 2, offset: 1)
        #expect(page.total == 3)
        #expect(page.calls.map(\.id) == [3, 2])
    }

    @Test("The participants of a page are read for that page's calls alone")
    func participantsOfThePage() async throws {
        let fixture = try Fixture()
        for id in 1...3 {
            try fixture.insertCall(id: id, at: Fixtures.date(2026, 8, id, 9, 0), originated: 1, answered: 0)
            try fixture.insertParticipant(call: id, handle: 10 + id, value: "+121255501\(10 + id)")
        }
        let page = try await SystemCallStore(databasePath: fixture.path)
            .calls(CallFilter(), limit: 1, offset: 1)
        #expect(page.calls.map(\.participantValues) == [["+12125550112"]])
    }

    @Test("A cancelled call is interrupted inside a long statement, and the same statement completes when it is not")
    func cancelledStatementStops() async throws {
        let fixture = try Fixture()
        try fixture.insertManyCalls(2_000)
        let heavy = "SELECT COUNT(*) FROM ZCALLRECORD a, ZCALLRECORD b"
        try CallHistoryDatabase(path: fixture.path).execute(heavy)

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try CallHistoryDatabase(path: fixture.path).execute(heavy)
        }
        await #expect(throws: ToolError.self) { try await task.value }
    }

    @Test("A cancelled call stops reading")
    func cancelledScanStops() async throws {
        let fixture = try Fixture()
        try fixture.insertCall(id: 1, at: Fixtures.date(2026, 8, 10, 9, 0), originated: 0, answered: 1)
        let store = SystemCallStore(databasePath: fixture.path)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await store.calls(CallFilter(), limit: 1, offset: 0)
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test("status counts every call and the span they cover")
    func status() async throws {
        let fixture = try populated()
        let status = try await SystemCallStore(databasePath: fixture.path).status()
        #expect(status.access == .granted)
        #expect(status.callCount == 4)
        #expect(status.oldestCall == Fixtures.date(2026, 8, 10, 9, 0))
        #expect(status.newestCall == Fixtures.date(2026, 8, 12, 21, 0))
        #expect(status.missingColumns.contains("ZNAME") == false)
        #expect((status.writeAheadLogBytes ?? 0) > 0)
    }

    @Test("call(id:) finds one call and answers nil for an unknown id")
    func singleCall() async throws {
        let fixture = try populated()
        let store = SystemCallStore(databasePath: fixture.path)
        #expect(try await store.call(id: 3)?.text(.address) == "alex@example.com")
        #expect(try await store.call(id: 999) == nil)
    }

    @Test("The handle this server opens refuses every write")
    func refusesWrites() throws {
        let fixture = try populated()
        let database = try CallHistoryDatabase(path: fixture.path)
        for statement in [
            "UPDATE ZCALLRECORD SET ZDURATION = 0", "DELETE FROM ZCALLRECORD", "CREATE TABLE intruder (x)",
        ] {
            #expect(throws: ToolError.self, "\(statement)") { try database.execute(statement) }
        }
        #expect(try database.read { try database.callCount() } == 4)
    }

    @Test("A missing load-bearing column is reported as a schema change, not an empty result")
    func missingRequiredColumn() async throws {
        let fixture = try Fixture(omitting: ["ZCALLTYPE"])
        await #expect(throws: ToolError.schemaUnsupported(table: "ZCALLRECORD", missing: ["ZCALLTYPE"])) {
            _ = try await SystemCallStore(databasePath: fixture.path)
                .calls(CallFilter(), limit: 50, offset: 0)
        }
    }

    @Test("A missing optional column degrades to NULL and is reported")
    func missingOptionalColumn() async throws {
        let fixture = try Fixture(omitting: ["ZDISCONNECTED_CAUSE", "ZNAME"])
        try fixture.insertCall(
            id: 1, at: Fixtures.date(2026, 8, 10, 9, 0), originated: 0, answered: 1)
        let store = SystemCallStore(databasePath: fixture.path)
        let record = try await store.call(id: 1)
        #expect(record?.values[.name] == nil)
        #expect(record?.integer(.answered) == 1)
        let missing = try await store.status().missingColumns
        #expect(missing.contains("ZNAME"))
        #expect(!missing.contains("ZDISCONNECTED_CAUSE"))
    }

    @Test("A path with no database is reported missing, and nothing is created there")
    func missingFile() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("apple-phone-mcp-absent-\(UUID().uuidString).storedata").path
        let store = SystemCallStore(databasePath: path)
        #expect(store.access() == .missing(path: path))
        await #expect(throws: ToolError.self) {
            _ = try await store.calls(CallFilter(), limit: 1, offset: 0)
        }
        #expect(!FileManager.default.fileExists(atPath: path))
    }
}
