# 关键坑 — 实测踩过的坑全文

从 `AGENTS.md`「结构要点」拆出的全部「关键坑」条目（2026-09-26 拆分）。主文件红线一节留了最硬几条的浓缩版；动手改对应模块前先读这里全文。

每条前面的编号是 `P-<模块>-<序号>`，模块按小节取：MD Markdown 笔记 / 引擎、WIN App / 窗口生命周期、SET 设置页、SUB Combine / 模型订阅（变化通知）、TEXT 文字框、
SCROLL 滚动条、READ 阅读进度 / 缩放重排、AGENT Agent 面板、LAYOUT 隐藏视图的布局、TB 工具栏、PAD 平板上行 / 画板、MLX 本机语义搜索、
GLASS 浮层外壳、CURSOR 光标区域、STORE 工作区库、TEST 测试里的并发。新条目接在本节最后一个序号后面，编号不复用、不重排；
条目作废就划掉留着编号。末尾的「（lint：规则名）」表示 `scripts/lint-rules.sh` 有对应规则在查。

## Markdown 笔记 / 引擎

> 2026-12-02 起引擎是自家的 markdown-engine-native（Rust 核心 + Swift 包 `MarkdownEngineNative`，`BUILD-DETAILS.md`「markdown-engine-native」）。
> 旧引擎（swift-markdown-engine）那一节的坑已挪到 `docs/records/PITFALLS.md`，只备查。

### 换引擎之后（2026-12-02 起）

- `P-MD-01` 🔴 **xcodegen / xcodebuild 之前先跑 `bash scripts/build-mdcore.sh`**（引擎包按本地路径引用，预编译库不在就解析包失败）：细则只在 `BUILD-DETAILS.md`「markdown-engine-native」一处。
- `P-MD-02` 🔴 **编辑区 `MarkdownEditorView` 不是 `NSText`**：按「焦点在不在能打字的地方」判断时要算上它（编辑区与只读正文）和网页（`WKWebView` 也不是 `NSText`），
  否则在笔记 / 网页里打 `e` `b` `1` 会被阅读区当成换工具、⌘Z 撤到阅读区的笔迹上。2026-12-09 起只有一处判断：`NSWindow.typingHasFocus`
  （单键）/ `undoBelongsToText`（撤销；Markdown 编辑区自己接 `undo:`，到不了窗口），在 `Reader/EditSurface.swift`，阅读窗口 `ReaderNSWindow` 用。
- `P-MD-03` 🔴 **`NSWindow` 自己接 `undo:` / `redo:`**（用窗口的 `undoManager`，`spike/responder-chain-probe.swift` 实测）：菜单项走响应者链时撤销停在窗口、
  落不到窗口控制器，焦点在窗口本身就是灰的。所以撤销在 `ReaderNSWindow` 里接（焦点在文字框 / 网页里照系统的来，否则归 `EditSurface`），
  剪切等五项才落到 `ReaderWindowController`（清理方案第 67 项）。
- `P-MD-04` 🔴 **引擎里的 bug 曾经能把整个 App 带走**（2026-12-02，v0.4.0）：Rust 核心 panic 跨不过 C 接口，进程直接 abort——
  当时是解析裸网址时按字节切 `http://`，切到汉字中间（正文里有「wiki 链接」就崩，打开一段 Agent 会话历史时撞上）。v0.4.1 起
  引擎每个 C 入口都兜住（出错返回默认值，解析出错整篇按纯文字、某块排版出错只这一块按源码显示）。崩溃报告里看到
  `md_*` + `panic_cannot_unwind` 就是这一类：拿原文用 `spike/agent-history-replay.swift` 复现（panic 原因打在 stderr），报给引擎会话。
- `P-MD-05` **右键菜单按点中的位置加项**：`menuCustomizer` 的第二个参数 `MDMenuContext.position` 是点中的源码位置（v0.4.0 起；v0.3.0 只给菜单，
  当时读 `NSApp.currentEvent` 换算，已去掉）。注意它是插入位置，点在一段的最后一个字上时等于这段的结尾（`NSMaxRange`）。
- `P-MD-06` **习题高亮的位置按源码数**（`StaticMarkdownView.plainText` = 去掉结尾空白的源码）：旧引擎是按「显示出来的文字」数的，
  同样的字出现在公式 / 链接地址里时，旧数据里的「第几处」可能对不上一格。
- `P-MD-07` 🔴 **只读要在建出编辑区之后设**：`MarkdownEditorView.init(engine:)` 会调 `engine.setEditable(true)`，先设的 `setEditable(false)` 被盖掉
  （2026-12-10 自测 `mirrorReadOnly` 查出：服务器镜像笔记照样能打字，存盘时才报只读）。`MarkdownDocView` 已改成建完再设。
- `P-MD-08` 🔴 **编辑区的拼写检查会卡主线程**（2026-12-17，引擎 v0.51.0）：引擎在折叠、滚动停下、改字后 0.35 秒，在主线程把可见区每段文字各调一次
  `NSSpellChecker.check`；在 App 里每次调用都要重建中文分词器、打包数据发给拼写服务，段一多就卡好几秒（折叠时连续采样，主线程忙的时间约 95% 在这里）。
  用户定一律关掉（`MarkdownLook.track` 设 `spellCheck = false`，测试 `SpellCheckOffTests`）。引擎 v0.51.1 已改成后台查、合成一次查、纯中文段不查、
  折叠的内容不查（引擎测试：300 节全部折叠，主线程最长 12ms）；要重新打开先跟用户确认，打开后用同一篇笔记连续采样对比。

## App / 窗口生命周期

- `P-WIN-01` 🔴 **`AppModel` / `DocSession` 是 `@MainActor`，后台代码不许碰会话**（2026-12-06，清理方案 P0-9）：原来两者都没隔离，`scheduleSearch` 的 `Task {}`
  不继承主线程，⌘F 的结果在线程池上写 `@Published`、再经 `jump → onAnchorChanged` 进 `DocTabModel` 存进度、给平板广播。🔴 **工程是 Swift 5 模式，
  编译器不查「后台闭包里调主线程的方法」**——标了 `@MainActor` 编译也照样过，后台队列 / `Task.detached` 里碰会话仍是数据竞争：
  要在后台干的活只拿值类型或自带锁的对象（如 `PadRenderService`、`TextSearch.Corpus`），回主线程（`await MainActor.run`）再写会话。
  `LANServer` 在服务队列上调的回调一律声明成 `@Sendable` 类型。自测 `findInDoc` 数后台线程上发的锚点（`anchor.offMain`，应为 0）。

- `P-WIN-02` 🔴 **⌘Q 不关窗**：`NSApp.terminate:` 问完 `applicationShouldTerminate` 就结束进程，一扇窗的 `windowWillClose` 都不发
  （SwiftUI 时代 `onDisappear` 在 ⌘Q 时会触发，换 AppKit 窗口后断了，2026-09-02 用户报「⌘Q 后进度 / 最后一笔没落库」）。
  所以 `applicationShouldTerminate` 先给每个工作区存一次打开集、再置 `AppDelegate.isTerminating`，然后逐扇调 `ReaderWindowController.shutdown()`
  （与 `windowWillClose` 共用一份次序，`didShutdown` 保证只做一次）。`isTerminating` 只用来让这段逐扇结清里的「存打开集 / 存开着的窗口 /
  清掉最后一扇的标签记录 / 弹启动页」不动手（`TabsModel.persist`、`AppDelegate.forget` / `persistOpenWindows`），否则记录越存越短。
