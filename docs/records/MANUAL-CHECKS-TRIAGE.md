# 各方案文档「待用户实测」清单分拣明细（2026-12-10）

> 清理方案第 81 项。把各方案文档里攒的「待用户实测 / 待真机」清单逐条分成四类：A 已有自动测试（写了是哪个测试，读过测试代码确认）、
> B 能度量但还没有自动测试（写了测法与代码入口）、C 纯观感 / 手感、D 要真机 / 安卓 / 网页 / 两台设备 / 真实外部服务。
> 汇总与手工检查项在 `../MANUAL-CHECKS.md`；B 类写成测试后，在这里那一行的类别改成 A 并写上测试名。


分类：A = 已有自动测试覆盖；B = 能度量、还没有自动测试；C = 纯观感 / 手感；D = 要真机 / 安卓 / 网页 / 两台设备 / 真实外部 Agent；**过时** = 清单项描述的功能已被后来的改动拿掉或改了规则，应从清单删掉或改写（不计入 A–D）。

测试位置简称：自测 = `Sources/SelfTest/Cases/*`（键在 `SelfTestCase.swift`）；界面测试 = `Tests/UniReaderTests/*`；模块测试 = `Packages/UniReaderKit/Tests/*`；服务器测试 = `server/Tests/*`。
判 A 的都读过测试代码，确认断言查的就是这件事；只覆盖了规则层、没覆盖界面接线的，在备注里写明。

---

## QUICK-OPEN-PLAN.md

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §5-58 | ⌘P 在当前窗口上方居中弹出、焦点在输入框；再按 ⌘P / Esc / 点别处收起、焦点回阅读窗 | B | 自测调 `QuickOpenController.shared.toggle(for: x.c)`：查 `panel.isVisible`、面板水平中心 = 窗口中心且贴窗口上部、`panel.firstResponder` 是输入框的字段编辑器；再 `toggle` / 发 `cancelOperation:` / 让阅读窗成 key（走 `windowDidResignKey`），查面板收起、key 窗口回阅读窗。入口 `Window/QuickOpen/QuickOpenController.swift` `toggle(for:)` `show(for:)` `close()` `windowDidResignKey` |
| §5-59 | 空输入时最近打开的在前、习题组在后；按书名 /「习题」「画板」筛得对 | B | 筛选部分已由模块测试 `QuickOpenMatchTests` 覆盖（另：清单里「拼音不行」已过时，现在认拼音）；缺空输入的排列：自测打开面板读 `rows`，查前几条 = 最近打开顺序、习题组排在后面。入口 `App/QuickOpenItem.swift` `all(in:)`、`QuickOpenController+Results.swift` `browse` |
| §5-60 | ↑↓ 选、回车 / 单击打开，打开结果与侧栏单击一样 | B | 自测：`refilter` 后发 `control(_:textView:doCommandBy:)`（`moveDown:` + `insertNewline:`）或调 `open(_:)`，比较打开后 `x.c.tabs.tab.content` 与侧栏单击同一行（`SidebarViewController.openSelected`）得到的 `TabContent`；习题要在共用标签里换。入口 `QuickOpenController+Table.swift` `open(_:)` `clicked()` |
| §5-61 | 选中行系统蓝底、字看得清，浅色 / 深色、占位文字看得清 | C | 颜色看不看得清 |
| §5-62 | 两扇窗口：在哪扇按就在哪扇弹、开到哪扇；设置里能改掉 ⌘P | B | 自测另开一扇窗口，`toggle(for: c2)` 查面板相对 c2 摆、`open` 后内容落在 c2；快捷键：改 `ShortcutAction.quickOpen` 绑定后查主菜单「快速打开…」的 keyEquivalent 跟着变（界面测试，参照 `ShortcutReservedTests`） |
| §6.5-63 | 「1000题 基础2.7」只出基础篇的 2.7，回车停到那道 | A | 模块测试 `QuickOpenMatchTests`：「1000题 基础2.7 第一条是 e1」「不出 12.7、2.71、强化篇的 2.7」。回车停到那道走 `AppDelegate.showExercises(_:at:)`，自测 `showContent` 只覆盖到「显示习题」，停到哪一道没断言（小尾巴） |
| §6.5-64 | 「例2.7」：题号例2.7 在最前；目录里「2.7 …」也列出来 | A（前半） | `QuickOpenMatchTests`「例2.7：题号 例2.7 的题在最前」。🔴 后半与现行规则相反：§8.2 起每段都要中，测试明确断言「例2.7」**不**列目录项「2.7 隐函数的导数」（只打「2.7」才列）——这条清单的后半该删 |
| §6.5-65 | 拼音首字母（gdsx）/ 跳着打几个字能筛到 | A | `QuickOpenMatchTests`：首字母 gdsx、全拼开头 gaodeng、跳字「高数同济」 |
| §6.5-66 | 没开过、自带目录的大书：第一次 ⌘P 立刻弹出不卡，稍后目录项能搜到 | B | 自测：`Fixtures` 造一本带几百项大纲的 PDF、不打开；`show(for:)` 期间用 `MainBusyMeter` 量主线程占用（设线 30~60ms），当时 rows 里没有它的目录项；`x.wait` 等后台回来后 `refilter` 能搜到。入口 `QuickOpenController+Results.swift` `reload(keepSelection:)`、`QuickOpenTOCCache.swift` |
| §6.5-67 | 上千道题的工作区：弹出、打字都不卡 | B | 自测导入 2000 道 fixture 题，量 `show` 与连打 10 次 `refilter` 的主线程耗时（`MainBusyMeter` / `RunLoopTurnObserver`） |
| §9 末句 | 弹出不再卡；题号 / 目录项能搜到；改题 / 导入新题后再弹出能搜到新的 | B | 同 66/67，另加：第二次弹出命中 `heavyCache`（主线程不调 `heavyItems`，加一个 Probe 计数断言 0）；导入一道新题后再 `show`，等后台比出 `HeavyInput` 变了、重建后 rows 里有新题；`loadGeneration` 防旧结果：收起后回来的结果不动界面 |

## TOC-REVIEW-PLAN.md §5.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 5.1-1 | 无目录扫描书：右键加目录项，Inspector 看层级 / 改名 / 升降级 / 删除；删的能在「最近删除」放回 | B | 树还原、层级、回收站计数已由模块测试 `TOCReviewTests` 覆盖；缺界面接线：自测调 `WorkspaceManager+TOCReview.swift` 的加项 / 改名 / 升降级 / 删除，查 `DocSession.toc` 形状与 Inspector 目录页的行（需加一个读行的 selfTest 接口），再从回收站放回查行回来。入口 `Sources/App/WorkspaceManager+TOCReview.swift`、`DocSession.applyTOC()` |
| 5.1-2 | 「复制 PDF 目录来修改」→ 改几项 → 切「显示 PDF 自带目录」再切回 | B | 复制逻辑已由 `TOCReviewTests`「从 PDF 目录复制 / 默认层级」覆盖；缺切换：自测来回设 `tocShowsPDF`，查 `session.toc` 在 `pdfTOC` 与自建之间换、加新条目后自动切回自建 |
| 5.1-3 | 让 Agent 调 `set_toc` 写入；`get_document` 读回是自建目录 | B | 自测经 `catalog.call("set_toc")` 写几项再调 `get_document`，查 `toc_source == custom`、条目一致、页码越界整批拒绝（`MCPCases.readSchemas` 只调了 `get_document` 校验结构）。真 Agent 读扫描目录页那一半是 D |
| 5.1-4 | 回顾点：同标签加几个、页边紫钉、「看完」后期号变、Inspector 按标签 / 期号 / 全工作区筛选、点别的书的条目能打开并跳到位置 | B | 期号推进与筛选规则：`TOCReviewTests`（「看完后推 3 期：2 → 5」「筛选：标签 + 期号」）；页上有回顾点那枚钉：自测 `overlayPins`。缺：「看完」后钉与 Inspector 行的期号、回顾分区三种筛选出的行、点别的书条目后经 `AppDelegate.show` 开书且页码对 |
| 5.1-5 | 开着服务器同步：另一台 Mac 看到自建目录与回顾点 | D | 两台设备（单机可退一步用 `spike/server-client-test.sh` 端到端查 kind 7/8 行往返，但现在没有专门断言） |

## SIDEBAR-DRAG-PLAN.md §5

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 69 | 书库分组里拖书换位置、多选一起拖、拖到别的分组放不下；右键上移 / 下移、Finder 拖 PDF 照常 | B | 顺序算法已由模块测试 `SidebarOrderTests` 覆盖（往上 / 往下 / 多选整批 / 越界 / 拖的不在组里）；缺侧栏接线：自测对 `SidebarViewController` 的 `outlineView(_:validateDrop:…)` / `acceptDrop` 喂一个假的 `NSDraggingInfo`（剪贴板放行 id），查 `document.sort_order` 新顺序、跨组 `validateDrop` 返回空操作、`SidebarOutlineView.canDragRows` 对跨组多选返回 false。「系统让出空位」已过时（现在是插入线，观感归 C） |
| 70 | 笔记目录里拖笔记只在笔记间换、子目录不动；新建笔记出现在这一层最前 | B | 「没存过的在最前」「笔记树只排笔记不排目录」规则已由 `SidebarOrderTests` 覆盖；缺拖放接线（同上，查 `meta.note_order`）与新建笔记后侧栏行序 |
| 71 | 画板拖拽排序；新建画板在最前；重开 App 顺序还在 | B | 同上，查 `meta.board_order` 写进库、重读 `refreshBoards` 后顺序不变 |
| 72 | 习题顶层随意换位置、放下后每行都在没空白行；错题本 / 收藏底下的书能拖；章节拖不起来；平板抽屉顺序一致 | B | 同上，查 `meta.exercise_order`、`selfTestMismatch()`（侧栏与重建树一致即没有空白行）、章节行 `canDragRows` 为 false；平板一致：查 `WorkspaceManager.exerciseGroups()`（发给平板的 `exGroups`）顺序与侧栏相同。平板上真显示那一半是 D |
| 73 | 单击照常打开；按住拖动的那一行不打开；键盘上下照常打开 | B | 自测给侧栏 outline 合成 mouseDown / mouseUp（单击）、mouseDown + mouseDragged（拖），查标签内容变 / 不变；键盘发 ↓ 查打开。入口 `SidebarViewController.rowClicked()` `outlineViewSelectionDidChange` |

## NATIVE-TABS-PLAN.md §9.6、§10.5.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §9.6-a | Agent 输入框草稿跨标签对齐（各标签同一份草稿；别的标签改了，眼前这扇当场跟上） | B | 没有测试碰 `composerDraft`。界面测试 / 自测：两扇同工作区窗口各一份 `AgentChatNSView`，经一扇的输入框改字后查 `AgentChat.composerDraft` 与另一扇输入框文字相等；组字中不覆盖。入口 `Sources/Agent/AgentChat.swift`（`composerDraft` / `composerChanged`）、`Window/AI/AgentChatNSView.swift`（`adoptDraft` / `publishDraft`） |
| §9.6-b | Agent 对话滚动位置跨标签对齐 | B | 已被 §10 改成切标签时从上一个标签抄（`ChromeSnapshot.agentScroll`），测法并入 §10.5.1-1 |
| §10.5.1-1 | 切标签：侧栏开合 / 宽度 / 展开 / 滚动、Inspector 开合 / 宽度 / 当前页、Agent 滚动位置都跟着上一个标签 | B | 自测开两个标签，前一个改侧栏宽度 / 展开 / 滚动、Inspector 宽度 / 页签，然后设 `tabGroup.selectedWindow = 新的`，比较两扇 `chromeSnapshot()`。入口 `ReaderWindowController.tabWillShow(after:)` `chromeSnapshot()` `adoptChrome(_:)`、`ReaderTabGroups.swift` |
| §10.5.1-2 | 关掉最前面的标签：接着显示的相邻标签照被关的那个摆 | B | （用户 11-29 已确认正常）自测改 chrome 后 `performClose` 选中的那扇，查接替那扇的 `chromeSnapshot()` 等于被关的那份 |
| §10.5.1-3 | 冷启动恢复多个标签：第一次点后台标签界面当场建出、窗口尺寸不变、不闪 | B | 自测 `tabsRestore`（恢复内容与顺序）、`tabsKeepFrame`（另开 / 关标签不变尺寸）只覆盖一部分；缺：恢复后后台标签还没建界面，选中它时在 `selectedWindow` KVO 回调里 `isViewLoaded` 已为真（上屏前建好）、frame 不变。闪不闪的观感那一小半是 C |
| §10.5.1-4 | Agent：后台标签里回答、切过去内容齐；输入框打一半切标签字还在；两扇并排草稿实时一致 | B | 自测往 `AgentChat` 塞流式碎片：后台标签的对话视图不刷（加计数）、切过去 `catchUp` 后条目数与前台一致；草稿同 §9.6-a |
| §10.5.1-5 | 菜单：设置窗是 key 时阅读相关项变灰；⌘W / ⇧⌘W；侧边栏 / 检查器标题随状态变；⌃Tab；⇧⌘\；移到新窗口 / 合并；没有重复项 | B | 界面测试 `MainMenuTests` 已覆盖「每个响应者链动作都有接收者」「没有两个项同快捷键」「编辑项走响应者链」；缺：`ReaderWindowController.validateMenuItem` 的变灰与标题（`toggleSidebarPane:` / `toggleInspectorPane:`）、`closeTabGroup:` 后组里窗口数为 0 且期间 `selectedWindow` 不换。「系统会不会再补一份菜单项」离屏不可靠（§10.5 探针结论），那一点是 D；用户 11-29 已确认无重复、⇧⌘W 正常 |
| §10.5.1-6 | 设置 › 备份 ›「管理…」：同工作区开几个标签也只弹一张表 | B | 自测开 3 个标签，调 `AppDelegate.showWorkspaceBackups(for:)`（`Sources/UniReaderApp.swift`），查只有 `ws.readers.preferred` 那扇 `attachedSheet != nil`（写法同 `workspaceOnce`） |
| §10.5.1-7 | ⌥S 能开关框选截图工具，菜单上有勾 | B | 自测发菜单动作，查阅读区指针工具 = 框选、`validateMenuItem` 后该项 `state == .on`，再发一次复原 |
| §10.5.1-8 | 平板跟随：切标签时平板跟到新标签；后台标签装载（MCP 往后台标签跳页）不抢跟随 | B | 自测 `padRequests` 只查了「新建画板后平板跟到它」；缺：改 `selectedWindow` 后 `app.padSelectedSessionID` = 新标签会话；对后台标签调 MCP `goto` / `open_document` 后 `padSelectedSessionID` 不变 |

