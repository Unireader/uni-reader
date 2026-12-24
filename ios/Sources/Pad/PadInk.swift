import Foundation
import UniCore

/// 在输入板上写：边画边发给 Mac，本机先显示，等 Mac 的回推（真源）到了再换掉（`PROTOCOL.md §4.2` 的 `ackRel`）。
/// - 写：回推里还没有的那几笔叠在最后面，序号被 `ackRel` 追上就销账；
/// - 擦：本机擦完后，比这次擦除旧的整份回推丢掉，免得擦掉的又冒出来；
/// - 框选：本机先挪好，Mac 每收一次回一整份，最后那份到之前的都是旧样子，不用。
@MainActor
final class PadInk: InkUplink, RemoteInkEdits {
    /// 写在书页上，还是写在一张纸上（草稿纸 / 画板，坐标是画布点）。
    enum Place: Equatable { case page, canvas(UUID) }

    private let link: PadLink
    private let session: DocSession
    let place: Place
    /// Mac 那份。
    private(set) var truth: [InkStroke] = []
    /// 写完了、Mac 还没回推的。
    private(set) var pending: [(stroke: InkStroke, seq: UInt32)] = []
    private var lastErase: UInt32 = 0
    /// 橡皮的大小与方式、相对粗细：Mac 定。
    var eraser: (radius: Double, mode: EraserMode) = (0.02, .partial)
    var relativeWidth = false

    /// 手指刚按下的一小会儿先不发：第二根手指可能马上落下（要滚动），那这一笔就不算。Apple Pencil 不等。
    private var held: [InkPoint] = []
    private var stroke: InkStroke?
    private var sent = false
    private var flushWork: DispatchWorkItem?
    private(set) var heldPage: Int?
    private static let holdTime = 0.12
    private var holdMove: Double { place == .page ? 0.02 : 0.02 * ScratchPad.eraserRefWidth }
    /// 发出去还没等到回推的框选 / 剪切有几次，和这期间压下来的那份回推。
    private var edits = 0
    private var skipped: (list: [[String: Any]], ack: UInt32)?
    private var editTimeout: DispatchWorkItem?

    init(link: PadLink, session: DocSession, place: Place = .page) {
        self.link = link
        self.session = session
        self.place = place
        session.remoteEdits = self
    }

    private var shown: [InkStroke] {
        get { place == .page ? session.strokes : session.scratchStrokes }
        set { if place == .page { session.strokes = newValue } else { session.scratchStrokes = newValue } }
    }

    // MARK: 写

    func width(_ w: Double, zoom: Double) -> Double { relativeWidth ? w / max(1, zoom) : w }

