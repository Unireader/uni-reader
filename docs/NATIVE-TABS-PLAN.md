# 原生窗口标签方案（NATIVE-TABS-PLAN）

> 2026-11-28 立，取代 `archive/MAC-TABS-PLAN.md` 的「自建底部标签栏」（那份留作历史，§1 的「一个标签 = 从前的一个窗口」原则仍然成立）。
> 用户原话：「我确实觉得需要原生的那个 tab 了」「把原来底部的 tab，改成 window，每一个都是这样就好」。
> 依据：`spike/native-tabs` 分支上的实验包（同工作区阅读窗口 `tabbingMode = .preferred` + 同一个 `tabbingIdentifier`，
> 「在新窗口打开」改为 `addTabbedWindow`），用户实测认可观感与手感。
> 背景：macOS 没有可单独使用的系统标签栏控件（Tahoe SDK 头文件核过），系统标签只有 NSWindow 窗口标签这一种 = 一个标签一扇窗口。

## 现状摘要（2026-12-01 对照代码核对，2026-12-10 再核对一次）

- **形态**（§1）：一个标签 = 一扇 `ReaderWindowController` 窗口，窗口里只装一个 `DocTabModel`；标签栏由系统画。同一工作区的窗口共用 `tabbingIdentifier = "UniReader.reader.<工作区路径>"`（`ReaderWindowController.swift`）。底部自建标签栏（`TabBarNSView` 等）已整体删除。参考窗、Markdown 独立笔记窗是 `.disallowed`，不进标签组（§6）。
- **`TabsModel` 只装一个标签**（§10.3、§10.5）：`let tab: DocTabModel`（`Sources/App/TabsModel.swift`）；`activate(id)` 换成 `bringToFront()`；全项目 `tabs.active` 改 `tabs.tab`。§2 写的「新增应用级 `TabGroupRouter`」**没有照做**，实际是 `TabsModel.place(existing:load:)` 一处收口（`open` / `openMarkdown` / `openBoard` / `openSchedule` / `openWebDoc` / `openShared` 走它）（§9.1）。
- **一个工作区的全部标签 = `workspace.readers`**（§10.3、§10.5）：`Sources/Window/WorkspaceWindows.swift`。窗口建好就 `register`（先于建界面）、结清时 `unregister`；`front` 在 `cameToFront` 里更新，有两路调它：`windowDidBecomeKey`（同时给「返回」历史记离开的那一处），和切标签时的 `tabWillShow`（`selectedInGroup`——App 不在前台时切标签（链接 / MCP 打开）窗口不发 didBecomeKey，只靠前一路 `front` 会停在旧标签上；2026-12-10 起这一路也记返回历史：上一个标签离开的那一处下一拍再记、那时它已注销（被关掉）就不记，和 didBecomeKey 谁先到都一样，自测 `scheduleBack`）；`preferred`（front，关了就取屏幕上最靠前的）是「挑一扇来显示」的唯一规则（`showDocument` / MCP / 链接 / 习题 / 日程共用）；`$documents` / `$boards`、插拔盘（重算书在不在本机）、同步要确认删除（弹在 `preferred` 那扇）只在这里订阅一次再分发（清理方案第 69 项）。「返回」历史（⌘[ ⌘]）跨标签、并在这里（`TabNavGroup` 已删）。
- **切标签只走一条路**（§10.3）：`Sources/Window/ReaderTabGroups.swift` 用 KVO 观察每个标签组的 `selectedWindow` / `windows`，「旧 → 新」时调 `新.tabWillShow(after: 旧)`（`ReaderWindowController.swift`）：建界面（后台标签懒建，`realizeChrome`）→ 侧栏 / 阅读窗格 / Inspector `prepareToShow`（Agent `catchUp`）→ `adoptChrome(旧的快照)`。判断「前台标签」只用 `NSWindow.isSelectedTab`（`ReaderTabGroups.swift`）/ `ReaderWindowController.isFrontTab`。`ReaderNSWindow` 只留 `order` 一处兜底建界面。
- **窗口级状态**（§3）：侧栏 / Inspector 的开合、宽度、当前页在组内同步（切标签时从上一个标签抄）；Agent 对话按工作区记（`AgentPanelModel.chats(in:)` 等收 `WorkspaceManager`）；输入框草稿放 `AgentChat`；Agent 滚动位置是视图状态，随切标签从旧标签抄（快照里的 `agentScroll`）。
- **打开集的保存 / 恢复**（§4、§9.1）：`UserDefaults` 键 `tabs:<工作区路径>`（v2）；`persist()` 按系统标签组顺序收整个工作区；退出时先每个工作区存一次再置 `AppDelegate.isTerminating`（之后不写）；恢复时上次停的那项装进第一扇，左边的 `addTabbedWindow(.below)`、右边的 `.above`；其余后台标签懒建界面。
- **菜单走响应者链**（§10.3、§10.5）：`MainMenu.send` 的 `target = nil`，动作在 `ReaderWindowController` 上（`validateMenuItem` 管可用 / 勾选）。⌘W = 关标签（`performClose:`），⇧⌘W = `closeTabGroup:` 关整组；⌘N / ⌘T / 标签栏「+」同一个动作 `newTab`（空标签里弹 ⌘P 快速打开）。侧栏 / Inspector 开合用窗口上的 `toggleSidebarPane:` / `toggleInspectorPane:`，🔴 不能用分栏控制器的 `toggleSidebar:`（焦点在窗口本身时它不在响应者链上、菜单会变灰）。
- **硬规则**：① 🔴 装进组里另一扇窗口之后，调用方必须对「装着它的那扇」操作（`AppDelegate.controller(owning:)`）（§9.1）；② 🔴 退出时不能边关边存；③ 🔴 后台标签窗口要懒建内容（§4）；④ 「移到新窗口」「合并所有窗口」「显示所有标签页」用系统公开动作放进菜单，系统会不会再补一份重复项要在真菜单里看（§10.5）。
- **验收状态**（照原文，未改）：§10.5.1 记 2026-11-29 用户初步实测「感觉不错」，第 2 条（关最前面的标签）、第 5 条（菜单无重复、⇧⌘W 关整组）已确认，其余几条还没逐条确认。§9.1 / §9.2 两批用户实测通过；§9.6 标「待实测」。清单已登记在 `MANUAL-CHECKS.md` M-023。
- **已作废**：§7 分批与 §8 风险是立项时的计划；§10.1 的「补丁式写法」表是 §10 重构前的状况，现已收掉（`makeKey` 重写、`chromeSource`、`closedChrome`、`TabNavGroup`、`tabPeers`、37 个菜单通知名都已删）。
- **探针**：`spike/native-tabs-probe.swift`（切 / 关 / 移 / 合并的事件次序，结论可靠）、`spike/native-tabs-menu-probe.swift`（离屏模拟菜单弹出不可靠）。

