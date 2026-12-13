import Foundation
import Observation
import UIKit

/// One edited photo in the Gallery. The photo itself stays in the Photos app; only its
/// identifier and the edits are kept here.
struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var assetId: String
    var createdAt: Date
    var updatedAt: Date
    /// `DocumentState` JSON.
    var document: String

    /// Has edits (layers, a crop or a canvas).
    var isEdited: Bool { EditDocument(json: document).isEdited }
}

/// The Gallery's history: `history.json` and `thumbs/<id>.jpg` in Application Support.
@MainActor @Observable
final class HistoryStore {
    static let shared = HistoryStore()

    private(set) var entries: [HistoryEntry] = []
    /// Bumps when a thumbnail file changes (the grid reloads it).
    private(set) var thumbVersion: [UUID: Int] = [:]
    /// Which entries have edits (kept up to date, so the Gallery doesn't parse every document).
    private(set) var edited: [UUID: Bool] = [:]

    private let dir: URL
    private var file: URL { dir.appendingPathComponent("history.json") }
    private var thumbsDir: URL { dir.appendingPathComponent("thumbs", isDirectory: true) }

    private init() {
        dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            .map { $0.appendingPathComponent("Effector", isDirectory: true) } ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: thumbsDir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: file), let v = try? decoder.decode([HistoryEntry].self, from: d) {
            entries = v
        }
        for e in entries { edited[e.id] = e.isEdited }
        sort()
    }

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private func sort() { entries.sort { $0.updatedAt > $1.updatedAt } }

    private func persist() {
        guard let d = try? encoder.encode(entries) else { return }
        try? d.write(to: file, options: .atomic)
    }

    /// A new edit of this photo. Importing the same photo again makes another, independent edit.
    func newEntry(forAsset assetId: String) -> HistoryEntry {
        let now = Date()
        let e = HistoryEntry(id: UUID(), assetId: assetId, createdAt: now, updatedAt: now, document: EditDocument.empty.json)
        entries.insert(e, at: 0)
        edited[e.id] = false
        persist()
        return e
    }

    /// A copy of an edit (same photo, same edits, thumbnail included), placed first.
    func duplicate(id: UUID) {
        guard let src = entries.first(where: { $0.id == id }) else { return }
        let now = Date()
        let e = HistoryEntry(id: UUID(), assetId: src.assetId, createdAt: now, updatedAt: now, document: src.document)
        try? FileManager.default.copyItem(at: thumbURL(src.id), to: thumbURL(e.id))
        entries.insert(e, at: 0)
        edited[e.id] = edited[src.id]
        persist()
    }

    /// Copies of several edits.
    func duplicate(ids: [UUID]) {
        for id in ids { duplicate(id: id) }
    }

    /// Takes these out of the Gallery (the photos stay in the Photos library).
    func remove(ids: Set<UUID>) {
        for id in ids {
            try? FileManager.default.removeItem(at: thumbURL(id))
            edited[id] = nil
        }
        entries.removeAll { ids.contains($0.id) }
        persist()
    }

    func save(id: UUID, document: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].document != document else { return }
        entries[i].document = document
        entries[i].updatedAt = Date()
        edited[id] = entries[i].isEdited
        sort()
        persist()
    }

    func remove(id: UUID) {
        entries.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: thumbURL(id))
        persist()
    }

    /// Drops entries whose photo is gone from the Photos library (agreed with the user).
    func removeMissing(existing: Set<String>) {
        let gone = entries.filter { !existing.contains($0.assetId) }
        guard !gone.isEmpty else { return }
        for e in gone { try? FileManager.default.removeItem(at: thumbURL(e.id)) }
        entries.removeAll { !existing.contains($0.assetId) }
        persist()
    }

    func thumbURL(_ id: UUID) -> URL { thumbsDir.appendingPathComponent("\(id.uuidString).jpg") }

    func thumbnail(_ id: UUID) -> UIImage? { UIImage(contentsOfFile: thumbURL(id).path) }

    func setThumbnail(_ id: UUID, jpeg: Data) {
        try? jpeg.write(to: thumbURL(id), options: .atomic)
        thumbVersion[id, default: 0] += 1
    }
}
