# 代码审查：Anim / Markdown / Settings / Support / Services / SelfTest / Resources / 空目录 / project.yml / scripts

只读审查，2026-12-05，分支 `perf/round1`（`6275f2c`）。行号以这个提交为准。
注意：审查期间工作区又有未提交的改动（`SelfTest.swift` 在 `caseInkFullPage` 里加了 20 行「改窗口宽度」检查，现 1147 行；`ReaderLayers.swift` 等也改了），`SelfTest.swift` 第 660 行以后、`ReaderLayers.swift` 的行号在工作区里会往后错开。
`docs/CLEANUP-NOTES.md` 里已经记了的条目只引用编号、不重复展开（四.1 没有测试 target、四.3 自测用例一个文件、六.1 / 六.2 收笔交接诊断与偶发失败）。

跨端约定提醒：`Sources/Anim/` 的解析 / 套件 / 执行与安卓 `android/app/src/main/java/com/xvan/unireader/shared/anim/*.kt` 是「逐行照抄」，行为由 `spike/anim-vectors.txt`（224 组）守着。下面凡是动到 Anim 结构的建议，都要么两端一起改，要么接受两端结构不再逐行对应、只靠向量守行为；改了报错文字要重生成向量并让安卓 `AnimVectorsTest` 通过（`ANIM-BLOCK-PLAN.md §11`）。

---

## A. 没用的代码 / 文件（附证据）

证据统一用：`grep -rn '<名字>' Sources spike` 只命中定义那一行；另查过 `project.yml`、`scripts/`、`docs/`、引擎包源码 `build/mdcore/src/apple/Sources`。

1. **`AnimBlockView.setSource(_:)`** — `Sources/Anim/AnimBlockView.swift:61-73`。全工程无调用。引擎换成自定义块后「源码一改引擎就换一个新块（新视图）」（`Sources/Markdown/FencedBlocks.swift:10`），引擎协议 `MDCustomBlockProvider` 也不调它（`build/mdcore/src/apple/Sources/MarkdownEngineNative/MDCustomBlocks.swift:22-29`）。安卓的同名函数有人用（`MdRender.kt:54`），与 Mac 无关。→ 删。
2. **`AnimBlockView.deactivate()`** — `Sources/Anim/AnimBlockView.swift:75-79`。同上，无调用；离开窗口时停播放已由 `viewDidMoveToWindow`（:88-91）做。→ 删。
3. **`AnimBlockMetrics.minWidth` / `maxWidth` / `clampedWidth(_:)`** — `Sources/Anim/AnimPainter.swift:314-315, 334`。只在定义处出现，安卓没有对应。→ 删。
4. **`AnimTarget.isRange`** — `Sources/Anim/AnimText.swift:36`。无调用，安卓 `AnimText.kt` 也没有。→ 删。
5. **`AnimImageCache.picture(… blank:)` 参数和整条分支** — `Sources/Markdown/AnimBlocks.swift:20`（`Key.blank`）、`:28`（参数）、`:37-39`（分支）。唯一调用 `FencedBlocks.swift:69` 不传 `blank`。这是旧接法「整篇笔记里静态图只占位不画」的遗留，新引擎在编辑区根本不要静态图。→ 删参数、删 `Key.blank`、删分支。
6. **`FencedBlockScan.blocks(in:languages:)` 的 `languages` 参数、`Block.language`、`Block.content`** — `Sources/Markdown/FencedBlocks.swift:80, 84, 89-90, 101-102`。唯一调用 `Sources/Window/AI/AgentMarkdownView.swift:325` 只用 `.range` 和 `.text`。这个类型原来给 grapher / anim 覆盖层找块用，现在只剩 Agent 回复右键「复制代码」一个用户。→ 去掉没用的字段；放到哪见 B.4。
7. **空目录 `Sources/Models/`、`Sources/Views/`** — git 不记录空目录（`git ls-files Sources/Models Sources/Views` 为空），只是本机检出里留着；最后一批文件分别在 `01e3a3bd`、`cc55dbd8` 删掉。`docs/agents/STRUCTURE.md:122` 还专门写了「目前是空目录」。→ `rmdir` 两个目录，删掉 STRUCTURE 那半句。
8. **`Sources/Resources/ai-adapters.js` + `scripts/ai-mem.sh`（+ `spike/ai-adapter-test.html`）—— 停用功能的配套，不是零引用**：`ai-adapters.js` 仍由 `AIPanelModel.adapterSource()` 读（`Sources/AI/AIPanelModel.swift:296-301`，用在 `:417`），但网页 AI 面板 2026-09-19 起整体停用（`AIPanelModel.available = false`，`:262`），`ai-mem.sh` 只量这个面板的 WebKit 进程内存，只有 `docs/AI-PLAN.md:27` 和 `docs/records/AI-PLAN.md` 提到。→ 需用户定：网页 AI 面板整套删掉（`Sources/AI/AIPanel*` + 这三个文件 + 设置页 `SettingsView.swift:224-227` 那段），还是继续留着。留着的话至少在 `ai-mem.sh` 文件头写明「对应已停用的网页 AI 面板」。
9. 顺带确认**没问题的**：`scripts/exportOptions.plist` 被 `package.sh:29`、`release.sh:55` 用；`scripts/build-mdcore.sh`、`selftest.sh`、`package.sh`、`release.sh` 都在 `AGENTS.md` 里有说明。
10. 结构上的小事（不是死代码）：`Sources/Services/` 只有一个 `FileHasher.swift`，STRUCTURE.md:122 也是把它列在 Support 那一条里。→ 挪进 `Sources/Support/`，删掉 `Services/` 目录。

