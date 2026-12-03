import AppKit

/// Modes the view controller can be in
enum HermesMode {
    case command
    case search
    case app
    case window
    case output
    case pick
    case form
}

/// Root NSViewController managing mode switching and keyboard dispatch
class HermesViewController: NSViewController {

    // MARK: - Callbacks

    var onClose: (() -> Void)?
    var onExecute: ((CommandSpec, Bool) -> Void)?
    var onLaunchApp: ((String) -> Void)?
    var onFocusWindow: ((Int) -> Void)?

    // MARK: - State

    private var mode: HermesMode = .command
    private var rootCommands: [String: CommandEntry] = [:]
    private var currentMenu: [String: CommandEntry] = [:]
    private var menuStack: [(name: String, items: [String: CommandEntry], stayOpen: Bool, live: LivePanel?)] = []
    private var currentStayOpen = false
    private var currentLive: LivePanel?
    private var flatCommands: [FlatCommand] = []

    // MARK: - Views

    private let breadcrumbLabel = NSTextField(labelWithString: "")
    private let commandMenuView = CommandMenuView()
    private let commandSearchView = CommandSearchView()
    private let appGridView = AppGridView()
    private let searchField = NSTextField()
    private let footerLabel = NSTextField(labelWithString: "")
    private var appSearchQuery = ""

    // Window mode views
    private let windowListView = WindowListView()
    private let windowSearchField = NSTextField()

    // Output mode ({"panel": "cmd"})
    private let outputView = OutputPanelView()
    private var outputTitle = ""
    private var outputCommand: CommandSpec?
    private var outputRun = 0

    // Pick mode ({"pick": "list cmd", "run": "cmd"})
    private let pickView = PickListView()
    private var pickTitle = ""
    private var pickCommand: CommandSpec?
    private var pickRun = 0             // goes up on entry and exit, so late lists are dropped

    // Form mode ({"form": "load cmd", "run": "cmd"})
    private let formView = FormView()
    private var formCommand: CommandSpec?
    private var formRun = 0             // goes up on entry and exit, so late results are dropped
    private var formSaving = false

    // Live panel (a submenu's "_panel"): outputView under the buttons
    private var outputTopFull: NSLayoutConstraint!
    private var outputTopBelowGrid: NSLayoutConstraint!
    private var liveTimer: Timer?
    private var liveRun = 0             // goes up on stop, so late results are dropped
    private var liveBusy = false
    private var liveAgain = false       // a refresh was asked for while one ran

    // MARK: - Lifecycle

    override func loadView() {
        let container = KeyableBackingView(frame: NSRect(x: 0, y: 0,
                                              width: Theme.panelWidth,
                                              height: Theme.panelHeight))
        container.wantsLayer = true
        container.layer?.backgroundColor = Theme.bg.cgColor
        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
        loadCommands()
    }

    func prepareForShow() {
        stopLivePanel()
        loadCommands()
        mode = .command
        menuStack.removeAll()
        currentStayOpen = false
        currentLive = nil
        currentMenu = rootCommands
        appSearchQuery = ""
        searchField.isHidden = true
        breadcrumbLabel.isHidden = false
        breadcrumbLabel.stringValue = "Hermes"
        commandMenuView.isHidden = false
        commandMenuView.clearSelection()
        commandMenuView.setItems(currentMenu)
        commandSearchView.isHidden = true
        windowListView.isHidden = true
        windowSearchField.isHidden = true
        appGridView.isHidden = true
        outputView.isHidden = true
        outputView.showMessage("")
        outputCommand = nil
        pickView.isHidden = true
        pickCommand = nil
        pickRun += 1
        formView.isHidden = true
        formView.clear(message: "")
        formCommand = nil
        formRun += 1
        footerLabel.stringValue = "ESC close  |  DEL back  |  : search"
    }

    // MARK: - Setup

