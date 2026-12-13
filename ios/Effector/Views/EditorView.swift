import SwiftUI

/// One photo: the preview in the middle, the tool panel and tabs at the bottom.
struct EditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: EditorModel
    @State private var engine = EngineService.shared
    @State private var tab: EditorTab = .presets
    @State private var showingOriginal = false
    @State private var exporting = false
    /// A tap on the photo hides the bars and the panel, to see it on the whole screen.
    @State private var chromeHidden = false
    @State private var effectCategory: String?
    @State private var cropAspect: CropAspect = .free
    @State private var cropFlipped = false
    /// The crop when the Crop tab opened (✕ puts it back) and the tab to go back to.
    @State private var cropStart = EditDocument.fullCrop
    @State private var tabBeforeCrop: EditorTab = .presets
    /// Room around the photo in the Crop tab, so the frame's handles are easy to reach.
    private let cropInset: CGFloat = 24
    /// Height of the editor's area, for the panels that grow (layer settings).
    @State private var areaHeight: CGFloat = 800
    /// Room for the Effects list (category chips + five rows); Layers gets the same five rows.
    /// Smaller iPhones get less, so the photo keeps most of the screen.
    private var listHeight: CGFloat { min(282, max(220, areaHeight * 0.38)) }
    private let initialData: Data?

    init(entry: HistoryEntry, initialData: Data?) {
        _model = State(initialValue: EditorModel(entry: entry))
        self.initialData = initialData
    }

    var body: some View {
        NavigationStack { content }
            // the whole screen (measuring the photo area would change with the panel's own height)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { areaHeight = $0 }
    }

    private var content: some View {
        ZStack {
            PreviewView(session: model.session, info: model.preview, generation: model.previewGeneration,
                        showingOriginal: $showingOriginal,
                        inset: tab == .crop ? cropInset : 0, interactive: tab != .crop && !draggingCanvas) {
                toggleChrome()
            }
            .ignoresSafeArea(edges: chromeHidden ? .all : .horizontal)
            if draggingCanvas {
                CanvasDragLayer(model: model) { toggleChrome() }
                    .ignoresSafeArea(edges: chromeHidden ? .all : .horizontal)
            }
            if tab == .crop, model.phase == .ready, model.fullSize.width > 0 {
                GeometryReader { g in
                    CropOverlay(model: model, image: Self.fit(model.fullSize, in: g.size, inset: cropInset),
                                ratio: CropPanel.ratio(cropAspect, flipped: cropFlipped, photo: model.fullSize))
                }
                .ignoresSafeArea(edges: .horizontal)
            }
            overlay
            if let notice = model.notice, !chromeHidden {
                Text(notice.text)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.75), in: .capsule)
                    .overlay(Capsule().stroke(Color.white.opacity(0.15)))
                    .padding(.horizontal, 24)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(notice.id)
                    .task(id: notice.id) {
                        try? await Task.sleep(for: .seconds(1.6))
                        withAnimation(.easeOut(duration: 0.25)) { model.clearNotice(notice.id) }
                    }
                    .accessibilityAddTraits(.isStaticText)
            }
            if showingOriginal {
                Text("Original")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.black.opacity(0.6), in: .capsule)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar { toolbarItems }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.black, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar(chromeHidden ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(chromeHidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // a photo that can't open has nothing to edit: the message stays alone
            if !chromeHidden, !photoFailed {
                VStack(spacing: 0) {
                    panel
                    tabBar
                }
                .background(Color(white: 0.05).ignoresSafeArea(edges: .bottom))
                .transition(.move(edge: .bottom))
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task {
            while engine.state == .starting { try? await Task.sleep(for: .milliseconds(100)) }
            if case .failed = engine.state { return }
            await model.load(data: initialData)
            // first import: ask for read access, so the Gallery can reopen this photo later
            if PhotoLibrary.readStatus == .notDetermined {
                try? await Task.sleep(for: .milliseconds(600))
                _ = await PhotoLibrary.requestRead()
            }
        }
        .sensoryFeedback(.success, trigger: model.notice?.id) { _, new in new != nil }
        .animation(.spring(duration: 0.3), value: model.notice?.id)
        .onChange(of: tab) { _, t in
            model.cropping = t == .crop
            if t == .crop {
                cropStart = model.document.crop
                (cropAspect, cropFlipped) = CropAspect.matching(cropStart, photo: model.fullSize)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.saveNow(thumbnail: phase == .background) }
        }
        .sheet(isPresented: $exporting) {
            ExportSheet(model: model)
                .presentationDetents([.medium])
        }
    }

    // MARK: Top bar (the system's navigation bar: placed under the clock on every iOS version)

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                model.close()
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
            }
            .accessibilityLabel("Gallery")
        }
        ToolbarItemGroup(placement: .principal) {
            HStack(spacing: 28) {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!model.canUndo)
                    .accessibilityLabel("Undo")
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!model.canRedo)
                    .accessibilityLabel("Redo")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { exporting = true } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel("Export")
            .disabled(model.phase != .ready || model.trial != nil)
        }
    }

    @ViewBuilder private var overlay: some View {
        switch model.phase {
        case .loading:
            ProgressView().controlSize(.large)
        case .failed(let msg):
            ContentUnavailableView {
                Label("Can't Open Photo", systemImage: "exclamationmark.triangle")
            } description: {
                Text(msg)
            } actions: {
                if model.needsPhotoAccess, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("Open Settings") { UIApplication.shared.open(url) }
                }
            }
        case .ready:
            EmptyView()
        }
    }

    // MARK: Panel and tabs

    @ViewBuilder private var panel: some View {
        Group {
            switch tab {
            // as tall as its content (horizontal lists would otherwise take all the height)
            case .presets: PresetsPanel(model: model).fixedSize(horizontal: false, vertical: true)
            case .layers: LayersPanel(model: model, listHeight: listHeight - 28, editorHeight: max(300, areaHeight * 0.44))
            case .effects: EffectsPanel(model: model, category: $effectCategory).frame(height: listHeight)
            case .crop: CropPanel(model: model, aspect: $cropAspect, flipped: $cropFlipped)
            case .canvas: CanvasPanel(model: model).frame(height: listHeight)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.08))
        .disabled(model.phase != .ready)
    }

    private var photoFailed: Bool {
        if case .failed = model.phase { return true }
        return false
    }

    /// In the Canvas tab with the canvas on, a drag on the photo moves it on the canvas.
    private var draggingCanvas: Bool { tab == .canvas && model.phase == .ready && model.document.canvasOn }

    private func toggleChrome() {
        guard model.phase == .ready else { return }
        withAnimation(.easeInOut(duration: 0.25)) { chromeHidden.toggle() }
    }

    /// Where a photo of `size` sits when fitted in `area` with `inset` around it.
    static func fit(_ size: CGSize, in area: CGSize, inset: CGFloat) -> CGRect {
        let s = min((area.width - 2 * inset) / size.width, (area.height - 2 * inset) / size.height)
        let w = size.width * s, h = size.height * s
        return CGRect(x: (area.width - w) / 2, y: (area.height - h) / 2, width: w, height: h)
    }

    private var tabBar: some View {
        Group {
            if let trial = model.trial {
                TrialConfirmBar(model: model, name: trial.name)
                    .frame(minHeight: 50)
            } else if tab == .crop {
                ConfirmBar(title: "Crop") {
                    // ✕: the crop as it was when the tab opened
                    let start = cropStart
                    if model.document.crop != start { model.edit { $0.crop = start } }
                    tab = tabBeforeCrop
                } confirm: {
                    tab = .layers
                }
                .frame(minHeight: 50)
            } else {
                tabButtons
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(Color(white: 0.05))
    }

    private var tabButtons: some View {
        HStack(spacing: 0) {
            ForEach(EditorTab.allCases) { t in
                Button {
                    if t != tab { model.cancelTrial() }
                    if t == .crop { tabBeforeCrop = tab }
                    tab = t
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.symbol).font(.system(size: 20))
                        Text(t.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(tab == t ? Color.white : Color.gray)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
    }
}

enum EditorTab: String, CaseIterable, Identifiable {
    case presets, effects, layers, crop, canvas
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .presets: "camera.filters"
        case .effects: "sparkles"
        case .layers: "square.3.layers.3d"
        case .crop: "crop"
        case .canvas: "rectangle.portrait.inset.filled"
        }
    }
}
