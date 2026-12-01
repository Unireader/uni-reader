# Agent 面板（ACP）方案 · 实现记录

> 从 docs/ACP-AGENT-PLAN.md 挪出（2026-12-01）；编号与原文件一致。现状以原文件「现状摘要」为准。

## 7. 正文的 Markdown 渲染（2026-09-20，A3）

Agent 的回复从前只解析行内语法（`AttributedString(markdown:)` 的 `inlineOnlyPreservingWhitespace`），
标题 / 列表 / 代码块 / 表格 / 公式全是原样的源码。现在改成与笔记同一个引擎（`swift-markdown-engine`）的
只读渲染：`Sources/Window/AI/AgentMarkdownView.swift`。

- **谁用**：Agent 回复（13pt）与思考过程（折叠块里，12pt）；2026-10-05 起**用户自己发的话**也是（气泡里，
  13pt，见下面「用户消息气泡」）。**工具输出不用**——那是 JSON / diff 这类原样的东西，照旧等宽纯文本。
- **配置**（`AgentMarkdown.configuration`）：`heightBehavior = .fitsContent`（高度由内容定，滚轮交给
  对话记录那个滚动视图）、不要自带滚动条与留白、不做拼写检查；标题 / 列表缩进的尺度与公式渲染器
  跟笔记共用一套（`MarkdownNoteEditor.applyNoteTypography`）。主题用引擎默认的——`bodyText` 就是
  `labelColor`，跟系统外观走；**气泡那套 `readerTheme` 是钉死浅色的（纸白底），不能拿来用**。
- 🔴 **流式必须就地更新，不能重建视图**：回复是一个碎片一个碎片来的，每片都要把整条重新渲染一遍。
  `AgentItemViews.update(_:to:)` 认出是同一条就只换文字（`AgentMarkdownView.update(text:)`），
  重建只发生在真的新增条目时。另外连着来的碎片按 **80ms** 并成一次交给引擎（一条几千字的回复否则要
  整篇重排几百遍）。`AgentDisclosureView` 也因此从构造函数改成了类——顺带治好「展开着的思考过程
  一来新内容就被折回去」。
- 🔴 **宽度变化要防抖，看不见就一次都不排**（用户实测「拖侧边栏很卡，不管在不在 Agent 页」）：
  `InspectorViewController.viewDidLayout` **每次布局都给 Agent 页及其子视图设 frame**，不管这页显不显示——
  拖分隔条时逐帧改宽度，照排就是每帧把每条回复整篇重排一遍。所以宽度变化只在停手 150ms 后排一次；
  不在窗口 / 自己或祖先隐藏（切到别的 Inspector 页、折叠着的思考过程）时文本与宽度都只攒着，
  `viewDidUnhide` / `viewDidMoveToWindow` 时再补排。`AgentChatNSView.layout` 同理，看不见直接返回。
  拖动中正文还按旧宽度画，所以 `AgentMarkdownView` 开了 `clipsToBounds`。
- **贴底与滚动条**：正文高度是引擎排完版**异步**报回来的，那时再按几何判断「刚才在不在底部」已经晚了。
  所以滚动时就把 `stickBottom` 记下来（监听 clip 的 `boundsDidChange`），高度变化时走 `syncScroll()`：
  本来贴底的继续贴底、内容变矮后滚动位置超界的钳回来、最后让滚动条重新判断一次。推到下一拍执行，
  别在排版过程里再 `layoutSubtreeIfNeeded` 一次。
  🔴 让滚动条重新判断只能 `needsLayout = true` + `reflectScrolledClipView`，**不许手动调 `tile()`**——
  那是给 `NSScrollView` 子类重写布局用的，外面调会把系统 overlay 滚动条的布局搅乱：knob 变成一小块方块
  卡在角上，竖的横的都一样（2026-09-20 踩过）。
- ~~**SwiftUI**：引擎只公开了 SwiftUI 包装，这里同样用 `NSHostingView` 托管~~——2026-11-12 起正文**按段显示**、纯 AppKit，
  不再托管引擎编辑器（§19）；本节「宽度防抖」「引擎异步报高度」两条的背景仍有效，做法以 §19 为准。
- **没做**：裸 URL 不会自动变成链接（引擎只认 Markdown 语法写的链接）；`~~删除线~~` 引擎也是选配扩展，没开。

### 7.1 用户消息气泡 + 两种高亮（2026-10-05）

用户原话：「用户输入到 agent 的也展示为 markdown」「输出添加高亮支持」（问过：两种高亮都做）。

- **用户消息**（`Window/AI/AgentUserMessageView`）：气泡正文换成 `AgentMarkdownView`（同回复的字号、配置），
  回放时分片推回来的同一句话就地换文字（`AgentItemViews.update` 认 `.user`）。气泡**按内容收窄、靠右**：
  引擎只按给定宽度报高度、不报「最窄要多宽」，所以按原文逐行量宽估（`AgentMarkdown.fittingWidth`）——引擎是
  「原文就地加样式」，换行照原文、标记藏起来，量原文大致就是排出来的宽度；量不准的块级结构（标题 / 列表 /
  引用 / 代码块 / 表格 / 块公式 / 图片）直接撑到上限（条目宽 − 48）；含行内代码 / 公式的行按等宽字体量（宁宽勿窄）。
  🔴 两条「想要多宽」的约束压在优先级 240（低于分栏 250、窗口 500），见 `docs/agents/PITFALLS.md`。
- **`==荧光笔==`**：开引擎自带的 `HighlightExtension`（默认不开），底色是引擎主题的 `highlightColor`。
  只开在 Agent 面板，笔记那边没动。已知：引擎的 `==` 不要求贴着文字，正文里裸写的 `a == b 和 c == d`
  会把中间那段当高亮（反引号里的代码不受影响）。
