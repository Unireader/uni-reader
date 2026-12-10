# OFFLINE-MIRROR-PLAN.md — 工作区离线镜像（macOS + 安卓模式1）

> **一句话**：把外置盘上的工作区**整份复制**到本机内部存储，硬盘不在手上时照样读、照样写笔迹；
> 硬盘接回来时，用**三方合并**把两边的改动并到一起。
>
> 状态：**方案，未实现**。定方案日 2026-08-30。（2026-12-01 核对更正：M1~M6 已全部落地，见下「现状摘要」与 §12。）

---

## 现状摘要（2026-12-01 对照代码核对，2026-12-10 再核对一次）

**状态**：M1~M6 全部落地（Mac + 安卓模式1），文首「方案，未实现」早已过时（§12）。观感 / 手感 / 真机项仍攒在 §12.1 待用户实测，不自证。清单已登记在 `MANUAL-CHECKS.md` M-035。

**是什么**：外置盘上的工作区整份复制到本机，盘不在时照常读写；盘接回来用三方合并并回去（base = 指纹表，§3）。用户只面对「一个工作区」，用哪份由 App 决定（§9 macOS 总纲）。

**数据与契约**
- `sync_base(tbl,row_id,fp)` 只在镜像库里（§3.2）；指纹算法跨端字节一致：Swift `Packages/UniReaderKit/Sources/UniStore/MirrorFingerprint.swift`（`enum MirrorFp`，`specs` 列顺序写死，不读 `PRAGMA table_info`）↔ 安卓 `local/store/MirrorFp.kt`，向量 `spike/mirror-fp-vectors.txt`（§3.3）。
- **同步哪些表以 `MirrorFp.specs` 为准**：现有 document / variant / note / ink_layer / scratch_pad / md_doc / board_note / board_page / board_item / exercise / exercise_attempt / agent_context / agent_memory / agent_turn / schedule_plan / schedule_item / web_doc / web_kv / meta。§4 的表只列了最初那几张，后加的表一律只改 `MirrorFp.specs` 一处（§4）。`ocr_page`、`page_align`、`image` 走单独通道（§4.1、§4.2）；`location` 绝不同步（§4）。
- v18 起 `points` / `points_at` 两列不进指纹（§3.3）。
- 血缘 meta：`workspace_id`（缺失就地补写）、源库 `offline_checkouts`、镜像库 `mirror_of` / `mirror_id` / `mirror_created_at` / `mirror_source_hint` / `mirror_last_synced_at`（§5）。`meta.open_documents` 与血缘键不同步（§4）。
- 冲突：有 `updated_at` 的表按它取新；`document` 按 `last_opened_at`，只差阅读进度不算冲突；其余保留源盘；一删一改保留改；合并绝不静默删笔迹（§6）。

**代码落点**
- Store 层（`Packages/UniReaderKit/Sources/UniStore/`）：`MirrorBuilder.swift`（`VACUUM INTO` 建镜像）、`MirrorDiff.swift`（判定，`Plan.isCleanPushToMirror`）、`MirrorApply.swift`（`fillOCR` / `fillAlign` / `livingExercises`；先源盘后镜像、先删后插、绝不半份应用）、`MirrorStore.swift`、`MirrorSync.swift`（一次同步各开自己的连接，§8.2）。人话报告 `MirrorReport` 2026-12-06 起在 `UniCore/Support/`、文字走 `L()`（清理方案 P0-23）：Store 层的 `MirrorDiff.Conflict` 只给结构化结果（哪类 / 保留了哪边 / `keptStamp`），不再带中文说明。
- Mac：`Sources/App/WorkspaceManager+Mirror.swift`（`mirrorDryRunFromSource` / `autoPushToMirror`）、`Sources/App/MirrorMonitor.swift`（提示条与自动推送，一个工作区一个）、`WorkspaceRegistry`（`resolve` / `evacuate`，一个工作区身份一条最近记录）、`Packages/UniReaderKit/Sources/UniCore/Support/VolumeScope.swift`（弹盘范围按路径分量比）、面板 `Sources/Window/Sheets/MirrorSheetControllers.swift`。镜像固定放 `~/Library/Application Support/UniReader/Mirrors/`，**位置不让用户选**；建完**不进最近列表**，副本挂在源工作区那条最近记录上，源盘不在时由打开链路（`WorkspaceRegistry.resolve`）自动选用（§9 总纲；§8.1、§8.2、§13 里「选目标位置」「建完自动进最近工作区」是更早的写法，以这里为准）。入口是工作区菜单持续开关「保留离线副本」（§9）。
- 安卓：`local/mirror/`（`MirrorBuilder` / `MirrorDiff` / `MirrorApply` / `MirrorReport` / `MirrorStore` / `MirrorUi`），位置 `/storage/emulated/0/Documents/UniReader/`，全部走 `StoreQueue` 独占线程（§9）。
- 测试：`Packages/UniReaderKit/Tests/UniStoreTests/MirrorFpTests.swift`、`MirrorBuildTests`、`MirrorDiffTests`、`MirrorApplyTests`、`MirrorMultiTests`、`MirrorAutopushTests`、`MirrorAlignTests`、`ImageMirrorTests`、`VolumeScopeTests`（`UniCoreTests`）；安卓 `MirrorFpTest` / `MirrorDiffTest` / `MirrorApplyTest` / `MirrorMultiTest`。

**硬规则与坑**
- 源 → 副本自动静默，副本 → 源必须人工确认（§9）；整份 plan 干净才静默推，不许「挑一半应用」（会抹掉基线证据，§9）。
- 镜像上加书必须拷进工作区，不许外部引用（§7）；有 `mirror_of` 的不许再镜像、本机同 `workspace_id` 不许建第二份（§9、§10）。
- 弹盘：`willUnmount` 里同步关库连接（必须注册在 `NSWorkspace.shared.notificationCenter`）；替用户开的窗口要自己调到前台（§9）。
- 页面同步改动写进开着的源工作区时必须走 `WorkspaceRegistry` 拿同一个 store（§9）。
- `page_align` 写进硬盘方向要人工确认（§4.2）；`ocr_page` 不参与那条不对称（§4.1）。
- 与服务器同步的关系：服务器模式复用这里的 `MirrorFp.specs` / `MirrorDiff.compute` / `MirrorApply.write`，改判定规则两边都受影响（`SERVER-MODE-PLAN.md §4`）；离线副本与服务器工作区互斥（上传前要先同步完并删掉副本）。

