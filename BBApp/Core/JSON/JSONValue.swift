import Foundation

/// JSON без схемы. Лента bb приходит дельтами, которые правят строки по пути внутри объекта,
/// поэтому строку храним целиком: незнакомые поля не теряются, а разбор не падает на новых видах.
nonisolated enum JSONValue: Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    struct InvalidJSON: Error {}

    init(data: Data) throws {
        self.init(foundation: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    init(foundation value: Any) {
        switch value {
        case let string as String:
            self = .string(string)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if let int = Int(exactly: number.doubleValue) {
                // В JSON нет разницы между 1 и 1.0, поэтому целые всегда храним как int.
                self = .int(CFNumberIsFloatType(number) ? int : number.intValue)
            } else {
                self = .double(number.doubleValue)
            }
        case let array as [Any]:
            self = .array(array.map(JSONValue.init(foundation:)))
        case let object as [String: Any]:
            self = .object(object.mapValues(JSONValue.init(foundation:)))
        default:
            self = .null
        }
    }

    var foundation: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .int(let value): value
        case .double(let value): value
        case .string(let value): value
        case .array(let value): value.map(\.foundation)
        case .object(let value): value.mapValues(\.foundation)
        }
    }

    func data() throws -> Data {
        guard isEncodable else { throw InvalidJSON() }
        return try JSONSerialization.data(withJSONObject: foundation, options: [.fragmentsAllowed])
    }

    /// `JSONSerialization` на NaN бросает исключение Objective-C, а не ошибку Swift.
    private var isEncodable: Bool {
        switch self {
        case .double(let value): value.isFinite
        case .array(let value): value.allSatisfy(\.isEncodable)
        case .object(let value): value.values.allSatisfy(\.isEncodable)
        default: true
        }
    }
}

nonisolated extension JSONValue {
    subscript(key: String) -> JSONValue? {
        guard case .object(let object) = self, let value = object[key], value != .null else { return nil }
        return value
    }

    var string: String? { if case .string(let value) = self { value } else { nil } }
    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    var array: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
    var object: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }

    var int: Int? {
        switch self {
        case .int(let value): value
        case .double(let value): Int(exactly: value.rounded())
        default: nil
        }
    }

    var double: Double? {
        switch self {
        case .int(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }

    /// Плагины пишут время строкой ISO 8601, с долями секунды и без.
    var isoDate: Date? {
        guard let string else { return nil }
        return (try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(string, strategy: .iso8601))
    }

    /// Время bb передаёт в миллисекундах с 1970 года.
    var date: Date? {
        switch self {
        case .int(let value): Date(timeIntervalSince1970: Double(value) / 1000)
        case .double(let value): Date(timeIntervalSince1970: value / 1000)
        default: nil
        }
    }
}

// `nil` намеренно не литерал JSON: в словаре он означает «удалить ключ», а не null.
nonisolated extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .int(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { $1 }))
    }
}

nonisolated extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
