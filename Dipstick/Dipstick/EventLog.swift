import Foundation

/// A log failure is ignored: it must never affect the app.
enum EventLog {
    static func write(_ message: String) {
        let manager = FileManager.default
        let directory = URL.libraryDirectory.appending(path: "Logs/Dipstick")
        let url = directory.appending(path: "dipstick.log")
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)

        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size >= 1_000_000 {
            let old = directory.appending(path: "dipstick.log.1")
            try? manager.removeItem(at: old)
            try? manager.moveItem(at: url, to: old)
        }
        if !manager.fileExists(atPath: url.path) { manager.createFile(atPath: url.path, contents: nil) }

        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data("\(Date().ISO8601Format()) \(message)\n".utf8))
    }
}
