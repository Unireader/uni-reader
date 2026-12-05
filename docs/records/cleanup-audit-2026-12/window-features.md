# `Sources/Window/` 功能子目录代码审查（只读）

日期：2026-12-05　分支：`perf/round1`（`6275f2c`）
范围：`Sources/Window/` 下的 `AI/`、`Exercise/`、`Sheets/`、`Schedule/`、`Floating/`、`Markdown/`、`Web/`、`Image/`，共 50 个文件、15 794 行。
做法：在 Linux 实例里只读代码、用 `grep` 查引用，没有编译、没有跑 spike。凡是「删掉后能编过」「改了以后行为不变」的判断，都要在 Mac 上编一次、跑一次对应 spike 确认。
`docs/CLEANUP-NOTES.md` 里已有的条目只引用编号（一.2、二.1、二.2、二.3、三、四.1、四.2、六），不重复展开。

报告分三部分（各部分条目编号各自独立，下文引用写成「一·D2」「二·D.1」「三·G2」这种形式）：

- 第一部分：`AI/`、`Markdown/`、`Web/`、`Image/`
- 第二部分：`Exercise/`
- 第三部分：`Sheets/`、`Schedule/`、`Floating/`

## 条目数量

| 类别 | 第一部分 | 第二部分 | 第三部分 | 合计 |
|---|---|---|---|---|
| A 没用的代码 | 15（其中一·A4、一·A15 要用户决定，不是纯死代码） | 4 | 6 | 25 |
| B 重复代码 | 11 | 11 | 12 | 34 |
| C 过大的文件 / 函数 | 2（1 个文件 + 1 个函数，另列 5 个接近上限的） | 4 | 5 | 11 |
| D 补丁式写法 | 10 | 10 | 13 | 33 |
| E 注释 / 文档对不上 | 17 | 13 | 15 | 45 |
| F 测试 | 12 | 9 | 12 | 33 |
| G 正确性问题 | 8 | 6 | 12 | 26 |

超过 800 行的文件只有两个：`AI/AgentChatNSView.swift`（1817 行，一·C）和 `Exercise/ExercisePracticeView.swift`（1102 行，二·C.1）。
超过 80 行的函数共 11 个：`MarkdownDocView.init`（110）、`ExercisePracticeView.layout`（162）、`refreshState`（121）、`ExerciseTabView.init`（114）、`ExerciseRegionSheet.show`（95）、`ExercisePracticeView.init`（89）、`ScheduleItemEditor.init(frame:)`（101）、`ScheduleTabView.init`（96）、`MakeMirrorController.viewDidLoad`（90）、`ScheduleItemEditor.arrange`（86）、`NoteEditorController.viewDidLoad`（81）。

## 最值得先做的 10 件

按「影响正确性或测试可信度」优先，其次是「能删掉一整套机制」。

1. **一·C / 一·F1 / 一·F2**：`Sources/Window/AI/AgentChatNSView.swift:470-860` 的对话记录增量重排和权限卡片，现在的 spike（`spike/agent-transcript-test.swift`、`spike/agent-permission-card-test.swift`）测的是自己写的**复制品**，真代码改坏了测试也不会失败。拆出 `AgentTranscriptView`、`AgentPermissionCardsView` 两个视图，spike 改成编真代码。
2. **三·G2**：`Sources/Window/Sheets/MirrorSheetControllers.swift:130-136` 等五处在后台线程调用 `@MainActor` 的 `WorkspaceManager`，碰的是「单连接、只能在主线程用」的工作区库。
3. **三·G1**：`Sources/Window/Schedule/ScheduleDayList.swift:94-101` 与 `:129-134` 算行高和建行时对「要不要显示日期小字」的判断不一致，看过去某天时未完成事项的第二行被截掉。
4. **二·D.1 / 二·F.1**：`Sources/Window/Exercise/ExerciseDeck.swift:24-32` 的 `ExerciseDeck.changed` 是全局广播 + 可变的 `origin` 开关，一次操作连发几次通知、按钮动作后还要手动刷新六处；`ExerciseDeck` 在 Mac 端没有任何测试（安卓同款有）。
5. **三·G3**：`Sources/Window/Floating/RefCard.swift:67`、`JumpHistoryCard.swift:94-121,295-296` 在材质底上用次要色 / 第三级色，违反红线④；同目录 `SearchResultsCard` 已按红线改过，两张卡片外观不一致。
6. **一·D2**：Agent 输入框的「信箱」字段（`AgentChat.draftRequest` / `mentionRequest`）由**哪份输入框先刷新**谁取走（`AgentChatNSView.swift:1357-1373`），而模型里已经有一套几个标签共用的草稿（`composerDraft`）。并成一套。
7. **一·D1**：`Sources/Window/Markdown/MarkdownDocView.swift:388-397` 打开笔记后要停到某行，靠每 0.1 秒找一次编辑区、最多 10 次。改成把待办交给标签、编辑区第一次排完版时取走。
8. **二·D.4**：`ExerciseDeck`、`ExerciseOriginal` 放在 `Window/` 下，却被 `App/`、`MCP/`、`Agent/` 反向依赖；同类还有 `ScheduleFormat`（三·B12）、`AgentMarkdownView` 被习题 / 日程借用（一·E6）。只挪文件、不改逻辑。
9. **一·D3 + 二·B.2**：整页笔记与题目笔记两份「停手 0.8 秒存 + 离开窗口存 + 退出存」；整页笔记那份还套着 SwiftUI 时代的 `ObservableObject` 正文盒子和防回声变量。收成一个自动保存小工具，正文改成普通属性。
10. **跨部分的死属性 `bottomInset`**：一·A10（`WebDocView.swift:21`）、二·A.1（`ExerciseTabView.swift:18-25`、`ExercisePracticeView.swift:828-829`、`ExerciseListView.swift:83-90`）、三·A1（`ScheduleTabView.swift:19-20`），都是 2026-11-28 删底部标签栏后留下的、恒为 0。一次删干净。

## 三部分共有的问题

- **「下一拍再刷新」写了很多份**：一·B2（`AgentChatNSView`、`AgentChatsView`、`ConsultPanelNSView`）、三·D4（`RefCard`、`ScheduleTabView`）。根子是 `@Published` 在 willSet 发出，属于 `CLEANUP-NOTES.md` 二.2 要定的规矩；规矩定之前至少收成一个小工具。
- **只讲历史的「替代 SwiftUI X」「内置形态 / 独立窗口」注释**：一·E2、一·E4、一·E5、三·E13。所指的类型都已不存在，留着只会误导。
- **几处 spike 测的是复制品或桩**：一·F1、一·F2、一·F12、二·F.1。和 `CLEANUP-NOTES.md` 四.1 / 四.2（建正式测试 target、整套跑一遍）一起处理。
- **视图类名 / 位置名不副实**：`AgentMarkdownView`（习题 7 处、日程 1 处在用）、`AgentMentionPopup`（`[[` 补全在用）、`InlinePanelHeaderView`（内置面板已删）、`AgentMarkdownBlocksView.swift`（只剩 `AgentSelectableTextView`），见一·E3、一·E4、一·E6。
- **投影是否保留需用户定**：浮窗卡片外壳（三·G12）、题目卡片（二·G.6）都自己加了 `NSShadow`，与「严禁拟物」的用户规则可能冲突。
- **需要用户拍板的**：网页 AI 整块停用代码删不删（一·A4）、`AgentScrollLog` 诊断留不留（一·A15，和 `CLEANUP-NOTES.md` 六一起定）、图片标签要不要支持「同名图片被替换后刷新」（一·A14）。

---

## 第一部分：`AI/`、`Markdown/`、`Web/`、`Image/`

范围：`Sources/Window/AI/`（13 个文件，4080 行）、`Sources/Window/Markdown/`（4 个，1167 行）、`Sources/Window/Web/`（2 个，724 行）、`Sources/Window/Image/`（1 个，126 行）。
`docs/CLEANUP-NOTES.md` 里已有的条目只引用编号，不重复展开。

### A. 没用的代码

> 证据口径：每条都在仓库根目录跑过 `grep -rn '<名字>' Sources spike`，除定义处外没有读取方；`#selector`、通知名、UserDefaults 键、MCP 工具名也一并查过。

| # | 位置 | 内容 | 证据 | 建议 |
|---|---|---|---|---|
| A1 | `Sources/Window/AI/ConsultPanelNSView.swift:152` | `ensurePage()` 没有调用方 | `grep -rn 'ensurePage' Sources` 只命中定义这一行（退出码 1 = 别处没有） | 删 |
| A2 | `Sources/Window/AI/ConsultPanelNSView.swift:11,14-15,43-44,157-177,203-215,262-266` | 「内置形态」整支：`inline` 参数、`header` / `headerLine`、`refresh` 里建标题行按钮那段、`modeMenu(_:)`、`layout` 的 `if inline` 分支 | 唯一构造处 `Sources/Window/AuxWindows.swift:146` 写死 `inline: false`；`grep -rn 'inline: true\|host: \.inline' Sources` 没有结果。`AIPanelModel.swift:259-261` 自己也写着「内置形态的界面随 AI 面板进 Inspector 时已删」 | 删掉这一支；`yieldToInline` 占位（157、182-186 行，提示「已停靠在阅读窗口里」）指向一个已不存在的面板，一并删 |
| A3 | `Sources/UniReaderApp.swift:815`（定义）/ `Sources/Window/AI/ConsultPanelNSView.swift:50`（订阅） | 通知 `.readerFind` 没人发 | `grep -rn 'readerFind' Sources` 只有这两处；`UniReaderApp.swift:814` 的注释自己写着「没有人发」 | 删通知名和订阅（订阅里还是「广播 + key 窗口认领」写法，见 D） |
| A4 | `Sources/Window/AI/ConsultPanelNSView.swift` 全文、`Sources/Window/AuxWindows.swift:95` 起的 `AIPanelWindowController`、`Sources/AI/*`（1445 行） | 网页 AI 整块从 2026-09-19 起被 `AIPanelModel.available = false`（`Sources/AI/AIPanelModel.swift:262`）关掉，所有入口都不可达 | 不算「死代码」（是用户定的「代码留着」），但已经停了两个半月、内置形态的界面也删了，恢复要重新安排位置 | **请用户拍板**：继续留着，还是整块删掉（git 里随时能找回）。留着的话至少先做 A2、A3 |
| A5 | `Sources/Window/AI/AgentChatNSView.swift:30,87,90,123-124,256-260,358` | `showsHeader` 参数：唯一调用方传 `true` | `grep -rn 'AgentChatNSView(' Sources spike` 只有 `Sources/Window/AI/AgentChatsView.swift:116`（`showsHeader: true`） | 删参数和 `false` 分支 |
| A6 | `Sources/Window/AI/AgentMarkdownBlocksView.swift:10-24` | `AgentSelectableTextView.menuCharIndex` 和算它用的那段字形命中计算 | `grep -rn 'menuCharIndex' Sources spike` 只在本文件；唯一使用方 `AgentToolOutputView` 只用 `extraMenuItems` | 删 `menuCharIndex` 和 14-24 行，`menu(for:)` 只留接菜单项 |
| A7 | `Sources/Window/AI/AgentMarkdownBlocksView.swift:34-42` | `copy(_:)` 把 U+2028 换回换行 | U+2028 是旧引擎「按段显示」排版时插进去的（`docs/agents/PITFALLS.md:61-62`，「旧引擎」一节）；现在唯一使用方 `AgentToolOutputView.attributed` 原样放文字，不插 U+2028 | 删这个重写，用系统默认的拷贝（置信度中：除非工具输出本身就带 U+2028） |
| A8 | `Sources/Window/AI/AgentMarkdownView.swift:110,151,154` | `documentId` 存了从不读 | 本文件里只有声明、参数、赋值三处；旧引擎才要文档身份 | 删属性和参数；要同步改 12 处调用（`AgentChatNSView.swift:1009,1014`、`AgentUserMessageView.swift:45`、`ExercisePracticeView.swift:44,58,79,87,1053`、`ExerciseScratchPane.swift:85`、`ExerciseFreeAnswerView.swift:34,36`、`ScheduleItemEditor.swift:36`）和 6 处 spike（`agent-flat-row-test.swift:274,319`、`agent-user-bubble-test.swift:179,331,383,394`） |
| A9 | `Sources/Window/Markdown/NoteLinkCompleter.swift:37,57,59` | `documentId` 存了从不读 | 本文件里只有声明和赋值；调用方 `MarkdownDocView.swift:89`、`Sheets/NoteSheets.swift:52` | 删参数 |
| A10 | `Sources/Window/Web/WebDocView.swift:21,311-312` | `bottomInset` 从来没人设 | `grep -rn '\.bottomInset' Sources` 只命中 `PenRackNSView`、`ExerciseTabView`；本属性注释也写着「原先给底部标签栏，现恒为 0」 | 删属性，`layout` 里按 0 处理 |
| A11 | `Sources/Window/AI/AgentMarkdownView.swift:372-376,477-486` | `AgentPlainTextBody` 协议只有 `AgentToolOutputView` 一个实现；`update(plain:)` 里「正文是 `NSTextField`」那支（483-485）生产代码里走不到 | `grep -rn 'AgentDisclosureView(' Sources` 只有 `AgentChatNSView.swift:1015,1050` 两处，正文分别是 `AgentMarkdownView`、`AgentToolOutputView`；只有过期的 `spike/agent-flat-row-test.swift:155` 还拿 `NSTextField` 当正文 | 去掉协议，`AgentDisclosureView` 直接持有 `AgentToolOutputView?`；spike 跟着改成真正文（见 F7） |
| A12 | `Sources/Window/AI/InlinePanelHeaderView.swift:79-85` | `segmentMinX` 里按真实段宽累加那支走不到 | 同文件 53 行每次都 `setWidth(0, …)`，所以 81 行 `widths.contains(0)` 恒为真 | 只留平均分那一行 |
| A13 | `Sources/Window/AI/AgentChatNSView.swift:370,373` | `historyMenu()` / `contextsMenu()` 不是 `private`，但只在本文件用 | 本来给已删的独立窗口工具栏用（863 行注释）；`grep -rn 'historyMenu\|contextsMenu' Sources` 只有本文件 | 改成 `private` |
| A14 | `Sources/Window/Image/ImageTabView.swift:59-60` | `load(_:)` 注释说「同名图片被替换后切回来时用」，实际只有 `init` 调用 | `grep -rn 'imageView?.load\|imageView.load' Sources` 没有结果；`ReaderPaneController.swift:342` 只在换了一张图时新建视图 | 改 `private`，注释改成实情（或者真要支持「替换后刷新」就接文件监视，二选一请用户定） |
| A15 | `Sources/Window/AI/AgentChatNSView.swift:6-22` + `751-763` | 诊断打点 `AgentScrollLog`（`touch ~/Library/Logs/UniReader-agent-scroll.log` 开） | `docs/agents/PITFALLS.md` 的「Agent 面板」一节把它当排障工具写着 | 不是死代码。和 `CLEANUP-NOTES.md` 第六节的诊断代码一起决定留不留；留的话挪到单独的诊断文件，别占 `AgentChatNSView.swift` 开头 |

### B. 重复代码

