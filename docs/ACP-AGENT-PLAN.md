# Agent 面板（ACP）方案

> 2026-09-18 用户拍板并当日落地第一批。一句话：**Agent 不自己做**——用 ACP（Agent Client Protocol）
> 把本机的 Agent（首批只接 Kimi）当子进程拉起来，App 只做 Agent 界面；Agent 读写阅读器的能力
> 全部走已有的 MCP 服务（`MCP-PLAN.md`），不另开接口。

## 现状摘要（2026-12-01 对照代码核对，2026-12-10 再核对一次）

**是什么**：App 做 ACP（Agent Client Protocol）客户端，把本机的 Agent 当子进程拉起来，只负责对话界面；Agent 读写阅读器的能力全走 MCP 服务（`MCP-PLAN.md`），不另开接口（文首、§3.3）。网页版「咨询 AI」（`archive/AI-PLAN.md`）2026-12-06 已整块删掉，日常用的就是这个面板。

**形态与入口**
- **只住在 Inspector 的「Agent」页**（2026-09-19 起，`APPKIT-REWRITE-PLAN.md §9.2`）。独立窗口 `AgentWindowController`、内置并排面板 `AgentInlineLayer`、气泡、窗口吸附都已删；§3 的结构图与 §5 的 A4 等写它们的地方是历史（§0）。入口：「AI」菜单 › Agent Panel，快捷键默认 ⌘⇧K（`ShortcutAction.agentPanel`）；总开关 `agentEnabled`。
- 界面代码在 `Sources/Window/AI/`：`AgentChatsView`（多段对话外壳，顶上 `NSSegmentedControl` 标签条）、`AgentChatNSView`（一段对话：记录 + 输入区 + 上下文占用）、`AgentRowView` / `AgentUserMessageView` / `StaticMarkdownView`（`Sources/Markdown/`，包着引擎包的只读视图 `MarkdownStaticView`，一条回复一个）、`AgentToolOutputView`（工具调用展开，§20；里面的可选中文字是 `AgentMarkdownBlocksView.swift` 里仅剩的 `AgentSelectableTextView`——§19 的按段显示 2026-12-02 已随旧引擎去掉，文件名还没改）、`AgentPlanView`、`AgentQueueView`（消息排队，§10）、`AgentMentionPopup`（`@` 选文件，§8）、`AgentImageViewer`；两个管理窗 `Window/Sheets/AgentContextsSheet.swift`、`AgentMemoriesSheet.swift`（§12、§21）。
- 逻辑在 `Sources/Agent/`：`AgentConfig`（启动命令 + 预设 Kimi `kimi acp` / Qwen Code `qwen --acp` / Claude Code `claude-agent-acp` / Antigravity `agy acp`，设置项 `agentCommand` 等）、`AgentConnection`（一个「工作目录 + 启动配置」一个进程，按 sessionId 分发通知）、`AgentChat`（一段对话）、`AgentTranscript`（把 `session/update` 碎片拼成条目，回放时剔隐藏块）、`AgentPanelModel`（App 级：进程池、对话表、`maxParallel = 6`、预加载 `agentPreloadAtLaunch`）、`AgentSentContext`、`AgentContextText` / `AgentMemoryText`（隐藏块文本）、`AgentMention`、`AgentCommand`（`/` 命令与压缩）、`AgentUsage`、`AgentPaste`、`AgentToolText`。

**协议与进程**
- SDK = 自家 fork `Unireader/swift-acp`，`project.yml` 钉 `exactVersion: 0.1.0-unireader.2`，只取 `ACP` + `ACPModel`（§2）。不声明 `fs` / `terminal` 客户端能力；不做 `ACPRegistry`、不做 MCP-over-ACP（§6）。
- 已接的 Agent：Kimi（A1 起，§4）、Qwen Code、Claude Code 适配器（§4.0、§4.0.1；D2「不引入 Node」改为 App 不带 Node、用户自装适配器可选接）、Antigravity（`agy acp`，§4.0.2）。Qwen / Claude / Antigravity 在真 App 里的端到端实测登记在 `MANUAL-CHECKS.md` M-039。
- 工作目录 = 工作区 `.unrd` 包所在目录（D3）。设置里换 Agent 要点「新对话」才生效（§4.1）。
- 对话原文不存 Agent 侧以外的地方，唯一例外见下面数据（D4 已被 §12、§21、§22 逐步扩充）。
- 启动 MCP 时带 `x-unireader-agent` 请求头；「跟随 Agent」关着时，内置 Agent 调的**导航级**工具一律不动界面、回一句 `AgentFollow.declined`（§3.4）：`goto`、`open_document`、`open_markdown`、`open_board`、`open_exercises`、`open_schedule`、`open_web_page`、`open_workspace`（统一拦在 `MCPCatalog` 的分发处，`tier == .navigate`）；`open_document` 带 `path` 的导入照做、只是不显示，`create_markdown` / `create_web_page` 的 `open` 只建不开。MCP 服务没开不自动开（§3.3）。
- 🔴 Kimi 严格按 `outputSchema` 校验 `structuredContent`：给 MCP 工具加返回字段，schema 必须同步加；自测 `mcpReadSchemas` 把全部只读工具真调一遍逐键校验（§4；2026-12-10 起取代要开着 App 的 `spike/mcp-schema-audit.py`）。

**发给 Agent 的内容（契约，§3.2）**：用户的话放第一块、`<unireader-context>` 隐藏块放后面（Kimi 拿第一块起标题）；上下文只带身份，变了才带；正文要 Agent 自己调 MCP 读。其后追加的隐藏块：图片来源（§5 A2）、引用与选中文字（§11、§14、§15）、当前练习题（§16）、工作区记忆（§21，每段会话第一句）、交接摘要（§12）。回放时按标签对剔除（§17），气泡下一行显示「上下文」（§18，`AgentSentContext`）。

**数据（工作区库，Mac + 安卓 + 服务器同步；安卓没有 Agent 面板，只建表）**
- `agent_context`（schema v23）：换 Agent 接着聊的交接摘要；MCP `list_agent_contexts` / `read_agent_context` / `save_agent_context`（§12）。
- `agent_memory`（v25）：工作区记忆，新对话自动带上；MCP `list_memories` / `save_memory` / `delete_memory`（§21）。
- `agent_turn`（v25）：对话记录，一轮一行、只追加、进搜索（来源 `conv:<id>`）；MCP `list_conversations` / `read_conversation`（§22）。
- 当前库 schema 版本 29（`LibraryStore.schemaVersion` = `LibrarySchema.version`，在 `Packages/UniReaderKit` 的 `UniStore` 里）。三张表的同步指纹见 `MirrorFp.specs`。

