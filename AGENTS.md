# AGENTS.md — UniReader

macOS 26+ PDF 阅读器（非沙盒，Tahoe 专属，不做低版本兼容）。Swift 5 / AppKit / xcodegen 管理；界面全部 AppKit，SwiftUI 只许出现在红线②列的两处（详见 `docs/APPKIT-REWRITE-PLAN.md`）。

> 本文件只留每次会话都要用的硬规则与索引；完整细节拆在 `docs/agents/`（同一条规则只在一处维护）：
> `BUILD-DETAILS.md` 发布流程 / Sparkle 密钥 / SPM 包 / 子工程约定，
> `STRUCTURE.md` 各模块结构全文，`PITFALLS.md` 全部「关键坑」实录。

## 构建与验证

```bash
xcodegen generate   # 新增/删除源文件后必做；UniReader.xcodeproj 是生成物，勿手改
xcodebuild -project UniReader.xcodeproj -scheme UniReader -destination 'platform=macOS' \
  -configuration Debug -derivedDataPath build/dev build CODE_SIGNING_ALLOWED=NO
# → 产物 build/dev/Build/Products/Debug/UniReader.app（open 它就能测）
```

- 无测试 target；验证走 spike 脚本：`swift spike/<name>.swift`（如 `store-test.swift` 32 项 DAO、`ink-store-test.swift` 21 项）。
- 🔴 **产物只许落在**下表的位置（2026-09-03 定）：

  | 用途 | 路径 | 怎么出 |
  |---|---|---|
  | 开发/测试包（含只为验证编译） | `build/dev/` | 上面那条 `-derivedDataPath build/dev` |
  | 正式分发包 | `build/UniReader-<版本>.zip` | `scripts/package.sh` |
  | GitHub 发布 | 同上 zip + `.dmg` | `scripts/release.sh` |

  `-derivedDataPath build/dev` **不是可选项**（省掉就写进随机 DerivedData 路径）；编译验证也走这条。
  给用户实测**别跑 `package.sh`**（Release + 公证 + 自动 bump 版本），Debug 包够用。
  背景与例外见 `docs/agents/BUILD-DETAILS.md`。
- 发布到 GitHub（`scripts/release.sh` + 发布日志 + appcast/Sparkle）与 **SPM 第三方包**（`swift-markdown-engine` fork、Sparkle、`swift-acp`）：全流程与细则在 `docs/agents/BUILD-DETAILS.md`，**发布/升包前必读**。
- 🔴 **App 不带网页**（2026-10-30 用户定）：原先的平板网页采集页（`web/`）已删除，Mac 的局域网服务 `GET /` 只回一句停用说明；
  网页由独立服务器（`server/`）自己提供（方案 `docs/WEB-READER-PLAN.md`，工程在 `server/web/`，W1 已上 NAS，W2 显示笔迹 / W3 手写已写、待用户实测）。别再往 App 里加 HTML 资源。
- 项目级用户规则：不代用户执行安装（brew/pip/npm 一律给脚本让用户跑）；交流用中文或英文。
- Android 端（`android/`）：构建 `cd android && ./gradlew assembleDebug`，打包 `android/pack.sh`。**其余规则、结构与坑全在 `android/AGENTS.md`（改安卓代码前先读它），本文件不重复。**
- 服务器（`server/`，`docs/SERVER-MODE-PLAN.md`）：`cd server && swift test`。它经符号链接直接编 `Sources/Store/`、`Sources/Sync/`、
  `Sources/App/BackupRetention.swift`——**改这几处要两边都验**。规则与结构在 `server/AGENTS.md`。
  App 侧客户端对着真服务器的端到端：`bash spike/server-client-test.sh`（自起临时服务器，端口 18790）。
  Linux 版在 Mac 上交叉编译（`server/scripts/build-linux.sh`，钉 Swift 6.2.3），**改了 `Sources/Store/` / `Sources/Sync/` 也要交叉编译一次**；
  Linux 上的验证用同一个端到端脚本的远端模式（`server/AGENTS.md`「Linux 版」）。
  **服务器发布**走 `server/scripts/release.sh <版本>`（推 tag `server-v<版本>`，GitHub Actions 测试 + 编三个平台 + 发 Release，**不标 Latest**），
  细则 `server/AGENTS.md`「发布」；与 App 的 `scripts/release.sh` 互不相干。
  安卓客户端（`android/…/local/server/`）对着真服务器的端到端 + Mac ↔ 安卓互通：`bash spike/android-server-e2e.sh`（平板经 USB 接着）；
  同步线格式是跨端契约（`docs/PROTOCOL.md §9`，向量 `spike/sync-wire-vectors.txt`），**改 `Sources/Sync/SyncWire.swift` 要同步安卓 `SyncWire.kt`**。

