# 日程（日历 + 待办，Agent 帮着排计划）

> 2026-11-13 立项并落地第一轮（Mac + 服务器同步；安卓只跟上数据）。schema **v26**。

## 现状摘要（2026-12-01 对照代码核对，2026-12-10 再核对一次）

**是什么**：每个工作区一份「日历 + 待办」，存工作区库、随同步，Agent 可直接写计划，用户打勾、写一句做得怎样，Agent 据此调整（§1）。

**数据**（schema v26，现库 v29；建表在 `Packages/UniReaderKit/Sources/UniStore/LibrarySchema.swift`，安卓 `Schema.kt` 逐字相同）
- `schedule_plan`（`id` `title` `goal` `agent` 时间）；`schedule_item`（`id` `plan_id`（空 = 不属于哪份计划）`title` `detail`（Markdown，可写 `[[书名#page=12]]`）`day`（`YYYY-MM-DD`，空 = 没排日期）`start_min`（-1 = 不定时）`duration_min` `done_at` `result` `seq` `agent` 时间）；索引 `day`、`plan_id`（§2）。
- 日子是字符串（跟时区无关，过期 = `day < 今天 AND done_at = ''`）；事项与书 / 笔记的关系只从 `detail` 里的链接认；`plan_id` 没有外键，事项指向的计划不在了就当「不属于哪份计划」（§2）。
- 同步：两张表进 `MirrorFp.specs`（按 `updated_at` 取新），跨端向量 #38 #39；旧服务器传不了这两张表（§2）。

**纯逻辑与执行层**：`Packages/UniReaderKit/Sources/UniCore/Schedule/`——`ScheduleText.swift`（`ScheduleDay` / `ScheduleTime` / `agentLine` / `displayMarkdown` / `ScheduleFocus`）、`ScheduleFormat.swift`（日程页与 Inspector「今天」页共用的日期文字：星期短名、完成时间等，随系统语言）、`ScheduleRows.swift`（右边列表分哪几段哪几行、过期的判定，与库里的 SQL 同一条规矩）；`Sources/App/WorkspaceManager+Schedule.swift`（读写、打勾、挪日子）；写库处一律发 工作区事件 `.scheduleChanged`（§3）。

**界面（Mac，`Sources/Window/Schedule/`）**：标签页内容第五种（与 PDF / Markdown / 画板 / 习题互斥，一扇窗口至多一个日程标签，键 `schedule`），`ScheduleTabView` + `ScheduleMonthView`（月历，格子里可拖挪日子）+ `ScheduleDayList`（那天的事项、过期没做完、没排日期；「添加」框不在它里面，在 `ScheduleTabView` 的右栏顶上）+ `ScheduleItemEditor`（说明平时显示排好版的 Markdown（`StaticMarkdownView`）、点链接跳书页）；侧栏最上面「日程」行；Inspector「今天」页；「计划」下拉与「请 Agent 安排 / 调整…」（§4）。入口代码 `Sources/App/AppDelegate+Show.swift` 的 `showSchedule`（「让某样东西显示出来」只有 `AppDelegate.show` 一份，日程是带去处的一行包装）。

**删除**：先归档再删（红线 11），回收站种类 `schedule`，manifest 计数 `schedulePlan` / `scheduleItem`（§5）。

**MCP**（`Sources/MCP/MCPTools+Schedule.swift`，批 8）：`list_schedule` `add_schedule_items` `update_schedule_items` `delete_schedule` `open_schedule`（导航级 `.navigate`，2026-12-10 起，原先 `.write`；「跟随 Agent」关着时内置 Agent 调它不动界面）；统计另见 `workspace_stats`（`MCP-PLAN.md §38`）（§6）。

**Agent 上下文**：每段新对话第一句话随工作区记忆带一行 `ScheduleText.agentLine`；活动标签是日程时每条消息带 `Current tab: Schedule …` 一行（§7）。

**各端**：Mac 全部；服务器经同步；安卓有数据（Schema / MirrorFp / 回收站）+ 模式1 Agent 的日程工具（`local/agent/AgentTools.kt`，`ANDROID-AGENT-PLAN.md §5.9`）+ **模式1 日程弹层**（2026-12-24，§8.1：某天的事项、打勾、加一件、挪日子、删除、看说明、写做得怎样；没有月历）；模式2 / 网页无（§8、§9）。

