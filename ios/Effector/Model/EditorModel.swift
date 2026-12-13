import Foundation
import Observation
import UIKit

/// The open photo: its engine session, the document with undo/redo, the GPU preview and saving.
@MainActor @Observable
final class EditorModel {
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    let entryId: UUID
    let assetId: String
    private(set) var phase: Phase = .loading
    /// The photo failed to open because of the Photos permission (the editor offers Settings).
    private(set) var needsPhotoAccess = false
    private(set) var document: EditDocument
    private(set) var session: PhotoSession?
    private(set) var preview: PreviewInfo?
    /// Bumps when a new preview is on the GPU (the preview view redraws).
    private(set) var previewGeneration = 0
    private(set) var photoData: Data?
    /// Full size of the photo (orientation applied).
    private(set) var fullSize: CGSize = .zero
    private(set) var takenText: String?

    /// A preset or an effect being tried: shown on top of the photo, added to the layers only
    /// with Apply.
    enum Trial: Equatable {
        case preset(PresetInfo)
        case effect(id: String, name: String, layer: JSONValue)

        var name: String {
            switch self {
            case .preset(let p): p.name
            case .effect(_, let name, _): name
            }
        }

        static func == (a: Trial, b: Trial) -> Bool {
            switch (a, b) {
            case (.preset(let x), .preset(let y)): x.id == y.id
            case (.effect(let x, _, _), .effect(let y, _, _)): x == y
            default: false
            }
        }
    }

    private(set) var trial: Trial?

    var trialPreset: PresetInfo? {
        if case .preset(let p) = trial { return p }
        return nil
    }

    var trialEffectID: String? {
        if case .effect(let id, _, _) = trial { return id }
        return nil
    }

    /// The Crop tab is open: the preview shows the whole photo, with the crop drawn on top.
    var cropping = false {
        didSet { if cropping != oldValue { requestRender() } }
    }

    /// What the preview shows: the document plus what is being tried (the whole photo while cropping).
    var shownDocument: EditDocument {
        var d = document
        if let trial { Self.add(trial, to: &d) }
        if cropping {
            d.crop = EditDocument.fullCrop
            // the frame is drawn on the photo alone
            if d.canvasOn { d.setCanvas("enabled", .bool(false)) }
        }
        return d
    }

    private static func add(_ t: Trial, to d: inout EditDocument) {
        switch t {
        case .preset(let p): d.applyPreset(groupJSON: p.groupJson)
        case .effect(_, _, let layer): d.addOnTop(Layer(json: layer))
        }
    }

    /// Bumps on every committed change (undo/redo included).
    private(set) var documentVersion = 0

    /// Preset thumbnails: the photo as it would look after Apply (id → image).
    private(set) var presetThumbs: [String: UIImage] = [:]
    /// Document version each thumbnail was made from (older ones are redone, shown until then).
    private var presetThumbVersion: [String: Int] = [:]
    private var thumbQueue: [PresetInfo] = []
    private var thumbTask: Task<Void, Never>?

    private var undoStack: [EditDocument] = []
    private var redoStack: [EditDocument] = []
    var canUndo: Bool { trial == nil && !undoStack.isEmpty }
    var canRedo: Bool { trial == nil && !redoStack.isEmpty }

    /// Long side of the preview: the 15 Pro Max screen is 2796 × 1290 px.
    nonisolated static let previewSide: UInt32 = 2560
    private static let maxUndo = 100

    private let renderQueue = PreviewQueue()
    private var saveTask: Task<Void, Never>?

    init(entry: HistoryEntry) {
        entryId = entry.id
        assetId = entry.assetId
        document = EditDocument(json: entry.document)
    }

    // MARK: Loading

