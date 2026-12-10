# UniReader 清理方案（2026-12-05 起，分支 `cleanup/round1`）

用户 2026-12-05 要求：Clean Code、不乱打补丁、高质量测试；功能需求、已知的坑等各方面完整、自洽、可检测。
本方案合并了九份只读摸底报告（全文在 `docs/records/cleanup-audit-2026-12/`，每条都有文件:行号与 grep 证据），按阶段排好先后。
**已定**：测试用独立的 Swift 模块（加 `public`，App 与服务器都依赖它，推翻 `server/Package.swift` 注释与 `SERVER-MODE-PLAN.md §9` 的旧规矩）；
安卓子仓库这一轮不在范围内（跨端契约改动时记下安卓要跟着改的地方）。进度只记在下面的「进度总表」：做完一项改一行、写提交号，正文标题同时划掉。

报告的行号以 `6275f2c` 为准；之后的提交（`d987960` 改过 `Sources/Reader/ReaderLayers.swift`、`ReaderView*.swift`、`Sources/SelfTest/SelfTest.swift`）会让行号后移，动手前重新 `grep`。

**来源记号**（指 `docs/records/cleanup-audit-2026-12/` 下的报告）：WC = window-core，WF = window-features（一 / 二 / 三 = 该报告第一 / 二 / 三部分），AS = app-session，AL = app-logic，RD = reader，MS = mcp-search-agent，DS = data-sync-server，AM = anim-misc，DOC = docs-spikes，CN = `docs/CLEANUP-NOTES.md`。例：「AS G1」= app-session 报告的 G1 条。

**把握记号**：「已核代码」= 读代码就能确定行为；标 ★ 的是写本草稿时又亲自读过一遍代码确认的；「需实跑」= 要在 Mac 上跑一次才能定。

## 总原则（每一步都要守）

- **测试分工（用户 2026-12-05 定）**：好不好看归用户；功能对不对，以及会不会闪、位置对不对、快不快、内存这些能度量的，都要有自动测试
  （模块测试或自测用例），不交给用户实测。下面「手工步骤」只留给纯观感（详见 `docs/SELFTEST.md`「测试分工」）。
- **把「待用户实测」清单改成自动测试**（第 4 阶段一并做，排在需求表之前）：`docs/TODO.md` 与各方案文档里标「待用户实测」的条目
  （网页课件 §8.1、自建目录 §5.1、每题一张草稿纸 §29.5、原题区域 §30.1、安卓模式2 读笔记、动画块观感 §16.4、侧栏 ⌘ 单击 …）逐条过：
  能度量的（功能、位置、闪烁、性能）写成自测用例或模块测试并跑过，只剩观感的部分留给用户，清单里写明每条由哪个测试覆盖。

- Clean Code：重复收成一处；不留「给将来」的口子；不再加补丁式写法；每条改动配一条改前会失败的测试；只有纯观感的才写成手工步骤（编号进 `docs/MANUAL-CHECKS.md`，见第 4 阶段）。
- 红线：①阅读区不用 `PDFView`；②SwiftUI 只在 `Sources/Settings/`；③④不仿系统样式、材质底上文字用 `labelColor`；⑤带页图的窗口 `colorSpace = .sRGB`；⑥存储用工作区 SQLite；⑦滚动跟随只跟随不预测；⑧**重建 PDF 显示前先和用户确认方案**（T15 属于这一类）；⑨Markdown 自动维护不改正文（T11 只换扫描实现、不改结果）；⑪先归档再删除。
- 方案文档的文件名和 `## N.` 编号不改。跨端契约（`PROTOCOL.md`、`spike/*vectors*`、`SearchText` 切块、`ExerciseScope.key`、`MirrorFp.specs`、建表语句、Anim 报错文字）一旦改动，要列出安卓 / 网页侧跟着改的地方；安卓本轮不动，只记下。
- 产物只落 `build/dev`；第三方包由用户执行 `swift package resolve`。

## 已完成（不再排）

- RD G1：`PageLayerGroup.place` 不再调 `ink.setNeedsDisplay()`——提交 `d987960`。同一提交还把画板页边变化包进了 `relayout { }`，所以 RD D7 / G10 也已完成（`Sources/Reader/ReaderView+Canvas.swift:20-34` 已核）。
- DOC 发现 2：`spike/android-server-e2e.sh` 跑插桩测试已带 `leaveApksInstalledAfterRun=true`——提交 `ad552c6`。`docs/TODO.md:85` 的示例命令同一提交补上。仍缺的是安卓子仓库 `android/AGENTS.md:38、62`（CN 五.0），留到安卓那一轮。

## 执行顺序总览

1. P0-0 摸底。
2. 建 `Packages/UniReaderKit` 的前两个模块 `UniStore` / `UniSync`，服务器改为依赖它们（§2.2）。
3. 第 0 阶段的存储层各条（P0-1 ~ P0-6），回归测试直接写成 `swift test`。
4. 第 0 阶段其余各条；每修一条，就把被测的纯逻辑挪进 `UniCore` 并补上测试（`UniCore` 逐步长出来）。
5. 第 1 阶段其余（切反向依赖、spike 迁移、`check.sh`）。
6. 第 2 阶段删死代码。
7. 第 3 阶段按主题重构（先后见 §4.0）。
8. 第 4 阶段文档：每个主题做完当场改对应文档，第 4 阶段只做收尾和检查脚本。

先建 `UniStore` 的理由：存储层几条数据丢失问题的正经修法都要改 `SQLiteDB` / `LibraryStore` 的接口（写入返回结果、事务模型），先在单文件 spike 里写一套测试、搬模块时再重写一遍是白费功夫。`UniStore` 这一步以搬文件和加 `public` 为主，风险可控。

## 进度总表（按这个顺序一项一项做）

状态：✅ 做完　▶ 正在做　⬜ 没做　⏸ 动手前要先和用户确认。每项的问题、位置、改法、怎么验，写在后面同编号的正文里。
**每一项的做法**：①先写一条改之前必定失败的测试并跑出失败 → ②按正文改法修 → ③模块测试、App 编译、自测全过（动了 `UniStore` / `UniSync` 再加服务器测试与 Linux 交叉编译）→ ④单独提交，回来把这一行改成 ✅ 并写提交号。
正文里写成「手工：」的验证，凡是能度量的（功能、位置、闪烁、快慢、内存），做到那一项时改成自测用例或模块测试；只有纯观感才留给用户看（测试分工）。
做的途中发现新问题：先记进本表（编号接着往下排），不在当前这一项里顺手扩大范围。

**甲、打底**

| # | 项 | 状态 |
|---|---|---|
| 1 | 顺手修：页框变了时整页笔迹层不再走回系统现画（RD G1 / D7 / G10） | ✅ `d987960` |
| 2 | 顺手修：安卓端到端脚本跑插桩测试不再卸载平板上的 App（DOC 发现 2） | ✅ `ad552c6` |
| 3 | 本方案 + 九份摸底报告；记下用户拍板的决定（§6） | ✅ `5d5036c`、`2acfabe` |
| 4 | P0-0 摸底：88 个 spike 的基线 | ✅ `3756da9` |
| 5 | 建模块 `UniStore` / `UniSync` / `UniSyncClient`，App 与服务器都改为依赖它（§2.2） | ✅ `02be5e4` |
| 6 | 存储层 17 个 spike 迁成模块测试（§2.4） | ✅ `4ef5d24` |
| 7 | 测试分工写进规矩（`AGENTS.md`、`docs/SELFTEST.md`） | ✅ `614f81e` |

**乙、第 0 阶段·存储层**

| # | 项 | 状态 |
|---|---|---|
| 8 | P0-4 查询读到一半出错必须抛出 | ✅ `aed374b` |
| 9 | P0-5 结构版本只升不降；升级整体在一个事务里 | ✅ `eb4fbbf` |
| 10 | P0-6 还原备份失败时原库不动；自测 `backupRestore` 验完整流程 | ✅ `aba68c6`、`ed6e92b` |
| 11 | P0-1 后台事务回滚连带丢失主线程的写入 | ✅ `7fe7a60` |
| 12 | P0-3 写库失败被吞掉、快照照样更新（T2 的第一步；`UniCore` 模块在这一项建起来，先放 `SnapshotDiff` / `PersistedList`） | ✅ `0db407c` |
| 13 | P0-2 离线副本在后台线程用了主线程对象；每个标签窗口各推一份 | ✅ `42b0098` |
| 14 | P0-19 「变回本地工作区」留下客户端私有的 meta 键 | ✅ `e9eb3e0` |
| 15 | P0-21 偷看工作区库：只读打开、当场关 | ✅ `9b48e53` |
| 16 | P0-35 同一批里既删文档又更新被摘下的题（先写测试确认） | ✅ `1fd05fa` |
| 17 | P0-22 「每天一份」备份在夏令时结束那周少一天 | ✅ `8d5a09d` |
| 18 | P0-37 文件哈希缓存键只精确到秒（`FileHasher` 并入 `UniStore`） | ✅ `dc9c6c8` |
| 19 | P0-20 服务器回收站删文档时多归档一份题（正经修法是表之间的关系只写一份，T10 的这一小块提前做） | ✅ `4cae69f` |
| 89 | P0-44 离线副本合并后，开着的文档不按库重读（服务器同步有 `applyRemote`，副本合并只刷新工作区列表）：合并删掉的批注还显示着、一改又写回库（P0-2 时发现，先写自测确认） | ✅ `a36dabd` |

**丙、第 0 阶段·其余**（每修一条，就把被测的纯逻辑挪进 `UniCore`）

| # | 项 | 状态 |
|---|---|---|
| 20 | `UniCore` 第一批：挪了 `Sources/Store` 之后编不过的 spike 里编存储 + App 纯逻辑的 23 个，加上挪文件时牵连的 4 个，共 27 个迁进 `UniCoreTests`，用到的 App 文件挪进 `UniCore`（§2.3 第 8 条与第 11 条前一半一起做）；其余的去处见 §2.4 进度 | ✅ `342715c` |
| 51 | 界面测试目标 `UniReaderTests`（决策 2）：离屏视图 / 图层测试迁入；测复制品的改测真代码（第 20 项后有 14 个界面 / 样张脚本单独编不过了，提前到这里做，见 §2.4 第三批）：①测试目标 + 隔离脚本 `scripts/uitest.sh` ②其余 9 个离屏测试（界面测试改用 XCTest）③`AgentTranscriptView` / `AgentPermissionCardsView` 拆出、改测真视图，`agent-flat-row` 修好迁入 ④三个样张工具合成 `SampleSheetsTests` | ✅ `67d65a3`、`cf7a7e6`、`5ae2012`、`0125c99`、`cd144a8` |
| 21 | P0-7 失败了不告诉用户（删掉 `lastError` 这条旁路） | ✅ `3614003`、`26359a5`、`b892901`、`149bb42` |
| 22 | P0-8 光标区域是空矩形时 App 直接退出 | ✅ `8336519` |
| 23 | P0-9 全文搜索在并发线程上写会话 | ✅ `82c7f45`、`03e8138`、`249e716` |
| 24 | P0-10 笔记里点书 / 书页 / 批注链接没反应（先确认现象） | ✅ `4cfcde9` |
| 25 | P0-11 MCP 输出结构漏了内容种类（`TabContent` 的第一步） | ✅ `7a64f3c` |
| 26 | P0-12 日程看过去某天时第二行被截掉 | ✅ `3aabcd4` |
| 27 | P0-13 开关扫描页对齐后练习页原题图不变 | ✅ `d161fbe` |
| 28 | P0-14 空标签 / 文件找不到时会话还留着上一篇的内容哈希 | ✅ `b5eb521` |
| 29 | P0-15 浮窗卡片把临时夹取的尺寸写回模型 | ✅ `19585f1` |
| 30 | P0-16 同步预览大纲每问一次就换一批条目 | ✅ `1305711` |
| 31 | P0-17 材质底上的次要色（决策 8：浮窗、侧栏、sheet、弹出框一起改） | ✅ `f486469` |
| 32 | P0-18 坏数据用新值兜底（`?? UUID()`、时间变「现在」） | ✅ `e7470d2` |
| 33 | P0-23 写死中文的界面文字 | ✅ `eb05003` |
| 34 | P0-26 「清除最近」永远可点；菜单动作的隐式解包 | ✅ `a1b1711` |
| 35 | P0-27 只增不减的缓存与订阅 | ✅ `8ff0f5a` |
| 36 | P0-28 按下标存选择 | ✅ `0a6eea7` |
| 37 | P0-29 界面小毛病四条 | ✅ `c55482a` |
| 38 | P0-30 主线程上的慢文件读写 | ✅ `1adb1f2` |
| 39 | P0-31 性能这轮留下的缺口（参考窗夜间切换那半随 T15） | ✅ `372bb14`（前三处；参考窗那处随 T15） |
| 40 | P0-33 编码失败写成空、报错显示原始错误 | ✅ `d6c8cfc` |
| 41 | P0-34 服务器补下载图片后一直显示缺图（先实测确认） | ✅ `823c5fa` |
| 42 | P0-38 Anim 静态图倍率取错屏幕（`kit` 后跟制表符那半改报错文字，随安卓那一轮） | ✅ `477ba6e`（倍率那半） |
| 43 | P0-39 局域网服务查询串不解码 | ✅ `f2aa787` |
| 44 | P0-40 「从服务器打开」关面板后下载不停（决策 20：关面板即取消） | ✅ `b293e43` |
| 45 | P0-41 习题草稿纸靠手动 `acquire` / `release` | ✅ `ef4bb9f` |
| 46 | P0-42 高亮进撤销栈（决策 10） | ✅ `6bcc0c6` |
| 47 | P0-43 去掉自绘投影、改用系统面板外观（决策 9；外观由用户看） | ✅ `6dbd9a1`（观感待用户在真 App 里看） |
| 91 | P0-45 笔记存盘失败后，同一个标签切到别的内容（窗格拆掉编辑区）时没存上的正文会丢——关窗 / 退出已会问（P0-7），切内容这条还没拦（P0-7 时发现） | ✅ `24de57d`（共用标签里有没存上的正文就另开标签；自测 `sharedTabKeepsUnsaved`，修前 3 条失败） |
| 92 | P0-46 离线副本建 / 合并的进度文字（`MirrorApply.swift:397-466`、`MirrorBuilder.swift:125-218` 的 `progress?("正在…")`）与 `MirrorBuilder.Error` 的说明（`:53-57`）在 Store 层写死中文、界面上直接显示（P0-23 时发现）：改成结构化的阶段 / 错误，文字在 App 拼 | ✅ `25f6870`（Store 层交出步骤枚举与结构化错误，文字在 UniCore `MirrorText`；模块测试 `MirrorTextTests`） |

P0-24 随 T8（✅ 72.1 / 72.3）、P0-25 / P0-36 随 T7、P0-32 随第 2 阶段的诊断代码一起做（见下面己、戊）。

**丁、第 1 阶段其余**

| # | 项 | 状态 |
|---|---|---|
| 48 | 切断其余反向依赖（§2.3 共 13 条，随 `UniCore` 各批做） | ✅ 2026-12-06（每条的提交号记在 §2.3 表里；剩下指向 MCP 层的只有 App 启动注册、MCP 设置页、自测经 MCP 起场景，属正当依赖） |
| 49 | 其余纯逻辑 spike 迁进 `UniCoreTests`（§2.4） | ✅ `359eb14` `2f996b3`（纯逻辑 9 个连文件进 `UniCore` 成模块测试；要 PDFKit / AppKit 的 11 个成界面测试；`mcp-server` 的局域网那段不迁，见 §2.4） |
| 50 | 建 `UniAnim` 模块，`anim-test` 迁入，向量照过 | ✅ `4836d7a`（`AnimTests` 505 条；向量改成比对、要重写才设变量） |
| 52 | `spike/MANIFEST.tsv` + `scripts/check.sh` + `scripts/lint-rules.sh`（§2.5） | ✅ `5c5f6c0`（`check.sh` 8 项全过；lint 15 条；`check-docs.sh` 第 4 阶段做） |
| 53 | 每次推送都跑的 CI（决策 15；只加文件，推不推由用户定） | ✅ `4a0d623`（`.github/workflows/ci.yml`：Linux 服务器测试 / macOS 模块测试 / 网页；还没推，GitHub 上没跑过） |
| 54 | 自测模式整理（§2.6：拆文件、`ProbeKey`、带种子的随机数、每个用例收拾自己的现场） | ✅ `7d2e936`（拆成入口 / 用例表 / 现场 / 报告 / 测试数据 / `Probes/` / `Cases/`；每项跑完核对现场，修前 16 项没收拾干净；界面测试 `SelfTestPartsTests` 9 条，修前 2 条失败；lint 加 `probe-keys` 到 16 条；自测 171 条全过） |
| 55 | 收紧 `public`：只留 App / 服务器真正用到的 | ✅ `279880e`（按名字去掉 367 处外面用不到的；`scripts/check-public.py` 修前列 365 处、修后 0；lint `public-unused`，共 17 条；`check.sh --linux` 全过） |
| 93 | 自测里另开一个标签（`spawnTab` / `showBoard` / `showMarkdown`）后，PDF 那扇窗口上移 33pt、关掉标签也不回原位（第 54 项时现场核对查出来，原因没查）：先查是不是新标签按存下的窗口位置开、标签组跟着它挪；用户真用时也会挪就按 `NATIVE-TABS-PLAN.md §10` 修，否则在自测里说明。另：2026-12-07 自测偶发「没收拾好现场」——窗口在 (40,95,1280,854) 与 (40,92,1280,857) 之间跳 3pt（高度差 3），同一包连跑 4 遍只 2 遍出现，一并查 | ✅ `56bffb3`（实测：标签组不挪窗口——另开 / 关掉前后位置一点不变。是自测写死的开跑位置 (40,60,1280,860) 放不进笔记本屏的可用区（Dock 占底下 97pt），AppKit 把窗口推上去、压矮，推的那一刻 Dock 大小不同就差 3pt。用户真用时窗口本来在可用区里，不挪。改成按屏幕可用区留边算开跑位置（修前「摆在可用区里」不成立：实际 (40,97,1280,852)），删掉 `dismiss` 里关标签后摆回位置的补丁；自测加 `tabsKeepFrame`；完整自测连跑两遍 181 条全过） |

**戊、第 2 阶段·删死代码与按决定增删**（§3）

| # | 项 | 状态 |
|---|---|---|
| 56 | §3.1 表里可以直接删的（分批，每批编译 + 全部测试） | ✅ `c617084`（核对清单 69 条，修前全在、修后 0；行为有变的两处补测试：选择题不挂空作答区、`/page.png` 缺参数回 400，修前各 2 / 3 条断言不过；服务器测试改走 `roundAsync`；`check.sh --selftest --linux` 全过） |
| 57 | 网页 AI 整块删（决策 1；含 §3.1 的「内置形态」那一行与通知 `.readerFind`） | ✅ `26616aa`（核对清单 11 条，修前全在、修后 0；会话绑定数据留着，`AIThread` 收成只读模型进 `UniCore`、MCP 直接读库，`AIThreadTests` 2 条；42 个本地化键随之删；`check.sh --selftest` 全过） |
| 58 | 去掉旧版升级兼容：打开集、v1 标签存档、`exs:` 前缀、老最近列表（决策 6；发布说明写明最低从哪一版升级） | ✅ `b1df158`（核对清单 5 条，修前全在、修后 0；最低从 v0.3.38 升级，已记进 `TODO.md`「下次发布日志要写的」；自测加「开文档不写打开集」，修前不过；`check.sh --selftest --linux` 全过） |
| 59 | 接上 frontmatter `aliases:`（决策 7）；旧引擎的别名表补丁先写测试再删 | ✅ `9902bd0`（新引擎递竖线前的目标，补丁删掉，核对清单 3 条修前全在、修后 0；`[[别名]]` 界面测试修前 3 条不过；只读 frontmatter 开头；改名不改别名有模块测试；`check.sh --selftest` 全过） |
| 60 | 给将来留的口子、只给 spike 用的函数（决策 12） | ✅ `86e6c63`（核对清单 10 条，修前全在、修后 0；测试改测真正在用的路径；`vectorPage` 挪进端到端工具；阅读区显示算式不动；`check.sh --selftest --linux` 全过） |
| 61 | 诊断代码整理 + P0-32 `OpenTrace` 只留分段计时（决策 13） | ✅ `23a3f23`（核对清单 14 条，修前全在、修后 0；四支文件开关日志合成 `UniCore` 的分通道 `DiagLog`，`DiagLogTests` 3 条；几何打点与 `[LIVE]` 删掉，只留自测计数；`OpenTrace` 无完成判定，自测 `openTimings` 修前不过；侧栏行错位兜底留给 T5；顺带修检查器「页数」被诊断文字盖掉，其余重键记第 94 项；`check.sh --selftest` 全过） |
| 62 | 删 18 个作废 spike（`markdown-properties-test` 已随第 56 项删，剩 17 个） | ✅ `0955ebe`（17 个修前全在、修后 0；`MANIFEST.tsv` 去掉对应行；引用它们的源码注释与 6 份方案文档改成「已删、从 git 历史找」，跟随器的验证改指 `FollowerStepTests`；`check.sh` 全过） |
| 90 | 两个剖析工具编不过：`page-buckets-cost`（起因是 SwiftUI 时代每帧分桶，已不存在）、`workspace-open-profile`（复刻 `DocTabModel.load` 的步骤，会和真代码走偏）——删掉，打开工作区的分段计时由自测量（第 20 项时发现） | ✅ `69fe409`（两个文件与 `MANIFEST.tsv` 两行删掉。打开文档的分段由真代码 `OpenTrace` 逐步写进 ws 日志、自测 `openTimings` 核对分段齐，启动 / 开工作区由 `DiagLog.time` 记——在真工作区上开 ws 日志就能量，不再需要复刻步骤的脚本） |
| 94 | `Localizable.strings` 两份各有 5 个同值重键（`Collapse` / `Name` / `Reading` / `Stop` / `Thumbnails`），没有查重检查：去重 + `lint-rules.sh` 加一条「同一个键只出现一次」（第 61 项时发现：诊断页的 `Pages` / `Ink` 重键把检查器的文字盖掉了） | ✅ `6d997ed`（两份各删 5 条后出现的同值重键，界面不变；`lint-rules.sh` 加 `strings-dup`，修前报这 5 个、修后过，共 18 条；整条管道按字节比，macOS 的 `sort` / `uniq` 按 UTF-8 规则会把「Add Note」与「Add Note…」当成同一个） |

**己、第 3 阶段·按主题重构**（先后见 §4.0）

