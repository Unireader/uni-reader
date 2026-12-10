import Combine
import CoreGraphics
import Foundation
import PDFKit
import UniCore
import UniStore

/// 高频状态专用（每个笔点 / 悬停点都写一次）：和 `@Published` 一样能 `$名字` 订阅，但**不发 `objectWillChange`**。
///
/// 🔴 为什么要有它（2026-12-05 性能排查）：当时会话的 `objectWillChange` 经 `DocTabModel` → `TabsModel` 一路转发，
/// 挂在上面的有阅读窗格整体刷新、窗口标题、侧栏选中、Inspector、工具栏浮窗——平板写字时每个笔点（约 125Hz）
/// 都把它们全跑一遍。清理方案 T3 起不再转发，但窗口标题（`ReaderWindowController.bindTitle`）和工具栏浮窗仍直接订会话的
/// `objectWillChange`，所以每个笔点都写的值照旧用它（`PITFALLS.md` P-PAD-03，自测 `ink` 数刷新次数）。用到这几个值的只有阅读区 / 草稿纸各自订阅 `$名字` 的那几处，别处不需要被惊动。
/// 与 `@Published` 的差别：值**存好之后**才发（`@Published` 在存之前发）；订阅方一律跳一拍再读会话，两者等价。
@propertyWrapper
struct Quiet<Value> {
    private let subject: CurrentValueSubject<Value, Never>
    init(wrappedValue: Value) { subject = CurrentValueSubject(wrappedValue) }
    var wrappedValue: Value {
        get { subject.value }
        nonmutating set { subject.send(newValue) }
    }
    /// 订阅时先给一次当前值（同 `Published.Publisher`）。
    var projectedValue: AnyPublisher<Value, Never> { subject.eraseToAnyPublisher() }
}

/// 参考窗要的一条文档信息（`WorkspaceManager.refDocIndex()` 产出，随会话快照过一道）。
/// 路径与哈希给取图用，标题与进度给「打开时定位到那本书的进度」用。
struct RefDocInfo: Equatable {
    var path: String
    var hash: String
    var title: String
    var pageCount: Int
    var readPage: Int
    var readFrac: Double
    /// 这份内容开着扫描页对齐时的参数（`SCAN-ALIGN-PLAN.md`）：参考窗的页图、页尺寸、缓存键都按它。
    var align: ScanAlignTable? = nil

    /// 页图缓存键（同 `DocSession.displayKey`）。
    var displayKey: String { ScanAlignTable.displayKey(contentHash: hash, table: align) }
}

/// 一个打开中的 PDF 窗口的运行时状态。每个 reader 窗口一个。
@MainActor
final class DocSession: ObservableObject, Identifiable {
    /// 关标签/关窗后会话是否真的释放（笔迹字典、OCR 文本层、撤销栈都跟它走）：看这一行来不来。
    isolated deinit { DiagLog.ws("会话释放 \(title)") }
    /// 会话身份 = 标签身份 = 窗口身份（一个标签 = 一扇窗口，`ReaderWindowController.windowId` 就是它）。
    /// 按窗口分的东西（Agent 面板的宿主、截图提问挂到哪扇窗口的面板）也按它分（清理方案 65.5，原来另有一个 `windowID`）。
    let id = UUID()

    @Published var title = ""
    @Published var contentHash = ""
    @Published var pdf: PDFDocument?
    @Published var currentPageIndex = 0

    /// 当前会话对应的逻辑文档 id（笔迹持久化用；nil = 未加载文档）。
    var documentId: String?

    /// **当前生效的目录树**：有自建目录且没切回 PDF 目录时 = 自建目录，否则 = PDF 自带目录（`TOC-REVIEW-PLAN.md §2`）。
    /// 侧栏 Inspector、平板 `toc` 广播、「所在章节」提示共用同一份。只经 `applyTOC()` 写。
    /// `@Published` 安全：只在换文档 / 改目录时写，不是每帧量（对比 `readZoom` 的性能红线注释）。
    @Published var toc: [TOCEntry] = []
    /// PDF 自带的目录（后台解析，`DocTabModel.buildTOC`）。
    var pdfTOC: [TOCEntry] = []
    /// 自建目录（note kind=7，已排好序）。
    @Published var customTOC: [CustomTOCItem] = []
    /// 用户把目录页切回了「PDF 自带目录」（只在内存，换文档复位）。
    @Published var tocShowsPDF = false
    /// 目录页此刻显示的是自建目录。
    var tocIsCustom: Bool { !customTOC.isEmpty && !tocShowsPDF }

    /// 按上面三样重算 [toc]。
    func applyTOC() {
        toc = tocIsCustom ? CustomTOCItem.entries(customTOC) : pdfTOC
    }

    /// 这篇文档的回顾点（note kind=8，`ReviewMark.before` 序）。页边标记、Inspector 回顾分区用。
    @Published var reviewMarks: [ReviewMark] = []

    // MARK: 所属工作区
    //
    // `AppModel` 是 App 级单例、`WorkspaceManager` 是窗口级（多工作区并存），要把「平板跟随的这个
    // 窗口所在工作区」的书库广播给平板，经会话找到它。原来存一份快照（`AppModel` 当初不是 `@MainActor`、碰不得那个类），
    // 由标签在换文档 / 书库变了时拷进来；两边都是 `@MainActor` 之后改成直接持工作区（清理方案 66.6 / `app-session.md` D14）。
    weak var workspace: WorkspaceManager?
    var workspaceName: String { workspace?.name ?? "" }
    var workspaceFolder: URL? { workspace?.folder }
    var libraryDocs: [LibDocument] { workspace?.documents ?? [] }
    /// 参考窗取图 / 定位要的索引（id → 路径 / 哈希 / 标题 / 进度），工作区缓存着、书库变了才重建。
    var libraryRefIndex: [String: RefDocInfo] { workspace?.cachedRefDocIndex ?? [:] }