- `P-WIN-03` ~~新开的窗口 ⌘W 关不掉~~（2026-11-14）：2026-11-29 起 ⌘W 就是系统的 `performClose:`（菜单走响应者链，`NATIVE-TABS-PLAN.md §10`），
  新窗口不用再订阅什么；窗口只要带 `.closable` 就能关。
- `P-WIN-04` 🔴 **菜单项别再发通知让各窗口认领**（2026-11-29 收口）：一个标签 = 一扇窗口后，广播 + 「我是不是 key」会被 N 扇窗口各收一遍，
  还出过「⌘W 连锁关掉整组」（第一扇关掉、系统把 key 交给相邻标签、它也认领了）。窗口里的命令写成 `ReaderWindowController` 上的 `@objc` 动作，
  菜单项 `target = nil`（`MainMenu.send`），可用 / 勾选写进它的 `validateMenuItem`。
- `P-WIN-05` **别指望系统自动补标签菜单项**：「文件」里有 `performClose:` 时系统有时会补「关闭窗口 ⇧⌘W（`performCloseTabbedWindowGroup:`，没公开）」
  「关闭其他标签页」，但离屏实测时补时不补（`spike/native-tabs-menu-probe.swift`）。要的项用公开动作自己放（`selectNextTab:` 等；
  关整组是自己的 `ReaderWindowController.closeTabGroup:`），改了菜单要在真菜单里看一眼有没有重复（2026-11-29 这一版用户确认没有重复）。
- `P-WIN-06` 🔴 **侧栏 / Inspector 的菜单动作别交给 `NSSplitViewController`**（`toggleSidebar:` / `toggleInspector:`）：分栏控制器只有焦点在它子视图里时
  才在响应者链上；焦点在窗口本身（阅读区不接焦点、收起网页时 `makeFirstResponder(nil)`）时菜单项变灰、快捷键没反应。挂在窗口控制器上。
- `P-WIN-07` 🔴 **工作区一级的事别在每扇标签窗口里各做一遍**（2026-12-09，清理方案第 69 项）：一个标签 = 一扇窗口，窗口 / 侧栏里订卷通知、
  同步状态这类工作区级的变化，开 N 个标签就做 N 遍（插盘查库 + stat N 遍；删除确认靠「先到先得」认领，弹在哪扇看订阅先后）。
  订阅放进 `WorkspaceWindows.observeWorkspace`，要弹东西挑 `preferred` 那扇；各扇只订结果。自测 `workspaceOnce` 开三个标签数次数、看弹在哪扇。
- `P-WIN-08` 🔴 **判断「是不是前台标签」别用 `isVisible`**：没选中的标签窗口系统并不 order out（order out 会把它移出组），`isVisible` 一直是 true；
  用 `NSWindow.isSelectedTab`（= `tabGroup.selectedWindow === self`）。`occlusionState` 也能区分，但通知在窗口画出来之后才到，切标签时会闪一下旧内容。
- `P-WIN-09` 🔴 **切标签要做的事挂在 `ReaderTabGroups` → `tabWillShow`，别重写 `makeKey` / 看 key 窗口变化**：`selectedWindow` 的 KVO「旧 → 新」
  在同一轮事件里、窗口画出来之前到；关掉选中的标签时它在被关那扇的 `windowWillClose` **之前**到，被关的界面还在，可以照它摆
  （`spike/native-tabs-probe.swift`）。原先按「上一个成为 key 的标签」找来源，关标签时只好另存快照。
- `P-WIN-10` 后建界面（后台标签第一次显示）装 `contentViewController` 前，先把它的视图摆成窗口内容区的尺寸，否则窗口被按内容压到最小尺寸。
- `P-WIN-11` 「文件已变化」弹窗点完还一直弹（2026-10-11 用户报）：SwiftUI 版的 `.alert(isPresented:)` 关掉时 Binding 自动把
  `hashMismatch` 置空，AppKit 重写改成 `syncAlerts` 里手弹 `NSAlert` 后**没人清**它 → 每次同步看见它还在就再弹。
  模型上「待确认」类状态（`hashMismatch` / `scanAlignConfirm` …）在处理函数**第一行**清掉，早于任何会触发同步的改动。
- `P-WIN-12` **切走标签时子窗口不会跟着藏**：`[[` / `@` 候选列表（`AgentMentionPopup`，挂成阅读窗口的子窗口）在切标签后 `isVisible` 仍为真
  （2026-12-10 自测 `linkComplete` 查出）。现在由 `ReaderTabGroups.selectionChanged` 对切走的那扇调 `AgentMentionPopup.hideAll(in:)`；新挂子窗口的浮层照此办理。
- `P-WIN-13` **`setFrameAutosaveName` 一设就把当时的位置存成记忆**：窗口建出来就设的话，之后「有没有记忆」（`setFrameUsingName`）永远为真，
  第一次弹出的摆法走不到（2026-12-10 自测 `refWindowFirstPlacement` 查出参考窗首次弹到屏幕原点）。先摆好、再设记忆名。

## 设置页（SwiftUI）

- `P-SET-01` 开关/下拉「点了没反应」（2026-09-21 用户报）：`Sources/Settings/` 里的每一项**必须绑到 SwiftUI 自己的
  状态**（`@AppStorage` / `@State` / `@ObservedObject`）。拿 `Binding(get:set:)` 包一个静态属性
  （`BackupService.enabled` 那种本机全局设置）看着能跑，实则 body 里没有任何 SwiftUI 状态被读到
  → 选完不重算 → 控件立刻按旧值画回去。要跑副作用（重建定时器之类）用 `.onChange`，别写进 Binding 的 setter。

## Combine / 模型订阅

- `P-SUB-01` 🔴 **变化通知按 `AGENTS.md`「结构要点」里「变化通知」那条的规矩来（清理方案 T3，2026-12-09）**：`ObservableObject` 只在设置页 SwiftUI 要绑、
  或给界面一条「整个对象变了」的流时用，**订一次、不转发**（会话 / 标签的变化不往标签 / 窗口转发，要画的直接订）；工作区级变化发 `WorkspaceEvent`
  （`ws.events`）；偏好设置按键订 `Prefs.changes(键)`；一次性命令直接调拥有者，「等视图来取」用 `PendingEvent`；同一拍合并刷新用 `CoalescedRefresh`
  （阅读窗格的 `queueRefresh` 就是它）、隔一段才发一次用 `Throttle`；别从外面戳别人的 `objectWillChange.send()`（工作区用 `stateChanged()`）。（lint：owc-send）
- `P-SUB-02` `@Published` 在 `willSet` 发出：AppKit 这边用 Combine 订阅模型时，回调里读到的还是旧值——推到下一拍再读
  （`.receive(on: DispatchQueue.main)`，或交给 `CoalescedRefresh` 合并成一拍一次）。
