# UniReader 文档与 spike 测试审计（只读，2026-12-05）

> 范围：根目录 `AGENTS.md`、`docs/README.md`、`docs/REQUIREMENTS.md`、`docs/TODO.md`、`docs/agents/{STRUCTURE,PITFALLS,BUILD-DETAILS}.md`、
> `docs/SELFTEST.md`、`docs/CLEANUP-NOTES.md`、`docs/HISTORY.md`、全部 `docs/*-PLAN.md` 的「现状摘要」，以及 `spike/` 下全部 147 项。
> 方法：在 Linux 实例里只读核对（grep / find / git log / 脚本比对），没有编译、没有运行任何测试。仓库里一个字没改。
> 凡写「代码里没有」的，都是对 `Sources/`（必要时加 `server/Sources/`）全文 grep 的结果。

---

## 0. 摘要

**关键数字**

| 项 | 数 |
|---|---|
| `REQUIREMENTS.md` 里按现行有效拆出的需求点 | 48 条 |
| 其中**既没有自动检查、也没有写明手工步骤**的 | **20 条**（见 §1.3） |
| `PITFALLS.md` 条目总数 / 引用的代码已不存在（或写法已过期）的 | 71 / **约 29**（旧引擎一节 24 条 + 其他 5 条） |
| `TODO.md` 里已经做完、该挪进 `history/` 的 | **11 条**（另有 7 处写法过期、5 组与 CLEANUP-NOTES 或 TODO 自身重复） |
| `STRUCTURE.md` 和 `AGENTS.md` 都没提到文件名的 `Sources/` 文件 | 148 / 340（其中约 30 个是重要模块，见 §4.2） |
| 「文件名 §N」交叉引用总数 / 真正坏掉的 | 1541 / **0**（另有 3 处坏的「文件名「节名」」引用、16 处引用已删 spike 文件） |
| spike 共 147 项：迁入单元测试 / 保留 / 手工工具 / 作废 | **84 / 24 / 21 / 18** |
| **现在就会失败**的 spike（写死 schema 版本 28，代码是 29） | **4 个** |

**最有价值的五条发现**

1. **4 个 spike 写死 `schemaVersion == 28`，今天必然失败**：`spike/exercise-test.swift:50`、`spike/agent-context-test.swift:83-84,174`、
   `spike/agent-memory-test.swift:84-85,181`、`spike/schedule-test.swift:106-107,252`；代码是 `Sources/Store/LibraryStore.swift:11` 的 `schemaVersion = 29`。
   `CLEANUP-NOTES.md` 四.2 预言的「同类过期断言」就是这 4 个。说明 spike 平时没有整套跑。
2. **`spike/android-server-e2e.sh:47` 跑 `connectedDebugAndroidTest` 没带 `-Pandroid.injected.androidTest.leaveApksInstalledAfterRun=true`**：
   照现在的写法跑一次，平板上的 App 会被卸载、本机数据清空（项目记忆「插桩测试会卸载 App」就是这件事；`spike/ink-cross/run.sh:80-82` 带了，这个没带）。
   `TODO.md` 第 0b 条给的插桩测试命令同样没带。
3. **SwiftUI 只剩一处（设置窗），但四份文档还写「两处」**：`AGENTS.md` 红线②已改成只有 `Sources/Settings/`；
   `docs/REQUIREMENTS.md:10`、`docs/APPKIT-REWRITE-PLAN.md:13`、`docs/agents/STRUCTURE.md:33`、`docs/TODO.md:51` 仍写「Markdown 引擎包装 + 设置窗」两处。
   `Sources/Markdown/MarkdownNoteEditor.swift` 文件头自己写着 SwiftUI 包装已去掉。
4. **`STRUCTURE.md` 缺了整块模块**：`Sources/Store/` 本身（`LibraryStore` / `SQLite` / `LibraryModels`、建表与迁移）、离线镜像六个文件
   （`MirrorBuilder` / `MirrorDiff` / `MirrorApply` / `MirrorFingerprint` / `MirrorReport` / `MirrorStore` + `WorkspaceManager+Mirror` + `MirrorSheetControllers`）、
   平板线格式 `Sources/Server/WireCodec.swift`（1035 行）、自测 `Sources/SelfTest/SelfTest.swift`、`AppDelegate`（在 `Sources/UniReaderApp.swift`）、
   `WorkspaceRegistry`、`SidebarViewController`（2356 行）都没有条目。
5. **`REQUIREMENTS.md` 不是一份「完整、可判定」的需求表**：它自称「最早的需求总表」，MCP / Agent / 搜索 / 服务器明说不在范围内；
   Markdown 笔记、习题、日程、网页、自建目录、⌘P、返回历史、扫描页对齐 / 增强、OCR、回收站与备份、离线镜像、书写锁定、导出排查日志……只散在各方案文档里，
   一部分（「导出排查日志…」、设置里的「命中切换时闪烁提示」「启动时自动开启平板服务」）**任何文档都没写**。§1.3、§1.4、§8.1 大段还是网页采集页 / `PDFView` / SwiftUI `RootView` 时代的写法。
   建议按 §6 加一张带编号的「需求 ↔ 验证」表。

另外两条顺带确认、价值也高的：
- **服务器还没发 v29 对应的版本**：`server-v0.8.0`（2026-11-19）早于 v29（提交 `2d9c60b`，2026-11-24），而 Mac v0.3.38 起已是 v29。`TODO.md` 里「默认图层按文档区分……要一起发布」那条仍然成立，不是已完成。
- **服务器包已经把 `Sources/Store/`、`Sources/Sync/` 经符号链接编成模块并带 XCTest**（`server/Sources/UniServerCore/Store -> ../../../Sources/Store`），
  约 30 个只依赖 Store / Foundation 的 spike 可以几乎原样搬进去，Linux 上也能跑（见 §10）。

---

# 第一部分 文档

## 1. `docs/REQUIREMENTS.md`

### 1.1 总体判断

- 文首「现状摘要」（2026-12-01）写得清楚，schema 版本表与代码一致（`LibraryStore.schemaVersion = 29`），`note.kind` 0~8 与代码一致。
- 正文的问题是**混着三种东西**：①仍有效的需求；②当时的方案和推理（§0、§3、§4、§5、§6、§7 基本整节是历史）；③已被取代的实现细节（网页采集页、`PDFView`、SwiftUI、`swift-markdown-engine`）。
  读的人得先读摘要再在脑子里减掉过期的部分，没法逐条打勾。
- 写法上，能判定的需求大多写成了「规则 + 数」（书签合并规则 7 条、图片 30 天、草稿纸 800 画布点、气泡 280pt / 12pt），这部分好测；
  写成「手感 / 观感」的（零延迟落墨、跟手、不闪）只能手工。
- 需求没有编号，测试和清单也就没法指回某一条需求；验收条目（§1.9 的①~⑩）是唯一一处成体系的验收写法。

### 1.2 逐节：现在怎么验证

记号：**S** = spike（`spike/…`），**X** = 服务器 XCTest（`server/Tests/`），**T** = 自测用例（`docs/SELFTEST.md` 的键），**A** = 安卓单测 / 插桩，**M** = 手工（有没有写明步骤另注）。

| 节 | 需求要点（现行有效部分） | 现有验证 | 判定 |
|---|---|---|---|
| §1.1 | 记录打开过的文件（最近列表） | 无 | **无验证** |
| §1.1 | 工作区内一级分组（`document.group_name`，右键移动、整组改名 / 解散） | S `store-test.swift`（库层 6 处） | 库层有，界面手工 |
| §1.1 | 手动排序 / 同组拖拽排序 | S `sidebar-order-test.swift`（纯逻辑）；M `SIDEBAR-DRAG-PLAN.md §5` | 部分 |
| §1.1 | 内容哈希去重、同文件多路径 | S `store-test.swift`；T `import`（同一份再导一次认得出） | 有 |
| §1.1 | 打开时探测哪个路径有效（优先工作区副本） | 无（`WorkspaceManager` 没进任何 spike） | **无验证** |
| §1.1 | 内容变了（哈希变）提示重关联、旧笔记保留 | 无（`hashMismatch` 弹窗） | **无验证** |
| §1.2 | 不改 PDF 原文 | 无专门检查 | **无验证**（可加「打开 / 写笔记前后 PDF 文件哈希不变」） |
| §1.2 | 文字注解三种展开方式（`display`） | 无 | **无验证** |
| §1.2 | 气泡两种尺寸口径、字号 / 宽度设置、比例常数跨端 | S `note-markdown-test.swift` 只测 `NoteMarkdown.naturalWidth`；`NoteBubbleMetrics.swift` 无测试 | 部分 |
| §1.2 | AI 会话绑定（note kind=1） | S `ai-thread-store-test.swift` | 有（功能已停用） |
| §1.2 | 手写笔迹压感矢量、按页 + 归一化坐标锚定 | S `ink-store-test` / `ink-blob-test`；T `ink`、`inkHandoff`、`inkBatch` | 有 |
| §1.3 | 局域网服务 + 配对 token 准入 | S `udp-client-test.js`（走 auth）、`pairing-fp-test.swift`（指纹向量） | 部分 |
| §1.3 | 归一化坐标落墨 | S `wire-codec-test` + `wire-cross-test.js`（格式）；T `ink`（走 `AppModel.inkBegin`） | 有 |
| §1.3 | 翻页双向同步 | 无 | **无验证** |
| §1.3 | 平板开文档 / 目录跳转（`library` / `toc` / `openDoc` / `gotoPage`） | 线格式向量；行为手工 | 部分 |
| §1.4 | 视口锚点同步（不逐帧传图） | S `follower-step-test.swift`（跟随算法、红线 7） | 部分 |
| §1.4 | 悬停指示 | 无 | **无验证** |
| §1.5 | 侧键切模式 / 切笔 / 长按（安卓） | M `ANDROID-STANDALONE-PLAN.md §11.1` 第 65~67 条 | 手工有清单 |
| §1.5 | Mac 键盘快捷键默认值、可改、固定项 | 无（`Sources/App/Shortcuts.swift` 无测试） | **无验证**（默认表很适合单测） |
| §1.6 | 多窗口 / 同 PDF 多窗口 / 全 App 一套 WS | 无 | **无验证** |
| §1.6 | 平板默认跟随最后激活的窗口 | 无 | **无验证** |
| §1.7 | 长按切笔（300ms 进度环、呼出时长、回溯清除那一笔） | 无（且需求写 2s、代码是 1s，见 §1.4） | **无验证** |
| §1.8 | 草稿纸 CRUD、画布坐标无损、kind=4、页面底图几何（宽 800） | S `scratch-store-test.swift` | 有 |
| §1.8 | 软边界 / 回中 / 适应内容 / minimap | S `scratch-store-test`（clamp / fit）；minimap 手工 | 部分 |
| §1.8 | 纸样、改名 / 删除请求由 Mac 判定后回推 | 线格式向量（0x2D / 0x48 / 0x49）；行为手工 | 部分 |
| §1.9 | 书签数据（kind=5、frac、名字必填、空名不建） | S `trash-test.swift` 只数书签条数；无专门库层测试 | 部分 |
| §1.9 | 合并显示规则 1~7 | S `toc-merge-test.swift`（19 处）+ A `TocMergeTest` | 有 |
| §1.9 | 入口、页面红缎带、验收①~⑩ | M 验收①~⑩写明了；①③④⑤⑩已被 `toc-merge-test` 覆盖、⑧ 可由库层级联测、⑨ 由镜像测试通用覆盖 | 手工有清单 |
| §1.10 | 图片内容寻址、引用计数、30 天待删除 | S `image-store-test.swift` | 有 |
| §1.10 | 离线镜像带图片 | S `image-mirror-test.swift` | 有 |
| §1.10 | 入口（⌥⇧ 拖 / 拖文件 / 右键 / ⌘V）与呈现 | 无 | **无验证** |
| §1.11 | 画板两张表、分页 v17、视口 v19、删除进回收站 | S `board-store-test.swift`、`ink-blob-test` ⑥；T `boardBatch` | 有 |
| §1.11 | 平板列出 / 打开 / 新建画板 | 线格式向量；行为手工 | 部分 |
| §2 | 目标设备能力实测 | `spike/pen-test.html`（网页时代） | 历史，不需再验 |
| §8 | `.unrd` 包、旧工作区改名迁移、「打开 / 新建」严格分离（`validate`） | 无 | **无验证** |
| §8 | 逐版迁移 v1→v29 | S 各表各自的 spike（`store` / `ocr-store` / `scratch-store` / `board-store` / `ink-blob` / `default-layer` / `exercise` / `agent-*` / `schedule` / `web-doc`） | 有（其中 4 个断言过期，见 §8） |
| §8 | 外置卷相对路径（`is_relative`） | 无（`store-test` 里 0 处 `isRelative`；`volume-scope-test` 测的是另一件事） | **无验证** |
| §8 | 阅读进度自动记录与恢复 | 无（`ProgressLog` 只是诊断日志） | **无验证** |
| §8 | 关联为同一文档（`mergeDocument` / `linkVariant`） | S `store-test.swift` | 有 |
| §8 | v29 默认图层行 id | S `default-layer-test.swift` + A `DefaultLayerStoreTest` + X `WebReaderTests.testDocumentView` | 有（三端都有，示范写法） |
| §8.1 | 🔴 同一工作区路径只有一个 `WorkspaceManager`（防丢笔记） | 无 | **无验证**（风险最高的一条） |
| §8.1 | 关掉工作区当场放掉文件引用（可弹盘） | 无（只有 `wsLog` 弱引用探针） | **无验证** |
| §8.1 | 「打开工作区」统一路由（已有窗口就激活） | 无 | **无验证** |
| §8.1 | 退出时开着的工作区窗口下次原样开回 | 无 | **无验证** |
| §8.1 | Dock 右键最近工作区 | 无 | **无验证** |

