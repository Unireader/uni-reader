#if DEBUG
import Foundation

/// 一项用例：键（`-SelfTestOnly` 用）、标题、本体。
///
/// 🔴 每项用例自己收拾现场：开了的标签关掉、改了的倍率 / Inspector / 查找词摆回去、加的数据删掉。
/// 跑完一项，`SelfTest` 拿 `SelfTestContext.scene()` 和开跑前比，对不上记一条失败并替它摆回（`expectScene`），
/// 所以用例之间不靠顺序或注释保持现场。唯一的例外是 `closesWorkspace`（关掉了工作区，没法摆回），它们排在最后跑。
struct SelfTestCase {
    let key: String
    let title: String
    var closesWorkspace = false
    let run: @MainActor (SelfTestContext) async throws -> Void

    /// 跑的顺序：表里的顺序，会关工作区的挪到最后。
    static var ordered: [SelfTestCase] { all.filter { !$0.closesWorkspace } + all.filter(\.closesWorkspace) }

    static let all: [SelfTestCase] = [
        // 笔迹（`Cases/InkCases.swift`）
        .init(key: "ink", title: "平板写字（每个笔点不惊动整扇窗口；正在写的那一笔只画外框）", run: InkCases.ink),
        .init(key: "inkHandoff", title: "按手写节奏连写（收笔交接时这一笔一直在屏幕上）", run: InkCases.handoff),
        .init(key: "inkBatch", title: "一次改一大批笔迹（框选移动 / 擦除：落库对账在主线程花多久）", run: InkCases.batch),
        .init(key: "lasso", title: "框选与擦除的四条路径同一套规则（平板与 Mac 挪到页边结果相同、不压扁；纸上不夹；两种擦除）", run: InkCases.lasso),
        // Inspector / 侧栏 / 窗口（`Cases/PanelCases.swift`）
        .init(key: "inspector", title: "Inspector（收起时不刷新；翻页只改进度；「今天」页不跟着写字查库）", run: PanelCases.inspector),
        // 阅读区（`Cases/ReaderCases.swift`）
        .init(key: "tiles", title: "放大后平移（贴片盖得住就不重新出图）", run: ReaderCases.tiles),
        .init(key: "marks", title: "标记层与拖选（滚动停下 / 拖选不重画标记层位图）", run: ReaderCases.marks),
        .init(key: "frame", title: "拖动窗口（停手才存位置）", run: PanelCases.windowFrame),
        .init(key: "thumbs", title: "缩略图（用现成页高；只改高度不重报行高）", run: PanelCases.thumbs),
        .init(key: "inkFullPage", title: "在写满字的页上接着写（收笔只补画新的一笔、不整页重画；补画后与整页重画逐字节相同）", run: InkCases.fullPage),
        .init(key: "scrollInk", title: "连续滚过写满字的页（主线程画笔迹花多少）", run: InkCases.scrollInk),
        .init(key: "wheelZoom", title: "⌘+滚轮缩放（缩放中不拆页、不在主线程画笔迹、不排队出图）", run: ReaderCases.wheelZoom),
        .init(key: "liveOnNewPage", title: "跳到正在写的那一页（新实化的页上「正在写」那层不先按整页画）", run: InkCases.liveOnNewPage),
        .init(key: "exercise", title: "做习题（答对一道新题只重画侧栏那几行的数，不整棵重建）", run: PanelCases.exercise),
        .init(key: "search", title: "全工作区搜索（主线程只抄来源清单，不逐本书查文件位置）", run: PanelCases.search),
        .init(key: "findInDoc", title: "在文档里查找（⌘F 的结果在主线程上写进会话、跳过去）", run: ReaderCases.findInDoc),
        .init(key: "matchPulse", title: "当前搜索命中闪烁（每帧只改那一处的矢量层，不重画标记层整页位图）", run: ReaderCases.matchPulse),
        .init(key: "import", title: "一次导入 12 本（每本只重读书单，不重扫笔记目录；侧栏只更新书库段）", run: PanelCases.importBooks),
        .init(key: "sidebarSegments", title: "侧栏按段增量更新（分组 / 顺序 / 笔记目录 / 画板，只动对应的段、和重建的树逐行一致）", run: PanelCases.sidebarSegments),
        // 落库 / 离线副本 / 备份（`Cases/StoreCases.swift`）
        .init(key: "persistRetry", title: "写库失败（失败的那条不算已存，下次改动时补写）", run: StoreCases.persistRetry),
        .init(key: "smoke", title: "冒烟（整本翻一遍、缩放来回）", run: ReaderCases.smoke),
        .init(key: "mirrorPush", title: "离线副本（开着三个标签，切到后台只推一次）", run: StoreCases.mirrorPush),
        .init(key: "mirrorMerge", title: "离线副本合并回来（开着的文档跟着库重读，删掉的批注不会被写回去）", run: StoreCases.mirrorMerge),
        .init(key: "inkCompaction", title: "打开时整理笔迹（在自己的连接上跑，期间主线程写库不卡）", run: StoreCases.inkCompaction),
        // 别的标签：画板 / 笔记 / MCP（`Cases/TabCases.swift`）
        .init(key: "boardBatch", title: "画板一次改一大批笔迹（一次对账一个事务）", run: TabCases.boardBatch),
        .init(key: "scratchPanEmpty", title: "平移空着的画板（正在写 / 分页 / 框选这几张全屏图层没内容就不重画）", run: TabCases.scratchPanEmpty),
        .init(key: "mdEmbed", title: "Markdown 自动保存（只有嵌了存的那篇的笔记才重画嵌入）", run: TabCases.markdownEmbed),
        .init(key: "mcpSchemas", title: "MCP「现在开着什么」（每种标签的 get_state / get_current_view 都符合声明的结构；Agent 认得出是什么标签）", run: TabCases.mcpSchemas),
        .init(key: "mcpImport", title: "MCP 导入习题（逐题校验：缺页码、指向不存在的文章的退回，其余照存；分组导入没有页码）", run: MCPCases.importExercises),
        .init(key: "mcpUpdateAnnotations", title: "MCP 改标注（批注正文 / 高亮画法 / 书签名一次改完进会话；有一条不合规就整批不改）", run: MCPCases.updateAnnotations),
        .init(key: "mcpArgs", title: "MCP 工具的入参（小数收字符串、数组混类型报错带下标、id 前 8 位不分大小写、整批找不到就不删）", run: MCPCases.args),
        .init(key: "mcpReadSchemas", title: "MCP 全部只读工具真调一遍，返回都符合声明的结构（Kimi 严格校验，多一个键整次失败）", run: MCPCases.readSchemas),
        .init(key: "tabsKeepFrame", title: "另开 / 关掉标签（PDF 那扇窗口不挪、不变大小）", run: TabCases.tabsKeepFrame),
        .init(key: "openTimings", title: "打开耗时（重新打开一篇，台账里马上有这次的记录：同步分段齐、后台到的笔迹也记上）", run: TabCases.openTimings),
        .init(key: "switchContent", title: "同一个标签依次换 7 种内容（标签报的内容对、上一种的状态清掉、画板离开时落库）", run: TabCases.switchContent),
        .init(key: "tabsRestore", title: "标签组存档再恢复（停在的那个装进本标签、其余按原顺序、内容都对）", run: TabCases.tabsRestore),
        .init(key: "showContent", title: "让某样东西显示出来（7 种内容；再显示一次切回同一个标签、不另开；日程带去处）", run: TabCases.showContent),
        .init(key: "prefsFollow", title: "改设置界面跟着变（夜间模式、平滑滚动跟随）", run: TabCases.prefsFollow),
        .init(key: "padRequests", title: "平板的上行请求直接交给它跟随的标签（画板模式、新建 / 打开画板、打开还没开的文档）；链接展开笔记气泡；Inspector「编辑」交给本窗口阅读区", run: TabCases.padRequests),
        .init(key: "missingRecent", title: "最近的工作区不在了：移出列表，本窗口当场弹提示", run: TabCases.missingRecent),
        .init(key: "workspaceOnce", title: "工作区一级的事只做一次（开着三个标签插拔盘只重算一次；要确认删除时只弹一个框，弹在眼下在用的那扇）", run: TabCases.workspaceOnce),
        .init(key: "registryWindows", title: "工作区登记表问 readers 有没有窗口；关掉其中一扇不提前关库", run: TabCases.registryWindows),
        .init(key: "editMenu", title: "编辑菜单与单键走响应者链（撤销 / 重做、按键、文字框拿焦点、草稿纸开着时落到对的地方）", run: EditMenuCases.editMenu),
        .init(key: "padMirror", title: "平板镜像（录下发给平板的每一帧，拼出平板手上那份，每步核对与 Mac 一致）", run: PadMirrorCases.padMirror),
        .init(key: "padExercise", title: "平板上的习题（开一组、翻题、作答、重做、Mac 翻题、库里变了：两边那份一致，一次操作只推一份）", run: PadMirrorCases.padExercise),
        .init(key: "leaveContent", title: "标签换走（改开笔记 / 文件找不到）时不留上一篇的内容哈希与 OCR 文字", run: TabCases.leaveContent),
        .init(key: "overlayPins", title: "页上的图钉（文字批注 / 书签 / 回顾点 / 草稿纸各一枚；盖上草稿纸全收起；删一条只拆它那枚）", run: ReaderCases.overlayPins),
        .init(key: "highlightUndo", title: "高亮进撤销栈（铺 / 改色 / 改画法 / 删都撤得回、重做得了，库里的行跟着变）", run: ReaderCases.highlightUndo),
        .init(key: "sharedTabKeepsUnsaved", title: "共用标签里的笔记没存上时，点同目录的另一篇另开标签（编辑区不拆、正文不丢）", run: TabCases.sharedTabKeepsUnsaved),
        .init(key: "mcpMarkdownTools", title: "Agent 改 Markdown 笔记（建 / 同名再建 / 挪进多级目录 / 改名联动改链接 / 插页面图 / 删除后断链 / 反向链接带行号）", run: MCPMarkdownCases.tools),
        .init(key: "mcpContent", title: "MCP 工具结果的内容（命中页 / 出图 / 选区 / 跳转与返回 / 列表与会话一致 / 开着关着各走对路 / 自建目录读回 / 新建工作区拒绝重复）", run: MCPContentCases.content),
        .init(key: "quickOpen", title: "⌘P 快速打开（上方居中弹出、再按 / Esc 收起；打开到弹出它的标签；两千道题弹出不卡、第二次用缓存、新题搜得到）", run: QuickOpenCases.quickOpen),
        .init(key: "boardSync", title: "分页画板与平板同步（没显示过的按库里视口广播；后台时平板滚动停手写库；平板回传视口只写三列）", run: BoardSyncCases.boardSync),
        .init(key: "tabChrome", title: "标签之间的界面状态（切标签侧栏 / Inspector 跟着上一个摆、平板跟过去；三个标签「管理备份」只弹一张表）", run: TabChromeCases.tabChrome),
        .init(key: "boardPages", title: "分页画板的页操作（插页 / 删页 / 改背景 / 改尺寸：笔迹跟着页走、撤销栈清空、落库不重写、重开还在）", run: BoardPageCases.boardPages),
        .init(key: "convertToImported", title: "引用目录「转为导入」（引用那段没了、Notes/ 下多出同名目录、标签跟过去、刚打的字还在、原目录还在）", run: NoteSourceCases.convertToImported),
        .init(key: "renameRelinks", title: "侧栏改名联动改链接（#小节与别名不动；开着那篇没存的字还在、只在编辑区里的链接也换；标签跟过去）", run: NoteRenameCases.renameRelinks),
        .init(key: "inkPagingJump", title: "笔迹按页装载（跳远再跳回那页不缺不重；擦一笔滚远滚回再撤销，库里与擦之前一致）", run: InkPagingCases.inkPagingJump),
        .init(key: "webDocData", title: "网页课件的数据（页面存的数据进库、重开读得回；改名 / 换首页 / 重新导入数据还在；Agent 改课件标签当场刷新、Agent 写的数据页面读得到）", run: WebDocCases.webDocData),
        .init(key: "mcpNoteMoves", title: "Agent 给笔记改名 / 挪地方时开着的界面（字不丢、编辑区不关；只改大小写；挪进引用目录；挪目录顺序还在）", run: MCPNoteMoveCases.noteMoves),
        .init(key: "mirrorReadOnly", title: "服务器镜像里的笔记只读（能看；编辑区不能改；改 / 建 / 改名 / 删被拒；Agent 改报错）", run: NoteMirrorCases.mirrorReadOnly),
        .init(key: "inkMarginOnOpen", title: "画板模式页边宽开文档即对（远处那页伸出页外的笔迹没装进内存，页边已按它算）", run: InkMarginCases.inkMarginOnOpen),
        .init(key: "boardFollow", title: "Mac 跟随平板滚动分页画板（平滑收敛、跟随中不回发；本机滚一下就停、改由本机领头）", run: BoardSyncCases.boardFollow),
        .init(key: "newNoteFolder", title: "笔记新建文件夹（子目录下新建父目录展开、同名得「名字 2」；空工作区建了文件夹出现「笔记」段）", run: NoteFolderCases.newNoteFolder),
        .init(key: "mcpRenders", title: "出图工具真调（render_board 出图方向对；render_anim 参考例子出得了图）", run: MCPRenderCases.renders),
        .init(key: "searchFallback", title: "语义搜索用不了时退回关键词（本机模型不在 / 接口连不上：照样搜得到、说明原因）", run: SearchFallbackCases.searchFallback),
        .init(key: "padEdits", title: "平板删改名草稿纸、加改删书签的 Mac 侧（落库 + 全量回推）", run: PadEditCases.padEdits),
        .init(key: "noteLocations", title: "引用目录的多条路径（不在本机时段名注明、加本机位置后能开、「位置」子菜单、至少留一条）", run: NoteLocationCases.noteLocations),
        .init(key: "linkComplete", title: "笔记里打 [[ 的候选列表（贴着光标下方、回车写成 [[名字]]、Esc 后不再弹、切标签 / 关窗列表没了）", run: LinkCompleteCases.linkComplete),
        .init(key: "webDocShow", title: "网页课件的显示与接线（图片 / 样式表、内嵌 Range、浏览器服务、回到首页与后退）", run: WebDocCases.webDocShow),
        .init(key: "closeFrontTab", title: "关掉最前面的标签：接替的相邻标签照被关的那个摆", run: TabChromeCases.closeFrontTab),
        .init(key: "snipMenu", title: "⌥S 开关框选截图工具、菜单上打勾", run: TabChromeCases.snipMenu),
        .init(key: "scheduleTab", title: "日程页接线（停在今天、换月 / 今天、标签名；添加框回车、光标留着；双击格子；打勾落库；拖到别的格子）", run: ScheduleCases.scheduleTab),
        .init(key: "exerciseGroups", title: "习题分组（同组同题号更新、别组各是各的；能练、原题 / 到原页灰；改名标题跟着换、同名合并；换组 / 移出）", run: ExerciseGroupCases.exerciseGroups),
        .init(key: "customTOC", title: "自建目录（加项 / 改名 / 升降级 / 删除放回，开着的那篇跟着变；切 PDF 自带目录再切回）", run: TOCReviewCases.customTOC),
        .init(key: "quickOpenBrowse", title: "⌘P 空输入：最近打开的在前、习题组在后", run: QuickOpenCases.quickOpenBrowse),
        .init(key: "practiceWiring", title: "练习页接线（题目链接停在那道；Agent 补答案当场换；Agent 收藏星标亮；到 PDF 原页）", run: ExercisePracticeCases.practiceWiring),
        .init(key: "exerciseTabs", title: "习题标签（存档恢复还停在原题；移除章节时开着那一章换成整本书；没目录时按目录分章节弹说明）", run: ExerciseGroupCases.exerciseTabs),
        .init(key: "exerciseRows", title: "侧栏习题行（行尾已做 / 共与悬停、错题本只有题数；滚下去后导题停在原处）", run: SidebarExerciseCases.exerciseRows),
        .init(key: "mcpResources", title: "MCP 资源（列出开着的书；读页面文字、页面图；认不出的 URI 报找不到）", run: MCPResourceCases.resources),
        .init(key: "boardOpenAndPull", title: "分页画板打开按页宽适配停第 1 页顶、工具条页码；上拉超过一段加一页（沿用背景、一次手势只加一页）", run: BoardPageCases.boardOpenAndPull),
        .init(key: "commandClick", title: "侧栏 ⌘ 单击只选这一行、另开独立标签（共用的标签不变）", run: SidebarClickCases.commandClick),
        .init(key: "refWindowFirstPlacement", title: "参考窗独立窗口第一次弹出：落在阅读窗右下角内侧、尺寸 = 覆盖层的尺寸", run: RefWindowCases.refWindowFirstPlacement),
        .init(key: "scheduleSidebar", title: "日程：今天的一件打勾后侧栏「日程」行尾当场变", run: ScheduleCases.scheduleSidebar),
        .init(key: "reviews", title: "回顾点（页边有、看完期号后推、Inspector 三种筛选、点别的书的条目开到那一页）", run: ReviewCases.reviews),
        .init(key: "scheduleDelete", title: "日程删除：确认框写清删什么、几件；取消不删；删了能从最近删除放回", run: ScheduleCases.scheduleDelete),
        .init(key: "scheduleEditor", title: "日程详情编辑器（改标题 / 时间 / 时长 / 结果 / 说明落库；切走回来还在；说明 Esc 收起）", run: ScheduleCases.scheduleEditor),
        .init(key: "inspectorToday", title: "Inspector「今天」页（打勾落库、加一件、全部挪到今天、点卡片跳到日程那一件）", run: ScheduleCases.inspectorToday),
        .init(key: "exerciseScratch", title: "练习页草稿纸（盖满练习区能写、换题换纸翻回还在、render_exercise_answer 出草稿纸、关闭收起）", run: ExerciseScratchCases.exerciseScratch),
        .init(key: "listSetRegion", title: "习题列表右键「设置原题区域…」（弹出框选表带原框、保存换成新框）", run: ExercisePracticeCases.listSetRegion),
        .init(key: "sidebarDrag", title: "侧栏拖拽排序（书库分组 / 多选 / 跨组放不下、笔记目录、画板、习题顶层）", run: SidebarDragCases.sidebarDrag),
        .init(key: "keyboardOpen", title: "侧栏键盘上下当场打开；鼠标按下 / 松开时选中变了不当场打开", run: SidebarClickCases.keyboardOpen),
        .init(key: "menuValidation", title: "菜单项标题跟着侧栏 / 检查器变、PDF 才有的项在笔记标签里变灰", run: TabChromeCases.menuValidation),
        .init(key: "scheduleStrike", title: "日程打勾后列表标题划掉、月历格子跟着变；取消打勾回来", run: ScheduleCases.scheduleStrike),
        .init(key: "padExerciseMode2", title: "平板模式2：筛选两边同一份（Mac 开 / 平板关 / 平板开）、到 PDF 原页 Mac 打开那页并锁平板", run: PadMirrorCases.padExerciseMode2),
        .init(key: "backgroundTabRealize", title: "后台标签第一次选中：同一轮里建好界面、装上内容、窗口尺寸不变", run: TabChromeCases.backgroundTabRealize),
        .init(key: "quickOpenTOC", title: "⌘P 第一次弹出不等大书的目录、稍后目录项能搜到", run: QuickOpenCases.quickOpenTOC),
        .init(key: "inkMemoryWindow", title: "笔迹分页：80 页写满的文档跳回中间只装眼前一段、与库一致", run: InkCases.inkMemoryWindow),
        .init(key: "bigBoardOpen", title: "1640 条 / 16.8 万点的画板：解码与打开耗时有上限", run: BoardPageCases.bigBoardOpen),
        .init(key: "searchBuilding", title: "索引没建完时搜：说明还在建、块数只涨、建完说明消失", run: SearchFallbackCases.searchBuilding),
        .init(key: "serverOffline", title: "服务器工作区：移除本机文件 / 再下载、保持离线马上下与重开续下、开着的书与连不上时不许移除", run: ServerOfflineCases.serverOffline),
        .init(key: "scheduleBack", title: "从别的标签按返回（⌘[）回到日程标签", run: ScheduleCases.scheduleBack),
        .init(key: "refZoomSwitch", title: "参考窗覆盖层 / 独立窗口来回切：⌘+滚轮都能缩放、渲染认领只有一份", run: RefWindowCases.refZoomSwitch),
        .init(key: "refScrollStarve", title: "参考窗快滚时主阅读区跳页出图没被挤长", run: RefWindowCases.refScrollStarve),
        .init(key: "serverVectors", title: "服务器工作区：本机模型的块向量变了，Mac 定时传到服务器", run: ServerOfflineCases.serverVectors),
        .init(key: "pdfUntouched", title: "不改 PDF 原文（写注解 / 高亮 / 书签 / 笔迹后，PDF 文件字节与修改时间不变）", run: RequirementCases.pdfUntouched),
        .init(key: "readingProgress", title: "阅读进度（停在第 3 页，换走再换回来回到第 3 页；库里记的页对）", run: RequirementCases.readingProgress),
        .init(key: "backupRestore", title: "备份与还原（还原后磁盘上的库就是那份备份；还原点在；不留临时文件）", closesWorkspace: true, run: StoreCases.backupRestore),
    ]
}
#endif
