import SwiftUI
import UIKit.UIGestureRecognizerSubclass

// MARK: - Sections

/// The effect's settings in the engine's order, grouped in sections, showing only what applies
/// (`visible_params`). A section with an on/off switch shows its settings only when on.
struct ParamSections: View {
    let model: EditorModel
    let layer: Layer
    let effect: Catalog.Effect
    @State private var hslTab = "h"

    private var visible: Set<String> {
        Set((try? visibleParams(effectId: effect.id, paramsJson: layer.paramsJSON)) ?? effect.params.map(\.key))
    }

    private var sections: [(name: String, params: [Catalog.Param])] {
        let vis = visible
        var order: [String] = []
        var groups: [String: [Catalog.Param]] = [:]
        for p in effect.params where vis.contains(p.key) {
            if case .unsupported = p.kind { continue }
            let s = p.section ?? "Settings"
            if groups[s] == nil { order.append(s) }
            groups[s, default: []].append(p)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        if effect.id == "hsl" {
            hsl
        } else {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(sections, id: \.name) { sec in
                    section(sec.name, sec.params)
                }
            }
        }
    }

    @ViewBuilder private func section(_ name: String, _ params: [Catalog.Param]) -> some View {
        let sw = params.first { $0.sectionSwitch }
        let on = sw.map { p in
            if case .toggle(let def) = p.kind { return layer.value(p.key)?.paramBool ?? def }
            return true
        } ?? true
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let sw {
                    Toggle(name, isOn: Binding(get: { on }, set: { v in
                        model.edit { $0.updateLayer(id: layer.id) { $0.setValue(sw.key, .param("bool", .bool(v))) } }
                    }))
                    .labelsHidden()
                    .tint(.green)
                }
            }
            if on {
                ForEach(params.filter { !$0.sectionSwitch }) { p in
                    ParamControl(model: model, layer: layer, param: p)
                }
            }
        }
    }

    /// The colour sliders of the HSL tab on screen, named by colour ("Red", "Orange"…).
    private var hslParams: [Catalog.Param] {
        effect.params.filter { $0.key.hasSuffix("_\(hslTab)") }.map { p in
            var p = p
            p.label = p.section ?? p.label
            return p
        }
    }

    /// HSL: Hue / Saturation / Luminance tabs, each with the 8 colours (like the desktop).
    private var hsl: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Adjust", selection: $hslTab) {
                Text("Hue").tag("h")
                Text("Saturation").tag("s")
                Text("Luminance").tag("l")
            }
            .pickerStyle(.segmented)
            ForEach(hslParams) { p in
                ParamControl(model: model, layer: layer, param: p)
            }
        }
    }
}

// MARK: - One control

struct ParamControl: View {
    let model: EditorModel
    let layer: Layer
    let param: Catalog.Param