    private func setupViews() {
        let padding: CGFloat = 16

        // Breadcrumb bar — top
        breadcrumbLabel.font = Theme.breadcrumbFont
        breadcrumbLabel.textColor = Theme.textDim
        breadcrumbLabel.stringValue = "Hermes"
        breadcrumbLabel.isBezeled = false
        breadcrumbLabel.drawsBackground = false
        breadcrumbLabel.isEditable = false
        breadcrumbLabel.isSelectable = false
        breadcrumbLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(breadcrumbLabel)

        // Search field (used for app mode filtering, hidden by default)
        searchField.font = Theme.bodyFont
        searchField.textColor = Theme.text
        searchField.backgroundColor = Theme.bgItem
        searchField.isBezeled = false
        searchField.focusRingType = .none
        searchField.placeholderString = "Search apps..."
        searchField.isHidden = true
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(searchField)

        // Command menu grid — center area
        commandMenuView.translatesAutoresizingMaskIntoConstraints = false
        commandMenuView.onSelect = { [weak self] key, entry in
            self?.handleMenuSelection(key: key, entry: entry)
        }
        view.addSubview(commandMenuView)

        // Search view (hidden by default)
        commandSearchView.isHidden = true
        commandSearchView.translatesAutoresizingMaskIntoConstraints = false
        commandSearchView.onExecute = { [weak self] cmd in
            guard let self = self else { return }
            if cmd.command.mode == .panel {
                self.exitSearchMode()
                self.enterOutputMode(title: cmd.label, command: cmd.command)
                return
            }
            if cmd.command.mode == .pick {
                self.exitSearchMode()
                self.enterPickMode(title: cmd.label, command: cmd.command)
                return
            }
            if cmd.command.mode == .form {
                self.exitSearchMode()
                self.enterFormMode(title: cmd.label, command: cmd.command)
                return
            }
            self.onExecute?(cmd.command, false)
        }
        commandSearchView.onCancel = { [weak self] in
            self?.exitSearchMode()
        }
        view.addSubview(commandSearchView)

        // App icon grid (hidden by default)
        appGridView.translatesAutoresizingMaskIntoConstraints = false
        appGridView.isHidden = true
        appGridView.onLaunch = { [weak self] app in
            self?.onLaunchApp?(app.name)
        }
        view.addSubview(appGridView)

        // Window search field (hidden by default)
        windowSearchField.font = Theme.bodyFont
        windowSearchField.textColor = Theme.text
        windowSearchField.backgroundColor = Theme.bgItem
        windowSearchField.isBezeled = false
        windowSearchField.focusRingType = .none
        windowSearchField.placeholderString = "Filter windows..."
        windowSearchField.isHidden = true
        windowSearchField.delegate = self
        windowSearchField.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(windowSearchField)

        // Window list view (hidden by default)
        windowListView.isHidden = true
        windowListView.translatesAutoresizingMaskIntoConstraints = false
        windowListView.onSelect = { [weak self] window in
            self?.onFocusWindow?(window.id)
        }
        view.addSubview(windowListView)

        // Command output (hidden by default)
        outputView.isHidden = true
        outputView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(outputView)

        // Pick list (hidden by default)
        pickView.isHidden = true
        pickView.translatesAutoresizingMaskIntoConstraints = false
        pickView.onCancel = { [weak self] in self?.exitPickMode() }
        pickView.onChoose = { [weak self] values in self?.runPick(values) }
        pickView.onMarksChanged = { [weak self] count in self?.updatePickBreadcrumb(marked: count) }
        view.addSubview(pickView)

        // Form (hidden by default)
        formView.isHidden = true
        formView.translatesAutoresizingMaskIntoConstraints = false
        formView.onCancel = { [weak self] in self?.exitFormMode() }
        formView.onSave = { [weak self] context, values in self?.saveForm(context: context, values: values) }
        view.addSubview(formView)

        // Footer — bottom
        footerLabel.font = Theme.smallFont
        footerLabel.textColor = Theme.textDim
        footerLabel.stringValue = "ESC close  |  DEL back  |  : search"
        footerLabel.alignment = .center
        footerLabel.isBezeled = false
        footerLabel.drawsBackground = false
        footerLabel.isEditable = false
        footerLabel.isSelectable = false
        footerLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerLabel)

