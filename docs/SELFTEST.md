# 自测模式（Debug 包，2026-12-05）

App 自己按脚本跑一遍常用操作、边跑边计数和计时、写报告后退出。用来验证「改了某处之后，该少发生的事真的少了、功能没坏」，
不占用用户的鼠标，也不碰用户正在用的 UniReader 和它的数据。

## 怎么跑

```bash
bash scripts/selftest.sh                  # 生成工程 → 编 Debug 包 → 复制成自测副本 → 后台跑全部用例 → 打印报告（约 2 分钟）
bash scripts/selftest.sh --no-build       # 不重新编
bash scripts/selftest.sh --only ink,tiles # 只跑这几项
bash scripts/selftest.sh --seed 12345     # 随机的那部分用这个种子（报告抬头写着每次用的种子，照填就重跑同一遍）
```

在 Mac 上跑（Linux 实例里用 `mac bash -c 'cd <仓库> && bash scripts/selftest.sh'`）。脚本退出码：全过 0，否则 1。
编译前先跑 `build-mdcore.sh` 和 `xcodegen generate`（新加 / 拆分的源文件才编得进去）；报告抬头的标签是提交号，有没提交的改动（含已暂存、新文件）就加「+未提交改动」。
输出在 Mac 的 `/tmp/unireader-selftest/run-<时间>/`：`report.txt`（报告）、`progress.log`（边跑边写）、`done`（PASS / FAIL / ABORT 原因）、
`home/`（这次的临时家目录：工作区、缓存、`Library/Logs/UniReader-ws.log`）。只留最近 5 次。

## 怎么做到不碰用户的东西

- **副本另起包名**：脚本把 `build/dev` 里的 Debug 包复制到 `build/dev/SelfTest/UniReaderSelfTest.app`，包名改成
  `tech.xvanturing.UniReader.selftest`。偏好设置按包名存（`CFFIXED_USER_HOME` 换不掉偏好设置，2026-12-05 实测），所以必须另起包名；
  单实例守卫也就认不出它，不会把用户开着的那个关掉。副本这一份偏好设置每次启动前清空（`defaults delete …selftest`），
  上一次留下的界面状态（如侧栏收起）不带进下一次。链接协议 / 文档类型 / Sparkle 那几项从副本的 Info.plist 删掉，不抢 `unireader://`。
  App 里再守一道：带了自测参数但包名不以 `.selftest` 结尾就直接退出（`SelfTest.configure`）。
- **临时家目录**：`open --env CFFIXED_USER_HOME=…`，工作区 / 缓存 / 日志都落在那里（App 里取路径都走 `NSHomeDirectory()`）。
- **不开服务**：自测启动不开平板局域网服务、MCP、自动更新，也不恢复上次的窗口（端口和用户开着的那个冲突）。
- 🔴 **要起服务的测试一律用测试端口**（2026-12-06 清理方案第 52 项：`udp-client-test.js` 原来让 harness 用正式端口 8770~8772，用户开着 UniReader 时 harness 起不来、node 端连上的是用户的 App，往它发了鉴权和 UDP 包）：UDP harness 18770~18772、MCP 界面测试 18773、临时服务器 18790（端到端脚本）/ 18791（自测）、假 OCR 服务 8790，都只连本机回环；起服务的一方先确认自己真的起来了再让对面发包。`LANServer` 的端口为此可在构造时传入（默认值是正式端口）。
- **连服务器的用例（键以 `server` 开头）对着临时服务器**（2026-12-10）：`selftest.sh` 跑全部或 `--only` 里有 `server…` 时编 `server/`、
  起一台只听 `127.0.0.1:18791`、数据目录在这次输出目录里（`server-data/`、日志 `server.log`）的临时服务器，地址和配对码经环境变量交给副本，
  跑完关掉；编不出 / 起不来那几项报「跳过」。🔴 **自测全程不碰钥匙串**（自测副本的家目录是临时的，钥匙串却是用户真的那个）：`SelfTest.configure` 一开始就让服务器令牌只记内存
  （`ServerAccounts.selfTestTokens`）、在线向量接口的密钥用空串（`SemanticSearchSettings.selfTestAPIKey`），用户钥匙串里的密钥不会被读出来、发出去。
