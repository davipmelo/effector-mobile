import Foundation
import SwiftUI

// MARK: - Parameter values in the engine's format

/// A parameter value as the engine stores it: `{"number":{"_0":1.5}}`, `{"color":{"_0":{r,g,b,a}}}`…
extension JSONValue {
    static func param(_ kind: String, _ inner: JSONValue) -> JSONValue { .object([kind: .object(["_0": inner])]) }
    func paramInner(_ kind: String) -> JSONValue? { self[kind]?["_0"] }

    var paramNumber: Double? { paramInner("number")?.number }
    var paramBool: Bool? { paramInner("bool")?.bool }
    var paramChoice: String? { paramInner("choice")?.string }
    var paramText: String? { paramInner("text")?.string }
}

/// An engine colour (`{r,g,b,a}`, sRGB 0…1).
struct RGBA: Equatable, Sendable {
    var r, g, b, a: Double

    init(r: Double, g: Double, b: Double, a: Double = 1) { (self.r, self.g, self.b, self.a) = (r, g, b, a) }

    init?(_ v: JSONValue?) {
        guard let v, let r = v["r"]?.number, let g = v["g"]?.number, let b = v["b"]?.number else { return nil }
        self.init(r: r, g: g, b: b, a: v["a"]?.number ?? 1)
    }

    var json: JSONValue { .object(["r": .number(r), "g": .number(g), "b": .number(b), "a": .number(a)]) }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    init(_ color: Color) {
        let ui = UIColor(color)
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 1)
        // the picker can give wide-gamut colours: bring them to sRGB
        let srgb = ui.cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)
        if let c = srgb?.components, c.count >= 3 {
            (r, g, b) = (c[0], c[1], c[2])
            a = c.count >= 4 ? c[3] : 1
        } else {
            ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        }
        self.init(r: min(max(r, 0), 1), g: min(max(g, 0), 1), b: min(max(b, 0), 1), a: min(max(a, 0), 1))
    }
}

// MARK: - One layer

/// A layer of the stack (`LayerNode` JSON): an effect with its parameters, or a group (a preset).
struct Layer: Identifiable, Equatable {
    var json: JSONValue

    var id: String { json["id"]?.string ?? "" }
    var name: String {
        get { json["name"]?.string ?? "" }
        set { json["name"] = .string(newValue) }
    }
    var isGroup: Bool { json["isGroup"]?.bool ?? false }
    var effectID: String { json["effectID"]?.string ?? "" }
    var enabled: Bool {
        get { json["enabled"]?.bool ?? true }
        set { json["enabled"] = .bool(newValue) }
    }
    var opacity: Double {
        get { json["opacity"]?.number ?? 1 }
        set { json["opacity"] = .number(newValue) }
    }
    var blend: String {
        get { json["blend"]?.string ?? "normal" }
        set { json["blend"] = .string(newValue) }
    }
    var children: [Layer] {
        get { (json["children"]?.array ?? []).map(Layer.init) }
        set { json["children"] = .array(newValue.map(\.json)) }
    }

    /// `params` as JSON (`{"values":{...}}`), what `visible_params` reads.
    var paramsJSON: String { (json["params"] ?? .object(["values": .object([:])])).jsonString }

    func value(_ key: String) -> JSONValue? { json["params"]?["values"]?[key] }

    mutating func setValue(_ key: String, _ v: JSONValue) {
        var params = json["params"] ?? .object(["values": .object([:])])
        var values = params["values"] ?? .object([:])
        values[key] = v
        params["values"] = values
        json["params"] = params
    }

    /// The look last applied (`_look`), if any.
    var look: String? { value("_look")?.paramText }

    /// A copy with new ids (itself and every child), like the desktop's `reidentified`.
    func reidentified() -> Layer {
        var c = self
        c.json["id"] = .string(UUID().uuidString.lowercased())
        if isGroup { c.children = children.map { $0.reidentified() } }
        return c
    }
}

// MARK: - The stack inside the document

extension EditDocument {
    var stack: [Layer] {
        get { layers.map(Layer.init) }
        set { layers = newValue.map(\.json) }
    }

    func layer(id: String) -> Layer? { Self.find(id, in: stack) }

    private static func find(_ id: String, in list: [Layer]) -> Layer? {
        for l in list {
            if l.id == id { return l }
            if l.isGroup, let f = find(id, in: l.children) { return f }
        }
        return nil
    }

    /// The group that holds the layer (nil at the top level).
    func parent(of id: String) -> Layer? { Self.parent(id, in: stack, parent: nil) }