    var body: some View {
        switch param.kind {
        case let .slider(min, max, def, step, unit, curve):
            ParamSlider(label: param.label, value: layer.value(param.key)?.paramNumber ?? def,
                        min: min, max: max, def: def, step: step, unit: unit, curve: curve) { v, live in
                set(.param("number", .number(v)), live: live)
            } onEnd: { model.endLive() }

        case .toggle(let def):
            Toggle(param.label, isOn: Binding(get: { layer.value(param.key)?.paramBool ?? def },
                                              set: { set(.param("bool", .bool($0)), live: false) }))
                .font(.subheadline)
                .tint(.green)

        case let .choice(options, def), let .segmented(options, def):
            ChoiceRow(label: param.label, options: options, segmented: isSegmented,
                      value: layer.value(param.key)?.paramChoice ?? def) { set(.param("choice", .string($0)), live: false) }

        case .color(let def):
            ColorPicker(selection: Binding(get: { (RGBA(layer.value(param.key)?.paramInner("color")) ?? RGBA(def) ?? RGBA(r: 1, g: 1, b: 1)).color },
                                           set: { set(.param("color", RGBA($0).json), live: true) }),
                        supportsOpacity: false) {
                Text(param.label).font(.subheadline)
            }

        case .curves:
            CurvesEditor(value: layer.value(param.key)?.paramInner("curves")) { v, live in
                set(.param("curves", v), live: live)
            } onEnd: { model.endLive() }

        case .gradient(let def):
            GradientEditor(label: param.label, value: layer.value(param.key)?.paramInner("gradient") ?? def) { v, live in
                set(.param("gradient", v), live: live)
            } onEnd: { model.endLive() }

        case .palette(let def):
            PaletteEditor(label: param.label, value: layer.value(param.key)?.paramInner("palette") ?? def) { v, live in
                set(.param("palette", v), live: live)
            }

        case .text(let def):
            TextParam(label: param.label, value: layer.value(param.key)?.paramText ?? def) {
                set(.param("text", .string($0)), live: true)
            }

        case .image:
            TextureRow(label: param.label, value: layer.value(param.key)?.paramInner("image")) { id, name in
                set(.param("image", .object(["id": .string(id), "name": .string(name)])), live: false)
            }

        case .seed:
            HStack {
                Text(param.label).font(.subheadline)
                Spacer()
                Text("\(Int(layer.value(param.key)?.paramNumber ?? 1))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button("Shuffle", systemImage: "dice") {
                    set(.param("number", .number(Double(Int.random(in: 1...9999)))), live: false)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case .wheel(let prefix):
            VStack(spacing: 6) {
                if !param.label.isEmpty { Text(param.label).font(.caption).foregroundStyle(.secondary) }
                WheelParam(model: model, layer: layer, prefix: prefix, size: 170)
            }
            .frame(maxWidth: .infinity)

        case .wheelRow(let prefixes):
            HStack(alignment: .top, spacing: 10) {
                ForEach(prefixes, id: \.self) { pf in
                    VStack(spacing: 6) {
                        Text(wheelName(pf)).font(.caption).foregroundStyle(.secondary)
                        WheelParam(model: model, layer: layer, prefix: pf, size: 96)
                        ParamSlider(label: "Lum", value: layer.value("\(pf)Lum")?.paramNumber ?? 0, min: -100, max: 100, def: 0,
                                    step: 1, unit: "", curve: 1, compact: true) { v, live in
                            set(key: "\(pf)Lum", .param("number", .number(v)), live: live)
                        } onEnd: { model.endLive() }
                    }
                    .frame(maxWidth: .infinity)
                }
            }

        case .unsupported:
            EmptyView()
        }
    }

    private var isSegmented: Bool {
        if case .segmented = param.kind { return true }
        return false
    }

    private func wheelName(_ pf: String) -> String {
        switch pf {
        case "sh": "Shadows"
        case "mid": "Midtones"
        case "hi": "Highlights"
        default: "Global"
        }
    }

    private func set(_ v: JSONValue, live: Bool) { set(key: param.key, v, live: live) }

    private func set(key: String, _ v: JSONValue, live: Bool) {
        let id = layer.id
        if live {
            model.editLive(key: "\(id).\(key)") { $0.updateLayer(id: id) { $0.setValue(key, v) } }
        } else {
            model.edit { $0.updateLayer(id: id) { $0.setValue(key, v) } }
        }
    }
}

// MARK: - Slider

/// A slider like the desktop's: name and value, the engine's range, step, unit and curve
/// (finer control near zero). Thin, to fit more on screen: drag sideways anywhere on it and the
/// value moves from where it is (it doesn't jump to the finger); vertical drags still scroll.
/// Double tap to go back to the default.
struct ParamSlider: View {
    let label: String
    let value: Double
    let min: Double
    let max: Double
    let def: Double
    let step: Double
    let unit: String
    let curve: Double
    var compact = false
    /// (new value, is part of a drag)
    let onChange: (Double, Bool) -> Void
    let onEnd: () -> Void

    @State private var width: CGFloat = 1
    @State private var dragStart: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(label)
                    .font(compact ? .caption2 : .subheadline)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(formatted(value))
                    .font((compact ? Font.caption2 : .subheadline).monospacedDigit())
                    .foregroundStyle(dragStart == nil ? .secondary : .primary)
                    .lineLimit(1)
            }
            track
                .frame(height: compact ? 22 : 26)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = Swift.max($0, 1) }
        }
        .contentShape(.rect)
        .gesture(HorizontalPan { dx in
            if dragStart == nil { dragStart = position(value) }
            onChange(snapped(valueAt((dragStart ?? 0) + dx / Swift.max(width - (compact ? 12 : 16), 1))), true)
        } onEnded: {
            dragStart = nil
            onEnd()
        })
        .onTapGesture(count: 2) { onChange(def, false) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(formatted(value))
        .accessibilityHint("Double tap to reset")
        .accessibilityAdjustableAction { dir in
            let nudge = step > 0 ? step : span / 100
            onChange(snapped(value + (dir == .increment ? nudge : -nudge)), false)
        }
    }

    /// Thin track, filled from zero (or the start) to the value, with a small knob.
    private var track: some View {
        let pos = position(value)
        let origin = min < 0 && max > 0 ? position(0) : 0
        let knob: CGFloat = compact ? 12 : 16
        let shown = dragStart == nil ? knob : knob + 4
        // the knob's centre travels between half a knob from each end, so it never sticks out
        let travel = Swift.max(width - knob, 1)
        return ZStack(alignment: .leading) {
            Capsule().fill(Color(white: 0.25)).frame(height: 3)
            Capsule().fill(Color(white: 0.85))
                .frame(width: abs(pos - origin) * travel, height: 3)
                .offset(x: knob / 2 + Swift.min(pos, origin) * travel)
            Circle().fill(.white)
                .frame(width: shown, height: shown)
                .shadow(color: .black.opacity(0.4), radius: 2)
                .offset(x: knob / 2 + pos * travel - shown / 2)
        }
        .animation(.easeOut(duration: 0.12), value: dragStart == nil)
    }

    private var span: Double { Swift.max(max - min, 1e-9) }
    private var bipolar: Bool { curve != 1 && min < 0 && max > 0 }
    private var zero: Double { -min / span }

    private func position(_ v: Double) -> Double {
        if bipolar {
            return v >= 0 ? zero + (1 - zero) * pow(Swift.min(Swift.max(v / max, 0), 1), 1 / curve)
                          : zero - zero * pow(Swift.min(Swift.max(v / min, 0), 1), 1 / curve)
        }
        let lin = Swift.min(Swift.max((v - min) / span, 0), 1)
        return curve == 1 ? lin : pow(lin, 1 / curve)
    }

    private func valueAt(_ pos: Double) -> Double {
        let t = Swift.min(Swift.max(pos, 0), 1)
        if bipolar {
            return t >= zero ? max * pow((t - zero) / Swift.max(1 - zero, 1e-9), curve)
                             : min * pow((zero - t) / Swift.max(zero, 1e-9), curve)
        }
        return min + span * (curve == 1 ? t : pow(t, curve))
    }

    /// Curved sliders get 10× finer steps near their low end (as on the desktop).
    private func stepAt(_ v: Double) -> Double {
        guard step > 0 else { return 0 }
        let low = bipolar ? abs(v) : v - min
        return curve > 1 && low < step * 10 ? step / 10 : step
    }

    private func snapped(_ v: Double) -> Double {
        var v = Swift.min(Swift.max(v, min), max)
        let st = stepAt(v)
        if st > 0 { v = (v / st).rounded() * st }
        return Swift.min(Swift.max(v, min), max)
    }

    private func formatted(_ v: Double) -> String {
        let st = stepAt(v)
        let decimals: Int
        if st >= 1 {
            decimals = 0
        } else if st > 0 {
            var d = 0
            var x = st
            while d < 3 && abs(x.rounded() - x) > 1e-6 { x *= 10; d += 1 }
            decimals = d
        } else {
            decimals = span <= 1 ? 2 : (span <= 10 ? 1 : 0)
        }
        let n = String(format: "%.\(decimals)f", v)
        guard !unit.isEmpty else { return n }
        return unit.first!.isLetter ? "\(n) \(unit)" : "\(n)\(unit)"
    }
}

