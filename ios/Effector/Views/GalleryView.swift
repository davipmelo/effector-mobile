import Photos
import PhotosUI
import SwiftUI

/// How the Gallery orders photos (and which date its groups use).
enum GallerySort: String, CaseIterable, Identifiable {
    case edited, imported, taken
    var id: String { rawValue }
    var label: String {
        switch self {
        case .edited: "Last Edited"
        case .imported: "Date Imported"
        case .taken: "Date Taken"
        }
    }
}

enum GalleryGroup: String, CaseIterable, Identifiable {
    case none, day, month
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: "None"
        case .day: "Day"
        case .month: "Month"
        }
    }
}

enum GalleryFilter: String, CaseIterable, Identifiable {
    case all, edited, unedited
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: "All Photos"
        case .edited: "Edited"
        case .unedited: "Not Edited"
        }
    }
}

/// Home screen: the photos imported so far (sorted, grouped and filtered as chosen), Import,
/// pinch to show more or fewer at once, and Select to export, duplicate or remove several.
struct GalleryView: View {
    @State private var history = HistoryStore.shared
    @State private var engine = EngineService.shared
    @State private var pick: PhotosPickerItem?
    @State private var open: OpenPhoto?
    @State private var message: String?
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("gallery.columns") private var columnCount = 3
    @AppStorage("gallery.sort") private var sort: GallerySort = .edited
    @AppStorage("gallery.ascending") private var ascending = false
    @AppStorage("gallery.group") private var group: GalleryGroup = .none
    @AppStorage("gallery.filter") private var filter: GalleryFilter = .all
    @AppStorage("gallery.fit") private var fitThumbs = false

    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var confirmRemove = false
    @State private var exporting = false
    /// When each photo was taken (from Photos), for Date Taken.
    @State private var takenDates: [String: Date] = [:]
    @State private var pinchBase: CGFloat = 1

    /// Grid sizes the pinch steps through.
    private static let columnSteps = [2, 3, 4, 5, 7]

