import AppKit
import UniCore

/// **图片标签**：整个窗格显示一张图片（笔记目录里的图片文件；2026-12-03 用户定：不再弹快速查看，直接开成标签）。
///
/// 缩放用滚动视图自带的放大倍率（捏合 / ⌘+ ⌘- / 「适合宽度」那条菜单回到放得下）。没手动缩放过时跟着窗格大小
/// 「缩到整张放得下」，小图按原尺寸不放大；图比窗格小时居中（`CenteringClipView`）。只读，没有要落库的东西。
@MainActor
final class ImageTabView: NSView {
    let ref: NoteRef
    /// 顶上被工具栏盖住的高度（同其他整窗格视图：视图本身铺到工具栏底下，内容让开）。
    var topInset: CGFloat = 0 {
        didSet { if topInset != oldValue { needsLayout = true } }
    }

    private let scroll = NSScrollView()
    private let imageView = NSImageView()
    private let missingLabel = NSTextField(labelWithString: L("Image not found"))
    private var imageSize: NSSize = .zero
    /// 还在「跟着窗格缩到放得下」：手动缩放过就不再跟。
    private var fitting = true
    private var magnifyObserver: NSObjectProtocol?

    init(ref: NoteRef, url: URL?) {
        self.ref = ref
        super.init(frame: .zero)
        scroll.contentView = CenteringClipView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.02
        scroll.maxMagnification = 16
        scroll.automaticallyAdjustsContentInsets = false
        scroll.drawsBackground = true
        scroll.backgroundColor = .windowBackgroundColor
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.animates = true   // GIF
        imageView.isEditable = false
        scroll.documentView = imageView
        addSubview(scroll)

        missingLabel.textColor = .labelColor
        missingLabel.font = .systemFont(ofSize: NSFont.systemFontSize + 2)
        missingLabel.alignment = .center
        addSubview(missingLabel)

        magnifyObserver = NotificationCenter.default.addObserver(
            forName: NSScrollView.willStartLiveMagnifyNotification, object: scroll, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.fitting = false } }

        load(url)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    deinit {
        if let magnifyObserver { NotificationCenter.default.removeObserver(magnifyObserver) }
    }

    /// 读图（建视图时一次；「同名图片被替换后切回来重读」没接上，清理方案第 60 项删了那个口子）。
    private func load(_ url: URL?) {
        let image = url.flatMap { NSImage(contentsOf: $0) }
        imageView.image = image
        imageSize = image?.size ?? .zero
        let ok = imageSize.width > 0 && imageSize.height > 0
        scroll.isHidden = !ok
        missingLabel.isHidden = ok
        imageView.frame = NSRect(origin: .zero, size: ok ? imageSize : .zero)
        fitting = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        var insets = scroll.contentInsets
        if insets.top != topInset {
            insets.top = topInset
            scroll.contentInsets = insets
        }
        let s = missingLabel.fittingSize
        missingLabel.frame = NSRect(x: (bounds.width - s.width) / 2, y: (bounds.height - topInset - s.height) / 2,
                                    width: s.width, height: s.height)
        if fitting { applyFit() }
    }

    /// 缩到整张放得下（小图不放大）。
    private func applyFit() {
        guard imageSize.width > 0, imageSize.height > 0 else { return }
        let w = scroll.bounds.width, h = scroll.bounds.height - topInset
        guard w > 1, h > 1 else { return }
        let m = max(scroll.minMagnification, min(1, min(w / imageSize.width, h / imageSize.height)))
        if abs(scroll.magnification - m) > 0.0001 { scroll.magnification = m }
        scroll.contentView.bounds.origin = scroll.contentView.constrainBoundsRect(scroll.contentView.bounds).origin
    }

    // MARK: 菜单「放大 / 缩小 / 适合宽度」（`ReaderWindowController.zoomInReader` 等转过来）

    func zoom(factor: CGFloat) {
        guard !scroll.isHidden else { return }
        fitting = false
        let clip = scroll.contentView
        let center = NSPoint(x: clip.bounds.midX, y: clip.bounds.midY)
        let m = min(scroll.maxMagnification, max(scroll.minMagnification, scroll.magnification * factor))
        scroll.setMagnification(m, centeredAt: center)
    }

    func zoomToFit() {
        fitting = true
        applyFit()
    }
}

/// 图比可见区小时居中（系统默认贴左下）；可见区扣掉顶上被工具栏盖住的那段（`contentInsets.top`）。
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return r }
        let f = doc.frame
        let mag = (enclosingScrollView?.magnification).flatMap { $0 > 0 ? $0 : nil } ?? 1
        let top = (enclosingScrollView?.contentInsets.top ?? 0) / mag
        let visibleH = r.height - top
        if f.width < r.width { r.origin.x = f.minX - (r.width - f.width) / 2 }
        if f.height < visibleH { r.origin.y = f.minY - (visibleH - f.height) / 2 }
        return r
    }
}
