# AGENTS.md — UniReader

macOS 26+ PDF 阅读器（非沙盒，Tahoe 专属，不做低版本兼容）。Swift 5 / AppKit / xcodegen 管理；界面全部 AppKit，SwiftUI 只许出现在红线②列的那一处（详见 `docs/APPKIT-REWRITE-PLAN.md`）。

> 本文件只留每次会话都要用的硬规则与索引；完整细节拆在 `docs/agents/`（同一条规则只在一处维护）：
> `BUILD-DETAILS.md` 发布流程 / Sparkle 密钥 / SPM 包 / 子工程约定，
> `STRUCTURE.md` 各模块结构全文，`PITFALLS.md` 全部「关键坑」实录。

## 构建与验证

```bash
bash scripts/build-mdcore.sh   # Markdown 引擎包（本地路径引用）：检出钉住的 tag + 编预编译库；没改动时一两秒，xcodegen 前先跑
xcodegen generate   # 新增/删除源文件后必做；UniReader.xcodeproj 是生成物，勿手改
xcodebuild -project UniReader.xcodeproj -scheme UniReader -destination 'platform=macOS' \
  -configuration Debug -derivedDataPath build/dev build CODE_SIGNING_ALLOWED=NO
# → 产物 build/dev/Build/Products/Debug/UniReader.app（open 它就能测）
```

- 纯逻辑的单元测试：`swift test --package-path Packages/UniReaderKit`（见下面「纯逻辑模块」）；`spike/` 里只剩集成脚本、向量与工具（`spike/MANIFEST.tsv` 写着每个怎么跑、要什么条件）。
- **界面测试**（离屏视图 / 图层）：`bash scripts/uitest.sh`——宿主是另起包名的副本（同自测），🔴 别在 Xcode 里直接 ⌘U（会关掉用户开着的 UniReader）；写法见 `docs/SELFTEST.md`「界面测试」。
- **推送后 GitHub Actions 自动跑**（`.github/workflows/ci.yml`）：Linux 上服务器测试、macOS 上纯逻辑模块测试、网页阅读器检查；App 与界面测试只在本机跑。
- **一条命令跑完全部自动检查**：`bash scripts/check.sh`（模块测试、服务器测试、界面测试、`spike/MANIFEST.tsv` 里「需要 = 无」的集成脚本、lint、文档检查 `scripts/check-docs.sh`；`--selftest` / `--linux` / `--device` 加跑自测 / Linux 交叉编译 / 平板端到端），提交前跑它。
- **工程规矩的 grep 检查**：`bash scripts/lint-rules.sh`（23 条：红线 ①②⑤⑥、光标区域、材质底次要色、拖拽 `.gap`、自绘投影、MLX 入口、手动 `tile()`、`relayout`、`"paddle"`、`ocrRuns`、写死结构版本号、spike 登记、埋点的键、纯逻辑模块用不到的 `public`、本地化文字重键、从外面戳 `objectWillChange.send()`、标识前缀、设置键名不写字面量、函数不超过 80 行、把 App / 窗口拿到前面只走 `AppFront`（测试里不抢前台）；规则与白名单写在脚本里）。
- **自测模式**（2026-12-05）：`bash scripts/selftest.sh`——App 自己跑写字 / 翻页 / 缩放 / 拖选等用例、计数计时、出报告（约 2 分钟；`--seed` 照报告里的种子重跑同一遍）。
  另起包名的副本 + 临时家目录 + 不开服务，**不动鼠标、不碰用户开着的 UniReader**；用法、隔离方式与加用例见 `docs/SELFTEST.md`。
- 🔴 **测试分工（用户 2026-12-05 定）**：好不好看归用户；**功能对不对、会不会闪、位置对不对、快不快、内存，都是能度量的，必须有自动测试**
  （模块测试 / 自测用例），由 agent 自己写、自己跑，别交给用户实测。只有纯观感 / 要真机的才登记进 `docs/MANUAL-CHECKS.md`（每条前提 / 步骤 / 期望）。细则 `docs/SELFTEST.md`「测试分工」。
