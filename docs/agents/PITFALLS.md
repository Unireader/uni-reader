# 关键坑 — 实测踩过的坑全文

从 `AGENTS.md`「结构要点」拆出的全部「关键坑」条目（2026-09-26 拆分）。主文件红线一节留了最硬几条的浓缩版；动手改对应模块前先读这里全文。

## Markdown 笔记 / 引擎

> 🔴 **2026-12-02 引擎换成自家的 markdown-engine-native**（Rust 核心 + Swift 包 `MarkdownEngineNative`，`BUILD-DETAILS.md`「markdown-engine-native」）。
> 下面「换引擎之后」是新接法的坑；再往下凡是讲 `swift-markdown-engine`（`NativeTextView`、TextKit 2、`RaTeXBridge` / SwiftMath、
> `NSHostingView` 托管、`onLinkClick` 捕获一次、表格覆盖层…）的条目都是**旧引擎的历史**，留着备查，新代码里已经没有那些东西。

### 换引擎之后（2026-12-02 起）

- 🔴 **引擎包按本地路径引用，Xcode 解析包时预编译库就得在**：`build/mdcore/src` 不在、或 tag 换了没重编，xcodegen / xcodebuild 直接解析失败。
  任何编译前先 `bash scripts/build-mdcore.sh`（没改动时一两秒）；它不能放进 Xcode 的编译前脚本阶段（那时包早解析完了）。
- 🔴 **编辑区 `MarkdownEditorView` 不是 `NSText`**：按「焦点在不在能打字的地方」判断时要算上它（编辑区与只读正文）和网页（`WKWebView` 也不是 `NSText`），
  否则在笔记 / 网页里打 `e` `b` `1` 会被阅读区当成换工具、⌘Z 撤到阅读区的笔迹上。2026-12-09 起只有一处判断：`NSWindow.typingHasFocus`
  （单键）/ `undoBelongsToText`（撤销；Markdown 编辑区自己接 `undo:`，到不了窗口），在 `Reader/EditSurface.swift`，阅读窗口 `ReaderNSWindow` 用。
- 🔴 **`NSWindow` 自己接 `undo:` / `redo:`**（用窗口的 `undoManager`，`spike/responder-chain-probe.swift` 实测）：菜单项走响应者链时撤销停在窗口、
  落不到窗口控制器，焦点在窗口本身就是灰的。所以撤销在 `ReaderNSWindow` 里接（焦点在文字框 / 网页里照系统的来，否则归 `EditSurface`），
  剪切等五项才落到 `ReaderWindowController`（清理方案第 67 项）。
- 🔴 **引擎里的 bug 曾经能把整个 App 带走**（2026-12-02，v0.4.0）：Rust 核心 panic 跨不过 C 接口，进程直接 abort——
  当时是解析裸网址时按字节切 `http://`，切到汉字中间（正文里有「wiki 链接」就崩，打开一段 Agent 会话历史时撞上）。v0.4.1 起
  引擎每个 C 入口都兜住（出错返回默认值，解析出错整篇按纯文字、某块排版出错只这一块按源码显示）。崩溃报告里看到
  `md_*` + `panic_cannot_unwind` 就是这一类：拿原文用 `spike/agent-history-replay.swift` 复现（panic 原因打在 stderr），报给引擎会话。
- **右键菜单按点中的位置加项**：`menuCustomizer` 的第二个参数 `MDMenuContext.position` 是点中的源码位置（v0.4.0 起；v0.3.0 只给菜单，
  当时读 `NSApp.currentEvent` 换算，已去掉）。注意它是插入位置，点在一段的最后一个字上时等于这段的结尾（`NSMaxRange`）。
- **习题高亮的位置按源码数**（`StaticMarkdownView.plainText` = 去掉结尾空白的源码）：旧引擎是按「显示出来的文字」数的，
  同样的字出现在公式 / 链接地址里时，旧数据里的「第几处」可能对不上一格。

### 旧引擎（swift-markdown-engine，2026-12-02 前）

- 🔴 **宽表格覆盖层先设 frame 后登记 → 编辑单元格时无限递归**（2026-11-24 崩溃，引擎 `0.15.0-xvan.12` 修）：有阅读宽度（`readingWidth`，表格走 breakout）时，
  单元格写回让表格源码变了，`cellFrame` 找不到新源码的覆盖层就同步重排；重排给**新**覆盖层设 frame 时它还没进 `wideTableOverlays`，
  设 frame 让它的滚动视图重排、发 bounds 变化通知 → `contentDidScroll` → `layoutTableCellEditor` → `cellFrame` 又找不到 → 再重排……直到栈溢出。
  修法：先登记 / 换图、最后设 frame + 防重入（重排期间推迟编辑框定位、`layoutTableCellEditor` 不嵌套）。
  🔴 引擎测试里**不开阅读宽度复现不出来**（不走 breakout 就没有那次通知），回归测试 `growingAWideTableRowWhileEditingDoesNotRecurse` 两种都跑。
  教训：凡是「改 frame 会触发通知、通知回调又读自己这份状态」的地方，状态先写完再改 frame。
- 🔴 **正文视图（TextKit 2）一被问 `layoutManager` 就整体降级成 TextKit 1**，之后引擎自己画的东西全没了：公式图、列表圆点、表格（只剩空位），滚动也坏。
  2026-11-14 用户报「来回点表格单元格后 LaTeX、表格、动画都不见、页面不能滚动」，就是 TODO 第 0 条「编辑单元格时整张表不画出来」的真身。
  根因：引擎单元格编辑框打开时用 `editor.characterIndexForInsertion(at:)` 算光标，AppKit 按窗口坐标解析、落到下面的正文视图上去取它
  `textContainer.layoutManager` → 降级。修法：编辑框用自己的 `NSLayoutManager` 算（`TableCellEditorView.caretIndex(at:)`，fork 分支 `fix/cell-caret-textkit1`）。
  🔴 **无界面的 `swift test` 复现不出来**（窗口没上屏，AppKit 不走按窗口坐标找视图那条路）；查这类问题用引擎 Demo +
  `NSTextView.willSwitchToNSLayoutManagerNotification` 观察者把调用栈写进文件（这次就是这么一次抓到的）。
  任何新代码别在正文视图上碰 `layoutManager` / `textContainer.layoutManager`，也别在叠在正文上的 TextKit 1 视图上调按点找字符的系统方法。

- 🔴 **渲染成整块的表格 / 公式块，选区不许停在它中间**（2026-11-12 用户截图：从表格下面往上拖选，一块错位的底色盖住右半张表和下面几行）。
  引擎把表格源码在文本里压成零宽，只留一个被拉宽成整张表的锚点字符；拖选终点落在表上时，系统按「点在这个字符的左半 / 右半」定在它前后，
  选区就从表格中间开始。引擎 fork 改成选区（非空）一伸进这种块就扩到整块（`NativeTextView+RenderedBlockSelection.swift`，
  重写 `setSelectedRanges`，鼠标拖选、⇧方向键都走它）；插入点不动（点进表格照旧开单元格编辑）。只认「渲染图 + 源码隐藏」的块，
  源码露着的（`.visibleSource`）不管。测试 `RenderedBlockSelectionTests`。🔴 合成鼠标拖选（`postEvent` + `mouseDown`）在 `swift test`
  里能跑通但会让测试进程提前退出，别写成测试，手工探针验证。
- 🔴 **行内公式附件的基线：`bounds.origin.y = -baselineOffset`**（2026-11-12 离屏样张：公式整体飘在字上面）。SwiftMath 给的
  `LatexRenderResult.baselineOffset` 是公式在基线**以下**的深度（正数），`NSTextAttachment.bounds.origin.y` 是相对基线**往上**的偏移，
  照抄成正值就把公式抬高两倍深度。引擎表格单元格里一直是正值（表格里的行内公式偏高、行也被撑高），fork 同日一起改了。
- **表格样式 `TableAppearance`（fork，2026-11-12）**：`.grid` 默认（Perch 用），`.rounded` 本 App 打开。格子位置（`TableGeometry`）在出图时记下，
  单元格编辑框照它摆、内边距与表头字体跟样式走（`TableAppearance.Metrics` 一处定，画图 / 编辑框都读它）；宽表格的横向滚动层把裁剪区
  调成正好表格高（滚动条那一条比滚动条本身高几点），再给它的图层设圆角 + 裁边——别用图层遮罩（`layer.mask`）：可滚动区域的图层坐标
  随滚动偏移，遮罩位置要跟着算，而且离屏截图（`cacheDisplay`、`CALayer.render(in:)`）都不画遮罩，样张里看不出对错。
  验圆角就读角上的像素（`CALayer.render(in:)` 画圆角裁边）。
- **拖动改宽度（fork，2026-11-12）**：宽度 0.2 秒内连着变 = 正在拖（分隔条、窗口、SwiftUI 逐帧给宽度都算），拖动中：没人用「代码块选中」
  就不为它整篇排版（原来每帧 `ensureLayout(documentRange)`，占 73% 采样）；整页编辑器按宽度比例估总高度、只排露出来的部分；
  `.fitsContent` 且底边在视口外的，只排到视口底再按字数比例估剩下的；停手 0.15 秒精确排一次。表格**不走**省事路径——拖动中每帧
  按新宽度重画（原作者的测试要求；缩放旧图只省 1ms，用户定去掉）。测试：引擎原有的 `TableWidthChangeRestyleTests` 全过即可。
- **只读按段接口 `MarkdownDisplayRenderer`（fork，2026-11-12）**：给只显示不编辑的地方（Agent 面板、习题）用，解析同编辑器（`DocumentAST`）。
  段内换行输出 U+2028（换成 `\n` 会变成新段落、吃段距）；行内公式附件带 `sourceAttribute`（`$…$` 原文），复制时换回；`[[…]]` 的 `.link`
  是 `x-markdown-wiki:` 开头。用法见 `ACP-AGENT-PLAN.md §19`。
