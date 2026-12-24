# 安卓模式2 输入板 — Demo 实施方案

> 「整体优化」需求④的**第一阶段：可上手 demo**。目标：Kotlin 原生「输入板」，等价浏览器采集页（capture.html）的核心链路，RT 流走 UDP。
> 本文是给**新会话**的实施包：协议契约、参考实现、范围裁剪、验收标准全在下面。Mac 侧已全部就绪，**不需要改 Mac 代码**。
> 代码放工作区内 `android/` 子目录（独立 git 仓库，用户已定）。

## 现状摘要（2026-12-01 对照代码核对）

> 本文是 2026-07 的 demo 实施包（§0~§8），后面 §9 是一份**还没动手**的划字方案，§10 是 2026-12-01 补的 `notes` 尾部（图钉挪行末 + 类型色）。今天的模式2 早已不是 demo：它和模式1 共用同一套阅读界面，只是「真源在 Mac」。下面以这一节为准。

**现在是什么样**
- 入口：`Launcher` 的「连接 Mac」页 → `PadActivity.start(host, token)` 直连；连过的 Mac 点一下 / 扫码，局域网里的 Mac 经 Bonjour 列出（`pad/MacDiscovery`，`PROTOCOL.md §8`），连过的记在 `pad/KnownMacs`（最多 8 条，设备名走 Mac 的 `GET /info`，`ANDROID-STANDALONE-PLAN.md §15`）。Mac 的配对码已持久（`Pairing.persistentToken`），面板上「重置配对码」才作废。
- 通道：HTTP 8770（`/page.png?i=N&v=&w=`、`/image?h=`、`/info`、`/docmeta`，不校验 token）· WS 8771（OkHttp，可靠通道，`MacClient`）· UDP 8772（RT 上行 scroll / hover / ink / erase / probe，`UdpSender`：双 seq、REL 环形缓冲 512、HELLO 一发不保活、NACK 经 WS，设计见 `UDP-PLAN.md`）。线格式唯一契约 `PROTOCOL.md`，三端 `WireCodec`（Swift / `spike/wire.js` / Kotlin）字节级一致，向量 `spike/wire-vectors-swift.txt`，安卓测试 `WireCodecTest`（§5.1）。
- 界面：`pad/PadActivity` + `pad/PadView`（继承 `shared/PageCanvasView`），导航三件套 `TopBar` / `ReaderDrawer` / `DocTabsBar` 与模式1 共用。§2「不做」清单里的东西**大多已有**：双指缩放 / 惯性、文档切换、笔与图层同步、环形盘（Mac 判长按、平板画）、夜间、防误触（`shared/TouchGuard`）、锁缩放、设置持久化（连接信息）。
- 页图：按显示宽度归档报 `?w=`（`shared/PageWidths.STEPS` 480~2880），先低清后高清两趟取，默认 JPEG q85，磁盘缓存（`shared/PageDiskCache`）；页图缓存额度按设备内存算（`PageWidths.cacheBytes`）。Mac 的页图只画 PDF 本身，**高亮 / 选区批注底色**由平板按 Mac 镜像下来的 `marks`（0x64）自己画（§9.1）。
- 笔迹：本地先画（乐观预览）、Mac 是真源；回推的 `strokes` 带 `ackRel`，客户端按 `sentRel > ackRel` 判旧快照（详见 `PROTOCOL.md §4` `strokes`；坑见 `android/docs/agents/PITFALLS.md`）。撤销 / 剪贴板只发帧（`undo` 0x4F / `clip` 0x51），栈在 Mac。
- 模式2 现在能做的 Mac 联动：画板笔记（0x52~0x58、0x5B~0x5C）、草稿纸（0x2B 起）、书签（0x4D / 0x4E）、书写锁定（0x59）与相对粗细（0x5A）、习题（`exGroups` / `exOpen` / `exDeck` / `exAct`，`pad/RemoteExHost`）、阅读 Markdown 笔记（只读，`mdNote` 0x63，`pad/PadMdReader`）。各自的方案文档：`BOARD-NOTE-PLAN.md`、`EXERCISE-PLAN.md`、`MARKDOWN-NOTES-PLAN.md`。
- 图钉：2026-12-01 起 `notes`（0x39）带可选尾部 `aw/ah/typeId/r,g,b/icon`（§10），选区注解的图钉挪到行末右侧、显示类型色与类型图标（同模式1）；老 Mac 不发尾部时照旧。
- **没有的**：划字（§9，刻意没做，方案已定）；手动拖过的图钉位置（payload `pin`）与笔记卡片的位置与大小（`card`，`TODO.md` A2′）——`notes` 都不带；`TODO.md` 第 72 行那份「标签页共存、换文档不重置」方案（见下「核对发现」）。

**代码落点**：`android/app/src/main/java/com/xvan/unireader/pad/`（`PadActivity` / `PadView` / `MacClient` / `UdpSender` / `PageFetcher` / `BoardImageFetcher` / `MacDiscovery` / `KnownMacs` / `PadScratch` / `PadMdReader` / `RemoteExHost` / `LatencyGraphView` / `WireCodec`）；Mac 侧 `Sources/Server/`（`LANServer` / `UDPTransport` / `UDPReorder` / `WireCodec` / `Pairing`）；界面测试 `WireCodecTests`（原 `spike/wire-codec-test.swift`）、`spike/wire-cross-test.js`、`spike/udp-reorder-test.swift`、`spike/udp-client-test.js`、`spike/udp-pad-sim.py`。

