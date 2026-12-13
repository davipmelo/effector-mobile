import Photos
import PhotosUI
import SwiftUI

/// Stage 0 proof of concept: pick a photo, apply a heavy factory preset, show it, measure, and
/// save a full-size export to Photos. Replaced by the real app in stage 2.
struct ProofOfConceptView: View {
    @State private var model = PoCModel()
    @State private var pick: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    preview
                    controls
                    report
                }
                .padding()
            }
            .navigationTitle("Effector PoC")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { await model.start() }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            Task { await model.open(item) }
        }
    }

    private var preview: some View {
        ZStack {
            Rectangle().fill(.black)
            if let img = model.image {
                Image(decorative: img, scale: 1).resizable().scaledToFit()
            } else {
                Text("Pick a photo").foregroundStyle(.secondary)
            }
            if model.busy {
                ProgressView().controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(4 / 5, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 8))
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                PhotosPicker("Pick Photo", selection: $pick, matching: .images, photoLibrary: .shared())
                    .buttonStyle(.borderedProminent)
                Spacer()
                Menu {
                    ForEach(model.presets, id: \.name) { p in
                        Button(p.name) { Task { await model.choose(p) } }
                    }
                } label: {
                    Label(model.preset?.name ?? "Preset", systemImage: "camera.filters")
                        .lineLimit(1)
                }
                .disabled(model.presets.isEmpty)
            }
            HStack {
                Button("Slider: Top Layer") { Task { await model.sliderTest(top: true) } }
                Button("Slider: Bottom Layer") { Task { await model.sliderTest(top: false) } }
            }
            .buttonStyle(.bordered)
            .disabled(model.session == nil || model.busy)
            HStack {
                Button("Export 2048") { Task { await model.export(maxSide: 2048) } }
                Button("Export Original") { Task { await model.export(maxSide: 0) } }
            }
            .buttonStyle(.bordered)
            .disabled(model.photoData == nil || model.busy)
        }
    }

    private var report: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote.monospaced()).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor @Observable
final class PoCModel {
    var image: CGImage?
    var busy = false
    var log: [String] = []
    var presets: [PresetInfo] = []
    var preset: PresetInfo?
    var session: PhotoSession?
    var photoData: Data?
    private var document = ""

    /// Long side of the preview (the 15 Pro Max screen is 2796 × 1290).
    let previewSide: UInt32 = 2560

    func start() async {
        do {
            let t0 = Date()
            let info = try await Task.detached { try Engine.start() }.value
            say("GPU: \(info.adapter), max texture \(info.maxTextureSide), f32 filter \(info.f32Filterable)")
            say("Engine init: \(ms(info.initMs)) (total \(ms(Date().timeIntervalSince(t0) * 1000)))")
            presets = try factoryPresets()
            preset = presets.first { $0.name == "Metro Halation" } ?? presets.first
            document = preset?.documentJson ?? "{}"
            busy = true
            let warm = try await Task.detached { try engineWarmUp() }.value
            busy = false
            say("Compile all \(info.kernels) shaders: \(ms(warm))")
        } catch {
            busy = false
            say("Error: \(error.localizedDescription)")
        }
    }

    func open(_ item: PhotosPickerItem) async {
        busy = true
        defer { busy = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            photoData = data
            let side = Int(previewSide)
            let t0 = Date()
            let (s, decoded) = try await Task.detached {
                let d = try ImageBridge.decode(data, maxSide: side)
                let s = try PhotoSession(rgba: d.rgba, width: UInt32(d.width), height: UInt32(d.height), taken: d.taken)
                return (s, d)
            }.value
            session = s
            say("Decode + upload \(decoded.width)×\(decoded.height): \(ms(Date().timeIntervalSince(t0) * 1000))")
            await render(label: "First preview (\(preset?.name ?? ""))")
        } catch {
            say("Error: \(error.localizedDescription)")
        }
    }

    func choose(_ p: PresetInfo) async {
        preset = p
        document = p.documentJson
        if session != nil {
            busy = true
            await render(label: "Preview \(p.name)")
            busy = false
        }
    }

