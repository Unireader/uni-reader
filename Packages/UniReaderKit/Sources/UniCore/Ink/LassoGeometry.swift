import CoreGraphics
import Foundation

/// 进行中的框选手势形态：拖空白 = 重新框选（自由路径虚线）；拖选中高亮框内 = 移动选中项（预览）；
/// 拖手柄 = 缩放（**角手柄 = 等比**（⇧ 临时自由两轴）、**边中点手柄 = 单轴**；锚点 = 对角 / 对边中点）。
public enum LassoDragMode: Equatable {
    case select, move, scale(LassoHandle)
}

/// 选中框的缩放手柄：四角（等比缩放）+ 四边中点（单轴缩放）。
public enum LassoHandle: Equatable, CaseIterable {
    case tl, tr, bl, br, t, b, l, r

    /// 手柄在 rect 上的点（角 / 边中点）。
    public func point(in r: CGRect) -> CGPoint {
        switch self {
        case .tl: return CGPoint(x: r.minX, y: r.minY)
        case .tr: return CGPoint(x: r.maxX, y: r.minY)
        case .bl: return CGPoint(x: r.minX, y: r.maxY)
        case .br: return CGPoint(x: r.maxX, y: r.maxY)
        case .t:  return CGPoint(x: r.midX, y: r.minY)
        case .b:  return CGPoint(x: r.midX, y: r.maxY)
        case .l:  return CGPoint(x: r.minX, y: r.midY)
        case .r:  return CGPoint(x: r.maxX, y: r.midY)
        }
    }

    /// 对侧手柄（缩放锚点：角的对角 / 边的对边中点）。
    public var opposite: LassoHandle {
        switch self {
        case .tl: return .br
        case .tr: return .bl
        case .bl: return .tr
        case .br: return .tl
        case .t:  return .b
        case .b:  return .t
        case .l:  return .r
        case .r:  return .l
        }
    }
}

/// 缩放预览：按手柄算出的两轴比例 + 拖的是哪个手柄（锚点 = 它的对侧）。
public struct LassoScale: Equatable {
    public var sx: CGFloat
    public var sy: CGFloat
    public var handle: LassoHandle
    public init(sx: CGFloat, sy: CGFloat, handle: LassoHandle) { self.sx = sx; self.sy = sy; self.handle = handle }
}

/// 框选的**屏幕几何**（阅读区页内与草稿纸 / 画板两个视图共用，单位都是视图点）：
/// 选中框外扩、手柄命中、起手判定、按手柄算缩放比、预览变换、预览后的手柄外框。
/// 数据怎么改（命中 / 平移 / 缩放）不在这里，见 `InkSelection`。
public enum LassoGeometry {
    /// 选中框比内容外框四周各大这么多（零尺寸点注解 / 极细笔迹也抓得住）。
    static let boxPadding: CGFloat = 6
    /// 选中框最小边长。
    static let minBoxSide: CGFloat = 16
    /// 手柄命中半径。
    static let handleRadius: CGFloat = 10
    /// 手指按手柄的命中半径（iOS）。
    static let touchHandleRadius: CGFloat = 22
    /// 选中框四周这么宽之内按下也算「拖框内 = 移动」。
    static let moveSlop: CGFloat = 8
    /// 自由路径相邻两点至少隔这么远才记一个（更密对多边形命中无益）。
    static let pathStep: CGFloat = 3
    /// 缩放比夹取范围（防缩没 / 撑爆）。
    static let scaleRange: ClosedRange<CGFloat> = 0.05...20

