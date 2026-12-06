# 自测模式（Debug 包，2026-12-05）

App 自己按脚本跑一遍常用操作、边跑边计数和计时、写报告后退出。用来验证「改了某处之后，该少发生的事真的少了、功能没坏」，
不占用用户的鼠标，也不碰用户正在用的 UniReader 和它的数据。

## 怎么跑

```bash
bash scripts/selftest.sh                  # 编 Debug 包 → 复制成自测副本 → 后台跑全部用例 → 打印报告（约 45 秒）
bash scripts/selftest.sh --no-build       # 不重新编
bash scripts/selftest.sh --only ink,tiles # 只跑这几项
```

在 Mac 上跑（Linux 实例里用 `mac bash -c 'cd <仓库> && bash scripts/selftest.sh'`）。脚本退出码：全过 0，否则 1。
输出在 Mac 的 `/tmp/unireader-selftest/run-<时间>/`：`report.txt`（报告）、`progress.log`（边跑边写）、`done`（PASS / FAIL / ABORT 原因）、
`home/`（这次的临时家目录：工作区、缓存、`Library/Logs/UniReader-ws.log`）。只留最近 5 次。

## 怎么做到不碰用户的东西

- **副本另起包名**：脚本把 `build/dev` 里的 Debug 包复制到 `build/dev/SelfTest/UniReaderSelfTest.app`，包名改成
  `tech.xvanturing.UniReader.selftest`。偏好设置按包名存（`CFFIXED_USER_HOME` 换不掉偏好设置，2026-12-05 实测），所以必须另起包名；
  单实例守卫也就认不出它，不会把用户开着的那个关掉。链接协议 / 文档类型 / Sparkle 那几项从副本的 Info.plist 删掉，不抢 `unireader://`。
  App 里再守一道：带了自测参数但包名不以 `.selftest` 结尾就直接退出（`SelfTest.configure`）。
- **临时家目录**：`open --env CFFIXED_USER_HOME=…`，工作区 / 缓存 / 日志都落在那里（App 里取路径都走 `NSHomeDirectory()`）。
- **不开服务**：自测启动不开平板局域网服务、MCP、自动更新，也不恢复上次的窗口（端口和用户开着的那个冲突）。
- 🔴 **要起服务的测试一律用测试端口**（2026-12-06 清理方案第 52 项：`udp-client-test.js` 原来让 harness 用正式端口 8770~8772，用户开着 UniReader 时 harness 起不来、node 端连上的是用户的 App，往它发了鉴权和 UDP 包）：UDP harness 18770~18772、MCP 界面测试 18773、临时服务器 18790、假 OCR 服务 8790，都只连本机回环；起服务的一方先确认自己真的起来了再让对面发包。`LANServer` 的端口为此可在构造时传入（默认值是正式端口）。
- **不动鼠标、不抢前台**：`open -g` 启动；模拟输入直接调 App 内部接口——平板笔迹走 `AppModel.inkBegin / inkAppend / inkEnd`
  （和平板消息同一段代码），拖选把合成的 `NSEvent` 直接交给 `ReaderView.readerMouseDown / Dragged / Up`，不进系统事件队列，光标不动。
  屏幕上会出现一扇窗口，别去点它。
- **看门狗**：后台线程每 2 秒看一次，超过 7 分钟或内存超过 4GB 就写 `done` 退出。

## 代码在哪

- `Sources/SelfTest/SelfTest.swift`（整个文件 `#if DEBUG`，正式包里没有）：启动参数、准备（生成 200 页文字 PDF → 经 `MCPFacade`
  建工作区 / 导入 / 打开）、各用例、主线程忙闲计（runloop 观察者，每拍从醒来到再睡的时长，含 CA 提交）、报告。
- `Sources/Support/Probe.swift`：热路径上的计数器（`Probe.hit("pane.refresh")`）与细节记录（`Probe.note`）。正式包里也有，
  但只有自测启动时才打开，平时第一行就返回。键与含义写在埋点那一行旁边：`grep -rn 'Probe\.' Sources`。
- 访问口：`ReaderWindowController` / `InspectorViewController` 文件末尾的 `#if DEBUG` 扩展（`selfTest…`）。
- 启动钩子：`AppDelegate.applicationWillFinishLaunching` / `applicationDidFinishLaunching` 里的 `#if DEBUG` 两段。

## 现有用例（键 → 查什么）

