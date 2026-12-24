import Foundation
import CoreGraphics
import UniStore

/// 画板笔记（`BOARD-NOTE-PLAN.md`）：工作区里一篇独立的无限白板，与 PDF、Markdown 笔记平级。
///
/// 运行时的做法：画板标签的 `DocSession` 没有 PDF，只有**一张永远开着的草稿纸**——
/// `scratchPads = [board.asPad]`、`openPadID = 画板 id`、笔迹的 `padId = 画板 id`。
/// 于是草稿纸的整条链路（本机落笔 / 擦除 / 框选 / 撤销 / 平板下行 `scratchpads`+`scratchStrokes` /
/// 平板上行 `ink`/`erase`）一行不改地复用；只有落库改写 `board_note` / `board_item`（`DocTabModel+Board`）。
///
/// 画布坐标系、笔宽、橡皮 ×800、网格步长与草稿纸是**同一份契约**（`PROTOCOL.md §4.4`）。
public struct BoardNote: Identifiable, Equatable {
    public var id: UUID = UUID()
    public var title: String = ""
    public var bg: InkColor = .paper
    public var pattern: ScratchPattern = .dots
    public var groupName: String = ""
    public var createdAt: Date = .now
    public var updatedAt: Date = .now
    /// 上次离开时的视口（原点 + 缩放，`ScratchPadNSView` 打开时用它复位、关闭/切走时存回）。
    /// `viewport.zoom <= 0` = 从没存过（新建的画板/老库补列），打开时按原来的规矩摆，别直接拿去用。
    public var viewport: ScratchViewport = ScratchViewport(origin: .zero, zoom: 0)
    public var lastOpenedAt: Date?

    /// 侧栏选中键 / 标签持久化键的前缀（与 PDF 的 docID、Markdown 的 `md:` 区分开）。
    public static let rowPrefix = "board:"

    /// 列表 / 标签上显示的名字（没起名 = 「未命名画板」）。
    public var displayName: String { title.isEmpty ? L("Untitled Board") : title }

    /// 会话里扮演的那张草稿纸：没有锚点、没有页面底图（`showPage = false`），id 就是画板 id。
    public var asPad: ScratchPad {
        ScratchPad(id: id, title: title, anchorPage: 0, anchorX: 0.5, anchorY: 0.5,
                   bg: bg, pattern: pattern, showPage: false, createdAt: createdAt, updatedAt: updatedAt)
    }

    /// 草稿纸那边改了名字 / 纸样 → 写回画板（其余字段不动）。
    public mutating func absorb(_ pad: ScratchPad) {
        title = pad.title
        bg = pad.bg
        pattern = pad.pattern
        updatedAt = pad.updatedAt
    }

    public init(
        id: UUID = UUID(),
        title: String = "",
        bg: InkColor = .paper,
        pattern: ScratchPattern = .dots,
        groupName: String = "",
        createdAt: Date = .now,
        updatedAt: Date = .now,
        viewport: ScratchViewport = ScratchViewport(origin: .zero, zoom: 0),
        lastOpenedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.bg = bg
        self.pattern = pattern
        self.groupName = groupName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.viewport = viewport
        self.lastOpenedAt = lastOpenedAt
    }
}

/// 画板上的一张图（`board_item` kind=2）。图片本体沿用图片笔记那套 `Images/<sha>.<ext>` + `image` 表。
/// `rect` = 画布坐标（逻辑点，左上原点）；层序在笔迹之下（笔迹永远能写在图上）。
public struct BoardImage: Identifiable, Equatable {
    public var id: UUID = UUID()
    public var image: String            // sha256
    public var rect: CGRect
    public var caption: String = ""
    /// 原文件名（纯展示；剪贴板来的为空串）。
    public var sourceName: String = ""
    public var createdAt: Date = .now
    public var updatedAt: Date = .now

