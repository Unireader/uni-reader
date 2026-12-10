import Foundation
import PDFKit
import Combine
import UniCore

/// 本机指针工具：Mac 鼠标/触控板在阅读区干什么——默认文字选择；`.ink` = 本机直接落墨/擦除
/// （共用笔架当前选中笔与橡皮）；`.lasso` = 框选移动/缩放（页内：同页笔迹+文字注解；草稿纸：纸上笔迹）。
enum PointerTool: String {
    case textSelect
    case ink
    case lasso
    /// 框选截图：拖一个矩形 → 按页重渲染 → 问 Agent / 复制图片 / 存为图片笔记（见 `ReaderView+Snip`）。
    /// 常驻用这个；临时截一块直接按住 ⌥ 拖即可，不必切工具。
    case snip
}

/// 橡皮擦除模式：整笔（任一点命中即删整条）/ 局部（剔除命中点、剩余连续段各成新笔画）。
enum EraserMode: String, CaseIterable {
    case stroke, partial
    var label: String { self == .stroke ? L("Whole Stroke") : L("Partial") }
}

/// App 级单例：持有唯一的 `LANServer`，管理所有打开中的 `DocSession`。
/// 平板显示的会话 = 平板手动选中的（padSelectedSessionID），否则跟随最后激活窗口（activeSessionID）。
@MainActor
final class AppModel: ObservableObject {
    let server = LANServer()
    /// 服务 queue 上取图的那一半（页图 / 参考文档 / 画板与笔记的图 / 习题原题图），主线程只往里注入。
    let padRender = PadRenderService()
    /// MCP 服务（给外部 Agent 用，`MCP-PLAN.md`）。与平板服务各自独立：不共用端口、不共用队列。
    let mcp = MCPServer()
    @Published private(set) var sessions: [DocSession] = []
    @Published var activeSessionID: UUID?
    @Published var padSelectedSessionID: UUID?

    /// 画板标签没激活时，平板滚动位置的节流写库（`AppModel+Board.scheduleDetachedBoardSave`）。
    var detachedBoardSave: DispatchWorkItem?
    /// 习题的平板同步（`AppModel+Exercise`，`EXERCISE-PLAN.md §10.4`）：平板此刻开着哪一组（`exOpen`），nil = 不在习题上。
    var padExercise: PadExerciseSub? { didSet { watchPadDeck() } }
    /// 平板开着的那组题的变化订阅（`watchPadDeck`）。
    var padDeckWatch: AnyCancellable?
    /// 平板 Markdown 阅读（`AppModel+MarkdownPad`，`PROTOCOL.md §4.10`）：上次发出去的那份（笔记 key + 正文 + 图），
    /// 内容没变的存盘 / 文件事件不重发；图片 sha 按文件路径缓存（修改时间 + 大小没变就不重算）。
    var padMarkdownSent = ""
    var padMarkdownShaCache: [String: (date: Date, size: Int, sha: String)] = [:]
    /// 平板习题页上眼前这道题的草稿纸（`EXERCISE-PLAN.md §29`，`AppModel+Exercise.syncPadExerciseScratch` 维护）。
    /// 平板开着习题页时，草稿纸那条链路（`scratchpads` / `scratchStrokes` 下行、`ink` / `erase` / 撤销 / 纸样上行）
    /// 都对着它的会话（`padScratchSession`），不再对着被跟随的那个标签。
    /// 平板开着的那道题的草稿纸（租约：换题时换成新的，旧的放手即结清，清理方案 P0-41）。
    var padExerciseScratch: ExerciseScratchHost.Lease?
    var padExerciseScratchSession: DocSession?
    /// 整份 `exDeck` 已排着待发（同一轮里多次变化只发一次）。
    var exerciseDeckPushScheduled = false
    var exerciseSyncBag = Set<AnyCancellable>()
    /// 平板手上那份草稿纸 / 画板笔迹镜像此刻对应的状态（`AppModel+Scratch.scratchStrokesChanged`）：
    /// 笔迹的变化若只是在它末尾多了几条，就只发追加。
    var scratchMirror: ScratchMirror?
    /// 平板手上那份页内笔迹 / 文字笔记 / 标记此刻对应的状态（`syncPadMirror`；清理方案 66.8）。nil = 不知道，下次全发。
    var padStrokesSent: MirrorSent<[InkStroke]>?
    var padNotesSent: MirrorSent<PadNotesState>?
    var padMarksSent: MirrorSent<PadMarksState>?
    /// 平板在纸上的擦除手势：点攒到这一轮末尾一起擦、手势中全量先欠着、抬笔（或停了 0.5s）补一份（清理方案 66.9）。
    lazy var padScratchErase = PadEraseGesture<DocSession>(
        erase: { [weak self] s, pts in self?.scratchErase(pts, in: s) },
        settle: { [weak self] in self?.scratchFullThrottle.request() })
    /// 改动 / 换窗口引起的草稿纸全量：最多每 0.2s 发一份，期间再有改动就排一份、到点按那时最新的状态现建。
    /// Mac 本机拖着橡皮擦时每个拖动事件都改一次笔迹，不节流就是每秒几十份；也兜住哪条路径出了岔子连着要全量
    /// （2026-10-07 `boardAnchorMoved` 没夹页号时就是每 26ms 一份 ≈ 1MB）。
    /// 换会话、新客户端接入这些照旧直接 `broadcastScratchStrokes`（少见，且要立刻对上）。
    lazy var scratchFullThrottle = Throttle(interval: 0.2) { [weak self] in self?.broadcastScratchStrokes() }
    /// 画板视图的同步锚线离视图顶多远（屏幕点，`ScratchPadNSView.anchorLine`）：没有视图时把平板位置换算成视口要用。
    /// 视图每次报位置时更新；默认值 = 常见的工具栏高度 52 + 56。
    var boardAnchorLine: CGFloat = 108
    /// 平板发起 `openDoc` 后等待就位的库文档 id：新窗口装好它就把平板锁过去（见 `sessionDocumentChanged`）。
    private var pendingPadFollowDocId: String?
    /// `library`/`toc` 广播去重签名（内容没变就不重发，同 `pushedLayoutKey`）。
    private var pushedLibraryKey = ""
    private var pushedTOCKey = ""

