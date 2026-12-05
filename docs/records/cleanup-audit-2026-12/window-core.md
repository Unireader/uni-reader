# Window 核心区只读审计（window-core）

审计日期 2026-12-05，分支 `perf/round1`（`6275f2c`）。只读，没有改仓库里任何文件。

**范围**：`Sources/Window/` 顶层文件（`ReaderWindowController` / `WorkspacesWindowController` / `WorkspacesWelcomeView` / `MainMenu` / `AuxWindows` / `RefWindowController` / `SearchIndexWindow` / `WorkspaceWindows` / `ReaderTabGroups` / `DiagnosticLogExport` / `TOCReviewActions`），以及 `Sidebar/`、`Inspector/`、`Panels/`、`QuickOpen/`。区外文件只用来核对调用方。

**方法**：逐个读完上述文件（约 1.05 万行）；凡说「没用」的都用 `grep -rn --include='*.swift'` 在 `Sources/` 和 `spike/` 里查过，同时查了 `#selector`、`@objc` 动作名、UserDefaults 字符串键、通知名、`#if DEBUG` 自测口。函数长度用一个按花括号配对的小脚本统计（签名跨行的函数手工补算）。

**已在 `docs/CLEANUP-NOTES.md` 里的条目，本报告只引用、不重复**：
- 一.2「后台对一遍搜索索引」两处各写一遍（`QuickOpenController` 的 `indexKicked`，`QuickOpenController.swift:100, 584-589`）；
- 二.1 侧栏靠 `objectWillChange` 整棵重建（`SidebarViewController.queueReload`）——本报告 D12 只补充它派生出来的那几块补丁；
- 三 表格里的 `SidebarViewController` / `ReaderWindowController`（标「待看」）/ `InspectorViewController`——本报告 C 节给出具体拆法。

各类条数：A 12 · B 16 · C 4 个文件 + 7 个函数 · D 17 · E 22 · F 16 · G 11。

---

## A. 无用代码

**A1 `WindowChrome.inspectorOpen` 只写不读**（`ReaderWindowController.swift:14`；写入处 `:432, :447, :709, :713`）
- 证据：`grep -rn "inspectorOpen" --include=*.swift .` 只命中上面 5 行，全在本文件，没有任何读取；`WindowChrome` 只被 `ReaderPaneController` 用来读 `isKeyWindow`（`ReaderPaneController.swift:116, :501`）。
- 处理：删掉这个属性及 4 处赋值；`WindowChrome` 只剩 `isKeyWindow`。

**A2 「打开 Inspector 时加宽窗口」整条路径是死的**（`ReaderWindowController.swift:465-466, 702-703, 711-724, 729-743, 449`）
- `widenWindowWithInspector` 是 `static let ... = false`，`widenWindowForInspector` 第一行就 `guard Self.widenWindowWithInspector`，所以 `widenedForInspector` 永远是 nil，`setInspector(open: false)` 里那段动画结束后还原宽度的闭包（`:716-723`）永远不生效，KVO 里 `self.widenedForInspector = nil`（`:449`）也没意义。
- 注释写「代码保留待以后做成设置开关」（2026-09-20 起关着），`APPKIT-REWRITE-PLAN.md` 现状摘要也照抄了这句。按「不打补丁、能删就删」，建议删掉，要做时再写。需要用户拍板。

**A3 侧栏三个回调从不调用**（`SidebarViewController.swift:19-20, 23`；赋值在 `ReaderWindowController.swift:379-380, 383`）
- 证据：`grep -rn "onChooseWorkspace\|onCreateWorkspace\|onOpenPDF" --include=*.swift Sources` 只有声明和赋值，侧栏里没有 `onChooseWorkspace()` / `onCreateWorkspace()` / `onOpenPDF()` 调用。
- 连带：`ReaderWindowController.chooseWorkspace()` / `createNewWorkspace()`（`:995, :998`）只是一行包装，删掉这三个回调后它们只剩工作区菜单的 `menuOpenWorkspace` / `menuNewWorkspace`（`:1731-1732`）在用，可以直接调 `WorkspacePanels`。

**A4 `openSelected(byClick:)` 的 `byClick` 参数没用**（`SidebarViewController.swift:913, 951`）
- 证据：`grep -n "byClick" SidebarViewController.swift` 只有声明与一处传参，函数体里没有读。

**A5 `WorkspacesWelcomeView.selectedIndex` 没人用**（`WorkspacesWelcomeView.swift:159`）
- 证据：`grep -rn "selectedIndex" --include=*.swift Sources spike` 除了这行，只有别处无关的 `sender.selectedIndex` / 参数名；离屏样张 `spike/workspaces-welcome-look.swift` 也不用。

**A6 `WorkspaceWindows.isEmpty` 没人用**（`WorkspaceWindows.swift:26`）
- 证据：`grep -rn --include='*.swift' "readers.isEmpty" Sources spike` 为 0；`WorkspaceWindows` 只经 `workspace.readers` 访问。

**A7 `QuickOpenController.isShown` 没人用**（`QuickOpenController.swift:221`）
- 证据：`grep -rn --include='*.swift' "isShown" Sources` 里与快速打开相关的只有定义本身（其余是 `AIPanelWindowController.isShown`、`popover.isShown`）。

**A8 两个从不使用的 `bag`**
- `SettingsWindowController.bag`（`AuxWindows.swift:9`）：本类里没有 `.store(in: &bag)`（文件里的三处 `store` 都在 `AIPanelWindowController`，`:167, :173, :178`）。
- `SearchIndexWindowController.bag`（`SearchIndexWindow.swift:40`）：全文件没有 `.store(in:)`，于是 `import Combine`（`:2`）也是多余的。

**A9 `DocPickerController` 的「不分组」分支是死的**（`DocPickerController.swift:20, 41, 98-110, 126-128`）
- 证据：`grep -rn "DocPickerController" --include=*.swift Sources` 只有 `RefWindowController.swift:276`、`Floating/RefCard.swift:188` 两处，都走 `DocPickerController.popover(...)`，而它固定传 `grouped: true`（`:33`）。所以 `grouped` 恒为真，`init` 的默认值 `false`、`:98` 那行先算不分组的 `rows` 都用不上。
- `:126-128` 的 `let headers = rows.count - filtered.count` 紧跟 `_ = headers`，是写了没用的残留。

**A10 `decideInitialContent` 的防重入标记多余**（`ReaderWindowController.swift:46, 812-814`）
- 证据：`grep -rn "decideInitialContent\|didChooseInitialDoc" --include=*.swift Sources` 只有 `init` 里一处调用（`:136`），`didChooseInitialDoc` 守卫永远不会拦下第二次。