- **不抢前台、窗口压在最后面**（用户 2026-12-10 定）：App 里把 App / 窗口拿到前面一律走 `AppFront`（`Sources/App/AppFront.swift`，lint `front-only-here` 查），自测副本与界面测试宿主里不激活 App、窗口放在比普通窗口低一层（照常上屏、照常画，始终在用户所有窗口后面）；自测「全程检查」数整轮激活次数与不在最后面那层的窗口（都应为 0），界面测试 `AppFrontTests` 查宿主。测试代码里自己建的窗口也用 `AppFront.orderFront`。
- **不动鼠标**：`open -g` 启动；模拟输入直接调 App 内部接口——平板笔迹走 `AppModel.inkBegin / inkAppend / inkEnd`
  （和平板消息同一段代码），拖选把合成的 `NSEvent` 直接交给 `ReaderView.readerMouseDown / Dragged / Up`，不进系统事件队列，光标不动。
  屏幕上会有自测窗口，但压在所有窗口后面；别去点它（点了会算一次激活，全程检查报失败）。
- **看门狗**：后台线程每 2 秒看一次，超过 7 分钟或内存超过 4GB 就写 `done` 退出。

## 代码在哪

`Sources/SelfTest/`（每个文件整个 `#if DEBUG`，正式包里没有；2026-12-06 清理方案第 54 项按这个结构拆开）：

| 文件 | 管什么 |
|---|---|
| `SelfTest.swift` | 启动参数（`Options`）、跑用例的循环（每项跑完核对现场）、看门狗 |
| `SelfTestCase.swift` | 用例表 `SelfTestCase.all`（键、标题、本体）；会关掉工作区的（`closesWorkspace`）自动排到最后 |
| `SelfTestContext.swift` | 用例共用的现场（那篇 200 页 PDF 的窗口、标签、工作区）与共用动作：`drawStrokes`、`goto`、`pan`、`zoom(_:to:)`、`waitInkPersisted`、`inkSnapshot` / `removeInk(addedSince:)`、`counting`、`resetInspector`、`dismiss`、`treatAsFrontWindow`；现场快照 `Scene` |
| `SelfTestReport.swift` | 报告：`check`（判定）、`metric`（只报不判的数）、`progress.log` / `report.txt` / `done` |
| `Fixtures.swift` | 测试数据：200 页文字 PDF、「一页写满」的 150 笔、按种子算出的连写写法（`handoffPlan`）与它的指纹 |
| `SeededRandom.swift` | 带种子的随机数 `SplitMix64` |
| `Probes/` | `RunLoopTurnObserver`（主 runloop 观察者，释放时自己摘掉）、`MainBusyMeter`（主线程每拍忙多久）、`HandoffWatch` + `HandoffTally`（收笔交接逐拍判定） |
| `Cases/` | 用例本体，按主题分：`InkCases`（笔迹）、`ReaderCases`（阅读区）、`PanelCases`（Inspector / 侧栏 / 窗口 / 搜索 / 导入）、`StoreCases`（落库 / 离线副本 / 备份）、`TabCases`（画板 / 笔记 / MCP「现在开着什么」/ 标签换内容）、`EditMenuCases`（编辑菜单与单键走响应者链）、`PadMirrorCases`（发给平板的笔迹全量 / 追加拼出来与 Mac 一致）、`BoardSyncCases`（分页画板与平板同步）、`MCPCases`（MCP 工具经工具表真调，含 `mcpReadSchemas`）、`MCPContentCases`（MCP 工具结果的内容）、`MCPMarkdownCases`（Agent 改 Markdown 笔记的一组工具）、`QuickOpenCases`（⌘P 快速打开）、`TabChromeCases`（系统窗口标签之间的界面状态）、`RequirementCases`（`REQUIREMENTS.md §9` 里原先没有验证的几条） |
| `TestHost.swift` | 界面测试的宿主模式（见下文「界面测试」） |