### 核对发现（待用户确认）
- §2 的 `TabGroupRouter` 在代码里不存在（实际是 `TabsModel.place`）；已在 §2 原句后加注更正，§2 / §7 其余仍是立项方案，以本节为准。
- §9.6 的 `AgentChat.scrollSpot` 已按 §10.3 撤回，代码里已无此名，符合 §10.5。

---

## 1. 目标形态

- **一个标签 = 一扇 `ReaderWindowController` 窗口，窗口里只装一个 `DocTabModel`**。标签栏由系统画在工具栏下面。
- 同一个工作区的窗口用同一个 `tabbingIdentifier`（`UniReader.reader.<工作区路径>`），不同工作区不混进同一组。
- 底部胶囊 / 贴底标签栏（`TabBarNSView`、`TabBarMetrics`、两种形态切换、各页面为它让出的底部距离）**整体删除**。
- 系统白送的：拖动排序、拖出成独立窗口 / 拖回合并、「显示所有标签页」总览（`docs/TODO.md` 的「卡片总览」随之了结）、
  ⌃Tab / ⌃⇧Tab 切换、⌘W 关标签、「关闭其他标签页」「将标签页移到新窗口」「合并所有窗口」菜单项。

## 2. 核心做法：TabsModel 退化为「单标签」，开新标签改为开新窗口

现有跨模块记账全按 `DocSession.id` 走（`archive/MAC-TABS-PLAN.md §1` 那张表），一个标签一扇窗口后**这些一行不用改**，平板协议、MCP 对外接口不改。

改的是「在哪儿开」这一层：

1. `TabsModel` 保留类名与对外接口（避免 27 个文件 / 115 处引用全改），**不变式从「至少一个标签」收紧为「恰好一个」**；
   `tabs` 数组、`activate(offset:)`、`close(_:)`、`closeOthers`、`move`、`canCloseTab` 删除或退化。
2. 新增应用级的 **`TabGroupRouter`**（按工作区），所有 `open*` 的「已开着就切过去 / 当前空着就就地开 / 否则新开」三段统一走它：（2026-12-01 核对更正：没有建成单独的 `TabGroupRouter`，这套判定落在 `TabsModel.place`，见 §10）
   - 查找范围从「本窗口的标签」扩大到「**这个工作区的所有阅读窗口**」，命中就 `makeKeyAndOrderFront`（系统会把那个标签选中）；
   - 当前窗口空着 → 就地装；
   - 否则 → `AppDelegate.makeReaderWindow(…, tabbedInto: 当前窗口)` 新开一扇，装进新窗口的那个标签。
   - 现有 `open` / `openMarkdown` / `openBoard` / `openShared`（含「同目录共用一个标签」）/ `openSchedule` / `openWebDoc`
     六份几乎一样的三段代码收成一个 `place(existing:load:)`。
3. `AppDelegate.showDocument` / `showMarkdown` / `showBoard`（MCP 与 `unireader://` 共用的唯一入口）、平板 `openDoc`、⌘P、侧栏点选
   全部经 router，规则不变：已开着 → 切过去；否则开在 key 的那扇窗口所在组里。
4. 「同目录共用一个标签」（设置里三个开关）保留：共用标签 = 组里某扇窗口，`shareKey` 照旧挂在它的 `DocTabModel` 上，router 跨窗口查找。

## 3. 窗口级状态：哪些在组内同步

一个标签一扇窗口后，侧栏、工具栏、Inspector、Agent / AI 面板**每个标签各一份**。不处理的话切标签时这些会跳（实验包里已能看到）。

