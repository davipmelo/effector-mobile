import SwiftUI

/// Presets tab: My Presets (the user's own, with Save) and the factory categories. Tapping a
/// preset shows it on the photo; Apply (in the bar below, see `TrialConfirmBar`) adds it on top
/// of the layers, so presets stack one Apply at a time.
struct PresetsPanel: View {
    let model: EditorModel
    @State private var engine = EngineService.shared
    @State private var category: String?
    /// Save / Rename: the name being typed (nil: no alert).
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting: PresetInfo?

    static let mine = "My Presets"

    private enum Naming: Equatable {
        case save
        case rename(PresetInfo)
        static func == (a: Naming, b: Naming) -> Bool {
            switch (a, b) {
            case (.save, .save): true
            case (.rename(let x), .rename(let y)): x.id == y.id
            default: false
            }
        }
    }

    private var categories: [String] {
        var seen = Set<String>()
        return [Self.mine] + engine.factoryPresets.map(\.category).filter { seen.insert($0).inserted }
    }

    /// My Presets first when there are any; otherwise the first factory category.
    private var current: String {
        category ?? (engine.userPresets.isEmpty ? categories.dropFirst().first ?? Self.mine : Self.mine)
    }

    private var presets: [PresetInfo] {
        current == Self.mine ? engine.userPresets : engine.factoryPresets.filter { $0.category == current }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            categoryBar
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    if current == Self.mine {
                        SaveTile(enabled: !model.document.layers.isEmpty) {
                            name = nextName
                            naming = .save
                        }
                        if engine.userPresets.isEmpty {
                            Text(model.document.layers.isEmpty
                                 ? "Add effects or presets, then save them here to use on other photos."
                                 : "Save your layers as a preset to use them on other photos.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(width: 220, height: 76, alignment: .leading)
                        }
                    }
                    ForEach(presets, id: \.id) { p in
                        PresetTile(preset: p, image: model.presetThumbs[p.id], selected: model.trialPreset?.id == p.id) {
                            model.tryPreset(p)
                        }
                        .contextMenu {
                            if !p.isFactory {
                                Button("Rename", systemImage: "pencil") {
                                    name = p.name
                                    naming = .rename(p)
                                }
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
            // a new category starts at its first preset, margin included
            .id(current)
        }
        .padding(.vertical, 12)
        // thumbnails of the category on screen, redone after each change to the photo
        .task(id: ThumbRequest(category: current, version: model.documentVersion, ready: model.phase == .ready, count: presets.count)) {
            model.requestPresetThumbs(presets)
        }
        .alert(naming == .save ? "Save Preset" : "Rename Preset", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button(naming == .save ? "Save" : "Rename") { finishNaming() }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        } message: {
            if naming == .save { Text("Your layers, without the crop or canvas, as a preset for other photos.") }
        }
        .confirmationDialog(deleting.map { "Delete “\($0.name)”?" } ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete Preset", role: .destructive) {
                if let p = deleting { delete(p) }
            }
        } message: {
            Text("Photos that already use it keep their layers.")
        }
    }

    /// "My Preset 3": the first number not taken.
    private var nextName: String {
        let names = Set(engine.userPresets.map(\.name))
        var n = engine.userPresets.count + 1
        while names.contains("My Preset \(n)") { n += 1 }
        return "My Preset \(n)"
    }

    private func finishNaming() {
        let typed = name.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, let naming else { return }
        do {
            switch naming {
            case .save:
                try saveUserPreset(name: typed, layersJson: JSONValue.array(model.document.layers).jsonString)
                category = Self.mine
                model.showNotice("“\(typed)” saved to My Presets")
            case .rename(let p):
                try renameUserPreset(id: p.id, name: typed)
            }
        } catch {
            model.showNotice("Couldn't save the preset")
            AppLog.write("preset: \(error)")
        }
        engine.reloadUserPresets()
    }

    private func delete(_ p: PresetInfo) {
        if model.trialPreset?.id == p.id { model.cancelTrial() }
        do { try deleteUserPreset(id: p.id) } catch { AppLog.write("preset delete: \(error)") }
        engine.reloadUserPresets()
    }

    private var categoryBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.self) { c in
                        let on = c == current
                        Button(c) { category = c }
                            .font(.footnote.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(on ? Color.white : Color(white: 0.18), in: .capsule)
                            .foregroundStyle(on ? Color.black : Color.white)
                            .lineLimit(1)
                            .id(c)
                    }
                }
                .padding(.horizontal)
            }
            // coming back to the tab: the chosen category stays in view
            .onAppear { proxy.scrollTo(current, anchor: .center) }
        }
    }

}

private struct ThumbRequest: Equatable {
    var category: String
    var version: Int
    var ready: Bool
    var count: Int
}

/// The first tile of My Presets: saves the current layers as a preset.
private struct SaveTile: View {
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color(white: 0.4), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: 76, height: 76)
                    .overlay { Image(systemName: "plus").font(.title2) }
                Text("Save")
                    .font(.caption2)
                    .foregroundStyle(Color(white: 0.75))
                    .lineLimit(2, reservesSpace: true)
                    .frame(width: 80, alignment: .top)
            }
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel("Save current layers as a preset")
    }
}

/// A preset: the photo with it applied, the name below.
private struct PresetTile: View {
    let preset: PresetInfo
    let image: UIImage?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Color(white: 0.15)
                    .frame(width: 76, height: 76)
                    .overlay {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .transition(.opacity)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.white, lineWidth: selected ? 2 : 0)
                    }
                    .animation(.easeOut(duration: 0.2), value: image)
                Text(preset.name)
                    .font(.caption2)
                    .fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(selected ? Color.white : Color(white: 0.75))
                    .multilineTextAlignment(.center)
                    // always two lines tall (tiles line up); longer names end in "…"
                    .lineLimit(2, reservesSpace: true)
                    .truncationMode(.tail)
                    .frame(width: 80, alignment: .top)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Replaces the editor's tab bar while a preset or an effect is being tried: Cancel, its name, Apply.
struct TrialConfirmBar: View {
    let model: EditorModel
    let name: String

    var body: some View {
        ConfirmBar(title: name, cancel: { model.cancelTrial() }, confirm: { model.applyTrial() })
    }
}

/// ✕ · title · ✓, in place of the tabs (trying a preset or an effect, cropping).
struct ConfirmBar: View {
    let title: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: cancel) {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 64, height: 40)
                    .background(Color(white: 0.18), in: .capsule)
            }
            .accessibilityLabel("Cancel")
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
            Button(action: confirm) {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.black)
                    .frame(width: 64, height: 40)
                    .background(Color.white, in: .capsule)
            }
            .accessibilityLabel("Apply")
        }
        .buttonStyle(.plain)
    }
}
