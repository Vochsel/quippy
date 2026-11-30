import Foundation

/// Decodes `Decodable` types straight from a parsed `JSONValue`.
///
/// Two reasons to have our own instead of `JSONDecoder`:
/// 1. `JSONValue` fields (schemas, state, params) keep their key order.
/// 2. It is lenient in the ways a protocol peer drifting slightly would need:
///    numbers arrive as `Int` or `Double`, ids as numbers or strings, bools as 0/1.
enum JSONValueDecoder {
    static func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        if let direct = value as? T { return direct }
        return try T(from: _JSONValueDecoderImpl(value: value, codingPath: []))
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decode(type, from: try JSONParser.parse(data))
    }
}

extension JSONValue {
    func decode<T: Decodable>(_ type: T.Type = T.self) throws -> T {
        try JSONValueDecoder.decode(type, from: self)
    }
}

private final class _JSONValueDecoderImpl: Decoder, OrderedJSONDecoding {
    let value: JSONValue
    let codingPath: [CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }
    var jsonValue: JSONValue { value }

    init(value: JSONValue, codingPath: [CodingKey]) {
        self.value = value
        self.codingPath = codingPath
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case .object(let object) = value else {
            throw DecodingError.typeMismatch(JSONObject.self, .init(codingPath: codingPath, debugDescription: "Expected an object, found \(value.kindName)"))
        }
        return KeyedDecodingContainer(_KeyedContainer<Key>(object: object, codingPath: codingPath))
    }

    func unkeyedContainer() throws -> UnkeyedDecodingContainer {
        guard case .array(let array) = value else {
            throw DecodingError.typeMismatch([JSONValue].self, .init(codingPath: codingPath, debugDescription: "Expected an array, found \(value.kindName)"))
        }
        return _UnkeyedContainer(array: array, codingPath: codingPath)
    }

    func singleValueContainer() throws -> SingleValueDecodingContainer {
        _SingleContainer(value: value, codingPath: codingPath)
    }
}

// MARK: - Primitive conversion

private enum Unbox {
    static func value<T: Decodable>(_ value: JSONValue, as type: T.Type, path: [CodingKey]) throws -> T {
        func mismatch() -> DecodingError {
            DecodingError.typeMismatch(T.self, .init(codingPath: path, debugDescription: "Expected \(T.self), found \(value.kindName)"))
        }
        if T.self == JSONValue.self { return value as! T }
        if T.self == String.self {
            switch value {
            case .string(let string): return string as! T
            case .number, .bool: return value.displayString as! T
            default: throw mismatch()
            }
        }
        if T.self == Bool.self {
            switch value {
            case .bool(let bool): return bool as! T
            case .number(let number): return (number != 0) as! T
            case .string(let string) where string == "true" || string == "false": return (string == "true") as! T
            default: throw mismatch()
            }
        }
        if T.self == Double.self {
            guard let number = value.double else { throw mismatch() }
            return number as! T
        }
        if T.self == Float.self {
            guard let number = value.double else { throw mismatch() }
            return Float(number) as! T
        }
        if let integer = try integerValue(value, as: type, path: path) { return integer }
        return try T(from: _JSONValueDecoderImpl(value: value, codingPath: path))
    }

    private static func integerValue<T>(_ value: JSONValue, as type: T.Type, path: [CodingKey]) throws -> T? {
        let isInteger = T.self == Int.self || T.self == Int8.self || T.self == Int16.self || T.self == Int32.self
            || T.self == Int64.self || T.self == UInt.self || T.self == UInt8.self || T.self == UInt16.self
            || T.self == UInt32.self || T.self == UInt64.self
        guard isInteger else { return nil }
        guard let number = value.double, number.isFinite else {
            throw DecodingError.typeMismatch(T.self, .init(codingPath: path, debugDescription: "Expected a number, found \(value.kindName)"))
        }
        let rounded = number.rounded()
        let converted: Any?
        switch T.self {
        case is Int.Type: converted = Int(exactly: rounded)
        case is Int8.Type: converted = Int8(exactly: rounded)
        case is Int16.Type: converted = Int16(exactly: rounded)
        case is Int32.Type: converted = Int32(exactly: rounded)
        case is Int64.Type: converted = Int64(exactly: rounded)
        case is UInt.Type: converted = UInt(exactly: rounded)
        case is UInt8.Type: converted = UInt8(exactly: rounded)
        case is UInt16.Type: converted = UInt16(exactly: rounded)
        case is UInt32.Type: converted = UInt32(exactly: rounded)
        case is UInt64.Type: converted = UInt64(exactly: rounded)
        default: converted = nil
        }
        // Never fall through to `T(from:)` for integers: that would recurse back here.
        guard let result = converted as? T else {
            throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "\(number) doesn't fit in \(T.self)"))
        }
        return result
    }
}

extension JSONValue {
    var kindName: String {
        switch self {
        case .null: return "null"
        case .bool: return "a boolean"
        case .number: return "a number"
        case .string: return "a string"
        case .array: return "an array"
        case .object: return "an object"
        }
    }
}

