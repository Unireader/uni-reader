# MARKDOWN-NOTES-PLAN — 工作区里的 Markdown 笔记（Obsidian 格式）

> 2026-09-20 拍板。一句话：**工作区除了装 PDF，还能装 Markdown 笔记；笔记之间用 Obsidian 的
> `[[…]]` 互相引用；把现成的笔记目录整个搬进工作区时，里面的链接自动调整到仍然指得对。**
>
> 用户原话：「补充 markdown 相关的支持：链接（引用）/ 移动现有笔记目录，这些笔记全部按照 Obsidian
> 格式支持，所以我们也需要做这个的链接调整支持，engine 应该可以拓展支持」；同日追问确认：
> ① `[[…]]` 指向 **UniReader 内部笔记**（不是外部 vault 文件）；② 「移动现有笔记目录」= **把 md 笔记
> 搬进工作区，类似复制 PDF 到工作区里面**；③ md 在界面上是**与 PDF 并列的一类文档**；④ 本轮交付
> 「方案 + 第一批（存储 + 导入 + resolver）」，界面留到第二批。
>
> **2026-09-20 同日第三次改版（用户三条新指令，推翻了本方案的一部分）**：
> ① **引用模式**——除了复制进来，还要能**引用外部目录、就地编辑**；
> ② **多级目录**——「导入后的分组需要优化下：需要支持多级目录了，笔记还是很复杂的」；
> ③ 🔴 **「不要改 `[[]]` 现有的哪怕不兼容也不要改」**——于是 §4.3 那张「链接重写规则表」**整段作废**，
>    导入变成纯复制，链接改为按**名字**解析。下面凡是与这三条冲突的段落都已就地改掉，
>    保留了「为什么当初那样设计」是因为它解释了现在这套的由来。

## 现状摘要（2026-12-01 对照代码核对）

**是什么**：工作区除了 PDF，还能装 Markdown 笔记（Obsidian 格式），笔记间用 `[[…]]` 互相引用；与 PDF 是并列的一类标签内容。

**红线（必读）**
- 🔴 **红线 9：任何自动维护都不许改笔记正文**。导入 / 扫描 / 同步 / MCP 工具都不得擅自改 `[[…]]`、别名、锚点、附件名、标准链接（§3、§6）。
  **唯一例外**：改名 / 挪目录时联动改指向它的链接，只换 `[[…]]` 的目标名那一段，锚点 `#…`、别名 `|…`、`!`、`.md` 后缀、保护区（代码块 / 行内代码 / frontmatter）与图片嵌入都不碰（§22，`NoteIndex.relinked` + `NoteRelink.run`）。
  `delete_markdown` 不联动，只报断链。其余只有用户显式编辑、或用户明确要求 Agent 走 `edit_markdown` / `update_markdown` 才写（§6）。
- 导入不改原目录；引用模式只在原处编辑；删除类操作先进系统废纸篓再删（红线 11，§4.1、§15）；`md_doc` 与 `document` 不混表（§2.1）。

**数据**
- 正文**不进库**，就是文件：内建源 = 工作区包里的 `Notes/`，引用源 = 用户指的外部目录（§4）。文件是真源，`refreshNotes()` 与目录对账。
- 表 `md_doc`（schema v15 引入，现库 schema v29，建表在 `Packages/UniReaderKit/Sources/UniStore/LibrarySchema.swift`）：只是内建源的**扫描缓存 + 「上次打开」**；身份是 `NoteRef`（源 id + 源内相对路径，`key` = `源:相对路径`）（§2、§5）。`md_doc` 在离线镜像指纹里（`lww: updated_at`，`MirrorFingerprint.specs`）。
- 引用源列表存 `meta.note_sources`（JSON，每个源有 `id`、名字、`paths` 多条路径，`localPath` = 第一条本机存在的），在 `MirrorFp.syncedMetaKeys` 里随工作区同步；两端都改不报冲突，`MirrorDiff.mergeNoteSources` 按 id 合并路径并集（§10）。
- 侧栏手动顺序 `note_order` 按相对路径记，改名 / 挪目录后 `remapNoteOrder` 换路径（§15、§16）。

**链接**
- 按**名字**解析，不写 id：`NoteIndex.note(for:)` 先原样查、再去别名 / 锚点 / 转义重查，次序标题 → 相对路径 → 带扩展名 → 末段文件名 → 忽略大小写；都不中 = 断链；重名取 `key` 字典序最小的（§3）。
- `[[名字|显示文字]]`：现在的引擎（markdown-engine-native）与 Obsidian 一样，竖线前是目标、递给解析函数，按名字就认得；
  `NoteIndex.aliases` 登记的是笔记 frontmatter 的 `aliases:`（决策 7，`WorkspaceManager.registerAliases` 只读每篇开头那段，清理方案第 59 项）；
  §3.0 讲的旧引擎「竖线后面当 id」与扫正文建别名表的补丁 2026-12-06 删了。（旧引擎时期的一条：）`WikiLinkResolver.name(forID:)` **必须一律返回 nil**（否则存盘会改文件，§3.0；`Sources/Markdown/WorkspaceWikiIndex.swift`）。
- 点 `[[…]]` 回调给的是名字，`WorkspaceManager.note(key:)` 认 key / UUID / 名字三种；引擎 `onLinkClick` 只在 `makeCoordinator` 捕获一次，用 `LinkRelay` 中转（§3.1）。
- 链到书页（`[[书名#page=12]]`）、`[[` 选择框、「关联」面板见 `KNOWLEDGE-LINKS-PLAN.md`（§17）。

**两种源**：内建（导入 = 整目录原样复制、同名目录合并、旧文件先进废纸篓、目录外图片按 vault 相对路径一起复制）、引用（挂外部目录；「转为导入…」§4.3，**待用户实测**）。
外部改动用 `NoteFileWatcher`（FSEvents）跟随；`selfWrittenNotes` 滤掉自己存盘；开着的编辑器有未存输入时以本地为准（§8）。

**界面 / 行为**
- 标签页编辑：`DocTabModel.noteRef` 与 `docID` 互斥，`MarkdownDocView` + `MarkdownDocEditor`，自动保存三条（停手 0.8 秒 / 离开窗口 / 退出）；标题区已去掉，名字 = 窗口标题、路径 = 副标题，改名走菜单「重命名笔记…」→ `renameCurrentNote`（§5、末节）。
- 笔记小窗 `NoteWindowController`（独立的浮动窗口，2026-12-11 起不再是阅读窗的子窗口：子窗口拖不到第二块屏；按笔记绑定，同一篇多处打开靠 `markdownNoteSavedInApp` 互相同步，文件不在就不自动保存，§9）。
- `[[` 候选 `NoteLinkCompleter`、`==高亮==`（§12）；新建文件夹（§13；安卓模式1 2026-12-24 也能建，入口在抽屉笔记页）；代码块着色走 `AgentCodeHighlighter`，只着写了语言的块（§25）。
- 表格 / 公式 / callout / 表格内链接都在引擎 fork 里（当前钉 `0.15.0-xvan.12`，`project.yml`）：圆角表格、中文折行、单元格编辑框、引用里的块公式与 callout、表格里的链接可点（§18~§20、§23、§24）。

**MCP（`Sources/MCP/MCPFacade+Markdown.swift`，工具定义在 `Sources/MCP/`）**：`list_markdown_notes` / `read_markdown` / `edit_markdown` / `update_markdown`（revision 乐观锁）/ `create_markdown`（同名报错不改名）/ `rename_markdown` / `move_markdown_folder` / `delete_markdown` / `markdown_links` / `open_markdown` / `add_markdown_image`（图放源根 `attachments/`）（§14~§16、§22）。编辑区里粘贴 / 拖进来的图片（2026-12-02，引擎 v0.8.1）也存同一处、同样写 `![[文件名]]`（`WorkspaceManager.saveNoteAttachment`）。单独一行的 `![[笔记]]` / `![[笔记#标题]]`（2026-12-02，引擎 v0.10.1）在笔记里框出来显示那篇（`MarkdownDocView.embeddedMarkdown`），Agent 回复 / 批注里仍是链接。纯规则在 `MarkdownImport.newNotePath / movedNotePath / movedFolderPath`。

