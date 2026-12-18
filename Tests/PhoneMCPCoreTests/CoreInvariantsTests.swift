import Foundation
import Testing

@testable import PhoneMCPCore

@Suite("Core invariants")
struct CoreInvariantsTests {

    @Test("The database URI is read-only and never immutable")
    func uriIsReadOnly() {
        let uri = CallHistoryDatabase.uri(forPath: "/Users/user/Library/CallHistory.storedata")
        #expect(uri == "file:/Users/user/Library/CallHistory.storedata?mode=ro")
        #expect(!uri.contains("immutable"))
    }

    @Test("immutable is used only when no process has the database open")
    func immutableOnlyWithoutSidecars() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("apple-phone-mcp-sidecars-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("CallHistory.storedata").path

        #expect(CallHistoryDatabase.openingURI(forPath: path).hasSuffix("?mode=ro&immutable=1"))
        FileManager.default.createFile(atPath: path + "-wal", contents: Data())
        #expect(CallHistoryDatabase.openingURI(forPath: path).hasSuffix("?mode=ro&immutable=1"))
        FileManager.default.createFile(atPath: path + "-shm", contents: Data())
        #expect(CallHistoryDatabase.openingURI(forPath: path).hasSuffix("?mode=ro"))
    }

    @Test("A path cannot smuggle in its own query string")
    func pathCannotChangeTheMode() {
        let uri = CallHistoryDatabase.uri(forPath: "/tmp/odd?mode=rw#x%")
        #expect(uri.hasSuffix("?mode=ro"))
        #expect(uri.components(separatedBy: "?").count == 2)
        #expect(!uri.contains("#"))
    }

    @Test("A permission refusal is told apart from a missing file")
    func errnoClassification() {
        #expect(CallHistoryDatabase.classify(errno: EPERM, path: "/x") == .denied)
        #expect(CallHistoryDatabase.classify(errno: EACCES, path: "/x") == .denied)
        #expect(CallHistoryDatabase.classify(errno: ENOENT, path: "/x") == .missing(path: "/x"))
        #expect(CallHistoryDatabase.isPermissionDenied(code: 23, systemErrno: 0))
        #expect(CallHistoryDatabase.isPermissionDenied(code: 14, systemErrno: EPERM))
        #expect(!CallHistoryDatabase.isPermissionDenied(code: 14, systemErrno: ENOENT))
    }

    @Test("Call kinds map to the stored ZCALLTYPE values and are spelled as the filter takes them")
    func kindMapping() {
        #expect(CallKind.phone.callType == 1)
        #expect(CallKind.facetimeVideo.callType == 8)
        #expect(CallKind.facetimeAudio.callType == 16)
        #expect(CallKind(rawValue: "facetime_audio") == .facetimeAudio)
        #expect(CallKind(rawValue: "other") == nil)
    }

    @Test("Every column returned has a meaning, a stored type and a stored name that is not renamed")
    func columnsAreStoredNames() {
        for column in CallColumn.allCases {
            #expect(column.rawValue.hasPrefix("Z"), "\(column)")
            #expect(!column.meaning.isEmpty, "\(column)")
        }
        #expect(CallColumn.required.allSatisfy { CallColumn.allCases.contains($0) })
        #expect(Set(CallColumn.allCases.map(\.rawValue)).count == CallColumn.allCases.count)
    }

    @Test("Addresses compare on their last nine digits, emails case-insensitively")
    func addressKeys() {
        #expect(AddressKey("+1 212 555 0101") == AddressKey("2125550101"))
        #expect(AddressKey("(212) 555-0101") == AddressKey("+12125550101"))
        #expect(AddressKey("2125550101") != AddressKey("2125550102"))
        #expect(AddressKey("Alex@Example.com") == AddressKey("alex@example.com"))
        #expect(AddressKey("1004") != AddressKey("21004"))
        #expect(AddressKey("") == nil)
        #expect(AddressKey("unknown") == nil)
    }
}
