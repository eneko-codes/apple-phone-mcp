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

    private static func offsetHelp(_ things: String) -> String {
        "Number of \(things) to skip. A result that leaves some out says which offset returns "
            + "the next page."
    }

    private static let dateHelp = """
        Accepts 2026-08-12 (whole day), 2026-08-12T09:00 (local time), or \
        2026-08-12T09:00:00+02:00 (explicit offset). A date that does not exist is refused.
        """

    static let directionChoices = CallDirection.allCases.map(\.rawValue)
    static let kindChoices = CallKind.allCases.map(\.rawValue)

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Phone access status",
        description: """
            Checks whether this server can open the call history, a private database of the Phone app. It lists no calls.

            Returns JSON: server (name and version), access (granted, denied, missing or failed), database (the path), binary (the path of the program that needs access to ~/Library/Application Support/CallHistoryDB), callCount, oldestCall and newestCall (ISO 8601), writeAheadLogBytes, missingColumns (columns of the history this server expected and did not find), timeLimitSeconds, and, when access is not granted, problem with the steps to grant it.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly,
        effect: .read, on: "call history"
    )

    static let list = Tool(
        name: listName,
        title: "List calls",
        description: """
            Lists calls from the call history, which is the one shared with the iPhone signed in to the same Apple Account and reaches only as far back as the system keeps. Filters combine with AND. 'from_date' and 'to_date' are both included, and a 'to_date' written as a day covers that whole day. 'missed' means incoming and not answered: a declined call and one that rang out look the same in the history. The history does not record whether an outgoing call was answered.

            Returns \(defaultListLimit) calls to a page, newest first, as JSON: total, and calls. Each call holds Z_PK (its id), name (a label for the call, not the name of a person unless the history stored one: the name it stored, or else the number, then the call's date), ZDATE (ISO 8601 with the offset of this Mac), ZDURATION (seconds; 0 when it never connected), ZORIGINATED (1 for an outgoing call), ZANSWERED (1 when answered; always 0 on an outgoing call), ZCALLTYPE (1 phone, 8 FaceTime video, 16 FaceTime audio), ZADDRESS (the other party's number or email), ZREAD (1 when the call was marked as seen), and the other parties under Z_2REMOTEPARTICIPANTHANDLES (each with ZVALUE, the number or address, and ZNORMALIZEDVALUE, the same as the system normalised it, when the history has that column). Beside each coded column a key ending in " in words" gives its meaning, and ZADDRESS and ZVALUE have a key ending in " is" saying whether it is a phone number or an email address.

            Refuses the call until macOS access to the call history folder has been granted by hand.
            """,
        inputSchema: object(properties: [
            "from_date": string("Earliest call, inclusive. \(dateHelp)"),
            "to_date": string(
                "Latest call, inclusive at the precision written: a day covers the whole day, "
                    + "a time to the minute covers that whole minute. " + dateHelp),
            "direction": choice(
                "'incoming': every call received, answered or not; 'missed': those of them "
                    + "not answered; 'outgoing': every call placed.", directionChoices),
            "kind": choice("Only calls of this kind.", kindChoices),
            "number": string(
                "A phone number or Apple Account email of the other party. A number of seven digits or more is "
                    + "compared on its last nine digits, so spacing and a missing country code do not matter."),
            "limit": integer(
                "Maximum number of calls in one page.", range: listLimitRange,
                default: defaultListLimit),
            "offset": integer(offsetHelp("calls"), range: offsetRange, default: 0),
        ]),
        annotations: readOnly,
        effect: .read, on: "call"
    )

    static let get = Tool(
        name: getName,
        title: "Read one call",
        description: """
            Reads one call of the call history by its id.

            Returns JSON with every column of the call whose meaning is clear under its stored name: Z_PK, name (a label for the call, not the name of a person unless the history stored one: the name it stored, or else the number, then the call's date), ZDATE, ZDURATION, ZORIGINATED, ZANSWERED, ZCALLTYPE, ZADDRESS, ZREAD, ZNAME (the name stored with the call, usually empty), ZLOCATION (the place shown for the number), ZISO_COUNTRY_CODE, ZSERVICE_PROVIDER (the service that carried it), ZORIGINATINGDEVICENAME (usually empty), ZUNIQUE_ID, ZDIDENABLETRANSLATION, ZWASEMERGENCYCALL and ZUSEDEMERGENCYVIDEOSTREAMING; a column the history lacks is null. Beside each coded column a key ending in " in words" gives its meaning, and ZADDRESS and ZVALUE have a key ending in " is" saying whether it is a phone number or an email address. The other parties are under Z_2REMOTEPARTICIPANTHANDLES (each with ZVALUE, the number or address, and ZNORMALIZEDVALUE, the same as the system normalised it, when the history has that column), \(defaultParticipantLimit) to a page in the order the history lists them.

            Refuses the call until macOS access to the call history folder has been granted by hand, and a call_id that no longer names a call.
            """,
        inputSchema: object(
            properties: [
                "call_id": identifier(
                    "Z_PK of a call, as phone_list_calls returns it: a row number of the local database, which "
                        + "can change if the system rebuilds it.",
                    range: callIDRange),
                "limit": integer(
                    "Maximum number of participants in one page.", range: participantLimitRange,
                    default: defaultParticipantLimit),
                "offset": integer(
                    offsetHelp("participants"), range: offsetRange, default: 0),
            ],
            required: ["call_id"]),
        annotations: readOnly,
        effect: .read, on: "call"
    )
}
