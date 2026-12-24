import CoreGraphics
import Foundation
import UniCore

/// 写的东西归别处管时（输入板：Mac 是真源），书页（`ReaderView`）和纸（`ScratchPadView`）把落笔、擦除边画边交给它，
/// 自己不记撤销、不落库。页内的点是页内归一化坐标；纸上的是画布坐标，页号一律 0。
@MainActor
protocol InkUplink: AnyObject {
    /// 这一笔多粗（Mac 开着「相对粗细」时按眼下的缩放折细）。
    func width(_ w: Double, zoom: Double) -> Double
    func began(_ s: InkStroke, pencil: Bool)
    func moved(_ pts: [InkPoint])
    /// 笔还按着、但这一笔已被 Mac 收走（长按出了选笔盘）：接下来的移动按哪一页算。
    var heldPage: Int? { get }
    /// `live` = 收笔时本机画着的那一笔（被收走了就是 nil）。
    func ended(_ live: InkStroke?, cancelled: Bool)
    func erase(_ pts: [InkPoint], page: Int)
    func eraseEnded()
    func undo(redo: Bool)
    /// 剪切 / 复制选中的（剪贴板是 Mac 的那个）。框选的移动、缩放走 `RemoteInkEdits`。
    func clip(cut: Bool, page: Int, strokes: Set<UUID>, notes: Set<UUID>)
    /// 把 Mac 剪贴板里的笔迹贴到这一点。
    func paste(page: Int, at p: CGPoint)
}