| 状态 | 建议 |
|---|---|
| 侧栏开合、宽度 | **组内同步**（同 Safari）：任一窗口改了，组里其他窗口跟着改；新开的标签继承 |
| Inspector 开合、宽度、当前页 | **组内同步** |
| Agent 面板的对话（现按 `windowID` 记，§13 多对话标签条） | **改按工作区记**：否则每开一个标签就是一个空的 Agent 面板 |
| AI 面板（内置网页，按 `windowID` 记宿主） | 按 key 窗口挂（`AIPanelDock` 现有做法），确认切标签时不重载网页 |
| 工具栏 | 系统按同一 identifier 同步「自定工具栏」的配置；开关态（画板 / 夜间等）本来就跟当前会话走 |
| 窗口位置大小 | 标签组统一，系统管 |
| 工具栏「返回」/ ⌘[ ⌘] 跨标签历史（`TabsModel+Navigation`） | 历史挪到组级（router 里按组存），「回到上一处」可以切回另一个标签 |

## 4. 打开集的保存与恢复

- 现状：`TabsModel.persist()` 按工作区存一份「标签顺序 + 活动项 + 共用标记」（`UserDefaults` `tabs:<路径>`，v2），
  `restoreTabs` 冷启动在一扇窗口里恢复（最多 8 个，只装活动的那个）。
- 改为：**保存时按系统标签组顺序**（`window.tabGroup.windows`）把这个工作区所有窗口收成一份列表，活动项 = 组里选中的窗口；
  恢复时第一项装进第一扇窗口，其余每项 `addTabbedWindow` 一扇。
- 🔴 **退出时不能边关边存**：退出过程中逐扇结清，列表会越存越短。沿用 `AppDelegate.isTerminating` 守卫（`persistOpenWindows` 已有同款）。
- 🔴 **后台标签窗口要懒建内容**：恢复 8 个标签 = 一次建 8 扇完整窗口（侧栏、Inspector、阅读窗格…）。
  标签栏只需要标题，所以后台窗口先只建壳（标题、`DocTabModel` 的 `stage`），**第一次被选中时**才建侧栏 / 阅读窗格等视图。
  这一条决定冷启动快不快，第一批就做。
- 同一工作区被拖成两组（两扇独立窗口各带若干标签）：第一版合并成一份列表、恢复成一组；要不要分组记，看实测再定。
- 关掉某工作区的最后一扇窗 → `clearSavedTabs` 照旧。

## 5. 删除与迁移的入口

| 原来 | 改为 |
|---|---|
| 底部标签栏 `+` / ⌘T 弹选文档弹窗 | ⌘T = 系统「新建标签页」→ `newWindowForTab` 开空标签，并在新标签里直接弹选文档弹窗 |
| 标签右键「关闭其他标签」 | 系统菜单项（标签上右键自带） |
| 标签右键「在侧栏中显示」 | 挪进菜单栏（文件 / 显示菜单），快捷键不变 |
| 标签右键「在新窗口打开」 | 系统「将标签页移到新窗口」；侧栏右键改名「在新标签页中打开」 |
| 标签栏形态切换（浮动 / 贴底）与对应设置 | 删除 |
| ⌘⇧[ ⌘⇧] / `activate(offset:)` | 交给系统的「显示上一个 / 下一个标签页」 |
| 各页面底部为标签栏让出的距离（`tabBarInset` / `scrollerLift`，约 12 处） | 删除，滚动条与内容到底 |
| 「⌘W 只剩一个标签时关窗口」 | 天然成立（⌘W 就是关这扇窗口 = 关这个标签） |

## 6. 不改的

- 平板协议、`docs/PROTOCOL.md`、服务器、安卓（安卓模式1 自己的标签页组照旧）。
- `DocTabModel` 的装载 / 落库 / 结清次序（`close()` 里那套）。
- 参考窗、Markdown 独立笔记窗口仍是 `.disallowed`，不进标签组。

## 7. 分批

1. **router + 单标签 TabsModel + 开新窗口**：所有打开路径改走 router；底部标签栏暂时隐藏不删。可实测「开、切、关、MCP / 平板打开」。
2. **恢复 / 保存 + 后台窗口懒建内容 + 退出守卫**。
3. **组内同步**：侧栏、Inspector、Agent 对话改按工作区、跨标签历史。
4. **删除底部标签栏**及其设置、让出的底部距离；菜单入口迁移（§5）。
5. 文档：`AGENTS.md` 文档地图、`docs/agents/STRUCTURE.md`、`archive/MAC-TABS-PLAN.md` 头部标注被本方案取代；`docs/TODO.md` / `HISTORY.md`。

每批编译 + 交用户实测后再进下一批。

## 8. 风险

- **冷启动与内存**：每个标签一整扇窗口的视图树。靠 §4 懒建内容兜住；第 2 批做完要量一次「恢复 8 个标签」的耗时与内存。
- **窗口级单例的假设**：`AIPanelDock`、`AgentPanelModel.noteKeyReader`、`QuickOpenController`、`WorkspaceRegistry` 的根窗口登记
  都默认「一个工作区通常一两扇窗」，现在会是十几扇。逐个过一遍查找逻辑（尤其「找 key 窗口，没有就第一扇」这类挑窗口规则）。
- **工具栏玻璃变色**（`PITFALLS.md`「工具栏」）：切标签 = 换窗口，不会改阅读区外框，预计不触发；实测时留意。

## 9. 实现记录

### 9.1 第 1 + 2 批（2026-11-28，`spike/native-tabs` 分支，用户实测通过）

