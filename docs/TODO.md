# UniReader TODO

> 规划与待办清单。规格见 `REQUIREMENTS.md`，进度见其第 6 节。
> **已完成项全部归档在 `history/`（2026-07-25 起，条目做完即迁移；按月一个文件 `history/<年-月>.md`，`HISTORY.md` 是索引），本文件只留进行中/待办/交接状态。**

## 🧭 当前状态速览（交接用）

> **2026-09-13 大扫除**：本节原先 800 行的逐日落地记录（2026-07-25 ~ 2026-09-10）整段迁到 `history/2026-09.md`
> 「交接速览归档」一节，原文未改。用户同日裁决**所有「待验证」条目一律移除**（「目前没有什么问题，有问题会说的」），
> 本文件从此**不挂验收类条目**——落地即算完，真出了问题按 bug 记进「已知欠账」。

- **Markdown 引擎换成自家的 markdown-engine-native（2026-12-02，现钉 v0.8.1：v0.5.1 修了有属性的笔记上面多出一个只有「+」的空属性栏；v0.6.0 加了脚注、引用式链接、行内 / 整段 HTML 的显示；v0.7.0 加了按标题折叠（⌘⌥[ / ⌘⌥]、标题左边的 ▾），修了回车后光标不动；v0.8.x 粘贴网页内容转 Markdown、粘贴 / 拖入图片——图片存笔记所在源根的 `attachments/`、正文写 `![[文件名]]`）**：笔记 / 批注 / 气泡 / Agent 回复 / 习题 / 日程说明的
  显示与编辑全部换掉，原来的 `swift-markdown-engine` fork、RaTeX Swift 包、HighlighterSwift 都去掉了。引擎以 Swift 包 `MarkdownEngineNative`
  本地路径引用（`scripts/build-mdcore.sh` 检出钉住的 tag + 编预编译库，**编译前先跑**），UniReader 的接法见 `docs/agents/BUILD-DETAILS.md`
  「markdown-engine-native」、坑见 `docs/agents/PITFALLS.md`「换引擎之后」。引擎由用户另开的会话 `markdown-engine-native-db` 维护，缺什么直接发消息给它。
  离屏样张 `spike/markdown-engine-look.swift`；五个界面 spike（agent-flat-row / agent-tool-output / agent-user-bubble / exercise-note /
  exercise-free-answer）改了编译命令后全过；只测旧引擎的 9 个 spike（latex-* / markdown-relayout-cost / table-edit-menu / note-link-complete /
  agent-table-link）已删。
  frontmatter 用引擎画的属性面板（2026-12-02 用户定），原来整页笔记顶上的「属性」栏 `NotePropertiesView` 已删；
  它有的收起 / 展开（状态沿用原来的全局键 `noteProperties.expanded`）、「+」加一项（没有 frontmatter 时显示空栏）、每行删除、就地改值
  引擎 v0.5.0 起都有，`MarkdownDocView` 已接上。
- **⌘P 照 Spotlight 重做（2026-12-02，`QUICK-OPEN-PLAN.md §8`）**：用户报「匹配的太乱了，搜书名结果只有 toc」——原因是目录项 / 单道题靠第二行里的书名就算中、
  书名里的书名号括号挡住匹配、所有结果混成一列。现在结果按类别分组（最佳匹配 / PDF / 笔记 / 画板 / 习题 / 目录 / 正文），输入框右边四枚范围按钮（⌘1–⌘4：文件名 / 正文 / 目录 / 习题），
  输入里认 `kind:pdf`、`name:…`；新增正文搜索（全工作区搜索索引）。匹配测试 `spike/quick-open-match-test.swift` 75 项。
- **文档整理（2026-12-01）**：已被取代的方案移到 `docs/archive/`（`MAC-TABS-PLAN.md`、`APPKIT-WINDOW-PLAN.md`、`SCRATCHPAD-ANDROID-HANDOFF.md`、`superpowers/`）；
  各方案文档文首有「现状摘要」；完成归档拆成 `docs/history/2026-07.md` ~ `2026-12.md`。标签现为系统窗口标签（`NATIVE-TABS-PLAN.md`），不再是自建标签栏。
- 构建 / 结构 / 红线 / 文档地图见 `AGENTS.md`。两端（Mac / 安卓两模式）+ 服务器与它自带的网页的跨端契约 = `PROTOCOL.md`
  + 工作区 SQLite schema（现 v29，`Sources/Store/`；v28 / v29 都不改表，只为新旧版本不混着同步，见 `EXERCISE-PLAN.md §33.2`、`REQUIREMENTS.md §8` v29 一段）。
- **默认图层按文档区分**（schema v29，2026-11-24，`REQUIREMENTS.md §8`）：🔴 Mac、安卓、服务器要一起发布（服务器要求版本号相同，没换服务器之前新版 App 推不上去）。
- **习题可以不关联 PDF + 分组**（`EXERCISE-PLAN.md §33`，2026-11-16）：已随服务器 v0.7.0 / Mac v0.3.32 / 安卓 0.3.23 发布。🔴 发布时 Mac、安卓、服务器要一起发
  （版本号 v28，服务器要求两边相同）；安卓那几处库操作没跑插桩测试，实测清单在 §33.8。
