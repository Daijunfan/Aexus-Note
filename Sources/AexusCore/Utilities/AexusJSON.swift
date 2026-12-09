import Foundation

/// Thread-local cached `JSONEncoder` / `JSONDecoder` helpers for hot query,
/// serialization, and mapping paths in `AexusCore`.
///
/// `JSONEncoder` and `JSONDecoder` are not thread-safe across concurrent threads,
/// so each thread caches its own default-configured instance in
/// `Thread.current.threadDictionary`. Callers must not mutate the returned
/// instances' strategies; create a dedicated instance when custom options are needed.
public enum AexusJSON {
    private static func cached<T: AnyObject>(key: String, make: () -> T) -> T {
        let dict = Thread.current.threadDictionary
        if let existing = dict[key] as? T { return existing }
        let created = make()
        dict[key] = created
        return created
    }

    public static var encoder: JSONEncoder { cached(key: "com.aexus.core.json.encoder.default") { JSONEncoder() } }
    public static var decoder: JSONDecoder { cached(key: "com.aexus.core.json.decoder.default") { JSONDecoder() } }
    public static var epochEncoder: JSONEncoder {
        cached(key: "com.aexus.core.json.encoder.epoch") { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }
    }
    public static var epochDecoder: JSONDecoder {
        cached(key: "com.aexus.core.json.decoder.epoch") { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }
    }

    @inlinable
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder.encode(value)
    }

    @inlinable
    public static func encodeString<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    @inlinable
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder.decode(type, from: data)
    }

    @inlinable
    public static func decode<T: Decodable>(_ type: T.Type, from jsonString: String) throws -> T {
        try decoder.decode(type, from: Data(jsonString.utf8))
    }
}