    /// 内容外框（已换成屏幕点）→ 选中框：外扩 `boxPadding`，不足 `minBoxSide` 的一边围着中心撑到这么大。
    public static func displayBox(content r: CGRect) -> CGRect {
        let box = r.insetBy(dx: -boxPadding, dy: -boxPadding)
        let w = max(box.width, minBoxSide), h = max(box.height, minBoxSide)
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    /// 按在哪个手柄上（半径 `handleRadius`，按 `LassoHandle.allCases` 的先后取第一个）。
    public static func handle(at p: CGPoint, box: CGRect) -> LassoHandle? {
        LassoHandle.allCases.first { h in
            let q = h.point(in: box)
            return hypot(p.x - q.x, p.y - q.y) <= handleRadius
        }
    }

    /// 起手判定（有选中框时）：手柄 = 缩放；框内（含 `moveSlop`）= 移动；否则 nil（调用方决定重新框选还是别的）。
    public static func beginMode(at p: CGPoint, box: CGRect) -> LassoDragMode? {
        if let h = handle(at: p, box: box) { return .scale(h) }
        if box.insetBy(dx: -moveSlop, dy: -moveSlop).contains(p) { return .move }
        return nil
    }

    /// 手指按下时的起手判定：手柄命中放大到 `touchHandleRadius` 并取最近的一个；按在框内时手柄最多占边长的四分之一，
    /// 不然小框里到处都是手柄，没法拖着移动。
    public static func beginModeTouch(at p: CGPoint, box: CGRect) -> LassoDragMode? {
        let reach = box.contains(p) ? min(touchHandleRadius, min(box.width, box.height) / 4) : touchHandleRadius
        let near = LassoHandle.allCases
            .map { h -> (LassoHandle, CGFloat) in let q = h.point(in: box); return (h, hypot(p.x - q.x, p.y - q.y)) }
            .min { $0.1 < $1.1 }
        if let near, near.1 <= reach { return .scale(near.0) }
        if box.insetBy(dx: -moveSlop, dy: -moveSlop).contains(p) { return .move }
        return nil
    }

    /// 自由路径要不要记下这个点（离上一个点够远）。
    public static func shouldAppend(_ p: CGPoint, after last: CGPoint) -> Bool {
        hypot(p.x - last.x, p.y - last.y) >= pathStep
    }

    /// 拖手柄到 `current` 时的缩放比：角默认等比（取变化幅度大的一轴），⇧ 两轴各自；边中点单轴。
    /// 手柄与锚点在那一轴上挨得太近（≤ 1 点）算不出比例 → nil（调用方保持上一次的预览）。结果夹在 `scaleRange`。
    public static func scale(handle: LassoHandle, box: CGRect, current cur: CGPoint, freeAspect: Bool) -> LassoScale? {
        let anchor = handle.opposite.point(in: box), start = handle.point(in: box)
        let dX = start.x - anchor.x, dY = start.y - anchor.y
        var sx: CGFloat = 1, sy: CGFloat = 1
        switch handle {
        case .t, .b:
            guard abs(dY) > 1 else { return nil }
            sy = (cur.y - anchor.y) / dY
        case .l, .r:
            guard abs(dX) > 1 else { return nil }
            sx = (cur.x - anchor.x) / dX
        case .tl, .tr, .bl, .br:
            guard abs(dX) > 1, abs(dY) > 1 else { return nil }
            sx = (cur.x - anchor.x) / dX
            sy = (cur.y - anchor.y) / dY
            if !freeAspect {
                let s = abs(sx - 1) >= abs(sy - 1) ? sx : sy
                sx = s; sy = s
            }
        }
        func cl(_ s: CGFloat) -> CGFloat { min(scaleRange.upperBound, max(scaleRange.lowerBound, s)) }
        return LassoScale(sx: cl(sx), sy: cl(sy), handle: handle)
    }

    /// 点经预览变换后的位置：有缩放 = 绕对侧手柄按轴缩放；否则按 `offset` 平移。
    public static func ghostPoint(_ p: CGPoint, box: CGRect, offset: CGSize, scale: LassoScale?) -> CGPoint {
        if let s = scale {
            let a = s.handle.opposite.point(in: box)
            return CGPoint(x: a.x + (p.x - a.x) * s.sx, y: a.y + (p.y - a.y) * s.sy)
        }
        return CGPoint(x: p.x + offset.width, y: p.y + offset.height)
    }

    /// 预览中的选中框（八个手柄都过一遍预览变换后的外框）与手柄位置——覆盖层照这个画框和小圆点。
    public static func ghostHandles(box: CGRect, offset: CGSize, scale: LassoScale?) -> (frame: CGRect, handles: [CGPoint]) {
        let pts = LassoHandle.allCases.map { ghostPoint($0.point(in: box), box: box, offset: offset, scale: scale) }
        let lo = pts.reduce(pts[0]) { CGPoint(x: min($0.x, $1.x), y: min($0.y, $1.y)) }
        let hi = pts.reduce(pts[0]) { CGPoint(x: max($0.x, $1.x), y: max($0.y, $1.y)) }
        return (CGRect(x: lo.x, y: lo.y, width: hi.x - lo.x, height: hi.y - lo.y), pts)
    }

    /// 光晕描边宽度（屏幕点）：笔宽随缩放 + 5 点余量；单点笔迹按压感算出的点径 + 5。`inkScale` = 画布点 → 屏幕点。
    public static func haloWidth(_ st: InkStroke, inkScale: CGFloat) -> CGFloat {
        st.points.count == 1
            ? CGFloat(st.type.strokeWidth(pressure: st.points[0].dz, base: st.width)) * inkScale + 5
            : CGFloat(st.width) * inkScale + 5
    }
}

/// 框选选区：Mac 本机松手时的自由路径（多边形），或平板发来的选区（`lassoMove` / `lassoScale` / `clip`，`PROTOCOL.md §4.4`：多边形尾部（≥ 3 点）优先，
/// 否则 `x0..y1` 矩形——老客户端）。坐标系由调用方决定（页内归一化或画布点），这里只管「点在不在里面」。
public struct LassoRegion {
    public let polygon: [SIMD2<Double>]?
    public let rect: CGRect

