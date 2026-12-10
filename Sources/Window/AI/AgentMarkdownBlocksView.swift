import AppKit

// 2026-12-02 起 Agent 面板的 Markdown 正文改用引擎包的只读视图（`StaticMarkdownView`），原来这里的「按段显示」各段视图
// （文字段 / 代码块 / 图片 / 分隔线）随旧引擎一起去掉了；只剩工具输出（`AgentToolOutputView`）还在用的可选中文字视图。

/// 只读可选中的文字（TextKit 1）：右键菜单后面接外面给的项。
@MainActor
final class AgentSelectableTextView: NSTextView {
    var extraMenuItems: () -> [NSMenuItem] = { [] }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let items = extraMenuItems()
        if !items.isEmpty {
            menu.addItem(.separator())
            items.forEach(menu.addItem)
        }
        return menu
    }
}