**功能清单（各自哪一节）**：Markdown 正文渲染（§7、§19）、`@` 选文件（§8）、上下文占用 / 压缩 / 粘贴图片（§9）、消息排队（§10）、侧栏「在 Agent 中引用」（§11）、多 Agent 并行（§13，最多 6 段，后台对话没有视图）、`/` 命令候选（§14）、引用习题与 Agent 看得到 / 打得开练习题（§15、§16）、工具调用展开（§20）、输入框点哪都能输入（§23）、标签右键重命名 / 关闭（§24，名字只在内存里）、阅读区文字笔记右键「在 Agent 中引用」（§25）。

**文档结构**：§0–§6 与 §12、§13、§21、§22（设计、拍板、数据契约）留在本文件；§7–§11、§14–§20、§23、§24 是按日期追加的功能实现记录，已挪到 [records/ACP-AGENT-PLAN.md](records/ACP-AGENT-PLAN.md)，本文件里只留各节标题和指向。

### 核对发现（待用户确认）
- §3「结构」里列的 `Sources/Views/AgentChatView.swift`、`AgentInlineLayer.swift`、`Sources/Window/AgentWindowController.swift` 在代码里都已不存在（已更正，见 §3 中部的更正说明）。
- §13 末尾「工具标题过长拖慢 Inspector」是推测、未经采样证实，原文已写明，TODO 里是否还挂着没核。
- §9.1 等处写的 `AgentChatNSView.swift` 的 `AgentUsageView` 位置未逐项核对（文件在 `Sources/Window/AI/`）。

## 0. 与「咨询 AI」的关系

| | 咨询 AI（已有） | Agent（本方案） |
|---|---|---|
| 是什么 | 网页版 AI 问答（`Sources/AI/`，WKWebView） | 本机 Agent（`kimi acp`）的原生对话界面 |
| 代码 | `AIPanelModel` / `AIInlineLayer` / `AIPanelWindowController` | `Sources/Agent/` + `AgentChatView` / `AgentInlineLayer` / `AgentWindowController` |
| 形态 | 内置 / 独立窗口 | 内置 / 独立窗口（**各管各的**，两块可同时开）。🔴 **2026-09-19 起改为只住在 Inspector 的「Agent」页**（内置面板与独立窗口都已删，网页 AI 停用），见 `APPKIT-REWRITE-PLAN.md §9.2`；本文件下面讲形态 / 窗口的段落是历史记录 |
| 快捷键 | ⌘⇧A | ⌘⇧K（「AI」菜单 › Agent 面板，可在设置里改） |
| 存数据 | 会话链接落库（`AIThread`） | 对话本身不存（历史由 Agent 自己保存，见 §3）；用户点「保存上下文」时 Agent 写的交接摘要存进工作区库（§12） |

用户原话：「现有 AI 只能使用网页进行问答，这部分保留作为咨询 AI 模块」「我们不自己做，使用 ACP 来实现」。

## 1. 拍板记录（2026-09-18）

| # | 决定 | 理由 / 原话 |
|---|---|---|
| D1 | 客户端 SDK = 自家 fork **`Unireader/swift-acp`**（上游 `wiedymi/swift-acp`，为 macOS 应用 Aizen 而写） | 有真实使用场景；fork 了有问题自己改。Rust 官方 SDK 走 FFI 桥接被否（构建链、回调跨 FFI 都重） |
| D2 | **不引入 Node 进程** | 用户：「我是不太希望加个 nodejs 进程的」。Claude 官方适配器要 Node → **首批只做 Kimi，Claude 先不管** |
| D3 | Agent 工作目录 = **工作区 `.unrd` 包所在的目录**（包的上一级），不是包本身 | 用户定 |
| D4 | 会话**不落库** | 用户：「我们不保存具体数据」。Kimi 支持按工作目录列历史（`session/list`）+ 回放（`session/load`），App 连索引都不用存。**2026-11-02 补充**：用户要「换 Agent 接着聊」，对话仍不存，只存用户点「保存上下文」时 Agent 写的那份摘要（§12） |
| D5 | Agent 调 `goto` / `open_document` 时阅读区**默认跟着跳**，面板里有「跟随 Agent」开关 | 用户同意 |
| D6 | 界面 = **独立的 Agent 面板**，同时支持内置与独立窗口两种形态，不并进咨询面板 | 用户选「独立 Agent 窗口」并注明「同时支持内联和独立 Window 两个模式」。咨询面板的工具栏全是网页专用的 |

## 2. fork 维护（`Unireader/swift-acp`）

- 已做：去掉上游的 6 个 reference submodule（SwiftPM 解析依赖时会递归拉下来），改成 `reference/README.md`
  列链接 + 上游当时钉的 commit；tag **`v0.1.0-unireader.1`**（= 上游 `9498537` + 这一处改动）。
- `project.yml` 用 `exactVersion` 钉死（现 `0.1.0-unireader.2`）。只取 `ACP` + `ACPModel` 两个产品；
  `ACPRegistry`（带「安装 Agent」功能，违背不代装依赖的规矩）和 `ACPHTTP` 不用。
- 改 fork：在 fork 里改、`swift test` 过、打 `v0.1.0-unireader.N` 新 tag，再改 `project.yml` 的版本号。
- **`v0.1.0-unireader.2`**（2026-12-11，提交 `5ba1fde`，已推送，`project.yml` 钉它）：收消息的切分抽成 `JSONMessageFramer`，
  接着上次扫到的位置往下扫，不再每条复制整个缓冲区、从头数括号（Kimi 一边写工具参数一边整份重推，导长题时收消息跟不上；`TODO.md`「性能欠账」）。
  测试 `JSONMessageFramerTests`（含拿旧算法对照随机数据流）。
  协议以官方 Rust SDK 为准（链接在 fork 的 `reference/README.md`）。
- SDK 已处理好的两件事：GUI App 的 PATH 问题（`ShellEnvironment` 读登录 shell 的环境）、子进程单独成组（`setpgid`）。

## 3. 结构

