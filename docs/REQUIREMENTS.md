# UniReader — macOS PDF 阅读器需求分析

> 一款不修改 PDF 原文、笔记外挂存储的 macOS 阅读器：文件记录与分组、多种笔记，配合安卓平板 App 用触控笔手写。

## 现状摘要（2026-12-10 对照代码改写，清理方案第 82 项）

> 本文件是**需求总表**。2026-12-10 起主文件只写现状；原先与代码矛盾的说法、网页采集页时代的平板方案、SwiftUI 时代的窗口机制，
> 原样存在 `records/REQUIREMENTS.md`（编号一致）。每条需求能判定对错的那一句与它怎么验证，在 **§9 需求清单与验证**；
> 只能人看的检查在 `MANUAL-CHECKS.md`。

**平台与形态**
- macOS 26+ 原生 App（非沙盒、公证分发），Swift 5 / AppKit，xcodegen 管工程；SwiftUI 只在设置窗每页表单（`Sources/Settings/`，红线 ②）。
  阅读区不用 `PDFView`，是自研页图流 `ReaderView`（AppKit，`Sources/Reader/`，`APPKIT-REWRITE-PLAN.md`、`PDF-VIEWER-REBUILD-PLAN.md`）。存储是工作区 SQLite，不用 SwiftData。
- 标签 = 系统窗口标签（一个标签一扇窗口，`NATIVE-TABS-PLAN.md`）；工作区 = `.unrd` 包，一个窗口属于一个工作区（§8 / §8.1）。
- 平板端：**安卓 App 两种模式**（模式1 独立读写同一个库；模式2 跟随 Mac，走 `PROTOCOL.md` 二进制线格式）；原网页采集页 2026-10-30 已删，
  网页阅读器由独立服务器 `server/` 提供（`WEB-READER-PLAN.md`）。
- 范围（决策 19，2026-12-05）：连接服务器同步（`SERVER-MODE-PLAN.md`）、MCP 服务（`MCP-PLAN.md`）、Agent 面板（`ACP-AGENT-PLAN.md`）、全工作区搜索（`SEARCH-PLAN.md`）
  等也收进 §9 总表，每行指向各自的方案文档。

**各需求现在做到哪**

| 本文章节 | 现状 | 去哪看 |
|---|---|---|
| §1.1 文件记录 / 分组 | 已做。分组 = 工作区；工作区内另有一级分组 `document.group_name`（v11）；侧栏拖拽排序用 `NSOutlineView` 系统拖放 | `SIDEBAR-DRAG-PLAN.md` |
| §1.2 知识笔记 | 已做：文字注解（三种展开、Markdown 正文）、高亮、手写笔迹、书签、图片笔记；另有 Markdown 笔记、画板、网页课件、习题、日程等并列类型。原「AI 会话绑定」（网页 AI 面板）2026-12-06 已整块删掉，旧记录还在库里、MCP 读得到 | 各方案文档 |
| §1.3~§1.7 平板手写 / 视口同步 / 侧键 / 长按 | 平板端是安卓 App；线格式见 `PROTOCOL.md`；长按切笔 1 秒（决策 11） | `ANDROID-STANDALONE-PLAN.md`、`ANDROID-MODE2-PLAN.md`、`PALM-REJECTION-PLAN.md` |
| §1.8 草稿纸 | 已做（`scratch_pad`，v8~v10；笔迹在 `note` kind=4）；画板是它的独立版本 | `BOARD-NOTE-PLAN.md` |
| §1.9 书签 | 已做（`note` kind=5、`TOCMerge`、协议 0x4D / 0x4E）；自建目录、回顾点见 `TOC-REVIEW-PLAN.md` | `UniCore` `TOCMerge.swift` |
| §1.10 图片笔记 | 已做（`note` kind=6 + `image` 表 v13，`Images/<sha256>`，引用计数、30 天待删除） | `IMAGE-NOTE-PLAN.md` |
| §1.11 画板笔记 | 已做（`board_note` / `board_item` v16、`board_page` v17、视口 v19） | `BOARD-NOTE-PLAN.md` |
| §2 目标设备 | Step 0 实测结论仍有效（压感、防误触、侧键 = PageUp / PageDown） | — |
| §3~§7 | 早期技术栈 / 风险 / 进度 / 网页平板数据流，只剩来历价值，已压成一段，原文在 `records/REQUIREMENTS.md` | — |
| §8 工作区持久化 | 已做，当前 schema **29**（见下表） | `UniStore/LibrarySchema.swift` |
| §8.1 窗口 ↔ 工作区 | 已做（`WorkspaceRegistry` 按路径分配 `WorkspaceManager`）；窗口 / 标签这一层见 `NATIVE-TABS-PLAN.md §10` | 本文 §8.1 |

**Schema 版本对照（以 `LibrarySchema.version = 29` 为准；建表语句与补列清单在 `UniStore/LibrarySchema.swift`（2026-12-09 起，原在 `LibraryStore.migrate()`），安卓 `Schema.kt` 逐字同步，`LibrarySchemaTests` 自动比对）**

| 版本 | 内容 | 方案 |
|---|---|---|
| v1~v2 | `meta` / `document` / `variant` / `location` / `note` 五张基础表 | 本文 §8 |
| v3 | `ocr_page`（扫描页 OCR 缓存，按内容 hash + 页 + 引擎） | 本文 §6 |
| v4~v6 | `document` 记住缩放、横向滚动；`location.is_relative`（外置卷相对路径） | 本文 §8 |
| v7 | `ink_layer`（多层笔迹的图层注册表） | — |
| v8~v10 | `scratch_pad`（草稿纸）、底纹、参照页垫底 | 本文 §1.8 |
| v11 | `document.group_name`（一级分组） | 本文 §8 |
| v12 | 画板模式（页面两侧空白可写，逐文档记） | — |
| v13 | `image`（图片本体注册表） | `IMAGE-NOTE-PLAN.md` |
| v14 | `page_align`（扫描页对齐） | `SCAN-ALIGN-PLAN.md` |
| v15 | `md_doc`（Markdown 笔记元数据，正文在 `Notes/` 文件里） | `MARKDOWN-NOTES-PLAN.md` |
| v16~v17、v19 | `board_note` / `board_item`、`board_page`、画板视口 | `BOARD-NOTE-PLAN.md` |
| v18 | `note` / `board_item` 加 `points` / `points_at`（笔迹点集二进制） | `BINARY-INK-PLAN.md` |
| v20~v22、v24、v27 | `exercise` / `exercise_attempt`；填空 / 主观题与作答手写、判者、评语；题目笔记；标签；高亮 | `EXERCISE-PLAN.md` |
| v23 | `agent_context`（Agent 交接摘要） | `ACP-AGENT-PLAN.md §12` |
| v25 | `agent_memory`、`agent_turn`（Agent 记忆与对话记录） | `ACP-AGENT-PLAN.md §21~22` |
| v26 | `schedule_plan` / `schedule_item`（日程） | `SCHEDULE-PLAN.md` |
| v28 | `web_doc` / `web_kv`（网页课件）；习题可不关联 PDF（`exercise.document_id` 可空，不改表） | `WEB-DOC-PLAN.md`、`EXERCISE-PLAN.md §33` |
| v29 | 不改表：默认图层的 `ink_layer` 行 id = 所属文档 id（读写换算见本文 §8 的 v29 段） | 本文 §8 |

- 离线镜像库另有 `sync_base`（只在镜像库里存在，不属于工作区 schema）（`OFFLINE-MIRROR-PLAN.md`）。
- `note.kind` 取值：0 文字注解 / 1 AI 会话 / 2 笔迹 / 3 文字高亮 / 4 草稿纸笔迹 / 5 书签 / 6 图片笔记 / 7 自建目录 / 8 回顾点（7、8 见 `TOC-REVIEW-PLAN.md`；各端不认识的 kind 要跳过，不要当笔迹画）。
- 各 kind 的细节以 `LibraryModels.swift` 与 `PROTOCOL.md §4` 为准。

## 0. 已确认决策（2026-07-19，现状）

| 决策 | 选择 | 影响 |
|---|---|---|
| 平板端形态 | 显示当前页图片 + 本地即时落墨 | 笔画用归一化页面坐标 (0~1)，与 Mac 缩放 / 视口解耦 |
| 分发方式 | 直接分发 + 公证（非沙盒） | 文件用普通路径，无需 security-scoped resource |
| 最低系统 | macOS 26 Tahoe（不做兼容） | Liquid Glass API 直接用，无 `#available` 分支 |
| 主窗口布局 | AppKit 三段分栏（侧栏 / 阅读区 / Inspector 真分栏）+ 自研 `ReaderView` 页图流；系统窗口标签 | 阅读区零闪烁、缩放用滚动视图自带放大倍率（红线 ①）；原 SwiftUI 版方案见 `records/REQUIREMENTS.md` |

## 1. 功能需求

### 1.1 文件记录与分组

