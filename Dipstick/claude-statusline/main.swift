import Foundation

// Claude Code runs this after each status line update: always print something and exit 0.

_ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
// Global, so that the signal handler can reach it.
nonisolated(unsafe) var group = pid_t()

let input = (try? FileHandle.standardInput.readToEnd()) ?? Data()
let directory = (Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0])).deletingLastPathComponent()
let payload = object(input)
save(payload?["rate_limits"] as? [String: Any])
write(previousOutput() ?? Data((defaultLine(payload) + "\n").utf8), to: STDOUT_FILENO)
exit(0)

func object(_ data: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

/// Every session reports its own last numbers, an idle one old ones, and the input does not say how old.
/// Use only grows within a window, so per window the later reset wins, then the higher use.
// shortcut: an early reset that keeps `resets_at` stays hidden until then; track each session's answers if that happens.
// shortcut: no lock, so of two runs at once the older may win; the next run of the newer session restores it.
func save(_ limits: [String: Any]?) {
    guard var limits else { return }
    let file = directory.appending(path: "claude.json")
    let previous = (try? Data(contentsOf: file)).flatMap(object)?["rate_limits"] as? [String: Any]
    let now = Date.now.timeIntervalSince1970
    var isNew = previous == nil
    for name in ["five_hour", "seven_day"] {
        let kept = window(previous?[name], at: now)
        if let given = window(limits[name], at: now),
           kept.map({ (given.resets, given.used) > ($0.resets, $0.used) }) ?? true {
            isNew = true
        } else {
            limits[name] = kept == nil ? nil : previous?[name]
        }
    }
    // An idle session may repeat its last report without end: the saved numbers keep their time.
    guard isNew else { return }
    let saved: [String: Any] = ["updated_at": Int(now), "rate_limits": limits]
    try? JSONSerialization.data(withJSONObject: saved).write(to: file, options: .atomic)
}

/// Nil also for a window past its reset: it would pass for a current one under a newer `updated_at`.
/// Nil too for a reset more than 8 days away: the later reset wins in `save`, so a wrong one would hide every correct report.
func window(_ value: Any?, at now: Double) -> (resets: Double, used: Double)? {
    guard let window = value as? [String: Any],
          let resets = number(window["resets_at"]), let used = number(window["used_percentage"]),
          resets > now, resets <= now + 8 * 86400
    else { return nil }
    return (resets, used)
}

func number(_ value: Any?) -> Double? {
    // `true` would otherwise pass as 1.
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number.doubleValue
}

/// Output of the status line command that setup replaced; nil when there is nothing of it to print.
func previousOutput() -> Data? {
    guard ProcessInfo.processInfo.environment["DIPSTICK_STATUSLINE"] == nil,
          let data = try? Data(contentsOf: directory.appending(path: "claude-setup.json")),
          let record = object(data),
          // Setup names the configuration directory; without a name it is a setup from before there was one record for each.
          let entry = CommandLine.arguments.count > 1 ? record[CommandLine.arguments[1]] as? [String: Any] : record,
          let line = entry["statusLine"] as? [String: Any],
          line["type"] as? String == "command",
          let command = line["command"] as? String
    else { return nil }
    return run(command)
}

func run(_ command: String) -> Data? {
    // A user may wrap this program in their own command, which would start processes without end.
    setenv("DIPSTICK_STATUSLINE", "1", 1)

    var toCommand = [Int32](repeating: 0, count: 2), fromCommand = [Int32](repeating: 0, count: 2)
    guard pipe(&toCommand) == 0, pipe(&fromCommand) == 0 else { return nil }
    // The command may not read its input.
    _ = fcntl(toCommand[1], F_SETNOSIGPIPE, 1)

    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    posix_spawn_file_actions_adddup2(&actions, toCommand[0], STDIN_FILENO)
    posix_spawn_file_actions_adddup2(&actions, fromCommand[1], STDOUT_FILENO)
    for descriptor in toCommand + fromCommand { posix_spawn_file_actions_addclose(&actions, descriptor) }

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    var unblocked = sigset_t()
    sigemptyset(&unblocked)
    posix_spawnattr_setsigmask(&attributes, &unblocked)
    posix_spawnattr_setpgroup(&attributes, 0)
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK))

    // Held back until the group to kill is known.
    var termination = sigset_t()
    sigemptyset(&termination)
    sigaddset(&termination, SIGTERM)
    sigprocmask(SIG_BLOCK, &termination, nil)

    let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sh"), strdup("-c"), strdup(command), nil]
    var child = pid_t()
    let status = posix_spawn(&child, "/bin/sh", &actions, &attributes, arguments, environ)
    close(toCommand[0])
    close(fromCommand[1])
    guard status == 0 else { return nil }
    group = child
    signal(SIGTERM) { _ in
        killpg(group, SIGKILL)
        _exit(0)
    }
    sigprocmask(SIG_UNBLOCK, &termination, nil)

    // On another thread: the command may fill its output before it reads.
    let writer = toCommand[1], text = input
    Thread.detachNewThread {
        write(text, to: writer)
        close(writer)
    }
    let printed = (try? FileHandle(fileDescriptor: fromCommand[0]).readToEnd()) ?? Data()
    var result: Int32 = 0
    while waitpid(child, &result, 0) < 0, errno == EINTR {}
    return result == 0 && !printed.isEmpty ? printed : nil
}

nonisolated func write(_ data: Data, to descriptor: Int32) {
    data.withUnsafeBytes { bytes in
        var written = 0
        while written < bytes.count {
            let count = Darwin.write(descriptor, bytes.baseAddress! + written, bytes.count - written)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return }
            written += count
        }
    }
}

/// `[Opus] · dipstick · ctx 12% · 5h 76% left · wk 58% left`, without the parts that have no data.
func defaultLine(_ payload: [String: Any]?) -> String {
    func member(_ path: String...) -> Any? {
        path.reduce(payload as Any?) { value, name in (value as? [String: Any])?[name] }
    }
    func name(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let printable = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .control }))
        return printable.isEmpty ? nil : printable
    }
    func percent(_ value: Double) -> Int { Int(min(max(value, 0), 100).rounded(.down)) }
    func left(_ window: String, _ label: String) -> String? {
        number(member("rate_limits", window, "used_percentage")).map { "\(label) \(percent(100 - $0))% left" }
    }

    let parts = [
        name(member("model", "display_name")).map { "[\($0)]" },
        name(member("workspace", "current_dir")).flatMap { name(URL(filePath: $0).lastPathComponent) },
        number(member("context_window", "used_percentage")).map { "ctx \(percent($0))%" },
        left("five_hour", "5h"),
        left("seven_day", "wk"),
    ].compactMap { $0 }
    return parts.isEmpty ? "Dipstick" : parts.joined(separator: " · ")
}
