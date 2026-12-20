import Foundation
import Synchronization
import Testing

@testable import PhoneMCPCore

@Suite("A call is named by what the history holds, and the log never holds a number")
struct NamingTests {

    private func stocked() -> FakeCallStore {
        let store = FakeCallStore()
        store.callsValue = [
            Fixtures.call(id: 1, at: Fixtures.date(2026, 8, 10, 9, 0), address: "+12125550101"),
            Fixtures.call(
                id: 2, at: Fixtures.date(2026, 8, 12, 20, 15), direction: .outgoing,
                kind: .facetimeVideo, duration: 754, address: "alex@example.com"),
            Fixtures.call(
                id: 3, at: Fixtures.date(2026, 8, 12, 21, 0), direction: .missed, duration: 0,
                address: "", participants: ["+12125550102"]),
        ]
        return store
    }

    private func calls(_ name: String, _ arguments: [String: Value] = [:], store: FakeCallStore) async throws
        -> [[String: Any]]
    {
        let tools = PhoneTools(store: store, calendar: Fixtures.calendar)
        let text = await tools.handle(.init(name: name, arguments: arguments)).text
        let body = try #require(text.components(separatedBy: "\n\n").last)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        return object["calls"] as? [[String: Any]] ?? [object]
    }

    @Test("Each call shows what the history holds beside its id, and codes carry their meaning in words")
    func namesAndWords() async throws {
        let rows = try await calls(ToolCatalog.listName, store: stocked())
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0["Z_PK"] as! Int, $0) })
        #expect(byID[1]?["name"] as? String == "+12125550101, 2026-08-10T09:00:00-04:00")
        #expect(byID[2]?["name"] as? String == "alex@example.com, 2026-08-12T20:15:00-04:00")
        #expect(byID[3]?["name"] as? String == "+12125550102, 2026-08-12T21:00:00-04:00")
        #expect(byID[1]?["ZCALLTYPE in words"] as? String == "phone call")
        #expect(byID[2]?["ZCALLTYPE in words"] as? String == "FaceTime video call")
        #expect(byID[2]?["ZORIGINATED in words"] as? String == "outgoing call")
        #expect(byID[1]?["ZANSWERED in words"] as? String == "answered")
        #expect(byID[3]?["ZANSWERED in words"] as? String == "not answered")
        #expect((byID[2]?["ZANSWERED in words"] as? String)?.hasPrefix("not recorded for an outgoing call") == true)
        #expect(byID[1]?["ZREAD in words"] as? String == "marked as seen")
        #expect(byID[1]?["ZADDRESS is"] as? String == "phone number")
        #expect(byID[2]?["ZADDRESS is"] as? String == "email address")
    }

    @Test("A stored name comes before the number, and a call with neither says so")
    func storedNameAndNothing() async throws {
        let store = FakeCallStore()
        let named = Fixtures.call(id: 7, at: Fixtures.date(2026, 8, 10, 9, 0))
        var values = named.values
        values[.name] = .text("Invented Person")
        let empty = Fixtures.call(id: 8, at: Fixtures.date(2026, 8, 11, 9, 0), address: "")
        store.callsValue = [StoredCall(id: 7, values: values, remoteParticipantHandles: []), empty]
        let rows = try await calls(ToolCatalog.listName, store: store)
        #expect(rows.first { $0["Z_PK"] as? Int == 7 }?["name"] as? String == "Invented Person, 2026-08-10T09:00:00-04:00")
        #expect(
            rows.first { $0["Z_PK"] as? Int == 8 }?["name"] as? String
                == "\(InWords.missingParty), 2026-08-11T09:00:00-04:00")
    }

    @Test("A participant says whether its value is a number or an email")
    func participantsInWords() async throws {
        let store = FakeCallStore()
        store.callsValue = [
            Fixtures.call(
                id: 4, at: Fixtures.date(2026, 8, 12, 21, 0),
                participants: ["+12125550102", "alex@example.com"])
        ]
        let record = try #require(try await calls(ToolCatalog.getName, ["call_id": 4], store: store).first)
        let participants = try #require(record[CallHistoryDatabase.participantTable] as? [[String: Any]])
        #expect(participants.compactMap { $0["ZVALUE is"] as? String } == ["phone number", "email address"])
        #expect(record["name"] as? String == "+12125550101, 2026-08-12T21:00:00-04:00")
    }

    @Test("The touched objects name a call by its kind and date and carry its id, never a number")
    func touchedObjects() async {
        let tools = PhoneTools(store: stocked(), calendar: Fixtures.calendar)
        let list = await tools.handle(.init(name: ToolCatalog.listName))
        #expect(
            list.objects == [
                TouchedObject(name: "phone call, 2026-08-12 21:00", identifier: "3"),
                TouchedObject(name: "FaceTime video call, 2026-08-12 20:15", identifier: "2"),
                TouchedObject(name: "phone call, 2026-08-10 09:00", identifier: "1"),
            ])
        let one = await tools.handle(.init(name: ToolCatalog.getName, arguments: ["call_id": 2]))
        #expect(one.objects == [TouchedObject(name: "FaceTime video call, 2026-08-12 20:15", identifier: "2")])
        let status = await tools.handle(.init(name: ToolCatalog.statusName))
        #expect(status.objects.isEmpty)
    }

    @Test("A call that is not found fails with its kind and names no object")
    func notFound() async {
        let tools = PhoneTools(store: stocked(), calendar: Fixtures.calendar)
        let result = await tools.handle(.init(name: ToolCatalog.getName, arguments: ["call_id": 99]))
        #expect(result.failure == "ToolError.callNotFound")
        #expect(result.objects.isEmpty)
    }

    @Test("No line of the log holds a number, an address, a stored name or an argument value")
    func theLogHoldsNoPhoneNumber() async throws {
        let lines = Mutex<[String]>([])
        let store = stocked()
        let tools = PhoneTools(store: store, calendar: Fixtures.calendar)
        let handler = PhoneMCPServer.handler(tools: tools, log: { line in lines.withLock { $0.append(line) } })
        for request in [
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"phone_list_calls","arguments":{"number":"+1 212 555 0101","from_date":"2026-08-01"}}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"phone_get_call","arguments":{"call_id":2}}}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"phone_get_call","arguments":{"call_id":999}}}"#,
            #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"phone_list_calls","arguments":{"number":"nodigits here"}}}"#,
        ] {
            _ = await handler.respond(to: request)
        }
        let written = lines.withLock { $0 }
        #expect(written.count == 4)
        #expect(written[0].contains("phone call, 2026-08-10 09:00"))
        #expect(written[1].contains("FaceTime video call, 2026-08-12 20:15") && written[1].contains("\"identifier\":\"2\""))
        #expect(written[2].contains("ToolError.callNotFound"))
        #expect(written[3].contains("ToolError.badArgument"))
        let searchable = try written.map { line -> String in
            var fields = try #require(try JSONDecoder().decode(Value.self, from: Data(line.utf8)).objectValue)
            fields["time"] = nil
            fields["milliseconds"] = nil
            return String(decoding: try JSONEncoder().encode(Value.object(fields)), as: UTF8.self)
        }
        for forbidden in ["212", "5550", "555", "alex", "example.com", "2026-08-01", "nodigits", "999"] {
            #expect(searchable.allSatisfy { !$0.contains(forbidden) }, "\(forbidden) reached the log")
        }
        #expect(written.allSatisfy { $0.contains("\"effect\":\"read\"") })
    }
}
