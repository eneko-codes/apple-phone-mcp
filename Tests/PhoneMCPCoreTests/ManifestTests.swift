import Foundation
import Testing

@testable import PhoneMCPCore

@Suite("Extension manifest")
struct ManifestTests {

    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/Info.plist"))
        return try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func declaredTools() throws -> [[String: Any]] {
        try #require(try manifest()["tools"] as? [[String: Any]])
    }

    @Test("The manifest lists exactly the tools the server offers, in the same order")
    func manifestMatchesTheCatalogue() throws {
        let declared = try declaredTools().compactMap { $0["name"] as? String }
        #expect(declared == ToolCatalog.all().map(\.name))
    }

    @Test("Every declared tool carries a description for its switch to be labelled with")
    func everyDeclaredToolIsDescribed() throws {
        for tool in try declaredTools() {
            let name = tool["name"] as? String ?? "(unnamed)"
            #expect((tool["description"] as? String)?.isEmpty == false, "\(name)")
        }
    }

    @Test("The manifest states the deadline the server enforces")
    func manifestStatesTheDeadline() throws {
        let seconds = PhoneTools.defaultTimeout.components.seconds
        let description = try #require(try manifest()["long_description"] as? String)
        #expect(description.contains("after \(seconds) seconds"))
    }

    @Test("The version matches the server and the embedded Info.plist")
    func versionsAgree() throws {
        #expect(try manifest()["version"] as? String == PhoneMCPServer.version)
        #expect(try infoPlist()["CFBundleShortVersionString"] as? String == PhoneMCPServer.version)
    }

    private func text(_ path: String) throws -> String {
        try String(contentsOf: Self.repositoryRoot.appending(path: path), encoding: .utf8)
    }

    @Test("The sandbox grants the one folder of the call history, read-only, and the plist asks for no permission")
    func entitlementsAreNarrow() throws {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/entitlements.plist"))
        let entitlements = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(entitlements["com.apple.security.app-sandbox"] as? Bool == true)
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-only"]
                as? [String] == ["/Library/Application Support/CallHistoryDB/"])
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-write"]
                as? [String] == ["/Library/Logs/codes.eneko.mcp/"])
        #expect(entitlements.count == 3)
        #expect(Set(try infoPlist().keys).isSubset(of: [
            "CFBundleName", "CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion",
        ]))
    }

    @Test("The instructions declare the private source and say how access is given")
    func instructionsDeclareTheSource() {
        let instructions = PhoneMCPServer.instructions
        #expect(instructions.contains("private database"))
        #expect(instructions.contains("no public interface"))
        #expect(instructions.contains("Files & Folders"))
    }

    @Test("The packaging script checks the embedded Info.plist by the bundle identifier")
    func packagingChecksTheBundleIdentifier() throws {
        let script = try text("scripts/pack.sh")
        #expect(script.components(separatedBy: "grep -q \"codes.eneko.$NAME\"").count == 3)
    }

    @Test("The bundle identifier matches the server name")
    func bundleIdentifier() throws {
        #expect(
            try infoPlist()["CFBundleIdentifier"] as? String == "codes.eneko.\(PhoneMCPServer.name)")
    }

    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try String(
            contentsOf: Self.repositoryRoot.appending(path: "Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("), "Package.swift declares a dependency")
        #expect(!package.contains(".product("))
    }
}
