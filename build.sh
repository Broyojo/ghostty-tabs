#!/bin/sh
# Builds "Ghostty Tabs.app" and installs it to ~/Applications.
set -eu
cd "$(dirname "$0")"

APP="build/Ghostty Tabs.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
    -o "$APP/Contents/MacOS/GhosttyTabs" Sources/main.swift
codesign --force --sign - "$APP"

DEST="$HOME/Applications/Ghostty Tabs.app"
mkdir -p "$HOME/Applications"
pkill -x GhosttyTabs 2>/dev/null && sleep 1 || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"
echo "Installed: $DEST"