| # | 项 | 状态 |
|---|---|---|
| 63 | T10 存储层结构（太大，拆成下面九步，一步一个提交） | ✅ 63.1~63.9 |
| 63.1 | SQL 小工具一份：`SQLiteDB.placeholders` / `chunked` / `columns(of:)` / `hasTable` / `metaValue` / `setMetaValue`、`SQLiteDB.Value(any:)`（DS B.4 / B.5 / B.6） | ✅ `7eb6820` |
| 63.2 | 声明式建表：`LibrarySchema.createStatements` + `addedColumns` + 短的 `migrate`（一个事务、只升不降）；「v1 一路补列」与「新建库」列集合相同；与安卓 `Schema.kt` 自动比对（只读安卓文件）（DS D.9 / F.4） | ✅ `abb9f72`（`LibraryStore` 2332 → 1943 行；`location` 建表语句带上 `is_relative`，与安卓逐字相同，新库列序不变；`LibrarySchemaTests` 3 项，比对把 `location` 改回旧写法会失败；**安卓要跟着改的**：`Schema.kt` 文件头与 `DDL` 注释里「逐条对应 Mac `migrate()`」「`location` 唯一形式上的出入」两处说法过时，只是注释） |
| 63.3 | 行映射：`Row` 按列名取值、每个模型一个 `init(row:)`，列名写错 / 类型变了不再静默成默认值（DS D.10、P0-18 时间那半） | ✅ `73b3139`（`SQLiteDB.NamedRow` + `query(_:_:named:)`：结果里没有的列抛 `.noSuchColumn`，NOT NULL 列不写默认值、可空列明写 `optional…`；21 个模型的 `init(row:)` 在 `LibraryRows.swift`（63.4 再跟着各表拆），`LibraryStore` 52 处调用改过去；**行为变化一处**：认不出的时间从「现在」改成 1970-01-01 并记日志（稳定、不会被当成刚改过）；`NamedRowTests` 5 项，其中「每张表塞一行、用对应映射读」在把一个列名写错时失败） |
| 63.4 | `LibraryStore` 按表拆成「对一条连接的函数」（`enum NoteTable` …），快照库写入（`location` 行、笔记行映射、网页文件哈希）复用同一份（DS C.1 / B.9 / B.10 / B.16） | ✅ `d710cd2`。**形状与原方案不同**：按表拆成 11 个 `LibraryStore+<表>.swift` 扩展文件（各表的 `init(row:)` 跟着走，`LibraryStore.swift` 只剩打开 / 迁移 / meta / 整库操作，327 行），不另造 `enum XxxTable` 再逐个转发——那样两百来个方法每个多一层空转发；只有**真有第二个调用方**的才写成对一条连接的静态函数：`LibraryStore.insertLocation(_ db:…)`（原来七处 SQL，离线副本 / 导出 / 上传的快照库也用它）、`LibraryStore.webFileHashes(_ db:)`（原来三处）。B.16 网页写入的笔记行**刻意不并**：它产出的是同步行，`created_at` 要保留服务器上的原始字符串，经 `LibNote`（`Date`）转一道会改写法、改指纹。`SnapshotWritersTests` 1 项 |
| 63.5 | 同步：`fetchPulled` 一份、`catchUp` 拆成「拉」与「应用」、`writeSyncBase` 一份、`Key` 一份、HTTP 的 JSON 结构体两端共用（DS B.1-B.3 / B.14 / B.17） | ✅ `f27e220`（分页拉取只剩 `SyncClient.fetchPulled`，多一个逐页筛的 `keep`；补拉拆成 `SyncClient.fetchCatchUp`（只走网络）/ `applyCatchUp`（只碰库），App 那份 `ServerSyncIO.applyCatchUp` 删掉、`fetchCatchUp` 只剩组拉取闭包（保证解码不在主线程）；基线整表重写 `MirrorStore.replaceSyncBase` 一份；服务器 `HostedWorkspace.Key` = `SyncClient.Key`；HTTP 的 JSON 结构挪进 `UniSync.ServerAPI`（`Paired` / `Info` / `Workspace` / `WorkspaceList` / `Upload` / `Change`），客户端与服务器都用它；`SyncPagingAndAPITests` 3 项，字段名钉成契约——安卓客户端也按这些名字解） |
| 63.6 | 「快照库 + 按库里的行拷文件资产」一个工具，`MirrorBuilder.create` / `ServerExport.prepare` / `ServerSyncIO.prepareUpload` 只留各自不同的那步（DS B.11） | ✅ `033a94d`（`UniStore.WorkspaceCopy`：`snapshotLibrary`（checkpoint + `VACUUM INTO` + 开连接，三处共用）、`copyAssets`（图片 + 网页文件按库里的行拷，离线副本 / 下载为本地共用；上传只列文件不拷，不用它）、`availableCapacity`（原来两份，下载为本地那份没有 Linux 分支）；`imagesToCopy` / `webFilesToCopy` 从 `MirrorBuilder` 挪过来。`ServerExport.prepare` 的 PDF 那一大段（排版本、问服务器、拷 / 下）只它自己有，没拆。`WorkspaceCopyTests` 1 项） |
| 63.7 | `withMirrorDB` 改成名字诚实的连接口（只在 Store / Sync 层用），App 层改调有名字的方法；表关系与日常说法挂在 `TableSpec` 上（DS D.1 / D.19 / B.12） | ✅ `ceb13c3`（`LibraryStore.withMirrorDB { }` → `public var connection`，注释写明给谁用：离线副本合并、服务器同步（含 App 的同步调度 `ServerSyncCoordinator`，它本来就是同步层）、服务器核心、测试；App 界面层唯一一处（`WorkspaceManager+Exercise` 判库有没有写过）改调新方法 `changeStamp()`；约 130 处调用由脚本按括号匹配改写成普通语句，再逐处核对（单表达式闭包、隐式返回、`do {}` 里没有会提前退出函数的 `return`），全部编译 + 测试通过。D.19 定为：App 用 `LibraryStore` 上有名字的方法（回收站 / 离线副本那些转发方法照留），存储 / 同步层用 `connection`。表关系已在 P0-20 收成 `TableRelations`；**日常说法**没挂到 `TableSpec`（Store 层没有 `L()`），改成 `MirrorReport.tableName` 一份覆盖全部同步表 + 通道表，服务器同步的冲突 / 删除确认改用它（补上 Agent / 日程 / 网页 / 通道表），`MirrorReportTests` 核对每张同步表都有人话；`Localizable.strings` 两份去掉 8 个不再用的键、加 6 个） |
| 63.8 | `ServerSyncCoordinator` 按 DS C.1 拆文件，「什么时候推」抽成纯值类型并测（DS F.5） | ✅ `25d97eb`（`UniSyncClient.PushSchedule`：停手 2 秒 / 至少隔 5 秒 / 每分钟兜底 / 库没改过不比对 / 同步自己写的不算本机改动，`PushScheduleTests` 7 项——测出「开工作区后约 2 秒推」的旧注释不对，实际第一秒就推，行为不改、改了说法；调度器拆成主文件（状态、冲突与删除确认、退出、错误，235 行）+ `+ClosedRound` / `+LiveSession` / `+PDFs` / `+Launcher` / `+Admin`，扩展里不能放存储属性，状态全在主文件；文件头时机表按 S4 现状改（DS E.3）；两条 Sendable 警告是原来就有的） |
| 63.9 | 收尾：`STRUCTURE.md` 补 `UniStore` 条目、各文档引用跟上 | ✅ `e9e3cf0`（`STRUCTURE.md` 加 `UniStore` 与 `UniSync` / `UniSyncClient` 两条、删掉指向已不存在的 `Sources/Store` / `Sources/Sync` 的旧条目（DS E.4 / E.5）；`SyncClient.recordPushed` 注释与 `PROTOCOL.md §9.5`「开着时只推」按现状改（DS E.6 / E.7）） |
| 64 | T2 `PersistedList` 推广到全部标注、画板、草稿纸（`PersistedList` 本身 P0-3 已用到 10 类；这里拆成四步） | ✅ 64.1–64.4（`WorkspaceManager` 里的薄包装没删：都是带缓存 / 通知的真入口，不是纯转发） |
| 64.1 | 每类标注一份「怎么读、怎么写、怎么删」：清空 / 装载 / 对账 / 收远端都在它里面，「快照先于列表」由代码保证（AS B1） | ✅ `1e238d3`（App 的 `AnnotationTrack` + `AnnotationTracks`（文字批注 / 高亮 / 图片笔记 / 书签 / 图层，一类一行）；`PersistedList.reloadIfClean`（纯逻辑，`PersistedListTests` 加一项）；`DocTabModel` 删掉 4 类各 3 个函数、`applyRemote` 五段同样的判断收成一行一类；界面测试 `AnnotationTrackTests` 2 项（订阅收到新列表时快照已就位、换篇对账不删上一篇的行、本机有没落库的改动时不换）；自测 181 项全过。草稿纸 / 笔迹走批量写、画板见 64.3，不在这里） |
| 64.2 | 远端行分类抽成纯函数（AS F15） | ✅ `550ae59`（`UniCore/Notes/RemoteNoteChanges.classify`：拉下来的行 + 内存里已落库的各类 id → 要重读的类 / 笔迹页 / 被删的笔迹；`DocTabModel.applyRemote` 只剩收集 id 与按类重读；`RemoteNoteChangesTests` 4 项：别的文档的行不算、删除行按 id 归类、默认图层行 id = 文档 id、笔记类型 meta 行） |
| 64.3 | 画板会话的装配 / 清理只留一份：`DocSession.installBoard` / `clearBoard` / `flushBoard`（AS B14） | ✅ `4ae9e86`（画板标签 `loadBoard` 与题目草稿纸 `ExerciseScratchHost.init` 都调 `installBoard`（快照先于数组由它保证；题目草稿纸从以前手写换算来的笔迹作 `unsavedStrokes`、不记快照）；`leaveBoard` / `closeBoardIfGone` 共用 `clearBoard`，四行结清收成 `flushBoard`；`clearScratch` 挪到 `DocSession`；画板改名后标题跟着改挪进 `persistBoardRow`，`DocTabModel` 四个转发函数删掉；界面测试 `BoardSessionTests` 3 项；自测 181 项全过） |
| 64.4 | 交卷后按库重读统计，不再手工累加（WF 二·B.10） | ✅ `20c76a0`（`LibraryStore.exerciseAttemptStats(ids:)` 与整表汇总同一份 SQL、只加「只算这几道」条件；`ExerciseWorkspace` 加同名方法；`ExerciseDeck` 交卷与判题后都按这一道重读（判题原来整表重读）；`ExerciseTests` 加三条比对：只算一道 = 整表里那一道、几道一起算、空；`check.sh` 全过、Linux 交叉编译过） |
| 65 | T1 标签内容只用 `TabContent` | ✅ 65.1–65.6（快速打开的目标带页码 / 行号等位置，比标签内容多，不并；`WorkspaceRegistry` 按窗口 / 按会话两张表的合并随 T3） |
| 65.1 | 侧栏选中键、标签存档键、前进 / 后退的目标都用 `TabContent`；「这一处还开得出来吗」只留一份（AS B2 / F3） | ✅ `76033e5`（`TabContent.rowID` / `init?(rowID:)` / `storageKey` / `init?(storageKey:)`，存档格式不变；删掉 `TabsModel.StoredTab`、`NavPlace.Target`、`SidebarNode` 与 `DocTabModel` 各自拼键；侧栏点开、拖拽排序里手写的 `md:` / `board:` 解析改用它；`WorkspaceManager.canShow` 供恢复标签与前进 / 后退共用（后退原来不查笔记 / 画板在不在）；`TabContentKeyTests` 4 项；`check.sh` 全过） |
| 65.2 | `DocTabModel` 只存一个 `content`，7 个互斥属性改成由它算出 | ✅ `b9cfb02`（`@Published var content`，`docID` 等 7 个名字改成只读、调用方不动；六处七项相或的判断换成 `content != nil`；`noteRef` / `exerciseScope` 的 `didSet` 挪进 `contentDidChange`、按新旧值比；自测加 `switchContent`（同一个标签依次换 7 种内容：标签报的内容、选中键、会话里上一种的状态、画板离开时落库），连同标签相关的 6 项 108 条全过；界面测试、lint 过） |
| 65.3 | 标签恢复计划抽成纯函数（AS F18） | ✅ `bd03c11`（`UniCore/Reader/TabRestorePlan.make`：认存档键、去掉打不开的、截断、挑活动项、还原共用标记（老存档按开的顺序每个目录第一个）；`TabsModel.restoreTabs` 只照计划开标签；`TabRestorePlanTests` 5 项；原方案的手工验证「多标签退出再开原样恢复」改成自测 `tabsRestore`（存档顺序与活动项、恢复出来的内容与顺序）；lint 过） |
| 65.4 | 「让某样东西显示出来」只留一份（AS B19 / MS B19） | ✅ `4e492df`（`AppDelegate+Show.swift`：`show(_ content:in:window:activate:)`，窗口 = 给的 / 眼下在用的 / 新开一扇，标签交给新加的 `TabsModel.open(_ content:)`，`activate` 一律「App 到前台 + 装着它的那扇提到最前」；删 `showDocument` / `showMarkdown` / `showBoard` / `showWebDoc` / `showInWorkspace` / `tabShowing`、`AppDelegate+Schedule.swift`，日程 / 习题 / 到原页是一行包装、挪进同一个文件；调用方 6 处自己写的激活 + 提到最前删掉；前进 / 后退的 `visit` 也用 `TabsModel.open(_ content:)`；`AGENTS.md` 速记与三份方案文档改名；自测加 `showContent`；`check.sh` 全过。行为变化：PDF 不再跨工作区找开着的标签（离线副本与原工作区里同一篇 id 相同时会切到别的工作区去）；工作区没开窗口时，链接 / MCP 开 PDF 也照常恢复那个工作区的标签组（原来只有 PDF 不恢复）） |
| 65.5 | 一扇窗口只留一个身份：标签 id（AS B21） | ✅ `75e3179`（`ReaderWindowController.windowId` 改成 `tabs.tab.id`，删 `TabsModel.windowID`、`DocSession.windowID`（Agent 面板宿主等改用 `session.id`）；MCP 的 `window_id` 从此与 `session_id` 相同（都是不透明 id，按它找窗口照旧）；`WorkspaceRegistry` 按窗口 / 按会话的两张表现在键相同，合并随 T3（AS D10）；窗口 / 工作区相关自测 8 项 133 条、界面测试、lint 过） |
| 65.6 | 窗格的整页内容只有一个槽位（RD B11） | ✅ `d7b0bd1`（`ReaderPaneController.page: PaneContentView?` 一个槽位，`mdView` / `exView` / `schedView` / `webView` / `imageView` 改成按类型从它取；`refresh()` 里五段「换了就拆旧建新」收成 `syncPage()`（不是标签要的就拆、没有就建、还是那一个就跟上），装卸挪进 `ReaderPaneController+Page.swift`；布局五段同样的摆法收成一段；自测 `switchContent` 每步加查窗格里的整页内容、阅读区、画板的纸；完整自测 279 条、界面测试、lint 过） |
| 66 | T3 状态变化通知的规矩 | ✅ 66.1–66.11（2026-12-09） |
| 66.1 | ④ 工作区一级的领域变化：`WorkspaceManager.events`（类型化），`NotificationCenter` 名字删掉 | ✅ `9064c4b`（`WorkspaceEvent` 13 种：习题内容 / 已做 / 作答、日程、自建目录、回顾点、笔记外部改动 / App 里存了、Agent 记忆 / 上下文、网页数据被同步改、网页跳页、PDF 下载完；拿得到工作区的订 `workspace.events`，平板同步订 App 级的 `WorkspaceEvents.all`；wiki 索引换成自己的 `changes`；删没人收的 `agentTurnsDidChange`；`exerciseRevision` 不再一次变化两条路各发一遍里的通知那条；订阅方 12 处改写、存观察者令牌的改成 `AnyCancellable`；界面测试 `WorkspaceEventTests`（七种写操作各发对事件、别的工作区收不到）；完整自测 279 条、lint 过） |
| 66.2 | ⑤ 偏好设置按键订阅；App 级的设置变化（快捷键、中英文留空）不走全局通知 | ✅ `e118b92`（`Prefs.changes(keys)`：全 App 只有它一处听 `UserDefaults.didChangeNotification`，记着各键的上一个值、值真变了才通知关心这个键的（不用 KVO：`scanEnhance.*` 键带点）；原来 11 处监听整包的改成各订自己读的键（阅读区：夜间 + 扫描增强 7 个键；窗格：平滑滚动跟随；参考窗 / 草稿纸 / 工具栏：夜间；笔架：收起；Markdown：字号、中英文留空、阅读背景；标签栏开关；OCR 面板：引擎、本机地址）；快捷键改用 `Shortcuts.changed`、中英文留空重排用 `MarkdownLook.cjkSpacingApplied`，两个通知名删掉；界面测试 `PrefsTests` 2 项；自测加 `prefsFollow`（夜间、平滑滚动跟随）——「始终显示标签页栏」在窗口第一次成为前台窗口时才生效，自测副本不抢前台，换回旧的整包监听实测也不动，不查；完整自测 283 条、lint 过） |
| 66.3 | ③⑦ 一次性命令直接调拥有者：平板的「广播再认领」改成按会话找到目标再调（AS D2）；「放个值等人来取」改 `PendingEvent`（AS D11） | ✅ `d758dce`（`AppModel.controller(forSession:)`：平板的打开文档 / 切画板模式 / 打开或新建画板直接找到它跟随的那扇窗口调，删 `PadOpenDocRequest` / `PadCanvasRequest` / `PadBoardRequest` 与窗口、标签里三段认领；Inspector 的「编辑 / 查看」原来发全局通知、各阅读区比会话 id 认领，改成 `onNoteCommand` 由窗口接到本窗口的阅读区（三个通知名删掉）；`UniCore/Support/PendingEvent`（在就当场送、不在就存着、接上时送一次）用于链接展开笔记气泡（原 `revealNoteID`）与日程去处（原 `scheduleFocus` + 手动 `objectWillChange.send()` 让窗格整个刷一遍来取）；AI 面板的 `threadUpsert` 随旧面板早已删掉；`PendingEventTests` 2 项；自测加 `padRequests`（四种上行 + 气泡 + Inspector 编辑）；完整自测 292 条、模块 / 界面测试、lint 过） |
| 66.4 | ②⑥ 不再把整个对象的变化往上转发（会话 → 标签 → 窗口）：订阅方按部件订；同一拍合并刷新用 `CoalescedRefresh` | ✅ `b3baf6c`（删掉会话 → 标签、标签 → 窗口两段转发；要画的直接订：窗格订会话 + 标签各一次（原来同一次变化收三遍）、标题栏订标签 + 会话、Inspector 订会话 + 标签、OCR 面板订会话、侧栏只订 `tab.$content`；三处「会话换了就重接」（`bindSession` 的比对 + 拆订阅，多标签同窗时期的写法，现在会话建好就不换）删掉；`UniCore/Support/CoalescedRefresh` 换掉六个视图各写一份的「下一拍合并刷新」；`CoalescedRefreshTests` 1 项；完整自测 292 条（平板写字时窗格 / 标题刷新次数照样在上限内）、界面测试、lint 过。会话本身仍是一个 `objectWillChange`——各订阅方只订一次、不再转发；按领域细分发布者没做，订阅方都要整段重画，细分了也省不下） |
| 66.5 | ① 模型类 `@MainActor final class`，只有设置页要的保留 `ObservableObject`；规矩写进 `AGENTS.md`，lint 加「`objectWillChange.send()` 只许在白名单」 | ✅ `2abeacc`（**改了原目标的一半**：`ObservableObject` 除了设置页要绑的，还留给「给界面一条整个对象变了的流」的类（会话、标签、工作区、参考窗等）——各订阅方本来就整段重画，换成手写的变化流只是重造一遍 `ObservableObject`；规矩改成「订一次、不转发」。没人订整包变化的 `TabsModel`、`WindowChrome`、Markdown 的正文盒子去掉 `ObservableObject`；`Shortcuts`、正文盒子补 `@MainActor`（跑在自己队列上的 `LANServer` / `MCPServer` / `NetWatch` 不加）；外面 5 处直接戳工作区 `objectWillChange.send()` 改调 `WorkspaceManager.stateChanged()`；lint 加 `owc-send`（不许从外面戳，共 19 条）；`AGENTS.md`「其余不变量」写进变化通知的规矩） |
| 66.6 | 会话直接持工作区、删工作区快照（AS D14） | ✅ `6e9b56f`（`DocSession.workspace`（weak），书库 / 画板 / 名字 / 路径 / 参考索引改成从它现读；参考索引由 `WorkspaceManager.cachedRefDocIndex` 缓存、书库变了自己重建，扫描页对齐切换后 `invalidateRefDocIndex()`；删 `syncWorkspaceSnapshot` 与三处调用；`padWorkspace` 不再按路径去登记表里找；界面测试 `SessionWorkspaceTests`；完整自测 292 条、lint 过） |
| 66.7 | 设备工具设置带来源、删三个重入标记；笔列表与当前下标一次改完一次广播（AS D3 / D4） | ✅ `cf1d8fc`（`AppModel.DeviceTools`（橡皮三项、书写锁定、相对粗细）+ `padTools`（平板手上那份）：改动合并到下一拍和平板那份比、哪段不一样发哪段（`DeviceTools.messages`）；平板改的先记成平板那份再写进本机，不回发——删 `applyingRemoteEraser / Lock / RelInk`，橡皮三项连改原来发三次、现在一次；笔列表广播合并到下一拍，删笔不再「先带旧下标发一次、再发一次纠正」；界面测试 `DeviceToolsTests` 2 项；完整自测 292 条、lint 过。中途一轮 `liveOnNewPage` / `matchPulse` 两条同时失败（3 次里 2 次），退回上一提交 3 次全过，带上改动再跑 4 次全过、完整自测全过：两条都靠屏幕出帧推进，那几次大概是屏幕熄了，记一笔） |
| 66.8 | 平板镜像只由变化订阅驱动（AS D5） | ✅ `1a10181`（前置 `6194d04`：`LANServer.recorder` + 自测 `padMirror`，先在原代码上跑过。页内笔迹 / 文字笔记 / 标记改由 `DocTabModel` 的订阅调 `syncPadMirror`，和平板那份（`padStrokesSent` / `padNotesSent` / `padMarksSent`）比：一样不发、纯追加只发追加帧、否则全量；删掉改动处的 15 处直接发与 `broadcastStrokeAppended`；平板发起的框选 / 剪切 / 粘贴 / 撤销（含零命中）当场 `replyPadMirror` 回两份，随后的订阅不发第二遍；草稿纸本来就是这套（`scratchStrokesChanged`），只改注释。自测 `padMirror` 核对每步平板那份与帧数（写字只发追加、擦空白不发、平板编辑各回一份、Mac 本机改只发变了的那份）；完整自测 326 条、界面测试、lint 过；PITFALLS「平板上行」记一条） |
| 66.9 | 草稿纸平板擦除的 6 个标记收成一个手势对象 + `Throttle`（AS D6） | ✅ `6bb33a8`（`UniCore` 加 `Throttle`（两次之间至少隔多久，没隔够排一次、到点按最新状态做）与 `PadEraseGesture`（攒点到这一轮末尾一起擦、手势中全量先欠着、抬笔或停 0.5s 补一份）；`AppModel` 上 6 个变量与 `queueScratchErase` / `flushScratchErase` / `armScratchEraseIdle` / `finishScratchPadErase` / `requestScratchFull` 换成这两个对象；单元测试 `ThrottleTests` 4 项；自测 `padMirror` 加擦除手势几步（连擦两批不发、抬笔补一份、不发抬笔停 0.5s 补一份），先在改之前的代码上跑过；完整自测 332 条、模块测试、界面测试、lint 过） |
| 66.10 | `WorkspaceRegistry` 只管「路径 → 实例」，窗口数问 `readers`，四张表删三张（AS D10） | ✅ `9a7fcd3`（删 `windowPaths` / `windowsBySession` / `rootWindowWorkspace`，留路径 → 实例与引用数；有没有窗口、激活哪扇、弹盘关哪几扇都问工作区的 `readers`；关窗只走 `ReaderWindowController.shutdown` 一条有序的路（先结清标签、再 `release`），收尾只在引用数归零时判一次（原来两条路各判一次，SwiftUI 时期关窗没有先后保证留下的）；`noteWindow` / `bindRootWindow` / `closeRootWindow` 删掉，弹盘切副本的「窗口出现就激活」改由窗口建好时调 `windowAppeared`；自测加 `registryWindows`；完整自测 292 条（含关工作区的 `backupRestore`）、界面测试、lint 过） |
| 66.11 | 通知名 / 队列名 / 拖放类型统一 `tech.xvanturing.` 前缀（AS B23，AL E9，WF 三·G7） | ✅ `6b2bdd2`（10 个通知名、4 个队列名、2 个拖放类型从 `com.xvan.UniReader.` / `com.xvan.unireader.` 改成 `tech.xvanturing.unireader.`（拖放类型照已有的 `layer-row` 写法用连字符）；存在偏好设置里的窗口位置名 `UniReaderReaderWindow` 不改（改了各窗口记的位置就丢了）；安卓的包名 `com.xvan.unireader` 是安卓仓库的事、不动；lint 加 `id-prefix`（共 20 条）；完整自测 297 条、界面测试过（中途一轮 `ink` 报窗口位置变了：起点在副屏 (-376, 1492)，显示器布局在跑的过程中变了，单跑两次、再跑完整自测都过）） |
| 67 | T4 编辑菜单与单键走响应者链、其余定向调用（先写演示程序定落点，§7 第 1 条） | ✅ 67.1–67.3（2026-12-09；Inspector → 阅读区、平板请求两条已在 66.3 做完，气泡链接是 P0-10，删除确认归第 69 项） |
| 67.1 | 编辑菜单七项与单键走响应者链（WC D1，RD D1；§7 第 1 条） | ✅ `54d19ae`（演示 `spike/responder-chain-probe.swift` 实测：`NSWindow` 本身接 `undo:` / `redo:`，焦点在窗口上时撤销停在窗口、落不到控制器，其余五项落到窗口控制器；文字框 / 网页 / Markdown 编辑区当第一响应者时自己接。照此定：阅读区与草稿纸实现 `EditSurface`，窗格给落点（习题页的草稿纸、开着的草稿纸 / 画板，否则阅读区）；剪切 / 拷贝 / 粘贴 / 删除 / 全选由 `ReaderWindowController` 接，撤销 / 重做与单键由 `ReaderNSWindow` 接（`sendEvent`；焦点在文字框 / 网页里照系统的来）；菜单项 `target = nil` 用标准动作。删七个通知、两处本地按键监听、`MenuActions` 的分流与 `textEditingHasFocus`、`markdownEditorHasFocus` / `markdownTextHasFocus` / `webViewHasFocus` 三个函数（合成 `NSWindow.typingHasFocus` / `undoBelongsToText`）。行为不变：纸开着时选笔 / 换工具的键仍归阅读区。界面测试 `MainMenuTests` 加编辑七项一条；自测加 `editMenu`；完整自测 349 条、界面测试、lint 过。§7 第 1 条的分歧：两份报告各说对一半——视图自己实现，但撤销只能在窗口上接，见 PITFALLS） |
| 67.2 | 「最近的工作区不见了」当场弹框，删 `missingRecentName`（WC D4） | ✅ `c70bfaf`（`openRecentWorkspace` 移出列表后在本窗口当场弹 sheet；删注册表的 `missingRecentName`、侧栏对注册表的订阅与 `checkMissingRecent`、用不到的 `isKeyWindow`；自测加 `missingRecent`；完整自测 352 条、界面测试、lint 过） |
| 67.3 | `open_web_page` 带路径：交给 `show` 带参数，删 `.webDocNavigate` 与静态 `rememberPath`（MS D4） | ✅ `16f0dda`（`AppDelegate.showWebPage(_:path:in:activate:)`：显示后把路径交给装着它的窗口——网页视图已在就当场 `navigate(to:)`，否则记在标签上（`pendingWebPath`，带网页 id），建视图时按它开（`WebDocView(startPath:)`）；删工作区事件 `.webDocNavigate` 与 `WebDocView.rememberPath`（原来先改写「上次看到哪一页」的本机记忆）；自测 `showContent` 加三项（不带路径停在入口、开着时当场跳、没视图时建的时候按它开）；完整自测 355 条、界面测试、lint 过） |
| 68 | T5 侧栏按段增量更新 | ✅ 68.1–68.2（2026-12-09；第 61 项留下的行错位核对、整棵重建兜底与 `[SIDEBAR]` 打点一并删了；卷路径匹配（F6）P0-2 时已进 `VolumeScopeTests`） |
| 68.1 | 建树、增删挪、上移下移、展开记忆抽成 `UniCore` 纯函数（WC C1-1 / B8 / F2 / F4 / F5 / F7） | ✅ `bc9aea5`（`SidebarTree`：各段建树规则、节点种类 / 身份 / 所属段，`MirrorMonitor.Notice` 挪成 `MirrorNotice`；`SidebarDiff`：兄弟节点按身份的删 / 插 / 挪步骤；`SidebarOrder.shift`：上移下移（不连续多选保持间隔）；`SidebarExpansion`：展开记忆（含祖先、转为导入搬位置）；`noteMoves` 挪进 `SidebarTree`。侧栏改用它们、仍整棵重建。模块测试 `SidebarTreeTests` 10 条（含 300 组随机增删挪）；完整自测 355 条、界面测试、lint 过） |
| 68.2 | 侧栏按段订阅、按节点身份增量更新，删补丁（WC D12 / D15，CN 二.1） | ✅ `c08061b`（各段订自己的发布者：书库 `$documents` / `$name`、笔记 `$noteTrees`、画板 `$boards`、网页 `$webDocs`、习题 `$exerciseSummary` + 两个习题事件、提示条、日程；同一拍并成一次（`CoalescedRefresh`），后台标签攒着、露面前补。变了的段重建值、按身份和屏幕上的比：删 / 插 / 挪，留下的显示变了才重画（`Kind.looksSame`：书读到别的页不重画），选中 / 展开 / 滚动位置原样留着；新来的段头 / 目录按记忆展开；照抄别的标签的展开状态只展开 / 收起不同的。书行标记（保持离线 / 服务器关联 / 移除本机文件）改发 `WorkspaceEvent.documentMarksChanged`（D15），盘插拔重画书行与笔记段头。删：订 `objectWillChange` 整棵重建、点三角后推迟 0.45 秒、停手 0.5 秒核对行位置 + 兜底重建、`[SIDEBAR]` 打点、`refreshExerciseDoneRows`。自测：`import` 改断言「12 本只更新书库段、不整棵重建、和重建的树一致」，新 `sidebarSegments`（分组 / 顺序 / 笔记目录 / 画板，每步只动对应段、和整棵重建的树逐行一致、选中跟着走、改名只重画一行），`exercise` 加「书库 / 笔记段不动」与一致性核对；探针 `sidebarExerciseRows` 换成按段计数 + `sidebarRowsReloaded`） |
| 69 | T6 工作区一级的事只做一次 | ✅ 69.1–69.3（2026-12-09；副本提示改可合并的后台任务（D14）P0-2 时已做（`MirrorMonitor` + `CoalescingRunner`）；方案里的「手工：开 3 个标签插拔外置盘」改成自测 `workspaceOnce`） |
| 69.1 | 插拔盘时「书在不在本机」由工作区一级重算一次（WC D5） | ✅ `cba6a5d`（`WorkspaceWindows.observeWorkspace` 订卷挂载 / 卸载，重算 `localFileFlags` 一次并发 `.documentMarksChanged`；侧栏不再自己订卷通知。探针 `ws.localFileFlags`；自测 `workspaceOnce`：开三个标签插一次拔一次只重算 2 次；`sidebarSegments` 单独跑时自己补一本书。完整自测 374 条、界面测试、lint 过） |
| 69.2 | 同步要确认删除时只弹一次、弹在眼下在用的那扇（WC D5） | ✅ `fc3f558`（`WorkspaceWindows` 订 `$status` 一次，`offerDeleteReview` 挑 `preferred`；删 `ReaderWindowController.observeDeletePrompt`（原来每扇各订、先到先得，弹在最先开的那扇）。自测 `workspaceOnce` 加：三扇里只弹一个框、弹在最后露面的那扇。完整自测 375 条、界面测试、lint 过） |
| 69.3 | `register` 的「后开窗口补摆一次」与 `$documents` 订阅体合成 `applyDocuments(to:)`（WC B14 / D17） | ✅ `6ec963d`（攒到下一拍改用 `CoalescedRefresh`，注释写清为什么不能靠订阅本身：订阅只在第一扇登记时建、书单没变就不再来） |
| 70 | T7 笔迹几何共用（含 P0-25、P0-36） | ✅ 70.1–70.2（2026-12-10；收尾的 `session.inkEdited()` 不需要了：页边软边界本来就跟着 `session.$strokes` 的订阅走，`inkMovedRev` 与提交后补调的 `refreshCanvasMargin()` 一并删掉；平板长按判定状态机（AS F4）与安卓 `PadConst.LP` 的向量留到安卓那一轮） |
| 70.1 | 框选 / 擦除 / 外框 / 页尺寸 / 画板锚点 / 图钉的几何收成一份（RD B1 / B2 / B4 / B8 / B9，AS B4-B9 / B17，AL B4） | ✅ `70d4cbd`（`UniCore/Ink/`：`LassoGeometry`（选中框外扩、手柄命中、起手判定、按手柄算缩放比、预览变换与手柄外框、光晕宽）、`LassoRegion`（Mac 松手的多边形 / 平板选区解析与命中）、`InkSelection`（页内 / 画布的命中、刚性平移、缩放、删除；返回改过的那份数组，没改不写回）、`InkEdit.erase`（整笔 / 局部、带外框预筛，页内与纸上共用）/ `lineTo` / `scaledWidth`、`InkStroke.bounds(padding:)`、`InkWire`（线上点集解码、笔迹字典、布尔字段）、`PinGeometry`、`PageAspect.fallback`、`BoardLayout.anchor` / `viewportY`；`InkPaste` 挪进 `UniCore`。App：`DocSession+InkSelection`（`moveInk` / `scaleInk` / `deleteInk` / `moveScratch` 一族，四条路都调）、`DocSession.pageSize` / `pageAspect`（平板 `layout`、长按判定改用它，P0-25）；`ReaderView+Lasso`、`ScratchPadNSView`、`AppModel` 平板页内 / 纸上的框选与剪贴板、两份擦除、两份点集解码与笔迹字典、两份尺子落点都改调共用的。模块测试 `InkSelectionTests` 16 条（含擦除预筛与逐点算 200 组随机对照、画板锚点往返）；界面测试加旋转页的 `pageSize`） |
| 70.2 | 自测：四条路径同一套规则 | ✅ `fef8b69`（自测 `lasso`：平板经上行入口、Mac 经阅读区松手提交，把同样的笔挪过页边——都停在页边、形状不变、两边结果相同；缩放线宽跟着变；四步撤得回；局部 / 整笔擦除、隐藏图层不被擦；纸上框选不夹、放大、局部擦） |
| 71 | T13 习题模型与界面 | ✅ 71.1–71.6（2026-12-10；`ExerciseDeck.swift` / `ExerciseOriginal.swift` 已在第 2.3 节挪好；平板列表线格式的向量文件留到安卓那一轮，Mac 侧先用模块测试钉住） |
| 71.1 | `Exercise.swift` 拆 7 个文件；`ExerciseScope` 改「清单 × 位置」两维（AL C1 / D3） | ✅ `7a4951f`（范围键一字不变，模块测试 `ExerciseScopeTests` 钉住九种组合的键；拆开后 check-public 认出 28 个多余的 `public`） |
| 71.2 | 导入校验改 `throws`；原题框校验收成 `ExerciseRegion.validate` 一处（AL D4 / B19） | ✅ `f73209b`（导入、MCP 改题、App 拖框三处同一份规则；`validate` 带页数时顺带查跨页越界，MCP 两处补查删掉；`ExerciseRegionValidateTests`） |
| 71.3 | 题号 / 题型名 / 页码 / 结果那行 / 复制文字收成 `Exercise+Display`（WF 二·B.5-B.7、F.2、F.3） | ✅ `9cb0f72`（`ExerciseDisplayTests`：九种对错组合的句子、谁判的、+N、跨页、完形填空、复制不带答案） |
| 71.4 | 题组的变化通知（WF 二·D.1-D.3、B.9、D.10） | ✅ `706ec6f`（每份一个 `changes`、来源作参数、`perform` 并成一次；题组自己订库变化；清记录在刷新时对账、`forgetAnswers` 删；练习页 / 列表各自订、露着才画；平板同步只订平板开着那组；自测 `padExercise`） |
| 71.5 | 练习页拆排版、正文先量后摆；`StaticMarkdownView`（WF 二·C.1、D.5-D.7、B.8，一·E6） | ✅ `882fb32`（界面测试 `testOneLayoutPassSettles`） |
| 71.6 | 平板习题列表一项的线格式抽成 `ExerciseWire.entry`（AS F16）+ 文档 | ✅ `8272a3c`（`ExerciseWireTests`：flags 各位、shown 1/2/3、correct 0/1/2、填空 / 主观题不发答案与书上作答） |
| 72 | T8 MCP（含 P0-24；`open_schedule` 改 `.navigate`，决策 14） | ✅ 72.1–72.6（2026-12-10；T8 目标清单全部做完。审计里不在 T8 目标内的 MS 条目——B6 出页图流程、B12 深链、B15 时间格式、B18 地址、B19 激活、B20 SHA-256、D5 目录筛选、D10 依赖方向、D11 / D12——按原分工归各自的清理项） |
| 72.1 | `MCPArgs` 补读取器、id 前缀解析一份（MS B3 / B4 / D13，P0-24 的 G5 / G6 / G12） | ✅ `952e506`（`MCPArgs` 加 `double / strings / object / objects / rect / enumValue`，报错带路径；`MCPIDLookup` 一份规则、12 处改用；工具里 `args.raw` 直读从 44 处减到只剩逐条退回的导入 / 改题 / 网页编辑三类解析器；语义模式不再跑关键词候选查询；`maxDeleteIds` 改名 `maxBatchIds`；MCP 工具目录在自测里也装配；模块测试 `MCPArgsTests`、`SearchTests` 加一条，自测 `mcpArgs`） |
| 72.2 | 「跟随 Agent」统一拦、`open_schedule` 改导航级（决策 14）、工作区解析一份（MS D1 / D2 / B2 / G8 / G11） | ✅ `11de1e0`（`MCPCatalog.call` 对 `.navigate` 统一拦，`open_document` 标 `handlesFollow` 自己判断，`create_web_page` 的 `open` 也照开关；`open_web_page` 加 `activate`；`MCPFacade.workspace(containing:explicit:)` / `candidateWorkspaces` 一条规则，7 处 + 习题 / 画板的候选顺序改用；`WriteTarget` 改名 `AnnotationTarget`；模块测试 `MCPCatalogFollowTests`，自测 `mcpArgs` 加三条） |
| 72.3 | 业务规则下沉 UniCore、P0-24 余下几条（MS D9 / B16 / D6 / D7 / G7 / G9 / B21） | ✅ `256a7b2`（`ExercisePatch.apply`、`ExerciseImport.assignChapters` 挪进 UniCore；`BoardLayout.pageIndex` 画布与 MCP 出图同一条归页规则，分页画板出图只画和这一页交叠的图片；文章归属用 `PassageOwner` 枚举；`list_annotations` 按真实页数解析页范围；`DocReader.pick` 是 `read_pages` 与搜索索引共用的「OCR 还是 PDF 文字」规则；模块测试 `ExercisePatchTests`，界面测试 `DocReaderPickTests`） |
| 72.4 | 整数范围只在 schema 写一次、页范围 schema 一份、注册分组按用途改名（MS D3 / B5 / E17） | ✅ `edea991`（`MCPCatalog.call` 把顶层数字参数夹进 schema 的 `minimum` / `maximum`，16 处手写 `min(max(...))` 删掉（schema 早已声明同样的范围）；`MCPSchema.pageSpec(limited:example:whenOmitted:)` 替掉三份手写 `anyOf`；`registerBatch1…8` → `registerReading` / `Viewing` / `Writing` / `Exercises` / `AgentContexts` / `BoardsAndSearch` / `Memories` / `Schedule`；模块测试一条、自测 `mcpArgs` 一条） |
| 72.5 | 读批注一份快照、搜索种类枚举、全部只读工具的输出结构校验（MS D8 / B10 / B11，P0-11 扩展） | ✅ `c7271a7`（`annotationSnapshot`：列表 / 关联 / 改 / 删都「先结清再以库为准」；`SearchIndex.Kind` / `SourceKind` 枚举，`Hit.groupKey` 合并与去重共用；自测 `mcpReadSchemas` 校验 32 个只读工具、4 个写明跳过原因，`spike/mcp-schema-audit.py` 删掉；习题「哪一组」的 schema（B23）此前已收成 `exerciseScopeSchema`） |
| 72.6 | 习题说明 MCP 与 Agent 面板共用一份（MS B8） | ✅ `2353f5a`（`MCPGuidance.exercises`：取 Agent 面板那份（带 `exercise_link`）并补上 MCP 那份独有的 `get_current_view` 一句；`MCPGuidance.server` 插值引用；`MCPGuidanceTests` 加这一项） |
| 73 | T11 Markdown 文本扫描只有一份规则 | ✅ 73.1–73.2（2026-12-10；`SearchText` 切块是跨端契约，按计划没动） |
| 73.1 | frontmatter / 围栏代码块一份规则 `MarkdownScan`；大纲合并；标题倍率常量一份（AL B10，AM B.4 / B.5 / F.3） | ✅ `6395a4d`（链接保护区、Inspector 目录、MCP `read_markdown` 大纲（现在就是 `MarkdownOutline.headings`）、气泡宽度估算与块级折算、日程说明、Agent 回复「复制代码」六处都改用它，`FencedBlockScan` 删掉；按 UTF-16 切行（`\r\n` 在 Swift 里是一个字符）；行为变化：四个反引号的块里的 ``` 不再提前关块、没收尾的 frontmatter 不再吞掉后面的标题；模块测试 `MarkdownScanTests` 7 条） |
| 73.2 | `[[…]]` 扫描一份 `MarkdownLink.wikiMatches`、`#page=` 只留 `NoteIndex.pdfAnchor`、不扫的目录名一条规则（AL B8 / B9 / B11） | ✅ `d0f5210`（引用 / 出现处 / 附件 / 关联 / 改名联动 / 平板笔记图片 / 日程说明七处改用它，行号二分收成 `MarkdownScan.LineStarts`；日程说明原来按行找、按反引号切，四个反引号的代码块认不出，图片嵌入会被改成链接——都按笔记那套了；`MarkdownImport.isHiddenName`：五处、大小写统一为不分；模块测试 3 条） |
| 74 | T12 OCR 与页面文字只有一份规则 | ✅ `f7348b3`（2026-12-10；`OCRWatermark.visible` 替掉四处 `mask` + `zip`（会话那处有自己的掩码缓存，照旧用 `mask`）；`OCRPagePayload.decodeAll` 替掉三处读库 + 解 JSON；`Support/CancelFlag` 替掉 `TextSearch.Token` / `ScanAlignCancelFlag`；OCR 行分组（MS B7）、门槛常量与「OCR 还是 PDF 文字」（P0-24）此前已在 `OCRLines` / 72.3 做完；模块测试加 `visible` 与 `mask` 一致一条，自测 `search` / `findInDoc` 过） |
| 75 | T9 设置项的键与默认值只定义一次 | ✅ `f981da1`（2026-12-10；设置页 14 个字面量键改成读取方旁边的常量 + 默认值（`BackupService` / `WorkspaceManager.trashRetention*` / `PageRenderEngine.cacheLimit*` / `ReaderPaneController.scrollInterp*` / `ReaderView.matchPulse*` · `boxSelectMerge*` / `LANServer.autoStartKey` / `ServerSyncCoordinator.largePDF*` / `MCPServer.configHostKey` / `PaddleOCR.engineKey` / `TabsModel.ShareKind.settingKey`），lint 新规则 `appstorage-literal`；`NightMode` 一处（键、读、切换、跟随系统，11 处字面量与两份切换收掉）；备份间隔 / 保留期的几档与文字一份（原来设置页「每天」、备份窗「每 24 小时」）；`Shortcuts.reserved` 由 `MainMenu.fixedShortcuts`（装配菜单时登记）生成；`SemanticSearchSettings.Provider` 枚举与 `apiKey`（视图不再直接写钥匙串）；设置窗壳挪进 `Sources/Settings/`，红线 ② 的 lint 白名单去掉；界面测试 `ShortcutReservedTests` 两条） |
| 76 | T14 界面公共件 | ✅ 76.1–76.6（2026-12-10；红线③④的观感项（弹窗、浮窗卡片、管理窗外观没变）留给用户目检） |
| 76.1 | 弹窗工具 `Alerts`（WC B1） | ✅ `ab50a8b`（`Alerts.present`（有窗口挂 sheet、否则整个 App 模态，NSAlert / 存开文件面板两种）替掉约 30 处 if-let 写法；`Alerts.confirm`、`Alerts.askText`（去掉首尾空白、空的不回调、回车 = 确认、预填全选）替掉 4 处只输一行的弹窗；带格式器 / 标签框 / 网页 prompt / 允许留空的几处照旧；界面测试 `AlertsTests` 两条） |
| 76.2 | 面板基类与公共小部件进 `Window/Common/`（WF 三·B1，RD B16） | ✅ `931456e`（`StackPanelController` + `SheetKit` → `Common/StackPanel.swift`，基类自带 `inner`，13 份 `private var inner` 删掉，基类的 `headline` 用 `SheetKit` 那份；`ClosureMenuItem` / `ClosureButton` / `ButtonActions` → `Common/ClosureControls.swift`） |
| 76.3 | 工具栏按钮工厂 `ToolbarItems` + 弹出框开关 `PopoverToggle`；两个目录面板同一外壳（WC B11 / B15） | ✅ `c0eb8b3`（阅读窗三个工厂、参考窗两个工厂改调 `ToolbarItems`（图标尺寸作参数），参考窗工厂里夹带的「目录」那枚逻辑挪回它自己的分支；阅读窗 `present(_:from:)`、参考窗 `showPicker` / `showContents` 改用 `PopoverToggle`；`ContentsPanelController` 外壳，PDF / 笔记目录只给列表；菜单与工具栏的夜间切换已在第 75 项收成 `NightMode.toggle`；界面测试 `ToolbarItemsTests` 两条） |
| 76.4 | 浮窗卡片的显隐与标题字一份（WF 三·B4） | ✅ `6890393`（外壳 `FloatingCardView` 与几何 `FloatingCardGeometry` 此前已三张卡片共用（P0-15）；这次把三份淡入淡出收成 `FloatingCardView.fade(_:show:stillHidden:)`（参考窗气泡也用），标题字样式收成 `FloatingCardView.titleLabel(truncating:)`；界面测试里量真卡片的用例照旧过） |
| 76.5 | 自动保存一份 `AutosaveScheduler`；整页笔记正文改普通属性（WF 一·D3 / 二·B.2） | ✅ `d1057ed`（整页笔记（Combine `debounce` + 退出补存）与题目笔记（`DispatchWorkItem` + 退出补存）都改用它；`MarkdownDocView` 的 `TextBox: ObservableObject` 删掉，正文是 `var text` + `didSet`，原来订 `$text` 的三处（自动保存、外部换的推给编辑区、查找命中数）收进 `textChanged()`；界面测试 `MarkdownSaveFailureTests`、自测 `sharedTabKeepsUnsaved` / `leaveContent` / `mdEmbed` / `exercise` 过） |
| 76.6 | 紧凑编辑框一份 `MarkdownNoteEditor.makeCompact`；「列表 + 编辑一条」基类 `RecordListSheetController`（WF 二·B.8 / 三·B6） | ✅ `3e50013`（批注编辑框、题目笔记、填空 / 主观题作答三处装配改调它；Agent 上下文 / 记忆两个管理窗只写各自的列、编辑区和存删（531 行 → 基类 270 + 两个子类各约 90）；界面测试 `RecordListSheetTests` 抓到并修了「点新建后编辑区有时不可写」（原来先设 `addingNew` 再取消选中，取消选中走 `commitEdits` 把它清掉）） |
| 77 | T17 发布脚本 | ✅ `1d30a54`（`scripts/lib/macos-build.sh`：读改版本号、archive + 导出（带 `-derivedDataPath build/dev` + `-disableAutomaticPackageResolution`）、校验签名、公证只认 `status: Accepted`、装订打 zip，`package.sh` / `release.sh` 都 source 它；appcast 插入挪成 `scripts/lib/appcast-insert.py`、标记串当参数传（与改前内联版逐字节对比一致）；两份文件头的错字（公证配置名、「重建采集页」、「两个地方」）改正；`scripts/tests/release-lib-test.sh` 10 条 + shellcheck 进 `check.sh`；`selftest.sh` 编译前跑 mdcore / xcodegen（AM G.6）此前已修。2026-12-10 用户同意后跑了一次 `package.sh`（`d65d2b7`，0.3.45）：产物只在 `build/` 下，DerivedData 前后都是 313 个目录、没多出新的，公证 accepted；顺带两个脚本补上可执行权限 `1a3e611`） |
| 78 | T15 页图出图（红线⑧） | ✅ 完成（用户 2026-12-10 确认「全部按方案做」）：78.1 `9ce6c12` 缓存键改成结构体 `RenderKey`；78.2 `85d84cc` 纸色 / 空隙色 `ReaderPalette`、页宽可用宽 `FitWidth.available` 各收成一份；78.3 `052df42` 参考窗夜间切换只替换不清空；78.4 `0d63711` 收笔交接合成一个处理函数 `syncInk`；78.5 `04f6a33` 草稿纸只留一个帧驱动；78.6 `b042203` 删掉程序化滚动后的 0.3 秒禁报窗口（先量：窗口里没有位置不同的程序化通知）；78.7 `e4fd270` 三处共用「页图槽位」`PageImageSlots`；78.8 `fd1820b` 贴片 / 实化范围 / 出图优先级 / 窄内容居中抽成纯函数并补模块测试。宽度策略：参考窗、草稿纸页底图与平板统一成一张阶梯（互相命中缓存）；阅读区仍按屏幕像素精确取（页宽对上屏幕像素最清楚，改阶梯会多出图、多占内存），没并进阶梯 |
| 79 | T16 Anim：只做不改输出的部分（决策 16） | ✅ `c240e8a`（AM A 的死代码此前已删；7 份 `step` 收成 `AnimKits.step`（B.1）；列表解析收成 `Args.items` + `Args.intList(_:range:like:)`，`Set` 版 `ints` 与 `cidrList` 也走 `items`，报错文字照原样拼（B.2，新测试 `AnimArgsTests` 钉住四种报错）；`AnimImageCache` / `GrapherImageCache` 骨架收成 `SnapshotCache<Key>` + `SnapshotPicture`（B.3，界面测试 `SnapshotCacheTests`）；`AnimState.swift` 改名 `AnimEngine.swift`（B-2）。向量 `UNIREADER_WRITE_VECTORS=1` 重生成后 `spike/anim-vectors.txt` 逐字节不变；安卓这轮不动（套件注册表、超长函数拆分、报错补全仍等安卓那轮）） |
| 80 | T18 拆仍然超长的文件与函数 | ✅ 80.1–80.16（2026-12-10；口径写进 `scripts/check-long-funcs.py` 并进 lint：逻辑函数一律 ≤ 80 行，豁免自测用例、`UniAnim`（等安卓那轮）、MCP 工具定义、`WireCodec` 分派组） |
| 80.1 | `SidebarViewController` 按主题拆（WC C1） | ✅ `d27d855`（2112 行 → 主体 600 + `+Cells` 行视图 / `+Drag` 拖拽 / `+Menus` 右键菜单与弹窗 / `+QuickLook` / `+SelfTest` + `SidebarNode.swift` + `SidebarViews.swift`（大纲视图、书那一行）；跨文件要用的成员由 `private` 改 internal，行为不变；界面测试、自测 `sidebarSegments` / `mirrorMerge` 过） |
| 80.2 | 侧栏三个超长函数（行视图 150 / 书的菜单 92 / `menuNeedsUpdate` 85 行） | ✅ `11c8348`（段头 5 份收成 `sectionCell`，书行 / 笔记段头 / 提示行各一个函数；`menuNeedsUpdate` 改调 `buildMenu(_:for:)`，图片 / 习题 / 笔记目录各一个构建函数，去掉只当作用域用的 `do { }`；书的菜单拆成服务器那组、排序与分组、文件位置三个；自测 `sidebarSegments` 加三条按顺序核对分组段头 / 书 / 笔记目录的菜单项） |
| 80.3 | `ReaderWindowController` 按主题拆（WC C2） | ✅ `ad553f6`（1757 行 → 主体 680 + `+Toolbar`（工具栏、动作、弹出面板）/ `+WorkspaceMenu` / `+Notes`（笔记动作与小窗）/ `+Menu`（响应者链菜单动作、菜单校验、编辑菜单）+ `ReaderNSWindow.swift`；工作区菜单仍是扩展、没另立 `WorkspaceMenuController` 类（只挪不改）；界面测试、自测 `tabsKeepFrame` / `switchContent` / `showContent` / `registryWindows` / `prefsFollow` 116 通过） |
| 80.4 | `InspectorViewController` 按页拆（WC C3） | ✅ `450e5f8`（1706 行 → 主体 613（视图 / 订阅 / 切页 / 刷新 / 列表分页）+ `+Today` / `+Links` / `+Agent` / `+Info` / `+Notes` / `+Reviews` / `+Widgets` + `InspectorParts.swift`（`InspectorRows` / `InspectorCard` / `FlippedStackView` / `MenuFeeder`）；`loadView` 83 行拆成三个 `install…`；仍是扩展而不是每页一个子控制器（只挪不改，子控制器化要动订阅与刷新，留给以后）；界面测试、自测 `inspector` / `scrollInk` / `sidebarSegments` 33 通过） |
| 80.5 | `ScratchPadNSView` 按主题拆（RD C） | ✅ `3c2274f`（1604 行 → 主体 706（状态 / 刷新 / 布局 / 同步滚动 / 底图 / 工具条接线）+ `+Input`（指针 / 滚轮 / 拖动 / 右键）/ `+Pages` / `+Selection`（框选、剪贴板、编辑菜单）/ `+Images` + `ScratchToolbarView.swift`（工具条与纸样选择器）；另查过前几组拆分没有被继承来的同名方法静默接走的 private 成员；界面测试、自测 `lasso` / `boardBatch` / `scratchPanEmpty` 22 通过） |
| 80.6 | `AppModel` 按主题拆（AS C） | ✅ `63a24fc`（1448 行 → 主体 580（状态 / 会话注册）+ `+PadInput`（手写路由、框选、撤销与剪贴板、自由文字）/ `+RadialMenu`（选笔盘与长按）/ `+Undo` / `+PadPush`（推页元信息、布局与视口）；界面测试、自测 `ink` / `inkHandoff` / `lasso` / `padRequests` / `padMirror` / `highlightUndo` 91 通过） |
| 80.7 | `AgentChatNSView` / `DocTabModel` / `WorkspaceManager` 拆文件 | ✅ `34bcdf1`（`AgentChatNSView.swift` 里另外 6 个类型各进自己的文件（菜单、对话条目、图片缩略图、上下文占用、输入区 + 输入框），主文件 356 行；`DocTabModel` 1287 → 659 + `+Loading` / `+ScanAlign` / `+Persistence` / `+RemoteSync`；`WorkspaceManager` 1126 → 456 + `+Documents` / `+Annotations`；完整自测 450 通过） |
| 80.8 | `MCPFacade` 拆文件；`WireCodec` 按 `PROTOCOL.md §4` 小节拆 | ✅ `e48642b`（`MCPFacade` 1065 → 233：Markdown 那段并进 `+Markdown`、批注与写入并进 `+Annotations`，读取目标解析 / `get_current_view` / `goto` 成 `+View`；`WireCodec` 的 `encode` / `decode` 两个各约 400 行的 switch 拆成 8 组（控制 §4.1、状态下发分文档与笔迹两组 §4.2、实时流 §4.3、草稿纸 §4.4、画板 §4.8、习题 §4.9、Markdown 阅读与标记 §4.10/4.11），`case` 原样搬、只改分派；`TEST_RUNNER_UNIREADER_WRITE_VECTORS=1` 重写后 `spike/wire-vectors-swift.txt` 逐字节不变、JS 交叉比对 257 通过、UDP 客户端 6 通过；自测 MCP 三项 89 通过、平板四项 71 通过） |
| 80.9 | 800~1000 行的五个文件 | ✅ `01cd241`（`AgentChat` 949 → 722（几个模型结构体进 `AgentChatModels.swift`，`AgentImageFile` 单独一个文件）；`DocSession` 897 → 583（`+Search` / `+OCR`，状态属性留在主类）；`MCPTools+Exercises` 858 → 620（作答与批改成 `+ExerciseGrading`）；`QuickOpenController` 827 → 343（`+Results` 过滤排版与正文命中、`+Table` 键盘与表格）；`WorkspaceManager+Markdown` 811 → 382（`+NoteEdit` / `+NoteImport`）；lint 的 `ocr-runs` / `owc-send` 白名单跟着改到 `DocSession+OCR.swift`。完整自测 441 通过、7 条失败——Mac 锁屏，依赖屏幕刷新的 `marks` / `inkFullPage` / `liveOnNewPage` / `matchPulse` 在上次全过的 `34bcdf1` 上同样失败；解锁后在 `7886dda` 之后补跑完整自测 461 条全过） |
| 80.10 | 超过 150 行的四个函数 | ✅ `01f1f4b`（`ScanAlignDetector.measure` 191 行 → 按步骤拆成数暗像素 / 取坐标 / 歪斜角 / 切行 / 每行边缘 / 聚类，内层循环照旧裸指针（`ScanAlignTests` 过）；`layoutOverlay` 187 → 一个 `OverlayPass` 带公共参数，文字批注 / 图片笔记 / 草稿纸 / 书签 / 回顾点各一个函数（新自测 `overlayPins`）；`importExercisesTool` 181 → 题目 schema、文章校验、分组、逐题读成草稿、按目录补章节各一个函数（新自测 `mcpImport`：走真工具导入、退回原因、分组导入）；`searchTool` 164 → 输出 schema、按模式跑两路并合并（`runSearch`）、结果标题行各一个函数，`SearchIndex.keyword` 的返回类型起名 `KeywordHits`） |
| 80.11 | 120~150 行的三个函数 | ✅ `8f8680c`（`ServerExport.prepare` 141 → 拷文件 / 排 PDF 清单 / 拷下 PDF 三步，新模块测试 `ServerExportTests`（不连服务器：本机有的拷进 `PDFs/` 并补 location、没有的算缺书、笔记带过去、新库不记服务器）；`AppModel.handleInk` 138 → 设备级消息 / 实时流 / 图层请求 / 其余请求转发；`MCPFacade.updateAnnotations` 123 → 每种标注一个改法函数 + 字段检查 + 写回，新自测 `mcpUpdateAnnotations`（一条不合规整批不改、三种一起改进会话、重复 id 报错）） |
| 80.12 | 100~120 行的六个函数 | ✅ `e99d4eb`（`DocTabModel.bind` → 阅读位置 / 库与目录 / 笔迹与图层 / 标注 / 草稿纸与画板五组（订阅顺序不变）；`AppModel.init` → 服务状态 / 平板请求 / 取图提供者 / 工作区事件，两段补发列表起名 `announceOnStart` / `resendToNewClient`；`ExercisePracticeView.refreshState` → 题头 / 选项 / 输入区 / 结果 / 说明几行；`MCPMarkdownText.apply` → `ChangedRegions` 记账 + `applyReplace` / `applyInsert`；`MirrorBuilder.create` → 拷 PDF / 写血缘 / 记借出（顺手删掉 `estimate` 里没用的变量；`UniStore` 改动：模块测试、服务器测试 62 条、Linux 交叉编译都过）；`ScheduleItemEditor.init` → 四个 `setUp…`） |
| 80.13 | 90~100 行的七个逻辑函数 | ✅ `fec907f`（`read_pages` 的逐页挑文字与截断成 `pageTexts`；`SearchSources.all` → 文档 / 笔记 / 工作区级三组来源（顺序不变）；`MCPFacade.annotations` → 每种标注一个 `list…`；`ExerciseRegionPicker.show` → 画布 / 滚动区 / 外框；`AgentTranscript.apply` → 用户图片 / 用户文字 / 正文与思考共用 `appendStream` / 工具调用 / 工具更新 / 计划；`BoardPagesPanel.build` → 本页 / 所有页 / 外框；`PageMarksLayer.draw` → OCR 调试块 / 水印 / 一条标记各一个画法函数，新界面测试 `PageMarksLayerTests` 离屏出图按像素核对） |
| 80.14 | `UniStore` / `UniCore` 里的五个长函数 | ✅ `8884379`（`MirrorApply.write` → `skipReason`（孤儿 / 路径撞 / hash 撞）+ `upsert`；`MirrorApply.apply` → `fillDerived`（OCR / 图片 / 网页文件 / 扫描对齐补齐）+ `recordSync`；`StatsStore.exercises` → 条数 / 按文档与章节 / 按标签三段；`MCPStats.object` / `text` → 书库、习题、日程各一段。模块测试、服务器测试 62 条、Linux 交叉编译、App 编译、自测 `mirrorPush` / `mirrorMerge` / `padMirror` 都过） |
| 80.15 | 最后五个逻辑长函数 | ✅ `c5687a0`（`MCPProtocol.dispatch` → `callTool` / `readResource`；`DocTabModel.load` → `resetForNewDocument` / `loadDocumentState` / `restoreProgress`；`PageRenderEngine.request` → `produce`（异色缓存反转 / 磁盘读回 / 现渲三条路，反色失败照旧接着现渲）+ `render` + `ciContext`；`InkRenderCG.drawStroke` → 马克笔 / 铅笔 / 圆珠笔与钢笔各一个画法函数（算法不动）；`ScheduleItemEditor.arrange` → 四段排版。自测 `openTimings` / `tabsRestore` / `leaveContent` / `ink` / `lasso` / `smoke` 等 88 通过） |
| 80.16 | 七个视图装配函数；超线检查进 lint | ✅ `7886dda`（`WorkspacesWelcomeView.init` → 左栏 / 工作区列表；`ServerPanelController.viewDidLoad` → 配对区 / 连接区；`QuickOpenController.init` → 外壳 / 输入行 / 范围按钮 / 结果；`ExercisePracticeView.init`、`ScheduleTabView.init`、`MirrorSheet` 的 `viewDidLoad`、`ExerciseTabView.init` 各按区拆开；新 lint 规则 `long-funcs`（`scripts/check-long-funcs.py`，现 22 条），`AGENTS.md` 跟着改；自测 `padExercise` 每步计数前先等上一拍排着的刷新落完（与前面写习题的用例连跑时偶尔多算一份全量）） |