- **选中高亮是系统私有视图画的（fork，2026-11-13）**：TextKit 2 的选中色由 `_NSTextSelectionView` 里的一行行子视图画，**不经过** `drawBackground(in:)`
  （改它没用，实测）；行的位置来自 `NSTextLayoutManager.enumerateTextSegments(type: .selection)`。所以引擎的 `NativeTextView.init(frame:)`
  手工建 TextKit 2（容器宽 = frame 宽、跟随视图宽、高 1000 万，同 `NSTextView(frame:)`），换上 `MarkdownTextLayoutManager` 改这一种分段；
  系统调用时带 `.rangeNotRequired`（不给范围），要认出是哪段字得自己去掉这个选项。`NSTextLayoutManager` 对内容管理器是弱引用，视图要自己留着 `NSTextContentStorage`。
- **表格图片是显示时才画的**（`NSImage(size:flipped:drawingHandler:)`），颜色按画的时候的外观取。🔴 **要它画得不一样，就出一张新图，别改同一张再叫重画**
  （2026-11-13 用户实测踩到）：编辑框第一版在同一张图上改「藏哪一格」、`recache()`、把同一张图重新设给宽表格的图片视图、让窄表格那一行重新排版——
  屏幕上的图一直落后一步（刚打开叠字、换格后上一格空白），一打字整张重画成新图就对了。现在 `hiddenCell` 是出图时定的、算进缓存键，
  编辑框打开 / 换格 / 关闭时走拖动改宽度那条重画（`rerenderTablesForCellEditor` → `restyleTablesForWidthChange` + `updateWideTableOverlays`）。
  🔴 **离屏测试看不出这类问题**：`cacheDisplay` 会让每个视图当场重画，连 `CALayer.render(in:)` 读到的也是对的；「屏幕上没更新」只能靠用户实测，
  或者在测试里断言「换了一张新图」（`RenderedBlockSelectionTests` 就是这么验的）。
- **`NSTextView` 不调 `updateLayer`**：它用 `draw(_:)` 画，`updateLayer` 里设的图层边框颜色永远不生效，边框是 CALayer 默认的黑色（单元格编辑框原来就是这样）。
  图层属性在初始化 / `viewDidChangeEffectiveAppearance` 里按 `effectiveAppearance` 显式设。
- **文字视图上面的小控件拿不到光标**：`NSTextView` 每次鼠标移动都设一次输入竖线，子视图的光标区域会被盖掉；要在 `NativeTextView.mouseMoved`
  里先认出指针在控件上、直接设对的光标并跳过 super（复选框、宽表格滚动条、表格手柄都是这样）。
- **中文表格的列宽（fork，2026-11-13）**：列的最小宽度 = 最长的不能断开的一段。原来只在空格处断，中文整句算一个词 → 中文表格一律横向滚动。
  现在中日韩文字旁边按 Unicode 换行规则也算断点（`MarkdownStyler.cjkLineBreakOpportunities`，`CFStringTokenizer` 的断行单位），
  两边都不是中日韩文字的断点不算——别换成「全部按 Unicode 规则断」：那样网址会在 `/` 处断、`well-know-` 在连字符处断，英文表格的排法跟着变。

- 🔴 **`[[` 候选列表要方向键 / 回车 / Esc，必须给 `NativeTextViewWrapper` 传一个能写的 `isWikiLinkActive:` 绑定**（2026-11-12 用户报「不能用方向键选择」）。
  引擎只在这个状态为真时才把 ↑↓ / 回车 / Esc 交给 `onInlinePreviewKey`；不传就是它的默认 `.constant(false)`，它写不进去，
  键全归编辑器挪光标——`onInlinePreviewKey` 接了也白接。11-10 做候选列表时就漏了，一直没人发现。App 侧存在 `NoteLinkCompleter.wikiActive`，
  回归测试 `spike/note-link-complete-test.swift` §4。

- **`onLinkClick` 只捕获一次**（2026-09-20 实测）：`NativeTextViewWrapper` 在 `makeCoordinator()` 里把它存进
  协调器，而 `updateNSView` 刷新了另外五个回调（`onCaretRectChange` / `onBuildContextMenu` /
  `onInlineSelectionChange` / `onInlinePreviewKey` / `onCodeBlockSelectionChange`）**唯独不刷新它**。
  所以绝不能「先传个空闭包占位、建完 `NSHostingView` 再换 `rootView`」——首次渲染只要发生在换之前，
  协调器就永久攥着那个空闭包，点链接静悄悄什么都不发生。做法见 `MarkdownDocView.LinkRelay`：
  传一个**身份固定**的中转闭包进去，目标随后再填。
- Markdown 引擎升级前后的重排代价回归：跑 `spike/markdown-relayout-cost.swift`，见
  `docs/agents/BUILD-DETAILS.md`「第三方包」。
- **代码着色绝不能让 highlight.js 猜语言**（2026-10-05 实测）：`hljs.highlightAuto` 把 190 多种语言挨个试，
  60 行要 0.35~0.6 秒、卡主线程；写了语言的约 0.35ms/行。引擎自带的桥接层（`MarkdownEngineCodeBlocks` 的
  `HighlighterSwiftBridge`）在「没写语言」和「不认识的语言」时都退回去猜，所以不用它，Agent 面板与 Markdown 笔记共用自己的
  `AgentCodeHighlighter`（直接依赖 HighlighterSwift）。引擎只把**闭合了**的围栏当代码块，流式时还在长的那块
  不会来问着色器，每块只在闭合那一刻着一次。
- **代码块底色必须不透明**（同日）：引擎在代码块整行画一遍 `backgroundColor()`、TextKit 又在字形底下按
  `.backgroundColor` 属性画一遍，半透明会叠出一道道深色条；它还按 RGB（容差 0.03、不看透明度）比这个颜色
  来认哪几行是代码块。`textBackgroundColor` 在 Tahoe 深色下和面板底几乎同色、纯白在浅色白面板上看不见。