**A11 网页 AI（咨询 AI）停用后的残留——需要用户拍板删不删**
- 开关：`AIPanelModel.available` 是 `static let ... = false`（`Sources/AI/AIPanelModel.swift:262`），`enabled` 恒为假。`docs/TODO.md:244-246` 记的是「代码原样留着」。
- 区内残留位置：`AIPanelWindowController` 整个类（`AuxWindows.swift:87-457`，约 370 行）；`ReaderWindowController` 的咨询按钮与动作（`:1067, :1133, :1143, :1187-1188, :1330-1336, :1396-1407`）、`observeToolbarStates` 里订阅咨询 AI 的那段（`:497-505`）、`windowDidBecomeKey` 里的 `AIPanelDock` / `setActiveHost`（`:766-769`）、`shutdown` 里的 `releaseHost` / `forgetInline`（`:799-800`）；`MainMenu.aiMenu` 的条件项（`MainMenu.swift:247-250`）、`MenuActions.aiPanel`（`:309-315`）、校验分支（`:412`）；Inspector 的「AI 对话」分区（`InspectorViewController.swift:83, 1000-1001, 1015, 1110-1122, 1523-1548`）与 `textCard` 里的 AI 来源按钮（`:1056-1058`）。
- 更确定的一部分：**即使以后重新打开网页 AI，「内置」形态的分支也是死的**——`grep -rn "ConsultPanelNSView(" --include=*.swift Sources` 只有 `AuxWindows.swift:146` 一处、且是 `host: .window`，没有任何地方建 `.inline` 宿主的视图（`TODO.md:245` 也说内置形态已删）。所以 `ReaderWindowController.swift:767-769, 799-800, 1336 的 p.mode == .inline 分支, 1400-1402` 这些 `.inline` 分支无论开关与否都走不到有效的界面。

**A12 早期排查留下的打点与「兜底」，需要定去留**（CLEANUP-NOTES 六只列了性能这轮的诊断）
- 侧栏「行错位」核对 + 整棵重建兜底：`SidebarViewController.swift:48-49（auditWork / lastHealAt）, 516-603`，以及各处 `scheduleAudit(...)` 调用（`:234, :246, :416`）。`TODO.md:22-23` 记「根因未定，加了打点 + 兜底」。见 D12。
- `ReaderWindowController.logFrame`（`:354-362`，只在 `init` 末与 `shutdown` 调）、工具栏弹出框锚点日志（`:1785-1789`）、`refreshTitle` / `refreshToolbarStates` 里的 `[TB]` 日志（`:546, :1288, :1309, :1326, :1333, :1347`）。都靠日志文件开关，不影响用户，但属于「当时排查用」的东西，清理时一并决定。

---

## B. 重复

**B1 同一个命令，工具栏和菜单各有一个动作方法**（`ReaderWindowController.swift`）
- `addPDF()`（`:1729`）↔ `openPDFFile(_:)`（`:627`）；`jumpBack()`（`:1390`）↔ `navigateBack(_:)`（`:671`）；`toggleJumpHistory()`（`:1391`）↔ `toggleJumpHistoryPanel(_:)`（`:673`）；`toggleCanvas()`（`:1392`）↔ `toggleCanvasMode(_:)`（`:675`）；`inspectorToggled()`（`:1393`）↔ `toggleInspectorPane(_:)`（`:629`）；`toggleReference()`（`:1414`）↔ `toggleReferenceWindow(_:)`（`:658`）。
- 工具栏 Agent 按钮已经直接用菜单动作 `toggleAgentPanel(_:)`（`:1186`），说明可行。
- 缩放：工具栏组 `zoomSegment`（`:1380-1388`）只管 PDF，菜单的 `zoomInReader` / `zoomOutReader` / `zoomReaderToFitWidth`（`:659-668`）还管图片标签——同一件事两份实现、能力还不一样。
- 应在一处：每个命令一个 `@objc` 动作，工具栏 item 与菜单项都指向它；缩放组按段转调那三个菜单动作。

**B2 夜间模式开关两份，偏好键字面量散在 11 处**
- `ReaderWindowController.toggleNight()`（`:1409-1412`）与 `MenuActions.toggleNightMode(_:)`（`MainMenu.swift:321-324`）逐字相同。
- `"nightMode"` 字面量：`ReaderWindowController.swift:1283, 1411`、`MainMenu.swift:323, 417`，区外 `ReaderView.swift:191`、`ReaderView+Follow.swift:174`、`ReaderPaneController.swift:229`、`RefPageStreamView.swift:26, 315`、`ScratchPadNSView.swift:157`（`grep -rn '"nightMode"'`）。
- 应在一处：一个 `NightMode`（键 + 读 + 切换），工具栏按钮直接用菜单动作。

**B3 「打开最近的工作区」三条路、行为不一致；「路由并报错」三份**
- 文件 › 最近打开：`MenuActions.openRecentWorkspace`（`MainMenu.swift:394-397`）→ `AppDelegate.deliverWorkspace`（严格路由、1 秒去重、不在了就弹错误，不从列表移除）。
- 工具栏工作区菜单 / 侧栏：`ReaderWindowController.openRecentWorkspace`（`:1001-1010`）→ 先 `validate`，不在了就 `removeRecent` + 设 `missingRecentName`（由侧栏认领弹框，见 D4）。
- 启动页：`WorkspacesViewController.openLocal`（`WorkspacesWindowController.swift:423-435`）→ `validate`，不在了 `removeRecent` + 当场弹框。
- 菜单项的构造也是两份逐字相同：`ReaderWindowController.swift:1547-1556` 与 `MainMenu.swift:453-462`（标题、`resolveOrSource(r).path`、按 `opensOffline` 换图标）。
- 「路由 + 出错弹 Workspace Error」三份：`ReaderWindowController.routeToWorkspace`（`:1012-1015` + `present` `:1028-1034`）、`WorkspacePanels.route`（`WorkspacesWindowController.swift:507-515`）、`AppDelegate.routeWorkspace`（`UniReaderApp.swift:604-613`）。
- 应在一处：`WorkspacePanels`（或 `WorkspaceRegistry` 上）一个 `openRecent(_:)`，统一「验证 → 不在就移除并提示 → 路由」；最近列表菜单项由一个函数生成。

**B4 弹窗小工具到处各写一份**
- 「出错提示」：`ReaderWindowController.presentError`（`:968-974`）、`ReaderWindowController.present`（`:1028-1034`）、`SidebarViewController.presentNoteError`（`SidebarViewController.swift:1657-1663`，与 `presentError` 逐字相同）、`WorkspacePanels.alert`（`WorkspacesWindowController.swift:517-523`）。
- 「有窗口就 sheet，否则 runModal」：`SidebarViewController.swift:1304, 1344, 1358, 1431, 1479, 1654, 1792, 1807, 1880`、`InspectorViewController.swift:1440`、`TOCReviewActions.swift:122-126`、`ReaderWindowController.swift:1033`；而 `SidebarViewController.swift:1399, 1543, 1558` 又直接 `runModal`（同类确认框有的是 sheet 有的是整个 App 模态）。
- 「带一个输入框的 NSAlert」：区内 `ReaderWindowController.newNoteFolder`（`:876-891`）、`WorkspacesViewController.promptName`（`WorkspacesWindowController.swift:324-340`）、`SidebarViewController.textPrompt`（`:1928-1942`）、`InspectorViewController.askReviewStep`（`:1421-1441`）；区外还有 `ReaderPaneController.swift:712`、`WebDocView.swift:381`、`ExerciseListView.swift:347`、`ExerciseTagEditor.swift:25`、`AgentChatsView.swift:243`（`grep -rn "accessoryView = field"`）。
- 应在一处：一个 `Alerts`（出错提示 / 确认 / 输入一行文字，参数里带 `NSWindow?`，统一用 sheet）。