    /// `board_item.kind`。
    static let itemKind = BoardItemKind.image
    /// 新加进来的图默认最长边（画布点）：大图不至于一贴进来就铺满好几屏。
    static let defaultMaxSide: CGFloat = 400

    public init(
        id: UUID = UUID(),
        image: String,
        rect: CGRect,
        caption: String = "",
        sourceName: String = "",
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.image = image
        self.rect = rect
        self.caption = caption
        self.sourceName = sourceName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - 分页模式（v17，`BOARD-NOTE-PLAN.md §9`）

/// 分页画板的背景模板（**三端契约**，线上 u8：只许尾部追加，未知值按空白画）。几何见 `BoardTemplateGeometry`。
public enum BoardTemplate: String, CaseIterable, Codable {
    case blank, lined, grid, dots, cornell, twoColumn

    public var code: UInt8 { UInt8(Self.allCases.firstIndex(of: self) ?? 0) }
    public init(code: Int) { self = code >= 0 && code < Self.allCases.count ? Self.allCases[code] : .blank }
    public init(raw: String) { self = BoardTemplate(rawValue: raw) ?? .blank }

    public var label: String {
        switch self {
        case .blank: return L("Blank")
        case .lined: return L("Lined")
        case .grid: return L("Square Grid")   // 不用草稿纸底纹那个「Grid」（中文译作「小格」），分页模板统一叫「方格」
        case .dots: return L("Dots")
        case .cornell: return L("Cornell")
        case .twoColumn: return L("Two Columns")
        }
    }
}

/// 分页画板的一页。尺寸整本统一（`BoardLayout.size` 取第一页的，改尺寸时每页一起改）。
public struct BoardPage: Identifiable, Equatable {
    public var id: UUID = UUID()
    public var sortKey: Double
    public var width: Double
    public var height: Double
    public var template: BoardTemplate = .blank
    public var createdAt: Date = .now
    public var updatedAt: Date = .now

    public init(
        id: UUID = UUID(),
        sortKey: Double,
        width: Double,
        height: Double,
        template: BoardTemplate = .blank,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.sortKey = sortKey
        self.width = width
        self.height = height
        self.template = template
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 页面尺寸预设（画布点，竖版；横版宽高对调）。「当前屏幕」由调用方现取。
public enum BoardPageSize: String, CaseIterable {
    case a4, a5, letter, screen

    public var label: String {
        switch self {
        case .a4: return "A4"
        case .a5: return "A5"
        case .letter: return "Letter"
        case .screen: return L("Current Screen")
        }
    }
    /// 竖版尺寸；`screen` 需要调用方传进屏幕逻辑尺寸。
    public func portrait(screen: CGSize) -> CGSize {
        switch self {
        case .a4: return CGSize(width: 595, height: 842)
        case .a5: return CGSize(width: 420, height: 595)
        case .letter: return CGSize(width: 612, height: 792)
        case .screen:
            let w = max(1, min(screen.width, screen.height)), h = max(1, max(screen.width, screen.height))
            return CGSize(width: w.rounded(), height: h.rounded())
        }
    }
}

/// 分页布局契约（`BOARD-NOTE-PLAN.md §9.2`，三端一致）：页竖排、水平居中于 x = 0，
/// 第 i 页 = `(-W/2, i × (H + gap), W, H)`。运行时 / 线上用画布坐标，落库是页内坐标。
public struct BoardLayout: Equatable {
    public static let gap: Double = 24
    public var width: Double
    public var height: Double
    public var count: Int

    public init(pages: [BoardPage]) {
        width = pages.first?.width ?? 595
        height = pages.first?.height ?? 842
        count = pages.count
    }
    public init(width: Double, height: Double, count: Int) {
        self.width = width; self.height = height; self.count = count
    }

    public var stride: Double { height + Self.gap }
    public func origin(_ i: Int) -> CGPoint { CGPoint(x: -width / 2, y: Double(i) * stride) }
    public func rect(_ i: Int) -> CGRect { CGRect(origin: origin(i), size: CGSize(width: width, height: height)) }
    /// 全部页的包围盒（没有页 → nil）。
    public var bounds: CGRect? {
        count > 0 ? CGRect(x: -width / 2, y: 0, width: width, height: Double(count) * stride - Self.gap) : nil
    }
    /// 画布 y 落在哪一页：页间空隙归上面那页，首页之上 / 末页之下夹到首 / 末页。
    /// 一条笔迹归哪一页：按第一个点（`BOARD-NOTE-PLAN.md §9.1`）。画布、落库、MCP 出图同一条规则（清理方案 T8 / MS B16，原来两份）。
    public func pageIndex(of st: InkStroke) -> Int { index(forY: st.points.first?.dy ?? 0) }
    /// 一张图片归哪一页：按左上角。
    public func pageIndex(of im: BoardImage) -> Int { index(forY: Double(im.rect.minY)) }

    /// 视口夹在页范围内：页比视口窄时水平居中，窄屏上可以左右挪；竖向上下各留一段边距。
    /// `top` = 页顶上方多留多少屏幕点（工具条盖住的那一段）；`margin` = 其余三边。
    public func clamp(_ v: ScratchViewport, viewport size: CGSize, top: CGFloat, margin: CGFloat = 24) -> ScratchViewport {
        guard let pb = bounds else { return v }
        var out = v
        let z = max(v.zoom, 0.0001), visW = size.width / z, visH = size.height / z, m = margin / z
        if pb.width + 2 * m <= visW {
            out.origin.x = pb.midX - visW / 2
        } else {
            out.origin.x = min(max(v.origin.x, pb.minX - m), pb.maxX + m - visW)
        }
        let minY = pb.minY - top / z, maxY = max(minY, pb.maxY + m * 2 - visH)
        out.origin.y = min(max(v.origin.y, minY), maxY)
        return out
    }

    /// 第 i 页页顶、按页宽适配（缩放上限 2，页再窄也不放太大）。
    public func pageTop(_ i: Int, viewport size: CGSize, top: CGFloat, margin: CGFloat = 24) -> ScratchViewport {
        let z = min(max((size.width - 2 * margin) / CGFloat(width), ScratchViewport.zoomMin), 2)
        let r = rect(min(max(0, i), max(0, count - 1)))
        return clamp(ScratchViewport(origin: CGPoint(x: r.midX - size.width / (2 * z), y: r.minY - top / z), zoom: z),
                     viewport: size, top: top, margin: margin)
    }

    public func index(forY y: Double) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, Int((y / stride).rounded(.down))), count - 1)
    }

    // MARK: 同步位置（`BOARD-NOTE-PLAN.md §12`，与平板滚动同步）

    /// 同步位置 = 锚线（视图顶往下 `anchorLine` 屏幕点，安卓 `ScratchCanvas.PAGED_TOP` 同口径）落在画布的 y，
    /// 折成「第几页 + 在这一页（页高 + 页缝）里的比例」，页与页之间连续。页号夹在 `[0, count-1]`，
    /// 夹过的部分留在比例里（首页之上为负、末页之下超过 1），往返不丢。没有页或缩放 ≤ 0 → nil。
    public func anchor(viewportY: Double, zoom: Double, anchorLine: Double) -> (page: Int, frac: Double)? {
        guard count > 0, zoom > 0 else { return nil }
        let p = (viewportY + anchorLine / zoom) / stride
        let page = min(max(Int(p.rounded(.down)), 0), count - 1)
        return (page, p - Double(page))
    }

    /// `anchor(viewportY:…)` 的逆：要让同步位置 `position`（页号 + 比例，连续值）落在锚线上，视口顶该在画布哪个 y。
    public func viewportY(position: Double, zoom: Double, anchorLine: Double) -> Double {
        position * stride - anchorLine / max(zoom, 0.0001)
    }

    public func viewportY(page: Int, frac: Double, zoom: Double, anchorLine: Double) -> Double {
        viewportY(position: Double(page) + frac, zoom: zoom, anchorLine: anchorLine)
    }
}

/// 背景模板的几何（**三端契约**，`BOARD-NOTE-PLAN.md §9.3`）：全部是页内画布点、与页面大小无关的固定间距。
/// 渲染方只管把这些线段 / 点映到屏幕（线宽细 1、粗 1.5 画布点随缩放；颜色由纸色明度推，细 α0.14、粗 α0.30）。
public enum BoardTemplateGeometry {
    public typealias Seg = (CGPoint, CGPoint)
    public struct Shape { public var thin: [Seg] = []; public var bold: [Seg] = []; public var dots: [CGPoint] = [] }
    public static let lineGap: Double = 28, gridStep: Double = 20, dotSize: Double = 2

