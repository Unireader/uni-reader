import CoreGraphics
import UniAnim

// 笔记里的 ```anim 分步演示块（`ANIM-BLOCK-PLAN.md`）。2026-12-02 起由引擎包的自定义块接（`FencedBlocks.swift` 的
// `AnimBlockProvider`）：编辑区里盖能播放的 `AnimBlockView`，只读处画这里缓存的第 0 步静态图。

/// 第 0 步静态图的缓存（骨架在 `SnapshotCache`）。
enum AnimImageCache {
    private struct Key: Hashable {
        let text: String
        let width: Int
        let dark: Bool
        let controls: Bool
        let scale: Int
    }

    private static let cache = SnapshotCache<Key>(limit: 32)

    /// `scale`：要显示它的那扇窗口的倍率（`backingScaleFactor`）。原来取 `NSScreen.main`，外接屏上倍率不同时糊或白费内存（清理方案 P0-38）。
    static func picture(text: String, width: CGFloat, dark: Bool, controls: Bool, scale backing: CGFloat) -> SnapshotPicture? {
        let scale = SnapshotCache<Key>.scale(backing)
        return cache.picture(Key(text: text, width: Int(width), dark: dark, controls: controls, scale: scale)) {
            let run = AnimEngine.run(text)
            guard let image = AnimSnapshot.image(run: run, width: width, step: 0, dark: dark, scale: CGFloat(scale), controls: controls)
            else { return nil }
            return .init(image: image, height: CGFloat(image.height) / CGFloat(scale))
        }
    }
}