```
Sources/Agent/
  AgentConfig.swift       启动命令（设置 › Agent：命令 + 参数，默认 kimi / acp）+ 按登录 shell 的 PATH 解析绝对路径
  AgentConnection.swift   一个工作目录一个 Agent 进程；握手、通知按 sessionId 分发、权限请求转给对话、⌘Q 同步杀进程组
  AgentChat.swift         一段对话（宿主 × 工作目录一份）：新建 / 回放 / 发消息 / 取消 / 模式 / 配置 / 权限；上下文块
  AgentTranscript.swift   纯函数：把 session/update 碎片拼成条目（正文 / 思考 / 工具 / 计划）；回放时剔除上下文块
  AgentPanelModel.swift   App 级：形态、各窗口展开状态、进程池、对话表、阅读窗口登记、「跟随 Agent」
Sources/Views/AgentChatView.swift      共用内容：对话记录 + 权限卡片（GroupBox）+ 输入框；内置形态多一条标题行（按钮用 ControlGroup）
Sources/Views/AgentInlineLayer.swift   内置形态：`.panel` 与阅读区并排（ReaderPane.readerColumn 的 HStack），`.bubble` 浮在阅读区右下角
Sources/Window/AgentWindowController.swift  独立窗口（全 App 一扇，跟最近那扇 key 阅读窗口的工作区走）；
                                       操作在 NSToolbar 上：[历史 · 新对话] [选项] [置顶]，标题 = 会话标题，副标题 = 工作区
```

界面规矩（用户 2026-09-18「UI 都要优化符合 macOS 设计」）：独立窗口的操作一律放窗口工具栏（NSToolbar，紧凑样式），
不在内容里另画标题行；内置形态挂不了窗口工具栏，用系统 `ControlGroup`；输入框 / 按钮 / 空状态 / 分组框全用系统控件。

输入区（用户 2026-09-18 参考其他 Agent 客户端定）：一个圆角框，上面多行输入（`TextEditor`，默认约三行、随内容长高、
上限后框内滚动；**回车发送、⇧/⌥回车换行、输入法组字时回车放行给输入法**），下面一行左「模式」（审批方式，Kimi 三档按 id
本地化：每次询问 / 只做计划 / 自动批准）、右「模型」（Agent 给的全部配置项）+ 发送 / 停止。**模式与模型只在这里**，
顶部只留面板本身的设置（跟随 Agent / 吸附 / 形态）。附件按钮（A2）将来放在这一行最左边。

（2026-12-01 核对更正：上面结构图里 `Sources/Views/AgentChatView.swift`、`AgentInlineLayer.swift`、`Sources/Window/AgentWindowController.swift` 已不存在，界面现在在 `Sources/Window/AI/`（`AgentChatsView` / `AgentChatNSView` 等），只住在 Inspector 的 Agent 页；`Sources/Agent/` 下的逻辑文件另有 `AgentCommand` / `AgentUsage` / `AgentPaste` / `AgentMention` / `AgentSentContext` / `AgentContextText` / `AgentMemoryText` / `AgentToolText`。）

接入点：`ReaderWindowController.windowDidBecomeKey` → `noteKeyReader`；`shutdown()` → `readerClosed`；
`AppDelegate.applicationShouldTerminate` → `teardownAll()`（同步 SIGTERM 进程组，不留孤儿进程）；
「AI」菜单 › Agent 面板（`ShortcutAction.agentPanel`，默认 ⌘⇧K）；设置 › Agent 页加了「Agent 面板」分组。

### 3.1 生命周期

- 进程**懒启动**：面板第一次出现且有工作区时拉起、握手、建会话（建会话才拿得到模式 / 模型列表）。
  **例外：设置 › Agent ›「启动时在后台加载」**（2026-10-07 用户：「启动 app 自动加载 agent（后台），这样不用点开才加载了」，
  默认关）：开着时阅读窗口一有工作区（启动时打开 / 换工作区 / 开关刚打开）就替它建好对话
  （`ReaderWindowController.observeAgentPreload` → `AgentPanelModel.preloadChat`），Inspector 的 Agent 页之后拿到同一份对话，
  视图进窗口时的 `start()` 见已有会话就不再建。关掉开关不收已建好的对话（与打开过 Agent 页一样，关窗 / 退出才结束）。
  启动时 MCP 服务先于第一扇窗口开（`applicationDidFinishLaunching` 里的顺序），所以预加载的会话也带得上 unireader 工具。
- 同一工作目录下的对话（浮窗 + 各窗口内置面板）**共用一个进程**，各自是 Agent 里的一个 session。
- 最后一段对话走了（关窗 / 换会话 / 关浮窗）就关进程（`releaseIdleConnections`）。
- 进程意外退出：SDK 结束通知流 → 对话里显示「Agent 进程已退出」，点「重试 / 新对话」重开一个。
- 启动失败（找不到命令）：这份连接作废、从池子摘掉（`terminate` 后通知流已结束，不能复用）。

### 3.2 发给 Agent 的上下文块（契约）

每次发消息时现取「用户在看什么」，**和上次发过的不一样才带**，用标签对包起来：

```
<unireader-context>
…UniReader 的 Agent 面板；用用户的语言回答
Workspace: 名字. 库在工作目录里的「名字.unrd」包内——不要直接读写包里的文件，库里的东西一律走 unireader MCP 工具
Current document: "标题" (document_id …), page N of M, reader tab session_id …, window_id …
</unireader-context>
```

活动标签是习题（练习页）时（2026-11-12，§16），那一行改为 Current tab: Exercises：哪一组、练习还是列表、第几题、`exercise_id`、题型 / 题号 / 页码 / 书名、
答没答（列表里选了几道），并说明「这道题」指它、全文用 `get_current_view`、看原题用 `render_exercise`、带用户去别的题用 `open_exercises`。
活动标签是 Markdown 笔记时，Current document 那行改为 Current Markdown note，并带笔记标题、note_ref、
来源、相对路径、标签 session_id、window_id 与 unireader:// 链接。上下文只带身份，不把整篇正文塞进每条消息；
Agent 要读时调用 get_current_view，拿编辑器里的实时正文与 revision（包括还没走完 0.8 秒自动保存的改动）；
修改时调用 update_markdown，把原 revision 与完整新正文一起交回。revision 不一致就拒绝，避免覆盖用户刚输入的内容。
（2026-09-24 起上下文里改为指引 read_markdown 读取、edit_markdown 局部修改，update_markdown 只用于整篇重写，见 `MCP-PLAN.md §19`。）
Agent 仍不得绕过 MCP 直接修改文件。

**两种笔记**（2026-10-05 用户：「需要 Agent 区分文字笔记和 Markdown 笔记，文字笔记是右键添加或者选中文字的那个
Add Note Here」）：上下文块最后多一行（`AgentReaderContext.noteKinds`），说清**文字笔记**（批注 / 文字笔记 =
钉在 PDF 页面某处，右键「在此添加批注」或选中文字后添加；工具 add_note / list_annotations / delete_annotations）
与 **Markdown 笔记**（独立的 .md 文件、在自己的标签页里打开；工具 *_markdown）。用户只说「笔记」没讲哪种时
**按当前标签页猜**（用户定）：PDF 标签 = 这篇文档上的文字笔记，Markdown 笔记标签 = Markdown 笔记（多半就是这篇），
都没开 = 问用户。MCP 的 `instructions` 与 add_note / list_annotations / list_markdown_notes 三个工具说明里
也写了同样的区分（外部 Agent 也受益）；上下文块里再写一遍，是因为不是每个 Agent 都读 `instructions`。

