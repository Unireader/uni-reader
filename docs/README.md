# UniReader 文档索引

> 2026-12-01 整理。**改代码前先读对应方案文档**；每份大方案文档开头都有一节「现状摘要（2026-12-01 对照代码核对）」，先读它，再按（§N）跳到细节。

## 约定

- 方案 / 需求 / 协议 / 待办等文档**全部在 `docs/`**；仓库根目录只留 `README*.md` / `AGENTS.md` / `CLAUDE.md`，新文档也放 `docs/`。
- 代码注释与文档里只写文件名的（如 `PROTOCOL.md §9`）都指 `docs/` 下那一份；文档里其余路径一律相对仓库根目录写。
- 🔴 **方案文档的文件名和 `## N.` 编号不许改**：代码注释里有约 1500 处按「文件名 §N」引用。新内容追加新编号，别重排旧编号。
- **子目录**：
  - `docs/records/` — 从超长方案文档挪出来的按日期实现记录，文件名与原文档相同、编号一致。原文档里对应的 `## N.` 标题还在，下面一行指过来。
    目前拆出的有：`EXERCISE-PLAN`、`ANDROID-STANDALONE-PLAN`、`MCP-PLAN`、`ACP-AGENT-PLAN`、`AI-PLAN`、`SERVER-MODE-PLAN`、`MARKDOWN-NOTES-PLAN`。
  - `docs/history/` — 已完成事项归档，按月一个文件（`docs/HISTORY.md` 是索引）。
  - `docs/archive/` — 已被取代或一次性的文档，只留作历史，**不再维护**。
  - `docs/agents/` — 从 `AGENTS.md` 拆出的细节：`BUILD-DETAILS.md`（发布 / Sparkle / SPM 包 / 子工程）、`STRUCTURE.md`（各模块结构）、`PITFALLS.md`（关键坑实录）。
  - `docs/images/` — 文档与 README 用的图。
- 子工程自带规则：`android/AGENTS.md`（独立 git 仓库，细节在 `android/docs/agents/`）、`server/AGENTS.md`、`ios/AGENTS.md`。跨端契约仍留在 `docs/`。

## 入口

- `TODO.md` — 交接状态速览 + 待办 + 已知欠账，**第一优先**（只留进行中 / 待办）。
- `HISTORY.md` → `history/<年-月>.md` — 已完成事项归档（TODO 条目做完即迁入）。
- `REQUIREMENTS.md` — 需求总表；§8 是工作区持久化方案，§9 是需求清单与验证（`R-` 编号）。
- `MANUAL-CHECKS.md` — 手工检查清单（`M-` 编号）：只放观感 / 真机 / 外部服务的检查；各方案文档实测清单的分拣明细在 `records/MANUAL-CHECKS-TRIAGE.md`。
- `SELFTEST.md` — 自测模式（`scripts/selftest.sh`，Debug 包自己跑用例出报告、不动鼠标不碰用户数据）：怎么跑、怎么隔离、加用例。
- `CLEANUP-NOTES.md` — 代码清理清单（2026-12-05 起边做性能优化边记：重复代码、补丁式写法、过长的文件、测试缺口），性能这轮做完后统一清理。
- `CLEANUP-PLAN.md` — 清理方案（2026-12-05 起，`cleanup/round1`）：先修正确性 → 独立测试模块 → 删死代码 → 按主题重构 → 文档收尾；待拍板的决定在 §6。
  依据的九份只读摸底报告在 `records/cleanup-audit-2026-12/`。
- `PROTOCOL.md` — 二进制线格式**唯一契约**（Mac / 安卓字节级一致；JS 版 `spike/wire.js` 只给 node 测试用），改协议先改它；§9 是连接服务器的同步线格式（App ↔ 服务器）。

## 阅读区与窗口（Mac）

- `PDF-VIEWER-REBUILD-PLAN.md` — 阅读区 v2（`PageStreamView`）的五条硬指标与零闪烁纪律。
- **`APPKIT-REWRITE-PLAN.md`** — 界面整体重写为 AppKit（含阅读区，2026-09-19 拍板）：§7.1 实测清单、§9 实现记录；前身是 `archive/APPKIT-WINDOW-PLAN.md`。
- **`NATIVE-TABS-PLAN.md`** — 标签改为**系统窗口标签**（2026-11-28，取代 `archive/MAC-TABS-PLAN.md` 的自建底部标签栏）：一个标签 = 一扇阅读窗口、
  `TabsModel` 只装一个；打开走 `TabsModel.place`、开在组里别的窗口后对 `controller(owning:)` 操作；后台标签懒建界面；切标签时侧栏 / Inspector 照上一个摆；
  Agent 对话按工作区、「返回」历史同组共用；§9 是实现记录；
  **§10 整体收口**（2026-11-29）：一个工作区的全部标签 = `workspace.readers`、切标签只走 `ReaderTabGroups` → `tabWillShow`、菜单走响应者链，改窗口 / 菜单代码前先读。