- 记录打开过的工作区（最近列表，启动页「工作区」与 Dock 右键）；工作区里的文档记最近打开时间。
- 工作区内一级分组 `document.group_name`（右键「移到分组」）；侧栏可手动排序：AppKit `NSOutlineView` 系统拖放，书库分组 / 笔记目录 / 画板 / 练习库各在同一组里拖（`SIDEBAR-DRAG-PLAN.md`），落 `document.sort_order`（没排过的是 0、排在最前）。
- **hash 去重**：以文件内容 SHA-256（分块读取）作为文档唯一标识；同一文件多个路径 = 同一文档的多个位置；打开时自动探测哪个路径仍有效；
  笔记挂在文档上，文件移动后不丢；内容改了（hash 变）提示重新关联，旧笔记保留；「关联为同一文档」手动合并版本（§8）。

### 1.2 知识笔记

**核心原则：不在 PDF 文件上做任何修改**，所有笔记独立存储，通过 `文档 + page + 页内归一化坐标` 锚定。

| 类型 | 形态 | 存储 |
|---|---|---|
| 文字注解 | 锚定到页面位置 / 选区的便签，正文 Markdown | `note` kind=0 |
| 高亮 | 选区铺色 / 画线 / 画框 / 删除线 | kind=3 |
| 手写笔迹 | 矢量笔画（压感、四种笔、多图层） | kind=2（点集二进制列，`BINARY-INK-PLAN.md`） |
| 书签 / 图片笔记 | 见 §1.9 / §1.10 | kind=5 / 6 |
| 自建目录 / 回顾点 | `TOC-REVIEW-PLAN.md` | kind=7 / 8 |
| AI 会话（停用） | 原网页 AI 面板的外链对话，2026-12-06 删掉入口 | kind=1，只读 |

**文字注解的展开方式**（每条笔记各自设定，payload `display`；线上 `notes` / `textNote` 尾部 u8，`PROTOCOL.md`）：点击（默认，点图钉展开 / 收起）/ 悬浮（指针或笔悬停才展开，手指降级为点击）/ 始终（一直摊开）。
气泡里只有批注正文；空正文不展开。「此刻哪几条展开着」是各端自己的瞬态，不落库。

- **正文是 Markdown 源**：编辑与气泡显示都用 markdown-engine-native（编辑区 `MarkdownEditorView`、只读视图，纯 AppKit）；存的是纯文本，库 / 协议 / 镜像不变。
- **尺寸口径两种**：固定尺寸（Mac 默认：宽在「气泡最小 / 最大宽度」之间按内容收窄，默认 120 / 280；正文字号默认 12；最多 14 行）；
  跟页缩放（设置 › 阅读 ›「笔记气泡跟随页面缩放」）：宽 / 字号 / 行高 / 内边距是页宽的比例，比例常数是 **Mac 与安卓两端的契约**（Mac `NoteBubble`、安卓 `NoteBubbleGeom`，改一处同步另一处）；
  安卓恒跟页缩放。位置规则两端一致：图钉右侧优先 → 放不下翻左侧 → 整体钳进页内。字号与宽度可在设置里改（编辑框字号默认 13，档位 10~24）。

### 1.3 平板触控笔手写

- 平板是安卓 App：模式1 独立打开同一个工作区库读写；模式2 跟随 Mac，Mac 用局域网 WebSocket + UDP 服务（`AppModel` 持有唯一 `LANServer`，`PROTOCOL.md §6`）下发页图 / 布局 / 锚点、收笔迹。
- 平板本地即时落墨；笔画以归一化页面坐标传给 Mac，Mac 是笔迹真源（全量回推）。配对：二维码 / 短码带令牌，WebSocket 准入校验，无账号。
- 模式2 平板可以自己开文档、用目录跳转（抽屉书库页 / 目录页；`library` 0x3B / `toc` 0x3C / `openDoc` 0x2A / `gotoPage` 0x29），点未打开的文档 Mac 新开标签装它。

### 1.4 平板视口同步与悬停指示

- **视口同步（双向）**：Mac 为渲染真源；平板本地平滑滚动，只回传「页 + 页内比例」锚点，Mac 的 `ReaderView` 跟随（纯临界阻尼低通，只跟随不预测，红线 ⑦）。
- **悬停指示**：平板笔悬停时上报坐标，Mac 页面上叠加显示笔尖位置（接触即转为落墨，离开即隐藏）。

### 1.5 工具与模式（笔身侧键）

- PageUp（上键）= 切换模式：笔记 → 擦除 → 翻页；PageDown（下键）= 在预设笔之间循环（并回笔记模式）。
- **安卓长按**（`ANDROID-STANDALONE-PLAN.md §9.12`）：按住约 0.3 秒，上键弹「选择工具」、下键弹「选择笔」；单击改为松手时生效。
- **Mac 快捷键默认值**（`Sources/App/Shortcuts.swift` 的 `defaultCombo`，设置 › 快捷键可改；新建 / 打开 / 关闭 / 撤销 / 剪贴板 / 查找 / 退出等基础命令与数字键固定不可改）：
  ⌘P 快速打开、⌘B 侧栏、⌘I 检查器、⌘= / ⌘- / ⌘0 缩放、⌘D 加书签、⌘[ / ⌘] 返回 / 前进、⌥⌘J 跳转历史、⌃G 跳页、⌥⌘N 夜间模式、⌥⌘C 画板模式、⇧⌘J 在侧栏中定位、
  ⌥⌘R 参考窗、⌥1~⌥4 笔槽、⌥E 橡皮、⌥V 翻页、⌥B 书写、⌥⌘L 书写锁定、⇧⌘K Agent 面板、⌥S 截图问 Agent；
  阅读区单键：`h` 高亮 / ⇧H 画线 / ⌥H 画框 / ⌃H 删除线、`n` 选区加批注、`e` 橡皮、`b` 书写、`v` 翻页、`l` 框选、`i` 本机笔、`t` 文字选择（文本框有焦点或带修饰键时一律放行）。

### 1.6 多窗口与共享服务

- 可同时开多扇窗口 / 多个标签看多份文档；同一工作区的多扇窗口共用一个 `WorkspaceManager`（§8.1）。
- 全部窗口共用一套平板服务；平板默认跟随最后激活的窗口，平板顶栏可手动切到任一打开的文档。平板与 Mac 可不同缩放，只同步文档位置。

### 1.7 长按切笔手势

- 笔重压 + 静止：超过 300ms 在 Mac 笔尖处显示圆形进度环，累计 **1 秒**呼出切笔环形菜单（`AppModel.longPressSeconds = 1.0`；决策 11：文档跟代码）。
- 正常落笔立即出墨；判定为长按后回溯清除那一笔（书写零延迟）。

### 1.8 草稿纸（无限白板覆盖层，2026-08-07；页面底图与客户端管理 2026-08-13）

**用户原话**：「在 pdf 任何一处创建一个草稿纸，打开后从该处显示，默认无限，覆盖在 pdf 上面，底色默认白色，
整个笔迹只能在草稿纸上使用……更像一个 UI 覆盖在 pdf 上，而不是在现有 pdf 上加，这样三端都能独立添加草稿纸、
有自己的缩放滚动；默认无限制但要避免滚动到无限位置，需要有个回中，以及一个 minimap。」

- **它是一层 UI，不是 PDF 的一部分**：不改 PDF 原文、不属于任何一页。因此三端各自独立地开/关/缩放/滚动，
  互不牵连；同步的只有「有哪几张纸、开着哪张、纸上有哪些笔迹」。
- **锚点**：在阅读区任意位置右键「在此新建草稿纸」→ 记下 (页, 页内归一化点)，页面上留一枚图钉。
  打开时视口回到**画布原点**（= 创建那一刻的位置），即「从该处显示」。
- **无限画布**：坐标无界可负。但**不允许滑到天边**——软边界把可视区限制在「内容包围盒 ± 1.5 屏」内，
  空白纸只能在原点附近小范围移动。另有「回中」（回原点）与「适应内容」（装下全部笔迹）两个按钮。
- **minimap**：右下角，全部笔迹骨架 + 当前视口框，点/拖即跳。可关。
- **笔迹只落草稿纸**：纸开着时，`ink`/`erase` 整条链路被拦下改走画布坐标，PDF 页面上不会留下任何东西。
  长按环形选笔盘在纸上**不生效**（那套判定建立在页内归一化 + `padGeom.pageW` 上，喂画布坐标会整个失真）。
- **纸样**（2026-08-07 加）：**底色 × 底纹**两个维度。底纹 = 纯色 / 点阵 / 小格（默认点阵——
  无限画布不给参照物的话，平移时看不出自己在动）；底色 = 一组预设纸色（纸白/米白/浅灰/牛皮/
  护眼绿/淡蓝；`bg` 本身是自由 CSS rgba，备选项只是各端 UI 的事）。底纹墨色由**纸色明度**推
  （浅纸配深纹），**不跟系统深浅外观走**。夜间模式下草稿纸**不反色**——它是一张纸，不是 PDF 内容。
  Mac 与安卓都从工具条的「纸样」按钮进，改动跨端同步（`scratchPaper` 0x2D）。
