import Foundation
import Combine
import UniStore

/// 一个习题标签练的那一组题 + 练到哪了（`EXERCISE-PLAN.md §4.2`）。练习 / 列表两个视图共用这一份。
///
/// 题目集合是**快照**：打开时按范围取一次，之后库里变了（Agent 补答案、错题本里移出一道）只**就地刷新**
/// 已在里面的题、把新进范围的题接在末尾——不会有题在练着练着突然从眼前消失。
///
/// 切标签时窗格会把整个视图拆掉、切回来再建（同 Markdown 笔记），练到第几题、这一轮答过什么不能跟着丢，
/// 所以这份按「工作区 + 范围」存在 `shared` 里，App 活着期间一直在。
///
/// 平板（模式2，`EXERCISE-PLAN.md §10.4`）开同一组题用的也是**这一份**：两边开着同一组时作答 / 第几题 / 筛选
/// 天然同步。每做一次操作发一次 `changes`（谁改的、改了什么）——开着这份的标签一律重画，平板同步据它推给平板。
/// 库里的习题变了由这份自己订（`ExerciseWorkspace.exerciseChanges`，0.3 秒里并成一次）、自己刷，
/// 清掉的做题记录也在刷的时候对账去掉（清理方案 T13：原来标签视图替它刷、平板同步再替它刷，清记录还要调用方记得 `forgetAnswers`）。
///
/// 2026-12-06 从 App 的 `Window/Exercise/` 挪进 `UniCore`（清理方案 §2.3 第 5 条：App / MCP / Agent 都用它）；
/// 对工作区只认 `ExerciseWorkspace` 那几样，模块测试 `ExerciseDeckTests` 给假的工作区。
@MainActor
public final class ExerciseDeck {
    public enum Mode: Int { case practice = 0, list = 1 }

    /// 谁改的：Mac 本机（练习页 / 列表）、平板（`AppModel+Exercise`）、Agent / 链接把用户带到某一道题
    /// （`present`，`EXERCISE-PLAN.md §27`），还是库里变了（`reload`）。标签据它决定要不要抢键盘焦点。
    public enum Origin { case mac, pad, agent, library }
    /// 改了什么：只换了第几题（平板那边只发 `exIndex`），还是别的（重发整份 `exDeck`）。
    public enum Change { case index, content }
    /// 这一份变了：一次操作发一次（`perform` 里做的几步并成一次，改了内容的算 `.content`）。
    public let changes = PassthroughSubject<(origin: Origin, change: Change), Never>()

    /// 正在 `perform` 里：攒着，结束时发一次。`change` nil = 还什么都没变。
    private var batch: (origin: Origin, change: Change?)?

    /// 几步算一次操作（平板「重做这几道、从第 n 道练起」这种）：里面每一步的变化并成一次通知，来源记成 `origin`。
    public func perform(by origin: Origin, _ body: () throws -> Void) rethrows {
        if batch != nil { try body(); return }
        batch = (origin, nil)
        defer {
            let b = batch
            batch = nil
            if let c = b?.change { changes.send((origin, c)) }
        }
        try body()
    }

    private func notify(_ c: Change, by origin: Origin) {
        if let b = batch {
            batch = (b.origin, b.change == .content || c == .content ? .content : .index)
            return
        }
        changes.send((origin, c))
    }
    private var bag = Set<AnyCancellable>()

    /// 一道题显示的作答：写了什么、对不对（nil = 还没判：题目没答案没法判，或填空 / 主观题等自己判 / Agent 判）。
    /// 这一轮答的优先；这一轮没答、以前做过的，显示以前那次（用户 2026-10-11 定：做过的题直接显示上次结果）。
    public struct Answer: Equatable {
        public var response: ExerciseResponse
        public var correct: Bool?
        /// nil = 这一轮答的；否则是以前的作答从哪来。
        public var earlier: Exercise.Earlier? = nil
        /// 库里那一条（自己判 / 改判 / 让 Agent 批改要用它）。
        public var attemptId: String? = nil
        /// 谁判的（`ExerciseJudge`）。
        public var judgedBy: String = ""

        /// 选择题选中的键。
        public var chosen: Set<String> { response.keys }
    }