    public static func shape(_ t: BoardTemplate, width w: Double, height h: Double) -> Shape {
        var s = Shape()
        func hLines(from y0: Double, to y1: Double, x0: Double, x1: Double) {
            var y = y0
            while y <= y1 + 0.001 { s.thin.append((CGPoint(x: x0, y: y), CGPoint(x: x1, y: y))); y += lineGap }
        }
        switch t {
        case .blank:
            break
        case .lined:
            hLines(from: 72, to: h - 36, x0: 36, x1: w - 36)
        case .grid:
            var x = gridStep
            while x < w - 0.001 { s.thin.append((CGPoint(x: x, y: 0), CGPoint(x: x, y: h))); x += gridStep }
            var y = gridStep
            while y < h - 0.001 { s.thin.append((CGPoint(x: 0, y: y), CGPoint(x: w, y: y))); y += gridStep }
        case .dots:
            var y = gridStep
            while y < h - 0.001 {
                var x = gridStep
                while x < w - 0.001 { s.dots.append(CGPoint(x: x, y: y)); x += gridStep }
                y += gridStep
            }
        case .cornell:
            let y1 = (h * 0.12).rounded(), y2 = (h * 0.80).rounded(), cx = (w * 0.30).rounded()
            s.bold.append((CGPoint(x: 0, y: y1), CGPoint(x: w, y: y1)))
            s.bold.append((CGPoint(x: 0, y: y2), CGPoint(x: w, y: y2)))
            s.bold.append((CGPoint(x: cx, y: y1), CGPoint(x: cx, y: y2)))
            hLines(from: y1 + lineGap, to: y2 - 8, x0: 0, x1: w)
        case .twoColumn:
            let mid = (w / 2).rounded()
            s.bold.append((CGPoint(x: mid, y: 48), CGPoint(x: mid, y: h - 48)))
            hLines(from: 72, to: h - 36, x0: 36, x1: mid - 12)
            hLines(from: 72, to: h - 36, x0: mid + 12, x1: w - 36)
        }
        return s
    }
}

extension BoardPage {
    public init?(row: LibBoardPage) {
        guard let id = UUID(uuidString: row.id) else { return nil }
        self.init(id: id, sortKey: row.sortKey, width: row.width, height: row.height,
                  template: BoardTemplate(raw: row.template), createdAt: row.createdAt, updatedAt: row.updatedAt)
    }
    public func toRow(boardId: String) -> LibBoardPage {
        LibBoardPage(id: id.uuidString, boardId: boardId, sortKey: sortKey, width: width, height: height,
                     template: template.rawValue, createdAt: createdAt, updatedAt: updatedAt)
    }
}

// MARK: - 持久化

extension BoardNote {
    /// 库里那行的 id 不是合法 UUID → nil（调用方跳过并记日志）。别拿新 UUID 顶上（理由同 `ScratchPad.init(row:)`，清理方案 P0-18）。
    public init?(row: LibBoard) {
        guard let id = UUID(uuidString: row.id) else { return nil }
        self.init(id: id, title: row.title,
                  bg: InkColor.parse(row.bg), pattern: ScratchPattern(rawValue: row.pattern) ?? .dots,
                  groupName: row.groupName, createdAt: row.createdAt, updatedAt: row.updatedAt,
                  viewport: ScratchViewport(origin: CGPoint(x: row.viewportX, y: row.viewportY),
                                            zoom: row.viewportZoom),
                  lastOpenedAt: row.lastOpenedAt)
    }