- `Sources/Support/Probe.swift`：热路径上的计数器（`Probe.hit(.paneRefresh)`、计时 `Probe.time` / `Probe.elapsed`）与细节记录（`Probe.note`）。
  正式包里也有，但只有自测 / 界面测试里才打开，平时第一行就返回。键是枚举 `ProbeKey`（含义写在枚举里），埋点和检查共用：
  改名编译器管；🔴 删了埋点而键还在，「应为 0」的检查就永远通过——`scripts/lint-rules.sh` 的 `probe-keys` 查每个键都有埋点、都有测试读。
- 访问口（`#if DEBUG` 扩展，名字都以 `selfTest` 开头；2026-12-10 对照代码列全）：
  - `ReaderWindowController`（文件末尾）：`selfTestReaderView`、`selfTestPage`（窗格里的整页内容：笔记 / 习题 / 日程 / 网页 / 图片）、`selfTestInspector`、`selfTestInspectorCollapsed`、`selfTestSidebar`、`selfTestScratchPad`；
  - `SidebarViewController`（单独一个文件 `Window/Sidebar/SidebarViewController+SelfTest.swift`）：`selfTestMismatch`（行与数据对不上时说明哪里）、`selfTestMenuTitles`、`selfTestSelected`、`selfTestExpanded`、`selfTestExerciseDone`；
  - `InspectorViewController.selfTestProgressText`、`PageInkLayer.selfTestMatchesFullRender`（`Reader/ReaderLayers.swift`）、`ReaderPaneController.selfTestScratchPad`、`ScratchPadNSView.selfTestPan`、`MarkdownDocView.selfTestEditors`、`WebDocView.selfTestURLPath`。
  - 另有一处不是访问口、但也认自测：`AppFront.quiet`（自测副本与界面测试宿主不抢前台、窗口压在用户窗口后面）。
  「算不算前台窗口」不另开口子：阅读区只认窗口外壳的 `WindowChrome.isKeyWindow`，自测要量前台窗口的行为时改的就是它（`treatAsFrontWindow`）。
- 窗口摆在哪：`SelfTestContext.homeFrame(in:)` 按屏幕可用区四周留 40pt 算（屏小就缩）。🔴 别写死坐标：摆到可用区外（比如 Dock 底下），
  AppKit 会把窗口推回来，推的那一刻 Dock 大小不同结果就差几点，现场核对时有时无地报「窗口位置变了」（清理方案第 93 项）。
- 启动钩子：`AppDelegate.applicationWillFinishLaunching` / `applicationDidFinishLaunching` 里的 `#if DEBUG` 两段。
- 不靠真窗口的几样（随机数参考值、写法可重现、逐拍判定、观察者收尾、计数）有界面测试 `SelfTestPartsTests`。

## 现有用例（键 → 查什么）