    /// `data`: the photo when the picker already delivered it (first import).
    func load(data: Data? = nil) async {
        phase = .loading
        AppLog.write("editor: loading \(entryId) (picker data: \(data != nil))")
        do {
            let bytes: Data
            if let data { bytes = data } else { bytes = try await PhotoLibrary.data(for: assetId) }
            photoData = bytes
            fullSize = ImageBridge.pixelSize(bytes) ?? .zero
            let side = Int(Self.previewSide)
            let (s, taken) = try await Task.detached(priority: .userInitiated) {
                let d = try ImageBridge.decode(bytes, maxSide: side)
                return (try PhotoSession(rgba: d.rgba, width: UInt32(d.width), height: UInt32(d.height), taken: d.taken), d.takenText)
            }.value
            session = s
            takenText = taken
            await renderNow()
            phase = .ready
            AppLog.write("editor: ready \(Int(fullSize.width))x\(Int(fullSize.height)), \(Int(memoryFootprintMB())) MB")
        } catch {
            AppLog.write("editor: open failed: \(error)")
            needsPhotoAccess = (error as? PhotoLibrary.LibraryError) == .noAccess
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: Editing

    /// Applies an edit: one undo step, a new preview and a save soon.
    func edit(_ change: (inout EditDocument) -> Void) {
        liveKey = nil
        var d = document
        change(&d)
        guard d != document else { return }
        pushUndo()
        document = d
        documentChanged()
    }

    /// An edit that repeats while a control moves (a slider drag, a wheel): the whole gesture is
    /// one undo step, as long as the same control (`key`) keeps changing.
    func editLive(key: String, _ change: (inout EditDocument) -> Void) {
        var d = document
        change(&d)
        guard d != document else { return }
        if liveKey != key {
            pushUndo()
            liveKey = key
        }
        document = d
        documentChanged()
    }

    /// The live control was let go: the next change, even of the same control, is a new step.
    func endLive() { liveKey = nil }

    private var liveKey: String?

    private func pushUndo() {
        undoStack.append(document)
        if undoStack.count > Self.maxUndo { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    // MARK: Layers

    /// The layer whose settings are open in the Layers tab.
    var editingLayerID: String?

    /// Applies one of the effect's looks to the layer (its other settings go back to default).
    func applyLook(layerID: String, lookID: String) {
        guard let layer = document.layer(id: layerID),
              let json = try? applyLookJson(layerJson: layer.json.jsonString, lookId: lookID),
              let applied = try? JSONValue(json: json) else { return }
        edit { $0.updateLayer(id: layerID) { $0.json = applied } }
    }

    // MARK: Trying presets and effects

    /// Shows this preset on top of the current edits, without adding it yet.
    func tryPreset(_ p: PresetInfo) {
        setTrial(.preset(p))
    }

    /// Shows this effect (default settings) on top of the current edits, without adding it yet.
    func tryEffect(id: String, name: String) {
        guard trialEffectID != id,
              let json = try? newLayerJson(effectId: id), let layer = try? JSONValue(json: json) else { return }
        setTrial(.effect(id: id, name: name, layer: layer))
    }

    private func setTrial(_ t: Trial) {
        guard trial != t else { return }
        trial = t
        requestRender()
    }

    /// Adds what is being tried to the layers (one undo step).
    func applyTrial() {
        guard let t = trial else { return }
        trial = nil
        edit { Self.add(t, to: &$0) }
        notice = Notice(text: "\(t.name) added to Layers")
    }

    /// A short message over the photo ("Bloom added to Layers"); it goes away by itself.
    struct Notice: Equatable {
        let id = UUID()
        let text: String
    }

    private(set) var notice: Notice?

    func showNotice(_ text: String) { notice = Notice(text: text) }

    func clearNotice(_ id: UUID) { if notice?.id == id { notice = nil } }

    func cancelTrial() {
        guard trial != nil else { return }
        trial = nil
        requestRender()
    }

    func undo() {
        liveKey = nil
        guard let d = undoStack.popLast() else { return }
        redoStack.append(document)
        document = d
        documentChanged()
    }

    func redo() {
        liveKey = nil
        guard let d = redoStack.popLast() else { return }
        undoStack.append(document)
        document = d
        documentChanged()
    }

    private func documentChanged() {
        documentVersion += 1
        requestRender()
        scheduleSave()
    }

    // MARK: Preset thumbnails

    /// Makes the thumbnails of these presets (the category on screen), one at a time.
    func requestPresetThumbs(_ presets: [PresetInfo]) {
        guard phase == .ready else { return }
        thumbQueue = presets.filter { presetThumbVersion[$0.id] != documentVersion }
        guard thumbTask == nil, !thumbQueue.isEmpty else { return }
        thumbTask = Task {
            await runThumbQueue()
            thumbTask = nil
        }
    }

    /// Long side of a thumbnail: enough for a 76 pt square (228 px) after filling it.
    private nonisolated static let presetThumbSide: UInt32 = 400

    private func runThumbQueue() async {
        while !Task.isCancelled, let session, !thumbQueue.isEmpty {
            let p = thumbQueue.removeFirst()
            let version = documentVersion
            var d = document
            d.applyPreset(groupJSON: p.groupJson)
            let json = d.json
            // one small job at a time: a preview request waits at most for one thumbnail
            let img = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let f = try? session.renderThumbnail(documentJson: json, maxSide: Self.presetThumbSide),
                      let cg = ImageBridge.cgImage(f) else { return nil }
                return UIImage(cgImage: cg)
            }.value
            if let img, !Task.isCancelled {
                presetThumbs[p.id] = img
                presetThumbVersion[p.id] = version
            }
        }
    }

    // MARK: Preview

    /// Renders the latest document; while a render runs, only the newest request waits.
    func requestRender() {
        guard let session else { return }
        let json = shownDocument.json
        Task {
            if let info = await renderQueue.render(session: session, json: json) {
                preview = info
                previewGeneration += 1
            }
        }
    }

    private func renderNow() async {
        guard let session else { return }
        if let info = await renderQueue.render(session: session, json: shownDocument.json) {
            preview = info
            previewGeneration += 1
        }
    }

    // MARK: Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            saveNow(thumbnail: false)
        }
    }

    /// Saves the document; with `thumbnail`, also the Gallery's thumbnail of the edited photo.
    func saveNow(thumbnail: Bool) {
        saveTask?.cancel()
        HistoryStore.shared.save(id: entryId, document: document.json)
        guard thumbnail, let session else { return }
        let (json, id) = (document.json, entryId)
        Task.detached(priority: .utility) { await Self.makeThumbnail(session: session, json: json, id: id) }
    }

    /// Leaving the editor: save, thumbnail, then free the GPU memory of this photo.
    func close() {
        trial = nil
        thumbTask?.cancel()
        thumbQueue = []
        saveTask?.cancel()
        HistoryStore.shared.save(id: entryId, document: document.json)
        guard let session else { return }
        let (json, id) = (document.json, entryId)
        Task.detached(priority: .utility) {
            await Self.makeThumbnail(session: session, json: json, id: id)
            try? session.releaseGpu()
        }
    }

    private nonisolated static func makeThumbnail(session: PhotoSession, json: String, id: UUID) async {
        do {
            let f = try session.renderThumbnail(documentJson: json, maxSide: 480)
            guard let img = ImageBridge.cgImage(f) else {
                NSLog("Effector: thumbnail image is empty (%d x %d)", f.width, f.height)
                return
            }
            let jpeg = try ImageBridge.jpeg(img, quality: 0.85)
            await MainActor.run { HistoryStore.shared.setThumbnail(id, jpeg: jpeg) }
        } catch {
            NSLog("Effector: thumbnail failed: %@", "\(error)")
        }
    }
}

/// "Last one wins": while a render runs, newer requests replace the waiting one, so dragging a
/// slider always shows the latest value without a backlog.
actor PreviewQueue {
    private var running = false
    private var waiting: (session: PhotoSession, json: String, done: [CheckedContinuation<PreviewInfo?, Never>])?

    func render(session: PhotoSession, json: String) async -> PreviewInfo? {
        await withCheckedContinuation { cont in
            if var w = waiting {
                // the older waiting request is dropped: it gets the newer result
                w.session = session
                w.json = json
                w.done.append(cont)
                waiting = w
            } else {
                waiting = (session, json, [cont])
            }
            if !running { running = true; Task { await self.loop() } }
        }
    }

    private func loop() async {
        while let job = waiting {
            waiting = nil
            let info = await Task.detached(priority: .userInitiated) {
                try? job.session.renderPreview(documentJson: job.json, maxSide: EditorModel.previewSide)
            }.value
            for c in job.done { c.resume(returning: info) }
        }
        running = false
    }
}