private struct IndexKey: CodingKey {
    var stringValue: String { "Index \(intValue ?? 0)" }
    var intValue: Int?
    init(_ index: Int) { intValue = index }
    init?(stringValue: String) { return nil }
    init?(intValue: Int) { self.intValue = intValue }
}

// MARK: - Keyed

private struct _KeyedContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let object: JSONObject
    let codingPath: [CodingKey]

    var allKeys: [Key] { object.keys.compactMap { Key(stringValue: $0) } }

    func contains(_ key: Key) -> Bool { object[key.stringValue] != nil }

    private func raw(_ key: Key) throws -> JSONValue {
        guard let value = object[key.stringValue] else {
            throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "Missing \"\(key.stringValue)\""))
        }
        return value
    }

    private func unbox<T: Decodable>(_ type: T.Type, _ key: Key) throws -> T {
        try Unbox.value(try raw(key), as: type, path: codingPath + [key])
    }

    func decodeNil(forKey key: Key) throws -> Bool { object[key.stringValue]?.isNull ?? true }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try unbox(type, key) }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try unbox(type, key) }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try unbox(type, key) }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { try unbox(type, key) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try unbox(type, key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try unbox(type, key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try unbox(type, key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try unbox(type, key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try unbox(type, key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try unbox(type, key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try unbox(type, key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try unbox(type, key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try unbox(type, key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try unbox(type, key) }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try unbox(type, key) }

    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> {
        try _JSONValueDecoderImpl(value: try raw(key), codingPath: codingPath + [key]).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> UnkeyedDecodingContainer {
        try _JSONValueDecoderImpl(value: try raw(key), codingPath: codingPath + [key]).unkeyedContainer()
    }

    func superDecoder() throws -> Decoder {
        _JSONValueDecoderImpl(value: .object(object), codingPath: codingPath)
    }

    func superDecoder(forKey key: Key) throws -> Decoder {
        _JSONValueDecoderImpl(value: object[key.stringValue] ?? .null, codingPath: codingPath + [key])
    }
}

// MARK: - Unkeyed

private struct _UnkeyedContainer: UnkeyedDecodingContainer {
    let array: [JSONValue]
    let codingPath: [CodingKey]
    var currentIndex = 0

    init(array: [JSONValue], codingPath: [CodingKey]) {
        self.array = array
        self.codingPath = codingPath
    }

    var count: Int? { array.count }
    var isAtEnd: Bool { currentIndex >= array.count }

    private mutating func next<T: Decodable>(_ type: T.Type) throws -> T {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(T.self, .init(codingPath: codingPath, debugDescription: "Unkeyed container is at end"))
        }
        let value = try Unbox.value(array[currentIndex], as: type, path: codingPath + [IndexKey(currentIndex)])
        currentIndex += 1
        return value
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd else { return true }
        if array[currentIndex].isNull { currentIndex += 1; return true }
        return false
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool { try next(type) }
    mutating func decode(_ type: String.Type) throws -> String { try next(type) }
    mutating func decode(_ type: Double.Type) throws -> Double { try next(type) }
    mutating func decode(_ type: Float.Type) throws -> Float { try next(type) }
    mutating func decode(_ type: Int.Type) throws -> Int { try next(type) }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try next(type) }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try next(type) }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try next(type) }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try next(type) }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try next(type) }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try next(type) }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try next(type) }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try next(type) }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try next(type) }
    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T { try next(type) }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws -> KeyedDecodingContainer<NestedKey> {
        let decoder = try superDecoder()
        return try decoder.container(keyedBy: type)
    }

    mutating func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer {
        let decoder = try superDecoder()
        return try decoder.unkeyedContainer()
    }

    mutating func superDecoder() throws -> Decoder {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(Decoder.self, .init(codingPath: codingPath, debugDescription: "Unkeyed container is at end"))
        }
        let decoder = _JSONValueDecoderImpl(value: array[currentIndex], codingPath: codingPath + [IndexKey(currentIndex)])
        currentIndex += 1
        return decoder
    }
}

// MARK: - Single value

private struct _SingleContainer: SingleValueDecodingContainer {
    let value: JSONValue
    let codingPath: [CodingKey]

    func decodeNil() -> Bool { value.isNull }
    func decode(_ type: Bool.Type) throws -> Bool { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: String.Type) throws -> String { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: Double.Type) throws -> Double { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: Float.Type) throws -> Float { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: Int.Type) throws -> Int { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: Int8.Type) throws -> Int8 { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: Int16.Type) throws -> Int16 { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: Int32.Type) throws -> Int32 { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: Int64.Type) throws -> Int64 { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: UInt.Type) throws -> UInt { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try Unbox.value(value, as: type, path: codingPath) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try Unbox.value(value, as: type, path: codingPath) }
    func decode<T: Decodable>(_ type: T.Type) throws -> T { try Unbox.value(value, as: type, path: codingPath) }
}