| 键 | 查什么 |
|---|---|
| `ink` | 画 8 笔（每笔 60 点、8ms 一点）：都进会话、都落库；收笔只补画新的一笔（空白页的第一笔整页画一次）；阅读窗格 / 窗口标题 / 侧栏每笔最多刷新几次；Inspector 收起时不刷新；正在写的那一笔只画外框；收笔后那层清空；主线程每点忙多久 |
| `inkHandoff` | 按手写节奏连写 40 笔（笔点 1~3 个一批、笔间隔有长有短，由报告抬头的种子算出，报告里写着这份写法的指纹），1 倍与 1.3 倍各一轮；每一拍画完后核对：已收笔的每一笔都在整页层或「正在写」层里、整页层有笔就有内容、正在写的那一笔画出来后不再变空、整页层不在后台出图（新一笔头一帧晚到只报数），几种情况分开数；没有笔从整页层消失（2026-12-05 用户报「写几笔就有一笔闪一下」后加） |
| `inkBatch` | 一次加 / 挪 / 删 200 笔（框选移动、擦除那种批量改）：写的条数对、库里条数对，报落库对账在主线程花了多久 |
| `lasso` | 框选与擦除的四条路径同一套规则：平板（上行入口）与 Mac 本机（阅读区松手提交）把同样的笔挪过页边，都停在页边、形状不变、结果相同；缩放线宽跟着变、四步撤得回；局部 / 整笔擦除，隐藏图层不被擦；纸上框选不夹、放大、局部擦（清理方案第 70 项） |
| `inspector` | 收起时翻页不刷新；展开后信息页进度对；翻页不整列重建；「今天」页开着时写字不查日程、日程变了会重读；不在笔迹分区时不查笔迹汇总 |
| `tiles` | 放大到 3 倍多：挂上这一档的贴片；小幅平移不重新出图；大幅平移会出图且新贴片盖住视口；缩回 1 倍 |
| `marks` | 加高亮后滚动停下不重画标记层；拖选出选区、选区在矢量层上、拖选时不重画标记层；清掉选区 |
| `frame` | 挪窗口 20 帧：拖动中不存位置，停手后存一次 |
| `thumbs` | 切到缩略图不逐页取 `PDFPage`；只改窗口高度不重报行高 |
| `inkFullPage` | 页上先写满 150 笔，再按平板节奏写 8 笔：收笔只补画新的一笔、不整页重画；补画后屏幕上的整页位图与整页重画一遍逐字节相同（2026-12-05：每次收笔 87ms → 约 9ms，最长一拍 92 → 15ms） |
| `scrollInk` | 连续 20 页各写满 150 笔，连续滚过（每帧 12% 视口高）：当前台窗口时新进来的页不在主线程画笔迹、每一帧视口里都没有「页出来了笔迹还没到」；当后台窗口时照旧当场画、也不晚到。另报没写字的页做对照 |
| `wheelZoom` | 前后 12 页各写一笔，⌘+滚轮放大 12 下、缩小 15 下：途中不拆页、不在主线程画笔迹、不排队出图；停手后补渲完、倍率回报给会话 |
| `liveOnNewPage` | 在还没实化的最后一页开始写一笔，再跳过去：新实化的页上「正在写」那层只画这一笔的外框，主线程上不整页出图（清理方案 P0-31） |
| `exercise` | 导入 6 道选择题；答对 3 道新题：侧栏「全部」和这本书那一行的「已做」跟上、侧栏不整棵重建、书库 / 笔记段不动；答错 1 道：错题本下出现这本书（按身份插进去），侧栏和重建的树一致 |
| `search` | 主线程抄搜索来源清单时不查书的文件位置；对索引时在索引线程上每本书查一次；搜一句页面上的话能命中那一页 |
| `findInDoc` | ⌘F 搜一句页面上的话：搜到那一页、跳过去，锚点都在主线程发（清理方案 P0-9） |
| `matchPulse` | 当前命中闪烁那 0.45 秒：不重画标记层整页位图（清理方案 P0-31） |
| `import` | 一次导入 12 本（页数各不同）：书库多 12 本、页数对；导入时不重扫笔记目录；侧栏只更新书库段（1…12 次）、不整棵重建，和重建的树一致；同一份文件再导一次认得出 |
| `workspaceOnce` | 另开两个标签（各露一次面）：插一次、拔一次盘，「书在不在本机」只重算 2 次（不是每扇侧栏各一遍）；造一批要确认的删除：三扇里只弹一个确认框，弹在眼下在用的那扇（不是先开的那扇）（清理方案第 69 项） |
| `sidebarSegments` | 两本书放进新分组 / 改组名 / 整份倒序 / 解散分组 / 摆回、建笔记目录和笔记、建 / 改名 / 删画板：每步只更新对应的段、不整棵重建，和按现在的数据整棵重建的树逐行一致（节点身份、顺序、显示、大纲视图的行）；选中的书跟着走；画板改名只重画那一行（清理方案第 68 项） |
| `persistRetry` | 用临时触发器让库拒收一行：被拒的批注 / 笔迹不算已存（已落库快照里没有）、没写成的记进了日志，去掉触发器后下一次改动把它补写进库（清理方案 P0-3；文字批注逐条写、笔迹一批一个事务两条路） |
| `smoke` | 整本隔 20 页跳一次、缩放来回、当前页有页图、内存 |
| `mirrorPush` | 给自测工作区建一份离线副本、再开两个标签（各切过去露一次面），源这边加一个书签后模拟 App 切到后台：书签推到副本，且只推一次（清理方案 P0-2；原来每个侧栏各推一份） |
| `mirrorMerge` | 开着的文档上有批注 N；建离线副本、副本上删 N 加 M，再合并回来：眼前这篇 N 没了、M 出来了；接着改别的批注，N 不会被对账写回库（清理方案 P0-44） |
| `inkCompaction` | 塞一万行旧版格式笔迹（没有二进制、payload 带 JSON 点），像打开工作区那样起整理：全部转好；整理期间主线程写库最慢一次 < 100ms（整理在自己的连接上、每批一个短事务，清理方案 P0-1）；塞的行做完删掉 |
| `boardBatch` | 新开一块画板：一次加 / 挪 / 删 150 笔、收一笔，每次只开一个事务、条数对，库里读回的点就是挪过之后的 |
| `scratchPanEmpty` | 新开一块空画板平移 30 次：空着的「正在写」/ 分页 / 框选层不重画（清理方案 P0-31） |
| `mdEmbed` | 建甲 / 乙（乙嵌了甲）/ 丙三篇笔记，开着乙：丙存 5 次乙不重画嵌入，甲存 1 次乙重画一次 |
| `mcpSchemas` | PDF / 笔记 / 画板 / 习题 / 日程 / 网页 / 图片七种标签各开一个：`get_state` / `get_current_view` 都符合声明的结构、报的内容种类对，发给 Agent 的上下文说得出开着什么（清理方案 P0-11） |
| `mcpArgs` | 经 MCP 工具表真调工具：`frac` 传 `"0.5"` 当 0.5、传 `true` 报参数错误；`delete_annotations` 用小写 8 位前缀删得掉、混一个找不到的整批不删；数组里混数字报带下标的参数错误；「跟随 Agent」关着时内置 Agent 的 `goto` 被工具表拦下；写入开关关着也能 `open_schedule`（清理方案 T8 / P0-24） |
| `mcpReadSchemas` | 临时工作区里备好笔记 / 画板 / 网页 / 习题 / 记忆 / 上下文 / 日程 / 回顾点，全部只读工具真调一遍，`structuredContent` 逐键按声明的 `outputSchema` 校验；新加的只读工具没进清单也没写跳过原因就报出来（清理方案 T8，取代 `spike/mcp-schema-audit.py`） |
| `tabsKeepFrame` | 另开 / 关掉标签两次：PDF 那扇窗口不挪、不变大小，另开的标签与它同位置同大小（清理方案第 93 项） |
| `openTimings` | 在 PDF 那个标签里重新打开那本书：设置 › 诊断的打开耗时台账里马上有这次的记录，同步装载的分段齐，后台读完笔迹记上「笔迹到位」（清理方案 P0-32） |
| `switchContent` | 同一个标签里依次换 PDF → 笔记 → 画板 → 习题 → 日程 → 网页 → 图片 → PDF → 空：每次标签报的内容、选中键对，会话里上一种的状态（PDF、Markdown 标记、习题范围、画板）清掉，画板上写的一笔离开时落了库（清理方案 65.2） |
| `tabsRestore` | 开 PDF / 笔记 / 画板 / 日程四个标签、存档（顺序与停在哪一个对）；收掉另开的三个，在新开的空标签里恢复：日程装进这个标签，四个按原顺序（清理方案 65.3） |
| `showContent` | `AppDelegate.show` 显示 7 种内容：标签里是它、返回的窗口装着它；再显示一次切回同一个标签、不另开；开着的 PDF 切到它那个标签；日程带的去处交到标签上（清理方案 65.4） |
| `prefsFollow` | 切夜间模式：阅读区与工具栏按钮跟着换；切平滑滚动跟随：阅读区跟着换；最后恢复原值。「始终显示标签页栏」不查：它在窗口第一次成为前台窗口时才生效，自测副本不抢前台（清理方案 66.2：设置改成按键订阅） |
| `padRequests` | 平板跟着 PDF 标签时：请求切 / 关画板模式只动那个标签；请求新建画板 → 库里多一篇、开在标签里、平板跟过去；请求打开已开着的画板不另开；请求打开还没开的文档 → 开一个标签装它；链接要展开的笔记气泡阅读区当场收到；Inspector 点批注的「编辑」本窗口阅读区弹出编辑 sheet（清理方案 66.3） |
| `missingRecent` | 「最近的工作区」里点一个已经不在的：从最近列表移掉、本窗口当场弹提示（清理方案 67.2：原来写进注册表的属性、由各窗口侧栏认领） |
| `registryWindows` | 开着窗口时登记表说有窗口；另开一个标签再关掉：还有窗口开着，库没关、登记表里还是这个实例（清理方案 66.10：按窗口记的三张表删掉，改问 `readers`） |
| `editMenu` | 经阅读窗口的入口（撤销 / 重做动作、`sendEvent` 按键、拷贝落到窗口控制器）核对：阅读区写一笔撤销 / 重做、按 E 切橡皮；文字框拿焦点时按 E 不切、撤销不动笔迹；草稿纸开着时撤销撤纸上的、工具键照样可用、Esc 关纸后落点回阅读区（清理方案第 67 项） |
| `padMirror` | 录下发给平板的每一帧（`LANServer.recorder`），按平板的规矩拼出它手上的页内笔迹 / 草稿纸笔迹；经平板上行入口写字、擦除、框选挪动、撤销、图层开关、草稿纸写字 / 擦除 / 撤销 / 关纸，每步核对与 Mac 一致，并记下每步发了几份全量、几帧追加（清理方案 66.8 的前置测试） |
| `padHost` | 给 iOS 输入板当服务端：连接、两笔、互相跟随、擦 / 撤销、长按选笔盘、停服务再开后补发；框选与剪贴板、批注与书签、草稿纸、分页画板、笔记、习题。只由 `ios/selftest.sh pad` 跑，平时跳过 |
| `padExercise` | 平板上的习题：平板开一组、翻题、交卷、重做（两步并成一次），Mac 翻题、Mac 收藏一道（库变了）——Mac 那份题组跟着变、平板每步收到的全量 / 翻题条数对（一次操作只推一份）（清理方案第 71 项） |
| `leaveContent` | 给这本书塞 OCR 缓存让它启用 OCR，再换到文件找不到的书 / 改开笔记：内容哈希清空、OCR 关着、不留上一篇的识别文字（清理方案 P0-14） |
| `highlightUndo` | 铺高亮 / 改色 / 改画法 / 删，各走一遍 ⌘Z（重做一次）：会话里的高亮与库里的行都跟着变（清理方案 P0-42） |
| `sharedTabKeepsUnsaved` | 「同一目录共用一个标签」里的笔记因目录只读存不上时，点同目录的另一篇另开标签：编辑区不拆、正文不丢，目录能写了就存得上（清理方案 P0-45） |
| `mcpImport` | MCP 导入习题：逐题校验，缺页码、指向不存在的文章的退回，其余照存；分组导入没有页码 |
| `mcpUpdateAnnotations` | MCP 改标注：批注正文 / 高亮画法 / 书签名一次改完进会话；有一条不合规就整批不改 |
| `overlayPins` | 页上的图钉：文字批注 / 书签 / 回顾点 / 草稿纸各一枚；盖上草稿纸全收起；删一条只拆它那枚 |
| `mcpMarkdownTools` | Agent 改 Markdown 笔记：建 / 同名再建 / 挪进多级目录 / 改名联动改链接 / 插页面图 / 删除后断链 / 反向链接带行号（`MARKDOWN-NOTES-PLAN.md` 原「待用户实测」的几条） |
| `mcpContent` | MCP 工具结果的内容：命中页 / 出图 / 选区 / 跳转与返回 / 列表与会话一致 / 文档开着关着各走对路 / 自建目录读回 / 新建工作区拒绝已存在的路径 |
| `quickOpen` | ⌘P 快速打开：窗口上方居中弹出、再按 / Esc 收起；打开到弹出它的那个标签；两千道题的工作区弹出时主线程占得少、第二次用缓存、新导入的题搜得到 |
| `boardSync` | 分页画板与平板同步：没显示过的画板按库里视口广播；后台时平板滚动停手写库；平板回传视口只写三列 |
| `tabChrome` | 标签之间的界面状态：切标签时侧栏 / Inspector 跟着上一个标签摆、平板跟到新标签；同一工作区开三个标签，「管理备份」只弹一张表（`NATIVE-TABS-PLAN.md §10.5.1` 第 1、6、8 条） |
| `pdfUntouched` | 不改 PDF 原文：写注解 / 高亮 / 书签 / 笔迹后，PDF 文件字节与修改时间不变（`REQUIREMENTS.md §9`） |
| `readingProgress` | 阅读进度：停在第 3 页，换走再换回来回到第 3 页；库里记的页对（`REQUIREMENTS.md §9`） |
| `backupRestore` | 记标记 → 立即备份 → 改标记 → 还原：工作区已关、重开磁盘上的库标记回到备份时、还原点在且是还原前的库、不留临时文件（会关掉工作区，自动排在最后；备份面板还原后会退出 App，这里不退出） |

