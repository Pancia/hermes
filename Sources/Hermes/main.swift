import AppKit

// launchd starts programs with cloud-file downloads off: opening a cloud-only
// ProtonDrive file then fails with "Resource deadlock avoided". The commands
// Hermes runs inherit this, and work as they do in a terminal.
if setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                  IOPOL_MATERIALIZE_DATALESS_FILES_ON) != 0 {
    NSLog("cannot turn on cloud-file downloads: %s", strerror(errno))
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("--check-memory") {
    MemoryCheck.run()
}
let delegate = AppDelegate()
app.delegate = delegate
app.run()