/// A pan that decides by itself whether to take a touch, so the page scroll gets every touch it
/// doesn't want: it fails when the finger lands outside `canBegin` (window points), or, when
/// `sidewaysOnly`, as soon as the finger moves more up/down than sideways.
final class GatedPan: UIPanGestureRecognizer {
    var canBegin: (CGPoint) -> Bool = { _ in true }
    var sidewaysOnly = false
    private(set) var startInWindow: CGPoint = .zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let t = touches.first else { return }
        startInWindow = t.location(in: nil)
        if !canBegin(startInWindow) { state = .failed }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if sidewaysOnly, state == .possible, let t = touches.first {
            let p = t.location(in: nil)
            let dx = abs(p.x - startInWindow.x), dy = abs(p.y - startInWindow.y)
            if dy > dx, dy > 3 {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }
}

/// Sideways-only pan for sliders: reports the horizontal distance since it started.
struct HorizontalPan: UIGestureRecognizerRepresentable {
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> GatedPan {
        let r = GatedPan()
        r.sidewaysOnly = true
        return r
    }

    func handleUIGestureRecognizerAction(_ r: GatedPan, context: Context) {
        switch r.state {
        case .began, .changed: onChanged(r.translation(in: nil).x)
        case .ended, .cancelled, .failed: onEnded()
        default: break
        }
    }
}

/// A pan that only starts where `canBegin` says (on a knob or a point; window points), so drags
/// anywhere else scroll the page. Reports where it started and where the finger is, in window points.
struct PointPan: UIGestureRecognizerRepresentable {
    let canBegin: (CGPoint) -> Bool
    let onChanged: (CGPoint, CGPoint) -> Void
    let onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> GatedPan {
        let r = GatedPan()
        r.canBegin = canBegin
        return r
    }

