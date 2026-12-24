#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件：只读视图用得到的部分（docs/IOS-PLAN.md §3）
#endif
import Combine
import MarkdownEngineNative
import UniCore

// UniReader 这边对 Markdown 引擎包的几样公共配置（引擎 = 自家的 markdown-engine-native，Swift 模块 `MarkdownEngineNative`；
// 版本钉在 `scripts/build-mdcore.sh`，接入细则 docs/agents/BUILD-DETAILS.md「markdown-engine-native」）。
//
// 视图都是包里的：编辑用 `MarkdownEditorView`（整页笔记 `MarkdownDocView`、批注编辑框 `MarkdownEditorHost`），
// 只读用 `MarkdownStaticView`（Agent 回复 / 习题 / 日程说明经 `StaticMarkdownView`，批注气泡 `NoteBubbleNSView`）。
// 这里只放各处共用的：外观（颜色、标题尺度）、菜单文字、焦点判断。链接怎么开、图片去哪找跟工作区有关，
// 在 `WorkspaceWikiIndex.swift`（`noteImages` / `openNoteLink`）。

enum MarkdownLook {
    /// 批注编辑框、气泡、Agent 回复用的小尺度：引擎默认是给整页文档定的（一级标题 2 倍字号），放进几行字的笔记里太夸张。
    static let compactHeadingScales: [CGFloat] = [1.4, 1.25, 1.12, 1.05, 1.0, 1.0]
    static let compactHeadingGaps: [CGFloat] = [0.3, 0.25, 0.2, 0.15, 0.1, 0.1]
    static let compactListIndent: CGFloat = 16

    /// 视图里的菜单文字：先用 App 自己的翻译（`Localizable.strings`，键是英文原文），没有的再用包里自带的中英两套。
    /// 建视图前调一次（只生效一次）。
    static func installStrings() { _ = stringsInstalled }
    private static let stringsInstalled: Void = {
        let fallback = MDStrings.localize
        MDStrings.localize = { key in
            let v = NSLocalizedString(key, comment: "")
            return v != key ? v : fallback(key)
        }
    }()

    static func applyCompact(_ e: MDEngine) {
        e.setHeadingScales(compactHeadingScales)
        e.setHeadingGaps(compactHeadingGaps)
        e.setThemeValue(.listIndent, compactListIndent)
    }

    /// 跟系统外观走：引擎的深 / 浅调色板 + 正文 / 链接 / 强调色取系统颜色（红线 4：正文一律 labelColor）。
    /// `background` 给了就设成引擎的底色（编辑区每次都整块填底色）。深浅色变了要再调一次（视图的 `onAppearanceChange`）。
    static func applySystem(_ e: MDEngine, appearance: MDAppearance, fontSize: CGFloat, background: MDColor? = nil) {
#if os(macOS)
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, text = NSColor.labelColor, link = NSColor.linkColor
        let resolve = appearance.performAsCurrentDrawingAppearance
#else
        let dark = appearance.userInterfaceStyle == .dark, text = UIColor.label, link = UIColor.link
        let resolve = appearance.performAsCurrent
#endif
        e.setTheme(dark: dark, baseSize: Float(fontSize))
        resolve {
            e.setThemeColor(.text, text)
            e.setThemeColor(.link, link)
            e.setThemeColor(.accent, .controlAccentColor)
            if let background { e.setThemeColor(.background, background) }
        }
    }

    // MARK: 中英文自动间距

    /// 汉字和英文字母、数字直接挨着时显示上隔开 1/4 字宽（引擎 v0.11.0 `cjkLatinSpacing`，只改显示、正文不变）。
    /// 设置 › 阅读 › Markdown 的开关（用户 2026-12-02 定：设置里加开关、默认开），笔记 / 批注编辑框 / 气泡 / Agent 回复一起生效。
    static let cjkSpacingKey = "markdownCJKSpacing"
    static var cjkSpacing: Bool { UserDefaults.standard.object(forKey: cjkSpacingKey) as? Bool ?? true }
    /// 开关变了、各视图已经换好之后发：气泡据此按新高度重排（`ReaderCardView`）；Agent 回复、编辑区自己会重排。
    @MainActor static let cjkSpacingApplied = PassthroughSubject<Void, Never>()

#if os(macOS)
    @MainActor private static let editors = NSHashTable<MarkdownEditorView>.weakObjects()
#endif
    @MainActor private static let statics = NSHashTable<MarkdownStaticView>.weakObjects()
    @MainActor private static var appliedCJK: Bool?

