// Ghostty Tabs: indexes open Ghostty terminals into Spotlight and focuses
// the matching terminal when a Spotlight result is opened.

import AppKit
import CoreSpotlight
import UniformTypeIdentifiers

let ghosttyBundleID = "com.mitchellh.ghostty"
let domainID = "ghostty-terminals"
let pollInterval: TimeInterval = 3

struct Terminal: Equatable {
    let id: String
    let title: String
    let cwd: String
}

// MARK: - Ghostty via AppleScript

enum Ghostty {
    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: ghosttyBundleID).isEmpty
    }

    /// Lists open terminals. Returns nil on failure (e.g. permission denied).
    static func terminals() -> [Terminal]? {
        // Never launch Ghostty just to look at it.
        guard isRunning else { return [] }
        let src = """
        tell application id "\(ghosttyBundleID)"
            return {id, name, working directory} of every terminal
        end tell
        """
        var err: NSDictionary?
        guard let result = NSAppleScript(source: src)?.executeAndReturnError(&err),
              result.numberOfItems == 3 else {
            if let err { NSLog("GhosttyTabs: list failed: \(err)") }
            return nil
        }
        func strings(_ i: Int) -> [String] {
            guard let list = result.atIndex(i) else { return [] }
            if list.numberOfItems == 0, let s = list.stringValue { return [s] } // single item
            return (0..<list.numberOfItems).map { list.atIndex($0 + 1)?.stringValue ?? "" }
        }
        let ids = strings(1), names = strings(2), cwds = strings(3)
        guard ids.count == names.count, ids.count == cwds.count else { return nil }
        return ids.indices.map { Terminal(id: ids[$0], title: names[$0], cwd: cwds[$0]) }
    }

    @discardableResult
    static func focus(id: String) -> Bool {
        let safe = id.replacingOccurrences(of: "\"", with: "")
        let src = """
        tell application id "\(ghosttyBundleID)"
            focus (first terminal whose id is "\(safe)")
            activate
        end tell
        """
        var err: NSDictionary?
        NSAppleScript(source: src)?.executeAndReturnError(&err)
        if let err {
            NSLog("GhosttyTabs: focus failed: \(err)")
            NSRunningApplication.runningApplications(withBundleIdentifier: ghosttyBundleID)
                .first?.activate()
            return false
        }
        return true
    }
}

// MARK: - Text helpers

let home = FileManager.default.homeDirectoryForCurrentUser.path

func prettyPath(_ p: String) -> String {
    if p == home { return "~" }
    if p.hasPrefix(home + "/") { return "~" + p.dropFirst(home.count) }
    return p
}

/// Strips status glyphs that programs (e.g. Claude Code's spinner) prefix to titles.
func cleanTitle(_ raw: String) -> String {
    let keep = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "~/."))
    var s = Substring(raw)
    while let c = s.unicodeScalars.first, !keep.contains(c) {
        s = s.dropFirst()
    }
    return s.trimmingCharacters(in: .whitespaces)
}

/// "QuantBench" -> ["Quant", "Bench"], "world_pretraining" -> ["world", "pretraining"]
func wordParts(_ s: String) -> [String] {
    var parts: [String] = []
    for chunk in s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
        var cur = ""
        var prev: Character?
        for ch in chunk {
            let boundary = prev.map { p in
                (p.isLowercase && ch.isUppercase) || (p.isLetter && ch.isNumber) || (p.isNumber && ch.isLetter)
            } ?? false
            if boundary, !cur.isEmpty { parts.append(cur); cur = "" }
            cur.append(ch)
            prev = ch
        }
        if !cur.isEmpty { parts.append(cur) }
    }
    return parts
}

func keywords(title: String, cwd: String) -> [String] {
    var out = Set<String>()
    var sources = [title]
    // Last two path components, e.g. cs7001, mp3 (skip generic ones like code/projects)
    let rel = cwd.hasPrefix(home) ? String(cwd.dropFirst(home.count)) : cwd
    sources += rel.split(separator: "/").suffix(2).map(String.init)
        .filter { !["code", "projects", "src", "repos", "Documents"].contains($0) }
    for src in sources where !src.isEmpty {
        out.insert(src.lowercased())
        let parts = wordParts(src)
        for p in parts where p.count > 1 { out.insert(p.lowercased()) }
        if parts.count > 1 {
            out.insert(parts.compactMap(\.first).map(String.init).joined().lowercased())
        }
    }
    out.insert("ghostty")
    out.insert("terminal")
    return Array(out)
}