| 键 | 查什么 |
|---|---|
| `ink` | 画 8 笔（每笔 60 点、8ms 一点）：都进会话、都落库；收笔只补画新的一笔（空白页的第一笔整页画一次）；阅读窗格 / 窗口标题 / 侧栏每笔最多刷新几次；Inspector 收起时不刷新；正在写的那一笔只画外框；收笔后那层清空；主线程每点忙多久 |
| `inkHandoff` | 按手写节奏连写 40 笔（笔点 1~3 个一批、笔间隔有长有短），1 倍与 1.3 倍各一轮；每一拍画完后核对：已收笔的每一笔都在整页层或「正在写」层里、整页层有内容、正在写的那一笔画出来后不再变空、整页层不在后台出图（新一笔头一帧晚到只报数）；没有笔从整页层消失（2026-12-05 用户报「写几笔就有一笔闪一下」后加） |
| `inkBatch` | 一次加 / 挪 / 删 200 笔（框选移动、擦除那种批量改）：写的条数对、库里条数对，报落库对账在主线程花了多久 |
| `inspector` | 收起时翻页不刷新；展开后信息页进度对；翻页不整列重建；「今天」页开着时写字不查日程、日程变了会重读；不在笔迹分区时不查笔迹汇总 |
| `tiles` | 放大到 3 倍多：挂上这一档的贴片；小幅平移不重新出图；大幅平移会出图且新贴片盖住视口；缩回 1 倍 |
| `marks` | 加高亮后滚动停下不重画标记层；拖选出选区、选区在矢量层上、拖选时不重画标记层；清掉选区 |
| `frame` | 挪窗口 20 帧：拖动中不存位置，停手后存一次 |
| `thumbs` | 切到缩略图不逐页取 `PDFPage`；只改窗口高度不重报行高 |
| `inkFullPage` | 页上先写满 150 笔，再按平板节奏写 8 笔：收笔只补画新的一笔、不整页重画；补画后屏幕上的整页位图与整页重画一遍逐字节相同（2026-12-05：每次收笔 87ms → 约 9ms，最长一拍 92 → 15ms） |
| `scrollInk` | 连续 20 页各写满 150 笔，连续滚过（每帧 12% 视口高）：当前台窗口时新进来的页不在主线程画笔迹、每一帧视口里都没有「页出来了笔迹还没到」；当后台窗口时照旧当场画、也不晚到。另报没写字的页做对照 |
| `wheelZoom` | 前后 12 页各写一笔，⌘+滚轮放大 12 下、缩小 15 下：途中不拆页、不在主线程画笔迹、不排队出图；停手后补渲完、倍率回报给会话 |
| `exercise` | 导入 6 道选择题；答对 3 道新题：侧栏「全部」和这本书那一行的「已做」跟上、侧栏不整棵重建；答错 1 道：错题本下出现这本书 |
| `search` | 主线程抄搜索来源清单时不查书的文件位置；对索引时在索引线程上每本书查一次；搜一句页面上的话能命中那一页 |
| `import` | 一次导入 12 本（页数各不同）：书库多 12 本、页数对；导入时不重扫笔记目录；同一份文件再导一次认得出 |
| `persistRetry` | 用临时触发器让库拒收一行：被拒的批注 / 笔迹不算已存（已落库快照里没有），去掉触发器后下一次改动把它补写进库（清理方案 P0-3；文字批注逐条写、笔迹一批一个事务两条路） |
| `smoke` | 整本隔 20 页跳一次、缩放来回、当前页有页图、内存 |
| `mirrorPush` | 给自测工作区建一份离线副本、再开两个标签（各切过去露一次面），源这边加一个书签后模拟 App 切到后台：书签推到副本，且只推一次（清理方案 P0-2；原来每个侧栏各推一份） |
| `mirrorMerge` | 开着的文档上有批注 N；建离线副本、副本上删 N 加 M，再合并回来：眼前这篇 N 没了、M 出来了；接着改别的批注，N 不会被对账写回库（清理方案 P0-44） |
| `inkCompaction` | 塞一万行旧版格式笔迹（没有二进制、payload 带 JSON 点），像打开工作区那样起整理：全部转好；整理期间主线程写库最慢一次 < 100ms（整理在自己的连接上、每批一个短事务，清理方案 P0-1）；塞的行做完删掉 |
| `boardBatch` | 新开一块画板（放最后：会多一个标签）：一次加 / 挪 / 删 150 笔、收一笔，每次只开一个事务、条数对，库里读回的点就是挪过之后的 |
| `mdEmbed` | 建甲 / 乙（乙嵌了甲）/ 丙三篇笔记，开着乙：丙存 5 次乙不重画嵌入，甲存 1 次乙重画一次（放最后：会多一个标签） |
| `backupRestore` | 记标记 → 立即备份 → 改标记 → 还原：工作区已关、重开磁盘上的库标记回到备份时、还原点在且是还原前的库、不留临时文件（会关掉工作区，放最后；备份面板还原后会退出 App，这里不退出） |

用例都跑完后还有一项「全程检查」：界面那条连接在后台线程开过几次事务（应为 0；要跑一阵的后台活该用自己的连接，清理方案 P0-1 / P0-2）。

## 加用例

