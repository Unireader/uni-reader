# 构建细则 — 发布 / 第三方包 / 子工程约定

从 `AGENTS.md`「构建与验证」拆出的完整细节（2026-09-26 拆分）。主文件只留常用构建命令与产物纪律。

## 发布到 GitHub（`scripts/release.sh`，2026-09-16 加，2026-09-18 补 Sparkle 自动更新）

公开仓库 `Unireader/uni-reader` 的 release，附件 = 公证并装订过的 zip + dmg；正式版还会把这次更新
写进仓库根目录的 `appcast.xml`（Sparkle 用，托管在 `raw.githubusercontent.com` 的 `main` 分支，
Swift 侧集成见 `Sources/App/UpdaterService.swift`）。流程：

1. **Agent 先写发布日志** `release-notes/v<版本>.md`：先看 `docs/TODO.md`「下次发布日志要写的」那一节（写进去后删掉那几条）；中文 + 英文各一份，只写上次发布以来的改动，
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
- 公证配置名默认 `zqsd-notary`，不同就 `NOTARY_PROFILE=<配置名> ./scripts/release.sh …`。
- `release.sh` 与 `package.sh` 的「读改版本号 / archive + 导出 / 校验签名 / 公证（只认 `status: Accepted`）/ 装订打 zip」共用 `scripts/lib/macos-build.sh`，appcast 插入在 `scripts/lib/appcast-insert.py`；改了跑 `bash scripts/tests/release-lib-test.sh`（`check.sh` 里也跑，含 shellcheck）。
- **`--prerelease` 版本不进 Sparkle 更新通道**（appcast.xml 只收录正式版）——本项目暂不做「预发布 beta
  channel」这层偏好开关，2026-09-18 与用户确认过，以后要加再补；用这个方式最简单也最安全，不会有人被
  自动推到未测试的构建。
- **Sparkle EdDSA 密钥**（`Sources/Info.plist` 的 `SUPublicEDKey` + 本机登录钥匙串里的私钥）首次发布前
  只需生成一次：`xcodegen generate` → 解析 SPM（`xcodebuild … -resolvePackageDependencies`）→
  `build/dev/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys` 打印公钥，粘进
  `Sources/Info.plist` 再 `xcodegen generate` 一次。⚠️ 公钥一旦随首次发布公开，**严禁更换**——换了
  老版本会拒绝所有未来更新。密钥生成这步涉及本机 Keychain 写入，按项目规矩交给用户自己跑，Agent 不代跑。

## 第三方包（SPM）

目前五个（Markdown 引擎是本地路径引用的自家包，见第一条）：