### 1.3 没有任何验证手段的需求（20 条）

§1.1 最近列表；§1.1 探测有效路径；§1.1 哈希变提示重关联；§1.2 不改 PDF；§1.2 三种展开方式；§1.3 翻页双向同步；§1.4 悬停指示；
§1.5 Mac 快捷键默认值 / 可改 / 固定项；§1.6 多窗口共享一套服务；§1.6 平板跟随最后激活窗口；§1.7 长按切笔；§1.10 图片笔记入口；
§8 `.unrd` 包与「打开 / 新建」分离；§8 外置卷相对路径；§8 阅读进度；§8.1 同一路径同一实例；§8.1 关窗放掉文件引用；§8.1 统一路由；§8.1 窗口恢复；§8.1 Dock 最近工作区。

其中可以低成本补上自动检查的：快捷键默认表（纯数据）、`is_relative` 路径解析（`LibraryStore` 层）、「不改 PDF」（导入 → 写各种笔记 → 比 PDF 哈希）、
同一路径同一实例（`WorkspaceRegistry` 的 acquire / release，需要把它和窗口解耦一点）、阅读进度（自测里加一个用例：翻到某页 → 关标签 → 重开 → 核对 `document.read_page`）。

### 1.4 与代码或其他文档矛盾的地方

| 位置 | 写的是 | 实际 |
|---|---|---|
| `docs/REQUIREMENTS.md:10` 现状摘要 | SwiftUI 只在两处（Markdown 引擎包装、设置窗） | `AGENTS.md` 红线②：只剩设置窗；`MarkdownNoteEditor.swift` 文件头写 SwiftUI 包装已删 |
| §1.2「正文是 Markdown 源」一段 | 编辑器用 `swift-markdown-engine`（`MarkdownNoteEditor`），气泡用 `MarkdownNoteReader`，「阅读区纯 SwiftUI 红线的唯一例外」 | 引擎已换 markdown-engine-native（AppKit），`MarkdownNoteReader` 已删，气泡用 `MarkdownStaticView`；红线也早已不是「纯 SwiftUI」 |
| §1.2 尺寸口径 | 比例常数是「三端契约（Mac / web `render.ts BUB` / 安卓）」 | 网页采集页 2026-10-30 已删，只剩两端 |
| §1.3 整节 | Mac 局域网 HTTP 分发采集网页，平板浏览器打开 | `AGENTS.md`：App 不带网页，`GET /` 只回停用说明；平板是安卓 App |
| §1.4 第 3 条（`docs/REQUIREMENTS.md:152`） | 平板滚动 → Mac 的 `PDFView` 跟随 | 红线①严禁 `PDFView`，阅读区是 `ReaderView` |
| §1.5 快捷键 | ⌘⇧A AI 面板 | 网页 AI 面板已停用（`AIPanelModel.available = false`） |
| §1.9 页面标记（`:291`） | 红缎带是 `BookmarkRibbon` | 代码里没有 `BookmarkRibbon`；现在是 `ReaderPinView` 的 `.bookmark`（`ReaderPinView.ribbonSize` 26×15） |
| §1.9 范围与分期（`:339`） | 合并规则四份实现，含 `web/src/lib/tocMerge.ts` | `web/` 已删；「四端」应为三端 |
| §1.10 入口（`:377`） | ⌥ 拖「发 AI 不变」 | `STRUCTURE.md`：⌥ 拖松手弹菜单（问 Agent / 问网页 AI / 复制图片 / 存为图片笔记），2026-09-24 已并成一个 |
| §1.11「不做」（`:397`） | 不做 MCP | 已有 `list_boards` / `render_board` / `open_board`（摘要表里注明了，但正文没改） |
| §1.7 长按切笔 | 重压静止超过 300ms 出进度环，**累计 >2s** 呼出切笔工具 | `Sources/App/AppModel.swift:198` `longPressSeconds = 1.0`；`DocSession.swift:510` 注释也写「300ms 起显示、1s 填满」。需求写的时长与代码不一致 |
| §6 里程碑 | 「⬜ S5 长按切笔手势」 | Mac 已有（`DocSession` 的 `pressRing` / `radial`，`@Quiet`）；摘要说 §6 停在 2026-07，正文没标 |
| §8 已定决策 | 「`linkVariant` 已就绪，UI 待补」 | 同节后文写 UI 已有「关联为同一文档」；两句互相打架 |
| §8 待补① | 旧 SwiftData 数据不迁移 | SwiftData 早已整套移除，此条已无意义 |
| §8.1 大半节 | `RootView` / `ContentView` / `WindowGroup` / `onDisappear` / `WindowCloser` / `isStrayWindow` | 这些在 `Sources/` 里只剩注释（`Sources/Window/ReaderWindowController.swift:23` 写明判定已搬到 `AppDelegate.openReaderWindow`）；「SwiftUI 凭空多开一个空窗口」一节整段已不适用 |

### 1.5 代码里有、`REQUIREMENTS.md` 里没有的功能（抽样）

**菜单**（`Sources/Window/MainMenu.swift`）：Quick Open（⌘P）、New Tab、New Markdown Note / New Notes Folder / Rename Note / Import Notes Folder / Reference Notes Folder、New Board、
Import Web Page Folder、Workspaces…、**Recently Deleted…**（回收站）、**Workspace Backups…**、Search Results List、Reveal Current Tab in Sidebar、Reference Window、
Back / Forward to Previous Position、Jump History、Go to Page…、Show Tab Bar / Show All Tabs、**Writing Lock（书写锁定）**、Night Mode、
**Note Background / Paper Color**（笔记阅读背景）、Canvas Mode、Align Scanned Pages、Enhance Scanned Pages、Agent Panel、Snip to AI、
**Export Diagnostic Log…**（`Sources/Window/DiagnosticLogExport.swift`，**`docs/` 里没有任何一处提到**）、Check for Updates…。

**设置**（`Sources/Settings/`，共 7 页：通用 / 平板 / 阅读 / 服务器 / 快捷键 / Agent / 诊断）：自动夜间模式、始终显示标签页栏、同目录共用一个标签（PDF / 习题 / 笔记三个开关）、
侧栏自动定位、自动备份与频率、回收站保留期、自动检查更新与「延迟处理方式」、**启动时自动开启平板服务（docs 里没有）**、气泡 / 编辑框字号、气泡跟随缩放、
中英文之间自动留空、笔记纸色与底纹、**命中切换时闪烁提示（docs 里没有）**、框选重复区域、页图缓存上限、扫描增强参数（黑白 / 精细处理）、OCR 引擎、
**「诊断」页（打开耗时 `OpenTrace`，docs 里没有）**。`STRUCTURE.md:33` 还写「设置窗六页」，实际 7 页（`SettingsTab` 有 7 个 case）。

**MCP**：代码注册 76 个工具，`MCP-PLAN.md` 现状摘要逐个列全了（核对一致）。`REQUIREMENTS.md` 明说不收 MCP；这本身没错，但「需求总表」因此不总。

---

## 2. `docs/agents/PITFALLS.md`

71 条（按行首 `- ` 计）。按节：旧引擎 24、App / 窗口 9、Agent 面板 7、滚动条 6、换引擎之后 5、工具栏 5、平板上行 5、其余各 1~2。