- **每项跑完都核对现场**（清理方案第 54 项）：和开跑前比——窗口有几扇、PDF 那个标签显示的还是不是那篇、倍率、Inspector、查找词、窗口位置大小、
  是不是还当着前台窗口、库里这篇的笔迹 / 文字批注 / 高亮各几条。对不上记一条「没收拾好现场」的失败，并把界面摆回去（数据摆不回，就以眼下为准接着比）。
  所以用例之间不靠顺序和注释保持现场。
- 用例都跑完后还有一项「全程检查」：界面那条连接在后台线程开过几次事务（应为 0；要跑一阵的后台活该用自己的连接，清理方案 P0-1 / P0-2）。
- 准备好测试文档、用例开跑之前查一项：库里没写「打开集」`open_documents`（开文档不该多一次元数据写，清理方案第 58 项）。

## 加用例

在 `Cases/` 对应主题的文件里写一个 `static func 名字(_ x: SelfTestContext) async throws`，再在 `SelfTestCase.all` 加一行。
动作用内部接口做（别发系统事件），断言用 `x.check`，只报不判的数用 `x.metric`；等待用 `await x.sleep` / `await x.wait(超时) { 条件 }`，别忙等。
要数「某件事发生了几次」就在 `ProbeKey` 加一个键（含义写在那里），在那段代码里 `Probe.hit(.键)`，再在用例里读它（`probe-keys` 查两头都在）。
要随机就从 `x.seed` 起一个 `SplitMix64`，别用系统随机数（偶发失败要能照种子重跑）。
🔴 用完把现场摆回去：开的标签用 `x.dismiss` 收掉，写的笔迹用 `x.inkSnapshot()` 记下开跑前、做完 `x.removeInk(addedSince:)`
（`session.strokes` 只装着看得见附近的页，只从会话里删删不干净），加的批注 / 高亮删掉，倍率、Inspector、窗口位置摆回。漏了会被现场核对记成失败。