**已作废 / 已改**：§11「实时/自动同步」仍是不做（服务器工作区放开了这条，见 `SERVER-MODE-PLAN.md §0`）；§1 的「单写者」论述只对本地工作区成立。

### 核对发现（待用户确认）

- 文首状态「方案，未实现」与 §12 已落地不符（已在状态行后加更正）。
- §3.2 的 `sync_base` 注释里 tbl 只列了五张表，实际是 `MirrorFp.specs` 的全部表；已在摘要里写明。
- §3.3 / §4 里说的 `MirrorFp.specs` 在 `MirrorFingerprint.swift`（没有 `MirrorFp.swift` 这个文件名；2026-12 起在 `Packages/UniReaderKit/Sources/UniStore/`）。
- 安卓 `MirrorFp.kt` 的 `specs` 与 Mac 同一批表（含 md_doc / board_* / exercise* / agent_* / schedule_* / web_*，注释写明「与 Mac 同序」），表级一致；列级逐项比对由 `MirrorFpTest` 与向量文件负责，本次没有重跑。

---

## 1. 先把 framing 立对：镜像不是"多端同步"，也不违反单写者红线

现有红线是「同一时间只能有一端打开同一个工作区」。镜像**不触碰这条**——因为：

> **镜像是一个独立的工作区**（自己的路径、自己的 `WorkspaceManager`/`LibraryStore` 实例），
> 只是额外带了两样东西：① 一条「我从谁那来」的血缘；② 一个**离线的、用户显式触发的**合并工具。

任何时刻仍然只有一端在写某一个库文件。没有租约、没有心跳、没有实时通道、没有后台自动写。
「同步」是一个**用户按下去才会发生的批处理动作**，跟 git 的 `merge` 同性质，不是 Dropbox 那种常驻守护。

这个 framing 决定了后面所有取舍：**不引入分布式一致性，只引入一次性的三方 diff。**

---

## 2. 分档交付

| 档 | 能力 | 工程量 | 评价 |
|---|---|---|---|
| **L0 只读镜像** | 复制一份到本地，打开即禁写 | 小（两端各 1~2 天） | **单独交付价值很低**——UniReader 的价值在笔迹，只能读的镜像约等于一个 PDF 阅读器 |
| **L1 可写镜像 + 回灌** | 镜像上正常写笔迹/加书；接回硬盘后把改动并回去 | **主体工程** | ✅ **这才是用户真正要的那档** |
| **L2 双向合并** | 硬盘那边的新改动也拉进镜像 | L1 的**对称扩展**，增量很小 | ✅ 顺手做掉，否则用户马上会问「那反过来呢」 |
| **L3 实时/自动同步** | 插上就自动合并、多端并发写 | 大 | ❌ **明确不做**（见 §11） |

**已定（2026-08-30 用户拍板）：一次做到 L2（双向）。** L0 不单独发版，它只是 L1 的一个开关（「这本没带 PDF」「镜像角标」这些 UI 在 L1 里全要复用）。

---

## 3. 核心机制：base 指纹 + 三方合并

### 3.1 为什么必须要三方

只有两方（镜像 vs 源盘）比不出**删除**：某条笔迹「源盘有、镜像没有」，到底是
"我在镜像上擦掉了它" 还是 "你在源盘上新写的"？——两方比对无解，硬删除又没留墓碑。

引入第三方 **base = 建镜像那一刻的样子**，一切就确定了：

| base | mine（镜像） | theirs（源盘） | 判定 |
|---|---|---|---|
| 无 | 有 | 无 | 镜像新增 → 写进源盘 |
| 无 | 无 | 有 | 源盘新增 → 拉进镜像 |
| 有 | 无 | 有（未变） | 镜像删除 → 源盘也删 |
| 有 | 有（未变） | 无 | 源盘删除 → 镜像也删 |
| 有 | 变了 | 未变 | 镜像修改 → 写进源盘 |
| 有 | 未变 | 变了 | 源盘修改 → 拉进镜像 |
| 有 | 变了 | 变了（且不同） | **冲突** → §6 |
| 有 | 无 | 变了 | **删除 vs 修改冲突** → 保留修改（不丢数据） |

### 3.2 base 存什么：**指纹表，不是整库副本**

镜像库里新建一张表（**只在镜像里存在，源库永远不认识它**）：

```sql
CREATE TABLE sync_base (
  tbl     TEXT NOT NULL,      -- 'note' / 'document' / 'ink_layer' / 'scratch_pad' / 'variant'
  row_id  TEXT NOT NULL,      -- 主键
  fp      TEXT NOT NULL,      -- 该行内容指纹（见 3.3）
  PRIMARY KEY (tbl, row_id)
) WITHOUT ROWID;
```

三种备选方案的对比（**这是本方案最关键的一次取舍**）：

| 方案 | 写路径改动 | 运行时开销 | 空间 | 抗错性 | 结论 |
|---|---|---|---|---|---|
| **oplog（触发器记每次写）** | 零（用 SQL 触发器） | 每次写多一条 INSERT | 中 | **差**：任何一次绕过触发器的写就永久错位，且触发器 DDL 要跨端逐字一致 | ❌ |
| **base = 整库副本** | 零 | 零 | **库翻倍**（note 是大表） | 好 | ⭕ 备选 |
| **base = 指纹表** | 零 | 零 | **~1/40**（5 万笔 ≈ 2.5MB） | 好 | ✅ **选它** |

指纹表还有一个 oplog 给不了的性质：**它不依赖"从建镜像起每一次写都被记上"这个连续性假设**——
任何时候都能重新算 diff，中途崩溃/断电/被别的版本的 app 写过，都不影响正确性。

### 3.3 指纹算法（**跨端契约，Mac ↔ 安卓必须字节一致**）

按表的**列声明顺序**把每列编码后拼接，列间以 `0x1F` 分隔，整串 SHA-256，取**前 16 个 hex 字符**：

| 列类型 | 编码 |
|---|---|
| NULL | 单字节 `0x00` |
| INTEGER | 十进制 ASCII（含负号） |
| REAL | **IEEE754 双精度 8 字节小端原始字节**（**不走十进制文本**——`%.17g` 的两端实现不保证一致，这是必踩的坑） |
| TEXT | UTF-8 原文 |
| BLOB | 原字节 |

配套：`Packages/UniReaderKit/Tests/UniStoreTests/MirrorFpTests.swift` + 安卓 `MirrorFpTest`，**共用一组跨端向量**（同 `wire-cross-test` 的既有纪律）。

