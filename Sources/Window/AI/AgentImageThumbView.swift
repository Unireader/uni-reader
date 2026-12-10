import ACPModel
import AppKit
import Combine
import UniCore
import UniformTypeIdentifiers

/// 图片缩略图（输入框上待发的 / 对话里用户发过的）：**固定的圆角正方形，等比填满、裁掉多余**，
/// 不追求看清内容（2026-09-24 用户定：原先按宽高比显示，宽截图成了一长条，不好看）。
/// 看内容：**悬停**一会儿弹系统 popover 预览（同工具栏「目录」面板那种），移开就收；**单击**开固定窗口看原图
/// （`AgentImageViewer`）。
final class AgentImageThumbView: NSView {
    private let image: AgentImage
    private var hoverTimer: Timer?
    private var preview: NSPopover?

    /// 悬停多久才弹预览：鼠标只是划过去时不闪一下。
    private static let hoverDelay: TimeInterval = 0.35
    /// 预览里图片最长边（点）。
    private static let previewMax: CGFloat = 360

    init(image: AgentImage, side: CGFloat) {
        self.image = image
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.contentsGravity = .resizeAspectFill
        if let img = NSImage(data: image.data) { layer?.contents = img }
        widthAnchor.constraint(equalToConstant: side).isActive = true
        heightAnchor.constraint(equalToConstant: side).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    deinit { hoverTimer?.invalidate() }

    // MARK: 单击 = 固定窗口

    override func mouseDown(with event: NSEvent) {}   // 别让输入框那层把它当成「点空白处进输入态」
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        closePreview()
        AgentImageViewer.shared.show(image, near: window)
    }
    override func resetCursorRects() { addSafeCursorRect(bounds, cursor: .pointingHand) }

    // MARK: 悬停 = popover 预览

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hoverTimer?.invalidate()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: Self.hoverDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.showPreview() }
        }
    }

    override func mouseExited(with event: NSEvent) { closePreview() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { closePreview() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func showPreview() {
        guard window != nil, preview == nil, let img = NSImage(data: image.data) else { return }
        let scale = window?.backingScaleFactor ?? 2
        if let rep = img.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            img.size = NSSize(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale)
        }
        let fit = min(1, Self.previewMax / max(img.size.width, img.size.height, 1))
        let size = NSSize(width: max(40, img.size.width * fit), height: max(40, img.size.height * fit))
        let view = NSImageView(frame: NSRect(origin: .zero, size: size))
        view.image = img
        view.imageScaling = .scaleProportionallyUpOrDown
        let vc = NSViewController()
        vc.view = view
        let p = NSPopover()
        p.contentViewController = vc
        p.contentSize = size
        // 自己管开合（移开就收），不交给 transient：那种要点一下别处才收
        p.behavior = .applicationDefined
        preview = p
        p.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
    }

    private func closePreview() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        preview?.close()
        preview = nil
    }
}
