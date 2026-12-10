import AppKit

/// 工具栏按钮的工厂（清理方案 T14 / WC B11：原来阅读窗、参考窗各写一套 `button` / `toggleButton` / `popoverButton`，
/// 参考窗那份里还夹着只属于「目录」那一枚的逻辑）。
@MainActor
enum ToolbarItems {
    /// 图标尺寸：阅读窗用默认；参考窗是紧凑工具栏，默认大号会顶到上下边缘。
    enum IconSize { case regular, small }

    static func icon(_ symbol: String, _ label: String, _ size: IconSize) -> NSImage? {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return size == .small ? img?.withSymbolConfiguration(.init(scale: .small)) : img
    }

    /// 标准按钮（系统画、走 `validateToolbarItem`）。
    static func button(_ id: NSToolbarItem.Identifier, _ label: String, _ symbol: String,
                       target: AnyObject, action: Selector, size: IconSize = .regular) -> NSToolbarItem {
        let it = NSToolbarItem(itemIdentifier: id)
        it.label = label
        it.paletteLabel = label
        it.toolTip = label
        it.image = icon(symbol, label, size)
        it.target = target
        it.action = action
        it.isBordered = true
        return it
    }

    /// 自带一个 `NSButton` 当 view 的按钮：要弹面板的那几枚得锚在真实 view 上（标准 item 不把它内部的按钮交出来）；
    /// `toggle` = 开关型（`pushOnPushOff` 让系统画选中背景——只换 SF Symbol 的实心变体根本看不出来）。
    /// 🔴 带 view 的 item 拿不到 `validateToolbarItem`，状态由调用方自己推。
    static func viewButton(_ id: NSToolbarItem.Identifier, _ label: String, _ symbol: String,
                           target: AnyObject, action: Selector, toggle: Bool = false, size: IconSize = .regular) -> NSToolbarItem {
        let it = NSToolbarItem(itemIdentifier: id)
        let btn = NSButton(frame: size == .small ? NSRect(x: 0, y: 0, width: 32, height: 24) : NSRect(x: 0, y: 0, width: 34, height: 26))
        btn.image = icon(symbol, label, size)
        btn.imagePosition = .imageOnly
        btn.bezelStyle = .texturedRounded
        if toggle { btn.setButtonType(.pushOnPushOff) } else { btn.isBordered = true }
        btn.target = target
        btn.action = action
        it.view = btn
        it.label = label
        it.paletteLabel = label
        it.toolTip = label
        return it
    }
}

/// 工具栏按钮弹出的面板：一次只开一个，再点同一枚就是关掉（与 SwiftUI `.popover(isPresented:)` 的手感一致）。
/// 清理方案 T14 / WC B11：原来阅读窗的 `present(_:from:)`、参考窗的 `showPicker` / `showContents` 各写一遍。
@MainActor
final class PopoverToggle {
    private(set) var popover: NSPopover?

    var isShown: Bool { popover?.isShown == true }

    /// 开着就关；否则 `make()` 出一个弹在 `view` 下方。
    /// 🔴 `preferredEdge: .maxY` 才是「按钮下方」：`NSToolbarItemViewer` 里那个按钮是**翻转坐标系**，maxY 是视觉下边。
    func toggle(from view: NSView, make: () -> NSPopover?) {
        if isShown { close(); return }
        guard let p = make() else { return }
        popover = p
        p.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    /// 用一个面板控制器建弹出框：尺寸显式给死（尺寸不定的弹出框定位会跑偏），之后内容变高变矮按 `preferredContentSize` 跟着变。
    static func popover(for vc: NSViewController) -> NSPopover {
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = .transient
        _ = vc.view
        p.contentSize = vc.preferredContentSize != .zero ? vc.preferredContentSize : vc.view.fittingSize
        return p
    }

    func close() {
        popover?.performClose(nil)
        popover = nil
    }
}