## 界面测试（离屏视图 / 图层，2026-12-05，清理方案第 51 项）

自测跑的是「整个 App 走一遍常用操作」；单个视图 / 图层摆得对不对（几何、折行、省略、点了回调带什么、逐像素一致）用界面测试：
测试包 `Tests/UniReaderTests`（XCTest）注入 App 跑，`@testable import UniReader` 直接造真视图。纯逻辑不放这里，放 `Packages/UniReaderKit` 的模块测试。

```bash
bash scripts/uitest.sh                                   # 编测试包 → 复制成另起包名的宿主 → 跑全部（输出在 Mac 的 /tmp/unireader-uitest/run-<时间>/）
bash scripts/uitest.sh --no-build --only AgentPlanViewTests   # 只跑这几组（逗号分隔）
bash scripts/uitest.sh --samples /tmp/samples            # 样张写到这个目录（给人看观感）；平时写进这次运行的临时家目录
```

- **不碰用户的东西**（同自测）：宿主是复制出来的 `tech.xvanturing.UniReader.uitest`（偏好设置另存、单实例守卫认不出它、不在程序坞出现），
  家目录换成临时的。App 被测试拉起时不建菜单 / 窗口、不开服务（`Sources/SelfTest/TestHost.swift`）；包名不是 `.uitest` 就直接退出——
  🔴 **别在 Xcode 里直接按 ⌘U**：那样宿主是正式包名，单实例守卫会关掉用户开着的 UniReader。