    /// 阅读区当前缩放倍率（相对 fit-width，1=贴合宽度）。`DocTabModel` 订它来存进度。
    /// ⚠️ **只许在缩放稳定后（settleRender）写一次，严禁每帧回报**（2026-07-29 掉帧根因，当时界面还是 SwiftUI）：
    /// 这是个 `@Published`，每写一次就向所有订阅 `DocSession` 的视图广播一遍 `objectWillChange`
    /// ——当时窗口根视图、Inspector、侧栏、缩略图列表、笔架全在订阅。缩放动画逐帧写它，等于每帧把整个
    /// 窗口的视图树重算一遍，阅读区自己那点渲染优化再怎么做都补不回来。相邻的 `readHFrac` 正是
    /// 为同一个理由被刻意排除在 `@Published` 之外。
    /// 仍保留 `@Published`：`DocTabModel.bindReadingPosition` 订它触发进度落库，稳定后一次的频率完全够用。
    @Published var readZoom: CGFloat = 1
    /// 待恢复的缩放倍率（`DocTabModel.load` 从库读入，`ReaderView` 首帧定基准后一次性套用）。非 @Published。
    var restoreZoom: CGFloat = 1
    /// 阅读区当前横向滚动比例（offsetX / pageW）。`ReaderView` 每帧写、存进度时读。
    /// **非 @Published**——每帧刷新，若发布会导致每帧重渲。
    var readHFrac: Double = 0
    /// 待恢复的横向滚动比例（`DocTabModel.load` 读入，`ReaderView` 首帧定位后一次性套用）。
    var restoreHFrac: CGFloat = 0

    /// 页面布局缓存（`PageLayout(doc:)` 要遍历全部页取尺寸，切标签重建时不该重算）。
    /// 换文档时由 `DocTabModel.load` 清空。
    var cachedLayout: PageLayout?

    /// 扫描页对齐参数（`SCAN-ALIGN-PLAN.md`）。**开着才非 nil**——开着时「页面」就是对齐后的那张：
    /// 出图、页尺寸、页内归一化坐标（笔迹 / 高亮 / 笔记 / OCR 行框…）全按它。
    /// 只在装载文档时写一次（`DocTabModel.load`，切换开关走整篇重载），非 @Published。
    var scanAlign: ScanAlignTable?
    /// 第 i 页的对齐参数（没开 / 越界 → nil）。所有 `PageBitmap` / `PageGeometry` 调用都从这里取。
    func pageAlign(_ page: Int) -> PageAlign? { scanAlign?.page(page) }
    /// 第 i 页的显示尺寸（pt）：CropBox 优先、含旋转换边；开着扫描页对齐就是对齐后的那张。没有这一页 → nil。
    /// 平板 `layout`、长按判定、粘贴折算、草稿纸页底图都按它（P0-25：原来三处手写 `bounds(for:)`、漏了旋转）。
    func pageSize(_ i: Int) -> CGSize? {
        guard let pdf, i >= 0, i < pdf.pageCount, let page = pdf.page(at: i) else { return nil }
        return PageBitmap.displaySize(page, align: pageAlign(i))
    }
    /// 第 i 页的显示纵横比（页高 / 页宽）；拿不到按 A4（`PageAspect.fallback`）。
    func pageAspect(_ i: Int) -> Double { pageSize(i).map(PageAspect.of) ?? PageAspect.fallback }
    /// 显示身份：页图缓存键（内存 + 磁盘）、阅读区 `.id`、平板 `layout.v` 都用它（方案 §3.1）。
    /// 没开对齐 = `contentHash`，行为与对齐功能出现之前逐字节相同。
    var displayKey: String { ScanAlignTable.displayKey(contentHash: contentHash, table: scanAlign) }
    /// 正在替本会话向 `PageRenderEngine` 声明 wanted 的阅读区（键 = `ReaderView.clientID`，值 = 它的
    /// 收尾闭包，弱引用视图，`ReaderView.releaseRetainers`）。`teardown` 要先替它们把 wanted 清空、放掉
    /// NSEvent 监视器与防抖闭包，再 `purge`——引擎靠「还有没有窗口声明要这份文档的键」判断能不能清，
    /// 而关窗时 `teardown` 跑在阅读区自己收尾**之前**（SwiftUI 时期是 AppKit 直接销毁 hosting 视图、`onDisappear` 来不来
    /// 没有保证），自己的 wanted 还挂着就会把自己当成「别的窗口还在看」而跳过——2026-09-10 实测：
    /// 关掉全部工作区，缓存里 18 张页图一张没清；监视器不放，视图拷贝连着页图也永远活着。
    var renderClients: [String: () -> Void] = [:]
    /// 本次打开的分段计时（`DocTabModel.select` 开账，装载各步与后台到的里程碑往里记，见 `OpenTrace`）。非 @Published：纯记账，不驱动界面。
    var openTrace: OpenTrace?
    /// 画板模式（v12，逐文档记）：页面两侧的空白也是可书写区，横向按笔迹软边界生长。
    /// 页边笔迹仍是**页内笔迹**（note kind=2、归属那一页），只是归一化 x 越出 0~1 —— 见 `CanvasMargin`。
    @Published var canvasMode = false
    /// 当前每侧页边宽度（页宽的倍数）。阅读区（`ReaderView.applyCanvasMargin`）是唯一写入方，
    /// `AppModel.broadcastCanvas` 读它推给平板。**非 @Published**——同 `readHFrac`，避免跳档时
    /// 把整窗视图树重算一遍（它只是给广播看的一个数，界面自己有 `canvasMarginState`）。
    var canvasMarginLive: Double = CanvasMargin.step
    /// 已落库的笔画快照（id → 值，只记写成功的，`PersistedList`），用于增量对账（新增/内容变更 upsert、擦除 delete），非 @Published。
    /// 值快照而非纯 id 集合：框选移动后 id 不变、点集变，纯 id 对账会漏写。
    var persistedStrokes = PersistedList<InkStroke>()
    /// 笔迹**异步装载**的代次（`DocTabModel.ensureInkWindow`）：每次开文档 +1，后台读库/解码完成回主线程时
    /// 对不上就丢弃——用户在解码期间已经切走/关掉了。非 @Published。
    var inkLoadGeneration = 0

