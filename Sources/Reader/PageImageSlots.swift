import CoreGraphics
import UniCore

/// 一处页图显示（阅读区 / 参考窗 / 草稿纸页底图）攥着的整页页图（清理方案第 78 项 / T15，RD B7：原来三处各写一套）。
/// 管四件事：
/// - **宽度策略**（`policy`，`PageWidthPolicy`）：要多宽的图；
/// - **请求**：交给渲染引擎（`PageRenderEngine`），完成后按**迟到守门**（`PageSlotRule.accept`）决定写不写；
/// - **声明要哪些键**（`want`）：引擎出队时丢掉谁都不要的滞留请求；
/// - **汇报持有量**（`report`）：设置 › 诊断与缓存额度让位（`PageHoldings`）。
/// 写图只经 `set`：先记下、再交给 `apply`（各处自己把图放进图层，阅读区还要清「旧增强参数」标记）。只替换不清空由调用方守。
@MainActor
final class PageImageSlots {
    let clientID: String
    let kind: PageHolding.Kind
    let policy: PageWidthPolicy
    private(set) var images: [Int: CGImage] = [:]
    /// 把图放进图层（`nil` = 这一页的图拿掉）。
    var apply: (Int, CGImage?) -> Void = { _, _ in }

    init(clientID: String, kind: PageHolding.Kind, policy: PageWidthPolicy) {
        self.clientID = clientID
        self.kind = kind
        self.policy = policy
    }

    /// 需要 `need` 像素宽时出多宽（`policy`）。
    func width(for need: Double) -> Int { policy.width(for: need) }

    func set(_ page: Int, _ img: CGImage?) {
        images[page] = img
        apply(page, img)
    }

    /// 拿掉一页的图（滚出留图范围）：返回拿掉的那张（调用方可交回缓存）。
    @discardableResult
    func remove(_ page: Int) -> CGImage? {
        guard let img = images.removeValue(forKey: page) else { return nil }
        apply(page, nil)
        return img
    }

    /// 全部拿掉（换文档）。
    func removeAll() {
        for p in Array(images.keys) { remove(p) }
    }

    /// 出一张：缓存命中当场写（同步，无闪），否则入队；完成回来时 `current(page)` 是眼下这一页要的那一版（不要了 = nil），
    /// 按迟到守门写。`written` 在真写进去之后调（汇报持有量之类）。返回是否当场命中。
    @discardableResult
    func request(_ r: PageRenderEngine.Request, page: Int, current: @escaping (Int) -> RenderKey?,
                 written: (() -> Void)? = nil) -> Bool {
        if let hit = PageRenderEngine.shared.cached(r.key) {
            if images[page] !== hit { set(page, hit) }
            return true
        }
        PageRenderEngine.shared.request(r) { [weak self] doneKey, img in
            if self?.deliver(img, key: doneKey, page: page, current: current) == true { written?() }
        }
        return false
    }

    /// 图出来了：按迟到守门决定写不写，返回写了没有（远端取来的页图也走这里）。
    @discardableResult
    func deliver(_ img: CGImage, key: RenderKey, page: Int, current: (Int) -> RenderKey?) -> Bool {
        guard PageSlotRule.accept(done: key, current: current(page), pageEmpty: images[page] == nil) else { return false }
        set(page, img)
        return true
    }

    /// 声明眼下要的键（这一处的旧集合作废）。不声明的话，滞留超过 1 秒的请求会被引擎当成没人要的丢掉。
    func want(_ keys: Set<RenderKey>) { PageRenderEngine.shared.setWanted(keys, client: clientID) }

    /// 汇报这一处攥着的页图（`tiles`：阅读区的高清贴片）。
    func report(label: String, active: Bool, realized: ClosedRange<Int>?, tiles: [CGImage] = []) {
        var h = PageHolding(kind: kind, label: label, active: active, realized: realized)
        for img in images.values { h.imageCount += 1; h.imageBytes += PageHolding.bytes(of: img) }
        for t in tiles { h.tileCount += 1; h.tileBytes += PageHolding.bytes(of: t) }
        PageHoldings.shared.report(h, client: clientID)
    }

    /// 这一处不再显示：不再要任何键（持有量的注销由调用方按原来的时机做）。
    func stopWanting() { want([]) }
}