在 `cases` 里加一行，写一个 `case…(_ x: Ctx) async throws`：动作用内部接口做（别发系统事件），断言用 `check`，数字用 `metric`。
要数「某件事发生了几次」就在那段代码里加一个 `Probe.hit("键")`，旁边写一句注释说明含义。
等待用 `await sleep` / `await wait(超时) { 条件 }`，别忙等。用例之间共用一个工作区和窗口，用完把 Inspector 等状态摆回去。

## 界面测试（离屏视图 / 图层，2026-12-05，清理方案第 51 项）

自测跑的是「整个 App 走一遍常用操作」；单个视图 / 图层摆得对不对（几何、折行、省略、点了回调带什么、逐像素一致）用界面测试：
测试包 `Tests/UniReaderTests`（XCTest）注入 App 跑，`@testable import UniReader` 直接造真视图。纯逻辑不放这里，放 `Packages/UniReaderKit` 的模块测试。

```bash
bash scripts/uitest.sh                                   # 编测试包 → 复制成另起包名的宿主 → 跑全部（输出在 Mac 的 /tmp/unireader-uitest/run-<时间>/）
bash scripts/uitest.sh --no-build --only AgentPlanViewTests   # 只跑这几组（逗号分隔）
bash scripts/uitest.sh --samples /tmp/samples            # 样张写到这个目录（给人看观感）；平时写进这次运行的临时家目录
```

- **不碰用户的东西**（同自测）：宿主是复制出来的 `tech.xvanturing.UniReader.uitest`（偏好设置另存、单实例守卫认不出它、不在程序坞出现），
  家目录换成临时的。App 被测试拉起时不建菜单 / 窗口、不开服务（`Sources/SelfTest/TestHost.swift`）；包名不是 `.uitest` 就直接退出——
  🔴 **别在 Xcode 里直接按 ⌘U**：那样宿主是正式包名，单实例守卫会关掉用户开着的 UniReader。
- 写法：`final class XxxTests: XCTestCase`，方法 `@MainActor func testXxx()`；断言用 `XCTAssert…`（自带的 `check` 也是转给它）；要出样张用 `Samples.dir("名字")` 取目录。
  等界面更新用 `RunLoop.main.run(until:)` 短暂转一下。
- 🔴 **界面测试用 XCTest，别用 Swift Testing**（2026-12-05 实测，`TestHostTests.testMainQueueDrainsWhileSpinningTheRunLoop` 锁着）：
  Swift Testing 的 `@MainActor` 测试跑在主队列的一个任务里，测试里转主循环时派到主队列的活一个都执行不了（WebKit 回调、引擎的异步排版都等不到）；
  XCTest 从主循环直接调起测试方法，没这个问题。模块测试（`Packages/UniReaderKit`）不碰主循环，照旧用 Swift Testing。
- 🔴 测试里新建的 `NSWindow` 要设 `isReleasedWhenClosed = false` 再 `close()`：默认关窗时 AppKit 自己再释放一次，测试结束时宿主崩溃
  （旧脚本跑完就退出、看不出来）。断言前别对可能为空的值强行取值（`!`）——宿主一崩，这一轮后面的测试都要重启宿主重跑，还会多一份崩溃报告。

- **抛错的测试失败时，XCTest 报的「caught error」内容可能不是真正抛出的那个**（2026-12-06 实测：`ExerciseImport.validate(...).get()` 被拒收，
  报成了「Web 文件夹不存在」，位置还落在 `TestWorkspaces.swift`）。看着对不上就在每一步加 `do { … } catch { print(error); throw error }` 找真正的那一步。
- **菜单项的 `target` 是弱引用**：测试里建菜单时把动作接收者持有到测试结束（`withExtendedLifetime`），不然 target 被清成 nil、看起来像走响应者链（`MainMenuTests`）。

## 测试分工（用户 2026-12-05 定）

- **好不好看归用户**：配色、间距是否舒服、整体观感——这些没法度量，由用户看。
- **其余一律要有自动测试，由我来写、来跑**：功能对不对，以及一切**能度量**的视觉与性能——会不会闪（每一帧该在屏幕上的内容都在、
  图层不被清空，如 `inkHandoff` 的逐拍核对）、位置对不对（图层 / 视图 / 浮层的几何，换算出来的坐标）、跟不跟手 / 卡不卡
  （主线程最长一拍、每次操作的毫秒数，给阈值）、内存。App 的视觉位置本身就是开发的一部分，不能只验数据。
- 新功能或修 bug：先写能复现问题的测试（改前失败），再改代码。只有纯观感的部分才写进「待用户实测」。

## 边界

- 主线程忙闲 / 毫秒数是这台 Mac、这个 Debug 包上的数：前后对比与「不超过阈值」可以判，别当绝对值宣传。
- 主线程忙闲是这台 Mac、这个 Debug 包上的数，只适合前后对比，别当绝对值。
- 平板那条只走到 `AppModel` 的落墨接口，不经过局域网服务和线格式（那部分有 `spike/` 里的端到端测试）。