### 2.1 引用的代码已经不存在 / 写法已过期

- **「旧引擎（swift-markdown-engine，2026-12-02 前）」整节 24 条**（`PITFALLS.md:27-201`，占全文约 40%）：`NativeTextView`、`NativeTextViewWrapper`、`RaTeXBridge`、
  `SwiftMathBridge`、`LatexCompat`、`TableAppearance`、`MarkdownTextLayoutManager`、`AgentCodeHighlighter`、`MarkdownDocView.LinkRelay`、`NoteLinkCompleter.wikiActive`、
  `LatexCheck.unsupportedCommands` 等在 `Sources/` 里都已没有。节首已声明「留着备查」，但它们仍在「关键坑」文件里，按文件名读的人会被误导。
  其中两条最容易误读：
  - `PITFALLS.md:143`「🔴 2026-12-02 起公式排版换成 RaTeX（`MarkdownEngineRaTeX` 的 `RaTeXBridge`）」——这是当天上午的中间状态，下午就换成 markdown-engine-native 了；
    它说的查法（`spike/latex-look.swift` 打印 `RaTeXBridge.parseError`）两样都不在了。现在的查法是 `LatexCheck` → `MDEngine.mathError`。
  - 引用的 spike 全部已删：`latex-look`、`latex-survey`、`latex-regress`、`latex-compat-test`、`latex-check-test`、`note-link-complete-test`（`:85`）、`markdown-relayout-cost`（`:93`）。
- **「浮动标签栏会盖住窗格底部」（`:280`）**：`tabBarInset` / `scrollerLift` 在代码里已为 0 处（底部标签栏 2026-11-28 删除，`NATIVE-TABS-PLAN.md:92` 也写了「一并删」）。整条作废。
- **「工具栏（Tahoe）胶囊合并规则」（`:369`）**：讲的是 SwiftUI 的 `ToolbarItemGroup` / `ControlGroup` / `ToolbarSpacer()`，代码里 0 处；工具栏现在是 AppKit `NSToolbar` + `NSToolbarItemGroup`。
  `AGENTS.md:112` 的速记同样过期。
- **「玻璃工具栏按钮变浅」（`:373`）**：前半是 SwiftUI 并排面板时代的现象，括号里已注明 Inspector 真分栏后没复现；保留后半「值变了才写」即可。
- **Agent 面板「增量重排 + 约束激活顺序」（`:316`）**：中间「正文按段显示（`ACP-AGENT-PLAN.md §19`）……3000 字带 10 张表 2.3ms」是 2026-11-12~12-02 的做法，12-02 起改回一条一个 `MarkdownStaticView`（`STRUCTURE.md:26` 已写）。
- **Agent 面板「流式来的工具输出」末句（`:348`）**：说 `spike/agent-flat-row-test.swift` 编译命令「缺 `GrapherFencedRenderer` / `TableEditMenu`」——这两个类型代码里已不存在，现命令里也没有；`TODO.md` 记 12-02 改过命令后已跑过。这句该删。

### 2.2 重复

- 「引擎包按本地路径引用，先跑 `build-mdcore.sh`」：`AGENTS.md` 构建节、`AGENTS.md:111` 速记、`PITFALLS.md:13`、`BUILD-DETAILS.md` 第三方包、`TODO.md:14` 共 5 处。
- 「SwiftMath 磁盘缓存 / `CFFIXED_USER_HOME` 隔离」在旧引擎节里写了两遍（`:148` 与 `:199`）。
- 「离屏出图看不出屏幕没更新」：旧引擎节 `:72` 与项目记忆各一份（不同载体，可接受）。
- 「先连续采样再让用户复现」：`PITFALLS.md:426` 与 `TODO.md` 已知欠账第 2 条的「下一步」各写一遍。
- `AGENTS.md` 速记与 `PITFALLS.md` 的对应条目是有意的摘要关系，不算重复；但摘要必须跟着改（`AGENTS.md:112` 没跟上）。

### 2.3 与红线 / AGENTS.md 口径不一致

- 红线没有被 PITFALLS 正面违反。口径不一的有两处：
  - `AGENTS.md:107`「**别手动 `tile()`**」与 `PITFALLS.md` 滚动条第②条（只在常驻样式、确实叠上时叫一次 `tile()`）以及代码 `Sources/Reader/ReaderView.swift:385` 的 `scrollView.tile()`。
    PITFALLS 里讲清了例外，`AGENTS.md` 速记没写例外，照速记会以为这行是违规。
  - `PITFALLS.md`「新增任何重排 + 钉回都用 `ReaderView.relayout { }`，别自己开关 `relayouting`」，但 `Sources/Reader/ReaderView.swift:437-438` 首次落位仍是手动
    `relayouting = true` / `defer { relayouting = false }`（不走 `geometryChanged()` 补一次）。规则与代码不一致，需要人看一眼是有意还是漏改。
- 侧栏「别用 `.gap` 反馈」只针对侧栏；`Sources/Reader/Rack/LayerManagerNSView.swift:47` 用了 `.gap`（图层面板），不算违反，但条目里最好写明适用范围。

### 2.4 可以改成自动检查（测试 / 断言 / 检查脚本）的条目

检查脚本 = 一个 `scripts/lint-rules.sh`，逐条 grep，有白名单；建议进 `scripts/selftest.sh` 之前先跑。

| 条目 / 红线 | 现状 | 建议的检查 |
|---|---|---|
| 红线① 严禁 `PDFView` | 代码 0 处（只在注释） | grep `\bPDFView\b`（去注释）必须为 0 |
| 红线② SwiftUI 只在设置窗 | `import SwiftUI` 还出现在 `ReaderBubbleViews.swift`、`NoteSheets.swift`、`AuxWindows.swift` | 白名单只许 `Sources/Settings/` + `AuxWindows.swift`；另两处若只剩无用的 import 就删 |
| 红线⑤ 带页图窗口 `colorSpace = .sRGB` | 3 处都设了 | 新建 `NSWindow` 的文件里若用到页图（`PageRenderEngine` / `PageBitmap`）必须有 `.sRGB`；或在窗口控制器里加 `assert(win.colorSpace == .sRGB)` |
| 红线⑥ 不用 SwiftData | 0 处 | grep `import SwiftData` 为 0 |
| 红线⑪ 先归档再删除 | `trash-test` 已覆盖 | 保持 |
| 「`import MLX` 只许在 `LocalEmbedding.swift`」（BUILD-DETAILS） | 符合 | grep 白名单 |
| 「别手动 `tile()`」 | 只有 `ReaderView.swift:385` 一处 | grep 白名单（只许 `retileIfScrollersOverlapContent`） |
| 「别自己开关 `relayouting`」 | 有 1 处在 `relayout()` 之外 | grep：`relayouting = true` 只许出现在 `func relayout` 里 |
| 「`NSBox` 别写 `box.contentView = stack`」 | 0 处（只在注释） | grep 为 0 |
| 「OCR 消费方用 `ocrVisibleRuns`，别直接用 `ocrRuns`」 | `.ocrRuns` 只在 `DocSession.swift`、`TextSearch.swift` | grep 白名单 |
| 「别比 `"paddle"` 字面量」 | 只在 `OCRBackend` / `PaddleOCR` | grep 白名单 |
| 「缓存键用 `displayKey`，别用 `contentHash`」 | 未查 | grep `contentHash` 出现在 `cacheKey` / `baseKey` / `tileKey` 附近即报 |
| 「高频状态别挂 `@Published`」（`liveStroke` / `hover` / `pressRing` / `radial` / `scratchLive`） | 已改 `@Quiet` | 测试或 grep：这几个名字前必须是 `@Quiet` |
| 「`addCursorRect` 矩形必须有限且非空」 | 13 处调用 | 包一个 `addSafeCursorRect`，里面 `assert`；grep 禁止直接调 `addCursorRect(` |
| 「设置页每项绑 SwiftUI 自己的状态」 | `Binding(get:` 有 5 处（都是绑 `@ObservedObject` 的属性，目前没问题） | grep `Binding(get:` 在 `Sources/Settings/` 里需人工确认的白名单 |
| 「内容可能不满一屏的滚动视图加 `autohidesScrollers`」 | 未查 | grep：有 `hasVerticalScroller = true` 的文件必须同时有 `autohidesScrollers` |
| 「spike 里别写死 schema 版本」 | 4 个违反 | 测试本身改成 `>= N`；检查脚本 grep `schemaVersion, 2[0-9]\b` / `== 2[0-9]` |
| 「`LocalEmbedding` 全进程一份、算着不卸」 | 代码里有计数 | 单测：并发调 `embed` + `unload`，断言只加载一次（需要假模型） |
| 「待确认状态处理函数第一行清掉」（`hashMismatch` / `scanAlignConfirm`） | 无 | 单测较难，可在 `syncAlerts` 里加 `assert` 同一提示不连续弹两次 |
| 「MCP outputSchema 严格（多一个键整次失败）」 | 只有手工 `spike/mcp-schema-audit.py`（要开着 App） | 把 `workspace-stats-test` 的「逐键对着 outputSchema 校验」做成通用函数，所有只读工具的结构化结果都过一遍 |

---

## 3. `docs/TODO.md`

### 3.1 已经做完、该挪进 `history/` 的（11 条，路线图 / MCP / 链接 / AppKit 四条并成一行）

| TODO 位置 | 条目 | 证据 |
|---|---|---|
| `:226-228` 已知欠账 | `spike/mirror-apply-test` 日期写死 `2026-09-05` | 提交 `336e98f`（「修三个 spike（mirror-apply 日期写死…）」）；现在用 `2099-01-01`，文件里已无 `2026-09-05` |
| `:12-21` 速览 | Markdown 引擎换 markdown-engine-native（含 v0.5~v0.33 逐版记录） | 已发布于 v0.3.43 / v0.3.44；整段是更新记录，不是待办 |
| `:22-25` 速览 | 侧栏自动定位（①） | 提交 `e6573a2`；②行错位根因未定那半条应挪到「已知欠账」 |
| `:26-27` 速览 | 习题笔记所见即所得 | 提交 `eacc33d` |
| `:28-30` 速览 | ⌘P 照 Spotlight 重做 | 提交 `e4603cb`、`884c340`（「记为用户实测通过」） |
| `:31-32` 速览 | 文档整理（2026-12-01） | 提交 `d0d3258` |
| `:36-37` 速览 | 习题可以不关联 PDF | 原文即写「已随服务器 v0.7.0 / Mac v0.3.32 / 安卓 0.3.23 发布」 |
| `:43-51` 速览 | 整体优化路线图 ①~④ ✅ / ⑤ 放弃、MCP 三批合入、`unireader://` 链接、AppKit 改写合入 | 全是已完成的历史 |

