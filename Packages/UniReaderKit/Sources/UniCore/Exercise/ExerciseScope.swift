import Foundation
import UniStore

/// 习题标签的范围（练哪一组题）与顶栏筛选（原 `Exercise.swift`，清理方案 T13 拆）。

// MARK: - 标签页里的筛选

/// 习题标签顶上的筛选：「只看没做过」「重做上次做错的」两个开关，至多开一个（用户 2026-10-11 / 10-27 定）。
/// 侧栏管「哪一组题」（全部 / 错题本 / 收藏 / 书 / 章，错题本和收藏都能按书 → 章展开），顶栏只管做题进度；
/// 原先的「错题 / 收藏」两项和侧栏重复（同一组题两条路能到）、在错题本里又毫无意义，已去掉。
/// 值即线上 `exDeck.filter`；`2` / `3` 是去掉的那两项，不再用、不许再分配（`PROTOCOL.md §4.9`）。
public enum ExerciseFilter: Int, CaseIterable {
    case all = 0
    case unanswered = 1
    /// 重做上次做错的（2026-10-27，`EXERCISE-PLAN.md §12.2`）：只留上一次结果是错的题，这一轮都当没答过。
    case lastWrong = 4

    /// `s` = 这道题的作答统计（nil = 没做过；做过几次含书上的作答）。
    public func includes(_ e: Exercise, stats s: ExerciseAttemptStats?) -> Bool {
        switch self {
        case .all: return true
        case .unanswered: return (s?.attempts ?? 0) == 0
        case .lastWrong: return e.lastResultWrong(s)
        }
    }
}

// MARK: - 标签页范围

/// 一个习题标签练的是哪一组题（标签的身份，`EXERCISE-PLAN.md §4.1`）：**哪一份清单 × 在哪**。
/// 清单 = 全部 / 错题本 / 收藏；位置 = 不限 / 某本书 / 某一章（错题本和收藏都能按书 → 章展开，用户 2026-10-11 要的）。
/// 原来是九个平铺的 case（两维的乘积），每个属性都要九路 `switch`（清理方案 T13 改成两维）。
/// 🔴 `key` 的字符串格式不变：安卓 `ExScope`、`PROTOCOL.md §4.9` 的契约，标签存档也存它。
public struct ExerciseScope: Hashable {
    /// 哪一份清单。
    public enum List: Hashable, CaseIterable { case all, mistakes, starred }
    /// 在哪：不限 / 一本书（或不关联 PDF 的那一支，id = `looseId`）/ 一本书的某一章（含它下面的各小节；路径为空 = 这本书里没设章节的那些题）。
    public enum Place: Hashable {
        case anywhere
        case document(String)
        case chapter(String, [String])
    }

    public var list: List
    public var place: Place

    public init(_ list: List, _ place: Place = .anywhere) {
        self.list = list
        self.place = place
    }

    // 原来九个 case 的写法（构造处照旧这么写）
    public static let all = ExerciseScope(.all)
    public static let wrong = ExerciseScope(.mistakes)
    public static let starred = ExerciseScope(.starred)
    public static func document(_ id: String) -> ExerciseScope { ExerciseScope(.all, .document(id)) }
    public static func chapter(_ id: String, _ path: [String]) -> ExerciseScope { ExerciseScope(.all, .chapter(id, path)) }
    public static func wrongDocument(_ id: String) -> ExerciseScope { ExerciseScope(.mistakes, .document(id)) }
    public static func wrongChapter(_ id: String, _ path: [String]) -> ExerciseScope { ExerciseScope(.mistakes, .chapter(id, path)) }
    public static func starredDocument(_ id: String) -> ExerciseScope { ExerciseScope(.starred, .document(id)) }
    public static func starredChapter(_ id: String, _ path: [String]) -> ExerciseScope { ExerciseScope(.starred, .chapter(id, path)) }

    /// 同一份清单换个位置（侧栏 / 改章节后把标签挪过去）。
    public func at(_ p: Place) -> ExerciseScope { ExerciseScope(list, p) }

    /// 侧栏 / 标签页选中键的前缀（同 `BoardNote.rowPrefix` 的口径）。
    public static let rowPrefix = "ex:"

    /// 不关联 PDF 的题（`document_id` 为空，§33）在范围里占的「文档 id」：`.chapter(looseId, ["分组名", …])`
    /// = 一个分组（章节路径第一级就是分组名）、`.chapter(looseId, [])` = 没分组的那些、`.document(looseId)` = 全部不关联 PDF 的题。
    /// 文档 id 都是 UUID，撞不上；不含冒号（范围键靠冒号分段）。🔴 安卓 `ExScope.LOOSE_ID` 同值（平板模式2 的范围键原样过线）。
    public static let looseId = "-"

    /// 这个范围是不是不关联 PDF 的那一支。
    public var isLoose: Bool { ownerId == Self.looseId }

