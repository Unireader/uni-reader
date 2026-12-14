# ANDROID-MDCORE-PLAN — 安卓的 Markdown 显示换成 markdown-engine-native

> 2026-12-11 开始（`TODO.md` 0c）。用户 2026-12-02 定「Mac 先换、安卓后续」；2026-12-11 定安卓 App 最低版本提到**安卓 12（API 31）**。
> 引擎问题直接问引擎会话 `markdown-engine-native-a8`（带版本、代码片段、实际 / 预期效果、报错原文）。

## 现状摘要（2026-12-11）

- **为什么换**：安卓现在用 Markwon 4.6.2 + ext-latex（JLaTeXMath）+ ext-tables，和 Mac 的显示不一致：`\xlongequal` 等公式排不出、
  表格合并单元格（`<` / `^`）显示成字符、`==高亮==` 要自己写插件。换成同一个引擎后，公式（同一版 RaTeX、KaTeX 字体在核心里）、
  表格、链接两端一致，`MCPGuidance.math` 里安卓相关的两句（`\xlongequal`、合并单元格）可以删。正文用各自系统字体，整段断行位置可能不同。
- **进度**（2026-12-11）：引擎 v0.39.0（Mac App 编过；Mac 上表格卡片默认关）。S0~S4 都已做，**待用户真机看观感**：
  - S1 笔记阅读（`shared/MdRender`，图晚到用 `reloadImages`）、Agent 回复（`shared/MdStream` 80ms 并流）；
  - S2 习题（`ExerciseScreen.blocks` = `MarkdownStaticView`，`ExMarks` 改用 `setHighlights` / `selectionMenuItems` / `selectable`，点空号用 `positionAt`）；
  - S3 气泡（`NoteBubbleText` = `MdTextBlock`，行数截断由引擎做）；
  - 外观（v0.39.0）：气泡 / Agent 回复 / 习题用 Mac 同一套小尺度标题（`shared/MdLook.compact`），正文 / 强调色跟 App 语义色（`MdLook.system`），气泡正文固定深灰；
  - S4 删了 Markwon 四个依赖、`MathText`、`HighlightPlugin`、`MdDisplay` 里切显示段那套和 `callout_*` 颜色。
  界面测试 `MdRenderTest` 5 + `MdStreamTest` 3 + `ExMarksTest` 5 + `NoteBubbleTextTest` 5 在 iQOO 上全过，JVM 单测 273 条全过。
  2026-12-12 发布安卓 0.3.29（tag `2026-12-12-1`），`MCPGuidance.math` 里安卓那两句（`\xlongequal`、合并单元格安卓显示成字符）已删（随 Mac 下一版生效）。
  性能（引擎会话在 iQOO 上量，release .so，宽 320 点）：进程首个引擎创建约 8.8 ms（扫字体，一次），之后不到 0.01 ms；带公式和表格的回复首次排版约 0.4 ms、
  每个约 310 KB（排版缓存，随文字长度）。Agent 对话记录仍是 `ScrollView` + 竖排容器，对话很长时再换 `RecyclerView`。
  竖屏窄屏宽表格：安卓视图默认变卡片（v0.39.0 `tableCards = CARDS_NARROW`），习题 / 气泡里要不要关等用户看过再定。
- **硬规则**：引擎版本只认 `scripts/build-mdcore.sh` 的 `MDCORE_TAG`（与 Mac 同一份检出），别引用 `../markdown-engine-native` 开发目录；
  缺接口先找引擎会话，别在 App 里写绕法。

## 1. 要换的地方

