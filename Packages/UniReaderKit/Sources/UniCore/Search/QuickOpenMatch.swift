import Foundation

/// ⌘P 快速打开的匹配与分组（`QUICK-OPEN-PLAN.md §6`、`§8`）。**只依赖 Foundation**，模块测试 `QuickOpenMatchTests`。
///
/// 🔴 安卓有一份 Kotlin 版（`android/…/shared/QuickOpenMatch.kt`，`QUICK-OPEN-PLAN.md §10`）：改这里的规则要同步那边，
/// 并 `UNIREADER_WRITE_VECTORS=1 swift test --package-path Packages/UniReaderKit --filter QuickOpenVectorsTests` 重写
/// `spike/quick-open-vectors.txt`，让安卓 `QuickOpenMatchTest` 过。
///
/// 2026-12-02 照 Spotlight 重做（用户：「现在匹配的太乱了，我想搜索书名，结果只有 toc」「参考 spotlight 的方案」）：
/// - 结果**按类别分组**：最佳匹配 / PDF / Markdown 笔记 / 画板 / 习题 / 目录 / 正文，每组先列几条，组头「显示更多」展开；
/// - 搜索范围（输入框右边四枚按钮，⌘1–⌘4）：文件 / 正文 / 目录 / 习题；
/// - 输入里认 Spotlight 的写法：`kind:pdf`（中文 `种类:` / `类型:` 也行）只看一种格式，`name:…`（`名称:`）只比名字；
/// - 条目**只靠自己的字命中**：目录项、单道题、章节那一级习题第二行里的书名 / 章节只用来缩小范围
///   （「核心考案 唯物论」= 核心考案里叫「…唯物论」的目录项），单打书名不会把整本书的目录都列出来；
/// - 比较前去掉标点和空白（「张宇高数18讲强化」中「27张宇《高数18讲》强化」）；两个数字之间的空白留一个，免得「7  3 的倍数」粘成「73」。
///
/// 一段输入怎么算中（同 2026-11-28 那版）：
/// - 输入按空白拆成几段，**每段都要中**（顺序不限）：「1000题 基础2.7」= 「1000题」中 且「基础2.7」中。
/// - 一段先整段找；找不到再在「字 ↔ 数字」交界处拆开、每块都要中（「基础2.7」→「基础」「2.7」，「例2.7」→「例」「2.7」）。
/// - 以数字开头 / 结尾的块认**数字边界**：「2.7」不中「12.7」「2.71」，「100」不中「1000」。
/// - 名字含汉字时认拼音全拼 / 首字母（「gdsx」「gaodeng」中「高等数学」；多音字按最常见的读音）。
/// - 名字里按顺序出现各字（中间可跳）= 模糊命中，分最低；含数字的段不做模糊（不然「2.7」到处都中）。
/// - 不分大小写 / 变音符号 / 全半角。
public enum QuickOpenMatch {

    // MARK: - 类别 / 范围 / 分组

    /// 条目是什么。
    public enum Kind: Int, CaseIterable, Sendable {
        case pdf, markdown, board, web, exerciseGroup, exercise, toc, content
    }

    /// 搜索范围（输入框右边四枚按钮，⌘1–⌘4，同 Spotlight 的模式）。没选 = 全部。
    public enum Mode: Int, CaseIterable, Sendable {
        case files, content, toc, exercises

        /// 这个范围里列哪几类条目（正文命中另走搜索索引，见 `contentKinds`）。
        public var kinds: Set<Kind> {
            switch self {
            case .files: return [.pdf, .markdown, .board, .web]
            case .content: return []
            case .toc: return [.toc]
            case .exercises: return [.exerciseGroup, .exercise]
            }
        }
    }

    /// 结果分组，按这个先后显示。
    public enum Section: Int, CaseIterable, Comparable, Sendable {
        case top, recent, pdf, markdown, board, web, exercises, toc, content