- 🔴 **用户的话放第一块、上下文块放后面**：Kimi 拿第一块文字给会话起标题（spike 实测），反过来历史列表里
  每条都叫「<unireader-context>」。
- 回放历史时 `AgentTranscript.stripHidden` 按标签对把它从「用户说的话」里剔掉（Kimi 自己注入的
  `<system-reminder>` 同样剔）。
- 🔴 `.unrd` 包就在工作目录里，Agent 自带的文件工具理论上够得着库里的 SQLite。两道防线：上下文块里的明文要求 +
  权限请求如实展示给用户批。**不声明** `fs` / `terminal` 客户端能力（我们不是编辑器）。

### 3.3 MCP 交给 Agent

`session/new` / `session/load` 时带上：`{type: http, url: http://127.0.0.1:<端口>/mcp, headers: [x-unireader-agent: 1, Authorization（设了口令才带）]}`。
MCP 服务没开 → 不带，面板顶部提示「开启并重新连接」（**不自动开**：监听方式可能是所有接口，开服务是用户的决定）。

### 3.4 「跟随 Agent」

请求头 `x-unireader-agent` → `MCPCallContext.fromInAppAgent`。开关关着时 `goto` / `open_document` 不动阅读区，
回 Agent 一句「用户关了跟随，没有跳转」（`AgentFollow.declined`）；`open_document` 带 `path` 的导入照做（那是写入不是导航）。
现状：范围已扩到全部导航级工具（另有 `open_markdown` / `open_board` / `open_exercises` / `open_schedule` / `open_web_page` / `open_workspace`），由 `MCPCatalog` 分发时按 `tier == .navigate` 统一拦；自己处理的（`handlesFollow`）只有 `open_document`；`create_markdown` / `create_web_page` 带 `open` 时只建不开。
这个头只用来**收紧**，不授予任何权限，伪造了也占不到便宜。外部 Agent（终端里的 Claude Code 等）不带这个头，行为不变。

## 4. Kimi 实测事实（2026-09-18，`kimi` 2.0.0，spike 在会话临时目录，未入库）

- 握手：`loadSession: true`、`mcpCapabilities.http: true`、`promptCapabilities.image: true`、`embeddedContext: true`；
  `sessionCapabilities` 有 list / resume / close / delete / fork。
- 模式三档：Default（每次手动批准）/ Plan（只读，不执行工具）/ Auto（安全操作自动批准）。模型走 `configOptions`（select）。
- 未登录：`authMethods` 给出 `kimi login` 的终端登录方式；App 只提示用户去终端跑，不代跑。
- 空会话（一句没说）也会出现在 `session/list` 里、没有标题 → 历史列表按「有标题」过滤；当前会话一句没说时「新对话」直接复用。
- 每次调工具前后会发内容为空的 `agent_thought_chunk` → 空片段不建条目。
- 调 unireader 的 MCP 工具时没有发权限请求（读类工具）。
- 🔴 **Kimi 的 MCP 客户端严格按 `outputSchema` 校验 `structuredContent`**（我们的 schema 全是 `additionalProperties: false`），
  返回里多一个 schema 没声明的键，整个调用就判失败（`-32602 … must NOT have additional properties`）。Claude Code 不校验，
  所以 MCP 批 2 起漏的两处一直没暴露：`get_current_view.file_missing`、`list_annotations.ai_threads[].created_at`（2026-09-18 已补进 schema）。
  **以后给 MCP 工具加返回字段，schema 必须同步加。** 只读工具由自测 `mcpReadSchemas` 自动比对（`bash scripts/selftest.sh --only mcpReadSchemas`；原 `spike/mcp-schema-audit.py` 已删）
  （`tools/list` 取 schema → 逐个调用只读工具 → 递归检查多余键 / 缺 required / 类型；写入 / 导航类只列出来提醒人工比对）。

## 4.0 Qwen Code 支持（2026-10-13，`qwen` 0.25.1，`qwen --acp`）

协议层与 Kimi 一致，客户端没改：握手 `loadSession` / `list` / `resume`、`mcpCapabilities.http`、图片 / 嵌入上下文都支持；
`session/new` 同时给 `modes` 与 `configOptions`（mode + model）；`session/list` 带标题；流式有 `agent_thought_chunk` / `usage_update`。
- 模式五档：`plan` / `default` / `auto-edit` / `auto` / `yolo`（默认进来是 `auto`）。`default`/`plan`/`auto` 复用 Kimi 的本地化文案，
  `auto-edit`、`yolo` 在 `AgentMenus.modeInfo` 里新增。
- 认证：`authMethods` 只给 `openai`（环境变量 `OPENAI_API_KEY`，终端式）；用户先在终端跑一次 `qwen` 配好。
- 设置页 › Agent 加了「Agent」预设选择（Kimi → `kimi acp` / Qwen Code → `qwen --acp` / 自定义），选预设 = 同时写命令与参数。
- 未实测：权限卡片（`default` 模式下的工具批准）、MCP 工具调用、会话回放——待用户实测。清单已登记在 `MANUAL-CHECKS.md` M-039。

## 4.0.1 Claude Code 支持（2026-10-13，`claude-agent-acp`，npm 包 `@agentclientprotocol/claude-agent-acp`）

用户自己 `npm i -g` 装好（它是 Node 程序，D2 的「不引入 Node」改为：App 不带 Node、用户自装的适配器可选接）。
实测握手：`loadSession` / `list` / `resume` / `fork` / `close` / `delete`，`mcpCapabilities.http`，图片 + 嵌入上下文；`authMethods` 为空（读 Claude Code 自己的登录）。
`session/new` 给 `modes` + `configOptions`；`session/list` 带标题；发话 / 流式 / `usage_update` 都正常。
- 模式六档：`auto`（默认）/ `default` / `acceptEdits` / `plan` / `dontAsk` / `bypassPermissions`；`acceptEdits`、`bypassPermissions` 复用 Qwen 那两条文案，`dontAsk` 新增。
- 设置页预设多一项「Claude Code」= 命令 `claude-agent-acp`、参数留空（按登录 shell 的 PATH 找，nvm 装的也找得到）。
- 未实测：权限卡片、MCP 工具调用、会话回放——待用户实测。清单已登记在 `MANUAL-CHECKS.md` M-039。

