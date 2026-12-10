import AppKit
import Combine
import UniCore
import UniStore

/// Inspector 列表的一段内容：`head` 是条数固定的头部（分区标题、筛选器、空列表提示），
/// `items` 是条目**怎么建**而不是建好的视图——建不建由滚动位置决定（见 `InspectorViewController.rebuild`）。
struct InspectorRows {
    var head: [NSView] = []
    var items: [() -> NSView] = []
}

/// Inspector 里的一张条目卡片：淡色圆角底 + 内容（点它 = `onTap`）+ 右侧小按钮；右键 `menuProvider`。
/// `plain` = 不要底色（笔迹 / 草稿纸 / AI 这些一行一条的列表，原版就没有卡片底）。
final class InspectorCard: NSView {
    var onTap: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    init(content: NSView, buttons: [NSButton], plain: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true
        if !plain {
            // 🔴 卡片底用**系统材质**，别用 `quaternaryLabelColor` 那种淡色（它本身就是半透明标签色，
            // 再乘 0.5 之后在 Inspector 的材质底上根本看不出有块，文字跟着糊成一片：用户 2026-09-20 报）。
            let bg = NSVisualEffectView()
            bg.material = .contentBackground
            bg.blendingMode = .withinWindow
            bg.state = .followsWindowActiveState
            bg.wantsLayer = true
            bg.layer?.cornerRadius = 7
            bg.translatesAutoresizingMaskIntoConstraints = false
            addSubview(bg)
            NSLayoutConstraint.activate([
                bg.leadingAnchor.constraint(equalTo: leadingAnchor),
                bg.trailingAnchor.constraint(equalTo: trailingAnchor),
                bg.topAnchor.constraint(equalTo: topAnchor),
                bg.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        // 🔴 按钮**用约束钉在右上角**，不要靠 stack view 里 content 拉不拉得开（短文本的条目里
        // 删除按钮会跟在文字屁股后面，不在右边：用户 2026-09-20 报「文字笔记的关闭按钮要右对齐」）。
        let padH: CGFloat = plain ? 0 : 10
        let padV: CGFloat = plain ? 2 : 10   // 8 → 10：卡片显得挤（Files / 高亮两处用户实测）
        content.setContentHuggingPriority(.init(1), for: .horizontal)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        var cs: [NSLayoutConstraint] = [
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padH),
            content.topAnchor.constraint(equalTo: topAnchor, constant: padV),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padV),
        ]
        if buttons.isEmpty {
            cs.append(content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padH))
        } else {
            // 🔴 **别用 NSStackView 装这几枚按钮**：它按 gravity area 分布，一枚按钮时碰巧贴右、
            // 加到两枚就把它们按在左侧、跟在文字屁股后面（用户 2026-09-20 两次报「按钮没贴右」）。
            // 逐枚从右往左用约束钉死，与内容宽度无关。
            var anchor = trailingAnchor
            var gap = -padH
            for b in buttons.reversed() {
                b.setContentHuggingPriority(.required, for: .horizontal)
                b.setContentCompressionResistancePriority(.required, for: .horizontal)
                b.translatesAutoresizingMaskIntoConstraints = false
                addSubview(b)
                cs += [
                    b.trailingAnchor.constraint(equalTo: anchor, constant: gap),
                    b.topAnchor.constraint(equalTo: topAnchor, constant: padV),
                    b.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -padV),
                ]
                anchor = b.leadingAnchor
                gap = -4
            }
            // content 优先撑到最左那枚按钮旁边（低优先级，放不下时收缩）；按钮的位置是 required，跑不掉
            let fill = content.trailingAnchor.constraint(equalTo: anchor, constant: -6)
            fill.priority = .defaultLow
            cs += [fill, content.trailingAnchor.constraint(lessThanOrEqualTo: anchor, constant: -6)]
        }
        NSLayoutConstraint.activate(cs)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}


/// flipped 的竖排栈（放在滚动视图里从顶上往下排）。
final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

/// 菜单打开前现填内容（`NSMenuDelegate.menuNeedsUpdate`）。
final class MenuFeeder: NSObject, NSMenuDelegate {
    private let fill: (NSMenu) -> Void
    init(_ fill: @escaping (NSMenu) -> Void) { self.fill = fill }
    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }
}
