import SwiftUI

/// Layers tab: the stack (top first, like the desktop) or, after tapping a layer, its settings.
struct LayersPanel: View {
    let model: EditorModel
    /// Height for the list (a header and about five rows).
    let listHeight: CGFloat
    /// Height for the layer settings (they need more room than the list).
    let editorHeight: CGFloat

    var body: some View {
        if let id = model.editingLayerID, let layer = model.document.layer(id: id) {
            LayerEditor(model: model, layer: layer)
                .frame(height: editorHeight)
        } else {
            LayerList(model: model)
                .frame(height: listHeight)
        }
    }
}

// MARK: - The list

private struct LayerList: View {
    let model: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            if model.document.stack.isEmpty {
                Text("Layers").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .frame(height: 40)
                Text("No layers yet. Apply a preset or add an effect.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LayerRows(model: model, title: "Layers", layers: model.document.stack, groupID: nil) { EmptyView() }
            }
        }
    }
}

/// Rows of layers (the top level, or a group's): eye, name, tap to open, touch and hold to drag
/// into a new place, swipe for Duplicate / Delete. Select picks several to delete or group.
/// `top` goes above, in the same scrolling list (a preset's opacity).
struct LayerRows<Top: View>: View {
    let model: EditorModel
    let title: String
    let layers: [Layer]
    /// The group these rows belong to (nil: the top level).
    let groupID: String?
    @ViewBuilder let top: () -> Top
    @State private var selecting = false
    @State private var selection: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            List {
                if Top.self != EmptyView.self {
                    VStack(spacing: 10) { top() }
                        .padding(.vertical, 10)
                        .listRowBackground(Color(white: 0.08))
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowSeparator(.hidden)
                        .moveDisabled(true)
                }
                HStack {
                    Text(title).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(selecting ? "Done" : "Select") {
                        withAnimation {
                            selecting.toggle()
                            selection = []
                        }
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                }
                .frame(height: 30)
                .listRowBackground(Color(white: 0.08))
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .listRowSeparator(.hidden)
                .moveDisabled(true)
                // touch and hold a row, then drag it (no edit mode needed)
                ForEach(orderBinding, editActions: .move) { $layer in
                    LayerRow(layer: layer, selecting: selecting, selected: selection.contains(layer.id)) {
                        model.edit { $0.updateLayer(id: layer.id) { $0.enabled.toggle() } }
                    }
                    .contentShape(.rect)
                    .onTapGesture {
                        if selecting {
                            if selection.contains(layer.id) { selection.remove(layer.id) } else { selection.insert(layer.id) }
                        } else {
                            model.editingLayerID = layer.id
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            model.edit { $0.removeLayer(id: layer.id) }
                        }
                        // the app's white tint would otherwise paint it white on white
                        .tint(.red)
                        Button("Duplicate", systemImage: "plus.square.on.square") {
                            model.edit { $0.duplicateLayer(id: layer.id) }
                        }
                        .tint(.gray)
                    }
                    .listRowBackground(selection.contains(layer.id) ? Color(white: 0.17) : Color(white: 0.08))
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                }
                .moveDisabled(selecting)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 10)
            if selecting {
                selectionBar
            }
        }
        .onChange(of: layers.map(\.id)) { _, ids in
            selection.formIntersection(ids)
        }
    }

    /// The rows' order: a drag sets the list in its new order (one undo step).
    private var orderBinding: Binding<[Layer]> {
        Binding(get: { layers }, set: { new in
            guard new.map(\.id) != layers.map(\.id) else { return }
            let gid = groupID
            model.edit { $0.reorder(new, in: gid) }
        })
    }

    /// Actions on the chosen layers.
    private var selectionBar: some View {
        HStack(spacing: 12) {
            Button(role: .destructive) {
                let ids = selection
                model.edit { $0.removeLayers(ids: ids) }
                selection = []
                selecting = false
            } label: {
                Label("Delete", systemImage: "trash")
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            Button {
                let ids = selection
                model.edit { $0.groupLayers(ids: ids, in: groupID) }
                selection = []
                selecting = false
            } label: {
                Label("Group", systemImage: "square.stack.3d.up")
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.bordered)
        }
        .font(.subheadline.weight(.semibold))
        .disabled(selection.isEmpty)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(white: 0.08))
    }
}

private struct LayerRow: View {
    let layer: Layer
    let selecting: Bool
    let selected: Bool
    let toggleVisible: () -> Void
    @State private var engine = EngineService.shared

    private var symbol: String {
        layer.isGroup ? "square.stack.3d.up" : (engine.catalog?.effect(layer.effectID)?.symbol ?? "sparkles")
    }