**测试**：`Packages/UniReaderKit/Tests/UniCoreTests/ScheduleTests.swift`、`ScheduleFormatTests.swift`、`ScheduleRowsTests.swift`、`MirrorFpTests`。§10 实测清单 173~186 状态保留原样（待用户实测）。清单已登记在 `MANUAL-CHECKS.md` M-026。

**没做**：重复事项、到点提醒与系统日历互通、跨工作区合并看、日程进全工作区搜索；平板上的月历、改标题 / 时间 / 时长、计划管理，模式2 的日程（§9）。

### 核对发现（待用户确认）
- §8 写「安卓只跟上数据」：数据层之外安卓模式1 的 Agent 已能调日程工具，见上；界面仍无，与 §8「平板界面下一轮」一致。
- `ScheduleText.agentLine` 里「提一句用哪几个工具」的具体措辞没有逐字核对。


## 1. 起因与定案

用户：「能不能帮我出一个内置日程表，AI 帮我去安排一些计划方案。我做好后就可以更新，类似于日历 + 待办那种」。
同一轮又提：「agent 还需要加一些统计工具，用于统计各种数量，避免读取全部内容来统计数据这种情况」——统计工具见 `MCP-PLAN.md §38`，
排计划时 Agent 先用它看进度。

问过后用户选（全是推荐项）：

| 问题 | 定案 |
|---|---|
| 存在哪 | **每个工作区一份**，存工作区库、随服务器同步（一个工作区一门科目，计划跟着科目走；Agent 排计划时能直接看这门课的书、笔记、习题进度） |
| 界面放哪 | **单独的「日程」标签页**（月历 + 选中那天的待办 + 详情）+ **Inspector「今天」页**（读书时直接打勾） |
| Agent 的计划怎么进日程 | **直接写进日程**，整份计划可以一键删掉（先进回收站）；用户做完打勾、写一句做得怎样，Agent 据此调整 |
| 安卓 | 这轮**只跟上数据**（能同步、回收站认得、不出错），平板界面下一轮 |

## 2. 数据（v26）

两张新表，DDL 在 `Sources/Store/LibraryStore.swift`（搜 `v26：日程`；现状：在 `Packages/UniReaderKit/Sources/UniStore/LibrarySchema.swift`），🔴 安卓 `Schema.kt` 逐字相同。

- `schedule_plan`：`id`、`title`、`goal`（要达成什么）、`agent`（排它的 Agent；用户建的为空）、`created_at`、`updated_at`。
- `schedule_item`：`id`、`plan_id`（空 = 不属于哪份计划）、`title`、`detail`（Markdown，可写 `[[书名#page=12]]`）、
  `day`（`YYYY-MM-DD` 本地日历日，空 = 没排日期）、`start_min`（当天第几分钟，-1 = 不定时）、`duration_min`（0 = 没说）、
  `done_at`（ISO 8601，空 = 没做完）、`result`（做完后写的一句「做得怎样」）、`seq`（同一天里的先后）、`agent`、`created_at`、`updated_at`。
  索引：`day`、`plan_id`。
- **日子是字符串**：学习计划按「哪一天」排，跟时区无关；字符串直接比大小就是先后（过期 = `day < 今天 AND done_at = ''`）。
  换算全在 `ScheduleDay`（公历、本机时区，用户系统日历是农历也按公历算）。
- **事项与书 / 笔记的关系只从 `detail` 里的链接认**，不另存关系表（同 `KNOWLEDGE-LINKS-PLAN.md` 的规矩）。
- 同步：两张表进 `MirrorFp.specs`（`agent_turn` 之后、`meta` 之前，都按 `updated_at` 取新），跨端向量 #38 #39（`spike/mirror-fp-vectors.txt`）。
  `plan_id` 没有外键：合并时两张表各管各的行；事项指向的计划不在了（别处删了）就当「不属于哪份计划」显示。
  服务器经符号链接编同一份 `Sources/Store/`（现状：服务器依赖同一个 `UniStore` 模块），升级到带 v26 的服务器才能同步日程（旧服务器上传不了这两张表，App 照常用）。
- 刷新：写库的地方一律发 工作区事件 `.scheduleChanged`；同步拉到这两张表（`applyRemoteRows`）、离线副本合并完、回收站放回也发。
  日程页、Inspector「今天」、侧栏「日程」那一行听它。