- **打开**：`TabsModel` 只装一个 `DocTabModel`（`tabs` 数组保留、恒为一个元素，旁人照旧能遍历）；
  `open` / `openMarkdown` / `openBoard` / `openSchedule` / `openWebDoc` 收进 `place(existing:load:)`，`openShared` 同口径；
  `peers`（`AppDelegate.tabPeers`）= 同工作区全部阅读窗口、本组按标签左右顺序在前；`spawn` = `AppDelegate.spawnTab` 在本组新开一扇。
  `focusWindow` = 标签组 `selectedWindow` + `makeKeyAndOrderFront`（**App 不在前台时也要设 key**，否则前台一切过来系统把原来那扇选回去）。
- 🔴 **装进组里另一扇窗口之后，调用方必须对「装着它的那扇」操作**（`AppDelegate.controller(owning:)`）：
  `showDocument` / `showInWorkspace` / `showExercises` / `showSchedule` / MCP `open_document` 指定窗口那一支都改了。
  曾经漏掉 `showExercises`：`openExercises` 已切到另一扇，随后又对原窗口 `makeKeyAndOrderFront`，标签被切回去（习题链接不切标签）。
- **保存**：`persist()` 按组顺序收整个工作区的标签存一份（`tabs:<路径>` v2 不变）；关一个标签由剩下的窗口重存（`AppDelegate.forget`）；
  退出前 `applicationShouldTerminate` 先每个工作区存一次，再置 `isTerminating`（之后 `persist` 不写）。
- **恢复**：上次停的那项装进第一扇、立刻显示；它左边的各项 `addTabbedWindow(.below)` 插在它左边，右边的依次 `.above`（离屏实测：
  `.below` = 左、`.above` = 右；不 `showWindow` 也进组、选中项不变）。
- **后台标签懒建界面**：`ReaderWindowController(lazyChrome:)` 只建壳；`realizeChrome()` 建分栏 / 工具栏 / 工具栏状态订阅 / Agent 预加载。
  触发点 `ReaderNSWindow.beforeShow`：系统切标签先 `makeKey` 再 `order`，那时窗口还没露面（离屏实测）。
  `sidebarItem` / `inspectorItem` / `inspectorVC` / `readerPane` 取值处先 `realizeChrome()`——哪条路径先碰到就当场建，不会取到空值。
- 底部标签栏：第 1 批起不显示、不让底部距离（`showTabs = false`、`tabBarInset = 0`），代码第 4 批删。
  选文档弹窗改挂阅读区顶部正中、工具栏下沿往下弹。
- **⌘N / ⌘T / 系统标签栏「+」同一个动作**（`ReaderWindowController.newTab`，用户定「这两个作用应该是一样的」）：
  当前标签空着就地弹；否则本组新开一个空标签、下一拍在它上面弹（当场弹会被切标签抢走 key、面板随即收起）。
  弹的是 **⌘P 快速打开**（`QuickOpenController.show(for:)`，用户：「弹窗选择太少了…换成 cmd p 那个还可以模糊搜索」），
  选中项落进那个空标签；原来只列 PDF 的选文档弹窗（`DocPickerController.forTabs` / `docPickerPresented`）删除，参考窗选书仍用它。
  ⌘N 菜单名仍叫「新建窗口」（系统「优先使用标签页」时的惯例）。
- **退出耗时**（用户报「退出变慢」，打点实测）：3 扇窗口结清合计 17ms；慢的是服务器工作区「关闭后那一轮」同步约 1.9 秒
  （退出时先结清各窗 → 最后一扇关掉触发完整一轮推 + 拉 → `waitForQuit` 等它），改造前一扇窗口时同样如此，不是本方案引入的。
  用户随即定：加设置「退出前与服务器同步」、默认关（`SERVER-MODE-PLAN.md §13.13`）。

### 9.2 第 3 批（2026-11-28，用户实测通过）

- **切标签时侧栏 / Inspector 不跳**：`ReaderNSWindow.willShow`（`makeKey` 每次都调；`order` 只在还没露面时调）→
  `realizeChrome` + `adoptChromeFromFrontTab`：照**上一个成为 key 的标签**（`TabNavGroup.chromeSource`，须同一标签组）抄 ① 侧栏 / Inspector 开合
  ② 宽度（`setPosition` 绝对值）③ Inspector 当前页 ④ 侧栏展开状态（只展开 / 收起不同的那几个）+ 滚动位置（`SidebarViewController.ViewState`）。
  关掉最前面的标签时 `shutdown` 先留一份（`closedChrome` + 当时同组的其余窗口），给系统接着选中的相邻标签用。
  🔴 第一版按 `isVisible` 找来源、只在「还没露面」时抄，用户实测侧栏滚动 / Inspector 页 / Agent 都不同步：
  标签显示过一次之后切走，窗口 `isVisible` 仍是 true（离屏实测），切回它时根本不进来、找来源也会找到旧标签。
  另：Inspector 页签列表是异步订阅下一拍建的，刚建好的 Inspector 里 `show(tab:)` 会被 `guard tabList.contains` 挡掉——空着时当场建。
- **Agent 对话按工作区记**：`AgentPanelModel` 对外仍收窗口 id，进来经 `groupKey` 换成 `WorkspaceManager.agentChatKey`；
  每扇窗口建好就 `registerReader`（**先于建界面**）；上下文 / `@` 候选 / 工作区取这个工作区眼下最前面的标签（`frontReader`）；
  最后一个标签关掉才结束对话。各窗口的 Inspector 各建一份对话视图（模型共用）；输入框草稿与滚动位置 2026-11-29 起跨标签对齐，见 §9.6。