| # | 重复的地方 | 应该收到哪 |
|---|---|---|
| B1 | 「这条条目里有哪些 Markdown 正文」按三种类型挨个 `as?`，写了三遍：`AgentChatNSView.swift:311-315`（`finishResize` 里 `flushNow`）、`584-587`（`makeItemView` 里接 `onHeightChange`）、`685-689`（`schedulePurge` 里 `purgeIfOffscreen`） | 条目视图实现一个小协议（例如 `AgentTranscriptItemView { var markdownBodies: [AgentMarkdownView] { get }; var onHeightChange: (() -> Void)? { get set } }`），三处各改成一行循环；新加条目类型不会再漏 |
| B2 | 「`objectWillChange` 来了 → 置标记 → 下一拍 `refresh`」合并刷新：`AgentChatNSView.swift:322-329`、`AgentChatsView.swift:139-146`、`ConsultPanelNSView.swift:142-149`（另两部分里的日程、浮窗也有同样写法） | 根子是 `@Published` 在 willSet 发出（`docs/agents/PITFALLS.md`「Combine / 模型订阅」），属于 `CLEANUP-NOTES.md` 二.2 要定的规矩。规矩定下来之前，至少收成一个小工具（例如 `CoalescedRefresh`：`schedule()` 一次、下一拍执行一次），别各写一份标记 |
| B3 | 「按像素数和屏幕倍率换算图片的点尺寸」：`AgentImageViewer.swift:17-19`、`AgentChatNSView.swift:1138-1141` | `AgentImage` 上加一个 `func pointSizedImage(scale:) -> NSImage?` |
| B4 | 笔记的「源名/相对路径」显示：`NoteWindowController.swift:148-150` 和 `MarkdownDocView.displayPath`（`MarkdownDocView.swift:489-494`） | 小窗也调 `MarkdownDocView.displayPath`（它多出的「服务器镜像 · 只读」小窗里也该显示） |
| B5 | 「一篇笔记此刻的正文 = 开着的编辑器里的，否则读文件」：`MarkdownDocView.swift:421-423`（`embeddedMarkdown`）、`Sources/App/AppModel+MarkdownPad.swift:23`、`Sources/Window/Inspector/InspectorViewController.swift:455,625,683`、`Sources/Window/Panels/ToolbarPanels.swift:154`；`Sources/MCP/MCPFacade.swift:112` 的 `liveMarkdown` 是带冲突判断的完整版 | 一个静态函数 `MarkdownDocView.liveText(of:in:)`（或挪到 `WorkspaceManager`，由编辑器登记表供数），各处只调它 |
| B6 | 「第 N 行从第几个字开始」的循环：`MarkdownDocView.swift:374-378`（0 起）和 `401-405`（1 起） | 一个纯函数（例如 `NSString.location(ofLine:)`），顺带能测 |
| B7 | `NoteLinkCompleter` 里：剥 `[[` `]]` 写了两遍（`147-150` 的 `query(from:)`、`203-205` 的 `pageCandidates`）；「某本书某一页写进正文的那段」`KnowledgeLinks.wikiFragment(...) ?? "[书名 p.N](unireader://…)"` 写了三遍（`193-194`、`212-213`、`275-276`） | 一个 `stripBrackets`、一个 `pageFragment(_ doc:, page:)` |
| B8 | 界面上「改名 / 挪笔记」的三步（先存盘 → 动文件 → 各窗口跟过去 → 后台联动改链接）：`NoteRelink.renameFromUI`（`NoteRelink.swift:257-267`）和 `SidebarViewController.moveNotes`（`Sources/Window/Sidebar/SidebarViewController.swift:1101-1122`，注释自己写着「同 `NoteRelink.renameFromUI`」） | `NoteRelink` 里一个通用入口（传「动文件」那一步的闭包），改名、拖动挪目录都走它；联动结果（`Report`）也在这一处统一处理（见 G5） |
| B9 | 可拖的悬浮胶囊、位置按占区域的比例存 UserDefaults（含「拖过没有」标记、贴边夹紧）：`WebDocView.swift:450-566` 的 `WebToolCapsule`（键 `webToolFracX/Y/Moved`）和 `Sources/Reader/Rack/PenRackNSView.swift`（键 `penToolbarFracX/Y/Moved`，`clampedOrigin` 273 行起、拖动 361 行起） | 抽一个纯逻辑的「比例 ↔ 位置、夹紧」小类型，两边共用，可单测 |
| B10 | 候选列表的按键处理：`AgentComposerView.handleMentionKey`（`AgentChatNSView.swift:1652-1672`，↑↓、⌃P/⌃N、回车/Tab、Esc）和 `NoteLinkCompleter.intercept`（`NoteLinkCompleter.swift:121-137`，↑↓、回车、Esc） | 按键 → 动作的对照放进 `AgentMentionPopup`（例如 `func handle(_ event:) -> Action?`），两边只决定选中后做什么；顺带让两边行为一致（笔记里现在不认 Tab、⌃N/⌃P） |
| （已知） | `NoteLinkCompleter.scheduleSearch` 的 `indexKicked` + `SearchSources.all` + `index.refresh`（`NoteLinkCompleter.swift:251-256`）与 ⌘P 那份重复 | 已在 `CLEANUP-NOTES.md` 一.2，不重复展开；主线程读全部 Agent 对话见二.3 |
| B11 | 「内容比可见区小就居中」的 clip view：`ImageTabView.swift:114-126` 的 `CenteringClipView`（两个方向）和 `Sources/Reader/ReaderScrollView.swift:11-23` 的 `ReaderClipView`（只水平） | 价值低：两者对 `contentInsets` 的口径不同（一个是滚动视图的、要除倍率，一个是 clip view 自己的、不除），合并前要先统一口径。可以不动 |

### C. 过大的文件和函数

**`Sources/Window/AI/AgentChatNSView.swift`（1817 行，已在 `CLEANUP-NOTES.md` 三里标「待看」）**——一个文件里有 8 个类型，建议按职责拆成 7 个文件：

| 现在的行号 | 内容 | 拆到 |
|---|---|---|
| 6-22 | `AgentScrollLog` 诊断打点 | 诊断文件（或删，见 A15） |
| 27-468 | `AgentChatNSView` 外壳：标题行、提示条、摆位、刷新调度、切标签的滚动位置 | `AgentChatNSView.swift`（约 330 行） |
| 470-765 | 对话记录的增量重排 + 分段建视图 + 贴底 / 钉住条目 + 滚动条对齐（`refreshTranscript`、`trimTop`、`makeItemView`、`clearTranscript`、`loadEarlier*`、`topVisibleItem`、`applyTranscriptViews`、`noteScrolled`、`schedulePurge`、`keepBottom`、`armSettle`、`syncScroll`、`logGeometry`，加上 174-211 的 `ScrollPosition`） | 新的 `AgentTranscriptView`（一个自己管 `NSScrollView` + `FlippedStackView` 的视图，约 330 行）。**这是本区域测试价值最高的一刀**：`spike/agent-transcript-test.swift` 现在测的是「同款算法的第二份实现」（见 F1），拆出来以后 spike 能直接编真代码 |
| 767-860 | 权限请求卡片 `refreshPermissions` / `fitPermissions` | 新的 `AgentPermissionCardsView`（约 100 行）；`spike/agent-permission-card-test.swift` 同样从「第二份实现」改成编真代码（F2） |
| 863-953 | `AgentMenus`（历史、上下文、选项、模式名） | `AgentMenus.swift` |
| 955-1069 | `AgentItemViews`（建条目视图 / 就地更新） | `AgentItemViews.swift`（与拆出的 `AgentTranscriptView` 放一起） |
| 1071-1164 | `AgentImageThumbView` | 与 `AgentImageViewer` 并成 `AgentImageViews.swift` |
| 1166-1223 | `AgentUsageView` | `AgentUsageView.swift` |
| 1225-1817 | `AgentComposerView` + `ComposerTextView`（约 590 行） | `AgentComposerView.swift`；其中 `@` / `/` 候选那段（1604-1702，约 100 行）可再拆成 `AgentComposerMentions`，按键对照见 B10 |

**超过 80 行的函数**（本部分只有一个）：

- `MarkdownDocView.init`（`Sources/Window/Markdown/MarkdownDocView.swift:80-189`，110 行）：拆成 ① 建引擎和编辑区（92-120）② 订阅正文变化（129-163，做了 D3 以后这一段基本消失）③ 订阅工作区通知（164-188，「退出补存」「外部改了」「别处存了」三条）。

接近上限（60-80 行），拆文件时顺手看：`AgentChatNSView.refreshTranscript`（476-551，76 行）、`WebDocView.init`（`WebDocView.swift:57-128`，72 行）、`AgentUserMessageView.init`（`AgentUserMessageView.swift:41-110`，70 行）、`AgentChatNSView.refreshPermissions`（774-841，68 行）、`AgentComposerView.init`（1262-1323，62 行）。

其余文件都在 650 行以内：`WebDocView.swift` 642 行（`WebToolCapsule` 450-566、`WebDocSchemeHandler` 579-642 可各自成文件）、`MarkdownDocView.swift` 528 行、`AgentMarkdownView.swift` 495 行（`AgentDisclosureView` 378-495 可单独成文件）。

### D. 补丁式写法

| # | 位置 | 现在的写法 | 更好的做法 | 置信度 |
|---|---|---|---|---|
| D1 | `MarkdownDocView.reveal(_:in:line:highlight:attempts:)`（`MarkdownDocView.swift:388-397`） | ⌘P 打开笔记后要停到某行：编辑区「可能过一会儿才建好」，就每 0.1 秒找一次、最多找 10 次 | 打开时把「要停的行 + 要高亮的词」作为待办交给标签（例如 `DocTabModel` 上的一次性 `pendingReveal`），`MarkdownDocView` 第一次排完版时（`configureEditor` 里已有的 `editor.onLayout`，就是恢复滚动位置那里）取走执行。不靠时间猜 | 高 |
| D2 | `AgentComposerView.refresh`（`AgentChatNSView.swift:1357-1373`）+ `AgentChat.draftRequest` / `draftMentions` / `mentionRequest`（`Sources/Agent/AgentChat.swift:205-207,369-373`） | 别处要往输入框里放字 / 放引用，就把它写进模型上的「信箱」字段，由**哪个输入框先刷新**谁取走并清空；同一段对话在几个标签里各有一份输入框，取走的是先看得见的那个 | 模型里已经有一份「共用草稿」（`composerDraft` / `composerMentions` / `composerRevision` / `composerChanged`，`AgentChat.swift:382-394`）。`requestDraft` / `requestMentions` 直接改共用草稿（拼接、插引用都在模型里做），所有输入框照 `adoptDraft` 跟上；信箱字段和 `refresh` 里那两段可以删。要留意一点：「插到光标处」只有看得见的那份输入框知道光标在哪——要么改成接在草稿末尾，要么由发起操作那扇窗口里的输入框直接处理（走 `AppDelegate.controller(owning:)` 找到那扇），别再靠「谁先刷新谁取走」 | 中高 |
| D3 | `MarkdownDocView.TextBox`（`MarkdownDocView.swift:48-51`）+ 三条 `box.$text` 订阅（129-163）+ `editorText`（28） | 一个 `ObservableObject` 包一份正文（SwiftUI 时代的遗留，见 225 行注释），三处订阅它：防抖存盘、「不是编辑区报上来的就推给编辑区」（靠 `editorText` 对比来防回声）、查找状态刷新（又套一层 `DispatchQueue.main.async`，因为 `@Published` 在 willSet 发出） | 正文改成普通属性，变化入口只有两个函数：`editorDidChange(text)`（来自编辑区：记下、排存盘、刷新查找状态）和 `replaceText(_:)`（来自外部：推给编辑区、对齐 `savedText`）。防抖用一个 `DispatchWorkItem` 或 `Timer`。`editorText` 和那层 `async` 都不需要了 | 中高 |
| D4 | `MarkdownDocView.ScrollMemory`（`MarkdownDocView.swift:57-60`）+ `viewWillMove`（499-505） | 滚动位置按 `documentId`（建的时候定死的 `"md-"+ref.key`）记；改过名以后 `ref` 变了身份没变，于是「两份都记」 | 去掉 `documentId`（它已经不交给引擎了，见 E），直接按当下的 `ref.key` 记；`MarkdownDocView.noteMoved`（294-299）里把记忆从旧键挪到新键。「两份都记」那三行就能删 | 中高 |
| D5 | `MarkdownDocView.swift:226-235` | 字号设置变了：每个编辑区各挂一个 `UserDefaults.didChangeNotification` 观察者，任何设置变动都会进来比一次 | `MarkdownLook` 已经有统一的设置跟踪（`Sources/Markdown/MarkdownLook.swift:61-95`：一个观察者、变了才按登记表逐个改，中英文间距和阅读背景都在那里）。字号也放进去（`applyFontSizeIfChanged`），`MarkdownDocView` 只登记 | 中高 |
| D6 | `AgentChatNSView.layout`（`AgentChatNSView.swift:240-253`）+ `resizeQuiet` / `armResizeEnd` / `finishResize`（290-318） | 用「尺寸 0.12 秒内连着变」猜用户正在拖分隔条 / 拖窗口，停手后再补排 | AppKit 自带「正在拖」的信号：`viewWillStartLiveResize` / `viewDidEndLiveResize`（`inLiveResize`）。窗口改大小一定会发；拖 `NSSplitView` 分隔条是否也发，要按项目规矩先写演示程序实测（`docs/agents/PITFALLS.md` 拖分隔条那几条都是实测出来的）。实测发的话，计时器和 `lastSizeChange` 都能删 | 中 |
| D7 | `AgentChatNSView.keepBottom` / `bottomQueued`（697-706）、`armSettle` / `settleTimer` 0.25 秒（709-720）、`earlierQueued`（601-613）、`adjustingScroll` 防重入标记（58、731-732、671） | 正文高度是引擎异步报上来的，于是「推到下一拍再对齐」「高度停 0.25 秒再看要不要往前补」「我们自己在滚时别取钉住的条目」三套标记 / 计时器叠在一起 | 拆出 `AgentTranscriptView`（C）以后，把「内容高度变了 → 对齐滚动位置」放进它自己的 `layout()`（布局周期里本来就会走到，不用推下一拍）；「用户在滚」改用 `NSScrollView.willStartLiveScrollNotification` / `didEndLiveScrollNotification`（只在用户滚时发），`adjustingScroll` 可以去掉。是否覆盖鼠标滚轮要先实测 | 中低 |
| D8 | `ConsultPanelNSView.swift:49-59` | ⌘F 用通知广播给所有网页 AI 面板，各自查 `window?.isKeyWindow` 认领 | 本身是死代码（A3）。真要恢复也该走响应者链（`AGENTS.md` / `STRUCTURE.md`「菜单走响应者链」那条） | 高 |
| D9 | `WebDocSchemeHandler.files(for:)`（`WebDocView.swift:593-602`） | 网页 id 的大小写：主机名被转成小写（`WebDocView.url` 203-208），于是找网页时试三遍（小写比对 → 转大写 → 原样）；本机记忆的键又一律转大写（211、213、250 行） | 定一个规范写法（例如统一转小写），在 `WebDocView.url` 和 `WorkspaceManager.webDoc(id:)` 两头统一，一处换算；三连查找删掉 | 中 |
| D10 | `AgentChatsView.promptRename`（`AgentChatsView.swift:250`） | 弹出改名框后 `DispatchQueue.main.async { field.currentEditor()?.selectAll(nil) }`，等下一拍字段编辑器装上再全选 | 价值低。可以试 `beginSheetModal` 之后直接 `field.selectText(nil)`（`initialFirstResponder` 已设）；要按项目规矩先实测 | 低 |

