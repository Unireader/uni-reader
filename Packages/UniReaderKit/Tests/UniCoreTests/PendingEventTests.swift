import Combine
import Testing
@testable import UniCore

/// 一次性请求（`PendingEvent`，清理方案 66.3）：接收方在就当场送到，不在就存着、接上时送一次。
@MainActor
@Suite struct PendingEventTests {
    @Test func storedUntilAReceiverAttaches() {
        let e = PendingEvent<Int>()
        var got: [Int] = []
        e.send(1)
        e.send(2)   // 没人接时再发：换成新的
        let sub = e.receive { got.append($0) }
        #expect(got == [2], "接上时送一次存着的（最新那个）")
        e.send(3)
        #expect(got == [2, 3], "接着时当场送到")
        sub.cancel()
        e.send(4)
        #expect(got == [2, 3], "断开后不送")
        #expect(e.take() == 4, "断开后发的又先存着")
        #expect(e.take() == nil, "取走就没了")
    }

    @Test func clearAndReplacement() {
        let e = PendingEvent<String>()
        e.send("上一篇的")
        e.clear()
        var a: [String] = [], b: [String] = []
        let first = e.receive { a.append($0) }
        #expect(a.isEmpty, "清掉的不送")
        let second = e.receive { b.append($0) }
        first.cancel()   // 旧的接收方晚放手：不能把新的断掉
        e.send("x")
        #expect(a.isEmpty && b == ["x"], "新接上的顶替旧的")
        second.cancel()
    }
}
