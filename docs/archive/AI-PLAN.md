# AI 面板方案（macOS 端，2026-08-25 定）

> **不接 API key**。做一个内嵌 webview 直接用各家 AI 平台的网页版，把「阅读位置 ↔ 网页对话」绑起来，
> 并让「把这一块发过去问」和「把答案收回笔记」都只要一两个动作。
>
> 本版**只做 macOS**。跨端（安卓/Windows）不实现，但存储 payload 按跨端可读设计（与 schema 一贯做法一致）。

## 现状摘要（2026-12-06）

**已整块删除**（清理方案第 57 项，决策 1；本文挪进 `archive/`，不再维护）：面板、平台表、网页视图、浮窗、各处入口与 `ai-adapters.js` 都删了，
要找回看 git 里 `f3c86e8` 及之前的版本。库里已有的「AI 会话绑定」（note kind=1）留着、照常同步，MCP `list_annotations` 的 `ai_thread`
还读得出来（只读模型 `UniCore/Notes/AIThread.swift`，测试 `AIThreadTests`）；旧版回填的笔记来源 `NoteSource.kind == "ai"` 也原样保留。

以下是删除前的状态（2026-12-01 核对）：这个功能当时「整体停用、代码保留」。 `AIPanelModel.available = false`（`Sources/AI/AIPanelModel.swift`，用户 2026-09-19「先停用 web 网页 AI，入口先停掉」）：
`enabled` 恒为假，「AI」菜单里的「AI Panel」、工具栏开关、设置里的开关、Inspector 笔记页的「AI 对话」分区、框选截图 / 划字右键里发给网页 AI 的几项都不出现。
要恢复先把它改回 `true`，且内置形态（Inspector 里的 AI 页）随 AppKit 重写时已删，恢复前要先给它安排位置（`APPKIT-REWRITE-PLAN.md §9.2`）。
**它没有被 Agent 面板（`ACP-AGENT-PLAN.md`，`Sources/Agent/`）取代**：两者当初定位不同（网页版 AI 问答 vs 本机 Agent 的原生对话，`ACP-AGENT-PLAN.md §0`），是用户另行决定先停网页 AI；用户的话是「现有 AI 只能使用网页进行问答，这部分保留作为咨询 AI 模块」。目前日常用的是 Agent 面板。

**还在用的部分**
- `Sources/AI/PageSnip.swift` / `PageSnipRender.swift`（框选截图按页重渲染：区域 → 分页切片 → 拼图，长边 ≤ 2000 像素）：Agent 面板的截图、图片附件也借用（`AgentChat` 里用 `PageSnip.maxLongEdge`）（§5）。「框选截图」工具（菜单「AI › Snip to AI」，`ShortcutAction.snipToAI`）仍在。
- `TextNote.source`（`kind: "ai"` 为网页 AI 回填、`"agent"` 为 MCP 写入，`Sources/App/TextNoteModel.swift`）：已有的回填笔记照样认得、能点回会话（§6、§1）。

