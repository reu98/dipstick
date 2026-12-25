import Foundation

/// Reads PATH and CLAUDE_CONFIG_DIR from the user's shell, since an app opened from Finder does not get the terminal's.
nonisolated enum LoginShell {
    struct Result: Equatable {
        let directories: [String]
        /// False when `directories` is the fallback.
        let succeeded: Bool
        /// `CLAUDE_CONFIG_DIR` if the shell has it as an absolute path.
        var configDirectory: String? = nil
    }

    static let commonDirectories = ["/opt/homebrew/bin", "/usr/local/bin"]
        + [".local/bin", "bin"].map { URL.homeDirectory.appending(path: $0).path }

    static var accountShell: String {
        getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
    }

    private static let marker = "__DIPSTICK_PATH__"
    // Startup files may print anything, so only the text between the markers counts.
    private static let command = ["PATH", "CLAUDE_CONFIG_DIR"]
        .map { "printf %s \(marker); /usr/bin/printenv \($0); " }.joined() + "printf %s \(marker)"

    static func read(
        shell: String = accountShell,
        timeLimit: Duration = .seconds(10),
        fallback: [String] = commonDirectories
    ) async -> Result {
        // Interactive too: tools such as nvm add their directory in the interactive startup file.
        if let output = try? await ChildProcess.run(shell, arguments: ["-ilc", command], input: nil, timeLimit: timeLimit),
           output.status == 0 {
            let parts = String(decoding: output.data, as: UTF8.self).components(separatedBy: marker)
            if parts.count >= 4 {
                let path = parts[parts.count - 3].trimmingCharacters(in: .newlines)
                let directories = path.split(separator: ":").map(String.init)
                // Only the line break that `printenv` adds: a path may end in a space.
                let config = String(parts[parts.count - 2].dropLast())
                if !directories.isEmpty {
                    return Result(
                        directories: directories, succeeded: true,
                        configDirectory: config.hasPrefix("/") ? config : nil
                    )
                }
            }
        }
        return Result(directories: fallback, succeeded: false)
    }
}