    public var row: LibBoard {
        LibBoard(id: id.uuidString, title: title, bg: bg.cssRGBA, pattern: pattern.rawValue,
                 groupName: groupName, createdAt: createdAt, updatedAt: updatedAt,
                 viewportX: Double(viewport.origin.x), viewportY: Double(viewport.origin.y),
                 viewportZoom: Double(viewport.zoom), lastOpenedAt: lastOpenedAt)
    }
}

/// 图片条目 payload 的 JSON 形态（键名是跨端契约，`BOARD-NOTE-PLAN.md §2.3`）。
private struct BoardImagePayload: Codable {
    public var image: String
    public var caption: String?
    public var source: Src?
    /// 分页画板（v17）：所属页 id，此时 x/y/w/h 是页内坐标。
    public var page: String?
    public struct Src: Codable {
        public var kind: String         // 目前只有 "file"
        public var name: String?
    }
}

extension BoardImage {
    /// `page` 非 nil = 分页画板：写页 id，矩形换成页内坐标（`BOARD-NOTE-PLAN.md §9.1`）。
    public func toItem(boardId: String, page: (id: UUID, origin: CGPoint)? = nil) -> LibBoardItem? {
        let p = BoardImagePayload(image: image, caption: caption, source: .init(kind: "file", name: sourceName),
                                  page: page?.id.uuidString)
        guard let data = try? JSONEncoder().encode(p) else { return nil }
        let r = page.map { rect.offsetBy(dx: -$0.origin.x, dy: -$0.origin.y) } ?? rect
        return LibBoardItem(id: id.uuidString, boardId: boardId, kind: Self.itemKind, rect: r,
                            payload: data, createdAt: createdAt, updatedAt: updatedAt)
    }

