import Foundation

/// Thread-local cached `JSONEncoder` / `JSONDecoder` helpers for hot query,
/// serialization, and mapping paths in `AexusCore`.
///
/// `JSONEncoder` and `JSONDecoder` are not thread-safe across concurrent threads,
/// so each thread caches its own default-configured instance in
/// `Thread.current.threadDictionary`. Callers must not mutate the returned
/// instances' strategies; create a dedicated instance when custom options are needed.
public enum AexusJSON {
    private static let encoderKey = "com.aexus.core.json.encoder.default"
    private static let decoderKey = "com.aexus.core.json.decoder.default"

    public static var encoder: JSONEncoder {
        let dict = Thread.current.threadDictionary
        if let existing = dict[encoderKey] as? JSONEncoder {
            return existing
        }
        let created = JSONEncoder()
        dict[encoderKey] = created
        return created
    }

    public static var decoder: JSONDecoder {
        let dict = Thread.current.threadDictionary
        if let existing = dict[decoderKey] as? JSONDecoder {
            return existing
        }
        let created = JSONDecoder()
        dict[decoderKey] = created
        return created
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
