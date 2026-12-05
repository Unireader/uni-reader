import CoreGraphics
import Foundation
import Testing
@testable import UniCore

/// 浮窗卡片的尺寸与摆位（清理方案 P0-15）：显示时按容器夹取、不改用户选的；摆位恒 ≤ 0；尺寸不小于最小尺寸。
@Suite struct FloatingCardGeometryTests {
    private let g = FloatingCardGeometry(size: CGSize(width: 300, height: 360), offset: CGSize(width: -40, height: -20),
                                         minSize: CGSize(width: 220, height: 180))

    @Test func shrinkingThenRestoringTheContainerShowsWhatTheUserChose() {
        let roomy = CGSize(width: 1000, height: 800)
        #expect(g.shown(in: roomy).size == g.size && g.shown(in: roomy).offset == g.offset, "放得下：原样显示")
        let small = g.shown(in: CGSize(width: 260, height: 240))
        #expect(small.size == CGSize(width: 236, height: 216), "小容器里夹小")
        #expect(g.shown(in: roomy).size == g.size && g.shown(in: roomy).offset == g.offset, "容器恢复：还是用户选的（值类型，夹取不改它）")
    }

    @Test func offsetNeverPositiveAndSizeNeverBelowMinimum() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let c = CGSize(width: CGFloat.random(in: 0...1600, using: &rng), height: CGFloat.random(in: 0...1200, using: &rng))
            let want = FloatingCardGeometry(size: CGSize(width: .random(in: 0...2000, using: &rng), height: .random(in: 0...2000, using: &rng)),
                                            offset: CGSize(width: .random(in: -2000...2000, using: &rng), height: .random(in: -2000...2000, using: &rng)),
                                            minSize: g.minSize)
            let s = want.shown(in: c)
            #expect(s.offset.width <= 0 && s.offset.height <= 0, "摆位恒 ≤ 0（\(c)）")
            #expect(s.size.width >= g.minSize.width && s.size.height >= g.minSize.height, "不小于最小尺寸（\(c)）")
            if c.width >= g.minSize.width + 24, c.height >= g.minSize.height + 24 {
                let f = FloatingCardGeometry.frame(size: s.size, offset: s.offset, in: c)
                #expect(f.minX >= 0 && f.minY >= 0 && f.maxX <= c.width && f.maxY <= c.height, "放得下最小尺寸时整张在容器里（\(c) → \(f)）")
            }
        }
    }

    @Test func frameKeepsTheBottomRightCornerWhenTheSizeChanges() {
        let c = CGSize(width: 1000, height: 800)
        let a = FloatingCardGeometry.frame(size: CGSize(width: 300, height: 360), offset: CGSize(width: -40, height: -20), in: c)
        let b = FloatingCardGeometry.frame(size: CGSize(width: 400, height: 420), offset: CGSize(width: -40, height: -20), in: c)
        #expect(a.maxX == b.maxX && a.maxY == b.maxY, "改尺寸右下角不动")
        #expect(a.maxX == c.width - FloatingCardGeometry.margin - 40)
    }
}