- **「返回」跨标签**：历史挪到 `WorkspaceManager.tabNav`（`TabNavGroup`：历史 + 回放中标记 + 最前面的标签），`TabsModel.navHistory` /
  `isNavigatingHistory` 转发过去；切标签（窗口成 key）时 `cameToFront` 从上一个标签记「离开的那一处」；关掉的标签不记；
  回放时那个标签还开着（同组任一扇）就 `focusWindow` 切过去，否则按内容重开。

### 9.3 第 4 批（2026-11-28）：删底部标签栏

- 删 `Sources/Reader/Pane/TabBarNSView.swift`（含 `TabChipView` / `HorizontalWheelScrollView`）、`TabBarMetrics.swift`（`TabBarStyle` / `TabBarItem`）、
  离屏样张 `spike/tabbar-look.swift`（随这一批删掉，仓库里已没有，git 历史可找回）；`ReaderPaneController` 里的标签栏装配、刷新、摆位、`tabBarInset` / `scrollerLift` 一并删，
  习题 / 日程 / 网页 / 笔架的底部让位不再设（这些视图的 `bottomInset` 属性当时留着、恒为 0，2026-12-06 清理方案第 56 项删掉）。`CapsuleMaterialView` 还有查找条等在用，留着。
- `TabsModel` 删 `close(_:)` / `closeOthers` / `move` / `activate(offset:)` / `canCloseTab`；文档 / 画板 / 习题被删时只退回空态（不替用户关窗口）；
  ⌘W = `performClose`。
- 「在侧栏中显示当前标签」菜单栏早就有（⌘⇧J），不用挪。5 条只给标签栏用的文案从两份 `Localizable.strings` 删掉。
- 偏好键 `tabBarStyle` 不再读，留在用户的 UserDefaults 里无害。

### 9.4 第 5 批（2026-11-28）：文档

`AGENTS.md` 文档地图加本方案；`docs/agents/STRUCTURE.md` 加「标签 = 系统窗口标签」一条、改窗格 / 返回历史两条；
`archive/MAC-TABS-PLAN.md` 头部标注被取代；`HISTORY.md` 归档。

### 9.5 新开标签慢（2026-11-28）

- 去掉草稿纸 0.16 秒淡入（用户要求）；建窗口改成先挂工具栏、再放界面（采样：`setToolbar:` 引发整窗重排）。
- 试过「每个工作区预建一扇备用窗口」让新标签秒开，用户实测否决并要求撤回：慢的不是开窗口（打开练习库就很快），是画板本身。

### 9.6 Agent 输入框草稿与滚动位置跨标签对齐（2026-11-29，待实测）

用户报：多个标签里的 Agent 对话，输入框和滚动条各管各的。原因是每个标签的 Inspector 各有一份 `AgentChatNSView`，
草稿在各自的 `NSTextView` 里、滚动位置在各自的滚动视图里（§9.2 当时注明过「草稿不跨标签」）。

- 共用的状态放在 `AgentChat`（对话本来就按工作区共用）：`composerDraft` / `composerMentions` + `composerRevision`，
  `scrollSpot`（贴底，或视口最上面那条的条目 id + 离视口顶的距离）+ `scrollRevision`。🔴 **不进 `@Published`**：
  每敲一个字 / 每滚一下都发 `objectWillChange` 会让每个视图整段刷新。
- 写：输入框每次改字（`textDidChange`，含 `@` 选文件、发送清空、别处放进来的话）记一次；对话记录**用户**滚动
  （`noteScrolled`，`adjustingScroll` 时不算）且窗口是 key 时记一次。
- 读：视图所在窗口成为 key（切到这个标签）时对齐——草稿当场装（组字中不动）；滚动位置下一拍再对（系统切标签先 `makeKey` 再摆出窗口），
  钉的那条还没建视图就先往前补到它。各视图记着自己对齐到哪一次 revision，没变就什么都不做。
- 别的标签改了草稿、而眼前这扇窗口是 key（例：习题「让 Agent 批改」放进来的话被后台标签的视图先取走）：经 `composerChanged` 当场跟上。
- 代码：`Sources/Agent/AgentChat.swift`（共用状态）、`Sources/Window/AI/AgentChatNSView.swift`（`adoptShared` / `adoptScroll` / `publishScroll`，
  输入框 `adoptDraft` / `publishDraft`）。

## 10. 整体设计收口（2026-11-29 用户：「整体来优化下设计吧…希望能够达到苹果的设计标准」）

第 1~5 批是在「一扇窗口装多个标签」的旧结构上改出来的，有几处是补丁式写法。本节把它们收成系统标签本来的模型。

### 10.1 现状里的补丁式写法