**v18 的 `note.points` / `points_at`、`board_item.points` / `points_at` 刻意不进指纹**（`BINARY-INK-PLAN.md §6`）：
点集的任何实质变化都伴随 `updated_at` 变化，指纹照样看得到。开库时的整理会把 payload 里的 JSON 点摘成 `[]`（指纹会变），
但两边各自整理完字节相同，合并里是「两边改成同一个值」。合并按两边库的列取交集写，新列自动带过去。

---

## 4. 哪些表同步、哪些是设备本地事实

**这张表是整个设计的另一半核心。搞错一格就会出现「同步完把书全变成路径失效」这种事故。**

| 表 / 列 | 同步 | 理由 |
|---|---|---|
| `note`（kind 0 文字 / 1 AI / 2 笔迹 / 3 高亮 / 4 草稿纸笔迹） | ✅ **必须** | 用户全部产出都在这张表 |
| `ink_layer` | ✅ | 笔迹图层注册表，不带过去笔迹就没了归属 |
| `scratch_pad` | ✅ | 草稿纸 |
| `document`：`title` / `group_name` / `canvas_mode` / `sort_order` | ✅ | 用户显式改的属性 |
| `document`：`read_page` / `read_frac` / `read_zoom` / `read_hfrac` | ✅ **LWW** | "接着上次读"是用户预期；镜像场景下两端不会并行读（硬盘不在手上），冲突罕见 |
| `document`：`last_opened_at` | ✅ 取较大值 | **刻意不进指纹**（§3.3）：进了的话「在镜像上翻开过」就会把整行标记成「改过」，干跑预览里满屏都是无意义的条目。合并时无条件取 max 即可 |
| `variant` | ✅ | 加书才会新增；`content_hash` 唯一，天然去重 |
| **`location`** | ❌ **绝不同步** | **「文件在哪」是设备本地事实**。镜像把外部文件内化成 `PDFs/xxx.pdf`，这条路径在源盘上毫无意义；反过来源盘的绝对路径在平板上必然失效。同步它 = 制造大批假的"路径失效" |
| `ocr_page` | ✅ 双向 `INSERT OR IGNORE` | 按 `content_hash` 缓存、纯 additive、两端算出的内容等价 → **不需要 base**，直接互补即可 |
| `page_align`（v14） | ✅ 双向，**按 `updated_at` 整行取新** | 扫描页对齐的参数 + 开关，按 `content_hash`（`SCAN-ALIGN-PLAN.md §5`）。不进 base、删除不传播；但它是**用户设置**且决定页面坐标，所以写入硬盘方向与普通改动一样**要人工确认**（见 §4.2） |
| `exercise` / `exercise_attempt`（v20 习题，2026-10-11 起） | ✅ | 题目按 `updated_at` 取新（收藏 / 错题本 / 章节都改它）；作答一次一行、两边各做的并起来，没有修改时间 → 冲突保留源盘。题已删、另一边还做了它 → 那几次作答跳过并计数（`MirrorApply.livingExercises`，同画板）。`EXERCISE-PLAN.md §10.3` |
| `meta.note_types` | ✅ LWW | 工作区级配置 |
| `meta.workspace_name` | ✅ LWW | 小事 |
| `meta.note_sources` | ✅ 两端都改按目录合并路径（2026-10-29 起） | 引用的笔记目录，每个目录几条路径、每台电脑用本机存在的那条（`MARKDOWN-NOTES-PLAN.md §10`） |
| `meta.open_documents` | ❌ | 「本机开着哪几篇」，设备本地 |
| `meta.schema_version` / `created_at` | ❌ | 库自身属性 |
| `meta.workspace_id` / `mirror_*` / `offline_checkouts` | ❌ | 血缘元数据，见 §5 |
| `sync_base` | ❌ | 镜像私有 |

### 4.1 `ocr_page` 那条另开一条通道（2026-09-04 补实现）

这一行**写在方案里两个多星期、代码里一行都没有**（`MirrorFp.specs` 里没它，`MirrorDiff`/
`MirrorApply` 自然也看不见它），直到用户报「OCR 的结果没能在 mirror 同步」。表现是：建镜像那一刻
的识别结果靠 `VACUUM INTO` 整库复制带过去了，**之后两边各自跑的永远互不相见** —— 离线在副本上
识别完一整本，接回硬盘同步，一页都不回去，Mac 上再打开还得重跑（再花一次 API 的钱）。
连带「这本书开着 OCR」也跟着不对：那个开关不落库，是 `reloadOCRState()` 数
`ocrPageCount(contentHash:provider:) > 0` 推出来的。

它**不能塞进 `MirrorFp.specs`**：那套机制从头到尾假设「单列 TEXT 主键」（`spec.key` 要用于
`DELETE WHERE key=?`、`ON CONFLICT(key)`、`sync_base.row_id`），而 `ocr_page` 是三列复合主键
`(content_hash,page,provider)`、也没有 `document_id`。所以照方案原话另开一条通道：

- **只带键不带 payload 进 `Plan`**（`Plan.ocrToSource` / `ocrToMirror`）。干跑要在"一个字都不写"
  的前提下跑完，而整库 OCR JSON 是几百 MB 级的，读进内存只为数个数就是把预览做成卡顿源。
- **写在事务外**（`MirrorApply.fillOCR`，紧挨着文件补齐）。additive 且幂等，跑一半再来一次结果
  一样；也不该让几千页缓存撑大那个"会大批量改用户数据"的事务 —— 这批数据丢了最多是下次重跑一遍
  OCR，跟丢笔迹不是一个量级。
- **删除不传播**：一边清了缓存，下一轮会被另一边补回来。刻意如此 —— 删它的语义是"腾空间/想重跑"，
  不是"这份内容作废了"。
- **不参与「副本→源必须人工确认」那条不对称**（§13）：`isCleanPushToMirror` 不看它，
  `pendingToSource` 也不计它。理由是 §3.2 那条「只应用一半就重算基线会抹掉证据」的危险对它
  根本不成立 —— 它不进 `sync_base`，每轮都是按两侧当前的键集合现算的；而 `INSERT OR IGNORE`
  既不覆盖也不删除任何东西。挡住它的唯一效果就是让人白花一次 API 的钱。
