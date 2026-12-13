import SwiftUI
import UIKit

enum ExportSize: String, CaseIterable, Identifiable {
    case w1080 = "1080"
    case w2048 = "2048"
    case original = "Original"
    var id: String { rawValue }
    var width: Int? { switch self { case .w1080: 1080; case .w2048: 2048; case .original: nil } }
}

/// Photos above this many pixels are not exported at full size: the render would use more memory
/// than iOS gives the app (measured: 24 MP peaks at ~2.7 GB of ~3.4 GB).
let maxOriginalPixels = 30_000_000.0

extension EditorModel {
    /// Size of the exported image for `size` (never larger than the photo allows).
    func exportPixelSize(_ size: ExportSize) -> CGSize? {
        guard let p = preview, fullSize.width > 0 else { return nil }
        let plan = exportPlan(size)
        let r = Double(p.width) / Double(max(p.originalWidth, p.originalHeight))
        let w = (r * plan.renderSide).rounded()
        return CGSize(width: w, height: (w * Double(p.height) / Double(p.width)).rounded())
    }

    var originalTooLarge: Bool { fullSize.width * fullSize.height > maxOriginalPixels }

    /// (long side to decode the photo at, long side of the cropped render). Never upscales.
    private func exportPlan(_ size: ExportSize) -> (decodeSide: Double, renderSide: Double) {
        ExportPlanner.plan(size, fullSize: fullSize, crop: document.crop, preview: preview)
    }

    /// Renders the edited photo for export and encodes it as JPEG (sRGB, quality 0.92).
    func exportJPEG(_ size: ExportSize) async throws -> Data {
        guard let data = photoData else { throw ImageBridge.BridgeError.unreadable }
        let plan = exportPlan(size)
        let json = document.json
        let taken = takenText
        let big = size == .original
        if big, let s = session { try? await Task.detached { try s.releaseGpu() }.value }
        defer { if big { requestRender() } }
        return try await Task.detached(priority: .userInitiated) {
            let decoded = try ImageBridge.decode(data, maxSide: Int(plan.decodeSide))
            let s = try PhotoSession(rgba: decoded.rgba, width: UInt32(decoded.width), height: UInt32(decoded.height), taken: decoded.taken)
            let f = try s.renderExport(documentJson: json, maxSide: UInt32(plan.renderSide))
            guard let img = ImageBridge.cgImage(f) else { throw ImageBridge.BridgeError.encode }
            return try ImageBridge.jpeg(img, quality: 0.92, takenText: taken)
        }.value
    }
}

enum ExportPlanner {
    /// (long side to decode the photo at, long side of the cropped render) for `size`. `preview`,
    /// a render of the edits at any size, says how wide the result is (the canvas can change its
    /// shape). Never upscales.
    static func plan(_ size: ExportSize, fullSize: CGSize, crop: CGRect, preview p: PreviewInfo?) -> (decodeSide: Double, renderSide: Double) {
        let fullLong = Double(max(fullSize.width, fullSize.height))
        let croppedLong = max(fullSize.width * crop.width, fullSize.height * crop.height)
        guard let target = size.width, let p else { return (fullLong, croppedLong) }
        // output width per pixel of the cropped long side
        let r = Double(p.width) / Double(max(p.originalWidth, p.originalHeight))
        let renderSide = min(Double(target) / r, croppedLong)
        return (min(fullLong, (renderSide * fullLong / croppedLong).rounded(.up)), renderSide.rounded())
    }

    /// Exports a photo that isn't open (the Gallery's batch export): a small render to learn the
    /// result's shape, then the real one. Too large for Original: 2048 instead (`downsized`).
    nonisolated static func jpeg(data: Data, document: EditDocument, size: ExportSize) async throws -> (jpeg: Data, downsized: Bool) {
        try await Task.detached(priority: .userInitiated) {
            guard let full = ImageBridge.pixelSize(data) else { throw ImageBridge.BridgeError.unreadable }
            var size = size
            var downsized = false
            if size == .original, full.width * full.height > maxOriginalPixels {
                size = .w2048
                downsized = true
            }
            let json = document.json
            let small = try ImageBridge.decode(data, maxSide: 512)
            let probe = try PhotoSession(rgba: small.rgba, width: UInt32(small.width), height: UInt32(small.height), taken: small.taken)
            let info = try probe.renderPreview(documentJson: json, maxSide: 512)
            try? probe.releaseGpu()
            let plan = plan(size, fullSize: full, crop: document.crop, preview: info)
            let decoded = try ImageBridge.decode(data, maxSide: Int(plan.decodeSide))
            let s = try PhotoSession(rgba: decoded.rgba, width: UInt32(decoded.width), height: UInt32(decoded.height), taken: decoded.taken)
            defer { try? s.releaseGpu() }
            let f = try s.renderExport(documentJson: json, maxSide: UInt32(plan.renderSide))
            guard let img = ImageBridge.cgImage(f) else { throw ImageBridge.BridgeError.encode }
            return (try ImageBridge.jpeg(img, quality: 0.92, takenText: decoded.takenText), downsized)
        }.value
    }

    /// A file name for sharing, unique within one export.
    static func fileURL(index: Int? = nil) -> URL {
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "-")
        let name = index.map { "Effector \(stamp) \($0)" } ?? "Effector \(stamp)"
        return FileManager.default.temporaryDirectory.appendingPathComponent("\(name).jpg")
    }
}