- **页面底图**（2026-08-13 加，用户要求「所在 pdf 页面显示在草稿纸上面，可以切换显示」）：
  每张纸带一个开关，开着时把它**锚定的那一页**垫在纸下面当参照（层序：纸色 → 底纹 → 页图 → 笔迹）。
  仍然「不改 PDF」——纸上的笔迹属于这张纸，页图只是背景。几何是**三端契约**：页宽恒 800 画布点、
  锚点落在画布原点（于是「打开 = 回原点」正好摆出当初创建它的那一处），详见 `PROTOCOL.md §4.4`。
  开关是**纸的属性**（跟着纸走、跨端同步、重开文档还在，不是视口那种各端私有状态）：
  **新建的纸默认开**、v9 迁移过来的老纸默认关。开着底图时它也计入「内容包围盒」（软边界/适应内容/
  minimap），否则空白纸上垫了页也走不到页边。页图**不参与夜间反色**（同草稿纸整体）。
- **入口**：阅读区右键新建 / 页面图钉 / Inspector「笔记」页的草稿纸列表（打开、跳锚点、删除）/
  平板顶栏的草稿纸按钮（列表 + 新建 + 改名 + 删除）。
- **客户端也能管理**（2026-08-13 加）：安卓两模式在纸样面板的「管理」组里改名/删除（原网页采集页一端已删）。删/改都只是**请求**，
  Mac 判定 + 落库后以 `scratchpads` 全量回推为准（`scratchDelete` 0x48 / `scratchRename` 0x49）。
- **🔴 画布坐标系（跨端契约）**：单位 = 逻辑点（pt / dp），原点 = 创建点，可负无界；
  笔宽与页内笔迹同语义。这么定是为了让三端现成的笔迹渲染器原样复用（详见 `PROTOCOL.md §4.4`）。
- **范围**：Mac + 安卓两模式（2026-08-07；页面底图与客户端删除 / 改名 2026-08-13）。真机项见 `MANUAL-CHECKS.md`。

### 1.9 书签（2026-09-02 定需求并落地；网页采集页一端已随网页删除）

**用户原话**：「补一个书签类型的记录，方便添加书签，书签可以和 toc 组合起来，这样方便在 toc 里面查看，
书签按照页数，显示在第一级 toc 组区间里（如果有）。」

**一句话定义**：书签 = 一条挂在「某文档某页某处」的、**带名字**的定位记录，只用来「回到这里」。不是笔记（没有正文、不铺色、不参与框选 / 图层 / 擦除），不改 PDF 原文；
与 PDF 自带目录合并在同一棵树里显示。

#### 数据模型（跨端契约）

- **复用 `note` 表，`kind = 5`（bookmark）**，不新建表。同草稿纸笔迹 `kind=4` 的先例：
  增量对账（`DocTabModel.persist*`）、`ON DELETE CASCADE`、`mergeDocument` 迁移、安卓
  `local/store/LibraryStore` 的读写、离线镜像的行指纹（`MirrorFingerprint` 按表规格算，note 表结构没变）
  **全部原样继承**。表结构不动 → **不升 schema 版本**，只是多一个 kind 值。
- 字段落位：`page` = 0 基页号；`anchor_y` = 页内归一化纵向位置（frac，0 = 页顶）；
  `anchor_x` 恒 0（留给将来的「指到某一处」）；`anchor_w`/`anchor_h` = 0（点锚，同文字笔记的点注解）；
  `payload` = 显式 JSON `{"title":"…"}`（跨平台 payload 一律显式 JSON，不用任何语言的序列化器）。
- **一页可多枚**：身份是 `id` 不是页号。同页多枚按 `anchor_y` 升序、并列再按 `created_at` 升序（稳定序）。
- **名字必填**：新建时先弹输入框，**空白/全空格 = 放弃创建**（不落库，同 Mac 端丢弃空点注解的语义）。
  改名走同一个输入框。输入框**不预填**名字，只把「所在章节 · 第 N 页」放进 placeholder 当提示
  ——预填等于替用户按了确定，与「必须输入」相悖；改名那一路例外（初值就是原名）。

#### 与目录的合并显示（Mac 与安卓同一口径，规则写死）

1. **目录树本身一行不动**：先序 + depth 照旧，坏书签（`page = -1`）仍是不可点的灰行。
2. 书签是插进这棵树里的**另一种行**：图标与颜色区分，行尾同样显示页码。
3. **归组**：取目录里全部 `depth = 0` 且有页号的项，按页号升序得到区间边界 `p₀ ≤ p₁ ≤ …`；
   页号为 `b` 的书签落在 `[pᵢ, pᵢ₊₁)` → 挂到第 i 个一级组下，**作为它的直接子项**。
4. **没组可挂就平铺**：`b < p₀`（在第一个一级组之前）、或这本书**没有目录 / 目录里一个可用的
   `depth = 0` 项都没有** → 该书签显示在树的**最顶部**，不套任何组，也不造「书签」这种假分组标题。
5. **组内位置**：书签插在「该组直接子项中第一个页号大于它的那一项」之前（该项若无页号就顺延找下一个
   有页号的）；都不大于就排在该组直接子项末尾。**目录项之间的相对顺序一律不变**——绝不为了排序
   重排 PDF 自己的目录。
6. **当前章节追踪只认目录项**，书签行不参与（同坏书签的处置）：追踪回答的是「我在第几章」，
   让它跳到书签行上没有意义。
7. 点书签行 = 跳到 `(page, frac)`，与点目录项走**同一条**锚点路径（Mac 的 `origin:"toc"` / 平板的
   `gotoPage` 带 frac）。

> 🔴 **合并规则的参照实现是 `Sources/App/TOCMerge.swift`**（纯函数，只认「深度 + 页号」，
> 不认 PDFKit 也不认 SwiftUI），覆盖测试 模块测试 `TOCMergeTests`（原 `spike/toc-merge-test.swift`）（19 项）。
> 安卓（`android/app/src/main/java/com/xvan/unireader/shared/TocMerge.kt`，`TocMergeTest`）照它实现，别各自照着这段文字再推一遍——两端差一条规则，同一本书两端长得就不一样。

#### 入口与显示

- **Mac**：阅读区右键「在此添加书签」/ ⌘D（当前阅读位置）/ Inspector「目录」页顶部「添加书签」；书签行右键改名 / 删除；工具栏目录弹窗也列书签。
  页面上是贴页右缘的红色缎带（`ReaderPinView` 的书签样式，扁平纯色、不探出页外），点它出名字 + 页码 + 改名 / 删除。Inspector「笔记」页有书签分区。
- **安卓两模式**：抽屉目录页顶部「+」，行长按出菜单；页面上同样画缎带（只认手指不认笔）。模式1 直接落库，模式2 走协议由 Mac 落库。
- 不进环形选笔盘。
- 协议：`bookmarks`（0x4D，S→C 全量镜像，`docId` = 内容哈希，客户端必须核对）/ `bookmarkEdit`（0x4E，C→S）在 `PROTOCOL.md`；合并规则两份实现同源：
  `TOCMerge.swift`（参照实现，模块测试 `TOCMergeTests`）↔ `android/app/src/main/java/com/xvan/unireader/shared/TocMerge.kt`（`TocMergeTest`）。

### 1.10 图片笔记（2026-09-13 定需求并落地，Mac + 离线镜像；方案见 `IMAGE-NOTE-PLAN.md`）

**用户原话**：「支持从外部导入，或者从 pdf 节选出图片。图片保存在工作区中，管理完全由软件管理，
图片按照引用计数管理，全部引用被删除后，进入待删除状态，超过 30 天后则彻底删除。」

一句话定义：**图片笔记 = 一条挂在「某文档某页某处」的笔记，正文是一张图**；图片本体存在工作区包
`Images/<sha256>.<ext>`，由 App 全权管理。

| 项 | 定案 |
|---|---|
| 数据 | `note` 表 **kind=6**（payload：`image`(sha256) / `caption` / `display` / `source`）+ 新表 `image`（schema **v13**，主键 = 内容 SHA-256） |
| 引用计数 | **数出来的**（kind=6 且 payload `image` = 该 sha 的行数），不存计数列 |
| 待删除 | 引用归零那一刻记 `orphaned_at`；不重置；引用回来即清空；`orphaned_at` 早于 30 天前 → 删文件 + 删行（打开工作区时清；设置里可「立即清理」） |
| 入口 | ⌥ 拖框选后在菜单里选「存为图片笔记」（⌥⇧ 拖 = 直接存，不问）/ 拖图片文件到页面 / 右键「在此导入图片…」/ ⌘V |
| 呈现 | 图钉（淡青 `photo`）+ 气泡（缩略图 + 说明），展开方式与文字笔记同三态；双击缩略图看原图 |
| 镜像 | `image` 表走 OCR 那条纯 additive 通道：建镜像带 `Images/`；双向补「缺行或缺文件」的图；**`orphaned_at` 原样带过去** |
| 不做 | 模式2 平板（`notes` 广播不发 kind=6）；图片参与框选/图层/擦除（安卓模式1 直接读库，能显示） |