**庚、第 4 阶段·文档**（§5；每个主题做完当场改对应文档，这里只做收尾和检查脚本）

| # | 项 | 状态 |
|---|---|---|
| 81 | 各文档「待用户实测」清单逐条改成自动测试；只剩观感的登记进 `docs/MANUAL-CHECKS.md` | ✅ 完成（2026-12-10）：登记与分拣做完（81.1 `f4aff54`：317 条逐条分成已自动 / 待写测试 / 观感 / 真机外部，明细 `records/MANUAL-CHECKS-TRIAGE.md`，观感与真机的登记成 M- 条目）；待写自动测试分批补：81.2 `574d429` MCP 两组、81.3 `a3acb76` ⌘P、81.4 `4f041ad` 画板同步、81.5 `3e4a2d9` 自动下一题、81.6 `c921d73` 原题按框裁、81.7 `91c1af6` 标签之间界面状态、81.8~81.17（`4add13d` 画板分页、`4ad323a` 转为导入、`012c5f9` 改名联动、`bdbb032` 本地书菜单、`8ba4a79` 笔迹按页装载、`bb240b2` 网页课件数据、`a011de3` Agent 改名挪目录、`37a2801` 服务器镜像只读（顺带修掉镜像笔记照样能打字）、`75e05d3` 页边宽、`2122cf3` 跟随平板滚动）、81.18~81.37（第二档：新建文件夹、出图工具、搜索退回（补上 auto 的原因说明）、平板删改名草稿纸与书签、引用目录多路径、`[[` 候选（修两处）、网页课件显示与 Range、anim 播放控制、代码块着色与打字耗时、关最前面的标签与 ⌥S、日程页、习题分组 / 练习页 / 标签恢复 / 原题框选表 / 跨页原题 / 自动翻题 / 键盘、自建目录、⌘P 空输入），另「重做上次做错的」两条，共补 99 条；之后 81.18～81.84 接着补完第二档与夹具（临时服务器自测夹具、假 ACP Agent、自测全程不碰钥匙串），分拣明细现在 A 213 / 观感 C 19 / 要真机 D 73 / 过时 19，最后 3 条用户 2026-12-10 定了、已做完：日程 184 补上「停在上次那一天」（存档另记 `scheduleDay`，新旧都认）并让切标签记返回历史不再依赖通知先后；Markdown 159 按新引擎的规矩改清单、补界面测试；anim §17.8-3 窄宽度 B 树关键字字号按格宽定（Mac / 安卓同改）；顺带「不关联 PDF 的习题分组」能拖、顺序存住。分拣明细 A 216 / 观感 C 19 / 要真机 D 73 / 过时 19，待写自动测试的一条不剩。补测试时查出并修好：服务器镜像笔记能打字、`[[` 候选切标签留在屏幕上 / 粘贴后弹不出、语义搜索退回不说原因、参考窗第一次落在屏幕原点、大画板小地图骨架卡主线程 5.7 秒（各组清单见 `MANUAL-CHECKS.md` 汇总表的 B 列，测法与代码入口在分拣明细里） |
| 82 | `REQUIREMENTS.md §9` 需求清单与验证（决策 19：全收；决策 11：长按切笔写 1 秒） | ✅ 82.1 `2fc7185`、82.2 `f4aff54`（正文改成现状、旧说法原样存 `records/REQUIREMENTS.md`；§9 约 110 条 R-，验证引用由 `check-docs.sh` 核对；原先没验证的 20 条进表，其中快捷键默认表、相对路径、不改 PDF、阅读进度补了自动测试，同一路径同一实例已有自测，其余标「无」或指向 M-） |
| 83 | `PITFALLS.md` 整理 | ✅ `b83fe2b`（旧引擎整节 24 条原样挪到 `records/PITFALLS.md`（引用已删 spike 的标上删除提交号）；浮动标签栏删掉；`isTerminating` 按代码改对（⌘Q 不关窗，由 `applicationShouldTerminate` 逐扇结清）；Tahoe 工具栏改写成 `NSToolbar` 现状；Agent 面板「按段显示」改成每条正文一个只读视图；`tile()` 补上唯一例外、`.gap` 写明适用范围；变化通知规矩（T3）替掉「高频状态别挂 `@Published`」；工作区库口径与 `AGENTS.md` / `SQLite.swift` 一致；67 条加 `P-<模块>-<序号>` 编号，lint 查着的注规则名；`AGENTS.md` 速记跟着改；`history/2026-11.md` 一处指向挪走的条目改到 `records/`） |
| 84 | `TODO.md` 整理 | ✅ `4dc5188`（「当前状态速览」里做完的 18 条与已修的 `MirrorApplyTests` 写死日期那条原文挪进 `history/2026-12.md`，速览只留接手要知道的现状；写法过期的改写：引擎版本以 `MDCORE_TAG` 为准、schema 路径改到 `UniStore`、0c 安卓公式改说「换同一个引擎」（原指向已不存在的 BUILD-DETAILS「RaTeX」）、`INK-CORE-UNIFY-PLAN.md` 已不在仓库、性能欠账里 SwiftUI 时代的派发那行注明路径已不存在、「打开集」已删；6b～6e 与第 10 条里「已写、待用户实测」的清单挪去 `MANUAL-CHECKS.md`（第 81 项）；0b 注明 `WorkspaceCreateTest` 自 v18 起已知失败；`HISTORY.md` 条目数按实际改对（12 月 10 条）；`CLEANUP-NOTES.md` 原文挪到 `records/`，原处一行指路） |
| 85 | `STRUCTURE.md` 补全（含「包与模块」一节、按目录的文件清单） | ✅ `8b7f1ba`（新「包与模块」一节（五个库、谁依赖谁、`public` 规矩）；「各模块说明」分 7 个主题，补存储层、离线副本子系统、增量落库、笔记模型、`AppDelegate` / `AppFront` / `WorkspaceRegistry`、诊断、快捷键、侧栏、参考窗、`Sources/Server/`、草稿纸与画板、自测与 Probe、Sheets 与 Window 各子目录；第 63.9 项（`e9e3cf09`）误删的 MCP / Agent / 深链 / 阅读区 / 设置 / 引擎 / 习题 / OCR 等条目从 `26616aa3` 找回、逐条对照现在的代码改过；§5.4 点名的错句改对；「按目录的文件清单」覆盖全部 510 个 Swift 文件（`check-docs.sh` ④ 核对）；`InlinePanelHeaderView` 文件头去掉已删的咨询 AI） |
| 86 | 代码注释走样 | ✅ `35a8228`（59 个文件约 160 处，只动注释（去掉注释后与上一版逐字相同，脚本核对）：指向已删 SwiftUI 类型（`ContentView` / `PageStreamView` / `ReaderSurface` / `RootView` / `SidebarView` 等）的现状描述改成现行 AppKit 类型，纯历史的留一句来历；「见 SwiftUI 版注释」理由丢了的 5 处从 `cc55dbd^` 找回原理由写回本地（实化范围只扩不缩有上界、缩放动画的演进、⌘0 途中按 1:1、图层不用 `.low`、侧栏拖放）；把已删 `web/` 采集页当对端的改指安卓 / `server/web` / `spike/wire.js`，「三端」改「跨端」；旧引擎接口的说法改成 markdown-engine-native 的现状；`Quiet` 注释按 T3 改对；已不存在的类型名清单交给第 88 项的检查） |
| 87 | 交叉引用、方案文档现状摘要、`AGENTS.md`、`server/AGENTS.md` | ✅ `729d3cd`（§5.6 点名的 18 份方案文档现状摘要按代码改写（各加「2026-12-10 再核对一次」，正文实现记录旁加「现状：…」不删历史；离线副本按决策 20 以代码为准）；分拣发现的清单矛盾原地注明（QUICK-OPEN 64、EXERCISE 33/37/97~99、SIDEBAR-DRAG 69、MARKDOWN 128、ACP 153~156）；各文档「待用户实测」状态句补上 M- 编号；`SELFTEST.md` 访问口与用例表按代码补齐；`server/AGENTS.md` 去掉写死的测试数、模块规矩改成依赖 `UniReaderKit`；`AGENTS.md` 验证一节（`swift spike/…` 改成 MANIFEST）、`check.sh` 含文档检查、测试分工指向 `MANUAL-CHECKS.md`、文档地图补 §9 与 `MANUAL-CHECKS.md`；`docs/README.md` 补索引；代码里两处坏引用（`AGENTS.md「约束激活顺序」` → P-AGENT-03、`TODO.md「已知待办」` → Backlog）改对；`check-docs.sh` 全过） |
| 88 | `scripts/check-docs.sh` | ✅ `40c995a`（`scripts/check-docs.py` 查六件事：§9 每条验证引用真实存在（S/U/T/X/A/L/M）、MANIFEST 保留的集成 / 向量 / 夹具 / 生成器都被 R- 引用、「文件名 §N」「文件名「节名」」能解析（带目录前缀的按目录找；records 里编号一致的算数）、STRUCTURE 文件清单齐全、注释里不出现已删类型名（来历句放行）、HISTORY 条目数；进 `check.sh` 的 docs 一步。首跑扫出 32 处：补 6 条 R- 引用（wire.js / UDP 夹具 / OCR 夹具 / 借出向量 / anim 向量 → 新 R-MD-06 / 网页笔迹向量 → 新 R-SYNC-06），`URL-SCHEME-PLAN.md` 一处更正说明、`lint-rules.sh` 一处指向全局规矩的引用改写；现全部通过） |