另：`docs/HISTORY.md` 索引写 2026-12 有 5 条，`history/2026-12.md` 实有 8 条；12-02~12-05 做完的（引擎切换、⌘P、侧栏定位、自测模式、性能一轮、网页标签修复、始终显示标签栏、手写公式调研）都没进 `history/`，只留在 TODO 速览里或哪儿都没记。

### 3.2 写法过期 / 内容不准（7 处）

- `:38`「阅读区 v2 纯 SwiftUI 页图流」——现在是 AppKit `ReaderView`。
- `:50`「会话不落库；与网页版咨询 AI 并存」——v25 起 `agent_turn` 落库；网页 AI 2026-09-19 已停用。
- `:51`「SwiftUI 只剩红线②列的两处」——红线②现在只有一处。
- `:88-90` 第 0c 条：「Mac 侧做法与回归见 `BUILD-DETAILS.md`「RaTeX」」——这一节不存在；Mac 现在用的是 markdown-engine-native（引擎本身有安卓版，v0.17~v0.22 是安卓改动），
  这条「安卓也换 RaTeX」应改写成「安卓换 markdown-engine-native 安卓版」或重新问用户。
- `:213` 已知欠账「三端笔迹观感」：网页端已删，`spike/ink-cross/run.sh` 只剩 Mac + 安卓两端。
- `:260`「`INK-CORE-UNIFY-PLAN.md` 保留作存档」——仓库里和 git 历史里都找不到这个文件。
- `:282-299` 性能欠账「每收一笔 ~11.5ms」：讲的是 `ContentView` 的 `.onChange` 和旧 `persistInk`，都已不存在（`SnapshotDiff`、AppKit）；`CLEANUP-NOTES.md` 五.1 已经点名。

（另：`:10` 自己定了「本文件从此不挂验收类条目」，但正文里「待用户实测 / 待平板实测 / 待用户在手机上实测」仍有 13 行（`:53`、`:56`、`:60`、`:65`、`:74`、`:76`、`:77`、`:125`、`:127`、`:129`、`:131`、`:155`、`:174`），规则和内容自相矛盾。建议把这些集中成一张「待用户实测清单」（见 §6），TODO 只留没做的事。）

### 3.3 仍然成立、但该挪位置的

- `:69` 系统窗口标签收口的遗留：`DocSession.readerSeedPending` 只被置 `false`、从不置 `true`（`ReaderView.swift:435`、`DocTabModel.swift:643,834`），`readerSnapshot` 同样只被清空——
  确实是死状态。这是**清理项**，应挪进 `CLEANUP-NOTES.md`。
- `:35`「默认图层按文档区分……Mac、安卓、服务器要一起发布」：服务器最新发布是 `server-v0.8.0`（2026-11-19），v29 是 2026-11-24，**服务器还欠一版**——这条是真待办，别当完成归档。
- 已知欠账「批注编辑弹窗改字号要重开」：`MarkdownNoteEditor.fontSize` 只在建视图时读一次，仍成立。
- 已知欠账「笔记小窗拖不到别的显示器」：`Sources/Window/Markdown/NoteWindowController.swift:84` 仍是 `host.addChildWindow`，仍成立。

### 3.4 与 `CLEANUP-NOTES.md` 重复 / TODO 内部重复

| 内容 | 出现位置 |
|---|---|
| 「每收一笔 ~11.5ms」过时 | `TODO.md:282` ↔ `CLEANUP-NOTES.md` 五.1 |
| 侧栏整棵重建 | `TODO.md` 已知欠账第 2 条怀疑项②、速览「侧栏」②（`:22-25`）↔ `CLEANUP-NOTES.md` 二.1 |
| spike 过期断言 | `TODO.md:226`（mirror-apply）↔ `CLEANUP-NOTES.md` 四.2 |
| 模式2 不认笔记卡片位置 | `TODO.md:143`（差距表 A2′）↔ `:210`（已知欠账）↔ `:119` 第 4′ 条后半 |
| `readerSeedPending` 死状态 | `TODO.md:69` 应在 `CLEANUP-NOTES.md`，那边没有 |

另：安卓 `WorkspaceCreateTest.表结构与Mac的v12一致` 自 v18 起就过不了（`docs/history/2026-11.md:470` 记的），但 `TODO.md` 第 0b 条仍让人去跑 `WorkspaceCreateTest`，没提这个已知失败。

---

## 4. `docs/agents/STRUCTURE.md`

### 4.1 提到但已不存在 / 已改名

- `ExerciseInkPad`（`:83`）——文中已注明 2026-11-14 拿掉，没问题。
- `Menus`（`:29`，阅读区扩展）——实际文件是 `ReaderView+Menus.swift`，写法不算错。
- 文件路径型引用（`App/…`、`Window/Sheets/{TrashSheet,BackupsSheet}` 等）全部核对存在。
- 口径过期：`:33`「设置窗六页……允许 SwiftUI 的两处之一」（实际 7 页、只剩一处）；`:26`「`Window/AI/AgentMarkdownBlocksView`」相关描述与文件现状一致，但这个文件名已名不副实（里面只剩 `AgentSelectableTextView`），可列为清理项。

### 4.2 `Sources/` 里没被提到的重要文件（148 个文件的文件名在 STRUCTURE / AGENTS 里一次也没出现，下面是值得有条目的）

| 文件（行数） | 为什么该有条目 |
|---|---|
| `Sources/Store/LibraryStore.swift`（2410）、`SQLite.swift`、`LibraryModels.swift`（459） | 整个工作区库的建表、迁移、DAO；**`Sources/Store/` 没有自己的条目** |
| `Sources/Store/Mirror{Builder,Diff,Apply,Fingerprint,Report,Store}.swift` + `App/WorkspaceManager+Mirror.swift` + `Window/Sheets/MirrorSheetControllers.swift` | 离线镜像整个子系统（会大批量改用户数据），STRUCTURE 只在别的条目里顺带提了 `MirrorStore` / `MirrorApply.livingExercises` |
| `Sources/Server/WireCodec.swift`（1035）、`LANServer.swift`、`Pairing.swift`、`PageDiskCache.swift`、`PageRenderer.swift` | 平板线格式的 Swift 实现（契约 `PROTOCOL.md`）；`Server/` 条目只有一行 |
| `Sources/UniReaderApp.swift`（816，含 `AppDelegate`、`PadLog`、`ZoomProbe`） | App 入口与 `AppDelegate`，`showDocument` / `controller(owning:)` 都在这里 |
| `Sources/App/WorkspaceRegistry.swift`（582） | 「同一路径同一实例」红线的落点 |
| `Sources/Window/Sidebar/SidebarViewController.swift`（2356） | 第二大的文件，STRUCTURE 只写了 `Sidebar/` |
| `Sources/SelfTest/SelfTest.swift`（1127）、`Sources/Support/Probe.swift` | 自测模式（只在 `SELFTEST.md` 里讲） |
| `Sources/Reader/Scratch/ScratchPadNSView.swift`（1726） | 草稿纸 / 画板主视图 |
| `Sources/App/Shortcuts.swift` | 可改快捷键 |
| `Sources/App/{InkModel,TextNoteModel,HighlightModel,BookmarkModel,ImageNoteModel}.swift` | 各类笔记的模型 |
| `Sources/App/SnapshotDiff.swift` | 2026-12-05 新加的通用对账，CLEANUP 一.1 的落点 |
| `Sources/App/{OpenTrace,ProgressLog}.swift`、`Window/DiagnosticLogExport.swift` | 诊断：打开耗时、进度日志、导出排查日志 |
| `Sources/App/RefWindowModel.swift`、`Reader/Ref/RefPageStreamView.swift`、`Window/RefWindowController.swift`、`Window/Floating/RefCard.swift` | 参考窗 |
| `Sources/AI/*`（6 个） | 网页 AI（停用但保留）+ `PageSnip` 仍被 Agent 用 |
| `Sources/Store/{ImageAssets,InkPointsBlob,InkPayloadFast}.swift` | 图片文件层、笔迹二进制、JSON 快路 |
| `Sources/MCP/MCPTools+*.swift` / `MCPFacade+*.swift` | 只写了 `MCPTools*` 一个通配，可接受 |

### 4.3 建议

STRUCTURE 现在是「按功能写的长段落」，同一个文件常在三四段里出现。建议加一节「按目录的文件清单」（每个目录一张表：文件 → 一句话 → 方案文档 → 测试），
并用脚本核对「每个 `Sources/**/*.swift` 都在表里」，新增文件忘了登记就报。

---

## 5. 交叉引用

**「文件名 §N」引用**：在 `Sources/`、`docs/`（含 `records/`、`history/`）、`AGENTS.md`、`server/Sources/`、`spike/` 里共 1541 处。逐条对照各文档的 `## N.` / `### N.M` 标题：

- 全部能找到对应标题，**没有真正坏掉的**。
- 有 35 处指向的小节只存在于 `docs/records/` 里（如 `EXERCISE-PLAN.md §10.4` ×9、`§10.3` ×6、`§31.1` ×4、`§9.5` ×3、`ACP-AGENT-PLAN.md §7.1` ×2）：
  主文档里只有 `## 10.` 标题加一行指路，是 `docs/README.md` 定下的做法，能用，但读的人要多跳一次。
- `API.md §…` 8 处（`Sources/App/PaddleOCR.swift`、`LocalOCR.swift`）指的是外部仓库 `ocr-services/docs/API.md`，不归本仓库。
- 误报两处：`docs/URL-SCHEME-PLAN.md:28` 本身就在说明「§4.4 应为 §4.2」；`docs/archive/MAC-TABS-PLAN.md:440` 在归档里。

**「文件名「节名」」引用**（非编号）里坏掉的：

| 位置 | 引用 | 问题 |
|---|---|---|
| `docs/TODO.md:90`、`docs/agents/PITFALLS.md:143` | `BUILD-DETAILS.md「RaTeX」` | 没有这一节 |
| `Sources/Window/AI/AgentChatNSView.swift:820` | `AGENTS.md「约束激活顺序」` | 该条早已拆到 `PITFALLS.md` |
| `Sources/App/PageGeometry.swift:11` | `TODO.md「已知待办」` | TODO 里叫「已知欠账」/「Backlog」，旋转页那条在 Backlog「T1/T2 遗留」 |
| 4 处 | `BUILD-DETAILS.md「markdown-engine-native」` | 是第三方包一节里的一个列表项，不是标题（搜得到，问题不大） |

