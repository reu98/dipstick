import Foundation

/// Reads PATH from the user's shell, since an app opened from Finder does not get the terminal's.
nonisolated enum LoginShell {
    struct Result: Equatable {
        let directories: [String]
        /// False when `directories` is the fallback.
        let succeeded: Bool
    }

    static let commonDirectories = ["/opt/homebrew/bin", "/usr/local/bin"]
        + [".local/bin", "bin"].map { URL.homeDirectory.appending(path: $0).path }

    static var accountShell: String {
        getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
    }

    private static let marker = "__DIPSTICK_PATH__"
    // Startup files may print anything, so only the text between the markers counts.
    private static let command = "printf %s \(marker); /usr/bin/printenv PATH; printf %s \(marker)"

    static func read(
        shell: String = accountShell,
        timeLimit: Duration = .seconds(10),
        fallback: [String] = commonDirectories
    ) async -> Result {
        // Interactive too: tools such as nvm add their directory in the interactive startup file.
        if let output = try? await ChildProcess.run(shell, arguments: ["-ilc", command], input: nil, timeLimit: timeLimit),
           output.status == 0 {
            let parts = String(decoding: output.data, as: UTF8.self).components(separatedBy: marker)
            if parts.count >= 3 {
                let path = parts[parts.count - 2].trimmingCharacters(in: .newlines)
                let directories = path.split(separator: ":").map(String.init)
                if !directories.isEmpty { return Result(directories: directories, succeeded: true) }
            }
        }
        return Result(directories: fallback, succeeded: false)
    }
}