- `P-SUB-03` 🔴 **侧栏按段订阅、按节点身份增量更新，别再订工作区的 `objectWillChange` 整棵重建**（2026-12-09，清理方案第 68 项）：
  整棵重建（`reloadData` + 逐个展开 + 恢复滚动位置）一次导入 12 本做 12 遍，还派生出「刚点三角推迟 0.45 秒」「停手 0.5 秒核对行位置、
  错了整棵重建兜底」「已做数就地改」几块补丁。现在每段订自己的发布者（`SidebarViewController.installObservers`），变了只重建那段的值
  （`SidebarTree`），按身份和屏幕上的比（`SidebarDiff`），删 / 插 / 挪 / 重画显示变了的那几行（`Kind.looksSame`），选中、展开、滚动位置原样留着。
  🔴 每一步先改数据源（`children` / `roots`）再调 `insertItems` / `removeItems` / `moveItem`，整批包在 `beginUpdates` / `endUpdates` 里；
  新侧栏行加了种类：在 `SidebarTree` 里加 case、身份与所属段，再在侧栏订它的数据。书行的标记（保持离线 / 服务器关联）变了发
  `WorkspaceEvent.documentMarksChanged`（`WorkspaceManager.documentMarksChanged()`），别只调 `stateChanged()`。
  自测 `sidebarSegments` 每步核对和整棵重建的树逐行一致（`selfTestMismatch`）。
- `P-SUB-04` **习题题组（`ExerciseDeck`）的变化只有一条路**（清理方案 T13，2026-12-10）：每份题组自己一个 `changes`，一次操作发一次（几步算一次的包在
  `perform(by:)` 里），来源（本机 / 平板 / Agent / 库）作参数传进改动方法，不是共享的可变开关；练习页、列表各自订着、露着才重画，
  按钮动作后别再手动 `show()` / `reload()`。库里的习题变了题组自己订（`ExerciseWorkspace.exerciseChanges`）、自己刷，`shared` 只取不刷；
  清掉的做题记录在刷的时候按作答 id 对账去掉，清记录的入口不用另外通知。自测 `padExercise` 数平板每步收到几份全量。
- `P-SUB-05` `ImageThumbCache.image(url:maxPixel:)` 未命中时**只发起后台解码、当场返回 nil**，解好了由 `loaded` 发出那个文件的路径
  （清理方案 P0-29 起；原来是 `@Published version`，任何一张好了所有图片气泡都整体重排）。
  只取一次不订阅 = 永远停在占位图标上（AppKit 改写后 Inspector 图片条目就这样，2026-10-13 用户报；现由 `InspectorImageThumb` 自己订阅）。
  新加缩略图消费方照气泡 / 编辑器 / `InspectorImageThumb` 的写法订 `loaded`、按自己那张图的路径筛。

## 文字框（NSTextField）

- `P-TEXT-01` **文字标签设 `isEnabled = false` 不会变淡**（2026-12-06 清理方案 P0-17 实测，`labelWithString` / 折行标签 / 普通文字框、`labelColor` 或 `controlTextColor` 都一样，
  画出来与可用时逐像素相同）；符号图标的 `NSImageView` 设了会被系统画淡。所以「不可用」的文字用 `disabledControlTextColor`，图标用 `isEnabled`（红线 ④；测试 `DisabledLookTests`）。
- `P-TEXT-02` **要两行折行的标签别给 `.byTruncatingTail`**（2026-10-19 搜索结果浮窗离屏样张实测）：文字框的 `lineBreakMode`
  一设成截断就退回单行，`maximumNumberOfLines = 2` 也没用。做法：`.byWordWrapping` + `maximumNumberOfLines` +
  `cell.truncatesLastVisibleLine = true`（最后一行末尾省略），富文本里也别塞截断式段落样式。
- `P-TEXT-03` 折行标签的**固有高度按 `preferredMaxLayoutWidth` 算**，不给就按单行宽度算 → 只用居中约束时被压成一行。
  在所在视图的 `layout()` 里先按实际宽度设好它再 `super.layout()`（见 `SearchHitRowView`）。

## 滚动条（NSScrollView）

- `P-SCROLL-01` 内容高度**异步**变化（Markdown 排完版才报回来）时，滚动视图自己的 frame 没动就不会重排滚动条，竖滚动条
  会停在上一次的判断上（表现：拖宽面板后滚动条整个消失，改一下窗口大小又回来）。要它重新判断，
  **只能 `needsLayout = true` + `reflectScrolledClipView(_:)`**；🔴 **别手动调 `NSScrollView.tile()`**——
  那是给子类重写布局用的，外面调会把系统 overlay 滚动条的布局搅乱：knob 变成一小块方块卡在角上，
  竖的横的都一样（2026-09-20 实测）。唯一有意的例外是 `P-SCROLL-02` 里的 `ReaderView.retileIfScrollersOverlapContent`
  （只在常驻样式、滚动条确实压在内容上时叫一次，lint 白名单里只放了 `ReaderView.swift`）。（lint：scroll-tile）
- `P-SCROLL-02` 阅读区竖滚动条被页面盖住（2026-09-21 实测）：用户报「把右侧 Inspector 拖到最宽，阅读区竖滚动条就没了，
  滚轮滚也不回来，而且不是每次都出现」。滑块其实一直好好的（日志里 `可用=true`、矩形也对），
  是**不透明的页面画在它上面**——认这个病只看一处：**clip view 的 frame 是不是和滚动条叠在一起**
  （坏：`clip框(0,0 1200×907)` + `竖条框(1183,52 17×838)`；好：clip 是 `1183×890`）。两个成因各修各的：
  ① **页宽不能拿 tile 之后的视口宽来算**——clip 宽是 AppKit 摆放滚动条的**结果**，页宽又是它的**输入**，
  fit 模式下「页宽 = 视口宽」把横滚动条卡在要不要出现的边界上，而「clip 占满整宽 + 页宽 = 整宽 +
  竖条没有自己那一列」是个**自洽且稳定**的解，掉进去就出不来。`ReaderView.fitAvail` /
  `RefPageStreamView.availWidth` 一律按**滚动视图外框**减掉常驻滚动条那一列再留半点余量，与 tile 结果无关、
  与内容无关；滚动条样式变了（系统设置 / 插拔鼠标）要重排一次。② **拖分隔条 / 拖窗口期间 AppKit 不保证
  tile**（有几帧自己又摆对了，所以时有时无），只能在**确实叠上时**叫一次 `tile()`
  （`ReaderView.retileIfScrollersOverlapContent`，实测全程 9000 多行日志只触发 5 次）——🔴 仅限常驻样式，
  覆盖式叠着是对的、也不能对它叫 `tile()`（见 `P-SCROLL-01`）。（当时排查用的几何日志 `ScrollerLog` 问题修好后删了，清理方案第 61 项；
  再碰到先临时加打点实测，别靠猜。）

- `P-SCROLL-03` **用户系统设置是「总是显示滚动条」（常驻样式）**（2026-10-27 用户截图：习题练习页题目不够一屏也有一条竖滚动条）：
  新建的 `NSScrollView` 只设 `hasVerticalScroller = true` 的话，常驻样式下**不管内容多高都画一条**。内容可能不满一屏的
  一律加 `autohidesScrollers = true`（对话记录、`@` 候选早就加了）。别拿覆盖式滚动条的开发机效果当准。
- `P-SCROLL-04` **整表重建会把滚动位置压回顶上**（2026-10-31 用户：「agent 更新的时候不要刷新重置侧边栏滚动位置」）：
  `reloadData` 换新节点时它们先是全收起的，内容变矮、clip view 被压回顶上，展开回来位置已经丢了。侧栏 2026-12-09 起按段增量更新
  （见 `P-SUB-03`），只在刚建好时整棵建一次（`reloadAll`），不再有这个问题；`restoreScroll` 现在只给换标签时照抄另一扇的位置（`adopt`）用。
  别处要整表重建（`reloadData` + 重新展开）时，前后记下 / 放回 `contentView.bounds.origin`。
