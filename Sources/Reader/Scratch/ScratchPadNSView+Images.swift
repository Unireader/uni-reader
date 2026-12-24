import AppKit
import Combine
import PDFKit
import UniCore
import UniStore

// MARK: - 画板笔记上的图（加图 / 解码 / 看大图，`BOARD-NOTE-PLAN.md §3.3`）

extension ScratchPadNSView {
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