**不在本轮（只记着；2026-12-10 用户再次确认：这一节不算进本轮清理，清理到此结束）**：安卓子仓库 `android/AGENTS.md` 的插桩测试命令（CN 五.0）；安卓 `local/mirror/MirrorApply.kt` 指着已删的书的题要摘下来照写（P0-35，`EXERCISE-PLAN.md §33.2`）；局域网取图要令牌（决策 17，安卓要跟着改）；`Mirror*` 改中性名（决策 18）；
Anim 的结构性重构（决策 16）；跨端向量文件挪目录（§2.4）；`TODO.md`「性能欠账」各条（用户 2026-09-07 定「先记录，不做」，含 2026-12-05 记下的后台窗口滚动时整页画笔迹约 80ms 一页）。

---

# 1. 第 0 阶段：先修正确性

### ~~P0-0 摸底（最先做）~~ ✅ 2026-12-05

- 4 个写死 `schemaVersion == 28` 的 spike 改成 `== LibraryStore.schemaVersion`：`spike/exercise-test.swift:50`、`agent-context-test.swift:83-84,174`、`agent-memory-test.swift:84-85,181`、`schedule-test.swift:106-107,252`（DOC 发现 1，CN 四.2）。
- 在 Mac 上把 DOC §7 标「迁入 / 保留」且不需要设备的 spike 全跑一遍，再跑 `bash scripts/selftest.sh`，把通过 / 失败记成基线表（写进 CN）。已知会编不过：`spike/mcp-server-test.swift`（MS F1）、`spike/search-test.swift`（MS F2），先记为已知失败，根因在 §2.3 修。

**P0-0 结果（2026-12-05）**：4 个写死 28 的改成「新库 / 升级后的库记当前版本」+「版本不低于该功能引入时的版本」（不写死 29，下次升版本不再坏）。
基线：DOC §7 里「迁入 / 保留」且只要编译器（或 `build/dev` 产物）的 88 个 spike 在 Mac 上逐个跑，**78 个通过、10 个不过**，不过的全是编译清单过时或已知问题：
- 清单缺文件（源文件后来拆分 / 改名）：`canvas-margin-test`、`ink-edit-test`、`ink-undo-test`（缺 `WebAssets.swift`）；`night-invert-test`、`page-disk-cache-test`、`page-layout-test`（缺 `ScanEnhance.swift`）；`scratch-tiles-test`（缺 `InkLayerModel.swift`）。
- 已知：`mcp-server-test`（MS F1）、`search-test`（MS F2）。
- `agent-user-bubble-test`：抽命令的脚本漏了上一行的变量定义（不是 spike 的问题）。
- 跑完 `git status` 只有那 4 个文件：会重写跨端向量的几个（`wire-codec-test`、`anim-vectors`、`web-ink-vectors` 等）写出来与仓库里逐字节相同。
这 10 个随迁进 `UniReaderKit` 一并解决（模块整体编译，不再靠每个 spike 手写清单）。

下面按严重程度排：数据丢失 / 损坏 → 崩溃 → 线程错误 → 用户看得见的功能坏掉。

### ~~P0-1 同一条 SQLite 连接上的事务不排他：后台事务回滚会带走主线程的写~~ ✅ 2026-12-05（`TransactionIsolationTests` 修前 4 条全失败、修后全过；`InkCompactionTests`；自测 `inkCompaction`）

**做法与结果**：`SQLiteDB.transaction` 从 BEGIN 到 COMMIT 持连接的锁、写事务改 `BEGIN IMMEDIATE`；删掉 `exclusiveTransaction` 和 `batchWrite` 「并进别人事务」的分支，`writeNotesBatch` / `writeBoardItemsBatch` 改成普通事务并抛错（调用方暂时 `try?`，P0-3 处理）；整理笔迹挪成 `InkCompaction`，在 `LibraryStore.openBackgroundConnection()` 开的连接上跑、可取消（关工作区时停）。规矩写进 `SQLite.swift` 类型说明、`PITFALLS.md`「工作区库」与 `AGENTS.md` 速记。
与原改法的差别：「`transaction` 里断言在主线程」挪到 P0-2——离线副本合并是最后一个在后台线程用界面那条连接开事务的地方，P0-2 把它挪到自己的连接后再加断言；在那之前，合并期间界面那条连接被持锁（合并大的工作区时界面可能停顿一下，分支上未发布）。


- 用户看到的：打开服务器工作区那一刻（后台在整理笔迹、主线程在拉服务器改动），刚写的笔迹 / 批注可能没进库，或者一边报「已在事务中」失败；界面上没有任何提示。
- 根因：`SQLiteDB.transaction` 不持锁（锁只按单条语句）；`batchWrite` 发现别人开着事务，就把自己的写并进去（注释原话「写进它那个事务里，随它提交」），那个事务一回滚就一起丢。★
- 位置：`Sources/Store/SQLite.swift:20-40`、`:182-202`；`Sources/Store/LibraryStore.swift:1056-1064`、`:1476`（`compactInkPoints`，由 `Sources/App/WorkspaceManager.swift:240-245` 放到全局队列）；`Sources/Sync/SyncClient.swift:244`、`:186-190`。
- 改法（选型见决策 5）：推荐「后台维护（整理笔迹、离线镜像合并）用自己的第二条连接 + 短批次事务；主连接上的多语句事务只在主线程开，`transaction` 里断言所在线程」，删掉「并进别人事务」的分支；WAL + `busy_timeout` 让两条连接排队，排不上就按 P0-3 报错，不再静默。
- 验证：`UniStoreTests` 两条——后台事务进行中主线程写一行、后台随后回滚，断言主线程那行还在（改前失败）；两个线程同时开事务，断言都成功。服务器 `swift test` + Linux 交叉编译（服务器也编这个文件）。
- 把握：机制已核代码；实际撞上的频率需实跑。来源：DS D.2 / G.3 / E.2 / E.15，WF 三·G2。

### ~~P0-2 离线镜像：`@MainActor` 的方法在后台线程上跑，而且每个标签窗口各跑一份~~ ✅ 2026-12-05（自测 `mirrorPush` 修前 3 个标签推 3 次、修后 1 次；`MirrorSyncTests` 4 条、`CoalescingRunnerTests` 3 条；自测「全程检查」）

**做法与结果**：建副本 / 估算 / 干跑 / 合并 / 自动推送 / 找源盘 / 找已有副本挪成 `UniStore` 的 `MirrorSync` 静态函数，按两个文件夹做事、两边各开自己的连接、做完关掉（拔掉的盘不会被顺手建出空库：`Failure.notAWorkspace`）；`WorkspaceManager+Mirror` 只剩主线程上备参数、`await` 结果、合并后让两边界面跟上（`afterMirrorMerge`）；建成的副本由 `makeMirror` 自己挂到最近记录上（原来挂在面板的回调里，面板先关了就不挂）。提示条与自动推送挪到工作区一级的 `MirrorMonitor`（一个工作区一个，`UniCore.CoalescingRunner` 保证同一时刻一趟、跑着时来的合成一趟），侧栏只订阅 `notice`；两张镜像面板改 `async` / `await`，关面板时停找源盘与干跑。P0-1 挪过来的「界面那条连接只在主线程开事务」做成计数 + 首次日志（`expectMainThreadTransactions` / `offMainTransactions`），不让调试包崩，自测「全程检查」核对为 0。
口径更正：`REQUIREMENTS.md §8.1` 等处「同一个库只许一个连接」改成「只许一份内存快照」（不带快照的后台活各开自己的连接，决策 5）。原改法里「每个工作区一个可取消的 `Task`」由 `CoalescingRunner` 实现；插盘刷新等其余工作区一级的事仍随 T6。


- 用户看到的：同一工作区开着 N 个标签、又有离线副本时，每次切走 App，就有 N 个后台任务同时往同一份副本推改动；建镜像 / 同步预览 / 合并写入也在后台线程碰当前工作区的库。可能结果：副本重复或缺行；主库连接被并发用坏（2026-09 曾因此崩过，见 `SQLite.swift` 头注释）。
- 根因：`WorkspaceManager` 是 `@MainActor`，`makeMirror` / `mirrorDryRun` / `mirrorApply` / `mirrorApplyFromSource` / `autoPushToMirror` 继承主线程隔离，却在 `DispatchQueue.global` 上调（Swift 5 模式不报错），还读 `WorkspaceRegistry.shared` 的主线程字典；副本提示挂在每扇窗口的侧栏上，`noticeBusy` 只挡住同一个侧栏。★
- 位置：`Sources/App/WorkspaceManager+Mirror.swift:105,126-130,185,235,274,295`；`Sources/Window/Sidebar/SidebarViewController.swift:57-62,155-169,2049-2116`；`Sources/Window/Sheets/MirrorSheetControllers.swift:130-136,207-214,226-251,479-504,526-558`。
- 改法：①镜像计算拆成 `nonisolated static` 函数，参数显式传（连接按 P0-1 的结论；注册表查询先在主线程做好）；②「副本提示 + 自动推送」挪到工作区一级，每个工作区一个可取消的 `Task`，侧栏只订阅结果（T6）；③两张镜像面板改 `Task.detached` + `await`，关面板时取消（顺带去掉十几处手写的跳回主线程，WF 三·D13）。
- 验证：`UniStoreTests`：同一副本连发两次推送请求，断言第二次被合并、结果与串行一次相同；手工：开 3 个标签 + 离线副本，切走 App，日志里只有一次推送。
- 把握：隔离违规与 N 份并发已核代码；是否真写坏数据需实跑。来源：WC G5 / D5 / D14，WF 三·G2 / D13，AS G2，DS E.2。

### ~~P0-3 写库失败被吞掉，快照照样更新：改动静默丢失、不会重试~~ ✅ 2026-12-05（自测 `persistRetry` 修前 4 条全失败、修后全过；`PersistedListTests` 5 条、`WriteFailureTests` 3 条）

**做法与结果**：建 `UniCore` 模块，`SnapshotDiff` 挪进去，新加 `PersistedList`（`load` / `clear` / `diff` / `commit(diff, failed:)` / `write(upsert:delete:)`）；`SQLiteError.closed` 单列；`writeNotesBatch` / `writeBoardItemsBatch` 返回没写成的 id → 原因；`WorkspaceManager` 里对账用的写函数（笔迹 / 图层 / 批注 / 高亮 / 书签 / 图片笔记 / 草稿纸 / 画板行 · 页 · 图 · 笔迹）改成抛错，库关了抛 `.closed`；会话的 11 个 `persisted*` 改成 `PersistedList`，`DocTabModel` / 画板 / 题目草稿纸的对账只记写成功的，没写成的留到下次并记 `[PERSIST]` 日志（`Sources/App/PersistResult.swift`）。图层自愈不再自己另写一遍库，交给对账。MCP 直接写库的几处改成把错误报给 Agent（原来报成功）。用户看得见的出错提示随 P0-7。
留给 T2：远端行分类、`applyRemote` 六段合一、每类「怎么写库」的小协议、删 `WorkspaceManager` 的薄包装。


- 用户看到的：盘满、卷被拔、约束冲突时，笔迹 / 批注 / 书签没进库，界面照常；之后对账再也比不出差异，下次打开就没了。
- 根因：`DocTabModel.persist*` 写完无条件 `persisted* = current`；写库函数内部 `try?`（App 层 66 处 `try? store.<写>`，`WorkspaceManager.swift` 占 37 处）；`writeNotesBatch` / `writeBoardItemsBatch` 逐条 `try?`；`SQLiteDB.close()` 的设计就是「关了以后抛错，上层一律 `try?`」，于是「库已关」和真失败分不开。★
- 位置：`Sources/App/DocTabModel.swift:1144,1221,1242-1253,1280,1333,1362,1396,1458,1468`；`Sources/App/WorkspaceManager.swift:936-944` 等；`Sources/Store/LibraryStore.swift:1056-1061,1427-1432`；`Sources/Store/SQLite.swift:74-80`。
- 改法：`SQLiteError.closed` 单列；写方法改 `throws` 或返回没写成的 id；引入 T2 的 `PersistedList`，`commit` 只把写成功的条目记进快照，失败的下次还在差异里，同时打日志、交给 P0-7 的统一提示。这条就是 T2 的第一步，提前做。
- 验证：`UniCoreTests`（`PersistedList`）：让第 2 条写失败，断言快照里没有它、下一次 `diff()` 仍含它；`UniStoreTests`：关库后写抛 `.closed`，约束冲突抛别的错误。
- 把握：已核代码；触发需要写失败。来源：AS G1 / B1，DS D.11 / E.16，CN 一.1。

### ~~P0-4 查询中途出错被当成「没有更多行」~~ ✅ 2026-12-05（`SQLiteQueryErrorTests`：修前 2 条失败、修后全过）

- 用户看到的：读库遇到 I/O 错误 / 忙时返回半截结果。最坏的一条路：同步时 `SyncClient.localChanges` 读到半截指纹表，把读不到的行当成「本机删了」推删除；`SyncDeleteGuard` 只在超过 50 行或 20% 时才拦。
- 根因：两个 `query` 的 `while sqlite3_step(stmt) == SQLITE_ROW` 循环结束后不看返回码。★
- 位置：`Sources/Store/SQLite.swift:133`、`:179`；`Sources/Sync/SyncClient.swift:146-172`。
- 改法：循环后 `rc != SQLITE_DONE` 就抛 `SQLiteError.step`。
- 验证：`UniStoreTests`：注册一个在第 N 行报错的自定义 SQL 函数，断言 `query` 抛错（改前返回 N-1 行）。服务器测试一起跑。
- 把握：行为已核代码；触发频率低，但后果是推删除。来源：DS G.1 / F.2。

### ~~P0-5 旧版打开新库会把 `schema_version` 改小；迁移不在事务里~~ ✅ 2026-12-05（`SchemaVersionTests` 修前 2 条失败；服务器 `testNewerSchemaUploadIsRejectedAndLeftUntouched`）

- 用户看到的：在装旧版的另一台 Mac（或外置盘、离线副本、安卓模式 1 写过的库）上打开新版写过的工作区，版本号被降下来，之后无法从版本号判断表结构，同步也会被服务器的版本检查拒绝或混写；迁移中途失败会留下半升级的库。
- 根因：`migrate()` 末尾无条件写 `schema_version = 29`，没有「库比本版本新」的判断；整段迁移没包事务。安卓 `Schema.kt:469` 只在更低时写，服务器 `HostedWorkspace.swift:103-108` 直接拒绝。★
- 位置：`Sources/Store/LibraryStore.swift:223-607`（`:605-606`）；迁移注释漏了 v28 → v29（`:602-604`，DS E.11）。
- 改法：库版本 > 本版本 → 抛专门的错误，界面提示「需要新版 UniReader」，不动库；版本只升不降；迁移包一个事务。声明式建表留到 T10。
- 验证：`UniStoreTests`：造一个 `schema_version = 99` 的库打开，断言报错且版本仍是 99；迁移中途注入失败，断言版本不变。跨端：规则与安卓、服务器一致，安卓不用改。
- 把握：已核代码。来源：DS G.2 / D.9。

### ~~P0-6 还原备份：先关连接、再删库、再复制，失败就丢库或卡死~~ ✅ 2026-12-05（`LibraryFileSwapTests` 5 条 + 自测 `backupRestore` 跑完整流程：还原后磁盘上的库是那份备份、还原点是还原前的库、不留临时文件）

- 用户看到的：删除失败被吞掉 → 复制报「已存在」，连接已关，App 不退出也不能用；复制失败 → 工作库已经没了（还原点在，但要用户自己去找）。
- 根因：`teardown()` 之后 `try? removeItem` 三个文件再 `copyItem`。★
- 位置：`Sources/App/BackupService.swift:196-219`。
- 改法：先把备份复制成库旁边的临时文件；关连接后 `replaceItemAt` 原子替换（`-wal` / `-shm` 一并处理）；任何一步失败都不退出，并告诉用户还原点在哪（「先落还原点」这一步保留，红线⑪）。文件替换抽成 `UniStore` 里的 `LibraryFileSwap.replace(db:with:)`。
- 验证：`UniStoreTests`：目标目录只读、备份文件缺失两种情况，断言原库完好、函数抛错；正常情况断言新库能打开、无残留 `-wal`。
- 把握：已核代码；触发需要文件系统出错。来源：AL G2。

### ~~P0-7 失败了不告诉用户（`lastError` 写了没人看）~~ ✅ 2026-12-05

- 用户看到的：删书 / 删画板归档失败、拖笔记进目录失败、删题失败时界面不说话；Markdown 自动存盘失败（盘满、没权限）只写日志，用户以为存上了，关窗就丢字；界面里改名 / 挪目录时联动改链接失败，链接悄悄断了（MCP 那条路会报）；删备份失败列表里那份还在；改目录 / 删回顾点失败只响一声；搜索索引打不开却显示「没有开着的工作区」。
- 根因：失败统一写进 `WorkspaceManager.lastError`，全工程没有任何地方订阅或显示它（`grep -rn '\$lastError'` 为空）；调用方普遍丢掉 `@discardableResult` 的返回值。
- 位置：`Sources/Window/Sidebar/SidebarViewController.swift:1113-1116,1120,1429,1878`（删网页 `:1477` 反而会提示）；`Sources/Window/Exercise/ExerciseListView.swift:425-428`（`lastError` 为 nil 时整个吞掉，还用了 `runModal`）；`Sources/Window/Markdown/MarkdownDocView.swift:470-480`；`Sources/Window/Markdown/NoteRelink.swift:265`；`Sources/Window/Sheets/BackupsSheet.swift:128,147`；`Sources/Window/TOCReviewActions.swift:49,57-59,72,110`；`Sources/Window/SearchIndexWindow.swift:109-113`；`Sources/App/WorkspaceManager+Trash.swift:350-378`。同类的静默文件操作：`Sources/App/BackupService.swift:108-109`、`Sources/App/MarkdownImport.swift:96-104`（失败留下 `.part`）。
- 改法：会失败的操作返回 `throws` / `Result`（带本地化原因），由发起它的那扇窗口用 T14 的 `Alerts.report(in:)` 以 sheet 显示；删掉 `lastError` 这条旁路。Markdown 存盘失败：窗格顶上一条提示 + 「重试」，未存的正文留在编辑器里，关窗前再提示一次。改名联动的 `Report.failed` 列给用户（与 MCP 同一份数据）。
- 验证：`UniStoreTests` / `UniCoreTests`：只读目录下删除、存盘返回错误；手工（M 条）：把工作区设成只读，编辑笔记出提示、删书出提示。
- 把握：已核代码。来源：WC G1 / G2 / G7 / G8，WF 一·G1 / 一·G2 / 二·G.3 / 三·G4，AL G7 / G9。

**P0-7 结果（2026-12-05）**：`lastError` 删了；会失败的写操作一律 `throws`（给用户看的原因用 `WorkspaceError`：归档没做成 / 服务器镜像只读 / 输入不合格），
发起它的窗口用 `Alerts.report` 以 sheet 显示，MCP 把原因回给 Agent。分四次提交：回收站 / 画板 / 网页 / 导入 PDF / 排序（`3614003`）、
Markdown（`26359a5`：存盘失败挂提示条 +「重试」，关窗 / 退出前再问；改名联动没改成的列给用户）、习题（`b892901`：作答没记进库就不显示成做过）、
日程 / Agent 记忆与上下文 / 目录与回顾点 + 备份面板 / 搜索索引窗口 / `.part` 残留（`149bb42`）。各处原来自己写的「这一步没能完成」弹框（多是 `runModal`）收成 `Alerts`。
测试：界面测试 `WorkspaceFailureTests`（只读回收站下删书 / 画板 / 题、坏快照恢复、彻底删除、库拒收作答、`Alerts` 挂 sheet）、
`MarkdownSaveFailureTests`（提示条 / 重试 / 关窗询问 / 各操作的原因），模块测试 `MarkdownAtomicWriteTests`。
「把工作区设成只读」那条手工检查已由这些自动测试代替。新发现记为第 91 项（P0-45）：存盘失败后同一个标签切到别的内容时没存上的正文还会丢。

### ~~P0-8 批注卡片的光标区域可能是 `CGRect.null`，会让 App 直接退出~~ ✅ 2026-12-05

- 用户看到的：卡片尺寸还没定或很窄时进 `resetCursorRects`，AppKit 抛异常、App 退出（PITFALLS「光标区域」记过 2026-11-14 同类崩溃）。
- 根因：`b.insetBy(dx: e, dy: e)` 在宽或高小于 `2e` 时是 `.null`，没过滤就交给 `addCursorRect`。★
- 位置：`Sources/Reader/ReaderBubbleViews.swift:215-222`；全工程共 13 处 `addCursorRect(`。
- 改法：一个 `addSafeCursorRect`（过滤非有限 / 空矩形，Debug 版断言），13 处全换；`scripts/lint-rules.sh` 禁止直接调 `addCursorRect(`。
- 验证：`UniCoreTests` 测过滤函数（`.null`、`.infinite`、零宽）；lint 规则。
- 把握：缺陷已核代码；可交互时卡片能否小于 `2e` 需实跑。来源：RD G6，DOC §2.4。

**P0-8 结果（2026-12-05，`8336519`）**：`CursorRect.usable`（UniCore）+ `NSView.addSafeCursorRect`（唯一调 `addCursorRect` 处），13 处全换，原题区域那份自写过滤删掉；
`scripts/lint-rules.sh` 先建出来、放这一条 `cursor-rect`（第 52 项往里加其余规则）。**没加「Debug 版断言」**：卡片 / 选框窄到放不下抓手、视图还没尺寸是正常情形，
断言会让 Debug 包在正常操作里停下，所以只跳过那一块。测试 `CursorRectTests`；改之前 lint 报 13 处。

### ~~P0-9 全文搜索的结果在并发线程上写会话，再调进主线程的标签~~ ✅ 2026-12-06

- 用户看到的：⌘F 搜索时偶发界面状态错乱或崩溃（数据竞争，难复现）。
- 根因：`DocSession` 没有 actor 隔离，`scheduleSearch` 里的 `Task {}` 不继承主线程；`performSearch` 在 `await` 之后在线程池上写 `searchMatches` 等 `@Published`，再经 `jumpToMatch → onAnchorChanged` 进 `@MainActor` 的 `DocTabModel` 存进度、给平板广播。★
- 位置：`Sources/App/DocSession.swift:125`、`:618-640`。
- 改法：`DocSession` 整体标 `@MainActor`（T3 的规矩；注释里本来到处写「仅主线程访问」），搜索语料留在 `TextSearch.queue`。只改 `performSearch` 会留下同类隐患，不推荐。
- 验证：Debug 版在 `onAnchorChanged` 路径加 `dispatchPrecondition(condition: .onQueue(.main))`，跑自测 `search`：改前触发、改后不触发；断言保留。
- 把握：按 Swift 隔离规则读代码已能确定；断言实跑确认。来源：AS G4。

**P0-9 结果（2026-12-06）**：`DocSession` 一标 `@MainActor`，`AppModel` 里 270 多处报错——`AppModel` 自己没隔离，它的取图接口又在服务队列上。
用户定「现在一起做」，把 T3「连带」里的两条提前做了：① `PadRenderService` 拆出服务队列上取图的那一半（`82c7f45`，测试 `PadRenderServiceTests` 4 条）；
② `AppModel` 整体标 `@MainActor`，删掉 `MainActor.assumeIsolated` 等绕法，`LANServer` 在服务队列上调的回调改成 `@Sendable` 类型（`03e8138`）；
③ `DocSession` 整体标 `@MainActor`、`isolated deinit`（`249e716`）。验证改用自测 `findInDoc` + 探针 `anchor.offMain`（改前 1 次、改后 0 次），
没用方案里的 `dispatchPrecondition`：改之前它会让自测宿主崩溃、给用户弹崩溃报告。🔴 工程是 Swift 5 模式，编译器不查后台闭包里调主线程方法（PITFALLS 已记）。
T3 里「`AppModel` 标 `@MainActor`、拆 `PadRenderService`」两条已完成；「`DocSession` 直接持 `weak var workspace`、删掉工作区快照」与「平板画板开关这类请求改直接调用」仍归 T3。

### ~~P0-10 笔记里点书 / 书页 / 批注链接没有反应~~ ✅ 2026-12-06

- 用户看到的：整页笔记里 ⌘ 点 `[[某本书#page=3]]`、批注气泡里点 `[[某本书]]` 或指向批注的链接，什么都不发生（笔记之间的 `[[笔记]]` 正常）。
- 根因：`WorkspaceWikiIndex.linkID` 把目标编码成 `pdf:<id>#<页>` / `pdf:<id>@<批注>`，两个接收方却按「文件里写的那一串」用 `workspace.linkTarget` 去认，而 `NoteIndex.target` / `note(key:)` 不认 `pdf:` 开头的串，返回 nil。★（全工程没有解析 `pdf:` 的代码）
- 位置：`Sources/Markdown/WorkspaceWikiIndex.swift:97-106,132-149`；`Sources/Window/Markdown/MarkdownDocView.swift:216-219,482-485`；`Sources/Reader/Pane/ReaderPaneController.swift:362-366`；`Sources/Reader/ReaderBubbleViews.swift:349-352` → `Sources/Reader/ReaderView+Overlay.swift:266-270` → `Sources/Window/ReaderWindowController.swift:567-576`；`Sources/App/WorkspaceManager+Markdown.swift:326-329`；`Sources/App/NoteTree.swift:328-338`。
- 改法：`openNoteLink` 直接交出解析好的 `LinkTarget`（`onOpenNote: (LinkTarget) -> Void`），接收方调 `tabs.openMarkdown` / `DeepLinkRouter.open`；删掉 `linkID` 和「拼串再拆串」；气泡那条不再发 `.openMarkdownNote` 通知，由窗格传闭包直连（T4）。
- 验证：先花一分钟手工确认现象；`UniCoreTests`：`[[笔记]]`、`[[书名]]`、`[[书名#page=12]]`、`[[批注别名]]`、`[文字](某篇.md)` 各自解析成哪个 `LinkTarget`（AM F.2）；手工 M 条覆盖两种点法。
- 把握：已核代码，很可能是真故障。来源：AM G.1 / D.2 / E.7。

**P0-10 结果（2026-12-06，`4cfcde9`）**：读代码确认是真故障（接收方拿 `pdf:…` 串去 `linkTarget` 认，必然 nil；`[[笔记]]` 拼的是 `NoteRef.key`，碰巧认得）。
按改法做：`NoteLinkClick`（UniCore）解析，点击处交出 `LinkTarget`，删 `linkID` 与 `.openMarkdownNote` 通知，窗格 `openLink(_:)` 一处打开。
测试 `NoteLinkClickTests`（模块）+ `NoteLinkOpenTests`（界面，真工作区索引）。「手工 M 条覆盖两种点法」由这两组自动测试代替。

### ~~P0-11 MCP `get_state` / `get_current_view` 的输出 schema 漏了内容种类，严格校验的客户端整次调用失败~~ ✅ 2026-12-06

- 用户看到的：开着网页、图片标签（`get_current_view` 还包括画板）或不关联 PDF 的习题组时，Kimi 这类严格校验的 Agent 第一问 `get_state` 就失败；画板标签在 `get_current_view` 里报成 `empty`；Agent 面板发给 Agent 的上下文对画板 / 网页 / 图片标签写「No document is open」。
- 根因：「标签在显示什么」有三份实现（`MCPFacade.tabDTO`、`MCPFacade.currentView`、`AgentPanelModel.context(of:)`），schema 枚举手写，与输出各走各的；`get_state` 里习题对象的 schema 另写一份、漏了 `group`。★
- 位置：`Sources/MCP/MCPTools+Workspace.swift:15-32`；`Sources/MCP/MCPTools+Reader.swift:19`；`Sources/MCP/MCPFacade.swift:313-360,599-681`；`Sources/MCP/MCPFacade+Exercises.swift:309-313`；`Sources/MCP/MCPTools+Exercises.swift:58-90`；`Sources/Agent/AgentPanelModel.swift:99-131`；`Sources/Agent/AgentChat.swift:107-110`。
- 改法：先加 `DocTabModel.content: TabContent`（由现有 7 个属性算出的只读值，T1 的第一步），两个 DTO、Agent 上下文和 schema 的 `content_type` 枚举（取 `TabContent.Kind.allCases`）都从它生成；习题组用 `scopeDTO` 旁边的一份 `scopeDTOSchema`。
- 验证：`UniCoreTests` 加一个通用的「结构化结果逐键对 outputSchema 校验」函数（从 `spike/workspace-stats-test.swift` 抽出来，DOC §2.4），对每种 `TabContent` 造一个结果跑一遍；改前网页 / 图片 / 画板 / 分组习题失败。
- 把握：已核代码。来源：MS G1 / G2 / G3 / G4 / B1 / B23。

**P0-11 结果（2026-12-06，`7a64f3c`）**：按改法做。`TabContent`（UniCore）+ `DocTabModel.content`；两个 DTO、Agent 上下文、两份 schema 的枚举都从它来；
`MCPTools.exerciseScopeSchema` 一份。校验函数放进了 UniCore（`MCPSchemaCheck`，自测与模块测试共用），而不是只在 `UniCoreTests` 里——
「每种 `TabContent` 造一个结果」要真开标签、走真 `MCPFacade`，所以写成自测 `mcpSchemas`（改前 9 条失败，改后 38 条全过）。
顺带：两个工具的文字结果原来也把这几种标签写成 empty tab / 按 PDF 写页码，一并改了。T1 里 `DocTabModel` 只存 `content`、`StoredTab` / `NavPlace` 改用它等仍归 T1。

### ~~P0-12 日程：看过去某天时，没做完的事项第二行被截掉~~ ✅ 2026-12-06

- 根因：`heightOfRow` 按 `showDay` 算小字，`viewFor` 按 `showDay || overdue`，口径不同。★
- 位置：`Sources/Window/Schedule/ScheduleDayList.swift:94-101` 与 `:129-134`。
- 改法：抽 `ScheduleDayRows.build(...)`，每行带好小字，行高和建行都用它；过期规则用一份 `LibScheduleItem.isOverdue(today:)`（替掉 `:131` 与 SQL 的重复，WF 三·B12）。
- 验证：`UniCoreTests`：过去某天、没做完、没有时间 / 时长 / 计划的事项，小字非空、行高 42；`isOverdue` 与 `overdueScheduleItems` 对同一批数据一致。
- 把握：已核代码。来源：WF 三·G1 / F4 / F5。