- 写法：`final class XxxTests: XCTestCase`，方法 `@MainActor func testXxx()`；断言用 `XCTAssert…`（自带的 `check` 也是转给它）；要出样张用 `Samples.dir("名字")` 取目录。
  等界面更新用 `RunLoop.main.run(until:)` 短暂转一下。
- 🔴 **界面测试用 XCTest，别用 Swift Testing**（2026-12-05 实测，`TestHostTests.testMainQueueDrainsWhileSpinningTheRunLoop` 锁着）：
  Swift Testing 的 `@MainActor` 测试跑在主队列的一个任务里，测试里转主循环时派到主队列的活一个都执行不了（WebKit 回调、引擎的异步排版都等不到）；
  XCTest 从主循环直接调起测试方法，没这个问题。模块测试（`Packages/UniReaderKit`）不碰主循环，照旧用 Swift Testing。
- 🔴 测试里新建的 `NSWindow` 要设 `isReleasedWhenClosed = false` 再 `close()`：默认关窗时 AppKit 自己再释放一次，测试结束时宿主崩溃
  （旧脚本跑完就退出、看不出来）。断言前别对可能为空的值强行取值（`!`）——宿主一崩，这一轮后面的测试都要重启宿主重跑，还会多一份崩溃报告。

- 🔴 **测试窗口不许打扰用户**（2026-12-13 用户报：挂提示框 / 框选原题的表时窗口跑到所有 App 前面，测完没关的还转彩虹圈）：
  测试包的 `TestWindowGuard`（`NSPrincipalClass`）① 把所有窗口上屏的那一下（`orderWindow(_:relativeTo:)`）先放到最后面那层（`AppFront.backLevel`），
  用例自己 `NSWindow(…)` 建的也算；② 每个用例结束时，它开的窗口还在屏上就关掉并打 `⚠️ 留下窗口`，`uitest.sh` 见到就判失败。
  所以：用例里开的窗口测完要 `close()`（挂过 sheet 的先 `endSheet`），放在 `defer` 或 `tearDown()` 里都行。挪到屏幕外面不管用（带标题栏的窗口上屏时会被系统拉回屏内）。