- 干跑报告单列一条「补齐文字识别结果：写入硬盘 N 页、拉回本机 M 页」，明细按书展开 ——
  `ocr_page` 只认 `content_hash`，书名要经 `variant.content_hash → document_id → title`
  绕一圈（`MirrorStore.ocrTitles`）。

用例：Mac `Packages/UniReaderKit/Tests/UniStoreTests/MirrorApplyTests.swift` ⑦ 段 + `Packages/UniReaderKit/Tests/UniStoreTests/MirrorAutopushTests.swift` ②.5 段；
安卓 `MirrorDiffTest.ocrCacheIsAdditiveBothWays`（JVM）+ `MirrorApplyTest`（插桩）。

⚠️ **OCR 的「引擎选择」与 API key 仍然是设备本地事实，不进工作区**：引擎在 UserDefaults、
key 在 Keychain（密钥不进共享文件夹）。换台机器打开同一个工作区要自己填一次 key。

### 4.2 `page_align` 那条通道（2026-09-17，扫描页对齐）

同样不进 `MirrorFp.specs`（主键是 `content_hash`、没有 `document_id`），另开一条，与 OCR 那条的差别只在规则：

- **按 `updated_at` 整行取新**（开 / 关开关都会刷新它），一侧没有就补过去；删除不传播（本表没有删除操作）。
  两侧时间戳字符串相等才算一致，所以搬运是**逐字**搬（`LibraryStore.copyPageAlign`），不经 `Date` 往返。
- 事务外、幂等（`MirrorApply.fillAlign`）。
- **写入硬盘那个方向要人工确认**：计入 `pendingToSource`、挡 `isCleanPushToMirror`。理由：它不是派生缓存，
  而是决定「页面坐标是哪一种」的用户设置，静默改掉源盘上的它 = 源盘那边的批注整体错位。拉回本机方向照常可以自动。
- 查 `page_align` 前先看表在不在（`MirrorStore.alignStamps`）：安卓建的库、没被新版 Mac 打开过的老库都没有这张表。
- 干跑报告单列「扫描页对齐设置：写入硬盘 N 本、拉回本机 M 本」，明细是书名。

用例：Mac `Packages/UniReaderKit/Tests/UniStoreTests/MirrorAlignTests.swift`；安卓端同名规则的测试见 `android/AGENTS.md`。

---

## 5. 身份与血缘

### 5.1 工作区需要一个稳定 id（**当前没有，要补**）

现在 `meta` 只有 `workspace_name`（会被改名）。新增：

- `meta.workspace_id` = UUID，**缺失时首次需要用到就地补写**（不改 schema 版本，只是 meta 多一行；
  安卓 `SELECT *` 忽略未知 key，零兼容成本）。
- 用途：镜像认得出「我的源是谁」，插上任意一块盘时能自动匹配，而不是靠路径（路径必变）或名字（会重名）。

### 5.2 源库记「借出了几份」

```
meta.offline_checkouts = [
  { mirror_id, device_id, device_name, taken_at, note_count_at_checkout }, ...
]
```

- 建镜像时追加一条（**这是对源库的一次写**——所以建镜像要求源盘可写，本来就是）。
- 同步成功后**不删**这条，只更新 `last_synced_at`（镜像是长期存在的，不是一次性 checkout）。
- 用户在镜像那端「放弃镜像」或在源盘端「清除记录」才移除。
- **它不是锁**：Mac/安卓打开一个有 checkout 记录的工作区时，只在书库顶栏显示一行
  「有 2 份离线镜像（小米Pad 6 · 8月30日）」，**不阻塞任何操作**。

### 5.3 镜像库记「我从谁那来」

```
meta.mirror_of        = <源 workspace_id>
meta.mirror_id        = <本镜像 UUID>
meta.mirror_created_at
meta.mirror_source_hint = "卷标 + 上次见到的路径"   -- 只为提示用户"把那块盘插上"，不作为判据
meta.mirror_last_synced_at
```

判据永远是 `workspace_id`，`source_hint` 只用来给一句人话提示。

---

## 6. 冲突规则

同一行两端相对 base 都改了：

| 情形 | 规则 |
|---|---|
| 有 `updated_at` 的表（`note` / `scratch_pad`） | **LWW，`updated_at` 新的赢** |
| `document` | **LWW，按 `last_opened_at`**（2026-09-01 实测后改，见下） |
| 其余无时间戳的表（`ink_layer` / `variant` / `meta`） | **保留源盘（theirs）**，并报告 |
| **一端删、一端改** | **保留"改"**（不丢用户数据优先），报告 |
| 一端删、一端未动 | 照删 |

**红线：合并绝不静默删除笔迹。** 每一次删除都必须能追溯到"对方 base 里有、现在没有"这个显式证据；
拿不准的一律保留 + 进报告。

### 6.1 `document` 的两条特例（2026-09-01 用户实测后加）

用户在一份**几乎没动过**的副本上点同步，收到「冲突 1 条：**的**一条文档信息：两端都改过，
这张表没有时间戳可比 —— 保留了硬盘上那份」。两个真 bug：

- **进度被静默丢弃**。`document` 表里有 `read_page`/`read_frac`/`read_zoom`/`read_hfrac`，
  两端各翻过同一本书这几列就都会变 → 判成「两端都改」；而这张表**没有 `updated_at`**，
  原先 `lww = nil` ⇒ 一律保留硬盘那份 ⇒ **你在离线副本上读到哪儿，同步一次就没了**
  ——与 §13「阅读进度跨镜像同步」直接矛盾。
  改用 **`last_opened_at` 当 LWW 依据**：它 NOT NULL 一定有值，语义也正好
  ——**谁最后打开过这本书，谁那份进度就是更近的那次阅读的结果**。
- **只差进度不该报成冲突**。两端各读过同一本书是**正常使用**，不是要用户裁决的事。
  现在先比「除进度列之外的指纹」：一致 ⇒ 照常按 `last_opened_at` 选一边写，但**不进 `conflicts`**，
  只在报告里出一句「N 篇文档两端都读过，阅读进度取最近读的那次」。
- **同一件事不许数两遍**。上一条改完，用户又收到「写入硬盘：修改文档信息 1」+「另有 1 篇文档
  两端都读过…」——**同一本书的同一件事**，一次以表名的面目、一次以人话的面目。于是：
  只差进度的改动**不进明细也不进 headline 计数**（那句人话已经把它说完整了），
  headline 相应给出「只更新阅读进度」；「另有」只在前面真的还有别的时候才加。
  ⚠️ 这只是**不报**，`plan.changes` 一条不少 —— M5 照常要把它写下去。