### E. 注释 / 文档和代码对不上

**代码注释**

| # | 位置 | 问题 |
|---|---|---|
| E1 | `Sources/Window/AI/AgentChatNSView.swift:236-239` | 「正文改成按段显示（各段只重新折行，`AgentMarkdownBlocksView.swift`）」——按段显示 2026-12-02 随旧引擎去掉了（`AgentMarkdownView.swift:6-8` 自己写着） |
| E2 | `AgentChatNSView.swift:24-25`、`32`、`863` | 「内置形态顶上多一条标题行（独立窗口的操作在窗口工具栏上）」「内置标题行与独立窗口工具栏共用」——独立窗口和内置面板 2026-09-19 已删（`STRUCTURE.md` 26 行）；32 行「额外按钮（目前没有；留口子）」挂在 `header` 上，说的东西不存在 |
| E3 | `Sources/Window/AI/AgentMarkdownBlocksView.swift`（文件名） | 文件里只剩 `AgentSelectableTextView`，文件名还是「按段显示」时代的。改名为 `AgentSelectableTextView.swift`，同时改 5 个 spike 头部的编译命令（`agent-user-bubble-test`、`agent-flat-row-test`、`agent-tool-output-test`、`exercise-free-answer-test`、`exercise-note-test`） |
| E4 | `Sources/Window/AI/InlinePanelHeaderView.swift:3` | 「两块内置面板（Agent / 咨询 AI）共用」——咨询 AI 的内置形态不存在了（A2），现在只有 Inspector「Agent」页在用；类名里的「Inline」也已名不副实，可改名 `AgentPanelHeaderView` |
| E5 | `Sources/Window/AI/ConsultPanelNSView.swift:4-7` | 还在描述内置形态（标题行 + 模式 / 更多 / 新对话按钮） |
| E6 | `Sources/Window/AI/AgentMarkdownView.swift`（类名 `AgentMarkdownView` / `AgentMarkdown`） | 它早就不只给 Agent 用：习题 7 处、日程 1 处（A8 的调用表）。`STRUCTURE.md` 37 行也写着「Agent / 习题 / 日程 `AgentMarkdownView`」。建议改名（例如 `StaticMarkdownView`）并挪到 `Sources/Markdown/`；同理 `AgentMentionPopup` + `AgentMention` 被 `[[` 补全借用（`NoteLinkCompleter.swift:43,48`），弹窗可改成中性名字放公共位置 |
| E7 | `Sources/Window/Markdown/MarkdownDocView.swift:77-78`（`showsHeader`） | 注释「顶上那行标题 + 路径」——标签里的标题区 2026-11-28 已去掉（同文件 125-126 行）。这个开关现在实际管的是「居中限宽 760」和「没有 frontmatter 时显示空属性栏」，名字应改成表达「整页（标签）还是小窗」，例如 `enum Placement { case tab, window }` |
| E8 | `MarkdownDocView.swift:55-56` | 「切标签时窗格把整个 `MarkdownDocView` 拆掉、切回来再新建一份」——2026-11-28 起一个标签 = 一扇窗口，切标签不重建；现在重建只发生在**同一个标签里换了内容**（`ReaderPaneController.swift:356-372`），记忆的用途是「返回到上一篇」时恢复位置 |
| E9 | `MarkdownDocView.swift:292-293` | 「引擎那边的文档身份（`documentId`）不动」——`documentId` 根本没交给引擎，只给滚动记忆当键（见 D4） |
| E10 | `MarkdownDocView.swift:27`、`134` | 「外部改动、MCP 写入、属性栏」——UniReader 自己的属性栏 `NotePropertiesView` 2026-12-02 已删（同文件 7 行） |
| E11 | `Sources/Window/Markdown/NoteRelink.swift:253` | 「侧栏右键「重命名…」与编辑区顶上的标题共用」——编辑区顶上的标题已删（E7），实际调用方是侧栏（`SidebarViewController.swift:1368`） |
| E12 | `Sources/Window/Web/WebDocView.swift:4`、`12`、`19`、`323` | 开头注释还写着顶上那一条（后退 / 前进 · 首页 · 重新载入 · 标题 · 在浏览器中打开）；12 行「顶上那一条不要再垫不透明的底」；19 行 `bottomInset`「原先给底部标签栏」；323 行「重新载入（顶上的按钮 / …）」。顶上那一条 2026-11-28 已去掉（同文件 23 行），按钮在悬浮胶囊里 |

**文档**

| # | 位置 | 问题 |
|---|---|---|
| E13 | `docs/ACP-AGENT-PLAN.md:13`（现状摘要） | 列着 `AgentMarkdownBlocksView`（按段显示正文，§19）——已不存在；应改成 `AgentSelectableTextView`（工具输出用的可选中文字），并注明按段显示已随旧引擎去掉 |
| E14 | `docs/agents/PITFALLS.md:324-328`（「Agent 面板」一节） | 「正文按段显示（§19），露在视口里的当场按新宽度重排（文字段只重新折行、表格按新宽度重画 …）」——这一节不在「旧引擎」小节里，却描述的是旧引擎；现在是引擎包只读视图 + `AgentMarkdownView` 的宽度防抖。同一节说 `spike/agent-transcript-test.swift`「42 项」验的是增量重排——它验的是复制品（F1），应写明 |
| E15 | `docs/WEB-DOC-PLAN.md:71`（§3.1） | 「顶上一条：后退 / 前进、回到首页、重新载入、标题、在浏览器中打开」——22 行和 227-229 行都写了它已去掉，§3.1 正文没改，前后矛盾 |
| E16 | `docs/WEB-DOC-PLAN.md:83` | 「Mac 切走标签会把网页视图拆掉」——现在是藏起来留着（`ReaderPaneController.parkWebView`，`WebDocView.isParked`，`WebDocView.swift:37-46`） |
| E17 | `docs/KNOWLEDGE-LINKS-PLAN.md:143` | 「Agent 回复 / 习题 / 日程走只读按段接口（`MarkdownDisplayRenderer`）」——当时的记录，但没标「已过时」，读的人会以为现在还是这样 |

### F. 测试

已有：`spike/agent-tool-output-test.swift`（`AgentToolOutputView.preview` / `numberColumn` / `attributed`，编真代码）、`spike/agent-user-bubble-test.swift`（`AgentMarkdown.fittingWidth`、`AgentUserMessageView.label`，编真代码）、`spike/agent-queue-view-test.swift`、`spike/agent-plan-view-test.swift`（编真代码）、`spike/web-scroll-test.swift`（`WebBridgeScript.sanitizeScroll`）。

| # | 逻辑 | 现状 | 单测该断言什么 |
|---|---|---|---|
| F1 | 对话记录的增量重排 / 分段建视图 / 摘顶 / 钉住条目（`AgentChatNSView.swift:470-765`） | `spike/agent-transcript-test.swift` 头注释写明「这里是同款算法的第二份实现（视图那边改了要同步这边）」——测的是复制品，真代码改了不会失败 | 按 C 拆出 `AgentTranscriptView` 后直接编真代码：只在末尾追加 → 零次视图增删；换了一段 → 从 `windowStart` 起建；新视图进了 stack 才激活宽度约束；`trimTop` 只在贴底且条目在视口顶两屏以外时摘；往前补时钉住的条目在视口里位置不变 |
| F2 | 权限卡片（`AgentChatNSView.swift:767-860`） | `spike/agent-permission-card-test.swift` 同样是「同款装配的第二份实现」 | 拆出 `AgentPermissionCardsView` 后编真代码：各宽度下标题 / 详情 / 按钮不重叠、按钮放不下改竖排、无约束冲突 |
| F3 | 并行对话标签的名字（`AgentChatsView.tabs` / `shortTitle`，157-173）和可选 Agent 列表（`choices`，276-283） | 无测试，且和视图混在一起 | 抽成纯函数：同名标题加「 2」「 3」编号；超过 10 个字截断加「…」；空标题用 Agent 名；设置里自填的命令不在预设里时排第一 |
| F4 | `AgentMenus.modeInfo`（`AgentChatNSView.swift:942-952`） | 无测试 | 每个模式 id（含别名 `auto-edit`/`acceptEdits`、`yolo`/`bypassPermissions`）对应的名字与图标；认不出的 id 用 Agent 给的名字 |
| F5 | `AgentMarkdownView.table(in:at:)`（`AgentMarkdownView.swift:350-369`，`private static`）、`AgentMarkdown.wikiLinkURL` / `wikiLinkTarget`（42-54） | 无测试 | 光标在表格中间一行 → 返回整张表；不在 `|` 开头的行 → nil；`at` 越界 → nil；`[[名字#小节|别名]]` 含中文时编码再解码不变；非本 scheme 的地址 → nil |
| F6 | `[[` 补全：`NoteLinkCompleter.query(from:)` / `fragment(for:)`（147-158）、正在打的 `[[…]]` 的识别（`typing`，82-102）、`书名#12` / `书名#page=12` 的解析（`pageCandidates`，202-238）、小节链接里标题能不能用的判断（294-295） | 无测试。spike 里只有它的桩（`exercise-note-test.swift:11` 等） | 把「光标前的源码 → 有没有正在打的 `[[`、范围多大」抽成纯函数（输入字串 + 光标）：`![[` 不算、中间有 `]` / 换行不算、光标后紧跟 `]]` 算进范围；`#page=12` 与 `#12` 都给第 12 页；`#0`、`#abc` 不给页。另：294 行的 `safeHeading` 为真时表示标题**不能**用，名字正好说反了，抽函数时顺手改名 |
| F7 | `MarkdownDocView.embeddedNoteNames`（428-438） | 无测试；规则（「名字无扩展名或 .md 才算嵌笔记」）和引擎重复 | 挪进 `Sources/App/MarkdownLink`（那里已经是「只扫描不改写」的纯逻辑，`spike/markdown-link-test.swift` 66 项）：`![[a#h|别名]]` → `a`；`![[图.png]]` 不算；`![[x.md]]` 算；不是单独一行的不算 |
| F8 | `WebToolCapsule` 的位置换算（`stored` / `clamped`，`WebDocView.swift:520-534`）、`WebDocView.url(webId:path:)`（203-209）、`rememberTitle` 满 300 条清空（261-268） | 无测试 | 与 B9 一起抽出后：没拖过 → 右上角；比例换算往返不变；贴边夹紧留 8pt；区域比胶囊还小时不越界 |
| F9 | `AgentComposerView.layout` 里两个下拉菜单分宽度（`AgentChatNSView.swift:1549-1566`） | 无测试，纯算术埋在 `layout` 里 | 抽成纯函数：放得下按原宽；放不下按比例收窄；模式菜单不足 48pt 就隐藏、模型菜单拿全部 |
| F10 | `ImageTabView.applyFit` 的倍率（87-94）、`CenteringClipView` 居中（114-126） | 无测试 | 倍率 = min(1, 宽比, 高比) 且不小于最小倍率；小图不放大；图比可见区小时居中且扣掉顶部内边距 |
| F11 | `AgentUserMessageView.symbol`（195-216） | `label` 有测试，`symbol` 没有 | 每种上下文对应的图标（价值低，可随 F3 一起补） |
| F12 | `spike/agent-flat-row-test.swift` | `docs/agents/PITFALLS.md:347` 记着「头部的编译命令已过期 … 这一节没跑过」；它还拿 `NSTextField` 当工具输出正文（155 行），是 `AgentToolOutputView` 出现以前的样子 | 修好编译命令、正文换成 `AgentToolOutputView`，再整套跑一遍（同 `CLEANUP-NOTES.md` 四.2 的「整套跑一遍找过期断言」） |

### G. 顺手看到的正确性问题

| # | 位置 | 问题 |
|---|---|---|
| G1 | `Sources/Window/Markdown/MarkdownDocView.swift:470-480`（`save`） | 自动存盘失败（`saveNoteBody` 返回 false：磁盘满、没权限）只写日志和 `workspace.lastError`，界面上没有任何提示；用户会以为存上了，接着关窗就丢字。至少在窗格上给一条提示（同网页的「文件还没下完」提示条） |
| G2 | `Sources/Window/Markdown/NoteRelink.swift:265`、`Sources/Window/Sidebar/SidebarViewController.swift:1120` | 界面发起的改名 / 挪目录，联动改链接的结果 `Report` 被 `_ =` 丢掉：`failed`（同一篇开在几个编辑器里各有未存输入、写盘失败）用户看不到，链接就悄悄断了。MCP 那条路会把它报给 Agent，界面这条没有 |
| G3 | `Sources/Window/AI/AgentMentionPopup.swift:194-205` | 候选给了 `symbol` 但这个系统图标不存在时，`icon.image` 不会被重设，复用的单元格会留着上一行的图标（只有 `symbol == nil` 才走默认图标那支） |
| G4 | `Sources/Window/AI/AgentChatNSView.swift:164` 与 `1319` | 「是不是前台标签」两处默认值相反：`window?.isSelectedTab ?? true` 和 `window?.isSelectedTab == true`。没进窗口时一个当作看得见、一个当作看不见 |
| G5 | `Sources/Window/Web/WebDocView.swift:188,213,250` | 每份网页在 UserDefaults 里留三个键（`web.lastPath.<id>`、`web.scroll.<id>`、`web.titles.<id>`），删网页时不清，只会越积越多 |
| G6 | `Sources/Window/AI/AgentChatNSView.swift:1586-1587` | `textView.textContainer!` 强制解包两次（`NSTextView` 正常总有容器，风险低；B 里那个 `contentChanged` 抽出来时顺手改成 `guard let`） |
| G7 | `Sources/Window/AI/AgentChatNSView.swift:1365,1700,1730` | 自己造一个假的 `NSText.didChangeNotification` 去调代理方法 `textDidChange(_:)`。改成私有的 `contentChanged()`，代理方法和这三处都调它 |
| G8 | `Sources/Window/AI/AgentUserMessageView.swift:67` | 已发消息里的缩略图边长写死 56，输入框上的是 `AgentComposerView.thumbHeight = 44`（`AgentChatNSView.swift:1349`，注释说 2026-09-24「从 56 收小」）。如果「发出去的比待发的大」是有意的，给 56 起个名字并写明；不是有意的就统一 |

---

## 第二部分：`Exercise/`（13 个文件，3829 行）

范围：`ExercisePracticeView`（1102）、`ExerciseRegionPicker`（543）、`ExerciseListView`（432）、`ExerciseTabView`（346）、`ExerciseDeck`（339）、`ExerciseFreeAnswerView`（265）、`ExerciseScratchPane`（218）、`ExerciseNoteView`（189）、`ExerciseOriginal`（155）、`ExerciseChapterPicker`（84）、`ExerciseCopy`（72）、`ExerciseTagEditor`（46）、`ExerciseRecordClear`（38）。
已在 `docs/CLEANUP-NOTES.md` 里的不重复：工作区变化通知两套并存（§二.2，本区 `ExerciseTabView` 订阅 `$exerciseRevision`、`AppModel+Exercise` 订阅 `.exercisesDidChange` / `.exerciseDoneDidChange` 都属于它）；没有测试 target（§四.1）。

---

### A. 没用的代码