// MARK: - Spotlight indexing

final class Indexer {
    private var indexed: [String: Terminal] = [:]
    private let index = CSSearchableIndex.default()
    private var timer: Timer?

    func start() {
        index.deleteSearchableItems(withDomainIdentifiers: [domainID]) { _ in
            DispatchQueue.main.async { self.sync() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.sync()
        }
        // Resync as soon as Ghostty launches or quits.
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == ghosttyBundleID {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.sync() }
                }
            }
        }
    }

    func clearAll(completion: @escaping () -> Void) {
        index.deleteSearchableItems(withDomainIdentifiers: [domainID]) { _ in completion() }
    }

    func sync() {
        guard let current = Ghostty.terminals() else { return }
        var byID: [String: Terminal] = [:]
        for t in current { byID[t.id] = t }

        let removed = indexed.keys.filter { byID[$0] == nil }
        let changed = current.filter { indexed[$0.id] != $0 }

        if !removed.isEmpty {
            index.deleteSearchableItems(withIdentifiers: removed) { err in
                if let err { NSLog("GhosttyTabs: delete failed: \(err)") }
            }
        }
        if !changed.isEmpty {
            index.indexSearchableItems(changed.map(item)) { err in
                if let err { NSLog("GhosttyTabs: index failed: \(err)") }
            }
        }
        indexed = byID
    }

    private func item(_ t: Terminal) -> CSSearchableItem {
        var title = cleanTitle(t.title)
        if title.isEmpty { title = (t.cwd as NSString).lastPathComponent }
        let attrs = CSSearchableItemAttributeSet(contentType: .text)
        attrs.title = title
        attrs.displayName = title
        attrs.contentDescription = prettyPath(t.cwd)
        attrs.keywords = keywords(title: title, cwd: t.cwd)
        let item = CSSearchableItem(uniqueIdentifier: t.id, domainIdentifier: domainID, attributeSet: attrs)
        // Safety net: if the helper dies without cleaning up, stale entries expire.
        item.expirationDate = Date().addingTimeInterval(24 * 3600)
        return item
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let indexer = Indexer()

    func applicationDidFinishLaunching(_ note: Notification) {
        indexer.start()
    }

    func application(_ app: NSApplication, continue activity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard activity.activityType == CSSearchableItemActionType,
              let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return false }
        Ghostty.focus(id: id)
        return true
    }

    // Opening the app directly (Finder/Spotlight app result) just brings Ghostty forward.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: ghosttyBundleID).first?.activate()
        return false
    }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        indexer.clearAll { DispatchQueue.main.async { app.reply(toApplicationShouldTerminate: true) } }
        return .terminateLater
    }
}

// MARK: - Debug CLI (run the binary inside the bundle directly)

let args = CommandLine.arguments
if args.count >= 2 {
    switch args[1] {
    case "--list":
        for t in Ghostty.terminals() ?? [] {
            let title = cleanTitle(t.title)
            print("\(title)\t\(prettyPath(t.cwd))\t\(keywords(title: title, cwd: t.cwd).sorted().joined(separator: ","))")
        }
        exit(0)
    case "--query" where args.count >= 3:
        // Searches this app's Spotlight items the way Spotlight would (word-prefix, case/diacritic-insensitive).
        let term = args[2].replacingOccurrences(of: "\"", with: "")
        let q = "title == \"\(term)*\"cdw || keywords == \"\(term)*\"cdw || contentDescription == \"\(term)*\"cdw"
        let ctx = CSSearchQueryContext()
        ctx.fetchAttributes = ["title", "contentDescription"]
        let query = CSSearchQuery(queryString: q, queryContext: ctx)
        query.foundItemsHandler = { items in
            for i in items { print("\(i.attributeSet.title ?? "?")\t\(i.attributeSet.contentDescription ?? "")\t\(i.uniqueIdentifier)") }
        }
        query.completionHandler = { err in
            if let err { print("error: \(err)") }
            exit(0)
        }
        query.start()
        RunLoop.main.run()
    case "--focus" where args.count >= 3:
        exit(Ghostty.focus(id: args[2]) ? 0 : 1)
    default:
        break
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