## B. 重复代码

### B-1 该收成一处的

1. **套件里「写一个 step」的小函数抄了 7 份**：`AnimKits.swift:177-179`（`step`）、`AnimKits2.swift:56-58`（`s`）、`AnimKits3.swift:56-58`（`s3`）、`AnimKits4.swift:21-23`（`s4`）、`AnimKits5.swift:23-25`（`s5`）、`AnimKits6.swift:204-205`、`AnimKits7.swift:188`（两处内联在 `emit` 里）。逐字相同。→ 把 `AnimKits.step` 改成非 private，其余删掉。输出不变，向量照过。
2. **套件参数「逗号分隔的整数列表」解析 5 份**：`AnimKits.swift:63-71`（`Args.ints`，返回 Set）、`AnimKits2.swift:28-39`（`intList`）、`AnimKits5.swift:270-282`（`cidrList` 的拆分部分）、`AnimKits6.swift:107-117`、`AnimKits7.swift:39-49`（后两份几乎逐字相同，只差报错里的例子）。→ 收进 `Args.intList(_ key:, range:, example:, required:)`，报错里的例子当参数传（报错文字进了向量，必须保持原样）。另外 `choice` / `num` / `intList` 三个公用函数放在 `AnimKits2.swift:25-54`「公用」里，却被别的套件文件用，应挪到 `AnimKits.swift` 的「参数」一节。
3. **两个静态图缓存骨架一样**：`Sources/Markdown/AnimBlocks.swift:6-50`（`AnimImageCache`）与 `Sources/Markdown/GrapherBlocks.swift:14-50`（`GrapherImageCache`）：同样的 `Picture`、`Key`、锁、「满了整个清空」。→ 一个泛型 `SnapshotCache<Key>`（键 + 出图闭包），两处各传自己的键和出图函数。
4. **「围栏代码块在哪」至少 6 套各自的规则**：
   - `Sources/App/MarkdownLink.swift:174-235`（`protectedRanges` + `fenceInfo`：认 ``` 和 ~~~、长度、info 串，最完整）
   - `Sources/Markdown/FencedBlocks.swift:77-120`（`FencedBlockScan`：只认行首 ```，任何 ``` 行都算关）
   - `Sources/App/NoteMarkdown.swift:73`、`:116`
   - `Sources/App/ScheduleText.swift:147`
   - `Sources/MCP/MCPMarkdownText.swift:119`（只认 ```）
   - `Sources/Search/SearchText.swift:105`（🔴 跨端契约：改切块要安卓一起改，`SEMANTIC-SYNC-PLAN.md`）
   → 一个纯函数 `MarkdownFences.blocks(in:)`（放 `Sources/App/`，只依赖 Foundation，规则以 `MarkdownLink.fenceInfo` 为准），其余调用它；`FencedBlockScan` 并进去。`SearchText` 那处要和安卓同步或暂不动。
5. **标题倍率 / 列表缩进两份常量**：`Sources/Markdown/MarkdownLook.swift:14-16`（`compactHeadingScales` / `compactListIndent`）与 `Sources/App/NoteMarkdown.swift:66-67`（`naturalWidth` 的默认参数，数值逐个相同）。后者的注释还指向不存在的 `MarkdownNoteEditor.applyNoteTypography`（`NoteMarkdown.swift:63`）。→ 常量放 `NoteMarkdown`（只依赖 Foundation，spike 能编），`MarkdownLook` 引用它。
6. **进程内存读法两份**：`Sources/SelfTest/SelfTest.swift:195-204`（`footprintMB`）与 `Sources/App/MemoryDiag.swift:19-28`（`footprintBytes`），同一段 `task_info(TASK_VM_INFO)`。→ 自测改调 `MemoryDiag.footprintBytes() / 1_048_576`。
7. **「把一段文字放进剪贴板」**：`Sources/Settings/SettingsView.swift:145-149`（`copyToPasteboard`）、`Sources/Settings/MCPSettingsView.swift:476-479`（`copy`），全工程同样的三行还有 17 处（`grep -rn 'clearContents()' Sources`）。→ 一个 `NSPasteboard.copyString(_:)` 扩展。
8. **设置项的键名 / 默认值两边各写一份**（同时是 D.1 的补丁问题）：`SettingsView.swift:47-96` 的 `@AppStorage("…")` 字面量与读取方各写一遍，见 D.1 表。
9. **Keychain 「空串就删」判断重复**：`MCPSettingsView.swift:157-161` 自己判断空串再 `delete` / `write`，而 `Keychain.write` 已经「空串 = 删除」（`Sources/Support/Keychain.swift:22-23`）。另外 OCR 的密钥有模型层的 `PaddleOCR.setApiKey`（`Sources/App/PaddleOCR.swift:122-126`），语义搜索的密钥却直接在视图里写 Keychain。→ 加 `SemanticSearchSettings.setAPIKey(_:)`，视图只调它。
10. **自测文件里的重复**（拆文件时一起收，见 C.1）：
    - 「一页写满 150 笔」的笔迹生成逐字两份：`SelfTest.swift:629-637` 与 `:718-728` → `Fixtures.fullPageStrokes(page:layer:)`。
    - 「缩回 1 倍并等缩放停」三份：`:398-401`、`:528-531`、`:979-984`（`caseWheelZoom` 又用了另一种 `commandZoomFit()`，`:814`）→ `zoom(rv, to:)`。
    - 「等内存与已落库快照对上」五处：`:639`、`:663`、`:730`、`:754`、`:924` → `waitPersisted(…)`。
    - 「改一批再量落库」两份：`:418-427` 与 `:919-928`。
    - 收尾「Inspector 回到信息页并收起」两份：`:482-484` 与 `:619-621`。
    - runloop 观察者的 start / stop 两份：`:1016-1028`（`HandoffWatch`）与 `:1075-1097`（`MainBusyMeter`）。