        outputTopFull = outputView.topAnchor.constraint(equalTo: breadcrumbLabel.bottomAnchor, constant: 12)
        outputTopBelowGrid = outputView.topAnchor.constraint(equalTo: commandMenuView.topAnchor)
        // A menu too tall to leave room squeezes the panel, not the window.
        outputTopBelowGrid.priority = .defaultHigh

        NSLayoutConstraint.activate([
            // Breadcrumb
            breadcrumbLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: padding),
            breadcrumbLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: padding),
            breadcrumbLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -padding),

            // Search field (same position as breadcrumb, shown in app mode)
            searchField.topAnchor.constraint(equalTo: view.topAnchor, constant: padding),
            searchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: padding),
            searchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -padding),
            searchField.heightAnchor.constraint(equalToConstant: 28),

            // Command menu grid
            commandMenuView.topAnchor.constraint(equalTo: breadcrumbLabel.bottomAnchor, constant: 12),
            commandMenuView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            commandMenuView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            commandMenuView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            // Search view (overlaps command menu area)
            commandSearchView.topAnchor.constraint(equalTo: view.topAnchor, constant: padding),
            commandSearchView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: padding),
            commandSearchView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -padding),
            commandSearchView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            // App icon grid (same position as command menu)
            appGridView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 12),
            appGridView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            appGridView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            appGridView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            // Window search field (below breadcrumb, shown in window mode)
            windowSearchField.topAnchor.constraint(equalTo: breadcrumbLabel.bottomAnchor, constant: 8),
            windowSearchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: padding),
            windowSearchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -padding),
            windowSearchField.heightAnchor.constraint(equalToConstant: 28),

            // Window list view (below window search field)
            windowListView.topAnchor.constraint(equalTo: windowSearchField.bottomAnchor, constant: 8),
            windowListView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            windowListView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            windowListView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            // Command output (below breadcrumb; a live panel moves it below the buttons)
            outputTopFull,
            outputView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: padding),
            outputView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -padding),
            outputView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            // Pick list (below breadcrumb)
            pickView.topAnchor.constraint(equalTo: breadcrumbLabel.bottomAnchor, constant: 8),
            pickView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: padding),
            pickView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -padding),
            pickView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            // Form (below breadcrumb)
            formView.topAnchor.constraint(equalTo: breadcrumbLabel.bottomAnchor, constant: 12),
            formView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: padding),
            formView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -padding),
            formView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            // Footer
            footerLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -padding),
            footerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: padding),
            footerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -padding),
        ])
    }

    // Cache last fully-resolved commands so subsequent opens are instant
    private static var cachedCommands: [String: CommandEntry]?
    private static var cachedFlat: [FlatCommand]?

    // Built-in root modes live in Swift, not JSON. keyDown intercepts 'a'/'w'
    // at root; these entries just make them visible in the grid.
    private static let appModeSentinel = "__hermes:app-mode"
    private static let windowModeSentinel = "__hermes:window-mode"

    private static let builtinRoot: [String: CommandEntry] = [
        "a": .action(title: "+apps", command: CommandSpec("__hermes:app-mode"), dynamicTitle: nil),
        "w": .action(title: "+windows", command: CommandSpec("__hermes:window-mode"), dynamicTitle: nil),
    ]

    /// Merge built-ins into a root menu — display only. They are deliberately
    /// kept out of flatCommands so the sentinels can never reach the shell
    /// from search mode.
    private static func withBuiltins(_ menu: [String: CommandEntry]) -> [String: CommandEntry] {
        menu.merging(builtinRoot) { _, builtin in builtin }
    }

    private func loadCommands() {
        // Phase 1: Show cached results instantly if available, otherwise show raw JSON parse
        if let cached = Self.cachedCommands, let cachedFlat = Self.cachedFlat {
            let shown = Self.withBuiltins(cached)
            rootCommands = shown
            currentMenu = shown
            flatCommands = cachedFlat
            commandMenuView.setItems(shown)
        } else {
            let raw = CommandLoader.load()
            let shown = Self.withBuiltins(raw)
            rootCommands = shown
            currentMenu = shown
            flatCommands = CommandLoader.flattenCommands(raw)
            commandMenuView.setItems(shown)
        }

        // Phase 2: Refresh in background (re-reads JSON + resolves generators/dynamic titles)
        DispatchQueue.global(qos: .userInitiated).async {
            let raw = CommandLoader.load()
            let resolved = CommandResolver.resolve(raw)
            let flat = CommandLoader.flattenCommands(resolved)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                Self.cachedCommands = resolved
                Self.cachedFlat = flat
                let shown = Self.withBuiltins(resolved)
                self.rootCommands = shown
                if self.menuStack.isEmpty {
                    self.currentMenu = shown
                    self.commandMenuView.setItems(shown)
                }
                self.flatCommands = flat
            }
        }
    }

    // MARK: - Breadcrumb

    private func updateBreadcrumb() {
        if menuStack.isEmpty {
            breadcrumbLabel.stringValue = "Hermes"
        } else {
            let path = menuStack.map { $0.name }
            breadcrumbLabel.stringValue = path.joined(separator: " > ")
        }
    }

    // MARK: - Menu Navigation

    private func handleMenuSelection(key: String, entry: CommandEntry) {
        switch entry {
        case .action(let title, let command, _):
            if command.mode == .panel {
                enterOutputMode(title: title, command: command)
                return
            }
            if command.mode == .pick {
                enterPickMode(title: title, command: command)
                return
            }
            if command.mode == .form {
                enterFormMode(title: title, command: command)
                return
            }
            // Built-in root modes: enter the mode instead of shelling out
            if command.cmd == Self.appModeSentinel {
                enterAppMode()
                return
            }
            if command.cmd == Self.windowModeSentinel {
                enterWindowMode()
                return
            }
            onExecute?(command, currentStayOpen)
        case .submenu(let desc, let items, let stayOpen, let live):
            menuStack.append((name: desc, items: currentMenu, stayOpen: currentStayOpen, live: currentLive))
            currentStayOpen = stayOpen
            currentLive = live
            currentMenu = items
            commandMenuView.setItems(currentMenu)
            commandMenuView.clearSelection()
            updateBreadcrumb()
            startLivePanel()
        }
    }

    /// Enter submenus by key path. Stops at a key that is not a submenu, so an
    /// open request from another program can never run an entry.
    func openMenu(keys: [String]) {
        for key in keys {
            guard let entry = currentMenu[key], entry.isSubmenu else { return }
            handleMenuSelection(key: key, entry: entry)
        }
    }

    private func goBack() {
        guard let prev = menuStack.popLast() else {
            onClose?()
            return
        }
        currentMenu = prev.items
        currentStayOpen = prev.stayOpen
        currentLive = prev.live
        commandMenuView.setItems(currentMenu)
        commandMenuView.clearSelection()
        updateBreadcrumb()
        startLivePanel()
    }

    // MARK: - Live Panel

    /// Show the current menu's "_panel", or clear the last one if it has none.
    private func startLivePanel() {
        stopLivePanel()
        guard let live = currentLive else { return }
        outputTopFull.isActive = false
        outputTopBelowGrid.constant = commandMenuView.gridHeight + 12
        outputTopBelowGrid.isActive = true
        outputView.isHidden = false
        refreshLivePanel()
        if let interval = live.refresh {
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                guard let self = self, !self.liveBusy else { return }
                self.refreshLivePanel()
            }
            RunLoop.main.add(timer, forMode: .common)
            liveTimer = timer
        }
    }

    /// Stop the timer and take the panel off screen. Hermes never quits, so every
    /// way out of the menu must come through here, also hiding the window.
    /// Leaves outputView as output mode needs it. Does nothing if no panel shows.
    func stopLivePanel() {
        liveTimer?.invalidate()
        liveTimer = nil
        liveRun += 1
        liveBusy = false
        liveAgain = false
        guard outputTopBelowGrid.isActive else { return }
        outputTopBelowGrid.isActive = false
        outputTopFull.isActive = true
        outputView.isHidden = true
        outputView.showMessage("")
    }

    /// Rerun the panel command now. Does nothing when no live panel shows.
    func refreshLivePanel() {
        guard outputTopBelowGrid.isActive, let live = currentLive else { return }
        if liveBusy {
            liveAgain = true
            return
        }
        liveBusy = true
        let run = liveRun
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ShellExecutor.capture(live.cmd)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, run == self.liveRun else { return }
                self.liveBusy = false
                var text = result.output
                if result.status != 0 {
                    text += "\n\u{1b}[31mexit status \(result.status)\u{1b}[0m\n"
                }
                self.outputView.updateOutput(text)
                if self.liveAgain {
                    self.liveAgain = false
                    self.refreshLivePanel()
                }
            }
        }
    }

    // MARK: - Search Mode

    private func enterSearchMode() {
        stopLivePanel()
        mode = .search
        breadcrumbLabel.isHidden = true
        commandMenuView.isHidden = true
        commandSearchView.isHidden = false
        commandSearchView.setCommands(flatCommands)
        commandSearchView.activate()
        footerLabel.stringValue = "ESC cancel  |  \u{2191}\u{2193} navigate  |  ENTER execute"
    }

    private func exitSearchMode() {
        mode = .command
        commandSearchView.isHidden = true
        breadcrumbLabel.isHidden = false
        commandMenuView.isHidden = false
        footerLabel.stringValue = "ESC close  |  DEL back  |  : search"
        commandMenuView.setItems(currentMenu)
        commandMenuView.clearSelection()
        view.window?.makeFirstResponder(view)
        startLivePanel()
    }

    // MARK: - Keyboard Handling

    override func keyDown(with event: NSEvent) {
        guard let chars = event.charactersIgnoringModifiers, !chars.isEmpty else {
            super.keyDown(with: event)
            return
        }

        let keyCode = event.keyCode

        // Escape — context-dependent
        if keyCode == 53 { // Escape
            switch mode {
            case .search:
                exitSearchMode()
            case .app:
                exitAppMode()
            case .window:
                exitWindowMode()
            case .output:
                exitOutputMode()
            case .pick:
                exitPickMode()
            case .form:
                exitFormMode()
            case .command:
                onClose?()
            }
            return
        }

        // In search mode, the CommandSearchView handles all input
        if mode == .search {
            return
        }

        // In app mode, handle grid navigation (search field handles text)
        if mode == .app {
            handleAppKey(event)
            return
        }

        // In these modes the text fields' delegates handle the keyboard
        if mode == .window || mode == .pick || mode == .form {
            return
        }

        if mode == .output {
            handleOutputKey(event, chars: chars)
            return
        }

        // Backspace — go back
        if keyCode == 51 { // Delete/Backspace
            goBack()
            return
        }

        // Enter — activate selection
        if keyCode == 36 { // Return
            commandMenuView.activateSelection()
            return
        }

        // Arrow keys — navigate selection
        if keyCode == 123 { // Left
            commandMenuView.moveSelection(by: -1)
            return
        }
        if keyCode == 124 { // Right
            commandMenuView.moveSelection(by: 1)
            return
        }
        if keyCode == 125 { // Down
            commandMenuView.moveSelectionVertical(by: 1)
            return
        }
        if keyCode == 126 { // Up
            commandMenuView.moveSelectionVertical(by: -1)
            return
        }

        // Colon — enter search mode
        if chars == ":" {
            enterSearchMode()
            return
        }

        // At root level: 'a' for app mode, 'w' for window mode
        if menuStack.isEmpty {
            if chars == "a" {
                enterAppMode()
                return
            }
            if chars == "w" {
                enterWindowMode()
                return
            }
        }

        // Single character direct selection
        if chars.count == 1 {
            let key = chars.lowercased()
            if currentMenu[key] != nil {
                commandMenuView.selectByKey(key)
                return
            }
        }

        super.keyDown(with: event)
    }

    private func handleAppKey(_ event: NSEvent) {
        let keyCode = event.keyCode

        // Enter — launch selected app
        if keyCode == 36 {
            appGridView.activateSelection()
            return
        }

        // Arrow keys — grid navigation
        if keyCode == 123 { // Left
            appGridView.moveSelection(by: -1)
            return
        }
        if keyCode == 124 { // Right
            appGridView.moveSelection(by: 1)
            return
        }
        if keyCode == 125 { // Down
            appGridView.moveSelectionVertical(by: 1)
            return
        }
        if keyCode == 126 { // Up
            appGridView.moveSelectionVertical(by: -1)
            return
        }
    }

    // MARK: - App Mode

    private func enterAppMode() {
        mode = .app
        appSearchQuery = ""
        searchField.stringValue = ""
        searchField.placeholderString = "Search apps..."
        searchField.isHidden = false
        breadcrumbLabel.isHidden = true
        commandMenuView.isHidden = true
        appGridView.isHidden = false
        footerLabel.stringValue = "ESC back  |  arrows navigate  |  ENTER launch"
        view.window?.makeFirstResponder(searchField)

        AppScanner.loadApps { [weak self] apps in
            guard let self = self, self.mode == .app else { return }
            self.appGridView.setApps(apps)
            // The background refresh can land after typing starts; keep the filter.
            if !self.appSearchQuery.isEmpty {
                self.appGridView.filterApps(self.appSearchQuery)
            }
        }
    }

    private func exitAppMode() {
        mode = .command
        appSearchQuery = ""
        searchField.isHidden = true
        searchField.placeholderString = "Search apps..."
        breadcrumbLabel.isHidden = false
        commandMenuView.isHidden = false
        appGridView.isHidden = true
        footerLabel.stringValue = "ESC close  |  DEL back  |  : search"
        commandMenuView.setItems(currentMenu)
        commandMenuView.clearSelection()
        view.window?.makeFirstResponder(view)
    }

    // MARK: - Output Mode

    private func enterOutputMode(title: String, command: CommandSpec) {
        stopLivePanel()
        mode = .output
        outputTitle = title
        outputCommand = command
        commandMenuView.isHidden = true
        outputView.isHidden = false
        footerLabel.stringValue = "ESC back  |  R refresh  |  C copy"
        view.window?.makeFirstResponder(view)
        runOutputCommand()
    }

    private func runOutputCommand() {
        guard let command = outputCommand else { return }
        outputRun += 1
        let run = outputRun
        breadcrumbLabel.stringValue = "\(breadcrumbPath) > \(outputTitle)  ·  running…"
        if outputView.plainText.isEmpty {
            outputView.showMessage("Running \(command.cmd) …")
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ShellExecutor.capture(command.cmd)
            DispatchQueue.main.async { [weak self] in
                // Ignore a run that finished after ESC or a newer refresh.
                guard let self = self, self.mode == .output, run == self.outputRun else { return }
                var text = result.output
                if result.status != 0 {
                    text += "\n\u{1b}[31mexit status \(result.status)\u{1b}[0m\n"
                }
                self.outputView.showOutput(text)
                let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
                self.breadcrumbLabel.stringValue = "\(self.breadcrumbPath) > \(self.outputTitle)  ·  updated \(time)"
            }
        }
    }

    private var breadcrumbPath: String {
        menuStack.isEmpty ? "Hermes" : menuStack.map { $0.name }.joined(separator: " > ")
    }

    private func handleOutputKey(_ event: NSEvent, chars: String) {
        let key = chars.lowercased()
        if event.keyCode == 51 { // Delete — back, like ESC
            exitOutputMode()
        } else if key == "r" {
            runOutputCommand()
        } else if key == "c" {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(outputView.plainText, forType: .string)
            footerLabel.stringValue = "ESC back  |  R refresh  |  copied"
        }
    }

    private func exitOutputMode() {
        mode = .command
        outputRun += 1
        outputCommand = nil
        outputView.isHidden = true
        outputView.showMessage("")
        commandMenuView.isHidden = false
        updateBreadcrumb()
        footerLabel.stringValue = "ESC close  |  DEL back  |  : search"
        commandMenuView.clearSelection()
        view.window?.makeFirstResponder(view)
        startLivePanel()
    }

    // MARK: - Pick Mode

    private func enterPickMode(title: String, command: CommandSpec) {
        guard let listCmd = command.loadCmd else { return }
        stopLivePanel()
        mode = .pick
        pickTitle = title
        pickCommand = command
        pickRun += 1
        let run = pickRun
        commandMenuView.isHidden = true
        pickView.isHidden = false
        pickView.activate(message: "Loading…")
        updatePickBreadcrumb(marked: 0)
        footerLabel.stringValue = "ESC back  |  \u{2191}\u{2193} navigate  |  TAB mark  |  ENTER choose"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ShellExecutor.capture(listCmd)
            let items = result.status == 0 ? Self.parsePickItems(result.output) : []
            DispatchQueue.main.async { [weak self] in
                guard let self = self, run == self.pickRun else { return }
                self.pickView.setItems(items, emptyMessage: result.status == 0
                    ? "Nothing matches" : "Failed: \(Self.lastLine(result.output))")
            }
        }
    }

    private static func parsePickItems(_ output: String) -> [PickItem] {
        // Spaces around a value are part of it: the command needs it unchanged.
        output.split(separator: "\n").map { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            return PickItem(value: String(parts[0]), detail: parts.count > 1 ? String(parts[1]) : "")
        }
    }

    private static func lastLine(_ output: String) -> String {
        output.split(separator: "\n").last.map(String.init) ?? "no output"
    }

    private func updatePickBreadcrumb(marked: Int) {
        let suffix = marked > 0 ? "  ·  \(marked) marked" : ""
        breadcrumbLabel.stringValue = "\(breadcrumbPath) > \(pickTitle)\(suffix)"
    }

    /// Run the command with the chosen values, back in the menu it came from.
    private func runPick(_ values: [String]) {
        guard let command = pickCommand else { return }
        exitPickMode()
        let working = "\(breadcrumbPath)  ·  working…"
        breadcrumbLabel.stringValue = working
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ShellExecutor.capture(command.cmd, input: values)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.refreshLivePanel()
                // Leave the breadcrumb alone if the user has moved on.
                guard self.breadcrumbLabel.stringValue == working else { return }
                let line = Self.lastLine(result.output)
                self.breadcrumbLabel.stringValue = "\(self.breadcrumbPath)  ·  " + (result.status == 0 ? line : "failed: \(line)")
            }
        }
        if !currentStayOpen { onClose?() }
    }

    private func exitPickMode() {
        mode = .command
        pickRun += 1
        pickCommand = nil
        pickView.isHidden = true
        commandMenuView.isHidden = false
        updateBreadcrumb()
        footerLabel.stringValue = "ESC close  |  DEL back  |  : search"
        commandMenuView.clearSelection()
        view.window?.makeFirstResponder(view)
        startLivePanel()
    }

    // MARK: - Form Mode

    private func enterFormMode(title: String, command: CommandSpec) {
        guard let loadCmd = command.loadCmd else { return }
        stopLivePanel()
        mode = .form
        formCommand = command
        formSaving = false
        formRun += 1
        let run = formRun
        commandMenuView.isHidden = true
        formView.isHidden = false
        formView.clear(message: "Loading…")
        breadcrumbLabel.stringValue = "\(breadcrumbPath) > \(title)"
        footerLabel.stringValue = "ESC cancel  |  \u{2191}\u{2193} field  |  TAB complete or next  |  ENTER save"
        view.window?.makeFirstResponder(view)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ShellExecutor.capture(loadCmd)
            let spec = result.status == 0
                ? try? JSONDecoder().decode(FormSpec.self, from: Data(result.output.utf8)) : nil
            DispatchQueue.main.async { [weak self] in
                guard let self = self, run == self.formRun else { return }
                if let spec = spec {
                    self.breadcrumbLabel.stringValue += "  ·  \(spec.title)"
                    self.formView.show(spec)
                } else {
                    self.formView.clear(message: "")
                    self.formView.showStatus("Failed: \(Self.lastLine(result.output))", failed: true)
                }
            }
        }
    }

    /// Run the command with the changed values. The form stays until it succeeds,
    /// so a failure does not lose what was typed.
    private func saveForm(context: String, values: [String: String]) {
        guard let command = formCommand, !formSaving else { return }
        if values.isEmpty {
            exitFormMode()
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["context": context, "values": values]) else { return }
        formSaving = true
        formView.showStatus("Saving…")
        let run = formRun
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ShellExecutor.capture(command.cmd, input: [String(decoding: data, as: UTF8.self)])
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                // After ESC the save still ends; show its result in the live panel.
                self.refreshLivePanel()
                guard run == self.formRun else { return }
                self.formSaving = false
                let line = Self.lastLine(result.output)
                if result.status == 0 {
                    self.exitFormMode()
                    self.breadcrumbLabel.stringValue = "\(self.breadcrumbPath)  ·  \(line)"
                } else {
                    self.formView.showStatus("Failed: \(line)", failed: true)
                }
            }
        }
    }

    private func exitFormMode() {
        mode = .command
        formRun += 1
        formCommand = nil
        formView.isHidden = true
        formView.clear(message: "")
        commandMenuView.isHidden = false
        updateBreadcrumb()
        footerLabel.stringValue = "ESC close  |  DEL back  |  : search"
        commandMenuView.clearSelection()
        view.window?.makeFirstResponder(view)
        startLivePanel()
    }

    // MARK: - Window Mode

    private func enterWindowMode() {
        mode = .window
        breadcrumbLabel.stringValue = "Windows"
        footerLabel.stringValue = "ESC back  |  \u{2191}\u{2193} navigate  |  ENTER focus"
        commandMenuView.isHidden = true
        windowSearchField.isHidden = false
        windowSearchField.stringValue = ""
        windowListView.isHidden = false
        view.window?.makeFirstResponder(windowSearchField)

        WindowManager.queryWindows { [weak self] windows in
            guard let self = self, self.mode == .window else { return }
            self.windowListView.setWindows(windows)
        }
    }

    private func exitWindowMode() {
        mode = .command
        windowListView.isHidden = true
        windowSearchField.isHidden = true
        commandMenuView.isHidden = false
        breadcrumbLabel.stringValue = "Hermes"
        footerLabel.stringValue = "ESC close  |  DEL back  |  : search"
        commandMenuView.setItems(currentMenu)
        commandMenuView.clearSelection()
        view.window?.makeFirstResponder(view)
    }
}

// MARK: - NSTextFieldDelegate (App Filter & Window Filter)

extension HermesViewController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if mode == .app && field === searchField {
            appSearchQuery = searchField.stringValue
            appGridView.filterApps(appSearchQuery)
        } else if mode == .window && field === windowSearchField {
            windowListView.filter(query: windowSearchField.stringValue)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if mode == .app {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                exitAppMode()
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                appGridView.activateSelection()
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                appGridView.moveSelectionVertical(by: 1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                appGridView.moveSelectionVertical(by: -1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveLeft(_:)) {
                appGridView.moveSelection(by: -1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveRight(_:)) {
                appGridView.moveSelection(by: 1)
                return true
            }
        } else if mode == .window {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                exitWindowMode()
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                windowListView.activateSelection()
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                windowListView.moveSelection(by: 1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                windowListView.moveSelection(by: -1)
                return true
            }
        }
        return false
    }
}