**硬规则**
- 线格式任何改动 = 三端同步 + 更新向量；新消息只追加在 canonical 表末尾（界面测试 `WireCodecTests`（原 spike） 与安卓 `WireCodecTest` 按行号索引）。
- `shared/` 一行都不许认识 `WireCodec`；模式2 的差异靠 `PadView` 覆写钩子。
- `mode` u8 在线上只有 `0..3`（`PROTOCOL.md §4.1`），第五档「选字」只在模式1（`LOCAL_MODE_LABELS`）；要做划字必须先同时改协议（§9.4 第 1 条）。
- 擦除时 Mac 每批都全量 `broadcastStrokes`（Mac 现状），不要在安卓这边「优化」（§8）。
- 手感 / 观感由用户在真机测，结论攒进 `ANDROID-STANDALONE-PLAN.md §11.1`（模式2 相关条目：12、22、31、36~37、49~53、67 等）。

**已作废**：§2 的「不做」清单、§3「只依赖 OkHttp、权限只 INTERNET」（现工程依赖与权限已多，以 `android/app/build.gradle.kts` 为准）、§4 的目录结构（`MainActivity.kt` 已改名 `PadActivity.kt`）、§5.3~§5.4 里的「demo 只显示当前页」（现为连续页流）、网页采集页相关的一切。§9 仍是待做方案，未作废。

### 核对发现（待用户确认）
- §9.3 预留的 `0x52` / `0x53` 已被画板的 `boards` / `boardOpen` 占用（§9.1 开头已提到），真做划字时 `textLayer` / `textAct` 要另选 opcode，并改本节与 `android/docs/agents/STRUCTURE.md` 里「预留 0x52 textLayer / 0x53 textAct」的说法（后者在安卓仓库，不归本次修改）。
- `TODO.md` 第 72 行写「方案待写 → `ANDROID-MODE2-PLAN.md`」（模式2 标签页共存，按 sessionID 存状态袋），但本文没有这一节；代码里 `pad/` 也没有对应实现（`PadActivity` / `PadView` 里搜不到保活 / 状态袋）。是补方案还是改 TODO 的指向，请用户定。
- ~~代码里「`notes` 补 `aw` / `ah` / 类型色」还没做~~：2026-12-01 已做，见 §10（没占 opcode，走 `notes` 列表之后的可选尾部）。

## 0. 一句话

安卓平板跑原生 App：WS auth 拿 session → UDP 发 RT（ink/erase/hover/scroll，自管双 seq + NACK 重传）→ Mac 实时叠墨迹/跟随滚动；WS 收 page/layout/strokes 做显示与恢复。写笔时本地即时回显。

## 1. 必读契约与参考实现（按序）

| 材料 | 内容 |
|---|---|
| `PROTOCOL.md` | **唯一线格式真源**。§2 字节序/原语、§3 opcode 表、§4 帧本体（每个消息的字节布局）、§6 UDP 传输头 |
| `UDP-PLAN.md` | 设计理由 + §7 客户端发送端职责 + §13 评审定案（不做降级、HELLO 只一发、probe 保持 REL、ringCap=512） |
| ~~`spike/udp-pad-sim.py`~~ | 当初的参考实现（Python 单文件：WS 握手、帧编解码、UDP 发送、ring 重传、量化面板），Kotlin 版已照它翻好；2026-12-07 随清理方案第 62 项删了，要看从 git 历史找。UDP 端到端由 `spike/udp-client-test.js` 测 |
| `spike/wire.js` | JS codec，只给 node 交叉验证用（2026-12-01 核对更正：原写 `Sources/Resources/wire.js`，2026-10-30 网页采集页删除后挪到 `spike/`） |
| `spike/wire-vectors-swift.txt` | canonical 字节向量（31 条 hex）。**Kotlin codec 必须逐字节对齐** |
| ~~`Sources/Resources/capture.html`~~ | 完整浏览器采集页（本 demo 是它的裁剪版；交互细节参考）。2026-10-30 已删除（2026-12-01 核对更正），交互细节以 `android/` 现有代码为准 |

## 2. Demo 范围（裁剪，别贪多）

**做**：连接配置（手输 host/token）→ WS auth → 显示当前页 PNG（HTTP `GET /page.png?i=N`）→ 手写笔/手指落墨（ink，本地回显）→ 橡皮 → 翻页按钮 → 双指滚动（scroll）→ 手写笔悬停（hover）→ 切笔（4 支内置预设）→ 量化状态栏。

**不做**（留给后续迭代）：双指缩放/惯性、文档列表切换（selectDoc/docs）、pens 下发同步、probe/环形盘、夜间模式、笔迹成形回显（strokes 渲染只用于 e2e 计时，不画出来）、锁缩放/防误触、设置持久化。理由：demo 的目的是验证「原生 + UDP」手感与延迟，不是复刻采集页。