- **代码块着色**（`AgentCodeHighlighter`）：直接依赖 HighlighterSwift（highlight.js 跑在 JavaScriptCore），
  **不用**引擎的 `MarkdownEngineCodeBlocks` 桥接层——它在没写语言 / 不认识的语言时让 highlight.js 挨个猜，
  实测 60 行 0.35~0.6 秒卡主线程（用户选了「直接链接 HighlighterSwift」）。规矩：只着围栏上写了、且
  highlight.js 认得的语言（别名它自己认），绝不猜；GitHub 浅 / 深两套主题各着一遍合成动态颜色（切外观不重排）；
  代码块底色浅 0.96 / 深 0.08、必须不透明。开销：首次建两份 highlight.js 约 90ms，之后约 0.35ms/行，
  每块只在围栏闭合那一刻着一次（引擎不把没闭合的围栏当代码块），之后走缓存。
- **代码块选中**（同日用户截图：折行的代码行底色盖住选区、围栏 ```fortran 露出来）：是引擎的两处毛病，
  代码块有了不透明底色才暴露。用户选了「保留底色、修引擎 fork」→ `0.13.0-unireader.2`（细节 `docs/agents/PITFALLS.md`）。
- **右键「复制表格 / 复制代码」**（同日用户：「table 表格支持右键复制表格，代码块也是」；另报「直接右键表格会出现
  错误的高亮选中」）：走引擎的 `onBuildContextMenu`，`AgentMarkdownView.contextMenu` 按右键坐标换算出点中的字符、
  `AgentMarkdownBlocks` 认出所在的块，在系统菜单顶上加一项（系统原有的项不动）。复制表格 = 纯文本放 Markdown 原文 +
  HTML 放渲染好的表格（贴进 Numbers / Excel / Pages 是真表格）；复制代码 = 两行围栏之间的代码。右键表格时把落在
  表格里的选区收成插入点（那是右键自动选中的隐藏源码，蓝框错位盖住半张表）。用户消息气泡里的表格 / 代码块同样有。
- 离屏验证：`spike/agent-user-bubble-test.swift`（编真代码，115 项 + 浅 / 深两张样张 + 代码块整块选中样张；跑法在文件头）、
  `spike/agent-markdown-blocks-test.swift`（认块纯逻辑 26 项）。

### 7.2 长对话分段建视图（2026-10-07）

用户原话：「长对话渲染…可以一段一段，向上滚动的时候再加载吗？不然长对话要渲染加载好几秒」。

- 回放期间一条视图都不建（顶上「正在载入对话…」照常显示），回放完只给**最后一段**建视图；往上翻到离顶不足一屏再往前补一段，
  补的那段直接插在这排视图最前面。一段按分量取（`AgentTranscript.windowStart`：正文按字数 + 每条固定开销，先建约 4000、
  每次补约 3000）。
- 没贴底时钉住视口里最上面那条：上面补进条目、或正文排完版变高，都把滚动位置挪回去，眼前内容不跳。高度是排完版异步报回来的，
  所以「要不要再补一段」等高度停止变化一会儿再判断（不然刚建出来每条只有一行高，会一口气全补出来）。
- 离屏验证 `spike/agent-transcript-test.swift` 132 项（视图那边同款算法的第二份实现，改了要同步）。**待用户实测**。

## 8. 输入框 `@` 选文件（2026-09-24）

- **候选** = 这扇窗口工作区书库里的 PDF + 全部笔记源（内建 + 引用）里的 Markdown 笔记，混在一起按
  「上次打开」排（`AgentPanelModel.mentions(in:)`，经 `AgentChat.mentionProvider` 取；PDF 要逐篇查库 + stat，
  所以**一次弹出只取一次**，打字只重新过滤）。用户 2026-09-24 在「只列笔记 / 扫 Agent 工作目录」之间选了这一种。
  2026-11-10 起再加**笔记目录**（用户：「支持 @ 引用目录，主要是 markdown 笔记的目录」）：每个笔记源本身 + 各级子目录
  （`AgentMention.noteFolders(in:)`，哪些源、什么顺序同侧栏），排在 PDF / 笔记后面（目录没有「上次打开」），
  给 Agent 的与侧栏「在 Agent 中引用」目录那一份相同（§11 表）；浮窗里用系统文件夹图标。只列笔记目录，不扫任意目录。
- **PDF 的名字 = 书名 + `.pdf`**（`AgentMention.pdfName`，书名自己带 `.pdf` 就不再加；2026-11-10 用户报「显示的是编号」）：
  原先用文件名，而复制进工作区 / 从服务器下来的副本叫 `PDFs/<UUID>.pdf` / `<内容哈希>.pdf`。留 `.pdf` 是为了与同名笔记分开、
  也免得一本的名字是另一本的前缀时发送误附（`stillReferenced` 按正文里有没有 `@名字` 判断）。
  第二行只在用的是工作区外的原文件、且文件名和名字不同时写那个文件名；侧栏「在 Agent 中引用」PDF 走的是同一个构造。
- 🔴 **只给名字和位置，不给内容**（用户定）：输入框里插 `@文件名 `；发送时对**正文里还留着 `@文件名` 的**
  各附一个 ACP `resource_link`（uri = 本机 file URL，PDF 本机找不到文件时退成 `unireader://` 链接；
  title = 书名 / 所在目录；description 里写 document_id / note_ref，让 Agent 走 MCP 读）。
  `resource_link` 是 ACP 规定所有 Agent 都得收的基本块，不用看握手能力。回放时这种块不拼进用户那句话
  （Agent 把它转成文字发回来的也认得、不显示，见 §17）。