## MCP-PLAN.md §16.2、§17.4（原文在 `docs/records/MCP-PLAN.md`）

> 这两节每条都是「在 Claude Code 里说一句话」：模型挑没挑对工具那一半属 D，不单列；下面按工具本身的行为分拣。

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 16.2-① | 「在这本书里找 X」→ `search_text` 报页码与摘要 | B | 自测 `readSchemas` 只用「the」调了一次校验结构；缺内容断言：在 fixture PDF 已知第 N 页的字上调 `search_text`，查命中页 = N、摘要含查询词、`pages` 筛选生效。入口 `MCP/MCPTools+Document.swift`、`MCPDocReader.searchNative/searchOCR` |
| 16.2-② | 「看看第 N 页」→ `render_page` 出图 | B | `readSchemas` 调了 `render_page` 只校验 structuredContent；缺：`content` 里有 image、宽度在档位上、上限 2160。模型能不能描述页面是 D |
| 16.2-③ | 选中文字后问「我选了什么」→ `get_current_view.selection` | B | 自测设 `DocSession.currentSelection` 后调 `get_current_view`，查 `selection` 文字与页 |
| 16.2-④ | 「翻到第 N 页」→ `goto` 滚过去、⌘[ 能跳回 | B | 自测 `MCPCases.args` 只测了「跟随关着时内置 Agent 的 goto 被拦」；缺：外部客户端 `goto` 后 `scrollAnchor` 页 = N、跳转历史多一条、执行「返回」后回到原页 |
| 16.2-⑤ | 「我在这本书上记了什么」→ `list_annotations` 与 Inspector 一致 | B | `readSchemas` 只校验结构；自测在会话里放一条批注 / 高亮 / 书签后调 `list_annotations`，查条目 id 与会话数组一致；关掉文档后走库那条路也一致 |
| 16.2-⑥ | 客户端支持资源时 `unireader://doc/<id>/page/<n>` 能当附件拉进来 | B | 模块测试 `MCPProtocolTests` 用假提供者覆盖了 `resources/list` / `read` / `templates/list` 的协议层；缺真提供者：自测对 `MCPResources` 读 `unireader://doc/<id>/page/1`，查返回 blob 是 PNG。客户端怎么附是 D |
| 17.4-① | 「在第 N 页加个书签叫 X」→ 出现 | A | 自测 `MCPCases.args`：`add_bookmark` 成功、会话 `bookmarks` 多了一条、frac 对（Inspector 书签列表读的就是它） |
| 17.4-② | 「把第 N 页的『……』高亮成绿色」→ 页面铺色、Inspector 有条目 | B | 没测试调 `add_highlight`：自测用 fixture 已知句子调它（颜色 `green` / `#RRGGBB`、`style`），查 `session.highlights` 多一条、颜色与 rects 非空；找不到引文时报错不猜 |
| 17.4-③ | 「在这句话上加个笔记」→ 图钉出现、正文对、Inspector 行末终端图标 | B | 自测调 `add_note`（`quote` 定位），查 `session.textNotes` 多一条、`source.isAgent`、锚点贴引文末字（`MCPQuoteLocator`，OCR 页那条坑）；终端图标：查 Inspector 那一行有 `terminal` 图像视图 |
| 17.4-④ | 关掉文档再做 ①~③（走库那条路）→ 重开都在 | B | 自测对一篇没开着的文档调三个写入工具，查返回 `via == "library"`、库里行数对，再开文档查会话里有 |
| 17.4-⑤ | 「把 ~/Downloads/x.pdf 导进来」→ 侧栏出现、再导一次不重复 | A | 自测 `importBooks`：经 `WorkspaceManager.importPDF(at:)`（MCP `import_pdf` 共用这一个）导入后书库多一本、「同一份文件再导一次：认出是同一本，不重复加」；MCP 包装层回的 `imported` 标志没单独断言 |
| 17.4-⑥ | 「新建工作区到 ~/Desktop/试试」→ 生成 `试试.unrd` 并开窗；已存在路径拒绝 | B | 自测在临时目录调 `create_workspace`：查补了 `.unrd`、生成了包；再对同一路径 / 一个普通文件夹调，查 isError。入口 `MCP/MCPTools+Workspace.swift` `createWorkspace()` |
| 17.4-⑦ | 关掉写入开关再试 ① → 拦下并提示 | A | 模块测试 `MCPProtocolTests`「写入开关关着：拦下并指路设置」「写入开关打开后放行」（分发层统一拦，真工具同一条路） |

## EXERCISE-PLAN.md（含 `docs/records/EXERCISE-PLAN.md` 里各节清单）

### §9.2

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 9.2-1 | 让 Agent 识别选择题 → 侧栏出现习题段、题数对 | D | 要真 Agent 识别；导入后侧栏出现、题数对已由自测 `exercise`（「侧栏出现习题段」）与 `mcpImport` 覆盖 |
| 9.2-2 | 公式、多行题干、带图的题显示正常；`region` 框得准 | C | 显示观感；框得准不准取决于 Agent |
| 9.2-3 | 单选点即判、多选提交、A~H / Return / ← → 键盘、判完标记 / 解析 /「Agent 推算」提示 | B | 判题与记库：模块测试 `ExerciseDeckTests.submittingRecordsTheAttemptAndShowsTheResult`；缺键盘：界面测试给 `ExercisePracticeView` 发 keyDown（A、Return、→），查 `deck.index` 与 `deck.answer(for:)` |
| 9.2-4 | 答错进错题本 +1、移出 -1、答对不自动移出 | A | 模块测试 `ExerciseTests`「错题本规则（答错进，只能手动出）」；自测 `exercise`「答错 1 道：错题本下出现这本书」 |
| 9.2-5 | 收藏、列表页双击 / 右键、删除后回收站能放回 | B | 回收站：`ExerciseTests`「回收站：删几道题」；缺列表交互：界面测试对 `ExerciseListView` 双击一行查 `deck.mode == .practice` 且停在那道、右键菜单项齐全 |
| 9.2-6 | 切别的标签再回来停原题；退出重开习题标签还在 | B | 同组共用一份：`ExerciseDeckTests`「同一个工作区同一个范围共用一份」；缺重开：自测 `tabsRestore` 只放了 PDF / 笔记 / 画板 / 日程，加一个习题标签即可 |
| 9.2-7 | 「到 PDF 原页」跳到对的页和位置 | B | 自测在练习页触发「到原页」，查 PDF 标签 `scrollAnchor` 页 = `exercise.page`、页内比例 ≈ `region.minY` |
| 9.2-8 | 先导题、后让 Agent 补答案：练习页当场刷新 | B | 库层重判已由 `ExerciseTests`「答案后补：重判」覆盖；缺界面：自测调 `update_exercises` 补答案后查 `deck.current` 的答案与练习页参考答案那一行 |

### §9.3（records 第 171 行起，20–26，安卓 / 平板）

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 20 | 安卓模式1 抽屉「习题」页分组 / 数 / 章节树与 Mac 一致，标签复用 | D | 安卓界面（分组规则由 `ExerciseTests`「侧栏 / 平板抽屉的分组（ExerciseGroupNode，安卓逐条照抄）」覆盖 Mac 一侧） |
| 21 | 安卓模式1 练习：公式、判题、划翻题、再做一次、筛选、收藏、看原题、到原页 | D | 安卓界面 |
| 22 | 安卓模式1 列表：点行从这题练、长按多选重做 / 设章节 | D | 安卓界面 |
| 23 | 离线副本：平板上做题 + 收藏，接回 Mac 同步后各项都对 | D | 要平板；同步合并逻辑由 `MirrorSyncTests` / `MirrorApplyTests` 一般性覆盖 |
| 24 | 模式2：平板抽屉点一组 → 平板多一个习题标签，Mac 不动 | D | 平板界面（Mac 不动这一半可在自测 `padExercise` 里加断言「`exOpen` 后 Mac 的标签内容不变」） |
| 25 | 模式2：两边翻题互相跟、平板答的 Mac 马上显示、筛选两边一起变 | A | 自测 `padExercise`：「平板翻到第二道 → Mac 跟着翻」「Mac 翻回 → 发一条 exIndex」「平板交卷 → Mac 记下答对」「Mac 收藏 → 平板重发全量带收藏」；筛选同步没单独断言（小尾巴） |
| 26 | 模式2：看原题图、到 PDF 原页（Mac 打开那篇、平板回到跟随停在那页） | B | Mac 一侧可测：自测发平板的「到原页」请求，查 Mac 开了那篇、`padSelectedSessionID` = 那个标签、页码对；平板显示是 D |

### §11.9

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 30 | Agent 识别填空 / 计算题 → 侧栏数对、题型列 | D | 真 Agent 识别 |
| 31 | 填空：每空一框、回车跳下一空、末空提交、全对绿勾、另一种写法显示参考答案自判、判错进错题本 | A | 界面测试 `ExerciseFreeAnswerTests.testFill`（两空两框、第一空回车不提交、末空回车提交、绿勾 / 红叉、参考答案）；模块测试 `ExerciseTests`「v21 填空规整与判题」「错题本规则」 |
| 32 | 主观题：多行输入写公式、⌘Return 提交、交卷后渲染作答 + 参考答案、答对了 / 答错了、改判 | A | `ExerciseFreeAnswerTests.testSubjective`（⌘Return、交卷后收起、显示「你的作答」「参考答案」）；`ExerciseDeckTests.selfJudgingAFreeAnswerWritesTheVerdict`。「改判」按钮没断言（小尾巴） |
| 33 | 手写：打开「手写」写字 / 橡皮 / 撤销 / 加高 | 过时 | §29 起小画板拿掉、改成每题一张草稿纸；`ExerciseFreeAnswerTests` 断言「没有『手写』开关」 |
| 34 | 写一半翻走再回来，输入和手写都还在 | A | 输入：`ExerciseDraftStoreTests`、`ExerciseFreeAnswerTests`「草稿填回」；手写那半已过时（草稿纸写一笔存一笔） |
| 35 | 「让 Agent 批改」：Agent 页亮、输入框有话、附图；Agent 写回判语 | D | 真 Agent；按钮那一半（Agent 页亮出、输入框有那句话、附件 = 草稿纸 PNG）可做 B |
| 36 | 让 Agent「批改今天做的主观题」→ 用 `list_exercise_attempts ungraded_only` | D | 真 Agent（工具本身已在 `readSchemas` 里调过 `ungraded_only`） |
| 37 | 平板新题型只显示提示「请在 Mac 上作答」 | 过时 | §20 / §23 起安卓已能作答填空 / 主观题 |

### §12.5

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 38 | 题目笔记所见即所得、停一下就存、翻题 / 切标签还在、Esc 后 ← → 能翻 | A | 界面测试 `ExerciseNoteTests.testExerciseNote`：「停手 0.8 秒存一次」「换题前写的先存下」「离开窗口（切走标签）先存下」「Esc → 存下 + 通知练习页拿回焦点」「组字时 Esc 不拦」 |
| 39 | 没作答 / 点了再做一次的题看不到笔记；列表「笔记」列只在显示着作答的题上有字 | B | 界面测试：`ExerciseTabView` 翻到未作答题查笔记视图隐藏；`ExerciseListView` 的笔记列按 `deck.answer(for:)` 有无显示 |
| 40 | Agent 用 `update_exercises` 的 `note` 写笔记，练习页当场显示；重导后笔记还在 | A | `ExerciseTests`「v22 题目笔记」：「已有的题重导：内容更新、笔记不动」「setExerciseNote 写笔记」；练习页当场显示由 `ExerciseNoteTests`「没有没存的输入时库里变了：换上库里的」覆盖。Agent 主动去写是 D |
| 41 | 「重做上次做错的」：只剩上次错题、都能重答、从第一道开始；答对后再开不在；与「只看没做过」互斥；没错题时灰 | A（规则） | 模块测试 `ExerciseDeckTests.lastWrongRoundPicksOnlyLastWrongAndDropsWhatYouFixed`（2026-12-10）：只挑上次错的、都等着重答、从第一道开始、答对的这一轮留着、再挑就不在；按钮「没错题时变灰」的界面接线仍是 B |
| 42 | 开着「重做上次做错的」点「全部重做」→ 重新挑一遍 | A | 模块测试 `ExerciseDeckTests.lastWrongRoundPicksOnlyLastWrongAndDropsWhatYouFixed`（`startLastWrongRound` 再挑一遍） |
| 43 | 平板模式2：Mac 按下开关平板看到同一份；平板点「只看没做过」把 Mac 的开关一起关掉 | B | 自测 `padExercise` 加一步：Mac `setFilter(.lastWrong)` 后最新 `exDeck` 列表只剩挑出的；发平板筛选消息后 `deck.filter` 换掉 |

### §13.4

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 44 | 按顺序做了前几道 → 重开停在下一道没做过的 | A | `ExerciseTests`「打开一组题停在第几道」：「按顺序做完前 3 道 → 第 4 题」（规则 `Exercise.resumeIndex`；打开时调它的接线没测） |
| 45 | 跳着做 → 重开停在最近做的下一道；后面都做过时从头找 | A | 同上：「跳过第 3 题、最近做的是第 4 题 → 第 5 题」「最近做的那道后面都做过了 → 从头找」 |
| 46 | App 开着期间来回切组，停在原来那题 | A | `ExerciseDeckTests`「同一个工作区同一个范围共用一份」（deck 不重建，index 留着） |
| 47 | 错题本 / 全做过的组：重开停第 1 题 | A | `ExerciseTests`「全都做过 → 第 1 题」；错题本走 `scope.isMistakes` 分支（小尾巴） |
| 48 | 平板模式1 同 44~47；模式2 平板开 Mac 没开过的组停的位置同 Mac | D | 安卓 / 平板 |

### §14.8

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 49 | 「移除章节分级」后书不再展开，题 / 记录 / 错题本 / 收藏 / 笔记都在 | A | `ExerciseTests`「移除分级 = 整本书的章节清空…题目、收藏、错题、笔记不动」；侧栏不展开由 `SidebarTree` 按数据重建（自测 `selfTestMismatch` 通用写法可补一句） |
| 50 | 移除前开着某一章：标签换成整本书那一级 | B | 自测开一章的习题标签，调 `WorkspaceManager.clearExerciseChapters`，查 `tab.content == .exercises(.document(书))` 而不是空列表 |
| 51 | 移除后新导的题也不分章；右键「按目录分章节」重分；没目录提示 | B | 「导入时要不要按目录自动分」已由 `ExerciseTests`「不分章节的书」覆盖；缺右键动作与「没有目录」提示（自测调动作后查章节 / `attachedSheet`） |
| 52 | 没导过题的书，Agent 先问怎么分 | D | 真 Agent 行为 |
| 53 | 选「自己分」→ 多级章节；换对话沿用；能挪组 | D | 真 Agent 行为（工具端 `chapters` 参数可另做 B） |
| 54 | 说「练习册」「习题册」Agent 明白指 App 里的习题 | D | 真 Agent 理解 |

### §15.3

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 55 | Agent 收藏第 X 题 / 一章错题 → 侧栏「收藏」当场出现、数对、星标亮 | B | 库层：`ExerciseTests`「Agent 收藏：存内容不冲掉收藏」；缺界面：自测 `catalog.call("update_exercises", starred: true)` 后查侧栏收藏行 `selfTestExerciseDone` 计数与练习页星标按钮 state |
| 56 | 取消收藏：从收藏消失，内容 / 作答 / 错题本 / 笔记不变 | A | `ExerciseTests` 同一段「取消收藏」「再存题目内容不会把收藏冲掉」 |
| 57 | Agent 不自己收藏；让它移出错题本时说明只能手动 | D | 真 Agent 行为 |

### §16.4

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 66 | 习题各行行尾「已做/共」，错题本只有题数；悬停「已做 x 题，共 y 题」 | B | 数字已由 `ExerciseTests`「侧栏已做几道」与自测 `exercise` 覆盖；缺显示格式：自测读那几行的文字与 `toolTip` |
| 67 | 做一道新题对应几行 +1；同一道再做不变；练习页不跳题 | A | 自测 `exercise`「答对 3 道新题：全部和这本书跟到已做 3 道」，只重画那几行；`ExerciseTests`「侧栏已做几道」。「练习页不跳题」没断言（小尾巴） |
| 68 | 侧栏滚下去后导题 / 补答案 / 收藏：停在原处不跳回顶 | B | 自测 `exercise` 已断言不整棵重建；缺滚动位置：先把侧栏滚到习题段，导题后查 clipView `bounds.origin` 不变 |

### §17.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 74 | 勾「答对自动下一题」：单选点对约 0.8 秒后到下一题；点错停住显示解析 | B | 没测试碰这个开关：界面测试勾上后经 `ExercisePracticeView` 提交对的答案，跑 run loop 0.9 秒查 `deck.index + 1`；错的不翻。入口 `Window/Exercise/ExercisePracticeView.swift` |
| 75 | 多选提交、填空全对、主观题「答对了」也自动翻；最后一题不翻 | B | 同上，换三种题型 + 最后一题 |
| 76 | 0.8 秒内手动翻 / 再做一次 / 切列表不再被翻走；取消勾选不翻；重开勾选状态还在 | B | 同上：提交后 0.3 秒内 `deck.go` / `retry` / 切 `.list`，0.9 秒后 index 不再变；偏好键读回 |
| 77 | 平板两种模式同样有开关；模式2 平板答对时 Mac 跟着到下一题不多翻 | D | 平板（「Mac 不多翻一题」那一半可在 `padExercise` 里加：平板交卷 + 平板发 exIndex 后 Mac index 只 +1） |

### §18.4、§21.1、§22.1、§23.1（安卓）

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 85 | 手机上习题顶栏两行不挤，⋯ 里功能能用 | D | 安卓手机 |
| 86 | 上一题 / 下一题在手势条上面，开关不截字 | D | 安卓手机 |
| 87 | 答新题顶栏已做 +1、进度条前进、抽屉数跟着变 | D | 安卓 |
| 88 | 平板模式2 抽屉习题行尾也有「已做/共」 | D | 平板 |
| 89 | 手机上标题下一行有两个开关；错题本只有一个 | D | 安卓手机 |
| 90 | 手机上「重做上次做错的」规则 | D | 安卓（Mac 规则测法见 §12.5-41） |
| 91 | 手机上开着时「全部重做」重新挑 | D | 安卓 |
| 92 | 平板模式2 开 / 关这个开关，Mac 顶栏跟着变、两边同一份 | B | Mac 一侧可测：自测 `padExercise` 发平板的筛选消息，查 `deck.filter == .lastWrong` 且下发的 `exDeck` 列表 = Mac 那份 items |
| 93 | 安卓做完题能写笔记、Mac 同步后看得到 | D | 安卓 |
| 94 | 安卓列表长按删除、回收站恢复 | D | 安卓 |
| 95 | 手机上主观题打字作答、判错进错题本、Mac 看得到 | D | 安卓 |
| 96 | 平板显示 Agent 评语；Mac 手写作答的题提示到 Mac 看 | D | 安卓 |

### §24.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 97 | 选择题选项下面有「手写」演算 | 过时 | §29 拿掉小画板，改每题一张草稿纸 |
| 98 | 翻走 / 重开后演算还在；再做一次画板清空 | 过时 | 同上 |
| 99 | 没交卷时演算翻走再回来还在；两个开关各记各的 | 过时 | 同上 |

### §25.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 100 | 「设置原题区域…」拖框保存 → 原题图只剩那块 | B | 框的存取与 `region` 规整由 `ExerciseTests`（原题框段）覆盖；缺框选表：界面测试驱动 `ExerciseRegionPicker` 拖出框、点保存，查回调的 `region` 与原题图裁出的尺寸。入口 `Window/Exercise/ExerciseRegionPicker.swift` |
| 101 | 再打开：上次的框在；拖动 / 拖边角改大小；「用整页」回到整页 | B | 同上：带初始 region 打开查框位置；模拟拖角查新 region；「用整页」后 region 为 nil |
| 102 | 列表右键「设置原题区域…」同样能用；平板同步后也是那一块 | B | Mac 列表右键 → 打开同一张表（界面测试查菜单项与表）；平板显示那一半 D |
| 109 | 让 Agent 重新框 / 显示整页 | D | 真 Agent；工具层 `update_exercises` 去掉框已由 `ExerciseTests`「原题框：update 去掉框」覆盖 |

### §26.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 110 | 跨页题：选「第 N–N+1 页」框两块 → 原题图上下拼、中间浅灰线、两块字一样大 | B | 切片规则由 `ExerciseTests`「跨页的题：next_regions」覆盖；缺出图：模块 / 界面测试对两块等宽的框出原题图，查两段缩放比相同、总高 = 两段高 + 分隔线。灰线好不好看归 C |
| 111 | 再打开页数停在 N–N+1、两框都在；改回只在第 N 页保存后只剩第一块 | B | 界面测试驱动 `ExerciseRegionPicker` |
| 112 | 顶行、列表「页」一列显示「第 N–N+1 页」/「N–N+1」；引用名字也是 | A | 模块测试 `ExerciseDisplayTests.labelsAndPages`（`pageLabel == "Pages 5–6"`、`pageRange == "5–6"`、`headline` 含页码） |
| 113 | 让 Agent 导跨页题 → 给 `next_regions` 拼上第二块 | D | 真 Agent |
| 114 | 平板两模式看原题是拼好的；最后一页的题不出现「题目在」 | D | 平板（最后一页不出选项那一半可在 Mac 界面测试里查） |

### §27.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 119 | 在别处打开 `exercise_link` → 切到那本书练习页停在那道；题已删弹框 | B | 链接解析已由 `DeepLinkTests`（`ex` → 习题 id）覆盖；缺 App 里的落点：自测把带 `ex=` 的链接交给 App 的链接入口，查习题标签 `deck.current?.id`；删掉的题查 `attachedSheet` |

### §29.5

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 194 | 点「草稿纸」盖满练习区、能写、橡皮 / 框选 / 撤销照常；关闭键或 Esc 收起 | B | 界面测试 / 自测：开 `ExerciseTabView` 的草稿纸开关，查 `ExerciseScratchPane` 显示且 frame = 练习区；经 `AppModel+Scratch` 落一笔查 `host` 会话里多一笔；发 Esc 查 `onRequestClose` 后收起。入口 `App/ExerciseScratch.swift`、`Window/Exercise/ExerciseScratchPane.swift` |
| 195 | 开着草稿纸换题 → 换成那道的纸；翻回来还在；交卷前后都能写 | B | `ExerciseScratchLeaseTests` 只覆盖共用与放手；缺换题：写一笔后 `deck.go(to:)` 查 pane 的 host 换成新题（空）、翻回 strokes 还在 |
| 195a | 纸上浮着题目卡片：拖标题挪位置、点标题收起；重开位置还在；换题跟着换；平板同样 | B | 界面测试 `QuestionCardLayoutTests` 只查了标题落在顶部标题条；缺：拖动后记的比例、收起状态写进 UserDefaults 再建卡片读回、换题后卡片题干变了。平板那一半是 D |
| 196 | 侧栏画板、⌘P、`list_boards` 都看不到题目草稿纸 | A | 模块测试 `BoardStoreTests` ⑧「题目草稿纸存成画板、group_name = exercise，不进画板列表」（侧栏、⌘P、`list_boards` 都读这份列表） |
| 197 | 以前小画板手写过的题：第一次开草稿纸时那次手写已在纸上 | B | 模块 / 界面测试：造一条带 `ink` 的老作答，`ExerciseScratchHost.acquire` 后查纸上笔数 = 老笔画数、库里多了 `board_note` 行、作答里的 `ink` 原样留着 |
| 198 | 平板模式2 草稿纸盖上来、双向实时 | D | 平板（Mac 一侧可测：`exOpen` 后下发的 `scratchpads` 帧里那张 id = 题目 id，见 `padMirror` 写法） |
| 199 | 平板换题先显示「正在打开…」再换纸；离开习题页回原草稿纸 | D | 平板界面 |
| 200a | 安卓模式1 草稿纸 | D | 安卓 |
| 200 | 「让 Agent 批改」附的是草稿纸；`render_exercise_answer` 看到的也是它 | B | `readSchemas` 把 `render_exercise_answer` 列为「造不出带手写的作答」跳过——现在写一笔草稿纸就能造：自测给题的草稿纸写一笔后调它，查 `from == "scratch_paper"` 且有图；附件 = `ExerciseScratchHost.png` 非空 |

### §30.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 201 | 框选表捏合 / 放大后框线粗细不变；拖到边上跟着滚；「适合宽度」回整页宽 | B | 界面测试：`ExerciseRegionPicker` 的滚动视图设 magnification 2，查框线图层 `lineWidth × 倍率` 恒定；调「适合宽度」后页宽 = 视口宽 |
| 202 | 点页面后方向键挪框 1 点、Shift 10 倍、⌥ 改右边 / 下边 | B | 界面测试发 keyDown（←、⇧←、⌥→），查 region 变化量 = 1 / 10 个屏幕点折算 |
| 203 | 保存后原题图正好是框里那块，四周不多一圈 | B | 模块 / 界面测试：对已知 region 出原题图，查裁剪矩形 = region × 页尺寸（不再有 1.5% 边）。入口 `ExerciseOriginal` |
| 204 | 第 N 页勾「不显示这一页」、框第 N+1 页 → 原题图只有 N+1、顶行写第 N+1 页、勾选再打开还在 | B | 规则已由 `ExerciseTests`「跳过的页：skip_pages」覆盖（只留第 N+1 页、显示页码 = 第 N+1 页、还原时带着）；缺框选表的勾选与压暗、保存后回读 |
| 205 | 两页都勾上时「保存」变灰；平板看原题也只有那块 | B | 界面测试查保存按钮 `isEnabled == false`；平板那一半 D |

### §32.6

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 32.6-1 | 阅读理解 / 完形：文章在左题目在右；拖窄变上下排 | B | 界面测试：带 passage 的 `ExercisePracticeView` 在宽 / 窄两种宽度排版，查文章视图与题目视图的相对位置（参照 `ExercisePracticeTests.testOneLayoutPassSettles`）。Agent 导入那一半是 D |
| 32.6-2 | 同篇换题文章不动；换篇滚回顶 | B | 界面测试：滚动文章后 `deck.go` 到同篇另一题查滚动位置不变、到下一篇查回到 0 |
| 32.6-3 | 完形当前空有底色；做完空后面出现选的词；点空号跳到那一题 | B | 界面测试：查文章富文本里当前空的背景属性、作答后文字里含选的词、点链接后 `deck.index`。文章数据规则由 `ExerciseTests`「阅读理解 / 完形填空」覆盖 |
| 32.6-4 | 判完后选中文字右键「高亮」/「去掉高亮」；没判的题没有这两项 | B | 高亮存取由 `ExerciseTests`「题目上的高亮（v27 marks）」覆盖；缺右键菜单项有无与点了之后 marks 变化 |
| 32.6-5 | 「再做一次」高亮看不见、答完回来；同篇别的题显示各自的高亮 | B | 同上，查渲染用的 marks 随作答状态与题目切换 |
| 32.6-6 | 安卓模式1 同样一遍；Mac 的高亮同步到平板位置一致 | D | 安卓 |
| 32.6-7 | 平板模式2 题干先文章后题目、当前空荧光底 | D | 平板 |

### §33.8

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 33.8-1 | Agent 出题存到分组 → 侧栏书后面多一行分组、能练、「原题」「到原页」灰 | B | 导入到分组已由自测 `mcpImport`「导入到分组：不要页码、没有文档」、分组排在书后面由 `ExerciseTests` 覆盖；缺练习页两个按钮 `isEnabled == false` |
| 33.8-2 | 同分组同题号再导 = 更新；另一分组同题号各是各的 | B | `ExerciseTests` §33 段只明确断言了文章按「分组 + 文章 id」认，没找到题本身按分组去重的断言；模块测试两次 upsert 查行数 |
| 33.8-3 | 分组重命名、开着的标签标题跟着换；改成已有名字两组合并 | B | 自测调重命名接口后查标签标题与合并后的计数 |
| 33.8-4 | 解除与 PDF 关联 → 进书名分组，章节 / 记录 / 收藏 / 错题本 / 笔记都在 | A | `ExerciseTests`「解除关联：进以书名命名的分组，原来的章节接在后面」「题目内容、收藏、错题、笔记、标签都不动」；`ExercisePatchTests.groupDetachesAPDFQuestion` |
| 33.8-5 | 列表右键「移到分组 ›」换组 / 新建 / 移出 | B | 数据通过 patch 改章节路径第一级；缺右键菜单接线与结果的分组 |
| 33.8-6 | 删有题的 PDF：确认框说题会保留；删完题在书名分组、记录都在 | A | `ExerciseTests`「再删那篇文档，题还在」「它的作答没有被级联删掉」；确认框那行文字没断言（小尾巴） |
| 33.8-7 | 错题本 / 收藏底下也有分组行，数对 | A | `ExerciseTests`「错题本 / 收藏底下也有分组那一行」「『已做 / 共』认分组」「错题本底下的分组只留错题」 |
| 33.8-8 | 安卓模式1 / 模式2 分组 | D | 安卓 |
| 33.8-9 | 两台设备：一台删有题的 PDF，另一台同步后题和记录都在 | A | 合并逻辑由 `ExerciseTests`「同步：删文档那一批里改成不关联的题还在」「这一批里没带上的那道题也留下了」覆盖（另有 `DetachedExerciseMergeTests`）；真两台设备走一遍是 D |

### §35.4

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 35.4-1 | 主观题作答框写公式 / 列表 / 加粗边写边排版；⌘Return 提交，交卷后「你的作答」一样 | A | 界面测试 `ExerciseFreeAnswerTests.testSubjective`：「不再是纯文字框」、编辑区可编辑、「⌘Return = 提交」、交卷后显示「你的作答」；样张 `look-subjective-light.png` 看排版（排得好不好看归 C） |
| 35.4-2 | 写一半翻题 / 切标签 / ⌘Q 重开，字还在 | A | 模块测试 `ExerciseDraftStoreTests`「flush 写盘、新实例读回」「停手自己写盘」；`ExerciseFreeAnswerTests`「草稿填回编辑区」。⌘Q 时立刻写盘（`applicationShouldTerminate` 调 flush）那一处接线没测（小尾巴） |
| 35.4-3 | 同一题从「收藏」打开看到同一份草稿；交卷后不再出现 | A | `ExerciseDraftStoreTests.decksOfOneWorkspaceShareDraftsAndSubmitClearsThem`：「同一道题在别的组里看到同一份草稿」「交卷后草稿清掉」 |
| 35.4-4 | 填空写一半，退出重开还在 | A | `ExerciseDraftStoreTests`「填空：有一空写了就整组留着」「新实例读回 blanks」 |

## SCHEDULE-PLAN.md §10

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 173 | 侧栏「日程」点开：月历停在今天；‹ › 换月、「今天」回来；窗口标题 / 标签名是「日程」 | B | 自测 `showContent` 覆盖了日程能显示出来；缺：`ScheduleMonthView` 当前月 = 今天所在月、调上 / 下月与「今天」后月份对、`window.title` 与标签名。入口 `Window/Schedule/ScheduleTabView.swift`、`ScheduleMonthView.swift` |
| 174 | 「添加」框回车加到选中那天、光标留在框里；双击月历格子加到那天 | B | 库层读写已由 `ScheduleTests`「计划与事项的读写」覆盖；缺界面：给添加框发 insertNewline 查那天多一件、firstResponder 仍是它；合成双击格子 |
| 175 | 打勾后标题划掉、月历格子同步、侧栏「日程」行尾数跟着变 | B | 库层「改：打勾」已覆盖；缺：列表行文字带删除线属性、月历格子与侧栏日程行计数更新 |
| 176 | 拖一件到别的格子挪到那天；右键「挪到」也行 | B | 库层「挪日子」已覆盖；缺拖放接线（假 `NSDraggingInfo` 喂 `ScheduleMonthView`）与右键菜单动作 |
| 177 | 改标题 / 日期 / 时间 / 时长 / 说明等切走回来还在；说明排版、`[[书名#page=12]]` 显示成「书名 · 第 12 页」点了跳页；编辑 / 完成 / Esc | B | 链接显示文字已由 `ScheduleTests`「说明拿去显示：[[…]] 换成看得懂的链接」覆盖；缺 `ScheduleItemEditor` 改字段后库里值、点链接后 PDF 标签页码、Esc 收回编辑 |
| 178 | 删一件 / 删整份计划：确认框写清几件；「最近删除」能放回 | B | 回收站归档 → 删 → 放回已由 `ScheduleTests` 覆盖；缺确认框文字里的件数 |
| 179 | 看今天时有「过期没做完」、右键挪到今天；「没排日期」在最后 | A | 模块测试 `ScheduleRowsTests.todayListsOverdueAndUndatedSections`、`isOverdueMatchesTheLibraryQuery`；右键「挪到今天」那一项没断言（小尾巴） |
| 180 | Inspector「今天」页：读 PDF 时打勾、加一件、「全部挪到今天」、点卡片跳到日程那一件 | B | 自测 `inspector` 只查了「今天」页的刷新次数；缺这四个动作的结果（库里状态、点卡片后日程标签选中那一件） |
| 181 | 「请 Agent 安排…」：输入框出现那句话；Agent 先看进度再写计划 | D | 真 Agent 行为（输入框出现那句话可做 B） |
| 182 | 「请 Agent 调整这份计划…」：只挪 / 改没做完的 | D | 真 Agent 行为 |
| 183 | Agent 问练了多少题 / 读到哪：用 `workspace_stats` | D | 真 Agent 行为（`workspace_stats` 本身由 `WorkspaceStatsTests` 与 `readSchemas` 覆盖） |
| 184 | 关 App 再开：日程标签还在、停在上次那天；⌘[ 能从别的标签回到日程 | B | 日程标签恢复且是停在的那个：自测 `tabsRestore`（「停在的那个（日程）装进了这个标签」）；缺「停在上次那一天」与跨标签「返回」到日程（`WorkspaceWindows` 的返回历史） |
| 185 | 两台设备连同一服务器：一边打勾 / 排计划，另一边自己刷新 | D | 两台设备（指纹 / 同步表已由 `ScheduleTests`「离线镜像指纹与表结构一致」与 `MirrorFpTests` 覆盖） |
| 186 | 深色模式下月历、列表、详情都看得清 | C | 颜色看不看得清 |

## REF-WINDOW-PLAN.md 待真机验的条目

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §9-a | 小窗默认大小 | C | 观感 |
| §9-b | 拖动阻尼、滚动手感 | C | 手感 |
| §9-c | 小窗快滚时正文渲染有没有被挤（§7 的风险） | B | 自测开参考覆盖层，对 `RefPageStreamView` 连续滚动 N 帧，同时让主阅读区翻页，量主阅读区新页出图到位耗时 / 排队数，与不开小窗时对比设线。入口 `Sources/Reader/Ref/RefPageStreamView.swift`、`App/RefWindowModel.swift`、出图引擎的认领（`setWanted`） |
| §9-d | 平板上笔会不会误触小窗 | D | 平板 |
| §11.3-a | 独立窗口在阅读窗全屏时会不会跟进 space | D | 要真全屏 space；自测能查的只有 `collectionBehavior` 含 `.fullScreenAuxiliary`、App 在前台时层级 `.floating` |
| §11.3-b | 首次弹出的落点 | B | 自测清掉 frame autosave `RefWindow`，以 `window` 形态打开，查参考窗 frame 落在阅读窗右下角内侧、尺寸 = 覆盖层记的尺寸。入口 `Sources/Window/RefWindowController.swift` |
| §11.3-c | 紧凑工具栏里标题 + 页码 + 五枚按钮在小窗宽度下的排法 | C | 观感（「不重叠」可以度量，但工具栏溢出由系统处理） |
| §11.3-d | ⌘+滚轮在两种形态间切换后都还好使 | B | 自测 覆盖层 → 窗口 → 覆盖层 来回切，每次直接调页流的缩放入口（合成滚轮事件不可靠）查放大倍率变了；同时查渲染认领登记表只有当前页流一份（§11.3 坑 1、2） |
| §12-a | 安卓：小窗默认大小、拖动与捏合手感、笔会不会误触 | D | 安卓真机 |
| §12-b | 安卓模式1 第二个 Pdfium 的内存 | D | 安卓真机 |

## TODO.md（`4dc5188^` 版）「同目录共用一个标签」

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 同目录共用-⌘单击 | 侧栏 ⌘ 单击不再是「加入多选」、改为开独立标签；Shift 仍可连选 | B | 自测 `sharedTabKeepsUnsaved` 覆盖的是「共用标签有没存上的正文时另开」，没碰修饰键。测法：给侧栏 outline 合成带 `.command` 的 mouseDown / mouseUp（合成鼠标事件可用），查 `selectedRowIndexes == [那一行]`、另开了一个独立标签（共用标签内容不变）；再合成 Shift 单击查选中扩成一段。入口 `Window/Sidebar/SidebarViewController.swift` `rowClicked()` |

---

## 汇总

| 文档 | A | B | C | D | 过时 | 合计 |
|---|---|---|---|---|---|---|
| QUICK-OPEN | 3 | 7 | 1 | 0 | 0 | 11 |
| TOC-REVIEW | 0 | 4 | 0 | 1 | 0 | 5 |
| SIDEBAR-DRAG | 0 | 5 | 0 | 0 | 0 | 5 |
| NATIVE-TABS | 0 | 10 | 0 | 0 | 0 | 10 |
| MCP | 3 | 10 | 0 | 0 | 0 | 13 |
| EXERCISE | 24 | 44 | 1 | 35 | 5 | 109 |
| SCHEDULE | 1 | 8 | 1 | 4 | 0 | 14 |
| REF-WINDOW | 0 | 3 | 3 | 4 | 0 | 10 |
| TODO ⌘单击 | 0 | 1 | 0 | 0 | 0 | 1 |
| **合计** | **31** | **92** | **6** | **44** | **5** | **178** |

另：QUICK-OPEN §6.5-64 后半句与现行规则相反（应删）；SIDEBAR-DRAG 69「系统让出空位」已改为插入线；EXERCISE 33、37、97–99 过时。

### B 类：按值得做的先后

1. **⌘P 弹出耗时与缓存**（QUICK §9 末句、66、67）：一个自测用例——造大目录 PDF + 2000 道题，量 `show` / `refilter` 主线程耗时，查第二次命中 `heavyCache`、导新题后能搜到。用户报过卡，最该先有回归线。
2. **「重做上次做错的」一轮逻辑**（EXERCISE §12.5-41、42，带动 43、§21.1-92）：`ExerciseDeck.setFilter(.lastWrong)` / `startLastWrongRound` 的模块测试（FakeWorkspace 现成），最省事。
3. **答对自动下一题**（EXERCISE §17.1-74、75、76）：界面测试，提交后跑 0.9 秒 run loop 查 `deck.index`，含「0.8 秒内手动翻就不再翻」的竞态。
4. **MCP 写入 / 读取工具的内容断言**（MCP 16.2 ①–⑥、17.4 ②③④⑥，TOC 5.1-3，EXERCISE §29.5-200）：一个 `mcpContent` 自测用例，`search_text` 命中页与摘要、`add_highlight` / `add_note` 开着与关着两条路（`via`）、`goto` + 返回、`get_current_view.selection`、`create_workspace` 拒绝已存在路径、真资源提供者、`set_toc` → `get_document`、写一笔草稿纸后 `render_exercise_answer`。
5. **系统标签切换**（NATIVE-TABS §10.5.1-1、2、3、4、8，§9.6-a/b）：切 `selectedWindow` 后比 `chromeSnapshot()`、后台标签懒建、Agent 草稿两扇一致、后台标签 MCP 跳页不抢 `padSelectedSessionID`。
6. **⌘P 面板开合与打开落点**（QUICK 58、59、60、62）：`toggle` / `cancelOperation` / resignKey、打开结果与侧栏单击一致、两扇窗口。
7. **侧栏拖放与单击 / ⌘单击**（SIDEBAR 69–73、TODO ⌘单击）：假 `NSDraggingInfo` 喂 `validateDrop` / `acceptDrop`，合成鼠标事件查拖不打开、⌘单击只选这一行并另开。
8. **原题区域**（EXERCISE §30.1-203 先做：严格按框裁的模块测试最便宜；再 201、202、204、205、§25.1-100、101、102、§26.1-110、111 框选表界面测试）。
9. **题目草稿纸**（EXERCISE §29.5-194、195、195a、197）：换题换纸、卡片位置记忆、老手写换算。
10. **自建目录 / 回顾点界面接线**（TOC 5.1-1、2、4）。
11. **日程界面接线**（SCHEDULE 173–178、180、184）。
12. **练习页零散接线**（EXERCISE §9.2-3、5、6、7、8，§9.3-26，§12.5-39，§14.8-50、51，§15.3-55，§16.4-66、68，§27.1-119，§32.6-1–5，§33.8-1、2、3、5）。
13. **菜单与小项**（NATIVE-TABS §10.5.1-5、6、7）：`validateMenuItem` 变灰 / 标题、⇧⌘W 关整组、备份表只弹一张、⌥S 打勾。
14. **参考窗**（REF §9-c 快滚挤占正文出图、§11.3-b 首次落点、§11.3-d 两形态切换后缩放）。


---


口径：A = 已有自动测试覆盖（读过测试代码确认）；B = 能度量、还没自动测试（Mac 本机能测）；C = 纯观感 / 手感；D = 要真机 / 安卓 / 网页 / 两台设备 / 真实大书库 / 真实外部 Agent；「作废」= 清单写的行为已被后来的决定推翻。
一条里既有已测部分又有没测部分时，按「还缺的那部分」定类，已测部分写在说明里。

自测 = `Sources/SelfTest/Cases/`（键在 `SelfTestCase.swift`）；界面测试 = `Tests/UniReaderTests/`；模块测试 = `Packages/UniReaderKit/Tests/`；e2e = `spike/server-client-test.sh`（客户端 `Packages/UniReaderKit/Tools/ServerClientE2E/main.swift`）。

顺带发现：文档里列为测试的 `spike/note-link-complete-test.swift`、`spike/agent-table-link-test.swift`（`MARKDOWN-NOTES-PLAN.md` 文首、`KNOWLEDGE-LINKS-PLAN.md` 文首）已不在仓库里，`[[` 候选与表格链接现在没有任何测试。另外 Agent 正文现在是引擎的单个只读视图 `MarkdownStaticView`（`AgentUserBubbleTests` 第 286 行起断言「整条只有一个只读视图」），`ACP-AGENT-PLAN` §19 那套「按段视图」已经换掉，153~156 是对旧实现写的。`MARKDOWN-NOTES-PLAN` §18~§20、§24 是旧引擎 fork 的清单，2026-12-02 换成 markdown-engine-native 之后要按新引擎重核，表格相关的测试应放引擎仓库。

## MARKDOWN-NOTES-PLAN.md

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §4.3 | 引用目录「转为导入…」：段落消失、`Notes/` 多同名目录、标签跟过去、刚打的字还在、原目录没变 | B | 界面测试：`TestWorkspaces` 建工作区 + 临时目录写进 `note_sources`；开 `MarkdownDocView` 塞未存文字 → 调 `WorkspaceManager.convertReferenceToImported(id:)`（`Sources/App/WorkspaceManager+NoteImport.swift:91`）；查 `Notes/<名>/` 逐字节相同、`note_sources` 没有这个 id、原目录内容与修改时间不变、标签 `noteRef` 换成新位置且编辑器文字还在。再测一遍「本机没有目录、只有 `NotesMirror/<id>/`」从镜像复制那条 |
| §10 ① | 段头右键「添加这台电脑上的位置…」 | B | 直接调 `addReferencedNotesLocation(id:url:)`（`WorkspaceManager+Markdown.swift:61`）：新路径排最前、`localPath` 用它；已被别的源用 / 在工作区里时返回对应的 `AddLocationResult` |
| §10 ② | 另一台电脑同步后段名不再标「不在这台电脑上」、笔记能打开 | B | 合并已有 A：`MirrorDiffTests` 的 `mergeNoteSources` 8 项、服务器 `testNoteSourcesMergePathsAcrossDevices`。缺的是显示：`paths` 里有一条本机存在时，自测读侧栏引用源段标题不带后缀、`noteRootURL` 非空、能开出笔记 |
| §10 ③ | 「位置」子菜单打勾、在访达中显示、移除（至少留一条） | B | 自测用 `sb.selfTestMenuTitles` 取引用源段头菜单，查「位置」子菜单每条路径与勾；调 `removeReferencedNotesLocation(id:path:)`（`:78`）删到只剩一条时查不让删（访达那项不测） |
| §11 数据流 | 本机有目录→发布、没有→订阅、改删跟随、空目录不删光镜像 | A | e2e ⑩b（`main.swift:445` 起：整个传上 `NotesMirror/SRC1/`、隐藏目录不传、有目录的设备不再拉、订阅方逐字一致、删改跟随）；`MarkdownLinkTests` `rootURL` 回落 6 项 |
| §11 界面（文首「服务器镜像 待用户实测」同此条） | B 电脑侧栏标「服务器镜像，只读」，笔记能看、不能改 | B | 临时工作区放 `NotesMirror/<id>/x.md`，`note_sources` 里该源路径都不存在；查侧栏段名带「服务器镜像，只读」、`MarkdownDocView` 编辑器 `isEditable == false`、`saveNoteBody` / `createNote` / `renameNote` / `deleteNote` 都抛错（`WorkspaceManager+NoteEdit.swift`），MCP `edit_markdown` 回「只读副本」 |
| §12 ① | 打 `[[极` 后候选列表在光标下方、贴着那一处 | B | 界面测试：真 `MarkdownDocView` + `NoteLinkCompleter`（`Sources/Window/Markdown/NoteLinkCompleter.swift`），用合成键盘事件打字（引擎只在键盘事件里报正在打的链接）；查 `AgentMentionPopup` 子窗口顶边 ≈ 光标矩形底边（屏幕坐标，记得加回滚动偏移） |
| §12 ② | 回车后正文是 `[[极限的定义]]`、光标在后面 | B | 同上，发回车，查编辑器文本与 `selectedRange` |
| §12 ③ | Esc 后接着打不再弹，换一处再打 `[[` 又弹 | B | 同上，查 popup 可见性 |
| §12 ④ | 列表开着时切标签 / 关窗，列表跟着消失 | B | 同上，切标签 / 关窗后查 popup 窗口不可见、已从父窗口摘下 |
| §13 106 | 段头「新建文件夹…」后侧栏多出空文件夹，「在这里新建」建在里面 | A | 自测 `sidebarSegments`（`PanelCases.swift:251` 起）：「建笔记目录」「目录里建一篇笔记」，侧栏笔记段增量更新且与重建的树逐行一致；目录菜单含「在这里新建」「新建文件夹…」 |
| §13 107 | 子目录下新建、父目录自动展开、同名再建得「名字 2」 | B | 调 `createNoteFolder(named:…)` 两次查返回名；`sb.selfTestExpanded` 查父目录展开 |
| §13 108 | 一篇笔记都没有时「文件 › 新建笔记文件夹…」后出现「笔记」段 | B | 空工作区走同一菜单动作，查 `SidebarTree` 出现 notes 段 |
| §14 125 | Agent 在引用的 Obsidian 目录下建笔记：侧栏马上有、文件在 vault 对应目录、别的没动 | B | 自测照 `MCPCases.readSchemas` 的写法 `catalog.call("create_markdown", …)`，来源指向临时引用目录；查文件位置、其它文件修改时间不变、侧栏笔记段有这一行 |
| §14 126 | 再建同名：收到「已存在」、改用 `edit_markdown`，不多出「名字-2」 | B | 工具那半可测：同名再调查 `isError` 与文案、目录里没有第二个文件。Agent 改用哪个工具属外部 Agent 行为（D），不测 |
| §15 127 | 刚打字就让 Agent 改名：标签不关、光标与滚动不变、字还在、标题新、Finder 文件名变 | B | 开 `MarkdownDocView` 塞未存文字、记 `selectedRange` 与 clip 原点 → `catalog.call("rename_markdown")` → 查还是同一个视图实例、文字、选区、滚动位置、窗口标题、磁盘文件名 |
| §15 128 | 有 `[[旧名字]]` 时改名：回话列出、链接没改 | 作废 | §22（2026-11-17）改为自动联动改链接，按 §22 210~212 测 |
| §15 129 | 挪到不存在的多级目录：侧栏在新目录下、`[[名字]]` 照样能点 | B | `catalog.call("rename_markdown", folder: "a/b/c")`，查文件、侧栏、`NoteIndex.note(for:)` 解析到新 ref |
| §15 130 | 只改大小写能改；同一篇开在两扇窗口 + 一个小窗时改名三处都跟、都不关 | B | `renameNote(ref, to: "ABC")`（`WorkspaceManager+NoteEdit.swift:109`）在不分大小写的卷上查成功；开两扇 `ReaderWindowController` + `NoteWindowController` 查三处 ref 都换成新的、视图没重建 |
| §16 131 | 内建挪进 Obsidian 目录：vault 出现、内建那篇进系统废纸篓、标签跟过去 | B | `moveNote(_:title:folder:toSource:)`（`:180`），查新文件、原路径不在、标签 `noteRef` |
| §16 132 | 改名 / 挪笔记目录：笔记都在、标签跟过去、手动顺序还在 | B | `moveNoteFolder`（`:240`），查文件、标签、`note_order` 换了前缀（`remapNoteOrder`，`SidebarOrderTests` 里没有这条） |
| §16 133 | Agent 删一篇：客户端弹确认、Finder 废纸篓找得到、回话列断链 | B | 工具那半：`catalog.call("delete_markdown")` 后原路径不在、返回 `broken_links` 内容对（规则 A：`MarkdownLinkTests` 的 `linksBroken`）。弹确认是外部 Agent 客户端的事（D） |
| §16 134 | 问哪些笔记链到这篇（带行号）、全库断链 | B | `mcpReadSchemas` 已真调 `markdown_links`，只验结构；补：造两篇互链 + 一条断链，查 backlinks 行号与 broken 列表内容 |
| §16 135 | 让 Agent 打开笔记：已开就切过去，没开就新开 | A | `open_markdown` → `MCPFacade.openMarkdown` → `delegate.show(.markdown…)`（`MCPFacade+Markdown.swift:124`）；自测 `showContent`（`TabCases.swift:418` 起）查 7 种内容显示一次进标签、再显示一次切回同一个标签不另开窗 |
| §16 136 | 「把第 12 页那张图放进这篇笔记」：末尾出图、`attachments/` 有文件；Agent 先看 `render_page region` | B | 工具那半：`catalog.call("add_markdown_image")` 查正文末尾 `![[…]]` 与文件存在、尺寸对。Agent 先不先看图是外部 Agent 行为（D） |
| §18 157 | 表格新样式，深浅色、宽表两端圆角 | C | 观感 |
| §18 158 | 点格子改字 / Tab / 手柄 / 拖选多格：编辑框正好盖住格子，表头字号一致 | B | 属引擎包：编辑框 frame 与格子矩形比、字体比。测试放 markdown-engine-native 仓库（旧引擎 fork 的清单，按新引擎重核） |
| §18 159 | 拖选进表格整张表被选中，不再出错位半块底色 | B | 属引擎：选区高亮矩形 = 表格外框（同上） |
| §18 160 | 长笔记拖窗口宽度跟手，松手后滚动条长度对 | B | 离屏编辑区逐帧改宽计时（原记录 65→3.8ms），停手后文档高度 = 直接打开的高度 |
| §19 161 | 中文长句表格收进版面宽、格内折行、拖窄重折、标点不在行首 | B | 属引擎：表格宽 ≤ 版面宽、没有横向滚动视图、每行行首字符不是禁则标点 |
| §20 164 | 拖选经过表格的样子（圆角选中色、空白不涂） | C | 观感（几何部分同 159） |
| §20 165 | 点格子编辑：无深色底块、字留原位、淡蓝圆角框，Tab / 变宽 / Esc 无叠字残影 | B | 属引擎：编辑框里文字基线与图上文字位置一致、退出后没有残留子视图；颜色样式算观感 |
| §20 166 | 行列手柄上显示手形、手柄边上一点也能点中 | B | 属引擎：cursor rect 与命中区域外扩量 |
| §22 210 | 侧栏重命名后别的笔记里链接变新名，`#小节`、竖线后的别名还在，点了能开 | B | 改写规则 A（`MarkdownLinkTests` `relinked` 8 项）；缺 App 接线：走侧栏改名那条（`renameNote` + `NoteRelink.run`，`Sources/Window/Markdown/NoteRelink.swift`），查另一篇文件内容 |
| §22 211 | 引用它的那篇正开着、刚打字没停：改名后链接变了、字还在 | B | 同上，另一篇开在编辑器里带未存文字，查编辑器文本同时含新链接与未存的字、磁盘也写了 |
| §22 212 | 让 Agent 改名：回复说链接已自动改好、没有再逐篇改 | D | 外部 Agent 行为。工具结果 `relinked_notes` / `relinked` 字段可并进 §15 127 那条自测（B） |
| §24 | 表格单元格里的链接：显示、点击才跳、悬停提示、Agent 面板表格链接能点 | B | 属引擎：表格链接命中区域与链接色像素重合（原 `agent-table-link-test.swift` 已删，App 侧现在没有测试） |
| §25 167 | 整页笔记 ```swift 代码块着色、灰底、深色跟着换、无语言不着色 | B | 着色器规则 A（`AgentUserBubbleTests` 着色器一节）；缺整页笔记接线：离屏 `MarkdownDocView.setText` 后读代码块范围前景色属性，换 appearance 再读 |
| §25 168 | 批注编辑框与笔记气泡同样着色，气泡深色下仍浅色那套 | B | 同上，换 `MarkdownNoteEditor` / 气泡视图读属性 |
| §25 169 | 长代码块里连续打字不卡 | B | 离屏编辑区 500 行代码块里逐字插 200 次，计每次主线程耗时（验收线 30~60ms） |
| §26（文首「安卓模式1 镜像」同此条） | 平板抽屉多一组「服务器镜像，只读」，没编辑键，Mac 改了跟着变 | D | 安卓真机 + 真服务器。逻辑已有 JVM：`NoteSyncTest`、`NoteSourcesSyncTest`、`MdNotesTest`；真库采用服务器值那段没有 JVM 覆盖 |

## WEB-DOC-PLAN.md

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §8.1 1 | 导入带图片 / css / js 的课件，侧栏出现、标签显示正常；单个 html 导入以它为入口 | B | 导入 / 清单 / 入口规则 A（`WebDocTests`：`importFolder` 隐藏文件不进、去重存、`defaultEntry`）；缺显示：离屏 `WebDocView` 载入后 `evaluateJavaScript` 查 `readyState`、`img.naturalWidth > 0`、样式表生效 |
| §8.1 2 | 视频内嵌与浏览器里都能拖进度条（Range） | B | `byteRange` 规则 A（`WebDocTests` 7 条）；缺接线：对 `WKURLSchemeHandler` 发带 Range 的请求查 206 + `Content-Range` + 字节；浏览器服务用 URLSession 对本机端口发 Range |
| §8.1 3 | 「在浏览器中打开」，子页面链接与相对路径正常 | B | 本机网页服务 GET 子路径 / 相对资源返回 200 且内容对；拉起默认浏览器那一下不测 |
| §8.1 4 | `unireader.set/get` 关再开还在、内嵌与浏览器同一份、另一台 Mac 同步后读到 | B | 存储 A（`WebDocTests` KV）、跨设备 A（e2e 网页段 `main.swift:155` 起，A↔B 双向）；缺桥接：离屏 WKWebView 注入 `WebBridgeScript`，页面里 `unireader.set` 后从 `store.webKVValue` 读；浏览器那路对 `__unireader__` 接口发请求 |
| §8.1 5 | 重命名、换首页、从文件夹重新导入（数据保留）、删除后从「最近删除」恢复 | B | 回收站归档 / 恢复 A（`WebDocTests` 第 136~147 行）；缺 `renameWebDoc` / `setWebDocEntry` / `importWebFolder(_:replacing:)`（`WorkspaceManager+Web.swift`）之后 `web_kv` 还在 |
| §8.1 6 | 服务器工作区另一台设备同步后文件下来、显示正常 | A | e2e 网页段：B 同步后文件齐、哈希对、KV 跟过来又回去、两边行一致、旧版跳过的表补拉 |
| §8.1 7 | Agent 列 / 读 / 改（开着的标签自动刷新）/ 新写并打开 / 读改数据 | B | `mcpReadSchemas` 已真调 `create_web_page` / `list_web_pages` / `read_web_page` / `read_web_page_data`，只验结构；补：开着标签时 `update_web_page`，查 `WebDocView` 重新载入；`write_web_page_data` 后库里值对；`open_web_page` 走 `showWebPage` |
| §8.1 8（Mac） | 回到首页：子页面关标签再开停在子页且后退灰，房子回首页、后退回子页，在首页时房子灰 | B | 离屏 `WebDocView`：导航到子页、关标签再开查 URL 与 `canGoBack == false`；首页动作后 URL = 入口；首页时首页按钮 `isEnabled == false`（`WebToolCapsule`） |
| §8.1 8（安卓） | 同上，安卓模式1 | D | 安卓真机 |
| §8.1 9（Mac） | 记住滚动位置：切标签 / 关再开 / 退出再开都回原处，内容在滚动容器里也行，滚回途中自己滚不被拽回，点链接新页从顶上开始，带图长页连着重新载入位置不变 | A | `WebScrollTests.testWebScroll`（真 WKWebView）：停手才记、滚回途中不记、晚到内容不再拽回、主滚动容器选择器与 `sy`、重新载入三次不变、刚滚完马上刷新停在最新、点链接去别页从顶上；剩「切标签 / 退出」那层 prefs 接线没测（很小） |
| §8.1 9（安卓） | 同上，安卓模式1 | D | 安卓真机 |
| §9 | 第二批安卓模式1 网页整体（表、文件、回收站、镜像、服务器、界面、Agent 八个工具） | D | JVM 260 项过，插桩 / 平板端到端没跑 |

## ANIM-BLOCK-PLAN.md

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §7 A1-1 | 笔记里放块：静态图 → 实时视图盖上不错位 | B | 现在是引擎 `customBlocks`（不是覆盖层）。离屏真编辑区（照 `FoldableBlockViewTests.testEditorFoldMovesContentBelowAndRemembers` 的 `open()`）查 `AnimBlockView` frame = 引擎给块的位置，滚动后仍相等 |
| §7 A1-2 | 播放 / 上一步 / 下一步 / 拖进度 / 点画布 / ← → 空格 | B | 离屏 `AnimBlockView`（`Sources/Anim/AnimBlockView.swift`）：调按钮动作、合成 keyDown，查当前步号；自动播放每步 1.4 秒；滑块拖到 k 步号 = k |
| §7 A1-3 | 光标进出块 | B | 离屏编辑区移动选区进出块的源码范围，查块视图显隐 / 源码显示按引擎现行为切换 |
| §7 A1-4 | 深浅色切换 | C | 观感 |
| §7 A1-5 | grapher 块回归（`GRAPHER-BLOCK-PLAN.md §5`） | B | 不在本表范围，按 GRAPHER 方案分拣；折叠部分已有 `FoldableBlockViewTests` |
| §7 A1-6 | MCP `render_anim` | B | `mcpReadSchemas` 里它在 `skipped`（`MCPCases.swift:201`「要一段合法的 anim 源码」）；用 `AnimText.examples[0]` 真调一次，查返回图片与结构 |
| §13 Mac | Booth / 恢复余数表格的播放观感（高约 680 / 840 点） | C | 观感；推演结果 A（`AnimTests` 穷举乘除 258 项）、布局等高不越界 A |
| §13 安卓 | 安卓模式1 真机显示 | D | 安卓真机（向量一致 A：`AnimVectorsTest`） |
| §14 Mac | 播放 `kit header … hex=`、`encap`、`frag`、SDN 分层图、`dir=right` 树 | C | 观感；解析 / 推演 / 不越界 A（`AnimTests`、`AnimVectorsTests`） |
| §14 安卓 | 真机上同样几块：字段名挤不挤、竖排控制位 | D | 安卓真机（字体不同） |
| §16.4 1 | 平衡因子压不压边 / 相邻结点；旋转时结点滑动边跟着走看得清；A/B/C 指针挤不挤 | B | 压线 / 重叠可量：取 `AnimLayout` 每步物件，小字矩形与别的结点框、边线段求交，指针标签两两不相交。「看得清」那半是观感 |
| §16.4 2 | 连着两次旋转、bst 交换删去的观感 | C | 观感；推演 A（`AnimTests` 核对 LL 两次、根变 5） |
| §16.4 3 | 深浅色下红 / 黑结点与标色外圈分得清 | C | 观感 |
| §16.4 4 | 窄宽度 11 个以上结点小字挤不挤 | B | `AnimTests` 已在 320 / 560 / 720 宽查不越界、id 不重复；补：同一步文字物件两两不相交、缩放后最小字号 ≥ 下限 |
| §16.4 5 | 安卓模式1 同样几块 | D | 安卓真机 |
| §17.8 1 | 分裂时关键字飞上去、边跟着走看得清；删空的虚线框明显 | C | 观感 |
| §17.8 2 | B+ 叶子链箭头、两种查找的标亮顺序 | A | `AnimTests` 第 729 行：3 阶 B+ 插入结果逐结点对、说明里有「改索引」「顺序查找」「比 35 大的 40」；箭头样子算观感 |
| §17.8 3 | 窄宽度 30 个关键字的大树字还看得清 | B | 320 宽不越界已测（`AnimTests` 第 184 行那组）；补：整体缩小后的字号 ≥ 下限 |
| §17.8 4 | 水平滑动走弧线，觉得晃可单独关 | C | 手感判断 |
| §17.8 5 | 安卓模式1 同样几块 | D | 安卓真机 |

## BOARD-NOTE-PLAN.md

§9 没有编号清单，按 §9.4 交互拆成四条。

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §9-a | 分页画板打开按页宽适配、停首页顶，「第 i / N 页」，回中 / 适应内容 | B | 离屏 `ScratchPadNSView` 分页模式：查缩放 = 视口宽 / 页宽、原点 y = 首页顶、页码文字；调回中 / 适应内容后再查 |
| §9-b | 到底继续上拉超过一段松手加一页（沿用最后一页背景） | B | 直接调上拉加页逻辑（`ScratchPadNSView.notePull`）超过阈值，查页数 +1、新页模板 = 最后一页（合成滚轮不可靠，绕过手势） |
| §9-c | 页右键插页 / 删页 / 改背景，「页面」弹层批量设背景 / 删，改页面大小；改后撤销栈清空 | B | 直接调 `DocSession+BoardPages.swift` 的 `insertBoardPage` / `deleteBoardPages` / `setBoardTemplate` / `setBoardPageSize`：查页序、笔迹与图跟着页平移（`shiftBoardItems`）、库行、撤销栈空。现有 `BoardStoreTests` 只盖布局 / 坐标换算 / 模板几何 |
| §9-d | 分页滚动、加页的手感 | C | 手感 |
| §10.1-a | Mac 收到平板 `boardViewport` 按 id 只写三列、不广播不挪视图；Mac 离开时不覆盖平板刚存的位置 | B | 自测照 `padMirror` 发 `{"type":"boardViewport","id":…}`，查 `board_note.viewport_*`、开着的视图原点不变、切走标签后库里还是平板那份（`AppModel+Board.applyBoardViewport`、`ScratchPadNSView.savedViewport`）。线格式 A（`WireCodecTests` 第 202 行） |
| §10.1-b | 模式2 平板复位 / 回传的手感 | D | 平板真机 |
| §11-a | 分块位图画得对、每帧比整层重画省 | A | `ScratchTilesTests.testScratchTiles`：首次 / 平移 / 新增 / 擦除 / 挪动 / 换缩放 / 全删光逐像素对照，「分块每帧比整层重画省」（第 174 行）；自测 `scratchPanEmpty` |
| §11-b | 分块后滚动手感 | C | 手感 |
| §12-a | Mac 跟随平板 `boardScroll`：平滑收敛、跟随中不回发、本机一动就停 | B | 自测发一串带时间戳的 `boardScroll`，查锚线 page+frac 收敛到目标、期间 `broadcastBoardScroll` 发出 0 帧、本机滚一下后停止跟随（跟随算法 A：`FollowerStepTests`） |
| §12-b | 画板标签没激活时平板滚动：位置记会话、停手 0.6 秒写库，切回停在新位置（v0.3.4 回归） | B | 不建视图时调 `applyBoardScroll`（`AppModel+Board.swift:56`），等 0.7 秒查 `board_note.viewport_y` 与 `DocSession.boardScrollAnchor` |
| §12-c | 平板点一个 Mac 上没显示过的分页画板：按库里视口折算后广播（v0.3.6 回归） | B | 新会话不建视图，调 `boardSyncAnchor` / `broadcastBoardScroll`（`:33`、`:45`），录下发出的 `boardScroll` 帧查 page / frac |
| §12-d | 跟随的延迟、平滑、两边谁领头的手感 | D | 平板真机 + 人感 |
| §13-a | `list_boards` | A | `mcpReadSchemas` 真调并按声明结构校验 |
| §13-b | `render_board` 出图方向、格线、图片不颠倒 | B | `mcpReadSchemas` 已真调（只验结构）；补：画板放 L 形笔迹 + 上红下蓝的图，解返回的 PNG 查像素位置（`MCPBoardRender`） |
| §13-c | `open_board` | A | `MCPFacade.openBoard` → `delegate.show(.board…)`（`MCPFacade+Board.swift:77`）；自测 `showContent` 盖住画板这种内容 |

## INK-PAGING-PLAN.md §6

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §6 1 | 同一篇文档 `footprint` 对比（前约 10 MB → 后 < 1 MB） | B | 自测照 `scrollInk` 建 N 页写满，开文档后读 `task_vm_info.phys_footprint` 与 `session.strokes.count`（只装窗口内的页），对比全集条数 |
| §6 2 | 快速滚动 / 跳页 / 平板 gotoPage 时笔迹不闪、不缺、不重 | B | 连续滚动 A（自测 `scrollInk`：`lateInkFrames == 0`、不在主线程整页画）；缺跳页与平板 gotoPage：跳到远处一页后查 `lateInkFrames == 0`、该页笔迹 id 集合 = 库里该页、无重复 id（合并规则 A：`InkWindowTests`） |
| §6 3 | 擦除 → 撤销、滚远再滚回、撤销仍正确 | B | 钉页规则 A（`InkWindowTests` `evictable` 带 pinned）；补端到端：擦一笔 → 滚出 keep 范围 → 滚回 → 撤销 → 库行与擦前一致 |
| §6 4 | 删整层 / 删整页后重开文档，库里确实没了 | A | `InkWindowTests`：「删图层 B：3 行没了」「删默认层连老行 6 行」 |
| §6 5 | 画板模式页边宽度开文档即正确，不用滚到那页 | B | SQL 页边 min-max A（`InkWindowTests` x 范围）、`CanvasMarginTests`；补：开文档后还没滚到那页时查会话的页边宽 = 按 SQL 范围算的 `CanvasMargin` |

## BINARY-INK-PLAN.md

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 文首「已实现，待用户实测」：读写 / 过期判定 / 整理 | 二进制点集读写、旧版改过判过期、打开时后台整理 | A | `InkBlobTests` 37 项、跨端向量 `spike/ink-blob-vectors.txt`；自测 `inkCompaction`（在自己的连接上跑、主线程写库不卡） |
| §7 真机打开时间（Mac 那半） | 大画板打开快 | B | 自测 `openTimings` 已有台账；补：造 1640 条 / 16.8 万点画板，断言解码段耗时上限 |
| §7 真机「英语草稿纸」打开时间 | 安卓上那块画板打开时间 | D | 安卓真机 + 用户真实数据 |

## OFFLINE-MIRROR-PLAN.md §12.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 1 | Mac 建的镜像拷到平板打开，笔迹逐页一致 | D | 跨设备（指纹 / 检出向量跨端 A：`mirror-fp-vectors.txt`、`mirror-checkout-vector.json`） |
| 2 | 安卓建的镜像拿回 Mac 打开 | D | 跨设备 |
| 3 | 真 FAT32 / exFAT U 盘上建镜像（WAL） | D | 要验的是安卓 + 真 U 盘；Mac 可用 `hdiutil` 建 exFAT 盘做一半，但替代不了 |
| 4 | 几 GB 工作区建一次要多久、进度跟不跟手、中途返回留不留垃圾 | B | 进度按步 A（`MirrorBuildTests` 第 98 行）；补：合成几 GB 工作区计时、建到一半取消后目标目录与临时文件都不在 |
| 5 | M3 勾选表、镜像图标、安卓「更多」、没带 PDF 的灰一档好不好用 | C | 观感 |
| 6 | 干跑报告读不读得懂、聚合粒度够不够 | C | 可读性判断（报告结构有 `MirrorReportTests` / `MirrorReportOutlineTests`） |

## SERVER-MODE-PLAN.md §13.15「待用户实测」

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 1 | 下载为本地工作区：选位置、进度走完、大书下进去、打开后书 / 笔记 / 图片 / md 都在、菜单是本地那几项 | A | e2e ⑫（`main.swift:633` 起：进度各步、拷 1 份下 1 份、20MB 逐字节、图片 / `Notes/` / 回收站带上、导出那份能打开、新 `workspace_id`）+ `ServerExportTests`；面板与「打开」接线没测（小） |
| 2 | 原服务器工作区照常同步、新那份不上服务器 | A | e2e ⑫：原缓存不动、导出那份 `serverLink == nil`、`srv_*` 与 `sync_base` 去掉、「从服务器打开」不把它当缓存 |
| 3 | 停掉服务器时导出：列出本机没有的书，问「仍然保存」 | A | e2e ⑫「连不上服务器：报出来，没下的书算缺」；问话面板接线没测（小） |
| 4 | 导出中途取消：选的位置什么都没有 | A | e2e ⑫「取消 → CancellationError，不留半成品」「放弃 = 临时目录删掉」 |
| 5 | 「保持离线」：行尾标记、没下的马上下、重开续下 | B | 挑书规则 A（e2e ⑫「保持离线的不管多大都下」）；缺 `ServerSyncCoordinator+PDFs.setKeepOffline` 触发马上下载、`ServerOfflinePrefs` 记录、行尾标记——UI 测试起临时服务器（同 e2e 起法）或给替身客户端 |
| 6 | 「移除本机文件…」：变回下载图标、重开不自动下回、再「从服务器下载」能下 | B | 「移除过的不自动下」A（e2e ⑫）；缺 `removeLocalFile`（`:137`）删文件 + 记「只在服务器上」+ 再下载清掉标记 |
| 7 | 正开着的书不让移除；停掉服务器时报连不上、文件没删 | B | 直接调 `removeLocalFile`：开着标签时抛错；客户端连不上时抛错且文件还在 |
| 8 | 本地工作区右键书没有这三项 | B | 自测 `sidebarSegments` 已断言本地工作区书菜单没有「从服务器下载」（`PanelCases.swift:242`）；同一行补「保持离线」「移除本机文件…」 |

## SEARCH-PLAN.md §8

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 141 | 一次 `search` 列出书页、笔记、批注、习题，链接能跳，扫描书跨行句子能找到 | A | `SearchTests`：跨行整句命中、PDF / 批注 / 习题 / 笔记都搜到、笔记带行号；`mcpReadSchemas` 真调 `search`；链接打开走 `showContent` |
| 142 | 第一次搜大书库说索引没建完、过会儿完整、设置那行块数在涨 | B | 建库中途 A（`SearchTests`「全量那轮还在建」「链接那一路不等全量」）；缺：慢来源刚开时 `catalog.call("search", wait: 0)` 返回里带「还在建」的说明，`SearchService` 状态块数单调增 |
| 143 | 改笔记、加批注后马上搜得到 | A | `SearchServiceTests`（后台对账后刚存的笔记搜得到）、`SearchTests`（指纹变了只重读那一本、旧内容没了新内容在） |
| 144-a | 本机模型：显示「未下载（1.2 GB）」、从 hf-mirror 下载、进度、取消再续 | D | 外网 1.2 GB 下载 |
| 144-b | 算向量期间翻书写字不卡、换说法搜得到意思相近的段落 | D | 要真模型与真实书库（本机已下好模型时「不卡」可改成 B：自测算向量期间测主线程卡顿） |
| 144-c | 删除模型后搜索退回关键词并说明原因 | B | 模型目录不在时 `catalog.call("search", mode: "auto")`，查结果是关键词且带原因字段 |
| 145-a | 换成 OpenAI 兼容接口填 SiliconFlow 密钥，向量重算 | D | 真实外部服务 |
| 145-b | 密钥填错：设置那行显示出错原因，搜索照样有关键词结果 | B | 本机起一个回 401 的假 OpenAI 兼容服务（或给 `Embedding` 替身），查 `SearchService` 状态的上次错误、`search` 仍有关键词命中 |

## SEMANTIC-SYNC-PLAN.md

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| Mac 上传 | Mac 真的把向量传到服务器（`[SYNC-VEC]`） | B | 上传本身 A（e2e ⑪ 用真的 `ServerVectorSync.upload`：只传缺的、跨 2000 一批、算齐清孤儿换 epoch）；缺触发：`ServerSyncCoordinator+LiveSession.swift:117` 每 60 秒按指纹变了才传——对临时服务器开工作区，改一篇笔记，查服务器向量数 |
| 安卓拉向量 / 命中率 | 安卓对着真服务器拉向量、`matched` 比例 | D | 平板 + 真服务器 |
| 33 条换说法 | 安卓与 Mac 对比 33 条问题 | D | 平板 + 真模型 |
| App 内走一遍 | 下载模型 → 同步 → 搜索，搜索不卡 | D | 平板 |
| 模型下载被杀续下 | 后台被系统杀掉下次接着下 | D | 安卓系统行为 |

## ACP-AGENT-PLAN.md（权限卡片 / MCP 调用 / 会话回放、A3）

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §4.0 / §4.0.1 权限卡片（App 侧） | `default` 模式下工具批准：出卡、点选项回给 Agent | B | 卡片视图 A（`AgentPermissionCardsTests`：各宽度装得下、按钮放不下改竖排、回调带请求 id 与选项 id）；缺协议这层：写一个假 ACP Agent 进程（照 `spike/acp-notify-probe.py` 录下的真 Qwen / Claude 通知回放）发 `session/request_permission`，查 `AgentChat` 出卡、回的 outcome 对 |
| §4.0 / §4.0.1 MCP 工具调用（App 侧） | 工具调用卡片与输出 | B | 显示 A（`AgentToolOutputTests`、`AgentFlatRowTests` 工具输出流式）；缺：假 Agent 发 `tool_call` / `tool_call_update`，查条目与卡片状态 |
| §4.0 / §4.0.1 会话回放（App 侧） | `loadSession` 回放历史 | B | 视图 A（`AgentTranscriptTests`「回放中一条都不建」、`AgentUserBubbleTests` 回放分片就地换文字、`AgentMentionTests` 第 114 行回放时认出 Claude 的 `[@名字](file://…)`）；缺：假 Agent 在 `session/load` 时回放录下的通知，查重建出的条目序列 |
| §4.0 / §4.0.1 对真 Agent | 对真的 Qwen Code / Claude Code 跑上面三项 | D | 真实外部 Agent（各家通知字段会变，假 Agent 只能回放录下的那一版） |
| A3 块级 Markdown | 回复与思考过程按 Markdown 渲染（标题 / 列表 / 代码 / 表格 / 公式） | A | 现在走引擎只读视图 `MarkdownStaticView`：`AgentUserBubbleTests`（整条一个只读视图、排出高度、右键「拷贝」+「复制全文」只一项）；块的排版属引擎自己的测试 |
| §19 153 | 流式回复边出字边显示、不闪，表格代码块出完整后正常 | A | `AgentTranscriptTests`（同样条目再刷零操作、只换文字不重建）、`AgentFlatRowTests` 思考过程流式照收 |
| §19 154 | 选中复制含公式 → `$…$`；右键表格 / 代码块 / 文字各自菜单项 | B | 现在测试只查「拷贝」「复制全文」；补：选中含公式的范围执行 `copy:`，读临时剪贴板查 `$a^2$` |
| §19 155 | 宽表格、长代码行：横划只滚这一块，竖划滚整个对话 | B | 用 `CGEvent(scrollWheelEvent2…)` 造只有 deltaX / 只有 deltaY 的事件发给块视图，查块的 clip 原点与对话 clip 原点各自变不变 |
| §19 156 | 习题题干 / 选项 / 解析里的公式：行内与文字对齐、块公式居中 | B | 离屏排版后量行内公式附件与基线的偏差、块公式图 midX = 版面 midX |

## WEB-READER-PLAN.md

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §10.2~§10.5、§11、§11.2 全部 | W1 其余几项（缩放 / 跳页 / 目录 / 刷新回原位）、W2 显示笔迹、W3 手写与文字笔记、界面改版与读取延迟、服务器出图速度、安卓 Chrome 手写笔拖动时页面会不会跟着滚 | D | 网页在浏览器 / iPad / 安卓 Chrome 上跑，App 自测够不到；服务器那头已有 A（`server/Tests` 的 `WebReaderTests`、`PageImagesTests`、`HTTPTests`），网页 `npm test` 25 项、跨端笔迹向量 `spike/web-ink-vectors.txt`；要自动化得另起无头浏览器 |

## ANDROID-AGENT-PLAN.md

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §9.1.1 / §9.4.1 共 13 项 | App 内悬浮小窗、系统悬浮窗 | D | 安卓真机；文档里 13 项已全部打勾（2026-11-16 用户实测通过），清单可以关掉 |

## ANDROID-STANDALONE-PLAN.md §11.1

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| 第 1~67 条（活清单，按号引用） | 安卓模式1 各里程碑的真机项 | D | 安卓真机 + 日志凭据；模拟器能证明的部分见 §11.2 |

## REQUIREMENTS.md「待真机验证」

| 清单号/条目 | 一句话内容 | 类别 | 覆盖测试或测法或原因 |
|---|---|---|---|
| §1.8（Mac 侧） | 客户端删 / 改名草稿纸：Mac 判定落库后 `scratchpads` 全量回推 | B | 线格式 A（`WireCodecTests` 第 138~142 行）；缺：自测照 `padMirror` 发 `scratchRename` / `scratchDelete`，查库与回推的全量（`padMirror` 只盖新建 / 写 / 擦 / 撤销） |
| §1.8（平板侧） | 页面底图与删 / 改名在安卓两模式上显示对（网页采集页已删） | D | 平板真机 |
| §1.9（Mac 侧） | 平板 `bookmarkEdit` 加 / 改名 / 删，Mac 落库后 `bookmarks` 全量回推 | B | 合并规则 A（`TOCMergeTests` 19 项、安卓 `TocMergeTest`）、线格式 A（`WireCodecTests` 第 171~179 行）；缺：自测发 `bookmarkEdit` 三种 op，查库与回推 |
| §1.9（平板侧） | 安卓两模式抽屉目录合并树、红缎带、只认手指不认笔 | D | 平板真机（网页采集页那一端已删） |

## 汇总

| 类别 | 条数 |
|---|---|
| A 已有自动测试 | 19 |
| B 能度量、还没测 | 78 |
| C 纯观感 / 手感 | 13 |
| D 要真机 / 外部 | 28 |
| 作废 | 1 |
| 合计 | 139 |

（安卓 §11.1 的 67 条、安卓 Agent 的 13 项、网页阅读器整份各按一行计。）

### B 类清单（按值得做的先后排）

第一档：回归过的 bug、数据会丢 / 写错的地方。

1. 画板同步滚动的两次回归：标签没激活时平板滚动写库（§12-b）、没显示过的画板按库里视口广播（§12-c）；再加跟随中不回发（§12-a）。入口 `AppModel+Board.applyBoardScroll` / `boardSyncAnchor` / `broadcastBoardScroll`，自测照 `padMirror` 发包。
2. 模式2 `boardViewport`：Mac 只写三列、离开时不盖掉平板那份（§10.1-a）。同一个自测。
3. 「移除本机文件」三条（§13.15 5~7）：开着的不许删、连不上不删、删后不自动下回。入口 `ServerSyncCoordinator+PDFs.removeLocalFile` / `setKeepOffline`，最好给替身客户端，不用起服务器。
4. 「转为导入」（MARKDOWN §4.3）：先复制再取消引用、原目录不动、未存的字跟过去。入口 `convertReferenceToImported`。
5. 改名联动在 App 里的接线（§22 210 / 211）：侧栏改名 + `NoteRelink.run`，开着的编辑器里没存的字不丢。
6. Agent 改笔记那一组（§15 127 / 129 / 130、§16 131 / 132 / 133 / 134 / 136、§14 125 / 126）：一个自测用例按 `MCPCases.readSchemas` 的写法顺次调 `create` / `rename` / `move` / `move_folder` / `delete` / `markdown_links` / `add_markdown_image`，查文件、标签跟过去、未存的字、`note_order`、`relinked` 字段、`broken_links` 内容。一个用例盖住十来条。
7. 服务器镜像只读（MARKDOWN §11 界面）：管理器层拒写 + 编辑器 `isEditable == false` + 侧栏段名。
8. 画板分页操作（BOARD §9-c）：插页 / 删页 / 改背景 / 改尺寸，笔迹跟着页平移、撤销栈清空。入口 `DocSession+BoardPages.swift`，全是纯会话操作，好写。
9. 笔迹窗口端到端（INK-PAGING §6 2 / 3 / 5）：跳远页不缺不重、滚远滚回后撤销仍对、开文档页边宽就对。
10. 网页课件的数据接线（WEB-DOC 4 / 5 / 7）：桥接 `unireader.set` 进库、改名 / 换首页 / 重新导入后数据还在、Agent 改了开着的标签自动重载。

第二档：功能接线，坏了用户会马上碰到。

11. `[[` 候选列表四条（MARKDOWN §12 ①~④）：现在一条测试都没有（原 spike 已删）。合成键盘事件驱动真编辑区。
12. 向量上传的触发（SEMANTIC-SYNC Mac 上传）：LiveSession 每 60 秒按指纹传，对临时服务器测。
13. 网页课件显示 / Range / 浏览器服务 / 回首页（WEB-DOC 1 / 2 / 3 / 8-Mac）。
14. 假 ACP Agent 回放（ACP 权限卡片 / MCP 调用 / 会话回放 App 侧）：一个假 Agent 进程能同时盖住三条，以后换 Agent 版本也能先录再测。
15. 引用目录多路径三条（MARKDOWN §10 ①~③）。
16. 搜索的两种退回（SEARCH 144-c 删模型、145-b 密钥错）与「还在建」提示（142）。
17. 书签 / 草稿纸删改名的 Mac 侧（REQUIREMENTS §1.8 / §1.9 Mac 侧），并进 `padMirror`。
18. `render_board` 出图方向（BOARD §13-b）、`render_anim` 真调（ANIM A1-6）：各几行。
19. anim 块接线（ANIM A1-1 位置、A1-2 播放控制、A1-3 光标进出）。
20. 笔记新建文件夹的两条边角（MARKDOWN §13 107 / 108）、本地工作区菜单补两项（§13.15 8，改一行）。
21. 代码块着色接线与打字耗时（MARKDOWN §25 167~169）。
22. Agent 正文复制公式、横划竖划分流、习题公式对齐（ACP 154~156）。

第三档：性能 / 版面数值，或属别的仓库。

23. 内存与打开耗时数值（INK-PAGING §6 1 footprint、BINARY-INK Mac 打开耗时、OFFLINE-MIRROR 4 几 GB 建镜像 + 取消不留垃圾）。
24. anim 版面重叠检查（§16.4 1 / 4、§17.8 3）：在 `AnimTests` 现有的三种宽度循环里加「文字物件两两不相交、最小字号」。
25. 画板分页打开摆位与上拉加页（BOARD §9-a / §9-b）。
26. 引擎包那几条（MARKDOWN §18 158~160、§19 161、§20 165 / 166、§24）：测试应写进 markdown-engine-native 仓库，先按新引擎重核清单，再发给引擎会话。
27. ANIM A1-5 grapher 回归：交给 GRAPHER 方案的分拣。
