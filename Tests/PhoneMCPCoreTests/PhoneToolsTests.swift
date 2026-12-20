import Foundation
import Testing

@testable import PhoneMCPCore

@Suite("Tool dispatch")
struct PhoneToolsTests {

    private func call(
        _ name: String, _ arguments: [String: Value] = [:],
        store: FakeCallStore = FakeCallStore()
    ) async -> (text: String, isError: Bool) {
        let tools = PhoneTools(store: store, calendar: Fixtures.calendar)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else {
            return ("(no text content)", true)
        }
        return (text, result.isError)
    }

    private func stocked() -> FakeCallStore {
        let store = FakeCallStore()
        store.callsValue = [
            Fixtures.call(id: 1, at: Fixtures.date(2026, 8, 10, 9, 0), address: "+12125550101"),
            Fixtures.call(
                id: 2, at: Fixtures.date(2026, 8, 11, 18, 30), direction: .missed, duration: 0,
                address: "2125550102"),
            Fixtures.call(
                id: 3, at: Fixtures.date(2026, 8, 12, 20, 15), direction: .outgoing,
                kind: .facetimeVideo, duration: 754, address: "alex@example.com"),
            Fixtures.call(
                id: 4, at: Fixtures.date(2026, 8, 12, 21, 0), direction: .outgoing,
                kind: .facetimeAudio, address: "+12125550102", participants: ["+12125550102", "+12125550103"]),
        ]
        return store
    }

    private func json(_ text: String) throws -> [String: Any] {
        let body = try #require(text.components(separatedBy: "\n\n").last)
        return try #require(
            try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
    }

    private func ids(_ text: String) throws -> [Int] {
        let calls = try #require(try json(text)["calls"] as? [[String: Any]])
        return calls.compactMap { $0["Z_PK"] as? Int }
    }

    @Test("Every tool has a unique name, title and description")
    func catalogueIsWellFormed() {
        let tools = ToolCatalog.all()
        let names = tools.map(\.name)
        #expect(names.count == Set(names).count)
        for tool in tools {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
        }
    }

    @Test("No property declares a union type")
    func noUnionTypesInSchemas() {
        for tool in ToolCatalog.all() {
            guard case .object(let schema) = tool.inputSchema,
                case .object(let properties)? = schema["properties"]
            else { continue }
            for (property, definition) in properties {
                guard case .object(let fields) = definition else { continue }
                if case .array = fields["type"] {
                    Issue.record("\(tool.name).\(property) declares a union type")
                }
            }
        }
    }

    @Test("Every tool is annotated read-only and closed-world")
    func everyToolReads() {
        for tool in ToolCatalog.all() {
            #expect(tool.annotations.readOnlyHint == true, "\(tool.name)")
            #expect(tool.annotations.destructiveHint == false, "\(tool.name)")
            #expect(tool.annotations.openWorldHint == false, "\(tool.name)")
        }
    }

    @Test("phone_status reports access, the count, the span and the binary path")
    func statusWithAccess() async throws {
        let (text, isError) = await call(ToolCatalog.statusName, store: stocked())
        #expect(!isError)
        let status = try json(text)
        #expect(status["access"] as? String == "granted")
        #expect(status["callCount"] as? Int == 4)
        #expect(status["oldestCall"] as? String == "2026-08-10T09:00:00-04:00")
        #expect(status["newestCall"] as? String == "2026-08-12T21:00:00-04:00")
        #expect(status["binary"] as? String == PhoneTools.binaryPath)
        #expect(status["problem"] == nil)
        #expect(!text.localizedCaseInsensitiveContains("contacts"))
    }

    @Test("phone_status answers when access to the folder is missing, and names the fix")
    func statusWorksWithoutAccess() async throws {
        let store = FakeCallStore()
        store.accessValue = .denied
        let (text, isError) = await call(ToolCatalog.statusName, store: store)
        #expect(!isError)
        let status = try json(text)
        #expect(status["access"] as? String == "denied")
        #expect(status["problem"] as? String == ToolError.accessMessage(.denied))
        #expect(status["binary"] as? String == PhoneTools.binaryPath)
    }

    @Test("phone_status lists the columns of the history it expected and did not find")
    func statusListsMissingColumns() async throws {
        let store = stocked()
        store.missingColumnsValue = ["ZNAME", "ZHANDLE.ZNORMALIZEDVALUE"]
        let status = try json(await call(ToolCatalog.statusName, store: store).text)
        #expect(status["missingColumns"] as? [String] == ["ZNAME", "ZHANDLE.ZNORMALIZEDVALUE"])
        #expect(try json(await call(ToolCatalog.statusName, store: stocked()).text)["missingColumns"] as? [String] == [])
    }