**各端**
- Mac：以上全部；执行层 `Sources/App/WorkspaceManager+Markdown.swift`（另有 `+NoteEdit` / `+NoteImport`），纯逻辑 `Packages/UniReaderKit/Sources/UniCore/Markdown/`（`NoteTree.swift` / `MarkdownLink.swift` / `MarkdownImport.swift` 等）。
- 服务器镜像（引用目录，只读）：本机有目录的设备发布、没有的订阅，放 `NotesMirror/<源 id>/`（不在 `Notes/` 里）；订阅方编辑器 `isEditable: false`，管理器层拒绝写（`ServerNoteSync.publishMirror / subscribeMirror`，§11）。**待用户实测**。
  安卓模式1 2026-12-01 跟上（订阅为主、规则同 Mac，抽屉里只读一组，§26，**待用户实测**）；网页阅读器仍没有。
- 安卓模式2：只读，协议 `mdNote`（0x63，`PROTOCOL.md §4.10`），`pad/PadMdReader`，显示逻辑 `shared/MdDisplay` / `MdRender`（§21）；模式1 有自己的笔记页（`local/MdNotes.kt`、`MdNoteController.kt`），服务器工作区里能看引用目录的只读镜像（§26）；安卓 2026-12-01 起也同步 `note_sources`（合并规则同 §10，老缓存第一次同步以服务器为准，§26）。安卓改名只报断链，未联动（§22）。网页阅读器未做。

**测试**：`Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift`、`Packages/UniReaderKit/Tests/UniStoreTests/MirrorDiffTests.swift`、`server-client-test.sh`、自测 `mcpMarkdownTools`（Agent 改笔记那组工具）；原来列的 `spike/note-link-complete-test.swift`、`spike/agent-table-link-test.swift` 测的是旧引擎，已删，`[[` 候选列表与表格里的链接现在没有自动测试；视图层靠用户实测清单。

**未实测 / 状态保留原样**：§4.3 转为导入、§10 界面、§11 镜像、§12 候选列表手感、§13~§16、§18~§20、§22、§24、§25 的实测清单多数仍写「待用户实测」；§23 用户已实测。清单已登记在 `MANUAL-CHECKS.md` M-029（§18~§20、§24 是旧引擎时写的，2026-12-02 换引擎后要按新引擎重核）。

**已作废**：第一批「存 id、改名不断链」（§3）；`[[` 自动补全欠账（§12 已做）；「引用源不同步」（§6，改为同步）；改名只报断链（§15 → §22 联动改）；网页采集页（根 AGENTS.md）。

### 核对发现（待用户确认）
- §7 说「离线镜像不合并 md 正文，只按 `updated_at` 整份取新」：在 `Sources/Store/Mirror*.swift` 里没找到 md 正文三方合并的实现，说法大概仍成立，但本次没有逐行确认。
- §7「`[[名字#小节]]` 锚点只是文本」未逐行核对。
- 上面各项文件 / 类型 / MCP 工具名 / 协议号 / schema 版本均已在代码里找到；§1 的「不用 fork」与 §6 的「不得改」、§7 的 `[[` 自动补全已在原处加更正。

---

## 1. 引擎不用改，也不用 fork

> 2026-12-01 核对更正：这句只对第一批成立。2026-09-26 起已改用自家 fork（`xVanTuring/swift-markdown-engine`，`project.yml` 钉 `0.15.0-xvan.12`），表格 / callout / 链接等改动都在 fork 里（§18、§19、§20、§23、§24）。下面按第一批写的 0.9.0 说明仍可作为「引擎自带什么」的参考。

`swift-markdown-engine` 0.9.0（`project.yml` 里钉死的那个版本）**本来就带 wiki 链接**，我们一处都没接：

| 引擎已有 | 说明 |
|---|---|
| 两形态存储 | 落盘 `[[名字\|<不透明 id>]]`，显示 `[[名字]]`；转换在 `WikiLinkService` |
| `WikiLinkResolver` | 三个方法：`resolve(displayName:range:) -> WikiLinkResolution?`（名字 → 稳定 id + 目标在不在）、`name(forID:) -> String?`（id → **当前**名字）、`fingerprint()`（目标集合变了就重排版） |
| `EmbeddedImageProvider` | `![[名字]]` 图片嵌入，字节由我们提供 |
| 未解析链接的样式 | `theme.incompleteLink`，解析不到的 `[[…]]` 自动是「断链」外观 |

⚠️ **两形态存储这一条我们刻意不用**（2026-09-20 第三次改版）：它要求把 id 写进文件，而用户要求
「不要改 `[[]]`」。我们只用 `WikiLinkResolver.resolve`（按名字判断链接通不通、点了去哪）与
`EmbeddedImageProvider`，`name(forID:)` 一律返回 nil。查证见 §3.1——**引擎不会自己往文件里加 id**。

---

## 2. 存储：新开一张 `md_doc` 表，**不动 `document`**

schema **v15**。

```sql
CREATE TABLE IF NOT EXISTS md_doc (
  id TEXT PRIMARY KEY,                       -- UUID，就是 [[名字|<id>]] 里的那个 id
  title TEXT NOT NULL,                       -- 显示名 = [[…]] 解析的名字（默认取文件名去扩展名）
  rel_path TEXT NOT NULL,                    -- 工作区相对路径，如 Notes/数学/极限.md
  group_name TEXT NOT NULL DEFAULT '',       -- 与 document.group_name 同义（一级分组）
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,                  -- 正文最后修改（离线镜像的 LWW 依据）
  last_opened_at TEXT NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_md_doc_path ON md_doc(rel_path);
```

正文**不进库**，就是 `<工作区>/Notes/…` 下的 md 文件本身（Obsidian 打开这个目录仍然是一个正常 vault）。

### 2.1 为什么不是「`document` 表加一列 `kind`」

一开始的直觉做法是给 `document` 加 `kind`（0=pdf / 1=md），毕竟用户要的是「与 PDF 并列」。不选它的三条理由：

1. **「并列」是界面语义，不是表结构语义。** `document` 一半的列对 md 是垃圾：`page_count` /
   `read_page` / `read_frac` / `read_zoom` / `read_hfrac` / `canvas_mode` 全是 PDF 阅读区的概念；
   `variant` / `location` 那套「一本书多个内容版本、按 content_hash 去重」更是为**不可变文件**设计的——
   md 是要被编辑的，每存一次 hash 就变，等于每存一次新增一个 variant。
2. **漏一处过滤就是一个 bug。** `workspace.documents` 现在有 8 处消费方（侧栏 / 参考窗 / 选文档弹窗 /
   MCP / 离线镜像面板 / `DocTabModel` / `RefCard`…），加了 kind 就得处处记得筛。这个项目已经在同类
   「真源要筛一道」的事情上栽过（`ocrRuns` vs `ocrVisibleRuns`、出图口漏传 `align`）。
   分两张表，**漏不掉**——老代码看不见 md 行。
3. **动 `document` 会让离线镜像的基线全体失效。** `MirrorFingerprint.specs` 里 `document` 的列顺序
   是写死的契约，加两列 ⇒ 每一行的指纹都变 ⇒ 升级后第一次同步，整张表被判成「两边都改过」，
   干跑预览里满屏无意义条目（正是 spec 注释里当初刻意避开 `last_opened_at` 的那种噪音）。
   新表没有历史基线，天然干净。

代价：侧栏要把两类条目合并显示。**这是我替用户做的设计决定，可推翻。**

> 2026-09-20 第三次改版后 `md_doc` 的定位又降了一档：它不再是「笔记的身份」（身份现在是
> `NoteRef` = 源 + 相对路径），只是**内建源的目录扫描缓存 + 记「上次打开」**。
> `group_name` / `sort_order` 两列随之**不再由导入填**——目录层级从文件路径推，见 §4。

### 2.2 跨端

- **安卓不动**（`android/` 是独立仓库）。安卓建的新库里没有 `md_doc`，Mac 打开时 `migrate()` 的
  `CREATE TABLE IF NOT EXISTS` 会补上；安卓读不到这张表也不影响它自己的功能。
- **离线镜像**：`MirrorFingerprint.specs` 加一条 `md_doc`（`lww: "updated_at"`），行级合并照既有规矩走。
  **md 文件本体**第一批按 `Images/` 那条纯 additive 通道复制（两边都有同路径文件时**不合并正文**，
  以 `updated_at` 新的那份覆盖，并在报告里列出来）。真正的 md 正文三方合并留到镜像批次，见 §6。