## 3. 技术选型（demo 刻意从简）

- **单 app module**，Kotlin，minSdk 26+（手写笔 API 都全），只依赖 **OkHttp**（WS 客户端）。不用 Hilt/Room/模块化——demo 不背架构债；正式版再按 NowInAndroid 拆 feature/core 模块。
- **WS**：OkHttp `WebSocket`（`newWebSocket(Request, Listener)`），二进制帧 = `ByteString`。
- **UDP**：`java.net.DatagramSocket` + `DatagramPacket`，发送即 `send()`（本机栈内拷贝，调用线程直接发即可，不必开线程池）。
- **UI**：**经典 View 体系，一个自定义 `PadView extends View`**——`onTouchEvent`/`onGenericMotionEvent` 对 MotionEvent（toolType/pressure/hover/历史点）的掌控最直接，Compose 在手写笔 hover 与高压感采样上反而绕。页图 + 本地笔迹都在 `onDraw` 里画。外层套一个状态栏 TextView + 连接表单。
- **线程**：OkHttp 回调在后台线程 → `runOnUiThread` 更新状态；输入事件在主线程直接编码发送（编码是纯内存操作，~µs 级）。
- 权限只 `INTERNET`。`keepScreenOn`。

## 4. 结构建议

```
android/
  app/src/main/java/com/xvan/unireader/pad/
    MainActivity.kt        // 连接表单 + PadView + 状态栏，生命周期
    WireCodec.kt           // 帧编解码（PROTOCOL.md §4），ByteBuffer LITTLE_ENDIAN
    UdpSender.kt           // 传输头（§6）、双 seq、ring(512)、nack 重发、HELLO
    MacClient.kt           // OkHttp WS：auth/收帧路由/ping/收 nack → UdpSender.resend
    PadView.kt             // 输入采集 + 本地回显 + 页图显示 + 坐标归一化
    PageFetcher.kt         // HTTP /page.png?i=N → Bitmap（带简单 LruCache）
  app/src/test/.../WireCodecTest.kt   // 对 spike/wire-vectors-swift.txt 逐字节比对
```

## 5. 关键实现要点（坑都标了）

### 5.1 线格式 codec（先做，带单测）
- `ByteBuffer.allocate(...).order(LITTLE_ENDIAN)`；`f32`=float、`f64`=double、`str`=u16 长度+UTF-8。
- 只需实现：编码 auth/ping/pageTurn/scroll/hover/ink/erase；解码 authOK/nack/page/layout/pong/strokes（strokes 只读个数用于 e2e 计时，可不解析笔迹）。
- **验收**：读 `spike/wire-vectors-swift.txt`，对 auth/pageTurn/scroll/hover/ink/erase 各 canonical 消息 encode 结果与 hex 逐字节相等（数值见 界面测试 `WireCodecTests`（原 `spike/wire-codec-test.swift`） 的 canonical 表，两边一一对应）。

### 5.2 UDP 发送端（UDP-PLAN.md §7 原样落地）
- 两个计数器 `seqUnrel`/`seqRel` 各从 1 递增。
- REL：组 `[01 02 session seq]+帧本体` → 存 ring（`LinkedHashMap<seq, ByteArray>`，cap 512 淘汰最旧）→ 发。
- UNREL：组 `[01 01 session seq]+帧本体` → 发，不留存。
- 收 WS `nack{seqs}`：ring 里有就原样重发（含原 seq），没有就跳过。
- 拿到 authOK 后立刻发一发 HELLO `[01 03 session]`；**不保活、不做 UDP 不通降级**（评审定案）。
- BYE `[01 04 session]` 在退出时发（可选）。

### 5.3 输入采集（手感关键，别偷懒）
- `onTouchEvent`：`ACTION_DOWN`→ink begin（`getToolType`/`getPressure`，手指默认 0.5）；`ACTION_MOVE`→**必须展开历史点**（`getHistoricalX/Y/Pressure(i)` + 当前点，Android 按 batch 投递，不展开等于自降采样率）攒进批缓冲；`ACTION_UP`→flush + ink end。
- 批缓冲 8ms flush（`Handler.postDelayed`），等价当年 capture.html 的合批（网页已删，见上）。
- **本地即时回显**：落笔即画（ Path + 压感宽度），用户看到的线是 0ms 的；Mac 屏幕那条才是网络+渲染延迟。这是采集页的既定 UX，demo 必须一致，否则手感评测全歪。
- 橡皮：模式切换按钮；erase 只有 move/end（无 begin），move 每帧带 page。
- hover：`onGenericMotionEvent` 的 `ACTION_HOVER_MOVE/EXIT`（手写笔悬停）→ UNREL。
- scroll：双指拖（`getPointerCount()==2` 时取双指中点位移）→ 维护本地锚点 (page,frac)，UNREL 发 scroll；页高按页图显示高度换算。方向以真机手感为准。
- 坐标：全部**页内归一化** [0,1]（y 向下），`nx=x/页图显示宽`，`ny=y/页图显示高`。页图 fit-width 居中显示，换算时注意上下留白的偏移。