- **`markdown-engine-native`**（2026-12-02 起，自家开发：GitHub `markdown-engine-native/markdown-engine-native`，
  MIT 或 Apache-2.0）——笔记 / 批注 / 气泡 / Agent 回复 / 习题 / 日程说明的全部 Markdown 显示与编辑。
  Rust 核心（解析、排版、编辑规则、公式 RaTeX、代码着色）+ Swift 包 `MarkdownEngineNative`（AppKit 视图
  `MarkdownEditorView` / `MarkdownStaticView`、引擎包装 `MDEngine`、绘制、图片、自定义块），C 接口模块 `CMarkdownEngineNative`。
  替换了之前的 `swift-markdown-engine` fork（0.15.0-xvan.13）连同它带的 RaTeX、只给它着色用的 HighlighterSwift。
  - **怎么引用**：`project.yml` 里 `MarkdownEngineNative: path: build/mdcore/src`。`bash scripts/build-mdcore.sh` 把钉住的
    tag（脚本里的 `MDCORE_TAG`，现 **v0.53.0**）检出到 `build/mdcore/src`，再跑引擎自带的 `scripts/build-xcframework.sh`
    离线编出 `apple/CMarkdownEngineNative.xcframework`（arm64 + x86_64 通用；没改动时一两秒）。
    装了 iOS 的三个 Rust 目标（`rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-ios-macabi`）时一并编进 iOS 切片，iOS 版（`ios/`）用同一份；
    🔴 别直接跑引擎的 `build-xcframework.sh`：不带 `--ios` 会重新打包成没有 iOS 的版本。
    🔴 **xcodegen / xcodebuild 之前先跑这个脚本**：包的 binaryTarget 是本地路径，Xcode 解析包时 xcframework 就得在，
    所以不能放进 Xcode 的编译前脚本阶段；`scripts/release.sh` / `package.sh` 开头会自动跑。
    🔴 别把 `path:` 改成指向 `../markdown-engine-native`（那是开发目录，随时有没发布的改动）；升级只改 `MDCORE_TAG`。
    检出目录里的源码被改过脚本会报错停下（删掉 `build/mdcore/src` 重跑）。
    安卓（2026-12-11 起，`ANDROID-MDCORE-PLAN.md`）：`bash scripts/build-mdcore.sh --android` 再编 `libmdcore.so`（引擎的 `build-android.sh --lib-only`），
    安卓工程把 `build/mdcore/src/android/markdown-engine` 当模块引用；编安卓前跑这条。
  - **要装的**：Rust（`~/.cargo/bin`）+ `aarch64-apple-darwin`、`x86_64-apple-darwin` 两个目标（2026-12-02 用户已装）；
    cargo 一律离线，依赖缺了按报错在 `build/mdcore/src` 里跑一次 `scripts/fetch-deps.sh`（联网，交给用户）。
  - **UniReader 这边的接法**（代码在 `Sources/Markdown/`）：`MarkdownLook`（系统颜色 / 气泡纸白钉死、批注的小尺度标题与缩进、
    菜单文字先走 App 的 `Localizable.strings`）、`NoteMarkdownLinks`（`WorkspaceWikiIndex.swift`：图片先按笔记目录再按附件找法、
    链接 `[[…]]` → 解析好的 `LinkTarget` 交给阅读窗格 / 小窗，规则在 `NoteLinkClick`）、`NoteCustomBlocks`（`FencedBlocks.swift`：```grapher / ```anim 的高度、可操作视图、静态图）、
    `WorkspaceWikiIndex.wikiInfo`（`[[…]]` 在不在 / 显示 `p.N` / 悬停书名）、`LatexCheck`（`MDEngine.mathError`）。
    粘贴 / 拖进来的图片（v0.8.1 `onPasteImageMarkdown`，用户 2026-12-02 定）：只有整页笔记 `MarkdownDocView` 接（服务器镜像不接），
    存进笔记所在源根下的 `attachments/`、正文写 `![[文件名]]`（`WorkspaceManager.saveNoteAttachment`，同 MCP `add_markdown_image` 的位置与写法）；
    批注编辑框不接（图片不插入）。粘贴网页 / Word 内容转 Markdown 是引擎自己做的，App 没接管 `paste(_:)`、没注册拖放。
    笔记嵌入（v0.10.1 `resolveEmbed`，用户 2026-12-02 定只在笔记里接）：整页笔记 / 笔记小窗里单独一行的 `![[笔记]]`、`![[笔记#标题]]`
    框出来显示那篇（`MarkdownDocView.embeddedMarkdown`：按 `[[…]]` 的规矩找，开着的用编辑器里的正文、否则读文件）；别的笔记存了 / 外部改了 /
    笔记增删改名时，有嵌入的才 `reloadEmbeds()`。Agent 回复、批注、气泡不接（照旧是链接）。
    中英文自动间距（v0.11.0 `cjkLatinSpacing`，用户 2026-12-02 定：设置 › 阅读 › Markdown 加开关、默认开）：所有视图建好后
    `MarkdownLook.track(_:)` 登记（整页笔记、批注编辑框、气泡、Agent / 习题 / 日程），`MarkdownLook` 听 UserDefaults 变化当场换；
    换完发 `MarkdownLook.cjkSpacingChanged`，气泡卡片（`ReaderCardView`）据此按新高度重排，Agent 回复经 `onHeightChange` 自己重排。
    宽表格横向滚动（v0.12.0，默认行为）：两个视图自己接滚轮；批注气泡的正文 `acceptsMouse = false` 收不到，由卡片
    `ReaderCardView.scrollWheel` 先问 `engine.scrollTable(with:in:)`（横着划、在宽表格上才接），其余照旧给正文容器 / 页面。
    视图的宿主：整页笔记 `MarkdownDocView`、批注编辑框 `MarkdownEditorHost`（`NoteSheets.swift`）、气泡 `BubbleMarkdown`
    （`ReaderBubbleViews.swift`）、Agent / 习题 / 日程 `StaticMarkdownView`。
  - **样张**：界面测试 `SampleSheetsTests.testMarkdownEngineLooks`（Agent 回复深浅色、气泡、编辑区各一张）：`bash scripts/uitest.sh --only SampleSheetsTests --samples <目录>`。
  - **有问题找引擎那边**：引擎由用户另开的会话（`markdown-engine-native-db`）维护，缺接口 / 行为不对直接发消息给它，
    别在 App 这边写绕法（2026-12-02 用户：「缺什么和我说」）。
- **Sparkle**（`from: "2.9.1"`，2026-09-18 加）——`Sources/App/UpdaterService.swift` 薄封装
  `SPUStandardUpdaterController`，菜单「UniReader › 检查更新…」与设置 ›「通用」的「更新」区块共用它；
  UniReader 不在 sandbox，不需要 Installer XPC service 或额外 entitlements。
- **`swift-acp`**（自家 fork `Unireader/swift-acp`，`exactVersion: 0.1.0-unireader.2`（2026-12-11 起，收消息切分改成接着扫），2026-09-18 加，MIT）——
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
