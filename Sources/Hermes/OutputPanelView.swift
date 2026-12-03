import AppKit

/// Scrollable, read-only monospace text for `{"panel": "cmd"}` commands and for
/// a submenu's live `"_panel"`.
/// Renders basic ANSI SGR codes: reset, bold, dim, and the 8 + 8 bright colors.
class OutputPanelView: NSView {
    private let scrollView = NSScrollView()
    private let textView = NSTextView()

    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let boldFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)

    /// Plain text of what is shown, for copying.
    private(set) var plainText = ""

    override init(frame: NSRect) {
        super.init(frame: frame)

        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showMessage(_ message: String) {
        plainText = ""
        textView.textStorage?.setAttributedString(NSAttributedString(
            string: message,
            attributes: [.font: Self.font, .foregroundColor: Theme.textDim]))
    }

    /// Replace the text but stay at the same scroll position. Drops the newline
    /// at the end: it would take one line of the little room under the buttons.
    func updateOutput(_ output: String) {
        let rendered = ANSIRenderer.render(output.hasSuffix("\n") ? String(output.dropLast()) : output)
        guard textView.textStorage?.isEqual(to: rendered) != true else { return }
        plainText = rendered.string
        textView.textStorage?.setAttributedString(rendered)
    }

    func showOutput(_ output: String) {
        let rendered = ANSIRenderer.render(output)
        plainText = rendered.string
        textView.textStorage?.setAttributedString(rendered)
        textView.scrollToBeginningOfDocument(nil)
    }
}

/// Turns text with ANSI SGR escapes into an attributed string in Hermes's colors.
enum ANSIRenderer {
    // Status colors from the dark ui-style tokens; gray is Hermes's dim text.
    private static let palette: [Int: NSColor] = [
        30: NSColor(white: 0.35, alpha: 1),
        31: NSColor(hex: 0xf85149),
        32: NSColor(hex: 0x3fb950),
        33: NSColor(hex: 0xd29922),
        34: NSColor(hex: 0x58a6ff),
        35: NSColor(hex: 0xbc8cff),
        36: Theme.accent,
        37: Theme.text,
        90: Theme.textDim,
        91: NSColor(hex: 0xff7b72),
        92: NSColor(hex: 0x56d364),
        93: NSColor(hex: 0xe3b341),
        94: NSColor(hex: 0x79c0ff),
        95: NSColor(hex: 0xd2a8ff),
        96: NSColor(hex: 0x56d4dd),
        97: NSColor.white,
    ]

    static func render(_ text: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var color: NSColor = Theme.text
        var bold = false
        var dim = false

        func attrs() -> [NSAttributedString.Key: Any] {
            [.font: bold ? OutputPanelView.boldFont : OutputPanelView.font,
             .foregroundColor: dim ? Theme.textDim : color]
        }

        // Split on ESC; each piece after the first starts with "[<params>m".
        let pieces = text.components(separatedBy: "\u{1b}")
        for (i, piece) in pieces.enumerated() {
            var rest = Substring(piece)
            if i > 0 {
                guard rest.first == "[",
                      let end = rest.firstIndex(where: { $0.isLetter }) else {
                    out.append(NSAttributedString(string: String(rest), attributes: attrs()))
                    continue
                }
                let params = rest[rest.index(after: rest.startIndex)..<end]
                if rest[end] == "m" {
                    let codes = params.split(separator: ";").compactMap { Int($0) }
                    for code in codes.isEmpty ? [0] : codes {
                        switch code {
                        case 0: color = Theme.text; bold = false; dim = false
                        case 1: bold = true
                        case 2: dim = true
                        case 22: bold = false; dim = false
                        case 39: color = Theme.text
                        default: if let c = palette[code] { color = c }
                        }
                    }
                }
                // Other escape sequences (cursor moves, clears) are dropped.
                rest = rest[rest.index(after: end)...]
            }
            if !rest.isEmpty {
                out.append(NSAttributedString(string: String(rest), attributes: attrs()))
            }
        }
        return out
    }
}