    public let scope: ExerciseScope
    private weak var workspace: (any ExerciseWorkspace)?
    public private(set) var items: [Exercise] = []
    public private(set) var stats: [String: ExerciseAttemptStats] = [:]
    public var mode: Mode = .practice
    /// 第几题（换题用 `go(to:by:)`）。
    public private(set) var index = 0
    /// 列表里选中的那几道（列表视图选中变了就写这里；`get_current_view` 告诉 Agent 用户选了哪几道）。
    public var selectedIds: [String] = []
    public private(set) var answers: [String: Answer] = [:]
    /// 填空 / 主观题还没交的输入（按题记）：翻到别的题再翻回来、切标签再切回来、退出 App 再打开，写了一半的不丢。
    /// 一个工作区共用一份、存在本机（`ExerciseDraftStore`，`EXERCISE-PLAN.md §35`）。
    public let drafts: ExerciseDraftStore
    /// 这一轮点过「再做一次」的题：以前的作答不再显示，等重新答。值 = 点的时候最近那次作答的 id（清记录对账用）。
    private var redoing: [String: String?] = [:]
    /// 顶上的两个开关（「只看没做过」/「重做上次做错的」，至多开一个）。换了就按它重取一份快照（`setFilter`）。
    public private(set) var filter: ExerciseFilter = .all
    /// 只看带这个标签的题（nil = 不限）。和上面的开关一起生效；平板不管它，只看到筛完的题。
    public private(set) var tagFilter: String?
    /// 这一组里出现过的标签（顶栏的下拉列表；多的在前）。
    public var availableTags: [String] { ExerciseTag.all(in: scopeItems) }
    /// 这一组（不管筛选）有哪些题：「重做上次做错的」要按全组数一数有几道（开关能不能点）。
    private var scopeItems: [Exercise] = []

    /// 这一组有没有「只看没做过」：错题本那一支没有（进了错题本的题一定做过，筛出来永远是空的）。
    /// 「重做上次做错的」哪一组都有——错题本里正好用它挑出还没做对的。
    public var offersUnansweredFilter: Bool { !scope.isMistakes }

    /// 这一组里上一次做错的有几道（`Exercise.lastResultWrong`；按库里的统计，这一轮刚答的也算进去了）。
    public var lastWrongCount: Int { scopeItems.filter { $0.lastResultWrong(stats[$0.id]) }.count }

    private static var decks: [String: ExerciseDeck] = [:]

    /// 这个工作区、这个范围的那一份（没有就建）。只取不刷：库变了这份自己会刷。
    /// `entering: true` = 用户这次是「进来」（侧栏点开 / 换到这一组、Agent 打开）：上一轮留着的、已出了范围的题
    /// （移出错题本 / 取消收藏 / 改了章节）这时才去掉（`EXERCISE-PLAN.md §4.2`「下次进来才不在」）。
    /// 这一份在 App 开着期间一直留在 `decks` 里，不在进来时去掉就要等退出重开——错题本行写 3、点进来却是 7 道。
    public static func shared(scope: ExerciseScope, workspace: any ExerciseWorkspace, entering: Bool = false) -> ExerciseDeck {
        let key = Self.key(workspace, scope)
        if let d = decks[key], d.workspace === workspace {
            if entering { d.reload(dropOutOfScope: true) }
            return d
        }
        let d = ExerciseDeck(scope: scope, workspace: workspace)
        decks[key] = d
        return d
    }

    /// 按工作区身份（库里的 workspace id；没有才退回路径）+ 范围作键：路径会因为改名 / 挪位置变。
    private static func key(_ ws: any ExerciseWorkspace, _ scope: ExerciseScope) -> String {
        ws.exerciseDeckKey + "|" + scope.key
    }

    /// 这个工作区的最后一扇阅读窗口关了：它的那几份一并放掉（原来一直留到退出，清理方案 P0-27）。
    /// 已经没有工作区的（`workspace` 是弱引用、早释放了）也顺手清掉。
    public static func forget(workspace ws: any ExerciseWorkspace) {
        ExerciseDraftStore.shared(key: ws.exerciseDeckKey).flush()
        decks = decks.filter { $0.value.workspace != nil && $0.value.workspace !== ws }
    }

    /// 还留着几份（界面测试用）。
    public static var liveCount: Int { decks.count }

    /// 这一份属于哪个工作区（平板同步按它认「是不是平板开着的那组」）。
    public var owner: (any ExerciseWorkspace)? { workspace }