**引用已删的 spike 文件**（16 处）：`note-link-complete-test`（`KNOWLEDGE-LINKS-PLAN.md:77,120`、`PITFALLS.md:85`）、`latex-look` / `latex-survey` / `latex-regress` /
`latex-compat-test` / `latex-check-test` / `markdown-relayout-cost`（都在 `PITFALLS.md`）、`tabbar-look`（`NATIVE-TABS-PLAN.md:166`）、
`search-text-test`（`Sources/Search/SearchText.swift:4`，实际是 `spike/search-test.swift`）、`image-bubble-look` / `bookmark-flag-look` / `scroll-edge-demo`（文中已注明删除）。

**不存在的文档**：`INK-CORE-UNIFY-PLAN.md`（`TODO.md:260`）。

---

## 6. 建议的「需求 ↔ 验证」结构（具体、最小）

约束：方案文档文件名和 `## N.` 编号不动。所以**不重排 `REQUIREMENTS.md`，只在末尾加新编号**。

### 6.1 需求编号

- 格式：`R-<模块>-<两位序号>`，序号只增不复用，删掉的需求标「作废」不删行。
- 模块代码（和方案文档一一对应）：`LIB`（书库 / 工作区，§1.1 §8）、`NOTE`（文字注解 / 高亮 / 书签 / 图片，§1.2 §1.9 §1.10）、`INK`（笔迹）、`PAD`（平板链路，`PROTOCOL.md`）、
  `SCR`（草稿纸）、`BRD`（画板）、`WIN`（窗口 / 标签，§8.1 `NATIVE-TABS-PLAN`）、`READ`（阅读区，`PDF-VIEWER-REBUILD-PLAN`）、`MD`（Markdown 笔记）、`EX`（习题）、
  `SCH`（日程）、`WEB`（网页课件）、`TOC`（自建目录 / 回顾点）、`SRCH`（搜索）、`MCP`、`AGT`（Agent）、`SYNC`（服务器同步）、`MIR`（离线镜像）、`BAK`（回收站 / 备份）、
  `OCR`、`SCAN`（对齐 / 增强）、`SET`（设置 / 快捷键）、`DIAG`（诊断 / 自测）。
- 坑同样编号：`P-<模块>-<序号>`，写在 `PITFALLS.md` 每条开头（只加前缀，不动正文）。

### 6.2 一张总表（`REQUIREMENTS.md` 末尾新加 `## 9. 需求清单与验证`）

| ID | 需求（一句话、能判定对错） | 出处 | 验证 | 方式 | 状态 |
|---|---|---|---|---|---|
| R-LIB-03 | 同一份 PDF 再导入一次，书库不多出一本 | §1.1 | `S:store-test` · `T:import` | 自动 | ✅ |
| R-LIB-07 | 外置卷上的外部 PDF 存相对路径，换挂载点仍能打开 | §8 | （缺） | — | ❌ 无验证 |
| R-NOTE-12 | 书签按页号挂到一级目录组下，目录项相对顺序不变 | §1.9 规则 3~5 | `S:toc-merge-test` · `A:TocMergeTest` | 自动 | ✅ |
| R-WIN-01 | 同一工作区路径全 App 只有一个 `WorkspaceManager` | §8.1 | （缺，建议 `U:WorkspaceRegistryTests`） | — | ❌ |
| R-INK-05 | 收笔只补画新的一笔，结果与整页重画逐字节相同 | `SELFTEST.md` | `T:inkFullPage` | 自动 | ✅ |
| R-PAD-02 | 平板写字在 Mac 上零延迟落墨（观感） | §1.3 | `M:手工-007` | 手工 | 待测 |

- 「验证」一栏的前缀：`S:` spike 文件名、`U:` 单元测试类名（迁入后）、`T:` 自测键、`X:` 服务器 XCTest、`A:` 安卓测试类、`L:` 检查脚本规则名、`M:` 手工清单编号。
- 「方式」：自动 / 手工 / 无。手工的必须写成步骤（编号进 6.4 的清单），不许只写「待用户实测」。

### 6.3 一个清单文件 + 一条命令

- `spike/MANIFEST.tsv`：每个 spike 一行 `文件 | 分类(迁入/保留/工具/作废) | 需要(无/build-dev/服务器/平板/真数据) | 编译运行命令 | 覆盖的 R-/P- 编号`。
  现在每个文件头的命令格式不统一（有的 `swift x.swift`、有的 `cp → main.swift + swiftc`、有的 `-parse-as-library`、有的要 sed 截源码），集中到一处后脚本能读。
- `scripts/check.sh`：读 MANIFEST，按「需要」列筛（默认只跑「无」和「build-dev」），逐个编译运行，汇总「通过 / 失败 / 跳过」，任何一个失败退出码非 0。
  `scripts/selftest.sh` 已经是这种写法（`docs/SELFTEST.md`），照抄即可。
- `scripts/lint-rules.sh`：§2.4 那张表里的 grep 规则。
- `scripts/check-docs.sh`：①每个 `R-` 的验证引用都真实存在（spike 文件在、自测键在 `SelfTest.cases` 里、安卓测试类文件在）；
  ②MANIFEST 里每个「迁入 / 保留」的 spike 至少被一个 `R-` / `P-` 引用；③「文件名 §N」「文件名「节名」」引用都能解析（§5 的脚本思路）；
  ④每个 `Sources/**/*.swift` 在 STRUCTURE 的文件清单里。

### 6.4 手工清单集中

- 新文件 `docs/MANUAL-CHECKS.md`（新文件，不影响已有编号）：`M-001` 起编号，每条写「前提 / 步骤 / 期望」，标对应 `R-`。
  把现在散在 `TODO.md`（13 行「待实测」）、各方案文档「实测清单」（`ANDROID-STANDALONE-PLAN.md §11.1`、`NATIVE-TABS-PLAN.md §10.5.1`、`EXERCISE-PLAN.md §29.5 / §30.1` 等）的条目逐步登记进来，
  原处只留一行「见 MANUAL-CHECKS M-0xx」。`§11.1` 这种被按条目号引用的活清单可以保留原地，只在 MANUAL-CHECKS 里登记一条指过去。

### 6.5 去掉写死的「N 项」

文档里大量「`store-test.swift` 32 项」「21/21」「280 项」之类，已经全部过时（例如 `store-test` 文档写 32、38，静态 `check(` 已 54 处；`ink-store-test` 写 21，静态 31 处）。
改成由 `scripts/check.sh` 输出，文档里不写数。

---

# 第二部分 spike

## 7. 总表（147 项）

说明：「编的源文件」取自文件头的编译命令（`Sources/` 前缀省略）；**所有被引用的源文件都还在**（脚本逐个 `glob` 核对过，0 个缺失）。
「需要」：无 = 只要 swiftc；dev = 先编过 Debug 包（用 `build/dev` 里的引擎 `.o` / `.a` 与 Grapher framework）；其余见括号。
分类：**迁入** = 迁入单元测试；**保留** = 保持脚本形态（集成测试、向量生成器、测试数据、测试夹具）；**工具** = 手工工具（不是测试）；**作废**。

