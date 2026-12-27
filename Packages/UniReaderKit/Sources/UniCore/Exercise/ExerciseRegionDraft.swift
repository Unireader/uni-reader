import Foundation

/// 正在框的原题区域（`EXERCISE-PLAN.md §25 / §26 / §30`）：选几页、每页的框、哪几页不显示、能不能存。
/// Mac 与 iOS 的「设置原题区域…」共用这一份规则，界面各画各的。
public struct ExerciseRegionDraft: Equatable {
    /// 每页的框（归一化、左上原点），下标 0 = 起始页；长度 = 最多能选的页数。没显示出来的页的框也留着，页数改回来还在。
    public var boxes: [CGRect?]
    /// 每页「不显示这一页」。
    public var skipped: [Bool]
    /// 现在选了几页。
    public private(set) var shown: Int

    public var maxPages: Int { boxes.count }

    /// `page`：起始页，0 起。最多选到起始页后面 `ExerciseRegion.maxNextPages` 页，不越过最后一页。
    public init(page: Int, pageCount: Int, region: [Double]?, next: [[Double]]?, skip: [Int]?) {
        self.init(maxPages: max(1, min(1 + ExerciseRegion.maxNextPages, pageCount - page)), region: region, next: next, skip: skip)
    }

    public init(maxPages: Int, region: [Double]?, next: [[Double]]?, skip: [Int]?) {
        func rect(_ r: [Double]) -> CGRect? { r.count == 4 ? CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) : nil }
        var b = [CGRect?](repeating: nil, count: maxPages)
        b[0] = region.flatMap(rect)
        let nx = (region == nil ? [] : next ?? []).prefix(maxPages - 1)
        for (k, r) in nx.enumerated() { b[k + 1] = rect(r) }
        boxes = b
        shown = 1 + nx.count
        var sk = [Bool](repeating: false, count: maxPages)
        if region != nil { for k in skip ?? [] where sk.indices.contains(k) && k < 1 + nx.count { sk[k] = true } }
        skipped = sk
    }

    /// 改成选 `n` 页。新接上的页先放一个页顶的框，左右跟上一页的框对齐：题目接着往下印，多数时候只要拖底边。
    public mutating func setShown(_ n: Int) {
        let n = min(max(1, n), maxPages)
        for i in shown..<max(shown, n) where boxes[i] == nil {
            let prev = boxes[i - 1] ?? CGRect(x: 0.05, y: 0, width: 0.9, height: 0)
            boxes[i] = CGRect(x: prev.minX, y: 0.03, width: prev.width, height: 0.3)
        }
        shown = n
    }

    /// 至少留一页显示；显示的每一页都框好了才能存（只选一页时「不显示」不算数）。
    public var canSave: Bool {
        let on = (0..<shown).filter { shown == 1 || !skipped[$0] }
        return !on.isEmpty && on.allSatisfy { boxes[$0] != nil }
    }

    /// 要存的三样（`WorkspaceManager.setExerciseRegion` 的参数）。
    /// 不显示的页没框过 → 存整页当占位（数据上每页都得有一个合格的框；老版本不认 skip_pages 时也照样显示得出）。
    public var result: (region: [Double], next: [[Double]]?, skip: [Int]?) {
        let all = (0..<shown).map { i -> [Double] in
            let r = boxes[i] ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            return [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)]
        }
        let next = Array(all.dropFirst()), skip = shown > 1 ? (0..<shown).filter { skipped[$0] } : []
        return (all[0], next.isEmpty ? nil : next, skip.isEmpty ? nil : skip)
    }
}

/// 拖原题框：手指按在哪儿决定动哪几条边（iOS 用；Mac 的鼠标拖法另有「框外重画」）。
public struct ExerciseRegionDrag: Equatable {
    /// 框再小也留这么宽 / 高（归一化）。
    static let minSide: CGFloat = 0.03
    public let start: CGRect
    public let left: Bool, right: Bool, top: Bool, bottom: Bool

    /// `p`、`box` 是同一套坐标（屏幕点即可），`slack` = 离边多近算按在边上；`start` = 按下时归一化的框。
    /// 不在边上也不在框里 → nil（留给滚动）。小框里面总留出一半能按住挪动。
    public init?(at p: CGPoint, box: CGRect, slack: CGFloat, start: CGRect) {
        guard box.insetBy(dx: -slack, dy: -slack).contains(p) else { return nil }
        let ix = min(slack, box.width / 4), iy = min(slack, box.height / 4)
        self.start = start
        left = p.x <= box.minX + ix
        right = p.x >= box.maxX - ix
        top = p.y <= box.minY + iy
        bottom = p.y >= box.maxY - iy
    }

    /// 从按下起挪了 (dx, dy)（归一化）之后的框：不出页、不翻面。
    public func moved(_ dx: CGFloat, _ dy: CGFloat) -> CGRect {
        guard left || right || top || bottom else {
            return CGRect(x: min(max(0, start.minX + dx), 1 - start.width), y: min(max(0, start.minY + dy), 1 - start.height),
                          width: start.width, height: start.height)
        }
        let m = Self.minSide
        let x0 = left ? max(0, min(start.minX + dx, start.maxX - m)) : start.minX, x1 = right ? min(1, max(start.maxX + dx, start.minX + m)) : start.maxX
        let y0 = top ? max(0, min(start.minY + dy, start.maxY - m)) : start.minY, y1 = bottom ? min(1, max(start.maxY + dy, start.minY + m)) : start.maxY
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}
