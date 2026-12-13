import Foundation

/// A few lines about what the app was doing, in the engine's log file
/// (Application Support/Effector/effector.log), to find out what happened after a crash.
enum AppLog {
    private static let queue = DispatchQueue(label: "effector.log")
    private static let maxBytes = 256 * 1024

    static func write(_ line: String) {
        let text = "[\(Date().formatted(.iso8601))] app: \(line)\n"
        queue.async {
            guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("Effector", isDirectory: true) else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("effector.log")
            // start over when it gets long
            if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes {
                try? FileManager.default.removeItem(at: url)
            }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(Data(text.utf8))
                try? h.close()
            } else {
                try? Data(text.utf8).write(to: url)
            }
        }
    }
}