    @Test("Reads are refused without access to the folder, before the history is touched")
    func readsNeedAccess() async {
        let store = stocked()
        store.accessValue = .denied
        for (name, arguments) in [
            (ToolCatalog.listName, [String: Value]()), (ToolCatalog.getName, ["call_id": 1]),
        ] {
            let (text, isError) = await call(name, arguments, store: store)
            #expect(isError, "\(name)")
            #expect(text == ToolError.accessMessage(.denied), "\(name)")
        }
        #expect(store.lastFilter == nil)
    }

    @Test("A wrong argument is refused before the access to the history is even probed")
    func wrongArgumentComesFirst() async {
        let store = stocked()
        store.accessValue = .denied
        let (text, isError) = await call(ToolCatalog.listName, ["direction": "inbound"], store: store)
        #expect(isError)
        #expect(text.contains("expected one of"))
        let (identifier, identifierRefused) = await call(ToolCatalog.getName, ["call_id": 0], store: store)
        #expect(identifierRefused)
        #expect(identifier.contains("a whole number from"))
    }

    @Test("An unknown tool is refused")
    func unknownTool() async {
        let (text, isError) = await call("delete_call")
        #expect(isError)
        #expect(text.contains("not a tool of this server"))
    }

    @Test("The contact filter no longer exists, and is refused as an unknown argument")
    func contactFilterIsGone() async {
        let (text, isError) = await call(ToolCatalog.listName, ["contact": "Alex"], store: stocked())
        #expect(isError)
        #expect(text.contains("Unknown argument 'contact'"))
        #expect(ToolCatalog.argumentNames(of: ToolCatalog.listName)?.contains("contact") == false)
    }