    /// `origin` = 分页画板上「页 id → 该页左上角」；带 `page` 而那页不在（孤儿）→ nil。
    public init?(item: LibBoardItem, origin: (String) -> CGPoint? = { _ in nil }) {
        guard item.kind == Self.itemKind, let uuid = UUID(uuidString: item.id),
              let p = try? JSONDecoder().decode(BoardImagePayload.self, from: item.payload),
              !p.image.isEmpty else { return nil }
        var r = item.rect
        if let pg = p.page {
            guard let o = origin(pg.uppercased()) else { return nil }
            r = r.offsetBy(dx: o.x, dy: o.y)
        }
        self.init(id: uuid, image: p.image, rect: r, caption: p.caption ?? "",
                  sourceName: p.source?.name ?? "", createdAt: item.createdAt, updatedAt: item.updatedAt)
    }

    /// 按图片像素尺寸定一个默认显示矩形：最长边不超过 `defaultMaxSide`，中心落在 `center`。
    public static func placed(width: Int, height: Int, center: CGPoint) -> CGRect {
        let w = CGFloat(max(width, 1)), h = CGFloat(max(height, 1))
        let s = min(1, defaultMaxSide / max(w, h))
        let sz = CGSize(width: w * s, height: h * s)
        return CGRect(x: center.x - sz.width / 2, y: center.y - sz.height / 2, width: sz.width, height: sz.height)
    }
}

extension ScratchBounds {
    /// 画板的内容包围盒 = 笔迹 ∪ 图片（软边界 / 适应内容 / minimap 共用）。
    public static func contentBounds(_ strokes: [InkStroke], images: [BoardImage]) -> CGRect? {
        var r = contentBounds(strokes)
        for im in images { r = r.map { $0.union(im.rect) } ?? im.rect }
        return r
    }
}