11. **发版脚本**：`scripts/package.sh` 与 `scripts/release.sh` 的「读版本号 / 改版本号 / archive / 导出 / 公证 / 装订 / 打 zip」整段各写一遍（`package.sh:62-153` 对 `release.sh:256-325`），而且已经走样了：package.sh 没有 `-derivedDataPath`、没有 `-disableAutomaticPackageResolution`、不检查公证结果（见 G.4 / G.5）。→ 抽 `scripts/lib/macos-build.sh`（`read_setting`、`bump_version`、`archive_and_export`、`notarize`、`staple_and_zip`），两个脚本都 `source` 它；或者干脆让 package.sh 变成 `release.sh --local`（只打包不提交不推送）。`release.sh` 里 appcast 的标记串也写了两遍（`:58` 与 Python 段 `:444`），改成当参数传给 Python。

### B-2 有意的跨端重复（保留，改时两边同步）

| Mac | 安卓 | 守护 |
|---|---|---|
| `Sources/Anim/AnimText.swift` | `shared/anim/AnimText.kt` | `spike/anim-vectors.txt` |
| `Sources/Anim/AnimKits.swift` ~ `AnimKits7.swift` | `AnimKits.kt` ~ `AnimKits7.kt` | 同上 |
| `Sources/Anim/AnimState.swift` + `AnimStructures.swift` | `AnimEngine.kt` | 同上 |
| `Sources/Anim/AnimBTree.swift` | `AnimBTree.kt` | 同上 |
| `Sources/Anim/AnimLayout.swift` + `AnimLayout+Structures.swift` | `AnimLayout.kt` | **没有跨端比对**（向量刻意不比坐标；安卓 `AnimLayoutTest` 只测安卓自己） |
| `Sources/Anim/AnimPainter.swift` | `AnimPainter.kt` | 无（只能目检） |
| `Sources/Anim/AnimBlockView.swift` | `AnimBlockView.kt` | 无 |
| `Sources/Services/FileHasher.swift:5-17`（`sha256`） | `server/Sources/UniServerCore/ServerBasics.swift:98` | 注释约定「同一口径」；可以像 `Sources/Store/` 那样用符号链接给服务器直接编同一份 |

另：Mac 文件叫 `AnimState.swift`，里面的类型和安卓文件都叫 `AnimEngine`，STRUCTURE.md:47 也写 `AnimEngine`。→ 建议改名 `AnimEngine.swift`，两端名字对得上。

## C. 过长的文件与函数

### C-1 超过 800 行的文件

1. **`Sources/SelfTest/SelfTest.swift`（1127 行）**（CLEANUP-NOTES 四.3 已记，这里给具体结构）：
   ```
   Sources/SelfTest/
     SelfTest.swift           启动参数、跑用例的循环、报告（say / check / metric）、看门狗      ≈ :1-210
     SelfTestCase.swift       协议：key / title / opensNewTab / run(ctx)；用例表（顺序由 opensNewTab 决定，不靠注释「放最后」）
     SelfTestContext.swift    Ctx + setUp + 共用动作（drawStrokes、goto、pan、zoom(to:)、waitPersisted、恢复 Inspector）  ≈ :211-302
     Fixtures.swift           makeTextPDF + fullPageStrokes + 批量笔迹                                      ≈ :1100-1126
     Probes/HandoffWatch.swift、Probes/MainBusyMeter.swift（共用一个 RunLoopObserver 小类）               ≈ :993-1098
     Cases/InkCases.swift     ink、inkHandoff、inkBatch、inkFullPage、scrollInk                             ≈ :306-443, :624-756
     Cases/ReaderCases.swift  tiles、marks、wheelZoom、frame、smoke                                        ≈ :487-595, :758-817, :971-990
     Cases/PanelCases.swift   inspector、thumbs、exercise、search、import                                   ≈ :445-485, :597-622, :819-903
     Cases/TabCases.swift     boardBatch、mdEmbed（会开新标签的）                                          ≈ :905-969
   ```
   新增 / 拆分文件后要 `xcodegen generate`（见 G.6，`selftest.sh` 现在不做这一步）。
