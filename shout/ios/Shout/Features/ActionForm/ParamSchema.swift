import Foundation

/// One property of an action's params schema (APPS.md, "Params: the JSON Schema subset").
struct SchemaProperty: Identifiable, Hashable {
    enum Kind: String, Hashable { case string, number, integer, boolean, array, unknown }

    let key: String
    let schema: JSONValue
    let required: Bool

    var id: String { key }
    var kind: Kind { Kind(rawValue: schema["type"].string ?? "") ?? .unknown }
    var format: String? { schema["format"].string }
    var title: String { schema["title"].string ?? Self.humanise(key) }
    var help: String? { schema["description"].string.flatMap { $0.isEmpty ? nil : $0 } }
    var enumValues: [JSONValue] { schema["enum"].array ?? [] }
    var enumTitles: [String] { schema["enumTitles"].array?.compactMap(\.string) ?? [] }
    var minimum: Double? { schema["minimum"].double }
    var maximum: Double? { schema["maximum"].double }
    var maxLength: Int? { schema["maxLength"].int }
    var minItems: Int? { schema["minItems"].int }
    var maxItems: Int? { schema["maxItems"].int }
    var defaultValue: JSONValue? { schema["default"].isNull ? nil : schema["default"] }

    var items: JSONValue { schema["items"] }
    var itemKind: Kind { Kind(rawValue: items["type"].string ?? "string") ?? .string }
    var itemFormat: String? { items["format"].string ?? (format == "member" ? "member" : nil) }
    var itemEnumValues: [JSONValue] { items["enum"].array ?? [] }
    var itemEnumTitles: [String] { items["enumTitles"].array?.compactMap(\.string) ?? [] }

    var isMember: Bool { kind == .string && format == "member" }
    var isMemberList: Bool { kind == .array && itemFormat == "member" }
    var isMedia: Bool { kind == .string && format == "media-url" }
    var isDateTime: Bool { format == "date-time" && (kind == .number || kind == .integer || kind == .string) }
    var isMultiline: Bool { kind == .string && format == "multiline" }
    var hasEnum: Bool { !enumValues.isEmpty }

    /// Label for an enum value: `enumTitles[i]` when given, else the value itself.
    func title(forEnum value: JSONValue) -> String {
        if let index = enumValues.firstIndex(of: value), index < enumTitles.count { return enumTitles[index] }
        return value.displayString
    }

    func title(forItemEnum value: JSONValue) -> String {
        if let index = itemEnumValues.firstIndex(of: value), index < itemEnumTitles.count { return itemEnumTitles[index] }
        return value.displayString
    }

    static func humanise(_ key: String) -> String {
        let spaced = key.replacingOccurrences(of: "_", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }
}

/// An action's params schema: properties in the author's order, defaults, validation,
/// and turning form values back into the params object.
struct ParamSchema {
    let properties: [SchemaProperty]

    init(_ schema: JSONValue) {
        let required = Set(schema["required"].array?.compactMap(\.string) ?? [])
        properties = (schema["properties"].object?.pairs ?? []).map { pair in
            SchemaProperty(key: pair.key, schema: pair.value, required: required.contains(pair.key))
        }
    }

    var isEmpty: Bool { properties.isEmpty }

    /// Starting values: `default`s; a non-required member picker defaults to me.
    func initialValues(me: String?) -> [String: JSONValue] {
        var values: [String: JSONValue] = [:]
        for property in properties {
            if let value = property.defaultValue {
                values[property.key] = value
            } else if property.isMember, !property.required, let me {
                values[property.key] = .string(me)
            } else if property.kind == .boolean {
                values[property.key] = .bool(false)
            } else if property.kind == .array {
                values[property.key] = .array([])
            }
        }
        return values
    }

    /// Problems by property key (empty when the form can be submitted).
    func validate(_ values: [String: JSONValue]) -> [String: String] {
        var problems: [String: String] = [:]
        for property in properties {
            let value = values[property.key] ?? .null
            if Self.isBlank(value) {
                if property.required { problems[property.key] = property.isMedia ? "Pick a photo or video" : "Required" }
                continue
            }
            switch property.kind {
            case .string:
                guard let text = value.string else { problems[property.key] = "Should be text"; continue }
                if let max = property.maxLength, text.count > max { problems[property.key] = "Max \(max) characters" }
                if property.hasEnum, !property.enumValues.contains(value) { problems[property.key] = "Pick one of the options" }
            case .number, .integer:
                guard let number = value.double else { problems[property.key] = "Should be a number"; continue }
                if property.kind == .integer, number.rounded() != number { problems[property.key] = "Whole numbers only" }
                if let min = property.minimum, number < min { problems[property.key] = "At least \(JSONValue.number(min).displayString)" }
                if let max = property.maximum, number > max { problems[property.key] = "At most \(JSONValue.number(max).displayString)" }
            case .array:
                let count = value.array?.count ?? 0
                if let min = property.minItems, count < min { problems[property.key] = "Pick at least \(min)" }
                if let max = property.maxItems, count > max { problems[property.key] = "Pick at most \(max)" }
            case .boolean, .unknown:
                break
            }
        }
        // Required arrays with no explicit minItems still need one item.
        for property in properties where property.required && property.kind == .array && problems[property.key] == nil {
            if (values[property.key]?.array ?? []).isEmpty { problems[property.key] = "Pick at least 1" }
        }
        return problems
    }

    /// The `params` object, in schema order, without blanks.
    func params(from values: [String: JSONValue]) -> JSONValue {
        var object = JSONObject()
        for property in properties {
            guard let value = values[property.key], !Self.isBlank(value) || property.kind == .array && property.required else { continue }
            switch (property.kind, value) {
            case (.string, .string(let text)) where !property.isMultiline:
                object[property.key] = .string(text.trimmingCharacters(in: .whitespacesAndNewlines))
            case (.integer, .number(let number)):
                object[property.key] = .number(number.rounded())
            default:
                object[property.key] = value
            }
        }
        return .object(object)
    }

    static func isBlank(_ value: JSONValue) -> Bool {
        switch value {
        case .null: return true
        case .string(let text): return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .array(let items): return items.isEmpty
        default: return false
        }
    }
}