- `P-SCROLL-05` **侧栏拖拽排序别用 `.gap` 反馈**（2026-10-31 用户截图：拖「收藏」后那一行成了空白）：`.gap` 拖动时把被拖的行藏起来，
  要数据源在 `acceptDrop` 里用 `moveItem` 动画挪完才放出来；当时侧栏放下后是整树重建，藏起来的行视图被复用到别的行上 → 空白行。
  **适用于全部 `NSTableView` / `NSOutlineView`**，不只侧栏：侧栏用 `.sourceList`（插入线）、拖动期间不动行（`draggingRows`，拖完补），
  图层面板（`LayerManagerNSView`）用 `.regular`（清理方案 P0-29）。另外侧栏的 `canDragRows` 必须拦住不能拖的行，否则按住它往下拉会把**别的选中行**拖走。
  见 `SIDEBAR-DRAG-PLAN.md §6`。（lint：drag-gap）

## 阅读进度 / 缩放重排

- `P-READ-01` 换基准途中算出来的位置不作数（2026-09-21 实测）：`refit` / `rebase` / `applyZoom` 都是「先按新基准重排
  文档视图、再把画面钉回原处」，而改 `fitBasis` / `docView.frame` / `magnification` 每一步都会**同步**触发
  clip view 的 bounds 通知 → `maybeEmit()` 拿**新基准**解读**还没校正的旧滚动偏移**，算出一个离谱的页码当成
  「用户滚动到这里」上报并**存进阅读进度**（实测：窗口宽 1385→1085 时，真实 p88 被报成 p112，画面随后钉回
  p88 而库里那条错的没人纠正 → 切走再回来就落在 p112）。原来各处的 0.3 秒禁报窗口是**重排做完之后**才设的，
  挡不住这中间的自发上报，所以有 `ReaderView.relayouting` 这道门。2026-12-10 那个禁报窗口删了（清理方案第 78 项）：量过它挡下的只有
  用户紧接着的滚动（程序化缩放 / 重排 / 跳转后窗口里没再来过位置不同的通知），防错页靠的是这道门；自测 `emitAfterZoom` 守着。
  2026-12-05 补：那些中途的通知**也不能拿去实化 / 摆浮层**——自测 `wheelZoom` 量到 ⌘+滚轮每一下都按半成品位置
  把屏幕上的页拆掉再建回来（放大 12 下拆建 35 页、主线程重画 13 次笔迹）。现在统一走 `ReaderView.relayout { }`：
  途中的通知不理，钉回之后、同一次提交里按最终几何摆一次（`geometryChanged`，含页框变了的笔迹按新尺寸重画）。**新增任何「重排 + 钉回」都用它**
  （画板页边变宽 / 变窄也是，`applyCanvasMargin`），别自己开关 `relayouting`。
  查阅读进度的问题别再猜，`touch ~/Library/Logs/UniReader-progress.log` 开 `DiagLog` 的进度通道（`[PROG]`，
  覆盖全部会改 `document.read_*` 的路径，含离线镜像合并那条）。（lint：relayouting）
- `P-READ-02` 缩放中逐帧走的路径（`updateRealized` / 浮层摆放）只许挪位置，别重设内容（2026-10-07 采样）：图钉的 `draw(_:)`
  **每挪一下 AppKit 都会重画**（有没有自己的图层、`redrawPolicy` 设成什么都一样，离屏实测）→ 图钉改 `wantsUpdateLayer`
  + 按样式缓存的图；悬停文字、气泡正文、编辑图标都是「原文没变就不重设」。笔迹层按新倍率重画放后台
  （`PageInkLayer.redrawInBackground`，旧图留着、只替换不清空）。改这几处时别把逐帧重设内容加回去。

## Agent 面板（NSStackView / 流式刷新）

- `P-AGENT-01` **Kimi 把 MCP 结果的 `structuredContent` 拼在工具输出文字后面**（2026-11-13 用户截图，`ACP-AGENT-PLAN.md §20`）：
  `<mcp-result-extras>{"structuredContent":…}</mcp-result-extras>`，内容和正文重复（`read_pages` / `read_markdown` 的正文在结构化结果里又有一份）。
  显示前在 `AgentToolText.clean` 去掉；🔴 清理时只去正文**末尾**的空白——`read_markdown` 第一行是 `  36⇥…`，开头空格去了，第一行就和下面的行号对不齐
  （第一版就这么错了，测试的预期值也被同样去了空格，没抓到）。

- `P-AGENT-02` **回放时 Agent 发回来的用户消息和我们发出去的不一样**（2026-11-12，`ACP-AGENT-PLAN.md §17`）：`resource_link` 会被 Agent 转成文字
  （Kimi = 本机路径，Claude Code = `[@名字](file://…)`）单独一块发回来；ACP 的 `user_message_chunk` 不带消息 id，几条消息的边界只能靠
  「我们每条只有一块看得见的文字」来分。改发送的块结构（比如再加一块用户看得见的文字）时，回放的拆分规则要跟着改。
  气泡下面那行「上下文」（§18）也是从发出去的原文认的：隐藏说明的开头一律用 `AgentSentContext.Marker` 里的常量，
  **已有的开头别改**（旧对话回放就认不出来了），要新写一种说明就往 `Marker` 里加一个、`parse` 里认一下。

- `P-AGENT-03` 增量重排 + 约束激活顺序（2026-09-21 实测）：Agent 面板的对话记录**不能每次刷新都把整排视图拆下来再装
  回去**——`NSStackView` 每增删一个 arranged subview 都要重建一整串间距 / 对齐约束，而流式回复每个碎片都
  来一次，于是「回答长了就卡」。做法是先算出这排视图应该是什么样，再只动第一处不一样的位置往后那一段
  （`AgentTranscriptView.applyViews`），最常见的情况（最后一条又长了一段、就地换文字）一动不动；
  标题行 / 提示条 / 权限卡片 / 输入区那两个下拉菜单同样「值变了才重建」。🔴 **新建的条目视图必须先进 stack
  再激活宽度约束**：约束两端要有共同祖先，刚建出来的视图还没有父视图，当场激活是 `NSGenericException` +
  「进程 abort」（改对了顺序才不崩；那次一点历史对话就崩）。另外这排视图变了要叫一次滚动条重算（见 `P-SCROLL-01`），
  **面板尺寸变了也要**——正文没重排就没人报高度，滚动条会停在上次的判断上。🔴 **尺寸连着变（拖分隔条 /
  拖窗口）时**：~~整块面板停住不动（2026-09-21 定）~~ → **2026-11-12 用户要「拖的时候也重排」，改成边拖边排**：
  面板照常摆位；每条正文是一个引擎包只读视图 `StaticMarkdownView`（2026-12-02 起；原来的「按段显示」随旧引擎去掉了），
  **露在视口里的**当场按新宽度重排，**视口外的**停手再排，停手后 `AgentTranscriptView.finishResize` 叫每条 `flushNow()` 补齐、重算滚动条；
  仍要 `clipsToBounds`。排滚动条的问题别再猜，先临时加几何打点实测
  （原来的 `AgentScrollLog` 问题修好后删了，清理方案第 61 项）。界面测试 `Tests/UniReaderTests/AgentTranscriptTests.swift`（测真视图：增量结果、
  零操作、约束只加一次、约束激活顺序）。
