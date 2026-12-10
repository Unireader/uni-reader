# 侧栏拖拽排序

> 状态：**2026-10-31 定方案并落地（Mac）**，待用户实测（§5）。

用户原话：「做 侧边栏各个分组内可以拖拽，调整顺序」。

## 现状摘要（2026-12-01 对照代码核对）

- **状态**：Mac 已落地（2026-10-31 起，多轮修正），「待用户实测 §5」原样保留（实测结论只由用户给出）；清单已登记在 `MANUAL-CHECKS.md` M-022。安卓不做（平板上不拖）。
- **机制**（§0、§6）：侧栏是 AppKit `NSOutlineView`，**只用系统标准拖放 + 侧栏列表默认的插入线反馈**（`draggingDestinationFeedbackStyle = .sourceList`），不自绘任何东西；第一版的 `.gap`（让出空位）会藏被拖的行、整树重建后复用到别的行成空白，已废弃。2026-09-03 SwiftUI 侧栏的三版自绘拖拽都被否决，别重走。
- **范围**（§1）：只在**同一组**里换位置，不跨组（换组仍走右键）。书库分组里的书 / Markdown 笔记（子目录不能拖，仍按名字排在笔记前）/ 画板 / 习题（顶层「全部 / 错题本 / 收藏 / 每本书」彼此可换；错题本、收藏底下的书也能拖，章节不能拖）。多选整批挪；几行不在同一组则不接。右键「上移 / 下移」与从 Finder 拖 PDF 进书库照旧。
- **存储**（§2，不升表结构、安卓不用跟）：书库沿用 `document.sort_order`；其余三个 `meta` 键（JSON）：`board_order`（画板 id 数组）、`exercise_order`（`ExerciseScope.key` 数组：`all` / `wrong` / `starred` / `doc:<id>`，读时兼容只有 document id 的旧存法）、`note_order`（`{源 id: {目录相对路径: [笔记源内相对路径…]}}`）。三个键在同步白名单 `MirrorFp.syncedMetaKeys`（`Packages/UniReaderKit/Sources/UniStore/MirrorFingerprint.swift`）里，离线镜像与服务器都带着走；🔴 服务器 0.2.1 起认它们，旧服务器会丢掉，安卓白名单没有它们。
- **排法**（§1、末节）：拖过的按拖的先后；**没拖过的（新加的）排在最前**。书库侧栏顺序（2026-11-28 起）= `WorkspaceManager.documentsInSidebarOrder`：`sort_order`（没排过 = 0，在排过的前面），同值按添加时间新的在前，**不再按最近打开**；网页按导入时间新的在前；画板按新建时间新的在前（2026-11-20）。库里 `allDocuments` 的 `last_opened_at DESC` 兜底不动。
- **拖起来不打开**（§1）：鼠标按下只选中、松手（单击）才打开；键盘上下移动照旧当场打开。拖动期间工作区变了不重建侧栏、拖完补一次（`draggingRows` / `reloadAfterDrag`）；`SidebarOutlineView.canDragRows` 拦：按下的行和要拖的每一行都得能拖且在同一组。
- **代码落点**（§3）：纯逻辑 `Sources/App/SidebarOrder.swift`（`move` / `fill` / `apply`）；存读 `Sources/App/WorkspaceManager+Order.swift`（三个 meta 键、`exerciseBooks`、`NoteFolder.applyNoteOrder`，`refreshBoards` / `refreshNotes` 排序时套上）；侧栏 `Sources/Window/Sidebar/SidebarViewController.swift`（`pasteboardWriterForItem` / `validateDrop` / `acceptDrop` / `applyOrder`）。平板抽屉的习题分组与 ⌘P 的习题各组共用 `WorkspaceManager.exerciseGroups()`。
- **验证**（§4）：`Packages/UniReaderKit/Tests/UniCoreTests/SidebarOrderTests.swift`（19 项）、`MirrorFpTests`、`MirrorDiffTests`。拖拽手感 / 系统让位反馈 / 松手才打开都没在真 App 里跑过，由用户实测（清单 69~73）。

## 0. 来历与拍板

- 2026-09-03 侧栏（当时是 SwiftUI）的拖拽排序做过三版、全部被否决并撤掉（整行铺色 / 自画插入线 / 自己做让位动画，
  `HISTORY.md` 那一段），文档里写了「勿再尝试」。