1. **`bottomInset` 三处都是死代码**（底部浮动标签栏 2026-11-28 删除后恒为 0，注释自己也写了「恒为 0」）
   - `ExerciseTabView.swift:18-25`（`var bottomInset` + `didSet` 转给两个子视图）
   - `ExercisePracticeView.swift:828-829`（`var bottomInset`），以及 `layout()` 里用到它的 `:855`（`bounds.height - bottomInset`）
   - `ExerciseListView.swift:83-90`（`var bottomInset`，改 `contentInsets` / `scrollerInsets`）
   - 证据：`grep -rn 'bottomInset' Sources/` —— 本区只有上面这些定义与相互转发；唯一的宿主 `ReaderPaneController` 只设 `ex.topInset = si.top`（`Sources/Reader/Pane/ReaderPaneController.swift:633-636`），从不给 `exView` 设 `bottomInset`。没有 `#selector` / KVC / 字符串访问。
   - 同样的死属性还在 `Window/Schedule/ScheduleTabView.swift:20`、`Window/Web/WebDocView.swift:21`（不在本分区，交给对应部分）。
   - 改法：三处连同注释一起删掉。

2. **选择题也挂着作答区的遗留分支**（2026-11-10 选择题能手写、2026-11-14 手写拿掉后没收干净）
   - `ExercisePracticeView.swift:316` `freeView.isHidden = false`（无条件），导致 `:930` `if !freeView.isHidden` 永远为真；选择题时作答区高 0 但仍多加 `y += h + 4`（`:933`）。
   - `ExercisePracticeView.swift:253` 选择题也调 `freeView.begin(e, draft:)`（注释「选择题也有：只是手写演算那一块」已不成立）。
   - `ExercisePracticeView.swift:629` `freeEdited()` 里 `if e.kind.isChoice { return }`：选择题的作答区没有输入框，`onEdit` 根本不会来。
   - 证据：`ExerciseFreeAnswerView.refreshControls()`（`ExerciseFreeAnswerView.swift:181-189`）在 `kind.isChoice` 时把输入框藏掉、`makeBlanks(0)`，选择题不会产生任何可编辑控件。
   - 改法：`freeView.isHidden = e.kind.isChoice`，选择题不调 `begin`，删掉 `:629` 那个分支。

3. **过时的本地化键**（手写小画板与旧笔记按钮拿掉后留下的）
   - `"Handwriting"`、`"More Space"`、`"Add a Note"`、`"Edit Note"`、`"Handwritten answer"`：`Sources/en.lproj/Localizable.strings:1025/1026/1072/1073/1051` 与 `zh-Hans` 同名行（如 `zh-Hans.lproj/Localizable.strings:1027/1074/1075`）。
   - 证据：对每个键 `grep -rn --include='*.swift' -F '"<键>"' Sources` —— `"Handwriting"` / `"More Space"` / `"Add a Note"` / `"Edit Note"` 零命中；`"Handwritten answer"` 只在 `MCP/MCPTools+Exercises.swift:849` 作为发给 Agent 的英文原文出现（没有经 `L()`），所以表里那一条也没人查。
   - 改法：两份 `.strings` 里删掉这 5 条。（同一段里 `Insert Row Above` 等表格菜单的键也没有 Swift 引用，但很可能由引擎包经 `MarkdownLook.installStrings` 取用，属 Markdown 分区，未核实。）

4. **`ExerciseOptionRow.height(forWidth w:)` 的参数没用**：`ExercisePracticeView.swift:1069-1071` 函数体完全不看 `w`，只读 `body.intrinsicContentSize`。这不只是多余参数，见 D.6。

（本区没有发现整类 / 整个文件没人用的情况：`ExerciseDeck` 的 `selectedIds`、`owner`、`asPad`、`forgetAnswers`、`sessionSummary`、`lastWrongCount`、`offersUnansweredFilter`、`submit(_ chosen: Set<String>…)` 重载、`ExercisePracticeView.kindName` / `pickRegion` / `reference` / `restart` 都逐个 grep 过，有调用方。）

---

### B. 重复代码

1. **紧凑型 Markdown 编辑框的装配写了两遍**（高把握）
   - `ExerciseNoteView.swift:44-63` 与 `Window/Sheets/NoteSheets.swift:26-48`（`MarkdownEditorHost`）：同样的 `MDEngine(dark:baseSize:)` → `setPage(top: 8, left: 8, bottom: 8, right: 8, maxWidth: 0)` → `applyCompact` → `applySystem(… background: .textBackgroundColor)` → `track` → `customBlocks` → `onAppearanceChange` 闭包 → `makeScrollView()` → `borderType = .bezelBorder`，逐行一致。
   - 该在：`Sources/Markdown/MarkdownLook.swift`（或 `MarkdownNoteEditor.swift`）一个工厂函数，例如 `MarkdownNoteEditor.makeCompact(fontSize:placeholder:) -> (MarkdownEditorView, NSScrollView)`，两处只补各自差异（批注框多了 wiki / 图片 / `[[` 补全）。

2. **「停手 0.8 秒存 + 离开窗口存 + 退出前存」自动保存写了两遍**（中把握）
   - `ExerciseNoteView.swift:40-41, 82-85, 120-145`（`DispatchWorkItem` 防抖 + `willTerminateNotification` + `viewWillMove(toWindow:)`）与 `Window/Markdown/MarkdownDocView.swift:164-168` 起的同一套（它的防抖在 `box` 上）。
   - 该在：一个小的 `AutosaveScheduler`（`schedule()` / `flush()`，内部管防抖与退出通知），两处只给「存什么」的闭包。

3. **原题图的「切片 → `ExerciseImageSource`」写了两遍**（中把握）
   - `ExerciseOriginal.swift:35-43`（`source(for:)`）与 `App/AppModel+Exercise.swift:194-198`（平板 `pushExerciseDeck` 里同样 `originalSlices(pageCount:)` → `ExerciseSlice(page:region:align:)`），注释自己写着「同 Mac 本机 `ExerciseOriginal.source`」。差别只是平板那边按书缓存了 `openTarget` / 对齐表。
   - 该在：`ExerciseImageSource` 上一个 `static func make(_ e: Exercise, path: String, pageCount: Int, align: ScanAlignTable?)`（`App/AppModel+Exercise.swift:19` 附近），两处各自负责查文件，再调它。

4. **归一化框 `[Double]` ↔ `CGRect` 换算写了三遍**
   - `ExerciseRegionPicker.swift:88`（`func rect(_ r: [Double])`）、`:232`（`func arr(_ r: CGRect)`）、`ExerciseOriginal.swift:113-116`（`r[0] * disp.width …`）。
   - 该在：`App/Exercise.swift:299` 的 `enum ExerciseRegion` 上加 `rect(_:) -> CGRect?` / `array(_:) -> [Double]`（它已经有 `valid(_:)`），顺便让校验与换算是同一份。

5. **题号 / 第几空的显示写了五六遍**
   - `ExercisePracticeView.swift:281-282`（`Blank %@` / `No. %@`）、`:660`、`ExerciseCopy.swift:58-59`、`ExerciseScratchPane.swift:38`、`ExerciseTabView.swift:336`（空题号退回序号）、`Agent/AgentMention+Workspace.swift:171`。
   - 该在：一个显示用扩展（例如新文件 `App/Exercise+Display.swift` 的 `Exercise.label`），各处调用。

6. **题型叫法两张表**
   - 长名 `ExercisePracticeView.swift:525-540`（`kindName`，「Single choice」…，另被 `ExerciseCopy.swift:60` 与 `Agent/AgentMention+Workspace.swift:171` 调用）；短名 `ExerciseListView.swift:133-143`（「Single」「Reading」…）。同一个映射两份，改题型要改两处（安卓再一份）。
   - 该在：同上 `Exercise+Display.swift`：`ExerciseKind.displayName(short:)` + 文章类型覆盖。注意 `Agent/` 现在依赖一个视图类的静态方法，这也是层次问题（见 D.4）。

7. **页码范围显示写了两遍**：`ExercisePracticeView.swift:284-287`（`Pages %d–%d` / `Page %d`）与 `ExerciseListView.swift:131-132`（`5–6` / `5`），都基于 `firstPage` / `lastPage`。→ 同上一处显示扩展。

8. **`FlippedDocView` 是第三份「翻转坐标的空视图」**：`ExercisePracticeView.swift:1014-1017` 与 `Reader/ReaderBubbleViews.swift:58`（`FlippedView`，本区 `ExerciseRegionPicker.swift:70` 已经在用它）、`Window/QuickOpen/QuickOpenController.swift:124`（嵌套的 `FlippedView`）完全一样。→ 删掉 `FlippedDocView`，改用 `FlippedView`，并把 `FlippedView` 挪到 `Sources/Support/` 一类公共位置。

9. **文件内的重复**
   - `ExerciseListView.swift`：`targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0] : nil }`（`:285, 292, 360, 377, 388, 399`）及取 id 的同款（`:336, 341, 409, 415`）共 10 次 → 一个 `private func targetItems() -> [Exercise]`。
   - `ExerciseTabView.swift`：`practice.show(); list.reload(); syncHeader()` 三连（`:142-145, 155-157, 168-170, 222-224, 240-242, 262-264`）→ 一个 `refreshAll()`；根因见 D.1。`:151-159` 与 `:163-172` 两个 `ExerciseDeck.changed` 订阅几乎一样，可并成一个。
   - `ExercisePracticeView.swift:666-671` 与 `:697-699`：「%@ is not available.」提示框各写一遍。
   - `ExerciseDeck.swift:145-148` 与 `:157-160`：「记下当前 id → `resnapshot()` → 按 id 找回位置 → `notify`」各写一遍 → `resnapshotKeepingCurrent()`。

10. **作答统计的手工累加与库里的汇总口径各一份**（中把握）：`ExerciseDeck.swift:256-265` 交卷后手工改 `attempts` / `correct` / `wrong` / `ungraded` / `lastCorrect` / `lastAnswer` / `lastAt` / `lastId` / `lastPracticedCorrect` / `lastJudgedBy`，与 `Store/LibraryStore.swift:1859` 起的 SQL 汇总是同一套规则的两份实现；而同文件的 `judge`（`:278`）又改成整表重读。`ExerciseAttemptStats` 加字段时这里会悄悄漏掉。→ 交卷后按这一道题重读统计（给 `WorkspaceManager` 加 `exerciseAttemptStats(ids:)`），删掉手工累加。

11. **参考答案的拼写（低把握）**：`ExerciseFreeAnswerView.swift:138-153`（给用户看的 Markdown）与 `MCP/MCPFacade+Exercises.swift:652-664`（给 Agent 的文本）都遍历 `acceptedForms(blank:)` 拼「主写法 + 另外认可的」。输出格式不同，可共用一个返回 `[(primary, alternates)]` 的函数，各自只管排版。

---

### C. 过长的文件 / 函数

阈值：文件 > 800 行、函数 > 80 行（用脚本按大括号配对量的）。

1. **`ExercisePracticeView.swift` 1102 行**（本区唯一超 800 的文件）。函数级拆分：

   | 行 | 内容 | 行数 |
   |---|---|---|
   | 25-104 | 属性（40 多个子视图） | 80 |
   | 106-194 | `init` | **89** |
   | 222-272 | `show` / `rebuildOptions` | 51 |
   | 275-395 | `refreshState` | **121** |
   | 397-506 | 文章 / 高亮 / 复制 / 空号跳转 | 110 |
   | 508-571 | 结果文字、题型名、时间格式（全是静态纯函数） | 64 |
   | 573-591 | 原题图 | 19 |
   | 593-763 | 操作（交卷、判、让 Agent 批改、设原题区域、引用、重做、星标、标签…） | 171 |
   | 765-820 | 答对自动下一题 + 键盘 | 56 |
   | 822-1011 | 排版（`layoutPassage` + `layout`） | 190，其中 `layout` 850-1011 **162** |
   | 1014-1017 | `FlippedDocView` | 4 |
   | 1019-1102 | `ExerciseOptionRow` | 84 |

   拆分建议（按职责）：
   - `ExerciseOptionRow.swift`：`ExerciseOptionRow`（1019-1102）单独一个文件；`FlippedDocView` 删掉改用 `FlippedView`（B.8）。
   - `ExercisePracticeText.swift`（或并入 B.5 的 `Exercise+Display.swift`）：`resultText`、`freeResultText`、`kindName`、`tagsTitle`、顶行 `meta` 的拼法、`markNote` 那句——全是输入 → 文字的纯函数，挪出来就能测（F.3）。
   - `ExercisePracticeView+Passage.swift`：`refreshPassage` / `refreshHighlights` / `markMenu` / `highlightMenu` / `goBlank` / 复制菜单（397-506）。
   - `ExercisePracticeView+Layout.swift`：`layout` 拆成 `placeTopRow` / `placeQuestion`（题干、原题图、选项、作答区）/ `placeResult`（结果、判对错按钮、评语、提示）/ `placeExplanationAndNote` / `placeNavBar`，每段 20~40 行；`layoutPassage` 同文件。
   - `refreshState` 拆成 `refreshHeader`（顶行 + 五个按钮）、`refreshOptions`、`refreshResult`（结果行、历史、书上作答、Agent 答案提示）、`refreshJudgeButtons`、`refreshExplanationAndNote`。
   - `init` 把按钮配置挪成一张「按钮 → 图标 / 标题 / 动作」表，或拆 `setupHeaderButtons()` / `setupResultArea()` / `setupPassage()`。
   - 「让 Agent 批改」的提示词拼装（`askAgent` 653-672）挪到 `Agent/` 侧（同 `AgentMention.exercise` 那一类），视图里只调一个函数；`pickRegion` / `reference` 这两个「列表也走这里」的静态函数挪到一个 `ExerciseActions` 枚举，别挂在练习页上让列表去调。

2. **`ExerciseTabView.swift:60-173` `init` 114 行**：前 50 行配控件、后 50 行接三条订阅。→ `setupHeader()` + `bindDeck()`；订阅那半在 D.1 改完后会短很多。

3. **`ExerciseRegionPicker.swift:122-216` `ExerciseRegionSheet.show(on:)` 95 行**：算页面尺寸、配画布、配滚动区（缩放）、顶行（页数下拉 + 缩放按钮）、建 `NSAlert` 全在一起。→ `measurePage(in:)`、`configureCanvases()`、`configureScroll()`、`makeTopRow() -> (NSView, CGFloat)`、`makeAlert(accessory:)`。（文件 543 行不超标；另见 F.4，把框的数据换算挪出去后视图会更短。）

4. 接近阈值、暂不必拆：`ExerciseListView.swift:113-178` `tableView(_:viewFor:row:)` 66 行（`.mine` 那一列的文字挪进可测的纯函数后会降到 40 行左右，见 F.5）；`ExerciseChapterPicker.swift:16-76` 61 行。

---

### D. 补丁式写法 / 层次不对

