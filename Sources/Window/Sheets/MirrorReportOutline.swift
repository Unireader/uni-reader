import AppKit

/// 离线副本同步面板里那份「合并会做什么」的报告（`MirrorSyncController`）：每条一行，有细节的可展开。
///
/// 🔴 **条目在换报告时一次建好，数据源只读**（清理方案 P0-16）：`NSOutlineView` 不持有条目、按对象身份认展开状态，
/// 原来每被问一次「顶层几条」就重建一批、细节行每次现包一个新 `NSString`——展开的行会自己收起，最坏时表格拿着已释放的旧对象。
/// 从面板控制器里拆出来单独成一个数据源，界面测试 `MirrorReportOutlineTests` 直接测它。
@MainActor
final class MirrorReportOutline: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    final class LineItem {
        let text: String
        /// 细节行：建一次、之后一直是这几个对象。
        let detail: [NSString]
        init(_ t: String, _ d: [String]) { text = t; detail = d.map { $0 as NSString } }
    }

    /// 文字最宽多少（换行用）。
    var textWidth: CGFloat
    private var items: [LineItem] = []

    init(textWidth: CGFloat) {
        self.textWidth = textWidth
    }

    /// 换一份报告（干跑结果回来时调），之后由调用方 `reloadData()`。
    func show(_ lines: [(text: String, detail: [String])]) {
        items = lines.map { LineItem($0.text, $0.detail) }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let item else { return items.count }
        return (item as? LineItem)?.detail.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let li = item as? LineItem { return li.detail[index] }
        return items[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? LineItem).map { !$0.detail.isEmpty } ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let t: NSTextField
        if let li = item as? LineItem {
            t = NSTextField(wrappingLabelWithString: li.text)
        } else {
            t = NSTextField(wrappingLabelWithString: (item as? NSString as String?) ?? "")
            t.font = .preferredFont(forTextStyle: .callout)
        }
        t.preferredMaxLayoutWidth = textWidth
        return t
    }
}
