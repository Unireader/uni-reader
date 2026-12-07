import AppKit
import GrapherEmbed
import MarkdownEngineNative
import UniAnim
import UniCore

// 笔记里「画成图、还能操作」的围栏块（```grapher `GRAPHER-BLOCK-PLAN.md`、```anim `ANIM-BLOCK-PLAN.md`）：
// 引擎包的自定义块（`MDCustomBlocks`）——引擎按宿主报的高度给块留出地方：
//  · 编辑区（`MarkdownEditorView`）在那块地方盖可操作的视图（`GrapherBlockView` 拖动旋转、保存视角；`AnimBlockView` 播放）；
//    光标进块时源码显示在上面、结果画在下面；视图改了块（「保存视角」）经 `context.replaceSource` 写回，一步撤销；
//  · 只读处（`MarkdownStaticView`：气泡、Agent 回复、习题）画静态图（`snapshot`）。
// 源码一改引擎就换一个新块（新视图），所以视图只管自己那一份源码。
// 编辑区里块上方有一条标题栏，点它收起 / 展开（`FoldableBlockView`，`GRAPHER-BLOCK-PLAN.md §8`）：状态记在 `FencedBlockFold`，
// 切换后 `context.remeasure()` 让引擎重新问高度（视图保留，引擎 v0.37.0 起）。只读处不折叠。

enum NoteCustomBlocks {
    /// 给一个引擎装上两种块。`live`：编辑区（anim 视图带控制条）；只读视图传 false（静态图不带控制条）。
    /// `host`：显示它的视图——静态图按它所在窗口的倍率出（还没进窗口时按主屏），清理方案 P0-38。
    @MainActor
    static func make(engine: MDEngine, live: Bool, host: NSView) -> MDCustomBlocks {
        let blocks = MDCustomBlocks(engine: engine)
        let scale: () -> CGFloat = { [weak host] in host?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
        blocks.register(GrapherBlock.language, GrapherBlockProvider(foldable: live, scale: scale))
        blocks.register(AnimText.language, AnimBlockProvider(withControls: live, scale: scale))
        return blocks
    }
}

/// 编辑区里的块套一层标题栏（`FoldableBlockView`）：高度、视图都按记下的折叠状态给。两种块共用。
enum FoldableBlocks {
    static func height(language: String, source: String, content: () -> CGFloat, fold: FencedBlockFold = FencedBlockFold()) -> CGFloat {
        FoldableBlockView.headerHeight + (fold.isCollapsed(language: language, source: source) ? 0 : content())
    }

    @MainActor
    static func wrap(_ content: NSView, language: String, source: String, context: MDCustomBlockContext,
                     fold: FencedBlockFold = FencedBlockFold()) -> FoldableBlockView {
        let view = FoldableBlockView(title: NoteBlockTitle.title(language: language, source: source), content: content,
                                     collapsed: fold.isCollapsed(language: language, source: source))
        view.onToggle = { collapsed in
            fold.setCollapsed(collapsed, language: language, source: source)
            context.remeasure()
        }
        return view
    }
}

/// ```grapher：高度由宽度和图的宽高比定（拿静态图的尺寸算，有缓存）。
final class GrapherBlockProvider: MDCustomBlockProvider {
    /// 编辑区（带标题栏、能折叠）；只读视图传 false。
    let foldable: Bool
    /// 显示它的那扇窗口的倍率。
    private let scale: () -> CGFloat

    init(foldable: Bool, scale: @escaping () -> CGFloat) {
        self.foldable = foldable
        self.scale = scale
    }

    func height(source: String, width: CGFloat) -> CGFloat {
        let picture = { GrapherImageCache.shared.picture(text: source, width: width.rounded(.down), dark: false, scale: self.scale())?.height ?? 60 }
        return foldable ? FoldableBlocks.height(language: GrapherBlock.language, source: source, content: picture) : picture()
    }

    func makeView(source: String, width: CGFloat, context: MDCustomBlockContext) -> NSView {
        guard let view = GrapherBlockView(source: source) else { return NSView() }
        // 「保存视角」：视角、参数值已由 `GrapherText.patch` 改好，其余一个字不动
        view.onSourceChange = { text in context.replaceSource(Self.trimmedEnd(text)) }
        view.onEditSource = { context.editSource() }
        return foldable ? FoldableBlocks.wrap(view, language: GrapherBlock.language, source: source, context: context) : view
    }

    func snapshot(source: String, size: CGSize, appearance: NSAppearance) -> CGImage? {
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return GrapherImageCache.shared.picture(text: source, width: size.width.rounded(.down), dark: dark, scale: scale())?.image
    }

    private static func trimmedEnd(_ s: String) -> String {
        var t = Substring(s)
        while t.last?.isNewline == true { t.removeLast() }
        return String(t)
    }
}

/// ```anim 分步演示：编辑区里是能播放的视图（带控制条），只读处画第 0 步（不带控制条）。两者高度按同一套尺寸算。
final class AnimBlockProvider: MDCustomBlockProvider {
    let withControls: Bool
    /// 显示它的那扇窗口的倍率。
    private let scale: () -> CGFloat

    init(withControls: Bool, scale: @escaping () -> CGFloat) {
        self.withControls = withControls
        self.scale = scale
    }

    /// 编辑区带控制条，也带标题栏能折叠（`withControls` 同时表示「在编辑区」）。
    func height(source: String, width: CGFloat) -> CGFloat {
        let content = { AnimBlockMetrics(run: AnimEngine.run(source), width: width.rounded(.down)).height(withControls: self.withControls) }
        return withControls ? FoldableBlocks.height(language: AnimText.language, source: source, content: content) : content()
    }

    func makeView(source: String, width: CGFloat, context: MDCustomBlockContext) -> NSView {
        let view = AnimBlockView(source: source)
        view.onEditSource = { context.editSource() }
        return withControls ? FoldableBlocks.wrap(view, language: AnimText.language, source: source, context: context) : view
    }

    func snapshot(source: String, size: CGSize, appearance: NSAppearance) -> CGImage? {
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return AnimImageCache.shared.picture(text: source, width: size.width.rounded(.down), dark: dark,
                                             controls: withControls, scale: scale())?.image
    }
}

// MARK: - 找块

/// 正文里的围栏代码块（Agent 回复右键「复制代码」用）。配对规则：一行以 ``` 开头 = 开，之后第一行以 ``` 开头 = 关；没有关闭的不算。
enum FencedBlockScan {
    struct Block: Equatable {
        /// 整个块：开头那行到关闭围栏的三个反引号。
        let range: NSRange
        /// 两道围栏之间的文字，去掉首尾空白。
        let text: String
    }

    static func blocks(in source: String) -> [Block] {
        guard source.contains("```") else { return [] }
        let ns = source as NSString
        var found: [Block] = []
        var open: (start: Int, contentStart: Int)?
        var location = 0
        while location < ns.length {
            let line = ns.lineRange(for: NSRange(location: location, length: 0))
            if ns.substring(with: line).hasPrefix("```") {
                if let current = open {
                    let content = NSRange(location: current.contentStart, length: line.location - current.contentStart)
                    found.append(Block(range: NSRange(location: current.start, length: line.location + 3 - current.start),
                                       text: ns.substring(with: content).trimmingCharacters(in: .whitespacesAndNewlines)))
                    open = nil
                } else {
                    open = (line.location, NSMaxRange(line))
                }
            }
            if NSMaxRange(line) <= location { break }
            location = NSMaxRange(line)
        }
        return found
    }
}