- **表名不许漏到界面上**。`document` 的类别名从「文档信息」改成「**书的信息**」
  （用户直接问「修改文档信息是什么意思？」）。这张表存的就是书名、分组、排序这些。

**冲突报告**必须是人话，不是行 id：
> 《高等数学》第 87 页的一条笔迹：两端都改过，保留了平板上较新的那份（8月30日 14:22）

同一轮还修了报告的两处措辞 bug（都出现在那张截图里）：
- `document` 表**自己那一行没有 `document_id` 列** → `Change.docId` 是 nil → 被归进
  「工作区级设置」。那一行的主键本身就是文档 id，按它归组即可（`MirrorReport.bookId`）。
- 查不到书名/页码时会拼出「**的**一条文档信息：…」这种断头句。没有定位信息就直接说是哪张表的事。

---

## 7. PDF 文件：库全量、文件选择性

**关键简化：`library.sqlite` 始终整份镜像，PDF 才按需拷。**

平板内部存储装不下一块几十 GB 的硬盘，但库本身只有几十 MB。于是：

- 镜像里**所有书都看得见、所有笔记都在**，只是部分书没带 PDF；
- 打开没带 PDF 的书 → 一句「这本没有离线，插回硬盘再看」+「现在拷过来」（源盘在场时可用）；
- 建镜像时按书勾选，或按分组（`document.group_name`）整组勾。

**外部文件的内化**：源工作区里 `in_workspace=0` 的书（`is_relative=1` 的同卷文件、或 Mac 绝对路径），
镜像时**能解析到就拷进镜像的 `PDFs/`**，并在**镜像库**里加一条 `in_workspace=1` 的 location。
因为 §4 定了 location 不参与同步，这条本地事实不会污染源库。

### 🔴 镜像上加书**必须拷进工作区**（2026-08-30 用户拍板）

在镜像里加书时，PDF **一律拷进镜像的 `PDFs/`**（`in_workspace=1`），**不允许外部引用**。
理由：外部引用的路径在源盘那端毫无意义，回灌时要么丢文件、要么得凭空发明一套"把平板上某个
外部路径的文件搬过去"的语义。强制内化之后，回灌的文件搬运退化成**一条规则**：

> 镜像里 `in_workspace=1` 的 location，其 `content_hash` 在源盘没有对应文件 → 拷进源盘 `PDFs/` + 建 location。

**这一步不走 diff**，是一遍幂等的"补齐"，可重入、拷一半再来一次也对。

两端落地：
- **安卓模式1 已经天然满足**——`local/PdfImport.kt` 本来就是「探页数 → SHA-256 → 拷进 `PDFs/` → 入库」，
  无需改动。
- **Mac 要加约束**：当前工作区是镜像（`meta.mirror_of` 非空）时，导入走「拷进工作区」这一条路，
  不给"仅引用外部文件"的选项。

---

## 8. 流程

### 8.1 建镜像（源盘在场）

1. 选内容（哪些书带 PDF）+ 选目标位置；**先 `StatFs`/`volumeAvailableCapacity` 算够不够**。
   （现状：Mac 上位置不让选，见 §8.2「镜像位置」；建镜像面板只把算好的落点摆出来，`MakeMirrorController`。）
2. 源库 `PRAGMA wal_checkpoint(TRUNCATE)`。
3. **`VACUUM INTO '<镜像>/UniReader/library.sqlite'`** —— 一句 SQL 拿到一致快照，顺带压缩，
   不需要停写、不需要 `sqlite3_backup_*`、不怕 `-wal` 落下（Mac 的 libsqlite3 与安卓 API 30+ 都自带 SQLite 3.27+）。
   **比 `cp` 三个文件（`.sqlite`/`-wal`/`-shm`）可靠得多**——安卓端已经踩过"只拷 .sqlite 丢 WAL"的坑。
4. 拷勾选的 PDF 到镜像 `PDFs/`（临时名 + 原子 rename，中途拔盘不留半个文件）。
5. 在镜像库算一遍 `sync_base` 指纹（§3.3）。
6. 写镜像 `meta.mirror_*`；写源库 `meta.offline_checkouts`。

### 8.2 用镜像

和普通工作区完全一样。唯一差别在 UI：书库顶栏一枚**离线镜像角标** + 「源：XXX（未连接）」+
「同步」按钮（源盘不在场时置灰）。没带 PDF 的书在列表里灰一档。

### 8.3 同步（源盘接回来）

1. **先备份源库**：`VACUUM INTO <源>/UniReader/backup/library-<ts>.sqlite`，保留最近 3 份。廉价保险，必做。
2. `ATTACH` 三库（源=main / 镜像 / 指纹表在镜像里），按 §4 白名单逐表跑 §3.1 的判定表。
3. **干跑预览**（必做，不给"直接执行"的入口）：
   > 写入硬盘：新增笔迹 132、删除 8、修改 3、新增文档 1（《XXX》，需拷 42MB）
   > 拉回本机：新增笔迹 0、新增文档 2（PDF 共 1.2GB，可稍后再拷）
   > 冲突 1 条 → 展开看
4. 用户确认 → **每一侧一个事务**内应用行操作；文件搬运在事务外、幂等、可重入。
   实现时定下的三条（`MirrorApply`）：
   - **先源盘后镜像**。源盘在可移动介质上、中途被拔的概率更高，让它先落地、失败也只是回滚到原样。
   - **半途而废不需要补偿逻辑**。跨库事务不存在，所以"源盘写了、镜像没写"是可能的；但下一次
     跑 diff 时那些已经落到源盘的行会变成「两端相对基线都改成了同一个样子」→ 判为无操作，
     没落的照常算出来。**基线只在两侧都成功后才重算**，这个性质就成立。
   - **一侧内先删后插**（撞 `variant.content_hash` 的 UNIQUE），插入按表依赖序（document 在前）。
     父文档已不在的子行**丢掉并计数**，不让外键把整次同步炸掉——宁可丢一行并报出来，
     也不要让用户面对一个「点了没反应、也不知道为什么」的同步。
5. 重算 `sync_base`（此刻两端在白名单表上已一致）；更新 `meta.mirror_last_synced_at` 与源库 checkout 条目。

### 8.4 多镜像天然可用（2026-08-31 已实测）