- **匹配**（`AgentMentionMatch`，纯 Foundation，spike `agent-mention-test.swift` 29 项）：`@` 在行首或空白后、
  到光标之间没有空白才算在输入提及（邮箱不算）；分档 名字开头 > 名字含 > 第二行含 > 名字模糊 > 名字 + 第二行模糊，
  不分大小写 / 变音符号，最多 50 条。
- **浮窗**（`Window/AI/AgentMentionPopup`）：不会变成 key 的子窗口，菜单材质 + `.inset` 表格 + 系统文件图标，
  摆在 `@` 上方（放不下才放下方）。焦点始终留在输入框：↑↓ / ⌃P⌃N 选、回车 / Tab 确认、Esc 关（这个 `@`
  不再自己弹出，直到离开它）、鼠标单击也能选；组字中不动它、按键也不截。

## 9. 上下文占用 / 压缩上下文 / 粘贴图片（2026-10-26）

用户提的三件：「agent 页面上下文信息显示（token 占比）」「/compact 命令的支持」「agent ⌘V 图片粘贴」。
2026-10-26 读本机三家 Agent 安装包的源码（Kimi 2.3.2 `~/.kimi-code/bin/kimi` 里打包的 JS、Qwen Code
`~/.local/lib/qwen-code`、Claude Code 适配器 `claude-agent-acp`）定的做法。

### 9.1 上下文占用（`Agent/AgentUsage.swift` + `AgentChatNSView.swift` 的 `AgentUsageView`）

- 只用 Agent 推来的 `usage_update`（`used` / `size`）。🔴 **不按字数自己估**（用户定：估出来的和 Agent 真实上下文对不上，
  不可靠的百分比比空着更糟）——没推就整块不显示。
- 谁什么时候推：Kimi **每轮回答结束推一次**（`used` = 当前上下文 token 数，`size` = 模型窗口）；Claude Code 每轮结束推、
  压缩完马上再推一次；Qwen Code 代码里有，但 2026-10-26 探针（`spike/acp-notify-probe.py`）一轮下来一条都没收到。
- 换会话（新建 / 回放）清零等 Agent 重新报——回放的旧会话 Kimi 要说一句之后才有。发出压缩命令也清零（见 9.2）。
- 界面：输入框底行发送钮左边**只有百分比**「7%」（无边框按钮，字号 / 颜色 / 高度同旁边的模型菜单，数字等宽）。
  悬停 = 具体数字；单击弹菜单：具体数字 +「压缩上下文」（Agent 报了压缩命令才有，回答中灰掉）。
  2026-10-27 用户实测嫌丑（截图）：原来左边还有系统圆形进度（`NSProgressIndicator` 确定进度的 spinning 样式），Tahoe 上画成
  细线圆圈里一块扇形、像钟面；且「7%」比模型菜单的字高出一截——量宽度用了 `sizeToFit()`，它连高度一起改小，宽度没变时
  不再重设 frame。用户在「纯百分比 / 容量条 + 百分比 / token 数」三种离屏样张里选了纯百分比；量宽度改用 `intrinsicContentSize`。
  百分比不用下拉按钮：下拉按钮自带箭头与留白，「5%」要占 100pt。

### 9.2 斜杠命令与压缩（`Agent/AgentCommand.swift`）

- 三家都**只看第一块文字**认命令：`/` 开头，`/` 后到第一个空白是命令名，命令名里有 `/` 不算（路径）。
  Kimi 内置 `compact` / `status` / `usage` / `mcp` / `tasks` / `help` + 技能（`skill:名字`），在本地执行、不走模型；
  Claude Code 交给 SDK（`compact` 等）；Qwen Code 压缩叫 **`compress`**（别名 `summarize`）。
- 🔴 **斜杠命令只发那一块文字**（`AgentChat.send`）：原来照常在后面挂上下文块，Kimi 执行内置命令时把其余块全扔了，
  我们却把上下文记成「已发」，下一句话就不再带；Claude Code 则会把上下文块一起交给命令。现在命令不带上下文块 /
  图片 / `@` 文件，图片和待发说明留着跟下一句话走，`lastContextSent` 不动。
- 命令列表来自 `available_commands_update`（`AgentChat.commands`）。Kimi 特意等 `session/new` 的应答发完才推，但我们这边
  应答经 swift-acp 的 actor 再回主线程、通知直接进泵，仍可能先处理通知、那时会话还没登记 → 丢。所以 `AgentConnection`
  对还没登记的会话**只**暂存命令列表与占用两类（各留最后一条），登记时补交；正文碎片不暂存（被取消的旧会话迟到的碎片
  会在下次回放它时混进去）。
- 「压缩上下文」菜单项 = 发 Agent 报的那条命令（`compact` 或 `compress`），和用户自己打一样。
- Kimi 的 `/compact` 在后台跑：先回一句「Context compaction started …」结束这一轮，几秒后**在轮次外**再推一条
  「Compaction completed. Tokens before / after …」。轮次结束超过 0.5 秒还来的回复文字单起一条
  （`AgentChat.apply`），不接在上一条后面；半秒内的仍算这一轮（通知与应答到主线程的先后不定）。
- 没做：输入 `/` 时弹命令候选（像 `@` 那样）。命令列表已经拿到了，要做时复用 `AgentMentionPopup` 的做法。

### 9.3 ⌘V 粘贴图片（`Agent/AgentPaste.swift` + `ComposerTextView.paste`）

- 编辑菜单的「粘贴」先走响应者链（`MenuActions.route`），焦点在输入框时由 `ComposerTextView.paste` 先看剪贴板：
  访达里复制的图片文件 → 按文件附上；只有位图（截图、预览、浏览器「拷贝图像」）→ 附上；其余照常粘文字。
- 🔴 同时有文字和 RTF / HTML 的是**文档里复制的文字**（Pages / Word / Excel 复制文字都会另附一张渲染图）→ 粘文字；
  访达里复制的不是图片的文件（带图标图）→ 粘文件名；剪贴板里的 PDF 不当位图。