    /// 建好视图就登记：按当前设置设好，开关变了当场跟着换。
#if os(macOS)
    @MainActor static func track(_ v: MarkdownEditorView) {
        watchDefaults()
        v.cjkLatinSpacing = cjkSpacing
        // 编辑时链接地址收成一个图标，点了弹框改（引擎 v0.41.0；设置里能关，2026-12-12 用户要）
        v.collapseLinkURLs = LinkURLPopover.collapse
        v.onLinkURLClick = { [weak v] click in
            guard let v else { return false }
            LinkURLPopover.show(click, in: v)
            return true
        }
        // 长公式编辑时照样显示成公式，点它 / 选中按回车弹框改（引擎 v0.45.0；设置里能关，2026-12-14 用户要）
        v.collapseLongMath = MathPopover.collapse
        v.longMathLength = MathPopover.longLength
        v.onMathClick = { [weak v] click in
            guard let v else { return false }
            MathPopover.show(click, in: v)
            return true
        }
        // 遮住的内容（`||答案||`、`> [!hide] 标题`，点小眼睛显示；引擎 v0.46.0）：所有地方一直打开、不设开关（2026-12-14 用户定）
        v.hideContent = true
        // 拼写检查一律关掉（2026-12-17 用户定「默认关闭，我用不上」）：引擎 v0.51.0 在主线程逐段调系统拼写检查，
        // 折叠 / 滚动后整段卡住转彩虹圈；v0.51.1 已改成后台查，但仍按用户的决定关着（PITFALLS P-MD-08）
        v.spellCheck = false
        editors.add(v)
    }
#endif

    @MainActor static func track(_ v: MarkdownStaticView) {
        watchDefaults()
        v.cjkLatinSpacing = cjkSpacing
        v.hideContent = true   // 遮住的内容，同编辑区
        statics.add(v)
    }

    @MainActor private static func watchDefaults() { _ = defaultsObserver }
    @MainActor private static let defaultsObserver: AnyCancellable = {
        appliedCJK = cjkSpacing
#if os(iOS)
        return Prefs.changes(cjkSpacingKey).sink { applyCJKIfChanged() }
#else
        appliedReading = readingKey
        return Prefs.changes(cjkSpacingKey, readingTintKey, readingPatternKey, LinkURLPopover.collapseKey, MathPopover.collapseKey).sink {
            applyCJKIfChanged()
            applyReadingIfChanged()
            let collapse = LinkURLPopover.collapse
            for v in editors.allObjects where v.collapseLinkURLs != collapse { v.collapseLinkURLs = collapse }
            let math = MathPopover.collapse
            for v in editors.allObjects where v.collapseLongMath != math { v.collapseLongMath = math }
        }
#endif
    }()

    @MainActor private static func applyCJKIfChanged() {
        let on = cjkSpacing
        guard on != appliedCJK else { return }
        appliedCJK = on
#if os(macOS)
        for v in editors.allObjects { v.cjkLatinSpacing = on }
#endif
        for v in statics.allObjects { v.cjkLatinSpacing = on }
        cjkSpacingApplied.send()
    }

#if os(macOS)
    // MARK: 笔记阅读背景

    /// 整页笔记 / 笔记小窗的阅读背景（用户 2026-12-03 定：纸色、方格、点阵；只用在这两处；全局一个设置，`MARKDOWN-NOTES-PLAN.md §27`）。
    /// 底色和图案分开设、可以搭配：纸色 = 引擎的 `.background` 换成米黄（深色外观是暖深灰）；
    /// 图案画在底色上、文字下面（引擎的 `onDrawBackground`，视图坐标），跟着正文一起滚。代码块、表格、引用框照旧盖着自己的底色。
    static let readingTintKey = "markdownReadingTint"
    static let readingPatternKey = "markdownReadingPattern"

    /// 底纹（叫法和顺序同草稿纸的 `ScratchPattern`：纯色 / 点阵 / 小格）。
    enum ReadingPattern: String, CaseIterable {
        case none, dots, grid
        var title: String {
            switch self {
            case .none: return L("Plain")
            case .dots: return L("Dots")
            case .grid: return L("Grid")
            }
        }
    }

    static var readingTint: Bool { UserDefaults.standard.bool(forKey: readingTintKey) }
    static var readingPattern: ReadingPattern {
        ReadingPattern(rawValue: UserDefaults.standard.string(forKey: readingPatternKey) ?? "") ?? .none
    }