    private init(scope: ExerciseScope, workspace: any ExerciseWorkspace) {
        self.scope = scope
        self.workspace = workspace
        drafts = ExerciseDraftStore.shared(key: workspace.exerciseDeckKey)
        stats = workspace.exerciseAttemptStats()
        scopeItems = workspace.exercises(in: scope)
        items = scopeItems.filter(passes)
        // 每次启动后第一次打开这一组：接着上次做的往下（App 开着期间切回来停在原来那题，这份一直在 `decks` 里）
        index = Exercise.resumeIndex(items, stats: stats)
        // 库里的习题变了（Agent 导入 / 补答案、收藏、移出错题本、删、清记录）→ 就地刷新。连着变（Agent 一道一道导）时
        // 0.3 秒里只刷一次：第一下马上刷（自己点收藏要当场见效），这段时间里后面再来的并成最后一次。
        workspace.exerciseChanges
            .throttle(for: .milliseconds(300), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] in self?.reload() }
            .store(in: &bag)
    }

    /// 换到第 `i` 题（不在范围里的不理）。
    public func go(to i: Int, by origin: Origin = .mac) {
        guard items.indices.contains(i), i != index else { return }
        index = i
        notify(.index, by: origin)
    }

    public var current: Exercise? { items.indices.contains(index) ? items[index] : nil }

    /// 把用户带到这一组的某处（Agent `open_exercises` / `unireader://open?ex=`，`EXERCISE-PLAN.md §27`）：
    /// 换筛选（`filter`）/ 标签（`tag`：nil = 不动，空串 = 不按标签筛）、停在某一道（`exerciseId`）、切练习 / 列表（`mode`）。
    /// 要停的那道在这一组里、却被筛选挡住了 → 先把筛选和标签都去掉。返回停没停到（这一组里没有这道 = false）。
    /// 整个过程算 Agent 改的、只发一次：开着的标签据 `.agent` 重画（不抢键盘焦点）。
    @discardableResult
    public func present(exerciseId: String?, mode m: Mode?, filter f: ExerciseFilter?, tag: String?) -> Bool {
        var found = true
        perform(by: .agent) {
            if let tag { setTagFilter(tag.isEmpty ? nil : tag) }
            if let f { setFilter(f) }
            if let id = exerciseId {
                if !items.contains(where: { $0.id == id }), scopeItems.contains(where: { $0.id == id }) {
                    filter = .all
                    tagFilter = nil
                    resnapshot()
                }
                if let i = items.firstIndex(where: { $0.id == id }) { index = i } else { found = false }
            }
            if let m { mode = m }
            notify(.content, by: .agent)
        }
        return found
    }

    private func passes(_ e: Exercise) -> Bool {
        filter.includes(e, stats: stats[e.id]) && (tagFilter.map { ExerciseTag.has(e, $0) } ?? true)
    }

    /// 换标签筛选：按新条件重取一份快照，尽量停在原来那道题上。
    public func setTagFilter(_ t: String?, by origin: Origin = .mac) {
        guard t != tagFilter, workspace != nil else { return }
        tagFilter = t
        resnapshotKeepingCurrent()
        notify(.content, by: origin)
    }

    /// 换筛选：按新条件重取一份快照，尽量停在原来那道题上。这一轮答过什么不丢。
    /// 换成「重做上次做错的」= 开始重做一轮（`startLastWrongRound`）。
    public func setFilter(_ f: ExerciseFilter, by origin: Origin = .mac) {
        guard f != filter, f != .unanswered || offersUnansweredFilter, workspace != nil else { return }
        filter = f
        if f == .lastWrong { startLastWrongRound(by: origin); return }
        resnapshotKeepingCurrent()
        notify(.content, by: origin)
    }

    /// 重做上次做错的（用户 2026-10-27 要的）：按**此刻**的统计重挑一遍上次做错的题，这一轮在它们上答过的清掉，
    /// 从第一道练起。以前的作答在这个开关下一律不显示（`answer(for:)`），所以挑出来的都等着重新作答。
    /// 这一轮答对的照旧留在眼前（不会突然消失），下次再挑就不在了——「做对一次就不用再做」。
    /// 开着这个开关时点「全部重做」也走这里（再挑一遍），而不是把这一轮答对的也拉回来重做。
    public func startLastWrongRound(by origin: Origin = .mac) {
        guard filter == .lastWrong, workspace != nil else { return }
        resnapshot()
        for e in items { answers[e.id] = nil }
        index = 0
        notify(.content, by: origin)
    }

    /// 重取快照，尽量停在原来那道题上（不在了回到第 0 道）。
    private func resnapshotKeepingCurrent() {
        let curId = current?.id
        resnapshot()
        index = curId.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
    }

    /// 按现在的筛选重取统计和快照。
    private func resnapshot() {
        guard let ws = workspace else { return }
        stats = ws.exerciseAttemptStats()
        scopeItems = ws.exercises(in: scope)
        items = scopeItems.filter(passes)
    }

    /// 库里变了：已在快照里的就地换成新内容（被删的去掉），新进范围、过得了筛选的接在末尾。
    /// 移出错题本 / 取消收藏 / 刚做过（「只看没做过」开着）的题这一轮都还留着——不会在眼前突然消失。
    /// `dropOutOfScope` = 重新进来（`shared(entering:)`）：出了范围的这时去掉，真删的照旧去掉。
    public func reload(dropOutOfScope: Bool = false) {
        guard let ws = workspace else { return }
        stats = ws.exerciseAttemptStats()
        feedbackByAttempt = [:]   // 库里变过（Agent 批改写了评语也走这里）：评语重新取
        let fresh = ws.exercises(in: scope)
        scopeItems = fresh
        let byId = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let curId = current?.id
        var next: [Exercise] = []
        for e in items {
            if let f = byId[e.id] { next.append(f) }
            else if !dropOutOfScope, let f = ws.exercise(id: e.id),
                    scope.documentId == nil || f.documentId == scope.documentId {
                next.append(f)        // 只是出了范围（移出错题本 / 取消收藏 / 改了章节）：这一轮留着
            }                         // 否则是真删了
        }
        let have = Set(next.map(\.id))
        next += fresh.filter { !have.contains($0.id) && passes($0) }
        items = next
        if let curId, let i = items.firstIndex(where: { $0.id == curId }) { index = i }
        index = min(index, max(0, items.count - 1))
        refreshRoundVerdicts(ws)
        // 点「再做一次」时那次作答已经清掉了（清记录）：不用再藏着以前的了，书上的作答还在的显示那条
        for (id, last) in redoing where last != nil && stats[id]?.lastId == nil { redoing[id] = nil }
        notify(.content, by: .library)
    }

    /// 这一轮答过的题按库里的对错刷一遍：Agent 批改了 / 答案补上重判了，眼前这一轮的结果跟着变。
    /// 库里已经没有的那条（做题记录清掉了，`ExerciseRecordClear` / MCP `clear_exercise_attempts`）：这一轮的作答、
    /// 没交的输入、「再做一次」的标记一并去掉，回到「没做过」（书上的作答还在的显示那条）。
    private func refreshRoundVerdicts(_ ws: any ExerciseWorkspace) {
        let ids = answers.values.compactMap(\.attemptId)
        guard !ids.isEmpty else { return }
        let rows = Dictionary(ws.exerciseAttempts(ids: ids).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (k, a) in answers {
            guard let id = a.attemptId else { continue }
            guard let r = rows[id] else {
                answers[k] = nil
                drafts[k] = nil
                redoing[k] = nil
                continue
            }
            answers[k]?.correct = r.correct
            answers[k]?.judgedBy = r.judgedBy
        }
    }

    /// 这道题要显示的作答（nil = 还没答，等着作答）：这一轮答的，否则以前那次
    /// （选择题 `Exercise.earlierAnswer`，填空 / 主观题 `Exercise.earlierResponse`）。
    public func answer(for e: Exercise) -> Answer? {
        if let a = answers[e.id] { return a }
        // 「重做上次做错的」：这一组都是要重做的题，以前那次不显示
        guard redoing[e.id] == nil, filter != .lastWrong else { return nil }
        if e.kind.isChoice {
            guard let p = e.earlierAnswer(stats[e.id]) else { return nil }
            // 那次作答的 id：练习页据它取演算的手写（选择题也能带手写，2026-11-10）
            let aid: String? = { if case .book = p.from { return stats[e.id]?.markedId } else { return stats[e.id]?.lastId } }()
            return Answer(response: ExerciseResponse(keys: p.chosen), correct: p.correct, earlier: p.from, attemptId: aid)
        }
        guard let p = e.earlierResponse(stats[e.id]) else { return nil }
        return Answer(response: p.response, correct: p.correct, earlier: p.from, attemptId: p.attemptId, judgedBy: p.judgedBy)
    }

    /// 交卷（选择题）：见下面那个。平板只交选择题（`exAct` 0）。
    @discardableResult
    public func submit(_ chosen: Set<String>, elapsedMs: Int, id: String? = nil, by origin: Origin = .mac) throws -> Answer? {
        try submit(ExerciseResponse(keys: chosen), elapsedMs: elapsedMs, id: id, by: origin)
    }

    /// 交卷：判题、记一次作答（答错进错题本由库那边同一个事务做）。`id` = 交哪一道（平板交的是它屏幕上那道，
    /// 不一定是这一份此刻的当前题）；nil = 当前题。不在这一组里的题、什么都没写的不收。
    /// 填空能程序判对的直接判（`Exercise.autoJudge`），其余的、主观题记成「还没判」等自己判或 Agent 判。
    /// 作答没记进库就抛错，这一份也不当作答过（不然显示成做过、重开就没了）。
    @discardableResult
    public func submit(_ r: ExerciseResponse, elapsedMs: Int, id: String? = nil, by origin: Origin = .mac) throws -> Answer? {
        let target = id.map { i in items.first { $0.id == i } } ?? current
        guard let e = target, !r.isEmpty(e.kind), let ws = workspace else { return nil }
        let correct = e.autoJudge(r)
        let aid = try ws.recordExerciseAttempt(id: e.id, kind: e.kind, response: r, correct: correct, elapsedMs: elapsedMs)
        let a = Answer(response: r, correct: correct, attemptId: aid)
        answers[e.id] = a
        drafts[e.id] = nil
        refreshStats(e.id, ws)
        notify(.content, by: origin)
        return a
    }

    /// 自己判 / 改判（填空 / 主观题，`EXERCISE-PLAN.md §11.3`）：判的是这道题眼下显示的那次作答，后判的为准，判错进错题本。
    /// 一条作答的评语（批改时写的，统计里不带）。同一条作答只查一次库，`reload` 时作废——
    /// 原来练习页每次刷新（每打一个字、每次翻题）都同步查一次库（清理方案 P0-30）。
    public func feedback(attemptId: String) -> String {
        if let f = feedbackByAttempt[attemptId] { return f }
        let f = workspace?.exerciseAttempt(id: attemptId)?.feedback ?? ""
        feedbackByAttempt[attemptId] = f
        return f
    }
    private var feedbackByAttempt: [String: String] = [:]

    public func judge(_ e: Exercise, correct: Bool) throws {
        guard let a = answer(for: e), let aid = a.attemptId, let ws = workspace else { return }
        guard try ws.judgeExerciseAttempt(id: aid, correct: correct, by: ExerciseJudge.bySelf, feedback: nil) else { return }
        if answers[e.id] != nil {
            answers[e.id]?.correct = correct
            answers[e.id]?.judgedBy = ExerciseJudge.bySelf
        }
        refreshStats(e.id, ws)   // 显示的是以前那次时，对错在统计里
        notify(.content, by: .mac)
    }

    /// 刚交卷 / 判过的这道题：统计按库重读（与整表汇总同一份 SQL，清理方案 64.4；原来交卷后在这里手工累加，
    /// 统计加了字段就会悄悄漏掉）。读不出来就留着原来的，这一轮的作答照样显示。
    private func refreshStats(_ id: String, _ ws: any ExerciseWorkspace) {
        if let s = ws.exerciseAttemptStats(ids: [id])[id] { stats[id] = s }
    }

    /// 「再做一次」：这道题当作没答过重新来（这一轮的、以前的作答都先不显示），库里的记录不动。
    public func retry() {
        guard let e = current else { return }
        redo([e.id])
    }

    /// 批量重做（用户 2026-10-11 要的：列表多选右键 / 顶栏「全部重做」）：同「再做一次」，一次几道。
    /// 重练错题 = 在错题本（或它底下某本书 / 某一章）里点「全部重做」。
    /// 只管这一轮（App 开着期间），退出重开后做过的题照旧显示上次结果。
    public func redo(_ ids: [String], by origin: Origin = .mac) {
        for id in ids {
            answers[id] = nil
            drafts[id] = nil
            redoing[id] = .some(stats[id]?.lastId)
        }
        notify(.content, by: origin)
    }

    /// 这一组里有没有正显示着作答的题（「全部重做」能不能点）。
    public var hasShownAnswers: Bool { items.contains { answer(for: $0) != nil } }

    /// 这一轮做了几道、对几道（顶栏那行字）。
    public var sessionSummary: (done: Int, correct: Int) {
        (answers.count, answers.values.filter { $0.correct == true }.count)
    }
}