- 位图与选文件走同一条 `AgentImageFile`：摆正、长边压到 2000、转 JPEG / PNG（截图原生 TIFF 不压缩，直接 base64 能有几十 MB）。
- 纯文本输入框只认文字类型，剪贴板只有图时右键菜单的「粘贴」原本是灰的，`validateUserInterfaceItem` 放行。
- spike `agent-usage-test.swift` 38 项（占用显示 / 命令认法 / 剪贴板分类，含一块私有命名剪贴板核对 AppKit 类型名）。**待用户实测**。

### 9.4 计划条目叠到别的条目上（2026-10-27 用户截图）

Kimi 导习题时推来二十来项的待办（ACP `plan`），整片清单叠在上面的工具调用 / 思考条目上。原因是计划条目写成了
`NSBox` + `box.contentView = stack`：box 的内容视图走 autoresizing，约束传不到 box 的高度上，box 只有一行字高
（权限卡片 2026-09-26 栽过同一个坑）；另外条目里还套了两层 `NSStackView`，违反「对话记录条目里别套 stack」。
现在是 `Window/AI/AgentPlanView`：分组框只当底，「计划」+ 每项「状态图标 + 会折行的文字」按 frame 摆、对外只报高度；
宽度变了重算高度并让对话记录重新对齐滚动位置；Agent 每次推完整清单时就地换内容，不再整条重建。
离屏验证 `spike/agent-plan-view-test.swift` 33 项 + 浅 / 深样张。**待用户实测**。

## 10. 消息排队（2026-10-27）

用户原话：「agent 要有消息队列过去，不能必需打断才能发消息」。

- 原先回答中输入框的回车和按钮走同一个 `sendTapped`：按钮那时是「停止」，所以**回答中一按回车就把回答停了**。
- 现在回答中：**回车 = 排队**（`AgentChat.queued`，连同此刻挂在输入框上的图片、`@` 的文件；斜杠命令不带图片，同 §9.2），
  输入框空着按回车什么都不做；**按钮仍是「停止」**（⌘. 也是）。占位文字改成「回答完再发：输入后按回车排队…」。
- 这一轮正常答完（含 Agent 因长度上限 / 拒绝而停）→ 发排着的下一条，**一轮一条、按先后**；上下文块、图片说明、
  「让 Agent 批改」的隐藏说明都在真正发出那一刻现取（排队时不取）。
- **不自动发、全部退回输入框**（话接在输入框已有的后面，图片挂回、`@` 文件带回）：用户按了停止、这一轮出错、换会话（新对话 / 回放）、
  Agent 进程退出。理由：停止 = 用户想停下来重新想；出错了接着发多半也是错；排着的话属于眼前这段对话。一句也不丢。
- 界面：输入框上方一块「排队中：回答完后逐条发送」（`Window/AI/AgentQueueView`，分组框当底、按 frame 摆、只报高度），
  每条一行：带了几张图（放前面）+ 话的第一行（长的省略，悬停看全文）+「编辑」（退回输入框）/「移除」。
  离屏验证 `spike/agent-queue-view-test.swift` 15 项 + 浅 / 深样张。**待用户实测**。

## 11. 侧栏「复制名称」「在 Agent 中引用」（2026-10-31）

用户原话：「侧边栏的任何条目，又可以右键复制名称，以及在 agent 中引用」。

- **哪些**：侧栏每一种条目——书库段头（整个书库 / 未分组 / 某个分组）、PDF、笔记源段头、笔记子目录、Markdown 笔记、
  画板段头、画板、习题段头、习题的每一行（全部 / 错题本 / 收藏 / 书 / 章，含错题本、收藏底下那几级）。只有顶上的同步提示条没有。
  右键菜单末尾两项，点在多选里的那一行就对选中的全部。
- **复制名称**：复制侧栏上显示的那个名字（多选时一行一个）。
- **在 Agent 中引用**：这扇窗的 Agent 页亮出来，输入框**在光标处**插 `@名字 `（前面不是空白就补一个空格），发送时照 `@` 选的一样
  附 `resource_link`（`AgentPanelModel.reference` → `AgentChat.requestMentions` → 输入框 `insertMentions`；会话还没建好时输入框不可编辑，
  所以直接改字串、不走 `insertText`）。Agent 没开 / 没工作区时这一项是灰的。
- **给 Agent 的是什么**（`Agent/AgentMention+Workspace.swift`，`@` 候选的 PDF / 笔记也改由它造，两条路给的是同一份）：
  🔴 仍然**只给名字、位置和「用哪个工具读」，不给内容**（§8）。

  | 种类 | 名字 | 位置（uri） | 说明里写什么 |
  |---|---|---|---|
  | PDF / 笔记 | PDF = 书名 + `.pdf`（§8，2026-11-10 前是文件名），笔记 = 文件名 | file URL（PDF 没文件时退成 `unireader://`） | 同 §8 |
  | 笔记目录 / 笔记源 | 目录名 + `/` | 目录的 file URL | 源名 + 相对路径（含子目录），`list_markdown_notes`（source / folder）+ `read_markdown` |
  | 一组 PDF | 段头名 | 工作区链接 | 是哪一组、几本，每本书名 + document_id（最多列 40 本，多了指 `list_documents`） |
  | 画板 / 全部画板 | 画板名 / 「画板笔记」 | 工作区链接 | 名字与 board id；**MCP 还读不了画板上的笔迹**，要内容就问用户 |
  | 习题的一组 | 标签页标题那种全称（「高数 · 第一章」） | 工作区链接 | 是哪一组、几道，`list_exercises` 该带的参数（document_id / all_documents、chapter、filter） |

