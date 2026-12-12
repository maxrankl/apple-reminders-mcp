import Foundation

/// Typed, validating access to tool arguments. Unknown keys are rejected so that typos
/// (e.g. `due_date` instead of `due`) don't silently do nothing.
struct Arguments {
    enum Presence<T> {
        case absent
        case null
        case value(T)
    }

    let raw: [String: JSONValue]

    init(_ raw: [String: JSONValue], allowed: Set<String>) throws {
        let unknown = Set(raw.keys).subtracting(allowed)
        if !unknown.isEmpty {
            throw ToolError(
                .invalidArgument,
                "Unknown argument(s): \(unknown.sorted().joined(separator: ", ")). "
                    + "Allowed: \(allowed.sorted().joined(separator: ", ")).")
        }
        self.raw = raw
    }

    func string(_ key: String) throws -> String? {
        switch try nullableString(key) {
        case .absent: return nil
        case .null: throw ToolError(.invalidArgument, "'\(key)' must be a string, not null.")
        case .value(let s): return s
        }
    }

    func requiredString(_ key: String) throws -> String {
        guard let value = try string(key) else {
            throw ToolError(.invalidArgument, "Missing required argument '\(key)'.")
        }
        return value
    }

    func nullableString(_ key: String) throws -> Presence<String> {
        guard let value = raw[key] else { return .absent }
        switch value {
        case .null: return .null
        case .string(let s): return .value(s)
        default:
            throw ToolError(.invalidArgument, "'\(key)' must be a string, got \(value.typeName).")
        }
    }

    func integer(_ key: String, range: ClosedRange<Int>) throws -> Int? {
        guard let value = raw[key] else { return nil }
        guard case .number(let n) = value, n.rounded() == n, n.isFinite else {
            throw ToolError(.invalidArgument, "'\(key)' must be an integer, got \(value.typeName).")
        }
        guard n >= Double(range.lowerBound), n <= Double(range.upperBound) else {
            throw ToolError(
                .invalidArgument,
                "'\(key)' must be between \(range.lowerBound) and \(range.upperBound).")
        }
        return Int(n)
    }

    func requiredBool(_ key: String) throws -> Bool {
        guard let value = raw[key] else {
            throw ToolError(.invalidArgument, "Missing required argument '\(key)'.")
        }
        guard case .bool(let b) = value else {
            throw ToolError(.invalidArgument, "'\(key)' must be a boolean, got \(value.typeName).")
        }
        return b
    }

    func nullableInteger(_ key: String, range: ClosedRange<Int>) throws -> Presence<Int> {
        guard let value = raw[key] else { return .absent }
        if value == .null { return .null }
        return .value(try integer(key, range: range)!)
    }

    func bool(_ key: String) throws -> Bool? {
        guard raw[key] != nil else { return nil }
        return try requiredBool(key)
    }

    /// An array of values. `nil` when absent; null and other types are rejected.
    func array(_ key: String, maxCount: Int) throws -> [JSONValue]? {
        guard let value = raw[key] else { return nil }
        guard case .array(let items) = value else {
            throw ToolError(.invalidArgument, "'\(key)' must be an array, got \(value.typeName).")
        }
        guard !items.isEmpty else { throw ToolError(.invalidArgument, "'\(key)' must not be empty.") }
        guard items.count <= maxCount else {
            throw ToolError(.invalidArgument, "'\(key)' may hold at most \(maxCount) items, got \(items.count).")
        }
        return items
    }

    /// A JSON object, null, or absent.
    func nullableObject(_ key: String) throws -> Presence<[String: JSONValue]> {
        guard let value = raw[key] else { return .absent }
        switch value {
        case .null: return .null
        case .object(let object): return .value(object)
        default:
            throw ToolError(.invalidArgument, "'\(key)' must be an object, got \(value.typeName).")
        }
    }
}
