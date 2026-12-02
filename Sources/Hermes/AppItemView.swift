import AppKit

/// Single app cell: 48x48 rounded icon + centered label below
class AppItemView: NSView {
    // Sized from the start: an NSImageView that gets its image while its frame
    // is zero prepares a 1024px copy (4 MB per icon). `make check-memory`
    // catches this.
    private let iconView = NSImageView(
        frame: NSRect(x: 0, y: 0, width: Theme.appIconSize, height: Theme.appIconSize))
    private let nameLabel = NSTextField(labelWithString: "")

    var isHighlighted = false {
        didSet { needsDisplay = true }
    }

    var onClick: (() -> Void)?

    private(set) var appInfo: AppInfo?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        wantsLayer = true
        layer?.cornerRadius = 8

        // Icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 10
        iconView.layer?.masksToBounds = true
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        // Name label
        nameLabel.font = Theme.appNameFont
        nameLabel.textColor = Theme.text
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        nameLabel.isBezeled = false
        nameLabel.drawsBackground = false
        nameLabel.isEditable = false
        nameLabel.isSelectable = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        let iconSize = Theme.appIconSize

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: iconSize),
            iconView.heightAnchor.constraint(equalToConstant: iconSize),

            nameLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
            nameLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            nameLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 80),
        ])
    }

    func configure(app: AppInfo) {
        appInfo = app
        nameLabel.stringValue = app.name

        iconView.image = AppScanner.loadIcon(for: app)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            layer?.backgroundColor = Theme.bgHover.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        super.draw(dirtyRect)
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}