### 1.11 画板笔记（2026-09-24 定需求，09-26 四端落地；方案见 `BOARD-NOTE-PLAN.md`）

**用户原话**：「做一个单纯的画板笔记，不需要 pdf，类似草稿纸模式，对应的功能可以迁移过去，pad 两个模式+网页需要适配」（网页采集页 2026-10-30 已删）。

一句话定义：**画板笔记 = 工作区里一篇独立的无限白板文档**，与 PDF、Markdown 笔记平级（侧栏一段、标签页里打开），
整页就是一张草稿纸；不挂 PDF，所以没有锚点、图钉、页面底图。

| 项 | 定案 |
|---|---|
| 数据 | schema **v16** 新表 `board_note` + `board_item`（kind 1 笔迹 / 2 图片，一条一行）；图片本体沿用 `Images/` + `image` 表，引用计数并上画板上的图 |
| 功能 | 草稿纸现有全部（四种笔、橡皮、尺子、自由框选 + 手柄缩放、剪贴板、撤销、纸样、minimap、回中 / 适应内容）+ **图片**（拖入 / ⌘V / 「插入图片…」，框选可移动缩放，双击看大图） |
| 平板 | 安卓模式2（原网页采集页一端已随网页删除）：跟随 Mac 整屏书写 + 列出 / 打开 / 新建画板（请 Mac 开标签）；图片只看不改 |
| 安卓模式1 | 独立读写两张表，书库与标签页都认画板；库里没有这两张表时**用与 Mac 逐字相同的语句补建**（2026-09-26 起安卓可以正常迁移表结构） |
| 兜底 | 删除进回收站（可恢复）；离线镜像按 `updated_at` 逐行合并 |
| 分页模式（2026-09-26，方案 §9） | 新建时选无限画布 / 分页；分页 = 页竖排、整本同尺寸（A4 / A5 / Letter / 当前屏幕，横竖）、每页一个背景模板（空白 / 横线 / 方格 / 点阵 / 康奈尔 / 两栏，可单页或批量设）、预建 N 页或到底上拉加页；schema **v17** 新表 `board_page`，条目存页内坐标；平板可书写、加页、改当前页背景 |
| 不做 | 从 PDF 截图直接放进画板、多图层、分组界面（MCP 后来做了：`list_boards` / `render_board` / `open_board`） |

## 2. 目标设备验证（小米平板 6）

> ✅ Step 0 实测通过（2026-07-19，小米平板 6 + 灵感触控笔）：压感真实可用；`pointerType=pen` 能区分手指与笔（防误触成立）；高采样合批可用；
> 笔身两个侧键 = `PageUp` / `PageDown` 键盘事件，可读、两键可区分；采样率低时直线连点折角明显，落墨要做曲线平滑（中点二次曲线）。
> 原文（含网页浏览器的对比）在 `records/REQUIREMENTS.md §2`。

## 3. 技术栈

AppKit（界面）+ PDFKit 只做解析与出图（`PDFDocument` / `PDFPage`，不用 `PDFView`）+ 工作区 SQLite（系统 libsqlite3）+ Network framework（局域网 WebSocket / UDP）+ 安卓 App（Kotlin）+ 独立服务器（Swift，macOS / Linux）。
纯逻辑在 `Packages/UniReaderKit`（`docs/agents/STRUCTURE.md`「包与模块」）。

## 4. 风险点

历史评估（2026-07），原文在 `records/REQUIREMENTS.md §4`。仍然成立的两条：文件内容改了 hash 会变，要提示重新关联（§1.1）；大文件算 hash 要分块读、后台算、按 `(路径, 大小, 修改时间)` 缓存（`FileHashCacheTests`）。

## 5. 复杂度评估

历史评估，不再维护（原文在 `records/REQUIREMENTS.md §5`）。

## 6. 开发进度（里程碑）

停在 2026-07，不再维护。进行中看 `TODO.md`，已完成看 `HISTORY.md`；原里程碑表在 `records/REQUIREMENTS.md §6`。

## 7. 客户端页面显示与数据流

原文描述的是网页平板的方案 B（`records/REQUIREMENTS.md §7`）。现在平板是安卓 App：布局 `layout`（0x31）低频下发、页图按需取、锚点与笔迹是高频小包，字节布局以 `PROTOCOL.md §4` 为准。

## 8. 工作区文件夹持久化（2026-07-20 定方案，首版已实现）

> 目标：一个**可移动文件夹 = 一个工作区**，替代「分组」。放移动硬盘上即可两台电脑/未来独立 app 复用同一套数据。

- **文件夹 = 工作区 = 一套相关 PDF**（原「分组」/`LibraryGroup` 已取消，工作区天然就是分组；§1.1 的「自定义分组」以此替代。2026-08-21 起工作区内另加**一级分组** `document.group_name` 做快速筛选，见 §8 schema v11——粒度在库内，不替代工作区）。**2026-07-28 起工作区文件夹为 `.unrd` 包**（UTI `tech.xvanturing.unireader.workspace`，conforms to `com.apple.package`，声明在 `Sources/Info.plist`）：Finder 显示为单文件、双击交给 UniReader 打开（路由见 §8.1）。**旧无扩展名工作区首次打开时原地改名迁移**为 `<工作区名>.unrd`（`WorkspaceManager.migrateToPackageIfNeeded`，只 rename 不动内容；工作区内改名也联动改包名，保持「包名 == 工作区名.unrd」）。包内布局不变（`UniReader/library.sqlite`、`PDFs/`），跨平台侧把 `.unrd` 当普通目录即可。
- **不直接存 PDF 本体**，只记录每个文档的「多个可能路径」（移动/复制后自动探测有效路径）。
- **一个文档可配多个文件 / 多个 hash**：给 PDF 加了 TOC → hash 变但页面内容一致 → 视为同一文档的多个版本（variant），笔记通用。

**已定决策（2026-07-20）：**
| 项 | 选择 | 理由 |
|---|---|---|
| 存储格式 | **自有 schema 的单个 SQLite**（`<工作区>/UniReader/library.sqlite`，无第三方依赖，用系统 libsqlite3） | **确定要做 Windows/Android 版**，数据须跨平台可读 → 排除 SwiftData/Core Data 不透明 schema；SQLite 全平台原生可读、ACID 保一致性、单文件易移动。已用 `sqlite3` CLI 验证可直读 |
| 多 hash 模型 | **document → variant(hash) → location(path)** 三层；notes 挂 document（按 page + 归一化锚点，版本无关） | 加 TOC = 新 variant，笔记全版本共用；打开时跨 variant 探测有效路径 |
| 多 hash 关联 | **手动**「关联为同一文档」（侧栏右键已有，走 `WorkspaceManager.mergeDocuments` → `LibraryStore.mergeDocument`）——hash 变了无法自动判定同一文档 | — |
| 工作区切换 | 侧栏文件夹菜单：**「打开工作区…」与「新建工作区…」严格分离**（2026-07-28）——打开时 `NSOpenPanel` 只认已存在的 `.unrd` 包（`canChooseDirectories=false`、无 `canCreateDirectories`），选中的文件夹若不含 `UniReader/library.sqlite` 会报错而非静默建空库（`WorkspaceManager.validate`）；新建走 `createWorkspace(at:)`，`NSSavePanel` 选位置+起名现场创建全新包。最近工作区同走 `validate` 校验；最近列表存**本机** UserDefaults，不进文件夹。**2026-07-29 起「切换」的语义 = 开一个属于该工作区的窗口**（见 §8.1），不再替换当前窗口 | 此前「打开」面板混用选择/创建/选目录，误选到无关或空文件夹会被静默建成一个新空库（表现为「打开工作区却看到空的」） |
| 多工作区并存 | **一个 `WorkspaceManager` 实例 = 一个工作区**，窗口级；实例由 `WorkspaceRegistry` 按路径分配（2026-07-29，详见 §8.1） | 原先是 App 级单例、靠换 `folder` 切工作区 → 双击另一个 `.unrd` 会把**所有**窗口一起换掉 |

