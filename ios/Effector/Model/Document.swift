import Foundation

/// Any JSON value. The document stays in the engine's own JSON format (`DocumentState`), so the
/// app edits it without mirroring every engine type.
enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    init(json: String) throws { self = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) }

    var jsonString: String {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    subscript(key: String) -> JSONValue? {
        get { if case .object(let o) = self { o[key] } else { nil } }
        set {
            guard case .object(var o) = self else { return }
            o[key] = newValue
            self = .object(o)
        }
    }

    var array: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
    var string: String? { if case .string(let s) = self { s } else { nil } }
    var number: Double? { if case .number(let n) = self { n } else { nil } }
    var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
}

/// One photo's edits: the engine's `DocumentState` (layers, crop, canvas).
struct EditDocument: Equatable, Sendable {
    var root: JSONValue

    static let empty = EditDocument(root: .object(["layers": .array([])]))

    init(root: JSONValue) { self.root = root }
    init(json: String) { root = (try? JSONValue(json: json)) ?? EditDocument.empty.root }

    var json: String { root.jsonString }

    var layers: [JSONValue] {
        get { root["layers"]?.array ?? [] }
        set { root["layers"] = .array(newValue) }
    }

    /// The crop (x, y, w, h normalised 0…1, in the whole photo); the whole photo when not cropped.
    var crop: CGRect {
        get {
            guard let c = root["crop"], let w = c["w"]?.number, let h = c["h"]?.number else { return Self.fullCrop }
            return CGRect(x: c["x"]?.number ?? 0, y: c["y"]?.number ?? 0, width: w, height: h)
        }
        set {
            root["crop"] = .object(["x": .number(newValue.minX), "y": .number(newValue.minY),
                                    "w": .number(newValue.width), "h": .number(newValue.height)])
        }
    }

    static let fullCrop = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// The canvas (`CanvasSpec`), nil when never turned on. Turning it off keeps its settings.
    var canvas: JSONValue? { root["canvas"] }
    var canvasOn: Bool { root["canvas"]?["enabled"]?.bool == true }

    /// The desktop's defaults: 4:5, white, 4 % padding.
    static let defaultCanvas: JSONValue = .object([
        "enabled": .bool(true), "ratio": .string("4:5"), "customW": .number(4), "customH": .number(5),
        "fill": .string("color"),
        "color": RGBA(r: 1, g: 1, b: 1).json,
        "color2": RGBA(r: 0xE9 / 255.0, g: 0xE6 / 255.0, b: 0xDF / 255.0).json,
        "padding": .number(4), "offsetX": .number(0), "offsetY": .number(0),
        "radius": .number(0), "shadow": .number(0), "blur": .number(60),
    ])

    /// Sets one canvas setting (the canvas starts from the defaults the first time).
    mutating func setCanvas(_ key: String, _ value: JSONValue) {
        var c = root["canvas"] ?? Self.defaultCanvas
        if case .null = c { c = Self.defaultCanvas }
        c[key] = value
        root["canvas"] = c
    }

    var isEdited: Bool {
        if !layers.isEmpty { return true }
        if let c = root["canvas"], c["enabled"]?.bool == true { return true }
        if let crop = root["crop"], let w = crop["w"]?.number, let h = crop["h"]?.number, w < 0.9999 || h < 0.9999 { return true }
        return false
    }

    /// Puts a preset's layers (as one group) on top of the stack, like the desktop.
    mutating func applyPreset(groupJSON: String) {
        guard let g = try? JSONValue(json: groupJSON) else { return }
        layers.insert(g, at: 0)
    }
}
