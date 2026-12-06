import AppKit
import GrapherKit
import GrapherRender

// 笔记里的 ```grapher 图形块（方案见 `GRAPHER-BLOCK-PLAN.md`）。2026-12-02 起由引擎包的自定义块接（`FencedBlocks.swift`
// 的 `GrapherBlockProvider`）：编辑区里盖 `GrapherBlockView`（点一下进入操作状态，拖动旋转、滚轮缩放、改参数滑块，
// 「保存视角」写回块里的文字），只读处画这里缓存的静态图（`GraphSnapshot`）。

enum GrapherBlock {
    static let language = "grapher"
}

/// 静态图缓存：引擎量高度、只读视图画图都会要，3D 图出一张几十毫秒，不能每次都画。
final class GrapherImageCache: @unchecked Sendable {
    static let shared = GrapherImageCache()

    struct Picture {
        let image: CGImage
        let height: CGFloat
    }

    private struct Key: Hashable {
        let text: String
        let width: Int
        let dark: Bool
        let scale: Int
    }

    private var pictures: [Key: Picture] = [:]
    private let lock = NSLock()
    /// 张数上限：每张几 MB，超了整个清掉重新攒（屏上这几块下次排版时会重画）。
    private static let limit = 24

    /// `scale`：要显示它的那扇窗口的倍率（同 `AnimImageCache.picture`，清理方案 P0-38）。
    func picture(text: String, width: CGFloat, dark: Bool, scale backing: CGFloat) -> Picture? {
        let scale = max(1, Int(backing.rounded()))
        let key = Key(text: text, width: Int(width), dark: dark, scale: scale)
        lock.lock()
        if let hit = pictures[key] { lock.unlock(); return hit }
        lock.unlock()

        let rendering = GraphSnapshot.image(text: text, pixelWidth: Int(width) * scale, theme: dark ? .dark : .light,
                                            pointScale: Double(scale), quality: .full)
        guard let image = rendering.image else { return nil }
        let picture = Picture(image: image, height: (width / CGFloat(rendering.aspect)).rounded())
        lock.lock()
        if pictures.count >= Self.limit { pictures.removeAll() }
        pictures[key] = picture
        lock.unlock()
        return picture
    }
}
