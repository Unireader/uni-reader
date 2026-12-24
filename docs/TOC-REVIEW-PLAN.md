# 自建目录 + 回顾点（2026-11-26）

> 用户原话：「做一下非修改性 toc 支持，pdf 有的没有目录，但是不希望修改 pdf，我们可以直接生成 toc，agent 等地方都能读取」；
> 「pdf 的定期回顾功能，我可以在 pdf 的某个位置添加，不一定需要指定时间，可以一次性设置好几个同一个标签的定期回顾（每个可以备注），
> 下次可以快速筛选；也可以做增量：回顾-1 期、回顾-2 期……回顾-n 期，n 自己设」。
>
> 同日用户定的四件事：期号是**每个回顾点各记一个、看完往后推**；目录**手动编辑 + Agent 生成都要**；
> PDF 本身有目录时**自建的优先、可切回原目录**；这一轮**只做 Mac + MCP**（安卓下一轮）。

## 现状摘要（2026-12-01 对照代码核对）

**是什么**：① 自建目录（不改 PDF；有自建的优先、可切回 PDF 自带目录；手动编辑 + Agent 生成都行）；② 回顾点（在 PDF 某位置加带标签 + 备注 + 期号的点，看完后推 k 期，可筛选）（开头说明、§1）。

**数据**：都放 `note` 表，**不改表、不升 schema**。自建目录项 kind=7（payload `{title, level, seq}`，`page` 0 起、`anchor_y` 页内位置）；回顾点 kind=8（payload `{tag, remark, period, reviews, last}`）；`level` 0 起最多 5，树不另存父子、按「页 → 页内位置 → seq」排好后用栈还原（`CustomTOCItem.entries`）（§1）。旧版各端读 `note` 都按指定 kind 过滤，多出的行看不见也不碰，所以不用各端一起发布；回收站计数多了 `tocEntry` / `review`（§1）。

**生效规则**：`DocSession.toc` = 当前生效目录（有自建且没切回 → 自建，否则 PDF 自带 `pdfTOC`），只经 `applyTOC()` 写；Inspector 目录页、平板 `toc` 广播、「所在章节」、跳转历史、搜索结果卡自动用它；「切回 PDF 目录」只在内存（`tocShowsPDF`）；加新自建条目自动切回自建；参考窗只读用自建（§2.1）。

**读写**：全部直接写库（`Sources/App/WorkspaceManager+TOCReview.swift`，模型 `CustomTOC.swift` / `ReviewMark.swift`），写完发 工作区事件 `.customTOCChanged` / `.reviewMarksChanged`；删除 / 清空 / 整份替换先归档进回收站再删（红线 11）；同步拉到 kind=7 的行 → `DocTabModel.applyRemote` 重读（§2.2、§3）。

**界面（Mac）**：Inspector 目录页左下角下拉（显示自建 / PDF 目录、在当前位置添加、复制 PDF 目录来修改、清空）、条目右键编辑 / 升降级 / 删除；阅读区右键「在此添加目录项…」「在此添加回顾点…」；页左缘淡紫圆钉 + 气泡；Inspector「笔记」页「回顾」分区（范围 / 标签 / 期号筛选，「看完后推 k 期」，k 存 UserDefaults `reviewAdvanceStep`）（§2.3、§3）。

**MCP**（`Sources/MCP/MCPTools+TOCReview.swift`）：`set_toc`（整份替换，页码越界整批拒绝）、`list_reviews`、`add_reviews`、`update_reviews`（`advance` = 看完后推）、`delete_reviews`；`get_document` 多 `toc_source`（auto / custom / pdf）并返回 `has_custom_toc` / `has_pdf_toc`（§4）。

**各端**：Mac + MCP；iOS（2026-12-25，`ios/Sources/Reader/ReviewListViewController.swift` 等）；安卓模式1 同日补上（`local/TocReviewController.kt`：抽屉目录页下拉、「回顾」页签、页面左缘紫点、Agent 同名工具，数据层 `LibraryStore` 一节）；安卓模式2 只看得到 Mac 推过来的生效目录，回顾点不显示；服务器网页阅读器不显示；全工作区搜索不收录回顾点备注与自建目录名（§6、§7）。

**测试**：`Packages/UniReaderKit/Tests/UniCoreTests/TOCReviewTests.swift`、`TOCMergeTests.swift`（原 `spike/toc-merge-test.swift`）；改了存储层（`Packages/UniReaderKit` 的 `UniStore`，原 `Sources/Store/`）要模块测试、`cd server && swift test`、App 编译三处都验，并交叉编译 Linux 版。§5.1 实测清单与安卓数据层插桩 / 真机实测状态保留原样（未做）；清单已登记在 `MANUAL-CHECKS.md` M-021。