**B5 新建笔记文件夹两份**：`ReaderWindowController.newNoteFolder`（`:875-892`）与 `SidebarViewController.promptNewNoteFolder`（`:1580-1590`）都是「问名字 → `workspace.createNoteFolder` → 出错提示」，后者还会先展开父目录。菜单那份应调侧栏那份（源 = 内建 `Notes/` 根）。

**B6 「笔记的实时正文（开着就取编辑器里的，否则读文件）」写了 5 遍**
- `InspectorViewController.swift:455-456, 683`、`ToolbarPanels.swift:154-155`、区外 `AppModel+MarkdownPad.swift:23`、`MarkdownDocView.swift:422`（`grep -rn "editors(showing:.*currentText"`）。`InspectorViewController.swift:625` 还是只取编辑器、没开时用空串（用作签名，口径又不同）。
- 应在一处：`MarkdownDocView.liveText(of:in:)`（或 `WorkspaceManager` 上）。

**B7 侧栏「选中键」（rowID）的拼写和解析分散**
- 拼：`SidebarNode.rowID`（`SidebarViewController.swift:2194-2202`）、`DocTabModel.rowID`（`Sources/App/DocTabModel.swift:131-139`，注释自称「同口径」）、`TabsModel.swift:400-405`。
- 解析：`SidebarViewController.openSelected`（`:924-938`）、`noteMoves`（`:1094`）、`applyOrder`（`:1131, :1134`）、`TabsModel.swift:428-431`。`BoardNote.rowPrefix`、`LibWebDoc.rowPrefix` 有常量，`"md:"` / `"img:"` 却是字面量。
- 应在一处：一个 `SidebarRowID` 枚举（`init?(string)` / `string`），见 F1。

**B8 `SidebarViewController.moveSelection` 自己又写了一遍 `SidebarOrder.fill`**（`:1918-1923`）
- 「按新顺序把这一组填回整份书库顺序」与 `SidebarOrder.fill`（`Sources/App/SidebarOrder.swift:18-23`）逐行同义；拖拽排序那条路就是调 `SidebarOrder.fill`（`SidebarViewController.swift:1129`）。上移 / 下移那一步（`:1904-1917`）也该做成 `SidebarOrder` 里的纯函数（注意：它对不连续的多选保持间隔，与 `SidebarOrder.move` 的「合拢」语义不同，要单独一个函数）。

**B9 Inspector 自己改模型，和阅读区 / AppModel 各一份，而且有一处行为不同**
- 改高亮颜色 / 画法：`InspectorViewController.recolor` / `restyle`（`:1175-1185`）与 `ReaderView+Actions.swift:283-287`（`restyleHighlight`，上面还有一份改色）逐字相同；删高亮 `:1147, :1169` 与 `ReaderView+Actions.swift:289-292` 相同。
- 删草稿纸：`InspectorViewController.swift:1512-1517` 与 `AppModel.removeScratchPad(in:id:)`（`AppModel+Scratch.swift:379-384`）**不一样**：Inspector 里是 `s.scratchLive = nil`，AppModel 里是 `scratchInkCancel(in:)`，且没有 `isBoard` 守卫（靠上游 `scratchRows` 不列画板兜着）。
- 应在一处：高亮的这三个操作放到 `DocSession`（模型），阅读区和 Inspector 都调它；删草稿纸一律调 `AppModel.removeScratchPad`。

**B10 单元格重复**
- 侧栏五种段头（`.section`、`.exerciseSection`、`.webSection`、`.boardSection`、`.noteSection`）每种都把同一段「`NSTableCellView` + subheadline 字体 + 约束」抄了一遍：`SidebarViewController.swift:686-699, 734-747, 751-765, 766-780, 784-809`。应抽一个 `sectionCell(title:tip:)`。
- 「行尾圆形进度 + 百分比，按 "100%" 量宽」两份：`DocRowCell`（`SidebarViewController.swift:2207-2273`）与 `EntryCell`（`WorkspacesWelcomeView.swift:270-350`，注释自称「同书库侧栏 `DocRowCell` 的样子」）。可抽一个 `DownloadProgressAccessory` 视图（`WorkspacesWelcomeView` 为离屏样张只编单文件，抽出后样张脚本多编一个文件即可）。

**B11 工具栏 item 工厂三份，弹出框开关逻辑三份**
- `button` / `toggleButton` / `popoverButton`：`ReaderWindowController.swift:1206-1217, 1256-1271, 1360-1375`（后两者只差 `setButtonType(.pushOnPushOff)` 与 `isBordered`）、`AIPanelWindowController`（`AuxWindows.swift:251-288`）、`RefWindowController`（`RefWindowController.swift:220-257`，注释自称「同 `ReaderWindowController.popoverButton`」）。`RefWindowController.popoverButton` 里还夹着只属于「目录」那一枚的逻辑（`:250, :255`），于是「选书」那枚建完又改回 `isEnabled = true`（`:203`）。
- 「再点一次就关」的弹出框：`ReaderWindowController.present(_:from:)`（`:1771-1794`）、`RefWindowController.showPicker` / `showContents`（`:274-296`）。
- 应在一处：一个 `ToolbarItems` 工厂（图标尺寸作参数）+ 一个 `PopoverToggle`。

**B12 通用小部件散落在各功能文件里**
- `ClosureMenuItem` 定义在 `Reader/ReaderBubbleViews.swift:534`；`WorkspacesWelcomeView` 又自带一份 `ActionMenuItem`（`:353-365`，为离屏样张单文件编译）。
- `ClosureButton` 定义在 `InspectorViewController.swift:1743-1753`，但 `AI/AgentQueueView.swift:73` 等区外也在用；`FlippedStackView` / `MenuFeeder` / `InspectorCard` 同理（`:1756-1765`）。
- `ButtonActions`（`Reader/ReaderView+Menus.swift:208-219`）靠 `objc_setAssociatedObject` 挂到按钮上，`ToolbarPanels.swift:518-520` 也这样用；同样的事 `ClosureButton` 一行就能做。
- `FlippedView` 有全局一份（`Reader/ReaderBubbleViews.swift:58`），`QuickOpenController` 里又嵌了一份同名类（`:124-126`）。
- 应在一处：收进一个公共文件（如 `Sources/Window/Common/AppKitHelpers.swift`），删掉 `ButtonActions` 与嵌套的 `FlippedView`。

