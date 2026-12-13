import SwiftUI

/// Presets tab: tapping a preset shows it on the photo; Apply (in the bar below, see
/// `TrialConfirmBar`) adds it on top of the layers, so presets stack one Apply at a time.
struct PresetsPanel: View {
    let model: EditorModel
    @State private var engine = EngineService.shared
    @State private var category: String?

    private var categories: [String] {
        var seen = Set<String>()
        return engine.factoryPresets.map(\.category).filter { seen.insert($0).inserted }
    }

    private var presets: [PresetInfo] {
        let c = category ?? categories.first
        return engine.factoryPresets.filter { $0.category == c }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            categoryBar
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(presets, id: \.id) { p in
                        PresetTile(preset: p, image: model.presetThumbs[p.id], selected: model.trialPreset?.id == p.id) {
                            model.tryPreset(p)
                        }
                    }
                }
                .padding(.horizontal)
            }
            // a new category starts at its first preset, margin included
            .id(category ?? categories.first ?? "")
        }
        .padding(.vertical, 12)
        // thumbnails of the category on screen, redone after each change to the photo
        .task(id: ThumbRequest(category: category ?? categories.first ?? "", version: model.documentVersion, ready: model.phase == .ready)) {
            model.requestPresetThumbs(presets)
        }
    }

    private var categoryBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.self) { c in
                        let on = c == (category ?? categories.first)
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
            .onAppear {
                if let category { proxy.scrollTo(category, anchor: .center) }
            }
        }
    }

}

private struct ThumbRequest: Equatable {
    var category: String
    var version: Int
    var ready: Bool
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