**注意**：回顾没有「当前第几期」的全局概念，期号只是每个点自己的数字（§7）。


## 1. 存储：都放 `note` 表，不改表、不升 schema

| 类型 | kind | 列 | payload |
|---|---|---|---|
| 自建目录项 | 7 | `page` = 起始页（0 起），`anchor_y` = 页内位置，其余锚点 0 | `{"title","level","seq"}` |
| 回顾点 | 8 | 同上 | `{"tag","remark","period","reviews","last"}` |

- `level` 0 起（0 = 第一级），最多 5；`seq` = 同一位置几项的先后。树不另存父子关系：按「页 → 页内位置 → seq」排好，
  `level` 就是先序拍平的深度，用栈还原（`CustomTOCItem.entries`）。跳级（第一级后面直接第三级）照样挂在前一项下。
- `period` ≥ 1；`reviews` = 看过几次；`last` = 最后一次看完的时间（ISO 8601，可缺）。
- 同书签 kind=5 的先例：同步、离线镜像、回收站、删文档级联全部原样继承。
  🔴 旧版各端（安卓、服务器网页）读 `note` 表**都按指定 kind 读**（已逐处核过：安卓 `WorkspaceSearch` / 服务器 `pageMarks` 都过滤 kind），
  多出来的行看不见也不碰，所以不升 schema、不用 Mac / 安卓 / 服务器一起发布。
- 回收站 `TrashStore.Counts` 加了 `tocEntry` / `review` 两个计数（`Trash.archiveNotes` 要求归档条数 = 要删的条数，不加就删不掉）。

## 2. 自建目录（Mac）

### 2.1 生效规则
- `DocSession.toc` = **当前生效的目录**：有自建目录且没切回 → 自建目录；否则 PDF 自带目录（`pdfTOC`，后台解析）。只经 `applyTOC()` 写。
- 所有消费方（Inspector 目录页、平板 `toc` 广播、「所在章节」提示、跳转历史、搜索结果卡）因此自动用上自建目录。
- 「切回 PDF 目录」只在内存（`tocShowsPDF`），换文档复位；加了新的自建条目会自动切回自建目录（不然加了看不见）。
- 参考窗：有自建目录就用自建目录，只读不切换。

### 2.2 读写
- 全部直接写库（`WorkspaceManager+TOCReview.swift`），写完发 工作区事件 `.customTOCChanged`，开着这篇的标签重读——不走书签那套「会话列表 + 增量对账」。
- 删除 / 清空 / 整份替换（复制 PDF 目录、Agent `set_toc`）一律**先归档进回收站再删**（红线 11）；整份替换在一个事务里删旧写新。
- 同步拉到 kind=7 的行 → `DocTabModel.applyRemote` 重读。

### 2.3 界面
- Inspector 目录页左下角下拉：显示自建目录 / 显示 PDF 自带目录、在当前位置添加目录项…、复制 PDF 目录来修改、清空自建目录…
- 自建目录显示时，条目右键：编辑…（名字 + 层级）、升一级、降一级、删除。
- 阅读区右键「在此添加目录项…」：落点 = 右键处；默认层级 = 前面最近那项的层级。
- 编辑框用系统 `NSAlert` + 附加视图（`TOCReviewSheets`），名字空着时确定键是灰的。

## 3. 回顾点（Mac）

- 阅读区右键「在此添加回顾点…」：标签（下拉里有工作区用过的标签，默认上次用的）+ 期号（默认上次用的）+ 备注。连着给同一个标签加好几处不用重填。
- 页左缘一枚淡紫小圆钉（同一处几枚往下错开）；点它弹气泡：标签 · 第 n 期、备注、「看完，推到第 n+k 期」、编辑…、删除。
- Inspector「笔记」页新分区「回顾」：
  - 筛选：范围（本文档 / 整个工作区）、标签、期号；「看完后推 k 期」的 k 在这里选（1/2/3/5/7/10 或自定义，存 UserDefaults `reviewAdvanceStep`）。
  - 卡片：标签、第 n 期、备注、页码（整个工作区时带书名）、已回顾几次；按钮：看完后推、编辑、删除。
  - 点卡片：本篇就地跳；别的文档经 `AppDelegate.show` 打开再跳。
  - 排序：期号 → 书名 → 页 → 页内位置。
- 写完发 工作区事件 `.reviewMarksChanged`；同步拉到 kind=8 的行（或任何 note 删除行）、回收站放回都发这条，整个工作区的列表跟着重读。