- ~~`PROTOCOL.md` 不动：平板 / 网页端不参与 md 笔记~~——2026-11-14 起安卓模式2 能**只读**看 Mac 正在看的那篇（§21，`PROTOCOL.md §4.10`）。

---

## 3. 链接：按名字解析，**文件一个字不改**

🔴 2026-09-20 用户定：**文件里的 `[[…]]` 一个字都不许改**（原话「不要改 `[[]]` 现有的哪怕不兼容也不要改」）。
所以第一批那套「存 id、显示当前标题、改名不断链」**作废**，改成 Obsidian 本来的样子：

- **落在文件里的**：用户自己写的那些字，`[[极限的定义]]` / `[[数学/极限]]` / `[[极限|别名]]` /
  `[[极限#小节]]` / `![[attachments/图.png]]` —— 原样保留。
- **解析**（`NoteIndex.note(for:)`）：先**按原样**查一次（名字里本来就带 `#` / `|` 的笔记，如 `C#入门`，
  不该被收拾掉），不中再用 `MarkdownLink.linkTarget` 收拾一遍重来：去别名段（`|` 之后）、去锚点
  （`#小节` / `#^块`）、去 Markdown 转义。每一轮的次序是 ① 标题精确 → ② 相对路径去扩展名 →
  ③ 带扩展名的写法 → ④ 路径对不上时退回末段文件名 → ⑤ 忽略大小写。都不中 = 引擎画成断链，不报错。

  🔴 **这道收拾必须放在解析入口**，只在 `MarkdownLink.WikiParts` 里做不够——引擎那条路根本不经过它。
  引擎的解析正则 `[^\|\]…]*` 在**第一个竖线**处就切（不管前面有没有反斜杠），而且**不去锚点**，
  所以 `resolve(displayName:)` 收到的是 `名字#锚点\` 这种带尾巴的原串。表格里 Obsidian 把竖线写成
  `\|`（不转义会切断单元格），用户 2026-09-20 的 vault 里 47 条链接有 8 条是这样——修之前全是断链。
- **代价**（用户明确接受）：**笔记改名 / 挪目录，指向它的链接就断**。App 不会去改别人的正文来「修」它。
- **重名**：一个名字对多篇时取 `NoteRef.key` 字典序最小的那篇（稳定、可预期），并在导入报告里列出来。

### 3.0 🔴 引擎与 Obsidian 对**竖线**的理解正好相反

> **2026-12-02 换引擎后不再成立**：markdown-engine-native 与 Obsidian 一样，竖线前是目标（递给解析函数的就是它），竖线后是显示文字。
> 本节下面的「别名表」补丁 2026-12-06 随清理方案第 59 项删掉；`NoteIndex.aliases` 改为登记 frontmatter 的 `aliases:`。以下是旧引擎时期的记录。

| | 竖线前 | 竖线后 |
|---|---|---|
| Obsidian | 目标名 | **显示别名** |
| 这个引擎 | 显示名 | **不透明 id**（它自己的格式是 `[[名字\|<uuid>]]`） |

后果（用引擎源码实跑出来的，`spike` 里 `wikiAliases` 那几条用例钉着）：

| 文件里写的 | 引擎显示成 | 递给 `resolve()` 的 |
|---|---|---|
| `[[名字]]` | 名字 | 名字 |
| `[[名字#锚点]]` | 名字#锚点 | 名字#锚点 |
| `[[名字\|别名]]` | **名字**（别名被吞） | **别名** |
| `[[名字#锚点\|别名]]` | **名字#锚点** | **别名** |
| `[[名字\\\|别名]]`（表格里转义竖线） | **名字\\** | **别名** |

所以**带别名的链接拿不到真名**——真名被引擎自己留着当显示文本了。解决办法是反过来建一张
**别名表**（`NoteIndex.aliases`）：扫一遍全部正文，把每条 `[[名字\|别名]]` 的别名登记到它指的那篇上
（`WorkspaceManager.registerAliases`）。用户 2026-09-20 的 vault 里 47 条链接有 36 条带竖线，
不补这张表就全是灰的、点不动。

🔴 **不能用 `name(forID:)` 去兜**：它一返回非 nil，`makeStorageState` 存盘时就会拿显示文本重拼存储形态，
`[[名字|别名]]` 变成 `[[别名|别名]]` —— 那是改文件。所以它**一律返回 nil**，代价是显示的是真名不是别名
（2026-09-20 用户看过实际效果后定「先不动」，要改就得 fork 引擎）。

### 3.1 点 `[[…]]` 跳转：引擎回调给的是**名字**，不是 id

`MarkdownASTStyler.styleWikiLink` 写的是 `.link = linkID ?? nodeName`。我们不往文件里写 id，
所以 `linkID` 恒为 nil，`onLinkClick` 回调拿到的永远是**文件里写的那个名字**。

🔴 因此路由入口 `WorkspaceManager.note(key:)` 必须认三种写法：`NoteRef.key`（`源:相对路径`）、
库里那行的 UUID、**以及名字**。

🔴 还有一处更阴的：**引擎的 `onLinkClick` 只在 `makeCoordinator()` 里捕获一次**，`updateNSView`
不刷新它。所以不能「先传空闭包占位、建完 `NSHostingView` 再换 `rootView`」——首次渲染发生在换之前的话，
协调器永久攥着那个空闭包。`MarkdownDocView` 用 `LinkRelay`（身份固定的中转闭包，目标随后填）绕开。

这两处任缺一个，表现都是**链接是蓝的、点了没反应**（2026-09-20 用户连报两次）。

### 3.2 引擎为什么不会偷偷改文件（查证过）

`WikiLinkService.makeStorageState` 写回存储形态时，那个 `|id` 取自 `.wikiLinkID` 属性，而该属性又是
`makeDisplayState` 从**存储文本的竖线后缀**解析出来的——**不是问 resolver 要的**。所以：

- 文件里是 `[[名字]]`（没有竖线）→ 编辑、存盘之后还是 `[[名字]]`；
- `WikiLinkResolver.resolve` 返回的 `id`（我们给的是 `NoteRef.key`）**只活在内存里**，决定这个链接
  画成可点还是断链、点了跳哪篇；
- `name(forID:)` 我们**一律返回 nil**：那是「把显示名替换成目标当前名字」的钩子，只对带 `|id` 的链接生效，
  而我们不写 id，也不该改别人正文的显示。

---

## 4. 两种笔记源

用户 2026-09-20：「我还希望有能够有引用模式，编辑远程的目录（非项目的）」。于是笔记有两种来源，
界面上一视同仁（侧栏各占一段，段里按**真实目录层级**多级展开）：

| | 内建（`NoteRootKind.workspace`） | 引用（`.reference`） |
|---|---|---|
| 文件在哪 | 工作区包里的 `Notes/` | 用户指的**外部绝对路径**（可以记几条，每台电脑用本机存在的那条，§10），App 不搬动它 |
| 怎么来的 | 「文件 › 导入笔记目录…」复制进来，或「新建 Markdown 笔记」 | 「文件 › 引用笔记目录…」挂上去 |
| 进不进库 | 进 `md_doc`，但那只是**扫描缓存 + 记「上次打开」** | 笔记**一行都不进**；源列表存 `meta.note_sources` |
| 同步（离线镜像 / 服务器） | 跟着工作区走 | 源列表 2026-10-29 起同步（§10）；外部目录里的内容由外部工具同步，App 不管 |
| 删除笔记 | 移到废纸篓 | 同样移到废纸篓，但确认框里会写清「这是工作区外你引用进来的目录」 |

🔴 **文件是真源**。`md_doc` 与目录每次 `refreshNotes()` 对账：文件多了就补行、没了就删行。
换句话说在访达里直接增删笔记，回到 App 刷新一下就对。

### 4.1 导入 = 整个目录原样复制

选一个目录 → 复制进 `Notes/<目录名>/`（已有同名目录就合并，同名的是文件才加 `-2`）→ 重扫 → 弹报告。

- **一个字节都不改**（红线）。md、附件、子目录全都照原样进来——所以 `![[attachments/图.png]]`
  这种写法照样显示得出来（附件**保持原相对路径**，不做内容寻址；那要改 `![[…]]` 里的文件名）。
- 跳过 `.obsidian/`、`trash/` 与一切 `.` 开头的目录。
- **原目录一个字节都不写**。
- 报告里会列出「导进来这批笔记里，`[[…]]` 指到的名字仍然解析不到的那些」——**只是告诉用户，不去改正文**。
- **目录外的图片**（2026-11-17 用户定）：选的是 vault 里的子目录时，往上找含 `.obsidian/` 的 vault 根；笔记引用到、但在选中目录外的图片
  （`![](相对路径)` 先按笔记目录、再按 vault 根算，都不中按文件名全 vault 找）按 **vault 内相对路径**一起复制进 `Notes/<目录名>/`，正文不改
  （显示时 `NoteIndex.file(for:)` 按文件名全库找得到）。目录里自己有同一路径的文件时用目录里那份；哪儿都找不到的列进报告。
- **同名目录合并**（2026-11-17 用户定）：`Notes/` 下已有同名目录（不分大小写）就合并进去，不再另建 `-2`：内容一样的跳过；
  不一样的**旧文件先进废纸篓再覆盖**（红线 11，进废纸篓失败就不覆盖、报失败）。报告里列合并时没动 / 覆盖了哪些。

### 4.3 引用转为导入（2026-11-18）

用户：「markdown 笔记 支持把 reference 改成导入的」。侧栏引用源段头右键 **「转为导入…」**（`SidebarViewController.convertToImported`
→ `WorkspaceManager.convertReferenceToImported`）：

- 确认后，整个目录按 §4.1 的导入规则复制进 `Notes/<显示名>/`（显示名 = 侧栏里这段的名字，用户改过名就用改过的；同名目录合并、目录外图片一起搬、一个字节不改）。
- **全部复制成功才取消引用**；有失败的文件就保留引用，报告里列出来（先留底再动，同红线 11 的思路）。
- **外部原目录一个字节都不动**（不删、不进废纸篓）；转完两边各是各的。
- 本机没有这个目录、只有服务器镜像（§11）时，从镜像复制；两者都没有时菜单项是灰的。
- 侧栏手动顺序、目录展开记忆搬到 `Notes/<名>/…` 下；开着的笔记标签 / 小窗先存盘、再跟到新位置（同改名那套 `noteMoved`）。
- 引用源列表跟着工作区同步（§10），别的设备同步后也不再引用、改看导进来的这份。服务器上那份镜像（`NotesMirror/<id>/`）不清，同 §11「没做」。
- 只做了界面，MCP 没加对应工具。

**待用户实测**：引用一个目录 → 开一篇改几个字不停手 → 右键段头「转为导入…」→ 段落消失、`Notes/` 下多出同名目录，标签跟过去、刚打的字还在，原目录没变。

### 4.2 `unireader://open?md=<…>`

两种写法都认：库里那行的 UUID（内建源才有），或 `NoteRef.key` = `<源 id>:<源内相对路径>`。

---

## 5. 分批

**第一批**（存储 + 导入 + 引擎接线）、**第二批**（界面）都在 2026-09-20 落地，当天又按用户三条新指令
做了**第三批**——下面只留现在的状态。

### 落地了什么

- **存储**：`md_doc`（schema v15）= 内建源的扫描缓存；引用源列表存 `meta.note_sources`（2026-10-29 起同步，§10）。
- **纯逻辑**：`MarkdownLink`（只扫描：保护区 / `[[…]]` 目标名 / 图片引用 / frontmatter 别名）、
  `NoteTree`（`NoteRoot` / `NoteRef` / `NoteItem` / `NoteFolder` 多级树 / `NoteIndex` 名字解析）、
  `MarkdownImport`（路径与文件工具 + 整目录复制）。测试 `Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift`（66 项）。
- **执行层**：`WorkspaceManager+Markdown`（源管理 / 扫描对账 / 读写 / 新建 / 改名 / 删除 / 导入）。
- **界面**：侧栏每个源一段、按目录多级展开；标签页里编辑（`DocTabModel.noteRef`，与 `docID` 互斥）；
  `MarkdownDocView` + `MarkdownDocEditor`，自动保存三条（停手 0.8 秒 / 视图离开窗口 / App 退出）；
  「文件」菜单三项：**新建 Markdown 笔记**（⌘⇧N）、**导入笔记目录…**、**引用笔记目录…**；
  右键菜单（笔记：改名 / 在访达里显示 / 移到废纸篓；目录与段头：在这里新建 / 在访达里显示；
  引用源另有：改名 / 取消引用）。
- **跳转**：`unireader://open?…&md=<uuid 或 源:相对路径>`；`[[…]]` 单击在编辑区与页面气泡里都能跳。
- **正文搜索**（2026-09-21）：阅读窗工具栏的现有搜索框在 Markdown 标签里搜索当前笔记的显示文本；
  命中计数、上一个 / 下一个循环跳转、自动滚动与系统查找指示器均已接通。搜索只读，不改正文。
  2026-12-02 起交给引擎的查找（引擎 v0.23.0，用户定「按显示出来的字找」，`MarkdownDocView.setSearchQuery`）：跨格式的字能找到
  （「粗体English」中「**粗体**English」），双链显示的名字（如 p.12）能搜到；隐藏的标记、链接网址、写了显示名的双链目标不算命中。不分大小写。

- **Agent 当前标签**（2026-09-21）：切到 Markdown 标签后，内置 Agent 的下一条消息会带上当前笔记身份；
  MCP get_state 能区分 PDF / Markdown / 空标签，get_current_view 能返回当前 Markdown 编辑器的实时正文
  与 revision（含尚未自动保存的改动）。update_markdown 用 revision 做乐观锁后替换完整正文，同时更新文件
  与所有正在显示这篇笔记的编辑器；用户在 Agent 读取后又改过内容时拒绝覆盖。
- **标签恢复**（2026-09-21）：`TabsModel` 的标签组保存格式升级为带类型的 PDF / Markdown 混合列表；
  重新打开 App 后恢复原顺序与原活动标签。旧版只含 PDF id 的记录继续兼容读取；PDF 仍懒装载，
  Markdown 后台标签只恢复 `NoteRef`，编辑器仍只为活动标签创建。

### 还没做

见 §7 欠账。（2026-12-01 核对更正：`[[` 自动补全已在 §12 做完。）

### 第三批之后可以再想的

~~MCP 工具（完整的列笔记 / 按任意笔记读取；当前修改只针对活动标签）~~（2026-09-24 已做：`list_markdown_notes` /
`read_markdown` / `edit_markdown`，任意一篇都能读写，见 `MCP-PLAN.md §19`）、离线镜像的 md 正文三方合并、
导出回 Obsidian（与现有 `skills/unireader-obsidian-export` 对齐）。

## 6. 红线

- 🔴 **任何自动维护都不许改笔记正文**（2026-09-20 用户定）。导入 / 改名 / 挪目录 / 扫描不得擅自改
  `[[…]]`、别名、锚点、附件名或标准链接。**唯一例外**：改名 / 挪目录时联动改指向它的链接，只换目标名那一段（§22，2026-11-17 用户定）。（2026-12-01 核对更正）用户在编辑器里修改、或明确要求 Agent 通过 edit_markdown /
  update_markdown 修改正文属于显式编辑；工具只写 Agent 提交的内容，不替它“修复”任何链接。
- **导入不改原目录**，引用模式更是只读原处编辑——一个字节都不写回用户 vault 之外的地方。
- **md 正文只走文件，不进库**。`md_doc` 是内建源的扫描缓存，以文件为准，对不上就按文件重建。
- **引用源里的笔记不进库**（§4）。~~引用源列表不同步~~：2026-10-29 用户定改为同步——每个目录记几条路径、
  每台电脑用本机存在的那条，「外部路径是这台机器的事实」由多路径解决（§10）。
- **`md_doc` 与 `document` 不混表**（§2.1），也不要为了图省事在 `document` 里塞 md 行。

---

## 7. 已知欠账

- ~~**输入 `[[` 的自动补全**还没做~~ → 2026-11-10 已做，见 §12（2026-12-01 核对更正）。原说明：（引擎的 `isWikiLinkActive` 已经把「光标在 `[[` 里」这个状态给出来了，
  缺的是那个候选列表面板）。
- ~~改名 / 挪目录会断链~~ → 2026-11-17 用户定：改名 / 挪目录时联动改指向它的链接，见 §22。删除仍会断链（只报告）。
- ~~外部目录在 App 之外被增删改，不会自动发现~~ → 2026-09-24 已上 FSEvents，见 §8。
- **离线镜像不合并 md 正文**（§2.2），只按 `updated_at` 整份取新；引用源里的文件 App 不同步（外部工具管）。
- **`[[名字#小节]]` 的锚点只是文本**：解析到文档级，不跳到小节。
- 早先（第一批）导入过的文件里可能残留 `[[名字|<uuid>]]`——那串 uuid 现在解析不到，会画成断链。
  用户没真跑过那版导入，不做迁移。

---

## 8. 外部改动跟随 + 切标签保留滚动位置（2026-09-24）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §8](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 9. 笔记小窗（2026-09-24）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §9](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 10. 引用目录记几条路径、源列表跟着工作区同步（2026-10-29）

用户：「做一下引用的目录允许有多个路径，这样不同电脑上可以选择对应的路径（实际内容是会自动同步的（由外部管理））」；
同日定「源列表跟着工作区同步」（原先 §6 红线是「引用源不同步」，理由「外部路径是这台机器的事实」——多路径之后不成立了）。

- **数据**：`NoteRoot.paths`（引用源至少一条）；`path` 留着 = 第一条，老版本只认它。老数据只有 `path` → 当作只有这一条。
  写出时 `sortedKeys` + 不转义 `/`，与合并的写法一致。
- **用哪条**：`NoteRoot.localPath` = 第一条在本机存在的目录；一条都不在 → 侧栏段名注明「（不在这台电脑上）」，
  「在这里新建」「在访达中显示」灰掉，段名的提示里列出各条路径、本机在用的那条打勾。
- **界面**（侧栏引用源段头右键）：「添加这台电脑上的位置…」（选这台电脑上那份同步过来的目录，加在最前面——这台电脑上要是有
  好几条都在，用刚选的这条；已被别的引用目录用了 / 在工作区里面会说）；「位置」子菜单列出各条路径，每条可以在访达中显示、
  移除（至少留一条）；「取消引用」的确认框列出全部路径。目录本身一个字节都不动。
- **同步**：`note_sources` 进 `MirrorFp.syncedMetaKeys`（离线镜像与服务器共用这张白名单）。两端都改了**不报冲突**：
  `MirrorDiff.mergeNoteSources` 按目录 `id` 合并，同一个目录的路径取并集（源盘 / 服务器的在前），名字等以源盘 / 服务器为准，
  只在本机有的目录追加在后；两边都写成合并后的那份。一边删了某个目录、另一边又给它加了路径 → 合并后它还在（宁可多留一个）。
  服务器推送按「一行一个结果」取最后一条：合并时 `.mirror` 那条放在后面，服务器写入合并结果后当「保留服务器那份」带回客户端。
- **升级过渡**：之前上传 / 建镜像时基线里没有这一项，第一次同步两边都算「新增」；内容不同也走合并，不会把本机后来加的目录盖掉。
- 服务器要是新程序才会收发这一项（旧程序对白名单外的 `meta` 键回「无变化」，不报错，只是不同步）。
  用户的 NAS 2026-10-30 已换（部署前在 NAS 临时目录跑远端端到端 30 项全过；旧程序留作 `unireader-server.prev`）。
- **安卓没跟**：`android/…/MirrorFp.kt` 的白名单还没有 `note_sources`（平板上打不开外部目录，只列名字）。哪天加上，
  `mergeNoteSources` 也要照搬到 `MirrorDiff.kt`，否则安卓与服务器之间两端都改时会按通用规则保留服务器那份。

验证：`Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift` 新增 6 项（老数据、写出带 path 与 paths、本机用哪条 ×3、`rootURL` 跳过不在的）；
`Packages/UniReaderKit/Tests/UniStoreTests/MirrorDiffTests.swift` 新增 8 项（不报冲突、两边都写且顺序、路径并集与顺序、名字以 theirs 为准、只在本机的追加、老格式、
基线里没有这一项也合并、解不开退回通用规则），66 项全过；
`Packages/UniReaderKit/Tests/UniStoreTests/MirrorFpTests.swift` 原来那条「note_sources 不同步」改成断言同步；服务器 `swift test` 新增
`testNoteSourcesMergePathsAcrossDevices`（两台各加一条路径 → 两边都是三条、和服务器一致、再一轮不推），核心 21 + HTTP 5 全过；
`spike/server-client-test.sh` 30 项；Linux 版交叉编译通过；App Debug 编译通过。
（`MarkdownLinkTests` 里「schema v15」那条、`MirrorApplyTests` 里「上次打开取较晚」那条原来就不过，与本次无关。）
**界面待用户实测**：① 引用目录段头右键「添加这台电脑上的位置…」；② 在另一台电脑上（同步之后）段名不再标「不在这台电脑上」、笔记能打开；
③「位置」子菜单的打勾、在访达中显示、移除。

---

## 11. 引用笔记目录的服务器镜像（2026-11-03）

用户原话（2026-11-02 提，11-03 让顺手做）：「引入 markdown 笔记可以做一下服务器镜像，也就是，其他设备本地没有也可以看，但是不能编辑」。
传输用的就是 `SERVER-MODE-PLAN.md §13.11` 那套笔记文件同步，只是放在另一个路径空间、真源不同。

**TODO 里原先留的六个待定项，这次这样定的**（可推翻）：

| # | 问题 | 定法 |
|---|---|---|
| ① | 谁上传 | 本机有这个引用目录（`NoteRoot.localPath()` 存在）的设备，在**完整一轮**（打开前 / 关闭后）里把整个目录传上去。几台都有时，后传的覆盖先传的（`base` 取服务器现在的修订号，不吵冲突；被覆盖的旧版本在服务器回收站）——这些设备上的内容本来就是外部工具同步成一样的 |
| ② | 只传 md 还是连附件 | 全部（附件要让 `![[图]]` 显示）；隐藏文件 / 隐藏目录 / `trash` / 单个超过 100 MB 的不传 |
| ③ | 放哪 | 服务器上 `NotesMirror/<源 id>/…`，**不放进 `Notes/`**；订阅方本机也拉到工作区的 `NotesMirror/<源 id>/`（不在 `Notes/` 里，所以内建笔记的扫描 / 导出 / 上传都碰不到它） |
| ④ | 只读怎么体现 | 侧栏段名「xx ↗（服务器镜像，只读）」+ 提示文字；打开的笔记标签页编辑器 `isEditable: false`（能选、能复制、能点 `[[链接]]`），路径行末尾标「服务器镜像 · 只读」；改名 / 移到废纸篓 / 新建灰掉；`saveNoteBody` / `createNote` / `renameNote` / `deleteNote` 在管理器层一律拒绝（MCP `update_markdown` / `edit_markdown` 也是走 `saveNoteBody`，会报错「这个目录是服务器上的只读副本」） |
| ⑤ | 本机有时 | 一律读本机文件，不读镜像（`NoteRoot.rootURL`：先 `localPath()`，没有才 `mirrorURL`） |
| ⑥ | 安卓 / 网页 | **没做**。安卓模式1 与网页阅读器暂时看不到镜像 |

- **数据流**：本机有目录 → 发布（`ServerNoteSync.publishMirror`）；本机没有 → 订阅（`subscribeMirror`，只拉不推，服务器上删掉的副本也清掉）。
  同一台电脑上用户后来「添加这台电脑上的位置…」把目录加回来，下一轮自动从订阅变成发布（读本机、不再读镜像）。
- **保护**：本机目录存在但一个文件都没扫到（外置盘没挂上、目录被清空）→ 什么都不动，不把服务器上的镜像删光。
- **只读不是权限**：订阅方的镜像文件在磁盘上是普通文件，用户在访达里改了也不会传上去（订阅方不推），下一轮会被服务器的版本盖回去。
- **没做**：从服务器上清掉已经取消引用的源的镜像（取消引用后服务器与各订阅方的 `NotesMirror/<id>/` 留着，占点空间，也没人读）；
  镜像里 `[[链接]]` 到内建 `Notes/` 的笔记照常解析（`WorkspaceWikiIndex` 按名字，源不分）。

验证：`spike/server-client-test.sh` ⑩b（本机有 → 传上去 + 隐藏目录不传 + 有目录的设备不再拉一份；本机没有 → 拉到 `NotesMirror/SRC1/` 逐字一致；
本机改 / 删 → 镜像跟着变，订阅方更新 / 清掉；空目录不删光镜像）；`Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift` 6 项（回落 / 没镜像 / 本机有 / 内建源 / 无工作区）。
**界面待用户实测**：A 电脑引用一个目录 → 关掉工作区（触发同步）→ B 电脑（没有这个目录）打开同一个服务器工作区 → 侧栏该有这一段，标「服务器镜像，只读」，笔记能看、不能改。

## 12. 输入 `[[` 的候选列表 + `==高亮==`（2026-11-10）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §12](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 13. 新建文件夹（2026-11-12）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §13](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 14. Agent 新建笔记：MCP `create_markdown`（2026-11-12）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §14](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 15. Agent 改名 / 挪目录：MCP `rename_markdown`（2026-11-12）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §15](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。
> 现状：那一节实测清单第 128 条（改名后 Agent 只列出断链、链接不改）已被 §22「改名 / 挪目录时联动改链接」推翻——现在改名会把指向它的 `[[旧名]]` 一起改掉并在结果里列出（`relinked`），本条不再按原文验（条目号保留）。

## 16. Agent 删笔记 / 挪目录 / 查链接 / 打开 / 插 PDF 截图（2026-11-12 第二轮）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §16](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 17. 链到书页、`[[` 选择框扩到书 / 书页 / 批注、「关联」面板（2026-11-12）

`[[书名]]` / `[[书名#page=12]]` 能链到书库里的书与书页；输入 `[[` 的候选加上书、正在看的那一页、按正文搜到的书页 / 批注 / 笔记段落，
批注编辑框也接上；Inspector 新增「关联」页。全部细则见 **`KNOWLEDGE-LINKS-PLAN.md`**（本方案的 §3 解析规矩照旧：同名时不带页码的仍是笔记优先）。


## 18. 表格换成圆角样式；拖选不再停在表格中间；拖动改宽度提速（2026-11-12，引擎 fork）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §18](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 19. 中文表格按版面宽度折行（2026-11-13，引擎 fork）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §19](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 20. 拖选经过表格的样子；单元格编辑框；行列手柄（2026-11-13，引擎 fork）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §20](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 21. 安卓模式2 阅读 Markdown 笔记（2026-11-14，只读）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §21](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 22. 改名 / 挪目录时联动改链接（2026-11-17）

用户 2026-11-17 定：笔记改名后，别的笔记里指向它的 `[[旧名]]` 跟着改成新名字（推翻 2026-09-20「改名不改别人正文、断链接受」；
红线 9 改为「唯一例外」）。Agent 要知道这件事已经做了，免得自己再去改一遍。

- 纯函数 `NoteIndex.relinked`（`Sources/App/NoteTree.swift`）：改之前指向被挪的那篇、改之后不再指向它新位置的 `[[…]]`，只把**目标名那一段**换掉：
  - 锚点 `#小节`、别名 `|别名`（含表格里的 `\|`）、嵌入的 `!`、`.md` 后缀原样保留；保护区（代码块 / 行内代码 / frontmatter）与图片嵌入不碰；
  - 原来写名字就写新名字，原来写路径就写新的源内路径；新名字和别处同名、按名字指不到它时改用路径写法；还指不到就不改（`unresolved`，仍算断链）；
  - 只挪目录时 `[[名字]]`、`[[旧目录/名字]]` 按名字 / 末段照样连得上，一条都不改。
- 执行 `NoteRelink.run`（`Sources/Window/Markdown/NoteRelink.swift`）：主线程外读全部笔记挑出要改的，回主线程按**此刻的正文**（开着的编辑器里没存的输入算数）
  再算一遍、`saveNoteBody` 写盘、`applySavedText` 推回编辑器（同 MCP 写笔记那条路）；开着几个编辑器且未存输入不一致的那篇不改、报 `failed`；
  服务器镜像（只读）与不在这台电脑上的引用目录跳过。改完 `refreshNotes()`（重建名字索引与 frontmatter 别名）。
- 调用方：侧栏「重命名…」（改之前取索引快照，改完 `noteMoved` 之后异步跑）；MCP `rename_markdown` / `move_markdown_folder`（`MCPTools.relink`）。
  `delete_markdown` 不联动（没有新名字可写）。
- 给 Agent 的说明：两个工具的描述、MCP `instructions` 都写明「已自动改、结果里 `relinked` 列出、不要再改」；
  结果多了 `relinked_notes` / `relinked_links` / `relinked`（每处 原样 → 新写法）/ `relink_failed`；`broken_links` 只剩改完仍然断的。
- 没做：批注、习题等存在库里的文字里的 `[[…]]` 不联动（只改 Markdown 笔记文件）；安卓（`android/`）的改名仍是只报断链，未同步。
- 验证：`Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift` 145 项（新加联动 8 项）；Mac Debug 编译通过。🔴 没对着运行中的 App 跑过。
- 实测清单（用户）：
  210. 侧栏右键「重命名…」一篇被别处 `[[链接]]` 的笔记：别的笔记里的链接变成新名字，`#小节`、`|别名` 还在，点了能打开。
  211. 那篇引用它的笔记正开着、刚打了几个字没停：改名后链接变了、刚打的字还在。
  212. 让 Agent 改名：Agent 的回复说链接已经自动改好，没有再去逐篇修改。

## 23. 引用块里的块公式 + Obsidian callout（2026-11-20，引擎 fork `0.15.0-xvan.7`）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §23](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 24. 表格单元格里的链接（2026-11-20，引擎 fork `0.15.0-xvan.10` / `.11`）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §24](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 25. 代码块按语言着色（2026-11-25）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md §25](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 标签里的标题区去掉（2026-11-28）

> 本节全文已挪到 [records/MARKDOWN-NOTES-PLAN.md 「标签里的标题区去掉」](records/MARKDOWN-NOTES-PLAN.md)；现状见文首「现状摘要」。

## 26. 安卓模式1：引用目录的服务器镜像（2026-12-01）

用户 2026-12-01 定「可以做」：§11 表里 ⑥「安卓 / 网页没做」的安卓那一半。规则逐条照 §11 与 Mac `ServerNoteSync`，线格式 `PROTOCOL.md §9.5`，**协议、服务器、Mac 都没改**。

**同步**（`android/…/local/server/NoteSync.kt`）：
- 完整一轮（关闭后、开着时服务器笔记修订号变了那一轮）里，对 `meta.note_sources` 的每个引用目录（id 不安全的跳过，同 Mac `isSafeSourceID`）：
  某条路径**在平板上是目录** → 发布（`publishMirror`，本机为准整个传上去，base 取服务器现在的修订号，本机一个文件都没扫到就什么都不动）；
  否则 → 订阅（`subscribeMirror`，拉到工作区的 `NotesMirror/<源 id>/`，只拉不推；服务器上删了的、服务器上已经没有记录的本机直接清掉，不进 `.trash`）。
  路径都是 Mac 的绝对路径，平板上实际**总是订阅方**；发布那一半照搬是为了规则只有一套（有人把平板上的路径写进源列表时也照规矩办）。
- 引用源列表开完整一轮时用只读短连接读一眼库（`NoteSync.readReferenceSources`，同 `ServerSyncIO.serverLink` 的做法），不占阅读界面的库队列。
- 服务器给的镜像路径先过 `isSyncablePath`（`..`、隐藏目录拼不出工作区外）；`isSyncablePath` 现在同 Mac 认 `NotesMirror/<id>/…`。
- 计数进 `Report.mirrorPushed / mirrorPulled / mirrorRemoved`，有下载 / 清理时 `localChanged` 为真 → 界面重扫。
- 网络操作抽成接口 `NoteSync.Remote`（`ServerClient` 实现），JVM 单测用内存里的假服务器跑整套发布 / 订阅。

**显示**（`MdNotes` / `MdNoteController` / `ReaderDrawer`）：
- 抽屉笔记一类里，每个有镜像的引用目录一组：目录行「名字 ↗（服务器镜像，只读）」，里面照常按目录层级；笔记行没有「更多」（改名 / 删除）。
  镜像目录里一篇笔记都没有的源（还没同步下来 / 发布方没上传）仍按原来那样只在末尾提一句名字。
- 镜像笔记的身份 = `../NotesMirror/<源 id>/<源内路径>`（`MdNotes.MIRROR_REL`，以 `.` 开头，内建 `Notes/` 的相对路径不可能是这样，两者不会撞），
  标签 docId 照旧 `md:` + 它，关掉再开工作区标签能恢复。
- 打开的镜像笔记：没有「编辑」键，那个位置写「服务器镜像 · 只读」；能看、能点 `[[链接]]` 和附件图。存盘 / 改名 / 删除 / Agent 整份替换在
  `MdNoteController` 里一律拒绝（同 Mac 管理器层拒绝写）。只读不是权限：磁盘上是普通文件，下一轮同步会被服务器版本盖回去（同 §11）。
- `[[…]]` 解析表把镜像也放进去：排在内建后面（重名时内建优先——Mac 是按 key 字典序，这里取「内建优先」更可预期），另认镜像的源内相对路径
  （镜像里自己写的 `[[数学/极限]]`）；附件同理。

**设计决定（可推翻）**：
1. 订阅哪些源以平板库里的 `meta.note_sources` 为准（同 Mac），**不**按服务器上有哪些 `NotesMirror/<id>/` 来——后者会把取消引用后留在服务器上的旧镜像也拉下来显示（§11「没做」那条）。
   为此同日把 `note_sources` 加进了安卓 `MirrorFp.syncedMetaKeys`（见下面「引用目录列表跟着同步」）。
2. Agent 工具（`list_markdown_notes` / `read_markdown` 等）和全局搜索只看内建 `Notes/`，看不到镜像（Mac 的 MCP 能读引用源）；Agent 写不了镜像本来就是要的。
3. 侧栏顺序：镜像组排在内建笔记之后、「新建」之前，组内按名字排（安卓本来就没有手动顺序）。

验证：`NoteSyncTest`（新增 2 项：本机有 → 传上去、隐藏目录不传、有目录的设备不另拉一份、再一轮不重传；本机没有 → 拉到 `NotesMirror/SRC1/` 逐字一致、
本机乱改不推且被盖回；发布方改 / 删 → 订阅方更新 / 清掉；发布方目录清空不删光服务器镜像；服务器记录没了订阅方清掉；内建 `Notes/` 与别的源不碰；
路径与源 id 规则）、`MdNotesTest`（新增 3 项：身份与文件、链接解析重名内建优先、扫镜像目录），JVM 单测全部 278 项通过，`assembleDebug` 通过。
**没跑真服务器端到端**（`spike/android-server-e2e.sh` 要平板经 USB 接着）。

**引用目录列表跟着同步（同日用户拍板「补上，第一次同步以服务器为准」）**：
- 安卓 `MirrorFp.syncedMetaKeys` 加 `note_sources`（Mac 白名单里另外三个侧栏顺序键 `board_order` / `exercise_order` / `note_order` 平板上不拖，仍不加）；
  两端都改按目录合并：`MirrorDiff.mergeNoteSources` 逐条照 Mac（§10），`resolveBoth` 里同样先 `SOURCE` 后 `MIRROR` 两条 `CONFLICT_MERGED`、不报冲突。
  写出的 JSON 照 Mac `JSONSerialization` 的样子（键排序、`/` 不转义、紧凑）——两端字节不同指纹就不同，会被当成又改了。解析用 `MiniJson`（JVM 单测能跑）。
  离线镜像（平板 ↔ 硬盘）与服务器同步共用这张白名单与合并规则。
- **第一次同步以服务器为准**（`SyncClient` 里「`meta.note_sources` 的第一次同步」一组函数）：这一版之前安卓不同步它，老缓存的基线里没有这一行、本机那份是建缓存那一刻的快照。
  ① 本机还没有它的基线时，推送跳过这一行（`holdBack`，整库扫描与只查改过的行两条路都跳），不会被当成「本机新加」推上去、在服务器上与现状合并把已取消的目录并回来；
  ② 拉取时拉到它（`applyPulled`）：基线补成本机现状的指纹再做三方判定 → 本机算「没动」、服务器那份写到本机、基线随后记成服务器的（`noteSourcesAdoption` = `PRETEND_UNCHANGED`）；
  服务器那条是删除 → 本机留着、基线记成本机现状（`KEEP_LOCAL`）；
  ③ 一次都没拉到（服务器上这一行在建缓存之后没再变过，或变了但被旧版跳过了——旧版拉取跳过白名单外的键、修订号却照样往前记）→ 专门从修订号 0 起拉一遍只留这一行
  （`adoptNoteSources`：关闭后那一轮在推之前做，开着时 `ServerSync.adoptNoteSourcesWhileOpen` 在 `watch` 开头做），拉到就照 ②，服务器上没有就把基线记成本机现状。
  有了基线之后就是正常的三方判定；本机从不改这一行（平板没有引用目录的界面），所以之后只会跟着服务器变。
  代价：老缓存升级后第一次同步多一次从 0 起的全量拉取（只做一次，同网页那次「补拉」）。
- 拉到这一行时阅读界面重扫笔记（`ReaderActivity.onRemoteRows`），镜像那几组跟着变。
- Mac、服务器都没改（Mac 本来就同步它）。

验证：`NoteSourcesSyncTest` 7 项（白名单；合并：路径并集与顺序、名字以服务器为准、只在本机的追加、老格式、解不开退回、写出格式同 Mac；两端都改按目录合并、不报冲突、先 SOURCE 后 MIRROR；
首轮不推；首轮采用服务器值、不补基线时会把已取消的目录并回来（反例）；服务器那条是删除 / 本机没有 / 已有基线三种情况），JVM 单测全部 286 项通过。
采用服务器值的库读写部分（`needsNoteSourcesAdoption` / `applyNoteSourcesAdoption`）要真库，没有 JVM 覆盖，靠真机端到端。

**待用户实测**：Mac 引用一个目录、关掉工作区让它同步 → 平板打开同一个服务器工作区（老缓存也行：第一次同步会采用服务器的引用目录列表），
停一会儿（开着时服务器笔记有动静会拉；或关掉再开）→ 抽屉「笔记」里多一组「名字 ↗（服务器镜像，只读）」→ 点开一篇：没有编辑键、顶上写「服务器镜像 · 只读」，
`[[链接]]`、图片正常；Mac 上改这篇、再同步 → 平板上跟着变。


## 27. 笔记阅读背景：纸色 + 底纹（2026-12-03）

用户：「我们可以给 md 阅读做一下背景支持，做一下格子等样式，避免阅读疲劳」。用户定：样式只要纸色、方格、点阵（不做对齐文字行的横线）；
只用在整页笔记和笔记小窗（Agent 回复、习题、PDF 上的笔记卡片保持原样）；全局一个设置。

- **设置**：设置 › 阅读 ›「笔记背景」：「纸色」开关 +「底纹」（纯色 / 点阵 / 小格），键 `markdownReadingTint` / `markdownReadingPattern`，默认都关；
  显示菜单「笔记背景」子菜单随手切换（`MenuActions.toggleReadingTint` / `setReadingPattern`）。叫法、顺序沿用草稿纸的纸样（`ScratchPattern`）。
- **纸色**：引擎的 `.background` 主题色换成米黄（浅色 sRGB 0.973 / 0.945 / 0.886，接近「图书」App；深色是暖深灰 0.165 / 0.153 / 0.137），
  字色照旧 `labelColor`。`MarkdownDocView` 三处 `applySystem(background:)`（建好时、换外观、换字号）都用 `MarkdownLook.noteBackground`。
- **底纹**：画在底色上、文字下面，用引擎的画背景回调（`MarkdownEditorView.onDrawBackground`，视图坐标、原点在文档左上角），所以跟着正文一起滚；
  间距 24 pt，小格是 1 pt 线、`labelColor` 7% 透明度，一条路径一次描完（交叉点不叠深）；点阵是半径 1 pt 的点、20% 透明度。
  代码块、表格、引用框照旧盖着自己的底色。编辑区高度至少是可见高度（引擎 `relayout`），短笔记也铺满到窗口底。
- **当场生效**：`MarkdownLook.trackReading` 登记整页笔记和笔记小窗的编辑区（两处都是 `MarkdownDocView`），UserDefaults 变了就换底色、重画。
- 引擎两个视图都是 `final`，App 插不进去画，这个回调是 2026-12-03 请引擎会话加的（v0.27.0，调用前后引擎自己 save / restore 绘图状态）。
- 离屏测试 `Tests/UniReaderTests/NoteReadingBackgroundTests.swift`（40 项）：浅色 / 深色 × 纸色开关 × 三种底纹，查空白处底色、小格线和点阵落在格点上、代码块盖住底纹。🔴 读像素要读原始值（窗口设成 sRGB）：`cacheDisplay` 出的位图标的是 calibratedRGB（gamma 1.8），用 `colorAt` 再换成 sRGB 会整体偏亮（30 读成 40）。


## 28. 整页笔记的正文滚到工具栏下面（2026-12-03，引擎 v0.27.1）

用户：「md 文档滚动也需要能够滚动到 titlebar 下面」（同 PDF 阅读区）。

- `MarkdownDocView` 的滚动视图铺满整个视图，`automaticallyAdjustsContentInsets = false`，工具栏高度（窗格给的 `topInset`）做成 `contentInsets.top`：
  打开时第一行停在工具栏下沿，往上滚从玻璃后面透过去。内边距变了（显示 / 隐藏标签栏）clip 原点跟着挪，工具栏下沿那一行不变，在最顶上的仍在最顶上。
- 滚到最顶时正文上方、工具栏底下那一段不归编辑区画，滚动视图铺底色（`drawsBackground`），颜色 = `MarkdownLook.noteBackground`，笔记背景设置变了跟着换（§27）。
- 滚动位置记忆（`ScrollMemory`）记「从正文顶部往下滚了多少」= clip 原点 + 顶部内边距，同改之前的口径，旧记录照样用。外部改了正文后恢复位置的范围是 [−顶部内边距, 内容高 − clip 高]。
- 引擎 v0.27.1 起编辑视图认滚动视图的内边距（2026-12-03 请引擎会话改的）：最小高度 = clip 高 − 上下内边距（短笔记不再多滚 52pt）、
  `scrollTo(position:)`（目录跳转、⌘P 正文命中）和 `setText` 后的位置扣掉上内边距、翻页按扣掉内边距的高度、拖选拖进工具栏那段也会往上滚。
- 笔记小窗（`NoteWindowController`）没开全尺寸内容，正文本来就从标题栏下面开始，`topInset` 为 0，不受影响。


## 29. 笔记里的链接：地址收成图标、习题链接显示做题状态（2026-12-12，引擎 v0.41.0）

用户 2026-12-12：习题链接（`[2024 #21](unireader://open?ws=…&wsid=…&ex=…)`，一条 250 多字）在编辑时整段露出来没法看；
「进入编辑后显示文字正常显示，link 显示为一个链接图标，点击后弹出一个弹窗输入；可以在设置里关闭」；另要习题链接显示做没做、对不对。
引擎没有普通链接的接口，向引擎会话要了三样，v0.41.0 给齐：

- **地址收成图标**：`collapseLinkURLs`（`MarkdownLook.track` 给每个编辑区设，跟设置 › Markdown「编辑时把链接地址收成图标」走，默认开、改了开着的编辑区当场换）。
  光标进链接时 `[文字]` 照常露出，`(地址 "标题")` 画成一个链接图标；拷贝、查找、撤销照原文。
- **点图标改地址**：`onLinkURLClick` → `LinkURLPopover`（标题 + 折行的地址框 +「取消」「确定」，回车确定、Esc / 点别处取消；2026-12-13 改样子），写回用引擎 `replace(urlRange)`（一步撤销、照常自动存盘）；
  弹框开着时那一段被别处改掉了就不写（响一声）；空格写成 `%20`。
- **习题链接的状态图标**：`resolveLink` → `ExerciseLinkMarks.linkInfo`：`&ex=` 链接前面画 ✓（绿）/ ✗（红）/ 问号（待判）/ 空心圈（没做过），
  悬停「状态 · 题号 题干开头」；题不在了画灰。口径 `Exercise.progress`（同练习页、关联页）。做完题 / 判了对错（`exerciseAttemptRecorded` / `exercisesChanged`）`reloadLinks()`。
  接在整页笔记 / 笔记小窗（`MarkdownDocView`）和批注编辑框（`NoteSheets`）；批注气泡、Agent 回复没接。

测试：界面测试 `NoteLinkDisplayTests`（状态跟着作答变、引擎真来问 / 做完题重问、设置开关当场生效、改地址只换那一段）、`ExerciseLinkProgressTests`。
观感：离屏出过浅色 / 深色样张（表格里、正文里、断链、光标所在那条收成图标），用户实测为准。

## 30. 长公式在弹出框里编辑（2026-12-14，引擎 v0.45.0）

用户 2026-12-14：表格格子里的长公式（`$1+x+\dfrac{x^2}{2!}+\cdots=\sum\limits_{n=0}^{\infty}\dfrac{x^n}{n!}$`）光标一进去就整段展开成源码、
折成几行把表格撑乱；要「长公式的弹窗编辑，类似之前的 link 那样……弹窗里面预览，这样 md 主体不会因为长公式很难用」。向引擎会话要了接口，v0.45.0 给齐：

- **长公式不展开**：`collapseLongMath` + `longMathLength`（TeX 超过 40 个字符，不算 `$`）。`MarkdownLook.track` 给每个编辑区设，
  跟设置 › Markdown「长公式在弹出框里编辑」走，默认开、改了开着的编辑区当场换。短公式照旧光标进去露源码。
  光标把收起的公式当一个字跳过；←/→ 走到旁边先整个选中，选中时回车打开弹框；退格 / Delete 第一次选中、第二次才删。
- **弹出框**：`onMathClick` → `MathPopover`：标题（公式 / 块公式）+ 等宽源码框（折行，⌥回车换行）+ 实时预览（`MarkdownStaticView` 显示这一个公式）
  + 写错时预览下面的红字提示（`MDEngine.mathError`）+「取消」「确定」。写回用引擎 `replaceMath`（一步撤销；引用块 / 列表里的多行块公式由引擎补回每行前缀）；
  没改 / 空的不写，弹框开着时这个公式在正文里被别处改掉了也不写（响一声）。
- **查找**走到收起的公式里的命中时引擎临时展开源码（同收起的链接）。

测试：界面测试 `MathPopoverTests`（框里是源码、预览跟着换、写错有提示、写回只换公式那一段、一步撤销、正文变了不写、引用块里块公式写回后前缀还在、设置默认开）。
观感：离屏出过浅色行内 / 深色写错 / 深色多行块公式三张样张，用户实测为准（`MANUAL-CHECKS.md` M-046）。
安卓 2026-12-14 接上（笔记页同时换成引擎的编辑区，`ANDROID-MDCORE-PLAN.md` S5）：弹框 `local/MdNoteEdits`，开关在笔记标题行「⋯」里。

## 31. 遮住的内容（2026-12-14，引擎 v0.46.0）

引擎会话 v0.46.0 加的学习用写法：行内 `||答案||`（表格格子里存成 `\|\|答案\|\|`）遮住时显示成带底色的小眼睛，点它显示、再点遮住；
整块 `> [!hide] 标题` 遮住时只显示标题行和小眼睛。只改显示、不改正文，状态只在当前视图里，重新打开笔记时全部遮住；查找走到遮住的内容里时自动显示。

- **用户 2026-12-14 定：所有地方一直打开、不设开关**（写了 `||…||` 就是想遮住）：`MarkdownLook.track` 给编辑区和只读视图都设 `hideContent = true`
  （笔记、笔记小窗、批注编辑框、作答框、批注气泡、习题解析…）。
- **全部显示 / 全部遮住**：显示菜单「显示全部遮住的内容」「遮住全部」（只有笔记标签能点，`ReaderWindowController.showAllHiddenContent`）、
  笔记编辑区的右键菜单同样两项（`MarkdownDocView.showAllHidden`，只对这一篇）。
- MCP `get_skill` 的 markdown 一节写了这两种写法。
- 安卓 2026-12-14 接上：笔记、只读视图、习题、Agent 回复都开着（`MdRender.wire`）；「全部显示 / 遮住全部」在笔记标题行「⋯」里。
  页面上的批注气泡（`MdTextBlock`）引擎 v0.47.0 给了 `tap` 之后也开了（`NoteBubbleText.layout(hide = true)`，点在气泡正文上先看是不是小眼睛，`PageCanvasView.noteEyeTap`）；
  图片说明的气泡照原文显示（点它先走打开图片那条路，说明里也很少写答案）。

测试：界面测试 `HiddenContentTests`（编辑区 / 只读视图都打开了、全部显示后变高、遮住全部收回、正文不变、右键菜单两项能用）。观感：`MANUAL-CHECKS.md` M-047。