| # | 位置 | 现在 | 换成 | 依赖引擎新接口 |
|---|---|---|---|---|
| 1 | 笔记阅读 `shared/MdRender`（模式1 `MdNoteController`、模式2 `pad/PadMdReader`） | 按段切开：文字段 Markwon、```anim 块自己的视图、单独一行的 `![[图]]` 宿主给视图 | 整篇一个 `MarkdownStaticView`；anim 走自定义块，`[[…]]` 走 `resolveWiki`，图片走 `imageDrawable` + `MdVault` | 无 |
| 2 | Agent 回复 `local/agent/AgentPanel` | `MathText.bind` 进 `TextView` | `MarkdownStaticView`，放进 `RecyclerView` 复用视图（复用时只换文字，引擎不重建） | 无 |
| 3 | 习题题干 / 选项 / 解析 `shared/exercise`（`MathText.bindBlocks`、`ExMarks`、`HighlightPlugin`） | Markwon 的 `TextView` 竖排，高亮用 `BackgroundColorSpan`，选中菜单用 `customSelectionActionModeCallback` | `MarkdownStaticView`；高亮位置改按**源码** UTF-16 数（同 Mac `StaticMarkdownView.plainText`） | `setHighlights`、选中菜单自定义项、关掉选中让触摸穿过（§2.3） |
| 4 | 页面上的批注气泡 / 图片说明 `shared/NoteBubbleText`（`PageCanvasView`、`LocalCanvasView`） | 固定参考字号 `REF_FS` 下 `StaticLayout` 排版，整体缩放画到页面画布；超过 `maxLines` 截断加「…」 | `MdTextBlock(refW, REF_FS, maxLines)`：`height`、`draw(canvas)`；捏合只改缩放、不重排 | 行数上限 + 截断、`MdTextBlock`（§2.2） |
| 5 | 笔记编辑 `local/MdNoteController` | 普通原文输入框，停手 0.8 秒自动保存 | 引擎的编辑视图 `MarkdownView`（2026-12-14 用户定换，已换：边看边改，同 Mac） | 已做（S5） |

做完 1~4 后删掉 Markwon 四个依赖和 `MathText` / `HighlightPlugin`；JLaTeXMath 单线程排版那条坑（`android/docs/agents/STRUCTURE.md`）随之作废。

## 2. 接入方式（引擎会话 2026-12-11 答复，按 v0.37.2 核对）

### 2.1 怎么引用

- 同一份检出 `build/mdcore/src`，跑引擎的 `scripts/build-android.sh` 得到 `android/markdown-engine/src/main/jniLibs/arm64-v8a/libmdcore.so`
  （jniLibs 在引擎仓库的 `.gitignore` 里，不会让 `build-mdcore.sh` 的「源码被改过」检查报错）。
  引擎会话会加一个只编 `.so`、不编演示 App 的参数；`build-mdcore.sh` 里加安卓这一步时用它。
- 安卓工程 `settings.gradle.kts`：`include(":markdown-engine")`，`projectDir` 指到 `../build/mdcore/src/android/markdown-engine`（相对路径）。不用 AAR。
- 库的插件不带版本号，用 UniReader 自己的 AGP（现 9.2.0）；没在 9.2.0 下编过，编不过再升到 9.4.1。Kotlin 用 AGP 9 自带的，jvm 目标 17。
- 库依赖 `com.caverock:androidsvg-aar:1.4`（mavenCentral）。Mac 的 Gradle 缓存里已有；缺了把下载交给用户。
- **minSdk 31**：库声明了 31（画字用 `Canvas.drawGlyphs`），App 从 26 提到 31。只编 arm64-v8a，和 App 现状一致。
- 编译环境：Mac 上已有 cargo-ndk、rustup 的 `aarch64-linux-android` 目标、NDK 30（2026-12-11 查过）。
- 安卓 `android/` 是独立 git 仓库，引用的是外层 `build/` 下的检出：安卓单独编之前要先在外层跑 `bash scripts/build-mdcore.sh`。

### 2.2 气泡：不经过视图画到页面画布

现在就能用的（引擎会话给的写法）：

```kotlin
val e = MdEngine(dark, REF_FS); e.setPage(0f, 0f, 0f, 0f); e.setText(md)
val h = e.layout(refW)                       // 排版后的高度（点）
// 画：save → translate → scale(s, s) → clipRect → MdPainter(e).draw(e.paint(0f, h), canvas) → restore
```

图片：layout 后循环 `e.nextImageRequest()`，`e.setImageSize(id, w, h)` 回报尺寸再 layout 一次，画时 `painter.image / drawable` 按编号给图（照 `MarkdownView.serveImages`）。
自定义块在气泡里不生成子视图，位置从 `e.customFrames` 取、自己画。

引擎会话要加的（UniReader 2026-12-11 的答复）：
- **行数上限 + 截断**：折行后每行算一行，独占一行的公式、表格的一行、图片各算一行；第 `maxLines` 行之后不画，高度到第 `maxLines` 行为止；
  最后一行是文字时末尾加「…」（同现在 `StaticLayout` 的 `TruncateAt.END`），是公式 / 表格行 / 图片时不加。先不限行排、真超了才截（占满整行的块公式不能被当成放不下换成「…」）。
- **`MdTextBlock(refW, REF_FS, maxLines)`**：`height`、`draw(canvas)`、`linkAt`，图片请求在里面处理；图片尺寸异步回报时给一个「要重画」的回调。
- 气泡不需要点公式，也不点链接（`mathAt` 不用为 UniReader 加）。
- 待引擎会话确认：公式是否在 layout 里同步排完（是的话不用再「公式排好后叫画布重画」）。

### 2.3 习题页要的三项（已发给引擎会话，排在 `MdTextBlock` 后面）

1. `MdEngine.setHighlights` / `MarkdownStaticView` 上的同名接口（Mac 已有，C 接口 `md_set_highlights`；安卓缺 JNI），源码 UTF-16 范围。
2. 选中后的菜单加自定义项：`selectionMenuItems: ((start, end) -> List<Pair<String, () -> Unit>>)?`，排在引擎自带项后面，位置是源码 UTF-16。
3. 开关 `selectable`：关掉时不选词、不出把手，单击交给父视图（作答时点选项正文 = 选这个选项）。

### 2.4 其他衔接

- `[[…]]`：`resolveWiki` 返回 `MdWikiInfo`，库变了调 `reloadWiki()`。
- `![[…]]`：UniReader 的嵌入一律是图片且可能带尺寸，调 `engine.setWikiImages(true)`（同 Mac）；找文件用 `MdVault.find(地址, 文档目录)`。
- ```anim / ```grapher：`view.customBlocks = MdCustomBlocks().register("anim", provider)`，`height(source, width)` + `createView(...)`；视图跟着文字滚。
- 多视图开销：系统字体扫描每进程一次、字体文件共享；每个 `MdPainter` 建自己的 `Font`；公式不跨引擎缓存。实测数字由引擎会话在平板上量（空引擎 / 普通回复 / 带公式和表格的回复）。

## 3. 步骤

| 步 | 内容 | 前提 | 验证 |
|---|---|---|---|
| S0 | `build-mdcore.sh` 加安卓 `.so`；安卓 include 引擎模块；minSdk 31；先在一处临时页里显示一段 Markdown 打通 | — | `./gradlew assembleDebug`；Pad 6 装包打开 |
| S1 | 笔记阅读（§1 #1）、Agent 回复（#2） | S0 | 插桩测试：同一篇样张（公式、合并单元格、`[[…]]`、`![[图]]`、anim 块）高度 > 0、链接点击回调；Pad 6 上看 |
| S2 | 习题（#3） | 引擎发版带 §2.3 | 高亮位置 / 选中菜单 / 作答点选项的插桩测试；跨端高亮位置用同一组向量 |
| S3 | 气泡（#4） | 引擎发版带 §2.2 | 行数截断、捏合不重排（缩放前后排版对象同一个）、高度与旧实现对照 |
| S4 | 删 Markwon；删 `MCPGuidance.math` 里安卓那两句；更新 `android/docs/agents/STRUCTURE.md` / `PITFALLS.md` | S1~S3 | 全量安卓测试；`bash scripts/check.sh` |
| S5 | 笔记编辑换 `MarkdownView`（#5；2026-12-14 用户定换，已做：链接地址收成图标、长公式弹框、遮住的内容、习题链接状态一起接上） | v0.46.0 | JVM 单测 `MdNoteEditsTest` / `ExerciseTest.progress`；界面测试 `MdNoteEditorTest`（iQOO）；用户真机看手感 |

每步装到 Pad 6 跑一遍（装包不用问，`pad-install-no-ask`）；插桩测试必带 `leaveApksInstalledAfterRun=true`。
