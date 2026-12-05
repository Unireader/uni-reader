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
| `smoke` | 整本隔 20 页跳一次、缩放来回、当前页有页图、内存 |
| `boardBatch` | 新开一块画板（放最后：会多一个标签）：一次加 / 挪 / 删 150 笔、收一笔，每次只开一个事务、条数对，库里读回的点就是挪过之后的 |
| `mdEmbed` | 建甲 / 乙（乙嵌了甲）/ 丙三篇笔记，开着乙：丙存 5 次乙不重画嵌入，甲存 1 次乙重画一次（放最后：会多一个标签） |

## 加用例

在 `cases` 里加一行，写一个 `case…(_ x: Ctx) async throws`：动作用内部接口做（别发系统事件），断言用 `check`，数字用 `metric`。
要数「某件事发生了几次」就在那段代码里加一个 `Probe.hit("键")`，旁边写一句注释说明含义。
等待用 `await sleep` / `await wait(超时) { 条件 }`，别忙等。用例之间共用一个工作区和窗口，用完把 Inspector 等状态摆回去。

## 边界

- 它验证的是**计数与功能**，不是观感：看起来闪不闪、跟不跟手还得用户实测（`docs/TODO.md` 的实测清单照旧）。
- 主线程忙闲是这台 Mac、这个 Debug 包上的数，只适合前后对比，别当绝对值。
- 平板那条只走到 `AppModel` 的落墨接口，不经过局域网服务和线格式（那部分有 `spike/` 里的端到端测试）。