2. **`Sources/Anim/AnimLayout+Structures.swift`（1026 行）**：已按 `// MARK` 分好段，直接按结构拆：`AnimLayout+List.swift`（:80-150）、`+Tree.swift`（树 :151-280 + B 树 :281-406）、`+Graph.swift`（:407-655）、`+Grid.swift`（二维表 :656-701 + 竖式 :702-754）、`+Bits.swift`（首部格式图 :755-881 + 分组图 :882-975）、`+Pointer.swift`（:976-）。顶部的 `AnimAnchor` / `structureHeight` 留在原文件。
3. **`Sources/Anim/AnimText.swift`（968 行）**：`AnimScript.swift`（数据类型 :1-202）、`AnimText.swift`（`parse` 主流程 :204-329）、`AnimText+Elements.swift`（`parseElement` :331-525）、`AnimText+Actions.swift`（`parseAction` :529-669）、`AnimText+Lexer.swift`（`tokenize` / `options` / `parseRange` / `parseTree` / `parseGraph` / `parseBitFields` 等 :677-968）。
4. 接近上限的：`AnimKits.swift`（778）、`SettingsView.swift`（750，见 C-2 末尾）。

### C-2 超过 80 行的函数（行号区间 → 拆法）

| 位置 | 行数 | 拆法 |
|---|---|---|
| `AnimState.swift:145-374` `runScene` | 230 | `initialState(scene)`（:147-176）、`applySetup`（:170-175）、每一步 `runStep(_:state:clock:)`；时序图动作（send / deliver / timer…）与结构动作分两个函数 |
| `AnimKits4.swift:228-462` `headerKit` | 235 | 现在到处是 `proto == "ipv4"` 判断和三处 `switch proto`。→ `enum HeaderProto { ipv4, ipv6, tcp, udp }`，带 `displayName`、`fixedBytes`、`lengthNibble`、`versionCheck`、`fields`、`explain(…)`；`headerKit` 只做串联 |
| `AnimKits.swift:185-379` `protocolKit` | 195 | 一个 `ProtocolSim` 结构：`senderTurn()` / `receiverTurn()` / `emitStep()`；停等 / GBN / SR 的差别做成它的参数 |
| `AnimText.swift:331-525` `parseElement` | 195 | 每种元素一个函数，`[String: 解析函数]` 表分派 |
| `AnimBTree.swift:121-311` `applyBTree` | 191 | 每个动作（insert / remove / split / merge / borrow / swap…）一个函数 |
| `AnimStructures.swift:284-464` `applyStructure` | 181 | 按结构分：链表 / 树 / 图 / 二维表 / 竖式 / 首部 / 分组 各一个 `apply…` |
| `SettingsView.swift:420-590` `readingTab` | 171 | 每个 `Section` 一个属性：`notesSection`、`markdownSection`、`noteBackgroundSection`、`searchSection`、`textSelectionSection`、`renderingSection`、`scanEnhanceSection`、`ocrSection` |
| `AnimText.swift:529-669` `parseAction` | 141 | 同 `parseElement`，表分派 |
| `AnimKits.swift:383-513` `sortKit` | 131 | 冒泡 / 选择 / 插入 / 快排各一个函数，共用一个「记一步」的小结构 |
| `AnimLayout+Structures.swift:292-405` `btreeItems` | 114 | 先算位置（`widths` / `place`，现在是嵌套函数）成一个纯函数，再出物件 |
| `AnimKits5.swift:154-266` `ipaddrKit` | 113 | 按讲解阶段拆：解析输入 / 二进制展开 / 掩码与运算 / 结论 |
| `AnimKits2.swift:63-171` `pageKit` | 109 | FIFO / LRU / OPT / CLOCK 的「选谁换出」各一个纯函数，主函数只写步骤 |
| `AnimText.swift:209-315` `parse` | 107 | 声明区那一大段（:264-300）抽成 `declare(keyword:rest:line:in:)` |
| `AnimKits2.swift:176-277` `diskKit` | 102 | 各调度算法「下一个去哪」各一个纯函数 |
| `AnimLayout.swift:442-539` `laneItems` | 98 | 竖线 / 消息 / 计时器 / 标记分开出物件 |
| `AnimLayout+Structures.swift:193-279` `treeItems` | 87 | 同 `btreeItems` |
| `AnimLayout.swift:270-356` `sceneItems` | 87 | 标题 / 元素 / 旁白 / 说明分开 |
| `AnimKits.swift:519-604` `crcKit` | 86 | 长除法的每一轮抽成函数 |
| `ServerSettingsView.swift:20-105` `body` | 86 | 已连接 / 附近 / 连接新服务器 / 下载 / 退出 各一个 Section 属性 |
| `SettingsView.swift:182-265` `generalTab` | 84 | 同 `readingTab` |
| `AnimKits2.swift:282-362` `cacheKit` | 81 | 映射方式（直接 / 组相联 / 全相联）各一个 |
| `AnimKits6.swift:418-498` `rebalance` | 81 | LL / RR / LR / RL 各一个函数 |

`SettingsView.swift` 整体：每个标签页一个文件（`GeneralSettings.swift`、`TabletSettings.swift`、`ReadingSettings.swift`、`DiagnosticsSettings.swift`），`ShortcutsSettings` / `ShortcutRow`（:665-750）单独一个文件。

自测文件里没有超过 80 行的函数（最长 `caseInkHandoff` 53 行）。

## D. 补丁式写法（给出更好的做法与把握）

