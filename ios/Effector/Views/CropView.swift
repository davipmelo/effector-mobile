import SwiftUI

/// A crop proportion. `ratio` is width ÷ height in pixels; nil is Free, `original` the photo's own.
struct CropAspect: Identifiable, Equatable {
    let id: String
    let label: String
    let ratio: Double?
    var original = false

    static let free = CropAspect(id: "free", label: "Free", ratio: nil)

    /// Original and Free, Instagram's (feed, square, story, landscape), then the rest. One
    /// orientation each: Turn gives the other (4:5 → 5:4).
    static let all: [CropAspect] = [
        CropAspect(id: "original", label: "Original", ratio: nil, original: true),
        free,
        CropAspect(id: "4:5", label: "4:5", ratio: 4.0 / 5),
        CropAspect(id: "1:1", label: "1:1", ratio: 1),
        CropAspect(id: "9:16", label: "9:16", ratio: 9.0 / 16),
        CropAspect(id: "1.91", label: "1.91:1", ratio: 1.91),
        CropAspect(id: "3:2", label: "3:2", ratio: 3.0 / 2),
        CropAspect(id: "4:3", label: "4:3", ratio: 4.0 / 3),
        CropAspect(id: "16:9", label: "16:9", ratio: 16.0 / 9),
        CropAspect(id: "1.85", label: "1.85:1", ratio: 1.85),
        CropAspect(id: "2:1", label: "2:1", ratio: 2),
        CropAspect(id: "2.35", label: "2.35:1", ratio: 2.35),
        CropAspect(id: "2.7", label: "2.7:1", ratio: 2.7),
    ]

    func ratio(photo: CGSize) -> Double? { original ? photo.width / photo.height : ratio }

    /// The proportion that matches this crop (Free when none does, or when the photo isn't cropped).
    static func matching(_ crop: CGRect, photo: CGSize) -> (CropAspect, flipped: Bool) {
        guard crop != EditDocument.fullCrop, photo.width > 0, photo.height > 0 else { return (.free, false) }
        let r = crop.width * photo.width / (crop.height * photo.height)
        for a in all {
            guard let ar = a.ratio(photo: photo) else { continue }
            if abs(ar - r) / r < 0.005 { return (a, false) }
            if abs(1 / ar - r) / r < 0.005, ar != 1 { return (a, true) }
        }
        return (.free, false)
    }
}

