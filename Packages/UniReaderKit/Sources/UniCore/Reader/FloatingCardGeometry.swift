import CoreGraphics
import Foundation

/// 浮在阅读区上的小卡片（参考窗 / 跳转历史 / 搜索结果）的尺寸与摆位（清理方案 P0-15，T14 的 `FloatingCardGeometry`）。
///
/// 🔴 **存的是用户想要的**：`size` / `offset` 只在拖动 / 改尺寸松手时改；容器变小（缩窗口、开侧栏）时**显示**按容器夹取（`shown(in:)`），
/// 夹出来的结果不写回——原来每次排版把夹取结果写回模型并存盘，窗口临时变小一次，用户选的尺寸 / 位置就永久变小了。
/// `offset` 相对容器**右下角**（≤0 往左上，所以改尺寸时右下角不动），卡片离右下角留 `margin`。
public struct FloatingCardGeometry: Equatable {
    /// 卡片与容器右下角的外边距。
    public static let margin: CGFloat = 14

    public var size: CGSize
    public var offset: CGSize
    public let minSize: CGSize

    public init(size: CGSize, offset: CGSize, minSize: CGSize) {
        self.size = size
        self.offset = offset
        self.minSize = minSize
    }

    /// 尺寸夹在 [最小尺寸, 容器减 24] 之间（容器比最小尺寸还小时取最小尺寸）。
    public static func clampSize(_ s: CGSize, min minSize: CGSize, in container: CGSize) -> CGSize {
        let maxW = max(minSize.width, container.width - 24)
        let maxH = max(minSize.height, container.height - 24)
        return CGSize(width: Swift.min(Swift.max(s.width, minSize.width), maxW),
                      height: Swift.min(Swift.max(s.height, minSize.height), maxH))
    }

    /// 摆位夹在容器内：右下角贴着容器右下角时是 0，往左上是负值，最远到离左 / 上边 2pt。
    public static func clampOffset(_ o: CGSize, size: CGSize, in container: CGSize) -> CGSize {
        let minX = -Swift.max(0, container.width - size.width - 16)
        let minY = -Swift.max(0, container.height - size.height - 16)
        return CGSize(width: Swift.min(0, Swift.max(o.width, minX)),
                      height: Swift.min(0, Swift.max(o.height, minY)))
    }

    /// 在这个容器里显示的尺寸与摆位（不改自己）。
    public func shown(in container: CGSize) -> (size: CGSize, offset: CGSize) {
        let s = Self.clampSize(size, min: minSize, in: container)
        return (s, Self.clampOffset(offset, size: s, in: container))
    }

    /// 按这个尺寸与摆位，卡片在容器里的位置（原点在左上的坐标系）。
    public static func frame(size: CGSize, offset: CGSize, in container: CGSize) -> CGRect {
        CGRect(x: container.width - margin - size.width + offset.width,
               y: container.height - margin - size.height + offset.height,
               width: size.width, height: size.height)
    }
}
