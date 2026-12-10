import AppKit
import Combine
import PDFKit
import UniCore
import UniStore

// MARK: - 画板笔记上的图（加图 / 解码 / 看大图，`BOARD-NOTE-PLAN.md §3.3`）

extension ScratchPadNSView {
    /// 显示用的解码上限（长边像素）：画板上缩放到 8× 也够清楚，又不至于把 4096 的原图整张摊进内存。
    private static let displayMaxPixel = 2048

    /// 缺像素的图去后台解码，好了按 sha 填回图层。
    func loadMissingImages(_ list: [BoardImage]) {
        guard let ws = workspace else { return }
        var seen = Set<String>()
        for im in list where !imagesLayer.hasImage(im.image) && seen.insert(im.image).inserted {
            guard let url = ws.imageInfo(sha256: im.image)?.url else { continue }
            let sha = im.image
            Task.detached(priority: .userInitiated) { [weak self] in
                guard let cg = ImageAssets.load(url, maxPixel: Self.displayMaxPixel) else { return }
                await MainActor.run { [weak self] in self?.imagesLayer.setImage(cg, sha: sha) }
            }
        }
    }

    /// 工具条 / 右键「插入图片…」。
    func chooseImageFile() {
        guard standalone, let win = window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .OK, let self else { return }
            let center = self.vp.toCanvas(CGPoint(x: self.bounds.midX, y: self.bounds.midY))
            self.insertImages(panel.urls.compactMap { url in (try? Data(contentsOf: url)).map { ($0, url.lastPathComponent) } },
                              at: center)
        }
    }

    /// ⌘V 一张图（系统剪贴板里的图片，截图 / 别的 App 复制来的）。
    func pasteImage() {
        let pb = NSPasteboard.general
        let data = pb.data(forType: .png) ?? pb.data(forType: .tiff)
            ?? (pb.readObjects(forClasses: [NSImage.self]) as? [NSImage])?.first?.tiffRepresentation
        guard let data else { return }
        insertImages([(data, "")], at: vp.toCanvas(cursor ?? CGPoint(x: bounds.midX, y: bounds.midY)))
    }

    /// 把几张图存进工作区并摆到画板上（多张时依次向右下错开）。一次操作 = 一步撤销，放完即选中。
    fileprivate func insertImages(_ items: [(data: Data, name: String)], at center: CGPoint) {
        guard standalone, let ws = workspace, !items.isEmpty else { return }
        var added: [BoardImage] = []
        var failure: Error?
        for (i, it) in items.enumerated() {
            guard let prep = ImageAssets.prepare(it.data) else { continue }
            let stored: LibImage
            do { stored = try ws.storeImage(prep) } catch { failure = error; continue }
            let c = CGPoint(x: center.x + CGFloat(i) * 24, y: center.y + CGFloat(i) * 24)
            added.append(BoardImage(image: stored.sha256,
                                    rect: BoardImage.placed(width: stored.width, height: stored.height, center: c),
                                    sourceName: it.name))
        }
        if let failure { Alerts.report(failure, in: window) }   // 存不进工作区（盘满 / 没权限）：说原因，放得进去的照放
        guard !added.isEmpty else { if failure == nil { NSSound.beep() }; return }
        session.scratchEdit("Insert Image", kind: .paste) {
            session.boardImages.append(contentsOf: added)
        }
        app.pointerTool = .lasso
        var box = CGRect.null
        for im in added { box = box.union(im.rect) }
        lassoSel = (Set(added.map(\.id)), box)
        refreshLasso()
    }

    func showLargeImage(_ im: BoardImage) {
        guard let win = window, win.attachedSheet == nil, let info = workspace?.imageInfo(sha256: im.image) else { return }
        // 看大图面板认的是图片笔记；借它的壳，页码 / 锚点在这里没有意义
        let note = ImageNote(page: 0, anchor: .zero, image: im.image, caption: im.caption, source: .file(name: im.sourceName))
        let size = note.viewerSize(pixelSize: info.size, sourcePageWidth: nil, backingScale: win.backingScaleFactor)
        var sheet: NSWindow?
        let vc = ImageViewerController(note: note, url: info.url, displaySize: size, onClose: { [weak win] in
            if let s = sheet { win?.endSheet(s) }
        })
        sheet = NSWindow(contentViewController: vc)
        win.beginSheet(sheet!)
    }

    // MARK: 拖图进来

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        standalone && acceptsDrag(sender) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard standalone else { return false }
        let pb = sender.draggingPasteboard
        var items: [(Data, String)] = []
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for u in urls { if let d = try? Data(contentsOf: u) { items.append((d, u.lastPathComponent)) } }
        }
        if items.isEmpty, let d = pb.data(forType: .png) ?? pb.data(forType: .tiff) { items.append((d, "")) }
        guard !items.isEmpty else { return false }
        insertImages(items, at: vp.toCanvas(convert(sender.draggingLocation, from: nil)))
        return true
    }

    private func acceptsDrag(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true,
                                                               .urlReadingContentsConformToTypes: ["public.image"]]) { return true }
        return pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil
    }
}