    // 笔迹按页窗口装载（`InkWindow` / `INK-PAGING-PLAN.md §4`）：`strokes` 只是**已装载页**的集合。全部非 @Published。
    /// 已装载的页（这些页的笔迹在 `strokes` 里、对账集里）。
    var inkLoadedPages = Set<Int>()
    /// 正在后台读的页（别重复发请求）。
    var inkLoadingPages = Set<Int>()
    /// 阅读区在 settle 后报的实化范围 → `DocTabModel` 据此装载/淘汰。不是 @Published：每次 settle 一发，
    /// 不走视图树。
    let inkWindowRequests = PassthroughSubject<ClosedRange<Int>, Never>()
    /// 「这一页现在就要在内存里」（平板对某页擦除/框选/粘贴前调）：不在窗口里就同步读那一页。
    /// 由 `DocTabModel` 装上。
    var inkEnsureLoaded: ((Int) -> Void)?
    /// 画板模式页边溢出的**全篇**首值（开文档一条 SQL 从 anchor 列算出，`LibraryStore.inkXExtent`）：
    /// 内存里只有窗口内的笔迹，光扫它们会把远处页边的笔迹裁掉。只增不减（同 `growCanvasMargin`）。
    var inkOverflowSeed: Double = 0
    /// 全篇的页边溢出量 = 首值 ∨ 窗口内实扫（新画的、平板发来的都在窗口里）。替代原来的 `CanvasMargin.overflow(strokes)`。
    func inkOverflow() -> Double { max(inkOverflowSeed, CanvasMargin.overflow(strokes)) }

    /// 某图层**全篇**笔数（窗口外的也算：一条 `json_extract` 的 GROUP BY，几千行几十毫秒——只在删层确认时问一次）。
    /// 库不可用时退回内存计数。
    func inkStrokeCount(layerId: UUID) -> Int {
        guard let id = documentId, let store, let counts = try? store.inkLayerCounts(documentId: id) else {
            return strokes.filter { $0.layerId == layerId }.count
        }
        var n = counts[layerId.uuidString.uppercased()] ?? 0
        if layerId == InkLayer.defaultID { n += counts[""] ?? 0 }   // 老行没有 `layerId` 键 = 默认图层
        return n
    }

    /// 删整层的笔迹：内存里的摘掉（对账把它们删库），窗口外的行直接一条 SQL 删——那些内存里没有、对账够不着。
    func deleteInkStrokes(layerId: UUID) {
        strokes.removeAll { $0.layerId == layerId }
        guard let id = documentId, let store else { return }
        try? store.deleteInkStrokes(documentId: id, layerId: layerId.uuidString,
                                    isDefaultLayer: layerId == InkLayer.defaultID)
    }

    /// 编辑撤销栈（页内笔迹 + 文字注解 / 草稿纸笔迹各一条，见 `InkUndo.swift`）。
    /// **瞬态、非 @Published**：换文档由 `DocTabModel` 清空；菜单可用性在 `validateMenuItem`
    /// 里现问现答，不必让它每记一笔就把整窗视图树重算一遍。
    let inkUndo = InkUndoStack()
    let scratchUndo = InkUndoStack()

    /// 上一次收笔的时刻（`AppModel.inkEnd` 写，`DocTabModel.persistInk` 读）。**非 @Published**——
    /// 纯诊断用：它与 `persistInk` 开跑那一刻的差 = 从 `strokes` 变到 `DocTabModel` 的订阅派下来
    /// 花了多久（见 `DocTabModel+Persistence.swift` 里那段「派发 / 对账」的说明）。
    /// 只有开了 `DiagLog.pad` 才会被读，平时零成本。
    var lastInkEndAt: CFAbsoluteTime = 0

    // 实时手写：已完成笔画 + 正在书写的一笔。
    @Published var strokes: [InkStroke] = [] { didSet { inkRev &+= 1 } }
    /// 正在写的这一笔：每个笔点都写，所以用 `@Quiet`（不惊动整扇窗口，见 `Quiet`）。
    @Quiet var liveStroke: InkStroke?

    // 笔迹图层（挂逻辑文档，全版本共用）：按 sortOrder 升序维护。
    @Published var inkLayers: [InkLayer] = [] { didSet { inkRev &+= 1 } }

    /// 笔迹/图层的修改序号：[strokes] 或 [inkLayers] 每被写一次就 +1，给
    /// [visibleStrokesByPage] 的记忆化当键。**只数次数、不比内容**——比数组内容正是那条
    /// 「每帧 O(总点数)」的红线。改笔色/改线宽/切图层可见性
    /// 都是对数组本身赋值，一样会命中 `didSet`，所以这个键是完备的。
    private(set) var inkRev: UInt64 = 0
    /// [visibleStrokesByPage] 的单槽记忆（同一 `inkRev` + 同一 `range` 直接复用）。
    private var strokeBuckets: (rev: UInt64, range: ClosedRange<Int>, out: [Int: [InkStroke]])?
    /// 已落库的图层快照（id → 值），用于增量对账，非 @Published。
    var persistedInkLayers = PersistedList<InkLayer>()
    /// 新笔画落在哪一层；不持久化，每次开文档默认第一层（`loadInkLayers` 设置）。
    @Published var activeLayerID: UUID?

