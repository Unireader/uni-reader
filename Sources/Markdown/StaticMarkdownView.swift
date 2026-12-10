import AppKit
import MarkdownEngineNative
import UniCore

/// 只读的 Markdown 正文（Agent 面板的回复 / 思考过程 / 用户消息，习题的题干 / 选项 / 解析，日程说明；`ACP-AGENT-PLAN.md` A3）。
/// 2026-12-10 从 `Markdown/StaticMarkdownView.swift` 挪来、改名（清理方案 T13：习题、日程也在用，不是 Agent 专属）。
///
/// 2026-12-02 起用引擎包 markdown-engine-native 的只读视图 `MarkdownStaticView`（一条正文一个引擎，新建约 0.6 ms）：
/// 排版、选字、链接、表格、公式、代码着色、```grapher / ```anim 的静态图都由引擎包画。之前那套「按段显示」
/// （`MarkdownDisplayRenderer` 切段 + 各段一个 TextKit 视图）随旧引擎一起去掉了。
@MainActor
enum StaticMarkdown {
    /// Agent 回复正文的字号（与改造前的纯文本一致）。
    static var bodyFontSize: CGFloat { NSFont.systemFontSize }
    /// 思考过程折叠起来的正文：比回复小一号（同改造前的 `.callout`）。
    static var thoughtFontSize: CGFloat { NSFont.preferredFont(forTextStyle: .callout).pointSize }

    /// 用户消息气泡按内容收窄时，正文要多宽（不含气泡内边距）；nil = 撑满气泡上限。
    ///
    /// 引擎是「原文就地加样式」的渲染：换行照原文、标记符号藏起来，所以**按原文逐行量宽**大致就是排出来的宽度——
    /// 藏掉的 `**` 之类让实际更窄，加粗略宽一点由余量兜。量不准的块级结构（标题字号更大、列表 / 引用有缩进、
    /// 代码块 / 表格 / 块公式 / 图片要整行宽）直接撑满。含行内代码或行内公式的行按等宽字体量（宁宽勿窄：
    /// 窄了会多折一行，宽了只是气泡右边多点空）。
    static func fittingWidth(of text: String, fontSize: CGFloat) -> CGFloat? {
        let body = NSFont.systemFont(ofSize: fontSize)
        let mono = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        var widest: CGFloat = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(line)
            if s.range(of: blockLine, options: .regularExpression) != nil || s.contains("![") { return nil }
            let font = s.contains("`") || s.contains("$") ? mono : body
            widest = max(widest, (s as NSString).size(withAttributes: [.font: font]).width)
        }
        return ceil(widest) + 4
    }

    /// 块级结构的行首：缩进代码、标题、引用、列表、代码围栏、表格、块公式。
    private static let blockLine = #"^(\t| {4}| {0,3}(#{1,6}(\s|$)|>|[-*+]\s|\d{1,9}[.)]\s|```|~~~|\||\$\$))"#

    /// 面板里的 `[[…]]` 没有工作区可解析：点了把目标包成这个 scheme 的地址交给 `StaticMarkdownView.openLink`
    /// （日程说明会接，`ScheduleText.displayMarkdown` 也把 `[[…]]` 预先写成这种链接）。
    static let wikiLinkScheme = "unireader-wikilink"

    static func wikiLinkURL(_ target: String) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return URL(string: wikiLinkScheme + ":" + (target.addingPercentEncoding(withAllowedCharacters: allowed) ?? target))
    }

    /// `openLink` 收到的东西若是 `[[…]]`，取出里面写的那一串（`名字#小节|别名`）。
    static func wikiLinkTarget(_ link: Any) -> String? {
        let s = (link as? URL)?.absoluteString ?? (link as? String) ?? ""
        let prefix = wikiLinkScheme + ":"
        guard s.hasPrefix(prefix) else { return nil }
        return String(s.dropFirst(prefix.count)).removingPercentEncoding
    }

    /// 右键「复制表格」：纯文本放表格的 Markdown 原文（贴进笔记 / Obsidian），HTML 放渲染好的表格
    /// （贴进 Numbers / Excel / Pages / Word 是一张真表格；引擎包 `MDEngine.html` 转，开头已带 utf-8 声明）。
    static func copyTable(_ markdown: String, to pb: NSPasteboard = .general) {
        pb.clearContents()
        pb.declareTypes([.string, .html], owner: nil)
        pb.setString(markdown, forType: .string)
        pb.setString(MDEngine.html(markdown), forType: .html)
    }

    /// 右键「复制代码」：只要两行围栏之间的代码，不带 ``` 与语言名。
    static func copyCode(_ code: String, to pb: NSPasteboard = .general) {
        pb.clearContents()
        pb.setString(code, forType: .string)
    }

    /// 工具输出块、代码块的底色：浅色 0.96 灰、深色 0.08 近黑（在面板底上、在用户气泡里都分得出来；离屏样张看过）。
    static let codeBackground = NSColor(name: nil) {
        NSColor(white: $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.08 : 0.96, alpha: 1)
    }

    /// 只读视图的共同配置：系统颜色（跟着深浅色变）、批注的小尺度、```grapher / ```anim 画静态图。
    static func makeView(fontSize: CGFloat) -> MarkdownStaticView {
        MarkdownLook.installStrings()
        let appearance = NSApp.effectiveAppearance
        let v = MarkdownStaticView(dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, baseSize: Float(fontSize))
        MarkdownLook.applyCompact(v.engine)
        MarkdownLook.applySystem(v.engine, appearance: appearance, fontSize: fontSize)
        v.engine.setThemeColor(.codeBlockBackground, codeBackground)
        v.customBlocks = NoteCustomBlocks.make(engine: v.engine, live: false, host: v)
        MarkdownLook.track(v)   // 中英文自动间距跟设置走（高度变了经 onHeightChange 重排）
        v.onAppearanceChange = { view in
            MarkdownLook.applySystem(view.engine, appearance: view.effectiveAppearance, fontSize: fontSize)
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                view.engine.setThemeColor(.codeBlockBackground, codeBackground)
            }
            view.refresh()
        }
        return v
    }
}