1. **设置项的键名和默认值两边各写一份，靠注释「必须一致」维持**（把握：高）。
   | 键 | 设置页 | 读取方 |
   |---|---|---|
   | `renderCacheMB` 默认 256 | `SettingsView.swift:62-64`（注释还说在 `ContentView`） | `UniReaderApp.swift:384-386` |
   | `backupEnabled` / `backupIntervalHours` | `SettingsView.swift:91-95` | `App/BackupService.swift:20-27` |
   | `trashRetentionDays` | `SettingsView.swift:96` | `App/WorkspaceManager+Trash.swift:306-311` |
   | `matchPulseEnabled` | `SettingsView.swift:87` | `Reader/ReaderView+Follow.swift:77` |
   | `boxSelectOverlapMerge` | `SettingsView.swift:90` | `Reader/ReaderView+TextSelect.swift:210` |
   | `scrollInterp` / `autoNightMode` | `SettingsView.swift:54`、`:47` | `Reader/Pane/ReaderPaneController.swift:502`、`:227` |
   | `autoStartServer` | `SettingsView.swift:55` | `UniReaderApp.swift:394` |
   | `ocrEngine`（`PaddleOCR.engineKey` 明明有常量） | `SettingsView.swift:56` | `App/PaddleOCR.swift:27` |
   | `shareTab.pdf/exercise/markdown` | `SettingsView.swift:48-50` | `App/TabsModel.swift:171-172` |
   | `serverLargePDFMB` 默认 50 | `ServerSettingsView.swift:15-16` | `ServerSync/ServerSyncCoordinator.swift:155` |
   做法：工程里已经有正确的样子——`ScanEnhanceParams.Key` + `.defaults`、`NoteBubble.*Key`、`MarkdownLook.cjkSpacingKey`。每个设置在读取方旁边定义 `static let key` 和 `static let defaultValue`，设置页一律 `@AppStorage(X.key) var v = X.defaultValue`。做完删掉所有「必须一致」的注释。
2. **笔记里点链接：先编码成自造的字符串，再按另一套规则解析回来**（把握：高；同时是 G.1 的疑似故障）。`WorkspaceWikiIndex.linkID(for:)`（`Sources/Markdown/WorkspaceWikiIndex.swift:99-106`）把目标编码成 `NoteRef.key` / `pdf:<id>#<页>` / `pdf:<id>@<批注>`，经 `NoteMarkdownLinks.openNoteLink`（:132-149）交出去；接收方却按「文件里写的那一串」去解析（`ReaderPaneController.swift:363-366` 的注释原话，`ReaderWindowController.swift:570-573` 同样），用的是 `workspace.linkTarget(_:)`，它不认 `pdf:` 开头的串。做法：`openNoteLink` 直接交出已经解析好的 `LinkTarget`（类型安全，不再拼串再拆串），两个接收方直接 `tabs.openMarkdown` / `DeepLinkRouter.open`；`linkID` 删掉。
3. **套件的注册方式是一路往下加编号**（把握：高；安卓要同步）。`names` + `names2…names7`（每个文件一份），`generate` 里先 `switch` 再依次试 `generate2…generate7`（`AnimKits.swift:131-157`），套件名清单在报错里拼了两遍（:98、:155）。每加一批就要改三处。做法：一张注册表 `[String: (inout Args, Words) throws -> Kit]`，每个文件往里加自己的条目；名字清单从表的键取。文件名也换成按主题：`AnimKits+Transport`、`+Sorting`、`+OS`、`+FixedPoint`、`+Headers`、`+IP`、`+SearchTree`、`+BTree`。
4. **打开批注编辑框后「延一拍、在 key 窗口里找第一个编辑区」**（把握：中高）。`Sources/Markdown/MarkdownNoteEditor.swift:18-31`，调用方 `Sources/Window/Sheets/NoteSheets.swift:292`、`:618`。调用方自己就持有编辑区（`NoteSheets.swift:190`、`:564` 的 `editor: MarkdownEditorHost`），却绕到全局找。做法：`MarkdownEditorHost` 提供 `focus()`，控制器在 `viewDidAppear` 里 `view.window?.makeFirstResponder(editor.textView)`；或设 `initialFirstResponder`。`focusEditor` 删掉。
5. **自测靠字符串键计数，键没了检查会白过**（把握：中）。`Probe.hit("…")` 的键是散在各处的字符串（`Sources/Support/Probe.swift:7`），自测里大量「`(c["键"] ?? 0) == 0`」的检查（如 `SelfTest.swift:330, 453, 467, 510, 549, 575, 593, 607, 618, 803-805, 843, 865, 899`）——埋点被删或改名后，这些检查永远通过。现在逐个核过，37 个键都还有埋点（`persistInk.us` 是 `DocTabModel.swift:1146` 手工计时，没走 `Probe.time`）。做法：`enum ProbeKey: String` 两边共用；或者自测要求「应为 0」的键必须在本轮之前出现过（`Probe` 记下所有出现过的键）。
6. **用例之间靠顺序和注释保持现场**（把握：中）。`cases` 里注释「会新开一个画板标签，放最后」（`SelfTest.swift:96`），`caseBoardBatch` / `caseMarkdownEmbed` 只在另开窗口时才关（`:908`、`:956`），同一窗口里开的标签不关；而 `Ctx.s` 取的是「当前标签」的会话（`:219`），之后再跑别的用例就会作用到画板 / 笔记上。做法：每个用例负责把现场摆回（关掉自己开的标签、切回 PDF 标签），或 `Ctx` 固定持有那篇 PDF 的会话而不是「当前标签」。
7. **`inkHandoff` 用系统随机数，偶发失败没法重现**（把握：高）。`SelfTest.swift:364` `SystemRandomNumberGenerator()`。CLEANUP-NOTES 六.2 记的「约 1/7 遍」正是这类。做法：带种子的生成器（如 SplitMix64），种子默认随机但写进报告，`-SelfTestSeed` 可指定重跑同一遍。
8. **为自测在正式代码里留可写的静态开关**（把握：中低）。`ReaderPaneController.treatAsKeyWindowForSelfTest`（`Sources/Reader/Pane/ReaderPaneController.swift:501, 819-826`），自测还另外直接改 `rv.isActiveWindow`（`SelfTest.swift:677-682`）——同一件事两个口子。做法：阅读区「算不算前台窗口」只有一个输入（例如窗格持有一个可替换的判断），自测只改那一个。
9. **语义搜索的「模型来源」是裸字符串**（把握：中）。`"local"` / `"openai"` 散在 `MCPSettingsView.swift:122, 141-148` 与 `Search/SemanticSearchSettings.swift:7, 27, 31, 38`。做法：`enum EmbeddingProviderKind: String`（同 `OCRBackend` 的写法）。
10. **文件哈希缓存放在 UserDefaults**（把握：中低）。`Sources/Services/FileHasher.swift:23-53`：每存一条就把整个字典（最多 2000 条）重写进偏好设置，满了整个清空。做法：放进 `~/Library/Caches/UniReader/` 下的一个小文件（或搜索索引那样的本机库），按最近使用淘汰。
11. **静态图缓存叠了两层**（把握：低，先量）。引擎的 `MDCustomBlocks.drawSnapshots` 已按「块 id / 尺寸 / 外观」缓存快照（`build/mdcore/src/apple/Sources/MarkdownEngineNative/MDCustomBlocks.swift:108-118`），`AnimImageCache` 又缓存一层（注释「引擎每次重排都会再要一遍」，`AnimBlocks.swift:6`，按现在的引擎已不准确）。同一段源码在 `height`（`FencedBlocks.swift:57-59`）、`makeView`（`AnimBlockView.swift:41`）、`snapshot` 里各解析执行一遍。做法：先量命中率；若多个气泡共用同一图的情形少，就删 `AnimImageCache`，改成按源码缓存 `AnimRun`。

