# IOS-PLAN.md — iOS / iPadOS 版

> 2026-12-24 起草并开工。代码在 `ios/`，构建与规则见 `ios/AGENTS.md`。
> **状态：I0、I1、I2 的代码写完；2026-12-24 装到 iPhone 12（iOS 27.0.1），自测在真机上和 Mac 上（Catalyst）都全过。还没有人工用过。**

## 现状摘要

- **一句话**：iPhone / iPad 上的 UniReader。和安卓一样最终有两种用法：独立版（本机直接打开工作区、经服务器同步）和 Mac 的手写输入板。先做独立版。
- **做法**：数据读写、同步、出图、笔迹绘制和 Mac 编**同一批源文件**，只有界面是新写的（§3）。
- 做到哪见 §5 的表；还缺什么见 §6。

## 1. 用户定的（2026-12-24）

| 问题 | 结论 |
|---|---|
| 产品形态 | 两种都做，和安卓一样一个 App；先独立版，再输入板 |
| 手写 | 第一版就写好代码；手感等以后有 iPad + Apple Pencil 再调 |
| 界面技术 | 全部 UIKit；SwiftUI 只用在设置表单（同红线 ②） |
| 阅读区 | 沿用 Mac 做法：不用 `PDFView`，自己出页图，放进 `UIScrollView`，用它自带的缩放 |
| 最低系统 | iOS / iPadOS 26 |
| 测试机 | iPhone 12（iOS 27.0.1）。iPhone 不支持 Apple Pencil，压感 / 手掌误触 / 书写延迟测不了 |

工程放主仓库 `ios/`、不单独建仓库（用户 2026-12-24 定）：它直接编 Mac 的约 100 个文件，配套改动要在同一次提交里，拆开容易对不上。
我定的（有异议随时改）：包名 `tech.xvanturing.UniReader.ios`；版本号自己一套，从 0.1.0 起。

## 2. 工作区放哪

| 来源 | 位置 | 备份 |
|---|---|---|
| 本机新建 | `Documents/<名字>.unrd`，「文件」App 和访达里看得到、能拷进拷出 | 随系统备份（唯一的一份） |
| 从服务器打开 | `Application Support/UniReader/Servers/<服务器>/`，与 Mac 同一套（`ServerSyncIO`） | 不备份，能重新下载 |

- 🔴 **不许把绝对路径存进设置或库**：iOS 更新 App 后容器路径会变。「上次打开的工作区」记工作区 id；加进来的 PDF 一律拷进工作区，库里只留相对路径。
- 直接打开「文件」App / iCloud 里别处的 `.unrd` 不做：SQLite 的 WAL 文件与系统的文件协调合不来，云盘还可能把文件换成占位。

## 3. 共用代码的办法

`ios/project.yml` 直接引用 `../Sources/…` 的文件（约 100 个），加上 `Packages/UniReaderKit` 四个模块。共用的有：`WorkspaceManager` 全套、`DocSession` / `DocTabModel`（装载、
按页装卸笔迹、对账落库、收远端改动）、`ServerSync/` 全套、`PageRenderEngine` 与页图缓存、扫描页对齐 / 增强、全文搜索、回收站、备份、笔迹与标记图层。

- **阅读视图同名同成员**：iOS 的 `ReaderView`（`ios/Sources/Reader/`）和 Mac 的同名，`ReaderView+Pages / +Render / +Marks / +TextSelect` 两边编同一份。
  为此 2026-12-24 把 Mac `ReaderView.swift` 里不挑平台的一半挪成了 `ReaderView+Pages.swift`（只挪动）。这几个文件里不许出现 NSView / UIView，平台各给 `visibleDocRect`、`setDocumentSize`、`pageHostLayer`。
- **宿主类**（`ios/Sources/Host/`）：`AppModel`（平板广播在 iOS 上是空的）、`WorkspaceRegistry`、`WorkspaceWindows`，以及「iOS 还没有」的替身 `StandIns.swift`——做到哪一项就把哪一项换成真的。
- **文字**：查文字先查 iOS 自己的表 `iOS.strings`，没有再用与 Mac 共用的 `Localizable.strings`（`UniCore` 的 `L()`）。共用代码里写着「这台 Mac」的句子在 `iOS.strings` 里换说法。
- 🔴 **改了 `project.yml` 里列着的 Mac 文件，要连 iOS 一起编**：`bash ios/build.sh`（十几秒）。