    /// 当前可见的图层 id 集合（渲染/擦除/框选公用）。
    var visibleLayerIDs: Set<UUID> { Set(inkLayers.filter(\.visible).map(\.id)) }

    /// `range` 内各页当前可见的笔迹，按图层 `sortOrder` 排（同层内保持原相对顺序），供渲染直接消费。
    /// ⚠️ **按页取用请一律走这个批量版**：阅读区每帧要为每一实化页各取一次，逐页版等于每页都重建一次
    /// 图层序字典 + 全量扫描 + 排序，复杂度 O(页数 × 笔迹数 × log)，缩放动画下直接吃光帧预算
    /// （2026-07-29 按钮缩放掉帧的成因之一）。批量版把它压回一次 O(笔迹数)。
    func visibleStrokesByPage(in range: ClosedRange<Int>) -> [Int: [InkStroke]] {
        guard !strokes.isEmpty else { return [:] }
        // 记忆化（键 = `inkRev` + `range`，见 [inkRev]）：阅读区每次刷新笔迹层都要调它（`ReaderView`；
        // SwiftUI 时期是每次 body 求值都调），滚动/缩放期间一秒要跑几十次、笔迹却基本不动。
        // 2026-09-05 采样实测它占主线程 126ms/8s（全窗每帧重建那条链修好后仍是白扫）。
        if let c = strokeBuckets, c.rev == inkRev, c.range == range { return c.out }
        let order = Dictionary(uniqueKeysWithValues: inkLayers.enumerated().map { ($1.id, $0) })
        let vis = visibleLayerIDs
        var acc: [Int: [(seq: Int, stroke: InkStroke)]] = [:]
        for (seq, s) in strokes.enumerated() where range.contains(s.page) && vis.contains(s.layerId) {
            acc[s.page, default: []].append((seq, s))
        }
        let out = acc.mapValues { items in
            items.sorted { (order[$0.stroke.layerId] ?? 0, $0.seq) < (order[$1.stroke.layerId] ?? 0, $1.seq) }
                 .map(\.stroke)
        }
        strokeBuckets = (inkRev, range, out)
        return out
    }

    // MARK: 草稿纸（scratch_pad 表 + note kind=4，v8）
    //
    // 草稿纸是**盖在 PDF 之上的一层 UI**，不属于任何一页；一篇文档可有多张，各自锚在创建处。
    // 打开哪张是**窗口级**状态（`openPadID`），平板跟随它（见 `AppModel.broadcastScratchPads`）。

    /// 本文档的全部草稿纸（按创建序）。
    @Published var scratchPads: [ScratchPad] = []
    /// 已落库的草稿纸快照（id → 值），增量对账用，非 @Published。
    var persistedScratchPads = PersistedList<ScratchPad>()
    /// 当前打开的草稿纸（nil = 没开，阅读区照常）。开着时笔迹只落在草稿纸上（用户要求）。
    @Published var openPadID: UUID?
    /// **全部**草稿纸上的已完成笔迹（不分纸；点集是画布坐标）。渲染时按 `padId` 过滤一次即可
    /// ——同时只可能开一张纸，不像页内笔迹要每帧按页分桶，故不做 `visibleStrokesByPage` 那种批量版。
    @Published var scratchStrokes: [InkStroke] = [] { didSet { scratchStrokesRevision &+= 1 } }
    /// 每改一次 `scratchStrokes` 加一：按纸过滤的结果、笔迹外框都按它缓存（`strokes(pad:)` / `inkBounds(pad:)`）。
    private(set) var scratchStrokesRevision = 0
    private var padStrokesCache: (rev: Int, pad: UUID, list: [InkStroke])?
    private var padBoundsCache: (rev: Int, pad: UUID, bounds: CGRect?)?
    /// 已落库的草稿纸笔迹快照（id → 值），增量对账用，非 @Published。
    var persistedScratchStrokes = PersistedList<InkStroke>()
    /// 草稿纸上正在书写的那一笔（与页内的 `liveStroke` 分开，免得两条链路互相看见对方的半成品）。
    @Quiet var scratchLive: InkStroke?

    // MARK: 画板笔记（board_note / board_item，v16，`BOARD-NOTE-PLAN.md`）
    //
    // 画板标签的会话没有 PDF，只有一张永远开着的草稿纸（`scratchPads = [board.asPad]`、`openPadID = board.id`），
    // 草稿纸那条链路原样复用；落库由 `DocTabModel+Board` 改写到画板两张表。