- `AgentMention` 改动：`Kind` 多了 `folder` / `documents` / `board` / `boards` / `exercises`；新几种的说明构造时写进 `info`；
  `mimeType` 变成可空（目录给 `inode/directory`，其余新种类不给）。仍只依赖 Foundation，`spike/agent-mention-test.swift` 直接编它。
- 验证：`spike/agent-mention-test.swift` 39 项全过（2026-11-10 加 PDF 名字与目录候选后 43 项）（新加 4 项：新几种的说明 / mime / 中文名字 / 发送时照样按正文里还在不在附上）；
  Mac Debug 编译通过。🔴 没在真 App 里跑过。
- 实测清单（用户）：
  63. 侧栏各种条目右键都有「复制名称」「在 Agent 中引用」；复制出来的是侧栏上那个名字；多选几本书复制 = 一行一个。
  64. 「在 Agent 中引用」：Agent 页亮出来，输入框光标处多了 `@名字 `；连着引用几样都插在光标处；发出去后 Agent 知道是什么
      （PDF / 笔记能读；目录能列出里面的笔记；习题组能用 list_exercises 列出那一组；画板它会说读不了内容）。
  65. Agent 关着（设置里关掉）时这一项是灰的。

## 14. 输入 `/` 弹命令候选 + 选中文字作为引用（2026-11-10）

- **`/` 候选**：整段话以 `/` 开头、光标还在命令名里（没有空白、没有第二个 `/`）→ 弹出 Agent 报上来的斜杠命令
  （`available_commands_update`，`AgentChat.commands`；Agent 没报过就不弹，照样能手打）。排序：名字开头 > 名字里含 > 说明里含。
  ↑↓ / 回车 / Tab / Esc 同 `@` 候选（同一块 `AgentMentionPopup`，候选项 `AgentMention.Kind.command`）；选中 = 换成 `/命令名 ` 接着写参数。
  已经把唯一那条完整打出来时列表自己收起——这时回车是发送，不是再选一遍。纯逻辑 `AgentSlash.activeQuery` / `rank`。
- **选中文字 → 引用**：阅读区选中文字右键「在 <Agent 名> 中引用这段文字」（这扇窗能发给 Agent 时才有）：输入框里放一段 Markdown 引用块
  （`AgentQuote.markdown`，每行 `> `，下面空一行接着写问题），「出自哪本书（document_id）第几页」进随下一次发送带走的隐藏上下文
  （`AgentPanelModel.prepare`，同习题「让 Agent 批改」那条路），Agent 页亮出来等用户发。
- 验证：`spike/agent-usage-test.swift` 51 项全过（新加 13 项）；Mac Debug 编译通过。🔴 界面由用户实测：① 输入框打 `/` 出命令列表、打 `/com` 只剩相关的、
  回车补全成 `/compact `；② 完整打 `/compact` 回车直接发送；③ 选中一段文字右键 →「在 … 中引用这段文字」→ Agent 页输入框里是引用块。

## 15. 引用某一道题（2026-11-12）

用户原话：「支持引用某一题到 agent」。侧栏只能引用习题的**一组**（§11），这一轮补上单题。

- **入口**：练习页顶行「在 Agent 中引用」（`at` 图标；这扇窗能发给 Agent 时才显示；顶行挤不下时只留图标）；
  列表右键「在 Agent 中引用」（可多选，一道一个 `@`；Agent 不可用时灰掉）。两处都走 `ExercisePracticeView.reference` → `AgentPanelModel.reference`，
  与侧栏同一条路：输入框光标处插 `@名字 `，发送时附 `resource_link`。
- **名字**：练习页顶行那几样——`书名 · 第 12 页 · 题号 3`（没题号写题型）。带页码是因为不少书每章题号从 1 重来。
- **给 Agent 的说明**（`AgentMention.exercise`，`Kind.exercise`）：🔴 仍然只给位置不给内容——题型、题号、页码、书名 + document_id、章节、`exercise_id`，
  指它用 `list_exercises (exercise_ids [...])` 读题干 / 选项 / 参考答案 / 解析 / 笔记 / 练习统计，`list_exercise_attempts (exercise_ids [...])` 读作答，
  带图的题用 `render_page` 看页面。uri = 那一页的 `unireader://` 链接。
- **MCP 配套**：`list_exercises` 加了 `exercise_ids`（完整 id 或前 8 位，按给的顺序返回；给了它就不看 document_id / all_documents / pages / filter / chapter / tag）。
  原先没有按 id 读单题的办法——`list_exercise_attempts` 只在做过的题上有结果。
- 验证：`spike/agent-mention-test.swift` 47 项全过（新加 4 项：单题的说明 / mime、名字带空格和 · 照样按正文认出、去重、与习题组不互相去重）；
  Mac Debug 编译通过。🔴 没在真 App 里跑过。
- 实测清单（用户）：
  103. 练习页顶行有「在 Agent 中引用」，点了 Agent 页亮出来、输入框里是 `@书名 · 第 N 页 · 题号 X `；问一句「这题怎么做」，Agent 能读出这道题。
  104. 列表里多选几道右键「在 Agent 中引用」：一道一个 `@`；删掉其中一个再发，Agent 只收到剩下的。
  105. 设置里关掉 Agent：练习页那个按钮不见、列表右键那一项灰掉。

## 16. Agent 看得到、打得开练习页上的题（2026-11-12）

用户原话：「看下现在 Agent 可以直接打开某一题吗」「拓展下 Agent 能够查看题目，打开题目，处理题目的能力」。此前习题标签上 Agent 什么都看不到
（上下文块写「没有打开文档」，`get_current_view` 回 `empty`），也没有带用户去某一道题的办法（`link` 只到 PDF 出处页）。