## 3. 纯逻辑（`Sources/App/ScheduleText.swift`）

现状：纯逻辑都在 `Packages/UniReaderKit/Sources/UniCore/Schedule/`（`ScheduleText.swift`、`ScheduleFormat.swift`、`ScheduleRows.swift`），测试 `ScheduleTests` / `ScheduleFormatTests` / `ScheduleRowsTests`。

纯 Foundation，`Packages/UniReaderKit/Tests/UniCoreTests/ScheduleTests.swift` 直接编：

- `ScheduleDay`：字符串 ↔ 日期（不存在的日子如 2 月 30 日认不出）、加减天 / 月、两天差几天、星期几、月历 42 格（按系统「一周从哪天起」）。
- `ScheduleTime`：`HH:mm` ↔ 当天第几分钟。
- `ScheduleText.agentLine`：随新对话第一句话带给 Agent 的那一行（§7）。
- `ScheduleFocus`：打开日程时要去哪一天、选中哪一件；`rowID = "schedule"` 是侧栏 / 标签组持久化的键。
- `ScheduleFormat`（2026-12-06 从 `ScheduleMonthView.swift` 拆出）：日程页与 Inspector「今天」页共用的日期文字（星期短名按一周从哪天起排、月份标题、完成时间等），测试 `ScheduleFormatTests`。
- `ScheduleRows`：右边列表分哪几段、每段哪几行（那天的 / 过期没做完 / 没排日期），过期判定与 `LibraryStore.overdueScheduleItems` 的 SQL 同一条规矩，测试 `ScheduleRowsTests`。

执行层 `Sources/App/WorkspaceManager+Schedule.swift`：读（按日子范围 / 计划 / 过期 / 没排日期 / id 前缀）、写（建计划、加一批事项、整行改、打勾、挪日子），
删除先归档（§5）。加事项时同一天里排在已有的后面；挪到别的日子的排到那天最后；跟库里一样的不写（免得 `updated_at` 白变、同步白传）。

## 4. 界面

### 4.0 入口与标签页

- **侧栏最上面一行「日程」**（行尾是今天「做完 / 共几件」，打勾时只重画这一行，不重建侧栏）。
- **Inspector「今天」页**的「打开日程」，点某一件也打开日程并选中它。
- MCP `open_schedule`（Agent 带用户去看某一天 / 某一件）。
- 日程是标签页内容的第五种（与 PDF / Markdown / 画板 / 习题互斥，同习题的做法：开之前 `select(nil)`）。**一扇窗口至多一个日程标签**
  （`TabsModel.openSchedule`：开着就切过去，当前标签空着就就地开，否则新开）。标签组持久化（键 `schedule`）、冷启动恢复、工具栏「返回」/ ⌘[ ⌘]
  （`NavPlace.Target.schedule`）都认它。看的是哪一天、选中哪一件记在标签上（`DocTabModel.scheduleShownDay` / `scheduleSelectedItem`），
  切走再切回来接着看那一天；MCP `get_state` / `get_current_view` 报 `content_type = schedule`（后者带 `day` / `item_id`）。

### 4.1 月历（`Window/Schedule/ScheduleMonthView`）

顶上一条（`ScheduleTabView`，同习题标签的写法：`headerView` 材质）：‹ › 换月、「今天」、月份；右边「计划」下拉、「请 Agent 安排…」。
下面左边是月历：一行星期 + 6 周 × 7 天，每格列出那天的事项（定了时间的带时间、做完的划掉、放不下的写「还有 N 件」）；
今天的日子用强调色加粗、旁边一个小圆点；选中的那天整格底色。

- 一整个视图自己画：格子是内容排版，不是在仿系统控件；颜色全用系统语义色，深浅色自动跟。
- 点格子 = 选这一天；点格子里的一件 = 选中它；双击格子 = 选这天并把光标放进「添加」框。
- **拖**：格子里的一件、右边列表里的一行都能拖到别的格子（挪日子）。

### 4.2 事项列表（`Window/Schedule/ScheduleDayList`）

右边上半：那天的日子（今天加「· 今天」）、「添加」输入框（回车加一件到这天，光标留在框里连着加）、事项列表（现状：日子标题与「添加」框由 `ScheduleTabView` 摆在右栏顶上，`ScheduleDayList` 只管下面的列表）：