- `P-AGENT-04` **对话记录条目里别套 `NSStackView`，这排视图也别只增不减**（2026-10-10 采样 + 离屏实测）：整个窗口共用一个
  约束引擎，往对话记录里加一条，要重新求解的规模随已有条目数涨（近似平方）。Agent 连着记了几个钟头笔记（每次工具
  调用一来一回就是好几次刷新），主线程被 `NSStackView updateConstraints` / `NSISEngine optimize` 占满、整窗卡。
  原来工具调用 / 思考过程的折叠块每条套三层 `NSStackView`：仿真 40 条时追加一条 26ms、200 条 630ms；**拍平但仍用约束
  只快不到一倍**，非得让行内小件彻底不进引擎——`AgentRowView` 按 frame 摆、只报固有尺寸，折叠块折着时整条在引擎里
  只有它自己一个视图、正文点开才装上——之后 40 条 1.3ms、200 条 15ms。同时贴着底往下说时从顶上摘视图
  （`AgentTranscriptView.trimTop`：超过 `AgentTranscript.liveBudget` 才摘，只摘视口顶两屏以外的，最后 `initialBudget`
  那段不动，没贴底不摘）。新加条目类型照此办。正文长高（固有高度变）只要 0.1ms，不是问题；转圈放不放在 stack 里
  也几乎没差别。界面测试 `Tests/UniReaderTests/AgentFlatRowTests.swift`（与原版逐个子视图对位置、展开收起、放进对话记录不被拉伸、性能对比 + 样张）、
  `AgentTranscriptTests.testTrimsTheTopWhileStuckToTheBottom`。
- `P-AGENT-05` **流式来的工具输出只换正文文字，别整条重建**（2026-11-10 采样：Kimi 导习题时 UniReader 一直占 80% 以上 CPU）：
  Kimi 生成工具调用的参数（`import_exercises` 一次几十道题）时，每出一段就推一次带全文的 `tool_call_update`；
  原来每推一次就把这条工具调用的视图拆了重建，新建那个最长 4000 字的换行标签要整段量一遍，再加旧视图释放、
  整排重排重画，主线程占满。现在只有输出变了（状态 / 标题没动）时走 `AgentItemViews.update` → `AgentDisclosureView.update(plain:)`
  就地换文字（折着时正文不在视图树里，不排版）；内容没变的更新 `AgentTranscript.apply` 不写回条目。
  同一次采样还查出**侧栏每收一次 `workspace.objectWillChange` 就整棵重载一遍**（一次习题写入连改三个 `@Published` = 三遍），
  已并成一拍一次（2026-12-09 第 68 项起改成按段增量更新，见 `P-SUB-03`）。🔴 正式版没有符号，`sample` 只看得到系统帧，
  我按形态猜成 Inspector 猜错了——这类问题直接让用户开 `build/dev` 的 Debug 包再采。
  `Tests/UniReaderTests/AgentFlatRowTests.swift` 的 3b 节测这条（2026-12-05 迁进界面测试后才第一次真正跑过，正文换成了真的 `AgentToolOutputView`）。
- `P-AGENT-06` **`NSBox` 别写 `box.contentView = stack`**（踩了两次：2026-09-26 权限卡片「元素全挤在一行」、2026-10-27 Kimi 的
  二十来项待办整片叠在上面的条目上）：box 的内容视图走 autoresizing，里面的约束传不到 box 的高度上，`fittingSize`
  只算出一行字高，内容溢出去盖住别的视图。权限卡片改成内容视图用约束钉在 box 四边；对话记录里的计划条目
  （`Window/AI/AgentPlanView`）干脆按 frame 摆、对外只报高度（宽度变了重算、计划更新就地换内容），box 只当底。
  界面测试 `Tests/UniReaderTests/AgentPermissionCardsTests.swift`、`Tests/UniReaderTests/AgentPlanViewTests.swift`（33 项 + 浅 / 深样张）。
- `P-AGENT-08` **Kimi 一边写工具参数一边推，每段都带到目前为止的全部参数**（2026-12-11 从 `kimi` 程序里查到）：
  第一段是 `tool_call`（`pending`、没有 `rawInput`、标题是工具名、`content` 是这段参数），之后每段一条 `tool_call_update`（`in_progress`、
  `content` 是累计的全部参数，**不合并**），参数齐了才再推一条带 `rawInput` 的（这时工具才开跑），最后 `completed` / `failed`。
  所以 ① **状态是 `in_progress` 不等于工具在跑**：卡片按「收到过 `rawInput` 没有」分（`AgentToolCall.argsReady`，没有就显示「正在准备参数」、不转圈）；
  ② 一次长调用（`import_exercises` 最长 2.4 万字）要收几千条、后面每条几十 KB，收消息、应用更新都得和**单条**长度成正比、别和缓冲区或累计量成正比
  （swift-acp 切分那处见 `ACP-AGENT-PLAN.md §2` 的 `v0.1.0-unireader.2`）。界面测试 `AgentToolArgsStreamTests` 照这个推法量。
  🔴 别把 ACP 通知的解码挪到后台线程去省主线程：试过（2026-12-11），主线程只省 3 个百分点，「这一轮结束」的应答反倒会抢在最后几条通知前面到。

- `P-AGENT-07` **「内容想要多宽」的约束优先级必须低于 250**（2026-10-05 离屏验证抓到）：用户消息气泡按内容收窄时，
  起初用 750 的「正文宽 = 估的宽」+ 常数 10000 表示撑满，结果窗口被撑到 1 万多 pt——窗口保持尺寸只有 500、
  `NSSplitView` 默认保持优先级 250，高过它们的偏好约束会反过来把容器撑宽。现在压在 240，撑满改用相对约束
  （气泡左边 = 条目左边 + 48），气泡也不再放进 `NSStackView`（它的贴边约束会抢）。
  离屏验证 `Tests/UniReaderTests/AgentUserBubbleTests.swift`（105 项 + 浅 / 深两张样张）。

## 隐藏视图的布局代价

- `P-LAYOUT-01` 子视图看不见也在布局（2026-09-20 实测）：`InspectorViewController.viewDidLayout` 给**每一页**（含隐藏的）
  设 frame，拖分隔条时逐帧来一遍。页里挂了重排代价大的东西（Markdown 引擎、TextKit 2）就必须自己挡：
  看不见（`window == nil || isHiddenOrHasHiddenAncestor`）时只攒不排，`viewDidUnhide` /
  `viewDidMoveToWindow` 时补；宽度变化一律防抖到停手再排。

## 工具栏（Tahoe）

- `P-TB-01` **玻璃胶囊怎么分组**（`NSToolbar`，`ReaderWindowController+Toolbar.swift` 开头那段）：Tahoe 会把**相邻的图标 item 自动粘成一个玻璃胶囊**，
  所以每枚按钮一个独立 `NSToolbarItem`（「自定工具栏…」里能一枚一枚增删，用户 2026-09-01 要的），组与组之间靠 `.space` 断开。
  唯一的固定组是缩放三枚（`NSToolbarItemGroup`，`controlRepresentation = .expanded`，否则窄窗口里整组塌成一枚下拉菜单）。
  🔴 item id 沿用老的（缩放组仍是 `zoom.out`）：系统按 id 记用户摆好的工具栏，改 id 那一枚就弹回默认位。
  （原来这条讲的是 SwiftUI 工具栏的 `ToolbarItemGroup` / `ControlGroup` / `ToolbarSpacer`，AppKit 重写把工具栏换成 `NSToolbar` 后不适用。）
