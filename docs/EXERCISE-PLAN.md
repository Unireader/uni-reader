# 习题（Exercise）方案 — Agent 识别导入 + Mac 练习 / 错题本 / 收藏

> 状态：**2026-10-10 定方案并落地（Mac）**，实现记录见 §9。本轮只做**选择题**（单选 / 多选）。
> 三条拍板（用户 2026-10-10 选的）：① 练习界面 = **主窗口标签页**（侧栏加「习题」一段）；
> ② 本轮**只做 Mac**，安卓只按 schema 契约同步建表（`Schema.kt` 升 v20），平板练习 / 离线镜像同步习题放下一轮
> （**第二轮 2026-10-11 已做：安卓模式1 + 模式2 + 离线镜像，§10**）；
> ③ 错题本 = **答错自动进，只能手动移出**。
> **2026-10-11 第二批**（用户追加）：④ **章节**——按「课本 + 章节」练，章节从 PDF 目录自动取、可手动设，
> 侧栏按**目录整棵树**展开（§2.3）；⑤ **导入书上已有的作答**（用户「选择题一般高亮作答，部分手写」，§2.4）+
> 答案后补时**重判**；⑥ 习题标签顶上加**筛选**（全部 / 没做过 / 错题 / 收藏，§4.2）。
> **同日第三次调整**（用户：「选了错题后还显示分类筛选就有点问题了」，§9.5）：侧栏管「哪一组题」（收藏也像错题本那样
> 按书 → 章展开），顶栏的筛选只剩**「只看没做过」**一个开关，错题本那一支不显示。
> 两列（`exercise.chapter`、`exercise_attempt.source`）在 v20 发布前补进同一版（开发包已建过表的库靠 `ADD COLUMN` 补）。
> **2026-10-13 第三轮：填空 / 主观题**（schema v21，§11）：填空能程序判对的直接判、对不上的交给人判；主观题只给参考答案、
> 用户自己判对错；可以打字也可以在内置小画板上手写；Agent 能读作答（含手写图）并批改。本轮只做 Mac，平板只显示题干。
> **2026-10-27 第四轮：题目笔记 + 重做上次做错的**（schema v22，§12）：每道题能写一段自己的笔记（判完才显示）；
> 顶栏加「重做上次做错的」开关，只练上一次结果是错的题、都重新作答，答对一次下次就不在了。本轮只做 Mac。
> **2026-10-31 第五轮：章节怎么分**（§14）：Agent 第一次往一本书里导题先问用户怎么分（按 PDF 目录 / 按用户说的方式自己分、几级都行 / 不分），
> 以后沿用；侧栏右键一本书能「移除章节分级」（题目和用户状态都不动）/「按目录分章节」。用户说的「习题册 / 练习册 / 练习库」= App 的习题。不改表结构。
> **同日：Agent 收藏 / 取消收藏**（§15）：`update_exercises` 加 `starred`，用户要求时才改；错题本仍不开放给 Agent。
> **同日：侧栏行尾「已做 / 共」+ 改动时侧栏不跳回顶上**（§16）。
> **2026-11-16：英语阅读理解 / 完形填空 + 题目上的高亮**（schema v27，§32）：一篇文章 + 几道单选题（文章在每道题的 payload 里，完形填空的空写成 `{{21}}`）；
> 判完后可以在题干 / 文章 / 选项上划高亮（新列 `exercise.marks`），「再做一次」时藏起来。Mac + 安卓模式1。
> **同日：习题可以不关联 PDF**（schema v28、不改表，§33）：Agent 导入时给分组名、不给文档；已有的题能解除关联；
> 删 PDF 不删题。不关联 PDF 的题放在**分组**里（分组就是个名字，侧栏里和书并列）。Mac + 安卓。

## 现状摘要（2026-12-01 对照代码核对，2026-12-10 再核对一次）

> **2026-12-10 代码结构（清理方案 T13，行为不变）**：模型在 `UniCore/Exercise/` 按职责分文件（`ExerciseModel` / `ExerciseResponse` / `ExerciseImport` /
> `ExerciseSummary` / `ExerciseChapter` / `ExerciseGroupNode` / `ExerciseScope` / `Exercise+Display` / `ExerciseWire`）；范围 `ExerciseScope` 是
> 「清单（全部 / 错题本 / 收藏）× 位置（不限 / 书 / 章）」两维，范围键字符串不变；原题框规则只在 `ExerciseRegion.validate`；
> 题组 `ExerciseDeck` 每次操作发一次 `changes`、库变了自己刷、清掉的记录自己对账；平板列表一项的线格式在 `ExerciseWire.entry`。

习题 = 工作区里一条结构化记录（题干 + 选项 + 答案 + 解析 + 出处）。**识别不在 App 里**：Agent 看 PDF 页面后经 MCP 写入，App 负责练习、判题、错题本、收藏、回原题（§1）。

**数据（跨端契约；当前库版本 v29，习题相关的版本是 v20 / v21 / v22 / v24 / v27 / v28）**
- `exercise` 表（建表在 `Packages/UniReaderKit/Sources/UniStore/LibrarySchema.swift`，列序 = `MirrorFp.specs` 列序 = 安卓 `Schema.kt`）：`id, document_id（可空）, page（0 起，可空）, seq, kind, number, section, payload(BLOB JSON), starred, wrong, source, created_at, updated_at, chapter(JSON 路径数组), note(v22), tags(v24), marks(v27)`（§2、§12.1、§19、§32.1）。
- `exercise_attempt` 表：`id, exercise_id, answer, correct(NULL=还没判), elapsed_ms, created_at, source(''=App 里练 / 'mark'=书上的作答，每题至多一条), ink(v21, BLOB), judged_by(''/self/agent), feedback`（§2.4、§11.1）。
- `kind`：0 单选 · 1 多选 · 3 填空 · 4 主观题 · 2 留给判断题（没做）；不认识的值各端整行跳过（§2、§11.1）。阅读理解 / 完形填空**不是新题型**，是单选题 + payload 里的 `passage`（§32.1）。
- `payload` 键（snake_case，新键都可选）：`stem, options[{key,text}], answer[], answer_source(book|agent), explanation, region, next_regions(≤3 页), skip_pages, figure`；填空 `blanks, accept`；阅读 / 完形 `passage{id,type(reading|cloze),title,text}`、`blank`（§2、§11.1、§26、§30、§32.1）。
- 用户状态不被重导冲掉：`starred / wrong / note / tags / marks` 与作答记录；去重键 `(document_id, page, section, number)`，无题号退回规整题干；不关联 PDF 的题只在同一分组内比（§2.1、§33.1）。
- 不改表的约定：章节分级 = `chapter` 路径（§2.3）；**分组** = 不关联 PDF 的题（`document_id` 为空）的 `chapter` 第一级，不单独存表，范围里用 `ExerciseScope.looseId = "-"`（安卓 `ExScope.LOOSE_ID`）（§33.1）；**每道题的草稿纸** = 一篇画板（`board_note.id` = 题目 id，`group_name = 'exercise'`，`LibraryStore.exerciseScratchGroup`），画板列表 / 统计都滤掉它（§29.1）；「不分章节的书」从库里推、不存标记（§14.2）。
- v28 只升版本号不改表：为了 `MirrorApply.write` 删文档前先把题摘下来（`document_id = NULL`），否则作答被外键级联删掉；Mac / 安卓 / 服务器必须同版本（§33.2）。
- 回收站：删文档带走 `exercise` / `exercise_attempt`；删题 / 清做题记录各是一种条目，先归档再删（红线 11）；`mergeDocument` 把题改到目标文档；离线镜像两表都进 `MirrorFp.specs`，题按 `updated_at` 取新、作答按行并起来（§5、§10.3、§31）。

**行为与界面要点（Mac，`Sources/Window/Exercise/`）**
- 侧栏「习题」段（有题才出现）：全部 / 错题本 / 收藏 / 每本书 → 章节树 / 每个分组；行尾「已做/共」（错题本只显示题数）；错题本、收藏也按书 → 章展开。习题标签的共用方式已改成「同目录共用一个标签」设置（§4.1，旧规则已被取代）（§16、§33.4）。
- 练习页：一次一题；单选点即判、多选提交、填空逐空输入（程序只在每空都对得上时判对，否则交给用户自己判，**绝不自动判错**）、主观题在所见即所得的 Markdown 编辑区里写、自己判 / Agent 批改；没交的作答存在本机，退出重开还在（§35）；判完才显示解析、笔记、高亮入口；做过的题直接显示上次结果，「再做一次」只管这一轮（§4.2、§11、§12）。
- 顶栏筛选只剩两个互斥开关：「只看没做过」`ExerciseFilter.unanswered = 1`、「重做上次做错的」`lastWrong = 4`；值 2 / 3 作废、不许再分配（§9.5、§12.2）。「答对自动下一题」本机开关 `exerciseAutoNext`（§17）。打开一组停在「接着上次做的」`Exercise.resumeIndex`（§13）。
- 原题图：按 `region` + `next_regions` 拼接、`skip_pages` 跳页，**严格按框、不留边**；用户用 `ExerciseRegionPicker` 自己框（缩放、方向键）（§25、§26、§30）。
- 草稿纸：练习页「草稿纸」开关，盖满练习区，浮着题目卡片；**原来的手写小画板（`ExerciseInkPad`）已整个拿掉**，作答里的 `ink` 只给老数据与 MCP 读（§29，§28 方案已作废）。
- 其它：每题标签与筛选（§19）、题目笔记（§12.1）、高亮（§32.3）、清除做题记录（§31）、复制题目文字（只复制题干 + 选项，不带答案，`ExerciseCopy.swift`，§34）、章节分法 / 移除章节分级（§14）、解除关联 PDF / 移到分组 / 分组改名（§33.3~33.4）。

**各端进度**
- Mac：全部功能（上面）。
- 安卓模式1：能练 / 列表 / 笔记 / 删题 / 清除做题记录 / 填空与主观题打字 / 重做上次做错的 / 高亮 / 草稿纸 / 看跨页原题；**不能**：导入、自己框原题区域（`TODO.md` F4）、手写作答、标签编辑、解除关联 / 移到分组 / 分组改名（§10、§20~§23、§29.3、§32.4、§33.6）。
- 安卓模式2：数据只有 Mac 一份，平板与 Mac 共用同一个 `ExerciseDeck`；线格式 `exGroups 0x5E / exOpen 0x5F / exDeck 0x60 / exIndex 0x61 / exAct 0x62`（`PROTOCOL.md §4.9`）+ HTTP `/exercise.png`；填空 / 主观题只显示题干；文章被拼进题干；没有高亮（§10.4、§11.6、§32.3）。草稿纸沿用画板那条链路、线格式不变（§29.3）。
- 服务器 / 网页：不读写习题，只同步两张表（服务器依赖同一个 `UniStore` 模块，改它要模块测试、服务器测试、App 编译三处都验）；网页采集页已删（§5、§16.1）。

**MCP 与 Agent（`Sources/MCP/MCPTools+Exercises.swift`、`MCPFacade+Exercises.swift`）**
- 工具：`import_exercises`（≤50 / 次，逐条校验，可带 `chapters` toc|none、`group` 或 `document_id`、`passages`、`tags`、`user_answer` / `user_blanks`）、`list_exercises`、`update_exercises`（含 `note` / `starred` / `tags` / `region` / `next_regions` / `skip_pages` / `group` / `passage`，**note、starred 只在用户要求时写**）、`delete_exercises`、`list_exercise_attempts`、`render_exercise_answer`、`grade_exercise_attempts`（不收选择题）、`render_exercise`、`open_exercises`、`clear_exercise_records`（要显式范围，`dry_run`）；另有 `render_page` 的 `include_marks`（§3.1、§11.4、§27、§31.1）。
- 🔴 每个返回键都要在 `outputSchema` 里声明；新读工具加进自测 `mcpReadSchemas` 的调用清单（`SelfTest/Cases/MCPCases.swift`，§3.1）。错题本不对 Agent 开放（只能用户手动移出）；Agent 判错照常会进错题本。
- Agent 说明：`skills/unireader-exercise-import/SKILL.md`、`MCPGuidance.server`（原 `MCPServer.instructions`）、`Agent/AgentChat.swift`；用户说的「习题册 / 练习册 / 练习库」= App 的习题（§14.4）。链接 `unireader://open?ex=<id>`（`URL-SCHEME-PLAN.md §1`）。

