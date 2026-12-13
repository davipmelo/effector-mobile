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
        let crop = document.root["crop"]
        let cw = crop?["w"]?.number ?? 1, ch = crop?["h"]?.number ?? 1
        let fullLong = Double(max(fullSize.width, fullSize.height))
        let croppedLong = max(fullSize.width * cw, fullSize.height * ch)
        guard let target = size.width, let p = preview else { return (fullLong, croppedLong) }
        // output width per pixel of the cropped long side (the canvas can change the shape)
        let r = Double(p.width) / Double(max(p.originalWidth, p.originalHeight))
        let renderSide = min(Double(target) / r, croppedLong)
        return (min(fullLong, (renderSide * fullLong / croppedLong).rounded(.up)), renderSide.rounded())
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .overlay {
                if working {
                    ProgressView("Exporting…")
                        .padding(20)
                        .background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
            .sheet(item: Binding(get: { shareURL.map(ShareItem.init) }, set: { if $0 == nil { shareURL = nil } })) { item in
                ActivitySheet(url: item.url)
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
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Effector \(Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "-")).jpg")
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

private struct ShareItem: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}