## E. 注释 / 文档与代码对不上

1. **`docs/ANIM-BLOCK-PLAN.md` 现状摘要与 §7 表仍是 2026-12-02 之前的接法**：`:16`「整篇笔记编辑区里 anim 块的静态图只占位不画」、`:18`、`:217`、`:224`、`:228`、`:249`、`:268-269`、`:284` 写的 `AnimFencedRenderer`、`NoteFencedRenderer`、`FencedBlockOverlay` 都已不存在（`grep` 零命中）；现在是 `NoteCustomBlocks` / `AnimBlockProvider`（`Sources/Markdown/FencedBlocks.swift:12-73`），编辑区不要静态图。
2. **`docs/GRAPHER-BLOCK-PLAN.md:11, 26, 58`**：`GrapherFencedRenderer`、`FencedBlockOverlay` 同样已不存在，现在是 `GrapherBlockProvider`（`FencedBlocks.swift:22-47`）。
3. **`docs/agents/STRUCTURE.md:33`**：「设置窗六页……允许 SwiftUI 的两处之一」。实际 7 页（`SettingsView.swift:5-6`：通用、平板、阅读、服务器、快捷键、Agent、诊断），且 `AGENTS.md` 红线②已改成只剩这一处。`docs/APPKIT-REWRITE-PLAN.md:13` 还写「SwiftUI 只剩两处」并指向已删的 `MarkdownNoteEditor` SwiftUI 包装，`:191`、`:211` 写「六页」。
4. **`docs/agents/STRUCTURE.md:47`**：`AnimEngine` 实际在 `AnimState.swift`；模块链没提 `AnimKits*`、`AnimStructures`、`AnimBTree`（`ANIM-BLOCK-PLAN.md:18` 倒是列全了）。`STRUCTURE.md:122` 的空目录见 A.7。
5. **`SettingsView.swift` 里指向已删除的 SwiftUI 时代名字**：`:62-63`「与 `ContentView` 启动时那句 `?? 256`」（现在在 `UniReaderApp.swift:386`）；`:233`「`.toolbar(id: "reader")`，见 `ContentView.toolbarContent`」（现在是 `ReaderWindowController` 的 `NSToolbar`）；`:72`、`:86`「阅读区 `ReaderSurface` 读同一个键」、`:89`「`ReaderSurface+BoxSelect`」（现在是 `ReaderView+Follow.swift:77`、`ReaderView+TextSelect.swift:210` 等）。
6. **指向不存在的符号**：`Sources/App/NoteMarkdown.swift:63` → `MarkdownNoteEditor.applyNoteTypography`；`Sources/Markdown/MarkdownLook.swift:199` → `NoteBubble.ink`（`NoteBubble` 里没有 `ink`）。
7. **`ReaderPaneController.swift:363` 注释**说引擎回调给的是「文件里写的那一串（不是 `NoteRef.key`）」，而它实际收到的是 `MarkdownDocView` 经 `linkID` 编码后的串（`MarkdownDocView.swift:218`）。见 D.2 / G.1。
8. **自测用例标题过期**：`SelfTest.swift:89` 标题仍写「只量不判」，而 `6275f2c` 起已有 `check(n == 0 && na >= 8, …)`（`:653`）与逐字节比对（`:657`）。`docs/SELFTEST.md` 那一行写的已是判定版，以文档为准改标题。
9. **`docs/SELFTEST.md`「代码在哪」的访问口清单不全**：只写了 `ReaderWindowController` / `InspectorViewController` 末尾的扩展，漏了 `SidebarViewController.swift:2342-2356`（`selfTestExerciseDone`）、`Reader/ReaderLayers.swift:369-383`（`selfTestMatchesFullRender`）、`ReaderPaneController.swift:819-826`（`treatAsKeyWindowForSelfTest`）。
10. **`scripts/release.sh:2`**「改版本号 → 重建采集页 → …」：采集页 2026-10-30 已删，脚本里也没有这一步。`:10`「产物只许落在这两个地方」——`AGENTS.md` 现在是三行的表。
11. **`scripts/package.sh:17-19`** 教人建名为 `"UniReader-Notary"` 的公证配置，而默认用的是 `noticky-notary`（`:25`；`BUILD-DETAILS.md:28`、`release.sh:44` 也是这个）。照文件头做会直接报「读不到配置」。
12. **`project.yml:86` `NSLocalNetworkUsageDescription`** 只说「接收平板的手写笔画与翻页」，而 MCP「所有接口」模式也走局域网；并且只有中文，没有 `InfoPlist.strings`，英文系统上弹的也是中文。
13. **anim 报错文字列的种类不全**（改要重生成向量）：`AnimText.swift:312` 「declare at least one element (lanes, seq, array, stack, queue, var, text)」少了 list / tree / graph / grid / sheet / bits / packet / btree；`AnimState.swift:173` 「only sheet / list / tree / graph / grid / bits / packet actions」少了 btree。这两句在 `spike/anim-vectors.txt` 里出现 3 次。

