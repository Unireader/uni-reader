import Foundation
import Testing
@testable import UniCore

/// 「一次只跑一趟、跑的时候来的请求合成一次」（清理方案 P0-2：离线副本自动推送原来每个侧栏各跑一份）。
@MainActor
@Suite struct CoalescingRunnerTests {
    /// 记录跑了几趟、最多同时几趟。
    final class Recorder {
        var runs: [String] = []
        var active = 0, maxActive = 0
        func job(_ name: String) -> @MainActor () async -> Void {
            { [self] in
                active += 1; maxActive = max(maxActive, active)
                try? await Task.sleep(nanoseconds: 30_000_000)
                runs.append(name)
                active -= 1
            }
        }
    }

    @Test func requestsWhileRunningMergeIntoOneMoreRun() async {
        let runner = CoalescingRunner(), rec = Recorder()
        runner.request(rec.job("第一次"))
        runner.request(rec.job("第二次"))
        runner.request(rec.job("第三次"))
        runner.request(rec.job("第四次"))
        await runner.idle()
        #expect(rec.runs == ["第一次", "第四次"], "跑着的时候来的三次合成一趟，用最后那次的活")
        #expect(rec.maxActive == 1, "从不同时跑两趟")
        #expect(!runner.isRunning)
    }

    @Test func anIdleRequestRunsOnce() async {
        let runner = CoalescingRunner(), rec = Recorder()
        runner.request(rec.job("一"))
        await runner.idle()
        runner.request(rec.job("二"))
        await runner.idle()
        #expect(rec.runs == ["一", "二"])
    }

    @Test func cancelDropsThePendingRun() async {
        let runner = CoalescingRunner(), rec = Recorder()
        runner.request(rec.job("跑着的"))
        runner.request(rec.job("记下的"))
        runner.cancel()
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(!rec.runs.contains("记下的"), "取消后记下的那趟不再跑")
        #expect(!runner.isRunning)
    }
}
