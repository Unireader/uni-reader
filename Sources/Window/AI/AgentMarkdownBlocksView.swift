import AppKit

// 2026-12-02 起 Agent 面板的 Markdown 正文改用引擎包的只读视图（`AgentMarkdownView`），原来这里的「按段显示」各段视图
// （文字段 / 代码块 / 图片 / 分隔线）随旧引擎一起去掉了；只剩工具输出（`AgentToolOutputView`）还在用的可选中文字视图。

/// 只读可选中的文字（TextKit 1）：右键菜单后面接外面给的项、记下右键点在第几个字上。
@MainActor
final class AgentSelectableTextView: NSTextView {
    var extraMenuItems: () -> [NSMenuItem] = { [] }
    /// 上一次右键点在第几个字上（nil = 没点在字上）。
    private(set) var menuCharIndex: Int?

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        if let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 {
            var frac: CGFloat = 0
            let local = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
            let i = lm.characterIndex(for: local, in: tc, fractionOfDistanceBetweenInsertionPoints: &frac)
            let glyphs = lm.glyphRange(forCharacterRange: NSRange(location: i, length: 1), actualCharacterRange: nil)
            let rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
            menuCharIndex = rect.contains(local) ? i : nil
        } else {
            menuCharIndex = nil
        }
        let menu = super.menu(for: event) ?? NSMenu()
        let items = extraMenuItems()
        if !items.isEmpty {
            menu.addItem(.separator())
            items.forEach(menu.addItem)
        }
        return menu
    }

    override func copy(_ sender: Any?) {
        let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        guard let storage = textStorage, !ranges.isEmpty else { return super.copy(sender) }
        // 段内换行是 U+2028（排版用），拷出去换回普通换行
        let out = ranges.map { (storage.string as NSString).substring(with: $0) }.joined(separator: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out, forType: .string)
    }
}