## 4.0.2 Antigravity 支持（2026-12-28，`agy` 1.6.4，`agy acp`）

实测握手：`loadSession` / `list` / `resume` / `fork` / `close`，`mcpCapabilities.http`，图片 / 音频 / 嵌入上下文；`authMethods` 为 Google 账号 / Gemini API key / Enterprise（用户自行在终端跑 `agy login`）。
`session/new` 同时给 `modes` 与 `configOptions`（`model`、`thought_level`、`mode`）；`session/list` 带标题与时间；`session/load` 按块回放用户文字与 `<unireader-context>`；流式带 `available_commands_update` / `session_info_update` / `usage_update`。
- 模式四档：`default`（默认）/ `accept-edits` / `auto` / `plan`；`accept-edits` 在 `AgentMenus.modeInfo` 里复用「Approve Edits」文案。左侧已有模式菜单时，右侧配置菜单不再重复列出 `mode`（只留模型与思考强度），且 `config_option_update` 带 `mode` 时同步 `currentMode`。
- 工具输出：`agy acp` 把工具结果只放在 `tool_call_update.rawOutput`（不填 `content`）；`AgentTranscript` 在 `content` 为空时兜底读 `rawOutput` 并经 `AgentToolText.clean` 排版。
- MCP：探针实测 `agy` 先试探新版 `server/discover`（收到 400 后自动回退 `initialize` 2025-11-25）、带 `x-unireader-agent: 1`，权限请求用字符串 JSON-RPC `id`（`swift-acp` 原生支持），`tools/list` 与 `tools/call` 均正常。
- 设置页预设新增「Antigravity」= 命令 `agy`、参数 `acp`。真 App 端到端实测登记在 `MANUAL-CHECKS.md` M-039。
- 代理设置（`agentProxies`，2026-12-28）：设置页 › Agent 新增「代理」框，按 Agent 分别保存（键 = `Preset.rawValue` 或 `"custom"`；留空 = 沿用登录 shell 环境；填地址如 `http://127.0.0.1:1087` 或 `127.0.0.1:1087` 时自动给该 Agent 子进程注入 `HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY` 及小写版本，并把 `127.0.0.1,localhost,::1` 并入 `NO_PROXY` / `no_proxy` 避免本地 MCP 走代理）。`AgentConfig.Launch` 与进程池键均含 `proxy`，修改后点「新对话」生效，并行对话「＋」各自取对应 Agent 的代理。

## 4.1 踩过的坑

- **「新对话」把马上要用的进程关了**（2026-09-18 用户实测：报「The file couldn't be saved」，接着「Agent 进程已退出」）：
  换会话时先摘下旧会话，那一刻进程上一段对话都没有，若在这里「关空闲进程」，紧接着的新会话就往已关的管道里写。
  现在只在宿主真的消失时（`AgentChat.teardown`）关空闲进程；`AgentConnection.terminate()` 一开头就置 `isDead`，
  手上还攥着旧引用的对话下次会重开一份。
- **设置里换了 Agent，面板底部的模式 / 模型菜单不变、要重启 App**（2026-10-13 用户报）：进程池按工作目录一个，命令只在
  第一次启动时读；「新对话」照样在旧进程上建会话（设置页写着「修改对新对话生效」，其实没生效）。另外新 Agent 不给模式 / 配置时，
  `applyModes` / `applyConfigs` 遇 nil 直接返回，旧的那套一直挂着。用户定：**点「新对话」才换**，正在聊的不打断。
  现在 `AgentConnection` 建时记下 `AgentConfig.Launch`（命令 + 参数）并按它启动，池子的键 = 工作目录 + 启动配置；
  `newChat` 发现连着的进程和设置对不上 → 清掉模式 / 模型 / 历史、换新进程建会话，建完 `releaseIdleConnections` 关掉没人用的旧进程；
  新会话没报模式 / 配置就清空菜单。面板上的 Agent 名字（标题、空页、占位、「正在启动」、⌥ 拖菜单）一律取这段对话连着的那个（`AgentChat.agentName`）。

## 5. 分批

| 批 | 内容 | 状态 |
|---|---|---|
| A1 | 进程管理 + ACP 客户端 + 文字对话 + 工具卡片 + 权限卡片 + 自动交 MCP + 两种形态 + 历史列表 / 回放 + 模式 / 配置 + 跟随开关 + 设置页 | ✅ 2026-09-18 |
| A2 | 附带页面截图（复用 `PageSnip`，Kimi 支持图片）、选中文字作为引用发给 Agent | 截图部分 2026-09-19 已写（待编译 + 用户实测）：⌥ 拖松手在指针处弹系统菜单选「Agent / 网页 AI」（本窗口没开工作区时不问，直接给网页 AI）；发给 Agent = 图片挂在输入框上方（可移除），和下一句话一起发，块顺序「用户文字 → 图片 → 隐藏块（图片来源：文档 / 页 / 归一化区域）→ 上下文块」；握手声明不收图时不发并提示；回放时图片挂回用户消息。选中文字待做 |
| A3 | 块级 Markdown（标题 / 列表 / 代码块 / 表格 / 公式）：回复与思考过程都改用笔记那套 Markdown 引擎只读渲染（`StaticMarkdownView`，见 §7） | ✅ 2026-09-20（待用户实测；清单已登记在 `MANUAL-CHECKS.md` M-039） |
| A4 | 独立窗口吸附到阅读窗口旁、同高、跟着移动：`AIPanelDock` 泛化成两份实例（`shared` 咨询 / `agent`），两扇都吸附时 Agent 排在咨询右边；选项菜单里「吸附到阅读窗口」，默认开 | ✅ 2026-09-18 |
| — | 两块内置面板改为与阅读区**并排**（阅读区 \| Agent \| 咨询），展开时把 PDF 往左推，不再盖在上面；气泡仍浮在阅读区右下角（`InlinePanelPart`）；展开不做动画（逐帧重排阅读区会卡） | ✅ 2026-09-18 |
| — | 其他 Agent（Claude 等）：只要改设置里的命令即可接；Claude 要 Node 适配器，用户暂不考虑 | 暂缓 |

## 6. 刻意没做

- **不做 `ACPRegistry` 的「发现并安装 Agent」**：违背不代装依赖的规矩。
- **不存会话数据**（D4）：只存用户点「保存上下文」时的那份摘要（§12），不存对话原文、不存历史索引。
- **不自动开 MCP 服务**（§3.3）。
- **不做 MCP-over-ACP**（SDK 支持的实验性能力：MCP 直接走 ACP 通道、不要 HTTP 端口）：现在的 HTTP 方案够用，Kimi 是否支持也没核实。

