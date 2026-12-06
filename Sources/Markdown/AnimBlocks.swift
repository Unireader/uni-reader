import AppKit
import UniAnim

// 笔记里的 ```anim 分步演示块（`ANIM-BLOCK-PLAN.md`）。2026-12-02 起由引擎包的自定义块接（`FencedBlocks.swift` 的
// `AnimBlockProvider`）：编辑区里盖能播放的 `AnimBlockView`，只读处画这里缓存的第 0 步静态图。

/// 静态图缓存：引擎每次重排都会再要一遍。
final class AnimImageCache: @unchecked Sendable {
    static let shared = AnimImageCache()

    struct Picture {
        let image: CGImage
        let height: CGFloat
    }

    private struct Key: Hashable {
        let text: String
        let width: Int
        let dark: Bool
        let controls: Bool
        let blank: Bool
        let scale: Int
    }

    private var pictures: [Key: Picture] = [:]
    private let lock = NSLock()
    private static let limit = 32

    /// `scale`：要显示它的那扇窗口的倍率（`backingScaleFactor`）。原来取 `NSScreen.main`，外接屏上倍率不同时糊或白费内存（清理方案 P0-38）。
    func picture(text: String, width: CGFloat, dark: Bool, controls: Bool, blank: Bool = false, scale backing: CGFloat) -> Picture? {
        let scale = max(1, Int(backing.rounded()))
        let key = Key(text: text, width: Int(width), dark: dark, controls: controls, blank: blank, scale: scale)
        lock.lock()
        if let hit = pictures[key] { lock.unlock(); return hit }
        lock.unlock()

        let run = AnimEngine.run(text)
        let rendered: CGImage?
        if blank {
            let height = AnimBlockMetrics(run: run, width: width).height(withControls: controls)
            rendered = AnimSnapshot.render(size: CGSize(width: width, height: height), scale: CGFloat(scale), background: nil) {}
        } else {
            rendered = AnimSnapshot.image(run: run, width: width, step: 0, dark: dark, scale: CGFloat(scale), controls: controls)
        }
        guard let image = rendered else { return nil }
        let picture = Picture(image: image, height: CGFloat(image.height) / CGFloat(scale))
        lock.lock()
        if pictures.count >= Self.limit { pictures.removeAll() }
        pictures[key] = picture
        lock.unlock()
        return picture
    }
}
