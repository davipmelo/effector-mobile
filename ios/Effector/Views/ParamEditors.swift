import SwiftUI

// MARK: - Curves

/// Square curve editor (RGB / R / G / B): drag a point to move it, touch an empty spot to add one,
/// double tap a point to remove it. The ends stay at the left and right edges.
struct CurvesEditor: View {
    let value: JSONValue?
    /// (new curve set, is part of a drag)
    let onChange: (JSONValue, Bool) -> Void
    let onEnd: () -> Void
    @State private var channel = "master"
    @State private var dragging: Int?
    /// Where the square is on screen (the pan reports window points).
    @State private var origin: CGPoint = .zero

    private static let channels: [(id: String, label: String, color: Color)] = [
        ("master", "RGB", .white), ("red", "R", .red), ("green", "G", .green), ("blue", "B", .blue),
    ]

    private func points(_ ch: String) -> [CGPoint] {
        let pts = (value?[ch]?.array ?? []).compactMap { p -> CGPoint? in
            guard let x = p["x"]?.number, let y = p["y"]?.number else { return nil }
            return CGPoint(x: x, y: y)
        }
        return pts.count >= 2 ? pts.sorted { $0.x < $1.x } : [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)]
    }

    private func encoded(_ ch: String, _ pts: [CGPoint]) -> JSONValue {
        var set = value ?? .object([:])
        for c in Self.channels.map(\.id) where set[c] == nil {
            set[c] = .array([.object(["x": .number(0), "y": .number(0)]), .object(["x": .number(1), "y": .number(1)])])
        }
        set[ch] = .array(pts.map { .object(["x": .number($0.x), "y": .number($0.y)]) })
        return set
    }

    var body: some View {
        VStack(spacing: 10) {
            Picker("Channel", selection: $channel) {
                ForEach(Self.channels, id: \.id) { Text($0.label).tag($0.id) }
            }
            .pickerStyle(.segmented)
            GeometryReader { geo in
                let size = geo.size
                let pts = points(channel)
                let color = Self.channels.first { $0.id == channel }?.color ?? .white
                ZStack {
                    Canvas { ctx, full in
                        // the square sits a few points in, so the end points aren't cut at the corners
                        ctx.translateBy(x: Self.pad, y: Self.pad)
                        let sz = CGSize(width: full.width - 2 * Self.pad, height: full.height - 2 * Self.pad)
                        // grid in quarters
                        var grid = Path()
                        for i in 1..<4 {
                            let t = CGFloat(i) / 4
                            grid.move(to: CGPoint(x: t * sz.width, y: 0)); grid.addLine(to: CGPoint(x: t * sz.width, y: sz.height))
                            grid.move(to: CGPoint(x: 0, y: t * sz.height)); grid.addLine(to: CGPoint(x: sz.width, y: t * sz.height))
                        }
                        ctx.stroke(grid, with: .color(Color(white: 0.25)), lineWidth: 0.5)
                        var diag = Path()
                        diag.move(to: CGPoint(x: 0, y: sz.height)); diag.addLine(to: CGPoint(x: sz.width, y: 0))
                        ctx.stroke(diag, with: .color(Color(white: 0.3)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        // the curve
                        var curve = Path()
                        let n = 96
                        for i in 0...n {
                            let x = Double(i) / Double(n)
                            let y = Self.evaluate(pts, x)
                            let p = CGPoint(x: x * sz.width, y: (1 - y) * sz.height)
                            if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                        }
                        ctx.stroke(curve, with: .color(color), lineWidth: 2)
                        for p in pts {
                            let c = CGPoint(x: p.x * sz.width, y: (1 - p.y) * sz.height)
                            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(color))
                            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(.black), lineWidth: 1)
                        }
                    }
                    .background(Color(white: 0.11))
                    .clipShape(.rect(cornerRadius: 6))
                }
                .contentShape(.rect)
                .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
                .gesture(PointPan(canBegin: { nearest(to: local($0), size: size) != nil }) { start, loc in
                    drag(start: local(start), to: local(loc), size: size)
                } onEnded: {
                    dragging = nil
                    onEnd()
                })
                .onTapGesture(count: 2) { loc in removePoint(near: loc, size: size) }
                .onTapGesture { loc in addPoint(at: loc, size: size) }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 300)
            .frame(maxWidth: .infinity)
            Text("Tap to add a point · drag a point to move it · double tap it to remove")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func unit(_ loc: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: min(max((loc.x - Self.pad) / (size.width - 2 * Self.pad), 0), 1),
                y: min(max(1 - (loc.y - Self.pad) / (size.height - 2 * Self.pad), 0), 1))
    }

    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }

    /// Margin around the curve square.
    private static let pad: CGFloat = 8

    /// A curve point (0…1) in the view's points.
    private func viewPoint(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: Self.pad + p.x * (size.width - 2 * Self.pad), y: Self.pad + (1 - p.y) * (size.height - 2 * Self.pad))
    }

    /// The point under the finger (within 30 pt), if any.
    private func nearest(to loc: CGPoint, size: CGSize) -> Int? {
        let pts = points(channel)
        func dist(_ p: CGPoint) -> CGFloat {
            let v = viewPoint(p, size)
            return hypot(v.x - loc.x, v.y - loc.y)
        }
        let hit = pts.enumerated().min { dist($0.element) < dist($1.element) }
        guard let hit, dist(hit.element) < 30 else { return nil }
        return hit.offset
    }

    /// A tap away from the points adds one there.
    private func addPoint(at loc: CGPoint, size: CGSize) {
        guard nearest(to: loc, size: size) == nil else { return }
        var pts = points(channel)
        let u = unit(loc, size)
        let idx = pts.firstIndex { $0.x > u.x } ?? pts.count
        guard idx > 0, idx < pts.count,
              u.x - pts[idx - 1].x > 0.02, pts[idx].x - u.x > 0.02 else { return }
        pts.insert(u, at: idx)
        onChange(encoded(channel, pts), false)
    }

    private func drag(start: CGPoint, to loc: CGPoint, size: CGSize) {
        var pts = points(channel)
        let u = unit(loc, size)
        if dragging == nil {
            dragging = nearest(to: start, size: size)
        }
        guard let i = dragging, i < pts.count else { return }
        var p = u
        if i == 0 { p.x = 0 } else if i == pts.count - 1 { p.x = 1 } else {
            p.x = min(max(p.x, pts[i - 1].x + 0.01), pts[i + 1].x - 0.01)
        }
        pts[i] = p
        onChange(encoded(channel, pts), true)
    }

    private func removePoint(near loc: CGPoint, size: CGSize) {
        var pts = points(channel)
        let u = unit(loc, size)
        guard let hit = pts.enumerated().dropFirst().dropLast().min(by: { hypot($0.element.x - u.x, $0.element.y - u.y) < hypot($1.element.x - u.x, $1.element.y - u.y) }),
              hypot((hit.element.x - u.x) * size.width, (hit.element.y - u.y) * size.height) < 24 else { return }
        pts.remove(at: hit.offset)
        onChange(encoded(channel, pts), false)
    }

    /// Smooth curve through the points (monotone cubic, so it never overshoots), for drawing.
    static func evaluate(_ pts: [CGPoint], _ x: Double) -> Double {
        guard pts.count >= 2 else { return x }
        if x <= pts[0].x { return pts[0].y }
        if x >= pts[pts.count - 1].x { return pts[pts.count - 1].y }
        let n = pts.count
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { d[i] = (pts[i + 1].y - pts[i].y) / max(pts[i + 1].x - pts[i].x, 1e-9) }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]
        m[n - 1] = d[n - 2]
        for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 }
        for i in 0..<(n - 1) where d[i] == 0 { m[i] = 0; m[i + 1] = 0 }
        let k = (pts.firstIndex { $0.x > x } ?? n - 1) - 1
        let h = pts[k + 1].x - pts[k].x
        let t = (x - pts[k].x) / h
        let t2 = t * t, t3 = t2 * t
        let y = (2 * t3 - 3 * t2 + 1) * pts[k].y + (t3 - 2 * t2 + t) * h * m[k] + (-2 * t3 + 3 * t2) * pts[k + 1].y + (t3 - t2) * h * m[k + 1]
        return min(max(y, 0), 1)
    }
}