- 已落地的大块（细节按日期查 `history/<年-月>.md`，专题看 `AGENTS.md` 文档地图列的方案文档）：阅读区 v2 纯 SwiftUI 页图流 /
  多窗口 + 多标签页 / 工作区 `.unrd` 包 + 离线镜像双向同步 / 二进制协议 + UDP / 平板采集页 + 安卓两模式 /
  多图层笔迹 + 自由框选（光晕、手柄缩放）+ 撤销与剪贴板 + 按页窗口装载 / 草稿纸四端 / PDF 画板模式三端 /
  文字笔记（三种展开、类型、Markdown 气泡）+ 高亮 + 书签 + 图片笔记 / AI 面板 S1~S5（吸附 / 内置模式）/ 参考窗 /
  快捷键可改 / OCR + 水印过滤 + 单字框选择 / MCP 服务三批。
- **整体优化路线图**（2026-07-25 起，原文归档在 `history/2026-07.md` ~ `history/2026-09.md`）：① 二进制协议 ✅ ② UDP ✅ ③ 安卓模式1 独立版 ✅
  （`ANDROID-STANDALONE-PLAN.md`）④ 安卓模式2 输入板 ✅（`ANDROID-MODE2-PLAN.md`）⑤ Rust 笔迹核心 ❌
  用户 2026-09-07 放弃（见「刻意没做」）。
- **MCP 服务**（`MCP-PLAN.md`，2026-09-13 三批合入 `main`，合并提交 `7a79546`）：批 1b（stdio 桥接）/ 1c（新版协议）视需要再做。
- **`unireader://` 链接 + Obsidian**（`URL-SCHEME-PLAN.md`，2026-09-14）：从 Obsidian / Agent 清单点回 App 的某页某条笔记；
  MCP 的文档 / 批注 / 位置 DTO 都带 `link`。**导出不做进 App**，Agent 按 `skills/unireader-obsidian-export/SKILL.md` 做。
- **Agent 面板（ACP）**（`ACP-AGENT-PLAN.md`，2026-09-18 第一批 A1）：把本机 `kimi acp` 当子进程拉起，App 只做界面，
  能力走 MCP；客户端 = 自家 fork `Unireader/swift-acp`；会话不落库；与网页版「咨询 AI」并存。A2~A4 见「接下来」第 6 条。
- **界面整体改写为 AppKit**（`APPKIT-REWRITE-PLAN.md`，2026-09-19）：含阅读区，已合并进 `main`；SwiftUI 只剩红线②列的两处。

- **网页（静态 HTML 课件）**（`WEB-DOC-PLAN.md`，2026-11-19）：Mac + 离线镜像 / 服务器同步 + 安卓模式1 + 两端 Agent 工具（含删除）已写完、**待用户实测**（清单 §8.1，安卓 §9；
  安卓插桩测试与平板端到端没跑）。模式2 平板上不显示网页标签。
  两张新表 `web_doc` / `web_kv` 加在已发布的 v28 上、不升版本号（旧版各端同步时跳过不认识的表，§2）；服务器换了这一版网页才在设备间同步。
  2026-11-20 修：大工作区升级后补拉总被「打开前限时」取消、网页一直是空的（mac-mini 上 301），Mac 改成开着时再补一次（§4），**待用户在 mac-mini 上实测**。
- **安卓手机小屏 + 书库页去掉**（`ANDROID-STANDALONE-PLAN.md §17 / §17.1`，2026-11-20）：下载弹层能取消 / 转后台、
  窄屏标签栏改「当前那篇 + 标签数」+ 卡片总览（带缩略图）、抽屉书库拆成文档 / 画板 / 笔记 / 网页二级页签（文档分组能收起）；
  同日书库页整个去掉（打开工作区直接进阅读界面，原书库页的操作搬进抽屉「书库 → 文档」表头与长按，「+」补上网页 / 笔记 / 添加 PDF）。
  已编译，**待用户在手机上实测**（§11.1 第 63、64 条）。

- **同目录共用一个标签**（2026-11-21 用户定）：设置 ›通用，PDF / 习题 / 笔记各一个开关，默认开。侧栏单击打开时，同一分组（PDF）/ 同一文件夹（笔记）/ 习题整段，
  共用一个标签、互相替换；⌘ 单击或右键「在新标签页中打开」开独立标签（`TabsModel.openShared`，共用标记 `DocTabModel.shareKey` 随标签存档（v2 记录的 `shared` 字段，存的是标签键），
  冷启动照样还原；老存档没有该字段就按目录推：每个目录第一个标签算共用）。取代了原来习题专属的「公用标签 / 错题本另算一个 / 单独开」那套（即 `EXERCISE-PLAN.md §4.1` 的旧规则；`exerciseSeparate` 已删，存档里旧的 `exs:` 记录按普通习题标签恢复）。
  🔴 副作用：⌘ 单击在侧栏不再是「加入多选」（Shift 仍可连选）。**待用户实测。**

- **系统窗口标签整体收口**（`NATIVE-TABS-PLAN.md §10`，2026-11-29 用户：「希望能够达到苹果的设计标准」）：`WorkspaceWindows`（一个工作区的全部标签）、
  `ReaderTabGroups`（观察系统标签组的选中变化驱动切标签）、`TabsModel` 收成一个标签、Agent 按工作区记、菜单改响应者链（⇧⌘W 关整组）。
  编译通过，用户初步实测正常（卡顿减少；菜单无重复、⇧⌘W 关整组、关最前面的标签不跳），清单 §10.5.1 其余几条待逐条确认。遗留：阅读区里 `DocSession.readerSeedPending` / `readerSnapshot` 已经没有地方置位（同一扇窗口切标签用的），
  按红线 8 没顺手动，阅读区整理时一并删。