- **上下文块**（`AgentReaderContext.ExerciseTab`，`AgentPanelModel.exerciseTab`）：见 §3.2。只带身份；翻题 / 交卷 / 换视图后和上次不一样，下一条消息重新带。
- **工具**（`MCP-PLAN.md §29`、`EXERCISE-PLAN.md §27`）：`get_current_view` 认习题标签（当前题全文 + 屏幕上的作答 + `attempt_id`）、
  `open_exercises`（导航级，「跟随 Agent」关着时同 `goto` 不动界面）、`render_exercise`（原题图）。
- **引用某一道题**（§15）的 uri 改成 `unireader://open?ex=<id>`（在练习页打开它），说明里多指一句 `render_exercise` / `open_exercises`。
- 验证：Mac Debug 编译通过；`spike/deep-link-test.swift` 47 项。🔴 上下文块与三个工具都没在真 App 里跑过。
- 实测清单（用户）：
  115. 练习页停在某题，在 Agent 面板问「这道题怎么做」→ Agent 不用问就知道是哪道（不再说「没打开文档」）。
  116. 交了卷再问「我这题错在哪」→ Agent 读到你的作答和对错；填空 / 主观题说「帮我批改这题」→ 直接批改，练习页上出现评语。
  117. 说「打开第二章的错题」「带我去第 5 页那道题」「把上次做错的重做一遍」→ 练习页跟着换；关掉「跟随 Agent」再说一次 → 界面不动，Agent 说明没跳。
  118. 说「看看这道题的图」→ Agent 调 `render_exercise` 看原题图（跨页的是拼好的那张）。

## 17. 回放旧对话：用户消息后面拼着一串路径（2026-11-12）

用户截图：打开以前的会话，自己那条消息后面跟着 `/Users/…/PDFs/<哈希>.pdf/Users/…/06. 法律建设.md继续`。

- **原因**：Agent 存历史时把我们附的 `@` 附件（`resource_link`）**转成了文字**，回放时作为一块单独的文字发回来——
  Kimi 是本机路径（`file://` 的）或 `<resource_link uri="…" name="…" />` 标签（`unireader://` 的，比如引用某一道题；同日第二张截图），
  Claude Code 适配器是 `[@名字](file:///…)`。`AgentTranscript.apply` 只跳过原样的 `resource_link` 块，
  转成文字的照样拼进了那句话；而且同一个气泡里来的文字一律往后接，所以那句话之后 Agent 没回、又发的「继续」也接了上去。
- **改法**（`AgentTranscript.apply` 的 `userMessageChunk`）：
  - 跟在用户那句话后面、**整块只是路径 / 链接**的（`AgentMention.isLinkEcho`：三级以上的绝对路径、`@/路径`、`~/路径`、
    `file://` / `unireader://` 链接、目标是这两种的 Markdown 链接、一个或几个 `<resource_link …/>` 标签）→ 不显示。一句话里提到路径、多行、网页链接、`/compact` 这类都不算。
  - 我们每条消息只有**一块**看得见的文字（其余是附件 / 图片 / 上下文块），所以眼前这条已经有字时再来的字 = 下一句，另起一个气泡。
- 历史里已经写进去的老名字（2026-11-10 之前 `@` 插的是 `<哈希>.pdf` 这种文件名）是当时真发出去的话，回放照原样显示，没法改。
- 验证：`spike/agent-mention-test.swift` 62 项（新加 15 项）；Mac Debug 编译通过。`apply` 本身连着 ACP 库，spike 编不进来，靠用户实测。
- 实测清单（用户）：
  120. 打开截图里那两段旧会话：消息后面不再有路径；「继续」单独一个气泡；引用某一道题的那条后面不再多一个 `<resource_link …/>` 气泡。
  121. 新发一条带 `@` 的消息，切到别的对话再切回来（回放）：同样干净。用 Claude Code 当 Agent 时再看一次（它存的是 `[@名字](file://…)`）。

## 18. 气泡下面一行「上下文」：这条消息带了什么（2026-11-12）

用户原话：「就是加一个显示，这样知道这个会话加载了什么上下文」（起因：引用某一道题时，附带给 Agent 的说明在气泡里看不见）。

- **显示**（`AgentUserMessageView`）：用户气泡下面一行小字，`上下文：` + 每样一个图标 + 名字，靠右；一行放不下就折行（只在两项之间折），
  悬停看发给 Agent 的原话（引用的说明 / 链接、摘要正文……，每项最多 400 字）。没有就不占地方。
  字号 11、`labelColor`（红线 4）；🔴 横向抗压缩 200 + 显式宽度（优先级 999，`layout` 里按「一行的宽」与上限取小）——折行标签没有确定的
  自然宽度，不明说就含糊、还可能把面板撑宽（离屏验证里先撞上了）。
- **显示哪些**（`AgentSentContext`，纯 Foundation）：`@` 引用（PDF / 笔记 / 目录 / 一组 PDF / 画板 / 一组题 / 一道题）、
  「正在看」（PDF 第几页 / Markdown 笔记 / 练哪一组第几题——那块「用户在看什么」只在变了时才随消息发，所以只有那几条消息上有）、
  引用文字的出处、批改请求、带进来的交接摘要、写交接摘要的说明。图片的说明不列（图片本身已显示在气泡上方）。
  带进来的交接摘要以前另起一行「已带上上下文「…」」，现在归到这一行里，那行提示去掉了。