    func updateUIGestureRecognizer(_ r: GatedPan, context: Context) {
        r.canBegin = canBegin
    }

    func handleUIGestureRecognizerAction(_ r: GatedPan, context: Context) {
        switch r.state {
        case .began, .changed: onChanged(r.startInWindow, r.location(in: nil))
        case .ended, .cancelled, .failed: onEnded()
        default: break
        }
    }
}

// MARK: - Choice

private struct ChoiceRow: View {
    let label: String
    let options: [Catalog.Option]
    let segmented: Bool
    let value: String
    let onChange: (String) -> Void

    private var fitsSegmented: Bool {
        segmented && options.count <= 3 && options.allSatisfy { $0.label.count <= 12 }
    }

    private var groups: [(name: String?, options: [Catalog.Option])] {
        var order: [String?] = []
        var map: [String: [Catalog.Option]] = [:]
        for o in options {
            let g = o.group ?? ""
            if map[g] == nil { order.append(o.group) }
            map[g, default: []].append(o)
        }
        return order.map { ($0, map[$0 ?? ""] ?? []) }
    }

    var body: some View {
        let binding = Binding(get: { value }, set: onChange)
        if fitsSegmented {
            VStack(alignment: .leading, spacing: 6) {
                if !label.isEmpty { Text(label).font(.subheadline) }
                Picker(label, selection: binding) {
                    ForEach(options) { Text($0.label).tag($0.id) }
                }
                .pickerStyle(.segmented)
            }
        } else {
            HStack {
                Text(label).font(.subheadline).lineLimit(2)
                Spacer(minLength: 8)
                Menu {
                    Picker(label, selection: binding) {
                        ForEach(groups, id: \.name) { g in
                            if let name = g.name {
                                Section(name) { ForEach(g.options) { Text($0.label).tag($0.id) } }
                            } else {
                                ForEach(g.options) { Text($0.label).tag($0.id) }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(options.first { $0.id == value }?.label ?? value).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color(white: 0.85))
                }
            }
        }
    }
}

// MARK: - Text

private struct TextParam: View {
    let label: String
    let value: String
    let onChange: (String) -> Void
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline)
            TextField(label, text: $text)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: text) { _, v in if v != value { onChange(v) } }
        }
        .onAppear { text = value }
        .onChange(of: value) { _, v in if v != text { text = v } }
    }
}

// MARK: - Textures (Image Overlay)

private struct TextureRow: View {
    let label: String
    let value: JSONValue?
    let onPick: (String, String) -> Void
    @State private var picking = false

    private var currentID: String { value?["id"]?.string ?? "" }
    private var currentName: String { value?["name"]?.string ?? "Texture" }

    var body: some View {
        Button { picking = true } label: {
            HStack(spacing: 10) {
                TextureThumb(id: currentID).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.subheadline)
                    Text(currentName).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $picking) {
            TexturePicker(current: currentID) { id, name in
                onPick(id, name)
                picking = false
            }
            .presentationDetents([.medium, .large])
        }
    }
}

/// A texture's thumbnail from the app bundle (`textures/thumbs/…`).
private struct TextureThumb: View {
    let id: String

    private var image: UIImage? {
        let item = EngineService.shared.textures.flatMap(\.items).first { "tex:\($0.id)" == id || $0.id == id }
        guard let item, let base = Bundle.main.resourceURL else { return nil }
        return UIImage(contentsOfFile: base.appendingPathComponent("textures").appendingPathComponent(item.thumb).path)
    }

    var body: some View {
        Color(white: 0.15)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipShape(.rect(cornerRadius: 6))
    }
}

private struct TexturePicker: View {
    let current: String
    let onPick: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    private let columns = [GridItem(.adaptive(minimum: 80), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(EngineService.shared.textures) { cat in
                        Text(cat.name).font(.subheadline.weight(.semibold))
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(cat.items) { item in
                                let id = "tex:\(item.id)"
                                Button { onPick(id, item.name) } label: {
                                    TextureThumb(id: id)
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white, lineWidth: id == current ? 2 : 0)
                                        }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(item.name)
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Textures")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
