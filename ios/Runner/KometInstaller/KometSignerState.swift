#if !KOMET_APPSTORE
// Komet — Copyright (C) 2026 inukaasith. GPL-3.0, see LICENSE.
// Ported from TwinDesk ios/TwinDesk/Core/Signer.swift and SignerFeature.swift.
import CoreFoundation
import Foundation
import UIKit

enum KometSignerValue: Codable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([KometSignerValue])
    case object([String: KometSignerValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
            return
        }
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
            return
        }
        if let value = try? container.decode(Double.self) {
            self = .number(value)
            return
        }
        if let value = try? container.decode(String.self) {
            self = .string(value)
            return
        }
        if let value = try? container.decode([KometSignerValue].self) {
            self = .array(value)
            return
        }
        if let value = try? container.decode([String: KometSignerValue].self) {
            self = .object(value)
            return
        }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "unsupported JSON value")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }

    static func json(_ any: Any) -> KometSignerValue {
        if let number = any as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number.doubleValue)
        }
        switch any {
        case let value as String:
            return .string(value)
        case let value as [Any]:
            return .array(value.map { KometSignerValue.json($0) })
        case let value as [String: Any]:
            return .object(value.mapValues { KometSignerValue.json($0) })
        case is NSNull:
            return .null
        default:
            return .null
        }
    }

    var any: Any {
        switch self {
        case .null:
            return NSNull()
        case .bool(let value):
            return value
        case .number(let value):
            if value.rounded() == value, value >= Double(Int.min), value <= Double(Int.max) {
                return Int(value)
            }
            return value
        case .string(let value):
            return value
        case .array(let value):
            return value.map { $0.any }
        case .object(let value):
            return value.mapValues { $0.any }
        }
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var int: Int? {
        if case .number(let value) = self { return Int(value) }
        return nil
    }

    var double: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    var object: [String: KometSignerValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var array: [KometSignerValue]? {
        if case .array(let value) = self { return value }
        return nil
    }
}

struct KometSignerEnvelope: Codable {
    static let version = 1
    static let reserved: Set<String> = ["v", "type", "id"]

    var v: Int
    var type: String
    var id: String
    var fields: [String: KometSignerValue]

    init(type: String, fields: [String: Any] = [:], id: String = UUID().uuidString, v: Int = KometSignerEnvelope.version) {
        self.v = v
        self.type = type
        self.id = id
        self.fields = fields.mapValues { KometSignerValue.json($0) }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        v = try container.decodeIfPresent(Int.self, forKey: Key("v")) ?? KometSignerEnvelope.version
        type = try container.decode(String.self, forKey: Key("type"))
        id = try container.decodeIfPresent(String.self, forKey: Key("id")) ?? ""
        var parsed: [String: KometSignerValue] = [:]
        for key in container.allKeys where !KometSignerEnvelope.reserved.contains(key.stringValue) {
            parsed[key.stringValue] = try container.decode(KometSignerValue.self, forKey: key)
        }
        fields = parsed
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(v, forKey: Key("v"))
        try container.encode(type, forKey: Key("type"))
        if !id.isEmpty {
            try container.encode(id, forKey: Key("id"))
        }
        for (name, value) in fields where !KometSignerEnvelope.reserved.contains(name) {
            try container.encode(value, forKey: Key(name))
        }
    }

    subscript(_ name: String) -> KometSignerValue? {
        fields[name]
    }

    struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }

        init(_ name: String) {
            stringValue = name
        }

        init?(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            return nil
        }
    }
}

struct KometSignerHelperEvent: Codable {
    static let reserved: Set<String> = ["ev"]

    var ev: String
    var fields: [String: KometSignerValue]