**设计与数据（停用前的状态）**
- 存储：复用 `note` 表 `kind=1`（外链会话 + 上下文列表），**零 schema 迁移**；payload 键 `provider` / `url` / `title` / `state`（0 正常、1 疑似失效）/ `contexts[]` / `last_opened_at`；`contexts[0]` 的页与矩形写进 note 的锚点列；绑定用库文档 id（§1）。`REQUIREMENTS.md §1.2` 已同步改写。回收站有「AI 会话」计数（`TrashStore` 的 `aiThread`）。
- 会话绑定：两段式提交（pending → URL 匹配 `threadPattern` 才落库）、落地 URL 不匹配则标失效，不静默（§2）。代码 `AIThread.swift`、`DocSession.aiThreads`、`WorkspaceManager.aiThreads(documentId:)`。
- 发送：JS 适配器三级回退（`Sources/Resources/ai-adapters.js`，可被 `~/Library/Application Support/UniReader/ai-adapters.js` 覆盖），自检页 `spike/ai-adapter-test.html`（§3）。文本优先、扫描页才发图；上下文前缀模板（§4）。
- 平台：**内置表现在只有 DeepSeek**（`AIProvider.builtin`，用户 2026-08-25 定；DeepSeek 已不分模式）；别家靠外部配置 `ai-providers.json`，§7 里其余平台的网址只是参考、从未实测。
- 网页容器：`WKWebView` 由我们自己持有（`AIPageBox` / `AIWebView.swift`），**不用** macOS 26 的 SwiftUI `WebView` / `WebPage`（它在视图重建时 trap，2026-08-26 崩过四次，§11.7）。每个宿主一份页面、`maxPagesPerHost = 2`（§11.7b）。每个同时可见的面板约 100~110 MB（§11.6 实测）。咨询面板界面 `Sources/Window/AI/ConsultPanelNSView.swift`，浮窗 `AIPanelWindowController`（`Sources/Window/AuxWindows.swift`）。
- 红线（§9）：不接 API key、不爬会话正文回存、注入脚本只含自有代码、webview 不接进 `LANServer`、截图按页重渲染不截屏幕、snip overlay 不碰 `contentBody`。
- 状态：S1–S5 都「已实现」，各自「待真机验证」「待用户实测」的字样照原文保留（§10、§11.x）；S6（视口 / 整页 / 文本优先的其余形态、其他平台铺开）原文未标完成。
- 测试：`spike/ai-thread-store-test.swift`、模块测试 `PageSnipTests`（原 `spike/page-snip-test.swift`）、`spike/ai-adapter-test.html`，内存量法 `scripts/ai-mem.sh`。
- 各端：只有 macOS，安卓 / 网页 / 服务器都没有；payload 按跨端可读设计。

**文档结构**：§0–§10、§12 是方案、契约与未决项（留在本文件）；§11.x 是各步落地记录与踩坑，已挪到 [records/AI-PLAN.md](records/AI-PLAN.md)，本文件里只留各节标题和指向。

### 核对发现（待用户确认）
- §11.7、§11.7b 原先误粘贴了两遍（逐字相同），2026-12-01 已删掉第二份；两份「11.6」以 2026-08-26 实测那份为准，「⚠️ 还没实测过」那份是实测前的草稿，已在 records 里标注、留作量法参考。
- §12 待办里「`REQUIREMENTS.md §1.2` 的 kind=1 定义改写」实际已完成（`REQUIREMENTS.md` 第 96 行已改）；「首批 provider 清单」已被「只留 DeepSeek」取代。2026-12-01 已在 §12 勾掉这两项。
- §8「浮窗是主形态」「Inspector 只放 AI 会话列表」：浮窗与内置形态在 AppKit 重写时的去留见 `APPKIT-REWRITE-PLAN.md §9.2`，当前网页 AI 整体停用，§8 只作历史设计。

---

## 0. 技术底座（已核 SDK swiftinterface，非凭印象）

macOS 26 有原生 SwiftUI `WebView` + `WebPage`，**不需要 NSViewRepresentable**：

| 能力 | API | 用途 |
|---|---|---|
| JS 注入 + JS→原生通道 | `WebPage.Configuration.userContentController`（公开）→ `WKUserScript` / `webkit.messageHandlers` | 适配器脚本、选区回传、SPA 路由回传 |
| 原生→JS | `WebPage.callJavaScript(_:arguments:in:contentWorld:)` | 塞附件、填提示词；**必须指定 `WKContentWorld.page`**，否则页面 React 拿不到我们造的对象 |
| UA 伪装 | `WebPage.customUserAgent` | Google 系登录 |
| 状态观察 | `webPage.url` / `.title` / `.isLoading` / `.navigations`（Observable / AsyncSequence） | 会话 URL 捕获、标题、失效检测 |
| 自定义 scheme | `Configuration.urlSchemeHandlers` | 备用资源通道（首版不用） |
| 右键菜单 | `.webViewContextMenu { info in … }` | ⚠️ `WebView.ActivatedElementInfo` **只有 `linkURL`**，拿不到选中文字 → 选区必须靠注入脚本回传 |