- 🔴 **产物只许落在**下表的位置（2026-09-03 定）：

  | 用途 | 路径 | 怎么出 |
  |---|---|---|
  | 开发/测试包（含只为验证编译） | `build/dev/` | 上面那条 `-derivedDataPath build/dev` |
  | 正式分发包 | `build/UniReader-<版本>.zip` | `scripts/package.sh` |
  | GitHub 发布 | 同上 zip + `.dmg` | `scripts/release.sh` |

  `-derivedDataPath build/dev` **不是可选项**（省掉就写进随机 DerivedData 路径）；编译验证也走这条。
  给用户实测**别跑 `package.sh`**（Release + 公证 + 自动 bump 版本），Debug 包够用。
  背景与例外见 `docs/agents/BUILD-DETAILS.md`。
- 发布到 GitHub（`scripts/release.sh` + 发布日志 + appcast/Sparkle）与 **第三方包**（Markdown 引擎 `markdown-engine-native`、Sparkle、`swift-acp`…）：全流程与细则在 `docs/agents/BUILD-DETAILS.md`，**发布/升包前必读**。
- 🔴 **Markdown 引擎是自家的 markdown-engine-native**（2026-12-02 起，Rust 核心 + Swift 包 `MarkdownEngineNative`）：版本钉在 `scripts/build-mdcore.sh` 的 `MDCORE_TAG`，
  源码检出在 `build/mdcore/src`（**别改 / 别引用 `../markdown-engine-native` 开发目录**）。引擎由用户另开的会话 `markdown-engine-native-db` 维护：
  缺接口、行为不对**先发消息给它**，别在 App 里写绕法。UniReader 这边的接法见 `docs/agents/BUILD-DETAILS.md`「markdown-engine-native」。
- 🔴 **App 不带网页**（2026-10-30 用户定）：原先的平板网页采集页（`web/`）已删除，Mac 的局域网服务 `GET /` 只回一句停用说明；
  网页由独立服务器（`server/`）自己提供（方案 `docs/WEB-READER-PLAN.md`，工程在 `server/web/`，W1 已上 NAS，W2 显示笔迹 / W3 手写已写、待用户实测）。别再往 App 里加 HTML 资源。
- 项目级用户规则：不代用户执行安装（brew/pip/npm 一律给脚本让用户跑）；交流用中文或英文。
- **iOS / iPadOS 端（`ios/`，2026-12-24 起，同一个仓库）**：方案 `docs/IOS-PLAN.md`，规则 `ios/AGENTS.md`。它直接编 Mac 的约 80 个源文件（清单在 `ios/project.yml`），
  **改了清单里的文件要连它一起编**：`bash ios/build.sh`（十几秒）；这些文件里要用 AppKit 就用 `#if os(macOS)` 隔开。
- Android 端（`android/`）：构建 `cd android && ./gradlew assembleDebug`，打包 `android/pack.sh`。**其余规则、结构与坑全在 `android/AGENTS.md`（改安卓代码前先读它；结构全文 / 坑全文拆在 `android/docs/agents/STRUCTURE.md` / `PITFALLS.md`），本文件不重复。**
- **纯逻辑模块** `Packages/UniReaderKit`（2026-12-05 起，`docs/CLEANUP-PLAN.md` 第 1 阶段）：工作区库 `UniStore`、服务器同步 `UniSync`、
  App 这一侧连服务器的客户端 `UniSyncClient`（`ServerClient` / `ServerSyncIO` 等）、App 的纯逻辑 `UniCore`（笔迹 / 批注 / 画板模型、习题、日程、Markdown 链接、搜索索引、MCP 协议层等，逐批挪进来，目录见 `docs/agents/STRUCTURE.md` 第一条），App 依赖四个、服务器依赖前两个；单元测试 `swift test --package-path Packages/UniReaderKit`（spike 正在往这里迁）。只给外面要用的加 `public`（`scripts/check-public.py` 按名字查，lint 里跑）。
- **示例工作区**（`starter/`，`docs/STARTER-WORKSPACE.md`）：第一次打开 App 时装的使用指南 PDF 与笔记，三端 × 中英共六份成品。改内容后跑 `python3 starter/build.py`；
  🔴 改了界面上的按钮名、菜单名或默认快捷键，要对一遍 `starter/book.py`。