    /// 多边形的外框（没有多边形 = nil）。
    private let box: (lo: SIMD2<Double>, hi: SIMD2<Double>)?

    public init(polygon: [SIMD2<Double>]?, rect: CGRect = .zero) {
        self.polygon = polygon
        self.rect = rect
        box = polygon?.first.map { f in polygon!.reduce((f, f)) { (pointwiseMin($0.0, $1), pointwiseMax($0.1, $1)) } }
    }

    /// 从线上字典解析（`poly` 是摊平的 `[x0, y0, x1, y1, …]`）。
    public init(_ obj: [String: Any]) {
        var poly: [SIMD2<Double>]?
        if let flat = obj["poly"] as? [Any], flat.count >= 6 {
            let v = flat.map { ($0 as? NSNumber)?.doubleValue ?? 0 }
            poly = Swift.stride(from: 0, to: v.count - v.count % 2, by: 2).map { SIMD2(v[$0], v[$0 + 1]) }
        }
        func d(_ k: String) -> Double { (obj[k] as? NSNumber)?.doubleValue ?? 0 }
        let x0 = d("x0"), y0 = d("y0"), x1 = d("x1"), y1 = d("y1")
        self.init(polygon: poly, rect: CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0)))
    }

    public func contains(_ p: SIMD2<Double>) -> Bool {
        if let polygon {
            // 先按外框排除：画板上几千笔，绝大多数点离选区很远
            guard let box, p.x >= box.lo.x, p.x <= box.hi.x, p.y >= box.lo.y, p.y <= box.hi.y else { return false }
            return InkEdit.pointInPolygon(p, polygon: polygon)
        }
        return rect.contains(CGPoint(x: p.x, y: p.y))
    }

    /// 笔迹算选中：任一点落在选区里。
    public func hits(_ st: InkStroke) -> Bool { st.points.contains { contains(SIMD2($0.dx, $0.dy)) } }

    /// 文字注解算选中：多边形按锚点中心；矩形按与锚点相交或含锚点中心（老客户端的口径）。
    public func hits(_ n: TextNote) -> Bool {
        let c = SIMD2(Double(n.anchor.midX), Double(n.anchor.midY))
        if polygon != nil { return contains(c) }
        return rect.intersects(n.anchor) || rect.contains(CGPoint(x: c.x, y: c.y))
    }
}

