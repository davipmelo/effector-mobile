import Foundation

/// Starts the Rust engine once: data folder in Application Support, read-only assets in the bundle.
enum Engine {
    static func start() throws -> EngineInfo {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Effector", isDirectory: true)
        let assets = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        return try engineInit(supportDir: support.path, assetsDir: assets.path)
    }
}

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

/// Memory iOS still lets the app use before it is killed, in MB.
func memoryAvailableMB() -> Double { Double(os_proc_available_memory()) / 1_048_576 }

/// Samples the memory footprint until stopped and keeps the peak.
final class PeakMemory: @unchecked Sendable {
    private var peak: Double = 0
    private var running = true
    private let lock = NSLock()

    init() {
        peak = memoryFootprintMB()
        Thread.detachNewThread { [self] in
            while lock.withLock({ running }) {
                let m = memoryFootprintMB()
                lock.withLock { peak = max(peak, m) }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
    }

    func stop() -> Double {
        lock.withLock {
            running = false
            return peak
        }
    }
}
