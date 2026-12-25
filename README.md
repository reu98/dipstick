# dipstick

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./docs/assets/dipstick-mark-on-dark.svg">
  <img src="./docs/assets/dipstick-mark-on-light.svg" alt="Dipstick logo" height="96">
</picture>

Remaining Claude Code, Codex and Antigravity quota in one macOS widget.

## Features

- Shows the remaining (or used) percentage of each quota window. The large size also shows when each window resets.
- Finds the CLIs you have installed and shows only those. Each one can be turned off in Settings.
- Small, medium and large sizes. The small one shows only the window with the least left per provider.
- Marks old and failed readings instead of guessing a newer number.
- Gets all data by running the official CLIs. It never reads tokens or credential files, and opens no network connections of its own.

## Requirements

- macOS 26 or later on Apple silicon
- Xcode (built with 26.6), with an Apple ID signed in. A free account is enough.
- At least one of these CLIs, signed in:

| CLI | Needs |
| --- | --- |
| Claude Code (`claude`) | A plan with usage limits, such as Pro or Max |
| Codex (`codex`) | A ChatGPT account |
| Antigravity CLI (`agy`) | Version 1.5.22 or later, signed in with a Google account rather than an API key |

## Installation

There is no prebuilt download: you build the app and sign it with your own Apple account.

1. Clone the repo:

   ```bash
   git clone https://github.com/reu98/dipstick.git
   cd dipstick
   ```

2. The project is set to the author's team and IDs, so change them to yours. These steps have not been tried with another team yet; please open an issue if one fails.

   - Replace `io.github.reu98.dipstick` with an ID of your own, such as `com.example.dipstick`, in every file this lists:

     ```bash
     git grep -l io.github.reu98.dipstick -- Dipstick scripts
     ```

     Keep the `group.` prefix and the `.widget` and `.tests` endings.
   - Open `Dipstick/Dipstick.xcodeproj` and select your team for every target under **Signing & Capabilities**.

3. Build and install to `/Applications/Dipstick.app`:

   ```bash
   ./scripts/install.sh
   ```

With a free Apple account the signing approval expires after 7 days. Quit Dipstick and run the script again every week.

## Usage

1. The install script opens Dipstick. The app has no Dock or menu bar icon; open it again, or click the widget, to get its Settings window.
2. Right-click the desktop, choose **Edit Widgets**, then add Dipstick.
3. For Claude Code, click **Set Up Claude Code…** in Settings, then send a message in Claude Code to get the first numbers.

To show used instead of remaining quota, edit the widget and change **Display**.

### What the Claude Code setup changes

Claude Code passes its quota numbers only to its status line command, so Dipstick installs a small helper there. Setup changes only `statusLine` in Claude Code's `settings.json` and keeps a backup, `settings.json.dipstick.bak`, next to it. A status line you already had keeps working.

- The numbers change only while you use Claude Code.
- A repo whose own Claude Code settings define a `statusLine` bypasses the helper, so sessions there do not update the numbers.

### How often it updates

| Provider | Read |
| --- | --- |
| Claude Code | When Claude Code reports new numbers |
| Codex | Every 5 minutes |
| Antigravity | Every 10 minutes |

The refresh button on the medium and large sizes, or **Refresh Now** in Settings, reads sooner, but Antigravity at most once a minute. macOS decides when the widget is redrawn, so it can lag behind.

### Uninstall

Click **Remove Claude Code Setup** in Settings first, which restores your previous status line. Then turn off **Open at Login**, quit Dipstick and delete `/Applications/Dipstick.app`.

## Troubleshooting

- **A CLI is missing:** Dipstick looks in the `PATH` of your login shell. After changing it, click **Refresh Now** in Settings.
- **The widget says "NOT UPDATING":** the app has not written new data for 90 minutes. Open Dipstick, or reinstall it if the 7 days have passed.
- **Anything else:** the log is `~/Library/Logs/Dipstick/dipstick.log`.

## Development

Run the tests, which need no signing:

```bash
xcodebuild -project Dipstick/Dipstick.xcodeproj -scheme DipstickTests -configuration Debug CODE_SIGNING_ALLOWED=NO test
```

[AGENTS.md](./AGENTS.md) has the other build commands, the conventions and the project's boundaries.

## Contributing

Report bugs and suggest changes in [GitHub Issues](https://github.com/reu98/dipstick/issues). Small pull requests are welcome; for a larger change, open an issue first.

## License

[MIT](./LICENSE)