## 4. MCP

| 工具 | 级别 | 说明 |
|---|---|---|
| `get_document` | 读 | 新参数 `toc_source`（auto / custom / pdf，默认 auto = 有自建目录就返回它）；返回多了 `toc_source`、`has_custom_toc`、`has_pdf_toc`，自建目录的条目多 `id` / `level`（1 起）/ `y` |
| `set_toc` | 写 | 整份替换自建目录：`entries[{title, page(1 起), y?, level?(1 起)}]`，`[]` = 清空；旧的进回收站。页码越界整批拒绝 |
| `list_reviews` | 读 | 按文档 / 标签 / 期号 / `max_period` 筛；返回全部标签 |
| `add_reviews` | 写 | 一篇文档里加若干回顾点 |
| `update_reviews` | 写 | 改标签 / 备注 / 期号；`advance` = 看完后推（期号 + advance，回顾次数 + 1） |
| `delete_reviews` | 删 | 按 id 删（全长或 8 位前缀），按文档分批进回收站 |

实现在 `Sources/MCP/MCPTools+TOCReview.swift`；服务说明（`MCPServer.swift`）补了两句。

## 5. 验证

- `Packages/UniReaderKit/Tests/UniCoreTests/TOCReviewTests.swift`（40 项）：树还原、排序、复制 PDF 目录、默认层级、两种 payload 往返、跨文档读、整批替换、回收站计数、manifest 往返。
- 改了 `Sources/Store/`：`cd server && swift test` 全过、Linux 交叉编译通过。

### 5.1 待用户实测
1. 一本没有目录的扫描书：右键「在此添加目录项…」加几项，Inspector 目录页看层级、改名、升降级、删除；删除的能在「最近删除」里放回。
2. 有目录的 PDF：「复制 PDF 目录来修改」→ 改几项 → 下拉里切「显示 PDF 自带目录」再切回。
3. 让 Agent 读一本扫描书的目录页，调 `set_toc` 写入；`get_document` 读回来是自建目录。
4. 回顾点：同一个标签在几处各加一个（带备注）；页边紫钉、气泡里「看完」后期号变化；Inspector 回顾分区按标签 / 期号 / 整个工作区筛选，点别的书的条目能打开并跳到位置。
5. 开着服务器同步：另一台 Mac 上看到自建目录与回顾点。

## 6. 安卓模式1（2026-11-26 同日补上）

- 库层 `LibraryStore` 自建目录 / 回顾点一节（`customToc` / `replaceCustomToc` / `upsertTocEntry` / `reviews` / `allReviews` / `upsertReviews`），
  payload 键名同 Mac；回收站计数 `tocEntry` / `review`（manifest 键同 Mac）。
- 界面逻辑全在 `local/TocReviewController.kt`（`ReaderActivity` 只接线）：
  - 抽屉目录页最上面一行「自建目录 / PDF 目录 ⌄」：显示哪份、在当前位置添加目录项、复制 PDF 目录来修改、清空自建目录；
    显示自建目录时长按条目 = 编辑（名字 + 层级）/ 升一级 / 降一级 / 删除。自建目录带页内位置，点了能跳到页中（Pdfium 书签只到页顶）。
  - 抽屉新页签「回顾」（`ReaderDrawer.buildReviews`，内容由宿主现建）：在当前位置添加回顾点、范围 / 标签 / 期号 / 看完后推几期四个筛选、
    每行「看完后推」与 ⋯（编辑 / 删除）；点别的书里的回顾点 = 打开那本并跳过去（`openExerciseSource` 那条路）。
  - 页面左缘淡紫圆点（`PageCanvasView.setReviewMarks` / `onReviewTap`，画法 `PadOverlays.drawReviewDot`），手指点 → 看完后推 / 编辑 / 删除。
  - 步长、上次的标签 / 期号存本机 prefs `review`。
- Agent：`set_toc`、`list_reviews`、`add_reviews`、`update_reviews`、`delete_reviews`，`get_document` 多 `toc_source`（名字参数同 Mac）。
- 验证：编译通过、JVM 单测 267 项全过；数据层插桩测试与真机实测还没做（平板没接着）。

## 7. 没做 / 下一轮

- 安卓模式2：只能看到 Mac 推过来的生效目录（自建优先），回顾点不显示、不能编辑。
- 服务器网页阅读器：不显示。
- 全工作区搜索（`search`）还不收录回顾点备注与自建目录名。
- 回顾没有「当前第几期」的全局概念：期号只是每个点自己的数字，按期号筛选就是看那一期。
