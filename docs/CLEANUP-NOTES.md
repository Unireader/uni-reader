# 代码清理清单（2026-12-05 起，边做性能优化边记）

> 2026-12-05 起清理按 **`docs/CLEANUP-PLAN.md`** 执行（本清单的条目已并进去，编号 CN 一.1 等在方案里照旧引用）。

用户 2026-12-05 要求：做性能优化时顺手记下**冗余 / 没用的代码、过长的文件和函数、补丁式写法**，性能这轮做完后统一清理，
目标是 Clean Code + 高质量测试，并把整个项目（功能需求、已知的坑等）梳理到完整、前后一致、每条都能验证。
**这一份只记、先不动**（除非当场改的就是那段代码，且改法不扩大范围）；清理时逐条处理，做完的划掉并写上提交号。

每条：位置 → 问题 → 打算怎么改。

## 一、重复代码

1. **「内存快照 ↔ 库」对账写了五六遍**（2026-12-05 部分处理：笔迹 / 草稿纸笔迹 / 画板笔迹三处已改用 `SnapshotDiff` + 一个事务写；
   图层、文字批注、草稿纸、画板页 / 图片那几处还是各写各的）：`DocTabModel` 的 `persistInk` / `persistInkLayers` / `persistTextNotes` /
   `persistScratchStrokes` / 画板那几个，都是「按 id 比快照 → 变了的写、没了的删 → 重建快照」，每处各写一遍，
   批量 / 单条的分支（2026-12-05 加的事务）也在 `persistInk` 和 `persistScratchStrokes` 各抄了一份。
   → 抽一个通用的对账函数（输入当前列表 + 上次快照，输出变了的 / 没了的），各处只留「怎么写库」。
2. **「后台对一遍搜索索引」两处各写一遍**：`QuickOpenController`（⌘P）与 `NoteLinkCompleter`（`[[` 补全）都是
   `indexKicked` 标记 + `SearchSources.all` + `Task { index.refresh(…) }`。→ 收进 `SearchIndex` / `SearchSources` 一个函数。
   **已做**（2026-12-06，清理方案 §2.3 第 3 条）：`SearchService.index(for:refreshInBackground:)`，连同其余 7 处「认 id + 开索引」一起收了。

## 二、补丁式写法 / 层次不对

1. **侧栏靠工作区的 `objectWillChange` 整棵重建**（`SidebarViewController.queueReload`）：工作区任何一个 `@Published`
   变了都整棵重建，分不出是哪一段变了；已经陆续在打补丁——同一拍并成一次、不在最前面的标签只攒着、日程行 / 下载进度 /
   「已做」数各自就地改（2026-12-05 加的 `refreshExerciseDoneRows` 也是其中一个，为它把 `SidebarNode.kind` 改成了可写）。
   一次导入 12 本时侧栏也整棵重建 12 次（自测 `import`）。
   → 按段订阅（书库 / 笔记 / 画板 / 网页 / 习题各自的发布者），每段只重建自己、按节点身份比对增删；做完后那几处就地改的特例都能删。
   **已做**（2026-12-09，清理方案第 68 项）：`SidebarTree` / `SidebarDiff`，补丁都删了。
2. **工作区的变化通知两套并存**：有的状态是 `@Published`（经 `objectWillChange` 广播给所有订阅者），有的是 `didSet` 发
   `NotificationCenter` 通知（`.exerciseDoneDidChange`、`.scheduleDidChange`、`.exercisesDidChange`），还有 `exerciseDone`
   这种 2026-12-05 起刻意不发 `objectWillChange` 的。→ 定一条规矩（高频 / 只有少数人关心的走专门的发布者，像 `DocSession` 的 `@Quiet`），全工程统一。
3. **`SearchSources.all` 在主线程读全部 Agent 对话**（`recentAgentConversations(limit: 1_000_000)`，每次 ⌘P / `[[` / Agent 搜索都读）：
   同 2026-12-05 已挪走的「逐本书查文件位置」，该留到索引线程上读；`1_000_000` 这个凑出来的「不限条数」也该换成真的不限。

## 三、过长的文件（> 1500 行，2026-12-05 统计）