## 7. 正文的 Markdown 渲染（2026-09-20，A3）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §7](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。
> 小节：§7.1 用户消息气泡 + 两种高亮（2026-10-05） · §7.2 长对话分段建视图（2026-10-07）


## 8. 输入框 `@` 选文件（2026-09-24）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §8](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 9. 上下文占用 / 压缩上下文 / 粘贴图片（2026-10-26）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §9](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。
> 小节：§9.1 上下文占用（`Agent/AgentUsage.swift` + `AgentChatNSView.swift` 的 `AgentUsageView`） · §9.2 斜杠命令与压缩（`Agent/AgentCommand.swift`） · §9.3 ⌘V 粘贴图片（`Agent/AgentPaste.swift` + `ComposerTextView.paste`） · §9.4 计划条目叠到别的条目上（2026-10-27 用户截图）


## 10. 消息排队（2026-10-27）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §10](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 11. 侧栏「复制名称」「在 Agent 中引用」（2026-10-31）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §11](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 12. Agent 上下文：换 Agent 接着聊（2026-11-02，schema v23）

用户原话：「agent 上下文可以记录下来，在任何 agent 都可以复用」。问过后用户选的三条：
① 是「**换 Agent 接着聊**」（不是每次都自动带上的长期备忘）；② 存的是**当前 Agent 写的摘要**（不是对话原文）；
③ 存在**工作区库里新建的一张表**（随离线副本 / 服务器同步，要升表结构，Mac + 安卓 + 服务器一起改）。

起因：每家 Agent 的历史只存在它自己那里（`session/load` 只能回放同一家的），Kimi 里聊到一半换成 Claude Code 就接不上。

### 12.1 数据（`agent_context`，v23）

```
id TEXT PRIMARY KEY, title, summary（Markdown，不含标题行）, agent（写摘要的 Agent 名）,
session_id（那段对话在原 Agent 里的 id，只对同一家有意义）, created_at, updated_at
```

- 工作区级，不挂文档、没有子表。安卓 `Schema.kt` 逐字相同（安卓没有 Agent 面板，只建表、随同步带着走）。
- 同步：进 `MirrorFp.specs`（`exercise_attempt` 之后、`meta` 之前，7 列全 TEXT，按 `updated_at` 取新）；跨端向量 `spike/mirror-fp-vectors.txt` #34。
  服务器经符号链接编同一份 Store / Sync，不用另改；⚠️ 但**旧版服务器不认这张表**：推上去它答「一致」、客户端照样记下基线，
  之后这几份不会再推（同侧栏顺序键那条，`SIDEBAR-DRAG-PLAN.md §2`）。服务器换新版之后，在那之前存的上下文要改一下（改个字再改回）才会传上去。
- 删除先归档（红线⑪）：回收站新种类 `agentContexts`（manifest 计数键 `agentContext`），快照里只有 `agent_context` 一张表，放回 = OR REPLACE。安卓回收站认这个种类。

### 12.2 界面（Agent 页标题行多一个「上下文」按钮，`tray.full`）

菜单三段：
- **保存这段对话为上下文**：这段对话里说过话、眼下空闲时可点。发一句可见的请求（「请把这段对话写成交接摘要…」）+ 隐藏块里的写法要求
  （`AgentContextText.saveInstruction`：用户的语言、Markdown、**第一行 `# 标题`**、目标 / 做了什么 / 关键事实（书名 + document_id、note_ref、页码、题目 id）/
  现状 / 待办 / 用户的要求；不调工具；只回摘要）。这一轮**正常答完**就把它的回复（思考过程不算）按第一个标题行切成标题与正文存下（`AgentContextText.parse`：
  标题行前面的客套话丢掉；没有标题行 = 第一行当标题、整段当正文；正文空就不存），对话里加一条提示「已保存为上下文「…」」。
  停止 / 出错 / 换会话 = 不存。
- **随下一句话带上**：已存的上下文（最近改过的在前，最多 30 条，副标题 = Agent · 日期）。点一下 = 挂到输入框上方（「随下一句话带上的上下文」那块，
  和排队那块同一个视图，只有「移除」），再点一下取下。随下一句话放进隐藏上下文块（`AgentContextText.handoff`：说明这是之前对话的交接摘要 + 标题 / context_id /
  谁写的 / 日期 + 摘要原文），对话里加一条提示「已带上上下文「…」」；回放时随隐藏块一起剔掉。斜杠命令不带，留着跟下一句话走（同图片说明）。
- **管理上下文…**：一个表单窗（`Window/Sheets/AgentContextsSheet`）：列表（标题 / Agent / 更新时间，可多选）+ 下面编辑选中那份的标题与摘要原文（等宽字体，不渲染）
  +「删除…」（进回收站）/「保存修改」/「带到这段对话」/「完成」（Esc）。换选中、点「完成」、点「带到这段对话」前，改过的先存下（不弹窗问）。

典型用法：Kimi 里聊到一半 → 「保存这段对话为上下文」→ 设置里换成 Claude Code → 「新对话」→ 「上下文」菜单点那一份 → 说一句「接着做」。

### 12.3 MCP（批 5，任何 Agent 都能用，包括终端里的外部 Agent）

| 工具 | 级别 | 作用 |
|---|---|---|
| `list_agent_contexts` | read | 列出工作区里存的上下文（id / 标题 / Agent / 时间 / 摘要字数） |
| `read_agent_context` | read | 读一份的全文（id 可给前 8 位） |
| `save_agent_context` | write | 存一份（`agent` = 调用方 `clientInfo` 的名字）；给 `id` = 改已有那份。说明里写明**只在用户要求时存** |

`MCPGuidance.server`（原 `MCPServer.instructions`） 与面板上下文块（`AgentReaderContext.contexts`）各加一句：用户说「接着上次的」就用前两个找、读。

### 12.4 代码落点

| 层 | 文件 |
|---|---|
| 存储 | `Store/LibraryStore.swift`（v23 DDL、DAO）、`Store/LibraryModels.swift`（`LibAgentContext`）、`Store/MirrorFingerprint.swift`、`Store/TrashStore.swift` |
| 执行层 | `App/WorkspaceManager+AgentContext.swift`（存 / 改 / 删先归档、工作区事件 `.agentContextsChanged`）、`App/WorkspaceManager+Trash.swift`、`App/TrashModel.swift` |
| Agent | `Agent/AgentContextText.swift`（纯 Foundation：写法要求 / 切标题 / 带过去的那一块）、`Agent/AgentChat.swift`（`saveContext` / `handoffs`）、`Agent/AgentPanelModel.swift` |
| 界面 | `Window/AI/AgentChatNSView.swift`（标题行按钮 + `AgentMenus.contexts` + 输入框上方那块）、`Window/AI/AgentQueueView.swift`（可换标题、可不要「编辑」）、`Window/Sheets/AgentContextsSheet.swift`、`Window/Sheets/TrashSheet.swift` |
| MCP | `MCP/MCPTools+AgentContext.swift`（工具 + 执行）、`MCP/MCPTools.swift`、`MCP/MCPServer.swift` |
| 安卓 | `local/store/Schema.kt`（v23）、`MirrorFp.kt`（含 `needsMigrate`）、`MirrorReport.kt`、`TrashStore.kt` / `Trash.kt` / `TrashSheet.kt`、`MirrorFpTest` |