- **分步演示：查找树套件 `bst` / `avl` / `rbt`**（`ANIM-BLOCK-PLAN.md §16`，2026-11-30 用户：「AVL 树等树的动画，特别是涉及旋转的，要比较详细」「还有红黑树」）：
  引擎新增三种树动作（`label T[x]` 结点小字、`color T[x] red|black` 红黑颜色、`splice T x` 只删一个结点）+ 三个套件；Mac + 安卓模式1 一起做，
  spike 458 项（含 360 组随机推演查性质）、跨端向量 210 组、安卓 `AnimVectorsTest` / `AnimLayoutTest` 过，Debug 包编译通过，**待用户实测**观感（清单 §16.4）。

- **自建目录 + 回顾点**（`TOC-REVIEW-PLAN.md`，2026-11-26）：Mac + MCP 已写、编译通过、spike 40 项全过，**待用户实测**（清单 §5.1）。
  存 note kind=7 / 8，不升 schema。安卓模式1 同日补上（§6，编译 + 单测过，**待平板实测**）；网页阅读器、全工作区搜索还不认（§7）。

## ⏭️ 接下来（建议顺序）

> 本节**只留真的没做的事**，验收类条目不挂在这里（2026-09-07 / 09-13 两次裁决）。

0b. **安卓插桩测试（schema v25 + v26）**（2026-11-13）：安卓已建 `agent_memory` / `agent_turn`（v25）与日程 `schedule_plan` / `schedule_item`（v26）四张表、
   随同步、回收站认 `agentMemories` / `schedule`（JVM 单测 228 全过），
   但建库 / 回收站的插桩测试要接平板跑（接的是 iQOO 主力机时别跑：跑完会卸载 App、清数据）：
   `cd android && ./gradlew connectedDebugAndroidTest -Pandroid.testInstrumentationRunnerArguments.class=com.xvan.unireader.local.WorkspaceCreateTest`，`TrashTest` 同理。
   安卓的改动已推送（安卓仓库 `9d901df`；`cae44d0` 是之前就改好的 Gradle 9.8.0 / JDK 27，单独一次提交），打成 0.3.19（`30f3b45`，tag `2026-11-13-1`）。

0c. **安卓公式也换 RaTeX**（用户 2026-12-02 定：Mac 先换、安卓后续）：安卓现在是 Markwon 的 ext-latex（JLaTeXMath），
   不认 `\xlongequal` 等；RaTeX 的 Release 里有 `ratex-android-release.aar`（JNI + Canvas）。换掉后 Mac 与安卓显示一致，
   给 Agent 的公式规则（`MCPTools.mathWriting`）里「别写 `\xlongequal`」那句也可以删。Mac 侧做法与回归见 `docs/agents/BUILD-DETAILS.md`「RaTeX」。

0d. **日程平板界面**（`SCHEDULE-PLAN.md §9`）：今天的待办、打勾；重复事项、到点提醒、所有工作区合在一起看都还没做。

1. **安卓模式2：标签页共存，换文档不再重置**（2026-09-07 用户定方向，**方案待写 → `ANDROID-MODE2-PLAN.md`**）。

   起因是「模式2 换文档还会闪一下」这个老症状，但**根治不是给闪烁打补丁**——用户原话：
   「本质上是要在安卓做多 tab 的共存，**打开过的 tab 只是隐藏了，而不是被移除了**」。

   - **现在为什么闪**：换文档走 `setPages(reset=true)`，清掉 `images` 并把滚动归零，
     然后**等 Mac 的 `viewport` 广播回来**才跳到原位——页图全在磁盘缓存里也照闪一下。
     这是「一块画布轮流装不同文档」的必然结果，不是缓存不够（缓存那一轮 2026-08-29 已经修完，
     用户实测「好多了，没有从 macOS 加载了」）。
   - **要做成什么**：每篇打开过的文档在平板侧各留一份**保活的画布状态**
     （页表 / 滚动位置 / 缩放 / 页图 / 画板页边宽度），切档 = 隐藏与显示，不销毁、不重置、
     不等广播；Mac 的 `viewport` 到了再按老规矩覆盖。
   - 🔴 **与模式1 的多标签页不是一回事，别照抄**：模式1 的标签页是**平板自己开的**
     （`ANDROID-STANDALONE-PLAN.md §13`，一个工作区一份 `LibraryStore`）；模式2 的标签页栏列的是
     **Mac 已打开的窗口**（`docs` 广播，2026-09-06 起按 `ws` 过滤成当前工作区那几篇），
     生命周期归 Mac 管。所以平板侧要按 **sessionID** 存状态袋，Mac 那边关掉窗口时连带丢弃。
   - 可复用的现成东西：模式1 的 LRU 保活纪律（只保活 3 篇、背景标签页丢位图、Pdfium 缓存缩到
     32MB）——模式2 没有 Pdfium，只需要管页图位图，额度按 2026-08-29 那套「按设备总内存算」的
     口径分。`PAGE_DISK_BYTES` 那层磁盘缓存不用动，它已经是跨文档共享的。
   - ⚠️ 想清楚再动的两处：① **画板模式的页边宽度是逐文档的**（`presetCanvas` 那个时序坑在模式1
     上踩过），状态袋要带上它；② 草稿纸开着时切档——纸的归属是 Mac 说了算，别在平板侧缓存纸的状态。