- 那天的事项；**看的是今天时**下面再列「过期没做完（N）」（带原来的日子）；最后是「没排日期（N）」。
- 每行：勾选框（打勾 = 做完）+ 标题（做完的划掉）+ 一行小字（时间 · 时长 · 计划名）；说明放在悬停提示里。
- 右键：标记为完成 / 未完成、挪到（今天 / 明天 / 后天 / 下周一 / 不排日期）、删除…；键盘：空格打勾、Delete 删除。可多选。

### 4.3 详情（`Window/Schedule/ScheduleItemEditor`）

右边下半，选中一件时显示（窗口矮时可滚动）。2026-11-13 用户看了第一版说「详情这里优化下 UI，还有 md 支持」（说明是一小块原文框，
`[[…]]` 列成的按钮一行排不下、最左边那个被截掉），改成表单式：

- 勾选框（打勾 = 做完）+ 标题（大一号、折行、直接点着改）；下面一行小字：所属计划 · 谁排的。
- 日期 / 时间 / 时长三行，左边标签右对齐成一列。
- **说明平时显示排好版的 Markdown**（`StaticMarkdownView`：列表、粗体、公式、表格都排）；`[[…]]` 显示成「书名 · 第 N 页」这样的链接
  （`ScheduleText.displayMarkdown`：只是显示时换，库里原文不动；代码里的不换），点了在本窗口打开那篇笔记 / 那本书的那一页
  （`AgentBlockContext.openLink` 接过点击；现状：没有这个类型了，是 `StaticMarkdownView.openLink`）。点「编辑」换成原文输入框（随内容长高，最多 320），「完成」/ Esc 收回去；没写说明时按钮是「添加说明」。
  原来那一行链接按钮去掉了。
- 做得怎样（折行的输入框）；最底下删除… + 完成时间。
- 链接页码也认 `#p=N` 简写（Agent 写过，`KNOWLEDGE-LINKS-PLAN.md §2`）。

**改了就存**：文字框打完（离开框）存、选择类控件当场存、换选中 / 切走前存。库里重读回来时正在打字的框不被覆盖。

### 4.4 Inspector「今天」页

Inspector 顶部分段多一页「今天」（`checklist` 图标，不挑标签种类）：今天的日子与「做完 N / 共 M」、「打开日程」；一个「加一件今天的事」输入框；
今天的事项卡片（勾选框 + 标题 + 小字，点卡片 = 到日程里看这一件；右键：标记完成、挪到明天 / 今天、在日程中显示）；
「过期没做完（N）」+「全部挪到今天」。内容没变不重建（别处每改一次都会通知），输入框加完一件光标留着。过了零点自动换天。

### 4.5 计划

「计划」下拉列出每份计划（「名字  做完 / 共」），子菜单：目标、转到下一件没做的、**请 Agent 调整这份计划…**、删除这份计划…（连同名下的事项）。

## 5. 删除（回收站，红线⑪）

日程页删事项 / 删计划、MCP `delete_schedule` 都**先归档再删**：新种类 `schedule`（`Trash.Kind.schedule`），快照里 `schedule_plan` + `schedule_item`
两张表（计划名下的事项一起带上）；manifest 计数 `schedulePlan` / `scheduleItem`（安卓同名）。放回用 `OR REPLACE`（两张表都没有子表）。

## 6. MCP（批 8，`MCP-PLAN.md §37`）

- `list_schedule`（`.read`）：默认今天起 14 天 + 全部过期没做完的 + 没排日期的；`plan_id` 看一份计划的全部；`status` all / open / done。
  每件带 `item_id`、`plan_id`、`day`、`start`（`HH:mm`）、`duration_minutes`、`done`、`done_at`、`result`、`overdue`、`agent`；计划带进度与首末日子。最多 500 件。
- `add_schedule_items`（`.write`）：`plan`（title + goal，新建一份计划）或 `plan_id`（加进已有的）或都不给（零散事项）；`items` 最多 300 件，
  日子 / 时间格式不对直接报错（不悄悄丢掉）。
- `update_schedule_items`（`.write`）：只改给了的字段——挪日子（空 = 不排日期）、改时间（空 = 不定时）、改标题 / 说明 / 时长、打勾 / 取消、写结果、换计划；
  `plans` 改计划名字 / 目标。一项不对整批不动。