**代码落点**：存储 `Packages/UniReaderKit/Sources/UniStore/`（`LibrarySchema.swift`、`LibraryStore` 习题一节、`LibraryModels.swift`、`TrashStore.swift`、`MirrorFingerprint.swift`）；纯逻辑 `Packages/UniReaderKit/Sources/UniCore/Exercise/`（payload、校验、判题、范围、章节、`resumeIndex`、`lastResultWrong`、题组 `ExerciseDeck`，分文件见上面「代码结构」）；执行 `App/WorkspaceManager+Exercise.swift`；草稿纸 `App/ExerciseScratch.swift`；平板 `App/AppModel+Exercise.swift`；界面 `Window/Exercise/*`、`Window/Sidebar/SidebarViewController.swift`；安卓 `local/exercise/*`、`local/ExerciseController.kt`、`shared/exercise/*`（含 `RemoteExHost.kt`）、`local/store/Schema.kt` / `MirrorFp.kt`。测试：模块测试 `Packages/UniReaderKit/Tests/UniCoreTests/Exercise*Tests.swift`（`ExerciseTests` / `ExerciseDeckTests` / `ExerciseScopeTests` / `ExerciseWireTests` 等）、`Packages/UniReaderKit/Tests/UniStoreTests/MirrorFpTests.swift`；界面测试 `Tests/UniReaderTests/Exercise*Tests.swift`（`ExerciseFreeAnswerTests` / `ExerciseNoteTests` / `ExercisePracticeTests` 等，`scripts/uitest.sh`）；安卓 `ExerciseTest` / `ExerciseStoreTest`。

**硬规则与坑**
- 不用 `PDFView`、界面全 AppKit，题干 / 选项 / 解析用 Markdown 引擎只读渲染（红线 ②）；`agent` 来源的答案练习时要明说「未经核对」（§2）。
- 🔴 章节只用 PDF 自带目录，不用用户书签（§2.3）；填空规整只做肯定等价的变换、不并大小写（§11.3）。
- 🔴 `exercise` / `exercise_attempt` 列序三端（Mac `LibraryStore` / 安卓 `Schema.kt` / `MirrorFp.specs`）必须一致；列规格变了镜像向量要重生成（§11.5、§12.4、§32.1）。
- 🔴 `ExerciseFilter` 的 2 / 3 不能再用；平板发来的老值丢掉（§9.5）。
- 🔴 `ExerciseScope` 的范围键对平板是不透明串，新前缀（`starred:` 等）要同步 `PROTOCOL.md §4.9`（§9.5）。
- 🔴 存储层（原 `Sources/Store/`，现在是 `Packages/UniReaderKit` 的 `UniStore`）服务器也依赖，改它要模块测试、服务器测试、App 编译三处都验，并交叉编译一次 Linux 版（§16.1）。

**已作废 / 已取代**：§28 平板演算草稿（甲 / 乙两方案）· 原手写小画板（§29 拿掉）· 顶栏「全部 / 错题 / 收藏」下拉（§9.5）· 原题四周各放 1.5% 边（§30）· 习题专属的「公用标签 / 单独开」（见 §4.1 文首更正）。

**状态**：各轮的「实测清单」都在各节里，除某节明写「已实测」外，视图层与手感一律以各节原文为准（多数写的是「待用户实测」），本摘要不改状态。清单已登记在 `MANUAL-CHECKS.md` M-025（逐条分拣见 `records/MANUAL-CHECKS-TRIAGE.md`，其中已过时的：第 33、97、98、99 条——小画板手写已改成每题一张草稿纸 §29；第 37 条——安卓模式1 后来已能作答填空 / 主观题）。

**实现记录**：§9、§10、§13~§18、§20~§31、§34 的全文已挪到 [records/EXERCISE-PLAN.md](records/EXERCISE-PLAN.md)（编号不变）；§11、§12、§19、§32、§33 含数据契约，留在本文件。

### 核对发现（待用户确认）
- §10.5 / 记录里写安卓 `pad/RemoteExHost.kt`，代码里实际在 `android/app/src/main/java/com/xvan/unireader/shared/exercise/RemoteExHost.kt`；同表里 `Resources/wire.js` 在仓库中也不存在（只有 `spike/wire.js`）。历史记录，未改原文。
- §11.7 / §11.2 提到的 `ExerciseInkPad.swift` 已不存在（§29 拿掉，属预期）；§28.3 里的 `GET /exercise-ink.png` 代码里没有（方案作废，属预期）。
- 当前库版本是 v29（不是习题引入的），§33.2 里「27 → 28」是当时的写法；v28 / v29 都不改表（`TODO.md` 已有说明）。
- §4.1 的习题标签规则已被 2026-11-21 的「同目录共用一个标签」取代，已在 §4.1 文首加更正；`TODO.md` 里有这条说明，但没有指回本文件。
- §2 DDL 代码块仍是 v20 首版；后续列（`note` / `tags` / `marks` / `ink` / `judged_by` / `feedback`）只在列表里补了，没有回写进 DDL 块（保留首版面貌，以现状摘要为准）。

## 1. 需求

**用户原话**：「习题识别功能，让 agent 识别内容，然后输出 pdf 上的习题，这个习题按照固定的标准导入到工程中，
方便练习，记错以及收藏。一般主要是选择题。可以先做选择题部分。」

一句话定义：

> **习题 = 工作区里的一条结构化记录（题干 + 选项 + 答案 + 解析 + 出处），由 Agent 看 PDF 页面识别后经 MCP 按固定格式写入；
> App 负责练习、判对错、记错题、收藏，并能一键回到 PDF 原题。**

- 识别这件事**不做进 App**：App 只提供「固定格式的写入口」（MCP 工具）和一份写给 Agent 的操作说明
  （`skills/unireader-exercise-import/SKILL.md`）。看图、转写、对答案都是 Agent 的事。
- 「固定的标准」= §3.1 的 JSON 结构，MCP 工具的输入就是它；校验在 App 里做，不合格的题逐条退回并说明原因。

## 2. 数据（schema v19 → v20，跨端契约）

两张新表，都只**新增**、不动已有表（`migrate()` 里 `CREATE TABLE IF NOT EXISTS` 覆盖，无需 ALTER）。
安卓 `Schema.kt` 同一次改动里逐字补上同样的 DDL、`VERSION = 20`（`android/AGENTS.md` 的契约纪律）。

```sql
-- v20：习题（`EXERCISE-PLAN.md §2`）。一行一道题；题目内容在 payload（JSON），可筛选 / 排序的放列。
CREATE TABLE IF NOT EXISTS exercise (
  id TEXT PRIMARY KEY,
  document_id TEXT REFERENCES document(id) ON DELETE CASCADE,
  page INTEGER,
  seq INTEGER NOT NULL DEFAULT 0,
  kind INTEGER NOT NULL DEFAULT 0,
  number TEXT NOT NULL DEFAULT '',
  section TEXT NOT NULL DEFAULT '',
  payload BLOB NOT NULL,
  starred INTEGER NOT NULL DEFAULT 0,
  wrong INTEGER NOT NULL DEFAULT 0,
  source TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  chapter TEXT NOT NULL DEFAULT ''          -- §2.3（2026-10-11 补）
);
CREATE INDEX IF NOT EXISTS idx_exercise_doc ON exercise(document_id, page, seq);
-- 每次作答一行（练习记录）。answer = 选中的选项键按字母序拼起来（"B" / "AC"）；
-- correct 1 对 / 0 错 / NULL 这道题还没有答案、没法判。
CREATE TABLE IF NOT EXISTS exercise_attempt (
  id TEXT PRIMARY KEY,
  exercise_id TEXT NOT NULL REFERENCES exercise(id) ON DELETE CASCADE,
  answer TEXT NOT NULL,
  correct INTEGER,
  elapsed_ms INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  source TEXT NOT NULL DEFAULT ''           -- §2.4（2026-10-11 补）
);
CREATE INDEX IF NOT EXISTS idx_exercise_attempt_ex ON exercise_attempt(exercise_id, created_at);
```

列的语义：

| 列 | 说明 |
|---|---|
| `document_id` | 出处那篇 PDF（逻辑文档 UUID）。**可空** = 不关联 PDF 的题（2026-11-16 起，§33：此时 `page` 也空、`chapter` 第一级是分组名） |
| `page` | 出处页，**0 起**（对外 1 起，换算只在 `PageNo`）；可空 = 不知道在哪页 |
| `seq` | 同一页内的先后（Agent 按阅读顺序给的下标）。练习顺序 = 文档 → 页 → `seq` |
| `kind` | 0 单选 / 1 多选 / 3 填空 / 4 主观题（v21，§11）；2 留给以后的判断题。不认识的值各端整行跳过 |
| `number` / `section` | 书上印的题号（原样，如 `"5"`、`"例 3"`）/ 章节或套卷名 |
| `starred` | 收藏 |
| `wrong` | 在错题本里。**答错置 1；只有用户手动「移出错题本」置 0**（拍板 ③）；答对不动它 |
| `source` | 谁导入的（MCP 客户端名，同批注的 `NoteSource.provider`） |
| `chapter` | 所属章节在目录里的路径，**JSON 字符串数组**（顶层 → 最深一级）；空串 = 没设（§2.3） |
| `note` | 用户给这道题写的笔记（Markdown + `$…$`），空串 = 没写。用户状态，重导题目不动它（v22，§12） |
| `tags` | 题目标签，JSON 字符串数组，空串 = 没有；用户状态，改动改 `updated_at`（v24，§19）（2026-12-01 核对更正：补列）|
| `marks` | 判完后在题干 / 文章 / 选项上划的高亮，JSON 数组 `[{field,nth,text}]`，空串 = 没有；用户状态（v27，§32）（2026-12-01 核对更正：补列）|
| `exercise_attempt.ink` / `judged_by` / `feedback` | 手写（BLOB，老小画板数据，§29 起界面不再写）/ 谁判的（`''` 程序 · `'self'` · `'agent'`）/ Agent 评语（v21，§11.1）（2026-12-01 核对更正：补列）|
| `exercise_attempt.source` | `''` = 在 App 里练的；`'mark'` = 从用户在文档上的作答（高亮 / 手写）认出来的，**每道题至多一条**（§2.4） |

`payload`（JSON，键 snake_case，新键一律可选、`decodeIfPresent`，老行不迁移）：

```json
{
  "stem": "设 $f(x)=x^2$，则 $f'(1)=$",
  "options": [{"key": "A", "text": "$0$"}, {"key": "B", "text": "$1$"}, {"key": "C", "text": "$2$"}],
  "answer": ["C"],
  "answer_source": "book",
  "explanation": "……",
  "region": [0.08, 0.31, 0.84, 0.12],
  "next_regions": [[0.08, 0.04, 0.84, 0.30]],
  "figure": false
}
```

- `stem` / `options[].text` / `explanation`：Markdown + `$…$` 公式（规则同 MCP 说明里的「Math in notes」）。
- `answer`：选项键数组，空数组 = 还没有答案。单选恰 1 个，多选 ≥1 个，都必须是 `options` 里有的键。
- `answer_source`：`"book"` = 书上印的（答案页 / 题后），`"agent"` = Agent 自己解出来的。
  🔴 练习时 `agent` 来源的答案要明说「答案由 Agent 推算，未经核对」——判错了用户得知道可能是答案本身错了。
- `region`：题目在**那一页**上的框（归一化 0~1、左上原点，同批注坐标；开着扫描页对齐就是对齐后的页面）。
  有它就能在练习时切到「看原题」（从 PDF 现渲那一块，不存图）。
- `next_regions`（2026-11-12 补，§26）：跨页的题在**后面几页**上的框，第 k 个 = `page + 1 + k` 页，口径同 `region`；
  至多 3 页，只在有 `region` 时才算数（没有 `region` 时不写出去）。看原题时几段从上到下拼成一张。老版本不认这个键 → 只显示起始页那段。
- `skip_pages`（2026-11-14 补，§30）：不进原题图的页，从 `page` 算的偏移（0 = 题目所在页，1 = `next_regions` 第一页…），升序不重复、不能全跳过；
  只在有 `region` 时才算数。被跳过的页照样有一个合格的框（App 里没框过就存整页当占位）。老版本不认这个键 → 每页都显示。
- `figure`：题目带图 / 表，文字转写不全 → 练习时**默认显示原题截图**。

### 2.1 去重（同一题再导一次 = 更新，不重复）

键 = `(document_id, page, section, number)`；`number` 为空时退回 `(document_id, page, 规整后的题干)`
（规整 = 去掉全部空白）。命中 → **只覆盖内容**（`kind/number/section/seq/payload/updated_at`），
`starred` / `wrong` / 作答记录一个不动；没命中 → 新建。于是「先导题目、后补答案」「识别错了重导一遍」都安全。

### 2.2 为什么这样分列 / payload

- 要按它筛选、排序、计数的（文档、页、题型、收藏、错题）放列；题目内容整体进 payload——
  选项个数不定、以后的题型字段各不相同，放列等于每加一种题型改一次表。
- 收藏与错题是**用户状态**，与题目内容分开存，重导题目不会把它们冲掉。
- 作答记录单独一张表而不是 payload 里的数组：练习一次写一行，不必重写整道题；
  以后离线镜像按行合并时两端各自的作答也能合在一起，不会互相覆盖。

### 2.3 章节（2026-10-11，用户：「方便按照课本 + 章节来做题；章节一般可以从 toc 获取到」）