2. **真平板方案 B 画质/带宽打磨**：缓冲本地滚动 + progressive 多清晰度。
   （PadRenderer/SimPad 已删，真平板链路早已通，这条一直是纯优化，不阻塞任何东西。）

4′. **选区型文字笔记拖拽改锚点的尾巴**（拖拽本体 2026-11-10 已做，已归档到 `history/2026-11.md`）：模式2 平板上图钉仍在自动位置（线上 `notes` 不带 `pin`，同笔记卡片那条）；安卓上不能拖。

6. **Agent 面板还差的**（`ACP-AGENT-PLAN.md`；选中文字引用、`/` 命令候选 2026-11-10 已做，§14）：
   - **NAS 上的服务器要换新版才同步 `agent_context` 这张表**（`ACP-AGENT-PLAN.md §12.1`；服务器代码不用改，只是要发一版、换上去——等用户点头再发）；
   - 安卓 Markdown 笔记页底边没让开手势条（习题页已让）。

6b. **每道题一张草稿纸**（用户 2026-11-14 定，Mac + 平板模式2，`EXERCISE-PLAN.md §29`）：已写，**待用户实测**（清单 194–200 在 §29.5）；模式1 同日补上。

6c. **原题区域：只显示后面某页 / 缩放框选 / 严格按框**（用户 2026-11-14，Mac + 安卓模式1，`EXERCISE-PLAN.md §30`）：已写，**待用户实测**（清单 201–205 在 §30.1）；安卓 F4 自己框的时候照这版做（每页「不显示这一页」写 `skip_pages`）。

6d. **安卓模式2 阅读 Markdown 笔记**（用户 2026-11-14 定，只读，`MARKDOWN-NOTES-PLAN.md §21`，新消息 `mdNote` 0x63）：已写，**待用户实测**（清单 206–209）。

6e. **Markdown 引用目录「转为导入…」**（用户 2026-11-18，只做 Mac 界面，`MARKDOWN-NOTES-PLAN.md §4.3`）：已写、编译通过，**待用户实测**（实测步骤在 §4.3 末尾）。
   点 `[[链接]]` 不跳转、不同步滚动，要做再扩协议。

8. **安卓模式1 与 macOS 版功能对齐**（2026-09-26 用户定：「模式1 作为独立功能需要达到所有能和 macOS 版本一样的功能，
   部分无法实现的则跳过」）。同日用户撤销了「安卓不改表结构」的规定（schema 仍是两端共同的契约，见 `android/AGENTS.md`）。
   - 之后 Mac 每加一个功能，默认模式1 同步跟上。
   - **差距清单**（2026-10-29 按代码核对后列出；A~D 组已做完、迁进 `history/`，A2 / C2 留下的尾巴并在表里）。做完一条就在这里划掉、细节进 `history/` 对应月份。

     | # | 功能 | 模式1 现状 | 建议 |
     |---|---|---|---|
     | A6′ | Markdown 笔记：Mac 上「引用的外部目录」 | — | 存的是 Mac 的绝对路径，平板上不存在 → 显示为「不在本机」、不可打开；平板自己引用本机目录之后再看 |
     | E1 | 外置设备工作区的镜像 | 建副本 / 同步预览 / 应用都有（`local/mirror/`）；**只搬库行，不搬 `Images/` 与 `Notes/` 的文件**（Mac 两样都搬）；没有 Mac 那种「源盘在场自动拉回」 | 用户 2026-10-29 问过后定「**先不做**」 |
     | A2′ | 模式2 认笔记卡片的位置与大小 | 模式1 2026-11-10 起能读能拖（挪 / 改大小）；模式2 线上 `notes` 不带 `card` | 要扩 `notes` 线格式（`PROTOCOL.md §4.3`） |
     | C2′ | 模式2 画板图片的编辑 | 只显示 | 线格式里没有改图片的消息，要扩协议 |
     | F1 | 习题：手写小画板（填空 / 主观题的 `ink`） | 填空（11-04）与主观题（11-10）都能打字作答、自己判、看参考答案与 Agent 评语；Mac 上手写的那次只提示一句 | 手写要做一块小画板 + `ExerciseInk` 编解码，量大，单独排 |
     | H1′ | 扫描页增强：参数滑块 / 黑白 / 精细处理 | 2026-11-10 已有开关（⋯「增强扫描页」，按文档记在本机，默认参数）；Mac 设置页里那几项没有 | 用户觉得默认效果不够再做；每页耗时待真机看（logcat `UniReader/Pdf` 的「增强第 N 页」） |
     | H2 | 扫描页对齐的测量与开关 | 只能读 Mac 测好的 | 可做（`ScanAlignDetector` / `Solver` 是纯算法），优先级低 |
     | H3 | 本机跑 OCR | 只用 Mac 同步过来的结果 | 云端 PaddleOCR 可做（与 Mac 同一套 job 客户端，要配 key），优先级低；Vision 那条跳过（macOS 专有） |
     | H4 | `unireader://` 链接 | 没有 | 可做（安卓 intent-filter，Obsidian 安卓版点回来），优先级低 |
     | H5 | 咨询 AI（网页 AI 面板 + 截页） | 没有 | 可做（WebView），建议暂缓：平板分屏开浏览器效果接近，请用户定 |
     | A7 | Markdown 笔记：新建文件夹（Mac 2026-11-12，`MARKDOWN-NOTES-PLAN.md §13`） | 没有 | 可做：笔记页加入口，建空目录后重扫 |
     | F4 | 习题：自己框原题区域（Mac 2026-11-12，`EXERCISE-PLAN.md §25` / §26 跨页） | 看原题按 `region` + `next_regions` 裁并拼接（Mac 框的同步过来就生效），自己不能框 | 可做：整页上拖框写 `payload.region`；跨页时选页数、每页一框写 `next_regions`、不显示的页写 `skip_pages`（§30，照 Mac `ExerciseRegionPicker`） |
     | ✗ | 目录跳到页内位置 | 只能跳到页顶 | 跳过：pdfiumandroid 2.0.1 的书签 API 只给页号；该库锁版本（见 `android/AGENTS.md`） |
     | ✗ | MCP 服务 | — | 跳过：外部 Agent 跑在电脑上，平板上没有来连的客户端 |
     | H6 | Agent 面板 | 已写（2026-11-15 / 16，`ANDROID-AGENT-PLAN.md`）：不走 ACP（安卓拉不起 `kimi acp` 子进程），改为平板直连 OpenAI 兼容接口（Koog）+ 本机工具；只读 + 记忆 + 跳页 + 写入（批注 / 高亮 / 书签 / Markdown 新建与编辑）+ 删除（批注 / 记忆，先归档进回收站）+ 对话记录（`agent_turn`）+ Agent 上下文（存 / 带上）+ 全工作区搜索（关键词，不建索引）+ 改批注 + 习题（列题 / 读作答 / 批改 / 打开）+ 日程（读 / 排 / 改 / 删，本端没有日程界面）+ Markdown 打开 / 改名 / 删除 + 书的目录与改名改分组；插桩测试全过，Kimi 真模型两轮对话已实测，其余待用户实测（§8.1） | 下一批：上下文管理窗口、语义搜索（§7） |
     | ✗ | 多窗口、可改快捷键、Sparkle 自动更新 | — | 跳过：平台形态不同（安卓已有多标签页；更新走 GitHub release） |

   - 补充（2026-10-13 习题填空 / 主观题时记下，`EXERCISE-PLAN.md §11.6`）：F1 模式1 本机做（作答区 + 画板照 Mac，
     `judgeExerciseAttempt` 等 SQL 照抄）；模式2 要扩 `exDeck` / `exAct` 把文字与笔迹发回 Mac。
   - 补充：题目笔记 / 删题只做了模式1；模式2 要在 `exDeck` 带上笔记、`exAct` 加写笔记与删题。

