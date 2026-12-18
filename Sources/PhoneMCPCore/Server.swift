import Foundation

public enum PhoneMCPServer {

    public static let name = "apple-phone-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Read-only access to the call history of the Phone app on this Mac. The source is the app's private database, ~/Library/Application Support/CallHistoryDB/CallHistory.storedata: macOS has no public interface for it, and its columns can change in any macOS release.

        Each call is shown with its id (Z_PK) beside a name made of what the history holds, the number or the name it stored, and its date. Codes such as ZCALLTYPE carry their meaning in words beside them. The history is the one shared with the iPhone signed in to the same Apple Account and reaches back only as far as the system keeps it.

        macOS protects that folder and asks nothing: phone_status says whether access is granted and, if not, the steps in System Settings → Privacy & Security → Files & Folders. Lists come in pages; each result says in its first lines what it left out and what to pass for the rest. A call that has not finished after \(PhoneTools.defaultTimeout.components.seconds) seconds is abandoned. Nothing here places, changes or deletes a call.
        """

    public static func run(
        store: any CallStore = SystemCallStore()
    ) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: PhoneTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: PhoneTools, log: @escaping @Sendable (String) -> Void)
        -> MCPHandler
    {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