- `P-TB-02` `refreshToolbarStates` 这类跟着会话每次变化跑的刷新，给工具栏 item 写值一律「值变了才写」（状态、可用、图标名都先比再写）。
  来历：2026-09-19 录屏实测（macOS 27），SwiftUI 时代阅读区旁并排一块内置 AI 面板、改阅读区外框宽度时，玻璃工具栏按钮被系统重判深浅、整几组变浅；
  2026-09-20 Inspector 改真分栏后开合同样在改外框宽度，实测**没有**复现，那条「别改外框宽度」已不成立。
- `P-TB-03` 工具栏下面的模糊 + 按钮深浅判定是滚动视图里的私有子视图 `NSScrollPocket`（插在 clip view 正上方，2026-11-28 离屏实测）：
  **滚动视图之外的浮层（如阅读区覆盖层）不归它管**，放到工具栏底下就是清清楚楚压在玻璃后面，裁到工具栏下沿又显得被切了一截。
  要和页面一样透过玻璃，就得插进滚动视图、排在 clip view 与 pocket 之间（图钉 / 笔记卡片的 `floatHost`，见 `ReaderScrollView`）；
  NSScrollView 每加一个子视图都会重排、把不认识的视图甩到最上面，当场纠正会被盖掉，要排到主队列下一轮再纠正。
- `P-TB-04` `WKWebView`（macOS 26）设了 `obscuredContentInsets` 顶部就自己挂一层 `NSScrollPocket`；它的取色 = `underPageBackgroundColor`，
  默认等于网页底色——白底网页会把模糊层连工具栏带成浅色，深色外观下顶上的字看不见（Safari 不会这样）。
  钉成 `.windowBackgroundColor` 并在外观切换时重设（`WebDocView`，2026-11-28 离屏实测取色跟着它走）。
  ⚠️ 动态色要按视图自己的外观解析成定值再给（init 时还没进窗口，直接给会被解析成浅色；2026-12-04 修）。
  **但这只管模糊层，管不住另一种变白**：WebKit 还会在顶部挂一块**不透明的** `WKColorExtensionView`，取网页顶边吸顶元素的颜色
  （比如白底按钮条），网页滚到那里工具栏整条变白（Safari 里同样会跟着网页顶栏变色，是 WebKit 有意的行为）。公开接口关不掉；
  私有的 `_setOverrideTopScrollEdgeEffectColor:` / `_setShouldSuppressTopColorExtensionView:` 存在（macOS 27 实测有，
  网上说的 `_setEnableSystemBackgroundColorExtensionsForEdges:` 本机没有）。2026-12-05 用户决定不处理、保持现状。
  别用「网页不伸到工具栏后面」来躲它（试过：白色没了但内容不再滚到玻璃后面，用户否决「好丑」）。
- `P-TB-05` **标签栏胶囊下面那条边**（2026-12-05 排查，用户决定不做、保持现状，「Finder 也没有」）：现状是网页 / 习题 / 日程 / 画板有、PDF / 笔记没有。
  - 实测几何（`window.contentLayoutRect` 上沿 88 时）：工具栏 0–52，系统标签栏 52–80，标签栏所在的标题栏附件高 36pt（52–88），
    那 8pt 边是**标签栏附件自己的下半截**。各标签让开的高度都是这个可用区上沿，几何上一样。
  - 有没有「边」看的是工具栏底下那层模糊是软边还是硬边：PDF / 笔记是我们滚动视图自己的 `NSScrollPocket`（软边，内容透上去，看不出边）；
    习题 / 日程顶上是不滚动的标题栏 / 纯色条，由系统标题栏背景画（有边）；网页是 WebKit 的模糊层，它会按网页内容打开私有的
    「实色硬边」（`NSScrollPocket.style = 2` + `prefersSolidColorHardPocket`，有边）。
  - **公开接口做不到 Safari 那种「有边 + 内容滚到后面」**：系统标签栏能从 `window.titlebarAccessoryViewControllers` 拿到，
    给它设 `preferredScrollEdgeEffectStyle = .hard`（macOS 26.1+）设得进去但不生效，滚动视图的模糊层读出来始终是软边；
    自己另挂一个 `.hard` 附件会被排在标签栏**上面**并多占 36pt。AppKit 的 `NSScrollView` 没有公开的边缘效果样式（SwiftUI 才有）。
  - 私有路线（给模糊层设 `prefersSolidColorHardPocket = true` + `style = 2`）能出边，但硬边是实色底，**内容滚到工具栏后面就看不见了**，
    用户不要。给窗格顶上盖材质 / 不透明视图的路线 2026-12-03 也改崩过（网页发白、阅读区黑屏）。三条路都走过，别再重走。
  - 排查办法：读 `NSScrollPocket` 的 `style` / `prefersSolidColorHardPocket`（只读 KVC）就能判断软硬，不用截图；
    演示程序（原生标签 + 滚动视图 / 网页 / 不滚动三个标签）当时写在 `spike/scroll-edge-demo.swift`，没入库、已删，需要时照这个思路重写。

## 平板上行 / 画板（主线程积压）

- **`NWListener` 占不到端口不抛错**（2026-12-25 用户遇到）：构造和 `start` 都成功，失败只从 `stateUpdateHandler` 报 `.failed(EADDRINUSE)`；别的程序哪怕只占了
  `127.0.0.1` 上的同一个端口也一样。原来 `LANServer.start()` 走完就当开起来了，8771 被另一个本地服务占着时面板照样显示「运行中」、手机一直连不上。
  现在三个端口都 `.ready` 才算 `isRunning`；占不到就全放掉、`lastError` 写明哪个端口、1~10 秒退避重试（`MCPServer` 早就是这样）。新开监听器都要接 `stateUpdateHandler`。

- `P-PAD-01` 🔴 **改笔迹编辑（框选移动 / 缩放 / 删除、擦除、粘贴）只改 `UniCore` 那一份**（清理方案 T7，2026-12-10）：原来四条路径各写一遍
  （Mac 阅读区 `ReaderView+Lasso`、草稿纸视图 `ScratchPadNSView`、平板页内 `AppModel.applyLassoMove`、平板纸上 `AppModel+Scratch`），
  改一份漏一份就是「平板上还有这个 bug」（2026-08-30 平板框选移动把笔迹压扁，只修了 Mac 本机那条）。现在屏幕几何在 `LassoGeometry`、
  选区在 `LassoRegion`、改数据在 `InkSelection` + `DocSession.moveInk` 一族、擦除在 `InkEdit.erase`，四条路都调它们；
  页边软边界跟着 `session.$strokes` 的订阅走，提交后不用再补调。安卓模式 1（`LocalCanvasView` / `ScratchCanvas`）是 Kotlin 版的同一套规则，改规则要一起改。
  自测 `lasso` 让平板和 Mac 本机把同样的笔挪到页边、比结果。
- `P-PAD-02` **`@Published` 数组别用 `&session.strokes` 传给 inout 参数**：哪怕函数里没改，回写那一下照样通知一轮（整页重画 + 落库对账 + 平板镜像比对）。
  `InkSelection` 因此返回「改过的那份数组（没改就是 nil）」，调用方只写回非 nil 的。