enum CropMath {
    /// The largest rect of pixel ratio `r` inside the photo, centred on `center` (moved in when it
    /// would leave the photo).
    static func fit(ratio r: Double, photo: CGSize, center: CGPoint) -> CGRect {
        // normalised height for a normalised width w: h = w · W / (H · r)
        let k = photo.width / (photo.height * r)
        var w = 1.0, h = k
        if h > 1 { h = 1; w = 1 / k }
        let x = min(max(center.x - w / 2, 0), 1 - w)
        let y = min(max(center.y - h / 2, 0), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

// MARK: - The frame on the photo

/// The crop frame over the whole photo: drag a corner or a side to resize, inside to move.
/// The thirds grid shows while dragging. Each drag is one undo step.
struct CropOverlay: View {
    let model: EditorModel
    /// Where the photo is drawn, in this view's coordinates.
    let image: CGRect
    /// Pixel ratio to keep (nil: free).
    let ratio: Double?

    private enum Grab: Equatable { case move, corner(Int, Int), side(Int, Int) }

    @State private var draft: CGRect?
    @State private var grab: Grab?
    @State private var start: CGRect = .zero

    private var crop: CGRect { draft ?? model.document.crop }
    private var photo: CGSize { model.fullSize }

    /// The crop in view coordinates.
    private var frame: CGRect {
        CGRect(x: image.minX + crop.minX * image.width, y: image.minY + crop.minY * image.height,
               width: crop.width * image.width, height: crop.height * image.height)
    }

    var body: some View {
        let f = frame
        ZStack(alignment: .topLeading) {
            // the part that goes away, dimmed
            Path { p in
                p.addRect(image)
                p.addRect(f)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            Rectangle()
                .stroke(Color.white.opacity(0.9), lineWidth: 1)
                .frame(width: f.width, height: f.height)
                .offset(x: f.minX, y: f.minY)
            if grab != nil { grid(f) }
            handles(f)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .gesture(drag)
        .accessibilityElement()
        .accessibilityLabel("Crop frame")
        .accessibilityValue(sizeText)
    }

    private var sizeText: String {
        "\(Int((crop.width * photo.width).rounded())) by \(Int((crop.height * photo.height).rounded())) pixels"
    }

    private func grid(_ f: CGRect) -> some View {
        Path { p in
            for i in 1...2 {
                let x = f.minX + f.width * CGFloat(i) / 3
                let y = f.minY + f.height * CGFloat(i) / 3
                p.move(to: CGPoint(x: x, y: f.minY)); p.addLine(to: CGPoint(x: x, y: f.maxY))
                p.move(to: CGPoint(x: f.minX, y: y)); p.addLine(to: CGPoint(x: f.maxX, y: y))
            }
        }
        .stroke(Color.white.opacity(0.5), lineWidth: 0.5)
    }

    /// L-shaped corners and short bars in the middle of each side.
    private func handles(_ f: CGRect) -> some View {
        Path { p in
            let l: CGFloat = 20
            for (cx, cy) in [(f.minX, f.minY), (f.maxX, f.minY), (f.minX, f.maxY), (f.maxX, f.maxY)] {
                let dx: CGFloat = cx == f.minX ? 1 : -1, dy: CGFloat = cy == f.minY ? 1 : -1
                p.move(to: CGPoint(x: cx, y: cy + dy * l))
                p.addLine(to: CGPoint(x: cx, y: cy))
                p.addLine(to: CGPoint(x: cx + dx * l, y: cy))
            }
            let s: CGFloat = 10
            if f.width > 70 {
                p.move(to: CGPoint(x: f.midX - s, y: f.minY)); p.addLine(to: CGPoint(x: f.midX + s, y: f.minY))
                p.move(to: CGPoint(x: f.midX - s, y: f.maxY)); p.addLine(to: CGPoint(x: f.midX + s, y: f.maxY))
            }
            if f.height > 70 {
                p.move(to: CGPoint(x: f.minX, y: f.midY - s)); p.addLine(to: CGPoint(x: f.minX, y: f.midY + s))
                p.move(to: CGPoint(x: f.maxX, y: f.midY - s)); p.addLine(to: CGPoint(x: f.maxX, y: f.midY + s))
            }
        }
        .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .square))
    }

    // MARK: Dragging

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if grab == nil {
                    guard let g = hit(v.startLocation) else { return }
                    grab = g
                    start = model.document.crop
                }
                guard let grab else { return }
                let d = CGSize(width: v.translation.width / image.width, height: v.translation.height / image.height)
                draft = resized(grab, by: d)
            }
            .onEnded { _ in
                if let draft, draft != model.document.crop {
                    model.edit { $0.crop = draft }
                }
                draft = nil
                grab = nil
            }
    }

    /// What a touch at `p` grabs: a corner, then a side (within reach of a finger), then inside.
    private func hit(_ p: CGPoint) -> Grab? {
        let f = frame
        let reach: CGFloat = 30
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < reach }
        let ix = near(p.x, f.minX) ? -1 : near(p.x, f.maxX) ? 1 : 0
        let iy = near(p.y, f.minY) ? -1 : near(p.y, f.maxY) ? 1 : 0
        let insideX = p.x > f.minX - reach && p.x < f.maxX + reach
        let insideY = p.y > f.minY - reach && p.y < f.maxY + reach
        guard insideX, insideY else { return nil }
        if ix != 0, iy != 0 { return .corner(ix, iy) }
        if ix != 0 { return .side(ix, 0) }
        if iy != 0 { return .side(0, iy) }
        return f.contains(p) ? .move : nil
    }

    /// Smallest crop side: about 60 points on screen.
    private var minW: CGFloat { min(0.5, 60 / max(image.width, 1)) }
    private var minH: CGFloat { min(0.5, 60 / max(image.height, 1)) }