/// Export: size, Save to Photos and Share.
struct ExportSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var size: ExportSize = .w1080
    @State private var working = false
    @State private var done: String?
    @State private var error: String?
    @State private var shareURL: URL?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Size", selection: $size) {
                        ForEach(ExportSize.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(working)
                } header: {
                    Text("Size")
                } footer: {
                    Text(footer)
                }
                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        Label("Save to Photos", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        Task { await share() }
                    } label: {
                        Label("Share…", systemImage: "square.and.arrow.up")
                    }
                }
                .disabled(working || (size == .original && model.originalTooLarge))
                if let done {
                    Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .overlay {
                if working {
                    ProgressView("Exporting…")
                        .padding(20)
                        .background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
            .sheet(item: Binding(get: { shareURL.map { ShareItem(urls: [$0]) } }, set: { if $0 == nil { shareURL = nil } })) { item in
                ActivitySheet(urls: item.urls)
                    .ignoresSafeArea()
            }
        }
    }

    private var footer: String {
        if size == .original && model.originalTooLarge {
            return "This photo is too large to export at full size on iPhone. Use 2048."
        }
        let px = model.exportPixelSize(size).map { "\(Int($0.width)) × \(Int($0.height)) px, JPEG" } ?? "JPEG"
        switch size {
        case .original: return "\(px). Full resolution."
        default: return "\(px). Width \(size.rawValue) px, or less if the photo is smaller."
        }
    }

    private func save() async {
        await run {
            let jpeg = try await model.exportJPEG(size)
            try await PhotoLibrary.save(jpeg: jpeg)
            done = "Saved to Photos"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private func share() async {
        await run {
            let jpeg = try await model.exportJPEG(size)
            let url = ExportPlanner.fileURL()
            try jpeg.write(to: url, options: .atomic)
            shareURL = url
        }
    }

    private func run(_ f: () async throws -> Void) async {
        working = true
        done = nil
        error = nil
        do { try await f() } catch { self.error = error.localizedDescription }
        working = false
    }
}

struct ShareItem: Identifiable {
    let urls: [URL]
    var id: [URL] { urls }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: urls, applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

/// Export several photos from the Gallery: one at a time (each needs the whole photo in memory),
/// saved to Photos or shared together.
struct BatchExportSheet: View {
    let entries: [HistoryEntry]
    @State private var size: ExportSize = .w1080
    @State private var task: Task<Void, Never>?
    @State private var done = 0
    @State private var result: String?
    @State private var problem: String?
    @State private var share: ShareItem?

    private var running: Bool { task != nil }
    private var count: Int { entries.count }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Size", selection: $size) {
                        ForEach(ExportSize.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(running)
                } header: {
                    Text("Size")
                } footer: {
                    Text(size == .original ? "Full resolution, JPEG. Photos too large for iPhone are exported at 2048."
                                           : "Width \(size.rawValue) px, or less if a photo is smaller. JPEG.")
                }
                if running {
                    Section {
                        ProgressView(value: Double(done), total: Double(max(count, 1))) {
                            Text("Exporting \(min(done + 1, count)) of \(count)…")
                        }
                        Button("Stop", role: .cancel) { task?.cancel() }
                    }
                } else {
                    Section {
                        Button { start(sharing: false) } label: {
                            Label("Save to Photos", systemImage: "square.and.arrow.down")
                        }
                        Button { start(sharing: true) } label: {
                            Label("Share…", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                if let result {
                    Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .navigationTitle(count == 1 ? "Export 1 Photo" : "Export \(count) Photos")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $share) { item in
                ActivitySheet(urls: item.urls).ignoresSafeArea()
            }
        }
        .interactiveDismissDisabled(running)
        .onDisappear { task?.cancel() }
    }

    private func start(sharing: Bool) {
        result = nil
        problem = nil
        done = 0
        let list = entries
        let size = size
        task = Task {
            var urls: [URL] = []
            var failed = 0
            var downsized = 0
            var lastError: String?
            for (i, e) in list.enumerated() {
                if Task.isCancelled { break }
                do {
                    let data = try await PhotoLibrary.data(for: e.assetId)
                    let out = try await ExportPlanner.jpeg(data: data, document: EditDocument(json: e.document), size: size)
                    if out.downsized { downsized += 1 }
                    if sharing {
                        let url = ExportPlanner.fileURL(index: i + 1)
                        try out.jpeg.write(to: url, options: .atomic)
                        urls.append(url)
                    } else {
                        try await PhotoLibrary.save(jpeg: out.jpeg)
                    }
                } catch {
                    failed += 1
                    lastError = error.localizedDescription
                    AppLog.write("batch export: \(e.id) failed: \(error)")
                }
                done = i + 1
            }
            let ok = sharing ? urls.count : done - failed
            if Task.isCancelled {
                problem = "Stopped after \(ok) of \(list.count)."
            } else if failed > 0 {
                problem = "\(failed) of \(list.count) couldn't be exported. \(lastError ?? "")"
            }
            if ok > 0 && !sharing {
                result = ok == 1 ? "1 photo saved to Photos" : "\(ok) photos saved to Photos"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            if downsized > 0 {
                let note = downsized == 1 ? "1 photo was too large and was exported at 2048." : "\(downsized) photos were too large and were exported at 2048."
                problem = [problem, note].compactMap { $0 }.joined(separator: " ")
            }
            task = nil
            if sharing, !urls.isEmpty, !Task.isCancelled { share = ShareItem(urls: urls) }
        }
    }
}