1. **`ExerciseDeck.changed` 是全局广播、订阅方按 `deck ===` 认领，外加一个「当前是谁在改」的状态开关**（把握：中高）
   - `ExerciseDeck.swift:24` `static let changed = PassthroughSubject<(deck:, origin:, change:)>`；`:25-32` 可变的 `origin` + `asPad { }`；`:120-121` `present` 里临时把 `origin` 改成 `.agent`、`defer` 改回。
   - 订阅方：`ExerciseTabView.swift:151-172` 两个 `.filter { $0.origin == … && $0.deck === self?.deck }`；`App/AppModel+Exercise.swift:44-47` 全收。
   - 后果：① 每个开着的标签都收到所有 deck 的事件再自己挑；② Mac 本机的改动「标签视图自己已经画过了」（`:23` 注释），所以每个按钮动作后都手动 `practice.show(); list.reload(); syncHeader()`（B.9 的六处三连），刷新有两条路；③ `present` 一次会连发好几次：`setTagFilter`（`:148`）、`setFilter`（`:160`）、`index` 的 `didSet`（`:57`）各发一次，`defer` 再发一次。
   - 更好的做法：每个 `ExerciseDeck` 自己一个发布者（实例属性），`origin` 作为改动方法的显式参数（`submit(…, by: .pad)`）而不是共享的可变开关；一次操作只发一次（改动收拢在一个 `mutate(by:) { }` 里，结束时发）。标签视图只订阅自己那份、**不分来源一律重画**，按钮动作里不再手动刷新。

2. **谁来刷新 deck 分散在几处，取实例的函数还带副作用**（把握：中）
   - `ExerciseTabView.swift:137-147` 视图收到 `$exerciseRevision` 后替 deck `reload()`（同一组题开在两个标签里时会 reload 两遍）；平板开着、Mac 没开标签时又要靠 `AppModel+Exercise` 那边刷；`ExerciseDeck.shared(…, reload: Bool = true)`（`ExerciseDeck.swift:87-97`）默认「取的时候顺手刷一遍」，`App/AppModel+Exercise.swift:244` 专门靠这个副作用。
   - 更好的做法：快照归 deck 管，就由 deck 自己订阅所属工作区的习题变化（节流也放在它那里），刷完经 D.1 的发布者通知；`shared` 只取不刷。这也让 `.throttle(300ms)`（`ExerciseTabView.swift:139`）有了唯一的落点。

3. **清除做题记录后要调用方手动让内存里的 deck「忘掉」**（把握：中高）
   - `ExerciseRecordClear.swift:34` 与 `MCP/MCPFacade+Exercises.swift:584` 在 `clearExerciseAttempts` 之后各自调 `ExerciseDeck.forgetAnswers(ids:workspace:)`（`ExerciseDeck.swift:302-314`）。以后再加一个清记录的入口，忘了调就会显示已删的作答。
   - 更好的做法：deck 在 `reload` 时自己对账——`refreshRoundVerdicts`（`:211-220`）已经按 `attemptId` 回库查这一轮的作答，查不到的那条就说明被清了，当场去掉（连同 `drafts` / `redoing`）。这样 `forgetAnswers` 可以删掉，两个调用点也不用管。

4. **模型和渲染服务放在 `Window/` 下，被 `App/`、`MCP/`、`Agent/` 反向依赖**（把握：高）
   - `ExerciseDeck`（纯 Foundation + Combine，无 AppKit）被 `App/AppModel+Exercise.swift:101/147/244/255/346`、`Agent/AgentPanelModel.swift:134`、`MCP/MCPFacade+Exercises.swift:246/584` 用。
   - `ExerciseOriginal`（出图服务）被 `App/AppModel.swift:339`、`MCP/MCPTools+Exercises.swift:814`、`MCP/MCPFacade+Exercises.swift:400`、`Window/Sidebar/SidebarViewController.swift:1349` 用。
   - `ExercisePracticeView.kindName` 被 `Agent/AgentMention+Workspace.swift:171` 用。
   - 更好的做法：`ExerciseDeck.swift` 挪到 `Sources/App/`；`ExerciseOriginal.swift` 挪到 `Sources/App/`（与 `ExerciseScratch.swift` 同级）；`kindName` 挪进 B.6 的显示扩展。只是挪文件、不改逻辑（xcodegen 重新生成即可）。挪完 `ExerciseDeck` 也更容易单测（F.1）。

5. **`syncTagPopup` 拿 `NSPopUpButton.identifier` 当缓存键用**（把握：高）：`ExerciseTabView.swift:203-206` 把「当前标签 + 全部标签名」拼成串塞进 `tagPopup.identifier` 来判断要不要重建菜单。`identifier` 是给界面恢复 / 辅助功能用的。→ 一个 `private var tagMenuKey: String`。

6. **题干 / 选项 / 解析的高度靠「先按旧宽量、报回新高度再整列重排」收敛**（把握：中）
   - `ExercisePracticeView.swift:907, 966, 977, 1070`：排版时先读 `stemView` / `explanationView` / `feedbackView` / 选项正文的 `intrinsicContentSize.height`，再给它们设宽；而 `AgentMarkdownView` 的高度取决于它**当前**的宽，所以第一次排用的是旧宽，要等它排完回调 `onHeightChange` → `needsLayout` 再来一遍（`AgentMarkdownView` 里还有按宽度变化的防抖计时器，是给流式对话用的）。文件头 `:6-7` 把这写成了设计。
   - 对照：同区的 `ExerciseNoteView.measureEditor(width:)`（`ExerciseNoteView.swift:165-168`）是按给定宽度当场量，一次就准。
   - 更好的做法：给只读正文视图加一个按宽度当场量高的接口（`height(forWidth:)`，内部 `engine.layout(width:)`，同 `ExerciseNoteView`），练习页、选项行、作答区都按「先量后摆」一次排定；静态正文不必走流式视图那套防抖。涉及 `Window/AI/AgentMarkdownView.swift`（AI 分区）。

7. **「答对自动下一题」用 UUID 令牌 + `asyncAfter` 自己实现可取消的定时**（把握：中低）：`ExercisePracticeView.swift:68, 784-795`，另在 `show` / `go` / `retry` / `restart` / 开关里各清一次令牌（`:242, 703, 712, 760, 778`）。同区 `ExerciseNoteView` 用的是 `DispatchWorkItem.cancel()`（`ExerciseNoteView.swift:130-135`）。→ 统一成一个 `DispatchWorkItem`（或 `Timer`）属性，换题时 `cancel()`；到点时的复核条件保留。

8. **装上窗口后「下一拍再抢焦点」**（把握：低）：`ExercisePracticeView.swift:211` `viewDidMoveToWindow` 里 `DispatchQueue.main.async { takeFocus() }`。切标签已有统一入口（`ReaderWindowController.tabWillShow(after:)`，见 `STRUCTURE.md`「切标签只有一条路」），焦点应在那里交给标签内容，而不是靠视图装上后延一拍。需要先确认 `tabWillShow` 时视图是否已在窗口里。

9. **原题图的「要不要重渲」自己拼了一个键**（把握：中）：`ExercisePracticeView.swift:579` 用 `"\(e.id)|\(documentId)|\(page)|\(region)|\(nextRegions)|\(skipPages)"` 判断，而 `ExerciseOriginal` 已有 `ExerciseImageSource.cacheKey`（`App/AppModel+Exercise.swift:24-28`）。两份键口径不同（一个带 `skipPages`、一个按切片算），以后改一边忘另一边。→ 练习页直接用 `ExerciseOriginal.source(for:)?.cacheKey`（同时修 G.1）。

10. **藏着的页也照样刷新**（把握：中低）：`ExerciseTabView.swift:142-145` 等处在列表模式下也调 `practice.show()`（会让引擎重排题干 / 选项），练习模式下也 `list.reload()`。→ 只刷当前显示的那一页，切换时（`applyMode`）再补，和 `AgentChatNSView` 「藏着不排、露出来再排」同一规矩。D.1 改完后自然收拢。

---

### E. 注释 / 文档与代码不符

1. `ExercisePracticeView.swift:9`：「选项那一块换成 `ExerciseFreeAnswerView`（输入框 + 手写小画板）」——手写小画板 2026-11-14 已拿掉（`ExerciseFreeAnswerView.swift:6-7` 自己写了）。
2. `ExercisePracticeView.swift:12-14`：「底下浮着标签栏时摆在它上面（`bottomInset`，同日用户截图：胶囊压在这一条上）」——浮动标签栏 2026-11-28 已删，`bottomInset` 是死代码（A.1）。
3. `ExercisePracticeView.swift:253`「选择题也有：只是手写演算那一块」、`:317`「演算写在下面这道题的草稿纸上」——选择题已没有手写；草稿纸是顶栏开关打开、**盖满整块练习区**（`ExerciseTabView.swift:319`），不在「下面」。
4. `ExerciseFreeAnswerView.swift:6`：「每道题有自己的草稿纸，在练习页下半部分」——同上，是盖满练习区（`EXERCISE-PLAN.md` 现状摘要与 `records/EXERCISE-PLAN.md §29` 都写「盖满」，上下分栏方案当天被否）。
5. `ExerciseDeck.swift:230`：「练习页据它取演算的手写（选择题也能带手写，2026-11-10）」——手写作答已拿掉；选择题的 `attemptId` 现在只用于取 Agent 评语（`ExercisePracticeView.swift:318`）。
6. `ExerciseTabView.swift:4-5` 文件头列的顶栏控件缺「按标签筛」下拉和「草稿纸」开关；`:296` 排版注释「往左依次排：只看没做过、重做上次做错的、全部重做」也缺这两个（实际顺序见 `:299`）。
7. `ExerciseListView.swift:3-4` 文件头的右键清单只列了一半，缺：设置章节、设置原题区域、编辑 / 添加 / 移除标签、移到分组、解除与 PDF 的关联、清除做题记录、复制题目。
8. `docs/EXERCISE-PLAN.md:286-287`（§4.2）：「窗格把让位高度（`tabBarInset + scrollerLift`，同笔架）经 `ExerciseTabView.bottomInset` 交给练习页与列表」——`grep -rn 'tabBarInset\|scrollerLift' Sources/` 零命中，底部标签栏已删。应改成一句「2026-11-28 起标签 = 系统窗口标签，底部不再让位」。
9. `docs/EXERCISE-PLAN.md:741`（§32.3）：高亮实现写「`AgentTextBlockView.setBackgrounds`」——`grep -rn 'AgentTextBlockView\|setBackgrounds' Sources` 零命中（2026-12-02 换引擎后没了）；现在是 `AgentMarkdownView.highlights` → `canvas.setHighlights`（`Window/AI/AgentMarkdownView.swift:128, 282`）。
10. `docs/EXERCISE-PLAN.md §12.1`：①「离屏测试 `spike/exercise-note-test.swift`（24 项）」，而 `docs/agents/STRUCTURE.md` 习题条写「（26 项）」——两份文档互相矛盾，需跑一遍定数；②「英文键用 `Add a Note` / `Edit Note` / `My Note`」——前两个已不用（A.3），练习页标题现在是 `L("Notes")`（`ExerciseNoteView.swift:29`）。
11. `docs/agents/STRUCTURE.md` 习题条：「标签顶上的『只看没做过』`ExerciseFilter`（只剩这一个开关，错题本那一支没有…）」——同一条后文又写了「重做上次做错的」开关（`ExerciseFilter.lastWrong`），顶栏还有标签筛选；「只剩这一个开关」与现状和同段后文都不符。
12. `docs/agents/STRUCTURE.md` 习题条里的测试项数（`exercise-test.swift` 280 项、`exercise-free-answer-test.swift` 48 项）在本机无法跑，`grep -c 'check('` 分别是 467 / 33 行（含循环，不能直接对比）——把握低，建议整套跑一遍后统一更正（与 `CLEANUP-NOTES.md §四.2` 同一件事）。
13. `docs/agents/STRUCTURE.md` 第 32 行 `Sources/Window/` 总述列了 `AI/`、`Floating/`、`QuickOpen/`、`Panels/`、`Sheets/`、`Schedule/`，没提 `Exercise/`（习题条单独写了，但目录总述漏了；`Markdown/`、`Web/`、`Image/` 同样，属其它分区）。
14. 已知、不重复报：`EXERCISE-PLAN.md §11.2 / §11.7` 提到的 `ExerciseInkPad` 已在该文「核对发现」里列出。

---

### F. 可测性

现有覆盖：`spike/exercise-test.swift`（`App/Exercise.swift` 的纯逻辑，含 `resumeIndex`、`lastResultWrong`、`ExerciseMark`、`blankKey`、`ExerciseRegion` 校验）、`spike/exercise-free-answer-test.swift`（离屏驱动 `ExerciseFreeAnswerView`，含 `referenceMarkdown`）、`spike/exercise-note-test.swift`（离屏驱动 `ExerciseNoteView`）。本区其余逻辑没有测试（`grep -n 'ExerciseDeck\|ExerciseCopy\|ExercisePracticeView\|ExerciseRegionCanvas\|ExerciseOriginal' spike/*.swift` 只命中注释和桩）。

1. **`ExerciseDeck` 完全没有 Mac 端测试**（价值最高）。`spike/exercise-free-answer-test.swift:2` 明说它「那个文件牵出整个工作区」只能做桩；安卓的同款 `LocalExerciseDeck` 反而有测试（`android/app/src/test/java/com/xvan/unireader/local/exercise/ExerciseTest.kt:487` 起）。
   - 做法：deck 只用到 `WorkspaceManager` 的七八个方法（`exerciseAttemptStats`、`exercises(in:)`、`exercise(id:)`、`exerciseAttempts(ids:)`、`recordExerciseAttempt`、`judgeExerciseAttempt`、`setExercise*`），抽成一个协议，测试给假实现；配合 D.4 挪到 `App/`。
   - 该断言：`reload()` 时出了范围的题这一轮还在、`dropOutOfScope` 时去掉、真删的去掉、新进范围的接在末尾、当前题按 id 跟住；`setFilter(.lastWrong)` 清掉这一轮答案并回到第 0 题；`answer(for:)` 在 `redoing` / `lastWrong` 下不显示以前那次、选择题书上作答取 `markedId`；`submit` 空作答不收、`id` 不在组里不收；`present` 目标被筛掉时清筛选、不在范围返回 `false`；`forgetAnswers`（或 D.3 改后的对账）后不再显示已清的作答；一次 `present` 只发一次变化（D.1 改后）。