平板一份、笔记本一份 —— 每份镜像有自己的 base，**互不知道对方存在**。
A 同步完源盘变了，B 再同步时会把 A 的改动当作 "theirs 侧新增/删除" 正确拉进来。
删除也能正确二次传播（A 删 → 源盘删 → B 的 base 有、theirs 没有 → B 也删）。**UUID 不重用，不存在 ABA 问题。**

这一段原本只是推演，M6 把它逐条验了（`Packages/UniReaderKit/Tests/UniStoreTests/MirrorMultiTests.swift`）。结论：机制成立，
但**推演漏了一个会让整次同步失败的情况** ——

> 同一份 PDF 在两份镜像上**各自入过库**（内容 hash 相同、`variant.id` 不同），推到对面就是
> `UNIQUE constraint failed: variant.content_hash` → 整个事务回滚 → 整次同步失败。

修法与「外键孤儿」同一条原则：**跳过并计数**，结果里明说跳过了几个版本、该怎么办。

**已知取舍**：被跳过的那条**不会自动收敛**，下次干跑还会算成待写。这是刻意的 ——
「这两本是不是同一本书」是用户的语义判断，书库里有现成的「关联为同一文档」，
同步这一步不该替他决定。用例里专门断言「它仍然待写」，把这个取舍钉死。

---

## 9. 两端落地要点

### macOS

- 🔴 **交互总纲（2026-09-01 用户拍板）：用户永远只面对「一个工作区」，用哪一份副本是 App 的事。**
  否决掉的做法是「建完副本 → 进最近列表 → 用户自己在源和副本两条里挑」——那就是
  **一个复制备份**，既然如此不如手动拷。分界线在于：副本要**自动维护**。
  - 「最近工作区」列的是**工作区身份**（`RecentWorkspace` = `workspace_id` + 源盘路径 + 本机副本路径），
    不是副本路径。点一条 → `WorkspaceRegistry.resolve` 当场定：源盘在开源盘，不在开本机副本。
  - 副本**从不单独出现**在最近列表 / Dock 菜单 / 文件→最近打开里（系统那份「最近使用的文稿」
    也只喂源盘路径——它点开走 `application(_:open:)`，不经我们的解析）。
  - 冷启动同理：上次那个工作区的盘没插，有副本就开副本，而不是把人扔回内置默认工作区。
  - 老数据迁移：`recentWorkspaces`（`[String]`）→ `recentWorkspacesV2`（JSON），
    老列表里并排的副本条目**并入**它源工作区那一条。盘没插读不出 `workspace_id` 时先拿路径顶着当 id。
- 入口是**持续开关「保留离线副本」**，不是一次性动作「制作离线镜像…」：
  勾上 = 这个工作区我要能离线用；取消 = 连副本一起删（确认一次，并说清未同步的改动会一起没，
  且顺手抹掉源库那条借出记录——副本都没了还挂着「借出 1 份」就是假话）。
- 🔴 **方向不对称：源 → 副本自动静默，副本 → 源必须人工确认**（2026-09-01 用户拍板）。
  用户要的完整流程，一次说清：
  > 拔盘 → 用副本、改副本 → 插回来 → **副本→源盘合一次（要确认）** → 从此两边一致
  > → 之后在源盘上改 → 每次都是「纯粹推给副本、零冲突」→ **静默推过去** → 再拔盘 → 又是副本。

  「能编辑源盘的时候，它和副本本来就已经是同步的」——所以稳态下 source→mirror 永远是
  单方向、无冲突的，静默推送没有任何需要用户判断的东西。
  - 门槛 `MirrorDiff.Plan.isCleanPushToMirror` = **整份 plan 都是「推给副本」且零冲突**。
    副本上只要有任何自己的改动、或有任何冲突，一律停手走人工——那正是「第 2 步还没做」，
    此时本来就不该静默动手。两者是同一件事的两面。
  - 🔴 **门槛为什么不能放宽成「把推给副本的那半挑出来应用」**：`MirrorApply` 收尾要
    `rebuildSyncBase()`，而基线是按**副本当前状态**重算的。只应用一半就重算 = 把没应用那半的
    证据抹掉 —— 副本上那条等着推回源盘的行会在下一轮被判成「源盘删了它」，然后**静默从副本删掉**。
    `Packages/UniReaderKit/Tests/UniStoreTests/MirrorAutopushTests.swift` ④ 段把这条演出来了。
  - ⚠️ 而且那一轮**看起来完全像一次干净的推送**（全是 `.mirror` 侧、零冲突），
    门槛认不出基线已被搞坏。所以真正的保护是「**绝不半份应用**」，门槛只是不让我们走进那个状态。
  - 触发时机：源盘工作区打开时 / 加书删书时（`documents.count` 变） / app 切走时
    （笔迹改动不动 `documents.count`，而「切走」正是接下来最可能去拔盘的时刻） / 同步面板关闭后。
- **自动收口**（副本插回来这件事不能靠用户自己记）：侧栏顶部一条提示，**只提示不打断**
  （用户拍板：正在写笔迹时被强行换库换窗口是最糟的体验，中途切换还要处理没落盘的那一笔）。
  - 在副本里、源盘插上了 → 「源盘已连接 · 同步并切回」，同步成功后切到源盘那扇窗。
  - 在源盘上、副本里有没同步回来的改动 → 「离线期间有 N 处改动 · 同步回来」。
  - 后者要从**源盘这一侧**发起合并：`mirrorDryRunFromSource` / `mirrorApplyFromSource`
    与镜像侧那两个是**同一件事、角色对调**（`base`/`mine` 永远取副本那侧），
    所以 `MirrorDiff`/`MirrorApply`/同步面板都只有一份，没有第二套合并逻辑。