- **存什么**：`exercise.chapter` = 目录路径，JSON 字符串数组，存**最深一级**的完整路径（`["第二章 导数","2.3 求导法则"]`）。
  用户选的「按目录整棵树」：侧栏每本书展开成章节树，点哪一级就练那一级及以下的全部题（前缀匹配，`ExerciseScope.chapter`）。
  与 `section` 分开：`section` 是书上印的题组名、参与去重；`chapter` 是归属、用于按章节练，手动改了也不影响认同一道题。
- **怎么来**（优先级从高到低）：Agent 明确给的 `chapter` > 已有的题原来的章节（可能是用户手动设的，重导不冲掉）>
  **按页码从 PDF 自带目录自动定**（`ExerciseChapter.path`：每层取「起始页 ≤ 题目页」的最后一项，一直走到最深；
  目录项没落点的按它第一个有落点的子孙算；章开头、第一节之前的页停在章这一级）。
- **分法**（2026-10-31，§14）：按目录（上面这条）/ Agent 按用户说的方式自己写（页面标题、题组，层数不限）/ 不分。
  Agent 第一次往一本书里导题时问用户；`import_exercises` 的 `chapters` 只管没自己带 `chapter` 的题；不分章节的书再导题也不按目录分。
- 🔴 **只用 PDF 自带的目录，不用用户书签**——书签名字随手起，当章节会乱。没有目录的扫描件章节留空：
  可以让 Agent 按页面标题填，或用户在列表里右键「设置章节…」（下拉框：按页码自动 / 不设 / 目录里任一节 / 手动填写，
  手填用「›」分级）。
- 侧栏章节树的数与顺序：一条 `GROUP BY document_id, chapter` 拿每个路径恰好几道 + 最早页码；上一级的数是下面各级之和，
  同级按最早页码排（就是书里的先后——侧栏手上没有目录也排得对）。有题没设章节时末尾多一行「未分章节」。

### 2.4 书上已有的作答 + 答案后补时重判（2026-10-11）

- 用户原话：「选择题我一般是会高亮作答；部分也会手写笔记」。**认作答是 Agent 的事**：高亮走 `list_annotations`
  （`quote` + `rects` 是结构化数据，不用看图），手写走 `render_page` 新加的 `include_marks`（把可见图层的笔迹和高亮叠画在页图上）。
- 写入：`import_exercises` / `update_exercises` 的 `user_answer`。存成一条 `source = 'mark'` 的作答，**每道题至多一条**
  （重导 / 再给一次 = 替换，不会越记越多；给空串 = 撤掉）；照常判题，**判错进错题本**（同拍板 ③）。时间记写入那一刻。
- **重判**：一道题的答案变了（补上 / 改了，`import_exercises` 命中已有题或 `update_exercises`），把它的作答**全部**按新答案重判。
  重判出错 → 进错题本；重判成对 → **不**移出（只能手动出）。原先没答案时练的那几次（`correct = NULL`）也在这时判出来。
- 练习页判完后多一行「你在书上选的是 B（错）」——判完才显示，免得先剧透。统计里的「做过几次」含书上这一条，所以
  「没做过」筛选会把书上做过的排除掉。

## 3. 导入：MCP 工具 + Agent 说明

### 3.1 工具（`Sources/MCP/MCPTools+Exercises.swift`，批 4）

| 工具 | 层级 | 作用 |
|---|---|---|
| `import_exercises` | write | （参数后来又加了 `group` / `passages` / `tags` / `user_blanks` 等，现行工具全表见「现状摘要」）按 §2 的结构批量写入一篇文档的习题（一次 ≤50 道）。逐条校验，不合格的退回原因、其余照常写入；命中去重键即更新。可带 `chapter`（不带 = 按目录自动）、`user_answer`（书上的作答，§2.4）；顶层 `chapters`（`"toc"` / `"none"`，不带 = 按这本书现在的样子，§14.2） |
| `list_exercises` | read | 列出习题（按文档 / 页范围 / 章节 / 收藏 / 错题筛选，分页），带 id、题号、章节、书上的作答、作答统计；补答案前先用它对号 |
| `update_exercises` | write | 按 id 改部分字段（最常见：补 `answer` + `answer_source` + `explanation`；也能改 `chapter`、`user_answer`；用户要求时改 `note`、`starred`，§12 / §15）。答案变了 → 重判 |
| `delete_exercises` | delete | 按 id 删（🔴 **先归档进回收站再删**，红线 11） |
| `render_page` 的 `include_marks` | read | （已有工具的新参数）把用户可见图层的笔迹与高亮叠画在页图上，给 Agent 认手写的作答（§2.4） |

- 输入里的题型写 `"single"` / `"multiple"`，答案写字符串（`"B"`、`"AC"`）——对模型最不容易写错；
  进库前统一成 §2 的形态。页码对外 1 起。
- 习题不进 `DocSession`（阅读区不画它），所以**没有「文档开没开」两条写路径的问题**：一律直接写库，
  写完 `WorkspaceManager.refreshExercises()` 通知侧栏和练习标签。
- 🔴 每个返回的键都要在 `outputSchema` 里声明（Kimi 的客户端严格校验，多一个键整次调用作废）；
  新的读工具加进自测 `mcpReadSchemas` 的调用清单。

### 3.2 Agent 说明（`skills/unireader-exercise-import/SKILL.md`）

流程：`get_state` → 确定文档与页范围 → 逐页 `render_page`（看图）+ `read_pages`（拿 OCR 文本对照）→
按阅读顺序转写 → `import_exercises` → 答案在书后的，翻到答案页后 `list_exercises` 对题号 → `update_exercises`。
写明：只转写不改写；看不清的字不猜（宁可整题标 `figure: true` 让用户看原图）；答案只有书上印的才写 `book`。

Agent 面板（Kimi）的上下文串里补一句有这组工具（`AgentChat.swift`），`MCPGuidance.server`（原 `MCPServer.instructions`） 同。

## 4. Mac：练习

### 4.1 侧栏与标签页

- 侧栏新增「习题」一段（**有题时才出现**）：`全部习题` / `错题本` / `收藏` / 每篇有题的文档一行，行尾显示题数。
  有章节的书可以展开成**章节树**（§2.3），展开状态记在本机（与笔记子目录同一张表）。
- 点一行 = 打开一个**习题标签**（第四种标签，与 PDF / Markdown / 画板互斥，照画板的做法：`DocTabModel.exerciseScope`，
  `docID == nil`，所有按 PDF 记账的地方看到的是空标签）。身份 = 范围（`ex:all` / `ex:wrong` / `ex:starred` / `ex:doc:<id>` /
  `ex:chap:<id>:<路径 JSON>`），同一范围已开着就切过去；跨启动恢复同其它标签（`TabsModel.StoredTab`）。
- ⚠️ 下面「默认只用一个习题标签」这一组规则（公用标签 / 错题本另算一个 / 单独开 `exerciseSeparate`）**已被取代**：2026-11-21 起改为设置 ›通用里的「同目录共用一个标签」（PDF / 习题 / 笔记各一个开关，`TabsModel.openShared`，见 `TODO.md`），`exerciseSeparate` 已删，存档里旧的 `exs:` 记录按普通习题标签恢复。范围键与侧栏树的规则不变。（2026-12-01 核对更正）
- **默认只用一个习题标签**（2026-10-11 用户定：「所有的练习题默认只在一个 tab，除非右键选择单独的 tab 打开，错题除外」）：
  - 侧栏点哪组题（全部 / 收藏 / 某本书 / 某一章）都在这个**公用标签**里换，不另开（`DocTabModel.isSharedExerciseTab`）。
  - 右键「在新标签页中打开」= 单独开一个（`exerciseSeparate`），之后点别的组不会换掉它；
    若那一组正开在公用标签里，就地把公用标签改成单独的（不开一个重复的），下次点别的组再新开公用标签。
  - **错题本**那一支另有自己的一个公用标签（`ExerciseScope.isMistakes`），不和上面那个混；错题本那一行右键没有这一项。
  - **错题本按书 / 按章展开**（2026-10-11 用户要的）：错题本那一行底下列出有错题的书，每本再按章节树展开（同书底下那棵，
    只留有错题的章节，数的是错题；`ExerciseSummary.mistakeChapters`，`exerciseChapterCounts` 多数一列 `SUM(wrong)`）。
    范围是 `wrongDocument(id)` / `wrongChapter(id, 路径)`，键 `wrong:doc:<id>` / `wrong:chap:<id>:<路径 JSON>`。
    点哪一级默认都在那一个错题标签里换；书 / 章两级右键也能「在新标签页中打开」。
  - **收藏也按书 / 按章展开**（2026-10-11 用户定，§9.5）：规则同错题本（只留有收藏的书 / 章节，数的是收藏；
    `ExerciseSummary.starredChapters`，`exerciseChapterCounts` 再多数一列 `SUM(starred)`）。范围 `starredDocument(id)` /
    `starredChapter(id, 路径)`，键 `starred:doc:<id>` / `starred:chap:<id>:<路径 JSON>`；和「收藏」本身一样在公用标签里换。
  - 已经有标签开着被点的那一组（单独的 / 错题本 / 公用的）→ 直接切过去。
  - 单独开的标签跨启动记得住（存成 `exs:<范围键>`）；改之前存下的几个习题标签恢复时只留第一个公用，其余算单独开的。

### 4.2 练习界面（`Sources/Window/Exercise/`，AppKit；题干 / 选项 / 解析用 Markdown 引擎只读渲染，红线 ② 那一处例外）

- 顶栏：进度 + 全部重做 + **只看没做过**（开关按钮，按下时高亮）+「练习 / 列表」切换。
  范围名只在窗口标题里（用户 2026-10-11 指出顶栏再写一遍是重复）；安卓顶栏没有窗口标题，范围名照旧写在习题页顶上。
  开关一换 = 按新条件重取一份快照、尽量停在原来那题。错题本那一支不显示这个开关（进了错题本的题一定做过）。
  - 2026-10-11 先做的是下拉框「全部 / 没做过 / 错题 / 收藏」，同日改成现在这样（§9.5）：「错题 / 收藏」两项和侧栏重复
    （「第二章的错题」既能点 错题本 › 书 › 第二章，也能点 书 › 第二章 再筛「错题」，开在不同标签里），
    在错题本里又分不出东西。现在「哪一组题」都在侧栏选，顶栏只管做题进度。
- **练习**：一次一题。题号 · 第几页 · 单选/多选；按钮：收藏、看原题、到 PDF 原页（`AppDelegate.showExerciseSource`：`show` + `jump`）。
  - 单选：点选项即判；多选：勾完点「提交」。键盘 A~H 选、Return 提交、←/→ 上一题 / 下一题。
  - 「上一题 / 下一题」**钉在练习页底部**、滚动区外面（2026-10-27 用户：「要固定位置，不能随着内容变化显示高度」——
    原先排在题目内容最后，每题高度不同、按钮跟着上下跳）。左右与题目那一栏对齐；安卓同样改了（`ExerciseScreen.navBar`）。
    （原先底下浮着标签栏时摆在它上面、经 `bottomInset` 让位；2026-11-28 标签改成系统窗口标签后这层让位已不需要，
    清理方案第 56 项删掉。）
  - 判完：正确项标绿勾、选错的标红叉（SF Symbols），显示解析；答错 → 进错题本。
    没有答案的题：记一次作答（`correct = NULL`），提示「这道题还没有答案」。
  - 错题本里练：判完多一个「移出错题本」。
  - **做过的题直接显示上次结果**（2026-10-11 用户定）：这一轮还没答、以前做过的题，一翻到就是判完的样子——
    上次选的勾上、对错标记、正确答案、解析，结果那行写「上次作答：A，错误。正确答案是 C。」，下面一行
    「那次的时间 · 共做 3 次，对 1 次」。想重答点「再做一次」（这一轮当没答过，库里记录不动）。
    「以前那次」= App 里练的最近一次；App 里没练过才拿书上的作答（结果那行写「书上的作答：…」）。
    书上那条不算「最近」：它的时间是导入那一刻，重导一次会盖过真正后做的练习。对错按现在的答案现判。
    代价（用户知情）：在错题本里练，每题都先看到答案，要先点「再做一次」。
  - **批量重做**（2026-10-11 用户要的）：顶栏「全部重做」= 当前这一组（范围 + 筛选）都当没答过、从第一题练起；
    列表多选右键「重做这 N 道题」= 选中里显示着作答的那几道，从其中第一道练起。和「再做一次」一样只管这一轮
    （App 开着期间），库里记录不动；退出重开后做过的题照旧显示上次结果。在错题本（或它底下某本书 / 某一章）里点
    「全部重做」就是重练错题。