/// 图钉落点（阅读区覆盖层，屏幕点；纯几何）：图钉中心离页边至少 `inset`，选区批注 / 节选图片落在框的末端右侧。
public enum PinGeometry {
    /// 图钉中心离页左右 / 上下边的最小距离。
    public static let inset = CGSize(width: 12, height: 10)
    /// 选区批注 / 节选图片的图钉相对框右上角的偏移（不遮文字起点）。
    public static let tail = CGSize(width: 9, height: 7)

    public static func clamp(_ p: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: min(max(p.x, inset.width), size.width - inset.width),
                y: min(max(p.y, inset.height), size.height - inset.height))
    }

    /// 文字批注：选区批注落在末端右侧，手动拖过（`pin`）就在那儿；点批注（无行框）落在锚点处。夹在页内。
    public static func note(_ n: TextNote, size: CGSize) -> CGPoint {
        if !n.rects.isEmpty, let p = n.pin {
            return clamp(CGPoint(x: p.x * size.width, y: p.y * size.height), size: size)
        }
        return anchored(n.anchor, boxed: !n.rects.isEmpty, size: size)
    }

    /// 图片笔记：PDF 节选（有框）落在框右上角外侧；导入（点锚）落在锚点处。
    public static func image(_ n: ImageNote, size: CGSize) -> CGPoint {
        anchored(n.anchor, boxed: n.anchor.width > 0 || n.anchor.height > 0, size: size)
    }

    /// 草稿纸图钉：锚点（页内比例）处。
    public static func point(nx: Double, ny: Double, size: CGSize) -> CGPoint {
        clamp(CGPoint(x: nx * size.width, y: ny * size.height), size: size)
    }

    /// 拖动选区批注的图钉：位移夹到图钉中心不出 `inset` 边距。
    public static func clampDrag(_ t: CGSize, center c: CGPoint, size: CGSize) -> CGSize {
        CGSize(width: min(max(t.width, inset.width - c.x), size.width - inset.width - c.x),
               height: min(max(t.height, inset.height - c.y), size.height - inset.height - c.y))
    }

    /// 回顾点：页左缘，同一处（`frac` 量化到 1/200）的第 `slot` 枚往下错开一枚高 + 2。
    public static func review(frac: Double, slot: Int, pin: CGSize, size: CGSize) -> CGPoint {
        let y = frac * size.height + CGFloat(slot) * (pin.height + 2)
        return CGPoint(x: pin.width / 2 + 4, y: min(max(y, pin.height / 2 + 2), size.height - pin.height / 2 - 2))
    }

    /// 回顾点「同一处」的分组键。
    public static func reviewSlotKey(page: Int, frac: Double) -> String { "\(page)|\(Int((frac * 200).rounded()))" }

    private static func anchored(_ a: CGRect, boxed: Bool, size: CGSize) -> CGPoint {
        let x = boxed ? a.maxX * size.width + tail.width : a.minX * size.width
        let y = boxed ? a.minY * size.height + tail.height : a.minY * size.height
        return clamp(CGPoint(x: x, y: y), size: size)
    }
}

/// 页的显示纵横比（页高 / 页宽）拿不到时的兜底：A4（P0-36：原来 1.4 与 1.4142 两套）。
public enum PageAspect {
    public static let fallback: Double = 1.4142

    /// 由显示尺寸算纵横比；宽为 0 用兜底。
    public static func of(_ size: CGSize) -> Double {
        size.width > 0 ? Double(size.height / size.width) : fallback
    }
}