9. **远程连接（出门在外连家里的 Mac）**（2026-10-10 分析，`REMOTE-ACCESS-PLAN.md`，代码未动）。
   用户定：**先用 Tailscale 实测**（§5），公网 IPv6 直连暂不做（全程明文、`GET /` 直接给出配对码）。
   实测后按 §6 排期，候选：心跳改「收到任何帧都算活着」、UDP 加确认与改走 WS 的退路、未确认包主动重发、
   历史设备一台 Mac 记多个地址。

10. **连接服务器**（2026-10-29 定方案，`SERVER-MODE-PLAN.md`；子工程 `server/`，规则见 `server/AGENTS.md`）。用户定：独立的 Swift 服务器程序，
    macOS 与 Linux 都能跑；不做模式切换，App「连接服务器」后可从服务器打开 / 上传本地工作区；
    本机缓存全部、大 PDF 按需下载；其余规则按方案推荐；**先做服务器，不碰安卓**（另一个 agent 在做安卓追赶）。
    分期 S0 → S1 服务器 → S2 Mac → S3 安卓 → S4 打开状态接收改动 → S5 硬盘副本 → S6 网页（§10）。
    S0 ~ S4、局域网发现、启动页、Linux 版、笔记文件同步、网页阅读器 W1~W3 + 服务器出图都已落地；2026-11-10 收尾一轮见方案 §13.13
    （删得太多先问、冲突报告、退出时推送、开着的画板 / 练习页实时更新、开着的 PDF 被改内容、安卓笔记文件同步与启动页三个入口）。**还差**：
    - Mac 客户端：移动硬盘副本（S5）；移动硬盘上的工作区上传后要在本机另建缓存（SSD 不接时本机没有副本）。
    - **2026-12-01 已写、待用户实测**：① Mac「下载为本地工作区…」+ 书库每本书「下载 / 保持离线 / 移除本机文件…」（`SERVER-MODE-PLAN.md §13.15`，实测步骤在那节）；
      ② 安卓模式1 引用目录镜像（`NotesMirror/`，只读）+ 引用源列表 `note_sources` 跟着同步（老缓存第一次同步以服务器为准）+ 同步冲突报告（`MARKDOWN-NOTES-PLAN.md §26`，冲突报告见 `android/docs/agents/STRUCTURE.md`）。
      ③ 安卓检查更新（启动页自动弹窗、版本号旁「检查更新」、「去下载」跳浏览器、「跳过这个版本」）；**下次发安卓版**附件名保持 `UniReader-android-<版本>.apk`，说明中英两段用 `<!-- lang:zh -->` / `<!-- lang:en -->` 标记（`android/AGENTS.md`）。
    - 网页：接 `wait` 长轮询（现在是 `head` 轮询）；看不到 Markdown 笔记。
    - 别处删了正在看的书不会自己关；草稿纸内容不实时更新。

## 🐞 已知欠账（未修 / 刻意没做；2026-12-01 合并原先两节）

> 这一节**不在 2026-09-07 那次验收结清的范围内**——它们是已知没做，不是待验。

### 真 Bug（未修）

