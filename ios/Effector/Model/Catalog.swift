import Foundation

/// The engine's catalog (`engine_catalog_json`): categories, effects with their parameters and
/// looks, blend modes and canvas ratios. Loaded once when the engine starts.
struct Catalog: Decodable, Sendable {
    var categories: [Category]
    var effects: [Effect]
    var blendModes: [BlendMode]
    var canvasRatios: [CanvasRatio]

    struct Category: Decodable, Identifiable, Sendable {
        var id: String
        var label: String
        var symbol: String
    }

    struct Effect: Decodable, Identifiable, Sendable {
        var id: String
        var name: String
        var category: String
        var symbol: String
        var summary: String
        var defaultBlend: String
        var params: [Param]
        var looks: [Look]
        /// Kept for older presets (VHS, Digicam 2003, Halo): settings shown, not in the effect list.
        var hidden: Bool?
        var listed: Bool { hidden != true }
    }

    struct Look: Decodable, Identifiable, Sendable {
        var id: String
        var name: String
        var group: String?
    }

    struct BlendMode: Decodable, Identifiable, Sendable {
        var id: String
        var label: String
    }

    struct CanvasRatio: Decodable, Identifiable, Sendable {
        var id: String
        var label: String
        var group: String
        var w: Double
        var h: Double
    }

    struct Option: Decodable, Identifiable, Sendable, Hashable {
        var id: String
        var label: String
        var group: String?
    }

    struct Param: Decodable, Identifiable, Sendable {
        var key: String
        var label: String
        var section: String?
        var sectionSwitch: Bool
        var kind: Kind
        var id: String { key }
    }

    enum Kind: Decodable, Sendable {
        case slider(min: Double, max: Double, def: Double, step: Double, unit: String, curve: Double)
        case toggle(def: Bool)
        case choice(options: [Option], def: String)
        case segmented(options: [Option], def: String)
        case color(def: JSONValue)
        case curves
        case gradient(def: JSONValue)
        case palette(def: JSONValue)
        case text(def: String)
        case image(def: String)
        case seed
        case wheel(prefix: String)
        case wheelRow(prefixes: [String])
        /// Kinds the iPhone app doesn't edit (LUT, Lightroom preset).
        case unsupported

        private enum Keys: String, CodingKey {
            case type, min, max, def, step, unit, curve, options, prefix, prefixes
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            switch try c.decode(String.self, forKey: .type) {
            case "slider":
                self = .slider(min: try c.decode(Double.self, forKey: .min), max: try c.decode(Double.self, forKey: .max),
                               def: try c.decode(Double.self, forKey: .def), step: (try? c.decode(Double.self, forKey: .step)) ?? 0,
                               unit: (try? c.decode(String.self, forKey: .unit)) ?? "", curve: (try? c.decode(Double.self, forKey: .curve)) ?? 1)
            case "toggle": self = .toggle(def: (try? c.decode(Bool.self, forKey: .def)) ?? false)
            case "choice": self = .choice(options: try c.decode([Option].self, forKey: .options), def: (try? c.decode(String.self, forKey: .def)) ?? "")
            case "segmented": self = .segmented(options: try c.decode([Option].self, forKey: .options), def: (try? c.decode(String.self, forKey: .def)) ?? "")
            case "color": self = .color(def: try c.decode(JSONValue.self, forKey: .def))
            case "curves": self = .curves
            case "gradient": self = .gradient(def: try c.decode(JSONValue.self, forKey: .def))
            case "palette": self = .palette(def: try c.decode(JSONValue.self, forKey: .def))
            case "text": self = .text(def: (try? c.decode(String.self, forKey: .def)) ?? "")
            case "image": self = .image(def: (try? c.decode(String.self, forKey: .def)) ?? "")
            case "seed": self = .seed
            case "wheel": self = .wheel(prefix: try c.decode(String.self, forKey: .prefix))
            case "wheelRow": self = .wheelRow(prefixes: try c.decode([String].self, forKey: .prefixes))
            default: self = .unsupported
            }
        }
    }

    func effect(_ id: String) -> Effect? { effects.first { $0.id == id } }

    func blendLabel(_ id: String) -> String { blendModes.first { $0.id == id }?.label ?? id.capitalized }
}

/// The 40 textures of the Image Overlay effect (`textures_json`: an array of categories).
enum TextureLibrary {
    struct Category: Decodable, Identifiable, Sendable {
        var id: String
        var name: String
        var items: [Item]
    }

    struct Item: Decodable, Identifiable, Sendable {
        var id: String
        var name: String
        var file: String
        var thumb: String
    }
}
