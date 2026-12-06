import AppKit
import GrapherEmbed
import MarkdownEngineNative
import UniAnim

// 笔记里「画成图、还能操作」的围栏块（```grapher `GRAPHER-BLOCK-PLAN.md`、```anim `ANIM-BLOCK-PLAN.md`）：
// 引擎包的自定义块（`MDCustomBlocks`）——引擎按宿主报的高度给块留出地方：
//  · 编辑区（`MarkdownEditorView`）在那块地方盖可操作的视图（`GrapherBlockView` 拖动旋转、保存视角；`AnimBlockView` 播放）；
//    光标进块时源码显示在上面、结果画在下面；视图改了块（「保存视角」）经 `context.replaceSource` 写回，一步撤销；
//  · 只读处（`MarkdownStaticView`：气泡、Agent 回复、习题）画静态图（`snapshot`）。
// 源码一改引擎就换一个新块（新视图），所以视图只管自己那一份源码。

enum NoteCustomBlocks {
    /// 给一个引擎装上两种块。`live`：编辑区（anim 视图带控制条）；只读视图传 false（静态图不带控制条）。
    /// `host`：显示它的视图——静态图按它所在窗口的倍率出（还没进窗口时按主屏），清理方案 P0-38。
    @MainActor
    static func make(engine: MDEngine, live: Bool, host: NSView) -> MDCustomBlocks {
        let blocks = MDCustomBlocks(engine: engine)
        let scale: () -> CGFloat = { [weak host] in host?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
        blocks.register(GrapherBlock.language, GrapherBlockProvider(scale: scale))
        blocks.register(AnimText.language, AnimBlockProvider(withControls: live, scale: scale))
        return blocks
    }
}

/// ```grapher：高度由宽度和图的宽高比定（拿静态图的尺寸算，有缓存）。
final class GrapherBlockProvider: MDCustomBlockProvider {
    /// 显示它的那扇窗口的倍率。
    private let scale: () -> CGFloat

    init(scale: @escaping () -> CGFloat) {
        self.scale = scale
    }

    func height(source: String, width: CGFloat) -> CGFloat {
        GrapherImageCache.shared.picture(text: source, width: width.rounded(.down), dark: false, scale: scale())?.height ?? 60
    }

    func makeView(source: String, width: CGFloat, context: MDCustomBlockContext) -> NSView {
        guard let view = GrapherBlockView(source: source) else { return NSView() }
        // 「保存视角」：视角、参数值已由 `GrapherText.patch` 改好，其余一个字不动
        view.onSourceChange = { text in context.replaceSource(Self.trimmedEnd(text)) }
        view.onEditSource = { context.editSource() }
        return view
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

    func height(source: String, width: CGFloat) -> CGFloat {
        AnimBlockMetrics(run: AnimEngine.run(source), width: width.rounded(.down)).height(withControls: withControls)
    }

    func makeView(source: String, width: CGFloat, context: MDCustomBlockContext) -> NSView {
        let view = AnimBlockView(source: source)
        view.onEditSource = { context.editSource() }
        return view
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
        /// 围栏后的语言（小写）。
        let language: String
        /// 整个块：开头那行到关闭围栏的三个反引号。
        let range: NSRange
        /// 两道围栏之间的文字（含换行）。
        let content: NSRange
        /// 去掉首尾空白的文字。
        let text: String
    }

    /// `languages` 为 nil = 所有语言（含没写语言的）。
    static func blocks(in source: String, languages: Set<String>? = nil) -> [Block] {
        guard source.contains("```") else { return [] }
        let ns = source as NSString
        var found: [Block] = []
        var open: (start: Int, contentStart: Int, language: String)?
        var location = 0
        while location < ns.length {
            let line = ns.lineRange(for: NSRange(location: location, length: 0))
            let text = ns.substring(with: line)
            if text.hasPrefix("```") {
                if let current = open {
                    if languages?.contains(current.language) ?? true {
                        let content = NSRange(location: current.contentStart, length: line.location - current.contentStart)
                        found.append(Block(
                            language: current.language,
                            range: NSRange(location: current.start, length: line.location + 3 - current.start),
                            content: content,
                            text: ns.substring(with: content).trimmingCharacters(in: .whitespacesAndNewlines)))
                    }
                    open = nil
                } else {
                    let word = text.drop { $0 == "`" }.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    open = (line.location, NSMaxRange(line), word)
                }
            }
            if NSMaxRange(line) <= location { break }
            location = NSMaxRange(line)
        }
        return found
    }
}