### 5.4 页图显示
- 连上后收 WS `page{v,index,count,w,h}` → `GET http://host:8770/page.png?i=index`（token 不用带，Mac 端该路由不校验）→ Bitmap 画到 PadView 中央。`page` 消息 index 变化时重新取。demo 只显示当前页（不做连续多页）。
- `layout` 消息存页尺寸表（滚动跨页用；demo 也可以只当前页内滚动，翻页走按钮）。

### 5.5 量化状态栏（验收用，照 py sim）
实时显示四项：
- `rtt`：WS ping/pong（2s 间隔）；
- `e2e`：ink end 发出 → 收到 strokes 广播；
- `nackRTT`：seq 首发时刻 → 收到含该 seq 的 nack（sendTime 表随 ring 淘汰）；
- `mv/s`：每秒 move 帧数 + `nack`/`resend` 累计。
判读：`nack` > 0 说明 UDP 真在丢包、靠重传补齐；其余见 UniReader TODO.md ②。

## 6. 实施顺序（给新会话的 checklist）

1. `WireCodec.kt` + 向量单测（**先过字节级一致再谈后面**）。
2. `MacClient`：WS auth → authOK 解析 → ping/pong。
3. `UdpSender`：HELLO + REL/UNREL + ring + nack 重发。
4. `PadView`：页图显示 + ink 本地回显 + ink/erase 发送。
5. hover/scroll/翻页/切笔/橡皮按钮。
6. 量化状态栏。
7. **真机验收**（见 §7）→ 与 py sim 并排对比。

## 7. 验收标准（真机）

- UniReader 开文档 + Tablet Handwriting 面板 Start；安卓机同 LAN，手输 IP/token 连接。
- 画快笔：本地回显即时；Mac 屏幕墨迹肉眼无拖尾。Android 的 `mv/s` 历史点展开后通常 90~120Hz（原来与 `udp-pad-sim.py` 并排比，那个模拟器已删）。
- 状态栏：LAN 正常 `rtt` 个位数 ms、`nack`≈0、`e2e` 20~50ms。
- Network Link Conditioner（或路由器限速）10% 丢包下：笔迹仍完整（`nack`/`resend` 涨），无 TCP 式整段卡顿——对照浏览器采集页同条件下的队头阻塞。
- 橡皮/翻页/hover/切笔功能正确；断 WS 重连后 session 更新、UDP 自动恢复（重 auth 即可）。

## 8. 已知坑（前面踩过的，别再踩）

- **Android 模拟器测 UDP**：模拟器在 NAT 后，`host` 填宿主机局域网 IP 即可（出站 UDP 没问题），但手感测试必须真机。
- **MotionEvent 不展开历史点** = 采样率腰斩，笔迹发虚/折线感（见 §5.3）。
- **不要做本地网络权限处理**：Android 的 INTERNET 就够；macOS 侧的「本地网络」弹窗坑（见 `git log` d1d1e58 前后排查记录）是 Apple 平台特产，Android 没有。
- **erase 每帧都会触发 Mac 全量 broadcastStrokes**（Mac 现状），擦除时 WS 下行会有流量尖峰，正常现象，不要在 demo 里「优化」它。
- 线格式任何改动 = 三端同步 + 更新向量（`PROTOCOL.md` 开头红线）。

---

## 9. 待做：模式2 的划字（高亮 / 笔记）

> **2026-09-04 定的方案，还没动手。** 起因：模式1（独立版）当天做完了「选字」模式
> （划字高亮 + 划字笔记，见 `android/AGENTS.md` 的结构要点），用户问模式2 有没有——没有，
> 而且**刻意没做**：`mode` 是双向 u8、`PROTOCOL.md §4.1` 写死 `0..3`，模式2 的模式键要是能
> 循环到第五档，就会把一个 Mac 不认识的 `mode=4` 发过去。用户拍板「先不做，留好方案」。

### 9.1 现状（模式2 今天是什么样）

- **已有高亮 / 选区批注的底色：2026-11-15 起能显示**——Mac 的 `/page.png` 只画 PDF 本身，原先模式2 上根本没有高亮；
  现在 Mac 经 `marks`(0x64，`PROTOCOL.md §4.11`) 全量镜像下来，平板用模式1 那份 `TextFill` 画（`PadActivity.onMarks`）。
  本节下面预留的 `0x52`/`0x53` 已被画板占用，真做划字时另找 opcode。
- **划字：一处都没有。** `pad/` 目录下 `MODE_TEXT`/`TextSelect`/`textSelection` 零命中，
  文本层也没人注入（`setTextRuns` 只有模式1 的 `LocalCanvasView` 调）。
- **图钉：样式与尺寸跟着模式1 一起对齐了 macOS**（那半在 `shared/PadOverlays` +
  `PageCanvasView`，两模式共用）：暖黄圆底 + `note.text` 图标 + 0.5 描边、固定 9dp 不跟页缩放、
  钳进页内 12/10。⚠️ 顺带的变化：图钉热区从「`r+6dp`，r 最大 22dp ⇒ 最大 28dp」变成固定 22dp，
  放大看的时候比以前小一点（与 Mac 一致了，但确实是变化）。
