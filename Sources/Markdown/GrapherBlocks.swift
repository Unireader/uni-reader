import AppKit
import GrapherKit
import GrapherRender

// 笔记里的 ```grapher 图形块（方案见 `GRAPHER-BLOCK-PLAN.md`）。2026-12-02 起由引擎包的自定义块接（`FencedBlocks.swift`
// 的 `GrapherBlockProvider`）：编辑区里盖 `GrapherBlockView`（点一下进入操作状态，拖动旋转、滚轮缩放、改参数滑块，
// 「保存视角」写回块里的文字），只读处画这里缓存的静态图（`GraphSnapshot`）。

enum GrapherBlock {
    static let language = "grapher"
}

/// 静态图缓存（骨架在 `SnapshotCache`）：每张几 MB，上限 24 张。
enum GrapherImageCache {
    private struct Key: Hashable {
        let text: String
        let width: Int
        let dark: Bool
        let scale: Int
    }

    private static let cache = SnapshotCache<Key>(limit: 24)

    /// `scale`：要显示它的那扇窗口的倍率（同 `AnimImageCache.picture`，清理方案 P0-38）。
    static func picture(text: String, width: CGFloat, dark: Bool, scale backing: CGFloat) -> SnapshotPicture? {
        let scale = SnapshotCache<Key>.scale(backing)
        return cache.picture(Key(text: text, width: Int(width), dark: dark, scale: scale)) {
            let rendering = GraphSnapshot.image(text: text, pixelWidth: Int(width) * scale, theme: dark ? .dark : .light,
                                                pointScale: Double(scale), quality: .full)
            guard let image = rendering.image else { return nil }
            return .init(image: image, height: (width / CGFloat(rendering.aspect)).rounded())
        }
    }
}