### 12.5 验证（2026-11-02）

- `Packages/UniReaderKit/Tests/UniCoreTests/AgentContextTests.swift`（新）49 项全过：切标题与正文（标题行 / 客套话 / 二级标题 / 没有标题行 / `#标签` / 空）、标题规整、带过去的那一块、
  库的读写（排序、覆盖写不动 created_at）、指纹规格与列序、回收站归档 → 删 → 放回（逐字段相同、重复放回幂等）、manifest 键名与老条目、v22 库升级补表。
- `Tests/UniReaderTests/AgentQueueViewTests.swift` 19 项（新加 4 项：只有「移除」的那一种）；`TrashTests` 71、`LibraryStoreSpikeTests` 54、`MirrorFpTests` 66 全过；
  `MirrorApplyTests` 55 过 1 不过（TODO 里那条老的）。
- 服务器 `swift test` 全过、Linux 交叉编译通过、`spike/server-client-test.sh` 47 项全过。安卓 `assembleDebug` + JVM 单测 181 项全过。
- Mac Debug 编译通过、改动的文件没有新警告。
- 🔴 没在真 App 里跑过：保存（Agent 真写出来的摘要能不能切对）、带上、管理窗口、MCP 三个工具（返回结构由自测 `mcpReadSchemas` 校验）都由用户实测。

### 12.6 实测清单（用户）

  78. Agent 页标题行多了「上下文」按钮；一句没说时「保存这段对话为上下文」是灰的。
  79. 和 Kimi 聊几句 → 「保存这段对话为上下文」：对话里多一句请求、Kimi 写出带 `# 标题` 的摘要，答完出现「已保存为上下文「…」」。
  80. 设置里换成 Claude Code（或 Qwen）→「新对话」→「上下文」菜单里看到刚才那份（副标题 Kimi · 日期）→ 点它：输入框上方出现「随下一句话带上的上下文」；
      说「接着做」→ 对话里出现「已带上上下文「…」」，Claude Code 知道之前做到哪了。再点一次菜单里那份（打勾的）= 取下。
  81. 「管理上下文…」：列表、改标题 / 摘要后点「保存修改」或直接换选中 / 点「完成」都存下；「带到这段对话」= 挂到输入框；「删除…」后在回收站里能放回。
  82. 存的时候按停止：不存，提示「上下文没有保存」。
  83. 终端里的外部 Agent（经 MCP）：「列出 UniReader 里存的上下文」「读第一份」能做到；「把我们这次的对话存成上下文」→ 管理窗口里出现，Agent 列是它的名字。
  84. 连服务器的工作区：NAS 上的服务器换成新版之后，另一台设备同步后能看到这些上下文（旧版服务器不传，见 §12.1）。

## 13. 多 Agent 并行（2026-11-02）

用户要求：「多 Agent 并行」。做法：**一扇阅读窗口里同时开几段对话**，每段各连一个 Agent（可以不是同一个），后台的照常收回复、等批准。

- 模型（`AgentPanelModel`）：`chats[窗口] = [AgentChat]`，`activeChatID[窗口]` 是眼前这段；最多 `maxParallel = 6` 段。
  `chat(for:cwd:)` 仍返回**眼前这段**（框选截图 / `@` 引用 / 习题批改的投递都落在它上），`chats(for:cwd:)` 给全部，
  `addChat(in:cwd:launch:)` / `selectChat` / `closeChat`（最后一段不关）。换工作目录 = 整批结束重建。`chatListRevision` 通知界面。
- 进程：不变——一个「工作目录 + 启动配置」一个进程，同进程里每段对话是一个 ACP session（`AgentConnection.chats` 本来就按 sessionId 分发）。
  所以两段都用 Kimi 只有一个 `kimi acp` 进程；选 Qwen / Claude 就多一个进程。
- `AgentChat.pinnedLaunch`：并行对话新建时选的 Agent，钉死；点它的「新对话」不会被设置里的新选择换走。第一段（`nil`）保持原来的「跟设置、点新对话才换」。
- 界面：Inspector「Agent」页外壳换成 `AgentChatsView`——顶上一条 `NSSegmentedControl`（一段一格，格上小图标：回答中 / 等你批准 / 出错）+「＋」（弹 Agent 列表：Kimi / Qwen / Claude + 设置里自填的）+「✕」（关眼前这段）；
  下面是眼前这段的 `AgentChatNSView`。后台的对话**没有视图**，切回来才重建（长对话分段建视图的老办法照旧）。
- 没做：不同段之间互相传话；每段单独的 MCP 口令；窗口之间共享并行对话（每扇窗口各管各的）。
- 同日顺手：工具调用的标题只留第一行 160 字、工具输出入库前截到 8000 字（`AgentTranscript.clampTitle`）——
  怀疑有的 Agent 把调用参数拼进标题，`import_exercises` 一次几十道题时单行标签每次量宽都排整段文字，拖动 Inspector 时主线程被占满。**这是推测，未经采样证实**，见 TODO。

## 14. 输入 `/` 弹命令候选 + 选中文字作为引用（2026-11-10）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §14](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 15. 引用某一道题（2026-11-12）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §15](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 16. Agent 看得到、打得开练习页上的题（2026-11-12）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §16](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 17. 回放旧对话：用户消息后面拼着一串路径（2026-11-12）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §17](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 18. 气泡下面一行「上下文」：这条消息带了什么（2026-11-12）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §18](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 19. 正文按段显示（2026-11-12）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §19](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。
> 现状：按段显示 2026-12-02 已随旧引擎去掉，Agent 正文现在一条回复一个 `StaticMarkdownView`（引擎包的只读视图 `MarkdownStaticView`）。
> 那一节的实测清单第 153~156 条针对的是已换掉的按段显示（分段视图、各段自己的右键菜单、宽表格 / 长代码行单独横滚），不再按原文验；对现在的只读视图要验什么另看 `MANUAL-CHECKS.md` M-039。


## 20. 工具调用展开后的显示（2026-11-13）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §20](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 21. 工作区记忆：Agent 能写入、能取出（2026-11-13，schema v25）

