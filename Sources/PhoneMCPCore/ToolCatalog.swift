import Foundation

public enum ToolCatalog {

    public static let statusName = "phone_status"
    public static let listName = "phone_list_calls"
    public static let getName = "phone_get_call"

    public static let callIDRange = 1...9_007_199_254_740_991

    public static let offsetRange = 0...10_000_000
    public static let listLimitRange = 1...50
    public static let defaultListLimit = 12

    public static let participantLimitRange = 1...100
    public static let defaultParticipantLimit = 20

    public static func all() -> [Tool] {
        [status, list, get]
    }

    static func argumentNames(of toolName: String) -> [String]? {
        guard let tool = all().first(where: { $0.name == toolName }),
            case .object(let schema) = tool.inputSchema,
            case .object(let properties)? = schema["properties"]
        else { return nil }
        return properties.keys.sorted()
    }

    private static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func choice(_ description: String, _ values: [String]) -> Value {
        .object([
            "type": .string("string"), "description": .string(description),
            "enum": .array(values.map { .string($0) }),
        ])
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default def: Int)
        -> Value
    {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
            "default": .int(def),
        ])
    }

    private static func identifier(_ description: String, range: ClosedRange<Int>) -> Value {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
        ])
    }

    static let directionChoices = CallDirection.allCases.map(\.rawValue)
    static let kindChoices = CallKind.allCases.map(\.rawValue)

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Phone access status",
        description: "Reports whether this server can read the Phone app's history of calls.",
        inputSchema: object(properties: [:]),
        annotations: readOnly,
        effect: .read, on: "call history"
    )

    static let list = Tool(
        name: listName,
        title: "List calls",
        description: "Lists calls from the Phone app's history, newest first, filtered by date, direction, kind or number.",
        inputSchema: object(properties: [
            "from_date": string("Earliest call, inclusive."),
            "to_date": string("Latest call, inclusive."),
            "direction": choice("Direction of the calls.", directionChoices),
            "kind": choice("Kind of the calls.", kindChoices),
            "number": string("Phone number or Apple Account email of the other party."),
            "limit": integer(
                "Calls to list.", range: listLimitRange, default: defaultListLimit),
            "offset": integer("Calls to skip.", range: offsetRange, default: 0),
        ]),
        annotations: readOnly,
        effect: .read, on: "call"
    )

    static let get = Tool(
        name: getName,
        title: "Read one call",
        description: "Reads one record of the Phone app's history of calls.",
        inputSchema: object(
            properties: [
                "call_id": identifier("Z_PK of the call.", range: callIDRange),
                "limit": integer(
                    "Participants to list.", range: participantLimitRange,
                    default: defaultParticipantLimit),
                "offset": integer("Participants to skip.", range: offsetRange, default: 0),
            ],
            required: ["call_id"]),
        annotations: readOnly,
        effect: .read, on: "call"
    )
}
