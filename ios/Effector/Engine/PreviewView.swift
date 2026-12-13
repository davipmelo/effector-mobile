import SwiftUI
import UIKit

/// Shows the engine's preview straight from the GPU (a `CAMetalLayer` drawn by the engine), with
/// pinch to zoom, drag to move, double tap to fit / zoom in, press-and-hold for the original and a
/// single tap for `onTap` (hiding the menus).
struct PreviewView: UIViewRepresentable {
    var session: PhotoSession?
    var info: PreviewInfo?
    /// Bumps whenever a new preview is ready on the GPU.
    var generation: Int
    @Binding var showingOriginal: Bool
    /// Room left around the photo, in points (the Crop tab's handles need it).
    var inset: CGFloat = 0
    /// Off while cropping: no zoom, tap or "before" (the crop frame takes the touches).
    var interactive = true
    var onTap: () -> Void = {}

    func makeUIView(context: Context) -> PreviewHostView {
        let v = PreviewHostView()
        v.onOriginalChange = { on in showingOriginal = on }
        v.onTap = onTap
        return v
    }

    func updateUIView(_ v: PreviewHostView, context: Context) {
        v.onOriginalChange = { on in showingOriginal = on }
        v.onTap = onTap
        if v.inset != inset || v.interactive != interactive {
            v.inset = inset
            v.interactive = interactive
            v.resetZoom()
            v.redraw()
        }
        let changedImage = v.session !== session
        v.session = session
        v.info = info
        if changedImage { v.resetZoom() }
        if v.generation != generation || changedImage {
            v.generation = generation
            v.redraw()
        }
    }

    static func dismantleUIView(_ v: PreviewHostView, coordinator: ()) { v.session = nil }
}

final class PreviewHostView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    var session: PhotoSession?
    var info: PreviewInfo?
    var generation = -1
    var onOriginalChange: ((Bool) -> Void)?
    var onTap: (() -> Void)?
    var inset: CGFloat = 0
    var interactive = true {
        didSet { for g in gestureRecognizers ?? [] { g.isEnabled = interactive } }
    }

    private var surface: PreviewSurface?
    private var zoom: CGFloat = 1
    private var pan: CGPoint = .zero
    private var showOriginal = false
    private let drawQueue = DispatchQueue(label: "effector.present", qos: .userInteractive)
    private var drawPending = false
    private let lock = NSLock()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch)))
        let drag = UIPanGestureRecognizer(target: self, action: #selector(drag))
        drag.maximumNumberOfTouches = 2
        addGestureRecognizer(drag)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap))
        double.numberOfTapsRequired = 2
        addGestureRecognizer(double)
        // a single tap waits until it can't be the start of a double tap
        let single = UITapGestureRecognizer(target: self, action: #selector(singleTap))
        single.require(toFail: double)
        addGestureRecognizer(single)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(hold))
        hold.minimumPressDuration = 0.2
        hold.allowableMovement = 12
        addGestureRecognizer(hold)
        for g in gestureRecognizers ?? [] { g.delegate = self }
        isAccessibilityElement = true
        accessibilityLabel = "Photo preview"
        accessibilityHint = "Touch and hold to see the original."
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = window?.screen.scale ?? traitCollection.displayScale
        metalLayer.contentsScale = scale
        let px = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard px.width >= 1, px.height >= 1 else { return }
        metalLayer.drawableSize = px
        let (w, h) = (UInt32(px.width), UInt32(px.height))
        drawQueue.async { [self] in
            if let s = surface {
                try? s.resize(width: w, height: h)
            } else {
                let ptr = UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))
                surface = try? PreviewSurface(layer: ptr, width: w, height: h)
            }
        }
        redraw()
    }

    func resetZoom() {
        zoom = 1
        pan = .zero
    }

    /// Where the image goes, in layer pixels.
    private func imageRect() -> CGRect? {
        guard let info else { return nil }
        let size = showOriginal ? CGSize(width: Int(info.originalWidth), height: Int(info.originalHeight))
                                : CGSize(width: Int(info.width), height: Int(info.height))
        guard size.width > 0, size.height > 0, bounds.width > 0 else { return nil }
        let scale = metalLayer.contentsScale
        let view = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let pad = inset * scale * 2
        let fit = min((view.width - pad) / size.width, (view.height - pad) / size.height)
        let s = fit * zoom
        let w = size.width * s, h = size.height * s
        return CGRect(x: (view.width - w) / 2 + pan.x * scale, y: (view.height - h) / 2 + pan.y * scale, width: w, height: h)
    }

    /// Draws the last preview (coalesced: a burst of gesture updates draws once).
    func redraw() {
        lock.lock()
        if drawPending { lock.unlock(); return }
        drawPending = true
        lock.unlock()
        let rect = imageRect()
        let original = showOriginal
        let session = self.session
        drawQueue.async { [self] in
            lock.withLock { drawPending = false }
            guard let surface else { return }
            let r = rect ?? .zero
            try? surface.draw(session: rect == nil ? nil : session, original: original,
                              rect: DrawRect(x: Float(r.minX), y: Float(r.minY), width: Float(r.width), height: Float(r.height)))
        }
    }

    private func clampPan() {
        guard let info, bounds.width > 0 else { return }
        let size = CGSize(width: Int(info.width), height: Int(info.height))
        let fit = min(bounds.width / size.width, bounds.height / size.height)
        let w = size.width * fit * zoom, h = size.height * fit * zoom
        let mx = max(0, (w - bounds.width) / 2), my = max(0, (h - bounds.height) / 2)
        pan.x = min(max(pan.x, -mx), mx)
        pan.y = min(max(pan.y, -my), my)
    }

    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        let old = zoom
        zoom = min(max(zoom * g.scale, 1), 8)
        // zoom around the fingers
        let c = g.location(in: self)
        let center = CGPoint(x: bounds.midX + pan.x, y: bounds.midY + pan.y)
        let k = zoom / old
        pan.x += (center.x - c.x) * (k - 1)
        pan.y += (center.y - c.y) * (k - 1)
        g.scale = 1
        clampPan()
        redraw()
    }

    @objc private func drag(_ g: UIPanGestureRecognizer) {
        guard zoom > 1 else { return }
        let t = g.translation(in: self)
        pan.x += t.x
        pan.y += t.y
        g.setTranslation(.zero, in: self)
        clampPan()
        redraw()
    }

    @objc private func singleTap(_ g: UITapGestureRecognizer) { onTap?() }

    @objc private func doubleTap(_ g: UITapGestureRecognizer) {
        if zoom > 1.01 {
            resetZoom()
        } else if let info {
            // about one preview pixel per screen pixel, at least 2×
            let scale = metalLayer.contentsScale
            let fit = min(bounds.width * scale / CGFloat(info.width), bounds.height * scale / CGFloat(info.height))
            zoom = max(2, 1 / fit)
            let c = g.location(in: self)
            pan = CGPoint(x: (bounds.midX - c.x) * (zoom - 1), y: (bounds.midY - c.y) * (zoom - 1))
            clampPan()
        }
        redraw()
    }

    @objc private func hold(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            showOriginal = true
            onOriginalChange?(true)
            redraw()
        case .ended, .cancelled, .failed:
            showOriginal = false
            onOriginalChange?(false)
            redraw()
        default:
            break
        }
    }
}

extension PreviewHostView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (g is UIPinchGestureRecognizer || g is UIPanGestureRecognizer) && (other is UIPinchGestureRecognizer || other is UIPanGestureRecognizer)
    }
}
