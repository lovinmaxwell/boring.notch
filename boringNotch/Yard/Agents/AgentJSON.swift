//
//  AgentJSON.swift
//  Notchyard
//
//  A Sendable JSON value, for hook payloads whose tool inputs have no fixed shape.
//

import Foundation

enum AgentJSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([AgentJSON])
    case object([String: AgentJSON])

    /// Converts a `JSONSerialization` result.
    init(_ any: Any?) {
        switch any {
        case nil, is NSNull:
            self = .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.doubleValue)
            }
        case let string as String:
            self = .string(string)
        case let array as [Any]:
            self = .array(array.map(AgentJSON.init))
        case let object as [String: Any]:
            self = .object(object.mapValues(AgentJSON.init))
        default:
            self = .null
        }
    }

    /// For `JSONSerialization`.
    var foundationValue: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .number(let value):
            value.rounded() == value && abs(value) < 1e15 ? Int(value) as Any : value as Any
        case .string(let value): value
        case .array(let values): values.map(\.foundationValue)
        case .object(let values): values.mapValues(\.foundationValue)
        }
    }

    subscript(key: String) -> AgentJSON? {
        if case .object(let values) = self { return values[key] }
        return nil
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var int: Int? {
        if case .number(let value) = self, value.isFinite, abs(value) < 9e15 { return Int(value) }
        return nil
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var array: [AgentJSON]? {
        if case .array(let values) = self { return values }
        return nil
    }

    var object: [String: AgentJSON]? {
        if case .object(let values) = self { return values }
        return nil
    }
}