## 4. 与 Mac 不同的地方

- **笔宽**：库里的笔宽按「适合宽度下多少点」记，各端都按 1 倍画。手机页宽只有 390 点左右，照画会粗一倍多，所以按「页宽 800 点 = 1 倍」缩小（`PageInkLayer.inkScale`），只影响显示。安卓手机上没有这样处理，两边粗细会不同。
- **缩放**：1～8 倍（Mac 0.25～6）；双击在适合宽度与 2.5 倍之间切换。整页页图上限 2200 像素（Mac 2800），更清楚靠贴片。
- **页图缓存**：按机器内存给 192 / 320 / 512MB。
- **退到后台**：先把没落库的写完，再向系统要最多 20 秒把改动推上服务器；没推完不丢，下次打开接着推。
- **明文 HTTP**：服务器是用户自己架的，`Info.plist` 放开了 HTTP 限制（同安卓）。上架 App Store 时要向审核说明。

## 5. 分期

| 期 | 内容 | 状态 |
|---|---|---|
| I0 | 工程、共用代码、宿主类 | 代码完成 |
| I1 阅读 | 首页（本机 + 服务器）、连服务器、书库（分组 / 搜索 / 导入 / 改名 / 删除 / 保持离线）、阅读区、笔迹 / 高亮 / 批注 / 图片笔记显示、目录与书签、全文搜索、夜间模式、阅读进度、同步状态 | 代码完成，真机自测过；连服务器同步在 Mac 上（Catalyst）对临时服务器自测过，**手机连真服务器未验证** |
| I2 标注与手写 | 长按选字 → 拷贝 / 高亮 / 批注、改高亮、加书签、手写（四支笔）、橡皮、撤销重做、手指写字开关、选字手柄、框选（移动 / 缩放 / 剪切 / 拷贝 / 粘贴）、图层、笔与橡皮的调整、设置页 | 代码完成，真机自测过；**触摸手感 / Pencil 未验证** |
| I3 笔记与习题 | 批注排版显示、Markdown 笔记（书库里按目录列出，点开就能改、可见即所得、自动保存，新建 / 改名（别的笔记里的链接跟着改）/ 删除，键盘上方一排格式按钮；批注点图钉就能改、收起就存，用同一个编辑区）、草稿纸（长按页面或「更多」里新建，垫着那一页，写 / 擦 / 框选 / 纸样 / 平移缩放）、画板（无限 / 分页、放图、到底上拉加页）、习题（书库里按书 / 章节 / 错题本 / 收藏列出；选择、填空、主观题、阅读与完形，判题、错题本、收藏、标签、笔记、高亮、原题图、筛选、每题一张草稿纸）、日程（系统月历 + 当天事项，打勾、加、改、挪日子、删，计划的进度与整份删除）；网页课件、回顾点 | 批注、笔记、草稿纸、画板、习题、日程完成（真机自测过、截图看过；**触摸手感未验证**）；其余未开始 |
| I4 其余对齐 | 文字识别：设置里选引擎（Paddle 云端 / Mac 上的 OCR 服务）、书的「更多」与书库长按里「OCR 全部页」/ 停止、进度写在标题下面、用不用识别文字、滤水印（排队与落库是共用的 `OCRJobs`，菜单在 `OCRMenu`） | 代码完成，真机自测过（识别结果是假的，**没对着真服务跑过**） |
| | 全工作区搜索：书库的搜索框除了名字，还列题目、目录项、正文（书页 / 批注 / 笔记段落），点开停在那一处；`[[` 候选跟着有了按正文找的那一层。索引、来源、条目与 Mac 同一份（`SearchIndex` / `SearchSources` / `QuickOpenItem`），界面这一层是 `LibrarySearch`。索引第一次点进搜索框（或打 `[[`）时在后台建：iPhone 12 上 300 页 1.2 秒、内存多用 63 MB | 代码完成，真机自测过 |
| | 备份：书库「更多」›「备份」列出快照，立即备份 / 还原 / 导出 / 删除；除了共用的定时与打开后那一次，退到后台也做一份（30 分钟内做过就跳过）。还原后不退出 App，由 `WorkspaceSplitController.restore` 关掉再重开工作区；服务器工作区不给还原（以服务器上的为准） | 代码完成，真机自测过 |
| | 多窗口（iPad）、语义搜索 | 未开始 |
| I5 输入板 | 连 Mac 当手写板（`PROTOCOL.md`，对照安卓 `pad/`）。局域网里找 Mac、扫码 / 填地址配对；显示 Mac 眼下那一样（书页 / 草稿纸 / 画板 / 笔记 / 习题）；写、擦、撤销、框选、剪切复制粘贴当场到 Mac；互相跟随；长按选笔盘；批注、书签、目录；换文档；自己开一组习题来做；断线重连并补发 | 代码完成，对着真的 Mac 端自测过（Catalyst）；**真机、扫码、触摸手感、Pencil 未验证** |
| I6 其余内容 | 网页课件：书库里「网页」一段、显示、`window.unireader` 存取与只读查询、记住看到哪、页内查找、App 内链接、导入文件夹、改名 / 删除。回顾点：长按或「更多」里加，页边图钉，列表按范围 / 标签 / 期号筛，看完往后推。自建目录：加、改、删、从 PDF 目录复制、两份之间切换。最近删除（回收站）：放回、彻底删除、清空、留多久 | 代码完成，Catalyst 自测过；真机未跑 |

