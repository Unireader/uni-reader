import CoreGraphics
import Testing
@testable import UniCore

/// 阅读区出图 / 实化 / 居中的纯规则（清理方案第 78 项 / T15：RD F3 贴片复用与量化、F4 实化范围、F5 出图优先级、F9 窄内容居中）。
@Suite struct ReaderGeometryTests {
    @Test func renderOrder() {
        #expect(RenderOrder.centerOut(center: 5, bounds: 3...8) == [5, 4, 6, 3, 7, 8], "由近及远、同距离先上后下")
        #expect(RenderOrder.centerOut(center: 20, bounds: 3...6) == [6, 5, 4, 3], "中心在范围外：先夹进来（2026-07-27 白屏）")
        #expect(RenderOrder.centerOut(center: -4, bounds: 0...2) == [0, 1, 2])
        for b in [0...0, 2...9, 10...40] { #expect(Set(RenderOrder.centerOut(center: 7, bounds: b)) == Set(b), "数量等于范围大小、一页不漏") }
    }

    @Test func realizeRange() {
        #expect(RealizeRange.next(visible: 10...14, current: 3...9, zooming: false) == 10...14, "不在缩放：跟视口")
        #expect(RealizeRange.next(visible: 10...14, current: 8...12, zooming: true) == 8...14, "缩放中只扩不缩")
        #expect(RealizeRange.next(visible: 10...14, current: 0...5, zooming: true) == 10...14, "合并后超过视口那段 + 8 页：不合并")
        #expect(RealizeRange.next(visible: 10...14, current: 2...14, zooming: true) == 2...14, "恰好 + 8 页还合并")
        #expect(RealizeRange.keep(visible: 1...4, active: true) == 0...6, "前台：前后各多留 2 页、不小于 0")
        #expect(RealizeRange.keep(visible: 5...6, active: false) == 5...6, "后台窗口不留余量")
    }

    @Test func tilePlan() throws {
        let page = CGRect(x: 0, y: 0, width: 1000, height: 1400)
        let vis = CGRect(x: 300, y: 500, width: 200, height: 140)
        let n = try #require(TilePlanner.plan(visible: vis, page: page))
        // 外扩 15% 后往外量化到 1/64：每条边都在外扩后的边之外（或正好）
        let r = vis.insetBy(dx: -30, dy: -21)
        #expect(n.minX * 1000 <= r.minX && n.maxX * 1000 >= r.maxX && n.minY * 1400 <= r.minY && n.maxY * 1400 >= r.maxY, "往外取整，外扩没被吃掉")
        for v in [n.minX, n.minY, n.maxX, n.maxY] { #expect(abs(v * 64 - (v * 64).rounded()) < 1e-9, "量化到 1/64") }
        let edge = try #require(TilePlanner.plan(visible: CGRect(x: 900, y: 1300, width: 200, height: 200), page: page))
        #expect(edge.maxX <= 1 && edge.maxY <= 1, "夹在 0…1")
        #expect(TilePlanner.plan(visible: CGRect(x: 2000, y: 0, width: 100, height: 100), page: page) == nil, "视口与页不相交：不出")
    }

    @Test func tileReuse() throws {
        let page = CGRect(x: 0, y: 0, width: 1000, height: 1400)
        let vis = CGRect(x: 300, y: 500, width: 200, height: 140)
        let n = try #require(TilePlanner.plan(visible: vis, page: page))
        let px = Int((n.width * 3000).rounded())
        #expect(TilePlanner.canReuse(existing: n, existingPixelWidth: px, visible: vis.offsetBy(dx: 15, dy: 10), page: page, pagePixelWidth: 3000),
                "小幅平移、视口外扩 5% 仍在旧贴片里：接着用")
        #expect(!TilePlanner.canReuse(existing: n, existingPixelWidth: px, visible: vis.offsetBy(dx: 120, dy: 0), page: page, pagePixelWidth: 3000),
                "移出旧贴片：重出")
        #expect(TilePlanner.canReuse(existing: n, existingPixelWidth: px + 2, visible: vis, page: page, pagePixelWidth: 3000), "像素宽差 2 以内：接着用")
        #expect(!TilePlanner.canReuse(existing: n, existingPixelWidth: px + 3, visible: vis, page: page, pagePixelWidth: 3000), "像素宽差超过 2（缩放变了）：重出")
    }

    @Test func centerNarrow() {
        #expect(CenterNarrow.originX(boundsWidth: 1000, insetLeft: 0, insetRight: 0, docMinX: 0, docWidth: 600) == -200, "窄内容居中")
        #expect(CenterNarrow.originX(boundsWidth: 1000, insetLeft: 100, insetRight: 0, docMinX: 0, docWidth: 600) == -250, "扣掉左右内边距（文档坐标，不再除倍率）")
        #expect(CenterNarrow.originX(boundsWidth: 1000, insetLeft: 0, insetRight: 0, docMinX: 0, docWidth: 1200) == nil, "够宽：不管")
    }
}
