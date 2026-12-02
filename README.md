# Ghostty Tabs

Search your open [Ghostty](https://ghostty.org) tabs and splits from macOS Spotlight. Pick one and Ghostty jumps to it.

A tiny background app (no Dock icon) reads your open terminals through Ghostty's AppleScript support every few seconds. It adds each one to Spotlight with its title and working directory. Opening a result focuses that exact tab/split.

This is an unofficial helper, not affiliated with the Ghostty project.

## Requirements

- macOS 14+
- Ghostty 1.3+ (needs its AppleScript support)
- Xcode or the Command Line Tools (`swiftc`)

## Install

```sh
./build.sh                               # builds and copies to ~/Applications/Ghostty Tabs.app
open ~/Applications/"Ghostty Tabs.app"
```

The first time it runs, macOS asks whether Ghostty Tabs may control Ghostty. Click **Allow**.

To start it at login, add it in **System Settings → General → Login Items**.

## Searching

Spotlight matches the start of words, not fuzzy patterns. To help, each tab also gets these search words:

- its title, with status glyphs like `✳ ◐` stripped
- the last two folders of its working directory
- names split apart (`QuantBench` → `quant`, `bench`; `world_pretraining` → `world`, `pretraining`)
- initials (`QuantBench` → `qb`)

Search covers titles and folders only, not what's in the terminal.

## Debugging

```sh
B=~/Applications/"Ghostty Tabs.app"/Contents/MacOS/GhosttyTabs
$B --list          # terminals and the search words they'd get
$B --query quant   # search the indexed items
$B --focus <id>    # focus a terminal by id
```

## Uninstall

```sh
pkill -x GhosttyTabs   # removes its Spotlight entries on quit
rm -rf ~/Applications/"Ghostty Tabs.app"
```

## License

MIT