| 文件 | 行数 | 打算怎么拆 |
|---|---|---|
| `Sources/Store/LibraryStore.swift` | 2410 | 按表拆扩展（文档 / 笔记笔迹 / 习题 / 日程 / Agent…），建表与迁移单独一份 |
| `Sources/Window/Sidebar/SidebarViewController.swift` | 2356 | 建树（纯数据，可测）/ 行视图 / 拖拽排序 / 右键菜单各一份 |
| `Sources/Window/ReaderWindowController.swift` | 1893 | 待看 |
| `Sources/Window/AI/AgentChatNSView.swift` | 1817 | 待看 |
| `Sources/Window/Inspector/InspectorViewController.swift` | 1773 | 每个分页（信息 / 目录 / 笔记 / 关联 / 今天）一个子控制器 |
| `Sources/App/AppModel.swift` | 1752 | 待看 |
| `Sources/Reader/Scratch/ScratchPadNSView.swift` | 1726 | 待看 |
| `Sources/App/DocTabModel.swift` | 1626 | 持久化对账（见一.1）挪出去后再看 |
| `Sources/App/Exercise.swift` | 1619 | 模型 / 导入校验 / 侧栏分组树 / 范围各一份 |

## 四、测试

1. **没有测试 target**，纯逻辑靠 `spike/*.swift` 脚本；其中 `spike/live-ink-box-test.swift` 用 `sed` 从 `ReaderLayers.swift`
   截一段源码来编译（改了文件结构就会断）。→ 纯逻辑模块（Store、Sync、InkEdit、Exercise 的分组树、搜索切块…）建正式的测试 target，spike 里能迁的迁过去。
2. **spike 里写死的旧断言**：`spike/ink-blob-test.swift` 断言结构版本「= 18」，v19 起就一直不过（2026-12-05 跑到才发现，已改成「≥ 18」）。
   说明 spike 平时没人整套跑。→ 迁进测试 target 后进 CI / 一条命令全跑；迁之前先整套跑一遍，把同类过期断言都找出来。
3. **自测模式**（`Sources/SelfTest/SelfTest.swift`）用例都在一个文件里，会越写越长。→ 每个用例一个文件，共用动作单独一份。（2026-12-06 清理方案第 54 项已拆：用例按主题分进 `Sources/SelfTest/Cases/`，结构见 `SELFTEST.md`「代码在哪」。）

## 五、文档

0. **`android/AGENTS.md:38、62` 的插桩测试命令没带 `-Pandroid.injected.androidTest.leaveApksInstalledAfterRun=true`**（照抄会卸载平板上的 App、
   清空本机数据）。主仓库的 `spike/android-server-e2e.sh` 与 `docs/TODO.md` 已在 2026-12-05 补上；安卓子仓库是另一个 git 仓库，留到做安卓那一轮。

1. **`docs/TODO.md`「性能欠账」里有过时的条目**：比如「派发 ~7.5ms：`ContentView` 的 `.onChange`」说的是 SwiftUI 版，
   阅读区早已改成 AppKit；「对账 ~4ms：`persistInk`…」的写法也已改过（`SnapshotDiff`）。→ 逐条重量、删掉已经不存在的。

## 六、性能这轮留下的诊断代码（清理时决定留哪些）

1. 收笔交接的诊断：`ReaderView.refreshLive` / `refreshInk` 里的 `Probe`（`live.handoffMissing` 等）与 `DiagLog.pad` 的 `[LIVE]`。
   → 2026-12-07 第 61 项：`[LIVE]` 删了，只留自测读的 `Probe` 计数。
   交接已改成同一次提交，用户 2026-12-05 确认不闪了；自测 `inkHandoff` 靠这些计数，要留就整理成一处。
2. 自测 `inkHandoff` 偶尔报「正在写却没有内容的拍 1 次」（约 1/7 遍）。2026-12-05 查清：抓到的现场是新一笔刚 4 个点、
   「正在写」那层标着要重画、这一拍还没画上——交接后那层本来是空的，**新一笔头一帧晚到一帧**，不是画出来的又没了；
   对照实验：收笔补画之前的版本 12 遍里也有 2 次（原来就有）。检查已拆开：「画出来后又没了」照旧必须为 0，
   「头一帧晚到」只报数（`HandoffWatch.liveFirstFrameLate`）。为什么那一拍提交时没画上还没查（不影响观感，先记着）。