/// 一段 Markdown 正文（Agent 的回复 / 思考过程 / 用户消息，习题的题干 / 选项 / 解析 / 笔记，日程说明）。
/// 宽度由外面给，高度按宽度排出来（引擎包的 `MarkdownStaticView`，同步算好）。
///
/// 仍保留的节流（对话记录里可能有几百条）：
///  · **流式就地更新**：同一条回复只调 `update(text:)`，引擎按块缓存，没变的块不重排；
///  · **文本按 80ms 并流**（`textInterval`）；
///  · **宽度：露在视口里的当场重排；视口外的停手再排；看不见的不排**（不在窗口 / 隐藏 / 折叠着的思考过程，露出来再补）；
///  · **离开窗口就释放排版缓存**（`purgeCaches`，一条约 240 KB → 21 KB；要画时引擎自己重排，短回复不到 1 ms）。
@MainActor
final class StaticMarkdownView: NSView {
    /// 已经显示出来的文本。
    private(set) var text: String
    private let fontSize: CGFloat
    private let canvas: MarkdownStaticView
    /// 已按这个宽度量好（< 0：还没量 / 要重量）。
    private var laidOutWidth: CGFloat = -1
    private var built = false
    private var height: CGFloat = 0
    /// 高度变了：对话记录据此决定要不要继续贴着底。
    var onHeightChange: (() -> Void)?
    /// 点了正文里的链接，返回 true = 接手了。参数：网址是 `URL`（解析不了的原样 `String`），
    /// `[[…]]` 是 `StaticMarkdown.wikiLinkScheme` 地址。没接手的：带 scheme 的地址（http、unireader://）交给系统，其余不动。
    var openLink: ((Any) -> Bool)?

    /// 要加背景色的几处字（习题的高亮 / 完形填空当前那一空，`EXERCISE-PLAN.md §32`）：在 `plainText` 里第 `nth` 处 `text`。
    struct Highlight: Equatable {
        var text: String
        var nth: Int
        var color: NSColor
    }
    var highlights: [Highlight] = [] { didSet { if highlights != oldValue { applyHighlights() } } }
    /// 右键时多给的菜单项：选中的范围（没选 = location 为 NSNotFound）、点在第几个字上（都是 `plainText` 里的位置）。nil = 不加。
    var selectionMenu: ((NSRange, Int?) -> [NSMenuItem])?

    /// 高亮、选区的位置按它数：正文源码（去掉结尾空白）。2026-12-02 前是「显示出来的文字」（不含标记符号），
    /// 换引擎后引擎不出纯文字，改按源码数——习题标记（`ExerciseMark`）只记字和第几处，普通文字两种数法一样。
    var plainText: String { canvas.markdown }