## 6. 已知缺口

- **Markdown**：编辑与只读都用引擎 v0.54.0 的 iOS 视图，接法在 `NoteText`，外观与链接、图片的找法和 Mac 同一份（`MarkdownLook`、`WorkspaceWikiIndex+Engine`）；存盘与外部改动的规矩同 Mac 的 `MarkdownDocView`。
  输入 `[[` 弹候选（笔记、批注、习题的笔记都有；`NoteLinkList`，列哪些同 Mac：`NoteLinkCandidates`）。
  SVG 图用系统网页视图在后台画成位图（`SVGPictures`，iOS 没有公开的读取接口）；```anim 能播放（`AnimBlockView`，播放逻辑与绘制同 Mac：`AnimPlayer` / `AnimPainter`，没有折叠的标题栏）；
  链到习题的地方显示做没做（`ExerciseLinkMarks`，同 Mac）。长按笔记 / 目录能挪目录、改目录名（`NoteFolderPicker`，`MarkdownDocView.move` / `moveFolder`）。还没接的：```grapher（显示成代码，见下）。
  删掉的笔记挪进笔记目录下的 `.trash`（iOS 没有系统废纸篓可用），在书库「更多」›「最近删除」里放回（本机删的不记得原来在哪一层，放回最外层）。
  没试过：第三方输入法、外接键盘。
- **习题**：判题、筛选、草稿都在共用的 `ExerciseDeck`，哪些东西什么时候露出来同 Mac 的 `ExercisePracticeView`。文章和题目够宽时左右并排（`PassageColumn`，720 点起）。题目列表里长按一道、或「选择」几道一起收藏 / 加去标签 /
  设章节 / 分组 / 解除关联 / 清做题记录 / 复制 / 删除（`ExerciseBatch`）。「设置原题区域…」在整页上拖框（`ExerciseRegionViewController`，规则与 Mac 共用 `ExerciseRegionDraft`）。没做的：让 Agent 批改（iOS 上没有 Agent）；链接里的 `redo=` 不认，按「错题才重来」处理。