- `P-PAD-03` **每个笔点 / 悬停点都写的值用 `@Quiet`，别用 `@Published`**（变化通知的总规矩见 `P-SUB-01`）：会话不再往标签 / 窗口转发，
  但还有直接订会话 `objectWillChange` 的（窗口标题与工具栏按下态 `ReaderWindowController.bindTitle`、工具栏浮窗 `ToolbarPanels`），挂在 `@Published` 上就是每个笔点（约 125Hz）把它们全跑一遍。
  `liveStroke` / `hover` / `pressRing` / `radial` / `scratchLive` 都是 `@Quiet`（`DocSession.swift`：照样 `$名字` 订阅，不发 `objectWillChange`）；
  滚动锚点走回调（`onAnchorChanged`）。同一个病已撞过三次（缩放 `readZoom`、滚动 `scrollAnchor`、写字 `liveStroke`）。自测（`InkCases`）数 `paneRefresh` / `windowTitle` / `sidebarSync`：平板写字时不该每个笔点都来一次。
- `P-PAD-04` **局部小图层叠在整页层上、最后换层**（正在写那一笔只占外框，收笔后进整页笔迹层）：小图层的起点必须落在**整像素**上
  （`PageLayerGroup.layoutLive(scale:)` 按 64 像素取整），两层像素格才对得齐；按点取整在倍率不是整数时错开半个像素，
  换层那一下这笔会挪一点、边缘变样 = 用户看到「写几笔就有一笔闪一下」（2026-12-05）。换层本身也要在**同一次提交**里做完
  （整页层画上、小图层清掉），别分在两个订阅里各提交一次。离屏验证：`Tests/UniReaderTests/LiveInkBoxTests.swift`（含非整数密度 2.6）。
- `P-PAD-05` **`draw(in:)` 里计时会骗人**（2026-12-05 自测量到）：Core Animation 给图层现画用的上下文会把真正的光栅化推到**提交时**，
  `draw(in:)` 里量到的只是前半段。写满 150 笔的整页笔迹层，`draw(in:)` 里 23ms，整次提交 87ms；同样的笔迹画进
  `CGContext` 位图要 80ms。要量「画一次多贵」就量整次提交（或主线程忙闲），别只量 `draw(in:)`。
  收笔时的卡顿是靠**只补画新的一笔**解决的（`PageInkLayer.append`：拷屏幕上那张位图 + 画新的一笔，约 9ms），不是换画法。

- `P-PAD-06` 平板上行的高频消息（`ink` / `erase` move，**每 8ms 一批**）逐条在主线程处理：每条的成本必须**与画板总量无关**，
  否则处理不完的批次在主线程越积越多 → Mac 转彩虹圈，停手后才慢慢缓过来，看着像「时有时无」。
  2026-10-07 实测：分页画板近万条笔迹，平板擦一下 Mac 就卡死——`eraseScratchNear` 对每一批擦除点把全部笔迹逐点
  算距离，Debug 包一批 117ms。修法：擦除点外框先筛掉远处的笔迹（一批降到 5ms；清理方案 T7 起页内与纸上共用 `InkEdit.erase`，都带这道预筛），
  擦除点攒到主线程这一轮排着的消息收齐再擦一遍（慢了只是一遍的点多些，不会越积越多）。攒点、手势中全量先欠着、停了 0.5s 当抬笔
  这三件收在 `UniCore` 的 `PadEraseGesture`，全量节流用 `Throttle`（清理方案 66.9，单元测试 `ThrottleTests`、自测 `padMirror` 的擦除几步）。
  🔴 `s.scratchStrokes.removeAll { }` 这类**就地改 `@Published` 数组**不管删没删都会发一次变化，下游
  （落库对账、出图对账、平板镜像）整块画板白过一遍——先算出结果，真变了再赋值。
- `P-PAD-07` **平板镜像只由变化订阅驱动**（清理方案 66.8，2026-12-09）：页内笔迹 / 文字笔记 / 标记由 `DocTabModel` 的订阅调
  `AppModel.syncPadMirror`，和平板手上那份（`padStrokesSent` / `padNotesSent` / `padMarksSent`）比，一样不发、纯追加只发追加帧、否则全量；
  草稿纸同理（`scratchStrokesChanged` + `scratchMirror`）。改笔迹 / 笔记的地方**别再直接发**——原来两条路都发，同一处改动发两遍。
  例外两种：平板发起的编辑（框选挪动 / 缩放 / 剪切 / 粘贴 / 撤销，含零命中）要当场**回一份**（`replyPadMirror`），平板等两份镜像都到才清预览；
  服务刚起 / 新平板 / 换文档 / 发送队列作废要全发，直接调 `broadcastStrokes` / `broadcastNotes`。自测 `padMirror` 逐步核对平板那份与每步帧数。
- `P-PAD-08` 查这类「一操作就卡」：**先开连续采样再让用户复现**（每 3 秒 `sample` 一段、只留最近几十段，
  看主线程空闲样本占比），别先猜。这次前后猜了三轮（WiFi 带宽 / 平板比对 / 平板解码）都不是，
  一段采样就看到主线程全在 `eraseScratchNear`。

- `P-PAD-09` **别把成千上万个点连成一整条路径一次描**（CoreGraphics 描又长又自相交、带圆角拐点的大路径极慢）：草稿纸 / 画板
  小地图的骨架图原来把全部笔迹连成一条路径 `strokePath()` 一次，1640 条 / 16.8 万点的画板打开时主线程卡 5 秒多（2026-12-10
  自测 `bigBoardOpen` 量出、`sample` 定位到 `MinimapCanvas.skeletonImage`）。改成每条各描各的、点按出图像素抽稀后 0.6 秒。
  守护：界面测试 `ScratchMinimapTests`（同样的量出骨架图，Debug 线 400 ms；原写法 4.5 秒）。

## 本机语义搜索（MLX）

- `P-MLX-01` 🔴 **`LocalEmbedding` 全进程只许有一份模型、算着的时候不许卸**（2026-11-16，崩溃报告 11-14 16:58 / 11-16 09:05，
  栈都在 `mlx::core::metal::CommandEncoder`，`EXC_BAD_ACCESS`）。mlx-swift 所有操作走同一条全局 GPU 流（线程不安全的编码器），
  只靠 `evalLock` 保护单次求值。actor 在 `await loadContainer` 处可重入：几个工作区的 `SearchIndex.embedAll` 同时开算 →
  各自加载出一份模型、各自的串行锁互不相干 → 两条线程交替往同一个编码器里写 → 状态被踩坏。现在 `model()` 共用
  正在进行的那一次加载（`loading`），`unload()` 在 `busy > 0` 时只记下、等最后一个调用算完再卸。
  新增任何 MLX 用法都必须经过 `LocalEmbedding` 这一个入口。（lint：mlx-import）

## 浮层外壳（系统玻璃）

- `P-GLASS-01` 🔴 **`NSVisualEffectView` / `NSGlassEffectView` 都不是翻转坐标**（左下原点）：往里面按「左上原点」摆子视图，标题会画到底部。
  草稿纸上的题目卡片就这样摆反过（标题画在卡片底部，拖动 / 点按却按顶部算，2026-12-06 清理方案 P0-43 发现）。浮层一律用 `GlassShell`，它的 `content` 默认是翻转容器。
