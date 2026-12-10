import Testing
@testable import UniCore

/// 页图出多宽与迟到守门（清理方案第 78 项 / T15）。
@Suite struct PageSlotRulesTests {
    @Test func widthPolicies() {
        let exact = PageWidthPolicy.exact(min: 200, cap: 2800)
        #expect(exact.width(for: 1234.4) == 1234 && exact.width(for: 50) == 200 && exact.width(for: 9000) == 2800)
        let steps = PageWidthPolicy.steps(PageWidthPolicy.ladder)
        #expect(steps.width(for: 0) == 480, "最低一档")
        #expect(steps.width(for: 1080) == 1080 && steps.width(for: 1081) == 1440, "往上取到第一档")
        #expect(steps.width(for: 5000) == 2880, "超过最高档用最高档")
    }

    @Test func lateResults() {
        let cur = RenderKey.base(doc: "d", page: 3, pixelWidth: 1400, night: true)
        #expect(PageSlotRule.accept(done: cur, current: cur, pageEmpty: false), "眼下要的那一版：写")
        let older = RenderKey.base(doc: "d", page: 3, pixelWidth: 1200, night: true)
        #expect(!PageSlotRule.accept(done: older, current: cur, pageEmpty: false), "宽度变了、这页已有图：不写")
        #expect(PageSlotRule.accept(done: older, current: cur, pageEmpty: true), "宽度变了、这页空着：先顶上")
        #expect(!PageSlotRule.accept(done: older.flippedNight, current: cur, pageEmpty: true), "颜色不对：空着也不顶")
        #expect(!PageSlotRule.accept(done: RenderKey.base(doc: "d", page: 3, pixelWidth: 1200, night: true, enhance: "ab"),
                                     current: cur, pageEmpty: true), "增强参数不对：不顶")
        #expect(!PageSlotRule.accept(done: cur, current: nil, pageEmpty: true), "眼下不要这一页了：不写")
        #expect(!PageSlotRule.accept(done: RenderKey.base(doc: "d", page: 4, pixelWidth: 1400, night: true), current: cur, pageEmpty: true), "别的页的图不顶")
    }
}