**B13 侧栏里的两对镜像代码**
- `outlineViewItemDidExpand` / `outlineViewItemDidCollapse`（`SidebarViewController.swift:249-275`）除了 insert / remove 完全对称，合成一个 `noteExpansion(_:expanded:)`。
- 删画板 / 删网页的确认框（`:1417-1432` 与 `:1467-1480`）文案、按钮、sheet 写法相同，只差最后调用哪个 `trash…`。

**B14 `WorkspaceWindows.register` 的「后开窗口补摆一次」与 `$documents` 订阅体相同**（`WorkspaceWindows.swift:106-113` 与 `:145-151`）：都是「`workspaceDocumentsChanged` + `broadcastLibrary` + `broadcastDocs`」，抽成一个 `applyDocuments(to:)`。

**B15 两个目录弹出面板**：`TOCPanelController`（`ToolbarPanels.swift:96-130`）与 `NoteTOCPanelController`（`:134-167`）版式代码相同（根视图尺寸、标题、列表摆位），只差里面装哪种目录视图。

**B16 「全 App 一扇」的窗口控制器各写一套 `shared` + `show()`**（低优先级）：`SettingsWindowController`（`AuxWindows.swift:8-24`）、`AIPanelWindowController`（`:96-117`）、`WorkspacesWindowController`（`WorkspacesWindowController.swift:13-26`）、`SearchIndexWindowController`（`SearchIndexWindow.swift:9-23`）；后两者的 frame 记忆名字符串还各写了两遍（`SearchIndexWindow.swift:20, 56`）。

---

## C. 体量

**超过 800 行的文件**

| 文件 | 行数 | 拆法（按职责） |
|---|---|---|
| `Sidebar/SidebarViewController.swift` | 2356 | 见下 C1 |
| `ReaderWindowController.swift` | 1893 | 见下 C2（CLEANUP-NOTES 里标「待看」） |
| `Inspector/InspectorViewController.swift` | 1773 | 见下 C3 |
| `QuickOpen/QuickOpenController.swift` | 837 | 见下 C4 |

**超过 80 行的函数**（脚本 + 手工核对）

| 位置 | 行数 | 怎么拆 |
|---|---|---|
| `SidebarViewController.outlineView(_:viewFor:item:)` `:677-826` | 150 | 段头抽 `sectionCell`（B10），每种 kind 一个 `cell(for…)`，放进 `SidebarCells.swift` |
| `SidebarViewController.buildDocMenu` `:1671-1761` | 91 | 拆成「服务器下载那一组」「排序 / 分组」「文件位置」「关联 / 删除」四个小函数 |
| `SidebarViewController.menuNeedsUpdate` `:1149-1232` | 84 | `.exercise`、`.noteFolder`、`.image` 三个分支各抽成 `buildExerciseMenu` / `buildNoteFolderMenu` / `buildImageMenu`（同已有的 `buildNoteMenu` 写法）；`:1185` 那个只当作用域用的 `do { }` 去掉 |
| `WorkspacesWelcomeView.init` `:55-148` | 94 | 左栏（图标 / 按钮 / 状态）与右栏（材质 + 表格）各一个 `make…` |
| `InspectorViewController.loadView` `:97-179` | 83 | 分段控件、列表、目录页三块各一个 `install…`；目录页回调随 C3 移进目录页控制器 |
| `ToolbarPanels.ServerPanelController.viewDidLoad` `:374-455` | 82 | 二维码区 / 地址行 / 设备与统计区各一个 `make…` |
| `QuickOpenController.init` `:138-219` | 82 | 面板外壳（玻璃 + 裁剪）、输入行、范围按钮、结果表各一个 `make…`，随 C4 进视图类 |

接近 80 行、应顺手处理的：`ReaderWindowController.buildPanes` `:376-455`（80）、`SidebarViewController.reload` `:340-417`（78，建树部分移走后自然变短）、`ReaderWindowController.refreshToolbarStates` `:1281-1351`（71，见 D6）、`ReaderWindowController.init` `:84-150`（67）。

**C1 `SidebarViewController` 拆法**（在 CLEANUP-NOTES「建树 / 行视图 / 拖拽 / 右键菜单」基础上给出行号）
1. 建树（纯数据，可测）`:329-439`（`docsInOrder` / `webDocsInOrder` / `reload` 的建节点部分 / `noteChildren`）→ `SidebarTree.build(…) -> [SidebarNode]`，输入是工作区的快照值，不碰视图。`SidebarNode`（`:2141-2203`）一起挪到 `SidebarNode.swift`。
2. 展开记忆 `:176-275` → `SidebarExpansionMemory`（UserDefaults 读写 + 键规则，`convertToImported` 里的键改写 `:1564-1568`、`expand` `:1594-1603` 也归它）。
3. 行视图 `:675-899` + `DocRowCell` `:2205-2273` → `SidebarCells.swift`。
4. 选中 / 定位 `:441-514, 901-962`。
5. 拖拽 `:964-1145` → `SidebarViewController+Drag.swift`。
6. 右键菜单 `:1147-1925`（约 780 行，全文件最大的一块）→ `SidebarMenus.swift`，按条目种类一个构建函数；弹窗 `:1926-2045` 改用 B4 的公共弹窗。
7. 离线副本提示 `:2047-2123` → 工作区一级的 `MirrorNoticeModel`（见 D5 / G5），侧栏只订阅结果。
8. 快速查看 `:2275-2339` → 单独扩展文件。
9. 行错位核对 `:516-603` → 删除或只留 `#if DEBUG`（A12 / D12）。

**C2 `ReaderWindowController` 拆法**
1. 主类：建窗 / 懒建界面 / 切标签 / 生命周期 / 结清（`:1-466, 756-822`，约 500 行）。
2. `ReaderWindowController+Toolbar.swift`：`ToolID`、建工具栏、补插新 item、代理、item 工厂、`refreshToolbarStates`、`validateToolbarItem`、工具栏动作、弹出面板（`:1036-1430, 1744-1823`，约 480 行）。
3. `WorkspaceMenuController`（`NSObject, NSMenuDelegate`，持有 `workspace` 与窗口）：工作区菜单 + 服务器同步那几个动作与确认框（`:1485-1742`，约 260 行）。它和窗口的关系很弱，独立成类更清楚。
4. `ReaderWindowController+Menu.swift`：响应者链上的 `@objc` 菜单动作 + `validateMenuItem`（`:619-684, 1846-1883`）。
5. `ReaderWindowController+Notes.swift`：笔记相关动作与小窗（`:862-966, 1431-1473`）；`presentImportReport` 的文案拼接抽成纯函数（F13）。
6. 窗口位置记忆（`:303-362`）→ 一个小类型 `ReaderWindowFrameStore`；「始终显示标签栏」（`:207-236`）→ `TabBarPreference`。

