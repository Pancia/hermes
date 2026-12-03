import AppKit

/// One row of a pick list: the value the command gets back, and a dim detail.
struct PickItem {
    let value: String
    let detail: String
}

/// Filter field over a list where several rows can be marked, for
/// `{"pick": "list command", "run": "command"}` entries.
class PickListView: NSView {
    /// The marked rows, or the highlighted one when none is marked.
    var onChoose: (([String]) -> Void)?
    var onCancel: (() -> Void)?
    var onMarksChanged: ((Int) -> Void)?

    private let searchField = NSTextField()
    private let scrollView = NSScrollView()
    private let rowsView = PickRowsView()
    private var allItems: [PickItem] = []

    override init(frame: NSRect) {
        super.init(frame: frame)

        searchField.font = Theme.bodyFont
        searchField.textColor = Theme.text
        searchField.backgroundColor = Theme.bgItem
        searchField.isBezeled = false
        searchField.focusRingType = .none
        searchField.placeholderString = "Type to filter..."
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(searchField)

        rowsView.onClick = { [weak self] row in self?.toggleMark(row) }
        scrollView.documentView = rowsView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: topAnchor),
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 28),

            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Empty the list, show a message in its place, and take the keyboard.
    func activate(message: String) {
        searchField.stringValue = ""
        rowsView.marked = []
        setItems([], emptyMessage: message)
        window?.makeFirstResponder(searchField)
    }

    /// Keeps what was typed while the list loaded.
    func setItems(_ items: [PickItem], emptyMessage: String) {
        allItems = items
        rowsView.emptyMessage = emptyMessage
        applyFilter()
    }

    private func applyFilter() {
        // Every word must be in the row, in any order. Case and accents do not count.
        let words = searchField.stringValue.split(separator: " ")
        rowsView.items = allItems.filter { item in
            words.allSatisfy { item.value.localizedStandardContains($0) }
        }
        rowsView.selected = 0
        resizeRows()
        rowsView.scroll(.zero)
    }

    private func resizeRows() {
        let visible = scrollView.contentSize
        let height = CGFloat(rowsView.items.count) * PickRowsView.rowHeight
        rowsView.setFrameSize(NSSize(width: visible.width, height: max(height, visible.height)))
        rowsView.needsDisplay = true
    }

    override func layout() {
        super.layout()
        resizeRows()
    }

    private func move(by delta: Int) {
        let count = rowsView.items.count
        guard count > 0 else { return }
        select((rowsView.selected + delta + count) % count)
    }

    private func select(_ row: Int) {
        rowsView.selected = row
        rowsView.scrollToVisible(rowsView.rect(ofRow: row))
        rowsView.needsDisplay = true
    }

    private func toggleMark(_ row: Int) {
        guard rowsView.items.indices.contains(row) else { return }
        let value = rowsView.items[row].value
        if rowsView.marked.remove(value) == nil {
            rowsView.marked.insert(value)
        }
        select(row)
        // So that typing starts a new filter, for the next row to mark.
        searchField.currentEditor()?.selectAll(nil)
        onMarksChanged?(rowsView.marked.count)
    }

    private func choose() {
        if !rowsView.marked.isEmpty {
            // Marked rows count even when the filter hides them.
            onChoose?(allItems.map(\.value).filter(rowsView.marked.contains))
        } else if rowsView.items.indices.contains(rowsView.selected) {
            onChoose?([rowsView.items[rowsView.selected].value])
        }
    }
}

extension PickListView: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        applyFilter()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): onCancel?()
        case #selector(NSResponder.insertNewline(_:)): choose()
        case #selector(NSResponder.moveDown(_:)): move(by: 1)
        case #selector(NSResponder.moveUp(_:)): move(by: -1)
        case #selector(NSResponder.insertTab(_:)):
            toggleMark(rowsView.selected)
            if rowsView.selected + 1 < rowsView.items.count { move(by: 1) }
        case #selector(NSResponder.insertBacktab(_:)): toggleMark(rowsView.selected)
        default: return false
        }
        return true
    }
}

/// Draws the rows itself, and only those on screen: a list can be hundreds long
/// and changes on every key.
private class PickRowsView: NSView {
    static let rowHeight: CGFloat = 28

    var items: [PickItem] = []
    var selected = 0
    var marked: Set<String> = []
    var emptyMessage = ""
    var onClick: ((Int) -> Void)?

    override var isFlipped: Bool { true }

    func rect(ofRow row: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(row) * Self.rowHeight, width: bounds.width, height: Self.rowHeight)
    }

    private static let truncating: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    private func draw(_ text: String, in rect: NSRect, font: NSFont, color: NSColor) {
        let string = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: Self.truncating])
        let height = ceil(string.size().height)
        string.draw(in: NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height))
    }

    override func draw(_ dirtyRect: NSRect) {
        if items.isEmpty {
            draw(emptyMessage, in: rect(ofRow: 0).insetBy(dx: 12, dy: 0), font: Theme.bodyFont, color: Theme.textDim)
            return
        }
        let first = max(0, Int(dirtyRect.minY / Self.rowHeight))
        let last = min(items.count - 1, Int(dirtyRect.maxY / Self.rowHeight))
        guard first <= last else { return }
        for row in first...last {
            let item = items[row]
            let rect = self.rect(ofRow: row)
            if row == selected {
                Theme.bgHover.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 1), xRadius: 4, yRadius: 4).fill()
            }
            let isMarked = marked.contains(item.value)
            if isMarked {
                draw("✓", in: NSRect(x: 12, y: rect.minY, width: 18, height: rect.height),
                     font: Theme.keyFont, color: Theme.accent)
            }
            let detailWidth: CGFloat = item.detail.isEmpty ? 0 : 90
            draw(item.value, in: NSRect(x: 34, y: rect.minY, width: rect.width - 34 - detailWidth - 12, height: rect.height),
                 font: Theme.bodyFont, color: isMarked ? Theme.accent : Theme.text)
            if !item.detail.isEmpty {
                let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                let width = min(detailWidth, ceil((item.detail as NSString).size(withAttributes: [.font: font]).width))
                draw(item.detail, in: NSRect(x: rect.width - 16 - width, y: rect.minY, width: width, height: rect.height),
                     font: font, color: Theme.textDim)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        onClick?(Int(y / Self.rowHeight))
    }
}