- **列表**：一行一题（题号 / 题干一行纯文本 / 章节 / 页 / 题型 / **我的答案**（同练习页那一份，如「A（错）」）/
  作答次数与对错 / 收藏与错题标记），
  双击 = 从这题开始练；右键：收藏、移出错题本、**设置章节…**（同一本书里的题）、到 PDF 原页、删除。
- 题目集合在打开 / 切回标签时取一次快照（错题本里移出的题这一轮不会突然消失，下次进来才不在）；
  Agent 补了答案（`refreshExercises`）就地刷新当前题。
- **打开时停在哪一道**（2026-10-31，§13）：每次启动后第一次打开某一组 = 接着上次做的往下（`Exercise.resumeIndex`）；
  App 开着期间切回来照旧停在原来那题。

### 4.3 设置

本轮没有设置项。

## 5. 回收站 / 离线镜像 / 备份 / 安卓

- **回收站**：`TrashStore.documentTables` 末尾加 `exercise`、`exercise_attempt`（父在前），删文档时随文档归档；
  `exercise` 有级联子表，恢复用 `OR IGNORE`（同 `document` / `board_note` 的理由）。删习题新增一种条目
  `Trash.Kind.exercises`（`archiveExercises`）。`Counts` 加 `exercise`。
- **关联为同一文档**（`mergeDocument`）：`exercise.document_id` 跟着改到目标文档，否则会被级联删掉。
- **离线镜像**：~~本轮不进 `MirrorFp.specs`~~ → 2026-10-11 第二轮起进（§10.2）。
- **备份**：`VACUUM INTO` 整库，自动包含。
- **安卓**：`Schema.kt` 加同样 DDL、`VERSION = 20`；~~不读不写这两张表~~ → 两种模式都能练（§10）。

## 6. 代码落点

| 层 | 文件 |
|---|---|
| 存储 | `Store/LibraryStore.swift`（DDL + DAO）、`Store/LibraryModels.swift`（`LibExercise` / `LibExerciseAttempt`）、`Store/TrashStore.swift` |
| 纯逻辑 | `App/Exercise.swift`（payload 编解码 / 导入校验 / 去重键 / 判题，只依赖 Foundation） |
| 执行层 | `App/WorkspaceManager+Exercise.swift`、`App/WorkspaceManager+Trash.swift`、`App/TrashModel.swift` |
| 标签 | `App/DocTabModel.swift`、`App/TabsModel.swift` |
| 界面 | `Window/Exercise/*`（含 `ExerciseChapterPicker`「设置章节…」）、`Window/Sidebar/SidebarViewController.swift`、`Reader/Pane/ReaderPaneController.swift` |
| MCP | `MCP/MCPTools+Exercises.swift`、`MCP/MCPFacade+Exercises.swift`、`MCP/MCPTools.swift`（注册）、`MCP/MCPPageMarks.swift` + `MCPTools+Document.swift`（`render_page` 的 `include_marks`） |
| Agent | `skills/unireader-exercise-import/SKILL.md`、`Agent/AgentChat.swift`、`MCP/MCPServer.swift` |
| 安卓 | `android/…/local/store/Schema.kt`、`android/AGENTS.md` |

## 7. 验证

- `Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift`（156 项）：建表 / 导入校验（各种不合格输入）/ 去重更新不冲掉收藏与错题 / 判题 /
  作答记录与错题本规则 / 删文档级联 / 回收站归档与恢复 / `mergeDocument` 带走习题；第二批：目录查页 / 章节列回环 /
  章节范围与计数与建树 / 书上的作答只留一条 / 重判 / `user_answer`·`chapter` 校验 / 筛选 / 开发包老库补列；
  做过的题显示哪一次（App 里最近一次优先、书上的作答兜底、按现在的答案判）；错题本按书 / 按章（计数、建树、范围键回环）。
- 回归：`LibraryStoreSpikeTests` / `TrashTests` / `MirrorFpTests`（specs 不变）。
- `xcodebuild`（`build/dev`）；安卓 `assembleDebug`。
- 🔴 练习界面的手感 / 观感由用户实测。

## 8. 本轮不做

判断题；~~填空 / 解答题~~（2026-10-13 做了，§11）；~~平板（安卓模式1 / 网页）练习与离线镜像同步~~（安卓两种模式 + 离线镜像见 §10，网页采集页仍不做）；乱序 / 计时 / 正确率统计图表；
「连续答对 N 次自动移出错题本」（用户选了只能手动出）；页面上标出已识别的题（PDF 上的框）；~~题目笔记~~（2026-10-27 做了，§12）。

## 9. 实现记录（2026-10-10）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §9](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§9.1 与方案的出入 · §9.2 实测清单（用户） · §9.3 第二批：章节 / 书上的作答 / 筛选（2026-10-11） · §9.4 做过的题显示自己的答案（2026-10-11） · §9.5 侧栏管哪一组题，顶栏只留「只看没做过」（2026-10-11 第三次调整）

## 10. 安卓：模式1 + 模式2 + 离线镜像（2026-10-11 第二轮）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §10](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§10.1 共用的界面（`android/…/shared/exercise/`） · §10.2 模式1（平板本机打开工作区） · §10.3 离线镜像 · §10.4 模式2（平板连 Mac） · §10.5 代码落点（第二轮） · §10.6 实现记录与验证（2026-10-11）

## 11. 第三轮：填空题 + 主观题（2026-10-13，schema v21）

用户原话：「开始给习题练习识别做一下填空支持，以及主观题支持，主观题只提供参考答案，不对比正确，用户自己选答对了还是错了，
支持填写答案，支持手写（一个内置小画板）支持 agent 读取，然后 agent 可以判断用户答案。」

四条拍板（用户 2026-10-13 选的，都是推荐项）：

1. **填空能自动判就自动判**：每空规整后与参考答案（可给几种等价写法）一致 → 直接判对；有对不上的空 → 亮出参考答案，
   由用户点「对 / 错」。**不直接判错**——`1/2` 和 `0.5` 这类等价写法程序认不出。
2. **本轮只做 Mac**：安卓只同步表结构（`Schema.kt` v21 + 镜像列规格），平板上新题型只显示题干、提示到 Mac 上作答；
   平板上作答与手写放下一轮。
3. **练习页加「让 Agent 批改」按钮**：把题号这句话放进这扇窗 Agent 页的输入框（手写附成图片），用户自己点发送。
4. **后判的为准**：一次作答只留一个结论，Agent 判了覆盖自己判的（带评语），用户不同意可以再改判；判错照旧进错题本。

### 11.1 数据（v20 → v21，跨端契约）

- `exercise.kind`：`3` 填空 · `4` 主观题（`2` 留给判断题）。老版本 App 读到不认识的题型整行跳过，不会出错。
- `exercise.payload`（新键都可选，选择题的 payload 一个字节不变）：

  | 题型 | `answer` | 新键 |
  |---|---|---|
  | 填空 | 每空一个参考答案（按空的先后），空 = 还没有 | `blanks`：空数（没答案时靠它摆输入框）；`accept`：每空**另外**认可的写法（与 `answer` 等长，全空不写这个键） |
  | 主观题 | 恰一个元素：参考答案正文（Markdown + 公式），空 = 还没有 | — |

  填空的参考答案「要么每空都给、要么都不给」（MCP 校验）；`answer_source` 规则同选择题。
- `exercise_attempt` 表尾加三列（`addColumnIfMissing`，安卓 `ADD_COLUMNS` 同序；也是 `MirrorFp.specs` 的列序）：

  ```sql
  ink BLOB,                                -- 手写（ExerciseInk JSON），没写 = NULL
  judged_by TEXT NOT NULL DEFAULT '',      -- '' 程序判（或还没判）/ 'self' 自己判 / 'agent' Agent 判
  feedback TEXT NOT NULL DEFAULT ''        -- Agent 批改的评语（Markdown）
  ```

  `answer` 列：选择题照旧（键拼起来）；填空 = JSON 字符串数组（每空一格，没填的是空串）；主观题 = 写的文字。
  `correct` NULL 的含义扩成「还没判」（没答案没法判，或等自己判 / Agent 判）。
- 手写 `ExerciseInk`：`{"width":600,"height":280,"strokes":[{"width":2.6,"points":[[x,y,压感],…]},…]}`——
  **逻辑坐标**（宽恒 600，界面按实际宽度等比缩放；高随「加高」每次 +200，最多 1800），点是显式数组（红线 6）。
  一道题的笔画少，不走 v18 的二进制点集。
- **重判**（答案改了）：只重判 `judged_by = ''` 的作答（程序判的那部分）；自己判 / Agent 判过的保持原结论。
  填空原来程序判对的、答案改了对不上 → 回到「还没判」。
- 书上的作答（§2.4）照旧每题至多一条：填空走 `user_blanks`（每空一格）、主观题 `user_answer`（Agent 转写的文字），
  程序能判的判上，其余等自己判或 Agent 批改。

### 11.2 Mac 练习页

- 选项那一块换成作答区 `Window/Exercise/ExerciseFreeAnswerView`：
  - **填空**：每空一行「第 N 空 + 输入框」，回车跳下一空、最后一空回车 = 提交；交卷后锁住，对得上参考答案的空标绿勾，
    最终判错时对不上的标红叉。
  - **主观题**：多行输入框（`$…$` 写公式，随内容长高到 320 点），⌘Return 提交；交卷后换成渲染好的「你的作答」。（2026-12-09 起输入框换成 Markdown 引擎编辑区，见 §35）
  - **手写**（两种题型都有）：「手写」开关 → 笔 / 橡皮（整笔擦）/ 撤销 / 清空 / 加高 + 白纸小画板
    （`ExerciseInkPad`：鼠标 / 触控板按压感 0.5 画，数位板用真实压感）。开没开记在本机，下一题照旧。
  - 没交的输入按题存在 `ExerciseDeck.drafts`：翻到别的题、切标签再回来，写了一半的还在。（2026-12-09 起存在本机文件里，退出重开也在，见 §35）
  - 交卷后亮出参考答案（填空每空一行，另外认可的写法跟在后面）。
- 判题与结果那一行：程序判对 →「每个空都和参考答案一致，正确」；还没判 → 说清楚为什么、该怎么办
  （填空有空对不上 / 主观题请对照参考答案 / 还没有参考答案），下面 **「答对了」「答错了」**；判过的 → 「你判为… / Agent 判为…」，
  下面 **「改判为错误 / 正确」**。有 Agent 评语就在下面显示（Markdown）。做过的题照旧直接显示上次那次（§4.2），
  对错用库里记的（自己判 / Agent 判的没法现算）。
- **「让 Agent 批改」**（Agent 开着、这扇窗开了工作区才有）：`AgentPanelModel.prepare` 往这扇窗 Agent 页的输入框放一句
  「请批改我这道题的作答（第 N 题）：判断对错，并说明哪里需要改进。」，手写附成 PNG，题目 / 作答的 id 放进**隐藏上下文块**
  （`AgentChat.contextNotes`，随下一次发送带走）；Agent 页亮出来，用户点发送。
- 列表：「题型」列多「填空 / 主观题」；「我的答案」列填空显示 `2 / 1/2`、主观题显示正文一行、只手写的显示「手写」，
  还没判的标「（未判）」。

### 11.3 判定的规则（`Exercise.autoJudge` / `ExerciseDeck.judge` / `LibraryStore.judgeExerciseAttempt`）

- 填空的规整（`Exercise.normalizeBlank`，**只做肯定等价的变换**）：NFKC（全角转半角）、去掉 `$` 和全部空白、
  `\dfrac` / `\tfrac` → `\frac`、去掉 `\left` `\right` 与 `\,` `\;` `\!` `\ `、去掉句末标点；**不并大小写**
  （宁可交给人判，也不把错的判成对）。每空与「参考答案 + accept」任一个一致即对得上；全对得上 → 判对，否则还没判。
  只写在画板上的一律交给人判。
- 自己判 / Agent 判都是改**那一条作答**（`correct` + `judged_by`，Agent 还写 `feedback`）；自己改判时 Agent 的评语保留。
  判错的同一个事务进错题本；判对不移出（拍板 ③）。
- 这一轮答过的题，标签视图刷新时按库里的对错重读一遍（`ExerciseDeck.refreshRoundVerdicts`）：Agent 批改完、答案补上重判了，
  眼前的结果跟着变。

### 11.4 MCP（`MCPTools+Exercises` / `MCPFacade+Exercises`）

