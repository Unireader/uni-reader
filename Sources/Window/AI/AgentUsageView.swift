import ACPModel
import AppKit
import Combine
import UniCore
import UniformTypeIdentifiers

// MARK: - 上下文占用

/// 上下文占用（`AgentContextUsage`）：输入框底行发送钮左边的「7%」，字号 / 颜色 / 高度同旁边的模型菜单；
/// 悬停看具体数字，单击弹菜单：具体数字 +「压缩上下文」（Agent 报了压缩命令才有，`AgentChat.compactCommand`）。
/// Agent 没报占用时藏起来（不自己估），由输入区管显隐。
///
/// 2026-10-27 用户实测嫌丑（截图）后改成只有百分比：原来左边还有一个系统圆形进度（确定进度的 spinning 样式），
/// Tahoe 上画成细线圆圈里一块扇形，像个钟面；用户在纯百分比 / 容量条 / token 数三种离屏样张里选了这种。
/// 百分比用无边框按钮而不是下拉按钮：下拉按钮自带箭头和留白，「5%」要占 100pt。
@MainActor
final class AgentUsageView: NSButton {
    private var menuToShow = NSMenu()
    /// 「值变了才重建」用的快照（同输入区那几个菜单）。
    private var key: String?

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        target = self
        action = #selector(showMenu)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 摆在底行时要多宽。🔴 别用 `sizeToFit()` 量：它连高度一起改小，摆位时宽度没变就不会再设 frame，
    /// 文字留在缩小后的框里、比旁边的模型菜单高出一截（2026-10-27 用户截图里的「7%」偏上就是这个）。
    var preferredWidth: CGFloat { ceil(intrinsicContentSize.width) }

    func update(_ usage: AgentContextUsage, compact: (() -> Void)?, canCompact: Bool) {
        guard let short = usage.shortText, let detail = usage.detailText else { return }
        let k = "\(usage.used)/\(usage.size)\u{1}\(compact != nil)\u{1}\(canCompact)"
        guard k != key else { return }
        key = k
        // 字号同模型菜单（callout）；数字等宽，变了宽度不跳；颜色显式 labelColor（无边框按钮不设颜色会画得很淡）
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        attributedTitle = NSAttributedString(string: short, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        setAccessibilityLabel(detail)
        toolTip = detail
        let menu = NSMenu()
        menu.autoenablesItems = false   // 「压缩上下文」回答中要灰掉，不能交给自动校验
        let info = NSMenuItem(title: detail, action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        if let compact {
            menu.addItem(.separator())
            let i = ClosureMenuItem(L("Compact Context"), action: compact)
            i.subtitle = L("Replace the conversation so far with a summary to free up context.")
            i.isEnabled = canCompact
            menu.addItem(i)
        }
        menuToShow = menu
    }

    /// 菜单贴着按钮下沿弹出（同底行那两个下拉菜单）。
    @objc private func showMenu() {
        menuToShow.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.height + 2 : -2), in: self)
    }
}