    /// Changes one layer's opacity, like dragging a slider: the top layer reuses the cache of
    /// everything below; the bottom one redoes the whole stack.
    func sliderTest(top: Bool) async {
        guard var doc = try? JSONSerialization.jsonObject(with: Data(document.utf8)) as? [String: Any],
              var layers = doc["layers"] as? [[String: Any]], !layers.isEmpty else { return }
        let i = top ? 0 : layers.count - 1
        let current = layers[i]["opacity"] as? Double ?? 1
        layers[i]["opacity"] = current > 0.9 ? 0.75 : 1.0
        doc["layers"] = layers
        guard let d = try? JSONSerialization.data(withJSONObject: doc) else { return }
        document = String(decoding: d, as: UTF8.self)
        busy = true
        var times: [Double] = []
        for _ in 0..<5 {
            let t0 = Date()
            await render(label: nil)
            times.append(Date().timeIntervalSince(t0) * 1000)
            layers[i]["opacity"] = (layers[i]["opacity"] as? Double ?? 1) > 0.9 ? 0.75 : 1.0
            doc["layers"] = layers
            if let d = try? JSONSerialization.data(withJSONObject: doc) { document = String(decoding: d, as: UTF8.self) }
        }
        busy = false
        let avg = times.reduce(0, +) / Double(times.count)
        say("Slider \(top ? "top" : "bottom") layer of \(layers.count): avg \(ms(avg)), \(times.map { ms($0) }.joined(separator: " "))")
    }

    private func render(label: String?) async {
        guard let s = session else { return }
        let doc = document
        let side = previewSide
        do {
            let t0 = Date()
            let (frame, img) = try await Task.detached {
                let f = try s.renderPreview(documentJson: doc, maxSide: side)
                return (f, ImageBridge.cgImage(f))
            }.value
            image = img
            if let label {
                say("\(label): GPU \(ms(frame.renderMs)) + readback \(ms(frame.readbackMs)), total \(ms(Date().timeIntervalSince(t0) * 1000))")
            }
        } catch {
            say("Error: \(error.localizedDescription)")
        }
    }

    func export(maxSide: UInt32) async {
        guard let data = photoData else { return }
        busy = true
        defer { busy = false }
        let doc = document
        let before = memoryFootprintMB()
        let avail = memoryAvailableMB()
        let peak = PeakMemory()
        do {
            let t0 = Date()
            let (jpeg, w, h, gpu) = try await Task.detached {
                let d = try ImageBridge.decode(data, maxSide: maxSide == 0 ? nil : Int(maxSide))
                let s = try PhotoSession(rgba: d.rgba, width: UInt32(d.width), height: UInt32(d.height), taken: d.taken)
                let f = try s.renderExport(documentJson: doc, maxSide: 0)
                guard let img = ImageBridge.cgImage(f) else { throw ImageBridge.BridgeError.encode }
                return (try ImageBridge.jpeg(img), f.width, f.height, f.renderMs)
            }.value
            let total = Date().timeIntervalSince(t0) * 1000
            let top = peak.stop()
            let mp = Double(w) * Double(h) / 1_000_000
            say(String(format: "Export %d×%d (%.1f MP): total %@ (GPU %@), peak memory %.0f MB (was %.0f, limit ~%.0f MB more)",
                       w, h, mp, ms(total), ms(gpu), top, before, avail))
            try await saveToPhotos(jpeg)
            say("Saved to Photos (\(jpeg.count / 1024) KB)")
        } catch {
            _ = peak.stop()
            say("Error: \(error.localizedDescription)")
        }
    }

    private func saveToPhotos(_ jpeg: Data) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "Effector", code: 1, userInfo: [NSLocalizedDescriptionKey: "No permission to add to Photos."])
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: jpeg, options: nil)
        }
    }

    private func say(_ s: String) {
        log.append(s)
        // also in Documents/poc.log, so the Mac can read the numbers (devicectl copy from)
        let url = URL.documentsDirectory.appending(path: "poc.log")
        let line = Data("\(Date().formatted(.iso8601)) \(s)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(line)
            try? h.close()
        } else {
            try? line.write(to: url)
        }
    }
    private func ms(_ v: Double) -> String { v >= 1000 ? String(format: "%.2f s", v / 1000) : String(format: "%.0f ms", v) }
}
