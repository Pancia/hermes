import AppKit

/// `hermes --check-memory` (`make check-memory`): shows every app icon in the
/// real app grid, then fails if this process uses more memory than the limit.
/// Memory grows only as icons are shown, so a reading right after launch
/// proves nothing. Covers the app grid only. Writes no cache files.
enum MemoryCheck {
    /// About 20-40 MB is normal. 1024px icon copies took it past 600 MB.
    static let limitMB = 100.0

    static func run() -> Never {
        let frame = NSRect(x: 0, y: 0, width: 780, height: 400)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        // On screen, so that AppKit really draws the icons, but not noticeable.
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        let grid = AppGridView(frame: frame)
        window.contentView = grid
        window.orderBack(nil)

        let apps = AppScanner.scanApps()
        let before = footprintMB()
        for start in stride(from: 0, to: apps.count, by: Theme.maxAppsVisible) {
            grid.setApps(Array(apps[start..<min(start + Theme.maxAppsVisible, apps.count)]))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        let after = footprintMB()

        let passed = !apps.isEmpty && before > 0 && after <= limitMB
        print(String(format: "%@: %.0f MB after showing %d app icons (%.0f MB before, limit %.0f MB)",
                     passed ? "ok" : "FAILED", after, apps.count, before, limitMB))
        exit(passed ? 0 : 1)
    }

    /// The figure `footprint` and Activity Monitor show. 0 if it cannot be read.
    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