**与红线的关系**：「阅读区纯 SwiftUI，严禁 AppKit 视图」管的是阅读区。AI 面板在独立浮窗，且用的就是原生
SwiftUI 组件，不违红线，也不要为了它去包 `WKWebView`。（2026-12-01 核对更正：实际已改成自己持有 `WKWebView`、不用 SwiftUI `WebView` / `WebPage`，原因见 §11.7；上表的 `WebPage` 接口是方案阶段的设想。）

---

## 1. 存储：复用 `note` 表 kind=1，零 schema 迁移

`REQUIREMENTS.md §1.2` 早就预留了「会话笔记（kind=1，预留 AI 对话扩展）」，`TODO.md` 记着未做。直接用它。
好处与「草稿纸笔迹复用 note（kind=4）」完全同一个先例：级联删除、`mergeDocument` 文档合并迁移、
跨端 `SELECT` 全部原样继承，**不用建表、不用改 schema 版本**。

```
note(kind=1, document_id=库文档 id, page/anchor_* = contexts[0] 的页与页内归一化矩形)
payload JSON:
{
  "provider": "chatgpt",
  "url": "https://chatgpt.com/c/<uuid>",
  "title": "…",                       // 取 webPage.title
  "state": 0,                          // 0 正常 / 1 疑似失效
  "contexts": [                        // 发过去的东西，按时间顺序
    {"kind":"region","page":12,"rect":[x,y,w,h],"sent_at":"…"},
    {"kind":"page","page":13,"sent_at":"…"},
    {"kind":"quote","page":13,"rect":[…],"text":"…","sent_at":"…"}
  ],
  "last_opened_at": "…"
}
```

- **`contexts[0]` 就是「第一张图」**，它的 page/rect 直接写进 note 的列 → 页面图钉的位置、
  以及从这个会话回填笔记时的锚点，全都取它，不用另建表。
- ⚠️ **要改 `REQUIREMENTS.md §1.2` 那一行**：kind=1 的定义从「消息数组 + 锚点」改成「外链会话 + 上下文列表」。
  别让同一个 kind 在文档里留两种解释。
- **id 空间**：绑定用**库文档 id**（`note.document_id`），不是窗口会话 id、也不是内容哈希
  （`PROTOCOL.md §4.1` 的三 id 空间警告在这里同样适用）。

### 文字笔记加来源字段（回填用）

`TextNote` payload 加 `source`，旧 payload 无此键 → nil，**零迁移**（与 `type_id` 完全同一个先例）：

```json
"source": {"kind":"ai","provider":"chatgpt","url":"…","thread_id":"<会话 note.id>","at":"…"}
```

于是笔记能点回原会话，也能筛「哪些笔记是 AI 来的」。可选再内置一个 AI `NoteType`
（`quote.bubble` 已在 `NoteType.iconCandidates` 里），但真源仍是 `payload.source`。

---

## 2. 会话绑定

### 两段式提交（新会话在发第一条消息前没有 URL）

ChatGPT 新对话停在 `/`，发出去才 `history.replaceState` 到 `/c/<uuid>`；其余家同理。所以：

1. 用户从某个阅读位置发起 → 建 **pending 绑定**（记住文档 id + contexts[0]），不落库
2. 监听 URL 变化，匹配该 provider 的**会话 URL 正则**才 commit 落库
3. 双保险：`webPage.url` 观察 **+** 注入脚本 hook `pushState/replaceState/popstate` 回传
   （SPA 路由不保证产生 navigation 事件）

### 失效检测