| 工具 | 层级 | 变化 |
|---|---|---|
| `import_exercises` | write | `type` 多 `fill` / `subjective`；填空给 `blanks: [{answer, accept}]`，主观题的参考答案写 `answer`；书上的作答：填空 `user_blanks`、主观题 `user_answer`；`options` 不再必填 |
| `list_exercises` | read | 每道题多 `blanks`、`user_blanks`、`ungraded`（还没判的作答次数）；主观题的 `answer` = 参考答案 |
| `update_exercises` | write | 同上可改 `blanks` / `user_blanks`；换了一类题（选择 ↔ 填空 ↔ 主观）时原来的选项 / 空 / 答案没另给就丢掉 |
| `list_exercise_attempts`（新） | read | 作答一览，新的在前：题干、参考答案（一行文字）、作答（文字 / 每空 + 每空对不对得上）、`has_handwriting`、对错与谁判的（`app` / `user` / `agent`）、评语；按 `exercise_ids` / `document_id` 缩小，`ungraded_only` = 只要还没判的填空 / 主观题 |
| `render_exercise_answer`（新） | read | 手写作答出 PNG（白底黑字，默认 1200 像素宽） |
| `grade_exercise_attempts`（新） | write | `[{attempt_id, correct, feedback}]`（≤50），整批先校验、一条不对就都不写；**选择题不收**（程序自己判）；没给评语 = 清掉旧评语 |

- 作答 id 同题目 id：完整或 8 位以上前缀（`LibraryStore.exerciseAttemptPage(prefix:)`）。
- 新的读工具加进自测 `mcpReadSchemas` 的调用清单（`render_exercise_answer` 要有手写作答，在跳过清单里写明了原因）。
- `MCPGuidance.server`（原 `MCPServer.instructions`）、Agent 面板上下文串（`AgentChat.exercises`）、`skills/unireader-exercise-import/SKILL.md` 都补了
  填空 / 主观题的导入写法与批改流程。

### 11.5 离线镜像 / 回收站 / 备份

- `exercise_attempt` 的 `MirrorFp.specs` 表尾加三列（Mac ↔ 安卓同序）。向量表 **#31 的编码与 fp 变了**
  （同一行在 10 列规格下多三个 NULL 列，`…1f031f001f001f00`），这是列规格本身变了，不是数据含义变了；新加 #32（主观题作答：
  手写 + Agent 判 + 评语）。⚠️ 旧版 App 借出的离线副本用新版同步时，作答行的基线指纹对不上 → 两边都算「改过」→ 按规则保留源盘，
  安卓本轮不改作答，所以不丢东西。
- 回收站 / 备份按列通用复制，自动带上新列（`TrashTests` 71 项照过）。

### 11.6 安卓（本轮只跟契约）

- `Schema.kt` v21（DDL 逐字 + `ADD_COLUMNS` 同序）、`MirrorFp.kt` 列规格、`MirrorFpTest` 向量 #31 / #32。
- 模式1 读得出 3 / 4 两种题（`LibraryStore.exercise`），`ExCard.kind` 带上题型；练习页显示题干 + 「填空题和主观题暂时请在 Mac 上作答。」，
  不能交卷（`LocalExerciseDeck.submit` 挡掉），不显示以前的作答。
- 模式2：Mac 照常在 `exDeck` 里发这两种题（`kind` 3 / 4），但**选项、答案、解析、作答、书上的作答一律不发**（`shown = 0`），
  `exAct` 0 交卷遇到这两种题丢掉。平板同上显示题干 + 提示。线格式没变（`PROTOCOL.md §4.9` 只补了 `kind` 的取值）。
- 下一轮：平板上作答 + 手写（模式1 本机画板；模式2 要扩协议把笔迹 / 文字发回 Mac）。

### 11.7 代码落点

| 层 | 文件 |
|---|---|
| 纯逻辑 | `App/Exercise.swift`（题型、payload 新键、`ExerciseResponse` / `ExerciseInk` / `ExerciseJudge`、`autoJudge` / `normalizeBlank` / `earlierResponse`、导入校验 `validateFree`） |
| 存储 | `Store/LibraryStore.swift`（v21 列、`judgeExerciseAttempt`、`exerciseAttemptPage`、统计多 `lastId` 等）、`Store/LibraryModels.swift`、`Store/MirrorFingerprint.swift` |
| 执行层 | `App/WorkspaceManager+Exercise.swift`（记作答返回 id、判一次作答、书上作答按题型） |
| 界面 | `Window/Exercise/ExerciseFreeAnswerView.swift`（新）、`ExerciseInkPad.swift`（新，含出图 `ExerciseInkRender`）、`ExercisePracticeView.swift`、`ExerciseDeck.swift`、`ExerciseListView.swift`、`ExerciseTabView.swift`、`Reader/Pane/ReaderPaneController.swift` |
| Agent | `Agent/AgentPanelModel.swift`（`prepare`）、`Agent/AgentChat.swift`（`draftRequest` / `contextNotes`）、`Window/AI/AgentChatNSView.swift`（输入框取走那句话） |
| MCP | `MCP/MCPTools+Exercises.swift`、`MCP/MCPFacade+Exercises.swift`、`MCP/MCPTools.swift`、`MCP/MCPServer.swift` |
| 平板下发 | `App/AppModel+Exercise.swift` |
| 安卓 | `local/store/Schema.kt`、`local/store/MirrorFp.kt`、`local/store/LibraryStore.kt`、`local/exercise/Exercise.kt` / `LocalExerciseDeck.kt`、`shared/exercise/ExModel.kt` / `ExerciseScreen.kt`、`pad/WireCodec.kt`、`res/values*/strings.xml` |

### 11.8 验证（2026-10-13）

- `Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift` 258 项全过（新加 90 项：题型、填空 / 主观题校验、payload 编码不影响老题、规整与判题、
  作答编解码、自己判 / Agent 判 / 改判、重判跳过人判过的、统计、作答一览、update 起点还原、老库补列）。
- `Tests/UniReaderTests/ExerciseFreeAnswerTests.swift`（新，离屏）48 项全过：画板（合成鼠标事件写 / 擦 / 撤销 / 清空 / 加高 / 只读）、出图、
  填空作答区（草稿回填、回车跳空与提交、交卷后锁住与对错标记、参考答案）、主观题作答区（手写开关、交卷后的显示）、子视图不重叠；
  出了浅色 / 深色样张自查过排版。
- 回归：`MirrorFpTests` 63 项、`TrashTests` 71 项、`LibraryStoreSpikeTests` 54 项全过；`MirrorApplyTests` 55 过 1 不过（就是 TODO 里那条
  「上次打开取了较晚的那个」，改动前就不过）。
- Mac Debug 编译通过、无新警告；安卓 `assembleDebug` 通过，JVM 单测 158 项全过（`ExerciseTest` 新加一组、`MirrorFpTest` 向量跟上）。
- 🔴 练习页整体、MCP 三个新工具、「让 Agent 批改」都没有在真 App 里跑过（不替用户实测），由用户实测。

### 11.9 实测清单（用户）

  30. 让 Agent 识别有填空题 / 计算题的几页 → 侧栏数对；列表「题型」列显示「填空 / 主观题」。
  31. 填空：每空一个输入框，回车跳下一空、最后一空回车提交；全对 → 直接判对、空旁绿勾；写成另一种写法（如 `0.5`）→
      显示参考答案，点「答对了 / 答错了」；判错进错题本。
  32. 主观题：多行输入框写公式，⌘Return 提交；交卷后看到渲染好的「你的作答」+ 参考答案；点「答对了 / 答错了」；「改判」。
  33. 手写：打开「手写」，鼠标 / 触控板 / 数位板写字、橡皮、撤销、清空、加高；下一题手写照开；交卷后画板只读显示。
      （已过时：§29 起小画板整个拿掉、改成每题一张草稿纸，练习页没有「手写」开关了，界面测试 `ExerciseFreeAnswerTests` 断言没有这个开关；本条不再验。）
  34. 写了一半翻到别的题再翻回来（或切标签再回来），输入和手写都还在。
  35. 「让 Agent 批改」：Agent 页亮出来，输入框里有那句话、手写附成图；点发送 → Agent 读作答、写回对错和评语 →
      练习页当场显示「Agent 判为…」和评语；不同意可以改判。
  36. 让 Agent「批改今天做的主观题」（不点按钮，直接在面板里说）→ 它用 `list_exercise_attempts ungraded_only` 找到并批改。
  37. 平板（模式1 / 模式2）：新题型只显示题干 + 「填空题和主观题暂时请在 Mac 上作答。」，选择题照常。
      （已过时：安卓模式1 后来已能作答填空题 §20、主观题 §23；模式2 仍只显示题干、不发答案（`ExerciseWire.entry`）。本条按原文不再验。）

## 12. 第四轮：题目笔记 + 重做上次做错的（2026-10-27，schema v22）

用户原话：「题目补充文字笔记（备注）：这样可以给错题补上笔记」「加一个 重做上一次做错的，这样可以继续做没有做对过的题，错题，
以及做过一次正确的就可以不做」。

三条拍板（用户 2026-10-27 选的，都是推荐项）：

1. **挑「最近一次是错的」**：看每道题最近一次的结果（就是练习页上显示的「上次作答」）——错的进、对的不进。
   答对一次下次就不再出现；答对过、后来又做错的也会进来。还没判对错的（主观题等自己判、题目没答案）不算错。
   （另一个选项是「从来没答对过」，没选。）
2. **本轮只做 Mac**：安卓只跟表结构（`Schema.kt` v22）+ 离线镜像把笔记带过去；平板上看不到笔记、没有这个开关，放下一轮。
3. **笔记判完才显示**（同解析）：作答之前不显示，免得重做错题时笔记先把答案剧透了。

### 12.1 题目笔记

- **数据**：`exercise` 表尾加一列 `note TEXT NOT NULL DEFAULT ''`（`addColumnIfMissing`，安卓 `ADD_COLUMNS` 同序；也是 `MirrorFp.specs`
  的列序）。一道题一段，Markdown + `$…$`，空串 = 没写。和收藏 / 错题一样是**用户状态**：`upsertExercise` 的 `ON CONFLICT` 不碰它，
  Agent 重导题目冲不掉；只经 `LibraryStore.setExerciseNote` 写（同时改 `updated_at`，离线镜像按它取新）。
- **练习页**（`Window/Exercise/ExerciseNoteView`）：判完后在解析下面——~~没写过只有「添加笔记」；写过是「笔记」标题 + 渲染好的笔记 +
  「编辑笔记」。编辑 = 多行输入框（随内容长高到 320 点）+「完成」~~。
  🔴 **2026-12-02 改成所见即所得、写入即保存**（用户：「练习题的 Notes 也需要开所见即所得」「移除保存按钮，写入即保存」）：
  「笔记」标题 + Markdown 引擎的编辑区（同整页笔记，边写边按排版显示公式、列表、加粗），随时点进去就写，没写过时框里是提示文字；
  三个按钮（添加 / 编辑 / 完成）和「渲染 ↔ 纯文字输入框」两种样子都去掉。编辑区随内容长高（72~360 点），再多框内滚。
  **停手 0.8 秒存一次**（没变不写，只多了空白不算变）；换题、「再做一次」、切走标签 / 关窗、退出 App 时都先存下；
  Esc = 存下并把键盘焦点还给练习页。同一道题库里的笔记变了（Agent 改了）：本地没有没存的输入就换上库里的，有就以本地为准。
  没有「取消」——字已经存了，改回去用 ⌘Z。离屏测试 `Tests/UniReaderTests/ExerciseNoteTests.swift`（项数以测试输出为准）。
  现状：**删空了例外**（用户 2026-12-07：「存空的时候需要手动点保存，这样也保险一些」）——删空不自动存，标题右边出「保存空笔记」按钮，点了才存（`ExerciseNoteView.saveEmptyButton`）。
- **列表**：多一列「笔记」（一行），同练习页的规则——显示着作答的题才露出笔记，「重做上次做错的」里还没重做的题这一列是空的。
- **MCP**：`list_exercises` 每道题多 `note`（没写就不带这个键）；`update_exercises` 可以给 `note`（整段替换，空串 = 删掉），
  说明里写明**只在用户要求时写**（`MCPGuidance.server`（原 `MCPServer.instructions`）、Agent 面板上下文串、`skills/unireader-exercise-import/SKILL.md` 同）。
  `import_exercises` 不收它。写入经 `WorkspaceManager.saveExercise`：笔记变了另调 `setExerciseNote`。
- 它和 PDF 上的文字笔记（批注，`note` 表）是两回事：界面上叫「笔记」，练习页那一块的标题英文键是 `Notes`
  （`Add Note` / `Note` 已被批注占用、中文是「添加批注」「批注」）。

### 12.2 重做上次做错的

- **规则**（`Exercise.lastResultWrong`，纯函数，spike 覆盖）：选择题看 `earlierAnswer(stats).correct == false`，
  填空 / 主观题看 `earlierResponse(stats).correct == false`——和练习页挑「上次作答」是同一份规则（App 里练的最近一次优先，
  没练过才看书上的作答；选择题按现在的答案现判）。
- **筛选值** `ExerciseFilter.lastWrong = 4`（`2` / `3` 是去掉的错题 / 收藏，不许再分配）。`includes` 改成收这道题的统计。
- **顶栏**：「全部重做」右边多一个开关「重做上次做错的」（按下时高亮），与「只看没做过」至多开一个（同一个 `ExerciseDeck.filter`）。
  **哪一组都有**，错题本里也有——错题本里的题只能手动移出，所以里面有答对过的；开这个开关正好挑出还没做对的。
  这一组里一道上次做错的都没有时它是灰的（开着时总能关）；提示里写这一组有几道。
