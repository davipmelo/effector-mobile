import Photos
import PhotosUI
import SwiftUI

/// Home screen: the photos edited so far, newest first, and Import.
struct GalleryView: View {
    @State private var history = HistoryStore.shared
    @State private var engine = EngineService.shared
    @State private var pick: PhotosPickerItem?
    @State private var open: OpenPhoto?
    @State private var message: String?
    @Environment(\.scenePhase) private var scenePhase

    private let columns = [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)]

    var body: some View {
        NavigationStack {
            Group {
                if history.entries.isEmpty {
                    empty
                } else {
                    grid
                }
            }
            .navigationTitle("Effector")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    PhotosPicker(selection: $pick, matching: .images, photoLibrary: .shared()) {
                        Label("Import", systemImage: "plus")
                    }
                    .disabled(engine.state != .ready)
                }
            }
            .overlay { startupOverlay }
        }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            pick = nil
            Task { await importPhoto(item) }
        }
        .fullScreenCover(item: $open) { photo in
            EditorView(entry: photo.entry, initialData: photo.data)
        }
        .alert("Effector", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .task { pruneMissing() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { pruneMissing() }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No Photos Yet", systemImage: "photo.on.rectangle.angled")
        } description: {
            Text("Import a photo to start editing.")
        } actions: {
            PhotosPicker(selection: $pick, matching: .images, photoLibrary: .shared()) {
                Text("Import Photo").foregroundStyle(.black)
            }
            .buttonStyle(.borderedProminent)
            .disabled(engine.state != .ready)
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(history.entries) { e in
                    Button {
                        open = OpenPhoto(entry: e, data: nil)
                    } label: {
                        GalleryCell(entry: e, version: history.thumbVersion[e.id] ?? 0)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Duplicate", systemImage: "plus.square.on.square") {
                            history.duplicate(id: e.id)
                        }
                        Button("Remove from History", systemImage: "minus.circle", role: .destructive) {
                            history.remove(id: e.id)
                        }
                    }
                    .accessibilityLabel("Edited photo")
                    .accessibilityHint("Opens the photo in the editor.")
                }
            }
        }
    }

    @ViewBuilder private var startupOverlay: some View {
        if case .failed(let msg) = engine.state {
            ContentUnavailableView("Effector Couldn't Start", systemImage: "exclamationmark.triangle", description: Text(msg))
                .background(.black)
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        AppLog.write("import: picked (access \(PhotoLibrary.readStatus.rawValue))")
        guard let id = item.itemIdentifier else {
            AppLog.write("import: no identifier")
            message = "This photo can't be opened."
            return
        }
        // the picker hands over the photo itself; read access (asked in the editor, since no
        // alert can show while the picker closes) is what lets the Gallery reopen it later
        var data: Data?
        if PhotoLibrary.readStatus != .authorized {
            do {
                data = try await item.loadTransferable(type: Data.self)
                AppLog.write("import: picker data \(data?.count ?? 0) bytes")
            } catch {
                AppLog.write("import: picker data failed: \(error)")
                message = error.localizedDescription
                return
            }
        }
        let entry = history.newEntry(forAsset: id)
        AppLog.write("import: opening \(entry.id)")
        open = OpenPhoto(entry: entry, data: data)
    }

    /// Photos deleted from the library leave the history (only with full access: with limited
    /// access, missing just means "not shared with Effector").
    private func pruneMissing() {
        guard PhotoLibrary.readStatus == .authorized, !history.entries.isEmpty else { return }
        history.removeMissing(existing: PhotoLibrary.existing(history.entries.map(\.assetId)))
    }
}

struct OpenPhoto: Identifiable {
    var id: UUID { entry.id }
    var entry: HistoryEntry
    var data: Data?
}

private struct GalleryCell: View {
    let entry: HistoryEntry
    let version: Int
    @State private var image: UIImage?

    var body: some View {
        Color(white: 0.1)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: version) { image = HistoryStore.shared.thumbnail(entry.id) }
    }
}
