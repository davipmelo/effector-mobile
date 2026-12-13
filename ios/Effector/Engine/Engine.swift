import Foundation
import UIKit
import Observation

/// The Rust engine, started once in the background when the app opens.
@MainActor @Observable
final class EngineService {
    static let shared = EngineService()

    enum State: Equatable {
        case starting
        case ready
        case failed(String)
    }

    private(set) var state: State = .starting
    private(set) var factoryPresets: [PresetInfo] = []
    private(set) var userPresets: [PresetInfo] = []
    private(set) var catalog: Catalog?
    private(set) var textures: [TextureLibrary.Category] = []
    private var started = false

    private init() {}

    func start() async {
        guard !started else { return }
        started = true
        do {
            let presets = try await Task.detached(priority: .userInitiated) { () throws -> [PresetInfo] in
                let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    .appendingPathComponent("Effector", isDirectory: true)
                let assets = Bundle.main.resourceURL ?? Bundle.main.bundleURL
                _ = try engineInit(supportDir: support.path, assetsDir: assets.path)
                // compile every kernel now, so the first edit is instant (~0.3 s on the iPhone)
                _ = try engineWarmUp()
                return try loadFactoryPresets()
            }.value
            factoryPresets = presets
            reloadUserPresets()
            let dec = JSONDecoder()
            do {
                var c = try dec.decode(Catalog.self, from: Data(try engineCatalogJson().utf8))
                // the engine names a few icons iOS doesn't have (e.g. "ghost"): use a generic one
                for i in c.effects.indices where UIImage(systemName: c.effects[i].symbol) == nil {
                    c.effects[i].symbol = "wand.and.stars"
                }
                catalog = c
            } catch {
                AppLog.write("catalog: \(error)")
            }
            textures = (try? dec.decode([TextureLibrary.Category].self, from: Data(try texturesJson().utf8))) ?? []
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func reloadUserPresets() { userPresets = (try? loadUserPresets()) ?? [] }
}

/// The generated functions under other names (the service has properties with those names).
private func loadUserPresets() throws -> [PresetInfo] { try userPresets() }
private func loadFactoryPresets() throws -> [PresetInfo] { try factoryPresets() }

/// Memory the app is using (what iOS counts against its limit), in MB.
func memoryFootprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}
