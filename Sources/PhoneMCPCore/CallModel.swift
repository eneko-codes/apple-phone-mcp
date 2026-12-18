import Foundation

public enum DatabaseAccess: Sendable, Equatable {
    case granted
    case denied
    case missing(path: String)
    case failed(String)

    public var isUsable: Bool { self == .granted }

    public var name: String {
        switch self {
        case .granted: "granted"
        case .denied: "denied"
        case .missing: "missing"
        case .failed: "failed"
        }
    }
}

public enum CallDirection: String, Sendable, Equatable, CaseIterable {
    case incoming
    case outgoing
    case missed
}

public enum CallKind: String, Sendable, Equatable, CaseIterable {
    case phone
    case facetimeAudio = "facetime_audio"
    case facetimeVideo = "facetime_video"

    public var callType: Int64 {
        switch self {
        case .phone: 1
        case .facetimeVideo: 8
        case .facetimeAudio: 16
        }
    }
}

public struct CallHandle: Sendable, Equatable {
    public let values: [HandleColumn: StoredValue]

    public init(values: [HandleColumn: StoredValue]) {
        self.values = values
    }

    public var value: String? {
        guard case .text(let text)? = values[.value] else { return nil }
        return text
    }
}

public struct StoredCall: Sendable, Equatable {
    public let id: Int64
    public let values: [CallColumn: StoredValue]
    public let remoteParticipantHandles: [CallHandle]

    public init(
        id: Int64, values: [CallColumn: StoredValue], remoteParticipantHandles: [CallHandle]
    ) {
        self.id = id
        self.values = values
        self.remoteParticipantHandles = remoteParticipantHandles
    }
}

public struct CallFilter: Sendable, Equatable {
    public var from: Date?
    public var before: Date?
    public var direction: CallDirection?
    public var kind: CallKind?
    public var address: AddressKey?

    public init() {}
}

public struct CallPage: Sendable, Equatable {
    public let calls: [StoredCall]
    public let total: Int

    public init(calls: [StoredCall], total: Int) {
        self.calls = calls
        self.total = total
    }
}

public struct StoreStatus: Sendable, Equatable {
    public let access: DatabaseAccess
    public let databasePath: String
    public let callCount: Int?
    public let oldestCall: Date?
    public let newestCall: Date?
    public let missingColumns: [String]
    public let writeAheadLogBytes: Int64?

    public init(
        access: DatabaseAccess, databasePath: String, callCount: Int? = nil,
        oldestCall: Date? = nil, newestCall: Date? = nil, missingColumns: [String] = [],
        writeAheadLogBytes: Int64? = nil
    ) {
        self.access = access
        self.databasePath = databasePath
        self.callCount = callCount
        self.oldestCall = oldestCall
        self.newestCall = newestCall
        self.missingColumns = missingColumns
        self.writeAheadLogBytes = writeAheadLogBytes
    }
}

public struct AddressKey: Sendable, Hashable {
    static let significantDigits = 9
    static let minimumPhoneDigits = 7

    let value: String

    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("@") {
            value = trimmed.lowercased()
            return
        }
        let digits = trimmed.filter(\.isASCII).filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        value =
            digits.count >= Self.minimumPhoneDigits
            ? String(digits.suffix(Self.significantDigits)) : digits
    }
}

extension StoredCall {
    func integer(_ column: CallColumn) -> Int64? {
        guard case .integer(let number)? = values[column] else { return nil }
        return number
    }

    func text(_ column: CallColumn) -> String? {
        guard case .text(let text)? = values[column], !text.isEmpty else { return nil }
        return text
    }

    var date: Date? {
        guard case .date(let date)? = values[.date] else { return nil }
        return date
    }

    var kindInWords: String {
        switch integer(.callType) {
        case 1?: "phone call"
        case 8?: "FaceTime video call"
        case 16?: "FaceTime audio call"
        default: "call"
        }
    }

    var otherParty: String? {
        text(.name) ?? text(.address) ?? remoteParticipantHandles.compactMap(\.value).first
    }
}

enum InWords {
    static let missingParty = "(the history holds no name or number)"

    static func addressKind(_ address: String) -> String {
        address.contains("@") ? "email address" : "phone number"
    }

    static func flag(_ column: CallColumn, _ record: StoredCall) -> String? {
        guard let number = record.integer(column) else { return nil }
        let outgoing = record.integer(.originated) == 1
        switch column {
        case .callType:
            switch number {
            case 1: return "phone call"
            case 8: return "FaceTime video call"
            case 16: return "FaceTime audio call"
            default: return "a kind of call this server does not know (\(number))"
            }
        case .originated: return number == 1 ? "outgoing call" : "incoming call"
        case .answered:
            if outgoing { return "not recorded for an outgoing call; a duration above zero is the only sign it connected" }
            return number == 1 ? "answered" : "not answered"
        case .read: return number == 1 ? "marked as seen" : "not marked as seen"
        case .didEnableTranslation: return number == 1 ? "translation was on" : "translation was off"
        case .wasEmergencyCall: return number == 1 ? "an emergency call" : "not an emergency call"
        case .usedEmergencyVideoStreaming:
            return number == 1 ? "streamed video to the emergency service" : "did not stream video to the emergency service"
        default: return nil
        }
    }
}