- **批注编辑弹窗里改「编辑框字号」要重开弹窗才生效**（2026-12-02）：整页笔记已当场跟着变（`MarkdownDocView` 观察 UserDefaults），弹窗是短命的没接。

- **Agent 经 MCP `import_exercises` 导入时 Agent 面板卡住、拖拽窗口 / Inspector 不跟随**（用户报，2026-11-02 记）。根因**未确认**：
  已排除导入本身（一批一个事务，库读写很快）；怀疑项 ① 工具调用标题 / 输出过长（已加上限，`AgentTranscript.clampTitle`）；
  ② 每次导入触发侧栏整棵重建（`workspace.objectWillChange` 一次导入发 3 回）+ 开着的习题标签整份 `deck.reload()` / `practice.show()`；
  ③ 平板在线时 `exercisesDidChange` 重发全量。**下一步：让用户复现的同时后台连续 `sample`**（`hang-continuous-sample-first`），看主线程栈再改。

- **笔记小窗（`NoteWindowController`）拖不到别的显示器**（2026-09-24 用户报，根因已查清，
  **用户定先记录不修**）：`show(attachedTo:)` 用 `host.addChildWindow` 把小窗做成阅读窗的真 AppKit
  子窗口，而子窗口有条系统限制——只能停在父窗口所在那块显示器，拖到第二块屏会被弹回来 / 拖不动。
  `RefWindowController`（参考窗）用的是同一套 `addChildWindow` 机制，大概率同病，只是还没人反馈。（2026-12-01 核对：`RefWindowController` 现在用 `NSWindow.level`（`.floating` / `.normal`），已不用 `addChildWindow`，不同病；`NoteWindowController.swift` 第 84 行仍是 `host.addChildWindow`，本条仍成立）
  要支持跨屏得放弃子窗口关系、改成纯 `NSWindow.level` 悬浮（同层级效果但不是真的父子窗口），
  代价是「跟着阅读窗一起移动 / 一起最小化」不再是系统免费给的，得自己监听阅读窗的移动/最小化通知
  手动同步；「关阅读窗时一起关」这条相对好办（观察 `NSWindow.willCloseNotification` 即可）。
  动手前再跟用户确认一遍要哪种取舍：① 全面换成悬浮 level（彻底跨屏，不跟随移动/最小化）；
  ② 同屏时维持现在的子窗口行为，一旦被拖到别的屏再自动摘掉子窗口关系换悬浮 level（观感最接近现状，
  实现更复杂，摘除/重新挂回的时机要想清楚）。
- **Agent 面板把「模型还在写工具参数」显示成「工具正在执行」**（2026-09-21 查清，**不是性能问题，待定怎么显示**）：
  用户报「`update_markdown` 耗时很久，其实已经完成了」。查 Kimi 会话日志（`~/.kimi-code/sessions/wd_*/session_*/agents/main/wire.jsonl`，
  `tool.call` 与 `usage.record` 带时间戳）+ MCP 日志，真相是：那一轮模型花 **68 秒**生成那篇 17K 字的新正文
  （output 20378 tokens），`update_markdown` 工具**本身只跑了 0.46 秒**（另一次 9570 字是 0.06 秒）。
  也就是说转圈的 68 秒全是模型在吐字，写入一点都不慢。要改的是显示：参数还没到齐时标成「准备中」
  之类，跟真正在执行区分开。（当时那阵卡顿是另一回事，已随对话记录增量重排修掉，见 `acdeea2`。）

- **模式2 不认笔记卡片的手动位置与大小**（payload `card`，Mac `NoteCard`）：线上 `notes` 不带它，同一条笔记在 Mac 上摆到左边、模式2 平板上仍在右边。
  模式1 已读（2026-10-29）；模式2 得扩 `notes` 线格式（`PROTOCOL.md §4.2`）：照 2026-12-01 `aw` / 类型色的做法，在 `notes` 可选尾部之后再接一段 `card` / `pin`，新旧版本互不出错、不用两端同时升级（规则见 `PROTOCOL.md §4.2` / §5）。

- **三端笔迹观感：还剩两处小差异**（2026-09-07 用对比工具量了一轮，大的两条已修，见 `history/2026-09.md`）。
  工具 = `spike/ink-cross/run.sh`，一条命令跑三端出图 + 报告；**改任何一端的笔迹渲染之后顺手跑一次**，
  它就是用来照出「改一边忘了另两边」的。
  - **马克笔叠笔接缝变深**：`spike/ink-cross/` 量出来三端差 **0%** ——**这不是分叉**，
    是三端一致的观感问题。multiply 下重叠区必然变深，要改得**三端一起改**（比如叠加处封顶），
    不是补齐谁。用户没提过碍眼，先不动。
  - **起笔圆点：web 有，Mac 与安卓没有**。安卓代码里写明是刻意去掉的（攒轮廓后圆点绕向会把
    起笔处的 winding 抵消出白洞）。`ballpoint-ramp` 那 4% 墨量差大概就是它，观感上看不出来。
    要统一的话是把 web 那个圆点也去掉（Mac 的 ROUND 线帽天然在起点铺出半圆）。
  - **铅笔三道的成本是其余笔型的三倍**（2026-09-07 移植进 web 与安卓）。几何进缓存、静态层只在
    缩放时重建，每帧三倍的只有活体层那一笔——**理论上不该卡，但没在平板上实测过**。
    写字发涩就先看这里；退路是给活体层单独走一道（`PENCIL_PASSES` 取第一个 pass）。

