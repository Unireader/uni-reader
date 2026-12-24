#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif
import UniCore
import UniStore

/// 画板上的图：解码显示、存进工作区并摆上去（`BOARD-NOTE-PLAN.md §3.3`）。从哪来（选文件 / 粘贴 / 拖进来 / 相册）各端自己管。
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

    /// 把几张图存进工作区并摆到画板上（多张时依次向右下错开）。一次操作 = 一步撤销，放完即选中。
    func insertImages(_ items: [(data: Data, name: String)], at center: CGPoint) {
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
        // 存不进工作区（盘满 / 没权限）：说原因，放得进去的照放
#if os(macOS)
        if let failure { Alerts.report(failure, in: window) }
        guard !added.isEmpty else { if failure == nil { NSSound.beep() }; return }
#else
        if let failure { Alerts.report(failure, in: window?.rootViewController) }
        guard !added.isEmpty else { return }
#endif
        session.scratchEdit("Insert Image", kind: .paste) {
            session.boardImages.append(contentsOf: added)
        }
#if os(macOS)
        app.pointerTool = .lasso
#else
        tool = .lasso
#endif
        var box = CGRect.null
        for im in added { box = box.union(im.rect) }
        lassoSel = (Set(added.map(\.id)), box)
        refreshLasso()
    }
}
