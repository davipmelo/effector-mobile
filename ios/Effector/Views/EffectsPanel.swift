import SwiftUI

/// Effects tab: every effect in one list, in sections by category (the header stays on top while
/// its section scrolls). The chips on top jump to a category and light up for the one on screen.
/// Tapping an effect shows it on the photo; Apply (in the bar below) adds it on top of the layers,
/// and the list stays open to add more.
struct EffectsPanel: View {
    let model: EditorModel
    @State private var engine = EngineService.shared
    /// The category on screen; kept while the editor is open, so coming back shows the same place.
    @Binding var category: String?
    /// Categories whose rows are on screen (to light up the right chip while scrolling).
    @State private var visible: Set<String> = []
    /// A chip was tapped: the list is scrolling there, so the scroll doesn't fight the chip.
    @State private var jumping = false

    private var categories: [Catalog.Category] {
        let used = Set(engine.catalog?.effects.filter(\.listed).map(\.category) ?? [])
        return (engine.catalog?.categories ?? []).filter { used.contains($0.id) }
    }

    private var current: String? { category ?? categories.first?.id }

    private func effects(_ c: String) -> [Catalog.Effect] {
        (engine.catalog?.effects ?? []).filter { $0.category == c && $0.listed }
    }

    var body: some View {
        ScrollViewReader { list in
            VStack(alignment: .leading, spacing: 4) {
                categoryBar { id in
                    jumping = true
                    category = id
                    withAnimation(.easeInOut(duration: 0.3)) { list.scrollTo("section-\(id)", anchor: .top) }
                    Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        jumping = false
                    }
                }
                .padding(.top, 8)
                List {
                    ForEach(categories) { c in
                        Section {
                            ForEach(effects(c.id)) { e in
                                row(e)
                                    .onAppear { visible.insert(c.id); follow() }
                                    .onDisappear { visible.remove(c.id); follow() }
                            }
                        } header: {
                            Text(c.label.uppercased())
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 3)
                                .background(Color(white: 0.08))
                                .listRowInsets(EdgeInsets())
                        }
                        .id("section-\(c.id)")
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 10)
                .environment(\.defaultMinListHeaderHeight, 0)
                .contentMargins(.top, 0, for: .scrollContent)
                .onAppear {
                    if let category, category != categories.first?.id {
                        list.scrollTo("section-\(category)", anchor: .top)
                    }
                }
            }
        }
    }

    /// The chip follows the list: the first category (in order) with rows on screen.
    private func follow() {
        guard !jumping, let first = categories.first(where: { visible.contains($0.id) }) else { return }
        if category != first.id { category = first.id }
    }

    private func row(_ e: Catalog.Effect) -> some View {
        let on = model.trialEffectID == e.id
        return Button { model.tryEffect(id: e.id, name: e.name) } label: {
            HStack(spacing: 12) {
                Image(systemName: e.symbol)
                    .font(.body)
                    .frame(width: 28)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(.subheadline).lineLimit(1)
                    if !e.summary.isEmpty {
                        Text(e.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if on {
                    Image(systemName: "eye.fill")
                        .font(.footnote)
                        .foregroundStyle(.white)
                }
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Try \(e.name)")
        .accessibilityHint(e.summary)
        .accessibilityAddTraits(on ? .isSelected : [])
        .listRowBackground(on ? Color(white: 0.17) : Color(white: 0.08))
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    private func categoryBar(jump: @escaping (String) -> Void) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories) { c in
                        let on = c.id == current
                        Button { jump(c.id) } label: {
                            Label(c.label, systemImage: c.symbol)
                                .labelStyle(.titleAndIcon)
                        }
                        .font(.caption.weight(on ? .semibold : .regular))
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .background(on ? Color.white : Color(white: 0.18), in: .capsule)
                        .foregroundStyle(on ? Color.black : Color.white)
                        .lineLimit(1)
                        .id(c.id)
                    }
                }
                .padding(.horizontal)
            }
            .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
            // the lit chip stays in view while the list scrolls
            .onChange(of: current) { _, c in
                if let c { withAnimation { proxy.scrollTo(c, anchor: .center) } }
            }
        }
    }
}
