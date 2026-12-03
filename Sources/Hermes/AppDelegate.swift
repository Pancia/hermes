import AppKit
import Carbon

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var panel: HermesPanel!
    var viewController: HermesViewController!
    var hotKeyRef: EventHotKeyRef?
    var clickMonitor: Any?
    private var closedByClickAt = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPanel()
        registerHotKey()
        listenForOpenRequests()
    }

    // MARK: - Open Requests

    /// Another program opens Hermes at a menu by posting this distributed
    /// notification, with the key path ("m") as its object.
    private static let openNotification = Notification.Name("org.pancia.hermes.open")

    private func listenForOpenRequests() {
        // Immediately: AppKit holds these back while an app is not active, and
        // Hermes almost never is.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(openRequested(_:)), name: Self.openNotification,
            object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func openRequested(_ notification: Notification) {
        // A click on a menu bar item while Hermes shows closes it as a click
        // outside. Opening it again at once would make it impossible to close so.
        if Date().timeIntervalSince(closedByClickAt) < 0.6 { return }
        if panel.isVisible { hidePanel() }
        let mouse = NSEvent.mouseLocation
        showPanel(keys: (notification.object as? String ?? "").map(String.init),
                  on: NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) })
    }

    // MARK: - Status Bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "Hermes")
            button.action = #selector(statusItemClicked)
            button.target = self
        }
    }

    @objc private func statusItemClicked() {
        togglePanel()
    }

    // MARK: - Panel

    private func setupPanel() {
        viewController = HermesViewController()
        viewController.onClose = { [weak self] in
            self?.hidePanel()
        }
        viewController.onExecute = { [weak self] command, stayOpen in
            if !stayOpen || command.mode != .background {
                self?.hidePanel()
            }
            ShellExecutor.execute(command) {
                self?.viewController.refreshLivePanel()
            }
        }
        viewController.onLaunchApp = { [weak self] appName in
            self?.hidePanel()
            ShellExecutor.launchApp(appName)
        }
        viewController.onFocusWindow = { [weak self] windowId in
            self?.hidePanel()
            WindowManager.focusWindow(id: windowId)
        }

        panel = HermesPanel()
        panel.contentViewController = viewController
    }

    func togglePanel() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    /// `keys` opens a submenu by its key path.
    func showPanel(keys: [String] = [], on target: NSScreen? = nil) {
        // Center on screen
        if let screen = target ?? NSScreen.main {
            let screenFrame = screen.frame
            let x = screenFrame.origin.x + (screenFrame.width - panel.frame.width) / 2
            let y = screenFrame.origin.y + (screenFrame.height - panel.frame.height) / 2
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        viewController.prepareForShow()
        viewController.openMenu(keys: keys)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(viewController.view)

        // Click outside to dismiss
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self = self, self.panel.isVisible else { return }
            let screenPoint = NSEvent.mouseLocation
            if !self.panel.frame.contains(screenPoint) {
                self.closedByClickAt = Date()
                self.hidePanel()
            }
        }
    }

    func hidePanel() {
        panel.orderOut(nil)
        viewController.stopLivePanel()
        if let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
        }
    }

    // MARK: - Global Hotkey (Carbon)

    private func registerHotKey() {
        // Cmd+Space
        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = OSType(0x48524D53) // "HRMS"
        hotKeyID.id = 1

        var eventType = EventTypeSpec()
        eventType.eventClass = OSType(kEventClassKeyboard)
        eventType.eventKind = UInt32(kEventHotKeyPressed)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let userData = userData else { return OSStatus(eventNotHandledErr) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async {
                delegate.togglePanel()
            }
            return noErr
        }, 1, &eventType, selfPtr, nil)

        // kVK_Space = 0x31, cmdKey = 0x0100
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(cmdKey), hotKeyID,
                           GetApplicationEventTarget(), 0, &hotKeyRef)
    }
}