    @Test("Calls are listed newest first under the history's own column names")
    func listsNewestFirst() async throws {
        let (text, isError) = await call(ToolCatalog.listName, store: stocked())
        #expect(!isError)
        let result = try json(text)
        #expect(result["names"] as? String == Format.contactsNotice)
        #expect(result["total"] as? Int == 4)
        #expect(try ids(text) == [4, 3, 2, 1])
        let calls = try #require(result["calls"] as? [[String: Any]])
        let first = try #require(calls.first)
        #expect(Set(first.keys.filter { !$0.hasSuffix(" in words") && !$0.hasSuffix(" is") && $0 != "name" && $0 != "names" }) == [
            "Z_PK", "ZDATE", "ZDURATION", "ZORIGINATED", "ZANSWERED", "ZCALLTYPE", "ZADDRESS", "ZREAD",
            "Z_2REMOTEPARTICIPANTHANDLES",
        ])
        #expect(first["ZDATE"] as? String == "2026-08-12T21:00:00-04:00")
        #expect(first["ZCALLTYPE"] as? Int == 16)
        #expect(first["ZADDRESS"] as? String == "+12125550102")
        let participants = try #require(first[CallHistoryDatabase.participantTable] as? [[String: Any]])
        #expect(participants.compactMap { $0["ZVALUE"] as? String } == ["+12125550102", "+12125550103"])
    }

    @Test("direction, kind and a date range combine with AND")
    func filtersCombine() async throws {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.listName,
            ["direction": "outgoing", "kind": "facetime_video", "from_date": "2026-08-12", "to_date": "2026-08-12"],
            store: store)
        #expect(!isError)
        #expect(try ids(text) == [3])
        #expect(store.lastFilter?.before == Fixtures.date(2026, 8, 13, 0, 0))
    }

    @Test("A number matches however it was stored, with or without country code")
    func numberFilterIgnoresFormatting() async throws {
        let store = stocked()
        let (text, _) = await call(
            ToolCatalog.listName, ["number": "+1 212 555 01 02"], store: store)
        #expect(try ids(text) == [4, 2])
        #expect(store.lastFilter?.address == AddressKey("2125550102"))
    }

    @Test("A number with no digits is refused")
    func numberWithoutDigits() async {
        let (text, isError) = await call(ToolCatalog.listName, ["number": "unknown"])
        #expect(isError)
        #expect(text.contains("it has no digits"))
    }

    @Test("A misspelt choice is refused rather than widening the filter")
    func badChoice() async {
        let (text, isError) = await call(ToolCatalog.listName, ["direction": "inbound"])
        #expect(isError)
        #expect(text.contains("expected one of"))
    }

    @Test("A range that ends before it starts is refused")
    func endBeforeStart() async {
        let (text, isError) = await call(
            ToolCatalog.listName, ["from_date": "2026-08-12", "to_date": "2026-08-01"])
        #expect(isError)
        #expect(text.contains("'to_date' ends before 'from_date'"))
    }

    @Test("Paging says where the next page starts, before the data")
    func paging() async throws {
        let (text, _) = await call(ToolCatalog.listName, ["limit": 2], store: stocked())
        #expect(text.hasPrefix("Showing 1–2 of 4 calls. Pass offset=2 for the next page.\n\n{"))
        #expect(try ids(text) == [4, 3])
        let (last, _) = await call(
            ToolCatalog.listName, ["limit": 2, "offset": 2], store: stocked())
        #expect(last.hasPrefix("Showing 3–4 of 4 calls. That is all.\n\n"))
        #expect(try ids(last) == [2, 1])
    }

    @Test("phone_get_call returns every clear column the history keeps for the call")
    func everyColumn() async throws {
        let store = FakeCallStore()
        store.callsValue = [
            StoredCall(
                id: 9,
                values: [
                    .primaryKey: .integer(9), .date: .date(Fixtures.date(2026, 8, 12, 20, 15)),
                    .duration: .real(192), .originated: .integer(0), .answered: .integer(1),
                    .callType: .integer(1), .address: .text("+12125550104"), .read: .integer(1),
                    .name: .text("Invented Name"), .serviceProvider: .text("com.apple.Telephony"),
                    .countryCode: .text("us"), .uniqueID: .text("CALL-9"),
                ],
                remoteParticipantHandles: [])
        ]
        let (text, isError) = await call(ToolCatalog.getName, ["call_id": 9], store: store)
        #expect(!isError)
        let record = try json(text)
        #expect(record.keys.filter { !$0.hasSuffix(" in words") && !$0.hasSuffix(" is") && $0 != "name" && $0 != "names" }.count == CallColumn.allCases.count + 1)
        #expect(record.keys.contains("ZORIGINATINGDEVICENAME") && record.keys.contains("ZWASEMERGENCYCALL"))
        #expect(record["Z_PK"] as? Int == 9)
        #expect(record["ZDATE"] as? String == "2026-08-12T20:15:00-04:00")
        #expect(record["ZDURATION"] as? Double == 192)
        #expect(record["ZNAME"] as? String == "Invented Name")
        #expect(record["ZSERVICE_PROVIDER"] as? String == "com.apple.Telephony")
        #expect(record["ZISO_COUNTRY_CODE"] as? String == "us")
        #expect(record["ZLOCATION"] is NSNull)
        #expect(record["ZORIGINATED"] as? Int == 0)
        #expect(record["ZANSWERED"] as? Int == 1)
    }

    @Test("phone_get_call lists every participant of a group call, a page at a time")
    func groupParticipants() async throws {
        let (text, _) = await call(ToolCatalog.getName, ["call_id": 4], store: stocked())
        let record = try json(text)
        let participants = try #require(record[CallHistoryDatabase.participantTable] as? [[String: Any]])
        #expect(participants.count == 2)
        #expect(!text.contains("Showing"))

        let (page, _) = await call(
            ToolCatalog.getName, ["call_id": 4, "limit": 1, "offset": 1], store: stocked())
        #expect(page.hasPrefix("Showing 2–2 of 2 participants. That is all.\n\n"))
        let second = try #require(
            try json(page)[CallHistoryDatabase.participantTable] as? [[String: Any]])
        #expect(second.compactMap { $0["ZVALUE"] as? String } == ["+12125550103"])
    }

    @Test("An unknown id is reported as such")
    func unknownID() async {
        let (text, isError) = await call(ToolCatalog.getName, ["call_id": 999], store: stocked())
        #expect(isError)
        #expect(text.contains("No call exists with id 999"))
    }

    @Test("A store failure becomes an error result, not a crash")
    func storeFailure() async {
        let store = stocked()
        store.failure = ToolError.storeFailure("disk I/O error")
        let (text, isError) = await call(ToolCatalog.listName, store: store)
        #expect(isError)
        #expect(text.contains("disk I/O error"))
    }
}
