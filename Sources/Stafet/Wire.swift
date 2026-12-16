// Sources/Stafet/Wire.swift stafet-ios
import Foundation

struct StafetError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
func require(_ condition: Bool, _ message: String = "Некорректный пакет") throws { if !condition { throw StafetError(message) } }
// ECMAScript String.trim whitespace (including BOM, excluding U+0085 and U+200B).
func trimJS(_ value: String) -> String {
    let whitespace = CharacterSet(charactersIn: "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}")
    return value.trimmingCharacters(in: whitespace)
}
func nowMS() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
func b64(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
func unb64(_ value: String, max: Int) throws -> Data {
    try require(value.utf8.count <= (max * 4 + 2) / 3 && value.utf8.count % 4 != 1)
    let padded = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - value.utf8.count % 4) % 4)
    guard let d = Data(base64Encoded: padded), d.count <= max, b64(d) == value else { throw StafetError("Invalid Base64URL") }; return d
}
func validID(_ value: String, size: Int = 16) -> Bool { (try? unb64(value, max: size).count) == size }
func randomID(_ size: Int = 16) -> String { var rng = SystemRandomNumberGenerator(); return b64(Data((0..<size).map { _ in UInt8.random(in: .min ... .max, using: &rng) })) }
func jsonQuote(_ string: String) -> String {
    // JSON.stringify-compatible escaping; do not escape slash or non-ASCII scalars.
    var out = "\""
    for c in string.unicodeScalars {
        switch c.value {
        case 34: out += "\\\""; case 92: out += "\\\\"; case 8: out += "\\b"; case 9: out += "\\t"; case 10: out += "\\n"; case 12: out += "\\f"; case 13: out += "\\r"
        case 0...31: out += String(format: "\\u%04x", c.value)
        default: out.unicodeScalars.append(c)
        }
    }
    return out + "\""
}
func origin(_ value: String) throws -> String {
    guard let c = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)), c.scheme?.lowercased() == "https", let host = c.host?.lowercased(), !host.isEmpty, c.user == nil, c.password == nil, c.query == nil, c.fragment == nil, c.path.isEmpty || c.path == "/", host.range(of: "^[a-z0-9.-]+$", options: .regularExpression) != nil else { throw StafetError("Укажите HTTPS-адрес relay без пути") }
    let p = c.port ?? 443; try require((1...65535).contains(p), "Некорректный порт")
    return "https://\(host)" + (p == 443 ? "" : ":\(p)")
}
func relayAddress(_ host: String, _ port: String) throws -> String {
    let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
    guard h.range(of: "^[a-zA-Z0-9.-]+$", options: .regularExpression) != nil, let p = Int(port), (1...65535).contains(p) else { throw StafetError("Введите IP или домен и корректный порт") }
    return try origin("https://\(h):\(p)")
}
struct Mailbox: Codable, Equatable { var id: String; var readToken: String; var writeToken: String
    func validate() throws { try require(validID(id) && validID(readToken, size: 32) && validID(writeToken, size: 32), "Некорректный ящик relay") }
}
struct Invitation: Codable, Equatable {
    var v = 1; var origin: String; var id: String; var writeToken: String; var identity: String; var oneTime: String
    func validate() throws {
        func key(_ s: String) -> Bool { s.utf8.count == 43 && s.range(of: "^[A-Za-z0-9+/]{43}$", options: .regularExpression) != nil && Data(base64Encoded: s + "=")?.count == 32 }
        try require(v == 1 && validID(id) && validID(writeToken, size: 32) && key(identity) && key(oneTime), "Некорректное приглашение")
        let canonical = try StafetOrigin(origin); try require(canonical == origin, "Некорректный адрес приглашения")
    }
    func raw() -> String { "{\"v\":1,\"origin\":\(jsonQuote(origin)),\"id\":\(jsonQuote(id)),\"writeToken\":\(jsonQuote(writeToken)),\"identity\":\(jsonQuote(identity)),\"oneTime\":\(jsonQuote(oneTime))}" }
    static func parse(_ raw: String) throws -> Invitation {
        try require(raw.utf8.count <= 2048, "Слишком длинное приглашение")
        let i = try JSONDecoder().decode(Self.self, from: Data(raw.utf8)); try i.validate(); return i
    }
    static func fromLink(_ link: String) throws -> Invitation {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines); try require(text.utf8.count <= 4096)
        if text.hasPrefix("{") { return try parse(text) }
        guard let u = URLComponents(string: text), u.scheme == "https" || (u.scheme == "stafet" && u.host == "invite"), u.user == nil, u.password == nil, u.query == nil, let f = u.percentEncodedFragment, f.hasPrefix("invite=") else { throw StafetError("Это не приглашение Stafet") }
        let bytes = try unb64(String(f.dropFirst(7)), max: 2048); guard let raw = String(data: bytes, encoding: .utf8) else { throw StafetError("Invalid UTF-8") }; return try parse(raw)
    }
    func link(web: String) -> String {
        let base = web.isEmpty ? "stafet://invite" : web
        return base + "#invite=" + b64(Data(raw().utf8))
    }
}
private func StafetOrigin(_ s: String) throws -> String { try origin(s) }
struct Packet: Codable, Equatable {
    var v = 1; var id: String; var body: String
    func validate() throws { let d = try unb64(body, max: 24576); try require(v == 1 && validID(id) && d.count >= 2 && (d.first == 0 || d.first == 1)) }
    func encode() throws -> Data { try validate(); return Data("{\"v\":1,\"id\":\(jsonQuote(id)),\"body\":\(jsonQuote(body))}".utf8) }
}
struct Event: Codable, Equatable {
    var v = 1; var type: String; var id: String; var createdAt: Int64? = nil; var text: String? = nil; var messageId: String? = nil; var target: String? = nil; var invitation: String? = nil; var joinId: String? = nil; var writeToken: String? = nil
    func encode() throws -> Data {
        try require(v == 1 && validID(id)); var s = "{\"v\":1,\"type\":\(jsonQuote(type)),\"id\":\(jsonQuote(id))"
        switch type {
        case "message": guard let t = text, let d = createdAt else { throw StafetError("Invalid message") }; try require(d >= 0 && d <= 8_640_000_000_000_000 && !trimJS(t).isEmpty && t.utf8.count <= 2048); s += ",\"createdAt\":\(d),\"text\":\(jsonQuote(t))"
        case "receipt": guard let m = messageId, validID(m) else { throw StafetError("Invalid receipt") }; s += ",\"messageId\":\(jsonQuote(m))"
        case "join": guard let t = target, validID(t), let i = invitation, !i.isEmpty, i.utf8.count <= 2048 else { throw StafetError("Invalid join") }; s += ",\"target\":\(jsonQuote(t)),\"invitation\":\(jsonQuote(i))"
        case "join-ack": guard let j = joinId, validID(j), let w = writeToken, validID(w, size: 32) else { throw StafetError("Invalid join-ack") }; s += ",\"joinId\":\(jsonQuote(j)),\"writeToken\":\(jsonQuote(w))"
        default: throw StafetError("Unknown event")
        }
        let data = Data((s + "}").utf8); try require(data.count <= 16384); return data
    }
    static func decode(_ data: Data) throws -> Event { try require(data.count <= 16384); let e = try JSONDecoder().decode(Self.self, from: data); let canonical = try e.encode(); try require(canonical == data, "Non-canonical JSON"); return e }
}