打开一个已绑定会话后，落地 URL 不匹配正则（被重定向回首页/登录页）= 会话已删或掉登录 →
标 `state=1`，UI 上显示为「疑似失效」。**不要静默**。

### 三个反向入口

- **页面图钉**：同草稿纸图钉的做法（`render.ts drawPadPins` 的 Mac 侧对应物），
  形状必须和「文字笔记圆形蓝底」「草稿纸圆角方片」一眼区分
- **Inspector 笔记页**新增一段「AI 会话」列表（平台图标 + 标题 + 页码 + 时间 + 失效标记）
- **浮窗顶部上下文条**：显示当前会话绑到哪本书哪一页 + 已发送内容的缩略图列表

---

## 3. 发送：JS 适配器三级回退

### 🔴 不走系统级模拟 ⌘V

CGEvent 全局注入要辅助功能授权，而且焦点不在输入框就粘到别处。一律走 JS，且**都在 `WKContentWorld.page`**：

1. **`input[type=file]` + `DataTransfer` 塞 `File` + 派发 `change`** —— 最稳，主流平台都有隐藏 file input
2. **合成 `dragenter/dragover/drop`**（带 DataTransfer）
3. **合成 `ClipboardEvent('paste')`**

### 🔴 图片进 JS 不用 `fetch(dataURL)`

站点 CSP 的 `connect-src` 会挡。用 `callJavaScript(arguments:)` 把 base64 当**参数**传进去，
JS 里手工 `atob` → `Uint8Array` → `Blob` → `File`，全程不发任何请求。
（注入的 user script 本身不受站点 CSP 约束，但页面内的 fetch 受。）

### 文字注入

- `textarea` 是 React 受控组件，直接改 `.value` 无效 → 用原生 setter + 派发 `input`
- contenteditable / ProseMirror → `document.execCommand('insertText')`

### 自动发送默认关

填好内容让用户自己按发送键：对 ToS 友好，也避免被 Cloudflare 判成 bot。
「框选后自动发送」做成设置项，默认关。

### 适配器配置：内置为主，外部可覆盖

- **内置一份**（app 资源里的 JSON/JS），**同时支持外部文件覆盖**（工作区外，放用户配置目录），
  站点改版时不用重编译发版就能救
- 当前只用内置配置；外部通道先留着不宣传

### 🔴 适配器会腐坏 → 必须配套本地自检页

第三方站点没法写 spike 测试。做 `spike/ai-adapter-test.html`：本地 HTML 里摆三种目标
（隐藏 file input / 拖放区 / 粘贴监听区），跑同一份适配器脚本，三条链路各出一个 PASS/FAIL。
站点坏了能一分钟判断是**脚本坏了**还是**站点变了**。这是这个功能唯一能自动化的验证。

---

## 4. 发什么：四种截取形态 + 文本优先

| 形态 | 来源 | 备注 |
|---|---|---|
| **框选区域** | 新增 snip 手势（见 §5） | **最高频**，框一个公式/图表问 |
| 整页 | `PageRenderer` / `PageBitmap.render` | 已有 |
| 当前视口 | 视口矩形 → 同 snip 的渲染路径 | |
| 选中文字 | 已有 PDFKit 选择引擎 | quote |

**文本优先**：页面有文本层就直接发文字（PDFKit 已有），扫描页才发图（PaddleOCR 结果可一并带上）。
省 token，模型识别率高一个档次。

**图片规格**：长边 ≤ 2000px、JPEG q0.85。平台会二次压缩，发整页 PNG 只是白白慢。

**上下文前缀模板**（成本几乎为零，收益明显）：`{title} / p.{page} / {chapter}`（TOC 已有）/ `{quote}`，
用户可编辑。没有书名页码的裸截图，模型答得明显差。

---

## 5. 框选截图（snip）——「一定要方便」

### 入口三条