**Schema v9（跨平台契约，现在的建表语句在 `Packages/UniReaderKit/Sources/UniStore/LibrarySchema.swift`）：**
`meta(key,value)` · `document(id,title,page_count,added_at,last_opened_at,sort_order,read_page,read_frac,…,group_name)` · `variant(id,document_id→,content_hash UNIQUE,page_count,added_at)` · `location(id,variant_id→,path,is_valid,last_validated_at,in_workspace,is_relative)` · `note(id,document_id→,kind,page,anchor_x/y/w/h,payload BLOB=JSON,created_at,updated_at)` · **`ocr_page(content_hash,page,provider, payload BLOB=JSON,lang,created_at)` PK(content_hash,page,provider)**（v3 新增，扫描页 OCR 结果缓存；payload=`{w,h,runs:[{text,x,y,w,h}]}` 归一化 0~1）。时间戳 ISO-8601 文本、id UUID、payload JSON。**无 macOS security-scoped bookmark**（不跨平台）。`in_workspace=1` 时 `location.path` 为**工作区相对路径**。`is_relative=1`（v6 新增）：外部文件（未拷入工作区）但与工作区文件夹同属一块**可移动/外置卷**（`volumeIsInternal==false`，如移动硬盘/外置 SSD）时，`path` 也存**相对工作区文件夹的路径**（可含 `..`）——换电脑/换挂载点（`/Volumes/X` 变 `/Volumes/X 1`）仍可解析；系统内置盘不做此处理（挂载点稳定，绝对路径已足够，且避免「只挪工作区不挪源文件」时反而失效）。**`scratch_pad(id,document_id→,title,anchor_page,anchor_x,anchor_y,bg,pattern,created_at,updated_at)`**（v8 新增，草稿纸；`pattern`（v9）= 底纹 plain/dots/grid；挂逻辑文档、全版本共用，同 note/ink_layer。锚点＝创建时所在页 + 页内归一化点，`bg` 为 CSS `rgba(...)` 串）。草稿纸上的笔迹**不另建表**，仍在 `note` 但 `kind=4`、`page` 恒 0、payload 里带 `padId` 指回 `scratch_pad`，且点集是**画布坐标（逻辑点，可负无界）**而不是页内 0~1 归一化——坐标系契约见 `PROTOCOL.md §4.4`。**视口（滚动/缩放）刻意不落库**：三端各自独立，存了就变成「谁最后关谁说了算」的跨端争用。迁移：`meta.schema_version` + `ADD COLUMN IF missing` / `CREATE TABLE IF NOT EXISTS`（v1→v2、v2→v3、v7→v8、v8→v9 均已验证：`Packages/UniReaderKit/Tests/UniStoreTests/LibraryStoreSpikeTests.swift` 32/32、`Packages/UniReaderKit/Tests/UniStoreTests/OCRStoreTests.swift` 15/15、`Packages/UniReaderKit/Tests/UniCoreTests/ScratchStoreTests.swift` 44/44）。**v11（2026-08-21）**：`document.group_name TEXT NOT NULL DEFAULT ''`——工作区内**一级分组**（空串=未分组；刻意不建分组表：分组无独立元数据、按名字排序，整组改名/解散就是一条 `UPDATE document SET group_name=? WHERE group_name=?`；侧栏按分组分段 + 右键移动）。安卓端 `SELECT *` 忽略未知列，读取零改动兼容（分组 UI 未实现，见 `TODO.md` Backlog；`Packages/UniReaderKit/Tests/UniStoreTests/LibraryStoreSpikeTests.swift` 38/38）。**v18（2026-09-26）**：`note` / `board_item` 加 `points BLOB` + `points_at TEXT`——笔迹点集的二进制形态（`u8 版本=1` + n×f32 x/y/z 小端，`InkPointsBlob`）；`points_at` = 写它那一刻这一行的 `updated_at`，不相等即二进制已过期（旧版 App 改过这一行），读 payload 里的 JSON 点。payload 里的 `points` 一律写 `[]`，打开工作区时后台把老行整理成二进制（用户定：默认清掉 JSON 点，旧版 App 读到的笔迹为空）。全文见 **`BINARY-INK-PLAN.md`**（`Packages/UniReaderKit/Tests/UniCoreTests/InkBlobTests.swift`，跨端向量 `spike/ink-blob-vectors.txt`）。**v20（2026-10-10）**：习题两张新表 **`exercise(id,document_id→ CASCADE,page,seq,kind,number,section,payload BLOB=JSON,starred,wrong,source,created_at,updated_at,chapter)`** + **`exercise_attempt(id,exercise_id→ CASCADE,answer,correct,elapsed_ms,created_at,source)`**——Agent 经 MCP `import_exercises` 写入识别出的选择题，App 里练习 / 错题本 / 收藏；`page` 0 起可空，`kind` 0 单选 / 1 多选，payload = `{stem,options:[{key,text}],answer:[…],answer_source,explanation,region:[x,y,w,h],figure}`；`starred` / `wrong` 是用户状态（重导题目不动）；`chapter` = 目录路径 JSON 字符串数组（空串 = 没设），`exercise_attempt.source` = `''` App 里练的 / `mark` 从书上高亮、手写认出来的（每题至多一条）。只加表不动已有表；安卓 `Schema.kt` 同步建表，**2026-10-11 起安卓模式1 也读写**（作答 / 收藏 / 错题本 / 章节，不删题），两张表**进离线镜像同步**（`MirrorFp.specs`）。全文见 **`EXERCISE-PLAN.md`**（`Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift` 156 项）。**v21（2026-10-13）**：填空 / 主观题——`exercise.kind` 多 `3` 填空 / `4` 主观题（`2` 留给判断题；各端不认识的题型整行跳过），payload 多两个可选键 `blanks`（空数）/ `accept`（每空另外认可的写法）；**`exercise_attempt` 表尾加三列 `ink BLOB`（手写，`ExerciseInk` JSON，可空）· `judged_by TEXT NOT NULL DEFAULT ''`（`''` 程序判或还没判 / `self` / `agent`，后判的为准）· `feedback TEXT NOT NULL DEFAULT ''`（Agent 评语）**；`answer` 列：填空存 JSON 字符串数组、主观题存原文。安卓 `Schema.kt` 同步加列（本轮平板只显示题干、提示到 Mac 上作答），三列进 `MirrorFp.specs`。全文见 **`EXERCISE-PLAN.md §11`**（`Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift` 258 项）。**v22（2026-10-27）**：题目笔记——**`exercise` 表尾加 `note TEXT NOT NULL DEFAULT ''`**（Markdown + `$…$`，空串 = 没写；用户状态，同 `starred` / `wrong` 重导题目不动，写它同时改 `updated_at`）。安卓 `Schema.kt` 同步加列（本轮平板不显示），进 `MirrorFp.specs`（向量 #30 随列规格变、#33 新）。全文见 **`EXERCISE-PLAN.md §12`**（`Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift` 280 项）。

**v23~v28（2026-12-01 补记，细节在各方案文档）**：v23 `agent_context`（Agent 交接摘要，`ACP-AGENT-PLAN.md §12`）· v24 `exercise.tags`（`EXERCISE-PLAN.md §19`）· v25 `agent_memory` / `agent_turn`（`ACP-AGENT-PLAN.md §21~22`）· v26 `schedule_plan` / `schedule_item`（`SCHEDULE-PLAN.md`）· v27 `exercise.marks`（`EXERCISE-PLAN.md §32`）· v28 `web_doc` / `web_kv`（`WEB-DOC-PLAN.md`），同版本起习题可不关联 PDF（`exercise.document_id` 可空，不改表，`EXERCISE-PLAN.md §33`）。

**v29（2026-11-24，不改表）**：**默认图层在 `ink_layer` 里的行 id = 所属文档的 id**。`ink_layer.id` 是全库主键，而默认图层（`InkLayer.defaultID` = `00000000-0000-0000-0000-000000000001`，老笔迹 payload 没有 `layerId` 时也归它）在每篇文档里都叫这个 id：v28 及以前只能有一篇占着那一行，别的文档「补建默认层」实际是改掉那篇的名字 / 颜色 / 可见性，自己仍没有图层行（每次打开都再补一次、多推一处改动）。现在模型与笔迹照旧用 `00…01`（笔迹一条不改），**换算只在读写图层表那一层**：读 = 行 id 等于文档 id → `00…01`，写 / 删反过来（Mac `LibraryStore.inkLayerRowID` / `inkLayerModelID`、安卓 `LibraryStore.inkLayerRowId`、服务器网页阅读器 `HostedWorkspace.documentView` 同一条规则）。老的 `00…01` 行由 **App 打开工作区时**改成所属文档的 id（`normalizeDefaultInkLayers`，Mac / 安卓各一份，作为普通改动同步出去；服务器不改）。「关联为同一文档」时源的默认层行：目标已有默认层就删掉，否则改成目标的 id。版本号升到 29 只为新旧版本不混着同步（老版本会把别篇的默认层行当普通图层、再补建 `00…01`）。测试：`Packages/UniReaderKit/Tests/UniStoreTests/DefaultLayerTests.swift`（16 项）、安卓 `DefaultLayerStoreTest`、服务器 `WebReaderTests.testDocumentView`。

**已实现**：存储层在 `Packages/UniReaderKit/Sources/UniStore/`（`SQLite` 是 libsqlite3 薄封装，`LibraryStore` 建表 / 迁移 / `findOrCreate` 去重 / `mergeDocument` / 版本与路径 / 进度 / 各类笔记读写）；
`WorkspaceManager`（App 侧）管当前工作区、导入、打开时探测有效路径（优先工作区副本）、进度存取。旧 SwiftData 数据从来没有迁移（2026-07 就定了全新开始，现在已无 SwiftData 代码）；
合并（「关联为同一文档」）没有「拆分」的逆操作。连接与事务模型见 `docs/agents/PITFALLS.md`「工作区库」与 `SQLite.swift` 类型说明。