    /// 本会话显示的画板笔记（nil = 不是画板标签）。与 `pdf` 互斥。
    @Published var board: BoardNote?
    /// 画板上的图（`board_item` kind=2），按叠放序。
    @Published var boardImages: [BoardImage] = []
    /// 已落库的画板图片快照（id → 值），增量对账用，非 @Published。
    var persistedBoardImages = PersistedList<BoardImage>()
    /// 画板落库的对账快照（`board_note` 那一行）。
    var persistedBoard: BoardNote?
    /// 分页画板的页（v17，按顺序；空 = 无限画布）。条目在会话里一律是画布坐标，落库时才按页换成页内坐标。
    @Published var boardPages: [BoardPage] = []
    var persistedBoardPages = PersistedList<BoardPage>()
    /// 是不是分页画板。
    var isPagedBoard: Bool { isBoard && !boardPages.isEmpty }
    var boardLayout: BoardLayout { BoardLayout(pages: boardPages) }
    /// 分页画板与平板同步滚动（`BOARD-NOTE-PLAN.md §12`）：平板滚到的位置（`boardScroll` C→S，页 + 页内比例 + 平板时钟毫秒），
    /// 开着这篇的画板视图订阅它、平滑跟过去（同 PDF 的 `scrollAnchor` origin=pad）。
    let boardScrollFromPad = PassthroughSubject<(page: Int, frac: Double, t: Double), Never>()
    /// 这篇分页画板此刻的同步位置（页 + 页内比例）：画板视图在时是视图的位置；标签没激活（没有视图）时是平板最后滚到的位置
    /// （`AppModel.applyBoardScroll` 记）。新平板接入 / 切到这篇时补发它，视图重新出现时按它摆。换篇时清掉（`DocTabModel+Board`）。
    var boardScrollAnchor: (page: Int, frac: Double)?
    /// 正显示着这篇画板的视图（窗格只给激活的标签建画板视图，切走就拆）。nil = 没有视图，平板滚动由 AppModel 记位置、写库。
    weak var boardView: AnyObject?
    /// 是不是画板标签（平板 `boards.kind`、窗格装配、笔架都看它）。
    var isBoard: Bool { board != nil }
    /// 本会话所属工作区的画板列表（平板 `boards` 广播用）。
    var workspaceBoards: [BoardNote] { workspace?.boards ?? [] }
    /// 本标签正显示着 Markdown 笔记（平板 `boards.kind = 1`，客户端据此显示空状态）。
    var showsMarkdown = false
    /// 本标签正显示的那篇 Markdown 笔记（平板 `mdNote` 发它的正文，`PROTOCOL.md §4.10`）。由 `DocTabModel.noteRef` 写。
    var markdownRef: NoteRef?
    /// 本标签正显示着习题：那一组的范围键（`ExerciseScope.key`；空 = 不是习题标签）。平板 `boards.kind = 3`、
    /// `current` = 它，客户端跟随时显示同一组（`EXERCISE-PLAN.md §10.4`）。由 `DocTabModel.exerciseScope` 写。
    var exerciseScopeKey = ""

    var openPad: ScratchPad? { scratchPads.first { $0.id == openPadID } }
    /// 某张草稿纸上的笔迹（按原顺序）。
    /// 一张纸上的笔迹。🔴 **按修订号缓存**（2026-11-28，用户：「草稿纸页数越多打开越慢」）：草稿纸视图里 `hasContent` /
    /// 内容范围 / 视口夹取每次视口变化（滚动、缩放的每一帧）都要它，原来每次都把整个画板的笔迹筛一遍、复制一份。
    func strokes(pad: UUID) -> [InkStroke] {
        if let c = padStrokesCache, c.rev == scratchStrokesRevision, c.pad == pad { return c.list }
        let list = scratchStrokes.filter { $0.padId == pad }
        padStrokesCache = (scratchStrokesRevision, pad, list)
        return list
    }

    /// 一张纸上笔迹的外框（画布坐标，不含线宽余量；没有笔迹 = nil）。同样按修订号缓存：原来视口每变一次都把每条笔迹的每个点
    /// 过一遍（`ScratchBounds.contentBounds`），分页画板页数一多，打开和滚动都跟着慢。
    func inkBounds(pad: UUID) -> CGRect? {
        if let c = padBoundsCache, c.rev == scratchStrokesRevision, c.pad == pad { return c.bounds }
        let b = ScratchBounds.contentBounds(strokes(pad: pad))
        padBoundsCache = (scratchStrokesRevision, pad, b)
        return b
    }

    // 文字注解（note kind=0）。运行时驻留于此，阅读区(渲染标记)与 Inspector(列表) 共读；
    // 由 `DocTabModel` 订阅它增量对账落库（新增/编辑 upsert、删除 delete），与手写笔迹同套路。
    @Published var textNotes: [TextNote] = []
    /// 已落库的文字注解快照（id → 值），用于增量对账（检测新增/内容变更/删除），非 @Published。
    var persistedTextNotes = PersistedList<TextNote>()
    /// 「把这条笔记的气泡展开」的一次性请求（`unireader://open?note=…` 链接，见 `DeepLinkRouter`）。
    /// 气泡开合是阅读区的视图状态（`ReaderView.expandedNotes`，瞬态不落库）：阅读区在就当场送到，
    /// 还没建好（文档刚开）就存着、阅读区首帧 `setup` 接上时送（`PendingEvent`）。文字笔记与图片笔记共用。
    let revealNote = PendingEvent<UUID>()

    // 笔记类型（工作区级，meta JSON 持久化）。阅读区（图钉/编辑器）与 Inspector（标识/筛选）共读；
    // 由 `ReaderView.saveNoteTypes` 增删改并整体落库；「通用」为内置兜底，不在此数组。
    @Published var noteTypes: [NoteType] = []
    /// Inspector 笔记列表筛选：.all 全部 / .only(nil) 通用 / .only(id) 指定类型。仅内存，重启复位。
    @Published var noteTypeFilter: NoteTypeFilter = .all

    // 文字高亮（note kind=3）。同上套路：阅读区铺色 + Inspector 列表，`DocTabModel` 订阅它增量对账。
    @Published var highlights: [Highlight] = []
    /// 已落库的高亮快照（id → 值），增量对账用，非 @Published。
    var persistedHighlights = PersistedList<Highlight>()

    // 图片笔记（note kind=6，`IMAGE-NOTE-PLAN.md`）。同上套路：阅读区图钉/气泡 + Inspector 列表，
    // `DocTabModel` 的 `.onChange` 增量对账落库（落库那一步顺带对账图片本体的待删除状态）。
    @Published var imageNotes: [ImageNote] = []