- 2026-10-31 用户重新要求。开工前问过（文档与要求冲突，按规矩先问）；用户选：
  1. **用系统自带的做**：侧栏已是 AppKit `NSOutlineView`，只用它标准的拖放与侧栏列表默认的**插入线**反馈
    （`draggingDestinationFeedbackStyle = .sourceList`），**不自己画任何东西**。右键「上移 / 下移」照留，从 Finder 拖 PDF 进书库照旧。
    （第一版用的是「让出空位」`.gap`，当天用户实测出问题，见 §6。）
  2. **范围**：书库分组里的书、Markdown 笔记、画板、练习库。都只在**同一组里**换位置，不跨组（拖到别的分组换组仍走右键）。

## 1. 哪些能拖、放到哪

| 一组 | 能拖的 | 不能拖的 | 顺序存在哪 |
|---|---|---|---|
| 书库的一个分组（或不分组时整个书库） | 书 | — | `document.sort_order`（`reorderDocuments`，右键上移 / 下移写的也是它；一个分组 = 整份书库顺序里的几个位置） |
| 笔记源 / 笔记目录 | 这一层的笔记 | 子目录（照旧按名字、在笔记前面） | `meta.note_order` |
| 画板 | 画板 | — | `meta.board_order` |
| 习题（顶层） | 全部 / 错题本 / 收藏 / 每本书 / 不关联 PDF 的每个分组（含「未分组」，2026-12-10 用户定），彼此随意换（用户拖了「收藏」才知道要这样，§6） | — | `meta.exercise_order`（`ExerciseScope.key` 数组） |
| 错题本 / 收藏底下 | 书、不关联 PDF 的分组 | 章节（跟着书里的页码走） | 同上：这几行是顶层顺序里的几个位置（键去掉清单前缀，`ExerciseScope.topLevelKey`），按新顺序填回去 |

- 多选的几行一起拖 = 整批挪，保持彼此原来的先后；几行不在同一组 → 不接。
- 放的位置：两行之间；悬在同组的某一行上 → 按指针在它的上半 / 下半换成放到它前面 / 后面；
  超出能拖的那一段（比如拖到笔记目录的子目录之间、习题的「全部」之上）→ 收到这一段的头 / 尾。
- **排法一律**：拖过的按拖的先后；**没拖过的（新加的）排在最前**、彼此保持原来的规则（书库按上次打开、笔记按名字、
  画板按新建时间新的在前（2026-11-20 起，原先按最近打开）、练习库按书库顺序）——同书库「没排过的书在最前」的老规矩，新东西出现在看得见的地方。
- **拖起来不打开**：原来鼠标一按下选中就打开那一行；现在鼠标按下时只选中，松手（单击）才打开，拖起来排序那一下不会把书打开、
  不会换掉公用习题标签。键盘上下移动照旧当场打开。

## 2. 存储

- 书库沿用列；另外三种库里没有现成的列（笔记的 `md_doc.sort_order` 只覆盖内建 `Notes/`，引用的外部目录没有行；画板表没有顺序列），
  各存一个 `meta` 键（JSON）。**不升表结构，安卓不用跟**。
  - `board_order`：board id 数组。
  - `exercise_order`：习题那一段顶层各行的 `ExerciseScope.key` 数组（`all` / `wrong` / `starred` / `doc:<id>` / 分组 `chap:-:<路径>`）。
    第一版开发包存过只有 document id 的，读的时候当成 `doc:<id>`。
  - `note_order`：`{ 源 id: { 目录相对路径（根 = ""）: [笔记的源内相对路径…] } }`。笔记改名 / 挪目录后它在旧顺序里就找不到了，
    回到「没排过」（在最前），不影响别的。
- 三个键进了同步白名单 `MirrorFp.syncedMetaKeys`：离线镜像、服务器都带着走；两端都改了按 meta 的老规矩保留源那份。
  🔴 服务器认同一张白名单（`Sources/Store/` 是符号链接；现状：服务器依赖同一个 `UniStore` 模块）：**旧版服务器会把这三个键丢掉**（推送整理那一步记成 unchanged），
  换了新服务器才跨设备同步（服务器 0.2.1 起认它们，2026-10-31 已换到 NAS）。旧服务器回 unchanged 时客户端把那一行记成已同步，
  所以**升级前排好的顺序要在 Mac 上再拖一次**才会传上去。安卓的白名单没有它们（平板上不拖，安卓的画板列表照旧按它自己的规则排）。
- 平板抽屉的习题分组（`exGroups`）、⌘P 里的习题各组用同一份（`WorkspaceManager.exerciseGroups()`）；平板的画板列表跟着 `boards`。

## 3. 代码落点