**P0-12 结果（2026-12-06，`3aabcd4`）**：按改法做（`ScheduleRows.build` 放在 UniCore，行类型 `ScheduleRow`；`isOverdue` 也在 UniCore 的扩展里，没动 UniStore）。
SQL 那份过期条件保留（在库里筛），由 `ScheduleRowsTests` 核对与 `isOverdue` 一致。「行高 42」改在界面测试 `ScheduleDayListTests` 里量真表格（改前失败）。

### ~~P0-13 开关「扫描页对齐」后，练习页的原题图还是旧的~~ ✅ 2026-12-06

- 根因：`ExerciseOriginal` 的缓存键 `path#cacheKey#pixelWidth` 不含对齐参数；`ExerciseImageSource.cacheKey` 的注释「对齐变了页图本来就跟着换」只对阅读区按 `displayKey` 的缓存成立；练习页自己拼的键也不含。★
- 位置：`Sources/Window/Exercise/ExerciseOriginal.swift:46`；`Sources/App/AppModel+Exercise.swift:19-29`；`Sources/Window/Exercise/ExercisePracticeView.swift:579`。
- 改法：`cacheKey` 带上各段 `align` 的签名（与 `displayKey` 同口径）；练习页直接用 `ExerciseOriginal.source(for:)?.cacheKey`，删掉自己的键（WF 二·D.9）。
- 验证：`UniCoreTests`：同一题对齐不同 → 键不同；手工：开关对齐后原题图跟着变。
- 把握：已核代码。来源：WF 二·G.1。

**P0-13 结果（2026-12-06，`d161fbe`）**：按改法做（`PageAlign.cacheSignature` 进 `cacheKey`；练习页用 `source(for:)` 的键）。`ExerciseImageSource` / `PageAlign`
都在 App 里，测试写成界面测试 `ExerciseOriginalKeyTests`（改前失败）。注意两点：① 开着的练习页在**下一次重画**（换题、点「原题」、切回这个标签）时换图——
切对齐时没有通知去叫它（`setScanAlignEnabled` 不发变化通知），要即时换得加一条对齐变化的订阅，归 T3「状态变化通知」；
② 平板 `/exercise.png?id=&w=` 的客户端缓存不含对齐，安卓那轮一起看。

### ~~P0-14 换成空标签 / 文件找不到时，会话还留着上一篇的内容哈希~~ ✅ 2026-12-06

- 用户看到的：在开着 PDF 的标签里改开 Markdown 笔记后，后台按上一篇重开 OCR 状态、重建水印指纹；文件找不到那条分支则把上一篇的 OCR 文字留在内存里。
- 根因：`DocTabModel.load` 两条失败分支都不清 `session.contentHash`，而 `reloadOCRState` 的守卫只看哈希非空。★
- 位置：`Sources/App/DocTabModel.swift:646-669`；`Sources/App/DocSession.swift:852,1016`。
- 改法：两段「全部清空」合成一个 `resetContent()`，先清哈希再重置 OCR / 搜索（顺带删掉快照种子那两行，见第 2 阶段）。
- 验证：自测加用例：PDF 标签改开笔记，断言 `ocrEnabled == false`、`ocrRuns` 为空。
- 把握：中高（已核代码，后果需实跑观察）。来源：AS G3。

**P0-14 结果（2026-12-06，`b5eb521`）**：自测 `leaveContent` 实跑确认了两种后果（改前 4 条失败），`resetContent()` 修好。顺带清了 `openedFile`（同一类残留）。
「顺带删掉快照种子那两行」没做：那两行在 `load` 开头、两条分支共用，归第 2 阶段那一项。

### ~~P0-15 浮窗卡片在排版时把夹取结果写回模型：窗口临时变小，用户选的尺寸 / 位置就永久变小~~ ✅ 2026-12-06

- 位置：`Sources/Window/Floating/FloatingCardView.swift:83-93`；`RefCard.swift:43-50`；`JumpHistoryCard.swift:33-38`；`SearchResultsCard.swift:65`；几何在 `Sources/App/JumpHistoryPanel.swift:57-69`、`Sources/App/RefWindowModel.swift:231-244`。
- 改法：模型只存用户想要的尺寸与位置，只在拖动 / 改尺寸松手时写；夹取只在显示时算；三张卡片共用值类型 `FloatingCardGeometry`（T14）。
- 验证：`UniCoreTests`：容器缩小再恢复，卡片回到原尺寸；偏移恒 ≤ 0；不小于最小尺寸。
- 把握：中高（已核代码路径）。来源：WF 三·D5 / F7 / B8，AL B13。

**P0-15 结果（2026-12-06，`19585f1`）**：按改法做（`FloatingCardGeometry` 在 UniCore；三张卡片共用；两份重复的夹取函数删掉）。另加界面测试量真卡片（改前失败）。
T14 里 `FloatingCardView` 自带显隐 / 标题条 / `FloatingCardHost` 协议等其余部分仍归 T14。

### ~~P0-16 同步预览大纲的数据源每被问一次就换一批新条目~~ ✅ 2026-12-06

- 用户看到的：展开的行自己收起；`NSOutlineView` 不持有条目，最坏情况下拿着已释放的旧对象。
- 根因：`outlineView(_:numberOfChildrenOfItem: nil)` 里重建 `items`。★
- 位置：`Sources/Window/Sheets/MirrorSheetControllers.swift:570-583`（结果到达处 `:490-494`）。
- 改法：干跑结果回来时一次建好 `items`，数据源只读。
- 验证：hosted 测试目标（决策 2）里加一条「重载后条目对象不变」；在那之前手工展开后滚动检查。
- 把握：已核代码；是否会崩需实跑。来源：WF 三·D7 / F12。

**P0-16 结果（2026-12-06，`1305711`）**：数据源拆成 `MirrorReportOutline`，条目在 `show(_:)` 时一次建好（细节行也是固定对象，原来每次现包 `NSString`，方案里没提到、一并修）。
界面测试 `MirrorReportOutlineTests` 改前失败、改后通过；没去实跑「会不会崩」（不再出现旧对象，问题本身不存在了）。

### ~~P0-17 跳转历史 / 参考窗浮窗在材质底上用次要色（红线④）~~ ✅ 2026-12-06

- 位置：`Sources/Window/Floating/RefCard.swift:67`；`JumpHistoryCard.swift:94,97,100,117,121,295-296`。同目录 `SearchResultsCard.swift:9` 已按红线改过，两张卡片外观不一致。
- 改法：颜色一律 `labelColor`，层级用字号 / 字重；无边框按钮设 `contentTintColor`。**决策 8 已定：侧栏、sheet、弹出框也按材质底处理**，一起改；「不可用」用控件自己的 `isEnabled`，不用次要色表示。
- 验证：lint 规则：`Sources/Window/` 与 `Sources/Reader/` 里不许出现 `secondaryLabelColor` / `tertiaryLabelColor`（确有非材质底的例外走白名单、写明理由）；观感请用户看一眼。
- 把握：已核代码。来源：WF 三·G3。

**P0-17 结果（2026-12-06，`f486469`）**：全部 50 来处改完，lint 规则 `secondary-color` 上线（0 处、无白名单）。**与决策 8 不同的一处**：实测文字标签设 `isEnabled = false`
不会变淡（符号图标会），「不可用」改成图标 `isEnabled`、文字 `disabledControlTextColor`——给用户看了三种画法的演示窗口（真侧栏材质），用户选定这一种。
填充底色的 `quaternaryLabelColor` 不在这条红线里，没动。测试 `DisabledLookTests`；改完的实际界面请用户顺手看一眼。

### 次要的正确性问题（按主题顺手修，同样配测试或手工步骤）

| 编号 | 问题 | 位置 | 改法 / 验证 | 来源 |
|---|---|---|---|---|
| ~~P0-18~~ ✅ | 坏数据用新值兜底：id 解析不出就 `?? UUID()`，下次落库写出新行、旧行永远删不掉；时间解析失败变成「现在」并在改写时覆盖 `created_at` | `ScratchPadModel.swift:219`、`BoardModel.swift:215`、`WorkspaceManager.swift:891`、`ExerciseScratch.swift:26`、`LibraryStore.swift:2219-2420` | 改成可失败构造，坏行跳过并记日志；测试：坏 id 的行持久化后不多出一行 | AL G4 / D9，AS G5，DS G.11。**结果**（`e7470d2`）：id 那半照此做完（画板 / 草稿纸可失败构造、图层跳过、`padID` 改 `let`；`BadRowIdTests` 与界面测试 `BadInkLayerIdTests` 修前失败）。时间那半实测「改写覆盖 `created_at`」不成立（`CreatedAtPreservedTests`：五张表 upsert 都不改它），只剩「显示成现在」，归 T10 行映射 |
| ~~P0-19~~ ✅ | 「变回本地工作区」留下 `meta.srv_catchup`（私有 meta 键没有一份清单） | `Sources/Sync/SyncClient.swift:124-131`、`ServerExport.swift:223-234` | `SyncClient.clientPrivateMetaKeys` 一份，`detach` 用它，`makeStandalone` 只调 `detach`；测试：detach 后无 `srv_*`。**结果**：照此做完；App 两处「detach + 删 `note-sync.json`」合成 `ServerSyncIO.detach`；`SyncDetachTests` 修前失败、`ServerDetachTests`、服务器 `testDetachMakesItLocalAgain` 改用清单 | DS G.4 / D.6 |
| ~~P0-20~~ ✅ | 服务器回收站删文档时多归档一份习题（v28 起题是摘下而不是删） | `server/Sources/UniServerCore/ServerTrash.swift:14-16` | 外键关系一份来源（T10）；服务器测试断言删文档后回收站不含题。**结果**：`UniStore.TableRelations` 一份（父表 → 子表 + 删父行时子行跟着删还是摘下来），`ServerTrash` 与 `HostedWorkspace.parentTables` 从它来；`TableRelationsTests` 核对它与建表语句里的外键一一对上、`TrashStore` 恢复顺序父表在前；服务器 `testTrashDoesNotArchiveTheExercisesOfADeletedBook` 修前失败。顺带：`build-linux.sh` 带 `--disable-build-manifest-caching`（新加文件时 SwiftPM 发现不了） | DS G.10 / B.13 |
| ~~P0-21~~ ✅ | 「偷看」工作区库：`peekWorkspaceName` 靠 `deinit` 关连接（可移动硬盘可能弹不出）；用读写连接偷看，只读卷上被当成「不是工作区」；每次推送 / 长轮询都开两条短连接 | `LibraryStore.swift:621-660`、`ServerSyncIO.swift:20-30`、`ServerSyncCoordinator.swift:162-168` | 一个只读的 `LibraryStore.peek(folder:)`，当场关；`endpoint` 在会话开始时算一次；测试：只读副本上能偷看且连接已关。**结果**：`LibraryStore.peekMeta`（只读、当场关）一份，`peekIdentity` / `ServerSyncIO.serverLink` 都建在它上面，删掉 `peekWorkspaceName`；开着的工作区由会话从自己那条连接读一次服务器记录（`ServerLink`），推送 / 长轮询不再每次另开两条连接。实测更正：只读的盘本身不坏事（SQLite 会自动退成只读打开），坏的是 `VACUUM INTO` 出来的库（备份、离线副本刚建好）——读写打开会把它切成 WAL：只读处打不开、可写处被改了文件头；`PeekTests` 两条修前失败 | DS G.5 / G.6 / G.7 / B.7 |
| ~~P0-22~~ ✅ | 「每天一份」备份下界用秒数相减，夏令时结束那周丢最早一天 | `Sources/App/BackupRetention.swift:88` | 改用 `calendar.date(byAdding: .day…)`；测试用 `America/New_York` 11 月第一周。**结果**：照此改；`spike/backup-retention-test.swift` 迁成 `BackupRetentionTests`（39 项照过），加夏令时开始 / 结束两条（结束那条修前少留 10/29 那天） | AL G3 |
| ~~P0-23~~ ✅ | 用户看得见的文字写死中文：平板标签栏「未命名」、OCR 错误、`MirrorReport`（Store 层）、`NSLocalNetworkUsageDescription`（没有英文） | `AppModel.swift:1638`、`PaddleOCR.swift:59-75`、`LocalOCR.swift:62`、`Sources/Store/MirrorReport.swift`、`project.yml:86` | 走 `L()` / `InfoPlist.strings`；`MirrorReport` 只出结构化结果 | AS G7，AL G5，DS D.13，AM E.12。**结果**（`eb05003`）：「未命名」、OCR 错误、本地网络说明（`InfoPlist.strings` 中英两份，底稿改英文）走本地化；`MirrorReport` 挪到 UniCore、文字走 `L()`（中文翻译即原话）；`MirrorDiff.Conflict` 的中文 `note` 换成结构化的 `keptStamp`，服务器同步拉取报告改交出冲突本身、由 App 拼话。`UniStoreTests` 加依赖 UniCore，报告回归测试照留（期望值改英文原文）。新发现另记 P0-46 |
| P0-24 ✅ | MCP 小错：`frac` 传 `"0.5"` 变 0、`true` 变 1.0；语义模式仍返回 1 条关键词结果且照跑候选查询；`read_pages` 与搜索索引对「用 OCR 还是 PDF 文字」规则不同；`list_annotations` 用假的总页数 100000；`open_web_page` 无条件激活窗口；`optionsArg` 遇到数字静默变 nil | `MCPTools+Notes.swift:41`、`MCPTools+Reader.swift:104,176-180`、`MCPTools+Search.swift:108`、`MCPTools+Document.swift:422-424` 对 `SearchSources.swift:146-153`、`MCPTools+Web.swift:457-473`、`MCPTools+Exercises.swift:154-161` | 随 T8 修，各配一条单测（MS F3 / F4） | MS G5-G8 / G12 / D7 / E7 |
| ~~P0-25~~ ✅ | 平板 `layout` 与长按判定用的页尺寸不含页面旋转（第 70 项：`DocSession.pageSize`；界面测试 `RotatedPageRenderTests.testSessionPageSizeFollowsRotation` 四种旋转） | `AppModel.swift:1103-1107,1664,1716-1717` | 统一用 `DocSession.pageSize`（T7）；需实跑一份带 `/Rotate 90` 的 PDF，`spike/render-rotation-test.swift` 改成回归测试 | AS G6 / B9，DOC #100 |
| ~~P0-26~~ ✅ | 「清除最近」永远可点；`MenuActions.app` 是隐式解包，`install` 之前触发菜单会崩 | `MainMenu.swift:289,428,468` | `validateMenuItem` 加分支；`init` 注入；菜单自检测试（WC F16） | WC G3 / G9。**结果**（`a1b1711`）：照此做完；`MenuActions(app:)` 由 `AppDelegate` 建（主菜单与 Dock 菜单共用），`MainMenu.build(actions:)` 供离屏检查；界面测试 `MainMenuTests`（快捷键不重、响应者链动作有人接、「清除最近」空时灰掉，修前失败） |
| ~~P0-27~~ ✅ | 只增不减：`ExerciseDeck.decks`（工作区关了还在）；每份网页 3 个 UserDefaults 键删网页不清；⌘P 重型缓存用 `ObjectIdentifier(ws)` 作键（地址复用时先显示上一个工作区的条目）；日程时长下拉越加越长；`padMarkdownShaCache`；纸样选择器每开一次多挂一个订阅 | `ExerciseDeck.swift:81,87-97`、`WebDocView.swift:188,213,250`、`QuickOpenController.swift:64,372-374`、`ScheduleItemEditor.swift:201-205`、`AppModel.swift:67`、`ScratchPadNSView.swift:731-736` | 按身份（`workspaceId`）作键、随工作区关闭 / 删除清理；订阅存在弹窗自己身上 | WF 二·G.2 / 一·G5 / 三·G5，WC G6，AS D13，RD G4。**结果**（`8ff0f5a`）：六处照此做完（习题进度随最后一扇窗口关掉放掉、删网页清本机记忆、⌘P 缓存按 workspace id、时长下拉最多一项临时项、sha 缓存只留当前篇、纸样订阅跟着弹出框）；界面测试 `BoundedStateTests`。网页被别的设备同步删掉时本机记忆不会清（量小，不另处理） |
| ~~P0-28~~ ✅ | 按下标存选择：新建画板的背景、启动页选中项（列表一变就对错号） | `NewBoardSheet.swift:35,120`、`WorkspacesWelcomeView.swift:32-41` | 存枚举的原始值 / 条目身份 | WF 三·G6，WC G11。**结果**（`0a6eea7`）：照此做完（启动页行带身份、按身份放回选中；画板模板记原始值、旧记法读一次照旧认）；界面测试 `SelectionByIdentityTests`（修前失败） |
| ~~P0-29~~ ✅ | 界面小毛病：`@` 候选复用单元格时图标残留；「是不是前台标签」两处默认值相反；图层面板 `.gap` 拖动反馈 + 整表重载（PITFALLS 记过会出空白行，需实跑）；任何一张缩略图出好，所有图片气泡都整体重排 | `AgentMentionPopup.swift:194-205`、`AgentChatNSView.swift:164,1319`、`LayerManagerNSView.swift:47-50,243-254`、`ReaderBubbleViews.swift:409-411` | 逐条修；图片气泡只在自己那张到了时换图 | WF 一·G3 / 一·G4，RD G5 / D8。**结果**（`c55482a`）：四条照此修完；图层拖动没去实跑，改成与侧栏一样的插入线并加 lint 规则 `drag-gap`；缩略图缓存改发「哪张图好了」（去掉 `@Published version`）。界面测试 `AgentMentionCellTests`、`ImageThumbSignalTests` |
| ~~P0-30~~ ✅ | 主线程上做慢的 I/O：本机网页服务每个请求在主线程取文件属性、整份读 html；重定位时主线程解析整份 PDF；练习页每次刷新同步查一次库 | `WebDocLocalServer.swift:96-106,178`、`DocTabModel.swift:804,845`、`ExercisePracticeView.swift:318` | 挪到服务自己的队列 / 已有的 `Task.detached`；评语随 deck 带上 | AL G6，AS G8，WF 二·G.4。**结果**（`1adb1f2`）：三处照此做完（网页服务读文件在服务队列；重定位 / 关联新版本数页数在后台；评语由 deck 按作答记一份）；界面测试 `MainThreadIOTests`（探针 `web.fileOnMain` 为 0、评语只查一次库） |
| ~~P0-31~~ ✅ | 性能这轮留下的缺口：新实化的页上「正在写」那层先按整页画；草稿纸两张全屏图层每次视口变化都重画（空的也画）；搜索命中闪烁每帧重画整页标记位图；参考窗夜间切换先清空页图（与红线①「只替换不清空」冲突） | `ReaderView.swift:599-600`、`ScratchPadNSView.swift:349,394-395,1323`、`ReaderView+Marks.swift:155-163`、`RefPageStreamView.swift:313-324` | 顺序改成先 `layoutLive` 再画；空层 `contents = nil`；当前命中单独一张 `QuietShapeLayer`；参考窗夜间切换随 T15（需用户确认）；用自测 `inkFullPage` / `scrollInk` 复量 | RD G2 / G3 / G7 / D13。**结果**（`372bb14`）：前三处照此做完，各加一个自测用例量（`liveOnNewPage` 整页出图 1→0、`scratchPanEmpty` 空层重画 90→0、`matchPulse` 标记层重画 80→0）；参考窗夜间切换随 T15，未动；2026-12-10 第 78.3 项做完（自测 `refNightSwitch`） |
| ~~P0-32~~ ✅ | 设置 › 诊断里的打开耗时永远是「超时（未齐）」：`inkPending` 只置真、`noteViewport` 等没人调 | `OpenTrace.swift:92-134`、`DocTabModel.swift:1068,1104`、`SettingsView.swift:116` | 接上 AppKit 阅读区的完成点，或删掉完成判定只留分段计时（决策 13） | AL G1 / D1 / A7 | **结果**：第 61 项，去掉完成判定，见 §3「诊断代码」。
| ~~P0-33~~ ✅ | 其它静默失败：`ExercisePayload.data()` 编码失败写成 `"{}"`（把题写空）；`BackupsSheet` 报错显示 `"\(e)"` | `Exercise.swift:134-138`、`BackupsSheet.swift:128` | 抛错 / `localizedDescription` | AL G8，WF 三·G4。**结果**（`d6c8cfc`）：`ExercisePayload.data()` / `Exercise.toRow()` 改 throws；备份面板显示 `localizedDescription`；模块测试 `ExercisePayloadEncodingTests` |
| ~~P0-34~~ ✅ | 服务器同步在工作区开着时补下载图片，`imageInfoCache` 连「没有」也缓存、不清，图一直显示缺失 | `WorkspaceManager.swift:73`、`ServerSyncIO.swift:155-166` | 按库的写计数作键（同 `attemptStatsCache`）；需实跑确认 | AS D13。**结果**（`823c5fa`）：读代码确认（没接真服务器实跑）；「按写计数作键」对不上（补下载只写文件不动库），改成补下载交回下载到的图、`WorkspaceManager.imageFilesArrived` 清缓存并让开着的标签重新取图；界面测试 `ImageFilesArrivedTests` |
| ~~P0-35~~ ✅ | 同一批里既删文档又更新被摘下的题时，题与作答被当孤儿跳过，之后不会再被拉到 | `Sources/Store/MirrorApply.swift:127-136,169-173` | 先写测试确认再改。**结果**：确认是真的，而且比报告说的重——离线副本合并完基线按副本重算，副本里那些作答下一轮被静默删掉。`MirrorApply.write` 把指着已删的书的题摘下来照写、作答照写；服务器存进去的跟推上来的不一样时回 `keptServer` 并带回去。`DetachedExerciseMergeTests` 2 条修前失败，服务器 `testExerciseOfADeletedBookIsDetachedNotSkipped`；安卓 `MirrorApply.kt` 同处要跟着改 | DS G.12 |
| ~~P0-36~~ ✅ | 缺页面尺寸时的兜底纵横比 1.4 与 1.4142 两套（第 70 项：`PageAspect.fallback` 一处） | `PageLayout.swift:21-22`、`InkClipboard.swift:114`、`ScratchPadModel.swift:89` | 一个常量 | AL G10 / B20 |
| ~~P0-37~~ ✅ | 文件哈希缓存键用整秒的修改时间，同一秒内改过、大小没变的文件拿到旧哈希（认错同一本书） | `Sources/Services/FileHasher.swift:39` | 纳秒精度或加 inode；随 `sha256` 并入 `UniStore`。**结果**：键 = 路径 + 大小 + inode + 带小数的修改时间（`FileHashCache`，并入 `UniStore`）；SHA-256 收成一份 `ContentHash`（App `FileHasher`、服务器 `ServerCrypto`、`WebAssets`、`SyncNotes`、`ImageAssets` 五份删掉）；`Sources/Services/` 没了。`FileHashCacheTests` 两条修前失败 | AM G.8 |
| P0-38 | Anim：静态图倍率取 `NSScreen.main`（外接屏时糊或白费内存）；`kit` 后面跟制表符的行被当成普通行 | `AnimBlocks.swift:29`、`GrapherBlocks.swift:37`、`AnimKits.swift:19,24-26,45-47` | 用窗口的 `backingScaleFactor`；分词规则统一（跨端：安卓同一处要一起改，报错文字进向量） | AM G.7 / G.9。**结果**（`477ba6e`）：倍率那半做完（两个静态图缓存按宿主窗口倍率出，`NoteCustomBlocks.make` 带 `host`；界面测试 `BlockPictureScaleTests`）；制表符那半随安卓那一轮 |
| ~~P0-39~~ ✅ | 局域网服务查询串不做百分号解码 | `LANServer.swift:375-385` | `URLComponents` 解析；测试 `splitQuery`（DS F.6） | DS G.8。**结果**（`f2aa787`）：照此做完；界面测试 `LANQueryTests`（修前失败） |
| ~~P0-40~~ ✅ | 「从服务器打开」的 `Task` 没保存，关面板后下载继续、完成后还会打开工作区 | `ServerSheets.swift:126-147` | 默认关面板即取消（决策 20 一并确认） | WF 三·G11。**结果**（`b293e43`）：照此做完（`viewWillDisappear` 取消 + `cancelOpenFromServer` 停资料库下载、取消后不打开）。**没有自动测试**：要真服务器与钥匙串里的账号；取消后的清理走启动页「停止下载」已在用的那条路 |
| ~~P0-41~~ ✅ | `ExerciseScratchHost` 靠手动 `acquire` / `release`，漏一次就一直挂在静态字典里 | `ExerciseScratch.swift:35-53` | 由持有者析构时释放 | AS G9。**结果**（`ef4bb9f`）：`acquire` 交出 `Lease`，析构时结清；两处持有者改存租约；界面测试 `ExerciseScratchLeaseTests` |
| ~~P0-42~~ ✅ | 高亮的增删改不进撤销栈（批注进），⌘Z 撤不回刚铺的高亮 | `ReaderView+Actions.swift:263-292`（对比 `:80,98,103` 批注包在 `session.inkEdit` 里）；`InkUndo.swift`、`DocSession+InkUndo.swift` 里没有高亮 | 决策 10：高亮的四种改动都走撤销栈；自测：铺高亮 → 撤销 → 重做，断言高亮列表与库里的行 | RD G9，决策 10。**结果**（`6bcc0c6`）：照此做完；`Highlight` 挪进 UniCore，`InkPatch` 加高亮，阅读区 / Inspector / MCP 都走 `DocSession` 的四个方法或 `inkEdit`；高亮换批注合成一步；模块测试 `highlightsAreUndoable` + 自测 `highlightUndo`（修前四条撤销失败） |
| ~~P0-43~~ ✅ | 自绘投影（`NSShadow`）与「界面扁平、不仿系统样式」的规矩冲突 | `FloatingCardView.swift:45`、`RefCard.swift:243`、`RadialMenuNSView.swift:25,119`、`PenRackNSView.swift:73`、`ScratchPadNSView.swift:1470`、`ScratchCanvasNSLayers.swift:344`、`WebDocView.swift:477`、`ExerciseScratchPane.swift:101` | 决策 9：改用系统面板外观（`NSVisualEffectView` 等），做不到就去掉投影；lint 规则禁 `NSShadow(`；外观由用户看 | RD G11，决策 9。**结果**（`6dbd9a1`）：用户看过演示选「系统玻璃」；新加 `GlassShell`，9 处浮层 + 查找条 / 角标换上，投影与自画描边全去掉；lint `no-shadow`。顺带修题目卡片标题画在底部（界面测试 `QuestionCardLayoutTests`，修前失败）。观感待用户在真 App 里看（第 4 阶段进 `MANUAL-CHECKS.md`） |
| ~~P0-44~~ ✅ | 离线副本合并写过库之后，开着的文档的批注 / 高亮 / 书签 / 笔迹不重读：合并删掉的还显示着、用户一改就写回库；合并加进来的要重开才看得到 | `WorkspaceManager+Mirror.swift` 的 `afterMirrorMerge` 只调 `refresh()`；对照服务器同步 `ServerSyncCoordinator.pullWhileOpen` → `applyRemoteRows` → `DocTabModel.applyRemote` | 先写自测（开着文档时合并一份删了某条批注的副本，断言内存里也没了）；改法：合并结果带出改到的行，交给同一条 `applyRemote`（T2 合一时一并）。**结果**：确认是真的（删掉的还显示着、改别的批注时被写回库）；`afterMirrorMerge` 把计划里写进各边的行交给 `applyRemoteRows`（自动推送也返回推了的那份计划）；自测 `mirrorMerge` 修前 2 条失败 | P0-2 时发现 |

---

# 2. 第 1 阶段：测试基础（独立的 Swift 模块）

## 2.1 目标

- 纯逻辑做成真正的 Swift 包 `UniReaderKit`，接口 `public`；App（xcodegen）与服务器包都依赖它；单元测试在包里 `swift test`。
- 这条推翻 `server/Package.swift:4-9` 的注释、`server/AGENTS.md:120-123` 与 `SERVER-MODE-PLAN.md §9` 的「符号链接 + 不加 public」规矩，相关文字在第 4 阶段改。
- `public` 只开给 App / 服务器真正用到的接口，其余保持 `internal`，测试用 `@testable import`。第 55 项按名字收了一遍（外面 = App、服务器、别的模块与工具、别的模块的测试、界面测试、spike），lint `public-unused`（`scripts/check-public.py`）守着。

## 2.2 包的位置与模块划分

> **进度（2026-12-05）**：`Packages/UniReaderKit` 已建，`UniStore`（原 `Sources/Store` + `BackupRetention`）、`UniSync`（原 `Sources/Sync`）、
> `UniSyncClient`（原 `Sources/ServerSync` 里不依赖界面的五个：`ServerClient` / `ServerSyncIO` / `ServerNoteSync` / `ServerVectorSync` / `ServerExport`，
> 下表之外新增；库里的错误提示直接用 `NSLocalizedString`，不再依赖 App 的 `L()`）已挪入并加 `public`，App 与服务器都改为依赖它们，
> 服务器的三个符号链接已删。两个联调主程序挪成包里的开发用工具 `Tools/ServerClientE2E`、`Tools/AndroidServerInterop`
> （`spike/server-client-test.sh` / `android-server-e2e.sh` 用 `swift build --product` 编它们）。
> 验证：模块测试、服务器 59 项、Linux 交叉编译、App 编译、端到端 151 项、自测 88 项全过。
> 编译清单里还写着 `Sources/Store/` 等旧路径的约 50 个 spike 暂时跑不了，按 §2.4 迁进模块测试（基线见 P0-0）。

位置：`Packages/UniReaderKit/`（`Package.swift`、`Sources/<模块>/`、`Tests/<模块>Tests/`），文件用 `git mv` 从 `Sources/` 挪过去（另一种做法见决策 3）。`swift-tools-version: 6.0`，`swiftLanguageModes: [.v5]`（T3 做完再考虑 v6），`platforms: [.macOS(.v14)]`（服务器的下限）。

| 模块 | 内容（来自） | 依赖 | Linux |
|---|---|---|---|
| `UniStore` | `Sources/Store/*`；`Sources/App/BackupRetention.swift`；`FileHasher` 的 `sha256` 与 `server/…/ServerBasics.swift:98` 合成一份（AM B-2）；新的 `NoteKind` / `BoardItemKind` 枚举（AL B6）；`LibraryFileSwap`（P0-6） | Foundation；macOS 用系统 `SQLite3` / `CryptoKit`；Linux 用 `SwiftToolchainCSQLite`（`swift-toolchain-sqlite`）与 `Crypto`（`swift-crypto`），写成 `.when(platforms: [.linux])` 的条件依赖（从服务器的 `UniServerCore` 挪过来） | 能编 |
| `UniSync` | `Sources/Sync/*`；客户端与服务器共用的 HTTP JSON 结构体（`ServerClient.Paired/Info/WorkspaceInfo/Change` ↔ `ServerApp` 的 `PairResponse/InfoResponse/WorkspaceDTO/WaitDTO`，DS B.17）；客户端私有 meta 键清单（DS D.6） | `UniStore`；Linux 条件依赖同上 | 能编 |
| `UniCore` | App 的纯逻辑（随 §2.3 逐批进来）；`Support/L.swift`；`Probe` + `ProbeKey`；`VolumeScope`；`DiagLog`（由 `wsLog` / `PadLog` / `ProgressLog` / `ScrollerLog` 合成，AL B14、RD「诊断代码」）；`DeepLink`；本轮新加的纯类型（`TabContent`、`PersistedList`、`SidebarRowID`、`SidebarTree`、`LassoGeometry`、`PinGeometry`、`FloatingCardGeometry`、`MCPIDLookup`、`MarkdownFences`…） | `UniStore`、`UniSync`（`SearchIndex` 用 `SyncWire.VecEntry`）；CoreGraphics | 只 macOS |
| `UniAnim` | `Sources/Anim/` 的解析 / 套件 / 执行 / 布局（`AnimText`、`AnimKits*`、`AnimEngine`（原 `AnimState.swift`）、`AnimStructures`、`AnimBTree`、`AnimLayout*`、`AnimReference`）；`AnimPainter` / `AnimBlockView` 留在 App | CoreGraphics | 只 macOS |