- **日程**：没有「请 Agent 排计划」（iOS 上没有 Agent），没有到点提醒。
- **输入板**没接的：图层、调笔（笔由 Mac 给，在 Mac 上改）、书写锁定、直线笔、Pencil 悬停、橡皮和翻页模式下的长按选笔盘；画板上的图只能看；笔记只读、双链不跳；
  填空题与主观题只能看题（Mac 不收平板的作答，草稿纸能用）；批注的卡片不展开在页上，点图钉看。
  Pencil 落笔不等；手指落笔先等 0.12 秒或挪开一小段再发，第二根手指在这之前落下就当滚动。
- **Grapher 图形块**：渲染框架只有 macOS 目标，要给 `grapher-ng` 加 iOS 目标。
- Apple Pencil 的压感用的是系统当场给的估计值，没有接事后修正；压感曲线（幂 0.6）是估的，手感要有真 iPad 才能调（2026-12-25 在 iPadOS 17 虚拟机里试过手写笔：每秒 240 个点全收到、压感连续、手掌蹭到不断笔，见 §7）。Pencil 双击 / 挤压、悬停都没接。
- **文字识别**：App 退到后台或锁屏后系统会把它停住，正在识别的那几页可能失败；回来再点「OCR 全部页」会接着跑，识别过的不重跑。
  Mac 上的 OCR 服务默认只听本机，要让它听局域网（`OCR_HOST`）手机才连得上。

## 7. 运行与测试

- 只编译：`bash ios/build.sh`。装到接着的设备：`--install`；装好并在设备上跑自测：`--test`（报告与截图拷回 `build/dev/ios/device-test/`；后面加 `read` / `rest` / `find` 只跑一份）。不接线也行：配对过、和 Mac 在同一个局域网、手机没锁屏就能装能跑。
- **签名**：公司团队 T8F5T6HKG8（用户 2026-12-24 定「先用这个」），App ID 与 iPhone 12 已登记。换新设备 / 描述文件过期时用一次 `--register`（会改开发者账号，先问用户）。
- **模拟器**：本机没装 iOS 模拟器运行时，用户执行 `xcodebuild -downloadPlatform iOS`。iPad 的排版在有 iPad 之前靠它或下面的虚拟机看。
- **iPadOS 虚拟机**（用户自己的 `UniXNU-qemu` 工程，iPadOS 17.7，2026-12-25 起）：`install-app.py` 能把 App 装进去。我们最低要 26，装的是另编的 17 版（新接口用替身顶上，没有玻璃与副标题，
  不进仓库，本机在 `build/dev/ios/vm17/`：`build.sh` 编，`vm.sh install` / `vm.sh selftest [read|rest|find|pencil]`）。`pencil` 这份（`SelfTest+Pencil`）是 App 出题、虚拟机的手写笔工具替人画，走真的系统触摸。
  看得了 iPad 排版、手写笔、手掌误触；看不了 26 的外观、手感与真机性能。🔴 虚拟机由另一个会话维护，用之前先问它。
- **自测**：`bash ios/selftest.sh`（连编译约 1 分钟）。分三份同时跑：`read` = 阅读与标注，`rest` = 笔记 / 画板 / 习题 / 连服务器，`find` = 网页 / 文字识别 / 书库搜索 / 笔记里的演示与 SVG / 整理（换目录、几道题一起改） / 备份，各用各的家目录与报告；真机上一份顺着跑完。同一份 UIKit 代码以 Mac Catalyst 方式直接在 Mac 上跑，另起包名、临时家目录、不抢前台：建工作区 → 导入 → 出图 → 跳页 / 滚动 / 缩放 →
  选字高亮 / 批注 → 写 / 擦 / 撤销 → 改宽度 → 夜间 → 合上重开，逐项核对界面状态与库里的数据并截图（`ios/Sources/SelfTest/`，只在 Debug 包里；真机上用 `ios/build.sh --test`）。
  另起一台只听本机的临时服务器（端口 18792，跑完就关），测连服务器：下载工作区、PDF 自动下、开着时收别的设备的改动且页面不动、本机改动推上去、断网照写、连上补传
  （`SelfTest+Server.swift`，「另一台设备」是同一工作区的另一份副本；真机上没有临时服务器，这几项跳过）。
  证明不了：触摸手势本身、Pencil、长时间使用的性能与内存、手机的本地网络授权。