- `REF-WINDOW-PLAN.md` — 参考窗（只读浮窗）。
- `STARTER-WORKSPACE.md` — 示例工作区：第一次打开 App 就有的使用指南 PDF 与笔记（三端）；内容源头在 `starter/`，🔴 改了界面按钮名 / 默认快捷键要回来改指南再生成。
- `QUICK-OPEN-PLAN.md` — ⌘P 快速打开（当前窗口上方的玻璃面板，搜 PDF / 笔记 / 画板 / 习题各组，回车 = 侧栏单击那一行；§6 多段模糊 + 拼音 + 单道题 + 目录项；§8 照 Spotlight 分组 + 范围按钮 ⌘1–⌘4 + `kind:` / `name:` + 正文搜索，匹配在 `QuickOpenMatch.swift`、测试 `spike/quick-open-match-test.swift`）。
- `SIDEBAR-DRAG-PLAN.md` — 侧栏拖拽排序（系统 `NSOutlineView` 拖放、同一组里换位置；书库 / 笔记 / 画板 / 练习库；顺序存哪）。
- `SCAN-ALIGN-PLAN.md` — 扫描页对齐（每页旋转 + 平移，按内容哈希记）：**开着时对齐后的页面就是页面坐标**；变换 / `page_align`（v14）/ `displayKey` 是三端契约。
- `SCAN-ENHANCE-PLAN.md` — 扫描页增强（出图时处理、不改 PDF）：算法版已落地，AI 调研暂停、接着做看 §3.5。

## 笔迹

- `INK-PAGING-PLAN.md` — 笔迹内存按页窗口加载 / 淘汰（**`session.strokes` 不再是全集**）；改笔迹代码前先读。
- **`BINARY-INK-PLAN.md`** — 笔迹点集二进制（schema v18，`points` / `points_at` 两列；payload 不再存点，开库后台整理老行）；改笔迹读写 / 落库前先读。
- `PACKED-POINTS-PLAN.md` — 安卓笔迹点集连续存储（`PackedPts`：一条笔迹一个 `FloatArray`，对外仍是 `List<Pt3>`；只改安卓内存表示，跨端格式不动）。
- `PALM-REJECTION-PLAN.md` — 安卓防误触重做：Pad 6 芯片 + 小米系统已拦住写字时的手掌，App 只补「先放手掌」那一下；`getSize` 能区分手指 / 手掌；已实现（§7），提笔后约 460ms 手指没反应是芯片扣的、App 改不了。
- `HANDWRITING-MATH-PLAN.md` — 手写公式识别调研 + 用户草稿实测（2026-12-04，先记录不做）：§5.2 实测成绩（TexTeller / Uni-MuMER / PP-FormulaNet）；§7 手写入口——Markdown 手写块、PDF 手写笔记（草稿纸子类）。

## 笔记、内容与学习

- **`MARKDOWN-NOTES-PLAN.md`** — 工作区 Markdown 笔记（内建 `Notes/` + 引用的外部目录；侧栏多级树；标签页编辑自动保存）。
- **`KNOWLEDGE-LINKS-PLAN.md`** — 知识关联（笔记 · 书页 · 批注互相引用）：🔴 **关系只从正文里的链接认、不另存关系表**；`[[书名#page=12]]` 写法、
  输入 `[[` 的选择框、Inspector「关联」页、MCP `links`；链接原样记在搜索索引的 `edge` 表、读时解析。
- **`BOARD-NOTE-PLAN.md`** — 画板笔记（v16 无限白板 + v17 分页模式）：运行时 = 会话里一张永远开着的草稿纸；协议 0x52~0x55；§8/§9 是实现记录。
- `IMAGE-NOTE-PLAN.md` — 图片笔记（note kind=6 + `image` 表 v13 + `Images/`，内容寻址、待删除 30 天）。
- `GRAPHER-BLOCK-PLAN.md` — 笔记里的函数图形（```grapher 围栏块，点击进入操作、保存视角）。
- **`ANIM-BLOCK-PLAN.md`** — 笔记里的分步演示（```anim 块，自绘画布 + 语义 DSL；覆盖层与 grapher 共用 `FencedBlocks.swift`）；解析 / 套件 / 执行 / 布局在 `UniAnim` 模块（`Packages/UniReaderKit/Sources/UniAnim/`），测试 `AnimTests` + 跨端向量 `AnimVectorsTests`；
  🔴 解析 / 套件 / 执行改了要重生成 `spike/anim-vectors.txt` 并让安卓 `AnimVectorsTest` 过。各阶段实测状态见文首现状摘要。
- **`WEB-DOC-PLAN.md`** — 网页（静态 HTML 课件）：导入文件夹进 `Web/<sha256>` + `web_doc` 清单，第六种标签内容（`WKWebView` + `unireader-web://`，不开端口）/「在浏览器中打开」（只听 127.0.0.1）；
  页面里的 `window.unireader` 键值存 `web_kv`、随同步走。
