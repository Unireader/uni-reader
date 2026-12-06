import AppKit

/// 浮在内容上的系统玻璃外壳（决策 9，清理方案 P0-43；用户 2026-12-06 看过演示选的「系统玻璃」）：
/// 边和阴影都由系统画——App 不再自己加 `NSShadow`、不画发丝描边（`scripts/lint-rules.sh` 的 `no-shadow` 规则查）。
/// 原来各处是「材质视图 + 描边 + 外层投影」各写一份：浮窗卡片、参考窗圆钮、笔架、画板工具条、小地图、网页工具条、
/// 题目卡片、环形选笔盘、查找条与角标。
///
/// - 子视图一律加进 `content`：玻璃只保证 `contentView` 在玻璃里面，直接加在玻璃上的子视图前后次序没有保证（见 SDK 头）。
///   `content` 由玻璃自己用约束贴满（不用管它的尺寸）；默认是翻转坐标（左上原点），与 App 里其余视图一致。
/// - `capsule`：圆角跟着高度走（永远是胶囊）。
class GlassShell: NSGlassEffectView {
    let content: NSView
    private let capsule: Bool

    init(content: NSView = FlippedView(), cornerRadius: CGFloat = 0, capsule: Bool = false) {
        self.content = content
        self.capsule = capsule
        super.init(frame: .zero)
        self.cornerRadius = cornerRadius
        contentView = content
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func layout() {
        super.layout()
        if capsule, cornerRadius != bounds.height / 2 { cornerRadius = bounds.height / 2 }
    }
}