- **从哪认**：发送时（`AgentChat.dispatch`）与回放时（`AgentTranscript.apply`）都从**发出去的原文**认、走同一个 `AgentSentContext.parse`：
  隐藏上下文块里按几个固定开头认（`AgentSentContext.Marker`：`Current document: ` / `Current Markdown note: ` / `Current tab: Exercises` /
  引用出处 / 批改 / 交接摘要 / 写摘要，写说明的地方都改用这些常量）；`@` 引用发送时直接取，回放时取原样的 `resource_link` 块，
  或 Agent 转成的那几种文字（§17：路径 / `<resource_link …/>` / `[@名字](file://…)`，按 mime / `ex=` / 扩展名猜是什么）。
  回放时 Kimi 转成路径的 PDF 只剩文件名（`<哈希>.pdf`），认不回书名——气泡正文里的 `@书名` 还在。
- 条目：`AgentItem.Kind.user` 多一个 `context`；上下文变了整条重建（回放期间不建视图，代价小）。
- 验证：`spike/agent-sent-context-test.swift` 19 项（认法）；`spike/agent-user-bubble-test.swift` 144 项（编真代码，新加「上下文」一段：
  靠右、一行收窄 / 两行 / 多行、不撑宽窗口、不压气泡、有悬停说明；出了浅 / 深样张自查过。顺手把它过时的编译命令补全了）；
  Mac Debug 编译通过。🔴 真 App 里没跑过。
- 实测清单（用户）：
  122. `@` 一本书和一道题再发：气泡下面一行「上下文：📄 书名.pdf  ❓ 书名 · 第 22 页 · 题号 11  👁 正在看《…》第 N 页」，悬停看得到说明。
  123. 阅读区选中文字「在 Agent 中引用」后发：多一项「引用出处：《…》第 N 页」；练习页「让 Agent 批改」：多一项「批改请求」；挂上一份上下文发：「交接摘要「…」」。
  124. 切到别的对话再切回来（回放）：同样那一行还在（Kimi 回放时 PDF 那项显示的是文件名）。

## 19. 正文按段显示（2026-11-12）

用户原话：「拖拽的时候不 relayout」→「好一些了，但是开会有点延迟」→「我看 xcode 里面支持的很好的 ai 输出的显示，你可以分析下吗？」
→ 选「引擎收尾 + 改按块渲染」；表格「复用引擎的新样式表格」（表格样式见 `docs/agents/BUILD-DETAILS.md` 引擎那条与 `PITFALLS.md`）。

- **Xcode 的做法**（Xcode 27.2 `IDEIntelligenceChat.framework` 静态分析：类型名、链接库）：一条回复拆成段落 / 列表 / 表格 / 代码卡片等小块，
  各自一个视图；文字是 SwiftUI `Text`（底下是 CoreText），表格是 `Grid`；自己写的懒排布 `AssistantLazyStackLayout` 只排看得见的、记住尺寸；
  流式按段累积（`StreamedParagraphAccumulator`）。没有公式支持。
- **原来为什么慢**：整条回复是一个引擎编辑器（TextKit 2，源码就地隐藏、表格整张画成图），改一次宽度就整篇重排、重上样式。
  同一篇（3600 字、10 张表）按段用 CoreText 量高度 0.87ms，引擎 8–19ms（Debug 引擎）。