- `delete_schedule`（`.delete`）：事项、或整份计划连同名下事项，先进回收站。
- `open_schedule`（`.navigate`，2026-12-10 起；原先 `.write`，清理方案决策 14）：给用户打开日程，去某一天 / 选中某一件。
- id 都认完整的或 8 位以上前缀。`instructions` 里加了日程与统计两句。`workspace_stats` 的 `schedule` 一块给计数（见 §38）。

## 7. Agent 上下文

- **每段新对话第一句话**随工作区记忆带一行（`ScheduleText.agentLine`）：今天几件、做完几件、过期几件、几份计划，今天的事列几条，提一句用哪几个工具。
  没有日程（今天没事、没过期、没计划）就不带。
- **活动标签是日程时**，每条消息的上下文块多一行 `Current tab: Schedule (日程), looking at <day>`（选中了哪一件也带上），后面接一句工具提示。
- **「请 Agent 安排…」**：把一句话放进这扇窗 Agent 输入框（「帮我安排一下接下来几天的学习计划。」，用户可改了再发），隐藏说明里写怎么排：
  先 `workspace_stats` + `list_schedule` + 记忆看进度，目标 / 期限 / 每天多少时间不清楚就先问，提一个简短方案，再用 `add_schedule_items` 写成一份计划
  （每件一个具体任务、一天的量要现实、说明里写页码链接或要做的题，别和已有的重复）。
  「请 Agent 调整这份计划…」另带 `plan_id`：读这份计划、看做完 / 过期 / 写了难的，用 `update_schedule_items` 挪后面的、`add_schedule_items plan_id` 补新的，做完的不动。

## 8. 安卓

只跟上数据（后台助手做的，安卓仓库 `9d901df`）：`Schema.kt` v26 两张表逐字相同、`MirrorFp.kt` 同序（`needsMigrate` 多认 `schedule_` 前缀：只读打开过的老库合并前要先补表）、
回收站认 `schedule` 条目并能放回、`MirrorFpTest` 向量 #38 #39。JVM 单测 228 全过。平板界面下一轮（2026-12-24 做了第一期，§8.1）。

### 8.1 模式1 日程弹层（2026-12-24）

TODO 里挂的是「今天的待办、打勾」。做成一个弹层（`local/schedule/ScheduleSheet`），内容 = Mac 日程页右边那一栏 + Inspector「今天」页合起来，没有月历：

- **入口**：工具栏的「日程」键（`schedule`，默认收在 ⋯ 里，可以在「编辑工具栏」里拖到顶栏）。
- **看哪天**：打开停在今天；‹ › 一天一天换，点日子用系统的日期选择器跳到任意一天，不在今天时多一个「今天」键回来。日子下面一行「做完 N 件，共 M 件」。
- **列表**：分段规则与 Mac 同一份（`ScheduleRows.build`，§4.2）——那天的事项；看的是今天时再列「过期没做完（N）」，带「全部挪到今天」；最后「没排日期（N）」。
  每行：勾选框 + 标题（做完的划掉）+ 一行小字（哪天 · 时间 · 时长 · 计划名）。
- **操作**：勾选框 = 打勾 / 取消；框里回车加一件到眼前这天（光标留着接着加）；长按一行 = 标记完成、挪到今天 / 明天 / 后天 / 下周一 / 不排日期、删除…（先进回收站，红线⑪）；
  点一行 = 说明（排好版的 Markdown）+「做得怎样」输入框，关掉时改了才存。
- **说明里的链接**：`[[笔记名]]` 开那篇笔记，`[[书名#page=12]]` / `#p=12` 开那本书跳到那一页（`MdDisplay.pdfAnchor`，规则同 Mac `NoteIndex.pdfAnchor`）；找不到说一声。
  链接的字照引擎默认的样子显示（`书名#page=12`），没换成 Mac 那样的「书名 · 第 12 页」。
- **读写只有一份**：`local/schedule/ScheduleOps`（加 / 改 / 打勾 / 挪日子 / 删除，规矩照 Mac `WorkspaceManager+Schedule`：跟库里一样的不写、换了日子的排到那天最后）。
  Agent 的 `add_schedule_items` / `update_schedule_items` 改成也走它，原来各写一份。写不成当场说原因。