| # | 现象 | 问题 |
|---|---|---|
| 1 | 切标签靠重写 `makeKey` / `order` 判断（`ReaderNSWindow.willShow`），来源靠工作区上的 `chromeSource`（上一个成为 key 的标签） | 依赖实测出来的调用次序；关掉最前面的标签时来源已销毁，只好另存 `closedChrome` + 同组窗口名单 |
| 2 | 「这个工作区的窗口」散在 19 处各自 `readerWindows.filter { $0.workspace === ws }`；「眼下用哪扇」各处各猜（key 的 → 最近 key 的 → 第一扇） | 规则不一致；`AgentPanelModel` 自己又记一份 `readers` / `lastKeyReader` |
| 3 | 后台标签照样干活：侧栏有 `prepareToShow` 攒着，阅读窗格（订阅 `AppModel` / 偏好变化）、Agent 对话视图（每个流式碎片）没有 | 开 N 个标签就做 N 份 |
| 4 | 工作区级的广播（平板书库 / 文档 / 画板列表）挂在每扇窗口的订阅里 | 工作区一变，平板收到 N 遍 |
| 5 | 菜单命令 = 通知广播给所有窗口，各自判断「我是不是 key」（`isMenuCommand`） | 已经出过「⌘W 连锁关掉整组」；菜单项不会按当前窗口自动变灰；⌘⇧W 与 ⌘W 做同一件事 |
| 6 | `TabsModel.tabs` 恒为一个元素的数组，`activate(id)` / `activeID` / `DocTabModel.isActive` 都是多标签时期的形状 | `isActive` 恒为 true，「后台标签不许抢平板跟随」这条保护已经失效 |
| 7 | `AgentPanelModel` 对外收窗口 id、进来再换成工作区（`groupKey`，没登记就退回按窗口记） | 次序依赖（先登记再建界面） |
| 8 | 后建界面时 `contentViewController` 把窗口压小，再 `setFrame` 摆回去 | 治标 |

### 10.2 实测依据（`spike/native-tabs-probe.swift`，2026-11-29）

- `NSWindowTabGroup.selectedWindow` 头文件写明 KVO compliant。切标签（`selectNextTab` 同用户点标签 / 改 `selectedWindow` / `makeKeyAndOrderFront`）
  三种入口都在**同一轮事件里、窗口画出来之前**发出「已变：旧 → 新」。
- **关掉选中的标签**：「已变：被关的 → 相邻的」在 `windowWillClose` **之前**，被关的那扇界面还完整——不需要另存快照。
- 「移到新窗口」「合并所有窗口」：窗口换组时旧组的 `windows` KVO 必发；新组按需建（`tabGroup` 惰性创建）。
- 没选中的标签 `isVisible` 仍是 true（头文件：order out 会被移出组，所以系统不 order out 它）；
  `occlusionState` 能区分，但通知在显示之后才到——判断「是不是前台标签」用 `tabGroup.selectedWindow === window`（同步、准确）。

### 10.3 目标结构

- **`WorkspaceWindows`（`workspace.readers`）**：一个工作区的全部阅读窗口（= 标签）。唯一的「眼下最前面的那扇」（`front`，窗口成为 key 时记），
  按标签组顺序的列表（取代 `AppDelegate.tabPeers`）、「返回」历史（取代 `TabNavGroup`）、
  「挑一扇来显示」（`front ?? 第一扇`，`showDocument` / MCP / 链接 / 习题 / 日程共用）；工作区级的平板广播只在这里订阅一次。
- **`ReaderTabGroups`**：观察每个系统标签组的 `selectedWindow`，「旧 → 新」时让新的那扇 `tabWillShow(after: 旧)`：
  建界面（后台标签懒建）→ 各部件把攒下的补上（侧栏 / 阅读窗格 / Agent 对话）→ 照旧的那扇摆侧栏 / Inspector / Agent 滚动位置。
  `ReaderNSWindow` 只留 `order` 一处兜底（窗口上屏前界面还没建就建，不做别的）。
- **前台标签才干活**：`ReaderWindowController.isFrontTab`；侧栏、阅读窗格、Agent 对话视图不是前台标签时只记一笔，`tabWillShow` 时补。
- **Agent**：对话表按工作区记（直接收 `WorkspaceManager`）；上下文取 `workspace.readers.front`；输入框草稿是对话的内容，
  放 `AgentChat`、各视图实时跟（后台标签切过来时跟）；滚动位置是视图状态，跟侧栏 / Inspector 一样切标签时从上一个标签抄（§9.6 的 `scrollSpot` 撤回）。
- **`TabsModel` 只装一个标签**：`let tab`；`activate(id)` 换成 `bringToFront()`；`DocTabModel.isActive` = 它那扇是工作区的 `front`。
- **菜单走响应者链**（Apple 的标准做法）：菜单项 `target = nil`，动作方法挂在 `ReaderWindowController`（再转给窗格 / 侧栏），
  `validateMenuItem` 决定可用与勾选；没有阅读窗口在前面时这些项自动变灰。
  ⌘W =「关闭标签页」（`performClose`），⌘⇧W =「关闭窗口」= 关掉这一组的全部标签（同 Safari / Finder）。
  标签相关的「显示上一个 / 下一个标签页」「将标签页移到新窗口」「合并所有窗口」「显示所有标签页」用系统的公开动作自己放进菜单
  （系统自动补菜单项这件事离屏测不稳，见 §10.5）。
- 后建界面：装 `contentViewController` 之前先把它的视图摆成窗口内容区的尺寸，窗口不会被压小，不用事后摆回。

### 10.4 分批

1. `WorkspaceWindows` + 各处改用它；平板广播收到一处。
2. `ReaderTabGroups` + `tabWillShow`；去掉 `makeKey` 重写、`chromeSource` / `closedChrome`；前台标签才干活；Agent 滚动位置随切标签抄；后建界面不压小窗口。
3. `TabsModel` 收成一个标签；`isActive` 改为跟 `front`。
4. `AgentPanelModel` 按工作区。
5. 菜单改响应者链；⌘⇧W 关整组。
6. 文档（本节实现记录、`STRUCTURE.md`、`PITFALLS.md`、`TODO.md`）。