    /// 这几张图的文件刚到（`WorkspaceManager.imageFilesArrived`）：用到它们的图片笔记 / 画板图片再发一次变化，
    /// 阅读区气泡、Inspector、画板跟着重新取图（原值不变，落库对账不会多写，清理方案 P0-34）。
    func imageFilesArrived(_ shas: Set<String>) {
        if imageNotes.contains(where: { shas.contains($0.image) }) { imageNotes = imageNotes }
        if boardImages.contains(where: { shas.contains($0.image) }) { boardImages = boardImages }
    }
    /// 已落库的图片笔记快照（id → 值），增量对账用，非 @Published。
    var persistedImageNotes = PersistedList<ImageNote>()

    // 书签（note kind=5，`REQUIREMENTS.md §1.9`）。同上套路：目录树里与 TOC 合并显示，
    // `DocTabModel` 的 `.onChange` 增量对账落库。列表**恒按 `Bookmark.before` 有序**
    // （读库时排一次，新增/改名后再排一次）——合并算法与三端显示都指望这个不变量。
    @Published var bookmarks: [Bookmark] = []
    /// 已落库的书签快照（id → 值），增量对账用，非 @Published。
    var persistedBookmarks = PersistedList<Bookmark>()

    /// 待命名的书签（非 nil = 正在弹命名框）。名字必填，所以「加书签」这个动作分两步：
    /// 先记下落点，输入并确认后才真的落进 [bookmarks]。取消 = 什么都不留下。
    @Published var bookmarkDraft: BookmarkDraft?

    // 平板笔悬停位置（nil = 无悬停 / 已落笔）。
    @Quiet var hover: HoverPoint?

    // 环形选笔盘（nil = 未呼出）。长按触发，判定全程 Mac 端处理。
    @Quiet var radial: RadialState?

    // 长按进度环（nil = 无）：落笔起计，Mac 在笔尖处 300ms 起显示、1s 填满，随后展开成 radial。
    @Quiet var pressRing: PressRing?

    // 滚动锚点（跨视口同步）。
    //
    // 🔴 **这条绝不能是 `@Published`**（2026-09-05 `sample` 实测定位，触控板滚动掉帧的根因）。
    // 本机滚动时 `ReaderView.maybeEmit` 每帧（120Hz 节流）写它一次，而 `DocTabModel.bind`
    // 把本会话的 `objectWillChange` 转发给自己、`TabsModel` 再转发一层 → **每帧把整扇窗标脏**：
    // 侧栏 `List` 全量重建（每行还各查一次 SQLite + stat；当时侧栏还是 SwiftUI 的 `List`）、
    // 工具栏重跑一遍 AutoLayout、窗口标题重刷。8 秒采样里 `CA::Transaction::commit` 独占主线程
    // 2571ms（= 忙碌时间的 80%），而同期页图渲染队列只有 85ms —— 卡的从来不是渲染。
    // 与 `readZoom` 上那条注释是同一个病，这里是**滚动路径**上没修的那一半。
    //
    // 于是拆成两条：本条是**真相源**（普通属性，谁要谁读，不触发任何刷新），可观察的那条是
    // [foreignAnchor] —— 需要「被通知」的只有别处发来的锚点，本机自己滚出来的没人需要观察。
    private(set) var scrollAnchor: ScrollAnchor?

    /// **非本机**滚动产生的锚点（平板 `"pad"` / 恢复 `"restore"` / 跳转 `"toc"` …）。
    /// 阅读区只观察这一条（`ReaderView` 订它）；`origin == "mac"` 不写这里，
    /// 所以本机滚动一帧都不会惊动视图树。理由见上面 [scrollAnchor] 的红线。
    @Published private(set) var foreignAnchor: ScrollAnchor?

    /// 锚点变化的**非观察式**回调（由 `DocTabModel.bind` 装上：平板广播 + 进度节流落库）。
    /// 这两件事本来就不刷新任何视图，走回调而不是 `@Published`，理由同上。
    var onAnchorChanged: ((ScrollAnchor) -> Void)?

    private var anchorSeq = 0
    /// 上一条记进 `[PROG]` 日志的位置（页 + 页内比例合成的连续进度），用来只记「跳变」的本机滚动。
    private var lastLoggedAnchor: Double = -1
    func emitAnchor(page: Int, frac: Double, origin: String, senderT: Double = 0, centerSpan: Double? = nil) {
        Probe.hit(.anchorEmit)
        if !Thread.isMainThread { Probe.hit(.anchorOffMain) }   // 锚点只许在主线程发（回调进 DocTabModel 存进度、给平板广播；清理方案 P0-9）
        anchorSeq += 1
        let a = ScrollAnchor(page: page, frac: min(max(0, frac), 1), seq: anchorSeq,
                             origin: origin, senderT: senderT, centerSpan: centerSpan)
        // 进度排查（默认关，见 `DiagLog.progress`）：别处发来的锚点一律记；本机滚动每帧一条会把日志冲没，
        // 只记**跳变**（一次跨过大半页以上 —— 正常滚动做不到，那就是位置算飞了）。
        if DiagLog.progressEnabled {
            let prog = Double(a.page) + a.frac
            let jumped = lastLoggedAnchor >= 0 && abs(prog - lastLoggedAnchor) > 0.75
            if origin != "mac" || jumped {
                DiagLog.progress("锚点 \(origin)\(origin == "mac" && jumped ? "(跳变)" : "") "
                    + "\(DiagLog.pos(a.page, a.frac)) seq=\(a.seq) "
                    + (lastLoggedAnchor >= 0 ? String(format: "上一条=%.3f ", lastLoggedAnchor) : "")
                    + DiagLog.doc(documentId, title))
            }
            lastLoggedAnchor = prog
        }
        scrollAnchor = a                          // 真相源先落定
        if origin != "mac" { foreignAnchor = a }   // 只有别处来的才惊动视图
        onAnchorChanged?(a)
    }