        public static func < (a: Section, b: Section) -> Bool { a.rawValue < b.rawValue }

        public static func of(_ k: Kind) -> Section {
            switch k {
            case .pdf: return .pdf
            case .markdown: return .markdown
            case .board: return .board
            case .web: return .web
            case .exerciseGroup, .exercise: return .exercises
            case .toc: return .toc
            case .content: return .content
            }
        }
    }

    /// 一组结果：`items` 是条目下标（已截到该组要列的条数），`total` 是这一组一共中了几条。
    public struct Group: Equatable {
        public var section: Section
        public var items: [Int]
        public var total: Int
    }

    // MARK: - 可搜内容

    /// 一条已经规整好的可搜内容（每次弹出时算一遍，打字时只比字符串）。
    public struct Fields {
        public var kind: Kind
        /// 名字（分最高，可前缀、可模糊、认拼音）。
        public var name: String
        /// 所在位置：书名、章节路径、上级目录、笔记所在文件夹、PDF 分组。**只用来缩小范围**（见 `needsOwnHit`）；不含页码。
        public var context: String
        /// 只认「含」的长内容：题干、标签（算条目自己的字）。
        public var keys: [String]
        /// 别的写法：题号（带小节）、题号别名「2.7」（算条目自己的字；拆开的数字块只认这里和名字，不认题干里碰巧有的数字）。
        public var aliases: [String]
        /// 名字的拼音（全拼、首字母）；名字里没有汉字 = nil。
        public var pinyin: (full: String, initials: String)?
        /// 名字允许模糊命中（只给文件和习题组：目录项、单道题数量大，模糊会把一大片都捞出来）。
        public var fuzzy: Bool
        /// 至少有一段要中在自己的字上（名字 / 拼音 / 长内容），光靠 `context` 中不算：目录项、单道题、章节那一级习题。
        public var needsOwnHit: Bool

        public init(kind: Kind, name: String, context: String = "", keys: [String] = [], aliases: [String] = [],
             pinyin: Bool = false, fuzzy: Bool = true, needsOwnHit: Bool = false) {
            self.kind = kind
            self.name = QuickOpenMatch.normalize(name)
            self.context = QuickOpenMatch.normalize(context)
            self.keys = keys.map(QuickOpenMatch.normalize).filter { !$0.isEmpty }
            self.aliases = aliases.map(QuickOpenMatch.normalize).filter { !$0.isEmpty }
            self.pinyin = pinyin ? QuickOpenMatch.pinyin(of: name) : nil
            self.fuzzy = fuzzy
            self.needsOwnHit = needsOwnHit
        }
    }

    // MARK: - 输入

    /// 输入里的一段（按空白拆开后的）。
    public struct Piece: Equatable {
        public var whole: String
        /// 在「字 ↔ 数字」交界处拆开的块；只有一块时与 `whole` 相同。
        public var parts: [String]
    }

    /// 解析好的输入。
    public struct Query: Equatable {
        public var pieces: [Piece]
        /// `kind:` 限定的类别（空 = 不限）。`kind:pdf` 也把正文命中限在 PDF 里（同 Spotlight：名字或内容里有都算）。
        public var kinds: Set<Kind>
        /// 写了 `name:` = 只比名字（不比章节 / 题干，也不搜正文）。
        var nameOnly: Bool
        /// 去掉 `kind:` / `name:` 之后剩下的字（原样，给正文搜索）。
        public var text: String

        public var isEmpty: Bool { pieces.isEmpty }
    }

