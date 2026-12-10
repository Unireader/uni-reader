import AppKit
import Combine
import PDFKit
import UniCore
import UniStore

// MARK: - 工具条（浮在纸上的胶囊：名字（点击改名）| 回中 · 适应内容 · minimap · 页面底图 · 纸样 · 缩放读数 | 关闭）

final class ScratchToolbarView: NSView, NSTextFieldDelegate {
    var onRename: (String) -> Void = { _ in }
    var onRecenter: () -> Void = {}
    var onFit: () -> Void = {}
    var onToggleMinimap: () -> Void = {}
    var onTogglePage: () -> Void = {}
    var onPaper: (NSView) -> Void = { _ in }
    var onClose: () -> Void = {}
    var onInsertImage: () -> Void = {}
    var onPages: (NSView) -> Void = { _ in }
    private(set) var renaming = false
    private var pagesBtn: NSButton!
    private let pageLabel = NSTextField(labelWithString: "")
    private var closeBtn: NSButton!
    private var closeDivider: NSView!
    private var imageBtn: NSButton!

    private let capsule = GlassShell(capsule: true)
    private let stack = NSStackView()
    private let titleButton = NSButton()
    private let titleField = NSTextField()
    private var recenter: NSButton!
    private var fit: NSButton!
    private var minimapBtn: NSButton!
    private var pageBtn: NSButton!
    private var paperBtn: NSButton!
    private let zoomLabel = NSTextField(labelWithString: "")
    private let actions = ButtonActions()

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addSubview(capsule)
        titleButton.isBordered = false
        titleButton.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil)
        titleButton.imagePosition = .imageLeading
        titleButton.contentTintColor = .labelColor
        titleButton.toolTip = L("Click to rename")
        titleButton.lineBreakMode = .byTruncatingTail
        actions.bind(titleButton) { [weak self] in self?.beginRename() }
        titleField.placeholderString = L("Name")
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.delegate = self
        titleField.isHidden = true
        titleField.widthAnchor.constraint(equalToConstant: 150).isActive = true
        recenter = icon("scope", L("Recenter")) { [weak self] in self?.onRecenter() }
        fit = icon("arrow.up.left.and.arrow.down.right", L("Fit Content")) { [weak self] in self?.onFit() }
        minimapBtn = icon("map", L("Minimap")) { [weak self] in self?.onToggleMinimap() }
        pageBtn = icon("doc.text", "") { [weak self] in self?.onTogglePage() }
        paperBtn = icon("paintpalette", L("Paper")) { [weak self] in
            guard let self else { return }
            self.onPaper(self.paperBtn)
        }
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomLabel.textColor = .labelColor   // 读数不是装饰：材质底上别用次要色
        let close = icon("xmark", L("Close Scratchpad (Esc)")) { [weak self] in self?.onClose() }
        closeBtn = close
        closeDivider = divider()
        imageBtn = icon("photo.badge.plus", L("Insert Image…")) { [weak self] in self?.onInsertImage() }
        imageBtn.isHidden = true
        pagesBtn = icon("book.pages", L("Page Settings")) { [weak self] in
            guard let self else { return }
            self.onPages(self.pagesBtn)
        }
        pagesBtn.isHidden = true
        pageLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        pageLabel.textColor = .labelColor
        pageLabel.isHidden = true
        for v in [titleButton, titleField, divider(), pageLabel, recenter, fit, minimapBtn, pageBtn, pagesBtn, imageBtn,
                  paperBtn, zoomLabel, closeDivider, close] as [NSView] {
            stack.addArrangedSubview(v)
        }
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        capsule.content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: capsule.content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: capsule.content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: capsule.content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: capsule.content.bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var fittingSize: NSSize { stack.fittingSize }

    override func layout() {
        super.layout()
        capsule.frame = bounds
    }

    private func divider() -> NSView {
        let b = NSBox()
        b.boxType = .separator
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 1).isActive = true
        b.heightAnchor.constraint(equalToConstant: 14).isActive = true
        return b
    }

    /// 胶囊里的一枚图标按钮：无边框 + 显式主色（材质底上 `.borderless` 会把图标画得极淡），24×24 命中区。
    private func icon(_ symbol: String, _ tip: String, _ action: @escaping () -> Void) -> NSButton {
        let b = NSButton()
        b.isBordered = false
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        b.imagePosition = .imageOnly
        b.contentTintColor = .labelColor
        b.toolTip = tip
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 24).isActive = true
        b.heightAnchor.constraint(equalToConstant: 24).isActive = true
        actions.bind(b, action)
        return b
    }

    func update(title: String, showPage: Bool, pageEnabled: Bool, anchorPage: Int,
                showMinimap: Bool, hasContent: Bool, zoom: CGFloat) {
        if !renaming, titleButton.title != title {
            titleButton.title = title
            needsLayoutInSuperview()
        }
        minimapBtn.contentTintColor = showMinimap ? .controlAccentColor : .labelColor
        pageBtn.contentTintColor = showPage ? .controlAccentColor : .labelColor
        pageBtn.toolTip = String(format: L("Show Page %d"), anchorPage + 1)
        pageBtn.isEnabled = pageEnabled
        setHasContent(hasContent)
        setZoom(zoom)
    }

    func setHasContent(_ v: Bool) { fit.isEnabled = v }

    /// 分页画板：多一个页码读数与「页面」按钮，没有 minimap。
    func setPaged(_ on: Bool) {
        guard pagesBtn.isHidden == on else { return }
        pagesBtn.isHidden = !on
        pageLabel.isHidden = !on
        minimapBtn.isHidden = on
        needsLayoutInSuperview()
    }

    func setPageLabel(_ i: Int, of n: Int) {
        let text = String(format: L("Page %d of %d"), i, n)
        guard pageLabel.stringValue != text else { return }
        pageLabel.stringValue = text
        needsLayoutInSuperview()
    }

    /// 画板笔记：没有「关闭」与「页面底图」，多一个「插入图片」。
    func setStandalone(_ on: Bool) {
        guard closeBtn.isHidden != on else { return }
        closeBtn.isHidden = on
        closeDivider.isHidden = on
        pageBtn.isHidden = on
        imageBtn.isHidden = !on
        needsLayoutInSuperview()
    }

    /// 关闭键在不在（画板没有；题目草稿纸有，`ScratchPadNSView.onRequestClose`）。
    func setClosable(_ on: Bool) {
        guard closeBtn.isHidden == on else { return }
        closeBtn.isHidden = !on
        closeDivider.isHidden = !on
        needsLayoutInSuperview()
    }

    /// 缩放读数只在不是 100% 时出现（常驻一个「100%」是纯噪音）。
    func setZoom(_ z: CGFloat) {
        let hide = abs(z - 1) <= 0.005
        let text = String(format: "%.0f%%", z * 100)
        if zoomLabel.isHidden != hide || zoomLabel.stringValue != text {
            zoomLabel.isHidden = hide
            zoomLabel.stringValue = text
            needsLayoutInSuperview()
        }
    }

    private func needsLayoutInSuperview() { superview?.needsLayout = true }

    /// 题目草稿纸不能改名：名字那颗键只显示文字，点了不进改名。
    func setRenamable(_ on: Bool) {
        guard renamable != on else { return }
        renamable = on
        titleButton.image = on ? NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil) : nil
        titleButton.toolTip = on ? L("Click to rename") : nil
        needsLayoutInSuperview()
    }
    private var renamable = true

    private func beginRename() {
        guard renamable else { return }
        renaming = true
        titleField.stringValue = titleButton.title
        titleButton.isHidden = true
        titleField.isHidden = false
        window?.makeFirstResponder(titleField)
        needsLayoutInSuperview()
    }

    private func endRename(commit: Bool) {
        guard renaming else { return }
        renaming = false
        if commit { onRename(titleField.stringValue) }
        titleField.isHidden = true
        titleButton.isHidden = false
        needsLayoutInSuperview()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) { endRename(commit: true); return true }
        if sel == #selector(NSResponder.cancelOperation(_:)) { endRename(commit: false); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { endRename(commit: true) }
}

