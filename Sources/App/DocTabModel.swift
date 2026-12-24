import Combine
import Foundation
import PDFKit
import UniCore
import UniStore
import UniSync

/// **一个标签页的完整状态与落库**（多标签方案见 `archive/MAC-TABS-PLAN.md`）。
///
/// 这些代码原本散在 SwiftUI 窗口根视图里，靠十几条 `.onChange` 驱动。搬到这里的理由只有一条，
/// 但它是硬的：
///
/// 🔴 **落库不能押在视图生命周期上。** 多标签之后「一个标签 = 今天的一个窗口」，而后台标签
/// **没有视图在跑**——平板往后台标签写一笔、AI 面板绑到后台标签，若落库仍挂在
/// 视图的 `.onChange` 上就会静默丢数据。本类的订阅在 `init` 里建、在 `close()` 里断，
/// 与「这个标签当前可不可见」完全无关。
///
/// （本项目已被视图生命周期坑过两次——关窗用的零尺寸隐形视图「SwiftUI 根本不创建」，
/// 与「`onDisappear` 在窗口建立过程中空放一次」——所以也没走「给每个标签挂一个
/// 隐形视图替它跑 onChange」那条捷径。前者随 2026-09-01 的 AppKit 窗口层迁移一并删除，
/// 教训仍然成立：**别把落库押在视图生命周期上**。）
///
/// 与 `DocSession` 的分工：`DocSession` 是**运行时状态**（当前 PDF / 笔迹 / 选区 / 滚动锚点，
/// 阅读区和平板广播都读它）；本类是**这个标签的账房**（加载、增量对账落库、进度存取、
/// 工作区登记），不参与渲染。
@MainActor
final class DocTabModel: ObservableObject, Identifiable {
    /// 标签身份 = 会话身份 = 窗口身份（`ReaderWindowController.windowId`）。跨模块记账（`AppModel.sessions`、平板 `docs`）都按这个 id 走。
    let id: UUID
    let session: DocSession

    let app: AppModel
    let workspace: WorkspaceManager
    private var bag = Set<AnyCancellable>()

    /// 这个标签在显示什么（nil = 空标签）。🔴 **只存这一个**（清理方案 65.2）：原来是 7 个互斥的可选属性
    /// （`docID / noteRef / boardID / exerciseScope / showsSchedule / webDocID / imageRef`），「互斥」靠每个 `open…` 先 `select(nil)`
    /// 与六处七项相或的判断维持；现在由类型保证，下面那 7 个名字是由它算出的只读属性。
    ///
    /// 换内容前要结清的（PDF 的落库与进度、画板的落库）照旧由 `select(nil)` / `leaveBoard()` 先做，再给它赋值。
    /// 只由 `DocTabModel` 自己（含 `+Board` 扩展）写；别处换内容走 `select` / `open…`。
    @Published var content: TabContent? {
        didSet { contentDidChange(from: oldValue) }
    }

    /// 本标签当前显示的库文档 id。
    var docID: String? { if case .pdf(let id)? = content { return id } else { return nil } }
    /// 本标签当前显示的 **Markdown 笔记**（v15，`MARKDOWN-NOTES-PLAN.md`）：源 + 源内相对路径。
    /// 显示它时全项目按 PDF 记账的地方（平板 `docs` 广播 / MCP / 参考窗 / 笔架 / 草稿纸）看到的是一个**空标签**。
    var noteRef: NoteRef? { if case .markdown(let r)? = content { return r } else { return nil } }
    /// 本标签当前显示的**画板笔记**（v16，`BOARD-NOTE-PLAN.md`）。会话里的状态在 `session.board`；
    /// `staged` 为真时只记了身份、还没装（冷启动恢复的后台标签）。
    var boardID: UUID? { if case .board(let id)? = content { return id } else { return nil } }
    /// 本标签当前显示的**习题**（v20，`EXERCISE-PLAN.md §4.1`）：练哪一组题。
    var exerciseScope: ExerciseScope? { if case .exercises(let s)? = content { return s } else { return nil } }
    /// 本标签显示的是**日程**（v26，`SCHEDULE-PLAN.md §4`）。一扇窗口至多一个日程标签（`TabsModel.openSchedule`）。
    var showsSchedule: Bool { if case .schedule? = content { return true } else { return false } }
    /// 本标签显示的**网页**（静态 HTML 课件，`WEB-DOC-PLAN.md §3`）：`web_doc.id`。
    var webDocID: String? { if case .web(let id)? = content { return id } else { return nil } }
    /// 本标签显示的**图片**（笔记目录里的图片文件，2026-12-03 用户定：直接开成标签）：源 + 源内相对路径。
    var imageRef: NoteRef? { if case .image(let r)? = content { return r } else { return nil } }