**C3 `InspectorViewController` 拆法**（CLEANUP-NOTES 已定「每页一个子控制器」，补行号）
- 信息 `:917-965`、目录（在 `loadView` 里的回调 `:130-168` + `fillTOCMenu` `:381-415` + `refresh` 的 `.contents` 分支 `:451-471`）、笔记 `:967-1548`（580 行，内部再按分区：文字 / 高亮 / 图片 / 书签 / 回顾 / 笔迹 / 草稿纸）、关联 `:615-766`、今天 `:500-613`、Agent `:768-815`。
- 滚到哪建到哪的分批列表 `:817-887` → 可复用的 `LazyListPager`，各页共用。
- 小部件 `:1550-1656` 与 `InspectorCard` / `ClosureButton` / `FlippedStackView` / `MenuFeeder` `:1659-1765` → 公共文件（B12）。
- 拆完后 `lastSignature` 这类「手动作废」（D13）由各页自己管。

**C4 `QuickOpenController` 拆法**：视图（面板外壳、`layoutContent`、`HeaderCell` / `Cell`，约 350 行）→ `QuickOpenPanelView`；数据（`light` / `heavy` / 正文索引、`heavyCache`、`fieldsMemo`、`reload` / `updateContent`，约 200 行）→ `QuickOpenSource`（可测，见 F10）；控制器只留键盘、开关、`open`。

---

## D. 补丁式写法（每条给出应有的机制与把握）

**D1 编辑菜单「广播给所有阅读区、各自认领」**（`MainMenu.swift:341-391` 发 `.readerCut/.readerPaste/.readerDelete/.readerCopy/.readerSelectAll/.readerUndo/.readerRedo`；接收方 `ReaderView+Input.swift:44-61` 每个阅读区都收、再看 `isActiveWindow`；`ScratchPadNSView.swift:206-213` 同样）
- 这正是 `PITFALLS.md:208-210` 禁止的「发通知让各窗口认领」，只是菜单这一块漏改了。注释的理由「阅读区是纯 SwiftUI、不在响应链上」（`MainMenu.swift:154`）已经不成立。
- 应有的机制：在 `ReaderWindowController`（它本来就在 key 窗口的响应者链上）实现 `cut:` / `copy:` / `paste:` / `delete:` / `selectAll:` / `undo:` / `redo:` 与对应的 `validateMenuItem`，转给自己窗格里的阅读区 / 草稿纸；菜单项改成 `target = nil` 的标准动作。文本框、Markdown 编辑区、网页在链上更靠前，会先接住，于是「先试响应者链，没人接再发通知」的分流和 `MenuActions.textEditingHasFocus` 都可以删。撤销菜单标题同理由窗口按本标签的撤销栈给出。把握：高。

**D2 Inspector 请阅读区弹编辑框也是广播**（`InspectorViewController.swift:1066-1070, 1206-1209` 发 `.textNoteEdit` / `.imageNoteEdit` / `.imageNoteView`；接收方 `ReaderView+Input.swift:63-75` 所有阅读区都收、按 `sessionID` 过滤）
- 应有的机制：Inspector 和阅读窗格同属一扇窗口，由 `ReaderWindowController.buildPanes` 给 Inspector 一个闭包（`onEditNote` / `onViewImage`）直连 `readerPane?.readerView`。把握：中高。

**D3 平板请求「广播 + 各窗口认领再清空」**（`ReaderWindowController.swift:577-601`：每扇窗口都订阅 `app.$padOpenDocRequest` / `$padBoardRequest`，`tabs.owns(req.sessionID)` 的那扇认领并置 nil）
- 应有的机制：`AppModel` 收到请求时已经知道 `sessionID`，用一次查找（`AppDelegate` / `workspace.readers` 找装着这个会话的窗口）直接调它的 `tabs.open` / `openBoard`。`AppModel.swift:636-638` 的注释还在说「由那个窗口的 ContentView 认领」。把握：中高。

**D4 「最近的工作区不见了」靠全局属性 + key 窗口认领**（`ReaderWindowController.swift:1006` 写 `WorkspaceRegistry.shared.missingRecentName`；`SidebarViewController.swift:117-120, 2008-2016` 每扇窗口的侧栏订阅 `registry.objectWillChange`，`isKeyWindow` 的那个弹框）
- 应有的机制：`openRecentWorkspace` 自己就有窗口，当场弹 sheet（启动页 `openLocal` 就是这么做的），删掉 `missingRecentName` 与 `checkMissingRecent`。连同 B3 一起收口。把握：高。

**D5 工作区一级的事在每个标签窗口里各做一遍**（违反 `STRUCTURE.md` 「工作区一级变化的分发都在 `WorkspaceWindows`」）
- 侧栏：插盘时每扇窗口的侧栏都 `workspace.refreshLocalFileFlags()`（`SidebarViewController.swift:161-169`）；每次切走 App（`:160`）、加删书（`:145-151`）每扇都 `refreshNotice()`，后者会在后台跑 `autoPushToMirror`（会写库，见 G5）。
- 窗口：`observeDeletePrompt`（`ReaderWindowController.swift:1611-1620`）每扇都订阅 `ServerSyncCoordinator.$status`，靠 `claimDeletePrompt` 先到先得。
- 应有的机制：放进 `WorkspaceWindows.observeWorkspace`（或工作区自己的模型）订阅一次，结果发给 `preferred` 那扇 / 各侧栏只订阅结果。把握：中高。

**D6 工具栏状态「什么信号都刷一遍」+「校验和推送两边都写」**（`ReaderWindowController.swift:481-510, 1281-1351, 1798-1823`）
- `refreshToolbarStates` 挂在 `tabs.objectWillChange`（经 `refreshTitle` `:550`）、参考窗、跳转历史、咨询 AI 三个发布者、`UserDefaults` 任何变化、Inspector 开合、切页上；同时 `validateToolbarItem` 又按同样的条件算一次（缩放组注释明说「走不走这条校验只能真机看——所以启禁两边都写」`:1229-1231, 1284`；`contents` 的条件在 `:1317-1319` 与 `:1801-1802` 各写一遍）。这正是 `APPKIT-REWRITE-PLAN.md` §1 第 1 条当初要根除的「挂七八个信号」。
- 应有的机制：带视图的 item 用 `NSToolbarItem` 子类重写 `validate()`（Apple 文档给带自定义视图的 item 的标准做法），所有启用 / 按下态都只走 `validateToolbarItem` 一条路；只有图标真要换的（夜间、工作区）各订阅自己那一个来源。把握：中。

**D7 校验函数里改界面**（`ReaderWindowController.swift:1811-1818`：`validateToolbarItem` 每轮事件循环都把搜索词写回输入框）
- 应有的机制：订阅搜索词的来源（会话 / 窗格的搜索词发布者），不在编辑时再写回。把握：中。