- 镜像窗口的侧栏菜单仍留「同步到源盘…」（手动入口，与提示条互不排斥）。
- 🔴 **弹盘不能把 app 卡死**（2026-09-01 用户要求）。接 `NSWorkspace` 的卷通知
  （**必须注册在 `NSWorkspace.shared.notificationCenter`**，AppKit 头文件原话：注册到别的
  通知中心是**静默收不到**）：
  - `willUnmountNotification`（用户按了弹出、真正卸载**之前**）——唯一能让弹盘成功的窗口期：
    在这一下里 `WorkspaceRegistry.evacuate` **同步**关掉库连接，Finder 才不会报「磁盘正在使用中」
    （`WorkspaceManager.teardown()` 那条注释里用户 2026-08-05 报过的「必须退出整个 app 才能弹」）。
  - `didUnmountNotification`——**硬拔**只走这条，不是冗余而是另一半场景；`evacuate` 幂等。
  - `didMountNotification`——源盘插回来，发 `.volumeDidMount`，副本窗口的侧栏当场重算提示条
    （不用等用户切窗口才发现「原来能同步了」）。
    - 🔴 **提示分两段出**（用户 2026-09-01 实测「插上去半天没反应，过好一会才显示」）：
      找盘只要几毫秒，**先把「源盘已连接」说出去**；「有多少要同步」要跑完整三方 diff
      （两个库整个快照 + 逐行指纹，盘还在 USB 上，几十秒都可能），算完再把那行小字换掉。
      把第一句压到算完才说，用户面对的就是一段没有任何反馈的空白。
    - 🔴 **重算在跑时来的请求要记待办，不能丢**：插盘通知正好撞上上一轮时直接 return，
      等于「插了盘再也不提示」。
    - 算完若两边一致，提示**不消失**而是变成「两边一致 · 点一下切回源盘」——
      盘回来了、用户多半就是想回去用源盘，这不是噪音。
  - **「同步并切回」要真的切回**：同步成功后开源盘那扇窗，并**把副本这扇关掉**
    （只开不关会在屏幕上留一扇已经没意义的旧窗）。次序同样是先开后关。
  - 🔴 **替用户开的窗口必须自己调到前台**（2026-09-01 用户实测：老窗关了、新窗开了，
    但躲在其他窗口后面）。`activateWindow` 顶不了这个班——它要求窗口此刻已登记，
    而 `openWindow` 是异步的、那会儿窗口还没建出来。改成 `requestActivation` 记一笔待激活，
    窗口登记时兑现（两处登记 `noteWindow`/`noteWindowObject` 谁先谁后没保证，两边都试）。
    还必须 `NSApp.activate`：**弹出是在 Finder 里点的，此刻前台是 Finder 不是我们。**
  - 处置：**有离线副本就切过去，没有就把那扇窗关掉**。因为
    「工作区归属定下来后就不再变」（`RootView`），所以「切过去」＝ 开副本的窗口 + 关旧窗；
    **次序是先开后关**——副本走 `deliverWorkspace` → 通知 → key 窗口的 `ContentView` 路由，
    屏幕上一个 `ContentView` 都没有时请求会被静默丢弃（2026-07-29 的老账）。
  - 「哪些工作区在这块盘上」走 `VolumeScope.contains`：**按路径分量比，不是字符串前缀**
    ——裸 `hasPrefix` 会让弹「/Volumes/备份」把「/Volumes/备份2」上的窗口也关掉，
    而且现场不留线索（模块测试 `VolumeScopeTests`（原 `spike/volume-scope-test.swift`） 13 条，换成裸 hasPrefix 当场红 3 条）。
  - ⚠️ **PDF 的文件句柄挂在窗口的视图状态上**，随窗口关闭走既有结清链路，不是同步的。
    所以首次弹出仍可能被 PDF 占住；库连接是同步放的，第二次点弹出必成。真要一次成，
    得把 PDFDocument 的释放也做成同步动作——**未做，待真机确认有没有必要**。
- 镜像与源是**两个不同路径 = 两个 `WorkspaceManager` 实例**，天然可同时开着。
  同步时两边都由 `MirrorSync` **各开自己的连接**、做完关掉（2026-12-05 清理方案 P0-2 起；原先是「源若正开着就借它那条连接」，
  结果合并在后台线程上占着界面那条连接）。「同一路径同一实例」守的是内存快照只有一份（`REQUIREMENTS.md §8.1` 的更正），
  合并不带快照，合并完由 `WorkspaceManager.afterMirrorMerge` 把写进各边库里的行交给 `applyRemoteRows`（同服务器同步拉到行之后那一套）：列表重读、开着的文档 / 画板按库重读（P0-44）。
  提示条与源 → 副本的自动推送在工作区一级的 `MirrorMonitor`（一个工作区一个，不论开着几个标签；原先每个侧栏各跑一份）。
- 镜像位置（**2026-09-01 用户拍板：不让用户选，App 自己处理**）：固定
  `~/Library/Application Support/UniReader/Mirrors/<工作区名>.unrd`，与安卓同一条思路。
  原先的 `NSSavePanel` 已删——「放哪」没有「用户比我们更懂」的答案，反倒全是坑：挑回源盘上就等于没离线；
  挑到 `~/Documents`／桌面，开着 iCloud「桌面与文稿」时几 GB 的镜像会被整份上传，
  而且随时可能被清成 dataless 占位文件，**SQLite 和 PDF 当场打不开**——偏偏这份镜像正是
  「硬盘不在手上时唯一能读的那份」。应用支持目录不参与任何同步，也与 `defaultFolder()` 同一处根。
  代价是它藏在 `~/Library` 下，补偿两条：建完**自动进「最近工作区」**（侧栏一键切过去，
  用户不必知道路径）、面板给「在 Finder 中显示」。
  现状（以代码为准，2026-09-01 交互总纲之后就是这样，见 §9）：副本**不进**最近列表，挂在源工作区那条最近记录上，源盘不在时打开链路自动选它；「在 Finder 中显示」仍有。名字与源同名（靠角标区分，不靠改名），重名加序号。
- **本机已有同一工作区的镜像就不给再建**（判据是 `workspace_id`，不是名字）：
  再建一份等于把笔迹分散到两份镜像里，两份还各带各的基线，谁也说不清哪份是全的。
  界面直接拦住并给「在 Finder 中显示」，让用户先同步回去再删。
- 复用 `WorkspaceManager.createWorkspace` 的"不覆盖已有工作区"纪律。

### 安卓模式1

- 镜像位置（**2026-08-30 用户拍板**）：**共享存储 `/storage/emulated/0/Documents/UniReader/`**，不是 app 私有目录。
  理由：镜像是用户的数据，**卸载 app 不该丢笔迹**；且现有 `StorageScan`/`FileBrowser` 直接就能看见它，零新代码。
- 入口：启动页/书库的工作区芯片下拉加「做成离线副本…」；镜像的书库顶栏加「同步」。
- 建镜像/同步全部经 `StoreQueue` 的独占线程（**慢卷上是秒级，主线程做必 ANR**——§9.5 的既有教训），
  界面走进度条 + 可取消。
- 用 `Db` 现有的降级逻辑：FAT32/exFAT 源盘上 WAL 建不起来时 `VACUUM INTO` 仍然可用（它不依赖 WAL）。
- 空间检查必须做在拷贝之前，且要**留出余量**（内部存储写满会连累整个系统）。