    /// `kind:` 后面认的写法（规整后比）。
    static let kindWords: [String: Set<Kind>] = {
        var m: [String: Set<Kind>] = [:]
        for w in ["pdf"] { m[w] = [.pdf] }
        for w in ["md", "markdown", "note", "notes", "笔记", "markdown笔记"] { m[w] = [.markdown] }
        for w in ["board", "boards", "画板", "画板笔记"] { m[w] = [.board] }
        for w in ["web", "webpage", "html", "网页"] { m[w] = [.web] }
        for w in ["exercise", "exercises", "题", "习题", "题目"] { m[w] = [.exerciseGroup, .exercise] }
        for w in ["toc", "contents", "目录"] { m[w] = [.toc] }
        for w in ["text", "content", "正文", "内容"] { m[w] = [.content] }
        return m
    }()
    private static let kindKeys: Set<String> = ["kind", "type", "种类", "类型", "格式"]
    private static let nameKeys: Set<String> = ["name", "名称", "名字", "文件名"]

    public static func parse(_ raw: String) -> Query {
        var kinds = Set<Kind>(), nameOnly = false, words: [String] = []
        for w in raw.split(whereSeparator: { $0.isWhitespace }).map(String.init) {
            if let colon = w.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                let key = fold(String(w[..<colon]))
                let value = String(w[w.index(after: colon)...])
                if kindKeys.contains(key) {
                    // 还没打完（「kind:」「kind:p」）就先当没写，不筛
                    if let ks = kindWords[normalize(value)] { kinds.formUnion(ks) }
                    continue
                }
                if nameKeys.contains(key) {
                    nameOnly = true
                    if !value.isEmpty { words.append(value) }
                    continue
                }
            }
            words.append(w)
        }
        let text = words.joined(separator: " ")
        return Query(pieces: pieces(text), kinds: kinds, nameOnly: nameOnly, text: text)
    }

    public static func pieces(_ text: String) -> [Piece] {
        text.split(whereSeparator: { $0.isWhitespace }).compactMap { s in
            let w = normalize(String(s))
            return w.isEmpty ? nil : Piece(whole: w, parts: split(w))
        }
    }

    /// 这次列哪几类条目：nil = 不限。正文命中不在这里（`contentKinds`）。
    public static func itemKinds(_ q: Query, mode: Mode?) -> Set<Kind>? {
        if mode == .content { return [] }
        let filter = q.kinds.subtracting([.content])
        let onlyContent = !q.kinds.isEmpty && filter.isEmpty      // 只写了 kind:正文
        if onlyContent { return [] }
        switch (mode?.kinds, filter.isEmpty ? nil : filter) {
        case let (m?, f?): return m.intersection(f)
        case let (m?, nil): return m
        case let (nil, f?): return f
        case (nil, nil): return nil
        }
    }

    /// 这次要不要搜正文、搜索引里的哪几类（`pdf` / `annotation` / `markdown`）；nil = 不搜。
    /// 全部（没选范围）= 都搜；正文范围 = 都搜，写了 `kind:pdf` / `kind:笔记` 就只搜那一种；
    /// 没选范围但写了 `kind:pdf` / `kind:笔记` = 那种文件的名字 + 正文；文件 / 目录 / 习题范围、写了 `name:` = 不搜。
    public static func contentKinds(_ q: Query, mode: Mode?) -> Set<String>? {
        guard !q.nameOnly, !q.isEmpty else { return nil }
        func map(_ ks: Set<Kind>) -> Set<String> {
            var out = Set<String>()
            if ks.contains(.pdf) { out.formUnion(["pdf", "annotation"]) }
            if ks.contains(.markdown) { out.insert("markdown") }
            return out
        }
        let all: Set<String> = ["pdf", "annotation", "markdown"]
        let formats = q.kinds.intersection([.pdf, .markdown])
        switch mode {
        case .content?:
            return formats.isEmpty ? all : map(formats)
        case nil:
            if q.kinds.isEmpty || q.kinds.contains(.content) { return formats.isEmpty ? all : map(formats) }
            return formats.isEmpty ? nil : map(formats)
        default:
            return nil
        }
    }

    // MARK: - 打分

    /// 一处命中：分，和是不是中在条目自己的字上（不是 `context`）。
    public struct Hit { var score: Int; var own: Bool }

    /// 整条的分：每段的分相加；有一段不中 = nil；要求自己的字中却只中了 `context` = nil。
    public static func score(_ f: Fields, _ q: Query) -> Int? {
        var total = 0, own = false
        for p in q.pieces {
            guard let h = pieceHit(f, p, nameOnly: q.nameOnly) else { return nil }
            total += h.score
            own = own || h.own
        }
        if f.needsOwnHit && !own { return nil }
        return total
    }

    static func pieceHit(_ f: Fields, _ p: Piece, nameOnly: Bool) -> Hit? {
        if let h = tokenHit(f, p.whole, nameOnly: nameOnly, part: false) { return h }
        if p.parts.count > 1 {
            var sum = 0, own = false, ok = true
            for t in p.parts {
                guard let h = tokenHit(f, t, nameOnly: nameOnly, part: true) else { ok = false; break }
                sum += h.score
                own = own || h.own
            }
            if ok { return Hit(score: sum / p.parts.count - 5, own: own) }
        }
        // 模糊：名字里按顺序出现各字（含数字的段不做）
        guard f.fuzzy, !p.whole.contains(where: \.isNumber) else { return nil }
        if let gaps = subsequenceGaps(p.whole, in: f.name) { return Hit(score: max(4, 30 - gaps), own: true) }
        return nil
    }

    /// 一块（不再拆）的分：名字开头 100 > 名字含 80~60 > 拼音 70~55 > 别的写法 45 > 长内容含 40 > 所在位置含 30（不算自己的字）。
    /// `part` = 这是一段拆开后的一块：数字块不认长内容（「概率9讲」的「9」碰上题干里的 5/9 不算）。
    static func tokenHit(_ f: Fields, _ t: String, nameOnly: Bool, part: Bool = false) -> Hit? {
        if let pos = find(t, in: f.name) { return Hit(score: pos == 0 ? 100 : 80 - min(pos, 20), own: true) }
        if let py = f.pinyin, t.allSatisfy({ $0.isASCII && $0.isLetter }) {
            if py.initials.hasPrefix(t) { return Hit(score: 70, own: true) }
            if py.full.hasPrefix(t) { return Hit(score: 65, own: true) }
            if t.count >= 2, py.initials.contains(t) { return Hit(score: 60, own: true) }
            if t.count >= 2, py.full.contains(t) { return Hit(score: 55, own: true) }
        }
        if nameOnly { return nil }
        for a in f.aliases where find(t, in: a) != nil { return Hit(score: 45, own: true) }
        if !(part && t.contains(where: \.isNumber)) {
            for k in f.keys where find(t, in: k) != nil { return Hit(score: 40, own: true) }
        }
        if find(t, in: f.context) != nil { return Hit(score: 30, own: false) }
        return nil
    }

    // MARK: - 分组

    /// 有输入时的分组结果（正文命中不在这里，由调用方接在最后）。
    /// - 每组按分排、同分保持原顺序；`limit(组)` = 这一组列几条（展开了的组给大数）。
    /// - `topHit`：全部结果里分最高、且是名字级命中（≥ 60）的那一条单独放最前（同分按 PDF → 笔记 → 画板 → 习题 → 目录），
    ///   它那一组里不再重复；一共不到两条时不单列。
    public static func groups(_ fields: [Fields], query q: Query, mode: Mode?, topHit: Bool,
                       limit: (Section) -> Int) -> [Group] {
        guard !q.isEmpty else { return [] }
        let kinds = itemKinds(q, mode: mode)
        if kinds?.isEmpty == true { return [] }
        var bySection: [Section: [(score: Int, index: Int)]] = [:]
        var count = 0
        for i in fields.indices {
            let f = fields[i]
            guard f.kind != .content, kinds?.contains(f.kind) ?? true, let s = score(f, q) else { continue }
            bySection[Section.of(f.kind), default: []].append((s, i))
            count += 1
        }
        for k in bySection.keys {
            bySection[k]!.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        }
        var out: [Group] = []
        if topHit, count >= 2 {
            let best = bySection.compactMap { sec, list in list.first.map { (sec, $0) } }
                .min { a, b in a.1.score != b.1.score ? a.1.score > b.1.score : a.0 < b.0 }
            if let (sec, hit) = best, hit.score >= 60 {
                out.append(Group(section: .top, items: [hit.index], total: 1))
                bySection[sec]!.removeFirst()
            }
        }
        for sec in Section.allCases {
            guard let list = bySection[sec], !list.isEmpty else { continue }
            out.append(Group(section: sec, items: list.prefix(limit(sec)).map(\.index), total: list.count))
        }
        return out
    }

    // MARK: - 字符串工具

    /// 规整：不分大小写 / 变音符号 / 全半角，去掉标点、符号和空白；数字中间的「.」留着（「2.7」），
    /// 被去掉的一段两边都是数字时留一个空格（「7  3」→「7 3」，不粘成「73」）。
    public static func normalize(_ s: String) -> String {
        let cs = Array(fold(s))
        var out = ""
        out.reserveCapacity(cs.count)
        var dropped = false
        for i in cs.indices {
            let c = cs[i]
            let keep = c.isLetter || c.isNumber
                || (c == "." && i > 0 && i + 1 < cs.count && cs[i - 1].isNumber && cs[i + 1].isNumber)
            if keep {
                if dropped, c.isNumber, let last = out.last, last.isNumber { out.append(" ") }
                out.append(c)
                dropped = false
            } else {
                dropped = true
            }
        }
        return out
    }

    /// `t` 在 `s` 里第一次（满足数字边界的）出现的位置（按字算）；没有 = nil。
    /// 数字边界：`t` 以数字开头 → 前一个字不是数字、也不是紧跟在数字后的「.」；以数字结尾 → 后一个字不是数字、也不是「.数字」。
    public static func find(_ t: String, in s: String) -> Int? {
        guard !t.isEmpty else { return nil }
        let headDigit = t.first!.isNumber, tailDigit = t.last!.isNumber
        var from = s.startIndex
        while let r = s.range(of: t, range: from..<s.endIndex) {
            var ok = true
            if headDigit, r.lowerBound > s.startIndex {
                let prev = s[s.index(before: r.lowerBound)]
                if prev.isNumber { ok = false }
                else if prev == ".", s.index(before: r.lowerBound) > s.startIndex,
                        s[s.index(r.lowerBound, offsetBy: -2)].isNumber { ok = false }
            }
            if ok, tailDigit, r.upperBound < s.endIndex {
                let next = s[r.upperBound]
                if next.isNumber { ok = false }
                else if next == ".", s.index(after: r.upperBound) < s.endIndex,
                        s[s.index(after: r.upperBound)].isNumber { ok = false }
            }
            if ok { return s.distance(from: s.startIndex, to: r.lowerBound) }
            from = s.index(after: r.lowerBound)
        }
        return nil
    }

    /// 在「数字 ↔ 别的字」交界处拆开（数字里的「.」算数字：「2.7」是一块）。
    public static func split(_ s: String) -> [String] {
        let cs = Array(s)
        func isNum(_ i: Int) -> Bool {
            if cs[i].isNumber { return true }
            return cs[i] == "." && i > 0 && i + 1 < cs.count && cs[i - 1].isNumber && cs[i + 1].isNumber
        }
        var out: [String] = []
        var cur = ""
        var curNum: Bool?
        for i in cs.indices {
            let n = isNum(i)
            if let c = curNum, c != n { out.append(cur); cur = "" }
            cur.append(cs[i])
            curNum = n
        }
        if !cur.isEmpty { out.append(cur) }
        return out.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// `q` 的字是不是按顺序都出现在 `s` 里；是就返回中间跳过了几个字（越少越像）。
    static func subsequenceGaps(_ q: String, in s: String) -> Int? {
        var it = s.makeIterator()
        var gaps = 0
        var started = false
        for ch in q {
            var found = false
            while let c = it.next() {
                if c == ch { found = true; started = true; break }
                if started { gaps += 1 }
            }
            if !found { return nil }
        }
        return gaps
    }

    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    // MARK: - 拼音

    nonisolated(unsafe) private static var syllables: [Character: String] = [:]
    private static let lock = NSLock()

    /// 名字的拼音：汉字换成不带声调的全拼，字母数字照抄（已规整），标点空白去掉。没有汉字 = nil。
    public static func pinyin(of name: String) -> (full: String, initials: String)? {
        guard name.unicodeScalars.contains(where: isHan) else { return nil }
        var full = "", initials = ""
        lock.lock(); defer { lock.unlock() }
        for ch in name {
            if ch.unicodeScalars.count == 1, isHan(ch.unicodeScalars.first!) {
                let py: String
                if let c = syllables[ch] { py = c } else {
                    py = (String(ch).applyingTransform(.mandarinToLatin, reverse: false) ?? "")
                        .applyingTransform(.stripDiacritics, reverse: false)?
                        .lowercased().filter { $0.isASCII && $0.isLetter } ?? ""
                    syllables[ch] = py
                }
                full += py
                if let f = py.first { initials.append(f) }
            } else if ch.isLetter || ch.isNumber {
                let f = fold(String(ch))
                full += f
                initials += f
            }
        }
        return (full, initials)
    }

    private static func isHan(_ u: Unicode.Scalar) -> Bool {
        (0x4E00...0x9FFF).contains(u.value) || (0x3400...0x4DBF).contains(u.value) || (0x20000...0x2A6DF).contains(u.value)
    }

    // MARK: - 习题别名

    /// 章节名开头的序号：「第2章 极限」「第二章」→ "2"，「2.3 导数」→ "2.3"，「Chapter 4」→ "4"；没有 = nil。
    public static func ordinal(of chapter: String) -> String? {
        let s = fold(chapter).trimmingCharacters(in: .whitespaces)
        let ns = s as NSString
        if let m = ordinalCN.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: m.range(at: 1))
            if let n = Int(raw) { return String(n) }
            return chineseNumber(raw).map(String.init)
        }
        if let m = ordinalNum.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(with: m.range(at: 1))
        }
        return nil
    }
    private static let ordinalCN = try! NSRegularExpression(pattern: #"^第\s*([0-9一二三四五六七八九十百零〇两]+)\s*[章节篇部讲单元回课]"#)
    private static let ordinalNum = try! NSRegularExpression(pattern: #"^(?:chapter|chap\.?|ch\.?|§|lesson|unit)?\s*([0-9]+(?:\.[0-9]+)*)(?![0-9])"#)

    /// 「十二」→ 12、「二十」→ 20、「一百零五」→ 105（99 以上的够用就行）。
    static func chineseNumber(_ s: String) -> Int? {
        let digit: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5,
                                       "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0, cur = 0
        for ch in s {
            if let d = digit[ch] { cur = d }
            else if ch == "十" { total += (cur == 0 ? 1 : cur) * 10; cur = 0 }
            else if ch == "百" { total += (cur == 0 ? 1 : cur) * 100; cur = 0 }
            else { return nil }
        }
        total += cur
        return total > 0 ? total : nil
    }

    /// 一道题额外能被搜到的写法：题号是纯数字时，接在最深一级带序号的章节后面（第2章的第 7 题 →「2.7」）。
    public static func exerciseAliases(number: String, chapter: [String]) -> [String] {
        let n = number.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n.allSatisfy(\.isNumber) else { return [] }
        guard let ord = chapter.reversed().lazy.compactMap(ordinal(of:)).first else { return [] }
        return ["\(ord).\(n)"]
    }
}