- 项目主页（`site/`，中英各一页，纯静态、无构建）：推到 main 后 `.github/workflows/pages.yml` 发布到 GitHub Pages。改完跑 `node scripts/site-check.mjs [截图目录]`；
  改了标题文字要重新裁剪标题字体（`scripts/site-font.py`，开头写着用法）。大标题与各段标题的措辞先问用户，别自己编口号。
- 服务器（`server/`，`docs/SERVER-MODE-PLAN.md`）：`cd server && swift test`。它依赖 `UniStore` / `UniSync`——**改这两个模块要三处都验**
  （模块测试、服务器测试、App 编译）。规则与结构在 `server/AGENTS.md`。
  App 侧客户端对着真服务器的端到端：`bash spike/server-client-test.sh`（自起临时服务器，端口 18790）。
  Linux 版在 Mac 上交叉编译（`server/scripts/build-linux.sh`，钉 Swift 6.2.3），**改了 `UniStore` / `UniSync` 也要交叉编译一次**；
  Linux 上的验证用同一个端到端脚本的远端模式（`server/AGENTS.md`「Linux 版」）。
  **服务器发布**走 `server/scripts/release.sh <版本>`（推 tag `server-v<版本>`，GitHub Actions 测试 + 编三个平台 + 发 Release，**不标 Latest**），
  细则 `server/AGENTS.md`「发布」；与 App 的 `scripts/release.sh` 互不相干。
  安卓客户端（`android/…/local/server/`）对着真服务器的端到端 + Mac ↔ 安卓互通：`bash spike/android-server-e2e.sh`（平板经 USB 接着）；
  同步线格式是跨端契约（`docs/PROTOCOL.md §9`，向量 `spike/sync-wire-vectors.txt`），**改 `UniSync` 的 `SyncWire.swift` 要同步安卓 `SyncWire.kt`**。

## 文档地图（改代码前先读对应方案文档）

> **完整索引在 `docs/README.md`**（按主题分组，每份一句话）。方案 / 需求 / 协议 / 待办等文档全部在 `docs/`，新文档也放那里；
> 代码注释与文档里只写文件名的（如 `PROTOCOL.md §9`）都指 `docs/` 下那一份。
> 🔴 **方案文档的文件名和 `## N.` 编号不许改**（代码里约 1500 处按「文件名 §N」引用）；大方案文档开头有「现状摘要」，先读它；
> 超长文档的按日期实现记录挪在 `docs/records/<同名>.md`（编号一致），已完成事项在 `docs/history/<年-月>.md`，过时文档在 `docs/archive/`。

- `docs/TODO.md` — 交接状态 + 待办 + 已知欠账，**第一优先**；做完的条目迁进 `docs/history/<年-月>.md`（`docs/HISTORY.md` 是索引）
- `docs/PROTOCOL.md` — 二进制线格式**唯一契约**（Mac / 安卓字节级一致），改协议先改它；§9 是连接服务器的同步线格式
- `docs/REQUIREMENTS.md` — 需求总表，§9 是每条需求怎么验证（`R-` 编号，`check-docs.sh` 核对引用）；`docs/MANUAL-CHECKS.md` — 只能人看的检查（`M-` 编号）；`docs/agents/BUILD-DETAILS.md` · `STRUCTURE.md` · `PITFALLS.md` — 本文件拆出的三份细节
- 改这些代码前必读：笔迹 → `INK-PAGING-PLAN.md`（`session.strokes` 不再是全集）+ `BINARY-INK-PLAN.md`；窗口 / 标签 / 菜单 → `NATIVE-TABS-PLAN.md §10`；
  阅读区 → `PDF-VIEWER-REBUILD-PLAN.md` + `APPKIT-REWRITE-PLAN.md`；习题 → `EXERCISE-PLAN.md`；MCP → `MCP-PLAN.md`；Agent 面板 → `ACP-AGENT-PLAN.md`
