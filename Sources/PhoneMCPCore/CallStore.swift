import Foundation

public protocol CallStore: Sendable {
    func access() -> DatabaseAccess
    func status() async throws -> StoreStatus
    func calls(_ filter: CallFilter, limit: Int, offset: Int) async throws -> CallPage
    func call(id: Int64) async throws -> StoredCall?
}