    /// 内容换了之后跟着变的会话状态与平板广播（原来挂在 `noteRef` / `exerciseScope` 各自的 `didSet` 上）。
    private func contentDidChange(from old: TabContent?) {
        let oldNote: NoteRef? = { if case .markdown(let r)? = old { return r } else { return nil } }()
        if noteRef != oldNote {
            session.markdownRef = noteRef
            app.broadcastDocs()   // 平板标签栏用笔记名当这个标签的名字
            if (oldNote == nil) == (noteRef == nil) {
                // 从一篇换到另一篇：`boards` 不变，只把新那篇的正文发给平板（`PROTOCOL.md §4.10`）
                app.broadcastMarkdownNote(force: true)
            } else {
                session.showsMarkdown = noteRef != nil
                app.broadcastBoards()   // 平板据 `boards.kind = 1` 切到 Markdown 阅读，紧跟着收到正文（`mdNote`）
            }
        }
        let key = exerciseScope?.key ?? ""
        if key != session.exerciseScopeKey {
            session.exerciseScopeKey = key
            app.broadcastBoards()   // 平板据 `boards.kind = 3` 跟随显示这一组（`EXERCISE-PLAN.md §10.4`）
        }
    }

    /// 「同目录 / 分组共用一个标签」：这个标签是哪一类、哪个目录的**共用标签**（侧栏单击在它里面换内容）。
    /// nil = 独立标签（⌘ 单击 / 右键「在新标签页中打开」开的、或冷启动恢复出来的）。只在运行期记，不落盘。
    /// 见 `TabsModel.openShared`、设置「同一目录下共用一个标签」。
    var shareKey: String?
    /// 网页标签里正在显示的那一页的 HTML 标题（`WebDocView` 报上来，带上网页 id：换了别的网页就不算数）。
    /// 工具栏的窗口标题用它（`ReaderWindowController.refreshTitle`，2026-11-28 用户定：网页标题用 HTML 的）。
    @Published var webPageTitle: (webId: String, title: String)?
    /// 待日程页处理的「去某一天 / 选中某一件」（打开日程时带的）：日程页在就当场送到，还没建就存着、建的时候按它摆。
    let scheduleFocus = PendingEvent<ScheduleFocus>()
    /// 网页标签还没建视图时，要它头一回停在哪一页 / 哪个锚点（MCP `open_web_page` 带路径或锚点）；带着网页 id，换了别的网页就不算数。
    var pendingWebTarget: (webId: String, target: WebTarget)?
    /// 日程页此刻看的是哪一天、选中了哪一件（日程页写，MCP `get_current_view` / Agent 上下文读）。
    var scheduleShownDay = ""
    var scheduleSelectedItem: String?
    /// 选中但所有路径失效 → 显示重定位提示。
    @Published var missingDoc: LibDocument?
    /// 同路径内容被替换（hash 与入库版本不符）待确认。
    @Published var hashMismatch: HashMismatch?
    /// 正在算 hash 入库（导入 / 重定位）→ 阅读区顶部显示「正在索引…」。
    @Published var isHashing = false

    /// **只记下了要开哪篇、还没真装**（懒装载）。
    ///
    /// 「装」= 打开 PDF + 解目录 + 把这篇的笔迹/注解/高亮/AI 会话/草稿纸全读进来。2026-09-02 实测
    /// 一篇 586 页、3506 条笔记的书要 0.33s（冷盘上还要再加 0.6s，见 `HISTORY.md` 同日那条剖析），
    /// 而冷启动 `restoreTabs` 会一口气恢复一组标签——**一扇窗里只有一个看得见**，其余全是白装。
    /// 现在只装活动那一个，其余等切过去再装（同安卓模式1 早就有的懒装载）。
    var staged = false

    /// 本标签是不是窗口里**正显示着**的那个（由 `TabsModel` 维护）。
    /// 🔴 `load()` 只在自己是活动标签时才 `app.setActive` —— 否则冷启动恢复一组标签时，
    /// 每装载一个后台标签就把平板抢过去一次，最后平板跟着的是恢复顺序里的最后一篇而不是用户那篇。
    var isActive = false

    /// 标签栏上显示的标题：会话标题为空（空标签 / 路径失效）时退回库里的文档名，再退回「新标签页」。
    var tabTitle: String {
        if let ref = noteRef { return ref.title }
        if let ref = imageRef { return ref.fileName }
        if showsSchedule { return L("Schedule") }
        if let wid = webDocID { return workspace.webDocs.first { $0.id == wid }?.title ?? L("Web Page") }
        if let sc = exerciseScope { return workspace.exerciseScopeTitle(sc) }
        if let b = session.board { return b.displayName }
        if let bid = boardID { return workspace.boards.first { $0.id == bid }?.displayName ?? L("Untitled Board") }
        if !session.title.isEmpty { return session.title }
        if let d = missingDoc { return d.title }
        if let id = docID, let d = workspace.document(id: id) { return d.title }
        return L("New Tab")
    }

    /// 什么都没装的空标签（PDF / Markdown / 画板 / 习题都没有）：打开新内容时就地复用它。
    var isEmptyTab: Bool {
        content == nil
    }