- `P-GLASS-02` **玻璃的子视图要加进 `contentView`**（`GlassShell.content`）：SDK 头写明只保证 `contentView` 在玻璃里面，直接加在玻璃上的子视图前后次序没有保证。
  `contentView` 由玻璃自己用约束贴满（它挂在玻璃内部的一层上，不是玻璃的直接子视图），别再给它设 frame；外面按 `fittingSize` 摆的（查找条）照样能从里面的约束撑出尺寸。

## 光标区域（resetCursorRects）

- `P-CURSOR-01` 🔴 **`addCursorRect` 的矩形必须有限且非空**（2026-11-14 20:03 崩溃，`ExerciseRegionCanvas`）：`insetBy` 把窄矩形变成
  `CGRect.null`（原点无穷大），或者视图还没尺寸时换算出 NaN，AppKit 直接抛异常、整个 App 退出。一律用 `addSafeCursorRect`（`NSView+SafeCursorRect.swift`，先过 `CursorRect.usable`；2026-12-05 清理方案 P0-8 收成一处），
  `scripts/lint-rules.sh` 的 `cursor-rect` 规则查直接调 `addCursorRect(` 的地方。（lint：cursor-rect）

## 工作区库（SQLite 连接与事务）

- `P-STORE-01` 🔴 **一条连接上的事务整段持锁；长时间的后台活开自己的连接**（2026-12-05，清理方案 P0-1，`TransactionIsolationTests`）。
  原来 `SQLiteDB` 的锁只按单条语句：后台线程开着事务时，主线程的写会落进那个事务、随它回滚（刚写的笔迹 / 批注静默丢失），
  主线程自己开事务则报「已在事务中」；批量写还专门有一条「别人开着事务就并进去」的分支。现在 `transaction` 从 BEGIN 到 COMMIT
  持锁，写事务一律 `BEGIN IMMEDIATE`（两条连接时不会出现「先读后写、读完对方提交了 → 直接报忙」）。
  代价是持锁期间别的线程都等着，所以**整理笔迹、离线副本合并这类要跑一阵的活，开自己的连接、每批一个短事务**，别放在界面那条连接上：
  工作区里用 `LibraryStore.openBackgroundConnection()`（`InkCompaction`；自测 `inkCompaction` 量整理期间主线程写库的最慢一次），
  离线副本的活在 `MirrorSync` 里两边各开各的连接（`P-STORE-03`）。
- `P-STORE-02` 🔴 **内存 ↔ 库对账：只把写成功的记进已落库快照**（2026-12-05，清理方案 P0-3，`PersistedList`，自测 `persistRetry`）。
  原来各 `persist…` 写完无条件把快照换成内存列表，写库函数内部又 `try?`：盘满、卷被拔、库拒收时那条从此比不出差异、永远不补写，
  下次打开就没了。现在写库函数抛错（关了的库抛 `SQLiteError.closed`，和真失败分开），逐条写用 `PersistedList.write`、一批写用
  `commitBatch`（单条被拒的 id 由 `writeNotesBatch` 报回），没写成的留在差异里、下一次改动时再写，并记 `[PERSIST]` 日志。
  新加一类「内存列表 + 增量落库」照这个写，别再手写「写完把快照整个换掉」。
- `P-STORE-03` 🔴 **离线副本的活按「两个文件夹」做、在工作区一级只跑一份**（2026-12-05，清理方案 P0-2，`MirrorSync` / `MirrorMonitor`，自测 `mirrorPush`）。
  原来 `WorkspaceManager` 的镜像方法（主线程对象）被扔到全局队列上跑、借界面那条连接写库；提示条与自动推送挂在每扇标签窗口的侧栏上，
  开着 N 个标签切走 App 就有 N 个后台任务同时往同一份副本里推。现在建副本 / 干跑 / 合并 / 自动推送都是 `MirrorSync` 的静态函数
  （两边各开自己的连接、做完关掉），App 这边只在主线程备好参数、`await` 结果；提示与自动推送在 `MirrorMonitor`（一个工作区一个，
  `CoalescingRunner` 保证同一时刻一趟），侧栏只订阅 `notice`。界面那条连接在后台线程开事务会被记下（`offMainTransactions`），
  自测「全程检查」核对为 0。
- `P-STORE-04` 🔴 **写操作没做成一律 `throws`，由发起它的那扇窗口用 `Alerts.report` 说原因**（2026-12-05，清理方案 P0-7）：
  原来失败统一写进 `WorkspaceManager.lastError`，全工程没有一处读它，调用方又普遍丢掉 `@discardableResult` 的返回值——
  删书归档失败、删题失败、笔记存盘失败（盘满 / 没权限）界面一声不吭，用户以为成了。现在 `lastError` 已删；原因是给用户看的话的用
  `WorkspaceError`（归档没做成 / 服务器镜像只读 / 输入不合格），库与文件的错误原样往上抛；MCP 把 `localizedDescription` 回给 Agent。
  笔记自动存盘失败另有窗格顶上的提示条 +「重试」、关窗 / 退出前再问（`MarkdownDocView`）；那个标签的内容也不会被换掉——「同一目录共用一个标签」遇到它就另开标签（`TabsModel.openShared` 问 `holdsUnsavedText`，换了编辑区就拆、正文就丢，P0-45，自测 `sharedTabKeepsUnsaved`）。🔴 别再写 `try?` 吞掉用户操作的写库错误，
  也别再加「失败了写个属性等人来读」的旁路；后台整理类（备份稀释、图片对账）没有窗口可报，记日志。测试 `WorkspaceFailureTests`、`MarkdownSaveFailureTests`。
- `P-STORE-05` **偷看没打开的工作区（名字 / 身份 / 连的服务器）一律走 `LibraryStore.peekMeta`**（只读连接、读完当场关；2026-12-05 清理方案 P0-21）。
  别用读写连接偷看：`SQLiteDB(path:)` 会顺手把库切成 WAL，`VACUUM INTO` 出来的库（备份、刚建好的离线副本）放在只读处就打不开、在可写处则被改了文件头。
- `P-STORE-06` macOS 系统自带的 SQLite 在最后一条连接关掉后**照样留着** `-wal`（清空）和 `-shm`：别拿「有没有这两个文件」判断库有没有人开着、干不干净
  （2026-12-05 写 `PeekTests` 时踩到）。
- `P-STORE-07` 判断「连接还开着没有」别数文件句柄：同一进程里还有别的连接开着同一个库时，SQLite 关连接后会**故意留着它的文件句柄**
  （关掉会连带释放整个进程在这个文件上的锁），等最后一条连接关掉才一起关。

## 测试里的并发（Swift Testing）

- `P-TEST-01` 🔴 **别在测试里「开 `Task` + 信号量 / 忙等原地等它做完」**：等的那一下占着 Swift 并发线程池的一条线程，`Task` 也要从同一个池子拿线程；
  池子大小 = 核数，Swift Testing 又把全部测试并行跑，核少的机器（GitHub 的 macOS 机器）上池子一占满，整个测试进程卡死、一条都不结束
  （2026-12-07 CI 卡了半小时，元凶 `SearchTests` 的 `run { … }`）。要等异步结果就把测试写成 `async`、直接 `await`；轮询用 `Task.sleep`。
- `P-TEST-02` `scripts/check.sh` 与 CI 跑模块测试都带 `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1`（线程池压到 1 条），这类写法在本机提交前就会卡出来。
