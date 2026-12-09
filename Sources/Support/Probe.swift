import Foundation

/// 自测模式（`Sources/SelfTest/`，只在 Debug 包里有，见 `docs/SELFTEST.md`）与界面测试用的计数器：
/// 在热路径上记「这件事发生了几次 / 花了多少微秒」，测试前后各取一次，断言「写一笔不该让窗口标题刷新几百次」这类事。
///
/// 平时（正式包、普通 Debug 运行）`enabled` 恒为假，`hit` 第一行就返回；只有自测模式 / 界面测试里打开。
/// 键是 `ProbeKey` 的一个值，埋点与检查共用同一个枚举：改名两边一起变，删了埋点而枚举还在由 `scripts/lint-rules.sh` 的 `probe-keys` 查出来。
enum Probe {
    /// 只在 `SelfTest.configure()`（启动早期、主线程）与界面测试里改。
    static var enabled = false
    private static let lock = NSLock()
    private static var counts = ProbeCounts()
    private static var notes: [String] = []

    @inline(__always) static func hit(_ key: ProbeKey, _ n: Int = 1) {
        guard enabled else { return }
        lock.lock()
        counts.counts[key, default: 0] += n
        lock.unlock()
    }

    /// 给一段代码计时：打开时记一次（`counts[key]`）并累计微秒（`counts.micros(key)`）；平时直接跑 `body`。
    @inline(__always) @discardableResult
    static func time<T>(_ key: ProbeKey, _ body: () throws -> T) rethrows -> T {
        guard enabled else { return try body() }
        let t0 = CFAbsoluteTimeGetCurrent()
        defer { elapsed(key, since: t0) }
        return try body()
    }

    /// 同 `time`，给不方便包成一段闭包的代码用：从 `t0`（`CFAbsoluteTimeGetCurrent()`）到现在算一次。
    static func elapsed(_ key: ProbeKey, since t0: CFAbsoluteTime) {
        guard enabled else { return }
        let us = Int((CFAbsoluteTimeGetCurrent() - t0) * 1_000_000)
        lock.lock()
        counts.counts[key, default: 0] += 1
        counts.micros[key, default: 0] += us
        lock.unlock()
    }

    /// 记一行细节（自测失败时打出来看「为什么来了这一次」）。文字只在打开时才拼，平时零开销。最多留 200 行。
    static func note(_ text: @autoclosure () -> String) {
        guard enabled else { return }
        let t = text()
        lock.lock()
        if notes.count < 200 { notes.append(t) }
        lock.unlock()
    }

    /// 取走到目前为止记的细节并清空。
    static func takeNotes() -> [String] {
        lock.lock()
        defer { notes = []; lock.unlock() }
        return notes
    }

    /// 取走到目前为止的计数并清零。
    static func take() -> ProbeCounts {
        lock.lock()
        defer { counts = ProbeCounts(); lock.unlock() }
        return counts
    }
}

/// 一段时间里各键的计数与累计微秒（`Probe.take()` 取出来的）。没记过的键读出来是 0。
struct ProbeCounts {
    fileprivate var counts: [ProbeKey: Int] = [:]
    fileprivate var micros: [ProbeKey: Int] = [:]

    subscript(_ key: ProbeKey) -> Int { counts[key] ?? 0 }
    /// `Probe.time` / `Probe.elapsed` 记的累计微秒。
    func micros(_ key: ProbeKey) -> Int { micros[key] ?? 0 }
}