    /// 侧栏 / 标签栏用的选中键（同侧栏 `SidebarNode.rowID`，都是 `TabContent.rowID`）。
    var rowID: String? { content?.rowID }

    /// 「同路径换内容」待确认：文件存在但 hash 与入库版本不符（用户原地覆盖了 PDF）。
    struct HashMismatch: Identifiable {
        let docId: String; let path: String; let newHash: String
        var id: String { docId }
    }

    var lastProgressSave = Date.distantPast
    private var progressSaveTask: Task<Void, Never>?   // 节流窗内被丢变化的尾随补存
    private(set) var closed = false
    /// 画板后台装载的口令（`DocTabModel+Board.loadBoard`）：换了别的内容 / 重装时作废，晚到的结果不落进来。
    var boardLoadToken = UUID()
    /// 本次装载完成时 `session.scrollAnchor` 的序号（进度排查用，见 `DiagLog.progress`）。
    /// 存进度时用的锚点若 **≤ 这个数**，说明它是**上一篇**留下来的——换文档时 `scrollAnchor`
    /// 没人清，而新文档的库里进度若正好是 p1 顶端（`load` 里那条 `page > 0 || frac > 0` 不成立）
    /// 就不会发新锚点。真出现就在日志里带「⚠️ 锚点早于本次装载」，一眼可辨。
    var anchorSeqAtLoad = 0

    deinit { DiagLog.ws("标签释放") }

    init(app: AppModel, workspace: WorkspaceManager) {
        let s = DocSession()
        self.session = s
        self.id = s.id
        self.app = app
        self.workspace = workspace
        // 必须在 register 之前：AppModel 要经会话找到工作区，才知道该把哪个书库广播给平板。
        s.workspace = workspace
        app.register(s)
        bind()
    }

    // MARK: - 订阅（替代原先 SwiftUI 窗口根视图的十几条 .onChange）