- **开 = 重做一轮**（`ExerciseDeck.startLastWrongRound`）：按此刻的统计重挑一遍，这一轮在它们上答过的清掉，切到练习页、从第一道练起。
  开着时以前的作答一律不显示（`answer(for:)`），所以挑出来的都等着重新作答。这一轮答对的照旧留在眼前（不会突然消失），
  下次再挑就不在了。开着时点「全部重做」= 再挑一遍（不把这一轮答对的拉回来）。关掉 = 回到全部，这一轮答的照旧显示。
- 只管 App 开着期间（同「全部重做」）；退出重开后开关是关着的。
- **平板**：`exDeck.filter` 可能发 `4`；老平板只认 `1`，按「全部」显示开关状态，看到的是同一份挑出来的题（`PROTOCOL.md §4.9`）。
  平板发 `exAct` 4 带 `0` / `1` 照旧，会把 Mac 这边的开关一起关掉。

### 12.3 代码落点

| 层 | 文件 |
|---|---|
| 存储 | `Store/LibraryStore.swift`（v22 列、`setExerciseNote`、`upsertExercise` 不碰笔记）、`Store/LibraryModels.swift`、`Store/MirrorFingerprint.swift` |
| 纯逻辑 | `App/Exercise.swift`（`Exercise.note`、`lastResultWrong`、`ExerciseFilter.lastWrong`） |
| 执行层 | `App/WorkspaceManager+Exercise.swift`（`setExerciseNote`、`saveExercise` 带笔记） |
| 界面 | `Window/Exercise/ExerciseNoteView.swift`（新，离屏测试 `Tests/UniReaderTests/ExerciseNoteTests.swift`）、`ExercisePracticeView.swift`、`ExerciseDeck.swift`、`ExerciseTabView.swift`、`ExerciseListView.swift` |
| MCP / Agent | `MCP/MCPTools+Exercises.swift`、`MCP/MCPFacade+Exercises.swift`、`MCP/MCPServer.swift`、`Agent/AgentChat.swift`、`skills/unireader-exercise-import/SKILL.md` |
| 安卓 | `local/store/Schema.kt`（v22）、`local/store/MirrorFp.kt`、`MirrorFpTest`（向量 #30 改 / #33 新） |

### 12.4 验证（2026-10-27）

- `Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift` 280 项全过（新加 22 项：笔记列新建能写 / 重导不冲掉 / `setExerciseNote` 改 `updated_at` / 删掉 /
  老库补列；「上一次的结果是错的」各种情形：没做过、错、错后对、对后错、只有书上的、书上错练对、没答案、答案改了、主观题判错 / 没判 / 判对、
  库里真记几次作答；筛选值 0 / 1 / 4）。
- `Packages/UniReaderKit/Tests/UniStoreTests/MirrorFpTests.swift` 64 项全过；向量 33 → 34 条：**#30 的编码与 fp 变了**（同一行在 15 列规格下多一个 NULL 列，
  末尾多 `1f00`），这是列规格本身变了，同 §11.5 的 #31；新加 #33（写了笔记的那一行）。⚠️ 旧版 App 借出的离线副本用新版同步时，
  `exercise` 行的基线指纹对不上 → 两边都算「改过」→ 按 `updated_at` 取新，内容一样，不丢东西。
- `Tests/UniReaderTests/ExerciseNoteTests.swift`（新，离屏）26 项全过：三种样子、边写边存（停手 0.8 秒存一次、没改不再存）、正在写时库里变了不动输入框、
  「完成」/ Esc / 换题（按原来那道题的 id 存）/ 失去焦点 / 离开窗口都先存下、只写空白不存、输入框随内容长高、排版不重叠；
  出了浅色 / 深色样张自查过（离屏截图画不出公式图，位置是留出来的）。
- Mac Debug 编译通过、改动的文件没有新警告；回归 `TrashTests` 71 项、`LibraryStoreSpikeTests` 54 项全过，`MirrorApplyTests` 55 过 1 不过（TODO 里那条老的）。
- 安卓 `assembleDebug` 通过，JVM 单测 158 项全过（`MirrorFpTest` 列表 + 向量 #30 / #33 跟上）。
- 🔴 练习页的笔记、顶栏开关都没有在真 App 里跑过（不替用户实测），由用户实测。

### 12.5 实测清单（用户）

  38. 做完一道题（或翻到做过的题）：解析下面是「笔记」+ 编辑框；点进去写几行（含 `$…$` 公式），公式和列表边写边排好；
      停一下就存了（没有保存按钮）；写到一半直接翻下一题 / 切标签再回来，写的还在；Esc 后 ← → 能翻题。（2026-12-02 改）
  39. 没作答的题（或点了「再做一次」）看不到笔记；列表「笔记」列只在显示着作答的题上有字。
  40. 让 Agent「给这道错题写个笔记」→ 它用 `update_exercises` 的 `note` 写，练习页当场显示；Agent 重导题目后笔记还在。
  41. 顶栏「重做上次做错的」：按下 → 只剩上次做错的题、都能重新作答、从第一道开始；答对几道后关掉再按一次 → 答对的不在了；
      和「只看没做过」互斥；一道错题都没有时是灰的；错题本里也有这个开关。
  42. 开着「重做上次做错的」点「全部重做」→ 重新挑一遍（这一轮答对的不再出现）。
  43. 平板（模式2）开着同一组：Mac 按下开关后平板看到的也是挑出来的那几道、都等着作答；平板点「只看没做过」会把 Mac 的开关一起关掉。

## 13. 打开一组题时停在哪一道（2026-10-31，Mac + 安卓模式1）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §13](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§13.1 规则（`Exercise.resumeIndex`，纯函数，两端逐条相同） · §13.2 代码落点 · §13.3 验证（2026-10-31） · §13.4 实测清单（用户）

## 14. 章节怎么分：Agent 先问、侧栏能移除（2026-10-31，Mac）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §14](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§14.1 三种分法 · §14.2 `import_exercises` 的 `chapters` · §14.3 侧栏：移除 / 恢复 · §14.4 叫法 · §14.5 安卓 / 服务器 · §14.6 代码落点 · §14.7 验证（2026-10-31） · §14.8 实测清单（用户）

## 15. Agent 收藏 / 取消收藏（2026-10-31，Mac）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §15](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§15.1 代码落点 · §15.2 验证（2026-10-31） · §15.3 实测清单（用户）

## 16. 侧栏「已做 / 共」+ 改动时侧栏不跳回顶上（2026-10-31，Mac）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §16](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§16.1 已做 / 共 · §16.2 侧栏滚动位置 · §16.3 验证（2026-10-31） · §16.4 实测清单（用户）

## 17. 答对自动下一题（2026-11-02，Mac + 安卓两种模式）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §17](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§17.1 实测清单（用户）

## 18. 安卓：做题进度 + 手机上刷题的排版（2026-11-02，安卓两模式）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §18](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§18.1 进度 · §18.2 手机排版（视图宽 < 600dp 时用紧凑排法，随转屏 / 分屏切换，平板不变） · §18.3 验证 · §18.4 实测清单（用户）

## 19. 题目标签（2026-11-02，schema v24）

用户要求（原话）：「支持给题目添加 tag，比如真题 tag 等等，自由添加」。

- 存哪：`exercise` 表尾加 `tags TEXT NOT NULL DEFAULT ''`（JSON 字符串数组，同 `chapter`；空串 = 没有），列序在 `note` 后面。
  🔴 三端契约：Mac `LibraryStore` / 安卓 `Schema.kt` + `MirrorFp.kt` / 离线镜像 `MirrorFp.specs` 同序；标签改动也改 `updated_at`，按它取新。
  镜像向量 #30 / #33 随列规格变，新加 #35；安卓 `MirrorFpTest` 6 项通过。本轮安卓只建列，平板界面不显示、不筛选。
- 规整（`ExerciseTag.clean`）：去首尾空白、折叠内部空白、不分大小写去重（留先写的）、单个最长 30 字、最多 20 个。
- 写入：`upsertExercise` 的 `ON CONFLICT` 带 `tags`（所以调用方必须带着原标签写，`saveExercise` 用的是读出来的整行）；
  `WorkspaceManager.importExercises` 里 `d.tags` 给了就**并进**已有标签（不冲掉用户加的），没给就沿用；
  `setExerciseTags(ids:_:mode:)`（替换 / 添加 / 移除）一批一个事务，写完 `exercisesChanged()`。
- MCP：`import_exercises` 每题 `tags`（并入）；`update_exercises` `tags`（整组替换）；`list_exercises` 新参数 `tag`，每题输出 `tags`。
- 界面：练习页顶行「标签」按钮（显示前两枚 + `+N`，点开 `ExerciseTagEditor`：`NSTokenField`，候选 = 这一组已有标签）；
  列表多一列「标签」，右键「编辑标签… / 添加标签… / 移除标签…」（单选 = 整组编辑，多选 = 并入 / 移除）；
  顶栏「全部标签」下拉（这一组有标签才显示）→ `ExerciseDeck.tagFilter`，和「只看没做过 / 重做上次做错的」叠加生效。
  平板开着同一组题时看到的是筛完的题（筛选值不上线）。
- 验证：`Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift` 329 项、`Packages/UniReaderKit/Tests/UniStoreTests/MirrorFpTests.swift` 67 项、`AgentContextTests` 版本号跟到 24；Mac Debug 编译通过。
  🔴 界面手感由用户实测。


## 20. 安卓：填空题作答（2026-11-04，模式1）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §20](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。

## 21. 安卓：重做上次做错的 + 手机上两个开关直接可点（2026-11-10，安卓两模式）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §21](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§21.1 实测清单（用户）

## 22. 安卓：题目笔记 + 删题（2026-11-10，模式1）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §22](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§22.1 实测清单（用户）

## 23. 安卓：主观题打字作答（2026-11-10，模式1）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §23](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§23.1 实测清单（用户）

## 24. 选择题也能手写演算（2026-11-10，Mac）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §24](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§24.1 实测清单（用户）
> 现状：本节的选择题手写演算已随小画板一起拿掉（§29 改成每题一张草稿纸），§24.1 实测清单第 97、98、99 条已过时、不再验（条目号保留）。

## 25. 原题区域：自己框（2026-11-12，Mac）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §25](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§25.1 实测清单（用户）

## 26. 跨页的题：原题跨几页（2026-11-12，Mac + 安卓模式1）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §26](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§26.1 实测清单（用户）

## 27. Agent 查看 / 打开 / 处理练习页上的题（2026-11-12，Mac）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §27](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§27.1 实测清单（用户）

> 2026-12-12：练习页链接改成短写法（`wsid` + 题 id 前 8 位）、加 `redo` 参数，错题从链接打开默认不显示以前的作答——见 `URL-SCHEME-PLAN.md §7`。

## 28. 平板模式2 上的演算草稿（2026-11-14 方案，**已作废，改成 §29**）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §28](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§28.1 现状 · §28.2 要定的三件事（括号里是推荐） · §28.3 按甲做的改动 · §28.4 按乙做的改动

## 29. 每道题一张草稿纸（2026-11-14，Mac + 平板模式2）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §29](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§29.1 数据（不改表结构） · §29.2 Mac · §29.3 平板模式2（不改协议） · §29.4 验证 · §29.5 实测清单（用户）

## 30. 原题区域：只显示后面某页 / 缩放框选 / 严格按框（2026-11-14，Mac + 安卓模式1）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §30](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§30.1 实测清单（用户）

## 31. 清除做题记录（2026-11-15，Mac + 安卓模式1）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §31](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。
> 小节：§31.1 Agent 清除做题记录（MCP `clear_exercise_records`，2026-11-28，Mac + 安卓 Agent）

## 32. 英语阅读理解 / 完形填空 + 题目上的高亮（2026-11-16，schema v27，Mac + 安卓模式1）

用户原话：「做一下几种特殊题型的支持：1. 英语阅读理解 2. 英语的完形填空……除此之外支持我手动给题目做一些标记，以及给选项做一些标记
（作答后添加，重新作答不显示），这就要求允许选中选择题的选项了，一般来说，目前只需要高亮这一个标记就好」。
用户定（问答）：① 标记 = **选中一段文字高亮**（题干 / 文章 / 选项都行），不是整条选项标记；② 「再做一次」时高亮藏起来，**这一次判完照旧显示原来的**；
③ 阅读理解排版 = **左文章、右题目**（窗口窄时上下排）；④ 这一轮做 **Mac + 安卓模式1**。

### 32.1 数据