2. **`ExerciseCopy.text`**（`ExerciseCopy.swift:28-71`，只依赖 `L()`）：同一篇文章只在第一道前写一次、`{{21}}` 写成 `(21)`、题与题之间是前后带空行的 `---`、**不含答案和解析**、非选择题不列选项、结尾一个换行。
3. **练习页的文字拼法**（`ExercisePracticeView.swift:509-562` 的 `resultText` / `freeResultText`，`:525-540` `kindName`，`:726-729` `tagsTitle`，以及 `:280-291` 顶行 `meta`、`:365-376` 书上作答那句）：都是静态或可改成静态的纯函数。断言 `earlier × correct` 九种组合各自的句子、`judgedBy` 自己 / Agent / 程序的说法、标签超过两枚写「+N」、跨页写「Pages 5–6」、完形填空写「Blank 21」不写题号。按 C.1 挪出去即可测。
4. **原题区域表的数据换算**（`ExerciseRegionPicker.swift:81-120` 的 `init` 与 `:226-247` 的 `finish` / `canSave`、`:261-278` 新页默认框）：现在夹在 `NSObject` + 视图里。抽成 `ExerciseRegionDraft`（`boxes` / `skipped` / `shown` ↔ `region` / `next` / `skip`）。断言：`region == nil` 时忽略 `next` 与 `skip`；`skip` 只收 `< shown` 的页；没框过的跳过页存整页占位 `[0,0,1,1]`；只选一页时「不显示」不算；至少留一页显示；新接上的页默认框与上一页左右对齐、页顶 0.03、高 0.3。
5. **框的拖动 / 方向键几何**（`ExerciseRegionPicker.swift:463-541` 的 `mouseDragged` / `keyDown` / `mouseUp`）：抽成纯函数（输入：旧框、拖动类型、归一化点 / 方向与倍率；输出新框）。断言：挪动夹在 [0,1] 内、改大小越过对边时翻转正确、⌥ 方向键改右 / 下边且最小 0.01、宽或高 < 0.01 时退回按下前的框。`resetCursorRects` 的「矩形必须有限且非空」（`:445-451`，曾经崩溃）也值得一个断言。
6. **列表「我的答案」那一列**（`ExerciseListView.swift:144-159`）与「页」列（`:128-132`）：抽成 `(Exercise, Answer?) -> (text, toolTip)`。断言：只手写的显示「Handwritten」、填空 / 主观题未判标「not marked」、对错后缀、来源提示（书上 / 上次 / 这一轮）。
7. **标签下拉的项**（`ExerciseTabView.swift:196-217`）：「当前筛选的标签不在列表里也要列出来、不分大小写比较、选中项下标 = i + 2」可以抽成纯函数测。
8. **`ExerciseOriginal.renderCG` / `stack`**（`ExerciseOriginal.swift:105-154`）：可以用程序生成的两页 PDF 测——框与页面求交、首段渲不出返回 nil、后段缺页只少那段、几段同一倍率、拼图高度 = 各段 + 8 像素间隔。
9. **`ExerciseChapterPicker` 手填拆分**（`ExerciseChapterPicker.swift:70-71`，按 `›` / `>` 切再 `ExerciseChapter.clean`）：`clean` 已有 1 处测试，拆分本身没有。

---

### G. 顺手发现的正确性问题

1. **开关「扫描页对齐」后，练习页的原题图可能还是旧的**（把握：中）：`ExerciseOriginal.image` 的缓存键是 `path#cacheKey#pixelWidth`（`ExerciseOriginal.swift:46`），`ExerciseImageSource.cacheKey` 刻意不含对齐参数（`App/AppModel+Exercise.swift:23` 注释「对齐参数变了页图本来就跟着换，这里不管」），练习页自己的 `originalFor`（`ExercisePracticeView.swift:579`）也不含。对齐变了路径和框都没变 → `NSCache` 命中旧图。注释的前提只对阅读区的页图缓存（按 `displayKey`）成立，对这份缓存不成立。→ 键里加上各段 `align` 的签名（或用 `DocSession.displayKey` 同口径）。
2. **`ExerciseDeck.decks` 只增不减**（`ExerciseDeck.swift:81, 87-97`）：关掉的工作区留下的 deck 一直在（`workspace` 弱引用变 nil，但对象和题目快照都在）；键用 `workspace.folder?.path`，工作区改名后旧键的那份也留着。→ 工作区关闭时清掉属于它的 deck（`WorkspaceRegistry` 关工作区那一步）。
3. **删题失败的提示**（`ExerciseListView.swift:425-428`）：`if !ws.trashExercises(ids:), let msg = ws.lastError`——`lastError` 为 nil 时失败被静默吞掉；而且明明有窗口却用 `runModal()` 弹应用级模态框（同文件别处都用 `beginSheetModal`）。
4. **每次刷新状态都同步查一次库**（`ExercisePracticeView.swift:318`，`workspace?.exerciseAttempt(id:)`）：点一个选项、翻一题都在主线程读一次库，只为取 Agent 评语。量小，但可以随 `answer` 一起在 deck 里带上 `feedback`（`refreshRoundVerdicts` 已经按 id 读了作答行）。
5. **在排版过程中让父视图再排一次**（`ExerciseTabView.swift:312`）：`layout()` 里 `scratch.frame` 一变就 `onScratchLayout()`，窗格那边设 `view.needsLayout = true`（`ReaderPaneController.swift` 中 `v.onScratchLayout` 的闭包）。窗格本来就在自己的 `layout` 里摆 `exView` 再摆笔架（`ReaderPaneController.swift:653-655`），可以在摆完 `exView` 后 `ex.layoutSubtreeIfNeeded()` 再读 `scratchFrame`，去掉这条回调（把握：低，需确认笔架摆位的时机）。
6. **题目卡片带投影**（`ExerciseScratchPane.swift:100-106`，`NSShadow` 模糊 8）：用户规则「自绘图形一律扁平，禁投影」（记忆 `ux-take-user-literally`）。这里是浮在内容上的材质卡片（`Window/Floating/FloatingCardView.swift:44` 同款），不一定算「自绘图形」，需用户确认是否保留（把握：低）。

---

### 条目统计

A 4 · B 11 · C 4 · D 10 · E 14（含 1 条已知不重复报）· F 9 · G 6

---

## 第三部分：`Sheets/`、`Schedule/`、`Floating/`（17 个文件，约 5870 行）

范围：`Sources/Window/Sheets/`（9 个文件）、`Sources/Window/Schedule/`（4 个）、`Sources/Window/Floating/`（4 个），共约 5870 行。
在 Linux 实例里只做了读代码和 grep，没有编译；凡是「删掉 / 改掉后能编过」的判断都要在 Mac 上编一次确认。
`docs/CLEANUP-NOTES.md` 已记的条目只引用、不重报（相关的是 二.1 侧栏整棵重建、二.2 两套变化通知）。

---

### A. 没人用的代码

| # | 位置 | 内容 | 证据 |
|---|---|---|---|
| A1 | `Sources/Window/Schedule/ScheduleTabView.swift:19-20`（读在 `:404`） | `bottomInset` 属性。注释自己写着「2026-11-28 起……窗格不再设、恒为 0」。 | `grep -rn --include=*.swift -F 'bottomInset' Sources \| grep -i schedul` → 只有定义 `:20` 和读取 `:404`。宿主 `Sources/Reader/Pane/ReaderPaneController.swift:637-640` 只设 `topInset`。删掉属性，`layout()` 里 `bottom` 直接取 `b.height`。 |
| A2 | `Sources/Window/Sheets/TrashSheet.swift:9`（调用 `:170`）、`Sources/Window/Sheets/BackupsSheet.swift:7`（调用 `:178`） | `onDismiss` 回调。两处都只在「完成」按钮里调用，但从来没人给它赋值。 | `grep -rn --include=*.swift -E '\.onDismiss\|onDismiss =' Sources` → 只有 `SidebarViewController.swift:2021`（建镜像）和 `:2043`（同步预览）在赋值；`presentTrash` / `presentBackups`（`SidebarViewController.swift:2030-2038`）没有赋值。删掉属性和两处调用即可。 |
| A3 | `Sources/Window/Sheets/NoteSheets.swift:180`（读在 `:284`） | `NoteEditorController.Config.saveTitle`：唯一的调用方从不传，永远是默认的「Save」。同类还有：`Config.documentId` 的默认值 `"note-draft"`（`:173`）、`Config.wiki` / `Config.workspace` 可为空（`:174-177`，注释说「不给就是老行为」）、`MarkdownEditorHost.init` 的 `wiki: nil, workspace: nil` 默认值（`:25-26`）、`ImageNoteEditorController.init` 同样的默认值（`:569`）——调用方全都会传，`nil` 分支永远走不到。 | `grep -rn --include=*.swift -F 'saveTitle' Sources` → 只有 `:180` 定义和 `:284` 读取；唯一调用方 `Sources/Reader/ReaderView+Actions.swift:28-37` 没传 `saveTitle`，`documentId` / `wiki` / `workspace` 都传了实际值。`grep -rn --include=*.swift 'MarkdownEditorHost(' Sources` → 只有 `NoteSheets.swift:239`、`:601`，参数都来自上面已填好的配置。 |
| A4 | `Sources/Window/Sheets/NoteSheets.swift:4` | `import SwiftUI`：文件里没有任何 SwiftUI 符号。红线②规定 SwiftUI 只在 `Sources/Settings/` 里用；这一行本身没有违反红线（什么都没用），但属于遗留，也会让人误以为这里在用 SwiftUI。 | `grep -n -E '\b(Color\|NSHosting\|Binding\|@State\|@AppStorage\|some View\|View\b\|Text\(\|Font\.\|withAnimation\|Image\()' Sources/Window/Sheets/NoteSheets.swift` → 只命中 `:608`，那是一个叫 `view` 的局部变量。（同类：`Sources/Reader/ReaderBubbleViews.swift`、`Sources/Window/AuxWindows.swift` 也 import 了 SwiftUI，不在本范围。） |
| A5 | `Sources/Window/Schedule/ScheduleTabView.swift:9`、`:89` | `ScheduleTabView` 声明遵守 `NSTextFieldDelegate`，还设了 `addField.delegate = self`，但一个代理方法都没实现。 | `grep -n -E 'func control\|func textDid\|func textView\|func comboBox' Sources/Window/Schedule/ScheduleTabView.swift` → 无结果。 |
| A6 | 范围外，但只为浮窗服务：`Sources/App/JumpHistoryPanel.swift:71-75`、`Sources/App/RefWindowModel.swift:246-250` | `setSize(_:in:)` / `setOffset(_:in:)`：SwiftUI 版浮窗留下的，AppKit 版改用 `FloatingCardView` 本地量 + `onCommit` 后没人调。 | `grep -rn --include=*.swift -F 'setSize(' Sources` → 只有这两处定义；`setOffset(` 同样只有两处定义。 |

间接引用已排查：这几项都不是 `@objc` 动作，也没有 `#selector`、UserDefaults 键、通知名、MCP 工具名指向它们。
本范围内没有被注释掉的代码，也没有残留的调试输出（`print(` / `NSLog(` / `PadLog` / `Probe.` 都没有命中）。

---

### B. 重复代码

**B1 弹窗小工具写了两套，外加 13 份一样的 `inner`**（高）
- `SheetKit`（`NoteSheets.swift:88-158`）和所有弹窗的基类 `StackPanelController`（`Sources/Window/Panels/ToolbarPanels.swift:9-91`）重复：
  `SheetKit.headline` = `StackPanelController.headline`（`ToolbarPanels.swift:54`），`SheetKit.spacer` = `StackPanelController.spacer`（`:87`），`SheetKit.hrow(width:)` ≈ `StackPanelController.row`（`:77`）。
  同一个文件里两种都在用（例如 `TrashSheet.swift:69` 用 `spacer()`，`:75` 用 `SheetKit.spacer()`）。
- 「次要说明文字」有 4 个版本：`SheetKit.secondary`（`NoteSheets.swift:95`）、`MakeMirrorController.callout`（`MirrorSheetControllers.swift:159`）、`MirrorSyncController.callout`（`:337`）、`StackPanelController.caption`（`ToolbarPanels.swift:59`）。
- `private var inner: CGFloat { width - inset * 2 }` 抄了 13 份：`TrashSheet.swift:26`、`MirrorSheetControllers.swift:47`、`:335`、`ServerSheets.swift:26`、`:204`、`:335`、`AgentMemoriesSheet.swift:31`、`AgentContextsSheet.swift:34`、`NoteSheets.swift:206`、`:376`、`:478`、`:584`、`BackupsSheet.swift:28`。
- → 只留一处：`StackPanelController` 加 `innerWidth`、`secondary(_:)`、`confirm(...)`（见 B3）、`textCell(...)`（见 B2）、`tableScroll(...)`（见 B5）；`SheetKit` 只留基类给不了的（`displayControl` / `cancelButton` / `primaryButton` / `dot`），并挪到自己的文件 `Sheets/SheetKit.swift`（现在 7 个文件都在用它，却定义在 `NoteSheets.swift` 里）。

**B2 表格文字单元格的造法抄了 4 份**（高）：`TrashSheet.swift:224-241`、`BackupsSheet.swift:195-212`、`AgentContextsSheet.swift:245-260`、`AgentMemoriesSheet.swift:248-263`，逐行相同（`makeView` 取不到就新建 `NSTableCellView` + 截尾标签 + 三条约束）。→ 一个 `SheetKit.textCell(in:column:text:)`。

**B3「有窗口就以 sheet 弹提示，没有就 runModal」抄了约 10 处**（高）：`TrashSheet.swift:174-190`、`BackupsSheet.swift:140-150`、`:156-174`、`AgentContextsSheet.swift:200-217`、`:225-230`、`AgentMemoriesSheet.swift:205-220`、`:228-233`、`ScheduleTabView.swift:323-353`、`:371-373`、`TOCReviewSheets.swift:113-119`。确认框都是「标题 + 说明 + 红色主按钮 + 取消」。→ `NSAlert` 上加两个扩展（`confirmDestructive(in:message:info:button:_:)`、`report(in:_:)`），各处一行调用。

**B4 `AgentContextsSheet` 与 `AgentMemoriesSheet` 整体同构**（中）：两份约 270 行，结构一一对应——表格 + 下方编辑区 + `editingId` + `dirty` + `commitEdits` + `selectionShouldChange` 先存 + `selfWriting` + 观察通知后下一拍 `reload` + 删除进回收站确认 + `report`。差别只有字段（标题+摘要 / 正文）、「新建一条」与「带到对话」两个按钮。
→ 抽一个「列表 + 编辑一条」的基类（或泛型控制器 + 小协议：`load()`、`save(id:fields:)`、`trash(ids:)`、列定义），两张面板各剩几十行。

**B5 表格 + 滚动视图的搭法、「完成」按钮的搭法各抄多份**（中）：表格外包滚动视图 + 凹边框在 `TrashSheet.swift:45-49`、`BackupsSheet.swift:58-62`、`AgentContextsSheet.swift:55-59`、`AgentMemoriesSheet.swift:50-54`、`MirrorSheetControllers.swift:68-72`、`ServerSheets.swift:62-66`、`MirrorSheetControllers.swift:382-386`；
大号「完成」按钮（`.push` + `.large` + 靠右一行）在 `TrashSheet.swift:71-75`、`BackupsSheet.swift:75-79`、`AgentContextsSheet.swift:90-94`、`AgentMemoriesSheet.swift:82-86`。→ 归到 B1 的基类里。

**B6 `ServerSheets.swift` 两个控制器里同一段写了两遍**（中）：「本机还没连任何服务器 → 去设置」那一段（`:34-42` 与 `:212-220`）、多个账号时的下拉框（`:44-51` 与 `:224-229`）、取当前选中账号（`:83-86` 与 `:254-255`）、`openSettings`（`:142-145` 与 `:296-299`）。→ 一个小的账号选择视图（或基类方法）。

**B7 三张浮窗卡片的外壳逻辑各写一遍**（中）：
- `pin(_:in:)` 一模一样：`JumpHistoryCard.swift:132-141`、`SearchResultsCard.swift:150-159`。
- 淡入淡出显隐：`JumpHistoryCard.swift:163-189`、`SearchResultsCard.swift:187-213`、`RefCard.swift:146-158`，时长都是 0.16、完成回调里都再判一次「这时还该不该藏」。
- 标题条（图标 + 标题 + 弹性空白 + 几枚 `CardIconButton`）：`JumpHistoryCard.swift:48-68`、`SearchResultsCard.swift:85-104`；表格样式（plain、透明底、无选中样式、零间距）：`JumpHistoryCard.swift:73-89`、`SearchResultsCard.swift:109-127`；「当前这一行」铺强调色浅底：`JumpHistoryCard.swift:293-297`、`SearchResultsCard.swift:430`。
- 三张卡片对宿主是同一套接口（`card`、`layout(in:)`、`suppressed`、`bind(_:)`，见 `ReaderPaneController.swift:90-94`、`:520-537`），却没有共同的协议。
- → `FloatingCardView` 自带 `setVisible(_:animated:)`、`pinContent`、标题条构造；宿主按一个 `FloatingCardHost` 协议统一循环。