## 文档地图（改代码前先读对应方案文档）

> 方案 / 需求 / 协议 / 待办等文档**全部在 `docs/`**（2026-10-30 从根目录挪过去）；根目录只留 `README*.md` / `AGENTS.md` / `CLAUDE.md`，新文档也放 `docs/`。
> 代码注释与文档里只写文件名的（如 `PROTOCOL.md §9`）都指 `docs/` 下那一份；文档里其余路径一律相对仓库根目录写。

- `docs/TODO.md` — 交接状态速览 + 待办 + 已知坑，**第一优先**（只留进行中/待办）；`docs/HISTORY.md` — 已完成事项归档（TODO 条目做完即迁入）
- `docs/REQUIREMENTS.md` — 需求与 §8 工作区持久化方案
- `docs/PROTOCOL.md` — 二进制线格式**唯一契约**（Mac / 安卓两端字节级一致；JS 版 `spike/wire.js` 只给 node 测试用），改协议先改它；§9 是连接服务器的同步线格式（App ↔ 服务器）
- `docs/PDF-VIEWER-REBUILD-PLAN.md` — 阅读区 v2（`PageStreamView`）的五条硬指标与零闪烁纪律
- **`docs/APPKIT-REWRITE-PLAN.md`** — 界面整体重写为 AppKit（含阅读区，2026-09-19 拍板，`appkit-rewrite` 分支）：§7.1 实测清单、§9 实现记录；`docs/APPKIT-WINDOW-PLAN.md` 是被它取代的前身
- `docs/REF-WINDOW-PLAN.md` — 参考窗（只读浮窗）；`docs/OFFLINE-MIRROR-PLAN.md` — 工作区离线镜像（Mac + 安卓模式1，三方合并）
- `docs/INK-PAGING-PLAN.md` — 笔迹内存按页窗口加载/淘汰（**`session.strokes` 不再是全集**）；改笔迹代码前先读
- **`docs/BINARY-INK-PLAN.md`** — 笔迹点集二进制（schema v18，`points` / `points_at` 两列；payload 不再存点，开库后台整理老行）；改笔迹读写 / 落库前先读
- `docs/MCP-PLAN.md` — MCP 服务（内置 HTTP 端点给外部 Agent）；§15/§16/§17 是实现记录
- `docs/ACP-AGENT-PLAN.md` — Agent 面板（ACP 客户端）；§2 fork 做法、§7 Markdown 正文（§19 起按段显示）、§8 `@` 选文件、§12 Agent 上下文（v23 `agent_context`：Agent 写的交接摘要，换 Agent 接着聊）、§13 多 Agent 并行（一扇窗口几段对话，`AgentChatsView` 标签条）、§21–22 工作区记忆与对话记录（v25 `agent_memory` / `agent_turn`，随同步、进搜索）
- `docs/IMAGE-NOTE-PLAN.md` — 图片笔记（note kind=6 + `image` 表 v13 + `Images/`，内容寻址、待删除 30 天）
- `docs/SCAN-ALIGN-PLAN.md` — 扫描页对齐（每页旋转+平移，按内容哈希记）：**开着时对齐后的页面就是页面坐标**；变换/`page_align`(v14)/`displayKey` 是三端契约
- `docs/SCAN-ENHANCE-PLAN.md` — 扫描页增强（出图时处理、不改 PDF）：算法版已落地，AI 调研暂停、接着做看 §3.5
- **`docs/BACKUP-PLAN.md`** — 回收站 + 定时备份两套兜底（`Trash/` 快照归档、`VACUUM INTO` 分级稀释）
- `docs/URL-SCHEME-PLAN.md` — `unireader://open?…` 链接（Obsidian / Agent 点回某页某条笔记）；导出 Obsidian 不做进 App，按 `skills/unireader-obsidian-export/SKILL.md` 做
- **`docs/MARKDOWN-NOTES-PLAN.md`** — 工作区 Markdown 笔记（内建 `Notes/` + 引用的外部目录；侧栏多级树；标签页编辑自动保存）
- **`docs/BOARD-NOTE-PLAN.md`** — 画板笔记（v16 无限白板 + v17 分页模式）：运行时 = 会话里一张永远开着的草稿纸；协议 0x52~0x55；§8/§9 是实现记录
- **`docs/EXERCISE-PLAN.md`** — 习题（schema v20 `exercise` / `exercise_attempt`）：Agent 识别 PDF 上的选择题经 MCP `import_exercises` 导入，
  第四种标签页里练习 / 错题本（答错进、只能手动出）/ 收藏；Agent 操作说明 `skills/unireader-exercise-import/SKILL.md`；
  §10 安卓两种模式（模式2 与 Mac 共用同一份进度，协议 `docs/PROTOCOL.md §4.9`）+ 离线镜像同步习题；
  §11 填空 / 主观题（v21：手写小画板、自己判、Agent 经 MCP 读作答并批改；本轮平板只显示题干）；
  §12 题目笔记（v22 `exercise.note`，判完才显示）+ 顶栏「重做上次做错的」（只练上一次结果是错的题；本轮只做 Mac）；
  §17 答对自动下一题（练习页底部开关，Mac + 安卓）；
  §19 题目标签（v24 `exercise.tags`，自由添加，练习页 / 列表 / 顶栏筛选 + MCP `tags`）；
  §32 英语阅读理解 / 完形填空（文章放每道题的 payload，空写成 `{{21}}`，练习页文章一栏）+ 题目上的高亮（v27 `exercise.marks`，判完才能划）；
  §33 习题可以不关联 PDF（v28 不改表：`document_id` 为空、章节第一级 = 分组名，范围里用 `ExerciseScope.looseId`；🔴 删 PDF 不删题，
  `MirrorApply.write` 删文档前先把题摘下来）
