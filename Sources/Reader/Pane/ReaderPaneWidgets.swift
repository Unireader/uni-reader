import AppKit
import UniCore

// 阅读窗格上的几样小部件（AppKit 版，替代 `ReaderPane` 里的 SwiftUI 浮层）。
// 🔴 外观红线：只用系统材质与系统控件；材质底上的文字 / 图标一律主色（`labelColor`），层级差异用字号表达。
// 查找条与角标的底是系统玻璃胶囊（`GlassShell`，决策 9：原来是材质 + 自画的发丝描边）。

/// 一排内容贴满玻璃胶囊（查找条 / 角标共用）：外面按 `fittingSize` 摆，尺寸由这排内容撑出来。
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

// MARK: - 查找状态条（Safari 式：命中计数 + 上 / 下一个）

/// 有搜索词时浮在阅读区顶部。输入框在工具栏（`NSSearchToolbarItem`），这里只补「导航」这一层；
/// 最右那枚开关搜索结果浮窗（`SearchResultsCard`，只有 PDF 有，Markdown 笔记标签下隐藏）。
final class FindBannerView: GlassShell {
    let label = NSTextField(labelWithString: "")
    let prev = NSButton()
    let next = NSButton()
    let list = NSButton()

    init() {
        super.init(capsule: true)
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textColor = .labelColor
        for (b, symbol, tip) in [(prev, "chevron.up", L("Previous Match")), (next, "chevron.down", L("Next Match")),
                                 (list, "list.bullet", L("Search Results"))] {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
            b.imagePosition = .imageOnly
            b.isBordered = false
            b.contentTintColor = .labelColor
            b.toolTip = tip
            b.widthAnchor.constraint(equalToConstant: 24).isActive = true
            b.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        let stack = NSStackView(views: [label, prev, next, list])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 12, bottom: 3, right: 8)
        fill(self, with: stack)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func update(_ session: DocSession) {
        update(query: session.searchQuery, searching: session.isSearching,
               currentIndex: session.currentMatchIndex, matchCount: session.searchMatches.count)
    }

    func update(query: String, searching: Bool, currentIndex: Int?, matchCount: Int) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        if searching { text = L("Searching…") }
        else if q.isEmpty { text = "" }
        else if matchCount == 0 { text = L("No matches") }
        else { text = String(format: L("%d of %d"), (currentIndex ?? 0) + 1, matchCount) }
        if label.stringValue != text { label.stringValue = text }
        prev.isEnabled = matchCount > 0
        next.isEnabled = matchCount > 0
    }

    /// 结果浮窗开关：`available` = 当前内容有浮窗（PDF）；开着时图标用强调色。
    func setListToggle(available: Bool, on: Bool) {
        list.isHidden = !available
        list.contentTintColor = on ? .controlAccentColor : .labelColor
        list.toolTip = on ? L("Hide Search Results") : L("Show Search Results")
    }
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