不进包的：AppKit / PDFKit / WebKit / Combine 的视图与控制器；带界面状态的 `WorkspaceManager` / `DocTabModel` / `AppModel` / `DocSession`（改用包里的类型）；依赖 ACP 包的 `AgentTranscript`（不让包去解析 `swift-acp`；以后要测就把解析部分与 ACP 类型分开）；MLX 嵌入。

**服务器**：删掉 `server/Sources/UniServerCore/` 下的三个符号链接；`server/Package.swift` 加 `.package(path: "../Packages/UniReaderKit")`，`UniServerCore` 依赖 `UniStore`、`UniSync`。前提是先定存储层对外开放什么（决策 4：`withMirrorDB` 现被 `HostedWorkspace*` 用了十几处，DS D.1 / D.19）。同一模块里的两个 `struct Key`（DS B.14）会变成可见的冲突，顺手合一。`server/Tests` 的 70 个用例改 `import`；只给测试用的同步版 `SyncClient.round` 删掉、测试改用 `roundAsync`（DS A.5）；`HostedWorkspace.changeState` 改 `internal`（DS A.10）。

**App**：`project.yml` 的 `packages` 加 `UniReaderKit: path: Packages/UniReaderKit`，`UniReader` 目标依赖四个产品；用到这些类型的文件加 `import`。

## 2.3 先切断的反向依赖（不切就编不进包）

| # | 现在 | 改成 | 来源 |
|---|---|---|---|
| ~~1~~ ✅ `5f59169` | `Sources/AI/PageSnip.swift`、`PageSnipRender.swift` 在停用模块里，却被阅读区、`PageRenderEngine`、`ExerciseOriginal`、`AgentChat.swift:902` 用 | 几何进 `UniCore`，出图进 `Sources/App/` | MS D11 |
| ~~2~~ ✅ `afed70b`（构造器本来就在 `UniCore`；补的是 App 的 `WorkspaceManager.deepLink`） | 阅读区、`NoteLinkCompleter` 借 `MCPFacade.shared.link`；另有 4 处手拼深链 | `DeepLink` 的构造器放 `UniCore` | MS B12 / D10 |
| ~~3~~ ✅ `3d1d3d5` | `Search/LocalEmbedding`、`WorkspaceRegistry`、设置页调 `MCPFacade.warmUpSearchIndexes/rebuild/status` | `Search` 里的 `SearchService`；顺带收 9 处「开索引 + 刷新」（CN 一.2，MS B9） | MS D10 / B9 |
| ~~4~~ ✅ `174ec1a`（`DocReader` 要 PDFKit，挪到 `Sources/App/` 而不是 `UniCore`；`OCRLines` 等进了 `UniCore/OCR/`） | `SearchSources` 用 `MCPDocReader`；`TextSearch` 用 `MCPQuoteLocator`；`ExerciseScratch` 用 `ExerciseInkRender` | `MCPDocReader` 文字部分 → `UniCore` 的 `DocTextReader`；引文定位与 OCR 行分组 → `UniCore` 的 `OCRLines`；`ExerciseInkRender` → `Sources/App/` | MS D10 / B7 |
| ~~5~~ ✅ `c421e83` | `ExerciseDeck`、`ExerciseOriginal` 在 `Window/Exercise/`，被 `App/`、`MCP/`、`Agent/` 用；`ExercisePracticeView.kindName` 被 `Agent/` 用 | `ExerciseDeck` → `UniCore`（对工作区只用七八个方法，抽成协议，测试给假实现）；`ExerciseOriginal` → `Sources/App/`；`kindName` → `Exercise+Display` | WF 二·D.4 / F.1 / B.6 |
| ~~6~~ ✅ `d24c714` | `ScheduleFormat` 在 `ScheduleMonthView.swift` 里，被 Inspector 用 | 单独文件进 `UniCore` | WF 三·B12 / F1 |
| ~~7~~ ✅ `b8af5fb` | `MCPServer.instructions` 拼 `MCPTools.graphWriting` / `animWriting` / `AgentMemoryText.instructions`（`mcp-server-test` 因此编不过） | `MCPGuidance` 每个主题一个常量，`MCPServer` 只收一个字符串；Agent 提示词也拼它 | MS F1 / B8 |
| ~~8~~ ✅ | `DocSession.swift` 里的值类型（`ScrollAnchor`、`RadialLayout` 等），`follower-step-test` 用 `sed` 截 | 单独文件进 `UniCore`（第 20 项做了，`UniCore/Reader/`） | AS F10 |
| ~~9~~ ✅ `fe6ed47` | `PageLayerGroup.layoutLive` 的外框计算，`live-ink-box-test` 用 `sed` 截 `ReaderLayers.swift` | 纯函数 `LiveInkBox` 进 `UniCore` | CN 四.1 |
| ~~10~~ ✅ `3234dc6`（焦点判断改名 `webViewHasFocus` 挪到 `Window/Web/`，不进要删的 `AI/`） | `ReaderSupportTypes.swift` 混着 Inspector 的 `InspectorTab` / `NotesSection` 和依赖 WebKit 的 `aiWebInputHasFocus()` | 分别挪到 `Window/Inspector/`、`AI/` | RD E10 |
| ~~11~~ ✅ `64575bc`（`NoteCard*` 早已单独成文件；kind 收进 `UniStore` 的 `NoteKind` / `BoardItemKind`） | 为了 spike 好编而放错位置：`NoteCard*` 在 `TextNoteModel.swift`；`ImageNoteModel` / `BoardModel` 抄了 `LibraryStore` 的 kind 常量 | 按职责拆；kind 用 `UniStore` 的枚举 | AL D6 / B6 |
| ~~12~~ ✅ `2f92d5e`（`MirrorReport` 那一半是 P0-23 做的） | `PageDiskCache` 在 `Sources/Server/` 却是阅读区在用；`MirrorReport` 在 Store 层写死中文 | `PageDiskCache` → `Sources/App/`；`MirrorReport` 只出结构化结果 | DS B.19 / D.13 |
| ~~13~~ ✅ `7f3bc7e`（其余五支诊断日志归第 2 阶段，决策 13） | `wsLog` / `PadLog` 定义在 `UniReaderApp.swift` | `DiagLog` | AL B14 |

## 2.4 spike 迁移

> **进度（2026-12-05）**：存储层 17 个已迁进 `UniStoreTests` / `UniSyncTests`（Swift Testing，`build/dev/kit-tools/spike2test.py` 机械转换：
> 代码原样包进 `@Test`，`check` 换成带调用处行号的 `#expect`），断言条数逐个与 P0-0 基线一致，原 spike 已删、引用改到新文件。
> 跨端向量的两个生成器改成「平时与仓库里那份比对、`UNIREADER_WRITE_VECTORS=1` 才重写」（`MirrorFpTests` 原来每跑必写、从不比对，现在多一条比对断言）。
> 测试里找仓库路径用测试专用目标 `UniTestSupport` 的 `SpikeFiles.root`。
>
> **第二批（第 20 项，2026-12-05）**：挪了 `Sources/Store` 之后编不过的 spike 共 31 个，本批迁其中 23 个；挪文件时又牵连 4 个原来能编的纯逻辑 spike，一并迁了。共 27 个进 `UniCoreTests`：
> `note-type`、`ink-store`、`ink-blob`、`ink-edit`、`ink-undo`、`ink-window`、`canvas-margin`、`scratch-store`、`board-store`、`ink-payload-fast`、
> `trash`、`exercise`、`schedule`、`toc-review`、`web-doc`、`agent-context`、`agent-memory`、`workspace-stats`、`markdown-link`、`knowledge-links`、`sidebar-order`、`search`、`follower-step`，
> 加上 `agent-mention`、`agent-sent-context`、`deep-link`、`mcp-protocol`。有 P0-0 基线的 22 个断言条数逐个一致，`canvas-margin`、`ink-edit`、`ink-undo`、`search` 原来编不过、没有基线（现在全过）。
> - 挪进 `UniCore` 的 App 文件按主题分目录（`Ink/`、`Notes/`、`Exercise/`、`Schedule/`、`WebDoc/`、`Markdown/`、`Agent/`、`MCP/`、`Search/`、`Reader/`、`Support/`，清单见 `docs/agents/STRUCTURE.md` 第一条）。
>   §2.3 第 8 条一起做了：`ScrollAnchor`、笔势状态（`HoverPoint` / `RadialState` / `RadialItem` / `RadialLayout` / `PressRing`）、`TextMatch` 从 `DocSession.swift` 拆成单独文件进 `UniCore/Reader/`，`follower-step` 不再用 `sed` 截源码。
>   要 AppKit / PDFKit 的几行留在 App：`InkColor+AppKit`（`nsColor`）、`InkClipboard+Pasteboard`（读写系统剪贴板；编解码进 `UniCore`，原来「只为 spike 留的」剪贴板注入口去掉，决策 12）、`TOCEntry+PDF`（从 PDF 读目录；`toc-review` 的 `TOCEntry` 替身随之删掉）。
>   MCP 协议层另外三个本来就不依赖 App 的文件（`MCPHTTP`、`MCPCatalog`、`MCPProtocol`）跟 `MCPModels` 一起进了 `UniCore/MCP/`。
> - `ink-payload-fast` 的两条「至少快几倍」只在优化编译下比（调试编译下比快慢没有意义）：`swift test -c release --filter InkPayloadFastTimingTests`，`check.sh`（第 52 项）要带上这一步。
> - 转换脚本的漏洞：7 个 spike 自带的 `eq` / `throwsInvalid` 自己加减计数、不走 `check`，机械转换后失败不会让测试变红；上一批迁的 `BackupRetentionTests` 也是这样。都改成走 `check`，转换脚本加了检查（再遇到直接拒绝转换）。
> - 还在用脚本的两个改了编译路径、实跑过：`web-scroll-test`（23 项）、`web-ink-vectors`（生成的向量与仓库里那份逐字节相同）。
> - 当时暂时编不过的界面 / 图层测试和样张工具（`live-ink-box`、`scratch-tiles`、`exercise-free-answer`，以及编的 App 视图要 `import UniCore` 的
>   `agent-plan-view`、`agent-queue-view`、`agent-tool-output`、`agent-user-bubble`、`agent-flat-row`、`exercise-note`、`note-reading-background`、`search-results-card`、
>   `anim-look`、`markdown-engine-look`、`workspaces-welcome-look`）由紧接着的第 51 项迁进界面测试，见下一条。
>
> **第三批（第 51 项，2026-12-05）**：界面测试目标 `Tests/UniReaderTests`（XCTest，`bash scripts/uitest.sh`，宿主是另起包名的副本，写法与坑见 `docs/SELFTEST.md`「界面测试」）。
> 迁入 14 个离屏界面 / 图层 spike（替身全换成真类型；`live-ink-box` 不再 `sed` 截源码、`scratch-tiles` 不再抄 `QuietLayer`；有基线的断言条数逐个一致），
> 测复制品的 `agent-transcript` / `agent-permission-card` 先从 `AgentChatNSView` 拆出 `AgentTranscriptView`、`AgentPermissionCardsView` 再改测真视图（临时改坏真代码，测试当场红），
> 过期的 `agent-flat-row` 正文换成真的 `AgentToolOutputView` 后迁入，三个样张工具合成 `SampleSheetsTests`（每次出图、断言画得出来）。
> 实测 Swift Testing 的 `@MainActor` 测试里转主循环时主队列的活执行不了，界面测试因此用 XCTest（模块测试照旧 Swift Testing）。
> **第五批（第 50 项，2026-12-06）**：建 `UniAnim` 模块（解析 / 套件 / 执行 / 布局 14 个文件，`AnimPainter` / `AnimBlockView` 留在 App），`anim-test` 迁成 `AnimTests`（505 条，与原 spike 一致）；生成器 `anim-vectors.swift` 改成 `AnimVectorsTests`：平时与 `spike/anim-vectors.txt` 比对，`UNIREADER_WRITE_VECTORS=1` 才重写（向量文件只有第一行说明改了，安卓按 `#` 跳过）。🔴 安卓子仓库 `android/docs/agents/STRUCTURE.md:295` 还写着「Mac `spike/anim-vectors.swift` 生成」，安卓那一轮改。
>
> **第四批（第 49 项，2026-12-06）**：审计归为「迁入」的全部迁完。
> - 纯逻辑 9 个连同被测文件进 `UniCore`、成模块测试（`agent-usage`、`jump-history`、`markdown-outline`、`mcp-markdown-text`、`nav-history`、
>   `quick-open-match`、`toc-merge`、`udp-reorder`、`volume-scope`；条数与原 spike 实跑一致）。
> - 要 PDFKit / AppKit 或体量大、挪模块要加一大片 `public` 的（`WireCodec`、`ScanAlign`，挪模块归第 3 阶段按主题做）11 个成界面测试：
>   `scan-align`、`note-markdown`、`night-invert`、`page-layout`、`pairing-fp`、`ocr-parse`、`page-disk-cache`、`text-search`（替身全换真的）、
>   `render-rotation`（探针改成旋转页回归）、`wire-codec`（改成比对向量、要重写才设变量）、`mcp-server`（只用回环）。
> - 🔴 `mcp-server` 原来那段「所有接口模式有口令 → 真绑 0.0.0.0、经本机每个局域网地址连进来」没有迁：要取本机局域网地址逐个连接，
>   这个开发环境不许用 Mac 探本机真实网络。这一段没有自动测试，需要时由用户在自己的网络里手工试。
> - 还剩没迁的：~~`anim-test`~~（第 50 项已迁，见下）、~~`ai-thread-store-test`~~（第 57 项删了：写入与网址正则随网页 AI 删掉，还有意义的「旧行回读」改成模块测试 `AIThreadTests`）；~~`markdown-properties-test`~~ 第 56 项连代码删了。
> - 编译命令里路径已改、但单文件 `swiftc` 编不过的工具：`ocr-local-test`、`ocr-watermark-real`（要 App 里带 `import UniCore` 的文件），第 52 项清单里标成「要整个 App」。
> - 2026-12-06（§2.3 第 7 条）：`MCPServer` 不再拼 `MCPTools` 的说明（`MCPGuidance` 进 `UniCore`），`mcp-server-test` 去掉了假的 `MCPTools`；但它编的 `MCPServer.swift` 现在 `import UniCore`，单文件 `swiftc` 编不过 → 第 49 项迁进界面测试（起真服务、只连回环）。
> - 2026-12-06（§2.3 第 4 条）：`mcp-quote-locator`、`ocr-char-select`、`ocr-watermark` 随文件进 `UniCore/OCR/` 迁成 `OCRLinesTests` / `OCRTextSelectTests` / `OCRWatermarkTests`（15 / 61 / 29 条，与原 spike 实跑一致）；`ocr-parse`、`ocr-local`、`ocr-watermark-real`、`text-search` 编译命令里的路径已改到 `UniCore/OCR/`，但它们还要编 App 里带 `import UniCore` 的文件，单文件 `swiftc` 编不过了 → 第 49 项一起处理。
> - 其余不在本批：`text-search`（要 `PageGeometry`、`ScanAlign`、PDFKit）→ 第 49 项；`ai-thread-store`（编着要删的 `AIProvider`）→ 第 57 项删完网页 AI 再迁；工具 `ink-cross`（要 `InkRenderCG`）→ 第 70 项；
>   `page-buckets-cost`、`workspace-open-profile` → 第 90 项；`mcp-server-test` 仍是已知编不过（§2.3 第 7 条）。

按 DOC §7 的分类：迁入 84、保留 24、手工工具 21、作废 18（作废的第 2 阶段删）。

- 存储层的 17 个直接进 `UniStoreTests` / `UniSyncTests`：`store`、`store-concurrency`、`id-alias`、`default-layer`、`backup-snapshot`、`image-store`、`image-mirror`、`ocr-store`、`mirror-fp`、`mirror-diff`、`mirror-apply`、`mirror-build`、`mirror-multi`、`mirror-autopush`、`mirror-align`、`sync-wire`、`sync-delete-guard`（DS F.1）。顶层 `check(...)` 换成 `XCTAssert` 是机械活。
- 其余纯逻辑的约 50 个（`exercise`、`schedule`、`agent-*`、`trash`、`web-doc`、`toc-*`、`ink-*`、`markdown-*`、`knowledge-links`、`ocr-*`、`scan-align`、`page-layout`、`deep-link`、`nav-history`、`jump-history`、`quick-open-match`、`mcp-*`、`search`、`workspace-stats`、`anim-test`…）随 §2.3 的切分逐批进 `UniCoreTests` / `UniAnimTests`。
- 写死 `== 28` 的 4 个：P0-0 已改成 `== LibraryStore.schemaVersion`。
- 编不过的 2 个：`mcp-server-test`（§2.3 第 7 条修根因）、`search-test`（缺 `SyncWire` / `SyncVecWire`，进包后由模块依赖解决）。
- ~~测的是复制品：`agent-transcript-test`、`agent-permission-card-test`——先从 `AgentChatNSView.swift:470-860` 拆出 `AgentTranscriptView`、`AgentPermissionCardsView`（WF 一·C），再改测真代码（hosted 测试目标，决策 2）。`scratch-tiles-test` 抄了一份 `QuietLayer`，同样改用真的。~~ 第 51 项做了。
- 用替身顶真类型的：`text-search-test`（假 `PageGeometry`）、`search-results-card-test`（假 `TOCEntry.chapterLabel`）、`toc-review-test`（假 `TOCEntry`）、`page-disk-cache-test`（假 `PadLog`）、`mcp-server-test`（假 `MCPTools`）——真类型进包后删替身。
- 用 `sed` 截源码的：`follower-step-test`、`live-ink-box-test`——§2.3 第 8、9 条做完后直接编真文件。
- 过期的：`agent-flat-row-test`（编译命令过期、正文还是 `NSTextField`，WF 一·F12 / A11）修好再迁；`markdown-properties-test` 测死代码，连代码一起删。
- ~~离屏界面 / 图层测试约 14 个（其中 6 个要 `build/dev` 的引擎产物）：进 hosted 测试目标，或暂留脚本（决策 2）。~~ 第 51 项做了。
- **跨端向量文件原地不动**：`spike/anim-vectors.txt`（安卓 `AnimVectorsTest`）、`ink-blob-vectors.txt`（`InkPointsBlobTest`）、`sync-wire-vectors.txt`（`SyncWireTest`）、`mirror-fp-vectors.txt`、`mirror-checkout-vector.json`（安卓 `MirrorStore.kt`）、`web-ink-vectors.txt`（`server/web/test/inkmath.test`）、`wire-vectors-swift.txt` + `wire.js`（`wire-cross-test.js`）、`ocr-wordbox-vector.jsonl`。包里的测试按 `#filePath` 往上找 `spike/` 读它们；生成器（`anim-vectors.swift`、`web-ink-vectors.swift`，`mirror-fp` / `sync-wire` / `wire-codec` 的写向量模式）改成测试里带开关的用例或保留脚本。要挪到统一目录（如 `Tests/Vectors/`）必须同时改安卓与网页测试，留到安卓那一轮。

## 2.5 清单与一条命令

- `spike/MANIFEST.tsv`：每行 `文件 | 分类（迁入 / 保留 / 工具） | 需要（无 / build-dev / 服务器 / 平板 / 真数据） | 运行命令 | 覆盖的 R- / P- 编号`。迁完后表里只剩「保留」和「工具」。
- `scripts/check.sh`：一条命令跑完全部自动检查，任何一项失败退出码非 0，最后打印各项通过数：
  1. `swift test --package-path Packages/UniReaderKit`
  2. `swift test --package-path server`
  3. 界面测试：`bash scripts/uitest.sh`（hosted 测试目标 `UniReaderTests`，宿主是另起包名的副本；第 51 项建）
  4. MANIFEST 里「保留」且「需要 = 无」的：`node spike/wire-cross-test.js`、`node spike/udp-client-test.js`、`bash spike/server-client-test.sh`、`ocr-local-test`（配 `ocr-stub-server.py`）
     - ⚠️ 2026-12-06 实测 `udp-client-test.js` 编不过（P0-9 时发现，与 P0-9 无关）：harness 的编译清单缺 `Sources/Server/PageRenderer.swift`（2026-08-13 `PageImageRequest` 加了 `format` 起），补上之后桩 `udp-harness-stubs.swift` 还缺 `PadLog`、`Pairing.fingerprint`。做 MANIFEST 时先修好它再进 `check.sh`。
     - ✅ 第 52 项修了：`UDPReorder` 编成 UniCore 小模块、桩补 `fingerprint` 与 `PageRenderer.Format`、`DiagLog` 编真文件；🔴 还发现它用正式端口 8770~8772——用户开着 App 时连上的是用户的 App（2026-12-06 实际发生，往它发了鉴权与 UDP 包，按代码会被丢掉）。`LANServer` 端口改成可传入，harness 用 18770~18772、先确认起来了再发包。6 条全过。
  5. `scripts/lint-rules.sh`（DOC §2.4 的 grep 规则：`PDFView`、`import SwiftUI` 白名单、`import SwiftData`、`import MLX` 白名单、`tile()` 白名单、`relayouting = true` 只在 `relayout`、`addCursorRect(`、`"paddle"` 字面量、`.ocrRuns` 白名单、`@Quiet` 名单、`schemaVersion == 数字`、浮窗次要色）
  6. `scripts/check-docs.sh`（见第 4 阶段）
  - 选项：`--device`（`android-server-e2e.sh`、`ink-cross/run.sh`，`adb devices` 恰好一台才跑）、`--selftest`（`scripts/selftest.sh`）、`--linux`（服务器远端模式 + `server/scripts/build-linux.sh`；改了 `UniStore` / `UniSync` 必跑）。
- 文档里不再写「N 项」，以 `check.sh` 的输出为准（DOC §6.5，AL E7）。
- 现在 GitHub Actions 只在打 tag 时跑服务器测试，建议加一个每次推送都跑的工作流（决策 15）。

## 2.6 自测模式顺带整理（CN 四.3，AM C-1 / D.5-D.8 / G.2 / G.3 / G.6）

- 按 AM C-1 拆文件：`SelfTestCase` 协议、`SelfTestContext`、`Fixtures`、`Probes/`、`Cases/`；顺带收 AM B.10 的六组重复（满页笔迹生成、缩回 1 倍、等落库…）和 `footprintMB` 与 `MemoryDiag.footprintBytes` 的重复（AM B.6）。
- `ProbeKey` 枚举两边共用；自测要求「应为 0」的键，本轮必须出现过，防止埋点被删后检查白过（AM D.5）。
- `inkHandoff` 用带种子的随机数，种子写进报告、`-SelfTestSeed` 可重跑（AM D.7，对应 CN 六.2 的偶发失败）。
- 每个用例收拾自己的现场；`Ctx` 固定持有那篇 PDF 的会话（AM D.6）；「算不算前台窗口」只留一个口子（AM D.8）。
- 修 `HandoffWatch` 一拍记两次（AM G.2）、`MainBusyMeter` 用 `unowned` 又不摘观察者（AM G.3）；`SelfTest.swift:89` 的标题「只量不判」改掉（AM E.8）。
- `scripts/selftest.sh` 编译前跑 `build-mdcore.sh` 与 `xcodegen generate`，改用 `git status --porcelain` 判断未提交改动（AM G.6）。

**结果**（第 54 项）：结构按上面拆，用例表是一个值数组（`SelfTestCase`，键 / 标题 / 本体 / `closesWorkspace`），没另立协议——每项一个类型只多出样板。「应为 0 的键本轮必须出现过」没有照做：`anchor.offMain`、`ink.layer.draw`、`search.fileLookupOnMain` 这类键在代码对的时候本来就一次都不该来，要求「出现过」做不到；改成键用 `ProbeKey` 枚举（改名编译器管）+ lint `probe-keys` 查每个键都有埋点、都有测试读（删了埋点就查出来）。「现场」除了界面（窗口、标签内容、倍率、Inspector、查找词、窗口位置、前台窗口），还比库里这篇的笔迹 / 批注 / 高亮条数；笔迹删除走 `removeInk(addedSince:)`（库里多出来的连库一起删：`session.strokes` 只装着看得见附近的页）。两组重复没硬收：`inkBatch` 与 `boardBatch` 的「改一批再量」查的东西不同，只共用了 `counting`。

---

# 3. 第 2 阶段：删死代码

证据都来自报告里的 `grep`（范围 `Sources`、`spike`、`server/Sources`，已排查 `#selector` / `@objc` / UserDefaults 键 / 通知名 / MCP 工具名）。每批删完在 Mac 上编一次、跑 `check.sh`。

## 3.1 可以直接删

| 位置 | 内容 | 证据摘要 | 来源 |
|---|---|---|---|
| `ReaderWindowController.swift:14,432,447,709,713` | `WindowChrome.inspectorOpen` 与 4 处赋值 | 只写不读 | WC A1 / D10 |
| `SidebarViewController.swift:19-20,23`；`ReaderWindowController.swift:379-380,383,995,998` | 侧栏三个回调与一行包装 | 从不调用 | WC A3 |
| `SidebarViewController.swift:913,951`；`WorkspacesWelcomeView.swift:159`；`WorkspaceWindows.swift:26`；`QuickOpenController.swift:221` | `byClick` 参数、`selectedIndex`、`isEmpty`、`isShown` | 零读取 | WC A4-A7 |
| `AuxWindows.swift:9`；`SearchIndexWindow.swift:2,40` | 两个没用的 `bag` 与 `import Combine` | 没有 `.store(in:)` | WC A8 |
| `DocPickerController.swift:20,41,98-110,126-128` | 不分组分支、`_ = headers` | 唯一入口固定 `grouped: true` | WC A9 |
| `ReaderWindowController.swift:46,812-814` | `didChooseInitialDoc` | 只调一次 | WC A10 |
| `WebDocView.swift:21,311-312`；`ExerciseTabView.swift:18-25`；`ExercisePracticeView.swift:828-829,855`；`ExerciseListView.swift:83-90`；`ScheduleTabView.swift:19-20,404`；`ReaderView.swift:51-52`；`PenRackNSView.swift:263` | 恒为 0 的 `bottomInset` / `scrollerBottomInset` | 底部标签栏 2026-11-28 删后宿主只设 `topInset` | WF 一·A10 / 二·A.1 / 三·A1，RD A9 |
| `AgentChatNSView.swift:30,87,90,123-124,256-260,358`；`AgentMarkdownBlocksView.swift:10-24`；`StaticMarkdownView.swift:110,151,154`（+12 处调用、6 处 spike）；`NoteLinkCompleter.swift:37,57,59`；`StaticMarkdownView.swift:372-376,477-486`；`InlinePanelHeaderView.swift:79-85` | `showsHeader`、`menuCharIndex`、两个 `documentId`、`AgentPlainTextBody` 协议、走不到的分段宽度分支 | 唯一调用方传固定值 / 只写不读 | WF 一·A5 / A6 / A8 / A9 / A11 / A12 |
| `AgentMarkdownBlocksView.swift:34-42` | `copy(_:)` 换回 U+2028 | 把握中：除非工具输出自带 U+2028 | WF 一·A7 |
| `ExercisePracticeView.swift:253,316,629,930,933`；两份 `Localizable.strings` | 选择题作答区遗留；5 个过时键（`Handwriting`、`More Space`、`Add a Note`、`Edit Note`、`Handwritten answer`） | 选择题不产生输入控件；键零引用 | WF 二·A.2 / A.3 |
| `TrashSheet.swift:9,170`；`BackupsSheet.swift:7,178`；`NoteSheets.swift:25-26,173-180,284,569`；`ScheduleTabView.swift:9,89`；`JumpHistoryPanel.swift:71-75`；`RefWindowModel.swift:246-250` | `onDismiss`、`saveTitle` 与走不到的 nil 默认值、空的 `NSTextFieldDelegate`、`setSize` / `setOffset` | 没人赋值 / 没人调用 | WF 三·A2 / A3 / A5 / A6 |
| `NoteSheets.swift:4`；`ReaderBubbleViews.swift:4` | 无用的 `import SwiftUI`（红线②） | 文件里没有 SwiftUI 符号 | WF 三·A4，RD A11 |
| `UniReaderApp.swift:94-248` | `ZoomProbe`（约 155 行；`ProgressLog.swift:6` 注释同改） | 零调用 | AS A1 |
| `UniReaderApp.swift:402,805,813,815`；`ConsultPanelNSView.swift:50` | 通知 `.openWorkspaceRequested`、`.appDidFinishLaunching`、`.readerFind` | 没人发 / 没人收 | AS A2-A4，WF 一·A3 |
| `WorkspaceRegistry.swift:272,383-410` | `window(for:)`、`rootWindows` / `noteRootWindow`、孤立注释 | 零调用 | AS A5 / A6 |
| `DocSession.swift:209-234`；`DocTabModel.swift:642-643,833-834`；`ReaderView.swift:432-435` | 阅读区快照种子 | 从不置真（`TODO.md:69`） | AS A7，DOC §3.3 |
| `TabsModel.swift:341`；`DocTabModel.swift:450-453` | `noteWorkspacePath` | 零调用 | AS A8 |
| `AppModel.swift:1009` | 无条件 `NSLog` | 改用 `DiagLog` | AS A9 |
| `Sources/Models/`、`Sources/Views/`；`Sources/Services/` | 空目录；只剩一个文件的目录 | `git ls-files` 为空；`FileHasher` 并入 `UniStore` | AS A13，AM A.7 / A.10 |
| `OCR.swift:14-54`；~~`PageText.swift:22-52`~~ | 没接入的 OCR / 文字层骨架（留 `OCRPagePayload`、`TextRun`） | 文件头自称未接入 | AL A1 / A2 / A15。`PageText.swift` 那一半已随 §2.3 第 4 条删（`TextRun` 进了 `UniCore/OCR/`），剩 `OCR.swift` |
| `MarkdownProperties.swift` + `spike/markdown-properties-test.swift` | frontmatter 属性读写 | 最后调用方在 `c26f00f` 删掉 | AL A3 |
| `MarkdownLink.swift:166-169`；`MarkdownImport.swift:14,19-24`；`PenPreset.swift:40-42`；`TOCEntry.swift:15`；`PageRenderEngine.swift:113,138-141`；`ScanAlign.swift:28`；`InkPaste.swift:22`；`NoteTree.swift:180` | `dropExtension`、`notesDir` / `stripNotesDir` / `normalizeRel`、`opacityMultiplier`、`childrenOrNil`、`cacheUsageMB` / `debugSummary`、`rawSize`、参数 `sourceAspect`、别名 `hasAnything` | 零调用或只有 spike | AL A5-A12 / A14 |
| `ReaderView+Actions.swift:475`；`ReaderView.swift:96,155`；`ReaderSupportTypes.swift:28-33,159`；`ReaderLayers.swift:67,99,237`；`ReaderScrollView.swift:31,82`；`ReaderPaneController.swift:812-817`；`ReaderView+Follow.swift:95` | `revealNoteBubble`、`activeHighlight` / `HighlightTap`、`isCorner`、`pageIndex`、`shouldSwallowWheel`、`PopoverCloseRelay`、`beginMatchPulse` 转手、`nightFlipTo` 改 `Bool`、计数 `ink.layer.px` | 零读取 | RD A1-A6 / A12 / A14 / A16 |
| `ReaderLayers.swift:44-46,187-189`；`InkRenderCG.swift:23-34,63-74,107-118,142-185,203-222` | 笔迹「快速描边」整条路径（约 85 行） | `fast` 从未为真 | RD A7 |
| `ScrollFollower.swift:10,14`；`ReaderLayers.swift:287-289` | 去掉 `ObservableObject` / `@Published`；`liveFullLayerForDebug` | 无订阅者；用户已确认不闪 | RD A8 / A13，CN 六.1 |
| `MCPCatalog.swift:177`；`ExerciseInkRender.swift:7`；`MCPFacade.swift:536,539,1022`；`AgentChat.swift:347`；`AgentChatNSView.swift:370,373` | `tool(named:)`、`penWidth`、`DocTarget.session` / `workspaceName`、`importWorkspace` 转手、重复的 MARK、两个函数改 `private` | 零读取 | MS A4-A7，WF 一·A13 |
| `AIPanelModel.swift:62-75,82,97,107-192`；`ConsultPanelNSView.swift:11,14-15,43-44,152,157-186,203-215,262-266`；`ReaderWindowController.swift:767-769,799-800,1336,1400-1402`；`AIProvider.swift:101`；`AuxWindows.swift:374,439` | 网页 AI 的「内置形态」、`windowID`、`safariUserAgent`、浮窗菜单「Show Inside the Window」 | 唯一构造写死 `inline: false`；**不管决策 1 结果都删** | WC A11，WF 一·A1 / A2，MS A1-A3 / A8 / G10 |
| `ServerSyncCoordinator.swift:188-209`（注释 `:9,:125,:782`）；`LibraryStore.swift:780,791,794`；`WireCodec.swift:111`；`WorkspaceManager+ServerLive.swift:16`；`SyncClient.swift:307-329`；`LANServer.swift:84-86,285-300` | `prepareToOpen`、三个 `setMarkdown*`、`phaseName`、集合里的 `"location"`、同步版 `round`、给已删采集页的兜底（缺参数改回 400） | 零调用 / 只有服务器测试 | DS A.1-A.5 / A.9 |
| `AnimBlockView.swift:61-79`；`AnimPainter.swift:314-315,334`；`AnimText.swift:36`；`AnimBlocks.swift:20,28,37-39`；`FencedBlocks.swift:80,84,89-90,101-102` | `setSource` / `deactivate`、宽度三件、`isRange`、`blank`、`FencedBlockScan` 没用的字段 | 零调用；安卓侧无对应或自用，不影响向量 | AM A.1-A.6 |
| `spike/` 18 个作废项 | `appkit-reader-spike(.copy)`、`atomic-commit-probe`、`legacy-scroller-probe`、`scroll-x-probe`、`scroll-api-probe`、`swiftui-api-probe`、`swiftui-glass-spike`、`reader-zoom-probe`、`window-colorspace-probe`、`scroll-follow-sim`、`scroll-follow-interp-sim`、`esrgan-look`、`docres-look.py`、`markdown-properties-test`、`pen-test.html`、`udp-pad-sim.py` / `.swift` | SwiftUI / PDFView 时代、调研结束、被测对象不在；引用它们的文档行同改 | DOC §8，RD A17 | **第 62 项已删**（17 个，`markdown-properties-test` 早随第 56 项删了）。