- **`docs/ANDROID-AGENT-PLAN.md`** — 安卓 Agent（模式1，2026-11-15）：平板直连 OpenAI 兼容接口（JetBrains Koog 1.3.0 的客户端），工具在本机用 Kotlin 实现、名字参数照 Mac MCP；阅读界面右侧一栏
- **`docs/SCHEDULE-PLAN.md`** — 日程（日历 + 待办，v26 `schedule_plan` / `schedule_item`，随同步）：侧栏「日程」标签页（月历 + 那天的待办 + 详情）、
  Inspector「今天」页、MCP 批 8 让 Agent 排计划 / 挪日子 / 打勾；统计工具 `workspace_stats` 在 `MCP-PLAN.md §38`
- **`docs/SEARCH-PLAN.md`** — 全工作区搜索（MCP `search`：PDF 文字 / 笔记 / 批注 / 习题 / 上下文）+ 语义搜索（本机模型或 OpenAI 兼容接口）；
  索引是**派生数据**，单独放 `~/Library/Application Support/UniReader/SearchIndex/`，🔴 不进 `library.sqlite`、不同步（`Sources/Search/`）
- **`docs/SEMANTIC-SYNC-PLAN.md`** — 块向量经服务器同步 + 安卓语义搜索（2026-11-16）：🔴 **按块正文 SHA-256 内容寻址**（不按块 id），
  Mac 算好传服务器（`vectors/<id>.sqlite`，派生数据），安卓只用 llama.cpp 算查询向量；线格式 `PROTOCOL.md §9.7`；**改 `SearchText` 切块要两端一起改**，否则向量全部查不到
- **`docs/KNOWLEDGE-LINKS-PLAN.md`** — 知识关联（笔记 · 书页 · 批注互相引用）：🔴 **关系只从正文里的链接认、不另存关系表**；`[[书名#page=12]]` 写法、
  输入 `[[` 的选择框（书 / 书页 / 批注 / 笔记段落）、Inspector「关联」页、MCP `links`；链接原样记在搜索索引的 `edge` 表、读时解析