/// 埋点的键，一处埋点一个。含义写在这里；埋点那一行旁边写「谁数它、多少算对」。
/// 🔴 加键要同时加埋点和读它的测试，`scripts/lint-rules.sh` 的 `probe-keys` 查「每个键都有埋点、都有测试读」。
enum ProbeKey: String, CaseIterable {
    // 阅读窗格 / 窗口
    case paneRefresh = "pane.refresh"                 // 阅读窗格整体刷新一次
    case windowTitle = "window.title"                 // 窗口标题刷新一次
    case windowSaveFrame = "window.saveFrame"         // 真的存了一次窗口位置
    case wsLocalFileFlags = "ws.localFileFlags"       // 重算「书在不在这台电脑上」一次（查库 + 逐个 stat）
    case sidebarReload = "sidebar.reload"             // 侧栏整棵重建一次（只在刚建好时；之后按段更新）
    case sidebarSync = "sidebar.sync"                 // 侧栏按标签摆选中一次
    case sidebarLibrary = "sidebar.library"           // 侧栏按段更新：书库段重建一次值、和屏幕上的比一次
    case sidebarNotes = "sidebar.notes"               // 同上：笔记段
    case sidebarBoards = "sidebar.boards"             // 同上：画板段
    case sidebarWeb = "sidebar.web"                   // 同上：网页段
    case sidebarExercises = "sidebar.exercises"       // 同上：习题段
    case sidebarRowsReloaded = "sidebar.rowsReloaded" // 按段更新时重画了几行（显示变了的那几行）
    case inspectorRefresh = "inspector.refresh"       // Inspector 刷新一次
    case inspectorRebuild = "inspector.rebuild"       // Inspector 列表整个拆掉重建一次
    case inspectorToday = "inspector.today"           // 「今天」页重读日程一次
    case inspectorInkSummary = "inspector.inkSummary" // 笔迹按页汇总查一次库
    case thumbsNoteHeights = "thumbs.noteHeights"     // 缩略图整表重报行高一次
    case thumbsAspectPDF = "thumbs.aspectPDF"         // 缩略图没有现成页高，逐页取 PDFPage 算宽高比
    // 阅读区
    case realizeAdd = "realize.add"                   // 新建（或从池里取）一页的图层组
    case realizeDrop = "realize.drop"                 // 拆掉一页的图层组
    case baseRequest = "base.request"                 // 页图发出一次出图请求
    case tileRequest = "tile.request"                 // 高清贴片发出一次出图请求
    case settleWhileWriting = "settle.whileWriting"   // 写字途中跑了一次停手补渲
    case marksDraw = "marks.draw"                     // 标记层整页位图重画一次
    case anchorEmit = "anchor.emit"                   // 会话发了一次阅读位置锚点
    case anchorOffMain = "anchor.offMain"             // 锚点在后台线程上发（不该有）
    // 笔迹
    case inkLiveDraw = "ink.live.draw"                // 「正在写」那层现画一次
    case inkLivePx = "ink.live.px"                    // 「正在写」那层现画的像素数（按像素加）
    case inkLayerDraw = "ink.layer.draw"              // 整页笔迹层走了系统现画（不该有：整页层一律画成位图再换上）
    case inkLayerRender = "ink.layer.render"          // 整页笔迹层在主线程上整页画成位图（计时）
    case inkLayerAppend = "ink.layer.append"          // 整页笔迹层收笔补画（计时）
    case inkRefresh = "ink.refresh"                   // 会话笔迹变了 → 整页层刷新（计时）
    case inkWindow = "ink.window"                     // 按页装卸笔迹（计时）
    case inkStrokeGone = "ink.strokeGone"             // 有笔从整页层里消失（按笔数加，不该有）
    case liveHandoffMissing = "live.handoffMissing"   // 换笔 / 清空「正在写」时上一笔不在整页层（不该有）
    case liveHandoffInkPending = "live.handoffInkPending" // 交接时整页层的后台出图还在路上
    case persistInk = "persistInk"                    // 笔迹落库对账一次（计时）
    case persistInkRows = "persistInk.rows"           // 笔迹落库写了几条（按条数加）
    case persistFailed = "persist.failed"             // 写库没写成的条数（按条数加）
    // 画板
    case boardStrokeBatch = "board.strokeBatch"       // 画板笔迹落库一次（一个事务）
    case boardStrokeRows = "board.strokeRows"         // 画板笔迹落库写了几条（按条数加）
    case scratchLiveDraw = "scratch.liveDraw"         // 画板「正在写」层重画一次
    case scratchPagesDraw = "scratch.pagesDraw"       // 画板分页层重画一次
    case scratchLassoDraw = "scratch.lassoDraw"       // 画板框选层重画一次
    // 工作区 / 数据
    case wsRefreshNotes = "ws.refreshNotes"           // 重扫一遍笔记目录
    case wsExerciseAttempt = "ws.exerciseAttempt"     // 查一条作答
    case mirrorAutoPush = "mirror.autoPush"           // 离线副本自动推送一次
    case searchFileLookup = "search.fileLookup"       // 搜索来源查一本书的文件位置一次
    case searchFileLookupOnMain = "search.fileLookupOnMain" // 同上，在主线程上（不该有）
    case textSearchOCRLoad = "textSearch.ocrLoad"     // 文档内查找读一次 OCR 语料
    case webFileOnMain = "web.fileOnMain"             // 本机网页服务在主线程上读文件（不该有）
    case mdReloadEmbeds = "md.reloadEmbeds"           // Markdown 编辑区重画一次嵌入
}