    // MARK: 跳转历史（每文档一份，纯内存不落库；见 `JumpHistory`）

    /// 本文档走过的跳转轨迹。换文档时由 `DocTabModel.load` 清空。
    @Published var jumps = JumpHistory()

    /// 阅读区当前文字选区的镜像（MCP `get_current_view` 给 Agent 看「用户选中了什么」）。
    /// 选区本体在 `ReaderView` 自己身上（视图状态），模型层拿不到；阅读区在选区变化时写这里一次。
    /// **普通属性、不 `@Published`**：拖选期间每个鼠标事件都在改它，进视图树就是每次拖动重算整窗
    /// （`readZoom` 那条红线的同款）。换文档时 `DocTabModel.load` 清空。
    var currentSelection: TextSelection?

    /// 此刻停在哪儿 —— 作为「离开点」入历史。位置取一路维护着的 `scrollAnchor`
    /// （本机滚动每帧在写），它比 `currentPageIndex` 多一个页内比例，回来才回得准。
    var currentMark: JumpMark {
        JumpMark(page: scrollAnchor?.page ?? currentPageIndex,
                 frac: scrollAnchor?.frac ?? 0, kind: .reading)
    }

    /// **所有非连续跳转的唯一入口**：记一条历史 + 定页 + 发锚点。
    ///
    /// 连续滚动（origin `"mac"`/`"pad"`）与开文档/切标签的恢复（`"restore"`）**不走这里**——
    /// 那些不是「跳转」，记进历史只会把轨迹淹掉。
    /// `centerSpan` 见 `ScrollAnchor.centerSpan`（历史里仍按 `frac` 贴顶记）。
    func jump(page: Int, frac: Double, kind: JumpKind, label: String = "", origin: String = "toc",
              centerSpan: Double? = nil) {
        onWillJump?(currentMark)
        jumps.record(leaving: currentMark,
                     to: JumpMark(page: page, frac: frac, kind: kind, label: label))
        currentPageIndex = page
        emitAnchor(page: page, frac: frac, origin: origin, centerSpan: centerSpan)
    }

    /// 历史内导航（后退/前进/点浮窗列表）：跳过去，但**不再记新历史**——
    /// 否则每退一步都会生出一条新记录，越退越多、再也退不回去（自噬）。
    private func goToMark(_ m: JumpMark) {
        currentPageIndex = m.page
        emitAnchor(page: m.page, frac: m.frac, origin: "toc")
    }

    /// 跳转之前告诉所在窗口（离开的位置）：工具栏「返回」的跨标签历史也记这一笔（`TabsModel.pdfWillJump`，2026-11-13）。
    var onWillJump: ((JumpMark) -> Void)?

    /// 工具栏「返回」/ ⌘[ 回到窗口历史里的某处：跳过去，不记历史（同 `goToMark`）。
    func revisit(_ m: JumpMark) { goToMark(m) }

    func jumpBack() { if let m = jumps.back() { goToMark(m) } }
    func jumpForward() { if let m = jumps.forward() { goToMark(m) } }
    func jumpToMark(id: UUID) { if let m = jumps.go(to: id) { goToMark(m) } }
    func clearJumps() { jumps.reset() }

    // MARK: 全文搜索（T2）——整本书的 OCR 文字 + PDF 自带文字一起搜（`TextSearch`），防抖后台跑，边打字边高亮+跳最近的命中。

    @Published var searchQuery = ""
    @Published var searchMatches: [TextMatch] = []
    @Published var currentMatchIndex: Int?
    @Published var isSearching = false
    var searchTask: Task<Void, Never>?
    /// 搜索语料（独立的 `PDFDocument` + 全书 OCR 文字与索引），只在 `TextSearch.queue` 上用。
    /// 搜索框清空 / 换文档 / OCR 状态重置就丢——内存和文件句柄只在搜索期间占着。
    var searchCorpus: TextSearch.Corpus?
    var searchToken: TextSearch.Token?
    // MARK: OCR（T3，PP-OCRv6：云端 Paddle API 或本机 OCR 服务，二选一，见 `OCRBackend`）
    // ——逐页按需 + 手动全量；结果=准确文本层，选择/复制/搜索改用它。
    // 数据流：可见页 → 查 ocr_page 缓存(命中即用) → miss 则渲页图上传引擎 → 回填缓存 → ocrRuns 刷新。
    // 缓存键 = (内容 hash, 页, provider)；provider 按引擎分开，随内容走、换机复用；网络任务并发上限 3。

    @Published var ocrEnabled = false                     // 本文档启用 OCR 文本层
    /// 页 → 已识别的行级文本框（阅读顺序）。**这是真源**（落库、建水印指纹都用它）；
    /// 选择/分组/上色一律走 `ocrVisibleRuns(page:)`（滤掉水印块），别直接消费这个字典。
    @Published var ocrRuns: [Int: [TextRun]] = [:] {
        didSet { invalidateOCRDerived() }                  // 行变了 → 分组/水印/可见行缓存全作废（懒重算）
    }
    var ocrGroupCache: [Int: [Int]] = [:]         // 页 → 分组 id（列/块聚类，与**可见**行同序）
    // MARK: 水印块忽略（`OCRWatermark`）——扫描件的平铺水印会被 OCR 认成一堆大字块，混进正文选择