    /// 把一条 `@Published` 接成「与 SwiftUI `onChange` 等价」的订阅。
    ///
    /// 🔴 三个修饰符一个都不能少，理由各不相同：
    ///
    /// · **`removeDuplicates()`** —— `@Published` 的 publisher **每次赋值都发**，不比相等性；
    ///   `onChange` 只在值真变了才触发。少了它，赋同值也会跑一遍全量对账。
    ///   **必须排在 `dropFirst()` 前面**：这样首值也参与比较，「赋一个与初值相同的值」才不会
    ///   因为它恰好是去重流的第一个元素而漏网。
    ///
    /// · **`dropFirst()`** —— `$x` 在订阅瞬间会先发一次当前值，`onChange` 不会。
    ///
    /// · **`receive(on: DispatchQueue.main)`** —— 最要命的一条：`@Published` 是在 **`willSet`**
    ///   发送的，同步回调里 `session.x` 读到的还是**旧值**，而下面这些 `persist*` /
    ///   `app.broadcast*` 全都直接读 `session.x`。异步跳一拍、等值落定之后再跑，语义才与
    ///   `onChange` 一致。顺带还解决了「在 willSet 里反手改另一个 `@Published`」的重入问题。
    ///
    /// ⚠️ 与 `onChange` 唯一的语义差：**同一轮里对同一个属性赋 N 次值 = N 次回调**
    /// （`onChange` 会合并成一次带最终值的回调）。因为异步跳拍，这 N 次读到的都是同一份最终状态，
    /// 而所有 `persist*` 都是幂等的增量对账，所以多跑的那几次只是空扫描，不会写错。
    /// 实际会重复的只有 `readZoom`（`load` 里先置 1 再套用库里的值）这种，无伤。
    func on<P: Publisher>(_ pub: P,
                                  _ action: @escaping (DocTabModel) -> Void)
    where P.Output: Equatable, P.Failure == Never {
        pub.removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.closed else { return }
                    action(self)
                }
            }
            .store(in: &bag)
    }

    /// 会话的变化**不转发**给本对象（清理方案 66.4）：要画会话的（窗格、标题栏、Inspector、OCR 面板）直接订会话，
    /// 原来一路转发到标签再到窗口，窗格同一次变化收三遍。这里只订「要落库 / 要告诉平板」的那些，按主题分几组（顺序同原来）。
    private func bind() {
        bindReadingPosition()
        bindLibraryEvents()
        bindInk()
        bindAnnotations()
        bindScratchAndBoards()
    }

    /// 翻页 / 滚动 / 缩放：存阅读进度、告诉平板。
    private func bindReadingPosition() {
        on(session.$currentPageIndex) { s in
            s.app.sessionChanged(s.session)
            s.saveProgress(why: "翻页")   // 翻页即存，避免只靠节流/关窗丢进度
        }
        // 锚点走**回调**而不是 `@Published`（红线在 `DocSession.scrollAnchor` 上）：本机滚动每帧
        // 发一次，挂在 `objectWillChange` 上就是每帧把整扇窗标脏。这两件事都不刷新视图，所以
        // 同步调即可 —— `emitAnchor` 是**先赋值后回调**，此刻 `session.scrollAnchor` 已是新值，
        // 不存在 `on(...)` 当年非要 `receive(on:)` 才能绕开的那个「willSet 里读到旧值」问题。
        session.onAnchorChanged = { [weak self] _ in
            guard let self, !self.closed else { return }
            self.app.macScrolled(self.session)
            self.saveProgressThrottled(self.session.scrollAnchor, why: "滚动")
        }
        on(session.$readZoom) { s in
            // 缩放变化也存（含 restore 后手动缩放）
            s.saveProgressThrottled(s.session.scrollAnchor, why: "缩放")
        }
    }

    /// 回收站放回、自建目录 / 回顾点变了：本篇的从库里重读；目录来源切换。
    private func bindLibraryEvents() {
        // 回收站放回了本篇的批注（MCP `delete_annotations` 删的那类条目）：恢复只写库，开着的标签得重新装载才看得见
        NotificationCenter.default.publisher(for: Trash.annotationsRestored, object: workspace)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] n in
                MainActor.assumeIsolated {
                    guard let self, !self.closed, let id = n.userInfo?["documentId"] as? String,
                          id == self.session.documentId else { return }
                    self.reloadAnnotations()
                }
            }
            .store(in: &bag)
        // 自建目录 / 回顾点变了（Inspector、阅读区、MCP、回收站放回都只写库再发通知）：本篇的就从库里重读
        workspace.events
            .receive(on: DispatchQueue.main)
            .sink { [weak self] e in
                MainActor.assumeIsolated {
                    guard let self, !self.closed, let id = self.session.documentId else { return }
                    switch e {
                    case .customTOCChanged(let doc) where doc == id: self.loadCustomTOC(documentId: id)
                    case .reviewMarksChanged(let ids) where ids.isEmpty || ids.contains(id): self.loadReviewMarks(documentId: id)
                    default: break
                    }
                }
            }
            .store(in: &bag)
        on(session.$tocShowsPDF) { s in s.session.applyTOC(); s.app.broadcastTOC() }
    }

    /// 笔迹与图层：增量落库、按页装卸、和平板对账。
    private func bindInk() {
        on(session.$strokes) { s in
            s.persistInk()               // 笔画完成/擦除/框选移动时增量落库（liveStroke 变化不触发）
            s.app.syncPadMirror(s.session)   // 平板跟随的是本标签：和平板那份比，纯追加只发新增的（清理方案 66.8）
        }
        // 阅读区 settle 后报实化范围 → 装缺的页、卸远的页（`InkWindow`）。不是 @Published，一次 settle 一发。
        session.inkWindowRequests
            .receive(on: DispatchQueue.main)
            .sink { [weak self] range in
                MainActor.assumeIsolated {
                    guard let self, !self.closed else { return }
                    Probe.time(.inkWindow) { self.ensureInkWindow(realized: range) }   // 自测：按页装卸笔迹在主线程上花多少
                }
            }
            .store(in: &bag)
        // 平板要对某页动手（擦除/框选/粘贴）而那页还没装：同步补读那一页。
        session.inkEnsureLoaded = { [weak self] page in
            guard let self, !self.closed else { return }
            self.ensureInkPageLoaded(page)
        }
        on(session.$inkLayers) { s in
            s.persist(AnnotationTracks.inkLayers)   // 新建/改名/改色/改可见性/重排序时增量落库
            s.app.broadcastLayers()
            // 可见性变化会改变发给平板的笔迹（只发可见图层的），但 `session.strokes` 没变、上面那条不响——这里也对账一次
            s.app.syncPadMirror(s.session)
        }
        on(session.$activeLayerID) { s in
            s.app.broadcastLayers()      // 当前作画图层变化也同步给平板
        }
    }

    /// 文字批注 / 笔记类型 / 高亮 / 图片笔记 / 书签：增量落库、镜像给平板。
    private func bindAnnotations() {
        on(session.$textNotes) { s in
            s.persist(AnnotationTracks.textNotes)   // 文字注解新建/编辑/删除时增量落库
            s.app.syncPadMirror(s.session)   // 平板的圆形标记 + 选区批注底色
        }
        on(session.$noteTypes) { s in
            s.app.syncPadMirror(s.session)   // 类型改色 / 改图标 / 删除：notes 尾部带类型色与图标、marks 带批注底色
        }
        on(session.$highlights) { s in
            s.persist(AnnotationTracks.highlights)   // 高亮新建/改色/删除时增量落库
            s.app.syncPadMirror(s.session)   // 平板自己画高亮（模式2 的页图不带）
        }
        on(session.$imageNotes) { s in
            s.persist(AnnotationTracks.imageNotes)   // 图片笔记新建/编辑/删除时增量落库（不上线：平板本轮不认识 kind=6）
        }
        on(session.$bookmarks) { s in
            s.persist(AnnotationTracks.bookmarks)   // 书签新建/改名/删除时增量落库
            // 镜像给平板（非 padSession 时 broadcastBookmarks 内部会挑真正跟随的那个会话，
            // 本标签不是它就等于重发同值——同 broadcastNotes 的惯例）
            s.app.broadcastBookmarks()
        }
    }

    /// 草稿纸与分页画板：增量落库、列表与笔迹推给平板。
    private func bindScratchAndBoards() {
        on(session.$scratchPads) { s in
            s.persistScratchPads()       // 草稿纸新建/改名/删除时增量落库
            s.app.broadcastScratchPads() // 列表变了 → 平板的草稿纸列表跟着变
        }
        on(session.$scratchStrokes) { s in
            s.persistScratchStrokes()    // 草稿纸上落笔/擦除时增量落库（scratchLive 变化不触发）
            s.app.scratchStrokesChanged(in: s.session)   // 纯追加只发新增的几条，其余发全量
        }
        on(session.$boardPages) { s in
            s.session.persistBoardPages(s.workspace)   // 分页画板加页 / 插页 / 删页 / 改背景 / 改尺寸时增量落库
            s.app.broadcastBoardPages()
        }
        on(session.$boardImages) { s in
            s.session.persistBoardImages(s.workspace)   // 画板上加图 / 挪图 / 删图时增量落库
            s.app.broadcastBoardImages()
        }
        on(session.$openPadID) { s in
            // 打开/关闭草稿纸 = 平板跟着切过去（笔迹共享、视图各自独立）；同时把纸上的笔迹推过去。
            s.app.broadcastScratchPads()
            s.app.broadcastScratchStrokes()
        }
    }

    // MARK: - 关闭

    /// 关标签 / 关窗：把这个标签对工作区的账**全部结清**再放手。
    ///
    /// 🔴 **次序有讲究，别调换**：写库那两步（落库对账 / 进度）必须**先**做完，窗口才向 registry 放手实例
    /// （`ReaderWindowController.shutdown` 先调本方法、再 `WorkspaceRegistry.release`），最后一扇窗口放手时关库连接
    /// （`WorkspaceRegistry.maybeTeardown`）。早关一步就是静默丢进度。
    ///
    /// 🔴 **`flushPersist()` 是订阅异步化之后新增的一道保险**：`on()` 把落库跳到了下一拍，
    /// 万一「最后一笔/最后一次擦除」和关窗落在同一轮，那一拍就会排在库连接关闭之后 → 静默丢。
    /// 这里同步补跑一遍（全是幂等增量对账，没有待写内容时就是一次空扫描）。
    func close() {
        guard !closed else { return }
        closed = true
        session.openTrace = nil
        progressSaveTask?.cancel()
        progressSaveTask = nil
        scanAlignCancel?.cancel()   // 在测的扫描页对齐停掉（工作线程各开着一份 PDF，不停就吊着文件）
        bag.removeAll()          // 先断订阅，避免下面这几步自己又触发一轮
        flushPersist()
        saveProgress(why: "关闭标签")
        app.unregister(session)
        session.teardown()       // 放掉本标签持有的 PDF / 库引用（不然移动硬盘弹不出去）
    }

    /// 从库里重新装载文字笔记 / 高亮 / 书签 / 图片笔记（回收站放回批注之后——恢复只写库）。
    /// 先 `flushPersist()` 把本标签还没落库的改动补齐，免得重装把它们冲掉；装载顺序（快照先于列表）由 `AnnotationTrack.load` 保证。
    func reloadAnnotations() {
        guard let id = session.documentId else { return }
        flushPersist()
        AnnotationTracks.textNotes.load(session, from: workspace, documentId: id)
        AnnotationTracks.highlights.load(session, from: workspace, documentId: id)
        loadBookmarks(documentId: id)
        AnnotationTracks.imageNotes.load(session, from: workspace, documentId: id)
        loadCustomTOC(documentId: id)
        loadReviewMarks(documentId: id)
    }

    /// 从库里重读自建目录（`TOC-REVIEW-PLAN.md §2`），按优先级重算生效目录；变了就补一次平板广播。
    func loadCustomTOC(documentId id: String) {
        let items = workspace.customTOC(documentId: id)
        guard items != session.customTOC else { return }
        session.customTOC = items
        if items.isEmpty { session.tocShowsPDF = false }
        session.applyTOC()
        app.broadcastTOC()
    }

    /// 从库里重读本篇的回顾点（页边标记用）。
    func loadReviewMarks(documentId id: String) {
        let marks = workspace.reviewMarks(documentId: id)
        if marks != session.reviewMarks { session.reviewMarks = marks }
    }

    /// 把可能还排在异步队列里的落库同步补齐（见 `close()` 的红线）。全部幂等。
    func flushPersist() {
        persistInk()
        persist(AnnotationTracks.inkLayers)
        persist(AnnotationTracks.textNotes)
        persist(AnnotationTracks.highlights)
        persist(AnnotationTracks.imageNotes)
        persist(AnnotationTracks.bookmarks)
        persistScratchPads()
        persistScratchStrokes()
        session.persistBoardImages(workspace)
        session.persistBoardPages(workspace)
    }

    // MARK: - 工作区快照


    // MARK: - 选中加载

    /// 切到另一篇文档（原 SwiftUI 版里 `.onChange(of: selectedDocID)` 那一整块）。
    func select(_ id: String?) {
        guard content != id.map({ .pdf(documentID: $0) }) else { return }
        scheduleFocus.clear()
        pendingWebTarget = nil
        leaveBoard()        // 画板：先结清画板的落库再清状态
        // md / 习题 / 日程 / 网页 / 图片：没有要结清的（作答、日程、网页数据当场落库，图片只读）
        if docID == nil { content = nil }
        // 打开耗时账本从这一刻起算（用户点下去 = 这里）；上一本的账从此没人再记。
        session.openTrace = id.map { OpenTrace(title: workspace.document(id: $0)?.title ?? $0) }
        staged = false          // 从这一刻起这个标签是"装过的"（哪怕装成空态），进度可以存了
        let old = docID
        // 🔴 **先把旧文档还排在异步队列里的落库同步结清**（同 `close()` 的理由）：`on()` 把落库
        // 跳到了下一拍，万一「最后一次擦除」和「点侧栏切文档」落在同一轮，那一拍就会排到
        // `load(新文档)` 之后跑——那时会话里装的已经是新文档，旧文档那次改动会被当成无事发生。
        // 此刻会话仍是旧文档的内容，同步跑一遍正好把它写掉（没待写内容时就是一次空扫描）。
        flushPersist()
        content = id.map { .pdf(documentID: $0) }
        // 切走前先存旧文档的进度（此刻会话仍是旧文档的锚点/缩放）。`old == nil`（本标签本来就空）
        // 时那个方法什么都不做——**别在那里兜底成当前文档**，理由见它的红线。
        saveProgress(documentId: old, why: "切走（换文档）")
        load(id)
        // 换文档 = 标题/书库 open 标记/目录都变；平板发起的 openDoc 也在这里收尾（锁到新会话）。
        // 挂在这里而不是 load 内部：那个函数有三条早退路径（无文档/路径失效/正常），
        // 出口逐个补一遍迟早漏掉一条。
        session.openTrace.phase("会话变更广播") { app.sessionDocumentChanged(session) }
        if let trace = session.openTrace {
            trace.mark("select 返回")
            DispatchQueue.main.async { trace.mark("下一拍") }   // 本轮同步工作（含窗格换内容、阅读区落位）都做完
        }
    }

    /// 强制重新加载当前文档（重定位之后用；`select` 会因 id 没变而早退）。
    func reload() { load(docID) }

    /// 开一篇 Markdown 笔记（v15）。
    ///
    /// 先把 PDF 那边收干净（`select(nil)`：结清落库 / 存进度 / 退出工作区打开集 / 放掉 PDF），
    /// 再记下要显示哪篇笔记。笔记本身不进工作区「打开集」——那一套是给 PDF 会话用的
    /// （平板广播等仍只认 PDF）；Markdown 标签由 `TabsModel` 的混合标签组单独持久化。
    func openMarkdown(_ ref: NoteRef) {
        guard noteRef != ref else { return }
        if content != nil, noteRef == nil { select(nil) }   // 从别的笔记换过来不用结清
        content = .markdown(ref)
        staged = false
        workspace.noteWasOpened(ref)
    }

    /// 开一组习题（v20，`EXERCISE-PLAN.md §4.1`）。规矩同 `openMarkdown`：先把 PDF / md / 画板收干净。
    /// 冷启动恢复也走这里——习题标签没有要懒装的东西（题目由练习视图现读）。
    func openExercises(_ scope: ExerciseScope) {
        guard exerciseScope != scope else { return }
        if content != nil { select(nil) }
        content = .exercises(scope)
        staged = false
        session.title = workspace.exerciseScopeTitle(scope)   // 窗口标题读它（同画板）
        app.sessionDocumentChanged(session)
    }

    /// 打开日程（v26，`SCHEDULE-PLAN.md §4`）：规矩同 `openExercises`，先把别的内容收干净。冷启动恢复也走这里。
    /// `focus` = 去哪一天 / 选中哪一件（nil = 日程页停在哪就是哪，第一次开是今天）。
    func openSchedule(focus: ScheduleFocus? = nil) {
        guard !showsSchedule else {
            if let focus { scheduleFocus.send(focus) }   // 已经开着：日程页当场去那儿
            return
        }
        if content != nil { select(nil) }
        if let focus { scheduleFocus.send(focus) }   // 日程页还没建：存着，建的时候按它摆
        content = .schedule
        staged = false
        session.title = L("Schedule")   // 窗口标题读它（同习题）
        app.sessionDocumentChanged(session)
    }

    /// 打开一份网页（`WEB-DOC-PLAN.md §3`）：规矩同 `openSchedule`，先把别的内容收干净。冷启动恢复也走这里
    /// （`recordOpen = false`：只恢复身份，不改「最近打开」）。
    func openWebDoc(_ id: String, recordOpen: Bool = true) {
        guard webDocID != id else { return }
        if content != nil { select(nil) }
        content = .web(id)
        staged = false
        session.title = workspace.webDocs.first { $0.id == id }?.title ?? L("Web Page")   // 窗口标题读它（同习题）
        if recordOpen { workspace.webDocWasOpened(id: id) }
        app.sessionDocumentChanged(session)
    }

    /// 打开一张图片（笔记目录里的图片文件）：规矩同 `openWebDoc`，先把别的内容收干净。冷启动恢复也走这里。
    func openImage(_ ref: NoteRef) {
        guard imageRef != ref else { return }
        if content != nil { select(nil) }
        content = .image(ref)
        staged = false
        session.title = ref.fileName   // 窗口标题读它（同网页）
        app.sessionDocumentChanged(session)
    }

    /// 这份网页被删了 → 标签退回空态。
    func closeWebDocIfGone() {
        guard let id = webDocID, workspace.webDoc(id: id) == nil else { return }
        content = nil
        session.title = ""
        app.sessionDocumentChanged(session)
    }


    /// 这组题的来源文档被删了 → 标签退回空态（全部 / 错题本 / 收藏三个范围永远在，空了只是没题）。
    /// 某本书的某一章也算（`documentId` 管 `.document` 和 `.chapter` 两种）。
    func closeExercisesIfGone() {
        guard let id = exerciseScope?.documentId, workspace.document(id: id) == nil else { return }
        content = nil
        session.title = ""
        app.sessionDocumentChanged(session)
    }

    /// 冷启动恢复 Markdown 标签：只恢复身份，不改「最近打开」时间。
    /// 编辑器由 `ReaderPaneController` 仅为活动标签创建，因此后台 Markdown 标签也没有额外布局成本。
    func stageMarkdown(_ ref: NoteRef) {
        guard docID == nil, noteRef != ref else { return }
        content = .markdown(ref)
        staged = false
    }

    /// 这篇 md 笔记改名 / 挪了目录 → 标签跟过去（只换身份；不像 `openMarkdown` 那样记一次「打开」）。
    /// 返回是否换了（`TabsModel.noteMoved` 据此决定要不要存标签组）。
    func noteMoved(from old: NoteRef, to new: NoteRef) -> Bool {
        guard noteRef == old, new != old else { return false }
        content = .markdown(new)
        return true
    }

    /// 这篇 md 笔记被删了 / 不在了 → 标签退回空态。
    func closeMarkdownIfGone() {
        guard let ref = noteRef, workspace.note(ref: ref) == nil else { return }
        content = nil
    }

    /// 装载时打开的那个文件与它当时的修改时间。
    var openedFile: (path: String, mtime: Date?)?
    /// 这次「文件已变化」是开着的时候发现的（不是刚打开时）：屏幕上还是旧内容，关联为新版本之后要重新装载。
    var changedWhileOpen = false
    // MARK: - 重定位

    func relocate(_ doc: LibDocument, url: URL) {
        isHashing = true
        Task {
            // 算哈希、数页数（要解析整份 PDF）都在后台：原来页数在主线程数，大书重定位时卡一下（清理方案 P0-30）
            let (hash, pageCount) = await Task.detached(priority: .userInitiated) {
                ((try? FileHashCache.shared.sha256(of: url)) ?? "", PDFDocument(url: url)?.pageCount ?? 0)
            }.value
            workspace.relocate(documentId: doc.id, path: url.path, hash: hash, pageCount: pageCount)
            isHashing = false
            load(doc.id)
        }
    }

    // MARK: - 画板模式（v12）

    /// 切画板模式（工具栏按钮 / ⌥⌘C）。
    func toggleCanvasMode() { setCanvasMode(!session.canvasMode) }

    /// 设画板模式：改 session（阅读区 onChange 里做布局补偿 + 广播给平板）+ 立即落库（逐文档记，
    /// 不走阅读进度那套节流——它不像滚动位置那样每帧都变）。没开文档时空转。
    /// 本机按钮与**平板上行**（`AppModel.applyPadCanvas`）共用这一条，别在两处各写一遍落库。
    func setCanvasMode(_ on: Bool) {
        guard session.pdf != nil, let id = docID, session.canvasMode != on else { return }
        session.canvasMode = on
        workspace.setCanvasMode(documentId: id, on: on)
    }


    /// 切换前的确认（非 nil = 阅读区弹窗）。
    struct ScanAlignConfirm: Identifiable {
        let id = UUID()
        let turnOn: Bool
        /// 挂在页面坐标上的批注条数（切换后不跟着动，会偏）。
        let notes: Int
        /// 已识别的 OCR 页数（切换时清掉）。
        let ocrPages: Int
        /// 打开且还没测过：要先测全书。
        let needsMeasure: Bool
    }
    @Published var scanAlignConfirm: ScanAlignConfirm?

    /// 测量进度（nil = 没在测）。阅读区顶部的提示读它。
    struct ScanAlignProgress: Equatable { var done: Int; var total: Int }
    @Published var scanAlignProgress: ScanAlignProgress?
    var scanAlignCancel: CancelFlag?
    // MARK: - 阅读进度

    private func saveProgressThrottled(_ a: ScrollAnchor?, why: String = "节流") {
        guard docID != nil else { return }
        let now = Date.now
        let elapsed = now.timeIntervalSince(lastProgressSave)
        if elapsed > 0.7 {
            lastProgressSave = now
            progressSaveTask?.cancel()
            progressSaveTask = nil
            saveProgress(anchor: a, why: why)
            return
        }
        // 尾随补存：节流窗内被丢的变化（缩放/滚动尾帧）延迟落库一次。Xcode 重跑(⌘R)是被 lldb
        // 直接杀进程，走不到关窗的兜底保存，没有尾随补存最后一次缩放就永久丢失。
        //
        // ⚠️ **已经排着一个就别重排**：截止点恒为 `lastProgressSave + 0.7`（不随新事件后移），
        // 重排出来的是同一个时刻，纯属白扔 —— 而本机滚动**每帧**都会走到这儿，等于每秒
        // cancel + 新建上百个 `Task`。到点时它自己去读最新的 `session.scrollAnchor`
        // （`saveProgress()` 不带参，见下面那个重载），所以期间的变化一样存得到。
        guard progressSaveTask == nil else { return }
        progressSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((0.7 - elapsed) * 1_000_000_000))
            guard let self else { return }
            self.progressSaveTask = nil        // 先腾出槽位，否则被取消那次会把后续补存永久挡住
            guard !Task.isCancelled, !self.closed else { return }
            self.lastProgressSave = .now
            self.saveProgress(why: "\(why)·尾随补存")
        }
    }

    /// 存**本标签当前文档**的进度。
    func saveProgress(anchor: ScrollAnchor? = nil, why: String = "未注明") {
        saveProgress(documentId: docID, anchor: anchor, why: why)
    }

    /// 存**指定文档**的进度。`documentId == nil` 就什么都不做。
    ///
    /// 🔴 **这里绝不能把 nil 兜底成「当前文档」**（2026-08-29 用户报「进度没有保存/恢复」的根因，
    /// 是第 1 步搬家时把原来的 `guard let docId else { return }` 误改成 `docId ?? docID` 埋下的）：
    /// `select()` 会用「切走前的旧文档 id」调它，而窗口第一次开文档时那个 id 是 **nil**——
    /// 兜底成当前文档的话，就会在 `load()` **读取进度之前**，先拿空会话的状态（第 0 页、缩放 1）
    /// 把这篇文档存着的进度覆盖掉。表现就是每次打开文档都自毁一次进度，从来回不到上次的位置。
    func saveProgress(documentId: String?, anchor: ScrollAnchor? = nil, why: String = "未注明") {
        guard let id = documentId else {
            DiagLog.progress("跳过（没有 documentId）why=\(why) 本标签=\(DiagLog.doc(docID, session.title))")
            return
        }
        // 🔴 **还没装载过的标签没有「当前位置」**：此刻 `session` 还是空的（第 0 页、缩放 1），
        // 存下去就是把库里那篇真正的进度抹成开头。这是懒装载引进来的头号陷阱——关窗（`close`）
        // 与切走（`select` 存旧文档）两条路都会打到这里，所以守卫放在这个最里层的出口。
        guard !staged else {
            DiagLog.progress("跳过（标签还没装载）why=\(why) \(DiagLog.doc(id, session.title))")
            return
        }
        let a = anchor ?? session.scrollAnchor
        let page = a?.page ?? session.currentPageIndex
        let frac = a?.frac ?? 0
        if DiagLog.progressEnabled {
            // 🔴 锚点比本次装载还旧 = 它是上一篇留下来的（换文档时没人清 `scrollAnchor`）。
            let stale = (a?.seq ?? 0) <= anchorSeqAtLoad && anchorSeqAtLoad > 0
            DiagLog.progress("存 \(DiagLog.pos(page, frac)) "
                + String(format: "zoom=%.3f hfrac=%.3f ", Double(session.readZoom), session.readHFrac)
                + "why=\(why) 锚点=\(a.map { "\($0.origin)#\($0.seq)" } ?? "无(用currentPageIndex)") "
                + "装载基线#\(anchorSeqAtLoad) \(stale ? "⚠️锚点早于本次装载 " : "")"
                + "活动=\(isActive) 窗口=\(String(session.id.uuidString.prefix(4))) "
                + DiagLog.doc(id, session.title))
        }
        workspace.saveProgress(documentId: id, page: page, frac: frac,
                               zoom: Double(session.readZoom), hfrac: session.readHFrac)
    }

}

/// 网页里要去的地方：哪一页（nil = 首页）+ 页内锚点（nil = 页顶）。MCP `open_web_page` → 标签 → 视图。
struct WebTarget: Equatable {
    var path: String?
    var anchor: String?
}