- **抛错的测试失败时，XCTest 报的「caught error」内容可能不是真正抛出的那个**（2026-12-06 实测：`ExerciseImport.validate(...).get()` 被拒收，
  报成了「Web 文件夹不存在」，位置还落在 `TestWorkspaces.swift`）。看着对不上就在每一步加 `do { … } catch { print(error); throw error }` 找真正的那一步。
- **菜单项的 `target` 是弱引用**：测试里建菜单时把动作接收者持有到测试结束（`withExtendedLifetime`），不然 target 被清成 nil、看起来像走响应者链（`MainMenuTests`）。

## 测试分工（用户 2026-12-05 定）

- **好不好看归用户**：配色、间距是否舒服、整体观感——这些没法度量，由用户看。
- **其余一律要有自动测试，由我来写、来跑**：功能对不对，以及一切**能度量**的视觉与性能——会不会闪（每一帧该在屏幕上的内容都在、
  图层不被清空，如 `inkHandoff` 的逐拍核对）、位置对不对（图层 / 视图 / 浮层的几何，换算出来的坐标）、跟不跟手 / 卡不卡
  （主线程最长一拍、每次操作的毫秒数，给阈值）、内存。App 的视觉位置本身就是开发的一部分，不能只验数据。
- 新功能或修 bug：先写能复现问题的测试（改前失败），再改代码。只有纯观感的部分才写进「待用户实测」。

## 边界

- 主线程忙闲 / 毫秒数是这台 Mac、这个 Debug 包上的数：前后对比与「不超过阈值」可以判，别当绝对值宣传。
- 种子定下的是写法（笔长、成批、间隔），定不下系统调度：同一个种子重跑，每一拍落在哪儿仍会有出入。
- 平板那条只走到 `AppModel` 的落墨接口，不经过局域网服务和线格式（那部分有 `spike/` 里的端到端测试）。
