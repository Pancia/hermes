import AppKit

/// Scans /Applications dirs, loads icons, caches the app list
enum AppScanner {
    static let appCacheFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".cache/hermes/apps.json").path
    /// Scanned at the top level and one folder deep (Utilities, browser web apps).
    static let appDirs = [
        "/Applications",
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
        "/System/Applications",
        "/System/Library/CoreServices/Applications",
    ]
    /// Single apps that live in folders too noisy to scan.
    static let extraApps = [
        "/System/Library/CoreServices/Finder.app",
    ]

    /// Load apps — returns cached immediately, refreshes recency in background
    static func loadApps(completion: @escaping ([AppInfo]) -> Void) {
        // Try cache first
        if let cached = loadCache() {
            completion(cached)
            // Rescan in background, so apps installed or removed since the
            // cache was written show up, then refresh recency and look for
            // updated apps. Skip the second redraw when nothing changed.
            DispatchQueue.global(qos: .utility).async {
                refreshRecency(scanApps()) { updated in
                    let dates = updated.map { ($0.path, modifiedDate($0.path)) }
                    DispatchQueue.main.async {
                        let iconsDropped = dropStaleIcons(dates)
                        guard iconsDropped || !sameOrder(updated, cached) else { return }
                        completion(updated)
                    }
                }
            }
            return
        }

        // Full scan
        DispatchQueue.global(qos: .userInitiated).async {
            let apps = scanApps()
            DispatchQueue.main.async { completion(apps) }

            refreshRecency(apps) { updated in
                DispatchQueue.main.async { completion(updated) }
            }
        }
    }

    private static func sameOrder(_ a: [AppInfo], _ b: [AppInfo]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.path == $1.path }
    }

    static func scanApps() -> [AppInfo] {
        let fm = FileManager.default
        var apps: [AppInfo] = []
        var seen: Set<String> = []

        func add(_ path: String) {
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            guard !seen.contains(name) else { return }
            seen.insert(name)
            apps.append(AppInfo(name: name, path: path, lastUsed: nil))
        }

        // Top-level apps first, so they win over a same-named app in a subfolder.
        var subdirs: [String] = []
        for dir in appDirs {
            guard let contents = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for file in contents.sorted() {
                let path = "\(dir)/\(file)"
                if file.hasSuffix(".app") {
                    add(path)
                } else if !file.hasPrefix("."), isDirectory(path) {
                    subdirs.append(path)
                }
            }
        }
        for dir in subdirs {
            guard let contents = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for file in contents.sorted() where file.hasSuffix(".app") {
                add("\(dir)/\(file)")
            }
        }
        for path in extraApps where fm.fileExists(atPath: path) {
            add(path)
        }

        apps.sort { $0.name.lowercased() < $1.name.lowercased() }
        return apps
    }

    private static func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    /// The app bundle's modified date. macOS's own icon cache goes by this date
    /// too: until it changes, NSWorkspace returns the old icon, so checking
    /// files inside the bundle would gain nothing.
    private static func modifiedDate(_ appPath: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: appPath))?[.modificationDate] as? Date
    }

    /// Icons, keyed by app path, with the app's modified date from just before
    /// the icon was read. Main thread only.
    private static var iconImages: [String: (image: NSImage, modified: Date?)] = [:]

    /// Forget the icons of apps that changed since their icon was read, so the
    /// next redraw reads them again. Returns whether any were dropped.
    private static func dropStaleIcons(_ dates: [(String, Date?)]) -> Bool {
        var dropped = false
        for (path, modified) in dates {
            if let known = iconImages[path], known.modified != modified {
                iconImages[path] = nil
                dropped = true
            }
        }
        return dropped
    }

    /// The app's icon as Finder shows it (memoized, so grid rebuilds do not
    /// ask again). NSWorkspace reads the bundle's declared icon, including
    /// asset-catalog icons; guessing an .icns file in Resources often picked a
    /// document icon instead.
    static func loadIcon(for app: AppInfo) -> NSImage {
        if let known = iconImages[app.path] { return known.image }
        let modified = modifiedDate(app.path)
        let image = NSWorkspace.shared.icon(forFile: app.path)
        iconImages[app.path] = (image, modified)
        return image
    }

    // MARK: - Cache

    static func loadCache() -> [AppInfo]? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: appCacheFile)),
              let apps = try? JSONDecoder().decode([AppInfo].self, from: data) else {
            return nil
        }
        return apps
    }

    static func saveCache(_ apps: [AppInfo]) {
        let cacheDir = (appCacheFile as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(apps) {
            try? data.write(to: URL(fileURLWithPath: appCacheFile))
        }
    }

    static func refreshRecency(_ apps: [AppInfo], completion: @escaping ([AppInfo]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            var updated = apps
            for i in updated.indices {
                updated[i].lastUsed = queryLastUsed(path: updated[i].path)
            }

            // Sort by recency
            updated.sort { a, b in
                if let la = a.lastUsed, let lb = b.lastUsed { return la > lb }
                if a.lastUsed != nil { return true }
                if b.lastUsed != nil { return false }
                return a.name.lowercased() < b.name.lowercased()
            }

            saveCache(updated)
            completion(updated)
        }
    }

    /// Spotlight's last-used date, read in-process. (One `mdls` process per
    /// app took about 3 seconds for 160 apps; this takes about 0.1 second.)
    static func queryLastUsed(path: String) -> Double? {
        guard let item = MDItemCreateWithURL(nil, URL(fileURLWithPath: path) as CFURL),
              let date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date else {
            return nil
        }
        return date.timeIntervalSince1970
    }
}