- **两个缺口**（模式2 独有）：
  - 类型色/类型图标没有 —— `setNoteTypes` 只有模式1 注入，模式2 的图钉一律通用暖黄；
  - 选区注解的图钉仍落锚点、不挪到行末右侧 —— `notes` 消息只发 anchor 左上角，
    `TextNote.aw` 恒 0（见 §9.3 的补法）。

### 9.2 选定方案：**平板本地判定，Mac 只执行动作**

两条路各自的样子：

| | A：Mac 判定，平板只画 | **B：平板本地判定（选定）** |
|---|---|---|
| 拖动中 | 每一帧一次往返，Mac 算完把逐行框回推 | 零往返，本地直接算 |
| 手感 | WiFi 上 e2e 20~50ms，而且回推走可靠通道要排在大帧后面 → 划字必然拖 | 与模式1 一样跟手 |
| 代码 | Mac 侧现成，平板要新写"只画不判"的一层 | **直接复用**模式1 刚写的 `shared/OcrText.kt` + `shared/TextSelect.kt` |
| 一致性风险 | 天然一致 | 靠 `TextSelectTest` ↔ Mac spike 那套已有的跨端用例守 |
| 协议 | 起止点上行 + 逐行框回推 + 动作上行（3 条） | 文本层下发 + 动作上行（2 条） |

**选 B。** 理由：① 划字是**连续手势**，A 的往返延迟直接毁手感，这与环形选笔盘那条
「判定留在 Mac」的纪律不冲突——那条针对的是**长按计时**（时序判定，平板算会与 Mac 的状态打架），
而选区是**纯几何**，两端跑同一份纯函数得同一个结果；② 那份纯函数模式1 已经写完并与 Mac
逐条对齐、有 14 项 JVM 用例守着，B 是复用，A 是另写一套。

### 9.3 协议增量

**预留 opcode（`PROTOCOL.md §3` 表当前用到 `0x51`）**：

| opcode | 名 | 方向 | 通道 | 用途 |
|---|---|---|---|---|
| `0x52` | `textLayer` | S→C | 可靠 | 一页的 OCR 行（Mac 已滤水印，见下） |
| `0x53` | `textAct` | C→S | 可靠 | 划完之后的动作：高亮 / 批注 |

- **`textLayer`**：`u32 page` · `u16 n` · `n ×( str text, f32 x, f32 y, f32 w, f32 h, u16 nc, nc × f32 )`。
  `nc` = 单字边界个数（= 字数+1），**`0` 表示这行没有实测字位**，平板回落权重近似
  （与模式1 读 `ocr_page` 时 `chars` 缺键同义）。
  - **下发时机：跟着页图走。** 平板要哪页的 `page.png` 就顺带推哪页的 `textLayer`，
    不新增请求消息。一本书整份 OCR JSON 是几 MB，一页只有几十 KB。
  - 🔴 **Mac 发的必须是 `ocrVisibleRuns`（已滤平铺水印）**，不是 `ocrRuns`。跨页水印统计的样本
    本来就在 Mac 那边现成（`OCRWatermark.Profile`），平板没有整本的样本、自己算不准。
    这条同时省掉平板跑 `OcrWatermark`。
- **`textAct`**：`u8 act`（`0`=高亮 `1`=批注） · `u8 r` · `u8 g` · `u8 b`（act=0 才有意义）·
  `u32 page` · `str quote` · `str text`（act=1 的正文，act=0 空串）· `u16 nRects` · `nRects × 4×f32`。
  Mac 收到后走它已有的落库路径（`Highlight` / `commitNote(draft:)`），照常 `notes` 全量镜像回来。
  - **批注的编辑器在平板本地弹**（模式1 已有那一份 `PadPanels.showNoteEditor`），
    保存了才发这一帧 —— 与模式1 的两段式一致，点一下再返回不留空注解。
- **顺带补 `notes`（0x39）**：每条追加 `f32 aw` · `f32 ah`（anchor 的宽高）。
  有了 `aw>0` 平板才分得出选区注解与点注解，图钉才能挪到行末右侧（补掉 §9.1 的缺口）。
  同时追加 `str type_id`（或直接 `u8 r,g,b`），把类型色那个缺口一起补上。
  ⚠️ 这是**改已有消息**：三端同步 + 更新 `spike/wire-vectors-swift.txt` 向量，
  按 `PROTOCOL.md` 开头那条红线办，别只改一端。

### 9.4 平板侧要动的地方

1. `PadConst.MODE_LABELS` 加第五档「选字」，**同时把 `mode` 的取值范围在 `PROTOCOL.md §4.1`
   改成 `0..4`** —— 这两件事必须一起做，只做前一件就是本节开头说的那个 bug。
   做完 `PageCanvasView.modeLabels` 那个 `open val` 与 `LOCAL_MODE_LABELS` 就可以删掉，
   两模式回到同一张表。
2. `PadView` 收 `textLayer` → `setTextRuns()`（基类已有，模式1 在用）。**别在平板上跑
   `OcrWatermark`**（见 §9.3）。