**B8 浮窗的摆位 / 尺寸 / 存盘有三份**（中，部分在范围外）：
- `clampSize` / `clampOffset` 在 `Sources/App/JumpHistoryPanel.swift:57-69` 与 `Sources/App/RefWindowModel.swift:231-244` 逐行相同（只差 `minSize`）。
- `SearchResultsCard` 没有自己的模型，在卡片里直接读写 UserDefaults（`SearchResultsCard.swift:12-17`、`:50-57`、`:224-230`），写法与 `JumpHistoryPanel.init` / `persistGeometry`（`JumpHistoryPanel.swift:32-39`、`:77-83`）相同，还借用了 `JumpHistoryPanel.minSize` / `clampSize` / `clampOffset`（`:53`、`:63-64`、`:219-221`）。
- 外壳样式（材质 + 圆角 + 0.5 描边 + 阴影 + 外观变化时重设描边色）在 `FloatingCardView.swift:44-58`、`:77-80` 与 `RefCard.swift:242-255`、`:271-274` 各一份。
- → 一个值类型 `FloatingCardGeometry`（键名前缀、最小 / 默认尺寸、`placed`、读 / 存、夹取）放在 `Sources/App/`，三张卡片共用；外壳样式收进 `FloatingCardView` 的一个静态方法。

**B9 备份频率、回收站保留期的选项各写两份，而且文字已经不一致**（中）：
`BackupsSheet.swift:20`、`:40-42`（1 / 6 / 12 / 24，24 显示成「Every 24 hours」）对 `Sources/Settings/SettingsView.swift:270-275`（24 显示成「Daily」）；
`TrashSheet.swift:60-62`、`:132` 对 `SettingsView.swift:291-295`。→ 选项与文字放在 `BackupService.intervalChoices` / `Trash.Retention.allCases` 的 `label` 上，两处界面都从那里取。

**B10 界面文字里写死了策略数字**（中）：
`BackupsSheet.swift:90`「Kept: the 5 most recent, one a day for a week, one a week for a month.」对应 `BackupRetention.Policy`（`Sources/App/BackupRetention.swift:60-62` 的 5 / 7 / 4）；
`MirrorSheetControllers.swift:512`「the three most recent backups are kept」对应 `MirrorApply.backupSource(keep: 3)`（`Sources/Store/MirrorApply.swift:52`）。策略一改，界面就说假话。→ 文字用格式串从常量拼出来。

**B11 数字框与上下箭头互相跟随写了两份**（低）：`NewBoardSheet.swift:104-109`（`stepped` / `typed`）与 `TOCReviewSheets.swift:143-158`（`StepperLink`）。→ 共用 `StepperLink`（挪出 `private`）。

**B12 日程里几处小重复**（低~中）：
- `monthView.show(...)` 七个参数的调用写了两遍：`ScheduleTabView.swift:118-119`、`:220-221`。→ 一个 `refreshMonth()`。
- 「过期」的规则在界面上又写了一遍：`ScheduleDayList.swift:131`（`!m.isDone && !m.day.isEmpty && m.day < today`），库里有同一规则的 SQL（`WorkspaceManager+Schedule.swift:34` → `store.overdueScheduleItems`）。→ `LibScheduleItem.isOverdue(today:)` 一份。
- 「加一件到某天、光标留在框里」：`ScheduleTabView.swift:302-316` 与 Inspector「今天」页 `InspectorViewController.swift:557`、`:610` 各写一遍。
- `ScheduleFormat`（`ScheduleMonthView.swift:259-333`）被 Inspector（`InspectorViewController.swift:529`、`:572`）共用，却放在月历视图的文件里。→ 单独成 `ScheduleFormat.swift`（见 F1）。

（范围外顺带：回收站 / 备份 / 建镜像 / 同步预览四张面板由 `SidebarViewController.swift:2018-2045` 弹出，而菜单动作在 `ReaderWindowController.swift:648-649`，弹面板这件事绕道侧栏控制器，层次不对。）

---

### C. 过长的文件和函数

本范围内**没有超过 800 行的文件**（最长 `NoteSheets.swift` 742 行）。超过 80 行的函数：

| 位置 | 行数 | 拆法 |
|---|---|---|
| `ScheduleItemEditor.swift:54-154` `init(frame:)` | 101 | 按控件分组拆成 `setupHeader()`（勾选框 + 标题 + 小字）、`setupForm()`（日期 / 时间 / 时长）、`setupDetail()`（排好版的说明 + 原文框）、`setupResult()`、`setupFooter()`；`formLabel` / `sectionLabel` 已有，再加一个「折行输入框」工厂（`titleField` `:59-70` 与 `resultField` `:132-138` 的设置几乎一样）。 |
| `ScheduleTabView.swift:48-143` `init(workspace:day:itemId:)` | 96 | `buildHeader()`（`:55-82`）、`buildRightPanel()`（`:84-100`）、`wireCallbacks()`（`:106-132`）、`observe()`（`:134-141`）。 |
| `MirrorSheetControllers.swift:49-138` `MakeMirrorController.viewDidLoad` | 90 | `buildTable()`、`buildExistingBox()`、`buildProgress()`、`buildDoneBox()`、`startExistingCheck()`；`existingBox` / `doneBox` 结构相同（警示行 + 说明 + 「在访达中显示」），可共用一个造法。 |
| `ScheduleItemEditor.swift:352-437` `arrange(width:apply:)` | 86 | 按段拆：`arrangeHeader`、`arrangeForm`（已有内嵌 `row`）、`arrangeDetail`、`arrangeResult`、`arrangeFooter`，每段接收并返回 `y`。 |
| `NoteSheets.swift:208-288` `NoteEditorController.viewDidLoad` | 81 | 引文框（`:216-236`）→ `makeQuoteBox()`；标记行（`:244-272`）→ `makeMarkRow()`；底部按钮（`:277-285`）→ `makeButtonRow()`。 |

接近上限的：`NewBoardSheet.loadView`（75 行，`:22-96`）、`AgentContextsSheet.viewDidLoad`（71 行，`:36-106`）、`MirrorSyncController.viewDidLoad`（71 行，`:345-415`）——做完 B1 / B5 后自然变短。

`NoteSheets.swift` 虽未超 800 行，但装了 7 个类型（`MarkdownEditorHost`、`SheetKit`、`NoteEditorController`、`NoteTypeManagerController`、`NoteTypeEditController`、`ImageNoteEditorController`、`ImageViewerController`），建议拆成 `SheetKit.swift`、`MarkdownEditorHost.swift`、`NoteEditorController.swift`、`NoteTypeSheets.swift`、`ImageNoteSheets.swift`。`RefTOCPopover`（`RefCard.swift:206-231`）也被 `RefWindowController.swift:293` 用，放在覆盖层卡片的文件里不合适，单独成文件或挪到 `Reader/Ref/`。

---

### D. 补丁式写法

**D1 组合框选中后「推迟一拍」再读值**（高）— `TOCReviewSheets.swift:134-136`
`comboBoxSelectionDidChange` 里 `DispatchQueue.main.async { self.sync() }`，注释「选中项要到下一拍才写进 stringValue」。
更好的做法：在这个回调里直接读 `comboBox.objectValueOfSelectedItem`（或 `itemObjectValue(at: indexOfSelectedItem)`），把它当作当前值传给判断，不靠时序。

**D2 「自己在写库」标志 + 下一拍重读**（中）— `AgentContextsSheet.swift:25-26`、`:96-104`、`:176-178`、`:208-210`；`AgentMemoriesSheet.swift:22-23`、`:88-95`、`:180-181`、`:213-215`
观察通知用 `queue: nil` + `MainActor.assumeIsolated` 当场判断 `selfWriting`，再 `DispatchQueue.main.async` 重读——两层防护叠在一起。两份写法还不一样（一份用 `defer` 复位，一份手动复位）。
更好的做法：让 `reload()` 本身可重入、不打扰编辑——它已经按 id 保住选中，`showSelection` 在同一条时也不覆盖文字；把「换选中途中不重排」交给 `selectionShouldChange` 的时机即可，去掉 `selfWriting`。若仍嫌重读多，就让 `WorkspaceManager` 的通知带上「改了哪几条 / 谁改的」，面板按 id 局部更新。

**D3 加完一件后「事后把光标放回去」**（中）— `ScheduleTabView.swift:311-315`（Inspector 同样有 `refocus`，`InspectorViewController.swift:557`）
回车加一件后 `DispatchQueue.main.async { makeFirstResponder(addField) }`，等于和后面那次 `queueReload` 抢顺序。
更好的做法：在 `control(_:textView:doCommandBy:)` 里接住 `insertNewline(_:)`，加完、清空、返回 `true`，输入框从头到尾不结束编辑，就不需要再摆回去；如果确实有谁抢走焦点，先打点查清是谁（符合「静默失效先打点」的经验），不要靠下一拍覆盖。

**D4 合并到下一拍的逻辑各写各的，且推迟两次**（中）— `RefCard.swift:53-54` + `:99-106`、`ScheduleTabView.swift:45` + `:199-206`
`RefCard` 先 `.receive(on: DispatchQueue.main)`（已推迟一拍），回调里再用 `queued` 标志 `DispatchQueue.main.async` 一次；`ScheduleTabView` 手写同样的 `reloadQueued`。
更好的做法：一个共用的「同一拍内多次请求只做一次」小工具（或 Combine `debounce(for: .zero, scheduler: RunLoop.main)`），并且 `RefCard` 只订阅它真正关心的几个发布者（`$isOpen` / `$mode` / `$collapsed` / `$title` / 当前页），不订阅整个 `objectWillChange`——与 CLEANUP-NOTES 二.1、二.2 是同一类问题。

**D5 在布局里把夹取结果写回模型并存盘**（中）— `FloatingCardView.swift:83-93`（文件头注释 `:8`）、回调 `RefCard.swift:43-50`、`JumpHistoryCard.swift:33-38`、`SearchResultsCard.swift:65`
`place(in:)` 在每次 `layout()` 里夹一遍，结果一变就 `onCommit` → 改 `@Published` + 写 UserDefaults。副作用：窗口临时缩小时，用户原来选的尺寸 / 位置就被永久改小。
更好的做法：模型只存「用户想要的」尺寸与位置，只在拖动 / 改尺寸松手时写；夹取只在显示时算（卡片本地量本来就是夹过的，注释里说的「被推到工具栏底下」靠显示时夹取已经能避免）。

**D6 换类型时把色点按钮整个摘掉换一个新的**（高）— `NoteSheets.swift:321-332`
因为 `SwatchButton.color` 是 `let`（`Sources/Reader/ReaderView+Menus.swift:326-327`），只好新建一个按钮、重新绑闭包、插到 stack 第 1 位、删掉旧的。
更好的做法：`SwatchButton.color` 改成 `var` 并在 `didSet` 里 `needsDisplay = true`，这里只改颜色。顺带：`manageTypes` 里 `rebuildTypeMenu()`（`:341`）紧跟着 `setType`（`:342`）里又调一次。

**D7 在数据源回调里重建条目对象**（中~高）— `MirrorSheetControllers.swift:572-578`
`outlineView(_:numberOfChildrenOfItem: nil)` 每次被问都把 `items` 整个换成新对象。`NSOutlineView` 不持有条目，靠指针认条目和展开状态；数据源偷偷换对象，展开状态会丢，最坏情况下视图还拿着已释放的旧条目。
更好的做法：干跑结果回来时（`:490-494`）一次性建好 `items`，数据源只读。

**D8 靠闭包里写 `_ = guardian` 让辅助对象活着**（低~中）— `TOCReviewSheets.swift:36`、`:97`
`RequiredFieldGuard`、`StepperLink` 是代理对象，生命周期靠完成回调捕获来维持。
更好的做法：附加视图做成一个 `NSView` 子类（或 `NSViewController`）自己持有这些代理，生命周期跟着视图走。

**D9 每一行新建一个 `ButtonActions` 再用关联对象挂住**（中）— `MirrorSheetControllers.swift:268-275`
更好的做法：勾选框统一 `target = self`、`action = #selector(toggled(_:))`，在动作里用 `table.row(for: sender)` 找到是哪本书；不需要每行一个闭包盒子，也不需要 `objc_setAssociatedObject`。

**D10 日程标签建好后宿主还得「补」两次调用**（中）— `ScheduleTabView.swift:48-53`、`:142`、`:162-170`、`:263-264`；宿主 `ReaderPaneController.swift:287-301`
`init` 只认 `day` / `itemId`，给了件事却没给日子时解析不出那天，宿主要在 `init` 后马上再调 `focus(_:)`（`:290`）重读一遍；`init` 里的 `reload()` 发生在回调接上之前，宿主又得手动 `reportSelection()`（`:301`）。
更好的做法：`init` 接收 `ScheduleFocus?` 和记住的日子 / 选中，自己用 `workspace.scheduleItem(id:)` 一次解析；回调作为 `init` 参数传入（或在 `viewDidMoveToWindow` 时报一次），宿主不用记顺序。

**D11 用「任务还在不在」挡迟到的进度**（低）— `ServerSheets.swift:399`
更好的做法：进度走一个随任务结束而结束的 `AsyncStream`，或在回调里看 `Task.isCancelled`，不靠 `task != nil` 这种旁证。

**D12 图片笔记编辑框监听整个缩略图缓存**（低~中）— `NoteSheets.swift:599-600`
订阅 `ImageThumbCache.shared.objectWillChange`：任何一张缩略图出好都会刷新这张预览，而且依赖「`willSet` 发出 → 下一拍再读」的时序。
更好的做法：缓存给「某个 URL 出好了」的回调或发布者，只等自己那一张。

**D13 同一个目录里两种并发写法；回答「`MirrorSheetControllers.swift` 那十几处 `DispatchQueue.main.async` 要不要」**（中）
- 就现在的写法而言，这些跳回主线程是需要的：活在 `DispatchQueue.global` 上跑，改界面必须回主线程（`:130-136`、`:207-214`、`:226-251`、`:465-473`、`:479-504`、`:526-558`）。没有发现多余的那种「再推迟一拍」。
- 但写法本身该换：同目录的 `ServerSheets.swift` 用 `Task` + `await`，控制器是 `@MainActor`，回来自动在主线程，也能取消。镜像两张面板改成 `let r = try await Task.detached { … }.value` 之后，11 处跳转和重复的 `[weak self]` 都没了，「关掉面板时取消」也有了地方写。
- 真正的问题不在跳转，而在后台跑的是什么——见 G2。

（`ScheduleDayList.swift:25-26`、`:65-73`、`:139` 的 `syncing` 标志是 AppKit 里程序改选中时的常见写法，可以接受，不列为问题。）

---

### E. 注释 / 文档与代码对不上

