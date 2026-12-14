import AppKit
import Combine
import UniCore
import UniStore

/// Inspector 各页共用的小零件：分区标题、空提示、条目行……（清理方案 T18 / WC C3 从 InspectorViewController 拆出）。
extension InspectorViewController {
    // MARK: 小零件

    func label(_ s: String, _ style: NSFont.TextStyle) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .preferredFont(forTextStyle: style)
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return t
    }

    func multiline(_ s: String, _ style: NSFont.TextStyle, lines: Int) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = .preferredFont(forTextStyle: style)
        t.maximumNumberOfLines = lines
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return t
    }

    /// `tint` 只给表示状态的图标用（习题做对 / 做错）；`help` = 图标的悬停提示与读屏文字。
    func symbolLabel(_ symbol: String, _ text: String, tint: NSColor? = nil, help: String? = nil) -> NSView {
        let img = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: help) ?? NSImage())
        img.symbolConfiguration = .init(textStyle: .callout)
        if let tint { img.contentTintColor = tint }
        img.toolTip = help
        return hstack([img, label(text, .callout)], spacing: 4)
    }

    func sectionTitle(_ s: String) -> NSTextField {
        let t = label(s, .subheadline)
        t.font = .systemFont(ofSize: t.font?.pointSize ?? 11, weight: .semibold)
        t.textColor = .labelColor
        return t
    }

    func hint(_ s: String) -> NSTextField {
        let t = multiline(s, .callout, lines: 0)
        t.textColor = .labelColor
        return t
    }

    func kvRow(_ k: String, _ v: String) -> NSView {
        let kl = label(k, .callout)
        kl.textColor = .labelColor
        kl.setContentCompressionResistancePriority(.required, for: .horizontal)
        let vl = multiline(v, .callout, lines: 0)
        vl.alignment = .right
        return hstack([kl, flexible(), vl], alignment: .firstBaseline, spacing: 12)
    }

    func badge(_ text: String, _ color: NSColor) -> NSView {
        let t = NSTextField(labelWithString: text)
        t.font = .preferredFont(forTextStyle: .caption2)
        t.textColor = color
        t.wantsLayer = true
        t.setContentCompressionResistancePriority(.required, for: .horizontal)
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = color.withAlphaComponent(0.2).cgColor
        box.layer?.cornerRadius = 7
        t.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(t)
        NSLayoutConstraint.activate([
            t.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 5),
            t.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -5),
            t.topAnchor.constraint(equalTo: box.topAnchor, constant: 1),
            t.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -1),
        ])
        return box
    }

    func iconButton(_ symbol: String, _ tip: String, tint: NSColor = .labelColor,
                            action: @escaping () -> Void) -> NSButton {
        let b = ClosureButton(action: action)
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        b.imagePosition = .imageOnly
        b.isBordered = false
        b.contentTintColor = tint
        b.toolTip = tip
        return b
    }

    func hstack(_ v: [NSView], alignment: NSLayoutConstraint.Attribute = .centerY, spacing: CGFloat = 6) -> NSStackView {
        let s = NSStackView(views: v)
        s.orientation = .horizontal
        s.alignment = alignment
        s.spacing = spacing
        return s
    }

    func vstack(_ v: [NSView], spacing: CGFloat) -> NSStackView {
        let s = NSStackView(views: v)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        return s
    }

    func flexible() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return v
    }

    func spacer(_ h: CGFloat) -> NSView {
        let v = NSView()
        v.heightAnchor.constraint(equalToConstant: h).isActive = true
        return v
    }
}