- **现在**：`AgentMarkdownView`（`Sources/Window/AI/AgentMarkdownView.swift`）+ 各段视图（`AgentMarkdownBlocksView.swift`），纯 AppKit、按 frame 竖着摆。
  解析用引擎 fork 新加的只读接口 `MarkdownDisplayRenderer.segments`——与笔记**同一套解析**（`$` 的规则、转义、`==高亮==`、列表层级）：
  - 连着的段落 / 标题 / 列表合成**一段文字**（`AgentTextBlockView`：TextKit 1 的 `NSTextView`，只读、可选中、链接可点），这一段里能跨段选中；
    段内换行是 U+2028（不吃段距）；标题的段前距 TextKit 1 在文本开头不给，由外层加进块间距；
  - 引用：左边竖条 + 文字；代码块：着色（`AgentCodeHighlighter`）、不折行、横向滚动、圆角底；```grapher 画成图；
  - 块公式：`NoteLatexRenderer` 出图、居中，比版面宽就等比缩小；行内公式是文字里的图片附件（🔴 基线见 `PITFALLS.md`）；
  - 表格：`MarkdownDisplayRenderer.tableImage`（与笔记同一画法、圆角样式），比版面宽就在圆角里横向滚动；分隔线：系统分隔线；
  - 图片 `![](…)`：仍不显示图本身（原来的配置也不给图），显示成链接。
- **流式**：照旧 80ms 并流；源码没变的段原样留着，变了的（通常是最后一段文字）换内容不换视图。
- **宽度**：视口里的当场重排（文字段只重新折行，表格按新宽度重画），视口外的停手再排，看不见的不排（同 §7）。
- 🔴 **横向滚动的块（代码 / 宽表格）**：竖向滚动一律交给外面的对话记录——一次触控板手势按第一下有位移的方向定给谁、从头到尾不换，
  鼠标滚轮每一格单独判断（同引擎 `0.15.0-xvan.2` 宽表格）。
- **代价（用户接受）**：选中文字只能在一段文字里，跨不过代码块 / 表格 / 公式；每段右键都有「复制全文（Markdown）」拿整条原文。
  复制选中的文字时公式换回 `$…$`。`[[…]]` 点了不跳（没有工作区上下文可解析，原来也不跳）。
- **用在哪**：Agent 回复 / 思考过程 / 用户消息气泡；习题的题干 / 选项 / 解析 / 笔记 / 作答（都是 `AgentMarkdownView`）。
  笔记编辑区、批注气泡仍是引擎编辑器。
- **右键**：表格「复制表格」、代码块「复制代码」（剪贴板内容同 §7.1）。原来按点击位置认块的 `Sources/Agent/AgentMarkdownBlocks.swift`
  与它的 spike 已删（每段自己就是一个视图，不用认了；右键表格选中半张表的老毛病也随之没了）。
- **实测**（离屏，Debug 引擎，3000 字回复带 10 张表 + 代码 + 列表 + 引用）：改宽度重排中位 2.3ms（原来同类 18–20ms）；
  流式每 40 字更新一次中位 2ms；第一次建 48ms（10 张表出图）。
- 验证：`spike/agent-user-bubble-test.swift` 147 项（右键一节按段重写，加「复制时公式还原」；补了 `NoteLinkCompleter` 桩——
  `[[` 选择框加进来后它编不过）；离屏样张（浅 / 深、行内与块公式、超宽公式、grapher、表格、代码、列表）看过；Mac Debug 编译通过。2026-11-13 用户实测 152 通过，153–156 待测。
- 实测清单（用户）：
  152. 拖 Inspector 分隔条 / 窗口：Agent 回复（含表格、代码、公式）跟着重排、不卡、不延迟。 ✅ 2026-11-13 用户在 MBP 上实测「很流畅很舒服」。
  153. 流式回复：边出字边显示、不闪；表格、代码块出完整后正常显示。
  154. 选中文字复制（含公式）→ 公式是 `$…$`；右键表格 / 代码块 / 文字各自的菜单项。
  155. 宽表格、长代码行：触控板横划只滚这一块，竖划滚整个对话。
  156. 习题：题干、选项、解析里的公式（行内与文字对齐、块公式居中）。

## 20. 工具调用展开后的显示（2026-11-13）

用户：「优化下 tool 调用展开的显示」（两张截图：`read_pages` / `read_markdown` 展开后整屏等宽字、和回复连成一片，行号贴着正文，
末尾又是一大段 `<mcp-result-extras>{"structuredContent":…}` JSON）。

- **重复的 JSON**：Kimi 把 MCP 结果的 `structuredContent` 原样拼在文字后面（`<mcp-result-extras>…</mcp-result-extras>`）。
  `Agent/AgentToolText.clean` 在存进条目前去掉它（没收尾的去到末尾）；只有这一段时把里面的 JSON 排成多行；整段是 JSON 的也排成多行（键按字母序）。
  🔴 只去正文**末尾**的空白：开头的空格是第一行行号的对齐。
- **显示**（`Window/AI/AgentToolOutputView`，按 frame 摆、不进约束引擎）：浅底圆角块（同代码块底色）；
  `cat -n` 式行号（`  36⇥正文`）单独一栏、正文对齐，折行的接续行也对齐正文（原来默认制表位 28pt，四位行号正好占满）；
  长输出先显示前 12 行 / 1500 字，底下「显示全部 N 行」，展开后「收起」；右键多一项「复制输出」（整段）。
  折叠块就地换文字走 `AgentPlainTextBody` 协议（`AgentDisclosureView` 不直接认这个类，别的 spike 的编译命令不用改）。
- 没改：表头还是工具名；Kimi 给模型的内容里是不是也带着这段 JSON（等于读一遍结果花两份 token）要看 Kimi 那边，App 这里只管显示。
- 验证：`spike/agent-tool-output-test.swift` 35 项 + 浅 / 深样张；`agent-flat-row-test` 73、`agent-user-bubble-test` 147、
  `exercise-note-test` 26、`exercise-free-answer-test` 59 照旧全过；Mac Debug 编译通过。
- 实测清单（用户）：
  162. 让 Agent 读一页 PDF、读一篇笔记：展开工具调用，没有末尾那段 JSON；行号一栏对齐；长的只显示开头，「显示全部」/「收起」可用。
  163. 工具还在跑时展开（如 `import_exercises`）：内容跟着更新、不闪、不折回去。

## 23. 输入框点哪都能输入（2026-11-13）

用户：「agent 输入框很难激活输入，激活区域小」。输入区是卡片里套滚动视图、滚动视图里放文字视图；文字视图只有内容那么高（空的时候一行），
下面那一大块是滚动视图自己的空白，点上去不进输入态。现在文字视图至少和输入区一样高（`AgentComposerView.layout` 设 `minSize`），
盖在上面的占位提示字也把点击交给文字视图。
- 实测清单（用户）：
  172. 空输入框：点输入区任意位置（包括第二、三行的空白、占位提示字上）都直接出光标。


## 24. 标签右键菜单：重命名 / 关闭（2026-11-14）

用户：「agent tab 关闭按钮放在 tab 上」。标签条是系统的 `NSSegmentedControl`，格子里放不下关闭按钮（自画仿系统样式违反红线③），
用户选了「右键菜单」这条：在某一格标签上右键 → 「重命名对话…」/「关闭对话」（只剩一段时灰掉，同顶上的「✕」）。顶上的「✕」照旧关眼前这段。

- 右键哪一格：`ChatSegments`（`AgentChatsView.swift` 末尾，`NSSegmentedControl` 子类）按横坐标折算格号（各格等宽，`.fillEqually`）。
- 重命名：系统 `NSAlert` + 输入框，回车 = 确定；名字存在 `AgentChat.customName`（**只在内存里**，只管标签和标题行显示；新对话 / 回放旧对话时清掉），
  清空 = 回到 Agent 给的标题。`displayTitle = customName ?? title`，标签（`shortTitle`）和标题行（`AgentChatNSView.refreshHeader`）都用它。
- 没做：名字不存库、不传给 Agent（ACP 没有改会话标题的请求），关掉 App 再回放那段对话显示的仍是 Agent 给的标题。
- 实测清单（用户）：
  187. 开两段以上并行对话：在某一格标签上右键（不必先选中它）→ 菜单有「重命名对话…」「关闭对话」；关闭的是右键的那一格。
  188. 只剩一段对话时右键：「关闭对话」是灰的。
  189. 重命名：输入框预填现在的名字，回车生效，标签和上面的标题行都换成新名字；清空再确定 = 回到 Agent 给的标题；点「新对话」后名字清掉。