- **`docs/ANIM-BLOCK-PLAN.md`** — 笔记里的分步演示（```anim 块，自绘画布 + 语义 DSL：时序图 / 滑动窗口 / 数据结构逐步播放；照 ```grapher 块的围栏块 + 覆盖层做法，覆盖层两者共用 `FencedBlocks.swift`）；A1 已实测，A2（链表 / 树 / 图 / 指针 / 二维表）、A3（一行套件：协议 / 排序 / CRC / 遍历 / BFS·DFS / Dijkstra，`AnimKits.swift`）已写、待实测；
  §14 首部格式图 `bits` / 分组图 `packet` + 套件 `header` / `encap` / `frag`（`AnimKits4.swift`）+ 树 / 分层图 `dir=`、`layers=` 手动分层（2026-11-17，待实测）；§15 IP 地址分类与 CIDR 套件 `ipclass` / `ipaddr` / `supernet` / `subnet` / `lpm`（`AnimKits5.swift`），测试 `spike/anim-test.swift`；§16 查找树套件 `bst` / `avl` / `rbt` + 树动作 `label` / `color` / `splice`（`AnimKits6.swift`，2026-11-30，待实测）；
  🔴 解析 / 套件 / 执行改了要重生成 `spike/anim-vectors.txt` 并让安卓 `AnimVectorsTest` 过
- **`docs/WEB-DOC-PLAN.md`** — 网页（静态 HTML 课件，2026-11-19）：导入文件夹进 `Web/<sha256>`（按内容寻址）+ `web_doc` 清单，
  第六种标签内容（`WKWebView` + `unireader-web://` 协议，不开端口）/「在浏览器中打开」（只听 127.0.0.1 的本机服务）；
  页面里的 `window.unireader` 键值存 `web_kv`、随同步走；Mac + 同步 + 安卓模式1 + 两端 Agent 工具已写、待实测（安卓 §9）
- **`docs/TOC-REVIEW-PLAN.md`** — 自建目录（note kind=7，不改 PDF；`session.toc` = 生效目录，自建优先、可切回；MCP `set_toc` / `get_document toc_source`）
  + 回顾点（note kind=8：位置 + 标签 + 备注 + 期号，看完后推 k 期；Inspector 笔记页「回顾」分区、MCP `*_reviews`）；不改表、不升 schema；Mac + 安卓模式1
- `docs/PACKED-POINTS-PLAN.md` — 安卓笔迹点集连续存储（`PackedPts`：一条笔迹一个 `FloatArray`，对外仍是 `List<Pt3>`；只改安卓内存表示，跨端格式不动；分 4 批）
- `docs/PALM-REJECTION-PLAN.md` — 安卓防误触重做（2026-11-28 调研）：Pad 6 芯片 + 小米系统已拦住写字时的手掌，App 只补「先放手掌」那一下；`getSize` 能区分手指 / 手掌，`getTouchMajor`、压力不能用；已实现（§7），提笔后约 460ms 手指没反应是芯片扣的、App 改不了
- `docs/SIDEBAR-DRAG-PLAN.md` — 侧栏拖拽排序（系统 `NSOutlineView` 拖放、同一组里换位置；书库 / 笔记 / 画板 / 练习库；顺序存哪）
- **`docs/NATIVE-TABS-PLAN.md`** — 标签改为**系统窗口标签**（2026-11-28，取代 `MAC-TABS-PLAN.md` 的自建底部标签栏）：一个标签 = 一扇阅读窗口、
  `TabsModel` 只装一个；打开走 `TabsModel.place`、开在组里别的窗口后对 `controller(owning:)` 操作；后台标签懒建界面；切标签时侧栏 / Inspector 照上一个摆；
  Agent 对话按工作区、「返回」历史同组共用；§9 是实现记录；
  **§10 整体收口**（2026-11-29）：一个工作区的全部标签 = `workspace.readers`、切标签只走 `ReaderTabGroups` → `tabWillShow`、菜单走响应者链，改窗口 / 菜单代码前先读