- **`spike/mirror-apply-test` 里「上次打开取较晚的那个」一条一直不过**（2026-09-13 发现，会随日期翻车）：
  它把 2026-09-05 写死当「较晚」，而 `findOrCreate` 盖的是今天，日期一过就失败。改成相对时间。
  （2026-12-01 核对：`spike/mirror-apply-test.swift` 第 108、138 行仍写死 `2026-09-05`，今天起这一条必然失败，未修）

- **Markdown 笔记的几处留白**（`MARKDOWN-NOTES-PLAN.md §7`，2026-09-20 刻意不做）：
  `[[名字#小节]]` 的锚点只解析到文档级；删除笔记会断链（改名 / 挪目录 2026-11-17 起联动改链接，`MARKDOWN-NOTES-PLAN.md §22`；安卓的改名还没跟上）；
  离线镜像不合并 md 正文、引用源根本不同步。

### 刻意没做（方案已备）

- **扫描页对齐的几处留白**（2026-09-17 落地时有意没做，`SCAN-ALIGN-PLAN.md`）：
  ① **没有「重新检测」入口**——参数存下就固定，改进算法后要重测得手动删 `page_align` 那一行（重测会让已有批注再偏一次）；
  ② **只对齐左右 + 角度，上下没对齐**（连续滚动时看不出来；`dy` 字段已在格式里预留，恒 0）；
  ③ **开关按内容哈希记**：同一篇文档的另一个版本文件要单独开，两个版本一开一关时批注坐标不通用；
  ④ 切换时**清掉这份内容的 OCR 结果**（按用户定的「不换算」），用网络 OCR 的书要重新花一次识别费用；
  ⑤ MCP 的文档 DTO 没带「是否开了对齐」字段（出图 / 命中框已按对齐后的页面给，Agent 用不着这个标记）。

- **网页 AI（咨询面板）已停用，待定去留**（2026-09-19 用户：「先停用 web 网页 AI，入口先停掉」）。
  开关 = `AIPanelModel.available`（false 时 `enabled` 恒假，工具栏 / 菜单 / 右键 / 框选截图 / 设置 / Inspector「AI 对话」分区全藏）。
  代码原样留着，但它的「内置」形态随 Agent 进 Inspector 时已删（`InlineAIPanelsView`），恢复前要先定它住哪：
  放进 Inspector 的话，WKWebView 切页取下再挂回有 2026-08-26 那类「同一网页挂两个视图」的崩溃风险，要做成常驻只隐藏。
- **Inspector 玻璃底上的字看不清**（2026-09-19 用户报，「先不管」）：macOS 26 的 Inspector 是透明玻璃，
  底下是白页面时暗色模式的白字几乎看不见。可选：给系统玻璃设 `tintColor` 压低透明度 / 页面不进 Inspector 底下 /
  系统不透明材质。现在阅读区已按 Inspector 宽度让开，只有放大后页面比可视区宽时才会滚进它底下。

- **模式2 的划字（高亮/笔记）**（2026-09-04 用户拍板「先不做，留好方案」）。
  完整方案见 **`ANDROID-MODE2-PLAN.md §9`**：选定「平板本地判定、Mac 只执行动作」
  （直接复用模式1 那份已与 Mac 逐条对齐的纯函数，拖动零往返；Mac 判定那条会因为每帧一次
  WiFi 往返而毁手感）；预留 opcode `0x52 textLayer`(S→C) / `0x53 textAct`(C→S)，
  （原计划顺带给 `notes` 补 `aw`/类型色，2026-12-01 已单独做完：`notes` 可选尾部，见 `ANDROID-MODE2-PLAN.md §10`；0x52 / 0x53 已被画板占用，做划字要另选编号。）
  🔴 动手时记住：`MODE_LABELS` 加第五档**必须同时**把 `PROTOCOL.md §4.1` 的 `mode` 改成 `0..4`，
  只做前一件就会把 Mac 不认识的 `mode=4` 发过去。

- **路线图 ⑤ Rust 笔迹核心：放弃**（2026-07-30 搁置 → 2026-09-07 用户正式放弃）。
  `INK-CORE-UNIFY-PLAN.md` 保留作存档，不实施；两个卡口问题（笔宽缩放语义 / 要不要引入 Rust）
  随之作废。它要解决的观感分叉已由 `spike/ink-cross/` 对比工具接手并修掉两条（2026-09-07）。

### 性能欠账（🔴 用户 2026-09-07：**先记录，不做**）

下面几条**都不阻塞**，量级与改法都已经量清楚了，等哪天真碍事再动。别顺手改。

- **ACP 收消息的切分每来一块数据都从头重扫**（2026-11-10 采样，用户 2026-11-11：「先记录，后面再修」）：
  在 `swift-acp` fork 的 `ProcessManager.popNextMessage`——一条消息没收齐时，每到一块（管道一次几十 KB）都
  `Array(readBuffer)` 整个复制一遍、再从第 0 个字节数括号找消息边界，找到后还要用 `JSONSerialization` 整条验一遍；
  大消息（Agent 把 `render_page` 的图片、`run_ocr` 的结果转发回来，几 MB 一条）就是按消息长度平方增长。
  Kimi 导习题那一轮 Debug 包采样里，40 份有约 10 份一个后台线程接近满载在这上面；正式版采样里这条线程基本空闲，
  所以收益不确定、排在后面。改法：记住上次扫到的位置和括号深度 / 是否在字符串里，新数据到了接着扫；
  边界靠括号配对已经定了，那遍 `JSONSerialization` 校验可以只在配对失败时才做。
  要改 fork、打 `v0.1.0-unireader.2`、改 `project.yml` 的版本、再由用户跑一次包解析（`ACP-AGENT-PLAN.md §2`、
  `docs/agents/BUILD-DETAILS.md`「第三方包」）。同一轮查出并已修的几条见 `docs/agents/PITFALLS.md`「Agent 面板」。