// MARK: - Gradient

/// A gradient bar with its colour stops: tap a stop to pick it, drag it sideways, change its colour;
/// + adds a stop, the bin removes the picked one (at least two stay).
struct GradientEditor: View {
    let label: String
    let value: JSONValue
    let onChange: (JSONValue, Bool) -> Void
    let onEnd: () -> Void
    @State private var selected = 0

    private struct Stop { var id: String; var position: Double; var color: RGBA }

    private var stops: [Stop] {
        (value["stops"]?.array ?? []).compactMap { s in
            guard let p = s["position"]?.number, let c = RGBA(s["color"]) else { return nil }
            return Stop(id: s["id"]?.string ?? UUID().uuidString.lowercased(), position: p, color: c)
        }
    }

    private func encoded(_ list: [Stop]) -> JSONValue {
        var v = value
        v["stops"] = .array(list.sorted { $0.position < $1.position }.map {
            .object(["id": .string($0.id), "position": .number($0.position), "color": $0.color.json])
        })
        return v
    }

    var body: some View {
        let list = stops.sorted { $0.position < $1.position }
        let sel = min(selected, max(list.count - 1, 0))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                Button { add(list) } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add color stop")
                Button { remove(list, sel) } label: { Image(systemName: "trash") }
                    .disabled(list.count <= 2)
                    .accessibilityLabel("Remove color stop")
            }
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .topLeading) {
                    LinearGradient(stops: list.map { .init(color: $0.color.color, location: $0.position) }, startPoint: .leading, endPoint: .trailing)
                        .frame(height: 28)
                        .clipShape(.rect(cornerRadius: 6))
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                        Circle()
                            .fill(s.color.color)
                            .stroke(i == sel ? Color.white : Color(white: 0.4), lineWidth: i == sel ? 3 : 1.5)
                            .frame(width: 22, height: 22)
                            .position(x: s.position * w, y: 46)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { g in
                                        selected = i
                                        guard abs(g.translation.width) > 2 else { return }
                                        var l = list
                                        l[i].position = min(max(g.location.x / w, 0), 1)
                                        onChange(encoded(l), true)
                                    }
                                    .onEnded { _ in onEnd() }
                            )
                            .accessibilityLabel("Color stop \(i + 1)")
                    }
                }
            }
            .frame(height: 60)
            .padding(.horizontal, 11)
            if list.indices.contains(sel) {
                ColorPicker("Stop Color", selection: Binding(get: { list[sel].color.color }, set: { c in
                    var l = list
                    l[sel].color = RGBA(c)
                    onChange(encoded(l), true)
                }), supportsOpacity: false)
                .font(.subheadline)
            }
        }
    }

    private func add(_ list: [Stop]) {
        guard list.count >= 2 else { return }
        // in the middle of the widest gap
        var best = 0
        for i in 0..<(list.count - 1) where list[i + 1].position - list[i].position > list[best + 1].position - list[best].position { best = i }
        let a = list[best], b = list[best + 1]
        let mid = Stop(id: UUID().uuidString.lowercased(), position: (a.position + b.position) / 2,
                       color: RGBA(r: (a.color.r + b.color.r) / 2, g: (a.color.g + b.color.g) / 2, b: (a.color.b + b.color.b) / 2))
        var l = list
        l.insert(mid, at: best + 1)
        selected = best + 1
        onChange(encoded(l), false)
    }

    private func remove(_ list: [Stop], _ i: Int) {
        guard list.count > 2, list.indices.contains(i) else { return }
        var l = list
        l.remove(at: i)
        selected = max(0, i - 1)
        onChange(encoded(l), false)
    }
}

