import Foundation

public enum PhoneMCPServer {

    public static let name = "apple-phone-mcp"
    public static let version = "2.0.1"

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
            name: name, version: version,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