    private var detail: String? {
        var parts: [String] = []
        if layer.isGroup { parts.append("\(layer.children.count) layers") }
        if layer.blend != "normal" { parts.append(engine.catalog?.blendLabel(layer.blend) ?? layer.blend) }
        if layer.opacity < 0.995 { parts.append("\(Int((layer.opacity * 100).rounded()))%") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.white : Color.gray)
                    .frame(width: 32, height: 44)
            } else {
                Button(action: toggleVisible) {
                    Image(systemName: layer.enabled ? "eye" : "eye.slash")
                        .font(.body)
                        .foregroundStyle(layer.enabled ? Color.white : Color.gray)
                        .frame(width: 32, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(layer.enabled ? "Hide layer" : "Show layer")
            }
            Image(systemName: symbol)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(layer.name)
                    .font(.subheadline)
                    .foregroundStyle(layer.enabled ? Color.white : Color.gray)
                    .lineLimit(1)
                if let detail {
                    Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if !selecting {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 44)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - One layer's settings

struct LayerEditor: View {
    let model: EditorModel
    let layer: Layer
    @State private var engine = EngineService.shared
    @State private var renaming = false
    @State private var newName = ""

    private var effect: Catalog.Effect? { layer.isGroup ? nil : engine.catalog?.effect(layer.effectID) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color(white: 0.18))
            if layer.isGroup {
                LayerRows(model: model, title: "Layers in this group", layers: layer.children, groupID: layer.id) { common }
                    .id(layer.id)
            } else {
                effectSettings
            }
        }
        .alert("Rename Layer", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { model.edit { $0.updateLayer(id: layer.id) { $0.name = name } } }
            }
        }
    }

    /// Opacity and blend, for any layer.
    @ViewBuilder private var common: some View {
        ParamSlider(label: "Opacity", value: layer.opacity * 100, min: 0, max: 100, def: 100, step: 1, unit: "%", curve: 1) { v, live in
            set(key: "opacity", live: live) { $0.opacity = v / 100 }
        } onEnd: { model.endLive() }
        blendRow
    }

    private var effectSettings: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    common
                    if let effect, !effect.looks.isEmpty {
                        LooksRow(looks: effect.looks, current: layer.look) { model.applyLook(layerID: layer.id, lookID: $0) }
                    }
                    if let effect {
                        ParamSections(model: model, layer: layer, effect: effect)
                    } else if !layer.isGroup {
                        Text("This effect isn't available on iPhone.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                model.endLive()
                model.editingLayerID = model.document.parent(of: layer.id)?.id
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 40)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            Text(layer.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.edit { $0.updateLayer(id: layer.id) { $0.enabled.toggle() } }
            } label: {
                Image(systemName: layer.enabled ? "eye" : "eye.slash")
                    .frame(width: 40, height: 40)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(layer.enabled ? "Hide layer" : "Show layer")
            Menu {
                Button("Duplicate", systemImage: "plus.square.on.square") { model.edit { $0.duplicateLayer(id: layer.id) } }
                Button("Rename", systemImage: "pencil") {
                    newName = layer.name
                    renaming = true
                }
                if layer.isGroup {
                    Button("Ungroup", systemImage: "square.stack.3d.up.slash") {
                        let id = layer.id
                        model.editingLayerID = model.document.parent(of: id)?.id
                        model.edit { $0.ungroup(id: id) }
                    }
                }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    let id = layer.id
                    model.editingLayerID = model.document.parent(of: id)?.id
                    model.edit { $0.removeLayer(id: id) }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 40, height: 40)
                    .contentShape(.rect)
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
    }

    private var blendRow: some View {
        HStack {
            Text("Blend").font(.subheadline)
            Spacer()
            Menu {
                Picker("Blend", selection: Binding(get: { layer.blend }, set: { v in model.edit { $0.updateLayer(id: layer.id) { $0.blend = v } } })) {
                    ForEach(engine.catalog?.blendModes ?? []) { m in
                        Text(m.label).tag(m.id)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(engine.catalog?.blendLabel(layer.blend) ?? layer.blend)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .font(.subheadline)
                .foregroundStyle(Color(white: 0.85))
            }
        }
    }

    private func set(key: String, live: Bool, _ change: @escaping (inout Layer) -> Void) {
        let id = layer.id
        if live {
            model.editLive(key: "\(id).\(key)") { $0.updateLayer(id: id, change) }
        } else {
            model.edit { $0.updateLayer(id: id, change) }
        }
    }
}

/// The effect's looks as chips; tapping one sets the layer to it.
private struct LooksRow: View {
    let looks: [Catalog.Look]
    let current: String?
    let apply: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Looks").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(looks) { l in
                        let on = l.id == current
                        Button(l.name) { apply(l.id) }
                            .font(.footnote.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(on ? Color.white : Color(white: 0.18), in: .capsule)
                            .foregroundStyle(on ? Color.black : Color.white)
                            .lineLimit(1)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}
