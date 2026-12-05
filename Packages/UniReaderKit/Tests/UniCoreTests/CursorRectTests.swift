import Foundation
import Testing
@testable import UniCore

/// 交给 `addCursorRect` 的矩形先过 `CursorRect.usable`（清理方案 P0-8）：`insetBy` 把窄矩形变成 `CGRect.null`（原点无穷大），
/// 视图还没尺寸时换算出 NaN，AppKit 收到就抛异常、整个 App 退出（PITFALLS「光标区域」，2026-11-14 崩溃）。
@Suite struct CursorRectTests {
    @Test func aNormalRectPasses() {
        let r = CGRect(x: 4, y: 4, width: 120, height: 30)
        #expect(CursorRect.usable(r) == r)
        let leftOfOrigin = CGRect(x: -8, y: 0, width: 10, height: 10)   // 原点在视图外也是合法矩形（角上的抓手）
        #expect(CursorRect.usable(leftOfOrigin) == leftOfOrigin)
    }

    @Test func insetOfANarrowRectIsDropped() {
        let narrow = CGRect(x: 0, y: 0, width: 10, height: 40).insetBy(dx: 6, dy: 6)   // 宽 < 2 × 6
        #expect(narrow.isNull, "前提：insetBy 得到 .null")
        #expect(CursorRect.usable(narrow) == nil)
    }

    @Test func nullInfiniteAndEmptyAreDropped() {
        #expect(CursorRect.usable(.null) == nil)
        #expect(CursorRect.usable(.infinite) == nil)
        #expect(CursorRect.usable(.zero) == nil)
        #expect(CursorRect.usable(CGRect(x: 10, y: 10, width: 0, height: 20)) == nil, "零宽")
        #expect(CursorRect.usable(CGRect(x: 10, y: 10, width: 20, height: 0)) == nil, "零高")
    }

    @Test func nonFiniteNumbersAreDropped() {
        #expect(CursorRect.usable(CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)) == nil)
        #expect(CursorRect.usable(CGRect(x: 0, y: 0, width: CGFloat.nan, height: 10)) == nil)
        #expect(CursorRect.usable(CGRect(x: 0, y: CGFloat.infinity, width: 10, height: 10)) == nil)
        #expect(CursorRect.usable(CGRect(x: 0, y: 0, width: 10, height: CGFloat.infinity)) == nil)
    }
}