## F. 可测性：没有测试的纯逻辑

`spike/anim-test.swift`（236 处 `check`，含循环）+ `anim-vectors` 覆盖了 Anim 的解析 / 套件 / 执行 / 布局不越界，这部分好。没覆盖的：

1. **`LatexCheck.formulas(in:)` / `notice(for:)`**（`Sources/Markdown/LatexCheck.swift:45-74, 77-96`）——纯函数（依赖 `MarkdownLink.protectedRanges`）。该断言：`$$…$$` 可跨行；`$…$` 只在同一行；`\$` 是字面美元；`$5 和 $10` 不算公式（没反斜杠、没花括号）；代码块 / 行内代码 / frontmatter 里不查；`$$` 撞在行内公式中间时的处理；未闭合不报；`notice` 只列前 10 条、单条截到 160 字、去重。`unrenderable` 依赖 `MDEngine.mathError`，把检查函数做成可注入即可脱离引擎测。
2. **点链接这条路**（`WorkspaceWikiIndex.wikiInfo` / `linkID`、`NoteMarkdownLinks.openNoteLink`，`WorkspaceWikiIndex.swift:79-149`）——零测试，G.1 的疑似故障就出在这里。该断言：`[[笔记]]`、`[[书名]]`、`[[书名#page=12]]`、`[[批注别名]]`、`[文字](某篇.md)`、`https://…` 各自「点下去最终打开的是什么」（端到端到 `LinkTarget`）；书页显示成 `p.12`、悬停是「书名 · 第 12 页」。
3. **围栏代码块扫描**（`FencedBlockScan.blocks`，`FencedBlocks.swift:90-119`；合并后的 `MarkdownFences`）——未闭合不算、语言转小写、`range` 正好到关闭围栏的三个反引号、~~~ 与更长围栏。合并 B.4 之前先写这组测试，把 6 套规则的差异钉住。
4. **anim 静态图与实时视图的高度一致**：`AnimBlockProvider.height(source:width:)`（`FencedBlocks.swift:57-59`）必须等于 `AnimSnapshot.image(… controls:)` 出图高度 / 倍率，否则编辑区里盖上去有接缝。拿 `AnimText.examples` 和若干套件逐个比，只依赖 AppKit / CoreGraphics，spike 能跑。
5. **anim 布局跨端**：B-2 表里 Layout / Painter / BlockView 两端没有比对。可加一份「布局结构向量」：每一步的物件 id + 种类 + 所属元素（不含坐标），Mac 生成、安卓比对。
6. **设置页里藏着的判断**：`ServerSettingsView.nearbyAction`（`ServerSettingsView.swift:121-137`，已连过 / 地址变了 / 本机地址豁免）、`MCPSettingsView.configuredURL` / `cliSnippet` / `jsonSnippet`（`MCPSettingsView.swift:32-46`，监听方式 × 端口是否合法 × 选哪个本机地址 × 有无口令）。抽成纯函数后可测：地址变化时只给「更新地址」不自动改；端口非法时片段回落默认端口；有口令时片段带 `Authorization` 头。
7. **`FileHasher`**（`Sources/Services/FileHasher.swift`）：`sha256` 与服务器版同一结果（给一份固定文件比十六进制串）；缓存键在「同大小、一秒内改过」时的行为（见 G.8）。
8. **自测本身的判定逻辑**：`HandoffWatch.inspect`（`SelfTest.swift:1030-1061`）的判断（哪些算「少了笔」、哪些算「头一帧晚到」）现在只能在真窗口里跑。把「这一拍的判定」抽成纯函数（输入：会话里已收笔的 id、整页层的 id 与有无内容、正在写层的 id 与有无内容），就能用构造的数据测，G.2 那种重复计数也会被测出来。
9. 测试的编译清单写死在注释里：`spike/anim-test.swift:2`、`anim-vectors.swift:5`、`anim-look.swift:2`、`markdown-engine-look.swift:11-12` 逐个列文件名，拆文件（C-1）后都要改。并入 CLEANUP-NOTES 四.1 的测试 target 方案时，先把 `Sources/Anim/` 纯逻辑部分做成一个可单独编的模块。