    private static func parent(_ id: String, in list: [Layer], parent: Layer?) -> Layer? {
        for l in list {
            if l.id == id { return parent }
            if l.isGroup, let p = Self.parent(id, in: l.children, parent: l) { return p }
        }
        return nil
    }

    /// Reorders the layers of a group.
    mutating func moveChildren(groupID: String, from: IndexSet, to: Int) {
        updateLayer(id: groupID) { g in
            var c = g.children
            c.move(fromOffsets: from, toOffset: to)
            g.children = c
        }
    }

    /// Changes one layer, wherever it is in the tree.
    mutating func updateLayer(id: String, _ change: (inout Layer) -> Void) {
        stack = Self.updating(id, in: stack, change)
    }

    private static func updating(_ id: String, in list: [Layer], _ change: (inout Layer) -> Void) -> [Layer] {
        list.map { l in
            var l = l
            if l.id == id {
                change(&l)
            } else if l.isGroup {
                l.children = updating(id, in: l.children, change)
            }
            return l
        }
    }

    mutating func removeLayer(id: String) {
        stack = Self.removing(id, from: stack)
    }

    private static func removing(_ id: String, from list: [Layer]) -> [Layer] {
        list.filter { $0.id != id }.map { l in
            var l = l
            if l.isGroup { l.children = removing(id, from: l.children) }
            return l
        }
    }

    /// Puts a copy right above the layer (same group).
    mutating func duplicateLayer(id: String) {
        stack = Self.duplicating(id, in: stack)
    }

    private static func duplicating(_ id: String, in list: [Layer]) -> [Layer] {
        var out: [Layer] = []
        for l in list {
            if l.id == id {
                var copy = l.reidentified()
                copy.name = l.name
                out.append(copy)
                out.append(l)
            } else {
                var l = l
                if l.isGroup { l.children = duplicating(id, in: l.children) }
                out.append(l)
            }
        }
        return out
    }

    /// Reorders the top level (the list shows the top of the stack first, like the desktop).
    mutating func moveTopLevel(from: IndexSet, to: Int) {
        var s = stack
        s.move(fromOffsets: from, toOffset: to)
        stack = s
    }

    /// The layers of a group, or the top level when `groupID` is nil.
    private func list(in groupID: String?) -> [Layer] {
        guard let groupID else { return stack }
        return layer(id: groupID)?.children ?? []
    }

    /// Replaces a list (top level or a group's) by the same layers in a new order.
    mutating func reorder(_ l: [Layer], in groupID: String?) { setList(l, in: groupID) }

    private mutating func setList(_ l: [Layer], in groupID: String?) {
        if let groupID {
            updateLayer(id: groupID) { $0.children = l }
        } else {
            stack = l
        }
    }

    /// Deletes several layers at once (anywhere in the tree).
    mutating func removeLayers(ids: Set<String>) {
        for id in ids { removeLayer(id: id) }
    }

    /// Puts the chosen layers of one list (the top level or a group's) into a new group, where the
    /// highest of them was, keeping their order. Returns the new group's id.
    @discardableResult
    mutating func groupLayers(ids: Set<String>, in groupID: String?, name: String = "Group") -> String? {
        let l = list(in: groupID)
        let chosen = l.filter { ids.contains($0.id) }
        guard let first = l.firstIndex(where: { ids.contains($0.id) }), !chosen.isEmpty else { return nil }
        let gid = UUID().uuidString.lowercased()
        let group = Layer(json: .object([
            "id": .string(gid), "name": .string(name), "isGroup": .bool(true), "effectID": .string(""),
            "params": .object(["values": .object([:])]), "enabled": .bool(true), "opacity": .number(1),
            "blend": .string("normal"), "expanded": .bool(false), "children": .array(chosen.map(\.json)),
        ]))
        var rest = l
        rest.removeAll { ids.contains($0.id) }
        // where the first chosen layer was, counting only the layers that stay
        let at = l[..<first].filter { !ids.contains($0.id) }.count
        rest.insert(group, at: at)
        setList(rest, in: groupID)
        return gid
    }

    /// Replaces a group by its layers, in the same place.
    mutating func ungroup(id: String) {
        guard let g = layer(id: id), g.isGroup else { return }
        let parentID = parent(of: id)?.id
        var l = list(in: parentID)
        guard let i = l.firstIndex(where: { $0.id == id }) else { return }
        l.replaceSubrange(i...i, with: g.children)
        setList(l, in: parentID)
    }

    /// Adds a layer at the top of the stack.
    mutating func addOnTop(_ layer: Layer) {
        var s = stack
        s.insert(layer, at: 0)
        stack = s
    }
}
