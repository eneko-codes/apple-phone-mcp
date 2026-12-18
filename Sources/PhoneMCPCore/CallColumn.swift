import Foundation

public enum StoredType: Sendable, Equatable {
    case integer
    case real
    case text
    case date
}

public enum StoredValue: Sendable, Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case date(Date)
}

public enum CallColumn: String, Sendable, CaseIterable {
    case primaryKey = "Z_PK"
    case date = "ZDATE"
    case duration = "ZDURATION"
    case originated = "ZORIGINATED"
    case answered = "ZANSWERED"
    case callType = "ZCALLTYPE"
    case address = "ZADDRESS"
    case read = "ZREAD"
    case name = "ZNAME"
    case location = "ZLOCATION"
    case countryCode = "ZISO_COUNTRY_CODE"
    case serviceProvider = "ZSERVICE_PROVIDER"
    case originatingDeviceName = "ZORIGINATINGDEVICENAME"
    case uniqueID = "ZUNIQUE_ID"
    case didEnableTranslation = "ZDIDENABLETRANSLATION"
    case wasEmergencyCall = "ZWASEMERGENCYCALL"
    case usedEmergencyVideoStreaming = "ZUSEDEMERGENCYVIDEOSTREAMING"

    public static let required: [CallColumn] = [
        .primaryKey, .date, .duration, .originated, .answered, .callType, .address,
    ]

    public static let listed: [CallColumn] = required + [.read]

    public var storedType: StoredType {
        switch self {
        case .primaryKey, .originated, .answered, .callType, .read, .didEnableTranslation,
            .wasEmergencyCall, .usedEmergencyVideoStreaming:
            .integer
        case .duration: .real
        case .date: .date
        case .address, .name, .location, .countryCode, .serviceProvider,
            .originatingDeviceName, .uniqueID:
            .text
        }
    }

    public var meaning: String {
        switch self {
        case .primaryKey: "the call's id"
        case .date: "when the call started, ISO 8601"
        case .duration: "seconds; 0 when it never connected"
        case .originated: "1 for an outgoing call"
        case .answered: "1 when answered; always 0 on an outgoing call, so it says nothing about one"
        case .callType: "1 phone, 8 FaceTime video, 16 FaceTime audio"
        case .address: "the other party's number or email"
        case .read: "1 when the call was marked as seen"
        case .name: "the name stored with the call, usually empty"
        case .location: "the place shown for the number"
        case .countryCode: "the number's country"
        case .serviceProvider: "the service that carried it"
        case .originatingDeviceName: "usually empty"
        case .uniqueID: "the call's identifier text"
        case .didEnableTranslation: "1 when translation was on"
        case .wasEmergencyCall: "1 for an emergency call"
        case .usedEmergencyVideoStreaming: "1 when it streamed video to the emergency service"
        }
    }
}

public enum HandleColumn: String, Sendable, CaseIterable {
    case value = "ZVALUE"
    case normalizedValue = "ZNORMALIZEDVALUE"

    public static let required: [HandleColumn] = [.value]
}