| 入口 | 手势 | 场景 |
|---|---|---|
| **⌥ 拖**（主入口） | 任何 `pointerTool` 下按住 ⌥ 拖 = 临时矩形截取，松手自动回原工具 | 零切换成本（Preview 的 ⌥拖矩形选择先例）|
| 常驻工具 `.snip` | `PointerTool` 加第 4 态，PenRack 加一枚按钮，快捷键 `s` | 连续截多块 |
| 右键菜单 | 「发送本页到 AI」/「问 AI（选中文字）」 | 不用框 |

- **⌥ 在阅读区没被占用**（只在 `ReaderSurface+Zoom.swift:228` 的滚轮守卫里出现），⇧ 已被尺子占了
- 快捷键 `s` 在三端约定（`e`/`1`~`9`/`n`/`b`/`v`/`l`/`i`/`t`）里是空的

### 🔴 截图质量：不截屏幕，按页重渲染

缩小状态下屏上的页位图本身就是低分辨率的，直接截屏发过去小字全糊。正确路径：

```
视口矩形 → 逐页求交 → 每页得「页显示坐标 subRect(pt)」
        → PageBitmap.renderTile(page:subRect:scale:)   // Sources/App/PageBitmap.swift:46，签名正好对上
        → scale = max(2, 目标像素宽 / subRect.width)，长边上限 2000px
跨页 → 各页切片纵向拼接（页间留 8px 分隔）
```

**不用新写渲染 API**。另外：**夜间反色不能进截图**（发给模型要原始白底黑字）。

### 手势与视觉

- 拖出矩形：区域外半透明压暗 + 1px accent 描边 + 实时尺寸/页码角标；Esc 取消
- 跨页允许（截图是像素，不受「仅页内」的笔迹语义约束）；**锚点取起始页**
- 松手 → 立即执行默认动作 + 右下角短暂 toast（缩略图 +「已加到 ChatGPT」+「改发…」+ ⌘Z 撤销）

### 默认动作

**附加图片 + 填入上下文前缀 + JS 聚焦输入框，不自动按发送。**
JS 的 `.focus()` 不抢窗口焦点（用户还在读书）。「框选后自动发送」设置项默认关。

- 目标会话 = 浮窗当前**激活会话**；没有 → 按当前 provider 新建 + pending 绑定到本次矩形
- 浮窗没开 → 自动开（可设为后台开、不抢焦点）；未登录 → 截图进「暂存区」并提示登录，别丢

### 实现位置（照 lasso 的模子）

新开 `Sources/Views/ReaderSurface+Snip.swift`：一个 `DragGesture` 按 `pointerTool` 门控，
与 `dragSelectGesture` / `localInkDragGesture` / `lassoGesture` 同挂容器、互斥门控。
**只画 overlay，不碰 `contentBody`**（`PDF-VIEWER-REBUILD-PLAN.md` 的零闪烁纪律）。

---

## 6. 回填笔记（webview 右键 → 文字笔记）

1. **选区靠注入拿**：`ActivatedElementInfo` 只有 `linkURL` → 注入脚本监听 `selectionchange`/`mouseup`
   → `webkit.messageHandlers.unireader.postMessage({sel})` → Swift 侧 `@State lastSelection`
   → `.webViewContextMenu` 的菜单项读它
2. **锚点** = `contexts[0]` 的 page + rect（正是 note 的 page/anchor 列）。
   contexts 为空（纯文字提问的会话）→ 回落到「创建会话时的阅读位置」，**别丢**
3. **内容原样存 Markdown**（含公式/代码），payload 带 §1 的 `source` 字段

---

## 7. 平台与登录

### provider 配置项（内置 JSON）

```
{ id, 显示名, 图标, homeURL, 会话URL正则, 适配器id, customUserAgent? }
```

**2026-08-25 用户拍板：内置表只留 DeepSeek**（「先只做 deepseek，我目前也只用 deepseek」）。
S2 的会话绑定与 S3 的发送适配器都只对它做，不摊薄。