    /// 平板当前工具状态镜像（设备级，跟文档无关）：驱动 Mac 阅读区悬浮笔工具条。
    /// "note" | "erase" | "page"，与线格式里 `mode` 的取值同名（`PROTOCOL.md §4`，安卓端同值）。
    @Published var padMode: String = "note"
    /// 当前笔在 `pens` 里的下标。
    @Published var padPenIndex: Int = 0
    /// 本机指针工具（见 `PointerTool`）。设备级全局、与 `padMode` 同生命周期：笔架是每个窗口都显示的
    /// 设备级控制面板，各窗口手势只读这个全局开关，多窗口不会互相打架。
    @Published var pointerTool: PointerTool = .textSelect
    /// 收藏笔列表（唯一状态源）：画布悬浮工具条实时增删改，自动落盘 + 广播给 pad。不再走系统设置页配置。
    @Published var pens: [PenPreset] = PenPresets.load() {
        didSet {
            PenPresets.save(pens)
            pensSync.request()   // 下一拍发一次：同一拍里连改下标（删笔）也只发最终那份
        }
    }
    lazy var pensSync = CoalescedRefresh { [weak self] in self?.broadcastPens() }
    /// 橡皮半径（页宽归一化，默认 0.02；直径 = 2×半径）：本机持久化，改动即广播 `eraser` 给 pad 双向对齐。
    @Published var eraserRadius: Double = AppModel.loadEraserRadius() {
        didSet {
            UserDefaults.standard.set(eraserRadius, forKey: AppModel.eraserRadiusKey)
            toolsSync.request()
        }
    }
    private static let eraserRadiusKey = "eraserRadius"
    private static func loadEraserRadius() -> Double {
        let v = UserDefaults.standard.double(forKey: eraserRadiusKey)
        return v > 0 ? v : 0.02
    }
    /// 橡皮模式（整笔/局部，默认局部）与尺寸圆环开关（默认开）：与 eraserRadius 同款持久化 + didSet 广播。
    @Published var eraserMode: EraserMode = EraserMode(rawValue: UserDefaults.standard.string(forKey: "eraserMode") ?? "") ?? .partial {
        didSet {
            UserDefaults.standard.set(eraserMode.rawValue, forKey: "eraserMode")
            toolsSync.request()
        }
    }
    @Published var eraserRing: Bool = UserDefaults.standard.object(forKey: "eraserRing") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(eraserRing, forKey: "eraserRing")
            toolsSync.request()
        }
    }

    /// 书写锁定模式（用户 2026-09-26 提，09-27 改口径：锁的是**切笔本身**，不只是环形盘）：锁定后
    /// 只能在「当前这支笔 ↔ 橡皮」之间来回——换别的笔（笔架 / ⌥1~4 / 数字键 / 菜单 / 环形盘）、切翻页、
    /// 新增笔一律不响应（守门在 `applyPenSelection` / `setPadMode` / `addPen`，所有入口都走这三处）；
    /// 环形盘也只剩「当前笔 + 橡皮」（见 `radialItems`）。设备级全局、双向同步给 pad（pad 也有一颗
    /// 按钮切换，同一把锁）：与 `eraserMode` 同款持久化 + didSet 广播 + 回声抑制。
    @Published var writingLocked: Bool = UserDefaults.standard.bool(forKey: "writingLocked") {
        didSet {
            UserDefaults.standard.set(writingLocked, forKey: "writingLocked")
            toolsSync.request()
        }
    }

    /// 相对粗细模式（用户 2026-09-26 提）：开着时，落笔那一刻按**当前缩放**把预设粗细折算成页面坐标下
    /// 更细的值——放大 200% 写的字，缩回 100% 看就是当初视觉粗细的一半；关着（默认）是现在的行为，
    /// 预设粗细是页面坐标的绝对值，与落笔时的缩放无关。只对本机落笔生效（见 `inkBegin`/`scratchInkBegin`
    /// 调用点）。与 pad 双向同步开关（`relInk` 0x5A，同 `writingLocked`）：pad 落笔时按**它自己的**缩放折算好
    /// 再上行 `pen.w`，Mac 对 pad 转发的笔迹原样用、不再折算（Mac 拿不到 pad 的缩放）。
    @Published var relativeInkWidth: Bool = UserDefaults.standard.bool(forKey: "relativeInkWidth") {
        didSet {
            UserDefaults.standard.set(relativeInkWidth, forKey: "relativeInkWidth")
            toolsSync.request()
        }
    }

    /// 设备级工具设置（橡皮、书写锁定、相对粗细；Mac 与平板双向同步）。
    struct DeviceTools: Equatable {
        var eraserRadius: Double
        var eraserMode: EraserMode
        var eraserRing: Bool
        var locked: Bool
        var relativeInk: Bool

        /// 平板手上是 [old]（nil = 不知道）、本机是 [new] 时要发的消息：哪段不一样发哪段。
        static func messages(from old: DeviceTools?, to new: DeviceTools) -> [[String: Any]] {
            var out: [[String: Any]] = []
            if old?.eraserRadius != new.eraserRadius || old?.eraserMode != new.eraserMode || old?.eraserRing != new.eraserRing {
                out.append(["type": "eraser", "size": new.eraserRadius,
                            "mode": new.eraserMode == .partial ? 1 : 0, "ring": new.eraserRing ? 1 : 0])
            }
            if old?.locked != new.locked { out.append(["type": "lock", "on": new.locked]) }
            if old?.relativeInk != new.relativeInk { out.append(["type": "relInk", "on": new.relativeInk]) }
            return out
        }
    }
    var deviceTools: DeviceTools {
        DeviceTools(eraserRadius: eraserRadius, eraserMode: eraserMode, eraserRing: eraserRing,
                    locked: writingLocked, relativeInk: relativeInkWidth)
    }
    /// 平板手上的那份（它报上来的、或我们最后发过去的；nil = 不知道，全发）。本机的和它不一样才发——
    /// 平板改的值写回来时先记在这里再赋值，就不会原样回发（清理方案 66.7：原来三个「正在应用平板的值」重入标记）。
    var padTools: DeviceTools?   // 只由选笔盘（`AppModel+RadialMenu`）和平板上报改
    /// 改动合并到下一拍对账一次：橡皮三项连着改，只发最终那份（原来每改一项发一次）。
    private lazy var toolsSync = CoalescedRefresh { [weak self] in self?.syncDeviceTools() }

    /// 环形盘当前该给哪些扇区（渲染 / 命中判定 / 广播给 pad 三处共用同一份，见 `RadialLayout`）：
    /// 书写锁定时只剩「当前笔 + 橡皮」，笔固定用当前选中那支（`padPenIndex`），不是笔架第 0 支。
    var radialItems: [RadialItem] {
        writingLocked ? [.pen(padPenIndex), .erase] : RadialLayout.items(penCount: pens.count)
    }

    /// 快速高亮（选中文字后按 `h`）用的荧光色 = **最近一次选过的**颜色：右键菜单里点的、
    /// 高亮气泡里换的都算（用户 2026-09-12 要「按 h 快速高亮」+「能调高亮颜色」）。
    /// 本机持久化（与 eraserRadius 同款 UserDefaults），首次默认调色板第一项（黄）；不广播给平板。
    @Published var quickHighlightColor: InkColor = AppModel.loadQuickHighlightColor() {
        didSet {
            if let data = try? JSONEncoder().encode(quickHighlightColor) {
                UserDefaults.standard.set(data, forKey: AppModel.quickHighlightColorKey)
            }
        }
    }
    private static let quickHighlightColorKey = "quickHighlightColor"
    private static func loadQuickHighlightColor() -> InkColor {
        guard let data = UserDefaults.standard.data(forKey: quickHighlightColorKey),
              let c = try? JSONDecoder().decode(InkColor.self, from: data) else { return Highlight.defaultColor }
        return c
    }

    private var cancellables = Set<AnyCancellable>()

    // 环形选笔盘 · 长按检测（全部在 Mac 端）。平板只发笔事件；这里判「落笔停住 1s」呼出、笔移选中、抬笔提交。
    var longPressWork: DispatchWorkItem?
    var inkStart: (page: Int, nx: Double, ny: Double)?
    var inkMovedFar = false
    var inRadial = false
    let longPressSeconds = 1.0
    /// 平板这一笔是不是直线（尺子）笔：ink begin 的 flags bit0 带来，决定后续 move 是替换终点还是追加点。
    /// **非 private**：草稿纸链路（`AppModel+Scratch`）要用同一个标记——漏了它，平板上用尺子画的直线
    /// 到了草稿纸上会把一路的中间终点全追加进来，成一条歪歪扭扭的线。
    var padInkLine = false
    /// 平板上报的内容页宽（CSS px）。长按/选盘的距离阈值都是**平板屏幕上的**物理尺度，必须用它换算——
    /// 用 Mac 阅读区页宽（`pageViewWidth`）换算的话，手感会随任意一端的缩放漂移。0 = 平板没上报（旧端）。
    var padPageWidth: Double = 0
    let moveCancelPx = 14.0        // 平板屏幕位移超此值 → 判为在画，不呼出
    let moveCancelNorm = 0.02      // 同上，`padPageWidth` 未知时的归一化回退
    let radialDeadzoneNorm = 0.045 // 中心取消区，`padPageWidth` 未知时的归一化回退

    /// 长按判据的**第二道闸：笔尖速度**（2026-08-28 用户报「很容易误触」）。
    ///
    /// 只看「离落笔点的总位移」挡不住小字：写一个小字全程都在 14px 半径里打转，
    /// 停留满 1s 就被当成长按，盘凭空弹出来。而**写字必然在动、长按必然不动**——
    /// 用滑动窗口内的平均速度一判就分得干净。两道闸并存：位移管「跑远了」，速度管「一直在动」。
    ///
    /// ⚠️ 这三个数与安卓模式1 的 `PadConst.LP`（`SPEED_WINDOW_MS`/`MOVE_CANCEL_SPEED`/
    /// `MOVE_CANCEL_SPEED_NORM`）是**同一套常量的两份实现**，改一边必须同步另一边，
    /// 否则同一个动作在两种模式下呼出不同的东西。
    let holdSpeedWindow = 0.15     // 速度判定的滑动窗口（秒）
    let holdSpeedPx = 30.0         // 窗口内平均速度超此 平板px/s → 判为在画
    let holdSpeedNorm = 0.043      // 同上的归一化/秒回退（≈ holdSpeedPx / 700，与位移那对同比例）

    /// 长按候选期间的笔位采样（y 已乘页面纵横比折成与 x 同尺度），只保留窗口内的那几个。
    var holdSamples: [(p: SIMD2<Double>, t: Date)] = []

    /// 已经下发给平板的环/盘状态，**记在 AppModel（设备级）而不是 `DocSession` 上**。
    ///
    /// 🔴 2026-09-02 修：`padSession` 是**计算属性**（`padSelectedSessionID ?? activeSessionID`），
    /// 手势中途切个标签它就换了一个对象。从前的去重写成 `guard padSession?.pressRing != r`，
    /// 于是「撤环」那一帧会被新会话的空状态吃掉（`nil != nil` 为假 → 直接 return）——
    /// 平板上就留着一个永远不消失的环。判定本身是设备级的（`inkStart`/`inRadial` 都在这儿），
    /// 下发记账也必须跟着放在设备级。
    var sentPressRing: PressRing?
    /// 环/盘当前挂在哪个会话上（换会话时把旧的那份清掉，否则旧标签上会残留一个画不掉的环/盘）。
    weak var overlaySession: DocSession?

    init() {
        bindServerState()
        bindPadRequests()
        installPadProviders()
        bindWorkspaceEvents()
    }

    /// 服务启动、新平板连上、某个客户端的追加队列被迫作废：把平板该知道的补发一遍。
    private func bindServerState() {
        server.$isRunning
            .receive(on: RunLoop.main)
            .sink { [weak self] running in if running { self?.announceOnStart() } }
            .store(in: &cancellables)
        // 某个客户端堵住、追加队列被迫作废 → 重发一份全量把它拉回同步（见 `LANServer.desync`）
        server.onMirrorDesync = { [weak self] in
            DispatchQueue.main.async { self?.broadcastStrokes(); self?.broadcastScratchStrokes() }
        }

        server.$clientCount
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.resendToNewClient() }
            .store(in: &cancellables)
    }

    /// 服务启动后立即推一次当前页、文档列表、收藏笔列表……
    private func announceOnStart() {
        push(); broadcastDocs(); broadcastPens(); resendDeviceTools()
        broadcastLibrary(force: true); broadcastTOC(force: true)
        broadcastBookmarks()
        broadcastScratchPads(); broadcastScratchStrokes()
        broadcastBoards(); broadcastBoardImages()
        broadcastCanvas()   // 画板模式：新起的服务也要把当前状态交代一遍
    }

    /// 新平板连接 → 补发文档列表、当前页、收藏笔列表、当前阅读位置。
    private func resendToNewClient() {
        broadcastDocs(); push(); pushLayout(force: true); broadcastPens(); resendDeviceTools(); broadcastStrokes(); broadcastNotes(); broadcastLayers()
        broadcastLibrary(force: true); broadcastTOC(force: true)   // 新客户端要补书库 + 目录
        broadcastBookmarks()                                       // 书签与目录合并显示，一起补
        broadcastScratchPads(); broadcastScratchStrokes()          // 草稿纸列表 + 开着那张的笔迹
        broadcastBoards(); broadcastBoardImages()                  // 画板笔记列表 + 跟随会话类型 + 画板上的图
        // 画板模式（PROTOCOL.md `canvas`）：Mac 是唯一真源，但只在切开关/跳档时广播 ——
        // 新客户端不补这一发就永远收不到（`pushStrokesIfDocChanged` 那处被 pushedStrokesKey
        // 挡住，同一本书不会再触发）。表现：Mac 开着画板，平板/安卓模式2 连上来仍是页宽布局，
        // 页边笔迹被裁掉、写到页边也回不去。必须在 pushLayout 之后（layout 会重置几何）。
        broadcastCanvas()
        pushCurrentViewport()   // 必须在 pushLayout 之后：平板端收到 layout 会重置滚动/seq
    }

    /// 平板的请求：翻页、切换 / 打开文档、跳到某处、手写与其余消息、本地滚动。
    private func bindPadRequests() {
        // 平板翻页 → 应用到平板当前会话，并重推页图。
        server.$requestedPageIndex
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] idx in
                guard let self, let s = self.padSession else { return }
                if s.currentPageIndex != idx { s.currentPageIndex = idx }
                self.push()
            }
            .store(in: &cancellables)

        // 平板切换文档。
        server.$requestedDocID
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] id in self?.selectPadDoc(id) }
            .store(in: &cancellables)

        // 平板点目录/输入页码 → 跳到（页, 页内比例）。走的是与 Mac 侧点目录同一条 origin="toc"
        // 锚点路径：阅读区跟随滚动，`macScrolled` 再把结果 viewport 回推给所有客户端。
        server.$requestedGoto
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] t in
                guard let self, let s = self.padSession else { return }
                // 走 `jump` 而不是裸 `emitAnchor`：平板点目录/输入页码同样是「非连续跳转」，
                // 该和 Mac 侧点目录一样在跳转历史里留一条（`JumpHistory`）。
                s.jump(page: t.page, frac: t.frac, kind: .toc)
                self.push()
            }
            .store(in: &cancellables)

        // 平板请求打开工作区里的某个文档（库文档 id）。
        server.$requestedOpenDocID
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] id in self?.openPadDoc(id) }
            .store(in: &cancellables)

        // 平板手写/擦除消息 → 应用到平板当前会话。
        server.onMessage = { [weak self] obj in self?.handleInk(obj) }

        // 方案 B：平板本地滚动 → 落为平板当前会话的锚点（origin=pad），驱动 Mac PDFView 跟随。
        server.onScroll = { [weak self] page, frac, t in
            guard let self, let s = self.padSession else { return }
            s.emitAnchor(page: page, frac: frac, origin: "pad", senderT: t)
        }
    }

    /// 方案 B：平板按需取任意页图 / 参考文档 / 画板与笔记的图 / 习题原题图（`PROTOCOL.md §4.8、§4.9`）。
    private func installPadProviders() {
        // 这几个在服务 queue 上调用，只碰 `padRender`（自带锁），不碰会话与模型。
        let render = padRender
        server.pageProvider = { req in render.renderPage(req) }
        server.docMetaProvider = { id in render.refDocMeta(id) }
        server.imageProvider = { sha in render.imageFile(sha: sha) }
        server.exerciseImageProvider = { id, width in render.exerciseImage(id: id, pixelWidth: width) }
        // 习题的平板同步：盯平板开着那组的 `changes`（`watchPadDeck`）与各工作区的习题变化（`AppModel+Exercise`）
        DispatchQueue.main.async { [weak self] in self?.startExerciseSync() }

    }

    /// 平板在看的 Markdown 笔记存盘 / 被外部改了 → 重发正文（`PROTOCOL.md §4.10`，内容没变不发）。
    private func bindWorkspaceEvents() {
        WorkspaceEvents.all
            .receive(on: RunLoop.main)
            .sink { [weak self] _, e in
                switch e {
                case .noteSavedInApp(let key, _): self?.markdownNoteChanged(key: key)
                case .notesChangedOnDisk: self?.markdownNoteChanged(key: nil)
                default: break
                }
            }
            .store(in: &cancellables)

    }

    // MARK: - 会话注册

    func register(_ s: DocSession) {
        if !sessions.contains(where: { $0.id == s.id }) { sessions.append(s) }
        if activeSessionID == nil { activeSessionID = s.id }
        broadcastDocs()
        broadcastLibrary()   // 新窗口 → 书库的 open 标记会变（文档要等 loadSelected 才就位）
    }

    func unregister(_ s: DocSession) {
        sessions.removeAll { $0.id == s.id }
        if padSelectedSessionID == s.id { padSelectedSessionID = nil }
        let followedClosed = activeSessionID == s.id
        if followedClosed { activeSessionID = sessions.last?.id }
        push()
        // 平板正跟着被关掉的窗口 → push() 已把 layout 切到接班会话（清空平板本地滚动位置），
        // 必须补一次 viewport 才能落到接班会话的当前进度，否则平板会卡在该文档顶部，
        // 一旦用户在平板上滑动还会把这个假位置写回数据库覆盖真实进度（同 setActive 的时序坑）。
        if followedClosed { pushCurrentViewport() }
        broadcastDocs()
        broadcastLibrary(); broadcastTOC(); broadcastBookmarks()   // 接班会话可能属于另一个工作区、装着另一本书
        broadcastScratchPads(); broadcastScratchStrokes()   // 草稿纸挂文档，换会话即换一整套
        broadcastBoards(); broadcastBoardImages()
        padRender.releaseIfUnused(inUse: Set(sessions.map(\.displayKey)))   // 被关掉的那本若已无人在看 → 放掉平板那份 PDF 副本
    }

    /// 窗口成为 key window。
    func setActive(_ s: DocSession) {
        let followedSwitched = padSelectedSessionID == nil && activeSessionID != s.id
        if activeSessionID != s.id { activeSessionID = s.id }
        if padSelectedSessionID == nil { push() }   // 平板在跟随模式 → 切到新激活窗口
        // 切工作区/切窗口焦点会让平板跟随的文档换掉（push()→pushLayout() 广播新 docId，
        // 两端收到都会把本地滚动位置清零），不补推 viewport 平板就停在第 1 页——同 selectPadDoc。
        if followedSwitched { pushCurrentViewport() }
        broadcastDocs()
        if followedSwitched {
            broadcastLibrary(); broadcastTOC(); broadcastBookmarks()                   // 跟随模式换窗口 = 可能换工作区/换书
            broadcastScratchPads(); broadcastScratchStrokes()    // …连草稿纸也是另一篇文档的那套
            broadcastBoards(); broadcastBoardImages()            // …以及跟随的是不是画板
        }
    }

    /// 某会话页码变化（Mac 滚动或加载新文档）。
    func sessionChanged(_ s: DocSession) {
        if s.id == padSession?.id { push() }
        broadcastDocs()   // 标题可能刚更新
    }

    /// 平板选择要看的文档（空串 = 跟随激活窗口）。
    func selectPadDoc(_ idString: String) {
        padSelectedSessionID = idString.isEmpty ? nil : UUID(uuidString: idString)
        push()
        broadcastDocs()
        broadcastLibrary(); broadcastTOC(); broadcastBookmarks()   // 换会话 = 可能换工作区、必然可能换书
        broadcastScratchPads(); broadcastScratchStrokes()          // 草稿纸挂会话（画板会话里那张纸永远开着）
        broadcastBoards(); broadcastBoardImages()
        pushCurrentViewport()   // 平板切文档后落到该文档在 Mac 端的当前进度
    }

    /// 平板请求打开工作区里的某个文档（库文档 id）。
    ///
    /// 已在**同一工作区**的某个窗口里开着 → 等价于平板选中那个窗口（不重复开窗）；否则在「平板当前
    /// 跟随的那个窗口」的标签组里开一个新标签装它（用户 2026-08-05 定：新开，不顶掉当前文档）。
    /// 新标签的会话 id 此刻还不存在，故先把 docId 记进 `pendingPadFollowDocId`，等它装完
    /// （`sessionDocumentChanged`）再把平板锁过去。
    func openPadDoc(_ docId: String) {
        guard !docId.isEmpty, let cur = padSession else { return }
        let folder = cur.workspaceFolder
        if let hit = sessions.first(where: { $0.documentId == docId && $0.workspaceFolder == folder }) {
            selectPadDoc(hit.id.uuidString)
            return
        }
        guard let c = Self.controller(forSession: cur.id) else { return }
        pendingPadFollowDocId = docId
        _ = c.tabs.open(docId)
    }

    /// 平板 `canvas` 上行：那个标签切画板模式（清理方案 66.3：原来发一个请求，每个标签各自比会话 id 再认领）。
    func applyPadCanvas(_ on: Bool, session s: DocSession) {
        Self.controller(forSession: s.id)?.tabs.tab.setCanvasMode(on)
    }

    /// 装着这个会话（标签）的那扇窗口（一个标签 = 一扇窗口）。平板的上行请求按它直接找到目标再调，
    /// 不再「放一个请求、每扇窗口各自比会话 id 认领」（清理方案 66.3 / `app-session.md` D2）。
    static func controller(forSession id: UUID) -> ReaderWindowController? {
        AppDelegate.shared?.readerWindowControllers.first { $0.tabs.owns(id) }
    }

    /// 某会话换了文档（`DocTabModel.load` 之后）：标题/书库 open 标记/目录全会变。
    /// 平板发起的 `openDoc` 也在这里收尾——新窗口装的正是它要的文档，就把平板锁过去。
    func sessionDocumentChanged(_ s: DocSession) {
        if let want = pendingPadFollowDocId, s.documentId == want {
            pendingPadFollowDocId = nil
            selectPadDoc(s.id.uuidString)   // 内含 push/broadcastDocs/pushCurrentViewport
        }
        broadcastDocs()
        broadcastLibrary()
        broadcastTOC()
        broadcastBookmarks()   // 换文档 = 换一套书签
        if s.id == padSession?.id {
            broadcastScratchPads(); broadcastScratchStrokes()   // 换成 / 换走画板时草稿纸那套整体换
            broadcastBoards(); broadcastBoardImages()
        }
    }

    /// 广播「平板跟随的那个窗口所属工作区」的书库给平板（平板据此打开尚未打开的文档）。
    /// 内容未变则不发（`force` 用于新客户端接入补发）——书库列表比 `docs` 大得多，且触发点很密
    /// （每次换文档/开关窗口 open 标记都可能变）。
    func broadcastLibrary(force: Bool = false) {
        guard server.hasClients, let s = padSession, s.workspaceFolder != nil else { return }
        // 参考窗的取图索引跟着书库一起更新。**放在这里而不是 `push()`**：那边要求当前标签已经
        // 打开了 PDF（空标签时不跑），而参考窗恰恰可以在空标签上看别的书。
        padRender.setRefIndex(s.libraryRefIndex)
        let folder = s.workspaceFolder
        let openIds = Set(sessions.compactMap { $0.workspaceFolder == folder ? $0.documentId : nil })
        let list: [[String: Any]] = s.libraryDocs.map {
            ["id": $0.id, "title": $0.title.isEmpty ? L("Untitled") : $0.title, "open": openIds.contains($0.id)]
        }
        let key = s.workspaceName + "|" + list.map { "\($0["id"] ?? "")\($0["title"] ?? "")\($0["open"] ?? "")" }.joined(separator: ",")
        if !force && key == pushedLibraryKey { return }
        pushedLibraryKey = key
        server.broadcast(["type": "library", "ws": s.workspaceName, "list": list])
    }

    /// 广播平板当前会话的 PDF 目录（先序拍平 + depth）。坏书签 `page = -1`（见 PROTOCOL.md §4.2）。
    func broadcastTOC(force: Bool = false) {
        guard server.hasClients, let s = padSession else { return }
        var list: [[String: Any]] = []
        func walk(_ es: [TOCEntry], _ depth: Int) {
            for e in es {
                list.append(["depth": depth, "page": e.pageIndex ?? -1, "frac": e.frac, "label": e.label])
                walk(e.children, depth + 1)
            }
        }
        walk(s.toc, 0)
        let key = s.displayKey + "#\(list.count)"
        if !force && key == pushedTOCKey { return }
        pushedTOCKey = key
        // docId = 显示身份（与 `layout.v` 同口径，`SCAN-ALIGN-PLAN.md §4`）：客户端只比相等
        server.broadcast(["type": "toc", "docId": s.displayKey, "list": list])
    }

    /// 把当前文档的书签全量镜像推给平板（`PROTOCOL.md` 的 `bookmarks`，规格 `REQUIREMENTS.md §1.9`）。
    ///
    /// 与 `broadcastTOC` 同一套惯例：`docId` = 内容哈希（客户端必须核对，否则切档瞬间会把上一本的
    /// 书签挂到新书上），列表**已按 `Bookmark.before` 有序**（客户端直接用，不要再排）。
    /// 不做「内容没变就不发」的去重——书签表本来就小，而增删改后必须立刻回推（客户端不做乐观更新）。
    func broadcastBookmarks() {
        guard server.hasClients, let s = padSession else { return }
        let list: [[String: Any]] = s.bookmarks.map {
            ["id": $0.id.uuidString, "page": $0.page, "frac": $0.frac, "title": $0.title]
        }
        server.broadcast(["type": "bookmarks", "docId": s.displayKey, "list": list])
    }

    /// 平板/网页请求加/改名/删一枚书签（`bookmarkEdit` 上行）。**Mac 是唯一真源**：这里落进
    /// `session.bookmarks`（`DocTabModel` 的增量对账负责落库），再以 `bookmarks` 全量回推。
    func applyBookmarkEdit(_ obj: [String: Any], to s: DocSession) {
        let op = (obj["op"] as? NSNumber)?.intValue ?? 0
        let idStr = obj["id"] as? String ?? ""
        guard let uuid = UUID(uuidString: idStr) else { return }
        let title = (obj["title"] as? String ?? "")
        switch op {
        case 0:   // add：id 由客户端生成；名字必填这条判据在 Mac 侧也守一遍（不能只靠 UI 禁用）
            guard Bookmark.validTitle(title) else { return }
            let maxPage = max(0, (s.pdf?.pageCount ?? 1) - 1)
            let page = min(max(0, (obj["page"] as? NSNumber)?.intValue ?? 0), maxPage)
            let frac = min(max(0, (obj["frac"] as? NSNumber)?.doubleValue ?? 0), 1)
            guard !s.bookmarks.contains(where: { $0.id == uuid }) else { return }   // 重发的同一帧
            s.bookmarks.append(Bookmark(id: uuid, page: page, frac: frac,
                                        title: title.trimmingCharacters(in: .whitespacesAndNewlines)))
            s.bookmarks.sort(by: Bookmark.before)
        case 1:   // rename：找不到 id 就静默丢（客户端可能拿着过期镜像）
            s.renameBookmark(id: uuid, to: title)
        default:  // delete
            s.deleteBookmark(id: uuid)
        }
        broadcastBookmarks()
    }

    /// 广播打开中的文档列表给平板。
    ///
    /// ⚠️ 这份列表是**跨工作区**的（`sessions` = 全部窗口，而工作区是窗口级的，`REQUIREMENTS.md §8.1`），
    /// 所以每项必须带上 `ws` = 那个窗口的工作区名——客户端拿它分组，否则标签页栏会把几个工作区的
    /// 文档混成一排、点过去工作区凭空换掉（`PROTOCOL.md §4.2` 的 `docs`）。
    func broadcastDocs() {
        guard server.hasClients else { return }
        let list: [[String: Any]] = sessions.map {
            // Markdown 标签的会话没有书名（`session.title` 是 PDF 那边的），用笔记名，不然平板上叫「未命名」
            ["id": $0.id.uuidString,
             "title": !$0.title.isEmpty ? $0.title : ($0.markdownRef?.title ?? L("Untitled")),
             "ws": $0.workspaceName]
        }
        server.broadcast([
            "type": "docs",
            "list": list,
            "selected": padSession?.id.uuidString ?? "",
            "following": padSelectedSessionID == nil
        ])
    }

    /// 平板端最近一次已同步笔迹的文档键（documentId 优先，退 contentHash）。
    var pushedStrokesKey = ""
    /// 平板端最近一次已推的文档布局键（文档变了才再推，`AppModel+PadPush`）。
    var pushedLayoutKey = ""
}

/// 平板手上那份镜像对应哪个会话的什么状态（`AppModel.syncPadMirror`）。
struct MirrorSent<Value: Equatable>: Equatable {
    var session: UUID
    var value: Value
}

/// `notes` 帧由这几样决定（类型带着颜色与图标）。
struct PadNotesState: Equatable {
    var notes: [TextNote], types: [NoteType]
    @MainActor init(_ s: DocSession) { notes = s.textNotes; types = s.noteTypes }
}

/// `marks` 帧由这几样决定（选区批注的底色跟着笔记与类型走）。
struct PadMarksState: Equatable {
    var highlights: [Highlight], notes: [TextNote], types: [NoteType]
    @MainActor init(_ s: DocSession) { highlights = s.highlights; notes = s.textNotes; types = s.noteTypes }
}
