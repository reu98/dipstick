import Foundation

nonisolated enum GroupContainerProbe {
    enum File: String {
        case app = "probe-app.txt"
        case widget = "probe-widget.txt"
    }

    static func write(_ file: File) throws -> String {
        let value = "\(UUID().uuidString) \(Date().ISO8601Format())"
        try value.write(to: url(file), atomically: true, encoding: .utf8)
        return value
    }

    static func read(_ file: File) throws -> String {
        try String(contentsOf: url(file), encoding: .utf8)
    }

    private static func url(_ file: File) throws -> URL {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.io.github.reu98.dipstick"
        ) else { throw CocoaError(.fileNoSuchFile) }
        return container.appending(path: file.rawValue)
    }
}