// MARK: - 纸样选择器

final class PaperPickerView: NSView {
    var onPattern: (ScratchPattern) -> Void = { _ in }
    var onColor: (InkColor) -> Void = { _ in }
    private var patternSwatches: [(ScratchPattern, PaperSwatchView, NSTextField)] = []
    private var colorSwatches: [(InkColor, PaperSwatchView)] = []

    override var isFlipped: Bool { true }

    /// `showsPattern = false`（分页画板）：只给纸色——分页时画布底纹不画，每页背景在「页面」面板里改。
    init(bg: InkColor, pattern: ScratchPattern, showsPattern: Bool = true) {
        let patterns = ScratchPattern.allCases, colors = ScratchPad.paperPalette
        let width = max(CGFloat(patterns.count) * 60, CGFloat(colors.count) * 34) + 20
        let top: CGFloat = showsPattern ? 92 : 0   // 底纹一栏占的高度
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 78 + top))
        let h1 = NSTextField(labelWithString: L("Pattern"))
        h1.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
        h1.textColor = .labelColor
        h1.frame = NSRect(x: 14, y: 14, width: width - 28, height: 18)
        if showsPattern { addSubview(h1) }
        for (i, pat) in patterns.enumerated() where showsPattern {
            let sw = PaperSwatchView(frame: NSRect(x: 14 + CGFloat(i) * 60, y: 38, width: 52, height: 38))
            let cap = NSTextField(labelWithString: pat.label)
            cap.font = .preferredFont(forTextStyle: .caption1)
            cap.alignment = .center
            cap.frame = NSRect(x: sw.frame.minX - 4, y: 81, width: 60, height: 16)
            addSubview(sw)
            addSubview(cap)
            patternSwatches.append((pat, sw, cap))
        }
        let h2 = NSTextField(labelWithString: L("Paper Color"))
        h2.font = h1.font
        h2.textColor = .labelColor
        h2.frame = NSRect(x: 14, y: 14 + top, width: width - 28, height: 18)
        addSubview(h2)
        for (i, item) in colors.enumerated() {
            let sw = PaperSwatchView(frame: NSRect(x: 14 + CGFloat(i) * 34, y: 38 + top, width: 26, height: 26))
            sw.pattern = .plain
            sw.bg = item.color
            sw.toolTip = L(item.name)
            addSubview(sw)
            colorSwatches.append((item.color, sw))
        }
        update(bg: bg, pattern: pattern)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func update(bg: InkColor, pattern: ScratchPattern) {
        for (pat, sw, cap) in patternSwatches {
            sw.bg = bg
            sw.pattern = pat
            sw.selected = pat == pattern
            cap.textColor = pat == pattern ? .controlAccentColor : .labelColor
        }
        for (c, sw) in colorSwatches { sw.selected = c == bg }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let hit = patternSwatches.first(where: { $0.1.frame.insetBy(dx: -4, dy: -4).contains(p) }) { onPattern(hit.0); return }
        if let hit = colorSwatches.first(where: { $0.1.frame.insetBy(dx: -3, dy: -3).contains(p) }) { onColor(hit.0) }
    }
}

#if DEBUG
extension ScratchToolbarView {
    /// 自测：工具条上「第 i / N 页」那几个字（隐藏着 = nil）。
    var selfTestPageLabel: String? { pageLabel.isHidden ? nil : pageLabel.stringValue }
}
#endif