---

## 8.1 窗口 ↔ 工作区（多工作区并存，2026-07-29 定方案；2026-12 现状）

> 用户定的行为：**双击另一个 `.unrd` = 新开一个窗口显示它，原有窗口纹丝不动**。原 SwiftUI 版的窗口机制（`RootView`、`onDisappear`、凭空多开的空窗口等）
> 2026-09 改写成 AppKit 后都不存在了，原文在 `records/REQUIREMENTS.md §8.1`。

| 角色 | 职责 |
|---|---|
| `WorkspaceRegistry`（App 级单例，`Sources/App/WorkspaceRegistry.swift`） | 工作区实例池：**按路径分配 `WorkspaceManager`，同一路径全 App 只有一个实例**；另管最近工作区列表、窗口恢复、打开路由（`route(to:strict:)`）、弹盘时关库 |
| `WorkspaceManager`（一个实例 = 一个工作区） | 持有该工作区的 `LibraryStore`；同一工作区的多扇窗口共用它 |
| `WorkspaceWindows` / `ReaderWindowController` | 一个工作区的全部标签 / 一扇窗口（`NATIVE-TABS-PLAN.md §10`） |

- **🔴 同一工作区路径必须共享同一个 `WorkspaceManager`**：落库走「内存快照 ↔ 库」增量对账，同一个库开出两份快照会互相把对方的成果当成删除 → 丢笔记。
  要守的是「只有一份内存快照」：要跑一阵的后台活（整理笔迹、离线副本合并）各开自己的连接、不带快照、每批一个短事务（`LibraryStore.openBackgroundConnection()`，`PITFALLS.md`「工作区库」）。
- **🔴 关掉工作区 = 当场放掉它的所有文件引用**（2026-08-05，移动硬盘弹不出去）：关窗是显式动作——标签结清、`WorkspaceManager` 关库（`LibraryStore.close()`）、
  平板渲染那份 `PDFDocument` 在没有窗口看这本书时放掉（`PadRenderService.releaseIfUnused`）。工作区的最后一扇窗关掉、最后一次写库落地后才关库。
- **打开工作区的统一路由**：双击 `.unrd` / 「打开工作区…」/ 最近工作区 / Dock 菜单都走 `WorkspaceRegistry.route`：先校验（`WorkspaceManager.validate`，只查文件系统、不建库），
  该工作区已有窗口就激活它，否则开新窗口；冷启动由 `application(_:open:)` 送来的路径在 `didFinishLaunching` 之后统一处理。「打开」与「新建」严格分离：打开只认已有的 `.unrd`，新建不覆盖已有工作区。
- **让某样东西显示出来**只有 `AppDelegate.show(_:in:window:activate:)` 一份（`AppDelegate+Show.swift`）；把 App / 窗口拿到前面只走 `AppFront`（测试里不抢前台）。
- **窗口恢复**（2026-10-29 用户定）：退出时开着哪几个工作区的窗口，下次启动原样开回来（每个工作区一扇窗，标签由 `TabsModel` 恢复）；关掉某工作区的最后一扇窗，再打开它是空窗口。
- **Dock 右键「最近的工作区」**：App 运行时 `applicationDockMenu` 用 registry 的列表；没运行时用系统「最近使用的文稿」（`NSDocumentController.noteNewRecentDocumentURL` 喂）。
- **诊断通道**：`DiagLog.ws()` 打点常驻、默认关闭，日志文件存在才写（`touch ~/Library/Logs/UniReader-ws.log` 开，删掉即关；菜单「导出排查日志…」打包这些日志）。

## 9. 需求清单与验证

> 2026-12-10 起（清理方案第 82 项）。编号 `R-<模块>-<两位序号>`，**只增不复用**，作废的标「作废」不删行。模块代码：`LIB` 书库与工作区、`NOTE` 笔记标注、`INK` 笔迹、`PAD` 平板、`SCR` 草稿纸、
> `BRD` 画板、`WIN` 窗口与标签、`READ` 阅读区、`MD` Markdown 笔记、`EX` 习题、`SCH` 日程、`WEB` 网页课件、`TOC` 目录与回顾点、`SRCH` 搜索、`MCP`、`AGT` Agent 面板、`SYNC` 服务器同步、
> `MIR` 离线副本、`BAK` 备份、`OCR`、`SCAN` 扫描页、`SET` 设置与快捷键、`DIAG` 诊断。
>
> 验证一列：`S:` spike / 向量文件（`spike/` 下）、`U:` 测试类（模块测试 `Packages/UniReaderKit/Tests/`、界面测试 `Tests/UniReaderTests/`）、`T:` 自测键（`Sources/SelfTest/SelfTestCase.swift`）、
> `X:` 服务器测试类（`server/Tests/`）、`A:` 安卓测试类（`android/app/src/test`）、`L:` lint 规则（`scripts/lint-rules.sh`）、`M:` 手工清单编号（`MANUAL-CHECKS.md`）。
> 方式：自动 / 手工 / 无（还没有任何验证，要补）。`scripts/check-docs.sh` 核对每个引用都真实存在。