- **题型不加新的**：阅读理解 / 完形填空 = 「一篇文章 + 几道普通单选（或多选）题」。每道题各自记对错、进错题本、收藏、统计，原有规则全部照用。
- **文章放每道题的 payload 里**（各带一份相同的，不加表）：`"passage": {"id", "type": "reading" | "cloze", "title"?, "text"}`；
  同一篇文章按 `(document_id, passage.id)` 认（`Exercise.passageKey`）。老版本不认这个键 → 当普通题显示。
  文章坏了当没有，题目照样读得出。
- **完形填空**：正文里每个空写成 `{{21}}`（花括号里是书上印的空号，1~8 个非空白字符）；每空一道单选题，payload 多一个 `"blank": "21"`，
  题干可以空（列表里显示成「(21) 选项 / 选项」）；没题号时题号 = 空号（去重靠它）。`blank` 只在完形填空的题上才认。
- **高亮 = 用户状态**，`exercise` 表尾加一列 `marks TEXT NOT NULL DEFAULT ''`（v27）：JSON 数组 `[{"field","nth","text"}]`（键按字母序），
  `field` = `stem` / `passage` / `option:A`。按**显示出来的文字**记：哪几个字、是这一块里第几处同样的字；不记字符位置，题目重导后那几个字还在就还能找到。
  两端各按自己排出来的字找（纯文字两端一样；带公式的那几处可能对不上，找不到就不显示）。重导题目（upsert）不动它；改高亮改 `updated_at`。
  🔴 三端契约：Mac `LibraryStore` / 安卓 `Schema.kt`（`VERSION = 27` + `ADD_COLUMNS`）/ 离线镜像 `MirrorFp.specs` 同序；镜像向量 #30 / #33 / #35 随列规格变，新加 #40。
- 文章里的高亮也记在**当前这道题**上：文章是几道题共用的，但每道题判完划的是这道题的依据，翻到别的题显示那道题自己的。

### 32.2 导入（MCP）

- `import_exercises` 顶层 `passages: [{id, type, title, text}]`，每道题 `passage: "<id>"`（完形填空另可给 `blank`，默认 = `number`）。
  校验：文章 id / 正文不能空、正文 ≤ 30000 字、完形填空至少一个空；完形填空的题必须是选择题、空号必须在正文里。
  再发一次同一篇文章 = 换正文：这篇文档里这篇文章的其它题跟着换（`WorkspaceManager.syncPassages`）。
- `update_exercises` 的 `passage`（整篇；`{}` = 拿出文章）/ `blank`；改了正文、标题，同一篇的其它题跟着改。
- `list_exercises` 每题只给 `passage: {id, type, title}` + `blank`，全文在顶层 `passages`（每篇一份）；`get_current_view` 当前那道题给全文。
  每题多一个 `marks`（只读：Agent 讲解时可以参考，改不了）。
- Agent 说明：`skills/unireader-exercise-import/SKILL.md` 流程第 4 步、`AgentChat` / `MCPServer` 的说明各加一句。全工作区搜索：文章随第一道题进索引一次。

### 32.3 Mac 练习页（`ExercisePracticeView`）

- 带文章的题：文章单独一栏、自己滚动（总宽 ≥ 820 时在左占一半，否则在上占 42%）；底部「上一题 / 下一题」只在题目那一栏下面。
  同一篇的题之间翻页文章不动（换了一篇才滚回顶上）。
- 完形填空：空号显示成可点的 **(21)**（`exblank:21` 链接，点了跳到那一空的题）；当前这一空底色标出来（强调色）；做过的空后面接上选的词
  （这一轮答的，或显示着的以前那次）。题干空着就不显示；顶行写「第 21 空 · 完形填空」。列表的「题型」一列写「阅读 / 完形填空」。
- 高亮：判完之后在题干 / 文章 / 选项正文里选中一段，右键「高亮」；选区碰到已有的高亮（或右键点在高亮上）多一项「去掉高亮」。
  没判时右键没有这两项、选项整行仍是点选；判完选项正文可以划选（`ExerciseOptionRow.hitTest` 锁住时放行给正文）。
  底色：用户高亮 = 系统黄 40%，当前空 = 强调色 28%。实现：`StaticMarkdownView.highlights`（按 `plainText` 里第几处找、上背景色，不改字、不重排）
  + `selectionMenu`（右键菜单多给的项）；上色由引擎做（`canvas.setHighlights`）。
- 平板模式2 没做文章一栏（线格式没改），Mac 发给平板时把文章拼进题干（`ExercisePassage.inlined`：标题 + 正文 + 分隔线 + 题干，当前空 `==(21)==`），
  平板上能看能做；模式2 没有高亮。

### 32.4 安卓模式1（`shared/exercise/ExerciseScreen` + `ExMarks`）

- 数据：`ExPassage` / `ExMark`（`local/exercise/Exercise.kt`，逐条照 Mac），`LibraryStore.setExerciseMarks`；界面只认 `ExCard` 的新字段
  （`passageKey` / `passageCloze` / `passageTitle` / `passageText` / `blank` / `marks`），操作走 `ExHost.canMark` / `setMarks`（只有模式1）。
- 排版同 Mac：`practiceSplit` 宽 ≥ 820dp 左右、否则上下（42%）；完形填空点文章里的 (21) 跳题（按点到的字认，不靠链接）。
- 高亮：判完后题干 / 文章 / 选项正文可以长按选中，系统浮出的菜单多「高亮」/「去掉高亮」两项（选区碰到已有高亮时才有后者）；底色同 `==高亮==` 的荧光黄。
  没判时正文不能选（点选项正文 = 点选）。

### 32.5 验证（2026-11-16）

- Mac：`Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift` 新增两节（共 422 项全过）；`MirrorFpTests` 76 项、`LibraryStoreSpikeTests` / `SyncWireSpikeTests` / `agent-context` / `agent-memory` / `schedule` 全过；
  `MirrorApplyTests` 有 1 项「上次打开取了较晚的那个」失败——改动前的代码上同样失败（测试里写死了日期），与本次无关。Debug 编译通过。
- 安卓：JVM 单测全部 252 项通过（`ExerciseTest` 新增 `passage` / `marks`，`MirrorFpTest` 向量跟上 #40）；插桩 `ExerciseStoreTest` 6 项在 Pad 6 上全过（新增「题目上的高亮」）；assembleDebug 通过。
- 🔴 视图层没有自动测试，观感与手感由用户实测。

### 32.6 实测清单（用户）

1. 让 Agent 导一篇阅读理解（文章 + 5 道题）、一篇完形填空（20 空）。练习页文章在左、题目在右；窗口拖窄后变成上下排。
2. 阅读理解第 1 → 2 题，文章不动；换到下一篇文章时滚回顶上。
3. 完形填空：当前空有底色；做完一空，文章里那一空后面出现选的词；点文章里别的空号跳到那一题。
4. 判完后选中题干 / 文章 / 选项里的几个词 → 右键「高亮」→ 变黄；再选中那段 → 右键「去掉高亮」。没判的题右键没有这两项、点选项正文仍是作答。
5. 「再做一次」→ 高亮看不见；重新答完 → 原来的高亮回来。翻到同一篇文章的另一道题，显示的是那道题自己的高亮。
6. 安卓模式1 同样走一遍 1~5（长按选中文字，菜单里有「高亮」）；Mac 上划的高亮同步到平板后位置一致（纯文字处）。
7. 平板模式2 打开这组题：题干里先是文章、分隔线下面是题目，当前空用荧光底标出。

## 33. 习题可以不关联 PDF + 分组（2026-11-16，schema v28 不改表，Mac + 安卓）

用户原话：「做一下允许习题不和 pdf 关联」。问答定下来的：① 分组——「分组就是直接创建一个分组不可以吗？」→ **分组就是一个名字**
（同书库里给 PDF 分组：`document.group_name` 也只是个名字），不加表；② 三样都要：**Agent 导入时可以不给 PDF**、
**已有的题能解除关联**、**删除 PDF 时保留它的题**；③ 这一轮做 **Mac + 安卓**。

### 33.1 数据（不改表）

- 不关联 PDF 的题 = `exercise.document_id IS NULL`（这一列从 v20 起就可空）；`page` 也空；payload 里没有 `region` / `next_regions` /
  `skip_pages`，`figure` 恒为假（没有 PDF 就没有原题图）。
- **分组 = 章节路径的第一级**：`chapter = ["2024 英语一", "阅读 Text 1"]` → 分组「2024 英语一」、里面的小节「阅读 Text 1」；
  `chapter` 空 = 没分组。分组不单独存——里面没有题了它就不在了；改名 = 这一组题的第一级一起换；新名字已有 = 并进那个分组。
  🔴 没选「新增题集表」：那要 schema 加表、Mac / 安卓 / 离线镜像 / 服务器同步全跟着改，而用户要的只是「一个能放题的名字」。
- **范围**：不关联 PDF 的那一支在 `ExerciseScope` 里占一个固定的「文档 id」`ExerciseScope.looseId = "-"`（文档 id 都是 UUID，撞不上；
  不含冒号）。`.chapter("-", ["分组", …])` = 一个分组（或它底下的小节）、`.chapter("-", [])` = 没分组的那些、`.document("-")` = 全部不关联 PDF 的题；
  错题本 / 收藏底下是 `wrongChapter("-", …)` / `starredChapter("-", …)`。范围键照旧（`chap:-:["分组"]`），所以标签页恢复、平板模式2 的
  `exGroups` / `exOpen`（范围键原样过线，平板不解析）、侧栏拖动排序都不用改格式。
  `scope.documentId` 对这一支返回 nil（「这本书还在不在」的那几处检查自然放行），原样的那个 id 用 `scope.ownerId`；题目那边对应 `Exercise.ownerId`。
  🔴 安卓 `ExScope.LOOSE_ID` 同值。
- 库里三条计数（`exerciseCounts` / `exerciseChapterCounts` / `exerciseDoneCounts`）把 `document_id` 为空的记在 `"-"` 底下
  （`COALESCE(document_id, '-')`，原先是滤掉）。
- **去重**：只在同一个分组里比（分组 + `section` + 题号；没题号比规整后的题干）——别的分组里题号一样的不是同一道。
- **文章**（§32）按「分组 + 文章 id」认（`passageKey`），`syncPassages` 只换同一个分组里的。
- **练习顺序**：书在前，不关联 PDF 的题在后；它们自己按章节路径逐级比名字（同侧栏那棵树：没页码可排），没分组的最后（`Exercise.looseOrdered`）。

### 33.2 版本号 v28：只为新旧版本不混着同步

删文档 / 解除关联时题目留下，这在同步上有一个坑：一批改动里同时有「删文档」和「这道题改成不关联」，`MirrorApply.write` 是先删后插——
一删文档，题和它的作答跟着外键级联删掉；题这一批里会再插回来，**作答不在这一批里、就此丢了**，下一轮还会被当成「这边删了」推给别的设备。

- 改法：`MirrorApply.write` 最前面加一步——这一批里要删的文档，先 `UPDATE exercise SET document_id=NULL WHERE document_id=?` 把题摘下来
  （Mac 客户端、服务器共用这一份；安卓 `MirrorApply.kt` 照抄）。这一批里没带上的题（对面比较旧）也因此留下，下一轮按 `updated_at` 收敛。
- 老版本没有这一步，所以 **`schemaVersion` 27 → 28**（不改表）：服务器要求推送方版本号与自己相同，新旧版本混不到一起。
  🔴 Mac、安卓、服务器要一起升级。
- 2026-12-05 补（清理方案 P0-35）：另一边**后改**的题（这一批里它那行还指着已删的书）原来被当孤儿跳过，作答跟着跳过；
  离线副本合并完基线按副本重算，副本里这些作答下一轮被当成「源这边删了」静默删掉。现在 `MirrorApply.write` 把指着已删的书的题
  **摘下来照写**（只把 `document_id` 置空，同上一步），`livingExercises` 把它算活着、作答照写；服务器存进去的跟推上来的不一样时回
  `keptServer` 并把摘下来的那份带回去（客户端一轮收敛）。不改表、不升版本：新旧版本混着同步不会多出新问题，只是旧版本那一侧还有原来的毛病。
  **安卓 `local/mirror/MirrorApply.kt` 的 `livingExercises` 与写入同一处要跟着改**（安卓那一轮）。

### 33.3 三样功能

- **Agent 导入不给 PDF**：`import_exercises` 加 `group`（分组名，必填非空、≤ 80 字；与 `document_id` 二选一）。每道题不用给 `page`；
  `region` / `next_regions` / `has_figure` 不收；`chapter` 是分组里面的小节；`chapters` 不用。返回里 `group` 代替 `document_id`。
- **解除关联**（`WorkspaceManager.detachExercises`，纯函数 `Exercise.detached(group:)`）：进一个**以书名命名的分组**、原来的章节接在分组名后面；
  页码、原题框去掉；题目、作答、收藏、错题本、笔记、标签、高亮都不动。入口：习题列表右键「解除与 PDF 的关联…」（先确认，接不回去）、
  MCP `update_exercises` 给关联着 PDF 的题传 `group`（说明里写了只在用户要求时做）。