    /// 范围里写的那个「文档 id」原样：一本书的 id，或 `looseId`；不限位置 → nil。
    public var ownerId: String? {
        switch place {
        case .anywhere: return nil
        case .document(let id), .chapter(let id, _): return id
        }
    }

    /// 这个范围属于哪本书（不限位置、不关联 PDF 的那一支都不属于哪本书）。
    public var documentId: String? { ownerId.flatMap { $0 == Self.looseId ? nil : $0 } }

    /// 章节路径（只有「某一章」有）。
    public var chapterPath: [String]? {
        if case .chapter(_, let p) = place { return p }
        return nil
    }

    /// 不关联 PDF 的那一支里的章节路径（第一级 = 分组名）；别的范围 → nil。
    public var loosePath: [String]? { isLoose ? chapterPath : nil }

    /// 错题本这一支（错题本本身和它按书 / 按章展开的几级）：默认都在**一个错题标签**里换（`TabsModel.openExercises`）。
    public var isMistakes: Bool { list == .mistakes }

    /// 这一组在侧栏 / ⌘P 快速打开里的图标（SF Symbols 名）。
    public var symbolName: String {
        switch place {
        case .anywhere:
            switch list {
            case .all: return "checklist"
            case .mistakes: return "xmark.circle"
            case .starred: return "star"
            }
        case .document: return "doc.questionmark"
        case .chapter(let id, let path):
            if id == Self.looseId, path.count == 1 { return "folder" }   // 分组那一行
            return path.isEmpty ? "questionmark.folder" : "list.bullet.indent"
        }
    }

    private static func listKey(_ l: List) -> String {
        switch l {
        case .all: return "all"
        case .mistakes: return "wrong"
        case .starred: return "starred"
        }
    }

    /// 范围键：不限位置 = `all` / `wrong` / `starred`；有位置 = 清单前缀（全部没有前缀，错题本 `wrong:`、收藏 `starred:`）
    /// + `doc:<id>` 或 `chap:<id>:<路径的 JSON>`（文档 id 是 UUID、不含冒号，之后整段是路径）。
    public var key: String {
        let prefix = list == .all ? "" : Self.listKey(list) + ":"
        switch place {
        case .anywhere: return Self.listKey(list)
        case .document(let id): return prefix + "doc:" + id
        case .chapter(let id, let path): return prefix + "chap:" + id + ":" + LibraryStore.chapterText(path)
        }
    }

    public init?(key: String) {
        if let l = List.allCases.first(where: { Self.listKey($0) == key }) { self.init(l); return }
        var rest = Substring(key), list = List.all
        for l in [List.mistakes, .starred] where rest.hasPrefix(Self.listKey(l) + ":") {
            rest = rest.dropFirst(Self.listKey(l).count + 1)
            list = l
            break
        }
        if rest.hasPrefix("chap:") {
            let r = rest.dropFirst(5)
            guard let colon = r.firstIndex(of: ":") else { return nil }
            let id = String(r[..<colon])
            guard !id.isEmpty else { return nil }
            self.init(list, .chapter(id, LibraryStore.chapterPath(String(r[r.index(after: colon)...]))))
            return
        }
        guard rest.hasPrefix("doc:"), rest.count > 4 else { return nil }
        self.init(list, .document(String(rest.dropFirst(4))))
    }

    /// 和书并列的那一级（侧栏能拖、顶层顺序里占一个位置）：一本书，或不关联 PDF 的一个分组 / 「未分组」那一行（§33）——
    /// 顶层、错题本底下、收藏底下都算。书底下的章节、分组底下的章节不算。
    public var isBookLevel: Bool {
        switch place {
        case .anywhere: return false
        case .document(let id): return id != Self.looseId
        case .chapter(let id, let path): return id == Self.looseId && path.count <= 1
        }
    }

    /// 这一行在顶层顺序（`exercise_order`）里用的键：错题本 / 收藏底下的书和分组跟着顶层那一行排，键去掉清单前缀。
    public var topLevelKey: String { ExerciseScope(.all, place).key }

    public var rowID: String { Self.rowPrefix + key }
    public init?(rowID: String) {
        guard rowID.hasPrefix(Self.rowPrefix) else { return nil }
        self.init(key: String(rowID.dropFirst(Self.rowPrefix.count)))
    }

    public func includes(_ e: Exercise) -> Bool {
        let inList: Bool
        switch list {
        case .all: inList = true
        case .mistakes: inList = e.wrong
        case .starred: inList = e.starred
        }
        guard inList else { return false }
        switch place {
        case .anywhere: return true
        case .document(let id): return e.ownerId == id
        case .chapter(let id, let path): return e.ownerId == id && Self.chapterContains(path, e.chapter)
        }
    }

    /// 章节 `scope` 管不管得着挂在 `chapter` 的题：空路径只管没设章节的；否则 = 它自己或它下面的小节。
    public static func chapterContains(_ scope: [String], _ chapter: [String]) -> Bool {
        scope.isEmpty ? chapter.isEmpty : chapter.starts(with: scope)
    }
}