| 层 | 文件 |
|---|---|
| 纯逻辑 | `App/SidebarOrder.swift`（`move` 拖到某处后的新顺序、`fill` 组内顺序填回全局、`apply` 按存下的顺序排） |
| 存 / 读 | `App/WorkspaceManager+Order.swift`（三个 meta 键、`exerciseBooks`、`NoteFolder.applyNoteOrder`）；`refreshBoards` / `refreshNotes` 排序时套上 |
| 侧栏 | `Window/Sidebar/SidebarViewController.swift`（`pasteboardWriterForItem` / `validateDrop` / `acceptDrop` / `applyOrder`；选中改成松手才打开） |
| 同步 | `Store/MirrorFingerprint.swift`（白名单加三个键） |

## 4. 验证（2026-10-31）

- `Packages/UniReaderKit/Tests/UniCoreTests/SidebarOrderTests.swift`（新）19 项全过：往上 / 往下拖、放到最前 / 最后、原地、多选整批、越界、拖的不在组里；
  组内顺序填回全局（只换这一组的位置、组里有全局没有的忽略）；按存下的顺序排（没存过的在最前、存的里已经没有的忽略）；
  笔记树只排笔记不排目录、子目录各排各的。
- 回归：`MirrorFpTests` 64 项、`MirrorDiffTests` 66 项全过；服务器 `swift build` / `swift test`、Linux 交叉编译见提交说明。
- Mac Debug 编译通过。🔴 拖拽的手感、系统让位反馈、松手才打开，都没有在真 App 里跑过，由用户实测。

## 5. 实测清单（用户）

  69. 书库一个分组里拖一本书到别的位置：系统让出空位、放下后顺序变了；多选几本一起拖；拖到别的分组上放不下去。
      （现状：「系统让出空位」是第一版 `.gap` 的样子，已改成侧栏列表默认的插入线（见现状摘要）；本条按「出现插入线」验，其余照原文。）
      右键「上移 / 下移」照常；从 Finder 拖 PDF 进来照常。
  70. 笔记目录里拖笔记：只能在笔记之间换，子目录不动；新建一篇笔记出现在这一层的最前。
  71. 画板拖拽排序：新建的画板出现在最前；重开 App 顺序还在。
  72. 习题：全部 / 错题本 / 收藏 / 各本书随意换位置，放下后每一行都在、没有空白行；错题本、收藏底下的书也能拖（顶层书的顺序跟着变）；
      章节、段头、笔记子目录按住往下拉拖不起来；平板抽屉的顺序一致。
  73. 单击一行照常打开；按住拖动的那一行**不会**被打开；键盘上下移动选中照常打开。

## 6. 第一版的问题（2026-10-31 用户实测）

- 用户截图：拖习题的「收藏」（之后说「全部」「错题本」都一样）→ 放下后那一行变成一行空白，选中的那本书倒是挪到了最前。
- 成因（按现象推断，没有在真 App 里打点证实）：
  1. 那三行当时定成不能拖（`pasteboardWriterForItem` 给 nil），但 `canDragRows` 没拦：按住它往下拉时，系统把**别的选中行**（当时开着的那本书）
     当成被拖的东西拖走了；
  2. `.gap` 反馈会把被拖的行**藏起来**，等数据源用 `moveItem` 动画挪完再放出来；我们放下后是**整树重建**（`reloadData`），
     藏起来的行视图被复用到了「收藏」那一行上 → 空白。
- 改法：
  - 反馈改成侧栏列表默认的插入线（`.sourceList`），不藏任何行；
  - `SidebarOutlineView.canDragRows` 拦一道：按下的那一行和要拖的每一行都得能拖、且在同一组，否则拖不起来（照常拖选）；
  - 拖动期间工作区变了不重建侧栏，拖完补一次（`draggingRows` / `reloadAfterDrag`）；
  - 用户既然去拖「收藏」，习题顶层的全部 / 错题本 / 收藏也改成能拖（同「各个分组内都能拖」的字面意思）。

## 不再按最近打开排（2026-11-28）

用户：「侧边栏分组移除所有，激活后提高顺序的功能，比如 web pages 的」。侧栏的书（各分组 + 习题段里没手动排过的书）改按
`WorkspaceManager.documentsInSidebarOrder`：`sort_order`，同值（没排过 = 0，在排过的前面）按添加时间新的在前；网页按导入时间新的在前。
拖动 / 右键上移下移也按这份算。库里 `allDocuments` 的 `last_opened_at DESC` 兜底不动（服务器网页书目、⌘P、`@` 候选另有用处）。画板本来就不随打开挪。