**D8 为一两个偏好键监听整个 `UserDefaults.didChangeNotification`**（`ReaderWindowController.swift:130-133, 506-509`；`ToolbarPanels.swift:254-256`；`AuxWindows.swift:164-167`）
- `ReaderWindowController.swift:337-338` 自己的注释就记着「全 App 十几处在听它，每个标签窗口自己就有两处」，于是存一次窗口位置要唤醒所有窗口刷工具栏，才有了 `scheduleSaveFrame` 的 0.4 秒合并。
- 应有的机制：对具体的键做 KVO（给 `UserDefaults` 加 `@objc dynamic var nightMode` 之类，用 `UserDefaults.standard.publisher(for: \.nightMode)`），只在那个键变时触发。把握：高。

**D9 懒建界面靠「取值时顺手建」+ 三个兜底入口**（`ReaderWindowController.swift:58-74, 461-464` 四个属性的 getter 里调 `realizeChrome()`；另有 `beforeOrderIn` `:147`、`tabWillShow` `:196`、`windowDidBecomeKey` `:762` 三处调用）
- getter 带副作用，谁先碰到谁建，读代码时很难判断某处会不会触发建界面（例如 `validateMenuItem` `:1870` 读 `readerPane` 就可能建）。
- 应有的机制：上屏前唯一入口（`beforeOrderIn` 已覆盖所有上屏方式），属性 getter 不再有副作用；后台标签上的命令改为操作模型（`tabs`），确需界面的地方显式调用一次。把握：中。

**D10 Inspector 开合状态三处镜像**（`ReaderWindowController.swift:432, 443-452, 704-727`）：`setInspector` 和 KVO 回调都在写 `chrome.inspectorOpen`（无人读，A1）、都在刷工具栏。KVO 是唯一真源，`setInspector` 里那两行删掉即可。把握：高。

**D11 靠「下一拍 / 延时」凑时序**
- `revealInSidebar`：展开后 `DispatchQueue.main.async` 再滚（`ReaderWindowController.swift:656`）；`SidebarViewController.prepareToShow` 同样异步定位（`:326`）。应有的机制：展开后 `outline` / 视图 `layoutSubtreeIfNeeded()` 再同步滚动。把握：中。
- `newTab`：「新标签切过来的那一下系统还在换 key 窗口」，于是下一拍才弹 ⌘P（`:847-848`）。应有的机制：在新那扇窗口上记一个「露面后弹快速打开」的标记，在它的 `windowDidBecomeKey` 里弹，不赌次序。把握：中。
- 拖完排序异步重建（`SidebarViewController.swift:997-1003`）、`QuickOpenController.refreshShadow` 当场一次 + 下一拍再一次（`:520-525`）。把握：低（系统行为限制，可保留但要写清依据）。

**D12 侧栏整棵重建派生出的补丁**（根因见 CLEANUP-NOTES 二.1）
- 用户刚点三角时推迟 0.45 秒再重建（`SidebarViewController.swift:291-299`，`lastUserToggleAt` `:47, :243`）；停手 0.5 秒核对行位置、错了就再整棵重建一次「兜底」（`:516-569`）；`setNotice` 没变不重建（`:2088-2093`）；`refreshExerciseDoneRows` 就地改（`:645-673`，已在二.1）。
- 应有的机制：二.1 的按段订阅 + 按节点身份增量更新（`NSOutlineView` 的 `insertItems` / `removeItems` / `reloadItem`）之后，这些全部删除；行叠在一起若仍出现，再按根因修，而不是靠「检测到就重建」。把握：高（这是补丁这一点）。

**D13 Inspector 用字符串签名 + 一堆脏标记手动作废**（`lastSignature = ""` 出现在 `InspectorViewController.swift:314, 374, 423, 665, 912, 958, 1357, 1483`，另有 `"links|none"` `:639-641`；脏标记 `todayDirty` / `todayShown` / `linksShown` / `linksToken` / `inkSummariesStale` / `inkLoadToken` / `allReviewsCache`，`:46-48, 503, 618-620, 72`）
- 应有的机制：随 C3 每页一个控制器，各自持有自己的数据与「上次显示的内容」，换页不再需要外面去清别人的签名。把握：中。

**D14 离线副本提示用 GCD + 三个标记串行化**（`SidebarViewController.swift:57-62, 2049-2116`：`noticeBusy` / `noticePending` / `noticeEpoch`）
- 应有的机制：一个可取消的 `Task`（新请求取消旧的，卷变化也取消），结果回主线程时检查 `Task.isCancelled`；并按 D5 挪到工作区一级。把握：中。

**D15 手动 `objectWillChange.send()` 催界面**（`SidebarViewController.swift:1838`，注释「保持离线」的标记也要跟着去掉）：应由 `ServerSyncCoordinator` 在改了「保持离线」时自己发布，侧栏订阅它（下载进度就是这么做的，`:136-139`）。把握：中。

**D16 侧栏直接改开着的会话里的数组**（`SidebarViewController.renameBoard` `:1484-1495` 写 `tab.session.scratchPads[i].title`）：界面层伸进别的标签的会话。应有的机制：`WorkspaceManager.renameBoard` 一处负责「库 + 开着的会话」，或会话订阅工作区的画板列表。把握：中。

**D17 `WorkspaceWindows.register` 的「合并到下一拍」**（`WorkspaceWindows.swift:99-114`）：为冷启动恢复 N 个标签只广播一次而攒 `pendingSnapshot`。可以接受，但应与 B14 合并成一个函数，并写清为什么不能用订阅本身（`$documents` 只在第一扇登记时订阅）。把握：低。

---

## E. 注释 / 文档与代码不符

