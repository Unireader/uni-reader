#if DEBUG
import AppKit

/// 收笔交接的逐拍判定（纯逻辑，界面测试 `SelfTestPartsTests` 用构造的数据测；`HandoffWatch` 每一拍从图层上取数喂进来）。
///
/// 一拍里屏幕上该有的笔都在，才算没闪：会话里这一页已收笔的每一笔都在整页层或（有内容的）「正在写」层上；
/// 整页层有笔就得有内容；正在写的那一笔画出来之后不能再变空。几种情况分开数（清理方案 §2.6 / AM G.2：原来「整页层有笔没内容」
/// 也加进「少了笔」，一拍可能记两次，报告里却只说前一种）。
struct HandoffTally {
    /// 一拍里取到的数。
    struct Turn {
        /// 会话里这一页、看得见的图层上已收笔的笔。
        var done: [UUID]
        /// 整页层上的笔、它有没有内容（位图）、是不是在后台出图（屏幕上是旧图）。
        var ink: Set<UUID>
        var inkHasContent: Bool
        var inkRendering: Bool
        /// 「正在写」层上的笔、它有没有内容。
        var live: [UUID]
        var liveHasContent: Bool
        /// 眼下正在写、落在这一页的那一笔。
        var writing: UUID?
    }

    enum Finding: CaseIterable {
        /// 已收笔的笔既不在整页层、也不在有内容的「正在写」层上（屏幕上少了它）。
        case strokeMissing
        /// 整页层有笔却没有内容（屏幕上这一页的笔迹整片空白）。
        case inkBlank
        /// 整页层在后台出图（屏幕上还是旧图）。
        case inkPending
        /// 正在写的那一笔画出来过、这一拍又没了。
        case liveBlank
        /// 正在写的那一笔刚换上「正在写」层、这一拍还没画上（屏幕上原来就没有它，不是闪；只报不判）。
        case liveFirstFrameLate
    }

    private(set) var turns = 0
    private var counts: [Finding: Int] = [:]
    /// 在「正在写」层上画出来过的笔（之后再没内容 = 画出来又没了，才是闪）。
    private var shownOnLive: Set<UUID> = []

    func count(_ f: Finding) -> Int { counts[f] ?? 0 }

    /// 记一拍，返回这一拍出了哪几种情况（每种最多记一次）。
    @discardableResult
    mutating func record(_ t: Turn) -> Set<Finding> {
        turns += 1
        var found: Set<Finding> = []
        // 收笔那一拍整页层还没轮到更新时，这一笔仍在「正在写」那层上（有内容）——屏幕上有它，不算少
        let onLive: Set<UUID> = t.liveHasContent ? Set(t.live) : []
        if t.done.contains(where: { !t.ink.contains($0) && !onLive.contains($0) }) { found.insert(.strokeMissing) }
        if !t.ink.isEmpty && !t.inkHasContent { found.insert(.inkBlank) }
        if t.inkRendering { found.insert(.inkPending) }
        if let w = t.writing, t.live.first == w {
            if t.liveHasContent { shownOnLive.insert(w) }
            else if shownOnLive.contains(w) { found.insert(.liveBlank) }
            else { found.insert(.liveFirstFrameLate) }
        }
        for f in found { counts[f, default: 0] += 1 }
        return found
    }
}

/// 每一拍（CA 提交之后）从阅读区取一页的图层状态交给 `HandoffTally` 判；每种情况第一次出现时记下细节，报告里打出来。
@MainActor
final class HandoffWatch {
    private let rv: ReaderView
    private let page: Int
    private(set) var tally = HandoffTally()
    /// 每种情况第一次出现时的细节。
    private(set) var first: [HandoffTally.Finding: String] = [:]
    private lazy var observer = RunLoopTurnObserver(.beforeWaiting) { [weak self] _ in
        MainActor.assumeIsolated { self?.inspect() }
    }

    init(rv: ReaderView, page: Int) {
        self.rv = rv
        self.page = page
    }

    func start() { observer.start() }
    func stop() { observer.stop() }

    private func inspect() {
        guard let g = rv.groups[page] else { return }
        let s = rv.session
        let done = s.strokes.filter { $0.page == page && s.visibleLayerIDs.contains($0.layerId) }
        let writing = s.liveStroke.flatMap { $0.page == page ? $0 : nil }
        let found = tally.record(.init(done: done.map(\.id), ink: Set(g.ink.strokes.map(\.id)), inkHasContent: g.ink.contents != nil,
                                       inkRendering: g.ink.isRenderingInBackground,
                                       live: g.live.strokes.map(\.id), liveHasContent: g.live.contents != nil, writing: writing?.id))
        for f in found where first[f] == nil {
            switch f {
            case .strokeMissing:
                let inInk = Set(g.ink.strokes.map(\.id))
                let lost = done.filter { !inInk.contains($0.id) }.count
                first[f] = "第 \(tally.turns) 拍：会话 \(done.count) 笔、整页层 \(g.ink.strokes.count) 笔，缺 \(lost) 笔；正在写的层 \(g.live.strokes.count) 笔"
            case .inkBlank:
                first[f] = "第 \(tally.turns) 拍：整页层 \(g.ink.strokes.count) 笔，等着重画=\(g.ink.needsDisplay())，后台出图中=\(g.ink.isRenderingInBackground)"
            case .liveBlank:
                let lf = g.live.frame
                first[f] = "第 \(tally.turns) 拍：这一笔 \(writing?.points.count ?? 0) 点（层上那份 \(g.live.strokes.first?.points.count ?? 0) 点），"
                    + "层 \(Int(lf.minX)),\(Int(lf.minY)) \(Int(lf.width))×\(Int(lf.height))，等着重画=\(g.live.needsDisplay())，"
                    + "密度 \(String(format: "%.2f", g.live.contentsScale))，挂在组上=\(g.live.superlayer === g)，组在文档里=\(g.superlayer != nil)"
            case .inkPending, .liveFirstFrameLate:
                break
            }
        }
    }

    /// 报告里「（首次：…）」那一段。
    func firstDetail(_ f: HandoffTally.Finding) -> String { first[f].map { "（首次：\($0)）" } ?? "" }
}
#endif
