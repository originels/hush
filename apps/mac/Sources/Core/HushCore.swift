import Foundation

/// An error from the Rust core, with its French message.
struct HushError: Error, LocalizedError, Decodable {
    let code: String
    let message: String
    var errorDescription: String? { message }

    static func last() -> HushError {
        guard let p = hush_last_error() else { return HushError(code: "unknown", message: "erreur inconnue") }
        defer { hush_string_free(p) }
        let data = Data(String(cString: p).utf8)
        return (try? JSONDecoder().decode(HushError.self, from: data)) ?? HushError(code: "unknown", message: String(cString: p))
    }
}

/// Takes ownership of a string returned by the core.
private func take(_ p: UnsafeMutablePointer<CChar>?) throws -> Data {
    guard let p else { throw HushError.last() }
    defer { hush_string_free(p) }
    return Data(String(cString: p).utf8)
}

enum HushCore {
    static var version: String {
        (try? take(hush_version())).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
    }

    static func info(_ url: URL) throws -> HeaderInfo {
        try decode(take(hush_info(url.path)))
    }

    static func strength(_ password: String) -> Strength? {
        try? decode(take(hush_strength(password)))
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            if let d = ISO8601.frac.date(from: s) ?? ISO8601.plain.date(from: s) { return d }
            throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "date \(s)"))
        }
        return d
    }()

    static func decode<T: Decodable>(_ data: Data) throws -> T {
        try decoder.decode(T.self, from: data)
    }
}

private enum ISO8601 {
    static let frac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let plain = ISO8601DateFormatter()
}

/// An open vault. Not thread-safe: used from the main actor only.
@MainActor
final class VaultHandle {
    private var handle: OpaquePointer?
    let url: URL

    private init(_ h: OpaquePointer, url: URL) {
        handle = h
        self.url = url
    }

    static func create(at url: URL, name: String, password: String?, keyfile: URL?, author: String, paranoid: Bool) throws -> VaultHandle {
        let fast = ProcessInfo.processInfo.environment["HUSH_INSECURE_FAST_KDF"] == "1"
        guard let h = hush_create(url.path, name, password, keyfile?.path, author, paranoid, fast) else { throw HushError.last() }
        return VaultHandle(h, url: url)
    }

    static func open(at url: URL, password: String?, keyfile: URL?, author: String) throws -> VaultHandle {
        guard let h = hush_open(url.path, password, keyfile?.path, author) else { throw HushError.last() }
        return VaultHandle(h, url: url)
    }

    static func open(at url: URL, recovery pieces: [String], author: String) throws -> VaultHandle {
        let json = String(data: try JSONEncoder().encode(pieces), encoding: .utf8)!
        guard let h = hush_open_recovery(url.path, json, author) else { throw HushError.last() }
        return VaultHandle(h, url: url)
    }

    /// Saves and releases the file.
    func close() throws {
        guard let h = handle else { return }
        handle = nil
        if !hush_close(h) { throw HushError.last() }
    }

    /// One operation of the core: `op` plus its arguments.
    @discardableResult
    func call(_ op: String, _ args: [String: Any?] = [:]) throws -> Data {
        guard let h = handle else { throw HushError(code: "closed", message: "coffre fermé") }
        var req: [String: Any] = ["op": op]
        for (k, v) in args {
            switch v {
            case let u as UUID: req[k] = u.uuidString.lowercased()
            case .some(let v): req[k] = v
            case .none: break
            }
        }
        let body = try JSONSerialization.data(withJSONObject: req)
        return try take(hush_call(h, String(data: body, encoding: .utf8)!))
    }

    func get<T: Decodable>(_ op: String, _ args: [String: Any?] = [:]) throws -> T {
        try HushCore.decode(call(op, args))
    }
}
