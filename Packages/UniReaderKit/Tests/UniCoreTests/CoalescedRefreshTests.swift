import Foundation
import Testing
@testable import UniCore

/// 同一拍合并刷新（`CoalescedRefresh`，清理方案 66.4）。
@MainActor
@Suite struct CoalescedRefreshTests {
    @Test func manyRequestsInOneTurnRefreshOnceNextTurn() async {
        var count = 0
        let r = CoalescedRefresh { count += 1 }
        r.request(); r.request(); r.request()
        #expect(count == 0 && r.isPending, "当场不刷，排上了")
        await Task.yield()
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        #expect(count == 1 && !r.isPending, "下一拍只刷一次")
        r.request()
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        #expect(count == 2, "刷完再要求：再刷一次")
    }
}
