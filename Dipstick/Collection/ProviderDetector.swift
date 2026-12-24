import Foundation

nonisolated enum ProviderDetector {
    /// Provider ID, which is also the CLI's name, to the path found. Links are not resolved.
    static func detect(_ ids: [String], in directories: [String]) -> [String: String] {
        let manager = FileManager.default
        var found: [String: String] = [:]
        for directory in directories where directory.hasPrefix("/") {
            for id in ids where found[id] == nil {
                let path = (directory as NSString).appendingPathComponent(id)
                var isDirectory: ObjCBool = false
                if manager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
                   manager.isExecutableFile(atPath: path) {
                    found[id] = path
                }
            }
        }
        return found
    }
}