### 10.5 实现记录（2026-11-29，第 1~5 批一次做完，编译通过，待用户实测）

- **`WorkspaceWindows`**（`Sources/Window/WorkspaceWindows.swift`，`workspace.readers`）：窗口建好就 `register`（先于建界面）、结清时 `unregister`（返回「最后一扇也关了」→ Agent 对话结束）。
  `front` 在 `windowDidBecomeKey` 里经 `cameToFront` 更新，顺带记「返回」历史的离开一处、改 `DocTabModel.isActive`；
  `preferred`（`front`，关了就屏幕上最靠前的那扇）取代各处「key 的 → 第一扇」；`AppDelegate.frontmostReader` 是不分工作区的同一条规则（MCP / 链接 / 搜索索引窗）。
  `$documents` / `$boards` 只在这里订阅一次，分给各扇（`applyDocuments(to:)` / `workspaceBoardsChanged`），平板广播一遍；
  后开的窗口书单没变时订阅不会再来，`register` 把它攒到下一拍补一次（冷启动恢复 N 个标签只广播一遍）。
  插拔盘重算 `localFileFlags` 一次、同步卡在「删得太多要确认」时在 `preferred` 那扇弹一次（`offerDeleteReview`），也只在这里订（清理方案第 69 项）。
  `TabNavGroup` 删除，历史并进来；`AppDelegate.tabPeers` 删除，改 `readers.peers(of:)`。
- **`ReaderTabGroups`**（`Sources/Window/ReaderTabGroups.swift`）：观察每个标签组的 `selectedWindow` 与 `windows`；「旧 → 新」时 `新.tabWillShow(after: 旧)`。
  `tabWillShow`：`realizeChrome` → 侧栏 `prepareToShow` → 阅读窗格 `prepareToShow` → Inspector `prepareToShow`（Agent `catchUp`）→ `adoptChrome(旧的快照)`。
  快照新增 `agentScroll`（眼前那段对话滚到哪：贴底，或视口最上面那条的条目 id + 偏移），§9.6 放在 `AgentChat` 上的 `scrollSpot` 撤回（滚动位置是各扇的视图状态）。
  `ReaderNSWindow` 只留 `order` 兜底建界面；`makeKey` 重写、`chromeSource`、`closedChrome`、关标签时另存快照全部删除。
  `NSWindow.isSelectedTab` 是判断「前台标签」的唯一写法（侧栏、阅读窗格、Agent 对话视图都用它）。
- **前台标签才干活**：侧栏照旧；阅读窗格只推迟全 App 一份的三种触发（`AppModel` 任意变化 / 偏好变化 / 滚动条样式），标签自己的会话变化照常刷；
  Agent 对话视图 `isOnScreen`（没藏且是前台标签）才刷，切过来 `catchUp`。
- **`TabsModel`**：`let tab`；`activate(id)` → `bringToFront()`（装载 + 平板跟随）；全部 `for t in tabs` 改成对 `tab` 一个；`tabs.active` 全项目改 `tabs.tab`。
  `DocTabModel.prepareForReactivation`（同一扇窗口里来回切标签用的）与 `OpenTrace.isFreshWithoutView` 没有调用方了，删除。
  顺带修的：侧栏删笔记 / 删画板 / 画板改名原来只照顾本窗口的标签，现在是整个工作区（`readers.tabs`）。
- **`AgentPanelModel`**：`chats(in:)` / `chat(in:)` / `selectChat(_:in:)` / `addChat(in:)` / `closeChat(_:in:)` 都收 `WorkspaceManager`；
  `readers` 登记表、`groupKey`、`frontReader`、`lastKeyReader`、`noteKeyReader`、`readerClosed`、`toggle` 删除；
  框选截图 / 侧栏引用 / 习题这些「从某扇窗口发起」的入口仍收窗口 id（结果要亮在那一扇），进来直接找那扇的 controller。
- **菜单**：`MainMenu.send` = `target: nil`；动作挂在 `ReaderWindowController`（`openPDFFile:` `showQuickOpen:` `createMarkdownNote:` … `toggleAgentPanel:`），
  `validateMenuItem` 管扫描页对齐 / 增强 / 画板模式 / 跳页 / 书签 / 缩放 / 改名 / Agent / 参考窗的可用与勾选。
  侧栏 / Inspector 是窗口控制器上的 `toggleSidebarPane:` / `toggleInspectorPane:`，标题按开合换成「显示 / 隐藏侧边栏」「显示 / 隐藏检查器」
  （🔴 不能用分栏控制器的 `toggleSidebar:`：焦点在窗口本身时——阅读区不接焦点、收起网页时 `makeFirstResponder(nil)`——分栏控制器不在响应者链上，菜单项会变灰）；
  「文件」放系统 `performClose:`（⌘W）和自己的「关闭窗口」`closeTabGroup:`（⇧⌘W，先关别的、最后关自己，关的过程中选中不换，后台标签不会被逐个装出来）；
  「窗口」加显示上一个 / 下一个标签页、移到新窗口、合并所有窗口；
  「显示」加显示标签页栏、显示所有标签页（⇧⌘\）、自定工具栏改系统 `runToolbarCustomizationPalette:`。
  夜间 / 书写锁定 / 框选截图是全 App 一份的状态，`MenuActions` 直接改并打勾。
  顺带修的：「框选截图到 AI」（⌥S）菜单项自 AppKit 迁移起就没人接（通知的接收方随 SwiftUI 视图删了），现在直接切指针工具；
  设置窗「管理备份…」原来同工作区开几个标签就弹几张表，现在只弹在 `preferred` 那扇（`AppDelegate.showWorkspaceBackups`）。
  删掉的：`Notification.isMenuCommand` / `menuKeyWindowKey` / `MenuActions.postNotification`，以及 37 个只给菜单用的通知名；
  侧栏、阅读窗格、阅读区、设置窗、笔记小窗、参考窗、搜索索引窗里认领菜单通知的订阅全部删除。批注气泡的 `[[…]]` 通知改成带上所在窗口当收件人。
  剪贴板 / 撤销仍是「先响应者链、没人接再给阅读区」（阅读区的那几条通知按 `isActiveWindow` 认领），没动。
  （2026-12-09 清理方案第 67 项：这几条通知也删了，编辑七项全走响应者链——撤销 / 重做由 `ReaderNSWindow` 接，剪切等五项由 `ReaderWindowController` 接，都转给 `EditSurface`。）
