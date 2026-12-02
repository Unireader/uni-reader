# 构建细则 — 发布 / 第三方包 / 子工程约定

从 `AGENTS.md`「构建与验证」拆出的完整细节（2026-09-26 拆分）。主文件只留常用构建命令与产物纪律。

## 发布到 GitHub（`scripts/release.sh`，2026-09-16 加，2026-09-18 补 Sparkle 自动更新）

公开仓库 `Unireader/uni-reader` 的 release，附件 = 公证并装订过的 zip + dmg；正式版还会把这次更新
写进仓库根目录的 `appcast.xml`（Sparkle 用，托管在 `raw.githubusercontent.com` 的 `main` 分支，
Swift 侧集成见 `Sources/App/UpdaterService.swift`）。流程：

1. **Agent 先写发布日志** `release-notes/v<版本>.md`：中文 + 英文各一份，只写上次发布以来的改动，
   按功能归类、用日常说法（commit 里的内部实现细节不写），界面文案以 `Localizable.strings` 为准。
   两段标题（`## 中文` / `## English`）前各加一行不可见的 `<!-- lang:zh -->` / `<!-- lang:en -->`
   HTML 注释——GitHub 正文渲染不受影响，release.sh 靠它把 appcast 里的更新说明拆成中英文两份，
   Sparkle 按用户系统语言显示对应的那份；没打这两行 marker 的旧发布日志会退化成一份不分语言的说明。
2. 演练：`./scripts/release.sh <版本> --notes-file release-notes/v<版本>.md --dry-run`
   （检查 + 改版本号 + Debug 编译，跑完还原 `project.yml`；不提交、不公证、不推送、不碰 appcast）。
3. 正式发布：同一条命令去掉 `--dry-run`。会推送 main 和 tag 并公开发布，**Agent 跑之前必须先得到用户确认**。
   2026-09-16 在 Agent 会话里 `notarytool history` 曾两次报「No Keychain password item found」，
   过一会儿又能读到（原因未确认）；再遇到就重试一次，仍失败再问用户。

- 版本号由脚本改（构建号自动 +1），发布日志随版本号一起提交成 `release: v<版本>`；要求工作区干净（发布日志除外）、在 `main` 上、不落后 `origin/main`。
- 公证全部通过后才打 tag、`git push --atomic` 推 main + tag，再 `gh release create --verify-tag`；中途失败远端不变，脚本会打印撤销命令。
- appcast.xml 的提交/推送放在 `gh release create` **之后**（这样 appcast 里的下载链接一发布出去就能打开）；
  这一步失败时 release 本身已经发出去了，脚本会打印手动补推 appcast 的命令。
- 编译走 `-derivedDataPath build/dev -disableAutomaticPackageResolution`，不联网拉包；
  Sparkle 的 `sign_update`/`generate_keys` 工具也是从 `build/dev/SourcePackages` 这份缓存里找，同样不现场拉包。
- 公证配置名默认 `noticky-notary`，不同就 `NOTARY_PROFILE=<配置名> ./scripts/release.sh …`。
- **`--prerelease` 版本不进 Sparkle 更新通道**（appcast.xml 只收录正式版）——本项目暂不做「预发布 beta
  channel」这层偏好开关，2026-09-18 与用户确认过，以后要加再补；用这个方式最简单也最安全，不会有人被
  自动推到未测试的构建。
- **Sparkle EdDSA 密钥**（`Sources/Info.plist` 的 `SUPublicEDKey` + 本机登录钥匙串里的私钥）首次发布前
  只需生成一次：`xcodegen generate` → 解析 SPM（`xcodebuild … -resolvePackageDependencies`）→
  `build/dev/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys` 打印公钥，粘进
  `Sources/Info.plist` 再 `xcodegen generate` 一次。⚠️ 公钥一旦随首次发布公开，**严禁更换**——换了
  老版本会拒绝所有未来更新。密钥生成这步涉及本机 Keychain 写入，按项目规矩交给用户自己跑，Agent 不代跑。

## 第三方包（SPM）

目前六个：