> **第 56 项的结果（2026-12-06）**：上表除最后两行外都删了（核对清单 69 条，修前全在、修后 0）。没在这一项里做的：
> 网页 AI 的「内置形态」那一行与通知 `.readerFind`（订阅在 `ConsultPanelNSView`）随第 57 项整块删；作废 spike 归第 62 项
> （其中 `markdown-properties-test` 跟着 `MarkdownProperties.swift` 在本项删了，第 62 项剩 17 个）。
> 表里有三行查下来已经不在了：`setSize` / `setOffset`（浮窗模型）、`NoteSheets` / `ReaderBubbleViews` 的 `import SwiftUI`、
> `FileHasher`（P0-37 已并进 `UniStore`）；`ink.layer.px` 第 54 项已删。
> 删的途中顺带的：`MarkdownEditorHost` 的 `documentId` 参数（换引擎后没人用）、`AgentUserMessageView` / Agent 两个视图工厂的 `id` 参数
> （只拿来拼 `documentId`）、`AnimBlockView.source`（只有 `setSource` 读）；`WorkspacesWelcomeView.selectedIndex` 只有界面测试在读，
> 测试改读表格的 `selectedRow`；同步版 `SyncClient.round` 只有服务器测试在用，服务器测试改走 App 用的 `roundAsync`（决策 12：测真正在用的那条路）。
> 行为有变的两处各补了测试：选择题不再挂空的作答区（`ExercisePracticeTests`，修前 2 条断言不过）；局域网 `/page.png` 缺 `i=` / `w=` 回 400
> （参数解析抽成 `LANServer.pageRequest`，`LANQueryTests`，修前 3 条断言不过）。

## 3.2 用户已拍板的（2026-12-05，见 §6）

- **网页 AI 整个模块**（决策 1；**第 57 项已做**，结果见本条末尾）：`Sources/AI/AIPanel*`、`AIWebView`、`AIProvider`、`ConsultPanelNSView`、`AIPanelWindowController`（`AuxWindows.swift:87-457`）；窗口 / 菜单 / Inspector 入口（WC A11 列全了行号）；阅读区入口 `ReaderView+Snip.swift:10,90-93,180-209,256-292`、`ReaderView+Menus.swift:47-53,70-77`（RD A15）；`AIPanelDock.swift`、`DocTabModel.swift:353-358,1283-1306`（AS A12）；`Sources/Resources/ai-adapters.js`、`scripts/ai-mem.sh`、`spike/ai-adapter-test.html`、`SettingsView.swift:224-227`（AM A.8）。`AIThread`（库里 note kind=1）不随之删：库里有数据，MCP / 回收站在读。**决策 1 已定：整块删。**
  > 第 57 项结果（2026-12-06）：上面列的全删（核对清单 11 条，修前全在、修后 0），连同 §3.1 的「内置形态」那一行、`.readerFind` /
  > `.auxPanelVisibilityChanged` 两个通知、只被它们用的 42 个本地化键、`spike/ai-thread-store-test.swift`；方案文档挪到 `archive/AI-PLAN.md`。
  > `AIThread` 收成只读模型挪进 `UniCore/Notes/`（只剩 MCP `list_annotations` 读；`DocSession.aiThreads` 那套镜像 / 落库 / 远端刷新没有写入方了，一并删，
  > MCP 改成直接从库里读），模块测试 `AIThreadTests` 钉住「旧版写的 kind=1 行读得出来、别的 kind 与坏行不认」。
  > 设置页「AI」那节只剩 Agent 一个开关，说明文字改成单数（中英两份）。
- **「打开集」与旧格式兼容**（决策 6，**已定去掉**；**第 58 项已做**，结果见本条末尾）：`WorkspaceManager.swift:60-62,215-216,293-338` + `DocTabModel.swift:383,482,616` + `TabsModel.restoreTabs` 第三条分支，唯一用途是从没有 v2 标签记录的版本升级，每换一次文档还多一次 WAL 写（AS A10）；v1 标签存档 `TabsModel.swift:493,518-523`、`exs:` 前缀 `:395,410-412`、老最近列表迁移 `WorkspaceRegistry.swift:67,428-436,448-474`（AS A11）。
  > 第 58 项结果（2026-12-06）：上面列的全删（核对清单 5 条，修前全在、修后 0），连同库的 `openDocuments` / `setOpenDocuments`。
  > **最低升级版本定为 v0.3.38**：标签 v2 记录 v0.2.0 起就写、新的最近列表更早，`exs:` 前缀 v0.3.38 起不再写（`7499a74`）。
  > 「共用标签」字段（`shared`，v0.3.40 起）不在本条：v0.3.38 / 39 的存档没有它，按目录推的退路留着。
  > 从更早版本直接升上来的结果：第一次打开是空窗口、最近列表可能是空的，文档与笔记不受影响；已记进 `TODO.md`「下次发布日志要写的」。
  > 自测加一项：开了文档后库里没有 `open_documents`（修前不过，原来每换一篇多一次元数据写）。
- **frontmatter 别名**（决策 7，**已定接上**；**第 59 项已做**，结果见本条末尾）：`MarkdownLink.swift:307-343` 没人调，App 从没把它放进解析索引——接进 `NoteIndex` 的解析，测试：带 `aliases:` 的笔记能被 `[[别名]]` 解析到、改名联动不改别名。另：旧引擎的别名表补丁（`NoteTree.swift:245-256,289-298,336,372-374`、`WorkspaceManager+Markdown.swift:285-303`，每次 `refreshNotes()` 读全部笔记正文，AL D2）——先写「带别名的链接不靠别名表也能解析」的测试，过了就删（这条不需要拍板）。
  > 第 59 项结果（2026-12-06）：先核对引擎源码——markdown-engine-native 递给解析函数的是竖线**前面**的目标（`crates/mdcore/src/wiki.rs` `wiki_target`），
  > 旧引擎那套「竖线后面当 id」已不存在，补丁删掉（`wikiAliases`、别名存链接目标、整篇读正文；核对清单 3 条，修前全在、修后 0）。
  > `NoteIndex.aliases` 改为只登记 frontmatter `aliases:`（`addFrontmatterAliases`，只指向笔记、真名优先），App 刷新笔记时只读每篇开头那段
  > （`MarkdownImport.readFrontmatter`）。测试：界面测试 `NoteAliasTests`（工作区里 `[[别名]]` 解析到那篇，修前 3 条不过）；
  > 模块测试 `NoteAliasIndexTests`（只读 frontmatter、CRLF、改名时 `[[别名]]` 不被联动改）与 `MarkdownLinkTests` 里的登记规则、
  > 「`[[名字|显示文字]]` 不登记也能按名字认」。`KnowledgeLinksTests` / `NoteLinkClickTests` 里靠旧别名表凑出的「别名指书页 / 批注」两条改掉。
- **给将来留的口子**（决策 12）：Inspector 打开时加宽窗口（`ReaderWindowController.swift:449,465-466,702-703,711-743`，WC A2）；阅读区右侧叠放面板让位 `panelInset`（`ReaderView.swift:50`、`ReaderPaneController.swift:617-623`、`ReaderView+Overlay.swift:359`、`ReaderView+Canvas.swift:26-28`、`ReaderClipView`，RD A10）；图片标签「同名图片被替换后刷新」（`ImageTabView.swift:59-60`，WF 一·A14）。
- **只有 spike 在调的函数**（决策 12）：`ScheduleText.links/sorted`、`ScheduleDay.week(of:)`、`ExerciseTag.parse`、`ScratchViewport.toScreen`、`InkUndoStack.canUndo/canRedo`（AL A13）；`LibraryStore.linkVariant/renameMarkdownDoc/allAgentTurns/trashSummary`、`WebAssets.storedHashes`、`ServerClient.vectorPage`（DS A.6-A.8，spike 改测真正在用的路径）。
  > 第 60 项结果（2026-12-06，连同上一条「给将来留的口子」）：全删（核对清单 10 条，修前全在、修后 0）。
  > Inspector 加宽窗口：`setInspector` 只剩开合；`panelInset` 那条路删了（阅读区几处读 `contentInsets` 的算式本身对任意内边距都对，留着不动——
  > 不改显示，不碰红线 ⑧）；图片标签的 `load` 改成私有。只被测试 / spike 调的函数删掉后，测试改测真正在用的路径：
  > `linkVariant` → `mergeDocument`（侧栏「关联为同一文档」走的那条）、`toScreen` → `toCanvas`、`canUndo` → 菜单用的 `undoLabel`、
  > `storedHashes` → 测试里直接看 `Web/` 目录、`allAgentTurns` → 按对话取；「从快照重建摘要」`trashSummary` / `TrashStore.summary` 产品里没人用，连断言一起删。
  > `ServerClient.vectorPage` 只有安卓走那条拉取，挪进端到端工具 `ServerClientE2E` 自己发请求验服务器。
- **诊断代码**（决策 13）：CN 六.1 的收笔交接 `Probe` / `PadLog [LIVE]`；`AgentScrollLog`（`AgentChatNSView.swift:6-22,751-763`）；侧栏行错位核对与整棵重建兜底（`SidebarViewController.swift:48-49,516-603` 与各处 `scheduleAudit`，WC A12 / D12）；`logFrame` 与工具栏 `[TB]` 日志（`ReaderWindowController.swift:354-362,546,1288,1309,1326,1333,1347,1785-1789`）；`ScrollerLog`（`ReaderView.swift:14-23,306-348`）；`search.fileLookup` 计数（`SearchSources.swift:18-19`，自测在读）；`OpenTrace` 的完成判定（P0-32）。
  > 第 61 项结果（2026-12-07）：核对清单 14 条修前全在、修后 0。
  > ①**一个分通道的 `DiagLog`**（挪进 `UniCore/Support/DiagLog.swift`）：ws / pad / progress / mcp 四个通道共用一套实现（文件在不在就是开关、每秒最多探一次、
  > 写盘在独立队列），`ProgressLog` 与 `mcpLog` 并进来（`DiagLog.progress` / `DiagLog.mcp`，文件名不变）；模块测试 `DiagLogTests` 3 条。
  > ②**只为排一次问题加的几何打点删掉**：`ScrollerLog`、`AgentScrollLog`、`logFrame`、工具栏 `[TB]`、收笔交接 `[LIVE]`；收笔交接只留自测读的
  > `Probe` 计数（`refreshLive` 里计数与交接补画并成一个分支，`refreshInk` 的「有笔消失」只在自测打开时算）。
  > ③**`OpenTrace` 去掉完成判定**（P0-32）：不再等「可见页页图与笔迹都画出来」、没有 30 秒超时；开账即进台账，同步分段与后台里程碑
  > （目录 / 笔迹 / 草稿纸笔迹 / OCR 缓存）每记一笔写一行 ws 日志，设置 › 诊断照读。只写不读的 `DocSession.inkLoading` 一起删。
  > 自测 `openTimings`：修前「重新打开后台账里有这次的记录」不过（台账里只有被打断的上一次）。
  > 顺带：诊断页那两行文字的键 `Pages` / `Ink` 与检查器重了（中文后一条盖前一条，检查器里文档页数一直显示成「页图」），删掉后检查器回到「页数」，
  > `Ink` 保留用户一直看到的「笔迹」；其余 5 个同值重键与查重检查记成第 94 项。
  > **侧栏行错位核对与整棵重建兜底留给 T5**：根因没修之前删兜底，行叠在一起时就没有自愈了；T5 按节点身份增量更新后连同 `[SIDEBAR]` 打点一起删。

---

# 4. 第 3 阶段：结构性重构（按主题）

## 4.0 主题之间的先后

T10 存储层（第 1 阶段已开头）→ T2 `PersistedList`（P0-3 已开头）→ T1 `TabContent`（P0-11 已开头）→ T3 通知规矩 → T4 响应者链 / 定向调用（要 T1 的 `showInWorkspace(content:)` 和 T3 的 `AppModel` 主线程化）→ T5 侧栏、T6 工作区一级（要 T3）→ T7 笔迹几何（要 `UniCore`）→ T13 习题（要 §2.3 第 5 条）→ T8 MCP（要 T1、T13 的 `ExercisePatch`）→ T11 Markdown 扫描、T12 OCR 文字（独立）→ T9 设置键、T14 界面公共件、T17 脚本（独立，随时可做）→ T15 出图（先和用户确认，红线⑧）→ T16 Anim（决策 16）→ T18 拆大文件（最后做，前面的主题会让多数大文件自然变小）。

每个主题的通用验证：`check.sh` 全绿 + Mac 上 `-derivedDataPath build/dev` 编译 + 相关自测用例；动了 `UniStore` / `UniSync` 再加服务器测试与 Linux 交叉编译。

### T1 标签内容只用一个枚举 `TabContent`

- 问题：同一件事三份写法——`DocTabModel` 7 个互斥的可选属性（`docID / noteRef / boardID / exerciseScope / showsSchedule / webDocID / imageRef`）+ 6 处七项相或；`TabsModel.StoredTab` + `storedTab(_:)` / `isRestorable` / `apply`；`NavPlace.Target` + `place(of:)` / `dropUnreachablePlaces` / `visit`。MCP 与 Agent 又各认一套（P0-11）。窗口还有 4 个身份（`ReaderWindowController.windowId`、`TabsModel.windowID`、`DocSession.windowID`、`DocTabModel.id`）。
- 目标：`enum TabContent { case pdf(String), markdown(NoteRef), board(UUID), exercises(ExerciseScope), schedule(ScheduleFocus?), web(String), image(NoteRef) }`，`key` / `init?(key:)` / `isReachable(in:)` / `title(in:)` 挂在枚举上；`DocTabModel` 只存 `content: TabContent?`；`StoredTab`、`NavPlace.Target`、侧栏选中键 `SidebarRowID`（WC B7）都用它；窗格按内容种类的 `PaneContent` 协议只持一个槽位（RD B11）；`AppDelegate` 只留 `showInWorkspace(ws, content:, activate:)`，其余 show 系列一行包装、挪到 `AppDelegate+Show.swift`（AS B19，含 `MCPFacade` 等 5 处「激活 + 提到最前」，MS B19）；窗口身份只留 `DocTabModel.id`（AS B21）。
- 文件：`DocTabModel*.swift`、`TabsModel*.swift`、`ReaderPaneController.swift`、`UniReaderApp.swift`、`AppDelegate+Schedule.swift`、`AppModel+Exercise.swift:318-364`、`MCPFacade.swift`、`AgentPanelModel.swift`、`SidebarViewController.swift`、`QuickOpenItem.swift`。
- 验证：`UniCoreTests`：7 种 `key` 往返、旧前缀与 v1 裸 id 按决策 6 处理、坏 UUID 返回 nil、选中键与存档键规则一致（AS F3）；标签恢复计划抽成纯函数测（活动项不在列表取第一项、超过 8 个截断，AS F18）；P0-11 的 schema 校验；手工：多标签退出再开原样恢复。

### T2 「内存快照 ↔ 库」只对账一次：`PersistedList<Item>`

- 问题：清空 / 装载 / 对账 / 收远端四件事，7 类标注 + 画板 + 草稿纸每类各写一遍；`DocSession` 上 12 个 `persisted*`；「快照先于数组赋值」靠注释维持；`applyRemote` 6 段一样的「库里变了且本机干净才换」，自带的 `dictionary(_:)` 与 `SnapshotDiff.snapshot` 遇到重复 id 处理不同（AS B1，CN 一.1）。画板会话装配 / 清理两份（AS B14）。习题交卷后手工累加统计，与 SQL 汇总两套规则（WF 二·B.10）。
- 目标：`struct PersistedList<Item: Identifiable & Equatable> { load / clear / diff / commit(diff, results) / reloadIfClean }`，`load` 内部保证先换快照；每类只写一个「怎么写库」的小协议实现；远端行分类抽成纯函数（AS F15）；`WorkspaceManager` 里大段薄包装尽量删；画板走 `DocSession.installBoard / clearBoard / flushBoard`；交卷后按题重读统计。
- 文件：`DocTabModel.swift:1162-1585`、`DocTabModel+Board.swift`、`DocSession.swift`、`ExerciseScratch.swift`、`WorkspaceManager.swift:849-1110`、`ExerciseDeck.swift:256-265`、`LibraryStore` 批量写。
- 验证：`UniCoreTests`：`SnapshotDiff`（AS F1）、`PersistedList`（AS F2，含 P0-3 的部分失败）、远端分类（AS F15）、分页画板页操作快照平移（AS F7）；自测 `ink` / `inkBatch` / `boardBatch`。

### T3 一条状态变化通知的规矩

- 问题：`ObservableObject` + `objectWillChange` 一路从会话转发到标签再到窗口（窗格同一次变化收三遍）；为躲转发又有 `@Quiet`、故意不发布的属性、`foreignAnchor`、回调、独立 `PassthroughSubject` 四种绕法；工作区 12 个 `NotificationCenter` 名字，`exerciseRevision` 既 `@Published` 又发通知；「放一个值等对的人来取」的一次性请求（AS D1 / D11，CN 二.2）。
- 目标（写进 `AGENTS.md`「其余不变量」）：①模型类一律 `@MainActor final class`，只有设置页 SwiftUI 需要的保留 `ObservableObject`；②界面要画的状态按领域分发布者（会话一个 `changes` 或逐属性 `$名字`），不再转发整个对象的变化；③一次性命令直接调拥有者的方法；④工作区级变化用 `WorkspaceManager` 上类型化的发布者，`NotificationCenter` 只留给系统事件（卷挂载 / 卸载）；⑤偏好设置按键 KVO（`UserDefaults.standard.publisher(for: \.nightMode)`），不再监听整个 `didChangeNotification`（WC D8，WF 一·D5）；⑥同一拍合并刷新用一个小工具 `CoalescedRefresh`（WF 一·B2 / 三·D4）；⑦一次性待办用 `PendingEvent<T>`（AS D11，WF 一·D1 的 `reveal` 轮询也改用它）。
- 连带：~~`AppModel` 标 `@MainActor`，服务队列上的页图 / 图片提供者拆成加锁的 `PadRenderService`~~（P0-9 已做，2026-12-06），`DocSession` 直接持 `weak var workspace`、删掉工作区快照（AS D14 / C）；平板镜像只由变化订阅驱动（AS D5）；设备工具设置带来源、删三个重入标记（AS D3 / D4）；草稿纸平板擦除的 6 个标记收成一个手势对象 + `Throttle`（AS D6）；`WorkspaceRegistry` 只管「路径 → 实例」，窗口数问 `readers`，四张表删三张（AS D10）；窗格、笔架、`RefCard`、`ExerciseDeck` 按部件订阅（RD D3 / D4，WF 三·D4 / 二·D.1）；通知名 / 队列名 / 拖放类型统一 `tech.xvanturing.` 前缀（AS B23，AL E9，WF 三·G7）。
- 验证：自测全套；Debug 版主线程断言（P0-9 那条推广到所有模型）；`lint-rules.sh` 加规则「`Sources/` 里 `objectWillChange.send()` 只许在白名单」。

### T4 不再「广播再认领」：编辑菜单与单键快捷键走响应者链，其余定向调用

- 问题：编辑菜单发 `.readerCut/.readerPaste/…` 七个通知，每个阅读区 / 草稿纸都收再看是否前台（两边条件还不一样），正是 `PITFALLS.md` 与 `STRUCTURE.md`「菜单走响应者链」禁止的；单键快捷键每扇窗口一个本地事件监听；Inspector 请阅读区弹编辑框、平板开文档 / 画板请求、AI 请求、「最近工作区不见了」、网页导航（`.webDocNavigate` + 静态 `rememberPath`）、删除确认、气泡链接（P0-10）都是广播认领（WC D1-D4，RD D1 / D2，AS D2，MS D4）。
- 目标：阅读区与草稿纸实现标准动作 `cut: / copy: / paste: / delete: / selectAll: / undo: / redo:` + `validateMenuItem`，菜单项 `target = nil`；单键用 `keyDown` / `performKeyEquivalent`；`MenuActions.textEditingHasFocus` 分流删掉；Inspector 与窗格同属一扇窗，由 `ReaderWindowController.buildPanes` 传闭包直连；`AppModel` 用 `AppDelegate.controller(forSession:)` 直接调目标窗口；`openRecentWorkspace` 当场弹 sheet，删 `missingRecentName`；`showWebDoc(_:in:path:)` 带路径参数。实现落点有分歧，见 §7 第 1 条。
- 文件：`MainMenu.swift:154,341-391`、`ReaderView+Input.swift:36-134,332-384`、`ScratchPadNSView.swift:206-270,824`、`ReaderWindowController.swift:567-601,1001-1034`、`InspectorViewController.swift:1066-1070,1206-1209`、`AppModel.swift:35-59,641,1533`、`AppModel+Board.swift:133,146`、`SidebarViewController.swift:117-120,2008-2016`、`MCPTools+Web.swift:3-6,457-474`。
- 验证：菜单自检单测（离屏建 `MainMenu`：快捷键不重复；每个 `target == nil` 的自定义动作都有实现者，WC F16）；自测加「经菜单撤销」用例；手工：文本框 / Markdown 编辑区 / 网页里 ⌘C ⌘Z 仍归它们。

### T5 侧栏按段增量更新

- 问题：工作区任何 `@Published` 变化都整棵重建侧栏，派生出推迟 0.45 秒、停手 0.5 秒核对行位置再整棵重建「兜底」、`refreshExerciseDoneRows` 就地改等补丁；一次导入 12 本重建 12 次（CN 二.1，WC D12）。
- 目标（含第 61 项留过来的行错位核对、整棵重建兜底与 `[SIDEBAR]` 打点）：建树抽成纯函数 `SidebarTree.build(…)`（WC C1-1）；按段订阅（书库 / 笔记 / 画板 / 网页 / 习题各自的发布者），按节点身份 `insertItems / removeItems / reloadItem`；上移 / 下移进 `SidebarOrder`（WC B8）；展开记忆单独一个类型；补丁全删，行叠在一起若还出现再按根因修。
- 验证：`UniCoreTests`：建树规则（WC F2）、上移 / 下移（F4）、展开记忆键（F5）、`noteMoves`（F7）、卷路径匹配（F6）；自测 `import` 断言 12 本只触发对应段更新。

### T6 工作区一级的事只做一次

- 问题：插盘刷新、切走 App 时的副本提示（P0-2）、删除确认的订阅都在每扇标签窗口各做一遍，违反 `STRUCTURE.md`「工作区一级变化的分发都在 `WorkspaceWindows`」（WC D5 / D14）。
- 目标：放进 `WorkspaceWindows.observeWorkspace`（或工作区模型）订阅一次，结果给 `preferred` 那扇或各侧栏只订阅结果；副本提示用可取消的 `Task`；`WorkspaceWindows.register` 的两段同样逻辑合成 `applyDocuments(to:)`（WC B14 / D17）。
- 验证：手工：开 3 个标签插拔外置盘，日志里刷新只出现一次。

### T7 笔迹选择与编辑的几何共用（「四条路径」）

- 问题：框选逻辑四份（本机页内、本机草稿纸、平板页内、平板草稿纸），即用户记忆里「笔迹编辑的三条权威路径」的病根；擦除算法两份（草稿纸那份有外框预筛、页内没有）；选区解析、点集解码、笔迹转线上字典、尺子落点各两份；笔迹外框五份；页面纵横比 5 处（3 处漏旋转）；画板「视口 ↔ 页 + 页内比例」5 处；图钉边距常数散写（RD B1 / B2 / B4 / B8 / B9，AS B4-B9 / B17，AL B4）。
- 目标：①纯几何 `LassoGeometry`（外扩、手柄命中、按手柄算缩放比、预览变换、手柄外框）两个视图共用；②模型层操作（命中 / 平移 / 缩放 / 删除 / 粘贴）放 `DocSession`（或 `InkSelectionOps`），四条路都调；③`InkEdit.erase(...)`、`PadSelection`、`InkStroke.bounds(padding:)`、`DocSession.pageSize(_:)`、`BoardLayout.anchor / viewportY`、`PinGeometry`；④收尾统一 `session.inkEdited()`。
- 跨端：`PROTOCOL.md:239` 引用的框选算法名要改；平板长按判定常数与安卓 `PadConst.LP` 一致，建议做成向量（安卓侧本轮只记）。
- 验证：`UniCoreTests`：框选几何（RD F6）、擦除两模式与预筛等价（AS F5）、画板锚点往返（AS F8、RD F11）、图钉落点（RD F7）、长按判定状态机（AS F4）；现有 `ink-edit-test`；自测 `ink`；手工：平板框选移动 / 缩放（M 条）。

### T8 MCP：入参与 id 解析助手、目标解析一处、业务规则下沉

- 问题：44 处直接读 `args.raw[...]`、行为各异；「完整 id 或 8 位前缀」解析 12 份；「文档在哪个工作区」7 份、规则不同；schema 写了范围、处理函数再手写夹取 20 处；「跟随 Agent」每个工具自己判断、有的没判断；改题合并规则、导入补章节、画板归页写在 MCP 层（MS B2-B6 / D1 / D3 / D8 / D9）。
- 目标：`MCPArgs` 补 `double / strings / object / objects / rect / enumValue`（报错带路径）；`MCPIDLookup.resolve`；`MCPFacade.workspace(containing:explicit:)`；参数声明一次产出 schema 与读取规则（或 `MCPCatalog.call` 按 schema 统一校验）；`.navigate` 工具在 `MCPCatalog.call` 统一拦；`ExercisePatch.apply`、`ExerciseImport.assignChapters`、`BoardLayout.pageIndex` 进 `UniCore`；读批注统一 `annotationSnapshot`；`MCPGuidance`；搜索种类用枚举（MS B11）；`registerBatch1…8` 按用途改名（MS E17）。顺带修 P0-24。
- 验证：`UniCoreTests`：MS F3-F12 列的断言；P0-11 的 schema 校验扩到全部只读工具（替代要开着 App 的 `spike/mcp-schema-audit.py`）。

### T9 设置项的键与默认值只定义一次

- 问题：`SettingsView` 的 `@AppStorage("…")` 字面量与读取方各写一份，靠注释「必须一致」维持（AM D.1 表列了 12 个键）；`"nightMode"` 字面量 11 处、开关两份（WC B2）；备份频率 / 回收站保留期选项两份且文字已不一致、界面文字写死策略数字（WF 三·B9 / B10）；`Shortcuts.reserved` 再抄一遍菜单快捷键（AL B25）；嵌入来源是裸字符串（AM D.9）；语义搜索密钥在视图里直接写 Keychain（AM B.9）。
- 目标：照 `ScanEnhanceParams.Key` + `.defaults` 的样子，每个设置在读取方旁边定义 `key` 与 `defaultValue`；`NightMode` 一处（键 + 读 + 切换）；选项与文字挂在 `BackupService.intervalChoices` / `Trash.Retention`；策略文字用格式串从常量拼；菜单与保留表由一张表生成；`EmbeddingProviderKind`；`SettingsWindowController` 挪进 `Sources/Settings/`（红线②的白名单因此只剩一个目录）。
- 验证：lint：`Sources/Settings/` 里的 `@AppStorage(` 必须引用常量；`UniCoreTests`：默认值表、`KeyCombo` 往返与冲突（AL F2）；`backup-retention` 测试断言界面文字里的数字等于常量。

### ~~T10 存储层结构~~（✅ 第 63 项，2026-12-09）