- **输入板自测**：`bash ios/selftest.sh pad`（连编译约 1 分钟）。一头是 Mac 自测副本里真的 `LANServer` + `AppModel`（用例 `padHost`，端口 18870 起，只连 127.0.0.1），一头是 iOS 自测（`SelfTest+Pad.swift`），两边各自核对。
  两边不互相发暗号，只看自己这边的状态走到哪一步；一头做得很快时另一头可能还没走到，现场（开着哪些窗口、原来有几笔）要在一开头就记。
- 共用部分另由 Mac 的模块测试 / 界面测试 / 自测覆盖。

## 8. 踩过的坑

- **平板上内容左右要贴安全区**：26 的书库栏浮在内容上面，贴 `view.leadingAnchor` 的界面左边一截会被它盖住（笔记、画板、习题都中过，2026-12-25 示例工作区那边看截图发现）；iPadOS 17 的虚拟机里两栏是分开的，看不出来。自测 `besideLibrary` 查，新加的内容界面照着加一条。
- **重排钉回用的位置要跟着跳转走**：`ReaderView.refit` 用 `lastEmitted` 钉回，跟随途中不上报、它也就不更新，从目录 / 搜索 / 回顾点跳过去后不碰屏幕直接旋转，会回到跳转前（2026-12-25 自测抓到）。`followStep` 里一起记。
- 🔴 **没有 `DocTabModel` 的会话要自己给 `inkLayers`**：笔迹按可见图层过滤，图层是空的就一笔不画，而数据、落库、同步全都正常（2026-12-25 输入板，看截图才发现）。写自测时核对「画出来了」（`PageLayerGroup.ink` 有笔迹、有位图），别只核对数据。
- 🔴 **手机上（分栏收起）别在同一拍里既换掉正显示的内容、又退回书库**：两栏共用一条导航栈，系统抛 `Layout requested for visible navigation bar`（2026-12-24 真机自测抓到，Catalyst 是并排的、跑不出来）。先 `show(.primary)`，书库露面后再换（`WorkspaceSplitController.boardGone`）。
- 🔴 **iOS 版 `PDFPage.characterIndex(at:)` / `characterBounds(at:)` 的下标不数换行符，`string` 与 `selection(for: NSRange)` 都数**（2026-12-24 量出来）：直接混用，每往下一行多错一个字，长按靠下的行会选错词。换算与核对在 `ReaderView.stringIndex`。
- 手机上正在播推入动画时调 `setViewControllers`，系统推迟到动画结束才换，这期间 `viewControllers` / `topViewController` 还是旧的（2026-12-24 真机上量到约 0.6 秒，时有时无）：
  最后的结果是对的，但开完马上去问「现在开着什么」会拿到旧的；自测里一律 `wait`。
- 整列内容「不超出屏幕」的宽度约束要设成必须满足：图片视图按自身像素宽抢宽度，约束能让步时整列会被撑到屏幕外（2026-12-24 习题的原题图，真机截图里看出来的，Catalyst 窗口宽、看不出）。
- 选字手柄用系统的 `UITextSelectionDisplayInteraction`（`SelectionHandlesView` 只回答「选区有哪几行」）；Mac 上（Catalyst）系统不画手柄，样子要在真机截图里看。
- 🔴 **`PDFPage.selectionForWord(at:)` 在 iOS 版 PDFKit 里抛异常**（`-[PDFPage rvItemAtPoint:]` 不存在，2026-12-24 Catalyst 27.3 实测；真机没验证）：长按选字用自己的 `ReaderView.wordSelection`，别改回去。
- Catalyst 里 Objective-C 异常会被 Mac 的事件循环吞掉：表现是主线程空闲、主队列再也不动。自测会把异常写进报告目录的 `exception.txt`。
- 缩放过的 `docView` 不能直接改 `frame`，要改 `bounds` + `center` + `contentSize`（`ReaderView.setDocumentSize`）；宽度变了先回到 1 倍再重排。
- 位置上报有频率限制，停下来的最后一次必须单独补报（`maybeEmit(final:)`），不然阅读进度停在旧位置。
