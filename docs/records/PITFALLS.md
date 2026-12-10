# 关键坑 · 历史记录

> 从 `docs/agents/PITFALLS.md` 挪出的历史记录（2026-12-10，清理方案第 83 项）：旧 Markdown 引擎 swift-markdown-engine（2026-12-02 前）的坑。新代码里已经没有这些东西（`NativeTextView`、TextKit 2、`RaTeXBridge` / SwiftMath、`NSHostingView` 托管、`onLinkClick`、表格覆盖层…），只留着备查；现行的坑以主文件为准。文中的 spike 多数已随换引擎删掉，标了删除提交。

## 旧引擎（swift-markdown-engine，2026-12-02 前）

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
  回归测试 `spike/note-link-complete-test.swift`（已删，见 git 历史 `c26f00fd`） §4。

- **`onLinkClick` 只捕获一次**（2026-09-20 实测）：`NativeTextViewWrapper` 在 `makeCoordinator()` 里把它存进
  协调器，而 `updateNSView` 刷新了另外五个回调（`onCaretRectChange` / `onBuildContextMenu` /
  `onInlineSelectionChange` / `onInlinePreviewKey` / `onCodeBlockSelectionChange`）**唯独不刷新它**。
  所以绝不能「先传个空闭包占位、建完 `NSHostingView` 再换 `rootView`」——首次渲染只要发生在换之前，
  协调器就永久攥着那个空闭包，点链接静悄悄什么都不发生。做法见 `MarkdownDocView.LinkRelay`：
  传一个**身份固定**的中转闭包进去，目标随后再填。
- Markdown 引擎升级前后的重排代价回归：跑 `spike/markdown-relayout-cost.swift`（已删，见 git 历史 `c26f00fd`），见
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
- 🔴 **2026-12-02 起公式排版换成 RaTeX**（当天的中间状态：同日整个引擎换成 markdown-engine-native，公式由它的 Rust 核心排，`RaTeXBridge`、`BUILD-DETAILS.md`「RaTeX」与下面的查法都已不在）（引擎 `MarkdownEngineRaTeX` 的 `RaTeXBridge`，KaTeX 兼容，见 `BUILD-DETAILS.md`「RaTeX」）。
  **下面几条 SwiftMath 的坑**（不认的命令、`LatexCompat`、`aligned` 只认两列、`settleBinarySigns`、`mathListToString` 改表格）
  **只对之前的版本有效**，留作历史；`LatexCompat` 已删。现在整条显示源码 = KaTeX 也不认或写错了：`spike/latex-look.swift`（已删，见 git 历史 `c26f00fd`）
  打印 RaTeX 的报错原因（`RaTeXBridge.parseError`），Agent 写入后 `LatexCheck` 把原因列给它。普查 / 回归：`spike/latex-survey.swift`（已删，见 git 历史 `c26f00fd`）、
  `spike/latex-regress.swift`（已删，见 git 历史 `c26f00fd`）（2026-12-02 四个工作区笔记 + 习题共 10800 条，只有 2 条笔误 `\Sigmaxyz` 排不出来）。
  坑：① 桥接层的磁盘缓存与 App 共用（`~/Library/Caches/MarkdownEngineRaTeX`），spike 必带 `CFFIXED_USER_HOME`，否则读到旧图；
  ② 中文在 RaTeX 里按字母 M 的宽度占位（同 KaTeX），CoreText 画时换系统字体，实测连续汉字不重叠；
  ③ 有 3 道习题的 `\lambda` 在数据里已存坏成控制字符 U+001A + `mbda`（JSON 里 `\l` 被当转义），RaTeX 照画成乱码——是数据问题，不是渲染；
  ④ 评估过、放弃的另一条路：SwiftMath 换上游 main（1.7.3 后 14 个月未发版）要自己补三处（行内大运算符放大、`\left…\right` 上的上标位置、
  `\big` 的间距类别），还要把上游默认的 `.readable` 规矩换成 `.tex`、关掉按 label 宽度折行，覆盖面仍不如 RaTeX（`array`、`\xlongequal` 不认）。
- **（2026-12-02 前，SwiftMath）块公式 / 行内公式整条显示源码，而上面几条都不是**：多半是 SwiftMath 不认里面的某个命令，一个不认整条失败
  （2026-10-07 用户报 `\big[`）。查法：`spike/latex-look.swift`（已删，见 git 历史 `c26f00fd`） 出样张。能一一对应的已在 App 侧 `LatexCompat` 换成同义写法
  （`\big` 一组、`\dfrac`、`\dots`、`\leqslant`、`\lvert`、`\operatorname`、`\iint`、`\pmod`、`\not=`、`\implies`、
  `\boldsymbol`、`\mathscr`、`\varnothing`、`\tag`；测试 `spike/latex-compat-test.swift`（已删，见 git 历史 `d1a5c783`））。只能近似的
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
  以后要支持哪个命令：能一一对应的进 `LatexCompat`，同时从 `MCPGuidance.math` 和 `LatexCheck.unsupportedCommands` 里删掉；测试 `spike/latex-check-test.swift`（已删，见 git 历史 `c26f00fd`）；分段函数让它写 `\left\{\begin{aligned}…\end{aligned}\right.`（实测能渲染）。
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
