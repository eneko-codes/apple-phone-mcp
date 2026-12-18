import Foundation

struct ToolReply: Sendable {
    let text: String
    let objects: [TouchedObject]
}

public struct PhoneTools: ToolHandler {
    private let store: any CallStore
    private let calendar: Calendar
    private let format: Format

    public static let defaultTimeout = Duration.seconds(30)

    private let timeout: Duration

    public init(
        store: any CallStore, calendar: Calendar = .current,
        timeout: Duration = PhoneTools.defaultTimeout
    ) {
        self.store = store
        self.calendar = calendar
        self.format = Format(calendar: calendar)
        self.timeout = timeout
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let outcome = await Deadline.run(within: timeout) {
            do {
                return Result<ToolReply, any Error>.success(try await run(parameters))
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .success(let reply)?:
            return ToolOutput(text: reply.text, objects: reply.objects)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started)
        case nil:
            return failure(
                ToolError.timedOut(seconds: Int(timeout.components.seconds)),
                tool: parameters.name, since: started)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let message = (error as? ToolError)?.message
            ?? ToolError.storeFailure(error.localizedDescription).message
        return ToolOutput(failure: Diagnostics.kind(of: error), text: message)
    }

    private func run(_ parameters: ToolCall) async throws -> ToolReply {
        guard let allowed = ToolCatalog.argumentNames(of: parameters.name) else {
            throw ToolError.unknownTool(parameters.name)
        }
        let arguments = Arguments(parameters.arguments, calendar: calendar)
        try arguments.refuseUnknown(allowed: allowed)

        if parameters.name == ToolCatalog.statusName {
            return ToolReply(
                text: format.status(try await store.status(), binaryPath: Self.binaryPath), objects: [])
        }

        switch parameters.name {
        case ToolCatalog.listName:
            return try await list(arguments)
        default:
            return try await get(arguments)
        }
    }

    private func get(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredID("call_id", in: ToolCatalog.callIDRange)
        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultParticipantLimit,
            limits: ToolCatalog.participantLimitRange)
        try requireAccess()
        guard let record = try await store.call(id: id) else {
            throw ToolError.callNotFound(id: id)
        }
        let text = ToolStandard.fitting(page.limit) { size in
            format.call(
                record, participantOffset: page.offset, participantLimit: size,
                notices: arguments.notices)
        }
        return ToolReply(text: text, objects: [format.touched(record)])
    }

    private func list(_ arguments: Arguments) async throws -> ToolReply {
        var filter = CallFilter()

        let from = try arguments.optionalDate("from_date")
        let to = try arguments.optionalDate("to_date", inclusiveEnd: true)
        filter.from = from?.date
        filter.before = to?.date
        if let from, let to, to.date <= from.date {
            throw ToolError.endBeforeStart
        }

        filter.direction = try arguments.optionalChoice(
            "direction", from: ToolCatalog.directionChoices
        ).flatMap(CallDirection.init(rawValue:))
        filter.kind = try arguments.optionalChoice("kind", from: ToolCatalog.kindChoices)
            .flatMap(CallKind.init(rawValue:))

        if let number = try arguments.optionalString("number") {
            guard let key = AddressKey(number) else {
                throw ToolError.badArgument(
                    name: "number", reason: "it has no digits and is not an email")
            }
            filter.address = key
        }

        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultListLimit, limits: ToolCatalog.listLimitRange)
        try requireAccess()
        let found = try await store.calls(filter, limit: page.limit, offset: page.offset)
        var shown = found.calls
        let text = ToolStandard.fitting(page.limit) { size in
            shown = Array(found.calls.prefix(size))
            return format.calls(
                shown, total: found.total, offset: page.offset, notices: arguments.notices)
        }
        return ToolReply(text: text, objects: shown.map(format.touched))
    }

    private func requireAccess() throws {
        let access = store.access()
        guard access.isUsable else { throw ToolError.notAuthorized(access) }
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            ?? "(unknown)"
    }
}