- 问题：`LibraryStore.swift` 2422 行；`migrate()` 385 行一个函数；`withMirrorDB` 名义「唯一例外」、实际约 30 处用；SQL 小工具（占位符 22 处、列名 5 处、查表在不在 5 处、分批 `IN` 3 处、meta 读写 33 处）到处手写；行映射 200 行静默默认值；偷看库四份；拉取分页循环 5 份、补拉两份（注释明说「这里不去改它」）、整表重写基线两份；外键关系三份；表名说法两份都不全；「复制出一份工作区」三套流程；`ServerSyncCoordinator` 1118 行（DS C.1 / D.1-D.19 / B.1-B.16）。
- 目标：每张表的读写写成「对一条连接的函数」（`enum NoteTable { static func upsert(_ db:, _ n:) }`），`LibraryStore` 只做薄转发，快照库写入（`ServerSyncIO`、`ServerExport`、`MirrorBuilder`、服务器 `HostedWorkspace+Web`）复用同一份；声明式 schema（`LibrarySchema.createStatements` + `addedColumns`）+ 与安卓 `Schema.kt` 自动比对（DS F.4，跨端：安卓文件只读不改）；`SQLiteDB` 扩展（`placeholders` / `columns(of:)` / `hasTable` / `queryIn(chunked:)` / `metaValue`）；`Row` 按列名取值；`SyncClient.fetchPulled` 一份、`catchUp` 拆成「拉」与「应用」；`writeSyncBase` 一份；表关系与说法挂在 `TableSpec` 上；「快照库 + 拷资产」一个工具；`ServerSyncCoordinator` 按 DS C.1 拆，「什么时候推」抽成纯值类型；`Mirror*` 改中性名见决策 18。
- 验证：`UniStoreTests`：迁入的 17 个 spike；建表比对；「v1 一路补列」与「新建库」列集合相同；`ServerSyncCoordinator` 推送时机纯值类型（DS F.5）；`LANServer` 路由纯函数（DS F.6）；服务器测试 + Linux 交叉编译 + `spike/server-client-test.sh`。

### T11 Markdown 文本扫描只有一份规则

- 问题：围栏代码块至少 6 套规则（`MarkdownLink`、`FencedBlockScan`、`NoteMarkdown` 两处、`ScheduleText`、`MCPMarkdownText`）；`[[…]]` 扫描 7 处（`ScheduleText` 连代码块都不跳过）；`#page=` 解析两份；「点开头 / trash 不扫」5 份；MCP `read_markdown` 的大纲与 Inspector 目录可能给出不同结果；标题倍率常量两份（AL B8-B11，AM B.4 / B.5）。
- 目标：`MarkdownFences.blocks(in:)`（以 `MarkdownLink.fenceInfo` 为准）与 `MarkdownLink.wikiMatches(in:)` 两个纯函数，其余都在上面过滤；只留 `NoteIndex.pdfAnchor`；`MarkdownImport.isHiddenName`；大纲合并。**`SearchText` 的切块是跨端契约，不动**。红线⑨：只换实现，不改任何正文。
- 验证：先写测试把 6 套规则的差异钉住（AM F.3、AL F2「MCP 大纲与 `MarkdownOutline` 一致」），合并后同一批用例全过；`markdown-link-test` 迁入版。

### T12 OCR 与页面文字的规则只有一份

- 问题：按水印过滤 OCR 行 5 处；整本 OCR 缓存读库 3 处；OCR 行分组复制粘贴；取消标记两份；「这一页算有文字」的 8 字门槛 3 处（AL B1-B3 / B22，MS B7 / B21）；`read_pages` 与建索引对 OCR / PDF 文字的选择规则不同（P0-24）。
- 目标：`OCRWatermark.visible(runs:profile:)`、`OCRPagePayload.decodeAll`、`OCRLines.group`、`CancelFlag`、一个门槛常量、一个 `PageTextChooser` 纯函数供 `read_pages` 与索引共用。
- 验证：`UniCoreTests`：MS F7、`ocr-*` 迁入版；P0-24 那条「同一页两边取到的文字相同」。

### T13 习题：模型与界面

- 问题：`Exercise.swift` 1619 行；`ExerciseScope` 九个平铺 case 是两维乘积，每个属性九路 `switch`；校验 `Result` 阶梯、原题框校验 3 处规则不一；题号 / 题型名 / 页码范围显示写了五六遍；`ExerciseDeck.changed` 全局广播 + 可变 `origin` 开关、一次操作连发几次、按钮动作后手动刷新六处；清记录要调用方记得 `forgetAnswers`；练习页 1102 行、`layout` 162 行；静态正文高度靠「先按旧宽量、回调后再排」收敛（AL C1 / D3 / D4 / B19，WF 二·B.4-B.7 / D.1-D.3 / D.6 / C.1）。
- 目标：按 AL C1 拆 7 个文件；`ExerciseScope` 改成 `{集合} × {位置}` 两维结构，**`key` 字符串格式不变**（安卓 `ExScope`、`PROTOCOL.md §4.9` 的契约）；校验改 `throws`、`ExerciseRegion.validate` 一处；`Exercise+Display`；每个 deck 自己一个发布者、改动方法显式带来源、一次操作只发一次、标签视图不分来源一律重画；deck 自己订阅习题变化、`shared` 只取不刷、`reload` 时对账去掉已清的作答；练习页按 WF 二·C.1 拆；只读正文视图加 `height(forWidth:)`，并把 `AgentMarkdownView` 改名 `StaticMarkdownView` 挪到 `Sources/Markdown/`（WF 一·E6）。
- 验证：`UniCoreTests`：`ExerciseDeck`（WF 二·F.1 列的断言，安卓同款已有）、`ExerciseCopy.text`（F.2）、练习页文字（F.3）、原题框换算与拖动几何（F.4 / F.5）、平板习题线格式（AS F16，跨端契约，建议出向量）；`exercise-test` 迁入版。

### T14 界面公共件

- 问题：弹窗小工具四套（出错提示、有窗口就 sheet 否则 `runModal` 约 20 处、带输入框的 `NSAlert` 9 处）；`SheetKit` 与 `StackPanelController` 重复，`inner` 抄 13 份；表格单元格 / 滚动视图 / 「完成」按钮各抄多份；`AgentContextsSheet` 与 `AgentMemoriesSheet` 同构；工具栏 item 工厂三份、弹出框开关三份、同一命令工具栏与菜单各一个动作；三张浮窗卡片外壳各写一遍；自动保存两份；紧凑 Markdown 编辑框装配两份；`ClosureButton` / `FlippedView`（三份）/ `ButtonActions` 关联对象散落（WC B1 / B4 / B10-B13 / B15，WF 三·B1-B7 / 二·B.1 / B.2 / B.8，RD B12 / B13 / B16）。
- 目标：`Alerts`（出错 / 确认 / 输入一行，参数带 `NSWindow?`，统一 sheet）；`SheetKit` 并入基类、单独成文件；`ToolbarItems` 工厂 + `PopoverToggle`，每个命令一个 `@objc` 动作，工具栏与菜单都指向它；`FloatingCardView` 自带显隐 / 标题条 / 外壳样式 + `FloatingCardHost` 协议 + P0-15 的 `FloatingCardGeometry`；`AutosaveScheduler`；`MarkdownNoteEditor.makeCompact`；「列表 + 编辑一条」基类；公共小部件进 `Sources/Window/Common/`；`MarkdownDocView` 的 `ObservableObject` 正文盒子改普通属性（WF 一·D3）。
- 验证：hosted 测试目标里的离屏用例（`search-results-card-test` 迁入版扩到三张卡片）；用户目检（红线③④）。

### T15 页图出图与阅读区的小重复（**动手前先与用户确认方案，红线⑧**）

- 问题：出图调度三份、三种像素宽策略（阅读区 4 档、参考窗按 `snapPageWidth`、草稿纸 5 档），缓存互相命中不了；夜间纸色 / 空隙色三份；「页宽可用宽」两份；参考窗夜间切换先清空页图（RD B5-B7 / D13）；缓存键是拼起来的字符串，靠字母反推（AL D5）；帧驱动三套（RD B18）；收笔交接两个订阅各自兜对方（RD D6）；程序化滚动后 0.3 秒不上报（RD D5，红线⑦相关）。
- 目标：一个「页图槽位」类型（宽度策略 + 请求 + 迟到守门 + 汇报持有量）三处共用；`RenderKey` 结构体；`ReaderPalette`、`FitWidth.available` 纯函数；草稿纸一个帧驱动；收笔交接合成一个处理函数；滚动上报只认用户发起的滚动（改前先用 `ProgressLog` 量 0.3 秒窗口里还来哪些通知）。
- 验证：自测 `tiles` / `inkFullPage` / `scrollInk` / `wheelZoom`；`UniCoreTests`：贴片复用（RD F3）、实化范围（F4）、出图优先级（F5）、窄内容居中（F9）、页宽可用宽（F10）。

### T16 Anim（跨端「逐行照抄」，见决策 16）

- 本轮可做（不改输出、向量照过）：AM A 的死代码；套件里 7 份 `step` 收成一个（AM B.1）；整数列表解析收成 `Args.intList`（报错例子当参数传，文字不变，AM B.2）；`AnimImageCache` / `GrapherImageCache` 合成泛型缓存（AM B.3）；`AnimState.swift` 改名 `AnimEngine.swift`（AM B-2）。
- 等安卓那轮一起做：套件注册表（AM D.3）、`runScene` / `parseElement` / `headerKit` 等超长函数拆分、按主题改文件名、报错文字补全（AM E.13，要重生成向量）、布局结构跨端向量（AM F.5）。
- 验证：`anim-test` 迁入版 + 用 `anim-vectors.swift` 重生成后与仓库里的 `spike/anim-vectors.txt` 逐字节相同。

### T17 发布与自测脚本

- 问题：`package.sh` 与 `release.sh` 整段重复且已走样：`package.sh` 的 archive 没有 `-derivedDataPath`（违反 `AGENTS.md` 产物表）、没有 `-disableAutomaticPackageResolution`、不检查公证结果（AM B.11 / G.4 / G.5）；`package.sh` 文件头教人建的公证配置名与实际默认值不同（AM E.11）；`release.sh` 文件头还写「重建采集页」（AM E.10）。
- 目标：`scripts/lib/macos-build.sh`（读 / 改版本号、archive + 导出、公证只认 `status: Accepted`、装订打包），两个脚本都 `source` 它；或 `package.sh` 改成 `release.sh --local`；appcast 标记串当参数传给 Python。
- 验证：`shellcheck`；用户跑一次 `package.sh`，确认产物在 `build/` 下、DerivedData 无新目录。

### T18 拆超大文件（最后做）

超过 1500 行：`LibraryStore`（2422，按 T10）、`SidebarViewController`（2356，按 WC C1）、`ReaderWindowController`（1893，按 WC C2）、`AgentChatNSView`（1817，按 WF 一·C）、`InspectorViewController`（1773，按 WC C3，每个分页一个子控制器）、`AppModel`（1752，按 AS C）、`ScratchPadNSView`（1726，按 RD C）、`Exercise`（1619，按 AL C1）、`DocTabModel`（1613，按 AS C）。800~1500 行：`SelfTest`、`ServerSyncCoordinator`、`WorkspaceManager`、`ExercisePracticeView`、`MCPFacade`、`WireCodec`（按 `PROTOCOL.md §4` 小节拆）、`DocSession`（OCR 成独立的 `OCRSession`）、`AnimLayout+Structures`、`AnimText`、`AgentChat`、`MCPTools+Exercises`、`WorkspaceManager+Markdown`、`AIPanelModel`（看决策 1）、`QuickOpenController`、`ReaderView`、`ReaderPaneController`、`UniReaderApp`（文件名里的类型早已不存在）。超过 80 行的函数约 60 个，各报告的 C 节已给出拆法；原则是「随所在主题拆」，T18 只处理主题之后仍超线的。验证：拆完不改行为，`check.sh` + 自测全过；xcodegen 重新生成。

---

# 5. 第 4 阶段：文档

## 5.1 `docs/REQUIREMENTS.md`

- **不重排已有章节**，末尾新加 `## 9. 需求清单与验证`。编号 `R-<模块>-<两位序号>`，只增不复用，作废的标「作废」不删行。模块代码：`LIB`、`NOTE`、`INK`、`PAD`、`SCR`、`BRD`、`WIN`、`READ`、`MD`、`EX`、`SCH`、`WEB`、`TOC`、`SRCH`、`MCP`、`AGT`、`SYNC`、`MIR`、`BAK`、`OCR`、`SCAN`、`SET`、`DIAG`（DOC §6.1）。
- 表的列：`ID | 需求（一句话、能判定对错） | 出处（§ 或方案文档 §N） | 验证（S: spike / U: 单元测试类 / T: 自测键 / X: 服务器测试 / A: 安卓测试 / L: lint 规则 / M: 手工清单编号） | 方式（自动 / 手工 / 无） | 状态`。手工的必须写成步骤，不许只写「待用户实测」。
- 现在**没有任何验证**的 20 条（DOC §1.3）全部进表标「无」：最近列表、探测有效路径、哈希变了提示重关联、不改 PDF 原文、三种展开方式、翻页双向同步、悬停指示、Mac 快捷键默认值 / 可改 / 固定项、多窗口共享一套服务、平板跟随最后激活窗口、长按切笔、图片笔记入口、`.unrd` 包与「打开 / 新建」分离、外置卷相对路径、阅读进度、同一路径同一实例、关窗放掉文件引用、统一路由、窗口恢复、Dock 最近工作区。其中低成本可自动化的先补：快捷键默认表、`is_relative` 路径、「不改 PDF」（导入 → 写各种笔记 → 比 PDF 哈希）、同一路径同一实例（`WorkspaceRegistry` 的取用 / 放手）、阅读进度（自测用例）。
- 代码里有、文档里没有的功能补进表（DOC §1.5）：⌘P、新标签、笔记 / 画板 / 网页导入各菜单、回收站、工作区备份、搜索结果浮窗、在侧栏中显示、参考窗、返回 / 前进、跳转历史、跳页、标签栏、书写锁定、夜间模式、笔记纸色、画板模式、扫描页对齐 / 增强、Agent 面板、**导出排查日志（任何文档都没写）**、检查更新；设置 7 页里的「启动时自动开启平板服务」「命中切换时闪烁提示」「诊断」页（任何文档都没写）。范围是否把 MCP / Agent / 搜索 / 服务器也收进来见决策 19。
- 与代码矛盾、原地改写的句子（DOC §1.4）：`:10` SwiftUI「两处」→ 一处；§1.2 编辑器 / 气泡 / 「阅读区纯 SwiftUI 唯一例外」；§1.2 与 `:120` 气泡比例「三端」；§1.3 整节采集网页；`:152` `PDFView` 跟随；§1.5 ⌘⇧A；§1.7 长按 2s 对代码 1s（决策 11）；`:291` `BookmarkRibbon`；`:339` 合并规则「四份」；`:377` ⌥ 拖；`:397` 不做 MCP；§6「S5 ⬜」；§8 `linkVariant` 两句打架；§8「SwiftData 不迁移」；§8.1 `RootView` / `ContentView` 整段。旧说法挪进 `docs/records/REQUIREMENTS.md`，主文件只写现状（不再在旧句后面追加「核对更正」，RD E11）。
- 新文件 `docs/MANUAL-CHECKS.md`：`M-001` 起，每条「前提 / 步骤 / 期望 / 对应 R-」；把 `TODO.md` 里 13 行「待实测」和各方案文档的实测清单逐步登记进来（被按条目号引用的活清单如 `ANDROID-STANDALONE-PLAN.md §11.1` 原地保留，只登记一条指过去）。

## 5.2 `docs/agents/PITFALLS.md`

- 「旧引擎（swift-markdown-engine）」整节 24 条（`:27-201`，占全文约 40%）挪到 `docs/records/PITFALLS.md`，主文件留一行指路；其中 `:143`「RaTeX」是当天的中间状态，查法也已不在。
- 删或改写：`:280` 浮动标签栏（整条作废）；`:369` Tahoe 工具栏胶囊（讲的是 SwiftUI，现为 `NSToolbar`）及 `AGENTS.md:112` 的速记；`:373` 玻璃工具栏前半；`:316` / `:324-328` Agent 面板「按段显示」；`:347-348` `agent-flat-row-test` 那句；`:205` `isTerminating`（与 `ReaderWindowController.swift:782-787` 结论相反，WC E19）。
- 引用已删 spike 的 16 处改成「见 git 历史某提交」；`build-mdcore.sh` 那条在 5 处重复，只留 `BUILD-DETAILS.md` 一处 + `AGENTS.md` 速记；`AGENTS.md`「别手动 `tile()`」补上例外；侧栏「别用 `.gap`」写明适用范围（图层面板见 P0-29）。
- 能改成自动检查的条目进 `lint-rules.sh`（DOC §2.4），条目末尾注明规则名；每条加前缀 `P-<模块>-<序号>`（只加前缀不动正文）。
- 新规矩写进对应位置：T3 的通知规矩（替换 `:406-408`「高频状态别挂 `@Published`」）、P0-1 的连接与事务模型（替换 `SQLite.swift` 头注释的口径）。

## 5.3 `docs/TODO.md`

- 已做完、挪进 `docs/history/2026-12.md` 的 11 条（DOC §3.1：`:12-21` 引擎切换记录、`:22-25` 侧栏定位①、`:26-27`、`:28-30`、`:31-32`、`:36-37`、`:43-51`、`:226-228`）；`docs/HISTORY.md` 索引写 5 条、实有 8 条，12-02 ~ 12-05 做完的几件补记。
- 写法过期的 7 处改写（`:38`、`:50`、`:51`、`:88-90`、`:213`、`:260` 指向不存在的 `INK-CORE-UNIFY-PLAN.md`、`:282-299` 性能欠账，CN 五.1）。
- 13 行「待实测」移进 `MANUAL-CHECKS.md`（`:10` 自己规定了不挂验收类条目）。
- 与 CN 重复的 5 组合并到一处；`:69` 快照种子挪进第 2 阶段（已列）；`:35`「默认图层要 Mac / 安卓 / 服务器一起发」**仍是待办**（服务器最新 `server-v0.8.0` 早于 v29）；安卓 `WorkspaceCreateTest` 自 v18 起已知失败，在第 0b 条注明。
- `CLEANUP-NOTES.md` 完成后的条目划掉写提交号；本方案定稿后，CN 只留一行指向它。

## 5.4 `docs/agents/STRUCTURE.md`

- 补条目：`Sources/Store/`（`LibraryStore` / `SQLite` / `LibraryModels` / 建表迁移 / `ImageAssets` / `InkPointsBlob` / `InkPayloadFast` / `WebAssets` / `StatsStore`）、离线镜像子系统（`Mirror*` 6 个 + `WorkspaceManager+Mirror` + `MirrorSheetControllers`）、`Sources/Server/`（`WireCodec`、`LANServer`、`Pairing`、`PageRenderer`）、`AppDelegate`、`WorkspaceRegistry`（「同一路径同一实例」的落点）、`SidebarViewController`、自测与 `Probe`、`ScratchPadNSView`、`Shortcuts`、各笔记模型、`SnapshotDiff` / `PersistedList`、诊断（`OpenTrace` / `ProgressLog` / `DiagnosticLogExport`）、参考窗、网页 AI（看决策 1）、`NewBoardSheet` 与 `Sheets/` 完整清单、`Window/` 目录总述补 `Exercise/` `Markdown/` `Web/` `Image/`（DOC §4.2，WF 三·E1 / 二·E.13，DS E.5，AS E5）。
- 改错：`:5` Dock 打开的路径（现为 `application(_:open:)` → `deliverWorkspace`）；`:21` 服务器同步「开着时不往文档里写」（S4 已做）；`:33` 设置窗「六页」与「SwiftUI 两处」；`:47` `AnimEngine` 所在文件与套件模块链；`:72` 标签种类（T1 后写「标签内容 = `TabContent`」）；习题条 `ExerciseFilter`「只剩这一个开关」；`:122` 空目录那半句；所有「（N 项）」删掉。
- 新加一节「包与模块」（§2.2 的四个模块、谁依赖谁、`public` 规矩），和一节「按目录的文件清单」（文件 → 一句话 → 方案文档 → 测试），由 `check-docs.sh` 核对每个 `Sources/**/*.swift` 都在表里（DOC §4.3）。

## 5.5 代码注释走样

- 指向已删 SwiftUI 类型的注释：`ContentView` 约 40 处（AS E1）、`PageStreamView` / `ReaderSurface` / `SidebarView` / `AIInlineLayer` / `RootView` / `NSHostingController` 等（AS E2 / E3，AL E1，RD E1 / E2 / E5 约 45 处文件头「逐条移植」，WC E1-E18，WF 一·E1-E12 / 二·E.1-E.7 / 三·E9-E14，MS E8-E12，AM E.5 / E.6，DS E.13）。做法：现状描述改写成一句，历史只留一句来历。
- **最该先修的是理由丢了的**：RD E4 那 5 处「见 SwiftUI 版注释」（`ReaderView.swift:547,818`、`ReaderView+Zoom.swift:147`、`ReaderLayers.swift:249`、`InkRenderCG.swift:17`）——把理由写回本地，或指向 `docs/` 段落。
- 仍把已删的 `web/` 采集页当对端的（AL E2，DS E.13 / A.9）；描述旧 Markdown 引擎接口的（AL E3，`MARKDOWN-NOTES-PLAN.md:37,79-80,158,182,191,205`）；事实已过时的（AL E4 `MemoryDiag` ×2，MS E1 `.delete` 级只有一个，DS E.1-E.3 / E.6 / E.15 / E.16）；挂错对象的（AL E5，AS E4）。
- `check-docs.sh` 加一条：注释里出现「已不存在的类型名」清单（`ContentView`、`ReaderSurface`、`PageStreamView`、`RootView`…）就报，历史句子走白名单。

## 5.6 交叉引用与方案文档的现状摘要

- 坏引用（DOC §5）：`BUILD-DETAILS.md「RaTeX」`（`TODO.md:90`、`PITFALLS.md:143`）；`AgentChatNSView.swift:820` 的 `AGENTS.md「约束激活顺序」`（已拆到 PITFALLS）；`PageGeometry.swift:11` 的 `TODO.md「已知待办」`；16 处引用已删 spike；`INK-CORE-UNIFY-PLAN.md` 不存在；`SearchText.swift:4` 写 `search-text-test`（实为 `search-test`）；`SemanticSearchSettings.swift:3-4` 与 `SEARCH-PLAN.md:117`（spike 并不编它）；`WireCodec.swift:3,113` 指向不存在的 `Sources/Resources/wire.js`（实为 `spike/wire.js`）。
- 现状摘要 / 正文与代码不符（编号不动，只改内容）：`APPKIT-REWRITE-PLAN.md:13,18,20,191,211,222,268`；`ACP-AGENT-PLAN.md:13,16,22`；`WEB-DOC-PLAN.md:71,83,184`；`KNOWLEDGE-LINKS-PLAN.md:77,120,143`；`EXERCISE-PLAN.md:286-287,741,§12.1`；`BACKUP-PLAN.md:17,173-179,238-244`；`OFFLINE-MIRROR-PLAN.md:335,474,549`（以谁为准见决策 20）；`SCHEDULE-PLAN.md:17,120,§3,151`；`SEARCH-PLAN.md:41,§6`；`MCP-PLAN.md:20,§5.1,419,487,653`；`PROTOCOL.md:239,986,992`；`SERVER-MODE-PLAN.md:43` 与现状摘要；`server/AGENTS.md:11`（实为 70 个测试）与 `:120-123`（模块规矩变了）；`ANIM-BLOCK-PLAN.md` 现状摘要与 §7；`GRAPHER-BLOCK-PLAN.md:11,26,58`；`INK-PAGING-PLAN.md:21,73,86,122,196`；`NATIVE-TABS-PLAN.md:13,166`；`SELFTEST.md` 访问口清单（AM E.9）。
- `AGENTS.md`：验证一节（`:19`「`swift spike/<name>.swift`」对多数 spike 不成立）改成 `scripts/check.sh`；`server/` 一段改成「依赖 `Packages/UniReaderKit`」；补包与模块、通知规矩；速记 `:111-112` 跟着 PITFALLS 改。
- `scripts/check-docs.sh`：①每个 `R-` 的验证引用真实存在（spike 文件、自测键、测试类）；②MANIFEST 里每个保留项至少被一个 `R-` / `P-` 引用；③「文件名 §N」「文件名「节名」」引用都能解析（现有 1541 处 § 引用无坏的，节名引用有 3 处坏）；④STRUCTURE 文件清单齐全；⑤上面那条已不存在类型名的检查。

---

# 6. 需要用户拍板的事

> **2026-12-05 用户已定**：1 删；6 去掉；7 **接上**（frontmatter `aliases:` 进解析索引，配测试）；8 管（侧栏 / 弹窗 / 浮窗统一 `labelColor`）；
> 9 去掉自绘投影、改用系统面板外观；10 高亮进撤销栈；11 文档改成 1 秒（跟代码）。
> 其余（2、3、4、5、12、13、14、15、16、17、18、19、20）按下面的建议执行。

1. **网页 AI 模块**：整块删 / 继续保留。建议：删（git 能找回）；「内置形态」与 `PageSnip` 挪位置无论如何都做。
2. **AppKit 视图 / 图层测试放哪**：Xcode hosted 测试目标 `UniReaderTests`（`-derivedDataPath build/dev`，`check.sh` 调用） / 继续留脚本。建议：hosted 目标。
3. **包的位置**：`Packages/UniReaderKit` 并 `git mv` 文件 / 仓库根放 `Package.swift`、目标指向原 `Sources/` 目录（xcodegen 要排除这些目录）。建议：前者，边界清楚、`Sources/` 只剩 App。
4. **存储层对外接口**：给 Store / Sync 层协作者一个名字诚实的 `connection`，配合「每张表 = 对连接的函数」 / 真守「连接不出 `LibraryStore`」、删掉 `withMirrorDB`。建议：前者（服务器十几处本来就按连接工作）。
5. **SQLite 并发模型（P0-1）**：后台维护用第二条连接 + 短批次 / 所有事务持锁到提交（主线程可能冻几秒，原注释已否过）/ 每个工作区一个串行执行者。建议：第二条连接 + 短批次。
6. **最低升级版本**：去掉「打开集」与 v1 标签 / `exs:` / 老最近列表的兼容 / 继续保留。建议：去掉，在发布说明里写明需从 v0.3.x 某版之后升级。
7. **frontmatter 别名**：接进解析索引 / 删函数与测试。建议：问清是否需要 Obsidian 的 `aliases:`；不需要就删。
8. **红线④的范围**：macOS 26 的 sheet、侧栏算不算材质底；「灰显 = 不可用」用次要色是否允许。建议：都按材质底处理，统一 `labelColor`，不可用用控件自己的 `isEnabled`。
9. **自己加的投影**（浮窗卡片、笔架、环形菜单、题目卡片）：保留 / 去掉 / 改用系统面板外观。建议：改用系统外观，做不到就去掉 `NSShadow`。
10. **高亮进不进撤销栈**（RD G9）：现在批注能 ⌘Z、高亮不能。建议：进。
11. **长按切笔时长**：需求写累计 2 秒，代码 1 秒。建议：文档改成跟代码。
12. **给将来留的口子与只给 spike 用的函数**（Inspector 加宽窗口、`panelInset`、图片标签刷新、AL A13 与 DS A.6-A.8 的函数）：删 / 留并写明理由。建议：都删。
13. **诊断代码去留与 `OpenTrace`**：建议只留自测读的计数（改 `ProbeKey`）+ 一个分通道的 `DiagLog`；侧栏行错位兜底删掉（T5 修根因）；`OpenTrace` 去掉完成判定、只留分段计时。
14. **`open_schedule` 的级别**：`.write` → `.navigate`（`SCHEDULE-PLAN.md:151` 写的是 `.write`，是否当初有意）。建议：`.navigate`。
15. **每次推送都跑 CI**（Linux 上跑 `UniStore` / `UniSync` / 服务器测试）。建议：加。
16. **Anim 的结构性重构**：本轮只做不改输出的部分 / 本轮就做、安卓下一轮跟上（两端暂时不再逐行对应）。建议：前者。
17. **局域网取图接口要不要令牌**（DS G.9，服务器那边全要令牌）：要的话安卓客户端得跟着改。建议：要，排进安卓那一轮，本轮只记。
18. **`Mirror*` 改中性名**（它已是服务器同步的核心，DS D.18）：涉及安卓同名文件和大量文档。建议：本轮不改，只在 STRUCTURE 里写清。
19. **`REQUIREMENTS.md` 的范围**：§9 总表把 MCP / Agent / 搜索 / 服务器也收进来（每行指向方案文档） / 继续只收早期需求。建议：全收。
20. **离线镜像文档与代码不一致**（位置能不能选、建完进不进最近列表，`OFFLINE-MIRROR-PLAN.md:335,474,549`）以及「从服务器打开」关面板后下载是否继续（P0-40）。建议：都以代码 / 取消为准。

---

# 7. 报告之间的分歧与动手前要实跑确认的

1. **编辑菜单动作落在哪**：WC D1 主张 `ReaderWindowController` 实现标准动作再转给窗格；RD D1 主张阅读区 / 草稿纸自己成为第一响应者。现在阅读区点击时 `makeFirstResponder(nil)`、草稿纸恰好相反。建议：视图自己实现（离状态最近），窗口控制器只做「焦点不在任何视图上时」的兜底；按项目经验先写独立演示程序，实测 `NSTextView`、Markdown 编辑区、`WKWebView` 在链上先接住。
2. **能直接搬进服务器测试的 spike 数**：DS 说 17 个（只编 Store / Sync），DOC 说约 30 个（含经符号链接加进去的纯 App 文件）。口径不同；两者的落点建议（`@testable import UniServerCore` / 继续加符号链接）都被用户「独立模块」的决定取代。
3. **测试数字**：服务器测试文档写 59、实为 70；`exercise-note-test` 一处写 24、一处写 26；`LibraryStoreSpikeTests` 写 32 / 38、静态 54 处。一律删掉数字，以 `check.sh` 输出为准。
4. **镜像后台调用的把握**：WC G5 标「中」、AS G2 标「高」。复核结论：隔离违规与 N 份并发是确定的，是否真的写坏数据需实跑。
5. **笔记链接不响应（P0-10）**：AM 标「需实测」；复核读代码已确认没有解析 `pdf:` 的地方。仍建议修之前花一分钟手工确认。
6. **`import SwiftUI` 白名单**：DOC 把 `AuxWindows.swift` 列进白名单，但红线②写的是只在 `Sources/Settings/`。`AuxWindows.swift:62` 用 `NSHostingController` 承载设置页。建议把 `SettingsWindowController` 挪进 `Sources/Settings/`（T9），白名单只剩一个目录。
7. **`relayouting` 的规矩与代码**：PITFALLS 写「别自己开关 `relayouting`」，`ReaderView.swift:435-436` 首次落位仍手动开关。需要看一眼是有意还是漏改（`d987960` 改过 `relayout` 收尾，可能已影响这里）。
8. **要实跑才能定的**：P0-8（卡片能否小于 `2e`）、P0-16（会不会崩）、P0-25（旋转页，需带 `/Rotate 90` 的 PDF）、P0-29 图层面板 `.gap`、P0-34（服务器补下载图片后缺图）、P0-35（先写测试）、AL D2 别名表能否删（先写测试）、WF 一·A7 U+2028、WF 一·D6 拖分栏是否发 `viewWillStartLiveResize`、WF 一·D7 用户滚动通知是否覆盖滚轮、RD D5 0.3 秒窗口里还来哪些通知、RD D10 浮层 z 序、WF 二·D.8 `tabWillShow` 时视图是否已在窗口里。
9. **行号漂移**：报告基于 `6275f2c`，之后的提交（见进度总表）挪过文件、改过行；`d987960` 改了 `ReaderLayers.swift`、`ReaderView*.swift`、`SelfTest.swift`（+20 行），引用这些文件的行号动手前重新 `grep` 一次。
10. **网页 AI 去留的说法不一**：STRUCTURE / TODO 写「代码原样留着」（用户当时定的），多份报告建议删。按决策 1 执行，未定之前不动入口代码，只删「内置形态」这一确定走不到的分支。