代码注释：
1. `ReaderWindowController.swift:619-623` 说「侧栏 / Inspector 的开合用分栏控制器的系统动作（`toggleSidebar:` / `toggleInspector:`）…都不在这里」，紧接着 `:628-629` 就定义了 `toggleSidebarPane:` / `toggleInspectorPane:`；`MainMenu.swift:180-181` 与 `PITFALLS.md:214-215` 都明确说不能用分栏控制器的动作。注释与代码、文档三方矛盾。
2. `ReaderWindowController.swift:404-409` 整段讲「三段都要关掉 `NSHostingController` 的尺寸传播…只能逐个设」，后面并没有对应代码（三段早已是 AppKit 控制器）。孤立注释，删。
3. `ReaderWindowController.swift:370`「各装一个 `NSHostingController`」；`:94`「SwiftUI 那边照旧遵守」；`:105-106`「SwiftUI 显示每张页图都要经 `_SwiftUIProxyImage`」（结论仍对，但描述的是旧架构）；`:21-25` `ContentView` / `RootView` / `isStrayWindow` 的历史。
4. `ReaderWindowController.swift:293-295`「四个页签（信息/目录/笔记/AI）」——现在是 7 个（`InspectorTab`：`ReaderSupportTypes.swift:207`）。
5. `ReaderWindowController.swift:567` 函数名 `observeMenuCommands`：里面已经没有菜单命令（只有 `.openMarkdownNote` 和平板请求），应改名。
6. `ReaderWindowController.swift:1487-1489` 工作区菜单「发通知过去（见 `SidebarView` 里接住的那四条）」——现在是直接调本窗口侧栏（`:1733` 的注释自己也这么说）。
7. `ReaderWindowController.swift:1796-1797` `validateToolbarItem`「顺带刷新图标…不必再各挂一条订阅」——函数里不刷新任何图标，图标在 `refreshToolbarStates`，订阅也挂了一堆。
8. `ReaderWindowController.swift:1356-1359`「外观可能略有出入…只能真机看；退路是改成浮层」——早已定型的猜测，删。
9. `MainMenu.swift:154-156`「阅读区是纯 SwiftUI、不在响应链上」、`:363-364`「SwiftUI 还可能在窗口上挂一个 `UndoManager`」——阅读区早已是 AppKit（见 D1）。
10. `AuxWindows.swift:91-93`「内容（WebView、查找条、空态）仍全是 SwiftUI」——内容是 `ConsultPanelNSView`（`:146`，AppKit）。
11. `SidebarViewController.swift:5-13` 类注释：「行级拖拽一概没有…只接受从 Finder 拖 PDF 进来」——同文件 `:88-97, 964-1145` 就是同组拖拽排序与把笔记拖进目录（`SIDEBAR-DRAG-PLAN.md`）。
12. `SidebarViewController.swift:2027-2029` `presentTrash` 上方讲「认领一条弹面板的通知…key 窗口认领」——现在是窗口直接调用，没有通知。
13. `SidebarViewController.swift:2153` `case image`「点了用系统快速查看打开，不开标签」——2026-12-03 起单击开成标签（`:914` 与 `:2275` 的注释是对的）。
14. `InspectorViewController.swift:4-5`「顶部系统分段切『信息 / 缩略图 / 目录 / 笔记 / Agent』」——少了「关联」「今天」（下面两行才补）。
15. `DocPickerController.swift:6`「选中交给 `TabsModel.open`」——现在只给参考窗用，选中交给 `RefWindowModel.load`；`RefWindowController.swift:200`「与标签栏『+』同一个 `DocPickerController`」——标签栏「+」2026-11-28 起弹 ⌘P。
16. `QuickOpenController.swift:102-103`「菜单发的通知只有 key 阅读窗认领」——菜单早已走响应者链（理由应改成「面板是 key 时阅读窗口不在响应者链上」）。
17. `QuickOpenController.swift:527`「离屏测试直接调它」——`spike/` 里没有任何快速打开的离屏测试（`grep -l QuickOpenController spike/*` 为空；`QUICK-OPEN-PLAN.md:71` 说样张在会话临时目录，没留下来）。
18. 区外注释指向本区已改名 / 已搬家的东西：`UniReaderApp.swift:371`、`TabsModel.swift:501` 写 `ContentView.decideInitialContent`（现在是 `ReaderWindowController.decideInitialContent`）；`AppModel.swift:636-638` 写「由那个窗口的 ContentView 认领」（现在是 `ReaderWindowController.observeMenuCommands`）。

文档：
19. `docs/agents/PITFALLS.md:205`「`isTerminating` 守卫（窗口在 ⌘Q 时也会走关闭路径）」——与 `ReaderWindowController.swift:782-787` 的结论相反（AppKit 退出不发 `windowWillClose`，所以退出时由 `applicationShouldTerminate` 逐扇调 `shutdown()`）。PITFALLS 这条是 SwiftUI 时代的。
20. `docs/agents/STRUCTURE.md:33`「设置窗六页」——`SettingsTab` 现有 7 页（`general, tablet, reading, servers, shortcuts, agent, diagnostics`，`SettingsView.swift:6`）；同行「允许 SwiftUI 的两处之一」与 `AGENTS.md` 红线②（现在只剩设置窗一处）矛盾。
21. `docs/APPKIT-REWRITE-PLAN.md:13`「SwiftUI 只剩两处」（同上，已是一处）；`:20` 与 `:222`「Inspector 顶部分段第五页『Agent』」——现在是第 7 段。
22. `docs/NATIVE-TABS-PLAN.md:13`「`front` 在 `windowDidBecomeKey` → `cameToFront` 里更新」——`tabWillShow` 也会调 `cameToFront(…, recordHistory: false)`（`ReaderWindowController.swift:199`），后者正是为「App 不在前台时切标签不发 didBecomeKey」加的，文档漏了这一路。

---

## F. 可测性（没有测试的纯逻辑，及该从视图里抽出来的）

现有覆盖：`SidebarOrder`（`spike/sidebar-order-test.swift`）、`QuickOpenMatch`（`spike/quick-open-match-test.swift`）、`TOCMerge`（`spike/toc-merge-test.swift`）、`NavHistory`、`MarkdownOutline`、`ReviewFilter`、`ExerciseGroupNode`。下列类型在 `spike/` 里一次都没出现：`SidebarViewController`、`SidebarNode`、`InspectorViewController`、`TOCOutlineView`、`ThumbnailListNSView`、`DocPickerController`、`QuickOpenController`、`QuickOpenItem`、`WorkspaceWindows`、`ReaderTabGroups`、`MainMenu`、`TOCReviewActions`、`DiagnosticLogExport`（逐个 `grep -l <名字> spike/*.swift`）。