- **`TOC-REVIEW-PLAN.md`** — 自建目录（note kind=7，不改 PDF；`session.toc` = 生效目录）+ 回顾点（note kind=8）；不改表、不升 schema；Mac + 安卓模式1。
- `URL-SCHEME-PLAN.md` — `unireader://open?…` 链接（Obsidian / Agent 点回某页某条笔记）；导出 Obsidian 不做进 App，按 `skills/unireader-obsidian-export/SKILL.md` 做。
- **`SCHEDULE-PLAN.md`** — 日程（日历 + 待办，v26 `schedule_plan` / `schedule_item`，随同步）；统计工具 `workspace_stats` 在 `MCP-PLAN.md §38`。
- **`EXERCISE-PLAN.md`** — 习题（`exercise` / `exercise_attempt`，v20 起多轮扩展到 v28）：Agent 经 MCP `import_exercises` 导入，练习 / 错题本 / 收藏 / 标签 / 阅读理解 / 不关联 PDF 的分组；
  Agent 操作说明 `skills/unireader-exercise-import/SKILL.md`；🔴 删 PDF 不删题（`MirrorApply.write` 删文档前先把题摘下来）。各轮的数据定义汇总在文首现状摘要。

## Agent、AI 与搜索

- `MCP-PLAN.md` — MCP 服务（App 内置 HTTP 端点给外部 Agent）；文首现状摘要有全部工具清单。
- `ACP-AGENT-PLAN.md` — Agent 面板（ACP 客户端）；§2 fork 做法、§7 / §19 Markdown 正文按段显示、§8 `@` 选文件、§12 Agent 上下文（v23）、§13 多 Agent 并行、§21–22 工作区记忆与对话记录（v25）。
- **`ANDROID-AGENT-PLAN.md`** — 安卓 Agent（模式1）：平板直连 OpenAI 兼容接口（JetBrains Koog 的客户端），工具在本机用 Kotlin 实现、名字参数照 Mac MCP。
- **`SEARCH-PLAN.md`** — 全工作区搜索（MCP `search`）+ 语义搜索；索引是**派生数据**，单独放 `~/Library/Application Support/UniReader/SearchIndex/`，🔴 不进 `library.sqlite`、不同步（`Sources/Search/`）。
- **`SEMANTIC-SYNC-PLAN.md`** — 块向量经服务器同步 + 安卓语义搜索：🔴 **按块正文 SHA-256 内容寻址**；线格式 `PROTOCOL.md §9.7`；**改 `SearchText` 切块要两端一起改**。

## 同步、服务器与数据安全

- **`SERVER-MODE-PLAN.md`** — 连接服务器（独立 Swift 服务器程序，子工程 `server/`）：工作区「从服务器打开 / 上传到服务器」，各设备本机缓存全部、大 PDF 按需下载；同步沿用离线镜像的指纹与判定。
- `OFFLINE-MIRROR-PLAN.md` — 工作区离线镜像（Mac + 安卓模式1，三方合并）。
- **`WEB-READER-PLAN.md`** — 服务器自带的网页阅读器（代码 `server/web/`）；App 里的旧网页采集页已删除（§10.1）。
- **`BACKUP-PLAN.md`** — 回收站 + 定时备份两套兜底（`Trash/` 快照归档、`VACUUM INTO` 分级稀释）。
- `REMOTE-ACCESS-PLAN.md` — 远程连接（Tailscale / 公网 IPv6）现状分析与问题清单；代码未动。

## 安卓与平板

- **`IOS-PLAN.md`** — iOS / iPadOS 版（2026-12-24 开工，代码在 `ios/`）：和 Mac 编同一批源文件、只有界面另写；分期与缺口在 §5、§6。
- **`ANDROID-STANDALONE-PLAN.md`** — 安卓模式1（独立版）设计与实施；🔴 §11.1 是**待真机验证清单**（活清单，按条目号引用）。
- `ANDROID-MODE2-PLAN.md` — 安卓模式2 输入板（连 Mac 的手写板）首版方案。
- **`ANDROID-MDCORE-PLAN.md`** — 安卓的 Markdown 显示从 Markwon 换成 markdown-engine-native（2026-12-11 开始，minSdk 提到 31）：要换的五处、接入方式、分步。
- `UDP-PLAN.md` — 实时流走 UDP 的设计理由与客户端指引（线格式已并入 `PROTOCOL.md §6`）。

## 归档（`archive/`，不再维护）

- `archive/MAC-TABS-PLAN.md` — 自建底部标签栏（被 `NATIVE-TABS-PLAN.md` 取代）。
- `archive/APPKIT-WINDOW-PLAN.md` — 窗口层迁到 AppKit（已完成，被 `APPKIT-REWRITE-PLAN.md` 取代）。
- `archive/AI-PLAN.md` — 网页 AI 面板（内嵌各家 AI 网页版）：2026-09-19 停用，2026-12-06 整块删除（清理方案第 57 项）；库里的会话绑定（note kind=1）留着、MCP 只读。
- `archive/SCRATCHPAD-ANDROID-HANDOFF.md` — 草稿纸安卓端交接稿（2026-08，契约部分仍被安卓文档引用）。
- `archive/superpowers/` — 2026-07-26 文字笔记类型的一次性设计与实施计划。