    /// 忽略平铺水印块（默认开，OCR 面板可关）。关掉 = 拿到全部识别行（含水印）。
    @Published var ocrIgnoreWatermark = true {
        didSet { invalidateOCRDerived() }
    }
    var ocrMaskCache: [Int: [Bool]] = [:]         // 页 → 水印掩码（与该页原始行同序）
    var ocrVisibleCache: [Int: [TextRun]] = [:]   // 页 → 已滤水印的行（拖选每个事件都要，别重复过滤）
    var wmProfile = OCRWatermark.Profile()        // 全书水印指纹（跨页统计）
    var wmProfilePages = 0                        // 建指纹时的样本页数（用于决定何时重建）
    @Published var showOCRBlocks = false                  // 调试/demo：把 OCR 识别块按块上色画出来（量化排版/选择）
    @Published var ocrBlockGrouped = false                // 调试上色模式：false=每块独立色 / true=可选分组同色（列/块聚类）
    @Published var ocrActivePages: Set<Int> = []          // 正在网络识别的页
    @Published var ocrLastError: String?
    @Published var ocrQueue: [Int] = []           // 待识别队列（@Published 让面板进度实时刷新）
    var ocrInFlight = 0
    let ocrMaxConcurrent = 3
    /// 供 OCR 缓存读写（App 级 `WorkspaceManager.store`，由 `DocTabModel.load` 注入）。仅主线程访问。
    var store: LibraryStore?
    /// OCR 页图渲染用串行队列。
    static let ocrRenderQueue = DispatchQueue(label: "tech.xvanturing.unireader.ocr-render", qos: .userInitiated)
    /// OCR 渲染专用的**独立 `PDFDocument` 实例**（懒建，换文档时由 `reloadOCRState` 置空）。
    /// ⚠️ 理由同 `PadRenderService.setPad`（2026-07-27 实测）：`PDFDocument`/`PDFPage` 不是线程安全的，
    /// 而 OCR 渲染跑在 `ocrRenderQueue`、Mac 阅读区渲染跑在 `PageRenderEngine` 的串行队列——
    /// 共用 `self.pdf` 就是两个后台队列并发操作同一份 PDFKit 内部状态（平板那条管线因此白过屏）。
    var ocrRenderPDF: PDFDocument?
    /// 在途的网络 OCR 任务（页 → task）。留着句柄只为**关窗时能取消**：任务闭包捕获着
    /// `ocrRenderPDF`，不取消的话那份 PDF 会一直吊到网络请求自己结束（见 `teardown`）。
    var ocrTasks: [Int: Task<Void, Never>] = [:]
    /// 库里这本书（当前引擎）已识别的页数。`ocrRuns` 只含已读进内存的页（重启后按可见页懒加载），
    /// 面板进度要按库里的数算，否则全量识别完重启后显示成「3 of 14」。
    @Published var ocrStoredCount = 0   // 只由 `DocSession+OCR` 改
    /// 正在后台读缓存的页（别重复读）。换文档 `reloadOCRState` 清空。
    var ocrCacheLoading = Set<Int>()
    // MARK: - 关窗收尾

    /// 关窗时**立刻**放掉本会话持有的一切文件引用：两份 `PDFDocument`（阅读区的 + OCR 渲染副本）、
    /// 库连接引用、在途的网络 OCR 任务（它们捕获着 OCR 那份 PDF）。
    ///
    /// ⚠️ 为什么要显式做、而不是等这个 `DocSession` 自己析构：它的强引用挂在 `DocTabModel` 上，
    /// 关窗后这一串对象何时释放没有保证；只要 `PDFDocument` 活着，那本 PDF 的文件
    /// 就一直被打开着，工作区所在的**可移动硬盘弹不出去**（用户 2026-08-05 报）。
    ///
    /// ⚠️ **严禁在这里清 `strokes` / `inkLayers` / `textNotes` / `highlights` / `scratchPads` /
    /// `scratchStrokes`**：它们的落库是 `DocTabModel` 里订阅它们的增量对账，清空 = 对账认定
    /// 「用户删光了」→ 把整篇笔记从库里删掉。本方法只碰**文件引用**，不碰任何会被对账看到的数据。
    func teardown() {
        clearSearch()
        for t in ocrTasks.values { t.cancel() }
        ocrTasks = [:]
        ocrQueue = []
        ocrRenderPDF = nil
        // 这份文档的页图缓存整批清掉（`docKey` 就是 contentHash，见 `ReaderPaneController` 建 `ReaderView` 那处）。
        // 不清的话关窗/换文档后那几百 MB 会一直挂到被别的文档慢慢挤掉——引擎内部会先确认
        // 没有别的窗口还在看同一份文档，多窗口场景不会误伤。**必须赶在 contentHash 清空之前。**
        // 先把本会话自己的阅读区从「还在看」的名单里摘掉（理由见 `renderClients`），否则清不动。
        for (c, cleanup) in renderClients {
            PageRenderEngine.shared.setWanted([], client: c)
            PageHoldings.shared.remove(client: c)
            cleanup()
        }
        renderClients.removeAll()
        PageRenderEngine.shared.purge(doc: displayKey)   // 页图键的 doc 段是显示身份（开着对齐时带戳）
        contentHash = ""     // 在途 OCR 任务回主线程时按 hash 自弃（既有机制），不会再动已清空的状态
        store = nil
        toc = []
        pdfTOC = []
        customTOC = []
        reviewMarks = []
        weak var probe = pdf
        pdf = nil
        // 诊断：`pdf` 置 nil 后这份文档理应立刻销毁；若还有视图吊着它（SwiftUI 时期阅读区 / 缩略图列表
        // 是按值拿到它的），文件就还开着 —— 静默失效最难查，留个可开关的观察窗口（见 `DiagLog.ws`）。
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if probe != nil { DiagLog.ws("teardown：⚠️ PDFDocument 仍存活（文件未关闭）\(self?.title ?? "")") }
        }
    }
}