3. `PadView` 覆写 `onTextSelectionChanged` → 弹那条「四色高亮 / 批注 / 复制」浮条
   （`local/TextSelectBar.kt` 要从 `local/` 挪到 `shared/`，两模式共用）。
4. 动作出口：模式1 是落本机库（`commitHighlight` / `saveSelectionNote`），
   模式2 编成 `textAct` 发给 Mac —— 与「同一个基类两个子类，差别只在覆写的那几个钩子」同构。
5. `notes` 解析补 `aw`/类型色；`PadView` 调 `setNoteTypes()`。

### 9.5 Mac 侧要动的地方

- `LANServer`：页图响应旁边推 `textLayer`（取 `DocSession.ocrVisibleRuns(page:)`）；
  收 `textAct` → 走 `addHighlight` / `commitNote` 的现成路径。
- `Sources/Server/WireCodec.swift` + `spike/wire.js` + 安卓 `WireCodec.kt` 三份编解码同步（2026-12-01 核对更正：wire.js 路径），
  向量表跟着更新（`PROTOCOL.md` 开头的红线）。
- web 采集页（`web/`）要不要跟着做划字：**可以先不做**，但 `wire.js` 的编解码得跟上，
  否则它连不上新版 Mac。

### 9.6 什么时候值得做

模式2 的场景是「人就坐在 Mac 前面，平板当手写板」——**Mac 上划字本来就更顺手**。
所以这件事的价值不在"能划"，而在「平板拿在手里读、顺手划一段」。
等模式2 真的被当成第二屏在读的时候再做；在那之前，现在这个边界（模式1 有、模式2 没有）
是清楚的，不是遗漏。

## 10. `notes` 尾部：锚点宽高 + 类型色（2026-12-01 实现）

补的是 §9.1 的「两个缺口」（§9.3 末条、§9.4 第 5 步）。划字本身（`textLayer` / `textAct`）**没做**，也没占新 opcode。

### 10.1 兼容性（先查后做）

Mac 和平板各自发布，两边新旧可能错配。查了三端解码器（Swift `WireCodec.decode`、`spike/wire.js`、安卓 `WireCodec.decode`）：
- 都是读完自己认识的字段就返回，**不检查后面还剩多少字节**——消息末尾多出来的字节被忽略；
- `notes` 是「`u16 n` + n 条」的列表。§9.3 原写的「每条追加 `aw`/`ah`」会让旧解码器把第一条的新字段当成第二条的开头，**从第二条起整体错位**，不能这么加。

所以新字段放在**整张列表之后**，同序再来 `n` 条（同 `exGroups.done` 的先例），格式见 `PROTOCOL.md §4.2` 的 `notes`：

`… n 条老字段 …` · 可选尾部 `n ×( f32 aw, f32 ah, str typeId, u8 r, u8 g, u8 b, str icon )`

| 组合 | 结果 |
|---|---|
| 新 Mac + 旧平板 | 旧平板读完 n 条就停，尾部忽略；图钉照旧（落锚点、暖黄） |
| 旧 Mac + 新平板 | 没有尾部 → `aw = 0`、没有类型，同旧版 |
| 新 + 新 | 选区注解图钉挪到行末右侧，类型色 / 图标同模式1 |
| 尾部残缺（理论上不会） | 整段不认，列表照旧，不丢整帧 |

实测过：用 `HEAD` 版的 Swift `WireCodec` 与 `wire.js` 去解新向量 #127，都正常解出两条笔记（尾部被忽略）。

### 10.2 字段与 Mac 的取值

- `aw` / `ah` = `TextNote.anchor` 的宽高原样（与模式1 读库里 `anchor_w` 同口径；平板按 `aw > 0` 判选区注解）。`ah` 平板暂时不用，读过即丢。
- 类型：笔记设了 `typeId` → 发 `typeId`（大写 UUID）+ 那个类型的色板色 + 合法化后的图标名；类型找不到（已删 / 没同步）→ 通用灰 + `note.text`，
  与 Mac 自己图钉的规则一致（`ReaderView+Overlay`）。没设类型 → `typeId` 空串，平板画通用暖黄。
- 为什么直接发颜色和图标、不另发一张类型表：一条消息就够画，平板不用另存状态；类型数很少，每条重复几十字节无所谓。
- 新增发送时机：`DocTabModel` 盯 `session.$noteTypes`，类型改色 / 改图标 / 删除时重发 `notes`（`broadcastNotes` 顺带重发 `marks`，批注底色也跟着变——这个之前也漏了）。

### 10.3 代码落点

- Mac：`Sources/Server/WireCodec.swift`（编码：任一条带 `aw` 就写尾部；解码：在副本上读尾部，读完整才并进去）、`Sources/App/AppModel.swift` `broadcastNotes`、`Sources/App/DocTabModel.swift`（`$noteTypes`）。
- JS：`spike/wire.js`（同上）。
- 安卓：`pad/WireCodec.kt`（`decodeNotesTail`，`Msg.Notes` 多一个 `types: Map<大写 typeId, NoteLook>`）、`pad/MacClient.kt`（`onNotes(list, types)`）、
  `pad/PadActivity.kt` `onNotes`（`setNoteTypes` + `local/NoteTypeIcons.resolve`，同模式1；类型没变不重建图标）。图钉落位 / 画法全在 `shared/PageCanvasView`，两模式共用，没改。
