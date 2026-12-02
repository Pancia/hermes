import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("--check-memory") {
    MemoryCheck.run()
}
let delegate = AppDelegate()
app.delegate = delegate
app.run()
