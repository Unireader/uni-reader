import Foundation
import QuartzCore
import Testing
@testable import UniCore

/// ScrollFollower（tick 驱动）回归：验证核心性质不回退（红线⑦：滚动跟随只跟随不预测）：
///   · 零过冲：输出永不超过已到达的最大目标（单调递增流）
///   · 零反转：输出单调不减（容差 1e-6）
///   · 收敛：流停止后停机，末值 = 终点
/// 两种路径：本地低通（senderT=0）与时间戳插值（senderT>0，WiFi 成批投递）。按真实时间跑（约 3 秒一种）。
/// （由 `spike/follower-step-test.swift` 迁来，2026-12-05，清理方案 §2.4；原来要用 sed 从 `DocSession.swift` 截 `ScrollAnchor`，
///  现在它单独成文件在 `UniCore`。）
@Suite struct FollowerStepTests {
    private struct Outcome { var overshoot: Double; var reversals: Int; var lastValue: Double; var target: Double; var stopped: Bool }

    private func run(interp: Bool) -> Outcome {
        let f = ScrollFollower()
        f.pageCount = 10
        f.interpEnabled = interp

        // 合成锚点流：0 → 3.0，步进 0.05 页/样本（采样 16ms），WiFi 成批：每 5 个一批、批间 90ms。
        struct Feed { var at: CFTimeInterval; var pos: Double; var senderT: Double }
        var feeds: [Feed] = []
        var seq = 0
        let t0 = CACurrentMediaTime()
        var sendT = 0.0
        var pos = 0.0
        var deliver = 0.10
        while pos < 3.0 {
            for _ in 0..<5 where pos < 3.0 {
                pos += 0.05
                sendT += 0.016
                feeds.append(Feed(at: deliver, pos: pos, senderT: interp ? sendT * 1000 : 0))
            }
            deliver += 0.090
        }
        let finalTarget = feeds.last!.pos

        var out: [Double] = []
        var fi = 0
        var stopped = false
        let endBy = feeds.last!.at + 1.5
        while CACurrentMediaTime() - t0 < endBy {
            let now = CACurrentMediaTime()
            while fi < feeds.count, now - t0 >= feeds[fi].at {
                seq += 1
                f.apply(ScrollAnchor(page: Int(feeds[fi].pos), frac: feeds[fi].pos - Double(Int(feeds[fi].pos)),
                                     seq: seq, origin: interp ? "pad" : "sim", senderT: feeds[fi].senderT))
                fi += 1
            }
            if let v = f.step(now: CACurrentMediaTime()) {
                out.append(v)
                if !f.isActive && !stopped { stopped = true }
            } else if fi >= feeds.count, !stopped, !f.isActive {
                stopped = true
            }
            usleep(8000)   // ~125Hz
        }

        var overshoot = 0.0, reversals = 0, maxTargetSeen = 0.0
        var prev = out.first ?? 0
        // 逐输出检查（近似：目标已到达值 = 当时已投喂的最大 pos；这里用全程最大做保守过冲检查）
        for v in out {
            maxTargetSeen = max(maxTargetSeen, v)
            if v < prev - 1e-6 { reversals += 1 }
            prev = v
        }
        overshoot = max(0, maxTargetSeen - finalTarget)

        return Outcome(overshoot: overshoot, reversals: reversals, lastValue: out.last ?? -1, target: finalTarget, stopped: stopped)
    }

    @Test(arguments: [false, true]) func followsWithoutOvershootOrReversal(interp: Bool) {
        let r = run(interp: interp)
        #expect(r.overshoot == 0, "不过冲")
        #expect(r.reversals == 0, "不反转")
        #expect(abs(r.lastValue - r.target) < 0.001, "收敛到终点（末值 \(r.lastValue)，目标 \(r.target)）")
        #expect(r.stopped, "流停了之后停机")
    }

    /// 跟到位后只通知一次，通知时抑制已经解除（阅读区据此补「当前页」）；中途复位的不通知。
    /// 每一步的时刻自己给，不按真实时间跑：和别的测试抢主线程时，半秒里可能一步都轮不到（2026-12-25 GitHub 上就这样没过）。
    @MainActor @Test func settledOnceAfterSuppressionEnds() async throws {
        let f = ScrollFollower()
        f.pageCount = 10
        var calls: [Bool] = []
        f.onSettled = { [unowned f] in calls.append(f.isSuppressing) }
        func steps(_ n: Int) {
            let t0 = CACurrentMediaTime()
            for i in 1...n where f.isActive { _ = f.step(now: t0 + Double(i) / 120) }
        }
        /// 比「停下后 0.1 秒通知」晚的一刻：该来的都来过了。
        func later() async {
            await withCheckedContinuation { c in DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { c.resume() } }
        }
        f.apply(ScrollAnchor(page: 5, frac: 0.5, seq: 1, origin: "pad"))
        steps(240)
        #expect(!f.isActive, "跟到位就停")
        #expect(f.isSuppressing && calls.isEmpty, "停下的当下还没通知")
        await later()
        #expect(calls == [false], "通知一次，那时抑制已经解除")

        f.apply(ScrollAnchor(page: 2, frac: 0, seq: 2, origin: "pad"))
        steps(5)
        #expect(f.isActive, "还在跟")
        f.reset()
        await later()
        #expect(calls.count == 1, "中途复位的不通知")
    }
}
