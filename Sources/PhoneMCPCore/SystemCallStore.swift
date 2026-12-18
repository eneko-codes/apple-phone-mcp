import Foundation

public struct SystemCallStore: CallStore {

    private let databasePath: String

    public static var defaultDatabasePath: String { CallHistoryDatabase.defaultPath }

    public init(databasePath: String = SystemCallStore.defaultDatabasePath) {
        self.databasePath = databasePath
    }

    public func access() -> DatabaseAccess {
        CallHistoryDatabase.probeAccess(path: databasePath)
    }

    private func open() throws -> CallHistoryDatabase {
        let database = try CallHistoryDatabase(path: databasePath)
        try database.verifySchema()
        return database
    }

    public func status() async throws -> StoreStatus {
        let access = access()
        guard access.isUsable else {
            return StoreStatus(access: access, databasePath: databasePath)
        }

        let database = try open()
        return try database.read {
            let range = try database.dateRange()
            return StoreStatus(
                access: .granted,
                databasePath: databasePath,
                callCount: try database.callCount(),
                oldestCall: range.oldest,
                newestCall: range.newest,
                missingColumns: try database.missingColumns(),
                writeAheadLogBytes: writeAheadLogBytes())
        }
    }

    public func calls(_ filter: CallFilter, limit: Int, offset: Int) async throws -> CallPage {
        let database = try open()
        return try database.read { try database.page(filter, limit: limit, offset: offset) }
    }

    public func call(id: Int64) async throws -> StoredCall? {
        let database = try open()
        return try database.read { try database.record(id: id) }
    }

    private func writeAheadLogBytes() -> Int64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: databasePath + "-wal")
        return (attributes?[.size] as? NSNumber)?.int64Value
    }
}