- 独立审查后补的：`tabWillShow` 里也记 `front`（App 不在前台时切标签窗口不发 `didBecomeKey`，原来 `front` / `isActive` 会停在旧标签；这一路不记返回历史）；
  `windowDidBecomeKey` 兜底 `realizeChrome`，`ReaderNSWindow.order` 不再看 `isVisible`；后开窗口的平板广播合并到下一拍一次（冷启动恢复 N 个标签只广播一遍）。
- 探针：`spike/native-tabs-probe.swift`（切 / 关 / 移 / 合并时的事件次序，结论可靠）、`spike/native-tabs-menu-probe.swift`（系统自动补的菜单项：
  只有一次补出了「关闭窗口 ⇧⌘W（`performCloseTabbedWindowGroup:`）/ 关闭其他标签页 ⌥⌘W / 显示所有标签页」，之后带不带自己的标签项都不补——
  离屏模拟「菜单弹出」不可靠，**系统到底补不补、会不会和自己放的重复，要在真菜单里看**）。

#### 10.5.1 实测清单

2026-11-29 用户初步实测：「感觉不错，卡顿好像也减少一些了」；同日确认第 2 条（关掉最前面的标签）与第 5 条（菜单没有重复项、⇧⌘W 一次关整组）正常。其余几条还没逐条确认。

1. 切标签（点标签 / ⌃Tab / 窗口菜单）：侧栏开合、宽度、展开与滚动，Inspector 开合、宽度、当前页都不跳；Agent 页滚动位置跟着上一个标签。
2. 关掉最前面的标签：系统接着显示的相邻标签照被关的那个摆（原来靠另存快照，现在靠系统事件次序）。
3. 冷启动恢复多个标签：第一次点后台标签时界面当场建出来，窗口尺寸不变、不闪。
4. Agent：开着 Agent 页、开几个标签让它回答，切过去内容是齐的；输入框打一半切标签字还在；两扇同工作区的独立窗口并排时草稿两边实时一致。
5. 菜单：没有阅读窗口在前（设置窗是 key）时阅读相关的项变灰；⌘W 关一个标签，⇧⌘W 关掉这一组全部标签（不会一个个闪过去）；
   「显示 › 显示 / 隐藏侧边栏」「显示 / 隐藏检查器」标题随状态变，点过阅读区之后 ⌘ 快捷键照样能开合；⌃Tab / ⌃⇧Tab 切标签；⇧⌘\ 显示所有标签页；
   「窗口 › 将标签页移到新窗口 / 合并所有窗口」。**逐个菜单看一遍有没有重复的项**（系统可能再补一份，见上）。
6. 设置 › 备份 ›「管理…」：同工作区开几个标签也只弹一张表。
7. ⌥S（框选截图到 AI）能开关框选工具，菜单上有勾。
8. 平板跟随：切标签时平板跟到新标签；后台标签装载（如 MCP 往后台标签里跳页）不抢平板跟随。

### 10.6 始终显示标签页栏（2026-12-05 用户：「允许始终显示 tab 栏，哪怕只有一个 window」）

- 设置 › 通用 ›「标签页」一节的开关（键 `alwaysShowTabBar`，默认关；`ReaderWindowController.alwaysShowTabBarKey`）。
- 系统行为（`spike/tabbar-always-probe.swift` 实测）：单窗口 `toggleTabBar` 后标签栏显示；加标签再关到只剩一个仍显示；
  同一个 `tabbingIdentifier`（我们是一个工作区一个）新开 / 「移到新窗口」拆出来的窗口**沿用最后一次的显示状态**；
  但这个状态**只在内存里**，不写偏好设置，重启就忘。
- 做法：只用系统动作 `toggleTabBar`，不另画东西。窗口第一次上屏（`tabWillShow` / `windowDidBecomeKey` 兜底）按设置补一次，
  只做一次——之后用户在「显示 › 隐藏标签页栏」手动收起不给他翻回来；
  设置被切换（`UserDefaults.didChangeNotification`，值真变了才动）：打开 → 收着的都打开；关掉 → 只有一个标签的窗口收起
  （多个标签时系统本来就显示，不动）。每扇窗口只管自己那一组，同组第二扇看到状态已对就不动。
