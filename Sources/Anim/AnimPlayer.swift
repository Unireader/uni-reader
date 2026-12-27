import CoreGraphics
import Foundation
import QuartzCore
import UniAnim

/// ```anim 演示块的播放：走到第几步、补间、自动播放、每一步的画面。两端的视图（Mac / iOS 各一个 `AnimBlockView`）只管
/// 按钮、点按和显示刷新，状态都在这里。
@MainActor
final class AnimPlayer {
    /// 自动播放时每一步停多久（秒，不含补间）。
    static let hold: Double = 1.4

    let run: AnimRun
    private(set) var metrics: AnimBlockMetrics?
    private var frames: [Int: AnimFrame] = [:]
    private(set) var step = 0
    /// 正在补间：从 `fromStep` 到 `step`，开始时刻。
    private var fromStep: Int?
    private var transitionStart: CFTimeInterval = 0
    private(set) var playing = false
    private var holdUntil: CFTimeInterval = 0

    /// 画面要重画。
    var onRedraw: () -> Void = {}
    /// 步数、播放状态变了：按钮、进度跟着变。
    var onState: () -> Void = {}
    /// 要 / 不要逐帧刷新（刷新时调 `advance`）。
    var onTicking: (Bool) -> Void = { _ in }

    init(source: String) { run = AnimEngine.run(source) }

    var lastStep: Int { max(run.stepCount - 1, 0) }

    func setWidth(_ width: CGFloat) {
        guard metrics?.layout.width != width else { return }
        metrics = width > 0 ? AnimBlockMetrics(run: run, width: width) : nil
        frames.removeAll()
    }

    /// 在当前的（翻转的）绘图上下文里画眼下这一刻。
    func draw(palette: AnimPalette) {
        guard let metrics else { return }
        let target = frame(at: step)
        if let from = fromStep {
            let t = AnimPainter.ease((CACurrentMediaTime() - transitionStart) / AnimPainter.transition)
            AnimPainter.draw(frame(at: from), target, t: t, palette: palette)
        } else {
            AnimPainter.draw(target, nil, t: 0, palette: palette)
        }
        metrics.drawErrors(palette: palette)
    }

    private func frame(at k: Int) -> AnimFrame {
        if let f = frames[k] { return f }
        guard let metrics else { return AnimFrame(size: .zero, items: []) }
        let f = metrics.layout.frame(step: k)
        frames[k] = f
        return f
    }

    // MARK: 走步

    func go(to k: Int, animated: Bool) {
        let target = min(max(k, 0), lastStep)
        guard target != step || fromStep != nil else { return }
        if animated && target != step {
            // 补间途中又走一步：从「现在显示的目标」接着走（不回头补完）
            fromStep = step
            transitionStart = CACurrentMediaTime()
            onTicking(true)
        } else {
            fromStep = nil
        }
        step = target
        onState()
        onRedraw()
    }

    /// 用户走一步：播放就停下。
    func walk(by d: Int) {
        pause()
        go(to: step + d, animated: true)
    }

    /// 拖进度条：直接跳、不补间。
    func scrub(to k: Int) {
        pause()
        go(to: k, animated: false)
    }

    func togglePlay() {
        if playing { return pause() }
        playing = true
        if step >= lastStep { go(to: 0, animated: false) }
        holdUntil = CACurrentMediaTime() + 0.25
        onTicking(true)
        onState()
    }

    func pause() {
        guard playing else { return }
        playing = false
        onState()
    }

    /// 视图离开窗口：停下，不再要刷新。
    func leave() {
        onTicking(false)
        playing = false
    }

    /// 逐帧那一拍：补间走完就开始停留计时；播放中停够了走下一步，最后一步停下。时刻由调用方给（界面测试用假时钟驱动：
    /// 测试窗口压在最后面、被完全挡住时系统不给显示刷新回调）。
    func advance(now: CFTimeInterval) {
        if fromStep != nil {
            onRedraw()
            if now - transitionStart >= AnimPainter.transition {
                fromStep = nil
                holdUntil = now + Self.hold
            }
            return
        }
        guard playing else { return onTicking(false) }
        guard now >= holdUntil else { return }
        if step >= lastStep {
            playing = false
            onState()
        } else {
            go(to: step + 1, animated: true)
        }
    }
}