    private func resized(_ g: Grab, by d: CGSize) -> CGRect {
        let s = start
        switch g {
        case .move:
            return CGRect(x: min(max(s.minX + d.width, 0), 1 - s.width),
                          y: min(max(s.minY + d.height, 0), 1 - s.height),
                          width: s.width, height: s.height)
        case .corner(let ix, let iy):
            // the opposite corner stays put
            let ax = ix < 0 ? s.maxX : s.minX, ay = iy < 0 ? s.maxY : s.minY
            let maxW = ix < 0 ? ax : 1 - ax, maxH = iy < 0 ? ay : 1 - ay
            var w = s.width + CGFloat(ix) * d.width
            var h = s.height + CGFloat(iy) * d.height
            if let r = ratio {
                let k = photo.width / (photo.height * r)   // h = w · k
                w = max(w, h / k)                           // follow the finger that moved most
                w = min(max(w, minW, minH / k), maxW, maxH / k)
                h = w * k
            } else {
                w = min(max(w, minW), maxW)
                h = min(max(h, minH), maxH)
            }
            return CGRect(x: ix < 0 ? ax - w : ax, y: iy < 0 ? ay - h : ay, width: w, height: h)
        case .side(let ix, let iy):
            var r = s
            if ix != 0 {
                let ax = ix < 0 ? s.maxX : s.minX
                let maxW = ix < 0 ? ax : 1 - ax
                var w = min(max(s.width + CGFloat(ix) * d.width, minW), maxW)
                if let ratio {
                    // the height follows, around the same middle
                    let k = photo.width / (photo.height * ratio)
                    let maxH = 2 * min(s.midY, 1 - s.midY)
                    w = min(max(w, minH / k), maxH / k)
                    r.size.height = w * k
                    r.origin.y = s.midY - r.height / 2
                }
                r.size.width = w
                r.origin.x = ix < 0 ? ax - w : ax
            } else {
                let ay = iy < 0 ? s.maxY : s.minY
                let maxH = iy < 0 ? ay : 1 - ay
                var h = min(max(s.height + CGFloat(iy) * d.height, minH), maxH)
                if let ratio {
                    let k = photo.width / (photo.height * ratio)
                    let maxW = 2 * min(s.midX, 1 - s.midX)
                    h = min(max(h, minW * k), maxW * k)
                    r.size.width = h / k
                    r.origin.x = s.midX - r.width / 2
                }
                r.size.height = h
                r.origin.y = iy < 0 ? ay - h : ay
            }
            return r
        }
    }
}

// MARK: - The panel

/// Crop tab: the proportions (Instagram first), turn the proportion and Reset.
struct CropPanel: View {
    let model: EditorModel
    @Binding var aspect: CropAspect
    /// The proportion turned (portrait ↔ landscape).
    @Binding var flipped: Bool

    private var photo: CGSize { model.fullSize }
    private var crop: CGRect { model.document.crop }

    /// The pixel ratio kept while dragging (nil: free).
    static func ratio(_ a: CropAspect, flipped: Bool, photo: CGSize) -> Double? {
        guard let r = a.ratio(photo: photo) else { return nil }
        return flipped ? 1 / r : r
    }

    var body: some View {
        VStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CropAspect.all) { a in
                            let on = a == aspect
                            Button { choose(a) } label: {
                                Text(label(a, on: on))
                            }
                            .font(.caption.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 11).padding(.vertical, 5)
                            .background(on ? Color.white : Color(white: 0.18), in: .capsule)
                            .foregroundStyle(on ? Color.black : Color.white)
                            .lineLimit(1)
                            .accessibilityAddTraits(on ? .isSelected : [])
                            .id(a.id)
                        }
                    }
                    .padding(.horizontal)
                }
                .onAppear { proxy.scrollTo(aspect.id, anchor: .center) }
            }
            HStack(spacing: 12) {
                Button { flip() } label: {
                    Label("Turn", systemImage: "rectangle.portrait.rotate")
                }
                .disabled(!canFlip)
                Spacer(minLength: 4)
                Text(sizeText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Button("Reset") { reset() }
                    .disabled(crop == EditDocument.fullCrop && aspect == .free)
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
            .padding(.horizontal)
        }
        .padding(.vertical, 12)
        .sensoryFeedback(.selection, trigger: aspect.id)
    }

    /// "Feed 4:5" turned shows "Feed 5:4".
    private func label(_ a: CropAspect, on: Bool) -> String {
        guard on, flipped, a.ratio != nil, a.ratio != 1 else { return a.label }
        return a.label.replacingOccurrences(of: #"(\d+(?:\.\d+)?):(\d+(?:\.\d+)?)"#, with: "$2:$1", options: .regularExpression)
    }

    private var sizeText: String {
        guard photo.width > 0 else { return "" }
        return "\(Int((crop.width * photo.width).rounded())) × \(Int((crop.height * photo.height).rounded()))"
    }

    private var canFlip: Bool {
        guard let r = Self.ratio(aspect, flipped: flipped, photo: photo) else { return false }
        return abs(r - 1) > 0.001
    }

    private func choose(_ a: CropAspect) {
        aspect = a
        flipped = false
        apply()
    }

    private func flip() {
        flipped.toggle()
        apply()
    }

    /// The largest crop of the chosen proportion, around the current crop's middle.
    private func apply() {
        guard let r = Self.ratio(aspect, flipped: flipped, photo: photo), photo.width > 0 else { return }
        let c = crop
        let new = CropMath.fit(ratio: r, photo: photo, center: CGPoint(x: c.midX, y: c.midY))
        model.edit { $0.crop = new }
    }

    private func reset() {
        aspect = .free
        flipped = false
        model.edit { $0.crop = EditDocument.fullCrop }
    }
}