DeepSeek 的两条 URL **已实测核对**：

```
首页  https://chat.deepseek.com/
会话  https://chat.deepseek.com/a/chat/s/66ecab55-6b60-4b56-8e92-39cb9e95c0e5
正则  ^https://chat\.deepseek\.com/a/chat/s/[0-9a-fA-F-]+
```

### 其他平台（参考，未实测，**不在代码里**）

想加就写外部配置（面板「更多 → 在访达中显示配置文件…」先导出模板再改）。下表的会话 URL 形态
**一条都没实测过**，照抄前务必自己发一条消息核对地址栏——所以它们留在文档里而不是内置表里，
免得被当成「已支持」：

| id | home | 会话 URL 形态（待核） | 备注 |
|---|---|---|---|
| chatgpt | `https://chatgpt.com/` | `/c/<uuid>` | 清数据要带 openai.com / auth0.com |
| kimi | `https://www.kimi.com/` | `/chat/<id>` | |
| qwen | `https://chat.qwen.ai/` | `/c/<uuid>` | |
| doubao | `https://www.doubao.com/chat/` | `/thread/<数字>` | |
| claude | `https://claude.ai/` | `/chat/<uuid>` | |
| grok | `https://grok.com/` | `/chat/<id>` | |
| gemini | `https://gemini.google.com/app` | `/app/<hex>` | Google 常拒 WKWebView 登录，需整条 Safari UA，仍可能不行 |

### 登录态

- `WKWebsiteDataStore.default()` 持久化 cookie；非沙盒落 `~/Library/WebKit/tech.xvanturing.UniReader`
- **面板是全局唯一浮窗**（`Window` scene，不是 `WindowGroup`），**每家平台一个 `WebPage`**，
  共享 `WKWebsiteDataStore.default()`。
  ⚠️ 这一条 2026-08-25 实现 S1 时改过：原先写的是「每个阅读窗口一个 WebPage」，那是给
  Inspector 内嵌准备的；改成单浮窗后每家一个页面就够，还顺带绕开「一个 WKWebView 不能
  同时挂两个视图」这条硬约束
- 每平台一个「清除登录数据」入口
- ⚠️ **Google 系（Gemini）大概率拒绝 WKWebView 登录**（"此浏览器可能不安全"）。
  `customUserAgent` 伪装 Safari 试一次，**不行就放弃该平台**（2026-08-25 用户拍板）

### 代理

走系统代理，**不内置代理设置**。

---

## 8. 浮窗形态与生命周期

- **浮窗是主形态**（`Window` scene，可置顶、记住尺寸位置）。UI 要认真做——不是塞个 webview 就完事：
  顶部上下文条（绑定的书/页 + 已发缩略图）、平台切换、会话列表入口、加载进度、失效提示
- Inspector 里只放「AI 会话列表 + 快捷发送」，不放 webview
  （`.inspectorColumnWidth(max: 400)` 对聊天太窄）
- **内存**：每个同时可见的面板 ≈ 100~110MB（实测，§11.6）；不可见的那份进程似被 WebKit 回收
- **teardown 纪律延用 `REQUIREMENTS.md §8.1`**：`onDisappear` 里显式把 `WebPage` 置 nil，别等 ARC。
  它不持 PDF 文件句柄（不影响弹移动硬盘），但内存和网络连接会一直挂着

---

## 9. 红线

- **不接 API key**，不做本地模型调用
- **不爬会话正文回存**：只存 URL + 用户手动回填的片段。扒 DOM 站点一改就废，ToS 也更灰
- **注入脚本只注入自有代码**，不碰凭证，不向任何自有服务器上传
- **AI webview 绝不接进已有的 LANServer**（那是给平板的局域网通道）
- **截图按页重渲染，不截屏幕**；夜间反色不进截图
- **snip overlay 不碰 `contentBody`**（零闪烁纪律）

---