- `docs/QUICK-OPEN-PLAN.md` — ⌘P 快速打开（当前窗口上方的玻璃面板，搜 PDF / 笔记 / 画板 / 习题各组，回车 = 侧栏单击那一行；§6 多段模糊 + 拼音 + 单道题 + 目录项，匹配在 `QuickOpenMatch.swift`、测试 `spike/quick-open-match-test.swift`）
- `docs/REMOTE-ACCESS-PLAN.md` — 远程连接（Tailscale / 公网 IPv6）现状分析：服务按局域网设计，公网下的安全与可靠性问题清单；先 Tailscale 实测，代码未动
- **`docs/SERVER-MODE-PLAN.md`** — 连接服务器（独立 Swift 服务器程序，2026-10-29 定方案；服务器 S0 + S1 已落地，Mac 客户端 S2 第一轮、安卓 S3 第一轮已落地，Linux 版已在用户 NAS 上跑通）：工作区「从服务器打开 / 上传到服务器」，
  各设备本机缓存全部、大 PDF 按需下载；以服务器为中心的同步沿用离线镜像的指纹与判定；本地工作区规则不变。
  子工程 `server/`（自带 `server/AGENTS.md`）
- **`docs/WEB-READER-PLAN.md`** — 服务器自带的网页阅读器（S6，2026-10-30 开工；W1 阅读已上 NAS，W2 显示笔迹 / 高亮 / 文字笔记、W3 手写与写文字笔记已写、待实测）；App 里的旧网页采集页同日删除（§10.1）
- `docs/agents/BUILD-DETAILS.md` · `docs/agents/STRUCTURE.md` · `docs/agents/PITFALLS.md` — 本文件拆出的三份细节
- 子目录可自带 `AGENTS.md`（`android/` 即独立 git 仓库 + 自带规则）；新子工程照此办理，跨端契约仍留根目录，见 `docs/agents/BUILD-DETAILS.md`

## 红线（用户明确否决过，勿重走）

1. 阅读区**严禁 `PDFView`**（PDFKit 私有 clip view 缺陷 → 缩放跳位/闪烁）。PDFKit 只用 `PDFDocument`/`PDFPage` 解析与出图。**零闪烁纪律照旧**：阅读区图层一律无隐式动画（`QuietLayer`/`QuietShapeLayer`），图只替换不清空，缩放用滚动视图自带放大倍率。
2. **SwiftUI 只用在两处**，其余界面一律 AppKit：① Markdown 引擎的 SwiftUI 包装（笔记气泡只读渲染、笔记编辑区，都经 `NSHostingView` 托管；Agent 回复 / 习题正文 2026-11-12 起按段显示、纯 AppKit，见 `docs/ACP-AGENT-PLAN.md §19`）；② 设置窗每页表单（`Sources/Settings/`）。
3. UI 外观**严禁自绘仿系统样式**：系统观感只能用标准控件与材质（`NSVisualEffectView` 等），做不到就用系统默认。
4. **材质/玻璃底上的文字与按钮别用次要色/无边框淡样式**（`secondaryLabelColor`、不设 `contentTintColor` 的 borderless）——系统画得极淡、看不见。层级差异用**字号**表达，颜色一律显式 `labelColor`。
5. **显示页图的窗口 `colorSpace` 必须 = 页图色彩空间（sRGB）**（`ReaderWindowController`/`RefWindowController` 都设 `win.colorSpace = .sRGB`）：不一致时每张页图被 CA 整张重画转色，连滚 10 秒多 600MB。新开带页图的窗口照此设。
6. 存储**弃用 SwiftData**，用工作区 SQLite（`Sources/Store/`，系统 libsqlite3、零第三方依赖；跨平台 payload 用显式 JSON 数组；
   笔迹点集 v18 起另存二进制列 `points`，读写规则见 `docs/BINARY-INK-PLAN.md`）。
7. 滚动跟随**只跟随不预测**：纯临界阻尼低通，禁速度外推（WiFi 成批投递导致过冲闪回）。
8. 重建 PDF 显示前**必须先与用户确认方案**，不要自行动手。
9. Markdown 笔记**自动维护不许改正文**（用户原话「不要改 `[[]]` 现有的哪怕不兼容也不要改」）：导入/扫描都不动正文；`[[…]]` 按名字解析。
   **唯一例外：改名 / 挪目录时联动改指向它的链接**（2026-11-17 用户定，`NoteRelink` / `NoteIndex.relinked`）：只换 `[[…]]` 的目标名那一段，锚点、别名、正文别的字不动；
   界面改名与 MCP `rename_markdown` / `move_markdown_folder` 都走它，结果里列给 Agent（`relinked`，别再改一遍）。删除仍只报断链。其余只有用户显式编辑或明确要求走 MCP `edit_markdown`/`update_markdown` 才写。
