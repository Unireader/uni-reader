import CoreGraphics
import Testing
@testable import UniCore

/// 页宽用的可用宽（清理方案第 78 项 / T15，RD F10）：按外框算，扣内边距、常驻滚动条那一列和半点余量，不小于 0。
@Suite struct FitWidthTests {
    @Test func availableWidth() {
        #expect(FitWidth.available(frameWidth: 800, legacyScroller: 0) == 799.5, "覆盖式滚动条不占位，只留半点")
        #expect(FitWidth.available(frameWidth: 800, legacyScroller: 15) == 784.5, "常驻滚动条占一列")
        #expect(FitWidth.available(frameWidth: 800, insetLeft: 10, insetRight: 20, legacyScroller: 15) == 754.5, "扣左右内边距")
        #expect(FitWidth.available(frameWidth: 10, insetLeft: 20, legacyScroller: 15) == 0, "不小于 0")
    }
}