    init(ev: String, fields: [String: Any] = [:]) {
        self.ev = ev
        self.fields = fields.mapValues { KometSignerValue.json($0) }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: KometSignerEnvelope.Key.self)
        ev = try container.decodeIfPresent(String.self, forKey: KometSignerEnvelope.Key("ev")) ?? ""
        var parsed: [String: KometSignerValue] = [:]
        for key in container.allKeys where !KometSignerHelperEvent.reserved.contains(key.stringValue) {
            parsed[key.stringValue] = try container.decode(KometSignerValue.self, forKey: key)
        }
        fields = parsed
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: KometSignerEnvelope.Key.self)
        if !ev.isEmpty {
            try container.encode(ev, forKey: KometSignerEnvelope.Key("ev"))
        }
        for (name, value) in fields where !KometSignerHelperEvent.reserved.contains(name) {
            try container.encode(value, forKey: KometSignerEnvelope.Key(name))
        }
    }

    var any: [String: Any] {
        var value = fields.mapValues { $0.any }
        value["ev"] = ev
        return value
    }

    subscript(_ name: String) -> KometSignerValue? {
        fields[name]
    }

    var string: String? { fields["message"]?.string }
    var int: Int? { fields["percent"]?.int }
    var double: Double? { fields["expires"]?.double }
    var bool: Bool? { fields["ok"]?.bool }
    var object: [String: KometSignerValue]? { fields["event"]?.object }
    var array: [KometSignerValue]? { fields["items"]?.array }
}

struct KometSignerFacts: Codable {
    var signedIn: Bool
    var email: String
    var until: Double
    var auto: Bool

    init(signedIn: Bool = false, email: String = "", until: Double = 0, auto: Bool = false) {
        self.signedIn = signedIn
        self.email = email
        self.until = until
        self.auto = auto
    }

    var dictionary: [String: Any] {
        ["signedIn": signedIn, "email": email, "until": until, "auto": auto]
    }
}

struct KometSignerDeviceFacts: Codable {
    var name: String
    var model: String
    var ios: String

    init(name: String, model: String, ios: String) {
        self.name = name
        self.model = model
        self.ios = ios
    }

    static var current: KometSignerDeviceFacts {
        let device = UIDevice.current
        return KometSignerDeviceFacts(name: device.name, model: device.model, ios: device.systemVersion)
    }

    var dictionary: [String: Any] {
        ["name": name, "model": model, "ios": ios]
    }
}

struct KometSignerAutomationSettings: Codable {
    var enabled: Bool
    var intervalHours: Int
    var minProfileLeadHours: Int

    init(enabled: Bool = false, intervalHours: Int = 6, minProfileLeadHours: Int = 72) {
        self.enabled = enabled
        self.intervalHours = intervalHours
        self.minProfileLeadHours = minProfileLeadHours
    }

    var dictionary: [String: Any] {
        ["enabled": enabled, "intervalHours": intervalHours, "minProfileLeadHours": minProfileLeadHours]
    }

    init?(dictionary: [String: Any]) {
        let enabled = dictionary["enabled"] as? Bool ?? false
        let interval = dictionary["intervalHours"] as? Int ?? 6
        let lead = dictionary["minProfileLeadHours"] as? Int ?? 72
        self.init(enabled: enabled, intervalHours: interval, minProfileLeadHours: lead)
    }
}

struct KometSignerBeacon: Codable {
    var service: String
    var v: Int
    var port: Int
    var name: String
    var code: Bool

    init(service: String = "komet-signer", v: Int = 1, port: Int, name: String, code: Bool = false) {
        self.service = service
        self.v = v
        self.port = port
        self.name = name
        self.code = code
    }

    var valid: Bool {
        service == "komet-signer" && v == 1 && port > 0 && port <= 65535
    }
}

struct KometSignerExportPackage: Codable {
    var version: Int
    var exportedAt: Double
    var state: [String: String]
    var email: String
    var expiresAt: Double

    init(state: [String: String], email: String, expiresAt: Double,
         exportedAt: Double = Date().timeIntervalSince1970 * 1000, version: Int = 1) {
        self.version = version
        self.exportedAt = exportedAt
        self.state = state
        self.email = email
        self.expiresAt = expiresAt
    }
}
#endif
