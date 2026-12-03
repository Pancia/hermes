import AppKit

/// What a `{"form": "load command", "run": "command"}` entry's load command prints.
struct FormSpec: Decodable {
    struct Field: Decodable {
        let key: String
        let label: String
        let value: String
        let choices: [String]?  // known values, offered while typing
        let list: Bool?         // the value is a comma-separated list of choices
    }

    let title: String
    let context: String         // handed back with the values, unchanged
    let fields: [Field]
}

/// Labelled text fields with completion. Reports only the values that changed.
class FormView: NSView {
    /// The context, and the changed values by field key (empty when none changed).
    var onSave: ((String, [String: String]) -> Void)?
    var onCancel: (() -> Void)?

    private var spec: FormSpec?
    private var inputs: [FormTextField] = []
    private var rows: [NSView] = []
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private var focused = 0

    private static let rowHeight: CGFloat = 34
    private static let labelWidth: CGFloat = 92

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for label in [hintLabel, statusLabel] {
            label.font = Theme.breadcrumbFont
            label.textColor = Theme.textDim
            label.isSelectable = false
            addSubview(label)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Content

    /// Remove the fields and show a message in their place.
    func clear(message: String) {
        spec = nil
        rows.forEach { $0.removeFromSuperview() }
        rows = []
        inputs = []
        hintLabel.stringValue = ""
        showStatus(message)
    }

    func show(_ spec: FormSpec) {
        clear(message: "")
        self.spec = spec
        for (i, field) in spec.fields.enumerated() {
            let label = NSTextField(labelWithString: field.label.uppercased())
            label.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
            label.textColor = Theme.textDim
            label.frame = NSRect(x: 0, y: 8, width: Self.labelWidth - 8, height: 16)

            let box = NSView()
            box.wantsLayer = true
            box.layer?.backgroundColor = Theme.bgItem.cgColor
            box.layer?.cornerRadius = 4

            let input = FormTextField(string: field.value)
            input.font = Theme.bodyFont
            input.textColor = Theme.text
            input.isBezeled = false
            input.drawsBackground = false
            input.focusRingType = .none
            input.usesSingleLineMode = true
            input.cell?.isScrollable = true
            input.delegate = self
            input.onFocus = { [weak self] in self?.didFocus(i) }
            box.addSubview(input)

            let row = FormRowView()
            row.addSubview(label)
            row.addSubview(box)
            addSubview(row)
            rows.append(row)
            inputs.append(input)
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        focus(0)
    }

    func showStatus(_ message: String, failed: Bool = false) {
        statusLabel.stringValue = message
        statusLabel.textColor = failed ? NSColor(hex: 0xf85149) : Theme.textDim
        needsLayout = true
    }

    override func layout() {
        super.layout()
        for (i, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(i) * Self.rowHeight, width: bounds.width, height: Self.rowHeight)
            let box = row.subviews[1]
            box.frame = NSRect(x: Self.labelWidth, y: 2, width: bounds.width - Self.labelWidth, height: Self.rowHeight - 6)
            inputs[i].frame = NSRect(x: 6, y: 5, width: box.bounds.width - 12, height: 18)
        }
        // With no fields the status is the only content, so it goes at the top.
        let top = rows.isEmpty ? 0 : CGFloat(rows.count) * Self.rowHeight + 8
        let x = rows.isEmpty ? 0 : Self.labelWidth
        let width = max(0, bounds.width - x)
        statusLabel.frame = NSRect(x: x, y: top, width: width, height: statusLabel.stringValue.isEmpty ? 0 : 34)
        let hintTop = statusLabel.frame.maxY
        hintLabel.frame = NSRect(x: x, y: hintTop, width: width, height: max(0, bounds.height - hintTop))
    }

    // MARK: - Focus

    private func focus(_ index: Int) {
        guard inputs.indices.contains(index) else { return }
        let input = inputs[index]
        window?.makeFirstResponder(input)
        // A new first responder selects all its text, and typing would replace it.
        input.currentEditor()?.selectedRange = NSRange(location: (input.stringValue as NSString).length, length: 0)
    }

    private func moveFocus(by delta: Int) {
        guard !inputs.isEmpty else { return }
        focus((focused + delta + inputs.count) % inputs.count)
    }

    private func didFocus(_ index: Int) {
        focused = index
        updateHint()
    }

    // MARK: - Completion

    /// The text being typed: for a list, the part after the last comma.
    private func partial(_ index: Int) -> String {
        let text = inputs[index].stringValue
        guard spec?.fields[index].list == true else { return text }
        return (text.components(separatedBy: ",").last ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// Known values that fit what is typed, those that start with it first. None
    /// when it is already a known value.
    private func matches(_ index: Int) -> [String] {
        guard let field = spec?.fields[index], let choices = field.choices else { return [] }
        let text = partial(index)
        if choices.contains(text) && field.list != true { return [] }
        var available = choices
        if field.list == true {
            let used = Set(inputs[index].stringValue.components(separatedBy: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            })
            available.removeAll { used.contains($0) }
            // An empty or complete part: offer all that is left.
            if text.isEmpty || choices.contains(text) { return available }
        } else if text.isEmpty {
            return []
        }
        let fitting = available.filter { $0.localizedStandardContains(text) }
        let starts = fitting.filter { $0.lowercased().hasPrefix(text.lowercased()) }
        return starts + fitting.filter { !starts.contains($0) }
    }

    private func updateHint() {
        guard inputs.indices.contains(focused) else { return }
        let all = matches(focused)
        hintLabel.stringValue = all.prefix(30).joined(separator: "  ·  ") + (all.count > 30 ? "  ·  …" : "")
    }

    /// Complete what is typed to the first match. False when there is nothing to do.
    private func complete() -> Bool {
        guard let field = spec?.fields[focused], let choices = field.choices,
              let editor = inputs[focused].currentEditor() else { return false }
        let text = partial(focused)
        let full = inputs[focused].stringValue
        guard !text.isEmpty, !choices.contains(text),
              editor.selectedRange == NSRange(location: (full as NSString).length, length: 0),
              let match = matches(focused).first else { return false }
        if field.list == true {
            var parts = full.components(separatedBy: ",")
            parts[parts.count - 1] = match
            inputs[focused].stringValue = parts.joined(separator: ",")
        } else {
            inputs[focused].stringValue = match
        }
        editor.selectedRange = NSRange(location: (inputs[focused].stringValue as NSString).length, length: 0)
        updateHint()
        return true
    }

    private func save() {
        guard let spec = spec else { return }
        var changed: [String: String] = [:]
        for (field, input) in zip(spec.fields, inputs) where input.stringValue != field.value {
            changed[field.key] = input.stringValue
        }
        onSave?(spec.context, changed)
    }

    /// Hermes has no menu bar, and Cmd+C, V, X, A and Z come from an Edit menu.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let editor = window?.firstResponder as? NSTextView else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "c": editor.copy(nil)
        case "v": editor.pasteAsPlainText(nil)
        case "x": editor.cut(nil)
        case "a": editor.selectAll(nil)
        case "z": editor.undoManager?.undo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

extension FormView: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        updateHint()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): onCancel?()
        case #selector(NSResponder.insertNewline(_:)): save()
        case #selector(NSResponder.insertTab(_:)): if !complete() { moveFocus(by: 1) }
        case #selector(NSResponder.insertBacktab(_:)), #selector(NSResponder.moveUp(_:)): moveFocus(by: -1)
        case #selector(NSResponder.moveDown(_:)): moveFocus(by: 1)
        default: return false
        }
        return true
    }
}

private class FormRowView: NSView {
    override var isFlipped: Bool { true }
}

/// Tells the form when it gets the keyboard, also by a click.
private class FormTextField: NSTextField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }
}