- **删 PDF 不删题**（`trashDocument`）：归档 → 解除这本书全部题的关联 → 删文档。归档在前：归档失败时什么都没动。
  删除确认框不再把习题数进「会删掉的东西」，另起一行说题会留下、去了哪。安卓 `Trash.deleteDocument` 同（`LibraryStore.detachExercises`：
  只改 `document_id` / `page` / `chapter` / `updated_at`，不重写 payload——留着的原题框没有文档时各处都不用）。
  ⚠️ 从回收站恢复那篇 PDF：题不会自动接回去（快照里那几道题 id 已存在、`OR IGNORE` 跳过）；用户把这些题删了之后再恢复 PDF，题会随快照回来。

### 33.4 Mac 界面

- 侧栏「习题」：书后面每个分组一行（图标 `folder`，按名字排；能和书一起拖动排序），展开是章节树；没分组的题末尾一行「未分组」。
  错题本 / 收藏底下同样接在书后面。分组行右键「重命名分组…」（开着这个分组的习题标签跟着换，`TabsModel.exerciseGroupRenamed`）。
- 习题列表右键：选中的都不关联 PDF → 「移到分组 ›」（现有分组 / 新建分组… / 移出分组）；有关联着的 → 「解除与 PDF 的关联…」。
  「设置章节…」只给关联着 PDF 的题（下拉框列的是那本书的目录）。
- 练习页：没有 PDF 的题「原题」「到原页」两个按钮是灰的（原先没页码的题就是这样）。链接 / MCP 只给一道题时打开它那个分组（`Exercise.homeScope`）。

### 33.5 MCP

对外**分组名和章节分开给**（库里分组名是章节第一级，Agent 不用知道）：

- 每道题：不关联 PDF 的多一个 `group`（`""` = 没分组），`chapter` = 分组里面的小节；没有 `document_id` / `page`。
- `list_exercises`：加 `group`（只列这个分组，`""` = 没分组的；`chapter` 是分组里面的小节）；返回多 `groups`（现有分组名）、`group`。
  `all_documents` 照旧包含不关联 PDF 的题。
- `update_exercises`：`group`——不关联 PDF 的题 = 挪到那个分组（`""` = 拿出分组）；关联着 PDF 的题 = 解除关联并放进去（不能是空串）。
- `open_exercises`：加 `group`；只给一道不关联 PDF 的题 = 开它那个分组。`get_current_view` 的 `scope` 多 `group`。
- 说明：`MCPGuidance.server`（原 `MCPServer.instructions`）、`AgentChat` 的习题说明、`skills/unireader-exercise-import/SKILL.md`「不来自 PDF 的题」一节各加了一段。

### 33.6 安卓

- 模式1：`ExScope.LOOSE_ID` / `ownerId` / `isLoose` / `loosePath`、`Exercise.ownerId` / `group` / `passageKey`、`ExGroupNode.build` 的分组行
  （`looseGroups`）、三条计数、`LocalExerciseDeck.read` 的顺序（`ExScope.looseOrdered`）、标题（`ExerciseController.scopeTitle`）——逐条照 Mac。
  能看、能练；**解除关联 / 移到分组 / 分组改名的入口本轮只在 Mac**。平板 Agent 的 `open_exercises` 只给一道不关联 PDF 的题时开它那个分组。
- 模式2：分组行由 Mac 下发、范围键原样回传，没改代码。
- `Schema.VERSION = 28`、`MirrorApply.write` 加摘题那一步、`Trash.deleteDocument` 先解除关联。

### 33.7 验证（2026-11-16）

- Mac：`Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift` 新增一节（共 459 项全过，含 `MirrorApply.write`「删文档 + 题改成不关联」作答不丢）；`LibraryStoreSpikeTests` 54、
  `TrashTests` 71、`MirrorFpTests` 76、`agent-context` 49、`agent-memory` 54、`schedule` 101 全过；`MirrorApplyTests` 55 过、
  1 项「上次打开取了较晚的那个」失败（同 §32.5：测试里写死了日期，与本次无关）。`server` 的 `swift test` 59 项全过。Debug 编译通过。
- 安卓：JVM 单测 258 项全过（`ExerciseTest.loose` 新增）；assembleDebug 通过。
- 🔴 没验证的：执行层（`WorkspaceManager.importExercises` 进分组 / `detachExercises` / `trashDocument`）和 MCP 工具没有自动测试（spike 只到存储层和纯函数）；
  安卓的 `LibraryStore.detachExercises`、`MirrorApply.write` 新加的那一步、`Trash.deleteDocument` 没跑插桩测试；视图层由用户实测。

### 33.8 实测清单（用户）

1. 让 Agent「出 5 道题存到分组『测试分组』」（不开 PDF 也行）。侧栏「习题」里书后面出现「测试分组」一行，点开能练；「原题」「到原页」是灰的。
2. 再让 Agent 往同一个分组导同样题号的题 → 是更新不是多出来；往另一个分组导同样题号 → 各是各的。
3. 分组行右键「重命名分组…」→ 名字换了、开着的标签标题跟着换；改成另一个已有分组的名字 → 两组并在一起。
4. 习题列表里选几道 PDF 上的题 → 右键「解除与 PDF 的关联…」→ 它们进了以书名命名的分组，原来的章节还在分组底下；做题记录、收藏、错题本、笔记都在。
5. 列表里选几道不关联 PDF 的题 → 右键「移到分组 ›」→ 换组 / 新建分组 / 移出分组（进「未分组」）。
6. 删一篇有题的 PDF：确认框里有一行说题会保留；删完题在以书名命名的分组里，做题记录都在。
7. 错题本 / 收藏底下也能看到分组那一行，数对得上。
8. 安卓模式1：同步后抽屉「习题」里有这些分组、能练；在平板上删一篇有题的 PDF，题同样留下。模式2：抽屉里有分组行、点开能练。
9. 两台设备同步：一台删了有题的 PDF，另一台同步后题和做题记录都在（三端都升到 v28 之后）。

## 34. 复制题目文字（2026-11-25，只做 Mac）

> 本节全文已挪到 [records/EXERCISE-PLAN.md §34](records/EXERCISE-PLAN.md)；现状见文首「现状摘要」。

## 35. 主观题所见即所得作答 + 没交的作答存在本机（2026-12-09，只做 Mac）

用户原话：「做一下 连续作答也是直接可视化markdown 编辑，保存草稿纸，没提交之前也会保存」（代码里没有「连续作答」，问过之后确认指主观题作答框；「草稿纸」指打字作答的草稿）。问过之后定的三条：
① 只换**主观题**的作答框（填空每空仍是单行输入框）；② 没交的作答**只存本机**（不进库、不同步、不改表）；
③ 草稿纸（手写那张）本来就是写一笔存一笔，不用改。

### 35.1 作答框

- （2026-12-11 起编辑区挪进浮动作答框 `ExerciseAnswerCard`，见 §36；高度改为卡片尺寸，其余照旧。）
- `ExerciseFreeAnswerView` 主观题的输入框从纯文字框（`NSTextView`）换成 Markdown 引擎的编辑区 `MarkdownEditorView`，配法同题目笔记
  `ExerciseNoteView`（§12.1）：公式 `$…$`、列表、加粗边写边按排版显示；凹边框 + 系统文本框底色；高 96~320 点，再多框内滚。
- 按键：⌘Return 提交（练习页「提交」按钮的快捷键照旧，编辑区里也拦了一道）；Esc 把键盘焦点还给练习页（← → / Return 下一题）；
  输入法正在组字时这两个键都归输入法。Return 照常换行。
- 交卷后编辑区收起，照旧显示渲染好的「你的作答」+ 参考答案；交卷前后存进库的 `answer` 列都是 Markdown 原文，格式不变。

### 35.2 草稿存在本机

- `UniCore/Exercise/ExerciseDraftStore`：一个工作区一份（按 `exerciseDeckKey`，即库里的 workspace id），按题 id 记打字的部分
  （填空每空 / 主观题正文），JSON 文件放在 `~/Library/Application Support/UniReader/ExerciseDrafts/<workspace id>.json`。
- `ExerciseDeck.drafts` 从内存字典改成这份存储：同一道题在「全部」「错题本」「收藏」几组里是同一份草稿。
  交卷、「再做一次」、清除做题记录时照旧清掉那道题的草稿。
- 每改一次排一次，停手 0.8 秒写盘；工作区最后一扇窗关掉（`ExerciseDeck.forget`）、退出 App（`applicationShouldTerminate`）时立刻写。
  只有空白的不算草稿；全部清空了删文件；文件读不出来当没有草稿（草稿丢了不影响库里任何东西）。
- 界面测试宿主不设目录 = 只在内存里；自测用临时家目录。
- 题删掉后它的草稿留在文件里（几十字节一条），不清理。

### 35.3 验证

- 模块测试 `ExerciseDraftStoreTests` 6 项：空的不存、写盘与重开读回、停手自己写盘、清空删文件、坏文件当没有、几组共用一份 + 交卷 / 再做一次清掉。
- 界面测试 `ExerciseFreeAnswerTests` 主观题一段改成驱动编辑区：打字报 `onEdit`、⌘Return / Esc、组字时不拦、草稿填回；
  样张 `look-subjective-light.png` 里公式在编辑区里当场排出来。`ExerciseNoteTests`、`ExercisePracticeTests` 回归通过。

### 35.4 实测清单（用户）

1. 主观题作答框里写 `$x^2$`、`- 列表`、`**加粗**`，边写边按排版显示；⌘Return 提交，交卷后「你的作答」和写的一样。
2. 写到一半翻到别的题再翻回来、切标签再回来，字还在；⌘Q 退出再打开这组题，字还在。
3. 同一道题从「收藏」里打开也看到同一份草稿；交卷后再打开不再出现草稿。
4. 填空写了一半，退出重开也还在。

## 36. 主观题的浮动作答框（2026-12-11，只做 Mac）

用户原话：「macOS 版本应用题的答案输入框，做成悬浮的，方便边看题边做」「然后可以收纳起来」（「应用题」= 代码里的主观题）。问过之后定的：
① **填空不浮**（每空的输入框留在题目下面）；② 其余按提议先做出来看效果（默认在右下角）。

### 36.1 怎么做

- `Window/Exercise/ExerciseAnswerCard`：铺满练习区（不含底部翻页那条）的透明浮层，空白处鼠标透下去；由练习页持有、窗格 `ExerciseTabView` 加在**草稿纸之上**
  （开着草稿纸也能边演算边写）。只在「主观题、还没交、练习页露着」时露出来（`ExercisePracticeView.syncAnswerCard`）。
- **展开**：`FloatingCardView`（系统玻璃，同参考窗 / 跳转历史卡片）——标题条「作答 · 第 N 题」拖动挪位置，左 / 上边与左上角拖动改尺寸，右下角贴浮层；
  中间是 Markdown 引擎编辑区（§35.1 的配法），底部「提交」（⌘Return）。默认 460×280、最小 300×180；尺寸与位置松手时记在本机
  （`exercise.answerCard.w/h/dx/dy`），浮层变小时显示夹进去、不写回（同 `FloatingCardGeometry`）。
- **收起**：标题条右边的 ⌄ 收成右下角一枚圆形玻璃按钮，点一下展开（展开后焦点直接在编辑区）；有没交的字时按钮右上角一个强调色小圆点。
  收没收记在本机（`exercise.answerCard.collapsed`），换题不变。焦点在编辑区时收起，焦点交还练习页。
- 按键照 §35.1：⌘Return 提交、Esc 交还焦点、组字时不拦。题目下面那个「提交」主观题没交时藏起来，⌘Return 只归浮动作答框。
- 草稿照旧经练习页写进 `ExerciseDeck.drafts`（§35.2）；交卷后浮动作答框藏起，「你的作答」+ 参考答案照旧显示在题目下面（`ExerciseFreeAnswerView`），「再做一次」后又露出来（空的）。

### 36.2 验证

- 界面测试 `ExerciseAnswerCardTests` 5 项：编辑区按键与草稿；收起 / 展开与圆点、记在本机；默认右下角、整张在浮层里、尺寸位置记下、浮层变小夹进去不写回、空白处透下去；
  练习页里只在主观题没交时露（交卷藏、再做一次露、选择 / 填空不露、翻回来草稿还在、练习页藏着跟着藏）；样张 `look-expanded-light.png` / `look-collapsed-dark.png`。
- `ExerciseFreeAnswerTests` 主观题一段改成「没交时不占地方、交卷后显示作答」；`ExercisePracticeTests` 主观题提交改点浮动作答框的「提交」。

### 36.3 实测清单（用户）

1. 观感：玻璃卡片与圆钮在浅色 / 深色下的样子；默认位置和大小合不合适。
2. 开着草稿纸时作答框盖住右下角的小地图（minimap），要挪开卡片；看要不要换默认位置。