- **`swift-markdown-engine`**（2026-09-26 起用自家 fork；2026-10-11 从 `Unireader/swift-markdown-engine` 的
  `unireader` 分支换到 `xVanTuring/swift-markdown-engine` 的 `xvan` 分支，和 Perch 共用——
  上游把智能引号写死为开，笔记里 `'` 会变 `’`，当初 fork 就是为了加 `SpellCheckingPolicy.automaticQuoteSubstitution`
  （上游 0.14.0 已合并），两处编辑区都关掉；
  `project.yml` 里 `exactVersion` 钉死，现 **0.15.0-xvan.13**（2026-12-02：新产品 `MarkdownEngineRaTeX`，公式改用 RaTeX，见下面「RaTeX」一条；`.12` 2026-11-24：编辑宽表格单元格时无限递归崩溃，见 `docs/agents/PITFALLS.md`「宽表格覆盖层先设 frame 后登记」；`.11` 2026-11-20：表格里 `p.N` 链接悬停显示书名与页码、Agent 面板 / 习题正文的表格链接能点，见 `docs/MARKDOWN-NOTES-PLAN.md §24`；`.10` 同日：表格单元格里的链接显示成链接、点了能打开，同一节；`.9` 同日：公式里 `aligned` 任意列数、`\\[6pt]` 行距、`aligned` 的 `=` 间距与矩阵单元格样式恢复，见 `docs/agents/PITFALLS.md`「SwiftMath 的 `aligned` 只认两列」；`.8` 同日：callout 折叠、Agent 面板 / 习题正文与复制成 HTML 认 callout 和引用里的公式；`.7` 同日：引用块里的块公式 + Obsidian callout，都见 `docs/MARKDOWN-NOTES-PLAN.md §23`；`.6` 2026-11-16：`$k|A|$`、列表 / 引用块里高公式撑开行、表格里公式的 `|` 不拆格、书页链接只显示 `p.N`；`.5` 同日：行内公式认 `$|A|$` 这类绝对值 / 行列式，见 `docs/agents/PITFALLS.md`「行内公式」⑦；`.4` 2026-11-14：点进表格单元格不再把正文视图降级成 TextKit 1，见 `docs/agents/PITFALLS.md`「Markdown 笔记 / 引擎」第一条；`.3` 2026-11-13：拖动改宽度提速、圆角表格、只读按段接口、中文表格折行、拖选经过表格的高亮 / 单元格编辑框 / 行列手柄，逐条写在 `project.yml` 注释；`.3` 带的「编辑单元格时整张表偶尔不画出来」由 `.4` 修掉；更早的：0.14.0-xvan.10 2026-11-11：2026-11-11：`$x, y$` 这类逗号分隔的变量列表算公式，见 `docs/agents/PITFALLS.md`「行内公式」⑥；`.9` 同日：公式里的中文画得出来了、写在下标 / 上标里的中文也算公式，见同一条 ④；`.8` 同日：行内公式不再被裁——图片按实际墨迹定上下边界、公式撑开所在行，样张对比的做法见 `project.yml` 注释；`.7` 是 2026-10-20 从 `.1` 升上来：多了 grapher 图形块用的
  `FencedBlockRenderer` / `renderedBlockFrames`，以及 Perch 那边打的 `.2`~`.6`——表格默认就地编辑，
  🔴 **表格右键菜单引擎不再自带、由 App 出**（`Sources/Markdown/TableEditMenu.swift`，两处编辑器都接
  `onTableCellContextMenu`，测试 `spike/table-edit-menu-test.swift` 11 项），`$$` 编辑时实时预览、自动配对补全、
  智能引号默认关；`.1` 本身 = 上游 main + 下面这些 fork 修复 + Perch 的链接 id 修复；
  修复的来历按旧版本号记：`0.13.0-unireader.2` 2026-10-05 修代码块选中：折行行底色盖住选区、
  围栏选中时露出来；`.3` 2026-10-07 修行内公式：`\,` 与 `u(x,y)` 不认、选中时结尾 `$` 露出来；`.4` 同日：
  `y'` 与纯数字算公式、中文不再被错配成公式、`**` 挨着中文时能结束加粗；`.5` 同日：空白命令挨着加减号时
  SwiftMath 断言崩溃（Debug 包）、每条公式渲染完释放临时对象；都见
  `docs/agents/PITFALLS.md`），改 fork 的做法写在 `project.yml` 注释里；本地克隆在
  `../swift-markdown-engine`（克隆本身检出的就是 `xvan`），改它时用 `git worktree` 在
  `../swift-markdown-engine-worktrees/` 下另开目录，别动那个克隆当前检出的分支；工作目录改过名（2026-10 的
  agent-home → agents-home）后 worktree 与克隆互相找不到（`fatal: not a git repository`），在克隆里
  `git worktree repair <worktree 路径>` 即可；
  在 worktree 里跑 `swift test` 不联网的办法：`swift package config set-mirror` 把 HighlighterSwift / SwiftMath
  指到 `build/dev/SourcePackages/repositories/` 里现成的仓库，跑完 `unset-mirror` 撤掉（`.swiftpm/` 别提交）；
  撤掉后 worktree 里的 `Package.resolved`（引擎 gitignore 了它）还记着镜像时的写法，下次直接编会报
  `Package.resolved file is corrupted or malformed`——重新 `set-mirror` 就好，别去改它；
  `git stash -u` 会把 `.swiftpm/` 的镜像配置一起收走，想在原版代码上对比测试，用另一个停在原版提交的 worktree；
  开发期让 App 用本地引擎：`project.yml` 临时写 `path:` 指向 worktree，**发布前必须推送、打 tag、换回 `url` + `exactVersion`**；
  2026-11-13 发了 `0.15.0-xvan.3`（`xvan` 快进到 `perf/live-resize` 的 `0a6e1e9`，tag 与两个分支已推送），`project.yml` 已换回 `url` + `exactVersion`；
  2026-12-02 发了 `0.15.0-xvan.13`（`xvan` 快进到 `feat/ratex` 的 `e8f0683`，worktree `ratex-bridge`，tag 与两个分支已推送），`project.yml` 已换回 `url` + `exactVersion`、去掉本地 RaTeX 包；
  2026-11-24 发了 `0.15.0-xvan.12`（`xvan` 快进到 `fix/table-cell-recursion` 的 `dd3331d`，worktree `cell-recursion`，tag 与两个分支已推送）；
  2026-11-20 发了 `0.15.0-xvan.11`（`xvan` 快进到 `feat/table-links` 的 `3309ca0`，worktree `table-links`，tag 与两个分支已推送）；
  2026-11-20 发了 `0.15.0-xvan.10`（`xvan` 快进到 `feat/table-links` 的 `ae2fda0`，worktree `table-links`，tag 与两个分支已推送）；
  2026-11-20 发了 `0.15.0-xvan.9`（`xvan` 快进到 `fix/latex-tables` 的 `26bff24`，worktree `latex-tables`，tag 与两个分支已推送）；
  2026-11-20 发了 `0.15.0-xvan.8`（`xvan` 快进到 `feat/callout-display` 的 `8f4c460`，worktree `callouts`，tag 与分支已推送）；
  2026-11-20 发了 `0.15.0-xvan.7`（`xvan` 快进到 `feat/callouts` 的 `848a7f8`，worktree `callouts`，tag 与两个分支已推送）；
  2026-11-16 发了 `0.15.0-xvan.6`（`xvan` 快进到 `fix/latex-abs-value` 的 `b42cfff`，worktree `abs-value`）；
  2026-11-16 发了 `0.15.0-xvan.5`（`xvan` 快进到 `fix/latex-abs-value` 的 `4e597c5`，worktree `abs-value`，tag 与分支已推送）；
  2026-11-14 发了 `0.15.0-xvan.4`（`xvan` 快进到 `fix/cell-caret-textkit1` 的 `e1ec26d`，worktree `cell-caret`，tag 与分支已推送）；
  worktree `resize-perf` 现在检出的是排查表格空白的 `fix/table-blank` 分支（临时日志，未提交）；
  🔴 **升级前后都跑一遍 `spike/markdown-relayout-cost.swift`**——0.9.0 每敲一个字按整篇算账，17K 字的笔记 56ms/字、
  52K 字 159ms/字（一帧才 16.7ms），0.13.0 恒定 9~12ms/字不随全文长度涨；量的是主线程 CPU 时间，用法见文件头，
  改动前后对比一眼就知道有没有退步）——笔记编辑器 sheet（`MarkdownNoteEditor`）与气泡正文只读渲染
  （`MarkdownNoteReader`，允许 SwiftUI 的两处之一）用它。取两个产品：核心 `MarkdownEngine`（零外部依赖）+
  `MarkdownEngineRaTeX`（2026-12-02 起，笔记里的 `$…$` / `$$…$$` 公式，传递依赖 **RaTeX**，见下面一条；
  2026-09-16 ~ 12-02 取的是 `MarkdownEngineLatex`，传递依赖 SwiftMath，那个产品还在引擎里、App 不再取）。
  公式渲染器 = `NoteLatexRenderer`（套在引擎的 `RaTeXBridge` 外面：`$$` 块按 display 样式排 + 缓存封顶）；
  某条公式能不能渲染，用 `spike/latex-look.swift` 出样张看（排不出来的打印 RaTeX 的报错原因）。
  引擎的第三个产品 `MarkdownEngineCodeBlocks`（代码着色桥接层）**不取**，原因见下一条。
