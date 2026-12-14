import AppKit
import UniCore

// 阅读窗格上的几样小部件（AppKit 版，替代 `ReaderPane` 里的 SwiftUI 浮层）。
// 🔴 外观红线：只用系统材质与系统控件；材质底上的文字 / 图标一律主色（`labelColor`），层级差异用字号表达。
// 角标的底是系统玻璃胶囊（`GlassShell`，决策 9：原来是材质 + 自画的发丝描边）。查找条 2026-12-13 换成 `FindBar`。

/// 一排内容贴满玻璃胶囊（角标用）：外面按 `fittingSize` 摆，尺寸由这排内容撑出来。
private func fill(_ shell: GlassShell, with stack: NSStackView) {
    stack.translatesAutoresizingMaskIntoConstraints = false
    shell.content.addSubview(stack)
    NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: shell.content.leadingAnchor),
        stack.trailingAnchor.constraint(equalTo: shell.content.trailingAnchor),
        stack.topAnchor.constraint(equalTo: shell.content.topAnchor),
        stack.bottomAnchor.constraint(equalTo: shell.content.bottomAnchor),
    ])
}

// MARK: - 角标（正在索引 / 正在对齐扫描页）

final class StatusBadgeView: GlassShell {
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(capsule: true)
        icon.contentTintColor = .labelColor
        label.textColor = .labelColor
        label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        fill(self, with: stack)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func set(symbol: String, text: String) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if label.stringValue != text { label.stringValue = text }
    }
}

// MARK: - 空白提示（没有文档 / 文件找不到）

/// 系统「内容不可用」的样子：大号符号 + 标题 + 说明 + 可选按钮，居中。
final class PlaceholderView: NSView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton()
    private var action: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular)
        icon.contentTintColor = .labelColor
        title.font = .systemFont(ofSize: 17, weight: .bold)
        title.alignment = .center
        detail.font = .preferredFont(forTextStyle: .body)
        detail.textColor = .labelColor
        detail.alignment = .center
        detail.preferredMaxLayoutWidth = 360
        button.bezelStyle = .push
        button.target = self
        button.action = #selector(tapped)
        let stack = NSStackView(views: [icon, title, detail, button])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(14, after: icon)
        stack.setCustomSpacing(16, after: detail)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func set(symbol: String, title t: String, detail d: String, button b: String? = nil, action: (() -> Void)? = nil) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        title.stringValue = t
        detail.stringValue = d
        button.isHidden = b == nil
        button.title = b ?? ""
        self.action = action
    }

    @objc private func tapped() { action?() }
}