---

## 10. 风险与对策

| 风险 | 对策 |
|---|---|
| **同步是对用户最宝贵数据的批量写** | ① 强制干跑预览；② 合并前自动备份源库；③ 单事务、失败整体回滚；④ 删除必须有显式证据 |
| 中途拔盘 | SQLite 事务保证库不坏；文件拷贝用临时名 + 原子 rename；补齐逻辑幂等可重入 |
| 源盘同时被另一端打开（跨设备，无解） | checkout 记录 + 打开时的信息提示；**不做锁**（红线：不引入分布式一致性） |
| 指纹算法两端不一致 → 全表误判为"改过" | 跨端向量测试（同 `wire-cross-test`）；REAL 走 IEEE754 原始字节而非十进制文本 |
| 镜像与源同名，用户搞混 | UI 角标 + 「源：XXX」一行说明；扫描列表里镜像单独一段 |
| 平板空间不够 | 库全量 + PDF 选择性（§7）；拷前算空间并留余量 |
| 用户把镜像又镜像一次 | **禁止**：`meta.mirror_of` 存在时不给"制作镜像"入口 |

---

## 11. 明确不做（被砍清单）

- ❌ **实时/自动同步**：插上盘自动合并、后台守护。自动写用户数据太危险，只做"检测到源盘 → 提示可同步"。
- ❌ **锁/租约**：checkout 是**信息**不是**锁**。做锁就要处理租约过期、强制解锁、时钟漂移，收益远小于成本。
- ❌ **字段级/笔迹级合并**：冲突粒度就是一行。不做"这一笔的前半段用你的、后半段用我的"。
- ❌ **PDF 内容冲突**：`content_hash` 是文档身份，同 hash 就是同一份文件，不存在内容冲突。
- ❌ **同步 `location`**：见 §4，同步它就是制造事故。
- ❌ **给 schema 加 rev 列 / 墓碑表**：会污染跨端 schema 契约、要改所有写路径。指纹表在库外解决同样的问题。
- ❌ **web 采集页参与**：镜像是"本地有一整个工作区"的能力，采集页没有本地库。

---

## 12. 分期与验收

| 期 | 内容 | 验收 |
|---|---|---|
| ✅ **M1** | `meta.workspace_id` 补写 + 指纹算法两端实现 + 跨端向量测试 | 已落地 2026-08-30：`Packages/UniReaderKit/Tests/UniStoreTests/MirrorFpTests.swift` 50/50 与安卓 `MirrorFpTest` 同组 27 条向量全绿 |
| ✅ **M2** | 建镜像（`VACUUM INTO` + PDF 选择性 + 内化外部文件 + base 快照） | 已落地 2026-08-30：`Packages/UniReaderKit/Tests/UniStoreTests/MirrorBuildTests.swift` 50/50、安卓 `MirrorBuilderTest` 4/4（模拟器 API 36，`VACUUM INTO` 走通不走兜底）。**「Mac 建的镜像拿去安卓打开」属手感/真机项，进 §12.1** |
| ✅ **M3** | 镜像 UI（角标、无 PDF 的书、源盘在场检测） | 已落地 2026-08-30，两端编译过。**观感与手感是真机项，进 §12.1** |
| ✅ **M4** | 三方 diff + 干跑预览 + 冲突报告（**只算不写**） | 已落地 2026-08-30：判定表**每一格**各一条用例（含「什么都不该做」那几格）；`Packages/UniReaderKit/Tests/UniStoreTests/MirrorDiffTests.swift` 42/42、安卓 `MirrorDiffTest` 8 + `MirrorSyncTest` 2 全绿 |
| ✅ **M5** | 应用合并（单事务 + 备份 + 文件补齐） | 已落地 2026-08-31：`Packages/UniReaderKit/Tests/UniStoreTests/MirrorApplyTests.swift` 33/33、安卓 `MirrorApplyTest` 4 项 |
| ✅ **M6** | 多镜像（L2 的双向本身在 M4/M5 就是对称的，已有） | 已落地 2026-08-31：`Packages/UniReaderKit/Tests/UniStoreTests/MirrorMultiTests.swift` 27/27、安卓 `MirrorMultiTest` 3 项。**顺带实测出 `variant.content_hash` UNIQUE 会炸掉整次同步**，已按「跳过并计数」修掉 |

---

### 12.1 待真机验证（攒着，别自证）

1. Mac 建的镜像拷到平板打开：笔迹位置、粗细、颜色逐页与源盘一致（同 `ANDROID-STANDALONE-PLAN.md §11.1` 的口径）。
2. 安卓建的镜像拿回 Mac 打开。
3. 工作区在**真 FAT32/exFAT U 盘**上建镜像（模拟器 `/sdcard` 是 FUSE，验不了 WAL 那条）。
4. 几 GB 的真工作区建一次镜像要多久、进度条是否跟手、中途返回会不会留垃圾。
5. **M3 的观感与手感**（编译过，模拟器只能证明点得到、点得对）：Mac 的「制作离线镜像」勾选表
   在几百本书时好不好用；镜像那份的图标够不够一眼可辨；安卓「更多」里只给一条动作是否够清楚；
   没带 PDF 的书灰一档会不会让人以为坏了。
6. **干跑报告读不读得懂**：一次真实的同步（几百条笔迹）念出来是什么样，聚合粒度够不够。

## 13. 已拍板（2026-08-30）

| 问题 | 决定 |
|---|---|
| 阅读进度是否跨镜像同步 | ✅ **同步，LWW**（`updated_at` 无 → 用 §6 的无时间戳规则）；`last_opened_at` 取 max 且不进指纹 |
| 安卓镜像位置 | ✅ `/storage/emulated/0/Documents/UniReader/`（用户可见、卸载不丢、现有 `StorageScan` 直接扫得到） |
| Mac 镜像位置（2026-09-01） | ✅ **不让用户选**，固定 `~/Library/Application Support/UniReader/Mirrors/`（躲开 iCloud 同步/驱逐）；建完自动进最近工作区 + 「在 Finder 中显示」兜底（现状：副本不进最近列表，挂在源工作区那条记录上由打开链路自动选用，见 §9 总纲） |
| 档位 | ✅ **一次做到 L2（双向）** |
| 镜像上加的书 | ✅ **必须拷进工作区**（`in_workspace=1`），不允许外部引用 —— 见 §7 |