- **每收一笔主线程还有 ~11.5ms 的 O(笔迹×点) 开销**（2026-08-28 实测，`PadLog` 打点已在树上）。
  它解释不了百毫秒 e2e 尖峰（写字才 1~2 笔/秒；尖峰更像 WiFi 抖动——e2e 跳时看一眼顶栏 `rtt`
  就能分辨：rtt 跟着跳=链路，rtt 平稳而 e2e 独跳=Mac 侧）。但它**随文档长**（1233 条笔迹 /
  9.5 万点时 11.5ms，写到 5000 条就是 ~45ms 一笔，那时 Mac 端写字会开始掉帧）。
  两处各自独立、都不动协议：

  | 读数 | 现在 | 改成 |
  |---|---|---|
  | **派发 ~7.5ms** | `ContentView` 的 `.onChange(of: session.strokes)` 让 SwiftUI 比整个 `[InkStroke]` 数组 | 加 `session.inkVersion: Int`，每次改笔迹自增，`onChange` 盯这个 Int |
  | **对账 ~4ms** | `persistInk` 扫全表做整值比较 + `Dictionary(uniqueKeysWithValues:)` 重建整张快照 | 脏集合驱动：追加时只有新那条是脏的，字典增量更新 |

  现场数据（Mac，默认关）：
  ```
  touch ~/Library/Logs/UniReader-pad.log      # 开
  grep 收笔对账 ~/Library/Logs/UniReader-pad.log | tail -30
  grep 全量镜像 ~/Library/Logs/UniReader-pad.log | tail -10
  rm ~/Library/Logs/UniReader-pad.log         # 关（它与页图那条账共用一个文件，别常开）
  ```

- **全量帧的编码走 Foundation 装箱**（每个点一个 `[NSNumber]`）：实测建一帧 1202 条要 **11~22ms**。
  改成 `[InkStroke]` 直编字节能省掉那几十万次分配；线上字节数不变，所以**只在擦除/框选/切档那几下
  有意义**（收笔已经走追加帧了）。擦除路径已被发送端合帧压到 ~1 帧/RTT。

- **擦除路径仍是全量镜像**（每收一批擦除点广播一次）。要做成增量得给笔迹上**稳定 id**，
  而线上是刻意不带 id 的（见 `PROTOCOL.md` 的 `lassoMove`），改动量大得多。

- **控制帧与全量镜像共用一条有序 WS 通道**：合帧只压掉了**排队中**的镜像，**在飞**的那一份
  仍然会挡路。根治 = `LANServer` 加 hold 开关，长按候选期 / 盘开着时暂停全量镜像下发。
  环形盘那三个症状已经用别的办法消掉了（见 `history/2026-09.md` 2026-09-02 节），所以这条现在只是备着。

- **缩放路径的内存尾巴**（2026-08-29 大修后的残留）：滚动路径已降到 275MB，
  但 ⌘+ ×5 后仍有 ~612MB 且 ⌘0 回不来。性质是干净的：几乎全是**我们自己的图**
  （`VM_ALLOCATE` 201MB ↔ `CoreAnimation` 198MB，1:1），根源就一条——**缩放后页图本身就大**：
  `basePixelCap=2800` 下一页 49MB，而 fit 只有 17MB。
  候选做法（都需先验手感，别直接改）：`recentBaseWidths` 4 → 2（`fallbackBase` 的兜底深度，
  减了可能在连续缩放时露白，撞「零闪烁纪律」）；或缩放 settle 后主动清掉非当前档的宽度。
  **另外**：当时全部实测都在 900×450 小窗口做的，日常是 4K 大窗口——那时 `pageW*displayScale`
  顶到 `basePixelCap`，单页标称 50MB，量级完全不同，真要动之前得按真实窗口重测一遍。

- **`PRAGMA synchronous=NORMAL`（用户定，未动）**（2026-09-10 打开耗时排查时提出）：WAL 下只在 checkpoint 时 fsync，
  app 崩溃不丢、掉电/直接拔盘可能丢最近几笔。「最后一次为准」的四类小写（进度 / 打开集 / 最近打开 / 路径有效性）
  已经挪进 `WorkspaceManager.bookkeeping` 串行后台队列，主线程上没有这笔 fsync 账了，所以这条现在只是耐久性取舍，
  不擅自改。

## 📋 Backlog（低优先级，未排期）

- **模式2 的笔记类型体系**（模式1 2026-10-29 已做完整编辑器 + 类型管理）：类型表得上线（协议现在没带），与 `ANDROID-MODE2-PLAN.md §9` 一起设计。
- **配对/安全**：连接管理已在（`ServerPanel` 逐个断开）；二维码 UI 打磨仍可做。
- **T1/T2 遗留**：旋转页坐标未用真实旋转 PDF 验证；超大文档搜索可换 PDFKit 渐进式 API；拖到页边缘不自动滚动（非阻塞）。
- **T3 OCR 遗留**：整文件一次上传快路；跨「OCR 页↔原生页」混合边界拖选；网络任务无取消；Vision 离线 OCR 未接。