用户：「工作区 memory 支持提供给 agent 使用，agent 可以写入记忆，也可以取出记忆」。问过后用户选：**存工作区库新表、随同步**；
**新对话自动带上 + 工具按需查**。

- **数据**（`agent_memory`，v25）：`id, content（一两句话，Markdown，最多 2000 字）, agent（谁记的；用户在管理窗里自己加的 = 空）, created_at, updated_at`。
  工作区级。进 `MirrorFp.specs`（`agent_context` 之后、`meta` 之前，按 `updated_at` 取新；跨端向量 #36）；安卓 `Schema.kt` 逐字相同，只建表、随同步。
  删除先进回收站（新种类 `agentMemories`，计数键 `agentMemory`，安卓认得）。
- **带给 Agent**：每段会话的**第一句话**随隐藏上下文块带上（`AgentMemoryText.block`）：最近改过的在前，总长超过 6000 字只带一部分并说明一共几条、
  去 `list_memories` 看全部；再附一段「怎么记、怎么查」的说明（没有记忆也带，Agent 得知道能记）。排在交接摘要前面（认交接摘要时会吃掉后面整块）。
  气泡下面那行「上下文」显示「工作区记忆（N 条）」（`AgentSentContext.Marker.memory`，一条都没带就不显示）。MCP 的 `instructions` 里也写了同一段说明，给外部 Agent。
- **MCP**（批 7，`MCPTools+Memory.swift`）：`list_memories`（可带 query 按词筛）、`save_memory`（新记一条；带 id = 改写）、`delete_memory`（`.delete`，先进回收站）；
  `search` 多了 `memory` 一种（可走语义搜索）。
- **界面**：Agent 页「上下文」菜单末尾「管理记忆…」（副标题写着几条），`Window/Sheets/AgentMemoriesSheet.swift`：看 / 改正文、新建一条、删除（先进回收站）。
- 测试：`Packages/UniReaderKit/Tests/UniCoreTests/AgentMemoryTests.swift` 54 项（带进去的那一块、气泡下面认得出、库的读写、对话概况、镜像指纹、回收站、manifest、老库升级）；
  `MirrorFpTests` 71 项（向量 38 条）；`AgentContextTests` 49、`ExerciseTests` 354、`LibraryStoreSpikeTests` 54、`TrashTests` 71；服务器 `swift test` 57、
  Linux 交叉编译、`server-client-test.sh` 95；安卓 JVM 单测 228（插桩测试要接平板跑，见 TODO）。
- 实测清单（用户）：
  167. 和 Agent 聊几句自己的偏好 / 在学什么：它会用 `save_memory` 记下；「上下文」›「管理记忆…」里看得到、能改、能删（删了在回收站能放回）。
  168. 新开一段对话（同一个或换一个 Agent）：第一句话气泡下面有「工作区记忆（N 条）」，Agent 知道之前记下的事。
  169. 另一台电脑同步之后，记忆也在。

## 22. 对话记录：自动存下、能搜（2026-11-13，schema v25）

用户：「对话自动向量化为历史记忆」。问过后用户选：**存工作区库、随同步**。

- **数据**（`agent_turn`，v25）：**一轮一行**——用户看得见的那句话（不含隐藏上下文块）+ Agent 这一轮的回复正文（不含工具输出、思考过程）；
  `conversation_id` = 那个 Agent 的会话 id（同一段对话几轮共用，回放后接着聊也接得上）。**只追加不改**（同步时按 `updated_at` = `created_at` 取新），
  进 `MirrorFp.specs`（跨端向量 #37）。没有删除入口（以后要删得先归档，红线⑪）。
- **什么时候记**：Agent 面板一轮**正常答完**（`stopReason == endTurn`，`AgentChat.recordTurn`）；斜杠命令、「保存上下文」那一轮、停止 / 出错的不记。
- **搜索**：每段对话是搜索索引的**一个来源**（`conv:<id>`，指纹 = 轮数 + 最后一轮的时间）——多了一轮只重建这一段，开了语义搜索也只给这一段算向量
  （整个工作区一个来源的话，每轮都要把全部历史重新切块、重算向量）。`search` 多了 `conversation` 一种，命中给 `conversation_id` 和 `turn`。
- **MCP**：`list_conversations`（最近的在前：第一句话、Agent、轮数、时间）、`read_conversation`（按轮分页，`offset` = `search` 给的 `turn`）。
- 实测清单（用户）：
  170. 聊几轮之后，新对话里问「上次我们聊到哪了 / 之前说过 XX 吗」：Agent 用 `search`（conversation）或 `list_conversations` 找得到，`read_conversation` 读得出。
  171. 开了语义搜索时，换个说法也能搜到以前的对话。

## 23. 输入框点哪都能输入（2026-11-13）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §23](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 24. 标签右键菜单：重命名 / 关闭（2026-11-14）

> 本节全文已挪到 [records/ACP-AGENT-PLAN.md §24](records/ACP-AGENT-PLAN.md)；现状见文首「现状摘要」。


## 25. 阅读区文字笔记右键「在 Agent 中引用」（2026-12-03）

用户：「pdf 文字笔记 右键补上 在agent 中引用」。

- **入口**：图钉右键（`ReaderView.linkMenu(note:)`）和展开的气泡卡片右键（`NoteBubbleNSView.menu(for:)`），都排在「复制链接」后面；
  Agent 用不了（关着 / 没开工作区）时灰掉，同侧栏（§11）。两个菜单因此关了 `autoenablesItems`。悬停才显示的笔记卡片没有右键菜单，走图钉。
- **引用什么**：`AgentMention.annotation`（新种类 `.annotation`）。名字「书名 · 第 N 页 · 批注「开头几个字」」——开头取选中的原文，
  点批注没有原文就取正文的纯文字，超过 12 个字截断，同一页几条也分得开；位置 = 同「复制链接」的 `unireader://open?…&note=` 链接。
  照 §8 只给位置不给内容：说明里告诉 Agent 用 `list_annotations`（document_id、kinds `["note"]`、pages）按笔记 id 找到这一条，
  看页面用 `render_page`，用户要求时才用 `update_annotations` 改。
- **回放**：`AgentSentContext.guessKind` 认链接里的 `note=` → 文字笔记（排在 `doc=` 前面；Agent 推回来的 `<resource_link>` 里 `&` 写成 `&amp;`，
  所以认 `note=` 而不是 `&note=`）；气泡下一行的图标是 `text.bubble`。`Packages/UniReaderKit/Tests/UniCoreTests/AgentSentContextTests.swift` 加了这两种情况（共 21 项）。