    /// 纸色：浅色接近「图书」App 的米黄，深色是暖深灰；字色照旧用 `labelColor`，两种外观都看得清。
    static let paperTint = NSColor(name: "UniReader.notePaper") { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.165, green: 0.153, blue: 0.137, alpha: 1)
            : NSColor(srgbRed: 0.973, green: 0.945, blue: 0.886, alpha: 1)
    }

    /// 笔记编辑区该用的底色（给 `applySystem(background:)`）。
    static var noteBackground: NSColor { readingTint ? paperTint : .textBackgroundColor }

    /// 方格 / 点阵的间距（pt）。从文档左上角起算，跟着正文滚。
    static let readingGridSpacing: CGFloat = 24

    /// 在 `rect`（视图坐标，原点在文档左上角）里铺图案。在视图的 `draw` 里调用，系统颜色按视图外观取。
    static func drawReadingPattern(_ pattern: ReadingPattern, in ctx: CGContext, rect: CGRect) {
        guard pattern != .none, rect.width > 0, rect.height > 0 else { return }
        let s = readingGridSpacing
        let x0 = (rect.minX / s).rounded(.down) * s, y0 = (rect.minY / s).rounded(.down) * s
        ctx.saveGState()
        defer { ctx.restoreGState() }
        switch pattern {
        case .none:
            return
        case .grid:
            // 一条路径一次描完：交叉点不会叠深
            let path = CGMutablePath()
            var x = x0
            while x <= rect.maxX { path.move(to: CGPoint(x: x, y: rect.minY)); path.addLine(to: CGPoint(x: x, y: rect.maxY)); x += s }
            var y = y0
            while y <= rect.maxY { path.move(to: CGPoint(x: rect.minX, y: y)); path.addLine(to: CGPoint(x: rect.maxX, y: y)); y += s }
            ctx.addPath(path)
            ctx.setLineWidth(1)
            ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.07).cgColor)
            ctx.strokePath()
        case .dots:
            let r: CGFloat = 1
            let path = CGMutablePath()
            var y = y0
            while y <= rect.maxY + r {
                var x = x0
                while x <= rect.maxX + r { path.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)); x += s }
                y += s
            }
            ctx.addPath(path)
            ctx.setFillColor(NSColor.labelColor.withAlphaComponent(0.2).cgColor)
            ctx.fillPath()
        }
    }

    @MainActor private static let readingEditors = NSHashTable<MarkdownEditorView>.weakObjects()
    @MainActor private static var appliedReading: String?
    private static var readingKey: String { "\(readingTint)|\(readingPattern.rawValue)" }

    /// 整页笔记 / 笔记小窗的编辑区建好就登记：接上图案；设置变了当场换底色、重画。
    /// 底色由各自的 `applySystem(background: noteBackground)` 设（外观变了它们自己会重设）。
    @MainActor static func trackReading(_ v: MarkdownEditorView) {
        watchDefaults()
        v.onDrawBackground = { ctx, rect in drawReadingPattern(readingPattern, in: ctx, rect: rect) }
        readingEditors.add(v)
    }

    @MainActor private static func applyReadingIfChanged() {
        let key = readingKey
        guard key != appliedReading else { return }
        appliedReading = key
        for v in readingEditors.allObjects {
            v.effectiveAppearance.performAsCurrentDrawingAppearance {
                v.engine.setThemeColor(.background, noteBackground)
            }
            // 正文滚到工具栏下面时，正文上方那一段由滚动视图铺底色（`MarkdownDocView`），跟着换
            if let sv = v.enclosingScrollView, sv.drawsBackground { sv.backgroundColor = noteBackground }
            v.refresh()
            v.needsDisplay = true
        }
    }

    /// 批注气泡：永远是纸白底（夜间也是），字色钉死，不跟系统外观走。
    static func applyPaper(_ e: MDEngine, fontSize: CGFloat) {
        e.setTheme(dark: false, baseSize: Float(fontSize))
        e.setThemeColor(.text, rgba: 0x1F1F_21FF)    // = NoteBubble.ink（0.12, 0.12, 0.13）
        e.setThemeColor(.muted, rgba: 0x6B6B_6BFF)   // 0.42 灰
        e.setThemeColor(.marker, rgba: 0x8C8C_8CFF)  // 0.55 灰
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            e.setThemeColor(.link, .systemBlue)
        }
    }
#endif
}
