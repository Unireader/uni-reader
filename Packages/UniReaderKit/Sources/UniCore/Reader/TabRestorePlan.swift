import Foundation

/// 冷启动恢复一个工作区的标签组：从存档算出开哪几个、哪个装进本窗口、哪些标成「同目录共用」（清理方案 65.3 / `app-session.md` F18）。
/// 原来整段写在 `TabsModel.restoreTabs` 里、没法单测；这里是纯函数，`TabsModel` 只照着计划开标签。
public struct TabRestorePlan: Equatable {
    public struct Entry: Equatable {
        public let content: TabContent
        /// 共用标签的键（`DocTabModel.shareKey`）；nil = 独立标签。
        public let shareKey: String?
    }

    /// 上次停在的那个：装进本窗口、马上显示。
    public let active: Entry
    /// 它左边的（按原顺序），插在它左边。
    public let before: [Entry]
    /// 它右边的（按原顺序），依次接在右边。
    public let after: [Entry]

    public var count: Int { before.count + 1 + after.count }

    /// - Parameters:
    ///   - items / active / shared: 存档里的 `items`（`TabContent.storageKey`）、`active`、`shared`（v0.3.40 之前的存档没有 = nil）。
    ///   - max: 最多开几个（「最近打开」很长时冷启动别一口气装十几篇）。先去掉打不开的、再截断。
    ///   - canShow: 还开得出来吗（文档删了、笔记没了 → false，不恢复）。
    ///   - shareSlot: 这一项算哪一类、哪个目录的共用标签（设置里那一类的开关关着 / 不分共用 → nil）。
    /// - Returns: 一个都恢复不了 → nil。
    ///
    /// 共用标记：存档里有 `shared` → 照它标；老存档没有 → 每个目录**按开的顺序**（先本窗口那个，再左边、再右边）第一个算共用。
    public static func make(items: [String], active: String?, shared: [String]?, max: Int,
                            canShow: (TabContent) -> Bool, shareSlot: (TabContent) -> String?) -> TabRestorePlan? {
        let restoring = Array(items.compactMap(TabContent.init(storageKey:)).filter(canShow).prefix(max))
        guard !restoring.isEmpty else { return nil }
        let want = active.flatMap(TabContent.init(storageKey:))
        let ai = want.flatMap { restoring.firstIndex(of: $0) } ?? 0
        let sharedKeys = shared.map(Set.init)
        var seen = Set<String>()
        func entry(_ c: TabContent) -> Entry {
            guard let slot = shareSlot(c) else { return Entry(content: c, shareKey: nil) }
            let wanted = sharedKeys.map { $0.contains(c.storageKey) } ?? !seen.contains(slot)
            guard wanted else { return Entry(content: c, shareKey: nil) }
            seen.insert(slot)
            return Entry(content: c, shareKey: slot)
        }
        // 按开的顺序算（老存档「每个目录第一个」看的是这个顺序）
        let a = entry(restoring[ai])
        let b = restoring[..<ai].map(entry)
        let c = restoring[(ai + 1)...].map(entry)
        return TabRestorePlan(active: a, before: b, after: c)
    }
}
