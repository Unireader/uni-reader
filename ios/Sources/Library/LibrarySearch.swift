import UIKit
import UniCore

/// 书库搜索框里「名字对得上的」以外的几段：单道题、书的目录项、正文（书页、批注、笔记段落）。
/// 条目与比对规则同 Mac 的快速打开（`QuickOpenItem` / `QuickOpenMatch`），正文走全工作区搜索索引（`SearchIndex`）。
///
/// 索引第一次点进搜索框时才在后台建，书多时要一阵：建着的时候每隔一秒再查一次，搜得到的越来越多。
@MainActor
final class LibrarySearch {
    struct Group {
        let id: String
        let title: String
        let items: [QuickOpenItem]
    }

    private(set) var groups: [Group] = []
    /// 结果变了。
    var onChange: () -> Void = {}
    /// 打开正文命中时拿去书里 / 笔记里找的词：输入里最长的那一段。
    private(set) var term = ""

    private weak var workspace: WorkspaceManager?
    private var active = false
    private var query = ""
    private var task: Task<Void, Never>?
    /// 目录项与单道题（量大，后台建）。
    private var heavy: (items: [QuickOpenItem], fields: [QuickOpenMatch.Fields]) = ([], [])
    private var heavyInput: QuickOpenItem.HeavyInput?

    /// 摘要里命中的词前后各夹一个正文里不会有的控制字符，显示时换成底色。
    private static let marks = (open: "\u{2}", close: "\u{3}")

    /// 结果的第二行：命中的词铺黄底（同书内搜索）。
    static func detail(_ x: QuickOpenItem) -> NSAttributedString {
        let out = NSMutableAttributedString(), parts = x.detail.components(separatedBy: CharacterSet(charactersIn: marks.open + marks.close))
        for (i, p) in parts.enumerated() {
            let hit = parts.count == 3 && i == 1
            out.append(NSAttributedString(string: p, attributes: hit ? [.backgroundColor: UIColor.systemYellow.withAlphaComponent(0.4)] : [:]))
        }
        out.addAttributes([.font: UIFont.preferredFont(forTextStyle: .footnote), .foregroundColor: UIColor.label], range: NSRange(location: 0, length: out.length))
        return out
    }

    init(workspace: WorkspaceManager) { self.workspace = workspace }

    /// 点进了搜索框：索引在后台对一遍账，目录与题目的条目建起来。离开时 `end`。
    func begin() {
        guard !active, let ws = workspace else { return }
        active = true
        _ = SearchService.index(for: ws, refreshInBackground: true)
        buildHeavy()
    }

    func end() {
        active = false
        task?.cancel()
        query = ""
        groups = []
    }

    private func buildHeavy() {
        guard active, let ws = workspace else { return }
        let toc = QuickOpenTOCCache.shared.entries(in: ws) { [weak self] in self?.buildHeavy() }
        let input = QuickOpenItem.heavyInput(in: ws, toc: toc)
        guard input != heavyInput else { return }
        heavyInput = input
        Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) { () -> ([QuickOpenItem], [QuickOpenMatch.Fields]) in
                let items = QuickOpenItem.heavyItems(input)
                return (items, items.map(\.fields))
            }.value
            guard let self, self.active, self.heavyInput == input else { return }
            self.heavy = built
            if !self.query.isEmpty { self.run() }
        }
    }

    /// 两个字起才搜。上一轮的结果留到新结果回来再换（打字时不一闪一闪）。
    func search(_ text: String) {
        guard text != query else { return }
        query = text
        guard text.count >= 2 else {
            task?.cancel()
            groups = []
            return
        }
        begin()
        run()
    }

    private func run() {
        task?.cancel()
        guard let ws = workspace else { return }
        let text = query, q = QuickOpenMatch.parse(text), heavy = heavy
        term = q.text.split(whereSeparator: \.isWhitespace).map(String.init).max { $0.count < $1.count } ?? q.text
        let kinds = QuickOpenMatch.contentKinds(q, mode: nil), index = SearchService.index(for: ws)
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            let named = await Task.detached(priority: .userInitiated) {
                QuickOpenMatch.groups(heavy.fields, query: q, mode: nil, topHit: false, limit: { _ in 30 })
            }.value
            while !Task.isCancelled {
                var hits: SearchIndex.KeywordHits = ([], [], false, 0), building = false
                if let index, let kinds {
                    hits = await index.keyword(q.text, filter: .init(kinds: kinds), limit: 50)
                    building = await index.progress.building
                }
                guard let self, !Task.isCancelled, let ws = self.workspace else { return }
                self.publish(named.map { ($0.section, $0.items.map { heavy.items[$0] }) }, hits, in: ws, building: building)
                guard building else { return }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func publish(_ named: [(QuickOpenMatch.Section, [QuickOpenItem])], _ hits: SearchIndex.KeywordHits, in ws: WorkspaceManager, building: Bool) {
        var out = named.map { s, items in Group(id: "hits:\(s.rawValue)", title: s == .toc ? L("Contents") : L("Questions"), items: items) }
        // 「每个词都要出现」没有结果时索引会退回「任一词」：不要这种（同 Mac）
        let content = hits.relaxed ? [] : hits.hits.compactMap { QuickOpenItem.content($0, in: ws, terms: hits.terms, term: term, marks: Self.marks) }
        if !content.isEmpty || building {
            out.append(Group(id: "hits:content", title: building ? String(format: L("%@ · index still building"), L("In Text")) : L("In Text"), items: content))
        }
        groups = out
        onChange()
    }
}
