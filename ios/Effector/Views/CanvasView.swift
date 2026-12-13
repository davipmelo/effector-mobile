import SwiftUI

/// Canvas tab: puts the edited photo on a canvas of another proportion (Instagram's first), with
/// a colour, gradient or blurred-photo background, padding, position, rounded corners and shadow.
struct CanvasPanel: View {
    let model: EditorModel
    @State private var engine = EngineService.shared

    private var doc: EditDocument { model.document }
    private var on: Bool { doc.canvasOn }
    private var spec: JSONValue { doc.canvas ?? EditDocument.defaultCanvas }

    private func number(_ key: String, _ def: Double) -> Double { spec[key]?.number ?? def }

    /// The engine's proportions, without Custom (the list covers the real cases).
    private var ratios: [Catalog.CanvasRatio] {
        (engine.catalog?.canvasRatios ?? []).filter { $0.id != "custom" }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: Binding(get: { on }, set: { v in model.edit { $0.setCanvas("enabled", .bool(v)) } })) {
                    Text("Canvas").font(.subheadline.weight(.semibold))
                }
                .tint(.green)
                .padding(.horizontal)
                if on {
                    ratioChips
                    background.padding(.horizontal)
                    sliders.padding(.horizontal)
                } else {
                    Text("Places the photo on a canvas of another proportion, with a border — for example a landscape photo in a 4:5 post, without cropping it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
            }
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
    }

    private var ratioChips: some View {
        let current = spec["ratio"]?.string ?? "4:5"
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ratios) { r in
                        let sel = r.id == current
                        Button { model.edit { $0.setCanvas("ratio", .string(r.id)) } } label: {
                            Text(r.id)
                        }
                        .font(.caption.weight(sel ? .semibold : .regular))
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .background(sel ? Color.white : Color(white: 0.18), in: .capsule)
                        .foregroundStyle(sel ? Color.black : Color.white)
                        .lineLimit(1)
                        .accessibilityLabel(r.label)
                        .accessibilityAddTraits(sel ? .isSelected : [])
                        .id(r.id)
                    }
                }
                .padding(.horizontal)
            }
            .onAppear { proxy.scrollTo(current, anchor: .center) }
        }
    }

    private var background: some View {
        let fill = spec["fill"]?.string ?? "color"
        return VStack(alignment: .leading, spacing: 12) {
            Picker("Background", selection: Binding(get: { fill }, set: { v in model.edit { $0.setCanvas("fill", .string(v)) } })) {
                Text("Color").tag("color")
                Text("Gradient").tag("gradient")
                Text("Blur").tag("blur")
            }
            .pickerStyle(.segmented)
            switch fill {
            case "gradient":
                HStack(spacing: 16) {
                    colorPicker("Top", key: "color")
                    colorPicker("Bottom", key: "color2")
                }
            case "blur":
                slider("Blur", key: "blur", min: 0, max: 100, def: 60)
            default:
                colorPicker("Color", key: "color")
            }
        }
    }

    private func colorPicker(_ label: String, key: String) -> some View {
        ColorPicker(selection: Binding(get: { (RGBA(spec[key]) ?? RGBA(r: 1, g: 1, b: 1)).color },
                                       set: { c in model.editLive(key: "canvas.\(key)") { $0.setCanvas(key, RGBA(c).json) } }),
                    supportsOpacity: false) {
            Text(label).font(.subheadline)
        }
    }

    private var sliders: some View {
        VStack(spacing: 8) {
            slider("Padding", key: "padding", min: 0, max: 25, def: 4, unit: "%")
            slider("Position X", key: "offsetX", min: -100, max: 100, def: 0)
            slider("Position Y", key: "offsetY", min: -100, max: 100, def: 0)
            slider("Corner Radius", key: "radius", min: 0, max: 100, def: 0, unit: "%")
            slider("Shadow", key: "shadow", min: 0, max: 100, def: 0, unit: "%")
            Text("Tip: drag the photo to move it on the canvas.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func slider(_ label: String, key: String, min: Double, max: Double, def: Double, unit: String = "") -> some View {
        ParamSlider(label: label, value: number(key, def), min: min, max: max, def: def, step: 1, unit: unit, curve: 1) { v, live in
            if live {
                model.editLive(key: "canvas.\(key)") { $0.setCanvas(key, .number(v)) }
            } else {
                model.edit { $0.setCanvas(key, .number(v)) }
            }
        } onEnd: { model.endLive() }
    }
}

/// Over the preview in the Canvas tab: drag the photo to move it on the canvas (Position X/Y,
/// one undo step per drag); a tap still hides the menus.
struct CanvasDragLayer: View {
    let model: EditorModel
    let onTap: () -> Void
    @State private var start: (x: Double, y: Double)?

    var body: some View {
        GeometryReader { g in
            Color.clear
                .contentShape(.rect)
                .gesture(drag(in: g.size))
                .onTapGesture(perform: onTap)
        }
        .accessibilityHidden(true)
    }

    private func drag(in area: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                guard let p = model.preview, model.document.canvasOn else { return }
                let c = model.document.canvas
                if start == nil { start = (c?["offsetX"]?.number ?? 0, c?["offsetY"]?.number ?? 0) }
                guard let start else { return }
                // the photo is drawn fitted in the area; it moves within the canvas's free space
                let s = min(area.width / CGFloat(p.width), area.height / CGFloat(p.height))
                let freeX = (CGFloat(p.width) - CGFloat(p.originalWidth)) / 2 * s
                let freeY = (CGFloat(p.height) - CGFloat(p.originalHeight)) / 2 * s
                let x = freeX > 1 ? clamp(start.x + v.translation.width / freeX * 100) : start.x
                let y = freeY > 1 ? clamp(start.y + v.translation.height / freeY * 100) : start.y
                model.editLive(key: "canvas.offset") {
                    $0.setCanvas("offsetX", .number(x.rounded()))
                    $0.setCanvas("offsetY", .number(y.rounded()))
                }
            }
            .onEnded { _ in
                start = nil
                model.endLive()
            }
    }

    private func clamp(_ v: Double) -> Double { min(max(v, -100), 100) }
}