- 跨端硬规则（详见各文档）：
  - 扫描页对齐的变换 / `page_align` / `displayKey` 是三端契约（`SCAN-ALIGN-PLAN.md`）
  - 搜索索引是派生数据，不进 `library.sqlite`、不同步（`SEARCH-PLAN.md`）；块向量按块正文 SHA-256 寻址，**改 `SearchText` 切块要两端一起改**（`SEMANTIC-SYNC-PLAN.md`）
  - 知识关联只从正文里的链接认、不另存关系表（`KNOWLEDGE-LINKS-PLAN.md`）
  - ```anim 解析 / 套件 / 执行（`UniAnim` 模块）改了：`UNIREADER_WRITE_VECTORS=1 swift test --package-path Packages/UniReaderKit --filter AnimVectorsTests` 重生成 `spike/anim-vectors.txt`，并让安卓 `AnimVectorsTest` 过（`ANIM-BLOCK-PLAN.md`）
  - 删 PDF 不删题（`MirrorApply.write` 删文档前先把题摘下来，`EXERCISE-PLAN.md §33`）
- 子目录可自带 `AGENTS.md`（`android/` 即独立 git 仓库 + 自带规则，`server/` 同理）；新子工程照此办理，跨端契约仍留 `docs/`，见 `docs/agents/BUILD-DETAILS.md`

## 红线（用户明确否决过，勿重走）

1. 阅读区**严禁 `PDFView`**（PDFKit 私有 clip view 缺陷 → 缩放跳位/闪烁）。PDFKit 只用 `PDFDocument`/`PDFPage` 解析与出图。**零闪烁纪律照旧**：阅读区图层一律无隐式动画（`QuietLayer`/`QuietShapeLayer`），图只替换不清空，缩放用滚动视图自带放大倍率。
2. **SwiftUI 只用在设置窗每页表单**（`Sources/Settings/`），其余界面一律 AppKit。（原来的另一处——Markdown 引擎的 SwiftUI 包装——2026-12-02 换引擎后没有了：
   新引擎包 markdown-engine-native 的编辑 / 只读视图都是纯 AppKit。编号与「两处」的历史见 `docs/APPKIT-REWRITE-PLAN.md`。）
3. UI 外观**严禁自绘仿系统样式**：系统观感只能用标准控件与材质（`NSVisualEffectView` 等），做不到就用系统默认。
   浮在内容上的卡片 / 工具条 / 圆钮一律用 `GlassShell`（系统玻璃，边和阴影由系统画；2026-12-06 用户看过演示定），**不自己画投影、不画描边**（`scripts/lint-rules.sh` 的 `no-shadow` 规则查）。
4. **材质/玻璃底上的文字与按钮别用次要色/无边框淡样式**（`secondaryLabelColor`、不设 `contentTintColor` 的 borderless）——系统画得极淡、看不见。层级差异用**字号**表达，颜色一律显式 `labelColor`。
   浮窗、侧栏、sheet、弹出框都算材质底（决策 8）；「不可用」：图标设 `isEnabled = false` 交给系统画，文字用 `disabledControlTextColor`（2026-12-06 用户看过演示定；文字标签设 `isEnabled` 不会变淡）。`scripts/lint-rules.sh` 的 `secondary-color` 规则查。
5. **显示页图的窗口 `colorSpace` 必须 = 页图色彩空间（sRGB）**（`ReaderWindowController`/`RefWindowController` 都设 `win.colorSpace = .sRGB`）：不一致时每张页图被 CA 整张重画转色，连滚 10 秒多 600MB。新开带页图的窗口照此设。
6. 存储**弃用 SwiftData**，用工作区 SQLite（`Packages/UniReaderKit/Sources/UniStore/`，macOS 上用系统 libsqlite3、不链第三方库；跨平台 payload 用显式 JSON 数组；
   笔迹点集 v18 起另存二进制列 `points`，读写规则见 `docs/BINARY-INK-PLAN.md`）。
7. 滚动跟随**只跟随不预测**：纯临界阻尼低通，禁速度外推（WiFi 成批投递导致过冲闪回）。
8. 重建 PDF 显示前**必须先与用户确认方案**，不要自行动手。
9. Markdown 笔记**自动维护不许改正文**（用户原话「不要改 `[[]]` 现有的哪怕不兼容也不要改」）：导入/扫描都不动正文；`[[…]]` 按名字解析。
   **例外一：改名 / 挪目录时联动改指向它的链接**（2026-11-17 用户定，`NoteRelink` / `NoteIndex.relinked`）：只换 `[[…]]` 的目标名那一段，锚点、别名、正文别的字不动；
   界面改名与 MCP `rename_markdown` / `move_markdown_folder` 都走它，结果里列给 Agent（`relinked`，别再改一遍）。删除仍只报断链。其余只有用户显式编辑或明确要求走 MCP `edit_markdown`/`update_markdown` 才写。
   **例外二：工作区菜单「数据升级…」**（2026-12-12 用户定，`DataUpgrade`）：旧数据改成新写法，**用户点了、看过数目、确认了才改**；只换该换的那一段（第一项：习题长链接 → 短写法，`ExerciseLinkUpgrade`）。以后要批量改正文的升级都放进这里，别的地方不许自动改。
10. ~~`InkEdit.splitStroke` 与 web 端 JS 版同算法两份实现~~——2026-10-30 网页采集页删除，此条作废（编号保留：别处按编号引用红线）。
11. 删除类操作**先归档再删除，顺序不许反**（回收站；先删再存 = 中途失败就没了）。

## 结构要点（速览）

目录地图：`Sources/App/`（单例 + 渲染管线 + 笔迹纯函数 `InkEdit`/`InkUndo`/`InkWindow` 等）、`Packages/UniReaderKit/`（纯逻辑模块：`UniStore` 工作区 SQLite、`UniSync` 连接服务器的同步线格式 + 客户端算法，App 与 `server/` 共用；`UniCore` App 的纯逻辑）、`Sources/ServerSync/`（App 这一侧：账号 / 局域网发现 / 同步调度；HTTP 客户端与一轮同步的读写在 `UniSyncClient`）、`Sources/Server/`（LAN WS + UDP，契约 `docs/PROTOCOL.md §6`）、`Sources/MCP/`、`Sources/Search/`（全工作区搜索索引）、`Sources/Agent/`、`Sources/Reader/`（阅读区 AppKit，`ReaderView` + 扩展 + `Pane/Ref/Rack/Scratch/`）、`Sources/Window/`、`Sources/Settings/`、`Sources/Markdown/`。**改哪个模块，先读 `docs/agents/STRUCTURE.md` 对应条目 + 该模块方案文档**（文件头还有各 spike 测试）。跨条目的硬约束已抄进上面的红线；其余不变量：

- MCP：`MCPFacade` 是唯一碰 App 活状态处；页码对外 1 起、对内 0 起，换算只在 `PageNo`。
- 变化通知（清理方案 T3，2026-12-09）：模型类 `@MainActor final class`；`ObservableObject` 只在设置页 SwiftUI 要绑、或给界面一条「整个对象变了」的流时用——**订一次、不转发**（会话 / 标签的变化不往标签 / 窗口转发，要画的直接订）。
  工作区级变化发 `WorkspaceEvent`（`ws.events`，App 级订 `WorkspaceEvents.all`）；偏好设置按键订 `Prefs.changes(键)`，别听整个 `UserDefaults.didChangeNotification`；
  一次性命令直接调拥有者（平板请求按 `AppModel.controller(forSession:)` 找窗口），「等视图来取」用 `PendingEvent`；同一拍合并刷新用 `CoalescedRefresh`、隔一段才发一次用 `Throttle`；
  别从外面戳别人的 `objectWillChange.send()`（工作区用 `stateChanged()`，lint `owc-send`）。`NotificationCenter` 只留系统事件（卷挂载、外观、零点；编辑菜单第 67 项起走响应者链）。
- DeepLink/MCP：🔴 「让某样东西显示出来」只有 `AppDelegate.show(_ content: TabContent, in:window:activate:)` 一份（`AppDelegate+Show.swift`；日程 / 习题是带去处 / 题组状态的一行包装），别在两边各写找标签/挑窗口。
- Agent 面板：只住 Inspector「Agent」页；流式碎片只就地换文字、不重建视图。
- Markdown 笔记：`DocTabModel.noteRef` 与 `docID` 互斥；`WorkspaceWikiIndex` 一个工作区一个；存正文刻意不调 `refreshNotes()`。
- OCR：消费方一律 `DocSession.ocrVisibleRuns(page:)`（已滤水印块），`ocrRuns` 只给落库、别直接消费。
- OCR 引擎：选择只在 `OCRBackend`（云端与本机服务共用 `PaddleOCR` 那套 job 客户端），缓存 provider 按引擎分开，别在调用处比 `"paddle"` 字面量。
- 扫描页对齐：新增出图口必须传 `session.pageAlign(i)`；显示身份用 `displayKey` 别用 `contentHash`。
- Inspector：真分栏、不叠在阅读区上（工具栏带 `.inspectorTrackingSeparator`）。

## 已知关键坑（速记）

全文在 **`docs/agents/PITFALLS.md`**（按模块分节，含排障打点日志开关）。最常撞的：

- 设置页每项必须绑 SwiftUI 自己的状态（`Binding` 包静态属性 = 点了没反应）；`@Published` 在 `willSet` 发出，Combine 回调里读到旧值，合并到下一拍刷新用 `CoalescedRefresh`（P-SUB-02）。
- 滚动条：异步高度变化后**只能 `needsLayout` + `reflectScrolledClipView(_:)`，别手动 `tile()`**（唯一例外 `ReaderView.retileIfScrollersOverlapContent`，P-SCROLL-01）；页宽不能拿 tile 后的视口宽算（`fitAvail` 按滚动视图外框）。
- 工作区库：一条连接上的事务整段持锁，**要跑一阵的后台活（整理笔迹、离线副本合并）开自己的连接（整理笔迹用 `LibraryStore.openBackgroundConnection()`，离线副本合并在 `MirrorSync` 里两边各开各的）、每批一个短事务**，别占界面那条（P0-1，PITFALLS「工作区库」）。
- 写操作没做成：一律 `throws`，由发起它的窗口 `Alerts.report` 说原因（P0-7）；别 `try?` 吞掉用户操作的写库错误，也别回到 `lastError` 这类没人读的旁路（PITFALLS「工作区库」）。
- 「重排 + 钉回」事务（refit/rebase/applyZoom）必须走 `ReaderView.relayout { }`（途中的位置通知不理、钉回后按最终几何摆一次），否则错误页码会写进阅读进度、屏幕上的页被拆了重建。
- 流式/列表 UI 增量重排，新视图先进 stack 再激活约束；隐藏页只攒不排、停手再排。
- Markdown 引擎包的编辑区 `MarkdownEditorView` **不是 `NSText`**（网页也不是）：按「焦点在不在能打字的地方」判断的用 `NSWindow.typingHasFocus` / `undoBelongsToText`（`Reader/EditSurface.swift`）。
- 编辑菜单（撤销 / 剪切 / 拷贝…）与阅读区单键走响应者链（清理方案第 67 项）：阅读区 / 草稿纸实现 `EditSurface`，窗格给出落点；`NSWindow` 本身接 `undo:`，撤销与单键在 `ReaderNSWindow` 里分，别再发通知认领。
- 侧栏按段订阅、按节点身份增量更新（清理方案第 68 项）：哪几段哪几行只在 `SidebarTree`，增删挪用 `SidebarDiff`；新行种类加在 `SidebarTree`，别订工作区 `objectWillChange` 整棵重建。
- 引擎包是本地路径引用：`build/mdcore/src` 不在 / 没编过时 Xcode 解析包就失败——xcodegen 前先 `bash scripts/build-mdcore.sh`（细则 `BUILD-DETAILS.md`）。
- Tahoe 工具栏（`NSToolbar`）：相邻的图标 item 自动粘成一个玻璃胶囊，每枚按钮一个独立 item、组与组之间用 `.space` 断开；只有缩放三枚是固定的 `NSToolbarItemGroup`；item id 不许改（P-TB-01）。
