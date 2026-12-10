import AppKit
import Combine
import Quartz
import UniCore
import UniStore


/// 书库里一本书的那一行：图标 + 书名；服务器工作区里正在下载的书，行尾多一个圆形进度 + 百分比
/// （2026-10-29 用户要求「下载进度显示在条目上」）。进度变了就地改（`setDownload`），不重建行。
final class DocRowCell: NSTableCellView {   // 不加 private：界面测试 DisabledLookTests 量它
    let docID: String
    private let ring = NSProgressIndicator()
    private let percent = NSTextField(labelWithString: "")

    init(docID: String, symbol: String, title: String, dim: Bool, kept: Bool = false, tip: String?) {
        self.docID = docID
        super.init(frame: .zero)
        // 「保持离线」的标记（服务器工作区，§13.15）：行尾一个小图标，玻璃底上用 `labelColor`（红线 ④）
        let keptMark = NSImageView(image: NSImage(systemSymbolName: "arrow.down.circle",
                                                  accessibilityDescription: L("Kept offline")) ?? NSImage())
        keptMark.contentTintColor = .labelColor
        keptMark.isHidden = !kept
        let img = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        // 本机还没有文件 =「不可用」：图标交给系统画（isEnabled），文字用系统的不可用色（文字标签设 isEnabled 不会变淡；用户 2026-12-06 看过演示定）
        img.isEnabled = !dim
        let t = NSTextField(labelWithString: title)
        t.lineBreakMode = .byTruncatingTail
        t.textColor = dim ? .disabledControlTextColor : .labelColor
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        t.setContentHuggingPriority(.defaultLow, for: .horizontal)   // 书名撑满，进度靠行尾
        imageView = img
        textField = t
        toolTip = tip
        ring.style = .spinning
        ring.isIndeterminate = false
        ring.controlSize = .small
        ring.minValue = 0
        ring.maxValue = 1
        // 玻璃底上的字一律 `labelColor`（红线 ④）
        percent.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        percent.textColor = .labelColor
        percent.alignment = .right
        percent.stringValue = "100%"   // 按最宽的量好宽度，位数变了圆环不跟着挪
        let percentWidth = ceil(percent.intrinsicContentSize.width)
        for v in [keptMark, ring, percent] as [NSView] {
            v.setContentCompressionResistancePriority(.required, for: .horizontal)
            v.setContentHuggingPriority(.required, for: .horizontal)
        }
        let stack = NSStackView(views: [img, t, keptMark, ring, percent])
        stack.distribution = .fill
        stack.spacing = 6
        stack.setCustomSpacing(4, after: ring)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            img.widthAnchor.constraint(equalToConstant: 16),
            keptMark.widthAnchor.constraint(equalToConstant: 14),
            ring.widthAnchor.constraint(equalToConstant: 16),
            ring.heightAnchor.constraint(equalToConstant: 16),
            percent.widthAnchor.constraint(equalToConstant: percentWidth),
        ])
        setDownload(nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// nil = 没在下（进度与百分比都藏起来，书名占满整行）。
    func setDownload(_ fraction: Double?) {
        ring.isHidden = fraction == nil
        percent.isHidden = fraction == nil
        guard let fraction else { return }
        ring.doubleValue = fraction
        percent.stringValue = String(format: "%d%%", Int(fraction * 100))
    }
}


/// 侧栏的大纲视图：多一道「这几行能不能拖起来」（`SIDEBAR-DRAG-PLAN.md`）。
final class SidebarOutlineView: NSOutlineView {
    var canDrag: (IndexSet, NSPoint) -> Bool = { _, _ in true }
    /// 空格：选中的是图片就开 / 关快速查看（同访达）。返回 false = 不归它管，照常处理。
    var onSpace: () -> Bool = { false }
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " ", event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           onSpace() { return }
        super.keyDown(with: event)
    }
    override func canDragRows(with rowIndexes: IndexSet, at mouseDownPoint: NSPoint) -> Bool {
        canDrag(rowIndexes, mouseDownPoint) && super.canDragRows(with: rowIndexes, at: mouseDownPoint)
    }
}