- **代码块底色一不透明，引擎的两处选中毛病就露出来**（同日用户截图，引擎 fork `0.13.0-unireader.2` 修掉）：
  ① 整行底色按偶奇规则挖掉选区，但每段选区都被拉到整段高度，一行代码折成两行时两块挖空重叠、互相抵消，
  底色盖住了选区——改为每块只盖自己那一行、首末行才贴到底色上下边；② 围栏 ``` 与语言名只靠透明色隐藏，
  选中时系统按「选中文字色」重画就露出来——改为同其他标记一样按近零字号隐藏。App 这边绕不干净：
  把 `selectedTextAttributes` 去掉字色能保住围栏与语法颜色，但字形底下的代码底色又会盖住选区（离屏实测）。
- **行内公式 `$…$` 不渲染、显示成源码，先查是不是这两个原因**（2026-10-07 用户截图，引擎 fork `0.13.0-unireader.3` 修掉）：
  ① 公式里有 `\,` `\{` `\|` 这类「反斜杠 + 标点」：引擎先认 Markdown 转义再认公式，转义占掉的字符让整条公式作废，
  反斜杠还被藏起来（截图里是 `,dx`）——改为认转义时整段跳过合法的 `$…$`；② `$u(x,y)$` 这类没有运算符的
  内容被防误判规则（`$50` 这类价格不算公式）拒掉——改为整段是「字母名 + 括号参数」的也算公式。用户最初以为是
  「加粗里的公式不认」，其实加粗不影响：先查内容。另外公式结尾的 `$` 原先只靠透明色隐藏、保留正文字号
  （给整行只有公式时撑住基线），选中时被系统按选中文字色重画、压在后一个字上——改为缩小字号隐藏，
  再给它一个「正文下行高度」的负基线偏移顶替原来的作用（引擎 `InlineLatexHiddenSourceTests` 量基线与行高）。
  🔴 引擎里任何「隐藏的源码字符」都要按近零字号隐藏，只设透明色一选中就会露出来（这是第二次栽在这上面）。
  同日又修了三处（`0.13.0-unireader.4`）：③ `$y'$` `$y''$` 带撇号、`$0$` 纯数字也被防误判规则拒掉；
  ④ **一条漏认，后面整句错配**：漏认那条的结尾 `$` 会当成开头，跨着中文句子配到下一个 `$`，把中文与里面的 `**` 当成公式
  （当时 SwiftMath 画不出公式里的中文，只剩一串 `*`）——现在 `$…$` 里有不在 `\text{}` 中的中文就不算公式；
  2026-11-11（`0.14.0-xvan.9`，用户报习题题干 `若$[X]_补$=…` 显示源码）放宽为：写在下标 / 上标（`[X]_补`、`x_{补码}`）
  或 `\mathrm{}` 里的中文也算，其余位置照旧不算。同时修了「认了也画不出」：SwiftMath **解析时就丢掉所有非 ASCII 字符**
  （西里尔字母、带重音的拉丁字母除外），以前 `\text{且}` 一直是空的；桥接层改为把中文先换成公式里没用到的西里尔字母、
  解析完换回去，由 Core Text 自动换中文字体画。`_补码` 按 TeX 只下标「补」，整个做下标要写 `_{补码}`。
  原样的 Unicode 数学符号（`≤` `×` `α`）同样会被丢掉，这次没处理；
  ⑤ `"特征函数"**（` 加粗结束不了：引擎只把半角标点当标点，`**` 前是半角引号、后是全角括号时判成不能结束。
  🔴 **别改成 CommonMark 原样的 Unicode 标点**——那会让 `的**“特征函数”**是`、`**（注）**1` 这类常见中文写法失效
  （实测造 5376 条中文加粗写法对比：改成 Unicode 标点有 504 条原来能认的不认了）。做法是标点仍只算半角，
  再加「`**` 一侧挨着中文 / 全角标点 / 弯引号 / ——  / …… 时，按挨着空白算」（只放宽不收紧：0 条退步，漏判 1852 → 456）。
  ⑥ 2026-11-11（`0.14.0-xvan.10`，用户报习题选项 `若 $x, y$ 和 $z$ …` 里 `$x, y$` 显示源码）：没有运算符的内容只放行
  「3 个以内纯字母 / 带撇号 / 带括号的函数写法」三种，逗号分隔的变量列表不在其中——加了第四种：两项以上、每项 1~3 个字母
  再跟可选的数字与撇号（`x, y`、`a,b,c`、`x1, x2`、`y', z`），`$5, and $` 这类仍不算。
  ⑦ 2026-11-16（`0.15.0-xvan.5`）：行列式 / 绝对值 `$|A|$` 显示源码——同样是「没有运算符」被拒。
  加第五种：一对（或两对，范数 `||v||`）竖线里只夹一个上面那种运算数或纯数字（`|A|`、`|f(x)|`、`|3|`），`$|ok so|$` 仍不算。
  同日用户又报 `$k|A|$` 显示源码：第五种允许竖线前紧挨一个系数（1~3 个字母或纯数字，`k|A|`、`2|x|`），`$abcd|A|$`、`$ok so|A|$` 仍不算。
  ⑧ 同日：**列表项 / 引用块里的高公式（行列式、分式）压到上下行**——行内公式靠两个隐藏的 `$` 抬高 / 压低基线撑开行
  （`styleInlineLatex`），但列表项和引用块的段落样式把 `maximumLineHeight` 钉成固定行高，行撑不开。改为该行里有 `$…$`
  （`MarkdownASTStyler.inlineLatexRanges`）就不封顶，其余行照旧固定行高。测试 `InlineLatexHiddenSourceTests` 最后一条。
  ⑨ 同日：**表格单元格里的 `$|A|$` 把一格拆成三格**（`转置 $` / `A^T` / `$`）——GFM 拆行在行内解析之前、只认 `\|` 转义。
  fork 改为 `$…$` 里的 `|` 不拆（公式按行内解析同一套规则认，`InlineParser.inlineMathRanges`，所以 `$5 | $10` 照样拆），
  单元格编辑框写回时公式里的 `|` 也不再转义成 `\|`。测试 `MarkdownTableEditingTests`「a pipe inside a $…$ formula」。
  同时给 Agent 的公式规则（`MCPGuidance.math`（原 `MCPTools.mathWriting`））加了一句：表格单元格里的公式不写裸 `|`，绝对值 / 行列式写 `\lvert A \rvert`、
  范数写 `\lVert v \rVert`，其他字面 `|` 写 `\|`——本 App 能兼容裸 `|`，但别的 Markdown 软件按 GFM 照样拆坏。
  🔴 **防误判规则每次只按实际漏认的写法加一种形状**，别整体放宽（比如「没有运算符也算」），否则价格、错配又回来了。
- 🔴 **2026-12-02 起公式排版换成 RaTeX**（引擎 `MarkdownEngineRaTeX` 的 `RaTeXBridge`，KaTeX 兼容，见 `BUILD-DETAILS.md`「RaTeX」）。
  **下面几条 SwiftMath 的坑**（不认的命令、`LatexCompat`、`aligned` 只认两列、`settleBinarySigns`、`mathListToString` 改表格）
  **只对之前的版本有效**，留作历史；`LatexCompat` 已删。现在整条显示源码 = KaTeX 也不认或写错了：`spike/latex-look.swift`
  打印 RaTeX 的报错原因（`RaTeXBridge.parseError`），Agent 写入后 `LatexCheck` 把原因列给它。普查 / 回归：`spike/latex-survey.swift`、
  `spike/latex-regress.swift`（2026-12-02 四个工作区笔记 + 习题共 10800 条，只有 2 条笔误 `\Sigmaxyz` 排不出来）。
  坑：① 桥接层的磁盘缓存与 App 共用（`~/Library/Caches/MarkdownEngineRaTeX`），spike 必带 `CFFIXED_USER_HOME`，否则读到旧图；
  ② 中文在 RaTeX 里按字母 M 的宽度占位（同 KaTeX），CoreText 画时换系统字体，实测连续汉字不重叠；
  ③ 有 3 道习题的 `\lambda` 在数据里已存坏成控制字符 U+001A + `mbda`（JSON 里 `\l` 被当转义），RaTeX 照画成乱码——是数据问题，不是渲染；
  ④ 评估过、放弃的另一条路：SwiftMath 换上游 main（1.7.3 后 14 个月未发版）要自己补三处（行内大运算符放大、`\left…\right` 上的上标位置、
  `\big` 的间距类别），还要把上游默认的 `.readable` 规矩换成 `.tex`、关掉按 label 宽度折行，覆盖面仍不如 RaTeX（`array`、`\xlongequal` 不认）。
- **（2026-12-02 前，SwiftMath）块公式 / 行内公式整条显示源码，而上面几条都不是**：多半是 SwiftMath 不认里面的某个命令，一个不认整条失败
  （2026-10-07 用户报 `\big[`）。查法：`spike/latex-look.swift` 出样张。能一一对应的已在 App 侧 `LatexCompat` 换成同义写法
  （`\big` 一组、`\dfrac`、`\dots`、`\leqslant`、`\lvert`、`\operatorname`、`\iint`、`\pmod`、`\not=`、`\implies`、
  `\boldsymbol`、`\mathscr`、`\varnothing`、`\tag`；测试 `spike/latex-compat-test.swift`）。只能近似的
  （`cases` / `array` / `align` / `gather` / `split` 环境、`\boxed`、`\overset`、`\underset`、`\stackrel`、`\xrightarrow`、
  `\overbrace`、`\underbrace`、`\mathop`、`\limits`）用户定**不做**（2026-12-02 起有变化，见下面「叠字」一段），改为写进给 Agent 的
  规则（`MCPGuidance.math`（原 `MCPTools.mathWriting`））让它别用；2026-11-17 起 MCP 写入类工具成功后再实测一遍（`LatexCheck`，`MCPCatalog.afterWrite`）：
  这次传进来的文字里排不出来的公式列在结果后面（结构化结果的 `message` 里也有），让 Agent 当场改；只提示不拦。
  🔴 试排走 `NoteLatexRenderer.shared`，别另开 `SwiftMathBridge` 再 `clearCache()`——几个桥共用一个磁盘缓存目录，一清全没。
  `\because` `\therefore` 原先也在这份名单里，2026-12-02 起支持：SwiftMath 只是符号表缺这两个、字体里有字形，`LatexCompat.extraSymbols` 用 `MTMathAtomFactory.add(latexSymbol:)` 登记成关系符（同 amssymb），显示与 LaTeX 一致。SwiftMath 缺符号、字体有字形的，照此补（公式里直接写 Unicode 字符不行，SwiftMath 解析时丢掉非 ASCII）。
  2026-12-02 用户普查 301 工作区笔记（`spike/latex-survey.swift <目录>`：逐条走显示时同一条路，列出排不出来的和 SwiftMath 报的原因；
  2921 条公式里 56 条排不出来 → 22 条）后又加了：**叠字**（`LatexCompat.stacked`）——`\xlongequal[下]{上}` / `\xrightarrow` / `\xleftarrow`
  用户同意近似（字叠在普通长度的符号上，符号不拉长）；`\overset` / `\underset` / `\stackrel` 底下是单个关系符时与 LaTeX 一致，底下是别的照旧不认。
  做法：给每个底座符号登记「带上下限的大运算符」，裹 `\left. … \right.` 在里面切 `\displaystyle`（只有 display 样式才把上下限排在正上方，
  这一层单独排版、样式不外漏），右边跟一个看不见的关系符让后面的减号判成负号，间距用 `\!\;` / `\!\!\!\>` 凑成关系符的 5mu。
  🔴 三个坑：① 登记的原子的字不能和已有的重复（`add(latexSymbol:)` 顺带登记反查表，SwiftMath 每次排版都转回源码，大运算符那一支强制转换，
  撞了会崩溃）——底座的字后面带零宽空格；② 看不见的关系符的字**不能**是零宽空格（与下一个原子的间距作为字距挂在它上面，CoreText 不认，
  间距丢了），用空串；③ 登记的原子改了而换完的源码不变时要换登记名，否则磁盘缓存（`~/Library/Caches/MarkdownEngineLatex`，App 与 spike 共用，
  按换完的源码当键）读到旧图。SwiftMath 的中等间距是 `\>`、不认 `\:`（`\:` 已换成 `\>`）。
  另：一列的 `cases`（SwiftMath 只认正好两列）→ `\left\{\,\begin{aligned} &… \\ &… \end{aligned}\right.`（`singleColumnCases`；不补空的第二列：
  表格最后一列后面也加列间距，右边多 1em）；`align` / `align*` → `aligned`，`gather*` → `gather`；`\space` → `\ `；
  补符号 `\nRightarrow` 等否定箭头、`\nmid`、`\nparallel`、`\nexists`。重音补不了（转回源码按重音表强制解包），所以 `\mathring` 没做。
  还剩、App 这一层做不了的：`\boxed`、`\overrightarrow`（`\vec` 只是中间一个小箭头）、`\underbrace`、`\substack`（换 `matrix` 字号和位置都不对）、
  `\mathring`——要做只能改引擎。安卓 JLaTeXMath 不认 `\xlongequal`（认 `\overset`、`\xrightarrow`），所以给 Agent 的规则让它写 `\overset{…}{=}`。
  以后要支持哪个命令：能一一对应的进 `LatexCompat`，同时从 `MCPGuidance.math` 和 `LatexCheck.unsupportedCommands` 里删掉；测试 `spike/latex-check-test.swift`；分段函数让它写 `\left\{\begin{aligned}…\end{aligned}\right.`（实测能渲染）。
  🔴 **SwiftMath 的 `aligned` 只认两列**（2026-10-27 用户报习题题干）：Agent 照上面那句写分段函数，又按 LaTeX 惯用法用 `&&`
  把条件对成第二列（`&0, && n=0`，一行四格），整条失败。SwiftMath **认两列的 `cases`**（2026-09-16 的「`cases` 不认」用的是
  一列样例，报的是「只能两列」），所以 `LatexCompat.piecewise` 把「`\left\{` + 多于两列的 `aligned` + `\right.`」每两格并一格、
  换成两列 `cases`，显示与 LaTeX 一致。查列数问题：`MTMathListBuilder.build(fromString:error:)` 的错误信息直接写着「can only have N columns」。
  2026-11-20 起（引擎 `0.15.0-xvan.9`）桥接层自己排 `aligned`：**任意列数**（右 / 左成对、对与对之间 1em，同 amsmath）+ **`\\[6pt]` 行距**
  （用户报：四列的级数表整条显示源码、`[6pt]` 被当文字印在下一行开头）。做法在引擎 `LatexTables.swift`：SwiftMath 认不了的表格环境
  从公式里剪出来，按它自己的 `\\` / `&` 拆行拆格、每格照常解析，用 SwiftMath 的公开工厂（或照 amsmath 排）建表，再放回占位字母处；
  其余环境照旧交给 SwiftMath。SwiftMath 一张表只有一个行距，几行写得不一样时平均分到每个换行（总高度与原意一致）。
  `\\ [0,1]` 这种换行后接区间的，只有方括号里是合法长度才当行距。`LatexCompat.piecewise` 仍在（换成 `cases` 显示一样），不必删。
- **`aligned` 里 `=` 左边紧贴、矩阵单元格按块样式排（分式偏大）**（2026-11-20 查出，引擎 `.5` 起就有）：桥接层给标签赋
  `mathList` 时，SwiftMath 的 setter 会调 `MTMathListBuilder.mathListToString`，而这个函数**边输出边改公式**——删掉 `aligned`
  第二列开头的 `{}`、删掉矩阵每格开头的文本样式。`.5` 之前用 `latex =` 赋值不经过它，所以没这个问题。修法：交给标签前把这几种表的
  `environment` 清空（`keepTablesIntactInLabel`，只有这个函数读环境名，排版不读）。🔴 以后桥接层再往标签上放自己解析的公式，
  这一步不能省；查「排出来和单独排不一样」时先怀疑 setter 改了列表。
- **Debug 包渲染公式时崩在 SwiftMath `MTTypesetter.getInterElementSpace` 的 `assert`**（2026-10-07，引擎 fork `.5` 修掉）：
  空白命令夹在关系符 / 括号 / 标点 / 运算符与加减号之间（`x = \; -1`、`(\,-1)`、`f(x)=x^2, \quad -1\le x`），
  SwiftMath 只看紧挨着的前一个元素来决定加减号算不算二元运算符，看到空白就判错，排版时遇到无效组合触发断言。
  正式版不检查断言（只是那一处间距为 0），所以只有 Debug 包崩；放宽公式识别后原来不渲染的公式开始渲染，才暴露出来。
  修法在引擎桥接层 `SwiftMathBridge.settleBinarySigns`（自己解析、按 TeX 规则跳过空白定好再交给 SwiftMath），没 fork SwiftMath。
  🔴 **验证别经过桥接层的 `render`**：它有磁盘缓存（`~/Library/Caches/MarkdownEngineLatex/`，与 App 共用，`clearCache()` 会删整个目录），
  第二次跑直接读图不排版，改坏了也测不出；引擎测试 `SwiftMathBinarySpacingTests` 直接解析 + 排版。批量 / 随机测试每条包
  `autoreleasepool`、设内存上限、用 `CFFIXED_USER_HOME=<临时目录>` 隔离缓存（2026-10-07 没做这三条，2 万条测试吃满用户内存）。
- ~~**右键点在表格上会选中一块错位的蓝框**（同日）~~：Agent 面板 2026-11-12 起按段显示，表格 / 代码块各自一个视图、自带右键菜单，
  这条连同认块的 `AgentMarkdownBlocks` 一起作废；笔记编辑区里拖选停在表格中间的同类问题，引擎 fork 同日从根上修了（本节开头那条）。

## App / 窗口生命周期

- 🔴 **`AppModel` / `DocSession` 是 `@MainActor`，后台代码不许碰会话**（2026-12-06，清理方案 P0-9）：原来两者都没隔离，`scheduleSearch` 的 `Task {}`
  不继承主线程，⌘F 的结果在线程池上写 `@Published`、再经 `jump → onAnchorChanged` 进 `DocTabModel` 存进度、给平板广播。🔴 **工程是 Swift 5 模式，
  编译器不查「后台闭包里调主线程的方法」**——标了 `@MainActor` 编译也照样过，后台队列 / `Task.detached` 里碰会话仍是数据竞争：
  要在后台干的活只拿值类型或自带锁的对象（如 `PadRenderService`、`TextSearch.Corpus`），回主线程（`await MainActor.run`）再写会话。
  `LANServer` 在服务队列上调的回调一律声明成 `@Sendable` 类型。自测 `findInDoc` 数后台线程上发的锚点（`anchor.offMain`，应为 0）。

- 退出收缩逻辑用 `AppDelegate.applicationShouldTerminate` 置 `isTerminating` 守卫（窗口在 ⌘Q 时也会走关闭路径）。
- ~~新开的窗口 ⌘W 关不掉~~（2026-11-14）：2026-11-29 起 ⌘W 就是系统的 `performClose:`（菜单走响应者链，`NATIVE-TABS-PLAN.md §10`），
  新窗口不用再订阅什么；窗口只要带 `.closable` 就能关。
- 🔴 **菜单项别再发通知让各窗口认领**（2026-11-29 收口）：一个标签 = 一扇窗口后，广播 + 「我是不是 key」会被 N 扇窗口各收一遍，
  还出过「⌘W 连锁关掉整组」（第一扇关掉、系统把 key 交给相邻标签、它也认领了）。窗口里的命令写成 `ReaderWindowController` 上的 `@objc` 动作，
  菜单项 `target = nil`（`MainMenu.send`），可用 / 勾选写进它的 `validateMenuItem`。
- **别指望系统自动补标签菜单项**：「文件」里有 `performClose:` 时系统有时会补「关闭窗口 ⇧⌘W（`performCloseTabbedWindowGroup:`，没公开）」
  「关闭其他标签页」，但离屏实测时补时不补（`spike/native-tabs-menu-probe.swift`）。要的项用公开动作自己放（`selectNextTab:` 等；
  关整组是自己的 `ReaderWindowController.closeTabGroup:`），改了菜单要在真菜单里看一眼有没有重复（2026-11-29 这一版用户确认没有重复）。
- 🔴 **侧栏 / Inspector 的菜单动作别交给 `NSSplitViewController`**（`toggleSidebar:` / `toggleInspector:`）：分栏控制器只有焦点在它子视图里时
  才在响应者链上；焦点在窗口本身（阅读区不接焦点、收起网页时 `makeFirstResponder(nil)`）时菜单项变灰、快捷键没反应。挂在窗口控制器上。
- 🔴 **工作区一级的事别在每扇标签窗口里各做一遍**（2026-12-09，清理方案第 69 项）：一个标签 = 一扇窗口，窗口 / 侧栏里订卷通知、
  同步状态这类工作区级的变化，开 N 个标签就做 N 遍（插盘查库 + stat N 遍；删除确认靠「先到先得」认领，弹在哪扇看订阅先后）。
  订阅放进 `WorkspaceWindows.observeWorkspace`，要弹东西挑 `preferred` 那扇；各扇只订结果。自测 `workspaceOnce` 开三个标签数次数、看弹在哪扇。
- 🔴 **判断「是不是前台标签」别用 `isVisible`**：没选中的标签窗口系统并不 order out（order out 会把它移出组），`isVisible` 一直是 true；
  用 `NSWindow.isSelectedTab`（= `tabGroup.selectedWindow === self`）。`occlusionState` 也能区分，但通知在窗口画出来之后才到，切标签时会闪一下旧内容。
- 🔴 **切标签要做的事挂在 `ReaderTabGroups` → `tabWillShow`，别重写 `makeKey` / 看 key 窗口变化**：`selectedWindow` 的 KVO「旧 → 新」
  在同一轮事件里、窗口画出来之前到；关掉选中的标签时它在被关那扇的 `windowWillClose` **之前**到，被关的界面还在，可以照它摆
  （`spike/native-tabs-probe.swift`）。原先按「上一个成为 key 的标签」找来源，关标签时只好另存快照。
- 后建界面（后台标签第一次显示）装 `contentViewController` 前，先把它的视图摆成窗口内容区的尺寸，否则窗口被按内容压到最小尺寸。
- 「文件已变化」弹窗点完还一直弹（2026-10-11 用户报）：SwiftUI 版的 `.alert(isPresented:)` 关掉时 Binding 自动把
  `hashMismatch` 置空，AppKit 重写改成 `syncAlerts` 里手弹 `NSAlert` 后**没人清**它 → 每次同步看见它还在就再弹。
  模型上「待确认」类状态（`hashMismatch` / `scanAlignConfirm` …）在处理函数**第一行**清掉，早于任何会触发同步的改动。

## 设置页（SwiftUI）

- 开关/下拉「点了没反应」（2026-09-21 用户报）：`Sources/Settings/` 里的每一项**必须绑到 SwiftUI 自己的
  状态**（`@AppStorage` / `@State` / `@ObservedObject`）。拿 `Binding(get:set:)` 包一个静态属性
  （`BackupService.enabled` 那种本机全局设置）看着能跑，实则 body 里没有任何 SwiftUI 状态被读到
  → 选完不重算 → 控件立刻按旧值画回去。要跑副作用（重建定时器之类）用 `.onChange`，别写进 Binding 的 setter。

## Combine / 模型订阅

- `@Published` 在 `willSet` 发出：AppKit 这边用 Combine 订阅模型时，回调里读到的还是旧值——一律
  `.receive(on: DispatchQueue.main)` 推到下一拍再读，多个来源的刷新合并成一次（`queueRefresh` 那种写法）。
- 🔴 **侧栏按段订阅、按节点身份增量更新，别再订工作区的 `objectWillChange` 整棵重建**（2026-12-09，清理方案第 68 项）：
  整棵重建（`reloadData` + 逐个展开 + 恢复滚动位置）一次导入 12 本做 12 遍，还派生出「刚点三角推迟 0.45 秒」「停手 0.5 秒核对行位置、
  错了整棵重建兜底」「已做数就地改」几块补丁。现在每段订自己的发布者（`SidebarViewController.installObservers`），变了只重建那段的值
  （`SidebarTree`），按身份和屏幕上的比（`SidebarDiff`），删 / 插 / 挪 / 重画显示变了的那几行（`Kind.looksSame`），选中、展开、滚动位置原样留着。
  🔴 每一步先改数据源（`children` / `roots`）再调 `insertItems` / `removeItems` / `moveItem`，整批包在 `beginUpdates` / `endUpdates` 里；
  新侧栏行加了种类：在 `SidebarTree` 里加 case、身份与所属段，再在侧栏订它的数据。书行的标记（保持离线 / 服务器关联）变了发
  `WorkspaceEvent.documentMarksChanged`（`WorkspaceManager.documentMarksChanged()`），别只调 `stateChanged()`。
  自测 `sidebarSegments` 每步核对和整棵重建的树逐行一致（`selfTestMismatch`）。
- **习题题组（`ExerciseDeck`）的变化只有一条路**（清理方案 T13，2026-12-10）：每份题组自己一个 `changes`，一次操作发一次（几步算一次的包在
  `perform(by:)` 里），来源（本机 / 平板 / Agent / 库）作参数传进改动方法，不是共享的可变开关；练习页、列表各自订着、露着才重画，
  按钮动作后别再手动 `show()` / `reload()`。库里的习题变了题组自己订（`ExerciseWorkspace.exerciseChanges`）、自己刷，`shared` 只取不刷；
  清掉的做题记录在刷的时候按作答 id 对账去掉，清记录的入口不用另外通知。自测 `padExercise` 数平板每步收到几份全量。
- `ImageThumbCache.image(url:maxPixel:)` 未命中时**只发起后台解码、当场返回 nil**，解好了靠 `objectWillChange` 通知。
  只取一次不订阅 = 永远停在占位图标上（AppKit 改写后 Inspector 图片条目就这样，2026-10-13 用户报；现由 `InspectorImageThumb` 自己订阅）。
  新加缩略图消费方照气泡 / 编辑器 / `InspectorImageThumb` 的写法订阅。

## 文字框（NSTextField）

- **文字标签设 `isEnabled = false` 不会变淡**（2026-12-06 清理方案 P0-17 实测，`labelWithString` / 折行标签 / 普通文字框、`labelColor` 或 `controlTextColor` 都一样，
  画出来与可用时逐像素相同）；符号图标的 `NSImageView` 设了会被系统画淡。所以「不可用」的文字用 `disabledControlTextColor`，图标用 `isEnabled`（红线 ④；测试 `DisabledLookTests`）。
- **要两行折行的标签别给 `.byTruncatingTail`**（2026-10-19 搜索结果浮窗离屏样张实测）：文字框的 `lineBreakMode`
  一设成截断就退回单行，`maximumNumberOfLines = 2` 也没用。做法：`.byWordWrapping` + `maximumNumberOfLines` +
  `cell.truncatesLastVisibleLine = true`（最后一行末尾省略），富文本里也别塞截断式段落样式。
- 折行标签的**固有高度按 `preferredMaxLayoutWidth` 算**，不给就按单行宽度算 → 只用居中约束时被压成一行。
  在所在视图的 `layout()` 里先按实际宽度设好它再 `super.layout()`（见 `SearchHitRowView`）。

## 滚动条（NSScrollView）

- 内容高度**异步**变化（Markdown 排完版才报回来）时，滚动视图自己的 frame 没动就不会重排滚动条，竖滚动条
  会停在上一次的判断上（表现：拖宽面板后滚动条整个消失，改一下窗口大小又回来）。要它重新判断，
  **只能 `needsLayout = true` + `reflectScrolledClipView(_:)`**；🔴 **别手动调 `NSScrollView.tile()`**——
  那是给子类重写布局用的，外面调会把系统 overlay 滚动条的布局搅乱：knob 变成一小块方块卡在角上，
  竖的横的都一样（2026-09-20 实测）。
- 阅读区竖滚动条被页面盖住（2026-09-21 实测）：用户报「把右侧 Inspector 拖到最宽，阅读区竖滚动条就没了，
  滚轮滚也不回来，而且不是每次都出现」。滑块其实一直好好的（日志里 `可用=true`、矩形也对），
  是**不透明的页面画在它上面**——认这个病只看一处：**clip view 的 frame 是不是和滚动条叠在一起**
  （坏：`clip框(0,0 1200×907)` + `竖条框(1183,52 17×838)`；好：clip 是 `1183×890`）。两个成因各修各的：
  ① **页宽不能拿 tile 之后的视口宽来算**——clip 宽是 AppKit 摆放滚动条的**结果**，页宽又是它的**输入**，
  fit 模式下「页宽 = 视口宽」把横滚动条卡在要不要出现的边界上，而「clip 占满整宽 + 页宽 = 整宽 +
  竖条没有自己那一列」是个**自洽且稳定**的解，掉进去就出不来。`ReaderView.fitAvail` /
  `RefPageStreamView.availWidth` 一律按**滚动视图外框**减掉常驻滚动条那一列再留半点余量，与 tile 结果无关、
  与内容无关；滚动条样式变了（系统设置 / 插拔鼠标）要重排一次。② **拖分隔条 / 拖窗口期间 AppKit 不保证
  tile**（有几帧自己又摆对了，所以时有时无），只能在**确实叠上时**叫一次 `tile()`
  （`ReaderView.retileIfScrollersOverlapContent`，实测全程 9000 多行日志只触发 5 次）——🔴 仅限常驻样式，
  覆盖式叠着是对的、也不能对它叫 `tile()`（见上一条）。（当时排查用的几何日志 `ScrollerLog` 问题修好后删了，清理方案第 61 项；
  再碰到先临时加打点实测，别靠猜。）

- **用户系统设置是「总是显示滚动条」（常驻样式）**（2026-10-27 用户截图：习题练习页题目不够一屏也有一条竖滚动条）：
  新建的 `NSScrollView` 只设 `hasVerticalScroller = true` 的话，常驻样式下**不管内容多高都画一条**。内容可能不满一屏的
  一律加 `autohidesScrollers = true`（对话记录、`@` 候选早就加了）。别拿覆盖式滚动条的开发机效果当准。
- **侧栏整树重建会把滚动位置压回顶上**（2026-10-31 用户：「agent 更新的时候不要刷新重置侧边栏滚动位置」）：
  `SidebarViewController.reload()` 换新节点时它们先是全收起的，内容变矮、clip view 被压回顶上，展开回来位置已经丢了。
  现在 `reload()` 前后记下 / 放回 `contentView.bounds.origin`（`restoreScroll`）。以后别的整表重建（`reloadData` + 重新展开）照此办。
- **侧栏拖拽排序别用 `.gap` 反馈**（2026-10-31 用户截图：拖「收藏」后那一行成了空白）：`.gap` 拖动时把被拖的行藏起来，
  要数据源在 `acceptDrop` 里用 `moveItem` 动画挪完才放出来；侧栏放下后是整树重建，藏起来的行视图被复用到别的行上 → 空白行。
  现在用 `.sourceList`（插入线）、拖动期间不重建；另外 `canDragRows` 必须拦住不能拖的行，否则按住它往下拉会把**别的选中行**拖走。
  见 `SIDEBAR-DRAG-PLAN.md §6`。
- **浮动标签栏会盖住窗格底部**：两个以上标签时胶囊（或贴底整条）浮在窗格最底下，阅读区 / 画板之外的内容视图要自己让位——
  让多少统一用窗格的 `tabBarInset + scrollerLift`（笔架、习题页都是这个数；常驻滚动条时标签栏还会抬高一条槽）。
  钉在底部的控件（习题的「上一题 / 下一题」）摆在它上面；可滚动的列表照样铺满、用 `contentInsets.bottom` 让最后几行滚得上来。

## 阅读进度 / 缩放重排

- 换基准途中算出来的位置不作数（2026-09-21 实测）：`refit` / `rebase` / `applyZoom` 都是「先按新基准重排
  文档视图、再把画面钉回原处」，而改 `fitBasis` / `docView.frame` / `magnification` 每一步都会**同步**触发
  clip view 的 bounds 通知 → `maybeEmit()` 拿**新基准**解读**还没校正的旧滚动偏移**，算出一个离谱的页码当成
  「用户滚动到这里」上报并**存进阅读进度**（实测：窗口宽 1385→1085 时，真实 p88 被报成 p112，画面随后钉回
  p88 而库里那条错的没人纠正 → 切走再回来就落在 p112）。各处 `suppressEmitUntil` 是**重排做完之后**才设的，
  挡不住这中间的自发上报，所以有 `ReaderView.relayouting` 这道门。
  2026-12-05 补：那些中途的通知**也不能拿去实化 / 摆浮层**——自测 `wheelZoom` 量到 ⌘+滚轮每一下都按半成品位置
  把屏幕上的页拆掉再建回来（放大 12 下拆建 35 页、主线程重画 13 次笔迹）。现在统一走 `ReaderView.relayout { }`：
  途中的通知不理，钉回之后、同一次提交里按最终几何摆一次（`geometryChanged`，含页框变了的笔迹按新尺寸重画）。**新增任何「重排 + 钉回」都用它**
  （画板页边变宽 / 变窄也是，`applyCanvasMargin`），别自己开关 `relayouting`。
  查阅读进度的问题别再猜，`touch ~/Library/Logs/UniReader-progress.log` 开 `DiagLog` 的进度通道（`[PROG]`，
  覆盖全部会改 `document.read_*` 的路径，含离线镜像合并那条）。
- 缩放中逐帧走的路径（`updateRealized` / 浮层摆放）只许挪位置，别重设内容（2026-10-07 采样）：图钉的 `draw(_:)`
  **每挪一下 AppKit 都会重画**（有没有自己的图层、`redrawPolicy` 设成什么都一样，离屏实测）→ 图钉改 `wantsUpdateLayer`
  + 按样式缓存的图；悬停文字、气泡正文、编辑图标都是「原文没变就不重设」。笔迹层按新倍率重画放后台
  （`PageInkLayer.redrawInBackground`，旧图留着、只替换不清空）。改这几处时别把逐帧重设内容加回去。

## Agent 面板（NSStackView / 流式刷新）

- **Kimi 把 MCP 结果的 `structuredContent` 拼在工具输出文字后面**（2026-11-13 用户截图，`ACP-AGENT-PLAN.md §20`）：
  `<mcp-result-extras>{"structuredContent":…}</mcp-result-extras>`，内容和正文重复（`read_pages` / `read_markdown` 的正文在结构化结果里又有一份）。
  显示前在 `AgentToolText.clean` 去掉；🔴 清理时只去正文**末尾**的空白——`read_markdown` 第一行是 `  36⇥…`，开头空格去了，第一行就和下面的行号对不齐
  （第一版就这么错了，测试的预期值也被同样去了空格，没抓到）。

- **回放时 Agent 发回来的用户消息和我们发出去的不一样**（2026-11-12，`ACP-AGENT-PLAN.md §17`）：`resource_link` 会被 Agent 转成文字
  （Kimi = 本机路径，Claude Code = `[@名字](file://…)`）单独一块发回来；ACP 的 `user_message_chunk` 不带消息 id，几条消息的边界只能靠
  「我们每条只有一块看得见的文字」来分。改发送的块结构（比如再加一块用户看得见的文字）时，回放的拆分规则要跟着改。
  气泡下面那行「上下文」（§18）也是从发出去的原文认的：隐藏说明的开头一律用 `AgentSentContext.Marker` 里的常量，
  **已有的开头别改**（旧对话回放就认不出来了），要新写一种说明就往 `Marker` 里加一个、`parse` 里认一下。

- 增量重排 + 约束激活顺序（2026-09-21 实测）：Agent 面板的对话记录**不能每次刷新都把整排视图拆下来再装
  回去**——`NSStackView` 每增删一个 arranged subview 都要重建一整串间距 / 对齐约束，而流式回复每个碎片都
  来一次，于是「回答长了就卡」。做法是先算出这排视图应该是什么样，再只动第一处不一样的位置往后那一段
  （`AgentTranscriptView.applyViews`），最常见的情况（最后一条又长了一段、就地换文字）一动不动；
  标题行 / 提示条 / 权限卡片 / 输入区那两个下拉菜单同样「值变了才重建」。🔴 **新建的条目视图必须先进 stack
  再激活宽度约束**：约束两端要有共同祖先，刚建出来的视图还没有父视图，当场激活是 `NSGenericException` +
  「进程 abort」（改对了顺序才不崩；那次一点历史对话就崩）。另外这排视图变了要叫一次滚动条重算（见上一条），
  **面板尺寸变了也要**——正文没重排就没人报高度，滚动条会停在上次的判断上。🔴 **尺寸连着变（拖分隔条 /
  拖窗口）时**：~~整块面板停住不动（2026-09-21 定）~~ → **2026-11-12 用户要「拖的时候也重排」，改成边拖边排**：
  面板照常摆位；正文按段显示（`ACP-AGENT-PLAN.md §19`），**露在视口里的**当场按新宽度重排（文字段只重新折行、表格按新宽度重画，
  离屏实测一条 3000 字带 10 张表的回复 2.3ms），**视口外的**停手再排，停手后 `finishResize` 叫每条 `flushNow()` 补齐、重算滚动条；
  仍要 `clipsToBounds`。（中间试过「引擎编辑器 + 50ms 节拍」，用户嫌有延迟，已被按段显示取代。）排滚动条的问题别再猜，先临时加几何打点实测
  （原来的 `AgentScrollLog` 问题修好后删了，清理方案第 61 项）。界面测试 `Tests/UniReaderTests/AgentTranscriptTests.swift`（测真视图：增量结果、
  零操作、约束只加一次、约束激活顺序）。
- **对话记录条目里别套 `NSStackView`，这排视图也别只增不减**（2026-10-10 采样 + 离屏实测）：整个窗口共用一个
  约束引擎，往对话记录里加一条，要重新求解的规模随已有条目数涨（近似平方）。Agent 连着记了几个钟头笔记（每次工具
  调用一来一回就是好几次刷新），主线程被 `NSStackView updateConstraints` / `NSISEngine optimize` 占满、整窗卡。
  原来工具调用 / 思考过程的折叠块每条套三层 `NSStackView`：仿真 40 条时追加一条 26ms、200 条 630ms；**拍平但仍用约束
  只快不到一倍**，非得让行内小件彻底不进引擎——`AgentRowView` 按 frame 摆、只报固有尺寸，折叠块折着时整条在引擎里
  只有它自己一个视图、正文点开才装上——之后 40 条 1.3ms、200 条 15ms。同时贴着底往下说时从顶上摘视图
  （`AgentTranscriptView.trimTop`：超过 `AgentTranscript.liveBudget` 才摘，只摘视口顶两屏以外的，最后 `initialBudget`
  那段不动，没贴底不摘）。新加条目类型照此办。正文长高（固有高度变）只要 0.1ms，不是问题；转圈放不放在 stack 里
  也几乎没差别。界面测试 `Tests/UniReaderTests/AgentFlatRowTests.swift`（与原版逐个子视图对位置、展开收起、放进对话记录不被拉伸、性能对比 + 样张）、
  `AgentTranscriptTests.testTrimsTheTopWhileStuckToTheBottom`。
- **流式来的工具输出只换正文文字，别整条重建**（2026-11-10 采样：Kimi 导习题时 UniReader 一直占 80% 以上 CPU）：
  Kimi 生成工具调用的参数（`import_exercises` 一次几十道题）时，每出一段就推一次带全文的 `tool_call_update`；
  原来每推一次就把这条工具调用的视图拆了重建，新建那个最长 4000 字的换行标签要整段量一遍，再加旧视图释放、
  整排重排重画，主线程占满。现在只有输出变了（状态 / 标题没动）时走 `AgentItemViews.update` → `AgentDisclosureView.update(plain:)`
  就地换文字（折着时正文不在视图树里，不排版）；内容没变的更新 `AgentTranscript.apply` 不写回条目。
  同一次采样还查出**侧栏每收一次 `workspace.objectWillChange` 就整棵重载一遍**（一次习题写入连改三个 `@Published` = 三遍），
  已并成一拍一次（2026-12-09 第 68 项起改成按段增量更新，见「Combine / 模型订阅」侧栏那条）。🔴 正式版没有符号，`sample` 只看得到系统帧，
  我按形态猜成 Inspector 猜错了——这类问题直接让用户开 `build/dev` 的 Debug 包再采。
  `Tests/UniReaderTests/AgentFlatRowTests.swift` 的 3b 节测这条（2026-12-05 迁进界面测试后才第一次真正跑过，正文换成了真的 `AgentToolOutputView`）。
- **`NSBox` 别写 `box.contentView = stack`**（踩了两次：2026-09-26 权限卡片「元素全挤在一行」、2026-10-27 Kimi 的
  二十来项待办整片叠在上面的条目上）：box 的内容视图走 autoresizing，里面的约束传不到 box 的高度上，`fittingSize`
  只算出一行字高，内容溢出去盖住别的视图。权限卡片改成内容视图用约束钉在 box 四边；对话记录里的计划条目
  （`Window/AI/AgentPlanView`）干脆按 frame 摆、对外只报高度（宽度变了重算、计划更新就地换内容），box 只当底。
  界面测试 `Tests/UniReaderTests/AgentPermissionCardsTests.swift`、`Tests/UniReaderTests/AgentPlanViewTests.swift`（33 项 + 浅 / 深样张）。
- **「内容想要多宽」的约束优先级必须低于 250**（2026-10-05 离屏验证抓到）：用户消息气泡按内容收窄时，
  起初用 750 的「正文宽 = 估的宽」+ 常数 10000 表示撑满，结果窗口被撑到 1 万多 pt——窗口保持尺寸只有 500、
  `NSSplitView` 默认保持优先级 250，高过它们的偏好约束会反过来把容器撑宽。现在压在 240，撑满改用相对约束
  （气泡左边 = 条目左边 + 48），气泡也不再放进 `NSStackView`（它的贴边约束会抢）。
  离屏验证 `Tests/UniReaderTests/AgentUserBubbleTests.swift`（105 项 + 浅 / 深两张样张）。

## 隐藏视图的布局代价

- 子视图看不见也在布局（2026-09-20 实测）：`InspectorViewController.viewDidLayout` 给**每一页**（含隐藏的）
  设 frame，拖分隔条时逐帧来一遍。页里挂了重排代价大的东西（Markdown 引擎、TextKit 2）就必须自己挡：
  看不见（`window == nil || isHiddenOrHasHiddenAncestor`）时只攒不排，`viewDidUnhide` /
  `viewDidMoveToWindow` 时补；宽度变化一律防抖到停手再排。

## 工具栏（Tahoe）

- 胶囊合并规则（2026-07-28 实测）：`ToolbarItemGroup` 里**只有连续的纯图标 Button（Image label）才会被系统
  合并渲染成单一玻璃胶囊分段组**；掺一个 `Text` label（如 `1:1`）整组立刻散成独立圆钮。`ControlGroup` 在
  Tahoe 工具栏里反而不分组（同样拆成独立圆钮），别再用它做工具栏分组。相邻两组想分成两个胶囊，中间插
  `ToolbarSpacer()`，否则 Tahoe 会把相邻 item 粘进同一胶囊。
- 玻璃工具栏按钮变浅（2026-09-19 录屏实测，macOS 27）：**别去改阅读区滚动视图的外框宽度**（比如并排一块
  面板让它变窄）——每改一次，内容区上方那几组玻璃工具栏按钮就被系统重判一次深浅、整几组变浅（拖窗口、
  开合 Inspector 都不会）。（那次是 SwiftUI 时代并排一块内置 AI 面板的情形；2026-09-20 Inspector 改真分栏后，
  开合同样在改外框宽度，实测**没有**复现变浅。）另：`refreshToolbarStates` 这类跟着会话每次变化跑的刷新，
  给工具栏 item 写值一律「值变了才写」。
- 工具栏下面的模糊 + 按钮深浅判定是滚动视图里的私有子视图 `NSScrollPocket`（插在 clip view 正上方，2026-11-28 离屏实测）：
  **滚动视图之外的浮层（如阅读区覆盖层）不归它管**，放到工具栏底下就是清清楚楚压在玻璃后面，裁到工具栏下沿又显得被切了一截。
  要和页面一样透过玻璃，就得插进滚动视图、排在 clip view 与 pocket 之间（图钉 / 笔记卡片的 `floatHost`，见 `ReaderScrollView`）；
  NSScrollView 每加一个子视图都会重排、把不认识的视图甩到最上面，当场纠正会被盖掉，要排到主队列下一轮再纠正。
- `WKWebView`（macOS 26）设了 `obscuredContentInsets` 顶部就自己挂一层 `NSScrollPocket`；它的取色 = `underPageBackgroundColor`，
  默认等于网页底色——白底网页会把模糊层连工具栏带成浅色，深色外观下顶上的字看不见（Safari 不会这样）。
  钉成 `.windowBackgroundColor` 并在外观切换时重设（`WebDocView`，2026-11-28 离屏实测取色跟着它走）。
  ⚠️ 动态色要按视图自己的外观解析成定值再给（init 时还没进窗口，直接给会被解析成浅色；2026-12-04 修）。
  **但这只管模糊层，管不住另一种变白**：WebKit 还会在顶部挂一块**不透明的** `WKColorExtensionView`，取网页顶边吸顶元素的颜色
  （比如白底按钮条），网页滚到那里工具栏整条变白（Safari 里同样会跟着网页顶栏变色，是 WebKit 有意的行为）。公开接口关不掉；
  私有的 `_setOverrideTopScrollEdgeEffectColor:` / `_setShouldSuppressTopColorExtensionView:` 存在（macOS 27 实测有，
  网上说的 `_setEnableSystemBackgroundColorExtensionsForEdges:` 本机没有）。2026-12-05 用户决定不处理、保持现状。
  别用「网页不伸到工具栏后面」来躲它（试过：白色没了但内容不再滚到玻璃后面，用户否决「好丑」）。
- **标签栏胶囊下面那条边**（2026-12-05 排查，用户决定不做、保持现状，「Finder 也没有」）：现状是网页 / 习题 / 日程 / 画板有、PDF / 笔记没有。
  - 实测几何（`window.contentLayoutRect` 上沿 88 时）：工具栏 0–52，系统标签栏 52–80，标签栏所在的标题栏附件高 36pt（52–88），
    那 8pt 边是**标签栏附件自己的下半截**。各标签让开的高度都是这个可用区上沿，几何上一样。
  - 有没有「边」看的是工具栏底下那层模糊是软边还是硬边：PDF / 笔记是我们滚动视图自己的 `NSScrollPocket`（软边，内容透上去，看不出边）；
    习题 / 日程顶上是不滚动的标题栏 / 纯色条，由系统标题栏背景画（有边）；网页是 WebKit 的模糊层，它会按网页内容打开私有的
    「实色硬边」（`NSScrollPocket.style = 2` + `prefersSolidColorHardPocket`，有边）。
  - **公开接口做不到 Safari 那种「有边 + 内容滚到后面」**：系统标签栏能从 `window.titlebarAccessoryViewControllers` 拿到，
    给它设 `preferredScrollEdgeEffectStyle = .hard`（macOS 26.1+）设得进去但不生效，滚动视图的模糊层读出来始终是软边；
    自己另挂一个 `.hard` 附件会被排在标签栏**上面**并多占 36pt。AppKit 的 `NSScrollView` 没有公开的边缘效果样式（SwiftUI 才有）。
  - 私有路线（给模糊层设 `prefersSolidColorHardPocket = true` + `style = 2`）能出边，但硬边是实色底，**内容滚到工具栏后面就看不见了**，
    用户不要。给窗格顶上盖材质 / 不透明视图的路线 2026-12-03 也改崩过（网页发白、阅读区黑屏）。三条路都走过，别再重走。
  - 排查办法：读 `NSScrollPocket` 的 `style` / `prefersSolidColorHardPocket`（只读 KVC）就能判断软硬，不用截图；
    演示程序（原生标签 + 滚动视图 / 网页 / 不滚动三个标签）当时写在 `spike/scroll-edge-demo.swift`，没入库、已删，需要时照这个思路重写。

## 平板上行 / 画板（主线程积压）

- 🔴 **改笔迹编辑（框选移动 / 缩放 / 删除、擦除、粘贴）只改 `UniCore` 那一份**（清理方案 T7，2026-12-10）：原来四条路径各写一遍
  （Mac 阅读区 `ReaderView+Lasso`、草稿纸视图 `ScratchPadNSView`、平板页内 `AppModel.applyLassoMove`、平板纸上 `AppModel+Scratch`），
  改一份漏一份就是「平板上还有这个 bug」（2026-08-30 平板框选移动把笔迹压扁，只修了 Mac 本机那条）。现在屏幕几何在 `LassoGeometry`、
  选区在 `LassoRegion`、改数据在 `InkSelection` + `DocSession.moveInk` 一族、擦除在 `InkEdit.erase`，四条路都调它们；
  页边软边界跟着 `session.$strokes` 的订阅走，提交后不用再补调。安卓模式 1（`LocalCanvasView` / `ScratchCanvas`）是 Kotlin 版的同一套规则，改规则要一起改。
  自测 `lasso` 让平板和 Mac 本机把同样的笔挪到页边、比结果。
- **`@Published` 数组别用 `&session.strokes` 传给 inout 参数**：哪怕函数里没改，回写那一下照样通知一轮（整页重画 + 落库对账 + 平板镜像比对）。
  `InkSelection` 因此返回「改过的那份数组（没改就是 nil）」，调用方只写回非 nil 的。

- **高频状态别挂 `@Published`**：会话的 `objectWillChange` 经 `DocTabModel` → `TabsModel` 转发到整扇窗口（阅读窗格、窗口标题、侧栏、
  Inspector、工具栏浮窗全在听）。每个笔点 / 悬停点都写的值（`liveStroke` / `hover` / `pressRing` / `radial` / `scratchLive`）用 `@Quiet`
  （`DocSession.swift`：照样 `$名字` 订阅，不发 `objectWillChange`）。同一个病已撞过三次（缩放 `readZoom`、滚动 `scrollAnchor`、写字 `liveStroke`）。
- **局部小图层叠在整页层上、最后换层**（正在写那一笔只占外框，收笔后进整页笔迹层）：小图层的起点必须落在**整像素**上
  （`PageLayerGroup.layoutLive(scale:)` 按 64 像素取整），两层像素格才对得齐；按点取整在倍率不是整数时错开半个像素，
  换层那一下这笔会挪一点、边缘变样 = 用户看到「写几笔就有一笔闪一下」（2026-12-05）。换层本身也要在**同一次提交**里做完
  （整页层画上、小图层清掉），别分在两个订阅里各提交一次。离屏验证：`Tests/UniReaderTests/LiveInkBoxTests.swift`（含非整数密度 2.6）。
- **`draw(in:)` 里计时会骗人**（2026-12-05 自测量到）：Core Animation 给图层现画用的上下文会把真正的光栅化推到**提交时**，
  `draw(in:)` 里量到的只是前半段。写满 150 笔的整页笔迹层，`draw(in:)` 里 23ms，整次提交 87ms；同样的笔迹画进
  `CGContext` 位图要 80ms。要量「画一次多贵」就量整次提交（或主线程忙闲），别只量 `draw(in:)`。
  收笔时的卡顿是靠**只补画新的一笔**解决的（`PageInkLayer.append`：拷屏幕上那张位图 + 画新的一笔，约 9ms），不是换画法。

- 平板上行的高频消息（`ink` / `erase` move，**每 8ms 一批**）逐条在主线程处理：每条的成本必须**与画板总量无关**，
  否则处理不完的批次在主线程越积越多 → Mac 转彩虹圈，停手后才慢慢缓过来，看着像「时有时无」。
  2026-10-07 实测：分页画板近万条笔迹，平板擦一下 Mac 就卡死——`eraseScratchNear` 对每一批擦除点把全部笔迹逐点
  算距离，Debug 包一批 117ms。修法：擦除点外框先筛掉远处的笔迹（一批降到 5ms；清理方案 T7 起页内与纸上共用 `InkEdit.erase`，都带这道预筛），
  擦除点攒到主线程这一轮排着的消息收齐再擦一遍（慢了只是一遍的点多些，不会越积越多）。攒点、手势中全量先欠着、停了 0.5s 当抬笔
  这三件收在 `UniCore` 的 `PadEraseGesture`，全量节流用 `Throttle`（清理方案 66.9，单元测试 `ThrottleTests`、自测 `padMirror` 的擦除几步）。
  🔴 `s.scratchStrokes.removeAll { }` 这类**就地改 `@Published` 数组**不管删没删都会发一次变化，下游
  （落库对账、出图对账、平板镜像）整块画板白过一遍——先算出结果，真变了再赋值。
- **平板镜像只由变化订阅驱动**（清理方案 66.8，2026-12-09）：页内笔迹 / 文字笔记 / 标记由 `DocTabModel` 的订阅调
  `AppModel.syncPadMirror`，和平板手上那份（`padStrokesSent` / `padNotesSent` / `padMarksSent`）比，一样不发、纯追加只发追加帧、否则全量；
  草稿纸同理（`scratchStrokesChanged` + `scratchMirror`）。改笔迹 / 笔记的地方**别再直接发**——原来两条路都发，同一处改动发两遍。
  例外两种：平板发起的编辑（框选挪动 / 缩放 / 剪切 / 粘贴 / 撤销，含零命中）要当场**回一份**（`replyPadMirror`），平板等两份镜像都到才清预览；
  服务刚起 / 新平板 / 换文档 / 发送队列作废要全发，直接调 `broadcastStrokes` / `broadcastNotes`。自测 `padMirror` 逐步核对平板那份与每步帧数。
- 查这类「一操作就卡」：**先开连续采样再让用户复现**（每 3 秒 `sample` 一段、只留最近几十段，
  看主线程空闲样本占比），别先猜。这次前后猜了三轮（WiFi 带宽 / 平板比对 / 平板解码）都不是，
  一段采样就看到主线程全在 `eraseScratchNear`。

## 本机语义搜索（MLX）

- 🔴 **`LocalEmbedding` 全进程只许有一份模型、算着的时候不许卸**（2026-11-16，崩溃报告 11-14 16:58 / 11-16 09:05，
  栈都在 `mlx::core::metal::CommandEncoder`，`EXC_BAD_ACCESS`）。mlx-swift 所有操作走同一条全局 GPU 流（线程不安全的编码器），
  只靠 `evalLock` 保护单次求值。actor 在 `await loadContainer` 处可重入：几个工作区的 `SearchIndex.embedAll` 同时开算 →
  各自加载出一份模型、各自的串行锁互不相干 → 两条线程交替往同一个编码器里写 → 状态被踩坏。现在 `model()` 共用
  正在进行的那一次加载（`loading`），`unload()` 在 `busy > 0` 时只记下、等最后一个调用算完再卸。
  新增任何 MLX 用法都必须经过 `LocalEmbedding` 这一个入口。

## 浮层外壳（系统玻璃）

- 🔴 **`NSVisualEffectView` / `NSGlassEffectView` 都不是翻转坐标**（左下原点）：往里面按「左上原点」摆子视图，标题会画到底部。
  草稿纸上的题目卡片就这样摆反过（标题画在卡片底部，拖动 / 点按却按顶部算，2026-12-06 清理方案 P0-43 发现）。浮层一律用 `GlassShell`，它的 `content` 默认是翻转容器。
- **玻璃的子视图要加进 `contentView`**（`GlassShell.content`）：SDK 头写明只保证 `contentView` 在玻璃里面，直接加在玻璃上的子视图前后次序没有保证。
  `contentView` 由玻璃自己用约束贴满（它挂在玻璃内部的一层上，不是玻璃的直接子视图），别再给它设 frame；外面按 `fittingSize` 摆的（查找条）照样能从里面的约束撑出尺寸。

## 光标区域（resetCursorRects）

- 🔴 **`addCursorRect` 的矩形必须有限且非空**（2026-11-14 20:03 崩溃，`ExerciseRegionCanvas`）：`insetBy` 把窄矩形变成
  `CGRect.null`（原点无穷大），或者视图还没尺寸时换算出 NaN，AppKit 直接抛异常、整个 App 退出。一律用 `addSafeCursorRect`（`NSView+SafeCursorRect.swift`，先过 `CursorRect.usable`；2026-12-05 清理方案 P0-8 收成一处），
  `scripts/lint-rules.sh` 的 `cursor-rect` 规则查直接调 `addCursorRect(` 的地方。

## 工作区库（SQLite 连接与事务）

- 🔴 **一条连接上的事务整段持锁；长时间的后台活开自己的连接**（2026-12-05，清理方案 P0-1，`TransactionIsolationTests`）。
  原来 `SQLiteDB` 的锁只按单条语句：后台线程开着事务时，主线程的写会落进那个事务、随它回滚（刚写的笔迹 / 批注静默丢失），
  主线程自己开事务则报「已在事务中」；批量写还专门有一条「别人开着事务就并进去」的分支。现在 `transaction` 从 BEGIN 到 COMMIT
  持锁，写事务一律 `BEGIN IMMEDIATE`（两条连接时不会出现「先读后写、读完对方提交了 → 直接报忙」）。
  代价是持锁期间别的线程都等着，所以**整理笔迹、离线副本合并这类要跑一阵的活，用 `LibraryStore.openBackgroundConnection()`
  开自己的连接、每批一个短事务**（`InkCompaction`；自测 `inkCompaction` 量整理期间主线程写库的最慢一次），别放在界面那条连接上。
- 🔴 **内存 ↔ 库对账：只把写成功的记进已落库快照**（2026-12-05，清理方案 P0-3，`PersistedList`，自测 `persistRetry`）。
  原来各 `persist…` 写完无条件把快照换成内存列表，写库函数内部又 `try?`：盘满、卷被拔、库拒收时那条从此比不出差异、永远不补写，
  下次打开就没了。现在写库函数抛错（关了的库抛 `SQLiteError.closed`，和真失败分开），逐条写用 `PersistedList.write`、一批写用
  `commitBatch`（单条被拒的 id 由 `writeNotesBatch` 报回），没写成的留在差异里、下一次改动时再写，并记 `[PERSIST]` 日志。
  新加一类「内存列表 + 增量落库」照这个写，别再手写「写完把快照整个换掉」。
- 🔴 **离线副本的活按「两个文件夹」做、在工作区一级只跑一份**（2026-12-05，清理方案 P0-2，`MirrorSync` / `MirrorMonitor`，自测 `mirrorPush`）。
  原来 `WorkspaceManager` 的镜像方法（主线程对象）被扔到全局队列上跑、借界面那条连接写库；提示条与自动推送挂在每扇标签窗口的侧栏上，
  开着 N 个标签切走 App 就有 N 个后台任务同时往同一份副本里推。现在建副本 / 干跑 / 合并 / 自动推送都是 `MirrorSync` 的静态函数
  （两边各开自己的连接、做完关掉），App 这边只在主线程备好参数、`await` 结果；提示与自动推送在 `MirrorMonitor`（一个工作区一个，
  `CoalescingRunner` 保证同一时刻一趟），侧栏只订阅 `notice`。界面那条连接在后台线程开事务会被记下（`offMainTransactions`），
  自测「全程检查」核对为 0。
- 🔴 **写操作没做成一律 `throws`，由发起它的那扇窗口用 `Alerts.report` 说原因**（2026-12-05，清理方案 P0-7）：
  原来失败统一写进 `WorkspaceManager.lastError`，全工程没有一处读它，调用方又普遍丢掉 `@discardableResult` 的返回值——
  删书归档失败、删题失败、笔记存盘失败（盘满 / 没权限）界面一声不吭，用户以为成了。现在 `lastError` 已删；原因是给用户看的话的用
  `WorkspaceError`（归档没做成 / 服务器镜像只读 / 输入不合格），库与文件的错误原样往上抛；MCP 把 `localizedDescription` 回给 Agent。
  笔记自动存盘失败另有窗格顶上的提示条 +「重试」、关窗 / 退出前再问（`MarkdownDocView`）；那个标签的内容也不会被换掉——「同一目录共用一个标签」遇到它就另开标签（`TabsModel.openShared` 问 `holdsUnsavedText`，换了编辑区就拆、正文就丢，P0-45，自测 `sharedTabKeepsUnsaved`）。🔴 别再写 `try?` 吞掉用户操作的写库错误，
  也别再加「失败了写个属性等人来读」的旁路；后台整理类（备份稀释、图片对账）没有窗口可报，记日志。测试 `WorkspaceFailureTests`、`MarkdownSaveFailureTests`。
- **偷看没打开的工作区（名字 / 身份 / 连的服务器）一律走 `LibraryStore.peekMeta`**（只读连接、读完当场关；2026-12-05 清理方案 P0-21）。
  别用读写连接偷看：`SQLiteDB(path:)` 会顺手把库切成 WAL，`VACUUM INTO` 出来的库（备份、刚建好的离线副本）放在只读处就打不开、在可写处则被改了文件头。
- macOS 系统自带的 SQLite 在最后一条连接关掉后**照样留着** `-wal`（清空）和 `-shm`：别拿「有没有这两个文件」判断库有没有人开着、干不干净
  （2026-12-05 写 `PeekTests` 时踩到）。
- 判断「连接还开着没有」别数文件句柄：同一进程里还有别的连接开着同一个库时，SQLite 关连接后会**故意留着它的文件句柄**
  （关掉会连带释放整个进程在这个文件上的锁），等最后一条连接关掉才一起关。

## 测试里的并发（Swift Testing）

- 🔴 **别在测试里「开 `Task` + 信号量 / 忙等原地等它做完」**：等的那一下占着 Swift 并发线程池的一条线程，`Task` 也要从同一个池子拿线程；
  池子大小 = 核数，Swift Testing 又把全部测试并行跑，核少的机器（GitHub 的 macOS 机器）上池子一占满，整个测试进程卡死、一条都不结束
  （2026-12-07 CI 卡了半小时，元凶 `SearchTests` 的 `run { … }`）。要等异步结果就把测试写成 `async`、直接 `await`；轮询用 `Task.sleep`。
- `scripts/check.sh` 与 CI 跑模块测试都带 `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1`（线程池压到 1 条），这类写法在本机提交前就会卡出来。