    /// 还没显示的新文本（攒着，到点 / 露出来再一起排）。
    private var pendingText: String?
    private var lastApply = Date.distantPast
    private var timer: Timer?
    private var widthTimer: Timer?
    /// 文本并流的间隔（最多这么频繁地重排一次）。
    private static let textInterval: TimeInterval = 0.08
    /// 视口外的正文：宽度防抖，停手才排。
    private static let widthInterval: TimeInterval = 0.15

    /// 现在排版有没有意义。
    private var isVisible: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
    /// 露在对话记录的视口里（滚出去的条目 `visibleRect` 是空的）。
    private var isOnScreen: Bool { isVisible && !visibleRect.isEmpty }

    init(text: String, fontSize: CGFloat) {
        self.text = text
        self.fontSize = fontSize
        canvas = StaticMarkdown.makeView(fontSize: fontSize)
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(canvas)
        canvas.onLinkClick = { [weak self] link in self?.follow(link) ?? false }
        canvas.menuCustomizer = { [weak self] menu, context in self?.customize(menu, at: context.position) ?? menu }
        canvas.onHeightChange = { [weak self] _ in
            guard let self else { return }
            self.laidOutWidth = -1
            self.needsLayout = true
        }
        lastApply = Date()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    deinit {
        timer?.invalidate()
        widthTimer?.invalidate()
    }

    override var isFlipped: Bool { true }

    /// 第一帧还没排时先占一行，免得条目塌成 0 高。
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: built ? height : (fontSize * 1.5).rounded())
    }

    /// 流式来的新文本（同一条回复越来越长）。
    func update(text: String) {
        guard text != (pendingText ?? self.text) else { return }
        pendingText = text
        guard isVisible else { return }          // 看不见：攒着，露出来再排
        if Date().timeIntervalSince(lastApply) >= Self.textInterval {
            applyPending()
        } else {
            armText()
        }
    }

    override func layout() {
        super.layout()
        guard isVisible else { return }
        if !built || pendingText != nil, timer == nil { applyPending() }
        let w = bounds.width
        if abs(w - laidOutWidth) <= 0.25 { return }
        if isOnScreen || laidOutWidth < 0 {
            relayout(width: w)
        } else {
            armWidth()   // 视口外：停手再排（旧宽度的摆放先留着，反正看不见）
        }
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            canvas.purgeCaches()   // 拆下来了（折叠、换会话）：排版缓存先放掉，装回来要画时引擎自己重排
            laidOutWidth = -1
        }
        needsLayout = true
    }

    /// 滚出视口很久的条目：释放排版缓存（对话记录滚动停下时调）。
    func purgeIfOffscreen() {
        guard built, visibleRect.isEmpty else { return }
        canvas.purgeCaches()
    }

    /// 按给定宽度当场量出要多高（攒着的文本先交给引擎）。静态排版（习题练习页、选项行）用它「先量后摆」一次排定，
    /// 不必等按旧宽排完再回调 `onHeightChange` 重排一遍（WF 二·D.6）。引擎按宽缓存，随后 `layout` 按同一宽度再排不花钱。
    func height(forWidth w: CGFloat) -> CGFloat {
        guard w > 0 else { return intrinsicContentSize.height }
        if pendingText != nil || !built { applyPending() }
        return ceil(canvas.height(forWidth: w))
    }

    /// 尺寸已经定下来了（拖分隔条松手），立刻排，别再等防抖。
    func flushNow() {
        guard isVisible else { return }
        if pendingText != nil || !built { applyPending() }
        if abs(bounds.width - laidOutWidth) > 0.25 { relayout(width: bounds.width) }
    }

    private func armText() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: Self.textInterval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timer = nil
                guard self.isVisible else { return }
                self.applyPending()
                self.relayout(width: self.bounds.width)
            }
        }
        timer = t
        // .common：面板正在滚动时这只表也得照常走，否则流式回复会停在半截
        RunLoop.main.add(t, forMode: .common)
    }

    private func armWidth() {
        widthTimer?.invalidate()
        let t = Timer(timeInterval: Self.widthInterval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.widthTimer = nil
                if self.isVisible { self.relayout(width: self.bounds.width) }
            }
        }
        widthTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    /// 把攒下的文本交给引擎（结尾的空白去掉：引擎会给结尾空行留高度）。
    private func applyPending() {
        timer?.invalidate()
        timer = nil
        if let t = pendingText { text = t }
        pendingText = nil
        lastApply = Date()
        built = true
        var shown = Substring(text)
        while let c = shown.last, c.isWhitespace || c.isNewline { shown.removeLast() }
        if canvas.markdown != String(shown) { canvas.markdown = String(shown) }
        laidOutWidth = -1
        needsLayout = true
        applyHighlights()
    }

    private func applyHighlights() {
        guard built else { return }
        let plain = plainText
        canvas.setHighlights(highlights.compactMap { h in
            ExerciseMark.locate(h.text, nth: h.nth, in: plain).map { ($0, h.color) }
        })
    }

    /// 按宽度 `w` 量高、摆好。
    private func relayout(width w: CGFloat) {
        widthTimer?.invalidate()
        widthTimer = nil
        guard w > 0 else { return }
        laidOutWidth = w
        let newHeight = ceil(canvas.height(forWidth: w))
        canvas.frame = NSRect(x: 0, y: 0, width: w, height: newHeight)
        if abs(newHeight - height) > 0.5 {
            height = newHeight
            invalidateIntrinsicContentSize()
            onHeightChange?()
        }
    }

    // MARK: 链接与右键

    private func follow(_ link: MDEngine.Link) -> Bool {
        let arg: Any
        switch link.kind {
        case .wiki: arg = StaticMarkdown.wikiLinkURL(link.target) ?? link.target
        case .url: arg = URL(string: link.target) ?? link.target
        }
        if let openLink, openLink(arg) { return true }
        if StaticMarkdown.wikiLinkTarget(arg) != nil { return true }   // 没人接的 `[[…]]`：不跳
        if let url = arg as? URL, url.scheme != nil {
            NSWorkspace.shared.open(url)
            return true
        }
        return false
    }

    /// 引擎包建好的菜单（拷贝、全选）后面接：复制这段代码 / 这张表、外面给的项（习题高亮）、复制全文。
    /// `at`：右键点中的源码位置（引擎包给的，不在字上 = nil）。
    private func customize(_ menu: NSMenu, at: Int?) -> NSMenu {
        let source = plainText
        var extra: [NSMenuItem] = []
        if let at {
            // 围栏代码块（规则在 `MarkdownScan`，没收尾的不算）：复制两道栏之间的文字
            if let block = MarkdownScan.fences(source).first(where: { $0.closed && NSLocationInRange(at, $0.range) }) {
                let code = (source as NSString).substring(with: block.content).trimmingCharacters(in: .whitespacesAndNewlines)
                extra.append(ClosureMenuItem(L("Copy Code")) { StaticMarkdown.copyCode(code) })
            } else if let table = Self.table(in: source, at: at) {
                extra.append(ClosureMenuItem(L("Copy Table")) { StaticMarkdown.copyTable(table) })
            }
        }
        if let selectionMenu {
            let sel = canvas.engine.selectedRange
            let items = selectionMenu(sel.length > 0 ? sel : NSRange(location: NSNotFound, length: 0), at)
            if !items.isEmpty {
                if !extra.isEmpty { extra.append(.separator()) }
                extra += items
            }
        }
        extra.append(.separator())
        extra.append(ClosureMenuItem(L("Copy All (Markdown)")) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(source, forType: .string)
        })
        menu.addItem(.separator())
        extra.forEach(menu.addItem)
        return menu
    }

    /// 第 `at` 个字所在的那张表（连着的、以 `|` 开头的几行）的 Markdown 原文。
    private static func table(in source: String, at: Int) -> String? {
        let ns = source as NSString
        guard at < ns.length else { return nil }
        func isRow(_ r: NSRange) -> Bool { ns.substring(with: r).trimmingCharacters(in: .whitespaces).hasPrefix("|") }
        var first = ns.lineRange(for: NSRange(location: at, length: 0))
        guard isRow(first) else { return nil }
        var last = first
        while first.location > 0 {
            let prev = ns.lineRange(for: NSRange(location: first.location - 1, length: 0))
            guard isRow(prev) else { break }
            first = prev
        }
        while NSMaxRange(last) < ns.length {
            let next = ns.lineRange(for: NSRange(location: NSMaxRange(last), length: 0))
            guard isRow(next) else { break }
            last = next
        }
        return ns.substring(with: NSRange(location: first.location, length: NSMaxRange(last) - first.location))
            .trimmingCharacters(in: .newlines)
    }
}

#if DEBUG
extension StaticMarkdownView {
    /// 界面测试：右键点在源码第 `at` 个字上时菜单里接上的那几项（引擎包自带的拷贝 / 全选不在内）。
    func selfTestContextTitles(at: Int?) -> [String] {
        customize(NSMenu(), at: at).items.filter { !$0.isSeparatorItem }.map(\.title)
    }
}
#endif