    var body: some View {
        NavigationStack {
            Group {
                if history.entries.isEmpty {
                    empty
                } else if shown.isEmpty {
                    ContentUnavailableView {
                        Label("No Photos", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("No photos match “\(filter.label)”.")
                    } actions: {
                        Button("Show All Photos") { filter = .all }
                    }
                } else {
                    grid
                }
            }
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar { toolbarItems }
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
        .sheet(isPresented: $exporting) {
            BatchExportSheet(entries: selectedEntries)
                .presentationDetents([.medium])
        }
        .confirmationDialog(removeTitle, isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                history.remove(ids: selection)
                endSelecting()
            }
        } message: {
            Text("The photos stay in your Photos library. Their edits in Effector are deleted.")
        }
        .alert("Effector", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .task { pruneMissing(); loadTakenDates() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { pruneMissing(); loadTakenDates() }
        }
        .onChange(of: history.entries.count) { loadTakenDates() }
        .onChange(of: sort) { loadTakenDates() }
        .onChange(of: history.entries.map(\.id)) { _, ids in selection.formIntersection(ids) }
    }

    private var title: String {
        guard selecting else { return "Effector" }
        return selection.isEmpty ? "Select Photos" : "\(selection.count) Selected"
    }

    private var removeTitle: String {
        selection.count == 1 ? "Remove 1 photo from Effector?" : "Remove \(selection.count) photos from Effector?"
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(allSelected ? "Deselect All" : "Select All") {
                    selection = allSelected ? [] : Set(shown.map(\.id))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { endSelecting() }
                    .fontWeight(.semibold)
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button { exporting = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .disabled(selection.isEmpty || engine.state != .ready)
                Spacer()
                Button { history.duplicate(ids: selectedEntries.map(\.id)); endSelecting() } label: {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                }
                .disabled(selection.isEmpty)
                Spacer()
                Button(role: .destructive) { confirmRemove = true } label: { Label("Remove", systemImage: "trash") }
                    .tint(.red)
                    .disabled(selection.isEmpty)
            }
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !history.entries.isEmpty {
                    optionsMenu
                    Button("Select") { withAnimation { selecting = true } }
                }
                PhotosPicker(selection: $pick, matching: .images, photoLibrary: .shared()) {
                    Label("Import", systemImage: "plus")
                }
                .disabled(engine.state != .ready)
            }
        }
    }

    /// Sort, group, filter and the grid's look, in one menu.
    private var optionsMenu: some View {
        Menu {
            Picker("Sort By", selection: $sort) {
                ForEach(GallerySort.allCases) { Text($0.label).tag($0) }
            }
            Picker("Order", selection: $ascending) {
                Text("Newest First").tag(false)
                Text("Oldest First").tag(true)
            }
            Picker("Group By", selection: $group) {
                ForEach(GalleryGroup.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Show", selection: $filter) {
                ForEach(GalleryFilter.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            Section {
                Picker("Photos per Row", selection: $columnCount) {
                    ForEach(Self.columnSteps, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.menu)
                Toggle("Aspect Ratio Grid", isOn: $fitThumbs)
            }
        } label: {
            Label("Options", systemImage: "ellipsis")
        }
    }

    private func endSelecting() {
        withAnimation {
            selecting = false
            selection = []
        }
    }

    // MARK: Content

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

    private func date(_ e: HistoryEntry) -> Date {
        switch sort {
        case .edited: e.updatedAt
        case .imported: e.createdAt
        case .taken: takenDates[e.assetId] ?? e.createdAt
        }
    }

    /// The photos on screen: filtered, then sorted.
    private var shown: [HistoryEntry] {
        history.entries
            .filter { e in
                switch filter {
                case .all: true
                case .edited: history.edited[e.id] == true
                case .unedited: history.edited[e.id] != true
                }
            }
            .sorted { ascending ? date($0) < date($1) : date($0) > date($1) }
    }

    private var selectedEntries: [HistoryEntry] { shown.filter { selection.contains($0.id) } }
    private var allSelected: Bool { !shown.isEmpty && selection.count == shown.count }

    private struct DateGroup: Identifiable {
        let id: String
        let title: String?
        let entries: [HistoryEntry]
    }

    private var groups: [DateGroup] {
        let list = shown
        guard group != .none else { return [DateGroup(id: "all", title: nil, entries: list)] }
        let cal = Calendar.current
        var out: [DateGroup] = []
        var current: (key: DateComponents, entries: [HistoryEntry], date: Date)?
        for e in list {
            let d = date(e)
            let key = group == .day ? cal.dateComponents([.year, .month, .day], from: d) : cal.dateComponents([.year, .month], from: d)
            if let c = current, c.key == key {
                current?.entries.append(e)
            } else {
                if let c = current { out.append(makeGroup(c.key, c.date, c.entries)) }
                current = (key, [e], d)
            }
        }
        if let c = current { out.append(makeGroup(c.key, c.date, c.entries)) }
        return out
    }

    private func makeGroup(_ key: DateComponents, _ d: Date, _ entries: [HistoryEntry]) -> DateGroup {
        DateGroup(id: "\(key.year ?? 0)-\(key.month ?? 0)-\(key.day ?? 0)", title: groupTitle(d), entries: entries)
    }

    private func groupTitle(_ d: Date) -> String {
        let cal = Calendar.current
        let sameYear = cal.isDate(d, equalTo: .now, toGranularity: .year)
        if group == .month {
            return sameYear ? d.formatted(.dateTime.month(.wide)) : d.formatted(.dateTime.month(.wide).year())
        }
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return sameYear ? d.formatted(.dateTime.weekday(.wide).month(.wide).day())
                        : d.formatted(.dateTime.month(.wide).day().year())
    }

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: columnCount)
        let list = shown
        return ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(groups) { g in
                    Section {
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(g.entries) { e in cell(e) }
                        }
                        .padding(.bottom, g.title == nil ? 0 : 12)
                    } header: {
                        if let t = g.title {
                            Text(t)
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(.bar)
                        }
                    }
                }
                Text(list.count == 1 ? "1 Photo" : "\(list.count) Photos")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 20)
            }
            .animation(.easeInOut(duration: 0.25), value: columnCount)
        }
        // pinch: out for bigger photos, in for more at once
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { v in
                    let m = v.magnification / pinchBase
                    if m > 1.3 { stepColumns(-1); pinchBase = v.magnification }
                    else if m < 0.77 { stepColumns(1); pinchBase = v.magnification }
                }
                .onEnded { _ in pinchBase = 1 }
        )
        .sensoryFeedback(.selection, trigger: columnCount)
    }

    private func stepColumns(_ d: Int) {
        let steps = Self.columnSteps
        let i = steps.firstIndex(of: columnCount) ?? 1
        let j = min(max(i + d, 0), steps.count - 1)
        withAnimation(.easeInOut(duration: 0.25)) { columnCount = steps[j] }
    }

    private func cell(_ e: HistoryEntry) -> some View {
        let on = selection.contains(e.id)
        return Button {
            if selecting {
                if on { selection.remove(e.id) } else { selection.insert(e.id) }
            } else {
                open = OpenPhoto(entry: e, data: nil)
            }
        } label: {
            GalleryCell(entry: e, version: history.thumbVersion[e.id] ?? 0, fit: fitThumbs,
                        edited: history.edited[e.id] == true, small: columnCount >= 5,
                        selecting: selecting, selected: on)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !selecting {
                Button("Select", systemImage: "checkmark.circle") {
                    withAnimation { selecting = true; selection = [e.id] }
                }
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    history.duplicate(id: e.id)
                }
                Button("Remove from Effector", systemImage: "minus.circle", role: .destructive) {
                    history.remove(id: e.id)
                }
            }
        }
        .accessibilityLabel(history.edited[e.id] == true ? "Edited photo" : "Photo, not edited")
        .accessibilityHint(selecting ? "Selects the photo." : "Opens the photo in the editor.")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func loadTakenDates() {
        guard sort == .taken else { return }
        takenDates = PhotoLibrary.creationDates(history.entries.map(\.assetId))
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
    /// The whole photo inside the square (Aspect Ratio Grid) instead of filling it.
    let fit: Bool
    let edited: Bool
    /// Many per row: smaller marks.
    let small: Bool
    let selecting: Bool
    let selected: Bool
    @State private var image: UIImage?

    var body: some View {
        Color(white: fit ? 0.06 : 0.1)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    if fit {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .clipped()
            .overlay {
                if selected { Color.white.opacity(0.25) }
            }
            .overlay(alignment: .bottomTrailing) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(small ? .footnote : .title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(selected ? Color.black : Color.white, selected ? Color.white : Color.clear)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .padding(small ? 3 : 6)
                } else if edited {
                    // a small mark on photos that have edits
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: small ? 8 : 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .padding(small ? 3 : 5)
                }
            }
            .task(id: version) { image = HistoryStore.shared.thumbnail(entry.id) }
    }
}