// MARK: - Palette

/// The palette's colours in a row; tap one to change it, + / − add or remove the last.
struct PaletteEditor: View {
    let label: String
    let value: JSONValue
    let onChange: (JSONValue, Bool) -> Void

    private var colors: [RGBA] { (value["colors"]?.array ?? []).compactMap { RGBA($0) } }

    private func encoded(_ list: [RGBA]) -> JSONValue {
        var v = value
        v["colors"] = .array(list.map(\.json))
        return v
    }

    var body: some View {
        let list = colors
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                Button {
                    onChange(encoded(list + [list.last ?? RGBA(r: 1, g: 1, b: 1)]), false)
                } label: { Image(systemName: "plus") }
                    .disabled(list.count >= 16)
                    .accessibilityLabel("Add color")
                Button {
                    onChange(encoded(Array(list.dropLast())), false)
                } label: { Image(systemName: "minus") }
                    .disabled(list.count <= 2)
                    .accessibilityLabel("Remove last color")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(list.enumerated()), id: \.offset) { i, c in
                        ColorPicker("Color \(i + 1)", selection: Binding(get: { c.color }, set: { n in
                            var l = list
                            l[i] = RGBA(n)
                            onChange(encoded(l), true)
                        }), supportsOpacity: false)
                        .labelsHidden()
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

// MARK: - Colour wheel

/// `{prefix}Hue` / `{prefix}Sat` as a wheel: the angle is the hue, the distance from the centre
/// the strength. Double tap to reset.
struct WheelParam: View {
    let model: EditorModel
    let layer: Layer
    let prefix: String
    let size: CGFloat

    var body: some View {
        let (hk, sk) = ("\(prefix)Hue", "\(prefix)Sat")
        let hue = layer.value(hk)?.paramNumber ?? 0
        let sat = layer.value(sk)?.paramNumber ?? 0
        VStack(spacing: 4) {
            ColorWheel(hue: hue, sat: sat, size: size) { h, s, live in
                let id = layer.id
                let change: (inout EditDocument) -> Void = { d in
                    d.updateLayer(id: id) {
                        $0.setValue(hk, .param("number", .number(h)))
                        $0.setValue(sk, .param("number", .number(s)))
                    }
                }
                if live { model.editLive(key: "\(id).\(prefix)-wheel", change) } else { model.edit(change) }
            } onEnd: { model.endLive() }
            Text(sat < 0.5 ? "—" : "\(Int(hue.rounded()))°  ·  \(Int(sat.rounded()))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

struct ColorWheel: View {
    let hue: Double
    let sat: Double
    let size: CGFloat
    let onChange: (Double, Double, Bool) -> Void
    let onEnd: () -> Void
    /// Where the wheel is on screen (the pan reports window points).
    @State private var origin: CGPoint = .zero

    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }

    var body: some View {
        let r = size / 2 - 3
        Canvas { ctx, sz in
            let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
            let (rings, segs) = (7, 72)
            for i in 0..<rings {
                for j in 0..<segs {
                    let a0 = Double(j) / Double(segs) * 2 * .pi, a1 = Double(j + 1) / Double(segs) * 2 * .pi
                    let r0 = Double(i) / Double(rings) * r, r1 = Double(i + 1) / Double(rings) * r
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + cos(a0) * r0, y: c.y - sin(a0) * r0))
                    p.addLine(to: CGPoint(x: c.x + cos(a0) * r1, y: c.y - sin(a0) * r1))
                    p.addLine(to: CGPoint(x: c.x + cos(a1) * r1, y: c.y - sin(a1) * r1))
                    p.addLine(to: CGPoint(x: c.x + cos(a1) * r0, y: c.y - sin(a1) * r0))
                    p.closeSubpath()
                    let t = (Double(i) + 0.5) / Double(rings)
                    let col = Self.oklch(l: 0.7, c: 0.14 * t, h: (a0 + a1) / 2 * 180 / .pi)
                    ctx.fill(p, with: .color(col))
                    ctx.stroke(p, with: .color(col), lineWidth: 0.6)
                }
            }
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(Color(white: 0.35)), lineWidth: 1)
            // the handle
            let a = hue * .pi / 180, d = min(sat / 100, 1) * r
            let h = CGPoint(x: c.x + cos(a) * d, y: c.y - sin(a) * d)
            ctx.fill(Path(ellipseIn: CGRect(x: h.x - 7, y: h.y - 7, width: 14, height: 14)), with: .color(.white))
            ctx.stroke(Path(ellipseIn: CGRect(x: h.x - 7, y: h.y - 7, width: 14, height: 14)), with: .color(.black), lineWidth: 1.5)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        // only a drag that starts on the knob moves it (others scroll the page); a tap puts it there
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
        .gesture(PointPan(canBegin: { p in
            let l = local(p)
            return hypot(l.x - knob.x, l.y - knob.y) < 32
        }) { _, loc in
            pick(local(loc), live: true)
        } onEnded: { onEnd() })
        .onTapGesture(count: 2) { onChange(0, 0, false) }
        .onTapGesture { pick($0, live: false) }
        .accessibilityElement()
        .accessibilityLabel("Color wheel")
        .accessibilityValue(sat < 0.5 ? "Off" : "Hue \(Int(hue)) degrees, strength \(Int(sat))")
    }

    private var radius: CGFloat { size / 2 - 3 }

    private var knob: CGPoint {
        let a = hue * .pi / 180, d = min(sat / 100, 1) * radius
        return CGPoint(x: size / 2 + cos(a) * d, y: size / 2 - sin(a) * d)
    }

    private func pick(_ loc: CGPoint, live: Bool) {
        let dx = loc.x - size / 2, dy = size / 2 - loc.y
        var deg = atan2(dy, dx) * 180 / .pi
        if deg < 0 { deg += 360 }
        let s = min(hypot(dx, dy) / radius, 1) * 100
        onChange(deg.rounded(), s.rounded(), live)
    }

    /// OKLCH → sRGB, the colour space the desktop wheel is drawn in.
    static func oklch(l: Double, c: Double, h: Double) -> Color {
        let hr = h * .pi / 180
        let a = c * cos(hr), b = c * sin(hr)
        let l_ = l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = l - 0.0894841775 * a - 1.2914855480 * b
        let (L, M, S) = (l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_)
        let r = 4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S
        let g = -1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S
        let bl = -0.0041960863 * L - 0.7034186147 * M + 1.7076147010 * S
        func enc(_ x: Double) -> Double {
            let v = min(max(x, 0), 1)
            return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        return Color(.sRGB, red: enc(r), green: enc(g), blue: enc(bl))
    }
}