- **RaTeX**（2026-12-02 加，MIT，[erweixin/RaTeX](https://github.com/erweixin/RaTeX)）——KaTeX 兼容的公式排版（Rust 核心 +
  Swift / CoreGraphics 绘制），引擎 `MarkdownEngineRaTeX` 依赖它（引擎 `Package.swift` 里 `exact: "0.1.16"`，0.x 版本接口可能变，
  升级按全量回归走：`spike/latex-regress.swift` 前后各跑一次比对 + `spike/latex-render-test.swift`）。正式版的 Swift 包是**远端预编译
  XCFramework**（URL + 校验和，macOS 切片 20MB 静态库），KaTeX 字体 540K 随包。选它的经过：用户 2026-12-02 普查工作区公式，
  SwiftMath（1.7.3 / 上游 main 都试过）排不出来的太多；RaTeX 在 4 个工作区笔记 + 习题的 10800 条公式里只有 2 条笔误排不出来。
  安卓（仍是 JLaTeXMath）以后也换 RaTeX 的 AAR，见 `docs/TODO.md`。
  开发期不联网的做法（同 SwiftMath 时代）：RaTeX 源码克隆在 `../RaTeX`（tag `v0.1.16`），Release 里同一个 `RaTeX.xcframework.zip`
  （sha256 写在它 `Package.swift` 里）解压到 `platforms/ios/RaTeX.xcframework`、把它 `Package.swift` 的 `binaryTarget` 改成 `path:`，
  `project.yml` 加本地包 `RaTeX: path: ../RaTeX` 顶替远端；**发布前删掉这个本地包**。
  🔴 本地包按**文件夹名**认身份：引擎 worktree 别起名叫 `ratex`（会和 RaTeX 包撞成同一个，报「cyclic dependency」），用 `ratex-bridge`。
  spike 手工链接 RaTeX：`$P/MarkdownEngineRaTeX.o $P/RaTeX.o $P/libratex_ffi.a`，加 `-I $P/include`（Xcode 把 `RaTeXFFI` 的
  modulemap 复制在那里），字体包 `RaTeX_RaTeX.bundle` 复制到可执行文件旁边；跑的时候带 `CFFIXED_USER_HOME=<临时目录>`
  （桥接层的磁盘缓存与 App 共用 `~/Library/Caches/MarkdownEngineRaTeX`）。
- **HighlighterSwift**（`exactVersion: 3.1.0`，2026-10-05 加，MIT）——Agent 面板代码块按语言着色
  （`AgentCodeHighlighter`，`ACP-AGENT-PLAN.md §7.1`）。它本来就是引擎的传递依赖（早已解析在 Package.resolved），
  改为直接依赖是为了绕开引擎桥接层「没写语言 / 不认识的语言就让 highlight.js 挨个猜」（60 行 0.35~0.6 秒）。
  highlight.js 跑在 JavaScriptCore 里，带 ~1MB 脚本 + 主题 CSS 进 app 包（`Highlighter_Highlighter.bundle`）。
  Debug 包里它每遇到主题没定义的样式类就 `print` 一行 `WARNING MISSING STYLE`（包里的 `#if DEBUG`），无害。
- **Sparkle**（`from: "2.9.1"`，2026-09-18 加）——`Sources/App/UpdaterService.swift` 薄封装
  `SPUStandardUpdaterController`，菜单「UniReader › 检查更新…」与设置 ›「通用」的「更新」区块共用它；
  UniReader 不在 sandbox，不需要 Installer XPC service 或额外 entitlements。
- **`swift-acp`**（自家 fork `Unireader/swift-acp`，`exactVersion: 0.1.0-unireader.1`，2026-09-18 加，MIT）——
  Agent 面板的 ACP 客户端，取 `ACP` + `ACPModel` 两个产品；fork 怎么改、怎么打 tag 见 `ACP-AGENT-PLAN.md §2`。
- **`mlx-swift-lm`**（Apple 的 `ml-explore/mlx-swift-lm`，`exactVersion: 3.32.3`，2026-11-14 加，MIT）+
  **`swift-transformers`**（`huggingface/swift-transformers`，`exactVersion: 1.4.0`，Apache-2.0）——语义搜索的本机嵌入模型
  （`Sources/Search/LocalEmbedding.swift`，`SEARCH-PLAN.md §5.4`）。只取 `MLXEmbedders` + `MLXLMCommon` + `Tokenizers`；
  不取 `MLXHuggingFace` 宏与 swift-huggingface 下载器（下载自己写，好换镜像、钉提交号）。传递依赖 `mlx-swift`（带 Metal 着色器）等。
  🔴 **编 MLX 要 Xcode 的 Metal 工具链**：`xcodebuild -downloadComponent MetalToolchain`（新版 Xcode 默认不带，没有就报
  `cannot execute tool 'metal' due to missing Metal Toolchain`；新机器 / 换 Xcode 后先让用户装）。
  `import MLX` 只许出现在 `LocalEmbedding.swift`（MLX 导出 `Memory`、`Device`、`Stream` 这类通用名字，别让它们漏进别的文件）。
  对比测试在 `spike/embed-bench/`（独立 SPM 工程，产物 `build/dev/embed-bench/`）。

包解析落在 `build/dev/SourcePackages/`，新克隆或 `rm -rf build` 之后首次编译要先
`xcodebuild … -derivedDataPath build/dev -resolvePackageDependencies`（联网拉包 = 装依赖，
**按用户规矩给命令让用户跑**，别自己跑）。升版本只改 `project.yml` 再解析。

## ~~采集页前端（`web/`）~~

2026-10-30 删除：App 不再带网页（`capture.html` / `wire.js` 不再进 App 包，`scripts/build-web.sh` 一并删掉，
发布与打包不再需要 npm）。网页由独立服务器自己提供（`SERVER-MODE-PLAN.md` S6）。

## 产物纪律补充（细则在 AGENTS.md 表格里，这里只留背景）

- 定这条的起因（2026-09-03）：同一份 app 在 `build/` 和 DerivedData 各躺了一个。
- `-derivedDataPath build/dev` 省掉时，xcodebuild 写进
  `~/Library/Developer/Xcode/DerivedData/UniReader-<一长串随机码>/`：路径随机、用户找不到、
  也不知道该清哪个。编译验证也走这条，别为「反正不要产物」而省。
- 给用户实测**别跑 `package.sh`**：那是 Release + Developer ID + 公证（要等几分钟）且会自动 bump 版本号。
  Debug 包够用。（同款规矩：安卓是 `android/pack.sh --debug`，产物在 gradle 标准位
  `android/app/build/outputs/apk/debug/`。）
- `package.sh` 只清自己的 archive/export/zip，**不碰 `build/dev`**，两者可以长期共存。
- 整个 `build/` 已在 `.gitignore` 里；要清干净就 `rm -rf build`。
- 例外只有一个：**用 Xcode GUI 打开项目时它仍写自己的 DerivedData**，那份不归本约定管、也别拿它
  当交付物；命令行一律按表来。

## 子目录自带 AGENTS.md（`android/` 就是这么做的）

`android/` 是**独立 git 仓库**（根仓库 `.gitignore` 忽略了它，安卓改动在那边单独提交），所以安卓端的规则
**写在 `android/AGENTS.md` 里**（`android/CLAUDE.md` 是它的软链，与根目录同款约定），跟着安卓仓库一起走；
根目录那份只留一句引用，不复制内容——**同一条规则只在一处维护**，避免两边各改一半互相矛盾。

新增其他子工程（如将来的 Windows 端）照此办理：子目录自己写 `AGENTS.md` + `CLAUDE.md` 软链，
根目录在「文档地图」加一行指过去。跨端契约（`PROTOCOL.md`、schema、跨平台方案文档）仍留在根目录，
子目录用 `../` 相对路径引用，别在子目录里复制一份。