1. **侧栏选中键**（B7）：抽成 `SidebarRowID` 后测：各种 kind 拼出来再解析回来一致；`"md:"` 后面带冒号的笔记路径不被截断；非法前缀返回 nil。
2. **侧栏建树**（C1-1，`SidebarViewController.swift:340-398`）：没有分组时只有一个以工作区名为题的段；有分组时「未分组」在最前且为空就不出现；笔记源只在 `hasAnything` 或是引用源时出现；画板 / 网页段为空也出现；习题段没题时不出现；日程行只在有库时出现。
3. **网页排序**（`:334-338`）：按 `createdAt` 新的在前，相同时保持原顺序。
4. **上移 / 下移**（B8，`:1891-1924`）：挪进 `SidebarOrder` 后测：跨分组多选 `canMove` 为假；顶 / 底边界；不连续多选保持间隔；结果用 `fill` 填回全局顺序后其他分组不动。
5. **展开记忆的键**（`:1564-1568, 1594-1603`）：转为导入时 `"<源>:<子目录>"` 改写成 `"workspace:<目录名>/<子目录>"`；`expand` 把每一级祖先都加进去。
6. **卷路径匹配** `noticeOn`（`:2106-2116`）：`/Volumes/A` 不应匹配 `/Volumes/AB/x`；`vol == nil` 时返回真。
7. **笔记拖进目录** `noteMoves`（`:1091-1099`）：混入非笔记 / 跨源返回空；已在目标目录的被滤掉。
8. **「已做」就地更新的结构比对** `refreshExerciseDoneRows.walk`（`:657-669`）：结构不同返回假（交给整棵重建），只有 `done` 不同时只报那几行。（二.1 做完后这段可能整体删除，那就不用测。）
9. **启动页行表** `WorkspacesViewController.rebuild` / `item` / `displayPath`（`WorkspacesWindowController.swift:156-221`）：抽成「最近列表 + 账号 + 每台服务器状态 → 行」的纯函数后测：空列表的提示行、服务器标题「名字 · 主机:端口」、缓存目录里的显示「Local copy」、家目录缩成 `~`。
10. **快速打开**（C4）：`move` / `jumpSection`（`QuickOpenController.swift:648-664`）的循环下标与跳组；`cap` / `browse`（`:405-483`）各组条数上限与「选了范围就全列」；`reveal` 的滚动目标（`:445-460`，组头吸顶时第一行连组头露出）。
11. **目录树**：`TOCOutlineView.buildTree`（`TOCOutlineView.swift:108-146`，按深度还原树的栈算法）与 `track`（`:159-184`，「页码 ≤ 当前页里最大的，并列取先序靠后」）抽成纯函数测；书签插位已由 `TOCMerge` 测，但「插位之后还原成树」没测。
12. **Inspector**：`progressText`（`InspectorViewController.swift:919-923`，页码夹在 1…页数、百分比四舍五入）；回顾排序（`:1279-1285`：期号 → 书名本地化比较 → `ReviewMark.before`）；关联页分组（`:686-711`：本页批注链出的、链到本页的要排除本书本页批注、链到本书的要排除已在「本页」里的）。这些都夹在建视图的函数里，应先抽出返回数据的函数。
13. **导入报告文案** `ReaderWindowController.presentImportReport`（`:930-966`）：抽成「报告 → (标题, 正文)」的纯函数，测空导入、合并、缺图、断链、`converted` 三种值各出哪几行，最多列 8 条。
14. **标题 / 副标题** `refreshTitle`（`:524-544`）：抽成纯函数测网页标题的回退顺序（报上来的 → 记住的 → 网页名；与网页名相同时副标题写「网页」）。
15. **工具栏补插位置** `adoptNewToolbarItems`（`:1086-1119`）：给定现有 id 列表与「已补过」集合，算插入下标；测用户拖走过的不再补回、Agent 两枚接在平板 / 参考窗后面。
16. **菜单自检**：离屏建一次 `MainMenu`（`MainMenu.swift:16-33`），断言：没有两项占同一个快捷键；每个 `target == nil` 的自定义动作 `ReaderWindowController` 都实现了（防止改名后菜单永远灰着）。这类检查最适合放进将来的测试 target。

---

## G. 顺手看到的正确性问题

1. **删除失败时界面什么都不说**（把握：高）：`SidebarViewController.swift:1878` `for id in ids { self.workspace.trashDocument(id: id) }`、`:1429` `self.workspace.trashBoard(id: b.id)` 都丢掉了返回值；这两个函数归档失败时返回 `false` 并把原因写进 `lastError`（`WorkspaceManager+Trash.swift:350-378`，都标了 `@discardableResult`），而全工程没有任何地方订阅 / 显示 `lastError`（`grep -rn "\$lastError"` 为空）。同文件删网页（`:1477`）却会提示——三种删除三种处理。
2. **拖笔记进目录失败也不提示**（把握：高）：`SidebarViewController.moveNotes` `:1113-1116` 只写 `workspace.lastError`，不显示。
3. **「清除最近」永远可点**（把握：高，按 AppKit 规则）：`RecentMenuDelegate` `MainMenu.swift:468` 设 `clear.isEnabled = …`，但这个子菜单没关 `autoenablesItems`，目标 `MenuActions` 的 `validateMenuItem` 对它返回 `true`（`:428`），手动设的 `isEnabled` 会被覆盖。改法：在 `MenuActions.validateMenuItem` 里加 `clearRecents` 分支，或关掉这个子菜单的自动启用。
4. 同理 `AIPanelWindowController` 的「更多」菜单 `add(..., enabled:)`（`AuxWindows.swift:430-434, 449-456`）也不生效（目标没实现 `validateMenuItem`）。功能停用中，记一笔。
5. **在后台线程调 `@MainActor` 的 `WorkspaceManager`，而且每个标签各跑一遍**（把握：中）：`SidebarViewController.swift:2058-2076` 在 `DispatchQueue.global` 上调 `ws.mirrorDryRun` / `ws.autoPushToMirror`（`WorkspaceManager` 标了 `@MainActor`，这两个方法在扩展里继承主线程隔离，注释却写「在后台线程调用」；Swift 5 最低检查级别下不报错）。更要紧的是 D5：开着 N 个标签时，每次切走 App（`:160`）都会有 N 个后台任务同时对同一份离线副本跑 `autoPushToMirror`，而它会真的写副本库（`mirrorApplyFromSource`，`WorkspaceManager+Mirror.swift:274-287`）。`noticeBusy` 只挡住同一个侧栏自己。建议先确认 `mirrorApplyFromSource` 能否承受并发，再按 D5 / D14 改成每个工作区只跑一份。
6. **快速打开的重型缓存用对象地址当键**（把握：中低）：`heavyCache` 以 `ObjectIdentifier(ws)` 为键（`QuickOpenController.swift:64, 372-374`），先显示缓存、后台再核对。工作区关掉后地址可能被新的工作区复用，弹出瞬间会先显示上一个工作区的目录项 / 题目；条目也永不清理。改用 `workspaceId` 作键，并在工作区关闭时删掉。
7. `SearchIndexWindowController.reload`（`SearchIndexWindow.swift:109-113`）把 `try? SearchIndex.shared(...)` 的失败也显示成「No workspace is open」，提示与原因不符。
8. `TOCReviewActions`（`TOCReviewActions.swift:57-59, 72`）把 `replaceCustomTOC` 抛出的错误吞掉、只响一声；`:49, :110` 删除失败也只响一声。至少写日志或给一句提示。
9. `MenuActions.app` 是 `AppModel!`（`MainMenu.swift:289`），在 `install` 之前触发菜单动作会崩。可改成 `init` 注入。
10. **红线④可能被违反，需用户确认**（把握：中）：侧栏是玻璃底，段头文字用 `secondaryLabelColor`（`SidebarViewController.swift:690, 738, 755, 770, 792`），`iconCell` 的副标题与灰显（`:836, 839, 847`）、`DocRowCell` 灰显（`:2221, 2224`）同样；工具栏弹出面板（玻璃底）`StackPanelController.caption` 默认 `secondaryLabelColor`（`ToolbarPanels.swift:60`），`stateLabel` / `latency` / `inbound` / 设备图标 / 复制按钮 / 状态点（`:387, 432, 438, 508, 532, 469`）；`TOCOutlineView.swift:220` 坏条目用 `tertiaryLabelColor`。同一区里 `countCell`、`DocRowCell` 的进度字、`WorkspacesWelcomeView` 的段头、OCR 面板的链接都特意按红线④用了 `labelColor`，说明规矩没统一落实。「灰显 = 不可用」也许是有意的，需要用户定。
11. `WorkspacesWelcomeView.items` 的 `didSet`（`WorkspacesWelcomeView.swift:32-41`）按下标恢复选中：列表前面插入 / 删掉一行后，会选中另一个工作区。应按条目身份恢复。（把握：低）