- **刷新**：服务器同步拉到这两张表、Agent 改了日程（`AgentHost.scheduleChanged`），开着的弹层重读眼前这一天。
- **这一期没有**：月历、改标题 / 日期以外的时间与时长、计划的查看与删除、抽屉里「日程」那一行的计数、模式2（连着 Mac 时）的日程。
- **测试**：JVM `ScheduleTest`（分段、过期判定、日期文字、下周一，与 Mac `ScheduleRowsTests` 同一组例子）、`MdDisplayTest`（书页锚点，与 Mac `KnowledgeLinksTests` 同一组例子）；
  插桩 `ScheduleSheetTest`（对着真的库：三段、打勾、回车加一件、全部挪到今天、删除进回收站并能放回、「做得怎样」关掉时存且没改不写、重读）。
  观感与手感登记在 `ANDROID-STANDALONE-PLAN.md §11.1` 第 70 条。

## 9. 这轮没做的

- 重复事项（「每天背 50 个单词」）：现在 Agent 一天一件地写；要做的话另加规则、不改已有的行。
- 到点提醒（系统通知）、与系统「日历」「提醒事项」互通（用户主力手机是安卓，用处不大）。
- 把所有工作区的日程合在一起看（要读别的工作区的库）。
- 平板界面：模式1 的弹层 2026-12-24 已做（§8.1）；月历、改标题 / 时间 / 时长、计划管理、模式2 还没有。
- 日程进全工作区搜索。

## 10. 验证与实测清单

- spike：`ScheduleTests.swift` 91 项（日子 / 时间 / 月历 / 链接 / 带给 Agent 的那一行 / 库的读写与排序 / 过期与没排日期 / 计划进度 / id 前缀 /
  指纹列序 = 表的列序 / 回收站归档删除放回 / manifest / v25 库升级补表）；`MirrorFpTests` 75（向量 40 条）；其余改了 schema 版本号的
  agent-memory 54、agent-context 49、exercise 354，另 store 54、trash 71、nav-history 14、agent-sent-context 19 照过。
- 离屏出图（不进仓库）：月历 / 列表 / 详情在浅色、深色下各出一张逐张看过；点格子里的一件选中它、点日子选这天；详情 380pt 放得下。
- 实测清单（用户）：
  173. 侧栏最上面「日程」点开：月历停在今天；‹ › 换月、「今天」回来；窗口标题、标签名是「日程」。
  174. 右边「添加」框打字回车：加到选中的那天，光标留在框里能连着加；双击月历某格也能加到那天。
  175. 打勾（列表勾选框 / 空格）：标题划掉，月历格子里同步变；侧栏「日程」行尾的数跟着变。
  176. 从列表或月历格子里拖一件到别的格子：挪到那天；右键「挪到」也行。
  177. 选中一件：改标题 / 日期 / 时间 / 时长 / 说明 / 做得怎样，切到别的再切回来都还在；说明平时是排好版的（列表、粗体、公式），
       `[[书名#page=12]]` / `[[书名#p=12]]` 显示成「书名 · 第 12 页」、点了跳到那一页；「编辑」改原文、「完成」/ Esc 收回。
  178. 删一件 / 删整份计划：确认框写清楚几件；「最近删除」里能放回。
  179. 看今天时列表下面有「过期没做完」，右键挪到今天；「没排日期」的在最后。
  180. Inspector「今天」页：读 PDF 时打勾、加一件；「全部挪到今天」；点卡片跳到日程里那一件。
  181. 「请 Agent 安排…」：输入框里出现那句话，发出去后 Agent 先看进度（`workspace_stats` / `list_schedule`），再写出一份计划；「计划」下拉里能看到进度。
  182. 「请 Agent 调整这份计划…」：Agent 只挪 / 改没做完的。
  183. Agent 问「这周练了多少题、对了几道」「这本书读到哪了」：用 `workspace_stats`，不逐条读清单。
  184. 关掉 App 再开：日程标签还在，停在上次那一天；⌘[ 能从别的标签回到日程。（2026-12-10 补上「停在上次那一天」：标签组存档另记一项 `scheduleDay`，旧存档没有 = 今天；切标签记返回历史不再依赖系统先发哪个通知。自测 `tabsRestore` / `scheduleBack`）
  185. 两台设备连同一个服务器（服务器升到带 v26 的版本后）：一边打勾 / Agent 排的计划，另一边日程页自己刷新。
  186. 深色模式下月历、列表、详情都看得清。