## 10. 落地顺序

| 步 | 内容 | 验收 |
|---|---|---|
| S1 | 浮窗 + provider 内置配置 + 登录态持久 + UA | ✅ 已实现（2026-08-25），**待真机验证**：能登录、能正常聊、置顶/清数据/外部配置各按一次 |
| S2 | 会话绑定（note kind=1 + Inspector 列表 + 失效检测） | ✅ 已实现（2026-08-25），`spike/ai-thread-store-test.swift` 41/41；**页面图钉挪到 S2b 未做**；待真机验证 |
| S3 | 发送适配器：三级回退 + `spike/ai-adapter-test.html` | ✅ 已实现（2026-08-25），自检页 13/13；⚠️ 唯一有外部腐坏风险的一步，DeepSeek 真站待验 |
| S4 | 框选截图 snip（⌥拖 + `.snip` 工具 + 重渲染 + toast） | ✅ 已实现（2026-08-25），`spike/page-snip-test.swift` 34/34（2026-12-06 迁成模块测试 `PageSnipTests`）；截图清晰度与跨页拼接待真机 |
| S5 | 右键回填笔记（选区回传 + `source` 字段） | ✅ 已实现（2026-08-26），spike 扩到 53/53 |
| S6 | 其余截取形态（视口 / 整页 / 文本优先）+ 其他平台铺开 | |

**S3 单独一个自检页**，别和其他步骤混着验。

---

## 11. S1 已实现（2026-08-25）

> 本节全文已挪到 [records/AI-PLAN.md §11](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.1 S2 已实现（2026-08-25）

> 本节全文已挪到 [records/AI-PLAN.md §11.1](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.2 S3 + S4 已实现（2026-08-25）

> 本节全文已挪到 [records/AI-PLAN.md §11.2](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.3 S5 已实现（2026-08-26）

> 本节全文已挪到 [records/AI-PLAN.md §11.3](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.4 面板快捷键修复（2026-08-26）

> 本节全文已挪到 [records/AI-PLAN.md §11.4](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.5 吸附 + 内置模式（2026-08-26）

> 本节全文已挪到 [records/AI-PLAN.md §11.5](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.7 🔴 webview 的生命周期归我们自己管（2026-08-26，崩四次后的定案）

> 本节全文已挪到 [records/AI-PLAN.md §11.7](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.7b 每宿主一份页面（原 11.7，仍然有效）

> 本节全文已挪到 [records/AI-PLAN.md §11.7](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.6 webview 内存实测（2026-08-26）

> 本节全文已挪到 [records/AI-PLAN.md §11.6](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.6 ⚠️ webview 内存：还没实测过

> 本节全文已挪到 [records/AI-PLAN.md §11.6](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 11.8 划字发送 + 等页面就绪再投递（2026-09-06）

> 本节全文已挪到 [records/AI-PLAN.md §11.8](records/AI-PLAN.md)；现状见文首「现状摘要」。


## 12. 待办与未决

- [x] ~~DeepSeek 模式切换~~ —— 2026-09-06 落地，见 §11.8「DeepSeek 模式」。**真机待验**（§11.8 第 5 条）
- [x] ~~首批 provider 清单最终确认（S1 内置八家，ChatGPT + DeepSeek 优先跑通 S3 适配器）~~（2026-12-01 核对更正：内置表现在只有 DeepSeek，见 §7；此项已被取代）
- [ ] `threadPattern` 各家会话 URL 正则**必须在 S2 逐条实测核对**（写错 = 绑定永远不 commit 的静默失效）
- [x] `REQUIREMENTS.md §1.2` 的 kind=1 定义改写（2026-12-01 核对：已改，见该表「AI 会话绑定」一行）
- [ ] snip 快捷键 `s` 是否要同步进三端约定（安卓/web 端本版不做，暂不占位）
- [ ] 「暂存区」（未登录时截图先存哪儿）的形态