| # | 文件 | 测什么 | 怎么跑 / 需要 | 编的源文件 | 过期迹象 | 分类 |
|---|---|---|---|---|---|---|
| 1 | `acp-notify-probe.py` | 观察 Kimi / Qwen / Claude 推来的 ACP 通知 | python3；本机装对应 Agent | — | — | 工具 |
| 2 | `agent-context-test.swift` | Agent 上下文：切标题、库读写、升级、指纹、回收站 | cp→main.swift + swiftc；无 | Store/*、TrashModel、AgentContextText | **`:83-84,174` 断言版本 28，代码 29，必失败** | 迁入（先修） |
| 3 | `agent-flat-row-test.swift` | 对话条目拍平：位置、展开收起、性能 + 样张 | swiftc；dev | L、MarkdownLook、FencedBlocks、AnimBlocks、Anim/*、GrapherBlocks、AgentMarkdownView、AgentMarkdownBlocksView、AgentRowView | 抄了一份旧 `NSStackView` 版当对照 | 迁入（界面） |
| 4 | `agent-history-replay.swift` | 把 `agent_turn` 逐条喂引擎找 panic | swiftc；dev + 工作区库导出 | 引擎包 | — | 工具 |
| 5 | `agent-memory-test.swift` | 记忆与对话记录 v25 | swiftc；无 | Store/*、TrashModel、AgentMemoryText、AgentSentContext、AgentMention | **`:84-85,181` 断言 28，必失败** | 迁入（先修） |
| 6 | `agent-mention-test.swift` | `@` 提及纯逻辑 | swiftc；无 | AgentMention | — | 迁入 |
| 7 | `agent-permission-card-test.swift` | 权限卡片布局 | `swift` 直接跑；无 | 不编真代码（文件头：「同款装配的第二份实现」） | 测的是抄本，2026-09-26 后未改 | 迁入（改测真代码） |
| 8 | `agent-plan-view-test.swift` | 计划条目布局 | swiftc；无 | L、AgentPlanView | — | 迁入（界面） |
| 9 | `agent-queue-view-test.swift` | 「排队中」视图 | swiftc；无 | L、AgentQueueView | — | 迁入（界面） |
| 10 | `agent-sent-context-test.swift` | 气泡下「上下文」的认法 | swiftc；无 | AgentMention、AgentSentContext、AgentContextText | 样本手拼（真拼法在连 AppKit 的文件里） | 迁入 |
| 11 | `agent-tool-output-test.swift` | 工具输出：去 extras、行号、JSON 排版 | swiftc；dev | AgentToolText、AgentToolOutputView 等 | — | 迁入（界面） |
| 12 | `agent-transcript-test.swift` | 对话记录增量重排、分段建视图 | `swift` 直接跑；无 | 不编真代码（「同款算法的第二份实现」） | 最后改于 2026-10-10，之后 `AgentChatNSView` / `AgentTranscript` 又改了 21 次 | 迁入（改测真代码） |
| 13 | `agent-usage-test.swift` | 上下文占用、斜杠命令、剪贴板分类 | swiftc；无 | AgentUsage、AgentCommand、AgentPaste | — | 迁入 |
| 14 | `agent-user-bubble-test.swift` | 用户气泡、代码着色、`==高亮==` | swiftc；dev | AgentUserMessageView、AgentMarkdownView 等 | — | 迁入（界面） |
| 15 | `ai-adapter-test.html` | 网页 AI 发送适配器三条链路 | 浏览器打开；无 | `Resources/ai-adapters.js` | 功能已停用 | 工具 |
| 16 | `ai-thread-store-test.swift` | AI 会话绑定 note kind=1 回环 | swiftc；无 | Store/*、AIThread、AIProvider、模型若干 | 功能停用、代码保留 | 保留（低优先） |
| 17 | `android-server-e2e.sh` | 安卓 ↔ 服务器端到端 + Mac ↔ 安卓互通 | bash；**平板经 USB（adb 恰好一台）+ 本机 swift 编服务器** | Store/*、Sync/*、ServerClient、ServerSyncIO、ServerNoteSync | **`:47` 缺 `leaveApksInstalledAfterRun=true`，跑完卸载 App、清平板数据** | 保留（先修） |
| 18 | `android-server-interop.swift` | 上面脚本的 Mac 一半（seed / verify） | 由 .sh 调 | 同上 | — | 保留 |
| 19 | `anim-compare.anim` | anim 写法对照样例 | 数据（`ANIM-BLOCK-PLAN.md` 用） | — | — | 保留 |
| 20 | `anim-look.swift` | anim 示例出图（深 / 浅） | swiftc；无 | Anim/* | — | 工具 |
| 21 | `anim-test.swift` | anim 解析 / 状态 / 布局（含随机推演） | swiftc；无 | Anim/* | — | 迁入 |
| 22 | `anim-vectors.swift` | 生成 anim 跨端向量 | swiftc → 写 `anim-vectors.txt` | Anim/* | — | 保留（生成器） |
| 23 | `anim-vectors.txt` | 跨端向量 | 数据；安卓 `AnimVectorsTest` 按 `spike/anim-vectors.txt` 路径找 | — | 挪位置要同时改安卓 | 保留 |
| 24 | `appkit-reader-spike.copy.swift` | PDFView 水平 insets 坏掉的实验 | swiftc | — | `PDFView` 时代（红线①） | 作废 |
| 25 | `appkit-reader-spike.swift` | AppKit 三栏 + PDFView 骨架可行性 | swiftc | — | 同上 | 作废 |
| 26 | `atomic-commit-probe.swift` | SwiftUI `ScrollView` scrollTo 语义 | swiftc | — | SwiftUI 页图流已删 | 作废 |
| 27 | `backup-retention-test.swift` | 备份保留策略与命名 | swiftc；无 | BackupRetention | — | 迁入（服务器也编此文件） |
| 28 | `backup-snapshot-test.swift` | `VACUUM INTO` 快照 | swiftc；无 | Store/* | — | 迁入 |
| 29 | `board-store-test.swift` | 画板 v16 / v17、映射、回收站 | swiftc；无 | Store/* + 模型若干 | 断言写「≥17」「= 当前版本」，不会过期 | 迁入 |
| 30 | `canvas-margin-test.swift` | 画板模式页边 + `InkEdit` xRange | swiftc；无 | CanvasMargin、InkEdit 等 | 安卓 `CanvasMarginTest` 逐条对应 | 迁入 |
| 31 | `deep-link-test.swift` | `unireader://` 解析与生成 | swiftc；无 | DeepLink | — | 迁入 |
| 32 | `default-layer-test.swift` | v29 默认图层行 id | swiftc；无 | Store/* | — | 迁入 |
| 33 | `docres-look.py` | DocRes 样张 | 在 DocRes 目录跑 | — | 调研结论「不值得接入」 | 作废 |
| 34 | `embed-bench/` | 本机嵌入模型对比（独立 SPM） | setup.sh + run.sh；下模型 + 真索引 | 独立工程 | — | 工具 |
| 35 | `esrgan-look.swift` | Real-ESRGAN 样张 | swiftc + 模型 | — | 调研已暂停 | 作废 |
| 36 | `exercise-free-answer-test.swift` | 作答区 + `ExerciseInkRender` | swiftc；dev | Exercise、ExerciseInkRender、InkRenderCG 等 | — | 迁入（界面） |
| 37 | `exercise-note-test.swift` | 题目笔记视图 | swiftc；dev | ExerciseNoteView 等 | — | 迁入（界面） |
| 38 | `exercise-test.swift` | 习题全套（静态 448 处断言） | swiftc；无 | Store/*、Exercise | **`:50` 断言 28，必失败** | 迁入（先修） |
| 39 | `follower-step-test.swift` | `ScrollFollower` 零过冲 / 单调 / 收敛（红线 7） | **sed 从 `DocSession.swift` 截 `ScrollAnchor`** + swiftc | ScrollFollower、DocSession（截取） | 改文件结构就断 | 迁入（先把 `ScrollAnchor` 挪成独立文件） |
| 40 | `id-alias-test.swift` | 小写 id 别名 | swiftc；无 | Store/* | — | 迁入 |
| 41 | `image-mirror-test.swift` | 图片走离线镜像 | swiftc；无 | Store/* | — | 迁入 |
| 42 | `image-store-test.swift` | 图片本体、引用计数、30 天 | swiftc；无 | Store/* | — | 迁入 |
| 43 | `ink-blob-test.swift` | 笔迹点集二进制 v18 + 跨端向量 | swiftc（仓库根目录跑）；无 | Store/* + 模型若干 | 已改「≥18」 | 迁入 |
| 44 | `ink-blob-vectors.txt` | 跨端向量 | 数据；安卓 `InkPointsBlobTest` 按路径找 | — | — | 保留 |
| 45 | `ink-cross/` | Mac ↔ 安卓笔迹出图对比 + 报告 | run.sh；安卓端要 adb 设备（没有就跳过） | InkRenderCG + 模型 | 网页端已去，TODO 仍写「三端」 | 工具 |
| 46 | `ink-edit-test.swift` | `InkEdit` 纯函数 | swiftc；无 | InkEdit 等 | 安卓 `InkEditTest` 对应 | 迁入 |
| 47 | `ink-math-eval/` | 手写公式识别实测脚本 | Python venv（用户装） | — | 调研阶段 | 工具 |
| 48 | `ink-math-export.swift` | 导出每题草稿纸笔迹 | swift + 库副本 | — | — | 工具 |
| 49 | `ink-math-sheet.swift` | 拼总览图 | swift | — | — | 工具 |
| 50 | `ink-math-truth.tsv` | 实测标准答案 | 数据（`ink-math-eval` 用） | — | — | 保留 |
| 51 | `ink-payload-fast-test.swift` | JSON 快路逐位一致 + 计时 | swiftc -O（`@main`）；无 | Store/* + 模型 | — | 迁入（正确性部分；计时留工具） |
| 52 | `ink-store-test.swift` | 笔迹 note kind=2 回环 | swiftc；无 | Store/* + 模型 | 文档写 21 项，静态 31 处 | 迁入 |
| 53 | `ink-undo-test.swift` | 撤销栈 + 笔迹剪贴板 | swiftc；无 | InkUndo、InkClipboard 等 | — | 迁入 |
| 54 | `ink-window-test.swift` | 按页窗口装载 / 淘汰 | swiftc；无 | InkWindow + Store/* | — | 迁入 |
| 55 | `jump-history-test.swift` | `JumpHistory` | swiftc；无 | JumpHistory | — | 迁入 |
| 56 | `knowledge-links-test.swift` | `[[书名#page=N]]` 解析等 | swiftc；无 | KnowledgeLinks、MarkdownLink 等 | — | 迁入 |
| 57 | `legacy-scroller-probe.swift` | SwiftUI `ScrollGeometry` 常驻滚动条语义 | swiftc | — | SwiftUI 时代 | 作废 |
| 58 | `live-ink-box-test.swift` | 正在写那笔外框 vs 整层逐像素一致 | **sed 截 `ReaderLayers.swift`** + swiftc；无 | InkRenderCG、Probe、模型 | `CLEANUP-NOTES.md` 四.1 已点名 | 迁入（先拆 `ReaderLayers`） |
| 59 | `markdown-engine-look.swift` | 引擎三种用法样张 | swiftc；dev | 引擎包、Anim/* 等 | — | 工具 |
| 60 | `markdown-link-test.swift` | 笔记扫描 / 树 / 解析 / md_doc | swiftc；无 | MarkdownLink、NoteTree 等 | — | 迁入 |
| 61 | `markdown-outline-test.swift` | `MarkdownOutline` | 复制成 main.swift 编；无 | MarkdownOutline | 文件头没写完整命令 | 迁入 |
| 62 | `markdown-properties-test.swift` | `MarkdownProperties` | 同上 | MarkdownProperties | **被测代码已无人调用**（12-02 删属性栏后 `Sources/` 里 0 处引用） | 作废（`MarkdownProperties.swift` 一起进清理） |
| 63 | `mcp-markdown-text-test.swift` | MCP 读 / 局部改 | swiftc；无 | MCPMarkdownText | — | 迁入 |
| 64 | `mcp-protocol-test.swift` | MCP HTTP、页码、JSON-RPC | swiftc -parse-as-library -DSPIKE；无 | MCPModels/HTTP/Catalog/Protocol | — | 迁入 |
| 65 | `mcp-quote-locator-test.swift` | 引文定位 | swiftc；无 | PageText、OCRTextSelect、MCPQuoteLocator | — | 迁入 |
| 66 | `mcp-schema-audit.py` | 对运行中 App 调只读工具、按 outputSchema 校验 | python3；**App + MCP 服务开着** | — | — | 工具（建议改成单元测试，见 §2.4） |
| 67 | `mcp-server-test.swift` | 真监听器 + HTTP + 口令（回环） | swiftc -parse-as-library；无（占本机端口） | MCPServer、NetInfo、Keychain 等 | — | 迁入（集成） |
| 68 | `mirror-align-test.swift` | 镜像的扫描页对齐通道 | swiftc；无 | Store/* | — | 迁入 |
| 69 | `mirror-apply-test.swift` | 镜像应用合并 | swiftc；无 | Store/* | 日期写死已修（`336e98f`） | 迁入 |
| 70 | `mirror-autopush-test.swift` | 源→副本自动推送门槛 | swiftc；无 | Store/* | — | 迁入 |
| 71 | `mirror-build-test.swift` | 建镜像 | swiftc；无 | Store/* | — | 迁入 |
| 72 | `mirror-checkout-vector.json` | 镜像 checkout 向量 | 数据（安卓 `MirrorStore.kt` 用） | — | — | 保留 |
| 73 | `mirror-diff-test.swift` | 三方合并判定表逐格 | swiftc；无 | Store/* | — | 迁入 |
| 74 | `mirror-fp-test.swift` | 行指纹 + 写向量 | swiftc；无 | MirrorFingerprint | — | 迁入（保留写向量） |
| 75 | `mirror-fp-vectors.txt` | 跨端向量 | 数据 | — | — | 保留 |
| 76 | `mirror-multi-test.swift` | 多镜像轮流同步 | swiftc；无 | Store/* | — | 迁入 |
| 77 | `native-tabs-menu-probe.swift` | 系统给标签补哪些菜单项 | `swift`；切前台约 1 秒 | — | — | 工具（PITFALLS 引用） |
| 78 | `native-tabs-probe.swift` | 系统标签事件次序 | `swift`；切前台约 2 秒 | — | — | 工具 |
| 79 | `nav-history-test.swift` | 返回 / 前进历史 | swiftc；无 | NavHistory | — | 迁入 |
| 80 | `night-invert-test.swift` | 夜间反色字节级 | swiftc；无 | PageBitmap | — | 迁入 |
| 81 | `note-markdown-test.swift` | `NoteMarkdown` 折算 + `naturalWidth` | swiftc；无 | NoteMarkdown | 气泡正文已改走引擎，折算那部分可能已不在显示路径上；`naturalWidth` 仍被 `NoteBubbleMetrics` 用 | 迁入（核对后删无用部分） |
| 82 | `note-reading-background-test.swift` | 笔记阅读背景逐像素 | swiftc；dev | MarkdownLook | — | 迁入（界面） |
| 83 | `note-type-test.swift` | `NoteType` + meta | swiftc；无 | NoteTypeModel 等 | — | 迁入 |
| 84 | `ocr-char-select-test.swift` | `OCRTextSelect` | swiftc；无 | PageText、OCRTextSelect | 安卓 `TextSelectTest` 对应 | 迁入 |
| 85 | `ocr-local-test.swift` | 本机 OCR 服务接入（异步 job） | 先起 `ocr-stub-server.py`；真服务可选，连不上的组跳过 | PaddleOCR、LocalOCR、OCRBackend 等 | — | 保留（集成） |
| 86 | `ocr-parse-test.swift` | `PaddleOCR.parse` 字段契约 | swiftc + jsonl；无 | PaddleOCR 等 | — | 迁入 |
| 87 | `ocr-store-test.swift` | `ocr_page` 表 | swiftc；无 | Store/* | 已改用 `LibraryStore.schemaVersion`，不会过期 | 迁入 |
| 88 | `ocr-stub-server.py` | 假 OCR 服务 | python3 | — | — | 保留（夹具） |
| 89 | `ocr-watermark-real.swift` | 真库跑水印判定 | swiftc；**用户工作区（命令里写死 `/Volumes/SSD/…`）** | OCR、OCRWatermark、PageText | — | 工具 |
| 90 | `ocr-watermark-test.swift` | 水印纯函数 | swiftc；无 | OCRWatermark、PageText | — | 迁入 |
| 91 | `ocr-wordbox-vector.jsonl` | 云端真实响应样本 | 数据 | — | — | 保留 |
| 92 | `page-buckets-cost.swift` | 逐页分桶成本 | swiftc（-Onone / -O） | 模型若干 | 起因是 SwiftUI 时代每帧分桶 | 工具 |
| 93 | `page-disk-cache-test.swift` | 磁盘页图缓存纪律 | swiftc -O [pdf]；无 | PageBitmap、PageRenderEngine、ScanAlign、PageDiskCache、PageRenderer | 末尾自带 `PadLog` 桩 | 迁入 |
| 94 | `page-layout-test.swift` | `PageLayout` | swiftc；无 | PageLayout、PageBitmap、ScanAlign | — | 迁入 |
| 95 | `page-snip-test.swift` | 框选截图几何 | swiftc；无 | PageSnip | — | 迁入 |
| 96 | `pairing-fp-test.swift` | 配对码指纹向量 | swiftc；无 | Pairing | 安卓 `MacDiscoveryTest` 对应 | 迁入 |
| 97 | `pen-test.html` | 平板浏览器触控笔能力 | 平板浏览器打开 | — | 网页采集页已删；`REQUIREMENTS.md §2` 仍引用 | 作废 |
| 98 | `quick-open-match-test.swift` | ⌘P 匹配与分组 | swiftc；无 | QuickOpenMatch | — | 迁入 |
| 99 | `reader-zoom-probe.swift` | SwiftUI 阅读区缩放层级 | `swift` | — | SwiftUI 时代 | 作废 |
| 100 | `render-rotation-test.swift` | PDFPage 旋转渲染变换 | swiftc | 只编自身 | 一次性探针 | 迁入（改成旋转页回归；对应 TODO Backlog「旋转页没用真实旋转 PDF 验证」） |
| 101 | `scan-align-real.swift` | 真 PDF 对齐 + 对比图 | swiftc -O + pdf | ScanAlign、ScanAlignRunner、PageBitmap | — | 工具 |
| 102 | `scan-align-test.swift` | 对齐纯逻辑 | swiftc -O；无 | ScanAlign | 安卓 `ScanAlignTest` 对应 | 迁入 |
| 103 | `scan-enhance-look.swift` | 增强样张 + 贴片一致 | swiftc + pdf | PageBitmap、ScanEnhance、ScanAlign | — | 工具（「贴片一致」那项可迁入） |
| 104 | `schedule-test.swift` | 日程 v26 | swiftc；无 | Store/*、TrashModel、ScheduleText | **`:106-107,252` 断言 28，必失败** | 迁入（先修） |
| 105 | `scratch-store-test.swift` | 草稿纸 v8 / v9 + 画布几何 + 底图几何 | swiftc；无 | Store/* + 模型若干 | — | 迁入 |
| 106 | `scratch-tiles-test.swift` | 分块位图 vs 整层逐像素 | swiftc -O；无 | ScratchInkTiles、ScratchCanvasNSLayers、InkRenderCG 等 | — | 迁入（图层） |
| 107 | `scroll-api-probe.swift` | SwiftUI 滚动 API typecheck | swiftc -typecheck | — | SwiftUI 时代 | 作废 |
| 108 | `scroll-follow-interp-sim.swift` | 跟随算法三种对比模拟 | `swift` | — | 结论已落地，真代码由 `follower-step-test` 守 | 作废 |
| 109 | `scroll-follow-sim.swift` | 复现 `PDFKitView.Coordinator` 跟随 | `swift` | — | PDFKit 时代 | 作废 |
| 110 | `scroll-x-probe.swift` | SwiftUI 双轴 scrollTo | swiftc | — | SwiftUI 时代 | 作废 |
| 111 | `search-results-card-test.swift` | 搜索结果浮窗装配 | swiftc（`CFFIXED_USER_HOME` 隔离）；无 | FloatingCardView、SearchResultsCard、ReaderPaneWidgets 等 | `DocSession` / `TextMatch` / `TOCEntry` 用替身 | 迁入（界面） |
| 112 | `search-test.swift` | 全工作区搜索 | swiftc -O；无 | Search/*、SQLite | — | 迁入 |
| 113 | `semantic-eval.swift` | 语义搜索质量 | `swift` + 真索引 | — | — | 工具 |
| 114 | `server-client-test.sh` | 起临时服务器（18790）+ 编跑客户端测试 | bash；**本机 swift 编服务器**；REMOTE 模式 **ssh 到 NAS** | — | — | 保留 |
| 115 | `server-client-test.swift` | App 侧客户端对真服务器 12 组 | 由 .sh 编 | Store/*、Sync/*、ServerClient、ServerSyncIO、ServerNoteSync、ServerVectorSync、ServerExport | — | 保留 |
| 116 | `sidebar-order-test.swift` | 侧栏排序纯逻辑 | swiftc；无 | SidebarOrder、NoteTree 等 | — | 迁入 |
| 117 | `store-concurrency-test.swift` | 一条连接多线程 | swiftc；无 | Store/* | — | 迁入 |
| 118 | `store-test.swift` | `LibraryStore` DAO | swiftc；无 | Store/* | `AGENTS.md:19` 写 32 项、REQUIREMENTS 写 32 / 38，静态 54 处 | 迁入 |
| 119 | `swiftui-api-probe.swift` | SwiftUI API typecheck | swiftc -typecheck | — | SwiftUI 时代 | 作废 |
| 120 | `swiftui-glass-spike.swift` | SwiftUI 页图流玻璃可行性 | swiftc | — | SwiftUI 时代 | 作废 |
| 121 | `sync-delete-guard-test.swift` | 「删得太多先问」 | swiftc；无 | Store/*、Sync/*、BackupRetention | — | 迁入 |
| 122 | `sync-wire-test.swift` | 同步线格式向量 | swiftc [--write]；无 | MirrorFingerprint、SyncWire、SyncVecWire | 向量里的 `schemaVersion: 22` 是固定样本，正常 | 迁入（保留写向量） |
| 123 | `sync-wire-vectors.txt` | 跨端向量 | 数据；安卓 `SyncWireTest` 按路径找 | — | — | 保留 |
| 124 | `tabbar-always-probe.swift` | 「始终显示标签栏」系统行为 | swiftc（Mac） | — | — | 工具 |
| 125 | `text-search-test.swift` | ⌘F 全文搜索 | swiftc；无 | PageText、OCRWatermark、OCRTextSelect、TextSearch | `TextMatch` / `LibraryStore` / `PageGeometry` 用替身 | 迁入 |
| 126 | `toc-merge-test.swift` | 书签并入目录 | swiftc；无 | TOCMerge | 安卓 `TocMergeTest` 逐条对应 | 迁入 |
| 127 | `toc-review-test.swift` | 自建目录 / 回顾点 | swiftc；无 | Store/*、CustomTOC、ReviewMark | `TOCEntry` 用替身 | 迁入 |
| 128 | `trash-test.swift` | 回收站回环 | swiftc；无 | Store/*、TrashModel | — | 迁入 |
| 129 | `udp-client-test.js` | UDP 端到端（丢包 / 乱序 / NACK） | node（自动编 harness）；无 | LANServer、WireCodec、UDPReorder、UDPTransport | — | 保留 |
| 130 | `udp-harness-stubs.swift` | 上面的桩 | — | — | — | 保留 |
| 131 | `udp-harness.swift` | 上面的 Mac 侧 | — | — | — | 保留 |
| 132 | `udp-pad-sim.py` | 局域网 UDP 平板模拟器（tkinter） | 另一台电脑 + 开着的 App | — | 文件头写「等价未来的安卓模式2」，模式2 早已上线 | 作废 |
| 133 | `udp-pad-sim.swift` | 同上 Swift 版 | 同上 | — | 同上 | 作废 |
| 134 | `udp-reorder-test.swift` | UDP 重排 | swiftc；无 | UDPReorder | — | 迁入 |
| 135 | `volume-scope-test.swift` | 卷判定 | swiftc；无 | VolumeScope | — | 迁入 |
| 136 | `web-doc-test.swift` | 网页课件 | swiftc；无 | Store/*、TrashModel、WebBridgeScript | — | 迁入 |
| 137 | `web-ink-vectors.swift` | 生成网页阅读器向量 | swiftc → `web-ink-vectors.txt` | PenPreset、ScanAlign | — | 保留（生成器） |
| 138 | `web-ink-vectors.txt` | 向量 | 数据（`server/web/test/inkmath.test` 读） | — | — | 保留 |
| 139 | `web-scroll-test.swift` | `WKWebView` 记住滚动 | swiftc；无 | WebBridgeScript | — | 迁入（界面） |
| 140 | `window-colorspace-probe.swift` | 窗口色彩空间 × 页图内存 | swiftc -O | PageBitmap | 用 SwiftUI `ScrollView` 复刻阅读区（已不是这结构） | 作废（红线⑤改用检查脚本守） |
| 141 | `wire-codec-test.swift` | 线格式字节稳定 + 导出向量 | swiftc；无 | WireCodec | — | 迁入（保留写向量） |
| 142 | `wire-cross-test.js` | JS ↔ Swift 字节一致 | node；无 | `wire.js` | — | 保留 |
| 143 | `wire-vectors-swift.txt` | 向量 | 数据 | — | — | 保留 |
| 144 | `wire.js` | JS 编解码器（只给 node 测试） | — | — | — | 保留 |
| 145 | `workspace-open-profile.swift` | 打开工作区逐段计时 | swiftc -O + 库副本 | Store/* + 模型 | 复刻 `DocTabModel.load` 的步骤，会和真代码走偏 | 工具 |
| 146 | `workspace-stats-test.swift` | `StatsStore` + outputSchema 逐键校验 | swiftc；无 | Store/*、MCPModels、MCPStats | — | 迁入 |
| 147 | `workspaces-welcome-look.swift` | 启动页样张 | swiftc；无 | WorkspacesWelcomeView | — | 工具 |

## 8. 分类汇总与过期迹象

| 分类 | 数 | 文件 |
|---|---|---|
| 迁入单元测试 | 84 | 上表标「迁入」的。其中 **约 30 个只依赖 Store / Foundation**（store、backup-snapshot、default-layer、id-alias、image-store、image-mirror、mirror-*×7、ocr-store、store-concurrency、trash、sync-delete-guard、sync-wire、exercise、schedule、agent-context、agent-memory、web-doc、workspace-stats、toc-review、backup-retention、deep-link、nav-history、jump-history、quick-open-match、agent-mention…）；**约 14 个是离屏界面 / 图层测试**（agent-flat-row、agent-tool-output、agent-user-bubble、agent-plan-view、agent-queue-view、exercise-free-answer、exercise-note、note-reading-background、search-results-card、scratch-tiles、live-ink-box、web-scroll、agent-transcript、agent-permission-card），其中 6 个依赖 `build/dev` 产物 |
| 保留 | 24 | 集成：`server-client-test.*`、`android-server-*`、`udp-client-test.js` + harness 两个、`wire-cross-test.js` + `wire.js`、`ocr-local-test`；生成器：`anim-vectors.swift`、`web-ink-vectors.swift`；数据 / 夹具：9 个 `.txt` / `.json` / `.jsonl` / `.tsv` / `.anim` + `ocr-stub-server.py`；`ai-thread-store-test`（功能停用） |
| 手工工具 | 21 | 样张（anim-look、markdown-engine-look、scan-enhance-look、workspaces-welcome-look）、真数据剖析（ocr-watermark-real、scan-align-real、semantic-eval、workspace-open-profile、page-buckets-cost、agent-history-replay）、系统行为探针（native-tabs-probe、native-tabs-menu-probe、tabbar-always-probe、acp-notify-probe.py）、调研（embed-bench、ink-math-eval、ink-math-export、ink-math-sheet）、跨端出图对比（ink-cross）、需开着 App 的（mcp-schema-audit.py、ai-adapter-test.html） |
| 作废 | 18 | SwiftUI / PDFView 时代探针 12 个（appkit-reader-spike 及 .copy、atomic-commit-probe、legacy-scroller-probe、scroll-x-probe、scroll-api-probe、swiftui-api-probe、swiftui-glass-spike、reader-zoom-probe、window-colorspace-probe、scroll-follow-sim、scroll-follow-interp-sim）；调研已结束 2 个（esrgan-look、docres-look.py）；被测对象已不存在 / 已有正式实现 4 个（markdown-properties-test、pen-test.html、udp-pad-sim.py、udp-pad-sim.swift） |

**过期迹象一览**

- 写死 schema 28、今天必失败：`exercise-test`、`agent-context-test`、`agent-memory-test`、`schedule-test`（行号见上表）。
- 靠 `sed` 从源文件截代码编译（改文件结构就断）：`follower-step-test`（截 `DocSession.swift` 的 `ScrollAnchor`）、`live-ink-box-test`（截 `ReaderLayers.swift`）。
- 测的是「第二份实现」而不是真代码：`agent-transcript-test`、`agent-permission-card-test`。
- 用替身顶 App 类型（真类型改了替身不会报错）：`text-search-test`、`search-results-card-test`、`toc-review-test`、`page-disk-cache-test`（`PadLog`）、`mcp-server-test`（`MCPTools+Markdown` 的两段说明）。
- 被测代码已无人调用：`markdown-properties-test`（`MarkdownProperties`）。
- 文件头命令格式五花八门：`swift x.swift`、`cp → /tmp/main.swift + swiftc`、`cp → build/spike/main.swift`、`-parse-as-library`、`@main` 不许改名、要在仓库根目录跑（读向量文件）……
  `AGENTS.md:19` 写「验证走 `swift spike/<name>.swift`」，对多文件编译的绝大多数 spike 并不成立。
- 方法名层面的核对：对每个 spike 里「项目类型.成员」与「store.方法(」做了与 `Sources/`（含 `server/Sources/`）的比对，**没有发现调用已删除方法的**（这只是浅层核对，最终以编译为准）。

## 9. 需要设备或服务器的脚本

| 脚本 | 需要 | 注意 |
|---|---|---|
| `spike/server-client-test.sh` | 本机 `swift build` 编服务器（自起 127.0.0.1:18790，临时目录）；`REMOTE=` 模式要 ssh 到 NAS + `server/scripts/build-linux.sh` 交叉编译 | 不碰现有数据 |
| `spike/android-server-e2e.sh` | **平板经 USB、`adb devices` 恰好一台**；`adb reverse`；本机编服务器（18791）；跑安卓插桩测试 `ServerSyncE2ETest` | **`:47` 缺 `leaveApksInstalledAfterRun=true`，会卸载 App、清平板数据**；接的是 iQOO 主力机时更不能跑 |
| `spike/ink-cross/run.sh` | 安卓端要 adb 设备（没有就只跑 Mac 端）；插桩测试 `InkCrossProbeTest` | 已带 `leaveApksInstalledAfterRun=true`（`:80-82`） |
| `spike/udp-client-test.js` | node（<22 自动带 `--experimental-websocket`）+ swiftc | 只用本机回环 |
| `spike/ocr-local-test.swift` | 先起 `spike/ocr-stub-server.py 8790`；真服务（`ocr-services`）可选 | 连不上的组自动跳过 |
| `spike/mcp-schema-audit.py` | 开着的 UniReader + MCP 服务（默认 8773），最好打开一篇文档 | 只调只读工具 |
| `spike/udp-pad-sim.py` / `.swift` | 另一台电脑 + 开着的 App + 配对 token | 建议作废 |
| `spike/embed-bench/run.sh` | Mac，用户的 SearchIndex、下载模型 | `#!/opt/homebrew/bin/bash` |
| `spike/ink-math-eval/setup-paddle.sh` | 联网装 Python 包（交给用户） | — |

## 10. 迁移建议（按投入从小到大）

1. **先修 4 个过期断言**（改成 `>= 28` 或 `== LibraryStore.schemaVersion`，同 `ocr-store-test` 的写法），并给 `android-server-e2e.sh:47` 补上 `leaveApksInstalledAfterRun=true`。
2. **加 `spike/MANIFEST.tsv` + `scripts/check.sh`**（§6.3），一条命令在 Mac 上跑完全部「迁入 + 保留（不需设备）」的 spike，先把现在的通过率摸清。
3. **Store / Sync 层的约 30 个 spike 迁进服务器包的测试目标**：`server/Package.swift` 已经把 `Sources/Store`、`Sources/Sync` 经符号链接编进 `UniServerCore` 并有 `UniServerCoreTests`
   （`server/Tests/` 现有 70 个 XCTest）。纯 Foundation 的 App 文件（`TrashModel`、`Exercise`、`ScheduleText`、`Agent*Text`、`WebBridgeScript`、`MCPStats`……）照 `BackupRetention.swift` 的先例加符号链接即可。
   好处：Linux 上也能跑，能进现有的 GitHub Actions（`.github/workflows/server-release.yml` 目前只在打 tag 时跑测试，建议加一个每次推送都跑的工作流）。
   注意：`import CoreGraphics` 的文件（`CustomTOC`、`ReviewMark`、`TextNoteModel` 等）在 Linux 上要 `#if canImport(CoreGraphics)`；改 `Sources/Store/` 本来就要求两边都验（`AGENTS.md`）。
4. **其余依赖 AppKit 的逻辑测试与离屏界面测试**进 `project.yml` 里新加的 Xcode 单元测试目标（`UniReaderTests`，宿主为 App，产物照规矩落 `build/dev`），
   这样 6 个依赖 `build/dev` 引擎产物的 spike 不用再手写 `-I $D … MarkdownEngineNative.o libmdcore.a` 那一长串。
5. **跨端向量文件别随手挪**：安卓 `AnimVectorsTest`、`InkPointsBlobTest`、`SyncWireTest` 按 `spike/<名>.txt` 路径往上找文件；`server/web/test/inkmath.test` 读 `web-ink-vectors.txt`。
   迁移时要么原地不动，要么挪到固定目录（如 `Tests/Vectors/`）并同时改安卓与网页测试。
6. **作废的 18 个直接删**（git 历史可找回），同时改掉引用它们的文档行（`REQUIREMENTS.md §2` 引 `pen-test.html`，`PITFALLS.md` 引探针结论的地方改成「见 git 历史某提交」）。