    func began(_ s: InkStroke, pencil: Bool) {
        stroke = s
        sent = false
        held = []
        heldPage = nil
        if pencil { flush(); return }
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        flushWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdTime, execute: w)
    }

    func moved(_ pts: [InkPoint]) {
        guard let s = stroke, !pts.isEmpty else { return }
        guard sent else {
            held += pts
            if let a = s.points.first, pts.contains(where: { hypot(Double($0.x - a.x), Double($0.y - a.y)) > holdMove }) { flush() }
            return
        }
        link.reliable(["type": "ink", "phase": "move", "pts": Self.wire(pts)])
    }

    private func flush() {
        flushWork?.cancel()
        flushWork = nil
        guard let s = stroke, !sent else { return }
        sent = true
        send(begin: s, points: s.points)
        if !held.isEmpty { link.reliable(["type": "ink", "phase": "move", "pts": Self.wire(held)]) }
        held = []
    }

    private func send(begin s: InkStroke, points: [InkPoint]) {
        link.reliable(["type": "ink", "phase": "begin", "page": s.page, "pts": Self.wire(points),
                       "pen": ["color": s.color.cssRGBA, "w": s.width, "t": s.type.rawValue]])
    }

    func ended(_ live: InkStroke?, cancelled: Bool) {
        guard stroke != nil else { return }
        // 已经发出去的不撤回：Mac 那边没有「这一笔不算」，照收笔处理，不要了可以撤销
        if cancelled, !sent {
            flushWork?.cancel()
        } else {
            flush()
            let seq = link.reliable(["type": "ink", "phase": "end"])
            if let live { pending.append((live, seq)); show() }
        }
        flushWork = nil
        stroke = nil
        held = []
        heldPage = nil
    }

    /// Mac 判定为长按（要出选笔盘）：本机画着的、或刚写完还没回推的那一笔不要了。
    func inkCancelled() {
        if let s = stroke {
            heldPage = s.page
            session.liveStroke = nil
            session.scratchLive = nil
        } else if !pending.isEmpty {
            pending.removeLast()
            show()
        }
    }

    // MARK: 擦

    func erase(_ pts: [InkPoint], page: Int) {
        lastErase = link.reliable(["type": "erase", "phase": "move", "page": page, "pts": pts.map { [NSNumber(value: $0.x), NSNumber(value: $0.y)] }])
        let at = pts.map { InkPoint($0.x, $0.y, Float(page)) }
        let r = place == .page ? eraser.radius : eraser.radius * ScratchPad.eraserRefWidth
        func cut(_ list: [InkStroke]) -> [InkStroke] {
            InkEdit.erase(list, points: at, radius: r, wholeStroke: eraser.mode == .stroke) { $0.page == page } ?? list
        }
        truth = cut(truth)
        pending = pending.flatMap { p in cut([p.stroke]).map { ($0, p.seq) } }
        show()
    }

    func eraseEnded() { link.reliable(["type": "erase", "phase": "end"]) }

    func undo(redo: Bool) { link.send(["type": "undo", "redo": redo]) }

    // MARK: 回推

    /// - reconnected: 重新连上后的第一份整表。断线时写的还没有序号，不能按序号销账：和这一份比过，Mac 没有的补发。
    func received(_ list: [[String: Any]], ack: UInt32, append: Bool, reconnected: Bool = false) {
        if !append, !reconnected, ack != 0, ack < lastErase { return }
        if reconnected { edits = 0 }
        if !append, edits > 0 {
            edits -= 1
            if edits > 0 { skipped = (list, ack); return }
        }
        if !append { skipped = nil; editTimeout?.cancel() }
        var fresh = list.compactMap(stroke)
        // 和手上的是同一笔就沿用原来那个（身份不变，画面不用重画）
        var have = Dictionary(grouping: (append ? [] : truth) + pending.map(\.stroke), by: Self.sign)
        for i in fresh.indices { if let old = have[Self.sign(fresh[i])]?.popLast() { fresh[i] = old } }
        truth = append ? truth + fresh : fresh
        if reconnected { resendUnseen(); return }
        if ack == 0 {
            let known = Set(truth.map(\.id))
            pending.removeAll { $0.seq == 0 || known.contains($0.stroke.id) }
        } else {
            pending.removeAll { $0.seq <= ack }
        }
        show()
    }

    /// 新连接的序号从头数。
    private func resendUnseen() {
        lastErase = 0
        let known = Set(truth.map(\.id)), lost = pending.map(\.stroke).filter { !known.contains($0.id) }
        pending = []
        for s in lost {
            send(begin: s, points: Array(s.points.prefix(200)))
            for i in stride(from: 200, to: s.points.count, by: 200) {
                link.reliable(["type": "ink", "phase": "move", "pts": Self.wire(Array(s.points[i..<min(i + 200, s.points.count)]))])
            }
            pending.append((s, link.reliable(["type": "ink", "phase": "end"])))
        }
        show()
    }

    private func show() {
        let all = truth + pending.map(\.stroke)
        if shown != all { shown = all }
    }

    // MARK: 框选与剪贴板

    func willEdit(_ e: RemoteInkEdit, page: Int, strokes: Set<UUID>, notes: Set<UUID>) {
        var m: [String: Any] = ["page": page, "poly": polygon(page: page, strokes: strokes, notes: notes)]
        switch e {
        case .move(let dx, let dy): m["type"] = "lassoMove"; m["dx"] = dx; m["dy"] = dy
        case .scale(let a, let sx, let sy): m["type"] = "lassoScale"; m["ax"] = a.x; m["ay"] = a.y; m["sx"] = sx; m["sy"] = sy
        }
        link.send(m)
        awaitReply()
    }

    /// 本机改好的样子收进自己这份账里。
    func didEdit() {
        let now = shown, mine = Set(pending.map(\.stroke.id))
        truth = now.filter { !mine.contains($0.id) }
        pending = pending.compactMap { p in now.first { $0.id == p.stroke.id }.map { ($0, p.seq) } }
    }

    func clip(cut: Bool, page: Int, strokes: Set<UUID>, notes: Set<UUID>) {
        link.send(["type": "clip", "op": cut ? "cut" : "copy", "page": page, "poly": polygon(page: page, strokes: strokes, notes: notes)])
        guard cut else { return }
        shown = shown.filter { !strokes.contains($0.id) }   // 批注等 Mac 回推再消失
        didEdit()
        awaitReply()
    }

    func paste(page: Int, at p: CGPoint) { link.send(["type": "clip", "op": "paste", "page": page, "nx": Double(p.x), "ny": Double(p.y)]) }

    private func polygon(page: Int, strokes ids: Set<UUID>, notes: Set<UUID>) -> [Double] {
        let here = shown.filter { $0.page == page }
        return PadSelection.polygon(strokes: here.filter { ids.contains($0.id) }, others: here.filter { !ids.contains($0.id) },
                                    centers: session.textNotes.filter { notes.contains($0.id) }.map { CGPoint(x: $0.anchor.midX, y: $0.anchor.midY) },
                                    half: place == .page ? 2e-5 : 0.02)
    }

    /// Mac 什么都没圈中时可能不回：等 1.5 秒，把压着的那份用上。
    private func awaitReply() {
        edits += 1
        editTimeout?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.edits > 0 else { return }
            self.edits = 0
            if let s = self.skipped { self.received(s.list, ack: s.ack, append: false) }
        }
        editTimeout = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    private static func wire(_ pts: [InkPoint]) -> [[NSNumber]] { pts.map { [NSNumber(value: $0.x), NSNumber(value: $0.y), NSNumber(value: $0.z)] } }

    private func stroke(_ d: [String: Any]) -> InkStroke? {
        let pts = InkWire.points(d["pts"]), pen = d["pen"] as? [String: Any]
        guard !pts.isEmpty else { return nil }
        let color = InkColor.parse(pen?["color"] as? String), width = (pen?["w"] as? NSNumber)?.doubleValue ?? 8
        let type = PenBrushType(rawValue: pen?["t"] as? String ?? "") ?? .ballpoint
        switch place {
        case .canvas(let pad): return InkStroke(page: 0, color: color, width: width, type: type, points: pts, padId: pad)
        case .page:
            guard let page = (d["page"] as? NSNumber)?.intValue else { return nil }
            return InkStroke(page: page, color: color, width: width, type: type, points: pts, layerId: InkLayer.defaultID)
        }
    }

    /// 认「同一笔」：页、点数、首尾两点（线上不带编号）。
    private struct Sign: Hashable { var page, count: Int; var a, b, c, d: Float }
    private static func sign(_ s: InkStroke) -> Sign {
        let f = s.points.first, l = s.points.last
        return Sign(page: s.page, count: s.points.count, a: f?.x ?? 0, b: f?.y ?? 0, c: l?.x ?? 0, d: l?.y ?? 0)
    }
}