**文档**
1. `docs/agents/STRUCTURE.md:32`：`Sheets/` 写的是「批注 / 图片笔记编辑、看大图、类型管理、离线镜像两张面板」，实际 9 个文件还有 `TrashSheet`、`BackupsSheet`、`ServerSheets`（3 个控制器）、`AgentContextsSheet`、`AgentMemoriesSheet`、`NewBoardSheet`、`TOCReviewSheets`。其中多数在别的条目里提过（`:10`、`:23`、`:26`、`:118`），**`NewBoardSheet` 在 STRUCTURE.md 里一处都没有**（只在 `docs/BOARD-NOTE-PLAN.md:40`、`:359`）。→ 把这一句改成完整清单。
2. `docs/BACKUP-PLAN.md:173-179`（§2.7）：写「表格列出 标题 / 类型 / 删除时间 / 内容摘要 / 占用，按钮 恢复 / 彻底删除 / 清空 / **在 Finder 中显示**」。实际（`TrashSheet.swift:34-39`、`:66-69`）：列是 Item / Kind / Deleted / Size，**没有「内容摘要」列**（只在选中一条时在表下显示，`:106`），**没有「在 Finder 中显示」按钮**，多了一个保留期下拉框（`:59-64`，与设置页重复，见 B9）。
3. `docs/BACKUP-PLAN.md:17`（现状摘要）列的回收站种类缺 `webDoc`；代码已有（`Sources/App/TrashModel.swift:34`、`TrashSheet.swift:215`）。
4. `docs/BACKUP-PLAN.md:238-244`（§3.5）没提面板里也有「自动备份」开关和频率下拉（`BackupsSheet.swift:36-46`），只说设置 ›「通用」里有。
5. `docs/OFFLINE-MIRROR-PLAN.md:335`（§8.1 第 1 步）还写「选目标位置」；`:474`、`:549` 写「建完自动进『最近工作区』」。代码（`MirrorSheetControllers.swift:8-9`、`:238-241`）明确是**位置不让选、不进最近列表**、副本挂在源工作区那条记录上由打开链路自动选用。→ 以代码为准改文档（或请用户确认哪一边是现行决定）。
6. `docs/SCHEDULE-PLAN.md:120`：「（`AgentBlockContext.openLink` 接过点击）」——仓库里没有 `AgentBlockContext`（`grep -rn --include=*.swift AgentBlockContext Sources` 无结果），代码是 `AgentMarkdownView.openLink`（`ScheduleItemEditor.swift:106-110`）。
7. `docs/SCHEDULE-PLAN.md:17`（现状摘要）把「添加」框算在 `ScheduleDayList` 里，实际在 `ScheduleTabView`（`:32`、`:88-91`、`:302-316`）。
8. `docs/SCHEDULE-PLAN.md` §3「纯逻辑」没有 `ScheduleFormat`；它实际是日程界面与 Inspector 共用的日期文字层（`ScheduleMonthView.swift:259-333`），也没有测试（F1）。

**代码注释**
9. `ScheduleItemEditor.swift:8`：「Markdown 只读显示走 `AgentMarkdownView`（红线②那一处例外）」——红线②现在只允许 `Sources/Settings/`，2026-12-02 换引擎后 `AgentMarkdownView` 是引擎包的纯 AppKit 视图，已经不是 SwiftUI 例外。删掉括号里那半句。
10. `ScheduleItemEditor.swift:308`：注释说「Esc / ⌘Return 收起」，代码（`:310`）接的是 `cancelOperation(_:)` 和 `complete(_:)`，两个都是 Esc 一类的按键，没有处理 ⌘Return。要么补上 ⌘Return，要么改注释。
11. `ScheduleTabView.swift:19`：`bottomInset` 的注释（见 A1）。
12. `ServerSheets.swift:3`：「连接服务器的**两张**面板」，文件里是三张（还有 `DownloadAsLocalController`，`:307-508`）。
13. 只讲历史的「替代 SwiftUI X」：`NoteSheets.swift:6-7`、`MirrorSheetControllers.swift:3`、`RefCard.swift:4`、`JumpHistoryCard.swift:4`、`FloatingCardView.swift:6`（「摆位口径沿用 SwiftUI 版」）。这些 SwiftUI 类型都已不存在（`grep -rn --include=*.swift -E 'NoteEditorSheet|ImageNoteEditorSheet|ImageViewerSheet|NoteTypeManagerView|MirrorSheets\b|JumpHistoryView' Sources` 只命中这些注释本身），属于旧架构的说明。→ 改成只描述现在的行为。
14. 范围外、但描述的是本范围的对象：`Sources/App/JumpHistoryPanel.swift:6` 说它是「`ContentView` 的 `@StateObject`」，实际由 `ReaderWindowController.swift:36` 持有；`Sources/App/RefWindowModel.swift:227` 引用已删的 `RefWindowView`；`SidebarViewController.swift:2026-2029` 在 `presentTrash` 上面描述「认领一条弹面板的通知」，这套通知已经没有了（入口是 `ReaderWindowController.swift:648-649` 的响应者链动作）。
15. 红线④在弹窗里的执行口径不一致：`ServerSheets.swift:4`、`AgentContextsSheet.swift:40/60/81`、`AgentMemoriesSheet.swift:37/55/73` 把弹窗当「材质底」一律用 `labelColor` 并引用红线；而 `TrashSheet.swift:32/51/55`、`BackupsSheet.swift:34/65`、`MirrorSheetControllers.swift:162/340`、`NoteSheets.swift:98/219` 用 `secondaryLabelColor`。需要用户定一次「macOS 26 的 sheet 算不算材质底」，然后在 `SheetKit` 里统一。浮窗那边见 G3。

---

### F. 可测性

本范围只有一份测试碰到：`spike/search-results-card-test.swift`（编 `FloatingCardView.swift` + `SearchResultsCard.swift`，覆盖分组行、默认摆在右上角、当前高亮、开关显隐）。`Sheets/` 与 `Schedule/` 的视图层没有任何测试（`grep -rn -E 'Sources/Window/(Sheets|Schedule|Floating)' spike/*` 只命中上面那一份）。

没有测试的纯逻辑（以及该先从视图里抽出来的）：

| # | 位置 | 建议抽到 | 单元测试应断言 |
|---|---|---|---|
| F1 | `ScheduleFormat`（`ScheduleMonthView.swift:259-333`） | 单独文件，像 search-results-card-test 那样连 `L.swift` 一起编 | `weekdaySymbols(firstWeekday: 2)` 第一项是星期一、`firstWeekday: 1` 第一项是星期日；`day(_:today:)` 跨年时带年份、同年不带；`relativeDay` 对 0 / +1 / −1 / 空串分别给今天 / 明天 / 昨天 / 没排日期；`duration(0)` 为空、`duration(90)` 是「1 hr 30 min」、`duration(120)` 是「2 hr」；`subtitle` 各种组合的拼接与分隔符。 |
| F2 | 「下周一」的算法（`ScheduleDayList.swift:188`） | `ScheduleDay.next(weekday:after:)` | 今天是周一 → +7；周日 → +1；周三 → +5。 |
| F3 | 换月时日子号的夹取（`ScheduleTabView.swift:186-189`） | `ScheduleDay.sameDayNumber(in:from:)` | 1 月 31 日下个月 → 2 月 28 日；闰年 → 2 月 29 日；3 月 31 日上个月 → 2 月底。 |
| F4 | 过期规则（`ScheduleDayList.swift:131`） | `LibScheduleItem.isOverdue(today:)` | 没做完 + 有日子 + 早于今天才算；与 SQL `overdueScheduleItems` 对同一批数据结果一致。 |
| F5 | 日程列表的行组成与行高（`ScheduleTabView.swift:232-253` 的 `listRows`、`ScheduleDayList.swift:94-101`） | 纯函数 `ScheduleDayRows.build(...)` + 每行带好的小字 | 看今天时有「过期」段、看别的日子没有；没排日期段总在最后；**过去某天没做完、又没有时间/时长/计划的事项，小字非空、行高 42**（对应 G1 的错误）。 |
| F6 | `JumpMark.displayTitle(toc:)`（`JumpHistoryCard.swift:239-249`） | 挪到 `Sources/App/JumpHistory.swift` 旁 | 搜索类加中文引号；没名字时用章节名；没目录时退回「Page N」。现在 `spike/jump-history-test.swift` 只编 `JumpHistory.swift`，没覆盖它。 |
| F7 | 浮窗几何（`JumpHistoryPanel.clampSize/clampOffset`、`RefWindowModel` 同名函数、`FloatingCardView.place`、`JumpHistoryPanel.placeDefault`） | 合并成 B8 的 `FloatingCardGeometry` | offset 恒 ≤ 0；不小于最小尺寸；容器缩小后卡片仍在容器内；容器恢复后用户原尺寸回来（D5 改好之后）。 |
| F8 | 回收站条目的说明文字与种类名（`TrashSheet.swift:110-127`、`:201-216`） | `Trash.Entry.summary` / `Trash.Kind.label`（`Sources/App/TrashModel.swift`） | 每种 `Kind` 都有名字（`switch` 穷尽）；计数为 0 的不出现；有并入目标时追加那一句；带文档名的三种种类标题带「— 文档名」。 |
| F9 | 缺书提示（`ServerSheets.swift:455-470` 的 `missingLines`） | `ServerExport.Prepared` 的扩展 | 超过 8 本只列 8 个并加「…」；`serverUnreachable` 时首行是连不上；三类都空时返回空数组。 |
| F10 | 看大图的窗口尺寸（`NoteSheets.swift:681-689`） | `ImageViewerLayout.windowSize(display:screen:chrome:)` | 大图缩到屏幕 70% 以内且等比；小图不放大；宽度不小于 420；`displaySize` 为 0 时按最大可用尺寸。 |
| F11 | 月历几何（`ScheduleMonthView.swift:64-83` 的 `cellRect` / `dayIndex(at:)`） | 以 `bounds` 为参数的纯函数 | `dayIndex(cellRect(i).中心) == i`（0…41）；边界点夹到 0…6 / 0…5；星期行内的点返回 nil。 |
| F12 | 同步预览报告行（`MirrorSheetControllers.swift:572-587`） | 随 D7 一起改成一次建好 | 有细节的行可展开、子项数等于细节数；重新载入后条目对象不变。 |

另外：`BackupsSheet.swift:88-91` 的状态文字改成从 `BackupRetention.Policy.standard` 拼（B10）之后，可在 `spike/backup-retention-test.swift` 里加一条断言文字里的数字等于策略常量。

---

### G. 顺带发现的正确性问题

1. **日程列表行高与内容不一致，行会被截**（高）— `ScheduleDayList.swift:94-101` 对 `:129-134`
   `heightOfRow` 用 `showDay` 算小字，`viewFor` 用 `showDay || overdue`。看过去某一天时，没做完的事项在 `viewFor` 里会带上「昨天 / 11月14日」，小字非空；但 `heightOfRow` 按空小字给 30（应为 42），第二行被截掉。→ 两处共用同一个「这一行的小字」（见 F5）。
2. **离线镜像在后台线程写当前工作区的库，而库的事务不加锁**（中~高）— 调用处 `MirrorSheetControllers.swift:130-136`、`:207-214`、`:226-251`、`:479-504`、`:526-558`
   `WorkspaceManager` 是 `@MainActor`（`Sources/App/WorkspaceManager.swift:15`），`makeMirror` / `mirrorEstimate` / `mirrorDryRun` / `mirrorApply` / `mirrorApplyFromSource` 都会碰 `store`，却在 `DispatchQueue.global` 上调用；同一个文件自己写着「`store`（单连接、非线程安全，只能在主线程碰）」（`Sources/App/WorkspaceManager+Mirror.swift:126-130`）。`SQLiteDB` 每条语句有锁，但 `transaction`（`Sources/Store/SQLite.swift:198-202`）不在整个事务期间持锁：同步应用期间主线程的写入（MCP 写批注、自动存盘、定时器）会落进后台那个事务里，回滚时一起丢，或者撞上「事务里不能再开事务」。
   → 给工作区库一个专用的串行执行者（像安卓的 `StoreQueue`），镜像的读写和主线程写都经它；或者至少让 `transaction` 在整段 `body` 期间持锁。这条主要改在范围外（`App/`、`Store/`），但入口在本范围的两张面板。
3. **浮窗违反红线④（材质底上用次要色）**（高）
   - `RefCard.swift:67`：页码 `pageLabel.textColor = .secondaryLabelColor`，底是 `.popover` 材质（`FloatingCardView.swift:51`）。
   - `JumpHistoryCard.swift:94`、`:97`、`:100`（空状态的图标与两行字用次要 / 第三级色）、`:117`（计数）、`:121`（无边框按钮「清除历史」的 `contentTintColor` 设成次要色）、`:295-296`（行里的图标与页码）。
   - 同目录的 `SearchResultsCard.swift:9` 明确按红线④统一用 `labelColor`，并写「外观同跳转历史浮窗」——两张卡片实际不一致。→ 层级用字号 / 字重表达，颜色改 `labelColor`。
4. `BackupsSheet.swift:147`：删除备份用 `try? FileManager.default.removeItem`，失败时没有任何提示，列表重读后那一份还在，用户不知道为什么（低~中）。`:128` 失败时显示 `"\(e)"`（Swift 内部描述），应为 `localizedDescription`（低）。
5. `ScheduleItemEditor.swift:201-205`：遇到不在常用列表里的时长就往下拉框里加一项，从不移除；看过的事项越多，下拉框越长（低）。
6. `NewBoardSheet.swift:35`、`:120`：上次选的背景按下标存（`template.indexOfSelectedItem`），`BoardTemplate.allCases` 顺序一变就对错号；另外四个键名是散写的字符串字面量（`:29-35`、`:117-120`），其他文件都收在 `private enum K` 里（低）。
7. `ScheduleMonthView.swift:11`：拖放类型 `com.xvan.UniReader.scheduleItem`，项目约定前缀是 `tech.xvanturing.`（包名 `tech.xvanturing.UniReader`，`project.yml:81`；同仓库 `InkClipboard.swift:22`、`LayerManagerNSView.swift:27` 已用新前缀）。范围外的 `SidebarViewController.swift:966` 也是旧前缀（低；改名只影响 App 内拖放，不跨版本）。
8. `NoteSheets.swift:608`：局部变量 `let view = NSButton(...)` 遮住了 `NSViewController.view`，紧接着 `:613` 只好写 `self.view`，容易看错（低）。`:603` 说明框宽度写死 380，其他行都用 `inner`（388）（低）。
9. `NoteSheets.swift:713-716`：`Task.detached` 里内层闭包写 `[weak self]`，但外层闭包为了形成弱引用会先强持有 `self`，看大图窗口要等图读完才释放（低，不是循环引用）。
10. `ScheduleTabView.swift:288`：建「计划」菜单时每份计划各查一次库（`scheduleItems(planId:)`）；`reload` 里选中那件查了两次（`:218`、`:256`）（低，计划数少，暂不影响）。
11. `ServerSheets.swift:126-139`：「从服务器打开」的 `Task` 没有保存，关掉面板（`close`，`:147`）不会取消，下载会在后台继续，完成后还会 `route` 打开工作区（低~中，取决于是否算预期行为）。
12. 浮窗卡片的外壳（`FloatingCardView.swift:44-58`、`RefCard.swift:242-255`）自己加了 `NSShadow` 和描边。用户记忆里有「严禁拟物（高光 / 渐变 / 投影）」、红线③「系统观感只能用标准控件与材质」。是否改用 `NSPanel` 子窗口或系统弹出框的外观，需要用户确认（低，只列出供判断）。
