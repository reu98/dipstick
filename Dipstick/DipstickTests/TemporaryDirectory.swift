import Foundation

struct TemporaryDirectory {
    let url = FileManager.default.temporaryDirectory.appending(path: "dipstick-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func path(_ name: String) -> String { url.appending(path: name).path }

    @discardableResult
    func script(_ name: String, _ body: String = "", executable: Bool = true) throws -> String {
        let path = path(name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: path)
        return path
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}