- 测试：canonical 表末尾加 #127（有类型的选区批注 + 没类型的点注解）；Swift 界面测试 `WireCodecTests`（原 `spike/wire-codec-test.swift`）、`spike/wire-cross-test.js`、安卓 `WireCodecTest.decodeNotesTail`
  都测了「去掉尾部 = 老格式照样解」「尾部前面那段与老格式字节相同」「尾部残缺不连累列表」。

### 10.4 还没对齐的

- ~~Mac 上手动拖过的图钉（`pin`）与笔记卡片的位置大小（`card`）线上没有~~ —— 2026-12-24 加了第二段尾部，见 §10.5。
- 类型找不到时：Mac / 模式2 画通用灰，模式1 画暖黄（模式1 `noteTypeRgb` 查不到回落暖黄），是模式1 原有的小差异，本次没动。

### 10.5 第二段尾部：手动摆过的图钉与卡片（2026-12-24 实现）

补的是 §10.4 第一条（`TODO.md`「真 Bug」里的「模式2 不认笔记卡片的手动位置与大小」、A2′、4′ 的图钉那半句）：同一条笔记在 Mac 上把卡片摆到左边、把图钉拖开，
模式2 平板上仍按自动位置画。

- **格式**（`PROTOCOL.md §4.2`）：第一段尾部之后再接 `n ×( u8 flags, f32 pinX, f32 pinY, f32 dx, f32 dy, f32 w, f32 h )`，每条定长 25 字节、与列表同序。
  定长是为了「够不够 n 条」一眼能判：不够 = 没有或残缺，整段不认。flags 标出哪几格有效（图钉 / 卡片 / 卡片的宽 / 卡片的高）。
- **兼容**：同 §10.1 的道理——已经发出去的平板只读到第一段就停（实测：新向量 #128 去掉第二段后的字节 = 不带 `pin` / `card` 编出来的字节）；
  老 Mac 不发第二段 = 平板照自动位置画。两边不用同时升级。
- **Mac**：`AppModel.broadcastNotes` 把 `TextNote.pin` / `card` 放进对象；`PadNotesState` 本来就比整条 `TextNote`，拖图钉 / 摆卡片后会重发。
- **安卓**：`pad/WireCodec.decodeNotesPlaced` 填进 `TextNote.pin` / `card`；画法在 `shared/PageCanvasView`、`NoteBubbleGeom`，模式1 早就在用，没改。
  模式2 只显示，不能在平板上拖（拖要另加上行消息）。
- **测试**：canonical 表末尾加 #128（图钉拖过 + 卡片只给宽；只挪卡片、宽高都给；没动过）。Swift `WireCodecTests`、`spike/wire-cross-test.js`（JS 与 Swift 逐字节相同）、
  安卓 `WireCodecTest.decodeNotesPlacedTail` 都测了「解得出」「去掉第二段 = 只有第一段的帧」「第二段残缺不连累第一段」。
- **还没看的**：真机上卡片位置对不对、图片笔记的卡片（`ImageNote.card`，走的是另一条消息，没带）。

## 11. 换文档不再重置：打开过的文档留着状态（2026-12-24 写方案并实现，用户定按显示身份认；待真机看）

`TODO.md` 第 1 条。用户 2026-09-07 定的方向：「本质上是要在安卓做多 tab 的共存，打开过的 tab 只是隐藏了，而不是被移除了」。

### 11.1 现在为什么闪（对着代码核对过）

换文档时 Mac 依次发 `layout`、`viewport`（force）、`strokes`、`notes`、`marks`、`canvas` 等。平板收到 `layout`：

1. `PadView.setLayout` 发现 `v` 变了 → `PageCanvasView.setPages(reset = true)`：清笔迹、乐观笔、笔迹几何缓存、手上的页图、在途请求，**滚动归零、缩放归 1**。
2. 于是先画出新文档的**第 1 页顶部**，没有笔迹；等 `viewport` 到了跳到原位，等 `strokes` 到了笔迹才出来。页图在 `PageFetcher` 的内存缓存里也照闪——闪的是位置和笔迹，不是页图。
3. 文字笔记在 `reset` 里刻意不清（清了会闪空），所以新文档上会短暂留着**上一篇的图钉**，等 `notes` 到了才换掉。高亮标记、草稿纸图钉同理。
4. Mac 那边 `pushCurrentViewport` 在「第 1 页顶部」时不发 `viewport`（平板反正刚归零）。

### 11.2 做法：一块画布、每篇文档一只状态袋

不做成每篇一个 `PadView`（`PadActivity` 里两百多处直接用 `padView`，拆开是大改）。一块画布，换文档时把走的那篇的状态装袋、把来的那篇的袋子倒回来：

