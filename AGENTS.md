# dipstick

macOS WidgetKit widget showing the remaining quota and reset times of Claude Code, Codex and Antigravity CLI (`agy`). A non-sandboxed background app runs the official CLIs and writes a JSON snapshot to the app group container; the sandboxed widget only reads that snapshot. Swift, SwiftUI, WidgetKit.

## Commands

Run from the repo root.

```sh
# Unit tests, no signing needed
xcodebuild -project Dipstick/Dipstick.xcodeproj -scheme DipstickTests -configuration Debug CODE_SIGNING_ALLOWED=NO test

# Compile check, no signing needed: app, widget and statusline helper.
# The separate build folder keeps unsigned output from overwriting the signed app.
xcodebuild -project Dipstick/Dipstick.xcodeproj -scheme Dipstick -configuration Debug -derivedDataPath "$TMPDIR/dipstick-unsigned" CODE_SIGNING_ALLOWED=NO build

# Development: full signed app with the widget embedded (add -allowProvisioningUpdates if a provisioning profile is missing).
# Settings has sample buttons in this build.
xcodebuild -project Dipstick/Dipstick.xcodeproj -scheme Dipstick -configuration Debug build

# Everyday use: signed Release build that replaces /Applications/Dipstick.app.
# Quit Dipstick first. Repeat weekly: the free account's signing approval expires after 7 days.
./scripts/install.sh
```

There is no linter.

## Conventions

- Swift and Apple frameworks only, no third-party dependencies.
- Interface text is English only.
- Provider-specific parsing stays in one adapter per provider, all returning the same model. The widget and the snapshot format must not know about a specific provider's source.
- Collection code (CLI detection, adapters, store) must not import WidgetKit.
- Show quota numbers as the source reports them: never interpolate between readings or guess a value after a reset time.

## Boundaries

- Never read provider tokens, keychain items, cookies or credential files, and never open network connections from the app, the widget or the statusline helper. All data comes through the unmodified official CLIs.
- The widget runs no processes and reads nothing outside the group container. Anything it needs goes in the snapshot.
- Run provider CLIs by absolute path with fixed arguments, never through a shell string built from external data.
- Routine `agy usage --json` reads are at least 10 minutes apart; manual refreshes at least 60 seconds apart. Do not make this configurable: more frequent calls risk the user's Antigravity access.
- The app never edits Claude Code's `settings.json` without user confirmation, and then only the `statusLine` key, after a backup.
- `claude-statusline` runs after every Claude Code message: keep it fast, always print and exit 0, even on bad input. It prints one line, except that the output of the user's own status line command is printed unchanged.
- The app has no Dock icon, no menu bar icon and no window except Settings.

## Gotchas

- The Xcode project uses synchronized folders: a file added to a target's folder joins that target automatically. Do not add file entries to `project.pbxproj`.
- `Dipstick/Shared/` compiles into the app, the widget and the tests, not into `claude-statusline`.
- `Dipstick/Collection/` compiles into the app and the tests, not into the widget.
- Child processes get the stored PATH, not the app's, and are ended as a whole process group.
- Tests must never run a provider CLI: use stand-in sources and temporary directories.
- Tests run the built statusline helper. It writes next to itself, so only ever run a copy in a temporary directory.
- The app target defaults to `MainActor` isolation; the widget and `claude-statusline` do not. Code in `Shared/` therefore gets different isolation per target, so mark it explicitly (for example `nonisolated`) where it matters.
- The widget's bundle ID must start with the app's bundle ID, compared case-sensitively, or embedding fails with "Embedded binary's bundle identifier is not prefixed".
- An app launched from Finder does not inherit the terminal's `PATH`, so finding a CLI must not rely on the process environment.

## Read when needed

- When implementing or changing behavior: read the relevant section of `docs/srs.md`, the full requirements. It is gitignored and exists only on the maintainer's machine; if it is missing, ask instead of guessing. Do not cite its requirement IDs in code or commits.
