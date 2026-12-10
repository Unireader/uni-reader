import CoreGraphics
import Foundation
import UniCore

/// 跳转历史浮窗的**摆位与开关**（本端记忆：`UserDefaults`，不落库、不上线）。
///
/// 🔴 **一扇窗口一份**（`ReaderWindowController.jumpPanel`），与参考窗同样的理由：按会话 id 分的话
/// 「切标签 = 换宿主」，浮窗会被重建、位置丢失；按窗口分才有「切到另一个标签，历史窗还摆在原处」。
///
/// 历史**数据**本身不在这里——它按文档分，挂在 `DocSession.jumps` 上（见 `JumpHistory`），
/// 所以切标签时浮窗内容自然换成那本书的轨迹，位置尺寸不动。
///
/// 刻意**不做折叠气泡**（参考窗有）：那是为了保住小窗里的滚动位置与那份 PDF，而历史窗关掉不丢
/// 任何东西（数据在会话上），再开就是原样，多一枚按钮反而挤。
@MainActor
final class JumpHistoryPanel: ObservableObject {

    private enum K {
        static let w = "jumpPanelW", h = "jumpPanelH"
        static let dx = "jumpPanelDX", dy = "jumpPanelDY"
        static let placed = "jumpPanelPlaced"   // 用户摆过没有（没摆过就用「左下角」这个默认位）
    }

    static let minSize = CGSize(width: 220, height: 180)
    static let defaultSize = CGSize(width: 300, height: 360)

    @Published var isOpen = false
    @Published var size: CGSize
    @Published var offset: CGSize
    /// 用户拖过/改过尺寸没有。没有的话首次打开时按容器宽度摆到左下角，免得和参考窗默认位（右下角）叠一起。
    private(set) var placed: Bool

    init() {
        let d = UserDefaults.standard
        let w = d.double(forKey: K.w), h = d.double(forKey: K.h)
        size = (w >= Self.minSize.width && h >= Self.minSize.height)
            ? CGSize(width: w, height: h) : Self.defaultSize
        offset = CGSize(width: d.double(forKey: K.dx), height: d.double(forKey: K.dy))
        placed = d.bool(forKey: K.placed)
    }

    func toggle() { isOpen.toggle() }
    func close() { isOpen = false }

    /// 首次打开时的默认位：贴容器**左下角**（参考窗默认在右下角，错开才不会一开就叠着）。
    func placeDefault(in container: CGSize) {
        guard !placed else { return }
        // 30 = 让左边缘留出与右下角默认位同量级的边距（clamp 的极限值会贴到只剩 2pt）。
        offset = FloatingCardGeometry.clampOffset(CGSize(width: -(container.width - size.width - 30), height: 0),
                                                  size: size, in: container)
    }

    /// 浮窗的尺寸与摆位（用户想要的；显示时由卡片按容器夹取，`FloatingCardGeometry`，清理方案 P0-15）。
    var cardGeometry: FloatingCardGeometry { FloatingCardGeometry(size: size, offset: offset, minSize: Self.minSize) }

    func persistGeometry() {
        let d = UserDefaults.standard
        d.set(size.width, forKey: K.w); d.set(size.height, forKey: K.h)
        d.set(offset.width, forKey: K.dx); d.set(offset.height, forKey: K.dy)
        d.set(true, forKey: K.placed)
        placed = true
    }
}