- **袋子里装**：滚动位置、缩放、笔迹表、文字笔记、高亮标记、画板模式的开关与页边宽度（`TODO.md` 点名要带：页边宽度是逐文档的）。
- **不装**：页图（仍归 `PageFetcher` 按字节上限管，倒回来时照常去要，命中内存缓存当拍就有）；草稿纸本身的状态（纸归 Mac 说了算）；环形盘、长按环这类瞬时状态；
  草稿纸图钉（Mac 换文档后不保证重发 `scratchpads`，倒回旧的可能一直不被纠正，照旧留着等 Mac 的）；笔记类型的颜色与图标（工作区一级的，不随文档换）。
  笔迹、笔记、标记、页边宽度敢倒回，是因为 Mac 换文档时在 `layout` **之后**一定各重发一遍（`AppModel.pushStrokesIfDocChanged`），旧的只会显示一瞬。
- **时机**：`setLayout` 发现 `v` 变了 → 当前状态装进走的那篇的袋子 → `setPages(reset = true)` → 来的那篇有袋子、页数对得上就倒回来。之后 Mac 的 `viewport` / `strokes` / `notes` / `canvas` 照旧到、照旧覆盖——袋子只管「Mac 的消息到之前先画什么」。
- **保几只**：最近 3 篇（同模式1 的保活数），多了丢最久没用的；断开连接、退出时全丢。笔迹表是引用不是位图，三只袋子的内存可以忽略。
- **不回报位置**：倒回滚动位置不算用户滚动，不发 `scroll`（平板回报只在手势里发，`PageCanvasView` 第 2632 行那一处），不会把 Mac 带着走。
- **Mac 要配一处**：换文档后的那次 `pushCurrentViewport` 不管在不在第 1 页顶部都发。否则 Mac 上那篇后来滚回了顶部，平板却停在袋子里记的旧位置。老 Mac 不发时平板停在袋子的位置，不比现在差。
- **会看到的副作用**：一篇文档在后台时 Mac 上改了它的笔迹，切回来会先画袋子里的旧笔迹、一瞬后换成新的。比现在「先空白再出现」轻。

### 11.3 待用户定：袋子按什么认文档

`TODO.md` 写的是「按 **sessionID** 存状态袋，Mac 那边关掉窗口时连带丢弃」。核对代码后发现这个前提现在不成立：

- `layout` 里的 `docId` / `v` 是**显示身份**（内容哈希，开了扫描页对齐时带戳），不是窗口会话的编号；会话编号只在 `docs` 里（列表 + 当前选中）。
- `docs` 与 `layout` 两条广播的先后没有保证（`PadActivity.rebuildTabs` 的注释里记着这个坑），收到 `layout` 时手上的「当前选中」可能还是上一篇。

两条路：

| | 甲：按显示身份 `v` 认 | 乙：给 `layout` 加会话编号 |
|---|---|---|
| 协议 | 不动 | `layout` 末尾加一个可选的 `str session`（尾部可选规则，新旧互不出错） |
| 认得准不准 | 同一篇文档开在两扇窗里时共用一只袋子（这时 `v` 不变，本来就不重置、不闪） | 一扇窗一只，精确 |
| 窗口关了怎么丢 | 丢不到点上，靠「只留 3 只 + 断开全丢」 | `docs` 里没有的会话，袋子跟着丢 |
| 两端发版 | 只发安卓（外加 11.2 那一处 Mac 小改，可晚发） | Mac 与安卓都要发；老 Mac 不带编号时退回甲 |

我的建议是**甲**：用户看得到的效果两条路一样，甲不动协议、只发安卓就见效；乙多出来的是「窗口一关袋子立刻丢」，对三只袋子、几乎不占内存的量级没有实际差别。

**用户 2026-12-24 定：甲，按文档的显示身份存状态。**

### 11.4 代码落点（2026-12-24）

- `shared/PageCanvasView`：`DocState`（一篇文档在画布上的样子）、`captureDocState()`、`setPages(count, pages, reset, restore)`——`reset` 清完马上按 `restore` 摆回去，页数对不上不认；
  页边宽度只设字段（同 `presetCanvas`），滚动位置按原值走、由 `onGeomChanged` 统一夹进范围。真源还没认的乐观笔不装。
- `pad/PadView.setLayout`：`v` 变了 → 走的那篇装进 `docStates[旧 v]`、来的那篇取出来用掉；只留最近 `DOC_STATES_KEEP = 3` 篇；`dropDocStates()` 全丢。
- `pad/PadActivity.onDisconnected`：断开时 `dropDocStates()`。
- Mac `AppModel.pushCurrentViewport`：在第 1 页顶部也照发（原先不发）。

### 11.5 怎么验

- 插桩测试 `PadDocStateTest`（不用连 Mac，4 条，2026-12-24 在模拟器上通过）：文档 A 滚到第 5 页、放大、给笔迹 / 笔记 / 标记 / 页边 → 换到 B → 换回 A，
  **当拍**（不等任何后续消息）位置、缩放、笔迹、笔记、标记、页边宽度都是 A 走之前的；没来过的文档是第 1 页顶；页数对不上的不认；`PadView` 只留最近 3 篇、断开全丢；之后 Mac 的位置照旧覆盖。
- 真机（`ANDROID-STANDALONE-PLAN.md §11.1` 第 73 条）：连着 Mac 来回切两篇，不再先闪到第 1 页；Mac 上把后台那篇滚到别处再切回来，平板落在 Mac 的新位置。