## G. 可能的错误

1. **笔记里点书 / 书页 / 批注链接很可能没反应**（把握：中高，需实测）。整页笔记：`MarkdownDocView.swift:218` → `openNoteLink` → `linkID` 给出 `pdf:<id>#<0 起页码>`（`WorkspaceWikiIndex.swift:102-104`）→ `ReaderPaneController.swift:365-366` 用 `workspace.linkTarget(target)`（`App/WorkspaceManager+Markdown.swift:326-329`）去认。`linkTarget` → `NoteIndex.target(for:)`（`App/NoteTree.swift:328-338`）不认 `pdf:` 开头的串，`note(key:)` 也认不出（`NoteRef(key:)` 会把它拆成源 `pdf` + 路径，查不到），结果 `nil`，什么都不发生。批注气泡同理：`ReaderBubbleViews.swift:352` → `ReaderView+Overlay.swift:268` 发通知 → `ReaderWindowController.swift:572` 同样用 `linkTarget`。笔记之间的 `[[笔记]]` 不受影响（`NoteRef.key` 认得出）。验证：整页笔记里 ⌘ 点 `[[某本书#page=3]]`、气泡里点 `[[某本书]]`。修法见 D.2。
2. **`HandoffWatch` 的 `missing` 混了两种情况、一拍可能记两次**（`SelfTest.swift:1038-1045`）：「已收笔却不在任何层上」和「整页层有笔但没内容」都加到 `missing`，第二种不写 `firstMissing`，而报告文字只说前一种（`:390`）。→ 分成两个计数、两条检查（`docs/SELFTEST.md` 本来就把「整页层有内容」列为单独一项）。
3. **`MainBusyMeter` 用 `[unowned self]` 且没有 `deinit` 摘观察者**（`SelfTest.swift:1078`）：哪天在 `start()` 与 `stop()` 之间加了会抛错的代码，观察者留在主 runloop 上、对象释放后下一拍就崩。→ `deinit` 里移除，或调用处 `defer { meter.stop() }`。
4. **`package.sh` 的 archive 没带 `-derivedDataPath`**（`scripts/package.sh:121-126`），违反 `AGENTS.md` 产物表「`-derivedDataPath build/dev` 不是可选项」：Release 构建会写进 `~/Library/Developer/Xcode/DerivedData/UniReader-<随机>/`。也没有 `-disableAutomaticPackageResolution`（打包时会联网解析包）。
5. **`package.sh` 不看公证结果**（`:141`），只靠 `notarytool` 的退出码；`release.sh` 专门写了「只认 `status: Accepted`、不依赖退出码」（`release.sh:161-172`）。公证被拒时 package.sh 会接着走到 `stapler` 才失败，报错不指向原因。B.11 合并后自然解决。
6. **`selftest.sh` 编译前不跑 `build-mdcore.sh` 和 `xcodegen generate`**（`scripts/selftest.sh:31-38`）：新增 / 拆分源文件（比如按 C-1 拆自测）后，自测会用旧工程编译失败或漏编。另 `:71` 的 `git diff --quiet` 只看未暂存的改动，已暂存和新文件不会标「未提交改动」。→ 先跑那两步（没改动时都很快），改用 `git status --porcelain` 判断。
7. **静态图倍率取 `NSScreen.main`**（`AnimBlocks.swift:29`、`GrapherBlocks.swift:37`）：Retina 屏 + 外接 1 倍屏时，窗口在另一块屏上会拿到错的倍率（发糊或白费内存）。→ 引擎 `snapshot` 若能给目标倍率就用它，否则至少用块所在窗口的 `backingScaleFactor`。
8. **文件哈希缓存键按整秒的修改时间**（`FileHasher.swift:39`）：同一秒内改过、大小没变的文件会拿到旧哈希（导入去重 / 认同一本书时认错）。概率小，但这是「认文件身份」的依据。→ 用纳秒精度的修改时间（`URLResourceKey.contentModificationDateKey` 取 `timeIntervalSince1970` 不取整）或加 inode。
9. **套件行的识别两处规则不同**（把握：低）：`AnimKits.expand` 先用 `hasPrefix("kit ")`（`AnimKits.swift:19, 45-47`）判断要不要展开，循环里却按分词后的首词 `kit` 认（:24-26）。`kit` 后面跟制表符的行会被当成普通行，报「未知元素 kit」。→ 两处都用分词结果。
10. `Probe.enabled` 是普通静态变量，在后台线程上读（`Probe.swift:10`）：靠「启动早期写一次之后不改」成立，现在没问题；将来开 Swift 6 严格并发会报错。→ 改成启动时设定的 `let`（例如由启动参数在首次访问时算出）。

---

### 数量汇总

A 10 条（其中 6 条可直接删、1 条需用户定）· B 11 条 + 有意的跨端重复 8 组 · C 3 个超长文件 + 22 个超长函数 · D 11 条 · E 13 条 · F 9 条 · G 10 条