| ID | 需求 | 出处 | 验证 | 方式 | 状态 |
|---|---|---|---|---|---|
| R-LIB-01 | 按文件内容 SHA-256 去重：同一文件的两个路径是同一文档的两个位置 | §1.1 | U: LibraryStoreSpikeTests | 自动 | 已做 |
| R-LIB-02 | 文档的文件都找不到时显示重新定位提示，不留上一篇的内容 | §1.1 | T: leaveContent | 自动 | 已做 |
| R-LIB-03 | 一个文档有多个位置时，工作区里的副本优先、再取第一个在盘上的 | §1.1 | — | 无 | 已做，待补测试 |
| R-LIB-04 | 与工作区同在一块外置盘上的文件存相对路径，整块盘换挂载点仍能打开 | §8 v4~v6 | U: RelativePathTests | 自动 | 已做 |
| R-LIB-05 | 文件内容改了（hash 变）提示重新关联，旧笔记保留 | §1.1 | M: M-009 | 手工 | 已做 |
| R-LIB-06 | 「关联为同一文档」把两个版本合成一篇，笔记全版本共用 | §8 | U: LibraryStoreSpikeTests | 自动 | 已做 |
| R-LIB-07 | 最近工作区不在了就移出列表，本窗口当场提示 | §1.1 | T: missingRecent | 自动 | 已做 |
| R-LIB-08 | 工作区内一级分组；侧栏同组内拖动排序 | §1.1、`SIDEBAR-DRAG-PLAN.md` | U: SidebarOrderTests | 自动 | 已做 |
| R-LIB-09 | 「打开工作区」只认已有的 `.unrd`，「新建」不覆盖已有工作区 | §8 | — | 无 | 已做，待补测试 |
| R-LIB-10 | 删除先归档进回收站再删，可以放回（红线 ⑪） | `AGENTS.md` 红线 ⑪ | U: TrashTests | 自动 | 已做 |
| R-LIB-11 | 导入 PDF 后能打开、出首屏页图 | §1.1 | T: import, T: smoke | 自动 | 已做 |
| R-LIB-12 | Dock 右键「最近的工作区」：App 运行时与没运行时都有内容 | §8.1 | M: M-001 | 手工 | 已做 |
| R-NOTE-01 | 写任何笔记都不改 PDF 原文（文件字节与修改时间不变） | §1.2 | T: pdfUntouched | 自动 | 已做 |
| R-NOTE-02 | 文字注解三种展开方式（点击 / 悬浮 / 始终） | §1.2 | M: M-007 | 手工 | 已做 |
| R-NOTE-03 | 高亮四种画法，铺 / 改色 / 改画法 / 删都进撤销栈 | §1.2 | T: highlightUndo | 自动 | 已做 |
| R-NOTE-04 | 书签按目录一级组归组的合并规则 | §1.9 | U: TOCMergeTests, A: TocMergeTest | 自动 | 已做 |
| R-NOTE-05 | 页上的图钉 / 书签缎带：盖上草稿纸全收起，删一条只拆它那枚 | §1.9 | T: overlayPins | 自动 | 已做 |
| R-NOTE-06 | 图片按引用计数管理，归零 30 天后删除 | §1.10 | U: ImageStoreTests | 自动 | 已做 |
| R-NOTE-07 | 图片笔记的入口：截图存图片笔记、拖图片进页面、⌘V | §1.10 | — | 无 | 已做，待补测试 |
| R-NOTE-08 | 笔记类型（内置兜底、筛选） | §1.2 | U: NoteTypeTests | 自动 | 已做 |
| R-NOTE-09 | 批注编辑取消不落库 | §1.2 | U: NoteEditorCancelTests | 自动 | 已做 |
| R-NOTE-10 | 气泡跟页缩放的比例常数 Mac 与安卓一致 | §1.2 | — | 无 | 已做，待补测试 |
| R-INK-01 | 平板写的笔迹进 Mac 会话、落库，节奏与计数对 | §1.3 | T: ink, T: inkHandoff, T: inkBatch | 自动 | 已做 |
| R-INK-02 | 笔迹按页窗口装载，整页写满不丢 | `INK-PAGING-PLAN.md` | U: InkWindowTests, T: inkFullPage | 自动 | 已做 |
| R-INK-03 | 笔迹点集二进制列，两端字节一致 | `BINARY-INK-PLAN.md` | U: InkBlobTests, S: ink-blob-vectors.txt | 自动 | 已做 |
| R-INK-04 | 自由框选移动 / 缩放，四条路径同一套规则 | `ANDROID-STANDALONE-PLAN.md` | U: InkSelectionTests, T: lasso | 自动 | 已做 |
| R-INK-05 | 笔迹撤销重做 | — | U: InkUndoTests | 自动 | 已做 |
| R-INK-06 | 擦除 | — | U: InkEditTests | 自动 | 已做 |
| R-INK-07 | 多图层；默认图层按文档（v29） | §8 v29 | U: DefaultLayerTests | 自动 | 已做 |
| R-INK-08 | 后台整理笔迹不占界面那条连接 | `PITFALLS.md` P-STORE-01 | U: InkCompactionTests, T: inkCompaction | 自动 | 已做 |
| R-INK-09 | 长按切笔：1 秒呼出环形菜单，回溯清除那一笔 | §1.7 | M: M-004 | 手工 | 已做 |
| R-INK-10 | 框选的笔迹识别成公式（Mac）：视觉接口（带这一页的文字帮着辨认）或交给 Agent；结果可改、可插成文字笔记、删不删笔迹由用户选 | `HANDWRITING-MATH-PLAN.md` §9 | U: FormulaVisionTests, U: FormulaContextTests, U: FormulaInkImageTests, U: FormulaSheetTests, T: formula, M: M-049 | 自动 | 已做 |
| R-PAD-01 | 平板线格式 Mac 与安卓字节一致 | `PROTOCOL.md` | U: WireCodecTests, S: wire-cross-test.js, S: wire.js, S: wire-vectors-swift.txt | 自动 | 已做 |
| R-PAD-02 | 平板手上那份与 Mac 每步一致 | `PROTOCOL.md §4` | T: padMirror | 自动 | 已做 |
| R-PAD-03 | 平板请求（开文档、跳页、新建画板等）落到对的窗口 | §1.3 | T: padRequests | 自动 | 已做 |
| R-PAD-04 | UDP 乱序与丢包按序号处理 | `PROTOCOL.md §6` | U: UDPReorderTests, S: udp-client-test.js, S: udp-harness.swift, S: udp-harness-stubs.swift | 自动 | 已做 |
| R-PAD-05 | 配对令牌校验 | §1.3 | U: PairingFingerprintTests | 自动 | 已做 |
| R-PAD-06 | 全部窗口共用一套平板服务 | §1.6 | — | 无 | 已做，待补测试 |
| R-PAD-07 | 平板默认跟随最后激活的窗口 | §1.6 | — | 无 | 已做，待补测试 |
| R-PAD-08 | 翻页 / 滚动双向同步（只跟随不预测，红线 ⑦） | §1.4 | U: FollowerStepTests, M: M-006 | 自动 + 手工 | 已做 |
| R-PAD-09 | 平板笔悬停时 Mac 上显示笔尖位置 | §1.4 | M: M-005 | 手工 | 已做 |
| R-PAD-10 | 平板上的习题两边一致，一次操作只推一份 | `EXERCISE-PLAN.md` | T: padExercise | 自动 | 已做 |
| R-SCR-01 | 草稿纸：笔迹只落纸、纸样与底图跨端同步 | §1.8 | U: ScratchStoreTests, U: ScratchTilesTests, T: scratchPanEmpty | 自动 | 已做 |
| R-BRD-01 | 画板读写、分页、批量写 | §1.11 | U: BoardStoreTests, U: BoardSessionTests, T: boardBatch | 自动 | 已做 |
| R-WIN-01 | 同一工作区路径全 App 只有一个 `WorkspaceManager` | §8.1 | T: registryWindows, T: workspaceOnce | 自动 | 已做 |
| R-WIN-02 | 关掉工作区当场放掉文件引用（移动硬盘能弹出） | §8.1 | M: M-008 | 手工 | 已做 |
| R-WIN-03 | 标签恢复：退出时开着的标签下次原样开回来 | §8.1 | T: tabsRestore, U: TabRestorePlanTests | 自动 | 已做 |
| R-WIN-04 | 打开工作区统一路由（双击 / 菜单 / 最近 / Dock） | §8.1 | M: M-010 | 手工 | 已做 |
| R-WIN-05 | 标签内容 `TabContent` 存取 | `NATIVE-TABS-PLAN.md` | U: TabContentTests, U: TabContentKeyTests | 自动 | 已做 |
| R-WIN-06 | 编辑菜单与单键走响应者链 | `NATIVE-TABS-PLAN.md §10` | T: editMenu, U: MainMenuTests | 自动 | 已做 |
| R-WIN-07 | 测试不抢前台，窗口压在最后面 | `SELFTEST.md` | U: AppFrontTests | 自动 | 已做 |
| R-WIN-08 | 同目录共用一个标签；没存上的正文不丢 | `TODO.md` 2026-11-21 | T: sharedTabKeepsUnsaved | 自动 | 已做 |
| R-WIN-09 | 开标签 / 换内容时窗口位置不动 | `NATIVE-TABS-PLAN.md` | T: tabsKeepFrame, T: switchContent, T: showContent | 自动 | 已做 |
| R-WIN-10 | ⌘P 快速打开的匹配与分组 | `QUICK-OPEN-PLAN.md` | U: QuickOpenMatchTests | 自动 | 已做 |
| R-WIN-10a | 快速打开的匹配规则 Mac 与安卓逐条一致（安卓「打开文档」的搜索框，§10） | `QUICK-OPEN-PLAN.md` | U: QuickOpenVectorsTests, S: quick-open-vectors.txt | 自动 | 已做 |
| R-WIN-11 | 返回 / 前进与跳转历史 | — | U: JumpHistoryTests, U: NavHistoryTests | 自动 | 已做 |
| R-WIN-12 | 侧栏按段增量更新 | `CLEANUP-PLAN.md` 第 68 项 | U: SidebarTreeTests, T: sidebarSegments | 自动 | 已做 |
| R-WIN-13 | 弹窗挂成 sheet、确认才回调 | — | U: AlertsTests | 自动 | 已做 |
| R-WIN-14 | 参考窗 | `REF-WINDOW-PLAN.md` | — | 无 | 已做，待补测试 |
| R-WIN-15 | 跳页（⌃G）、书写锁定 | §1.5 | — | 无 | 已做，待补测试 |
| R-READ-01 | 阅读进度：重开回到上次那页那处 | §8 | T: readingProgress | 自动 | 已做 |
| R-READ-02 | 缩放不跳位、零闪烁 | 红线 ① | T: wheelZoom, T: frame, T: tiles | 自动 | 已做 |
| R-READ-03 | 页图磁盘缓存 | `PDF-VIEWER-REBUILD-PLAN.md` | U: PageDiskCacheTests | 自动 | 已做 |
| R-READ-04 | 夜间模式反色 | — | U: NightInvertTests | 自动 | 已做 |
| R-READ-05 | 旋转页出图 | — | U: RotatedPageRenderTests | 自动 | 已做 |
| R-READ-06 | 文档内查找与命中闪烁 | — | T: findInDoc, T: matchPulse, U: TextSearchTests | 自动 | 已做 |
| R-READ-07 | 画板模式页边可写 | §8 v12 | U: CanvasMarginTests | 自动 | 已做 |
| R-READ-08 | 打开文档的分段计时 | — | T: openTimings | 自动 | 已做 |
| R-READ-09 | 显示页图的窗口色彩空间 = sRGB（红线 ⑤） | 红线 ⑤ | L: window-srgb | 自动 | 已做 |
| R-READ-10 | 阅读区不用 `PDFView`（红线 ①） | 红线 ① | L: pdfview | 自动 | 已做 |
| R-READ-11 | 笔记阅读背景（纸色） | `MARKDOWN-NOTES-PLAN.md §27` | U: NoteReadingBackgroundTests | 自动 | 已做 |
| R-MD-01 | Markdown 笔记原子写；存盘失败要说原因、关窗 / 退出先问 | `MARKDOWN-NOTES-PLAN.md` | U: MarkdownAtomicWriteTests, U: MarkdownSaveFailureTests | 自动 | 已做 |
| R-MD-02 | `[[…]]` 按名字解析；改名 / 挪目录联动改链接（红线 ⑨ 唯一例外） | 红线 ⑨ | U: MarkdownLinkTests, U: NoteLinkClickTests | 自动 | 已做 |
| R-MD-03 | frontmatter `aliases:` 进解析索引 | 决策 7 | U: NoteAliasIndexTests, U: NoteAliasTests | 自动 | 已做 |
| R-MD-04 | 单独一行的 `![[笔记]]` 展开显示 | `MARKDOWN-NOTES-PLAN.md` | T: mdEmbed | 自动 | 已做 |
| R-MD-05 | 知识关联只从正文里的链接认 | `KNOWLEDGE-LINKS-PLAN.md` | U: KnowledgeLinksTests | 自动 | 已做 |
| R-MD-06 | 分步演示块（```anim）解析 / 套件 / 执行 Mac 与安卓逐步一致 | `ANIM-BLOCK-PLAN.md` | U: AnimVectorsTests, U: AnimTests, S: anim-vectors.txt | 自动 | 已做 |
| R-EX-01 | 习题导入 / 作答 / 批改 | `EXERCISE-PLAN.md` | U: ExerciseTests, U: ExerciseDeckTests, T: exercise, T: mcpImport | 自动 | 已做 |
| R-EX-02 | 删 PDF 不删题，题可以不关联 PDF | `EXERCISE-PLAN.md §33` | U: DetachedExerciseMergeTests | 自动 | 已做 |
| R-EX-03 | 没交的作答存在本机，退出重开还在 | `EXERCISE-PLAN.md §35` | U: ExerciseDraftStoreTests, U: ExerciseFreeAnswerTests | 自动 | 已做 |
| R-EX-04 | 习题笔记写入即保存 | `EXERCISE-PLAN.md §12.1` | U: ExerciseNoteTests | 自动 | 已做 |
| R-EX-05 | 原题区域按框显示 | `EXERCISE-PLAN.md §30` | U: ExerciseOriginalKeyTests | 自动 | 已做 |
| R-EX-06 | 主观题作答框浮在练习页上，可拖动、改尺寸、收起 | `EXERCISE-PLAN.md §36` | U: ExerciseAnswerCardTests | 自动 | 已做 |
| R-SCH-01 | 日程：计划、事项、按天看、勾完成 | `SCHEDULE-PLAN.md` | U: ScheduleTests, U: ScheduleRowsTests, U: ScheduleDayListTests | 自动 | 已做 |
| R-SCH-02 | 安卓模式1 日程弹层：某天的事项、过期没做完、没排日期；打勾、加一件、挪日子、删除先进回收站、写做得怎样（插桩 `ScheduleSheetTest` 在 `androidTest`） | `SCHEDULE-PLAN.md` §8.1 | A: ScheduleTest, A: MdDisplayTest | 自动 | 已做 |
| R-WEB-01 | 网页课件存取、滚动位置、同步 | `WEB-DOC-PLAN.md` | U: WebDocTests, U: WebScrollTests, S: server-client-test.sh | 自动 | 已做 |
| R-TOC-01 | 自建目录与回顾点 | `TOC-REVIEW-PLAN.md` | U: TOCReviewTests | 自动 | 已做 |
| R-SRCH-01 | 全工作区搜索（PDF / 笔记 / 标注 / 习题），结果浮窗 | `SEARCH-PLAN.md` | U: SearchTests, U: SearchServiceTests, U: SearchResultsCardTests, T: search | 自动 | 已做 |
| R-MCP-01 | MCP 协议层与 HTTP 服务 | `MCP-PLAN.md` | U: MCPProtocolTests, U: MCPServerTests | 自动 | 已做 |
| R-MCP-02 | 工具 schema 与参数检查 | `MCP-PLAN.md` | U: MCPSchemaCheckTests, U: MCPArgsTests, T: mcpSchemas, T: mcpArgs, T: mcpReadSchemas | 自动 | 已做 |
| R-MCP-03 | Markdown 局部编辑 | `MCP-PLAN.md` | U: MCPMarkdownTextTests | 自动 | 已做 |
| R-MCP-04 | 改标注一批里有一条不合规就整批不改 | `MCP-PLAN.md` | T: mcpUpdateAnnotations | 自动 | 已做 |
| R-MCP-05 | 内置 Agent 的跟随开关 | `ACP-AGENT-PLAN.md` | U: MCPCatalogFollowTests | 自动 | 已做 |
| R-MCP-06 | 从本机文件 / 目录批量导入（笔记目录、长文文件、引用目录、题库文件、整套资料清单；默认不覆盖、重导不重复） | `MCP-PLAN.md §41` | U: MCPImportFilesTests, U: MarkdownLinkTests, T: mcpImports | 自动 | 已做 |
| R-AGT-01 | 对话记录显示（正文、工具调用、计划、排队） | `ACP-AGENT-PLAN.md` | U: AgentTranscriptTests, U: AgentFlatRowTests, U: AgentPlanViewTests, U: AgentQueueViewTests | 自动 | 已做 |
| R-AGT-02 | 记忆与上下文 | `ACP-AGENT-PLAN.md §12、§21` | U: AgentMemoryTests, U: AgentContextTests | 自动 | 已做 |
| R-AGT-03 | 权限卡片 | `ACP-AGENT-PLAN.md` | U: AgentPermissionCardsTests | 自动 | 已做 |
| R-SYNC-01 | 同步线格式 Mac 与安卓一致 | `PROTOCOL.md §9` | U: SyncWireRoundTripTests, S: sync-wire-vectors.txt | 自动 | 已做 |
| R-SYNC-02 | 连接服务器同步（拉、推、冲突） | `SERVER-MODE-PLAN.md` | X: SyncTests, S: server-client-test.sh | 自动 | 已做 |
| R-SYNC-03 | 删得太多先问 | `SERVER-MODE-PLAN.md §13.13` | U: SyncDeleteGuardTests | 自动 | 已做 |
| R-SYNC-04 | Mac 与安卓经服务器互通 | `SERVER-MODE-PLAN.md` | S: android-server-e2e.sh | 自动（要平板） | 已做 |
| R-SYNC-05 | 下载为本地工作区 / 变回本地 | `SERVER-MODE-PLAN.md §13.15` | U: ServerExportTests, U: ServerDetachTests | 自动 | 已做 |
| R-SYNC-06 | 服务器网页阅读器的笔迹算法与 App 逐点一致 | `WEB-READER-PLAN.md` | S: web-ink-vectors.txt, S: web-ink-vectors.swift | 自动 | 已做 |
| R-MIR-01 | 离线副本建与双向合并 | `OFFLINE-MIRROR-PLAN.md` | U: MirrorBuildTests, U: MirrorApplyTests, U: MirrorSyncTests, T: mirrorPush, T: mirrorMerge | 自动 | 已做 |
| R-MIR-02 | 行指纹两端一致 | `OFFLINE-MIRROR-PLAN.md` | U: MirrorFpTests, S: mirror-fp-vectors.txt, S: mirror-checkout-vector.json | 自动 | 已做 |
| R-BAK-01 | 备份与还原 | `BACKUP-PLAN.md` | U: BackupSnapshotTests, U: BackupRetentionTests, T: backupRestore | 自动 | 已做 |
| R-OCR-01 | OCR 缓存与水印过滤，消费方只用滤过水印的 | §8 v3、`AGENTS.md` | U: OCRStoreTests, U: OCRWatermarkTests, U: OCRParseTests, L: ocr-runs | 自动 | 已做 |
| R-OCR-02 | 本机 OCR 服务 | — | S: ocr-local-test.swift, S: ocr-stub-server.py | 自动（要服务） | 已做 |
| R-OCR-03 | 后台 OCR：标签关了照跑、右键「OCR 全部页」/「停止 OCR」、书不开着也能识别（2026-12-11 用户要） | `AGENTS.md`、`docs/agents/STRUCTURE.md`「OCR 引擎与后端」 | U: OCRJobsTests, T: sidebarSegments | 自动 | 已做 |
| R-SCAN-01 | 扫描页对齐（左右 + 角度） | `SCAN-ALIGN-PLAN.md` | U: ScanAlignTests, U: MirrorAlignTests | 自动 | 已做 |
| R-SET-01 | 设置改了界面当场跟着变 | — | T: prefsFollow, U: PrefsTests | 自动 | 已做 |
| R-SET-02 | 快捷键默认值与 §1.5 一致，同一作用域不撞键 | §1.5 | U: ShortcutDefaultsTests | 自动 | 已做 |
| R-SET-03 | 快捷键可改，基础命令固定不可改 | §1.5 | U: ShortcutReservedTests | 自动 | 已做 |
| R-SET-04 | 设置键名不写字面量 | `CLEANUP-PLAN.md` T9 | L: appstorage-literal | 自动 | 已做 |
| R-SET-05 | 启动时自动开启平板服务（设置开关） | — | — | 无 | 已做，待补测试 |
| R-DIAG-01 | 导出排查日志 | §8.1 | M: M-002 | 手工 | 已做 |
| R-DIAG-02 | 打点日志按文件开关 | §8.1 | U: DiagLogTests | 自动 | 已做 |
| R-DIAG-03 | 埋点的键都有埋点、有测试读 | — | L: probe-keys | 自动 | 已做 |
| R-DIAG-04 | 检查更新（Sparkle） | `BUILD-DETAILS.md` | M: M-003 | 手工 | 已做 |