10. ~~`InkEdit.splitStroke` 与 web 端 JS 版同算法两份实现~~——2026-10-30 网页采集页删除，此条作废（编号保留：别处按编号引用红线）。
11. 删除类操作**先归档再删除，顺序不许反**（回收站；先删再存 = 中途失败就没了）。

## 结构要点（速览）

目录地图：`Sources/App/`（单例 + 渲染管线 + 笔迹纯函数 `InkEdit`/`InkUndo`/`InkWindow` 等）、`Sources/Store/`（工作区 SQLite）、`Sources/Sync/`（连接服务器的同步：线格式 + 客户端算法，App 与 `server/` 共用）、`Sources/ServerSync/`（App 这一侧：HTTP 客户端 / 账号 / 调度，只给 App 用）、`Sources/Server/`（LAN WS + UDP，契约 `docs/PROTOCOL.md §6`）、`Sources/MCP/`、`Sources/Search/`（全工作区搜索索引）、`Sources/Agent/`、`Sources/Reader/`（阅读区 AppKit，`ReaderView` + 扩展 + `Pane/Ref/Rack/Scratch/`）、`Sources/Window/`、`Sources/Settings/`、`Sources/Markdown/`。**改哪个模块，先读 `docs/agents/STRUCTURE.md` 对应条目 + 该模块方案文档**（文件头还有各 spike 测试）。跨条目的硬约束已抄进上面的红线；其余不变量：

- MCP：`MCPFacade` 是唯一碰 App 活状态处；页码对外 1 起、对内 0 起，换算只在 `PageNo`。
- DeepLink/MCP：🔴 「让某篇显示出来」只有 `AppDelegate.showDocument` 一份（Markdown 笔记 / 画板是同规矩的 `showMarkdown` / `showBoard`），别在两边各写找标签/挑窗口。
- Agent 面板：只住 Inspector「Agent」页；流式碎片只就地换文字、不重建视图；与咨询 AI（`Sources/AI/`）别混。
- Markdown 笔记：`DocTabModel.noteRef` 与 `docID` 互斥；`WorkspaceWikiIndex` 一个工作区一个；存正文刻意不调 `refreshNotes()`。
- OCR：消费方一律 `DocSession.ocrVisibleRuns(page:)`（已滤水印块），`ocrRuns` 只给落库、别直接消费。
- OCR 引擎：选择只在 `OCRBackend`（云端与本机服务共用 `PaddleOCR` 那套 job 客户端），缓存 provider 按引擎分开，别在调用处比 `"paddle"` 字面量。
- 扫描页对齐：新增出图口必须传 `session.pageAlign(i)`；显示身份用 `displayKey` 别用 `contentHash`。
- Inspector：真分栏、不叠在阅读区上（工具栏带 `.inspectorTrackingSeparator`）。

## 已知关键坑（速记）

全文在 **`docs/agents/PITFALLS.md`**（按模块分节，含排障打点日志开关）。最常撞的：

- 设置页每项必须绑 SwiftUI 自己的状态（`Binding` 包静态属性 = 点了没反应）；`@Published` 在 `willSet` 发出，Combine 回调里读到旧值。
- 滚动条：异步高度变化后**只能 `needsLayout` + `reflectScrolledClipView(_:)`，别手动 `tile()`**；页宽不能拿 tile 后的视口宽算（`fitAvail` 按滚动视图外框）。
- 「重排 + 钉回」事务（refit/rebase/applyZoom）必须包 `ReaderView.relayouting` 门，否则错误页码会写进阅读进度。
- 流式/列表 UI 增量重排，新视图先进 stack 再激活约束；隐藏页只攒不排、停手再排。
- Markdown 引擎 `onLinkClick` 只在 `makeCoordinator` 捕获一次，传固定身份中转闭包（`LinkRelay`）。
- Tahoe 工具栏：只有连续纯图标 Button 才合并成玻璃胶囊，两组间插 `ToolbarSpacer()`。
