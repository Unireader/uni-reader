import CoreGraphics
import Foundation

/// 平板笔悬停位置（**页内**归一化坐标，左上原点）。笔只在 PDF 页上操作 → 光标锚定页内容（随页滚动/缩放），
/// Mac 在页上叠加蓝色笔尖圆环（纯位置指示，不操作任何控件）；离场为 nil。
public struct HoverPoint: Equatable {
    public var page: Int
    public var nx: Double
    public var ny: Double

    public init(page: Int, nx: Double, ny: Double) {
        self.page = page
        self.nx = nx
        self.ny = ny
    }
}

/// 环形选笔盘（长按呼出，判定全部在 Mac 端）：`cx`/`cy` 为呼出中心的页内归一化坐标（笔尖处），
/// `highlight` = 当前指向第几个**扇区**（-1 = 中心取消区，不选）。扇区含义见 `RadialLayout.items`。
/// 平板只管发笔事件；检测/选中在 Mac，Mac 再把盘状态镜像下发（`radial` 消息）让平板画同一个盘。
public struct RadialState: Equatable {
    public var page: Int
    public var cx: Double
    public var cy: Double
    public var highlight: Int

    public init(page: Int, cx: Double, cy: Double, highlight: Int) {
        self.page = page
        self.cx = cx
        self.cy = cy
        self.highlight = highlight
    }
}

/// 环形盘的一个扇区。
public enum RadialItem: Equatable {
    case pen(Int)   // `AppModel.pens` 下标
    case erase
    case page
    case scratchAdd   // 新建草稿纸（盘心即锚点，线上 kind=3）
    case textNote     // 新建文字笔记（线上 kind=4，Mac 下发 noteNew 让平板开编辑器）
}

/// 环形选笔盘的布局契约（Mac 判定 / Mac 绘制 / 平板绘制三处唯一真源）。
///
/// **单层整圆**：所有扇区等分 360°，第 0 项中心在正上方（12 点）、顺时针排列。选择只看**角度**、
/// 不看半径——半径分层（旧版内环笔/外环工具）要求用户精确控制笔离中心的距离，而那个距离在页内归一化
/// 坐标里随两端缩放漂移，是「选择很不友好」的根因。现在半径只用来判「有没有离开中心取消区」。
public enum RadialLayout {
    /// 扇区顺序：N 支笔在前（0 号笔在正上方），橡皮擦、翻页、新建草稿纸、新建笔记收尾。
    /// ⚠️ 线上 kind 按**追加**扩展（0=pen 1=erase 2=page 3=scratchAdd 4=textNote），顺序与这里一一对应。
    public static func items(penCount: Int) -> [RadialItem] {
        (0..<max(0, penCount)).map { RadialItem.pen($0) } + [.erase, .page, .scratchAdd, .textNote]
    }

    // 盘的屏幕尺度。Mac 用 pt、平板用 CSS px，取同一组数值 → 两端看到的是同一个盘。
    // capture.html 的 `RD` 常量必须与此一致。
    public static let hubRadius: CGFloat = 46      // 中心 hub = 取消区
    public static let innerRadius: CGFloat = 54    // 扇区内缘
    public static let outerRadius: CGFloat = 134   // 扇区外缘
    public static let gapDegrees: Double = 1.5     // 相邻扇区之间的分隔缝（单边）
}

/// 长按进度环：落笔中心（页内归一化）+ 起始时刻。Mac 据 `start` 到当前的用时画填充进度。
public struct PressRing: Equatable {
    public var page: Int
    public var nx: Double
    public var ny: Double
    public var start: Date

    public init(page: Int, nx: Double, ny: Double, start: Date) {
        self.page = page
        self.nx = nx
        self.ny = ny
        self.start = start
    }
}
