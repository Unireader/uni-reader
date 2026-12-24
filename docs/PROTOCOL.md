# UniReader 通信协议（二进制线格式 v1）

> Mac ↔ 平板（安卓输入板）之间的**唯一线格式契约**。
> 实现必须字节级一致：Swift `Sources/Server/WireCodec.swift`、Kotlin（安卓 `WireCodec.kt`）。
> 改这里 = 改两端 + 界面测试 `WireCodecTests`（原 `spike/wire-codec-test.swift`） + `spike/wire-cross-test.js`（JS 版 `spike/wire.js` 只给 node 测试用）。
>
> ⚠️ **浏览器采集页 2026-10-30 已删除**（App 不再带网页）。下文凡写「采集页」「JS」「浏览器」的地方是历史设计记录，
> 线格式本身不变；浏览器那条路（只走 WS、不走 UDP）现在没有客户端了。
>
> **§9 是另一份契约**：App（Mac / 安卓模式1）↔ UniReader 服务器的同步线格式（HTTP 体，Swift / Kotlin 两份实现，向量 `spike/sync-wire-vectors.txt`）。

## 目录与现状（2026-12-01 核对，2026-12-10 再核对一次）

- §0~§3：为什么用二进制、传输与分帧（WebSocket 可靠通道 + UDP 实时上行）、字节序与原语、帧结构与 opcode 表（`0x01`~`0x64`，共 75 个）。
- §4：各消息 payload 布局：§4.1 握手 / 心跳 / 控制，§4.2 Mac→平板状态下发，§4.3 平板→Mac 实时流，§4.4 草稿纸，§4.8 画板笔记，§4.9 习题，§4.10 Markdown 笔记阅读，§4.11 高亮与选区批注标记（没有 §4.5~§4.7，编号照旧不动）。
- §5 兼容与版本；§6 UDP 传输头；§7 一致性验证（向量与跨端测试）；§8 局域网发现（`_unireader._tcp`，不走线格式）。
- §9 是另一份契约：App ↔ UniReader 服务器的同步线格式（HTTP 体）：§9.1 原语，§9.2 push / pull 消息，§9.3 行 id 与同步哪些表，§9.4 服务器发现，§9.5 笔记文件，§9.6 长轮询 `wait`，§9.7 块向量，§9.8 网页文件。
- 实现：Swift `Sources/Server/WireCodec.swift`（§1~§8）、`Packages/UniReaderKit/Sources/UniSync/SyncWire.swift` + `SyncVecWire.swift`（§9，App 与服务器都依赖 `UniSync` 模块）；安卓 `pad/WireCodec.kt`、`local/server/SyncWire.kt`。向量：`spike/wire-vectors-swift.txt`、`spike/sync-wire-vectors.txt`。
- 2026-12-01 核对：opcode 表 75 项与 Swift `Op`、安卓 `OP_*` 的编号和名字完全一致；§4.10 / §4.11 与 §9.2 / §9.7 的字段顺序抽查与两端编解码一致，未发现不一致。
- 状态：§1~§8 是模式2 输入板的线格式；浏览器采集页已删除，文中「JS / 浏览器」是历史记录。

---

## 0. 为什么是二进制

原 JSON-over-WebSocket 的问题：高频 `ink/erase/scroll/hover` 每点一串 `[[x,y,p],…]` 文本，解析开销与带宽都浪费；浮点转字符串来回丢精度；`JSON.parse` 每帧建对象。二进制定长打包后：ink 每点 12 字节固定、无解析歧义、精度由 f32 明确界定。

**设计原则：换序列化器、不换对象模型。** Mac 端 `AppModel`/`handleInk`/各 `broadcast*` 仍在 `[String:Any]` 上工作；平板端 `capture.html` 逻辑不动。只有两个咽喉换掉 JSON：
- Swift：`LANServer.rawSend`（发）/ `receiveWS`（收）。
- JS：`send()`（发）/ `ws.onmessage`（收）。
编解码器保证「解出来的对象」与旧 JSON 解出来的**形状完全一致**，故上层零改动。

## 1. 传输与分帧

- **WebSocket（可靠，全客户端）**：opcode 从 `.text` 改为 `.binary`；`ws.binaryType = "arraybuffer"`。一个 WS 二进制消息 = 一个协议帧（WS 自带消息边界，帧内**不需要**长度前缀）。
- **UDP（仅原生客户端，RT 上行）**：一个 UDP 数据报 = `[传输头][帧本体]`，传输头带 session id + 单调 seq（自管乱序/丢弃/轻量重传），格式见 §6。浏览器用不了原生 UDP，永远走 WS。WS 与 UDP 复用同一套帧本体（§4）。

握手（`auth`/`authOK`/`authFail`）与所有**控制类**消息永远走可靠通道；只有高频实时流（§4.3 标注 `RT`）在 UDP 阶段可改走 UDP。

## 2. 字节序与原语

**全部多字节小端（little-endian）**——Mac/安卓/JS TypedArray 硬件都是小端，免字节交换。

| 原语 | 布局 | 说明 |
|---|---|---|
| `u8` | 1 字节 | |
| `u16` | 2 字节 LE | 计数/下标 |
| `u32` | 4 字节 LE | 页号、版本、seq |
| `f32` | 4 字节 IEEE754 LE | 归一化坐标(0~1)、压感、页宽高比例、frac、宽度、alpha |
| `f64` | 8 字节 IEEE754 LE | 时间戳（`Date.now()` ~1.7e12、`performance.now()`）|
| `str` | `u16 len` + `len` 字节 UTF-8 | 最长 65535 字节 |
| `pt2` | `f32 x` + `f32 y` | 擦除/探针点（归一化，无压感）|
| `pt3` | `f32 x` + `f32 y` + `f32 pressure` | 笔迹点（归一化 + 压感）|
| `pen` | `u8 r`+`u8 g`+`u8 b`+`f32 a`+`f32 w`+`u8 brush` | 12 字节。r/g/b 0~255，a 0~1，w 线宽，brush 见下 |

**brush（笔头类型）u8**：`0=ballpoint 1=fountain 2=marker 3=pencil`，越界回退 0。
**mode（工具模式）u8**：`0=note 1=erase 2=page 3=lasso`（`lasso`=框选移动，2026-07-27 新增）。
**phase（阶段）u8**：`0=begin 1=move 2=end`。
**dir（翻页方向）u8**：`0=prev 1=next`。

`pen` 的颜色在对象模型里仍是 CSS 串 `rgba(r,g,b,a)`（Mac 端 `InkColor.parse` 消费、JS 端 canvas 消费）；编码时**解析成 r/g/b/a 打包**，解码时**重建 CSS 串**。故上层永远只见 CSS 串。

## 3. 帧结构

```
[u8 opcode][payload...]
```

opcode 单字节，全局唯一（收发同用一张表；某 opcode 由哪端发是约定，不冲突）。

### opcode 表

| opcode | 名称 | 方向 | 通道 |
|---|---|---|---|
| `0x01` | auth | C→S | 可靠 |
| `0x02` | authOK | S→C | 可靠 |
| `0x03` | authFail | S→C | 可靠 |
| `0x10` | ping | C→S | 可靠 |
| `0x11` | pong | S→C | 可靠 |
| `0x12` | latency | C→S | 可靠 |
| `0x20` | selectDoc | C→S | 可靠 |
| `0x21` | pageTurn | C→S | 可靠 |
| `0x22` | mode | 双向 | 可靠 |
| `0x23` | pen | 双向 | 可靠 |
| `0x24` | textNote | C→S | 可靠 |
| `0x25` | penset | C→S | 可靠 |
| `0x26` | layerSelect | C→S | 可靠 |
| `0x27` | layerVisible | C→S | 可靠 |
| `0x28` | layerAdd | C→S | 可靠 |
| `0x29` | gotoPage | C→S | 可靠 |
| `0x2A` | openDoc | C→S | 可靠 |
| `0x2B` | scratchOpen | C→S | 可靠 |
| `0x2C` | scratchAdd | C→S | 可靠 |
| `0x2D` | scratchPaper | C→S | 可靠 |
| `0x2E` | scratchMove | C→S | 可靠 |
| `0x2F` | scratchPageShow | C→S | 可靠 |
| `0x30` | page | S→C | 可靠 |
| `0x31` | layout | S→C | 可靠 |
| `0x32` | viewport | S→C | 可靠 |
| `0x33` | docs | S→C | 可靠 |
| `0x34` | pens | S→C | 可靠 |
| `0x35` | inkCancel | S→C | 可靠 |
| `0x36` | strokes | S→C | 可靠 |
| `0x37` | radial | S→C | 可靠 |
| `0x38` | pressRing | S→C | 可靠 |
| `0x39` | notes | S→C | 可靠 |
| `0x3A` | layers | S→C | 可靠 |
| `0x3B` | library | S→C | 可靠 |
| `0x3C` | toc | S→C | 可靠 |
| `0x3D` | scratchpads | S→C | 可靠 |
| `0x3E` | scratchStrokes | S→C | 可靠 |
| `0x3F` | noteNew | S→C | 可靠 |
| `0x40` | scroll | C→S | **RT** |
| `0x41` | hover | C→S | **RT** |
| `0x42` | ink | C→S | **RT** |
| `0x43` | erase | C→S | **RT** |
| `0x44` | probe | C→S | **RT** |
| `0x45` | padGeom | C→S | 可靠 |
| `0x46` | eraser | 双向 | 可靠 |
| `0x47` | lassoMove | C→S | 可靠 |
| `0x48` | scratchDelete | C→S | 可靠 |
| `0x49` | scratchRename | C→S | 可靠 |
| `0x4A` | lassoScale | C→S | 可靠 |
| `0x4B` | canvas | 双向 | 可靠 |
| `0x4C` | strokesAppend | S→C | 可靠 |
| `0x4D` | bookmarks | S→C | 可靠 |
| `0x4E` | bookmarkEdit | C→S | 可靠 |
| `0x4F` | undo | C→S | 可靠 |
| `0x50` | nack | S→C | 可靠 |
| `0x51` | clip | C→S | 可靠 |
| `0x52` | boards | S→C | 可靠 |
| `0x53` | boardOpen | C→S | 可靠 |
| `0x54` | boardAdd | C→S | 可靠 |
| `0x55` | boardImages | S→C | 可靠 |
| `0x56` | boardPages | S→C | 可靠 |
| `0x57` | boardPageAdd | C→S | 可靠 |
| `0x58` | boardPageTemplate | C→S | 可靠 |
| `0x59` | lock | 双向 | 可靠 |
| `0x5A` | relInk | 双向 | 可靠 |
| `0x5B` | boardViewport | 双向 | 可靠 |
| `0x5C` | boardScroll | 双向 | C→S 实时不保证送达（同 `scroll`）/ S→C 可靠 |
| `0x5D` | scratchStrokesAppend | S→C | 可靠 |
| `0x5E` | exGroups | S→C | 可靠 |
| `0x5F` | exOpen | C→S | 可靠 |
| `0x60` | exDeck | S→C | 可靠 |
| `0x61` | exIndex | 双向 | 可靠 |
| `0x62` | exAct | C→S | 可靠 |
| `0x63` | mdNote | S→C | 可靠 |
| `0x64` | marks | S→C | 可靠 |

（`C`=客户端/平板，`S`=服务端/Mac。`RT`=高频实时流，UDP 阶段可改走 UDP。）

## 4. 各消息 payload 布局

### 4.1 握手 / 心跳 / 控制（可靠）

| opcode | payload | 对象形状 |
|---|---|---|
| `auth` | `str token` | `{type:"auth", token}` |
| `authOK` | `u32 session` · `u16 udpPort` | `{type:"authOK", session, udpPort}`（UDP 会话号 + Mac UDP 端口；浏览器忽略。解码兼容空 payload → 0）|
| `authFail` | 空 | `{type:"authFail"}` |
| `ping` | `f64 t` | `{type:"ping", t}`（`t=Date.now()`）|
| `pong` | `f64 t` | `{type:"pong", t}`（回显 ping 的 t）|
| `latency` | `f32 ms` | `{type:"latency", ms}` |
| `selectDoc` | `str id` | `{type:"selectDoc", id}`（UUID 串或 ""）|
| `pageTurn` | `u8 dir` | `{type:"pageTurn", dir}`（"prev"/"next"）|
| `gotoPage` | `u32 page` · **可选** `f32 frac` | `{type:"gotoPage", page, frac}`（0-based 目标页号，平板输入的是 1-based，本地转 0 后上行）|
| `openDoc` | `str docId` | `{type:"openDoc", id}`（**库** docId，见 `library`）|
| `scratchOpen` | `u16 index` | `{type:"scratchOpen", index}`（开第几张草稿纸；`0xFFFF` = 关闭，对象里 `-1`）|
| `scratchAdd` | `u32 page` · `f32 nx` · `f32 ny` | `{type:"scratchAdd", page, nx, ny}`（在该页该处新建一张并打开）|
| `scratchPaper` | `u16 index` · `u8 r` · `u8 g` · `u8 b` · `f32 a` · `u8 pattern` | `{type:"scratchPaper", index, bg, pattern}`（改第几张纸的纸样）|
| `scratchMove` | `u16 index` · `f32 nx` · `f32 ny` | `{type:"scratchMove", index, nx, ny}`（把第几张纸的图钉锚点挪到**同页内**该处，页不变）|
| `scratchPageShow` | `u16 index` · `u8 show` | `{type:"scratchPageShow", index, show}`（第几张纸要不要在纸上垫它锚定的那一页，见 §4.4）|
| `scratchDelete` | `u16 index` | `{type:"scratchDelete", index}`（删第几张纸，连同纸上笔迹）|
| `scratchRename` | `u16 index` · `str title` | `{type:"scratchRename", index, title}`（改第几张纸的名字；空串 = 回到「草稿纸 N」兜底名）|
| `mode` | `u8 mode` | `{type:"mode", mode}`（"note"/"erase"/"page"）|
| `pen` | `u16 index` | `{type:"pen", index}` |
| `penset` | `u16 active` · `u16 n` · `n × pen` | `{type:"penset", list:[{color,w,t}], active}`（布局与 `pens` 相同）|
| `eraser` | `f32 size` · `u8 mode` · `u8 ring` | `{type:"eraser", size, mode, ring}` |
| `lock` | `u8 on` | `{type:"lock", on}`（书写锁定，`0/1`）|
| `relInk` | `u8 on` | `{type:"relInk", on}`（相对粗细模式，`0/1`）|
| `textNote` | `str id` · `u8 op` · `u32 page` · `f32 nx` · `f32 ny` · `str text` · `u8 display` | `{type:"textNote", id, op, page, nx, ny, text, display}` |
| `bookmarkEdit` | `u8 op` · `str id` · `u32 page` · `f32 frac` · `str title` | `{type:"bookmarkEdit", op, id, page, frac, title}`（`op` 0=add 1=rename 2=delete；见 `bookmarks`）|
| `padGeom` | `f32 pageW` | `{type:"padGeom", pageW}` |
| `layerSelect` | `u16 index` | `{type:"layerSelect", index}` |
| `layerVisible` | `u16 index` · `u8 visible` | `{type:"layerVisible", index, visible}` |
| `layerAdd` | 空 | `{type:"layerAdd"}` |
| `lassoMove` | `u32 page` · `f32 x0` · `f32 y0` · `f32 x1` · `f32 y1` · `f32 dx` · `f32 dy` · 〔可选〕`u16 n` · n×(`f32 x` `f32 y`) | `{type:"lassoMove", page, x0, y0, x1, y1, dx, dy, poly?}` |
| `lassoScale` | `u32 page` · `f32 x0` · `f32 y0` · `f32 x1` · `f32 y1` · `f32 ax` · `f32 ay` · `f32 sx` · `f32 sy` · 〔可选〕`u16 n` · n×(`f32 x` `f32 y`) | `{type:"lassoScale", page, x0, y0, x1, y1, ax, ay, sx, sy, poly?}` |
| `undo` | `u8 redo` | `{type:"undo", redo}`（`0` 撤销 / `1` 重做）|
| `clip` | `u8 op` · `u32 page` · `f32 nx` · `f32 ny` · 〔可选〕`u16 n` · n×(`f32 x` `f32 y`) | `{type:"clip", op, page, nx, ny, poly?}`（`op`：`0=copy 1=cut 2=paste`）|

`textNote`（平板自由文字笔记，C→S）：`op` u8 `0=upsert 1=delete`。`id` 由平板生成（UUID 串），
Mac 按 id upsert/删除文档的文字注解（kind=0 点注解：零尺寸 anchor=落点、无 quote/rects）；
**空文本 upsert 视为 delete**（对齐 Mac 端丢弃空点注解的语义）。坐标为页内归一化（与 ink 同系）。
文本内容丢不得，永远走可靠通道。

`display` u8（2026-08-27 加）= **这条笔记的正文在页面上怎么展开**：`0=点击 1=悬停 2=始终`
（**只许尾部追加**新态；未知值各端一律回落 0）。它是**笔记自己的属性**、跟着笔记落库
（Mac payload 的 `display` 键，值是同义小写串 `tap`/`hover`/`always`；旧笔记无此键 = 0，零迁移），
所以 upsert 时和正文一起改：Mac `applyTextNote` 收到就写进 `TextNote.display`。
`delete` 帧照样带这个字节（定长），值无意义。
**「哪几条此刻正展开着」不上线**——那是各端自己的瞬态显示状态（同缩放/滚动的口径），
Mac 上点开的气泡不会跟着同步到平板。
悬停模式在触摸端由**笔悬停**触发；纯手指的设备退化成点击展开（各端本地决定，不改线格式）。

`padGeom`：平板上报**自己**当前的内容页宽（CSS px，= 页在平板屏幕上的显示宽度）。Mac 端环形选笔盘的
「中心取消区半径」「长按位移阈值」都是**平板屏幕上的物理尺度**，必须用平板页宽把归一化位移换算成
平板 px——用 Mac 阅读区页宽换算会让选择手感随任一端缩放而漂移。平板在布局/缩放变化时发（值变才发）。

`penset`（平板改笔宽后上行，C→S）：payload 布局与 `pens` 完全相同（`active` = 平板当前笔下标）。
线上不带 id/name，Mac **按下标对齐**写回 `app.pens` 的 color/width/type；数目不符说明两端列表版本错位，
整包丢弃。写回触发 `pens` 的 didSet 自动落盘并 `broadcastPens` 全端对齐（平板会收到自己改动经 Mac 确认后的回声）。

`eraser`（橡皮设置，双向）：`size` = **归一化半径**（页宽比，默认 0.02；直径 = 2×size，与 `InkEdit.erase`/
`InkEdit.splitStroke` 的命中半径同义）；`mode` u8 `0=整笔 1=局部`（默认 1：整笔=任一点命中即删整条，
局部=剔除命中点、剩余连续段各成新笔画）；`ring` u8 `0=关 1=开`（默认 1：笔尖/光标处的橡皮尺寸圆环）。
C→S：平板改橡皮设置；S→C：Mac 侧变更（或新客户端接入补发）时下发同步。

`lock`（书写锁定，双向，同 `eraser` 一个 opcode 两个方向都用）：锁定后只能在「当前这支笔 ↔ 橡皮」之间来回——
两端各自拦下换别的笔、切翻页/框选等其它模式（所以锁定期间不会有换笔的 `pen` 或切到别的档的 `mode` 上下行）；
Mac 判定的长按环形盘只剩「当前笔 + 橡皮」两个扇区（`radial` 消息里 `items` 自然变短，线格式不用改）。
Mac 与 pad 各有一颗按钮，同一把锁，双向同步（回声抑制同 `eraser`）。

`relInk`（相对粗细模式，双向，同 `lock` 的同步方式）：开着时落笔那一刻按**落笔那一端自己的当前缩放**把预设粗细
折算细（`w / zoom`），放大写的字缩回原尺寸看就是当初视觉粗细的缩影。**折算在 pad 上做**：pad 知道自己的缩放
（页内 / 草稿纸 / 画板各自的视口），`ink begin`、草稿纸笔迹上行的 `pen.w` 已是折算后的值，Mac 原样用、不再折算。
这条消息只负责两端的开关同步；Mac 本机落笔按 Mac 自己的缩放折算。

`layerSelect`/`layerVisible`/`layerAdd`（多层笔迹，平板发起，全部 C→S）：图层的增删改全部由 Mac 判定，
平板只发「请求」，Mac 执行后照旧广播 `layers`（§4.2）把权威状态推下来——与 `pen`（切换）/`penset`
（改值）之于 `pens` 是同一套「请求 + 权威回推」惯例，只是这里拆成三条各司其职的小消息而非复用
`penset` 那种整表覆盖（图层要支持**新增**，`penset` 按下标对齐、数目不符即整包丢弃的设计天生做不到这点，
见 `penset` 说明）。`layerSelect.index`/`layerVisible.index` 都是 `layers` 列表里的下标（不是图层 id，
两端按下标对齐，同 `pen`/`penset`）；`layerAdd` 空 payload，新图层的名字/颜色/顺序由 Mac 决定
（`InkLayer.next(after:)`），追加后立即设为当前作画图层。

`lassoMove`（框选移动提交，平板发起，C→S）：`mode=lasso` 下平板本地用与 Mac 端
`LassoRegion` / `InkSelection`（`UniCore/Ink/`，Mac 本机框选与平板这条路共用）同一套算法对本地镜像的
`strokes`/`notes` 做框选判定与拖动 ghost 预览，这一步**纯本地、不上行**（同 `eraseHit` 先例：
命中算法客户端复刻一份，只为即时回显）；只有松手提交移动时才发这一条：`x0,y0,x1,y1` = 框选
区域的包围盒（页内归一化，`min≤max`），`dx,dy` = 拖动位移（页内归一化，可为负）。Mac 收到后
**不信任平板的本地判定结果**，而是用同一套命中算法在自己的真源 `session.strokes`/`textNotes`
上重新框选、`InkSelection.translate` 刚性平移命中项（位移先整体夹进可写区间）、持久化，再 `broadcastStrokes`/
`broadcastNotes` 把结果镜像回所有客户端——与 `erase`（平板发点、Mac 用真源做 `InkEdit.erase`）是
同一套「客户端乐观预览 + 服务端复判执行」惯例，规避了 `strokes`/`notes` 线上不带稳定 id、
平板无法直接引用具体某条笔迹/注解的问题。

**尾部可选多边形**（同 `gotoPage.frac` 先例，缺省 = 老形态字节不变）：自由框选（2026-08-17 起，
三端框选一律为不规则路径而非矩形）时，平板把框选路径逐点附上——`u16 n` + n 个 (`f32 x`,`f32 y`)
页内归一化点（n≥3，首尾自动闭合；JSON 形态为扁平数组 `poly:[x0,y0,x1,y1,…]`）。有尾部时 Mac 按
**多边形命中**复判（笔迹任一点落多边形内、注解 anchor 中心落多边形内，射线法）；无尾部则按 `x0..y1`
矩形命中（兼容老客户端）。解析与命中都在 `LassoRegion`，Mac 本机框选松手时也用它——安卓模式 1 与平板本地预览
是同一算法的 Kotlin 版，改动必须几端同步。

`lassoScale`（框选缩放提交，平板发起，C→S，2026-08-17 新增）：与 `lassoMove` 同一套
「客户端乐观预览 + 服务端复判执行」惯例，提交的是缩放而非平移：`ax,ay` = 缩放锚点（被拖手柄的
对侧手柄，页内归一化；角手柄默认等比、边中点手柄单轴——这个交互约束只影响客户端怎么算
`sx,sy`，线上不体现），`sx,sy` = 按轴缩放比（正数，客户端 clamp 0.05...20）。Mac 复判命中后
`InkEdit.scaled`（点集绕锚点按轴缩放 + clamp 0...1、线宽 ×√(sx·sy)、注解 anchor/rects 同缩放）、
持久化、镜像回所有客户端。多边形尾部语义与 `lassoMove` 完全相同。

`undo`（撤销/重做，平板发起，C→S，2026-09-02 新增）：`redo=0` 撤销、`1` 重做。**撤销栈只有 Mac 一份**
（`InkUndoStack`，页内笔迹一条、草稿纸一条，按「此刻开着哪张画布」自动选），平板只是一个按钮：
发这一帧 → Mac 撤/重做一步 → 照常 `strokes`/`notes`/`scratchStrokes` 全量镜像回来。
平板本地不留栈、不做乐观预览——撤销要么整步成立要么不动，没有中间态可预览，而抢先撤了再被真源纠正
是最难看的一种闪烁。栈是**瞬态**的：Mac 换文档即清，平板刷新/重连不影响它。

`clip`（剪切/复制/粘贴，平板发起，C→S，2026-09-02 新增）：`op` u8 `0=copy 1=cut 2=paste`。
剪贴板是 **Mac 的系统剪贴板**（`NSPasteboard` 自有类型），不在线上传数据——于是平板复制的东西
可以在 Mac 上粘、也可以粘进另一篇文档，跨端共用同一份剪贴板。
 · `copy`/`cut`：`page` + **尾部多边形** = 要复制的选区（语义与 `lassoMove` 逐字相同，Mac 同样
   **不信任平板的本地判定**，用真源复判命中）；`nx,ny` 无意义，编 0。`cut` 复判后连带删除并入撤销栈。
 · `paste`：`page` + `nx,ny` = 落点（页内归一化，剪贴板内容的包围盒**中心**对齐到这一点），无多边形尾部。
   Mac 按目标页夹取位移（刚性平移，撞页边只停住不压扁）、写进真源、镜像回来。
   剪贴板为空或装的不是笔迹时**什么都不做**（不回帧；平板那个按钮本就是常亮的，见下）。
**平板不知道 Mac 剪贴板里有没有东西**——为此再加一条 S→C 广播不值当（系统剪贴板随时可能被别的 app
改掉，同步了也会立刻过期），所以平板的「粘贴」按钮常亮，点了没内容就是个空操作。

`gotoPage` 的 `frac`（**尾部可选 f32**，同 `ink begin` 的 `flags` 先例）：目标页内的纵向归一化位置，
语义与 `viewport.frac`/`scroll.frac` 完全一致（0=页顶）。**缺省或 0 时编码端一律省略这 4 字节**——
于是「只跳页」的老形态字节不变，老客户端与新 Mac、新客户端与老 Mac 都能对上。收到带 frac 的
`gotoPage`，Mac 走的是与自己点侧栏目录同一条 `origin:"toc"` 锚点路径（`emitAnchor`），跳完照例经
`viewport` 回推给所有客户端。目录跳转必须带 frac：章节标题常在页中部起，只跳页会落在上一节末尾。

`openDoc`（平板打开工作区里尚未打开的文档，C→S）：`docId` 是 `library`（§4.2）里的**库文档 id**。
Mac 收到后：该文档已在本工作区某个窗口打开 → 等价于 `selectDoc` 切到那个窗口；否则**新开一个 Mac 窗口**
装它（用户 2026-08-05 拍板：不就地顶掉当前窗口的文档，也不做「只在平板上换、Mac 不动」的隐藏会话），
并在新窗口的文档就位后把平板锁定跟随过去。工作区归属 = **平板当前跟随的那个会话所属的工作区**
（Mac 是窗口级工作区、多工作区并存，见 `REQUIREMENTS.md §8.1`）。

> ⚠️ **线上有三个互不相通的 id 空间，别混用**：
> `docs`(0x33)/`selectDoc`(0x20) 的 id = **窗口会话 id**（`DocSession.id`，一个窗口一个）；
> `library`(0x3B)/`openDoc`(0x2A) 的 id = **库文档 id**（`LibDocument.id`，SQLite 主键，跨窗口稳定）；
> `layout`(0x31) 的 `docId`/`v` 与 `toc`(0x3C) 的 `docId` = **内容哈希**（`DocSession.contentHash`，
> 同一文件的不同窗口相同）。平板判「这份目录是不是当前这本书的」只能用第三种。
>
> 🔴 **2026-09-17 起第三种精确地说是「显示身份」`DocSession.displayKey`**（`SCAN-ALIGN-PLAN.md §3.1 / §4`）：
> 没开扫描页对齐时 = 内容哈希（与从前逐字节相同）；开着时 = `<内容哈希>~a<8 位十六进制戳>`。
> `layout` 的 `docId`/`v`、`toc`/`bookmarks` 的 `docId` 一律用它。**客户端只拿它比相等、当页图缓存键，
> 不许解析、不许当成真哈希去算什么**——开关一切换它就变，平板的页图缓存自然换键、目录书签的核对照旧成立。

### 4.2 Mac→平板 状态下发（可靠）

| opcode | payload |
|---|---|
| `page` | `u32 v` · `u32 index` · `u32 count` · `f32 w` · `f32 h` |
| `layout` | `str docId` · `str v` · `u32 count` · `count ×(f32 w, f32 h)` |
| `viewport` | `u32 page` · `f32 frac` · `u32 seq` · `u8 force` |
| `docs` | `u8 following` · `str selected` · `u16 n` · `n ×(str id, str title, str ws)` |
| `pens` | `u16 active` · `u16 n` · `n × pen` |
| `inkCancel` | 空 |
| `strokes` | `u32 ackRel` · `u32 n` · `n ×( u32 page, pen, u16 m, m × pt3 )`。整表替换；list 是 **Mac 当前装载窗口**（实化范围 ± 几页，`INK-PAGING-PLAN.md §4.5`）的可见图层笔迹，**不保证全篇**——窗口随 Mac 滚动变化时整替一次，客户端视口始终在窗口之内 |
| `strokesAppend` | 与 `strokes` **逐字节相同**，只是语义是「追加」而非「整表替换」 |
| `radial` | `u8 open` · open=1 时续 `u32 page` · `f32 cx` · `f32 cy` · `u16 highlight` · `u16 n` · `n ×( u8 kind, pen )` |
| `pressRing` | `u8 on` · on=1 时续 `u32 page` · `f32 nx` · `f32 ny` |
| `notes`（可选尾部） | `u16 n` · `n ×( str id, u32 page, f32 nx, f32 ny, str text, u8 display )` · 可选尾部 `n ×( f32 aw, f32 ah, str typeId, u8 r, u8 g, u8 b, str icon )` · 可选第二段尾部 `n ×( u8 flags, f32 pinX, f32 pinY, f32 dx, f32 dy, f32 w, f32 h )` |
| `layers` | `u16 active` · `u16 n` · `n ×( u8 r, u8 g, u8 b, u8 visible, str name )` |
| `library` | `str wsName` · `u16 n` · `n ×( str id, str title, u8 open )` |
| `toc` | `str docId` · `u16 n` · `n ×( u8 depth, u8 hasPage, u32 page, f32 frac, str label )` |
| `bookmarks` | `str docId` · `u16 n` · `n ×( str id, u32 page, f32 frac, str title )` |
| `scratchpads` | `u16 open` · `u16 n` · `n ×( str id, str title, u32 page, f32 nx, f32 ny, u8 r, u8 g, u8 b, f32 a, u8 pattern, u8 showPage )` |
| `scratchStrokes` | `u32 ackRel` · `u32 n` · `n ×( pen, u16 m, m × pt3 )` |
| `scratchStrokesAppend` | 与 `scratchStrokes` **逐字节相同**，只是语义是「追加」而非「整表替换」 |
| `noteNew` | `u32 page` · `f32 nx` · `f32 ny` |
| `canvas` | `u8 on` · `f32 margin` |
| `nack` | `u16 n` · `n × u32 seq`（UDP REL 重传请求，见 §6；浏览器收到忽略）|

`canvas`（画板模式，v12 起）：页面**两侧的空白也是可书写区**，横向按笔迹「软边界」生长。
`margin` = **每侧**页边宽度，单位是**页宽的倍数**（0.5 = 每侧半个页宽；`on=0` 时编 0）。
**双向**（同 `mode`/`pen`/`eraser` 的先例）：C→S 是「请求切开关」，客户端**只有 `on` 有意义**、
`margin` 一律编 0（页边宽度轮不到客户端定）；Mac 执行后照旧广播权威值回来。

> **页边笔迹不是新的东西**：它仍是**页内笔迹**（`strokes`/`ink` 里那一套，归属那一页），
> 只是页内归一化 `x` 越出 `0…1`（单位还是页宽的倍数，`x=-0.5` = 页左边缘再往左半个页宽；
> `y` 永远还在 `0…1`，页边只横向延伸）。**故本条之外的线格式一个字节都没变**——
> 老客户端收到越界的 x 会把笔迹画到页外被裁掉，不崩、不丢数据。

内容宽 = `页宽 × (1 + 2×margin)`，页面居中其中。三端布局必须按同一个 `margin` 算，否则
「Mac 上写在公式右边、平板上写到了页面里」。**`margin` 由 Mac 单方面决定**（同 `radial`/`pressRing`
的「Mac 判定、平板照画」惯例）：Mac 按可见图层笔迹的最大横向越界量档位化（每档 0.5 页宽，
写到离边界不足 0.35 页宽就跳一档，上限 8），变了就重发本条。客户端**落笔中可以本地乐观跳档**
（同一组档位常数，避免等一个 RTT 才有地方下笔），Mac 的下发值一到即以它为准。

`radial`（环形选笔盘）：长按检测、扇区判定、选中提交**全部在 Mac**，这条只是把盘的状态镜像给平板去画
（平板不做任何判定）。`open=0` 时 payload 到此为止（收盘）。`highlight` = 当前指向的扇区下标，
`0xFFFF` = 无（指针在中心取消区）；解码后对象里是 `-1`。`kind` u8：`0=pen 1=erase 2=page 3=scratchAdd 4=textNote`
（**只许尾部追加**），`kind≠0` 的项 `pen` 字节为占位 0（保持定长）。扇区**整圆均分**，第 0 项中心在正上方（12 点）、顺时针排列。
`scratchAdd` = 盘心新建一张草稿纸并打开（与 `scratchAdd`(0x2C) 上行殊途同归，只是落点取盘心）；
`textNote` = Mac 提交后下发 `noteNew`（§4.2）让平板在盘心点开文字笔记编辑器。

`pressRing`（长按进度环，环形盘的前置动画）：同样是 Mac 判定、平板照画。落笔即 `on=1`（Mac 起 1s 定时），
判为在画（位移超阈值）/ 长按达成转成盘 / 抬笔，都发 `on=0`。**不下发时间戳**——平板收到 `on=1` 就用
本机时钟起计，两端的 300ms 起显示 / 1s 填满是各自硬编码的同一组常量（局域网 RTT 造成的几毫秒偏差不可察觉）。

对象形状（与旧 JSON 逐字段一致）：
- `page` → `{type:"page", v, index, count, w, h}`（方案 B 下平板忽略，仍编码）
- `layout` → `{type:"layout", docId, v, count, pages:[[w,h],…]}`
  （`docId`/`v` = 显示身份，见 §4.1 末尾那条；`pages` 是**页面尺寸**——开着扫描页对齐时是对齐后的 `(W, sh)`，
  与 `/page.png` 出的图、线上所有归一化坐标同一个口径。`page` 的 `w`/`h`、参考窗 `/docmeta` 的 `pages` 同理。）
- `viewport` → `{type:"viewport", page, frac, seq, force}`（`force` 布尔；`macScrolled` 走 seq、`pushCurrentViewport` 走 force=true）
- `docs` → `{type:"docs", list:[{id,title,ws},…], selected, following}`

  **`ws` = 那个窗口所属工作区的名字**（`DocSession.workspaceName`）。Mac 是**窗口级工作区、多工作区并存**
  （`REQUIREMENTS.md §8.1`），故这份列表天生就是跨工作区的混排——不带 `ws` 的话客户端根本分不出
  「这几个标签属于哪个工作区」，点过去工作区会凭空换掉（安卓模式2 的标签页栏 2026-09-06 之前就是这样）。
  客户端据此**按工作区分组**：只显示当前工作区那几篇，切工作区 = 对目标工作区的某一篇发 `selectDoc`。
  当前工作区 = `selected` 那一项的 `ws`（**别用 `library` 的 `wsName` 来分组**：两条广播的先后没有保证，
  同 `layout`/`toc` 那个坑）。窗口还没装上工作区时是空串。
- `pens` → `{type:"pens", list:[{color,w,t},…], active}`
- `strokes` → `{type:"strokes", ackRel, list:[{page, pen:{color,w,t}, pts:[[x,y,pressure],…]},…]}`

  **`ackRel` = 这份快照里已经体现了该客户端到哪个 REL 序号为止的输入**（§6 的 `seqRel`；
  `0` 表示不适用——没建 UDP 会话的客户端如浏览器，或还没收过任何 REL 包）。
  它按**收件人**逐连接填（`LANServer.rawSend`），因为每个客户端的可靠流进度各不相同。

  > ⚠️ **是「已应用到」，不是「已收到到」**（2026-08-28 修正，两者曾被当成一回事）。Mac 上收帧在
  > 网络队列、**应用**在主线程，中间隔一次 `DispatchQueue.main.async`；快照也是在主线程上建的。
  > 所以取值必须发生在**建快照的那一刻**（`LANServer.broadcast` 从主线程记账的 `appliedRel` 取，
  > 随消息带到发送队列），而不是发送时现取接收进度（`UDPTransport.ackRel`）。取错了就会出现
  > 「快照里还没有那一笔、`ackRel` 却已经盖过它」，客户端据此撤掉自己的乐观笔迹 = 刚写完的字闪一下；
  > 回推越大、发送队列越堵，窗口越宽（用户报「上一个字的笔画依次闪烁」的根因之一）。

  用途是让客户端分得清「这份快照含不含我刚发出去的输入」。`strokes` 是**全量镜像**，而 Mac 每收到
  一批擦除点就广播一次（`AppModel.inkErase`），于是擦除途中会连着回来一串**中途快照**，每份都比
  客户端本地的乐观状态旧。客户端照单全收的话，已擦掉的笔迹会被一份份恢复出来再擦掉
  （用户实测：「删掉了又出现，过一会才真的被删除」）。判据分两件事，**别混成一条**：

  - **擦除**：本端最后一帧 erase 的 `seqRel > ackRel` → 这份快照比本地旧，**整份丢弃**。
    （旧文档写的是「拿本端最后一个 `seqRel` 比」——那会把 ink move 也算进去，连续快写时
    每 8ms 就涨一次，快照于是一份都进不来，见下。）
  - **落墨**：**不丢弃**。落墨是纯追加，旧快照顶多是「少了最后几笔」——照常应用，再把
    `ackRel` 还没追上的那几笔乐观副本原样叠回去即可（各端逐条记下自己 `ink end` 帧的 `seqRel`）。

  > 这条判据同时替掉了客户端侧「按发出批数记账」那类**单边对账**——它靠猜「一批擦除恰好回一次广播」
  > 的隐含契约，还得配超时兜底，安卓端为此翻车两次（补丁史见 `ANDROID-STANDALONE-PLAN.md §9.9`）。
  > `ackRel` 单调递增且由真源侧给出，不需要兜底：它最终必然追上。
  >
  > **反面教材（2026-08-28 用户报）**：曾用「`ackRel >= 本端已发出的最后一个 seqRel` 才应用」
  > 这一条统管两件事。连续写字时 ink move 每 8ms 就是一个新 `seqRel`，回推路上必然又涨了好几个，
  > 判据于是**永远为假**、快照全被丢弃；乐观笔迹只能靠 3s 超时撤掉，屏幕上「上一个字的笔画依次闪烁」。
- `strokesAppend` → `{type:"strokesAppend", ackRel, list:[…]}`（2026-08-28 加）

  **payload 与 `strokes` 逐字节相同，语义换成「把这几条追加到你的镜像末尾」**，不是整表替换。

  为什么要有它：`strokes` 是全量镜像，而 Mac **每收一条 `ink end` 就广播一次**，payload 是全文档
  可见图层的所有点（`pt3` 12 字节 → 一条 200 点的笔迹 ≈ 2.4KB，一页密字 ≈ 720KB）。于是「写第 N 笔」
  的开销正比于 N，整篇写下来是 **O(n²)**：用户实测 `e2e` 读数随累计笔迹一路爬，且大帧堵在 WS 上会
  把后面几十字节的控制帧（`radial`/`pressRing`/`inkCancel`）一起压住（「Mac 上盘出来了、安卓上没出来」）。
  追加帧的体积**与文档大小无关**，这条路径于是变成常数。

  **只有纯追加才用它**（Mac 侧就一处：`AppModel.inkEnd`）。擦除、框选移动/缩放、图层显隐、切换文档、
  新客户端接入——凡是会**删改已有笔迹**或客户端镜像可能对不上的，一律照旧发全量 `strokes`。
  客户端因此不需要任何"能不能追加"的判断：**收到哪条就按哪条的语义做**。

  > **实现方必须守住的两条**（漏一条就是"增量贴在过期镜像上"）：
  > ① 发送端若有「整份镜像合帧」（`LANServer` 那种：同一路上后一份全量顶掉还没发完的前一份），
  >    队列必须是「一份全量 + 其后若干追加」，**新的全量清空整条队列**——它已经含了前面所有追加。
  > ② 追加帧照样按收件人填 `ackRel`（语义与 `strokes` 完全一致）。客户端收到后**在同一次操作里**
  >    先追加真源的这几条、再把 `seq <= ackRel` 的乐观笔迹销账，屏幕上恰好一条，不会先双份再闪掉。
  >    追加**不需要**擦除那道「比 `lastEraseRel` 旧就整份丢弃」的闸——追加不会把擦掉的复活。

  > 擦除路径仍是全量（每收一批擦除点广播一次）。要把它也做成增量，得给笔迹上**稳定 id**，
  > 而线上是**刻意不带 id** 的（客户端无法引用具体某条，全靠「乐观预览 + 服务端复判」那套惯例，
  > 见 `lassoMove`）。当前靠发送端合帧把它从「每 8ms 一帧」压到「每 RTT 一帧」，够用。
- `radial` → `{type:"radial", open:true, page, cx, cy, highlight, items:[{kind:"pen"|"erase"|"page"|"scratchAdd"|"textNote", color, w, t},…]}`；收盘 → `{type:"radial", open:false}`
- `pressRing` → `{type:"pressRing", on:true, page, nx, ny}`；撤环 → `{type:"pressRing", on:false}`
- `canvas` → `{type:"canvas", on, margin}`（画板模式；`on` 布尔，`margin` = 每侧页边宽度 ÷ 页宽。
  C→S 时只带 `on`，`margin` 编 0——客户端不决定页边宽度）
- `noteNew` → `{type:"noteNew", page, nx, ny}`（Mac 在环形盘提交「新建文字笔记」扇区后下发：
  平板在 `page` 页内 (nx, ny) 处点开文字笔记编辑器；编辑完成走现有 `textNote`(0x24) 上行闭环）
- `notes` → `{type:"notes", list:[{id, page, nx, ny, text, display},…]}`（文字笔记**全量镜像**，类比 strokes：
  Mac 是唯一真源，平板不落库；对选区锚定的注解用 anchor 原点作 nx/ny。文档切换/增删后重发。
  `display` = 展开方式 `0=点击 1=悬停 2=始终`，语义见 §4.1 的 `textNote`）。
  **尾部**（可选，2026-12-01，`ANDROID-MODE2-PLAN.md §10`；同 `exGroups.done` 先例）：**整张列表之后**再跟 `n` 条，与上面同序，
  对象里并进每一条：`{…, aw, ah, typeId, r, g, b, icon}`。
  · `aw` / `ah` = anchor 的宽高（页内归一化）；`aw > 0` = 选区注解，客户端把图钉挪到选区行末右侧（同 Mac `PinGeometry.note`）。
  · `typeId` = 笔记类型 id（Mac 的大写 UUID）；空串 = 没设类型（通用，客户端画暖黄、`r/g/b`、`icon` 无意义，编 0 / 空串）。
  · `r/g/b` = 图钉底色、`icon` = 图钉图标（Mac 的 SF Symbol 名，`NoteType.iconCandidates` 之一），Mac 已按它自己图钉的规则选好：
    设了类型 = 那个类型的色板色与图标；类型已被删 / 找不到 = 通用灰 `(142,142,147)` + `note.text`。
  · 发送：Mac 新版每次都带；笔记类型改色 / 改图标 / 删除时也重发 `notes`（连带 `marks`）。
  · **兼容规则**：尾部只许放在列表**之后**（逐条追加会让旧解码器从第二条起错位）。旧解码器只读 `n` 条、不管后面的字节（三端都如此），
    所以新 Mac 配旧客户端照常显示；老 Mac 不发尾部 = 客户端按 `aw = 0`、没有类型处理；尾部残缺 = 整段不认，不连累前面的列表。
    以后再加字段：在这段尾部**之后**另起一段，同样按「剩余字节够不够」判有无。
  **第二段尾部**（可选，2026-12-24，`ANDROID-MODE2-PLAN.md §10.5`）：第一段之后再跟 `n` 条、与列表同序，**每条定长 25 字节**，
  对象里并进摆过的那几条：`{…, pin: [x, y], card: {dx, dy, w?, h?}}`。
  · `flags`：bit0 = 有 `pin`，bit1 = 有 `card`，bit2 = `card` 给了 `w`，bit3 = `card` 给了 `h`；没有的那几格编 0、解码时不看。
  · `pin` = 选区批注的图钉被手动拖到的位置（页内归一化的图钉**中心**），没有 = 自动位置（选区行末右侧）。
  · `card` = 气泡卡片手动摆过的位置 / 大小（Mac `NoteCard`，与库里 payload 的 `card` 同口径、同单位）；`w` / `h` 没给 = 那一维照自动规则。
  · 发送：有任何一条摆过才写这一段；写它时**一定先写第一段**（它排在第一段之后）。哪一条都没摆过 = 不写，字节同以前。
  · 兼容：只认第一段的客户端读完第一段就停；第二段不够 `n × 25` 字节（老 Mac 不发 / 残缺）= 整段不认，第一段照旧。
- `layers` → `{type:"layers", active, list:[{r,g,b,visible,name},…]}`（多层笔迹的图层表，类比 `pens`：
  `list` 按图层 `sortOrder` 排、**按下标对齐**，`active` = 当前作画图层在 `list` 里的下标；
  颜色只是图层列表的色点标识（与笔画自身墨色无关），Mac 端由 `colorKey` 解析成 r/g/b 再打包。
  `strokes` 广播前已按图层可见性过滤，故平板看到的笔迹天然只含当前可见图层；平板端 `LayerStat` 组件
  据此渲染图层胶囊/面板，并通过 `layerSelect`/`layerVisible`/`layerAdd`（§4.1）发起切换/显示隐藏/新增请求）
- `library` → `{type:"library", ws, list:[{id, title, open},…]}`（**工作区书库全量镜像**，平板据此
  列出「Mac 还没打开的文档」并用 `openDoc`（§4.1）请求打开。`id` = 库文档 id（**不是** `docs` 的窗口
  会话 id，见 §4.1 的三个 id 空间）；`open` u8 = 该文档当前是否已在本工作区某个窗口里打开（平板给个
  标记，点它走 `selectDoc` 而不是 `openDoc` 更快，但发 `openDoc` 也对——Mac 会自己识别并切过去）；
  `ws` = 工作区显示名，纯展示。
  **发送时机**：客户端接入、平板跟随的会话变化（换窗口＝可能换工作区）、该工作区文档表增删改、
  任一窗口换了文档（`open` 标记会变）。空工作区发 `n=0`，平板显示空态而不是一直转圈）
- `toc` → `{type:"toc", docId, list:[{depth, page, frac, label},…]}`（**当前文档的 PDF 目录**，
  由 `TOCEntry.build` 从 `outlineRoot` 递归构建后**先序拍平**：`depth` 从 0 起，客户端按它重建折叠树
  （比嵌套编码省事，且天然定长前缀）。`docId` = 内容哈希（精确说是显示身份，见 §4.1 末尾），与 `layout` 的 `docId`/`v` 同一口径——
  平板必须核对它与当前显示文档一致才应用，否则切档瞬间会把上一本的目录挂到新书上。
  **坏书签**（destination 解不出目标页，现实里常见：空 dest、dest 指向别的文档）线上 `hasPage=0`、
  `page`/`frac` 填 0，解码后对象里 **`page = -1`**；平板必须把它渲染成不可点的灰行，**不能当第 1 页**
  （Mac 端 `TOCListView` 同款语义：不显示页码、disabled、不参与当前章节追踪）。
  没有目录的 PDF 发 `n=0`（平板显示「无目录」空态）。**发送时机**：文档载入完成、客户端接入、
  平板跟随的会话变化）
- `bookmarks` → `{type:"bookmarks", docId, list:[{id, page, frac, title},…]}`（**当前文档的书签全量镜像**，
  规格 `REQUIREMENTS.md §1.9`）。书签是**用户自己加的**定位记录（`note` 表 `kind=5`），与 PDF 自带的
  `toc` 是两回事，但客户端要把它俩**合并成同一棵树**显示：按页号挂进所在的一级目录组，没组可挂就
  平铺在树顶。合并规则的参照实现是 Mac 的 `Sources/App/TOCMerge.swift`（纯函数，有 spike 覆盖），
  **三端照它实现，别各自照文字再推一遍**。
  - `docId` = 内容哈希（精确说是显示身份，见 §4.1 末尾），与 `toc`/`layout` 同一口径 —— **客户端必须核对**才敢渲染（同 `toc` 那笔账：
    切档时两条广播的先后没有保证，不核对就会把上一本的书签挂到新书上）。
  - `list` **恒按 页 → 页内位置 → 建立时刻 有序**（Mac 侧 `Bookmark.before`），客户端可以直接用，
    不要再自己排——排序口径不一致，「第 2 个书签」在两端就不是同一个。
  - `id` 是 UUID 串，与 `bookmarkEdit` 的 `id` 同一空间（**不是**文档 id，也不是会话 id）。
  - 没有书签发 `n=0`。**发送时机**：文档载入完成、客户端接入、平板跟随的会话变化、书签增删改之后。
- `bookmarkEdit`（C→S，布局见 §4.1）：客户端**请求**加/改名/删一枚书签，**Mac 是唯一真源**——
  它落库后以 `bookmarks` 全量回推为准（同 `scratchDelete`/`scratchRename` 的惯例，客户端不要乐观改本地表）。
  - `op=0 add`：`id` 由**客户端生成** UUID 串（同 `textNote` 先例），`page`/`frac` 是落点，`title` 必填；
    **`title` 去掉首尾空白后为空 = Mac 直接忽略这一帧**（「名字必填」是产品规格，不是 UI 的事）。
  - `op=1 rename`：只认 `id` 与 `title`，`page`/`frac` 填 0 即可（Mac 不读）。
  - `op=2 delete`：只认 `id`，其余字段填 0。
  - 找不到 `id` 的 rename/delete 一律静默丢弃（客户端可能拿着一份过期镜像）。
- `scratchpads` → `{type:"scratchpads", open, list:[{id, title, page, nx, ny, bg, pattern, showPage},…]}`（**草稿纸列表全量镜像**）
- `scratchStrokes` → `{type:"scratchStrokes", ackRel, list:[{pen:{color,w,t}, pts:[[x,y,pressure],…]},…]}`

  见下方 §4.4。
- `nack` → `{type:"nack", seqs:[…]}`
- `eraser` → `{type:"eraser", size, mode, ring}`（双向消息，布局见 §4.1；S→C 方向用于 Mac 侧变更/新客户端补发）

### 4.3 平板→Mac 实时流（RT，UDP 阶段可迁 UDP）

带 `phase` 的消息按阶段变长：

| opcode | phase | payload |
|---|---|---|
| `scroll` | — | `u32 page` · `f32 frac` · `f64 t` |
| `hover` | move(1) | `u8 phase` · `u32 page` · `f32 nx` · `f32 ny` |
| `hover` | end(2) | `u8 phase` |
| `ink` | begin(0) | `u8 phase` · `u32 page` · `pen` · `u16 m` · `m × pt3` · `u8 flags` |
| `ink` | move(1) | `u8 phase` · `u16 m` · `m × pt3` |
| `ink` | end(2) | `u8 phase` |
| `erase` | move(1) | `u8 phase` · `u32 page` · `u16 m` · `m × pt2` |
| `erase` | end(2) | `u8 phase` |
| `probe` | begin(0) | `u8 phase` · `u32 page` · `u16 m` · `m × pt2` |
| `probe` | move(1) | `u8 phase` · `u16 m` · `m × pt2` |
| `probe` | end(2) | `u8 phase` |

对象形状：
- `scroll` → `{type:"scroll", page, frac, t}`
- `hover` move → `{type:"hover", page, nx, ny}`；end → `{type:"hover", phase:"end"}`
- `ink` begin → `{type:"ink", phase:"begin", page, pen:{color,w,t}, pts, line}`；move → `{…, phase:"move", pts}`；end → `{…, phase:"end"}`
- `erase` move → `{type:"erase", phase:"move", page, pts}`；end → `{…, phase:"end"}`
- `probe` 同 erase 结构（外加 begin）

> 注：`erase`/`probe` 的 `pts` 元素只有 `[nx,ny]` 两个数；Mac 端 `points()` 对缺压感的点补默认 0.5，不影响擦除/探针（都不吃压感）。

`ink begin` 的 `flags`（**尾部可选字节**：读完 `pts` 就够解出完整语义，老客户端不发 → 视为 0，故加它不算破坏兼容）：

| bit | 名字 | 含义 |
|---|---|---|
| 0 | `line` | 这一笔是**直线（尺子）笔**：整笔恒为「起点 + 当前终点」两点 |

`line=1` 时后续 `ink move` 的点是**替换终点**而不是追加：Mac 取该批的**最后一个点**（前面的是拖动过程中的中间终点，丢弃），把活体笔迹重置为 `[起点, 该点]`，抬笔提交的就是一条两点直线。45° 吸附本身在**客户端**算完再上行（客户端要即时回显，Mac 复算只会两端算出两条线），Mac 只负责认「两点」这个语义。`line=0` 或缺 flags = 老行为（move 追加点）。

### 4.4 草稿纸（v8 起，0x2B~0x2F / 0x3D / 0x3E / 0x48 / 0x49）

草稿纸 = 盖在 PDF 之上的**无限白板**，不改 PDF 原文、不属于任何一页。一篇文档可有多张，
各自由 (页, 页内归一化点) 锚定「当初在哪儿建的」（页面上留一枚图钉）。

#### 🔴 画布坐标系（三端契约，改它等于改数据格式）

**单位 = 逻辑点**（macOS pt / CSS px / Android dp），原点 = 创建那一刻的视口中心，
x 向右 y 向下，**无界且可负**。因此：

- `scratchStrokes` 的 `pts` 与草稿纸打开时上行的 `ink`/`erase` 的 `pts`，**都是画布坐标**，
  不是页内 0~1 归一化。线上都是 `f32`，负值/大值天然装得下。
- 笔宽 `pen.w` 与页内笔迹**同语义**（zoom=1 时的屏幕宽度）→ 三端现成的笔迹渲染器只要把
  「点 × 页宽」换成「(点 − 视口原点) × zoom」就能原样复用，四种笔型的观感不用重新对。
- 橡皮半径线上仍是 `eraser.size`（页宽归一化），草稿纸上按固定基准折成画布点：
  **`画布半径 = size × 800`**。三端必须用同一个 800，否则同一次擦除两端擦掉的笔迹不一样多。

#### 🔴 `ink`/`erase` 的解释取决于「哪张纸开着」，线格式一个字节没改

Mac 是「当前打开哪张草稿纸」的唯一真源（`scratchpads.open`）。草稿纸打开时：

- 客户端把触点换算成**画布坐标**再发 `ink`/`erase`，`page` 字段作废（填什么都行，Mac 不读）；
- Mac 收到后整条走草稿纸链路，**不会落到 PDF 页面上**（「笔迹只能在草稿纸上使用」是这个功能的定义）；
- `probe`（长按环形选笔盘的探针流）在草稿纸上**不生效**：那套判定全建立在页内归一化 +
  `padGeom.pageW` 上，喂画布坐标进去阈值会整个失真。两端都不呼盘。

于是加草稿纸没有动 RT 流的任何字节。代价是两端必须对「开着哪张」有一致认知——靠 `scratchpads`
这条可靠通道的全量镜像保证，且开/关纸时 Mac 会先 `inkCancel` 丢掉在飞的半截笔。

**纸上的框选与剪贴板（2026-09-26 起，同一规则，线格式同样一个字节没改）**：纸开着时（含画板会话），
`lassoMove` / `lassoScale` / `clip` 的坐标一律按**画布坐标**解释，`page` 作废（编 0）：
- `lassoMove`：多边形尾部、`x0..y1`、`dx,dy` 都是画布坐标；`lassoScale` 的 `ax,ay` 也是，`sx,sy` 照旧是比值。
  Mac 在 `scratchStrokes`（这张纸上的）复判命中——笔迹任一点落多边形内，**只作用于笔迹**（画板上的图片不动）；
  平移 / 缩放不夹取（画布无界），线宽 ×√(sx·sy) 夹 0.5…40（`InkEdit.canvasTranslated/canvasScaled`）。
  进纸的撤销栈，**零命中也回传 `scratchStrokes`**（平板提交后在等回推结算本地预览，同页内）。
- `clip copy/cut`：尾部多边形 = 画布坐标选区，复判规则同上；剪贴板空间记为画布（粘回页里时 Mac 按目标页折算）。
  `cut` 平板会先乐观删掉，零命中时 Mac 同样回传镜像把它们送回来。
- `clip paste`：`nx,ny` = **平板视口正中的画布坐标**，剪贴板内容的包围盒中心对齐到这一点。
老客户端在纸开着时不会发框选；它的「粘贴」发的是页内归一化点（0…1），被当成画布坐标 = 落在原点附近，无害。

#### 🔴 纸样（v9）：底色 × 底纹

`bg` = **自由 CSS rgba 串**（不是枚举，各端 UI 给的备选项互不约束，加减颜色不影响解码）。
`pattern` = **u8 枚举**：`0=plain 1=dots 2=grid`（同 brush/mode 的编码惯例，越界回退 `dots`）。

- 底纹只是无限画布的**定位参照**（纯色纸平移时看不出自己在动），画在纸色之上、笔迹之下。
- **底纹墨色由纸色明度推**（`0.299R+0.587G+0.114B > 0.5` → 深纹，否则浅纹），
  **不许跟系统深浅外观走**——纸色是这张纸自己的属性，深色外观 + 白纸时跟外观走就整个消失了。
- 网格步长也是契约：画布步长从 **24** 起按 2 的幂折算，直到屏幕间距落进 **[22, 88] px**。
  不统一的话同一张纸在两端的格子大小不一样。
- 夜间模式下草稿纸**不反色**（它是一张纸，不是 PDF 内容）。

#### 🔴 页面底图（v10）：把纸锚定的那一页垫在纸下面

每张纸带一个 `showPage` 开关（线上 `u8`，`scratchpads` 每项尾部；库里 `scratch_pad.show_page`）。
开着时，纸上垫一张**它锚定的那一页**的页图（只是参照物，不是 PDF 编辑——纸上的笔迹仍只属于这张纸）。

**几何是三端契约**（对不上就是「同一张纸在 Mac 上写在公式旁边、在平板上写到页边空白处」）：

- 页图宽度恒为 **`pageRefWidth = 800` 画布点**，高 = `800 × 页高/页宽`（**显示尺寸**口径：
  CropBox 有效则 CropBox、否则 MediaBox，含 rotation——与页内笔迹用的是同一个页面尺寸）。
- 位置：这张纸的**锚点** (`nx`,`ny`) 落在**画布原点** (0,0) → 页矩形 = `(−nx·W, −ny·H, W, H)`。
  于是「打开纸 = 回画布原点」正好把当初创建它的那一处摆在视口正中（同一句「从该处显示」）。
- 层序：**纸色 → 底纹 → 页图 → 笔迹**（页图盖住它底下的底纹，笔迹永远在页图之上）。
- 页图**不参与夜间反色**（草稿纸整体不反色的既有规则），并沿页边描一条淡边——白页压白纸看不出边界。
- 开着时，「内容包围盒」（软边界 / 适应内容 / minimap）= 笔迹包围盒 **∪ 页矩形**，
  否则空白纸上垫了页也走不到页边（软边界只认笔迹）。

`showPage` 是**纸的属性**（跟着纸走、跨端同步、重开文档还在），不是视口那种各端私有状态。
默认值：**新建的纸开**（在这一处做草稿，页面就该在眼前）、**v9 迁移过来的老纸关**（不惊扰既有的白纸）。

#### 消息细节

- `scratchpads`：**全量镜像**（类比 `strokes`/`notes`，Mac 唯一真源，客户端不落库）。
  `open` = 当前打开的是 `list` 里第几张，`0xFFFF` = 一张都没开（解码后 **-1**）。
  `bg` 线上按 `pen` 同款拆成 `r/g/b/a`，对象模型里仍是 CSS 串（默认 `rgba(255,255,255,1.0)`）。
  `page`/`nx`/`ny` = 锚点（图钉画在这儿），不是纸的内容位置。
  **发送时机**：客户端接入、服务启动、草稿纸增删改、开/关纸、平板跟随的会话变化（换窗口＝换文档＝换一整套）。
- `scratchStrokes`：**当前打开那张纸**上的全量笔迹（没开纸就发 `n=0`，客户端据此清掉本地残留）。
  **没有 `page` 字段**。`ackRel` 语义与 `strokes` 完全一致（按收件人填，客户端靠它分辨中途快照）。
- `scratchStrokesAppend`（0x5D，2026-10-07 加）：payload 与 `scratchStrokes` 逐字节相同，语义是「把这几条追加到你的镜像末尾」，
  与 `strokesAppend` 之于 `strokes`（§4.2）**规则一字不差**：Mac 只在纯追加（收笔）时发——判据是这张纸上原有的笔迹一条没动、
  只在末尾多了几条（`AppModel.scratchStrokesChanged`）；擦除、框选移动 / 缩放、撤销、换纸、新客户端接入一律照旧发全量。
  客户端收到后在同一次操作里先追加、再按 `ackRel` 销账乐观笔迹，**不走**擦除那道整份丢弃闸。发送端合帧同 §4.2 两条（同一家族：
  一份全量 + 其后若干追加，新的全量清空整条队列）。
  为什么要有它：画板写到几千笔时全量一份好几 MB（实测 9214 笔 ≈ 8MB），从前每写一笔都整份重建、重发一次。
- `scratchOpen`：平板请求开/关。Mac 判定后回推 `scratchpads`+`scratchStrokes`，两端自然一致。
- `scratchAdd`：平板请求新建一张并打开（锚在它给的页与页内位置）。
- `scratchPaper`：平板请求改第 `index` 张纸的纸样。Mac 判定 + 落库后回推 `scratchpads`。
- `scratchMove`：平板请求把第 `index` 张纸的图钉锚点挪到**同页内** (nx, ny)（页不变；
  nx/ny 越界由 Mac 钳位到 0~1，index 越界整帧丢弃——同 `scratchPaper` 的防御风格）。
  Mac 判定 + 落库后照旧回推 `scratchpads`（锚点字段就在全量镜像里，两端自然一致）。
- `scratchPageShow`：平板请求开/关第 `index` 张纸的页面底图（`show` 非 0 即开）。同上，回推为准。
- `scratchDelete`：平板请求删掉第 `index` 张纸，**连同纸上的全部笔迹**（Mac 侧与本机删除同一条路径）。
  删的若正是开着的那张，Mac 顺手关纸；回推 `scratchpads` + `scratchStrokes`（后者此时是空表）。
- `scratchRename`：平板请求改第 `index` 张纸的名字。空串 = 清掉自定义名，回到「草稿纸 N」兜底显示。
  Mac 只做 trim，不做去重/长度限制（同本机改名）。

以上三条与 `scratchPaper`/`scratchMove` 同一套防御风格：**`index` 越界整帧丢弃**，
Mac 判定 + 落库后以 `scratchpads` 全量回推为权威，客户端不自作主张改本地列表。

**视口不上线**：每一端的滚动/缩放/minimap 各自独立（用户明确要求），打开一律回到画布原点。
库里也不存视口——存了就会变成「谁最后关谁说了算」的跨端争用。

### 4.8 画板笔记（v16 起，0x52~0x55，`BOARD-NOTE-PLAN.md`）

画板笔记 = 工作区里一篇**独立的无限白板**（不挂 PDF），在 Mac 上占一个标签页。
画布坐标系、笔宽、橡皮 ×800、网格步长、纸样**全部沿用 §4.4**。

#### 🔴 复用草稿纸的通道（一个字节没改）

被跟随会话是画板标签时，Mac 把它当成「一张永远开着的草稿纸」：

- `scratchpads`：`open = 0`，`list` 只有这一张（`page = 0`、`nx = ny = 0.5`、`showPage = 0`，`title` = 画板名原文，可能是空串——客户端标题一律取 `boards.list` 里已兜底的显示名）；
  `scratchStrokes` = 画板上的全部笔迹；**分页画板只发平板所在页前后各 3 页**（2026-10-07，同 `strokes` 只发 Mac 装载窗口的口径，
  **不保证全篇**）：所在页 = 同步位置（`boardScroll`）那一页，离上次发的中心页 2 页了 Mac 就按新位置重发一份。
  追加帧（`scratchStrokesAppend`）不受窗口限制，在哪页写的就发哪条。
- 上行 `ink` / `erase` / `lassoMove` / `lassoScale` / `clip` 照 §4.4「纸开着」的规则走画布坐标；`scratchPaper` / `scratchRename`（`index = 0`）
  改的是这篇画板；`undo` 走草稿纸那条栈。
- `scratchOpen` / `scratchAdd` / `scratchMove` / `scratchPageShow` / `scratchDelete` 在画板会话上**整帧丢弃**
  （画板不能关、不能再建一张纸、没有锚点和页面底图、删画板只在 Mac 侧栏做）。

#### 消息

| opcode | payload | 对象形状 |
|---|---|---|
| `boards` | `u8 kind` · `str current` · `u16 n` · `n ×( str id, str title )` | `{type:"boards", kind, current, list:[{id,title},…]}` |
| `boardOpen` | `str id` | `{type:"boardOpen", id}` |
| `boardAdd` | 空 | `{type:"boardAdd"}` |
| `boardImages` | `u16 n` · `n ×( str id, str sha, f32 x, f32 y, f32 w, f32 h )` | `{type:"boardImages", list:[{id,sha,x,y,w,h},…]}` |

- `boards`：**全量镜像**。`kind` = 被跟随会话是什么：`0` = PDF（或空标签）、`1` = Markdown 笔记、`2` = 画板笔记、
  `3` = 习题（2026-10-11 起，`current` = 那一组的范围键，见 §4.9；老客户端不认识 3，按「不是 PDF」把页面视图藏起来）；
  `current` = `kind = 2` 时是哪一篇的 id，否则空串；`list` = 被跟随会话所属工作区的全部画板（同 Mac 侧栏的顺序：拖过的按手动顺序，
  其余按新建时间、新的在前，打开不挪位置；
  `title` 已兜底成显示名）。**发送时机**：客户端接入、跟随的会话变化、画板增删改名、标签在 PDF / Markdown / 画板之间切换。
  - `kind = 2`：客户端隐藏 PDF 页面视图，整屏显示草稿纸画布；纸样面板里去掉「关闭 / 页面底图 / 其它草稿纸 / 删除」。
  - `kind = 1`：客户端隐藏 PDF 页面视图（Mac 不会为 md 标签发 `layout`，不处理的话客户端会停在上一篇 PDF 的页面上），
    显示 `mdNote` 送来的那篇正文（§4.10，2026-11-14 起）；没收到过 `mdNote`（老 Mac）就显示「Mac 正在看 Markdown 笔记」的空状态。
  - 老客户端不认识这条，照旧丢弃（§5）；它们看到的就是一张打开着的草稿纸，也能写。
- `boardOpen`：请 Mac 在被跟随的那扇窗口里打开这篇（已经开着就切过去）。客户端若锁定在某个会话上
  （没选「跟随 Mac」），Mac 会把它锁到新标签。
- `boardAdd`：请 Mac 新建一篇空画板并打开（同上）。
- `boardImages`：当前画板上的图（**不是画板会话时发空表**）。`x/y/w/h` = 画布坐标矩形（左上原点），
  叠放序 = 列表顺序（先画的在下）。层序：纸色 → 底纹 → **图片** → 笔迹。
  图片本体由客户端按 `GET /image?h=<sha>` 取（与 `/page.png` 同级不校验 token；Mac 只认当前跟随画板上登记过的 sha），
  客户端按 sha 缓存。**平板只看不改图片**（本轮平板上不能加图 / 挪图 / 删图，框选只作用于笔迹）。

#### 分页画板（v17 起，0x56~0x58，`BOARD-NOTE-PLAN.md §9`）

| opcode | payload | 对象形状 |
|---|---|---|
| `boardPages` | `f32 w` · `f32 h` · `u16 n` · `n ×( str id, u8 template )` | `{type:"boardPages", w, h, list:[{id,template},…]}` |
| `boardPageAdd` | `u16 count` | `{type:"boardPageAdd", count}` |
| `boardPageTemplate` | `u16 index` · `u8 template` | `{type:"boardPageTemplate", index, template}` |
| `boardAdd`（可选尾部） | `u8 mode` · `f32 w` · `f32 h` · `u8 template` · `u16 count` | `{type:"boardAdd", mode, w, h, template, count}` |

- `boardPages`：被跟随画板的页（**全量镜像**；不是分页画板时 `n = 0`）。随 `boards` 一起发，页有任何变化再发。
  🔴 **布局契约**：第 i 页（0 起）的画布矩形 = `(-w/2, i × (h + 24), w, h)`——客户端按它排页、画背景；
  笔迹与图片照旧走 `scratchStrokes` / `boardImages` 的**画布坐标**（Mac 在库里存的是页内坐标，线上一律换算好）。
- `template`：`0 blank · 1 lined · 2 grid · 3 dots · 4 cornell · 5 twoColumn`（只许尾部追加，未知值按空白画）。
  几何（页内画布点）：横线间距 28、自顶 72 到底 36、左右留 36；方格 / 点阵步长 20、点径 2；康奈尔 = 顶部 12% 与底部 20% 各一条粗线、
  左侧 30% 一条竖粗线（两粗线之间），中间区域横线间距 28；两栏 = 中间一条竖粗线（上下留 48），两栏各自横线（中线两侧留 12）。
  线色由纸色明度推：细线 α0.14 宽 1、粗线 α0.30 宽 1.5、点 α0.30（画布点，随缩放）。页底色 = 纸色，页外 = 界面底色，页边一圈淡描边。
- `boardPageAdd`：在末尾加 `count` 页（沿用末页背景）——平板「到底上拉加页」发这条。
- `boardPageTemplate`：改第 `index` 页的背景（index 越界整帧丢弃）——平板只改**当前页**（视口中心所在页）。
- `boardAdd` 尾部：`mode = 1` = 新建分页画板（页面大小 `w × h` 画布点、背景、初始页数 1~100）；没有尾部 = 无限画布（老客户端行为不变）。

#### 画板视口（v19 起，0x5B，`BOARD-NOTE-PLAN.md §10.1`）

| opcode | payload | 对象形状 |
|---|---|---|
| `boardViewport` | `str id` · `f32 x` · `f32 y` · `f32 zoom` | `{type:"boardViewport", id, x, y, zoom}` |

「记住上次滚动位置」的线上那一半：`board_note.viewport_x/y/zoom`（画布坐标的视口左上角 + 缩放；`zoom <= 0` = 从没存过）。
**双向，同一个 opcode**，`id` = 画板 id（与 `boards.current` 同串）——两个方向都带 id，切画板时的先后错位不会写错篇。

- S→C：被跟随会话是画板时，**紧跟在 `boards` / `boardPages` 之后**发库里存的那份（每次 `boards` 广播都带一份，没存过发 `zoom = 0`）。
  客户端只在**刚打开这一篇、用户还没动过视口**时复位一次；之后（改名等原因重发 `boards`）一律不动——视口是各端各自的，
  这条消息只管「打开时回到上次离开的地方」，不做实时跟随。
- C→S：客户端**用户动过视口之后**停手 0.6s 回传一次，离开这一篇（换篇 / 回 PDF / 退到后台）时立即补发；
  Mac 按 `id` 只写这三列（不动 `updated_at`、不广播）。没动过不回传——只是打开看一眼不该改库里的位置。
- 不进离线镜像指纹（同 `last_opened_at`）。各端的缩放按各自屏幕定，跨设备复位时缩放照搬、横向由各端的夹取规则收回。
- **分页画板不走这条**（2026-10-07 起）：分页画板的位置由下面的 `boardScroll` 实时同步，客户端既不按它复位、也不回传
  （否则会把 Mac 的缩放带到平板上）。这条只剩无限画布在用。

#### 分页画板同步滚动（0x5C，`BOARD-NOTE-PLAN.md §12`）

| opcode | payload | 对象形状 |
|---|---|---|
| `boardScroll` | `str id` · `u32 page` · `f32 frac` · `f64 t` | `{type:"boardScroll", id, page, frac, t}` |

分页画板上「平板与 Mac 同步滚动」，做法同 PDF 的 `scroll` / `viewport`：谁在滚谁领头，另一端跟随；**只同步竖向位置**，
两端缩放各自独立（各自按自己的屏幕适配页宽），无限画布不同步。

- **位置口径（两端必须一致）**：锚点 = 视图里「页顶该摆的那条线」（工具栏下方 56 点：Mac `topInset + 56`、安卓 `PAGED_TOP = 56`，
  即「停在某页页顶」时那一页页顶所在的屏幕位置）对应的画布 y。设页距 `stride = h + 24`（§分页画板布局契约），
  `p = y / stride`，`page = clamp(floor(p), 0, n−1)`，`frac = p − page`。`frac` 是在「页高 + 页缝」里的比例，
  页与页之间连续（跨页缝不跳），最顶上留白时可为负、最后一页底下可 ≥ 1；收方按 `y = (page + frac) × stride` 还原。
- C→S：平板用户滚动（手指拖动 / 惯性 / 回中 / 跳页 / 捏合）引起的变化，每帧至多一条，走 UDP 不保证送达（同 `scroll`，最新胜）；
  `t` = 平板单调时钟毫秒，Mac 用它做时间戳插值平滑（`ScrollFollower`，同 PDF）。Mac 跟随过程中不回发。
  `id` 不是 Mac 正被跟随的那篇画板就丢。
- S→C：Mac 本机滚动（及打开时摆好位置、平板新接入、切到这篇）时广播当前位置，走 WS（有序，客户端不必比 `t`；
  `t` = Mac 单调时钟毫秒，仅供排查）。客户端在用户正碰着画布（手指 / 笔落着）或惯性滑动中时忽略，同 PDF「书写中忽略 viewport」；
  跟过去的那一下不回发。客户端只在用户动过视口之后才发 C→S——刚打开时由 Mac 领头。

### 4.9 习题（2026-10-11，0x5E~0x62，`EXERCISE-PLAN.md §10.4`）

题目与作答**只在 Mac**；平板显示 Mac 算好的结果，操作发回 Mac。平板开一组题 = 用 Mac 上同一份进度
（`ExerciseDeck`，按「工作区 + 范围」一份），所以两端开着同一组时作答 / 第几题 / 筛选自然同步；平板开的那组
**不必**是 Mac 当前标签（用户 2026-10-11 定：「tab 页可以不一样」）。工作区 = 被跟随会话所属的那个。

范围键 = Mac `ExerciseScope.key`：`all` / `wrong` / `starred` / `doc:<文档 id>` / `chap:<文档 id>:<章节路径 JSON>` /
`wrong:doc:<文档 id>` / `wrong:chap:<文档 id>:<章节路径 JSON>` / `starred:doc:<文档 id>` / `starred:chap:<文档 id>:<章节路径 JSON>`
（最后两种 2026-10-11 第三次调整加的：收藏也按书 → 章展开）。客户端把它当不透明的串，原样存、原样发回。
不关联 PDF 的题（2026-11-16，`EXERCISE-PLAN.md §33`）在范围键里「文档 id」的位置写 `-`：`chap:-:["分组名"]` = 一个分组、
`chap:-:` = 没分组的那些、`doc:-` = 全部不关联 PDF 的题（错题本 / 收藏底下同样加前缀）。线格式没变；平板不解析范围键，原样回传。

| opcode | payload | 对象形状 |
|---|---|---|
| `exGroups` | `u16 n` · `n ×( str key, str title, u16 count, u8 depth )` · 可选尾部 `n × u16 done` | `{type:"exGroups", list:[{key,title,count,depth,done?},…]}` |
| `exOpen` | `str scope` | `{type:"exOpen", scope}` |
| `exDeck`（可选尾部） | `str scope` · `str title` · `u8 filter` · `u16 index` · `u16 done` · `u16 right` · `u16 n` · `n × 题` · `u8 noFilter` | `{type:"exDeck", scope, title, filter, index, done, right, list:[题,…], noFilter}` |
| `exIndex` | `str scope` · `u16 index` | `{type:"exIndex", scope, index}` |
| `exAct` | `str scope` · `u8 act` · `str id` · `str arg` · `u32 num` · `u16 n` · `n × str id` | `{type:"exAct", scope, act, id, arg, num, ids:[…]}` |

一道题（`exDeck.list` 的一项）：

```
str id · str number · u32 page · u8 kind · u8 flags · str chapter · str section · str stem
· u8 m · m ×( str key, str text ) · str answer · str explanation
· u8 shown · str chosen · u8 correct · f64 lastAt · u16 tries · u16 rights · str marked · u8 markedCorrect
```
对象形状 `{id, number, page, kind, flags, chapter, section, stem, options:[{key,text},…], answer, explanation,
shown, chosen, correct, lastAt, tries, rights, marked, markedCorrect}`。

| 字段 | 含义 |
|---|---|
| `page` | 出处页，**1 起**；`0` = 不知道 |
| `kind` | `0` 单选 · `1` 多选 · `3` 填空 · `4` 主观题（2026-10-13，`EXERCISE-PLAN.md §11.6`）：后两种平板**本轮不能作答**——Mac 不发选项 / 答案 / 解析 / 作答 / 书上的作答（`shown = 0`），客户端只显示题干并提示到 Mac 上作答，`exAct` 0 交卷遇到这两种题 Mac 丢掉。老客户端按「不是多选 = 单选」画，没有选项可点，不会误交 |
| `flags` | bit0 收藏 · bit1 在错题本里 · bit2 带图（默认摆出原题）· bit3 有出处页（能看原题 / 到原页）· bit4 答案是 Agent 推算的 |
| `chapter` | 显示用的章节（「第二章 › 2.3」），空 = 没设 |
| `stem` / `options[].text` / `explanation` | Markdown + `$…$` 公式，原样 |
| `answer` | 正确答案的选项键按字母序拼起来（`"C"` / `"AC"`），空 = 还没有答案 |
| `shown` | 这道题现在该显示哪次作答：`0` 等着作答 · `1` 这一轮刚答的 · `2` 以前在 App 里练的最近一次 · `3` 书上的作答（`EXERCISE-PLAN.md §4.2`） |
| `chosen` / `correct` | `shown > 0` 时选了什么（键拼起来）/ 对不对：`0` 没法判（没答案）· `1` 对 · `2` 错 |
| `lastAt` | `shown = 2` 时那次的时间（Unix 毫秒），其余 `0` |
| `tries` / `rights` | 一共做过几次 / 对几次（含书上那条） |
| `marked` / `markedCorrect` | 书上的作答（空 = 没有）/ 它对不对（同 `correct` 的取值） |

- `exGroups`：**全量镜像**，被跟随会话所属工作区的习题分组，按 Mac 侧栏的顺序摊平成一列：
  全部 / 错题本（底下有错题的书 → 章节树）/ 收藏（底下有收藏的书 → 章节树）/ 每本有题的书（底下章节树，有题没设章节时末尾一行「未分章节」）。
  `depth` = 缩进层级（0 起），子项紧跟在父项后面；`title` 是 Mac 那边的显示名（已按 Mac 的语言）。
  `n = 0` = 这个工作区没有题，客户端不显示这一段。发送时机：客户端接入、跟随的会话变化、习题有任何增删改。
  **尾部 `done`**（可选，2026-11-02，同 `exDeck.noFilter` 先例）：列表之后再跟 `n × u16`，与上面同序，= 这一组做过几道
  （至少一次作答，含书上的作答；同 Mac 侧栏行尾「已做 / 共」，`EXERCISE-PLAN.md §16`）；`0xFFFF` = 这一行不显示做题进度
  （错题本那一支：错题都做过）。没有尾部（老 Mac）= 都不显示。Mac 习题有作答时也重发（记作答会改这些数）。
- `exOpen`：客户端现在显示哪一组（空串 = 不在习题上）。Mac 记下（工作区取此刻被跟随会话的），立刻回一份 `exDeck`；
  之后这一组有任何变化（谁答的、谁翻的、库里刷新）都再发。工作区关了 / 范围键不认识 / 那本书没了 → 回 `scope` 为空串的 `exDeck`，
  客户端据此关掉自己的习题页。
- `exDeck`：客户端正开着那一组的**全量**（题目内容 + 该显示的作答 + 统计）。`index` = 现在在第几题（0 起），
  `done` / `right` = 这一轮做了几道、对几道；`filter` `0` 全部 · `1` 只看没做过 · `4` 重做上次做错的（2026-10-27，
  `EXERCISE-PLAN.md §12.2`：只留上一次结果是错的题、这一轮都等着重新作答——`shown` 一律不是 `2` / `3`；安卓 2026-11-10 起有这个开关：
  `exAct` 4 带 `4` = 开，开着时点「全部重做」= 先发 `0` 再发 `4`，让 Mac 重挑一轮；更早的安卓版收到按「只看没做过」没开显示）（`2` 错题 · `3` 收藏 是 2026-10-11 第三次调整前的值，已不用、不许再分配：
  Mac 不再发，收到 `exAct` 4 带这两个值就丢；客户端收到按 `0` 显示）。
  **尾部 `noFilter`**（可选，2026-10-11 加，同 `gotoPage.frac` 先例）：`1` = 这一组没有「只看没做过」（错题本那一支：
  错题都做过），客户端不显示那个开关；没有尾部（老 Mac）按 `0`。由 Mac 判定、不让客户端去解析范围键。
  题的顺序就是练习顺序；`scope` 不是客户端当前开着的那组就丢（切组时的先后错位）。
- `exIndex`：只换了第几题（不重发整份）。C→S：平板翻题，Mac 把那一组的进度挪过去（Mac 开着同一组的标签跟着翻）；
  S→C：Mac 本机翻题。`scope` 对不上就丢。
- `exAct`：平板的操作，Mac 做完回 `exDeck`。`scope` 不是平板开着的那一组整帧丢弃。

  | `act` | 用到的字段 | 做什么 |
  |---|---|---|
  | `0` 交卷 | `id`、`arg` = 选的键（`"AC"`）、`num` = 用时毫秒 | 判题、记一次作答（答错进错题本）；`id` 不是这一组里的题就丢 |
  | `1` 收藏 | `id`、`num` = 1 收藏 / 0 取消 | |
  | `2` 移出错题本 | `id` | |
  | `3` 重做 | `ids` = 这几道当作没答过（这一轮）、`num` = 从第几题练起 | 同 Mac「全部重做」/「重做这 N 道题」 |
  | `4` 筛选 | `num` = 筛选值（`0` / `1` / `4`） | 按新条件重取这一组，尽量停在原来那题（`4` = 重做一轮，从第一题起）；这一组 `noFilter = 1` 时不认 `1` |
  | `5` 到原页 | `id` | Mac 打开那篇、跳到题目所在页，并把平板锁到那个标签 |

  其余 `act` 值丢弃（只许尾部追加）。
- **原题图**不走线格式：`GET /exercise.png?id=<题 id>&w=<像素宽>`（与 `/page.png` 同级不校验 token），
  Mac 渲那道题的框（严格按框、四周不留边，2026-11-14 起，`EXERCISE-PLAN.md §30`；没有框渲整页；跨页的题后面几页各一块、从上到下拼成一张，`EXERCISE-PLAN.md §26`），
  只认客户端此刻开着的那一组里的题，别的 id 回 404。
- 老客户端不认识这几条，照旧丢弃（§5）；老 Mac 收不到 `exOpen`，新客户端的「习题」一段就一直是空的。

### 4.10 Markdown 笔记阅读（2026-11-14，0x63，`MARKDOWN-NOTES-PLAN.md §21`）

被跟随会话是 Markdown 笔记标签（`boards.kind = 1`）时，Mac 把那篇的正文发给客户端，客户端**只读显示**（不能编辑、不回传）。

| opcode | payload | 对象形状 |
|---|---|---|
| `mdNote` | `str key` · `str title` · `u16 n` · `n × str part` · `u16 m` · `m ×( str target, str sha )` | `{type:"mdNote", key, title, text, images:[{target,sha},…]}` |

- `key` = 笔记身份（`NoteRef.key`，源 + 源内相对路径）；`title` = 显示名。
- 正文 `text` 按 UTF-8 切成 `n` 段（每段 ≤ 60000 字节、只在字符边界切），按顺序拼起来就是原文——`str` 一条最长 65535 字节，
  一篇笔记可能更长。空正文 `n = 0`。对象模型里只有拼好的 `text`，分段只在线上。
- `images`：正文里 `![[目标]]` 能解析到的图片附件。`target` = 收拾过的链接目标（去别名段 / 锚点 / 转义，同 `MarkdownLink.linkTarget`，
  客户端按同一规则从正文里取，拿它查这张表）；`sha` = 文件内容的 SHA-256（小写十六进制）。图片本体照画板那条走
  `GET /image?h=<sha>`（§4.8，Mac 只认当前登记过的 sha）。表里没有的目标 = 解析不到，客户端显示「找不到」。
- **发送时机**：每次发 `boards` 且 `kind = 1` 时紧跟一份（客户端接入、跟随的会话变化、标签切到 Markdown）；
  被跟随的标签换了一篇笔记；那一篇存盘（Mac 上自动保存，停手 0.8 秒）或被外部改了文件——内容没变不重发。
  正在打的字要等自动保存后才到客户端。
- 客户端换了 `key` 回到顶部；同一篇重发（正文变了）保持滚动位置。笔记里的 `[[链接]]` 在客户端上不跳转（本轮只读）。
- 老客户端不认识这条，照旧丢弃（§5），仍是空状态。

### 4.11 高亮与选区批注的标记（2026-11-15，0x64）

`/page.png` 只画 PDF 本身，高亮（note kind=3）和选区批注（kind=0 带逐行框的）的那层标记由客户端自己画。
Mac 把**当前跟随文档的全部标记**作为全量镜像发下来（类比 `notes`，Mac 是唯一真源，客户端不落库）。

| opcode | payload | 对象形状 |
|---|---|---|
| `marks` | `u16 n` · `n ×( str id, u8 kind, u32 page, u8 r, u8 g, u8 b, u8 style, u16 nr, nr ×( f32 x, f32 y, f32 w, f32 h ) )` | `{type:"marks", list:[{id, kind, page, r, g, b, style, rects:[[x,y,w,h],…]},…]}` |

- `kind`：`0` = 高亮，`1` = 选区批注（`id` 与 `notes` 里那条相同，客户端框选挪动时让底色跟着图钉走）。
- `r/g/b` = 基色（不含透明度），Mac 已按规则选好：高亮用自身颜色；批注显式颜色优先，其次类型色，再次通用暖黄。
- `style`：`0` 铺色 · `1` 下划线 · `2` 方框 · `3` 删除线（同 payload `style` 的 `fill/underline/box/strike`；不认识的值按铺色画）。
- 透明度不上线，客户端按 Mac 口径自己取：铺色时高亮 0.38、批注 0.32；画线 / 画框 / 删除线一律 0.9。
- `rects` = 页内归一化逐行框（左上原点），与库里 payload 的存法一致。
- **发送时机**：每次发 `notes` 时紧跟一份（客户端接入、换文档、批注增删改、框选挪动 / 缩放）；高亮增删改时单独发。
- 老客户端不认识这条，照旧丢弃（§5），页面上照旧没有高亮。

## 5. 兼容与版本

- 本版为 **v1**，无版本前缀字节——线格式由 opcode 表隐式定义，收发端同版本。
- 未知 opcode：解码端**丢弃该帧**（返回 null / 不回调），不崩。
- 后续加消息：分配新 opcode，旧端遇到即丢弃，天然向前兼容。
- 给已有消息加字段：只许加在**整条 payload 的末尾**（可选尾部，如 `gotoPage.frac`、`exGroups.done`、`notes` 尾部）。
  三端解码器读完自己认识的字段就停、不检查后面还剩多少字节，所以旧端忽略新尾部；新端按「剩余字节够不够」判有无，老端不发 = 取缺省。
  🔴 带列表的消息不许在每一条里追加字段（旧端会从第二条起错位；2026-08-27 的 `notes.display` 是逐条加的，那一版前后的两端互相解不了），
  要加就放在整张列表之后、同序再来一遍。
- UDP 传输头见 §6，自带 `ver` 字节，与帧本体版本相互独立。

## 6. UDP 传输头（仅原生客户端，RT 上行）

RT 流（scroll/hover/ink/erase/probe）在原生客户端上改走 UDP，消除 TCP 丢包队头阻塞。
控制握手与所有 Mac→端下发仍走 WS；NACK（重传请求）也走 WS。浏览器永远 WS，Mac 两条路都收。

一个 UDP 数据报 = `[传输头][帧本体]`，帧本体就是 §4 的 `[u8 opcode][payload]`（原封不动）。全小端。

```
[u8  ver = 0x01]          传输头版本
[u8  ptype]               包类型：1=DATA_UNREL  2=DATA_REL  3=HELLO  4=BYE
[u32 session]             会话号（authOK 下发；鉴权/路由）
── ptype ∈ {DATA_UNREL, DATA_REL} 时： ──
[u32 seq]                 该类别内的单调序号（从 1）
[帧本体 = u8 opcode + payload]   见 §4.3（scroll/hover/ink/erase/probe）
── ptype ∈ {HELLO, BYE} 时：无更多字节 ──
```

- **两个独立 seq 空间**（客户端自管 `seqUnrel`/`seqRel`，各从 1 递增），避免不可靠包在可靠序列里造成假缺口。
- **UNREL**（scroll/hover）：最新胜。Mac 记 `lastUnrel`，`seq > lastUnrel` 才应用，旧/重复丢弃。
- **REL**（ink/erase/probe）：有序不丢。Mac 记 `relExpected` + 重排缓冲：乱序入缓冲并触发 NACK（经 WS 发 `nack{seqs}`，节流汇总）；客户端从环形缓冲重发对应数据报；缺口卡死超 `stallMs` 则放弃丢失帧跳到缓冲最小学号继续（接受一小段豁口，记日志），避免单帧永久丢失堵死整条流。
- `HELLO`：客户端拿到 session 后**发一发**，让 Mac 校验 session 就绪（LAN 无 NAT，不做保活定时器）。
- `BYE`：客户端主动告知不再用 UDP（可选，纯优化；Mac 重置该 session 的重排状态）。
- 头部固定 10 字节（DATA）/ 6 字节（HELLO/BYE）。
- 会话生命周期：WS auth 成功 → Mac 生成随机 u32 session 随 `authOK` 下发；带未知 session 的 UDP 数据报一律丢弃（防注入）；WS 断开 → 注销 session。
- 默认参数：`udpPort=8772`、`stallMs=200ms`、NACK 节流 `~30ms`、客户端重传环形缓冲 `ringCap=512` 帧。

## 7. 一致性验证

- 界面测试 `WireCodecTests`（原 `spike/wire-codec-test.swift`）：Swift 端全消息 encode→decode round-trip。**新消息一律追加在 canonical 表末尾**——安卓 `WireCodecTest.kt` 硬编码了该表向量并按行号索引，往中间插会静默错位掉整套跨语言凭据。
- `spike/wire-cross-test.js`：node 加载 `wire.js` 做 JS round-trip，并读 Swift 导出的 canonical 字节向量 `spike/wire-vectors-swift.txt`，逐字节比对，证明 **Swift 与 JS 编码结果字节级一致**（canonical 消息用 f32 精确值：0.5/0.25/整数，避免浮点表示差异）。

## 8. 局域网发现（Bonjour，2026-10-10，不走线格式）

平板不扫码也能看到同一网络里开着平板服务的 Mac。只是「谁在、在哪」的公告，**不改任何帧**，鉴权照旧 `auth`（§4.1）。

- **服务类型** `_unireader._tcp`，Mac 挂在 HTTP 监听器上广播 → 服务端口 = `httpPort`（8770）；平板拿到地址后照旧按 8770 / 8771 / 8772 连。
  Mac：`LANServer.advertise`（平板服务开着就广播，停服务即撤下；Info.plist `NSBonjourServices` 声明同一类型）。
  安卓：`pad/MacDiscovery`（`NsdManager`，只收 IPv4）。
- **服务名** = Mac 的「电脑名称」（重名由 Bonjour 自动加序号）。有的安卓版本交回来的名字带 DNS-SD 转义（`\032`、`\231\154\132`），按字节还原再 UTF-8 解码（`MacDiscovery.unescapeName`）。
- **TXT**：

  | 键 | 值 | 说明 |
  |---|---|---|
  | `v` | `1` | 发现公告的版本，与线格式版本无关 |
  | `tk` | 8 位小写十六进制 | 配对码指纹 = SHA-256(token 的 UTF-8) 前 4 字节。**不放配对码本身**（2026-10-10 用户定）：没配过的平板看得到、连不上，仍要扫码 |

- **平板怎么用 `tk`**（`MacDiscovery.match`）：本机存的某条配对码指纹 = `tk` → 直接用那条配对码连广播里的新地址（IP 换过也认得出）；指纹都对不上、但 IP 相同 → Mac 重置过配对码，要重扫；都没有 → 没配过，去扫码。
- **指纹跨端向量**：`0123456789abcdef0123456789abcdef` → `3eb1bd43`；`ffffffffffffffffffffffffffffffff` → `35230248`。Mac 界面测试 `PairingFingerprintTests`（原 `spike/pairing-fp-test.swift`） ↔ 安卓 `MacDiscoveryTest.fingerprintVectors`，改算法两边一起改。

## 9. 连接服务器的同步线格式（2026-10-29，不走 WebSocket，`SERVER-MODE-PLAN.md §4`）

App（Mac / 安卓模式1）与 UniReader 服务器（`server/`）之间 push / pull 的 **HTTP 请求体与响应体**。与 §1~§7 的帧格式无关
（没有 opcode，一个 HTTP 体就是一个消息）。其余接口（配对、列表、文件、上传会话）是 JSON / 原始字节，接口全表在
`server/Sources/UniServerHTTP/ServerApp.swift` 文件头。

实现：Swift `Packages/UniReaderKit/Sources/UniSync/SyncWire.swift`（App 与服务器共用同一个 `UniSync` 模块；原先是同一份源文件经符号链接编进服务器）、Kotlin `android/…/local/server/SyncWire.kt`。
**跨端向量** `spike/sync-wire-vectors.txt`：Mac `Packages/UniReaderKit/Tests/UniSyncTests/SyncWireSpikeTests.swift` 生成并自检，安卓 `SyncWireTest` 在 Kotlin 里编同一组消息逐字节比对。
🔴 canonical 消息表**只许在末尾追加**；改已有消息的字节 = 改线格式，三处一起改、`version` 加一。

### 9.1 原语（全部小端）

| 原语 | 布局 |
|---|---|
| `u8` / `u16` / `u32` / `u64` | 无符号整数 |
| `i64` | 有符号整数（值里的 INTEGER） |
| `f64` | IEEE754 双精度**原始位**（值里的 REAL，**不做任何规格化**，`-0.0` / NaN 原样搬运；与指纹 `MirrorFp` 的规格化不同） |
| `str` | `u16` 字节数 + UTF-8（表名 / 行 id / 列名 / 指纹这类短串） |
| `bytes` | `u32` 字节数 + 原字节（值里的 TEXT / BLOB） |
| `value` | `u8` 标签（与 `MirrorFp` 同值）+ 内容：`0` NULL（无内容）/ `1` INTEGER（`i64`）/ `2` REAL（`f64`）/ `3` TEXT（`bytes`，UTF-8）/ `4` BLOB（`bytes`） |
| `row` | `u16` 列数 + 每列（`str` 列名 + `value`），**列名按字典序**（列名都是 ASCII，同一行编出来的字节唯一） |

值**按 SQLite 实际存储类搬运**，不按列的声明类型归一：服务器写回去的字节与客户端库里的一模一样（指纹在两端各自按声明类型归一，见 `OFFLINE-MIRROR-PLAN.md §3.3`）。

### 9.2 消息

每个消息以 `u8 版本`（当前 `1`）开头；解码时版本不对、截断、尾部多出字节一律报错。

```
PushRequest   （POST /v1/workspaces/:ws/push 的请求体）
  u8 版本 · u32 客户端 schema 版本 · u32 条数
  每条：str 表 · str 行 id · u8 op（0 upsert / 1 delete）· u8 有无基线 [· str 基线指纹] [· row（只有 upsert 有）]

PushResponse  （上面的响应体）
  u8 版本 · u64 head（服务器当前修订号）
  · u32 条数 · 每条：str 表 · str 行 id · u8 outcome · u64 rev（这一行在服务器上的修订号，0 = 没有记录）
  · u32 冲突数 · 每条：str 表 · str 行 id · u8 kind（0 两边都改 / 1 一删一改 / 2 两边都加）· u8 保留了服务器那份
  · u32 行数 · 每条同 PullResponse 的一行（outcome = 1 的那些行在服务器上的现状）

PullResponse  （GET /v1/workspaces/:ws/pull?since=&limit= 的响应体）
  u8 版本 · u64 head · u8 还有没有下一页
  · u32 行数 · 每条：str 表 · str 行 id · u64 rev · u8 已删除 [· row（没删除才有）]
```

**outcome**：`0` applied（写进服务器了）/ `1` keptServer（别的设备先改过、冲突规则判服务器赢，现状随响应带回）/
`2` skippedOrphan（父行已删）/ `3` skippedClash（唯一键撞了：同一份 PDF 两边各自入库、同路径的 Markdown 笔记）/
`4` unchanged（与服务器一致）/ `5` missingFile（图片本体还没传上来，传完再推）。

### 9.3 行 id 与哪些表

- 三方判定的表 = `MirrorFp.specs`（单列 TEXT 主键，行 id 就是主键值；`meta` 只认同步白名单里的键）。
- 通道表：`image`（行 id = `sha256`）、`page_align`（= `content_hash`）、`ocr_page`（三列复合主键写成 `content_hash␟page␟provider`，`␟` = 0x1F）。
- 客户端私有、**不上线**的：`sync_base` 表、`meta.srv_url` / `srv_id` / `srv_pulled_rev`、笔记文件基线 `UniReader/note-sync.json`；
  服务器私有的：`srv_rev` 表、`meta.srv_head_rev`、`srv_note` 表、`meta.srv_note_head`。

### 9.4 局域网发现

`_unireader-srv._tcp`（TXT `v` / `id` / `ver` / `schema`，不放配对码），细则在 `SERVER-MODE-PLAN.md §3.7`。
Mac `Sources/ServerSync/ServerDiscovery.swift`（`NWBrowser`）、安卓 `local/server/ServerDiscovery.kt`（`NsdManager`，只收 IPv4）。

### 9.5 笔记文件（`Notes/` 与引用目录镜像，2026-11-03，`SERVER-MODE-PLAN.md §4.4 / §13.11`）

库里的行之外，工作区里 `Notes/` 下的 Markdown 正文与附件是**文件**，按文件整份同步。走普通 HTTP（令牌同其它接口），不进 `push` / `pull`：

| 请求（`/v1/workspaces/{ws}/…`） | 说明 |
|---|---|
| `GET notes` | 全部文件（含墓碑）：`{"head":N,"files":[{"path","rev","sha256","size","deleted"}]}`。`rev` **每个文件一个、互不相同**；墓碑 `deleted=true`、`sha256=""` |
| `GET note?path=` | 文件字节；响应头 `X-UniReader-Rev`；没有 / 已删除 → 404 |
| `PUT note?path=&base=` | 请求体 = 整份字节。`base` = 设备上次同步时看到的 `rev`（本机新建传 0）。服务器上没有 / 已删除 / 内容相同 / `rev == base` → 200；否则 **409**（不收）。两种都带 `X-UniReader-Rev` = 这个文件现在的修订号 |
| `DELETE note?path=&base=` | 同上规则；200 = 已删（或早就没了）、409 = `base` 对不上 |

- `path` 是工作区内相对路径，**NFC**；值要按「只留 `A-Za-z0-9-._~`」严格百分号转义（文件名里常有 `+ & ( )` 空格）。
- **能同步的路径**：`Notes/…`，或 `NotesMirror/<源 id>/…`（引用目录的镜像，§下）；任何一级名字都不以 `.` 开头、不叫 `trash`（不分大小写）、不以 `.part` 结尾；单个文件 ≤ 100 MB。
- **基线**（客户端自己记，`UniReader/note-sync.json`）：每个文件 `{rev, sha, size, mtime}`；`size` + `mtime` 没变就认为内容没变，不重新算哈希。
- **判定**（本机 L / 基线 B / 服务器 S）：只有本机改了 → `PUT base=B.rev`；只有服务器改了 → 下载；两边都改了（或两边各自新建同名且内容不同）→ **冲突**：服务器那份换到原路径，本机那份另存成
  `<原名> (冲突 <设备名> <yyyy-MM-dd HH-mm>).<扩展名>`（重名加 ` 2`…）再 `PUT base=0` 上传——两份字节都在；一边删、一边改过 → 留改过的；服务器上**压根没记录**（不是墓碑）绝不当成被删。
  别的设备删了、本机没动 → 本机挪进 `Notes/.trash/<时间>/`（不抹掉）。开着工作区时：定时推送只推本机改的；服务器有动静（长轮询通知）时做完整的一遍，同样会下载、改本机文件，但编辑器里还没存的笔记跳过（`skip`，2026-12-09 按代码更正，原写「开着时只推」）。
- 服务器：文件就放在工作区文件夹的 `Notes/` / `NotesMirror/` 里；被覆盖的旧版本、被删的文件先进 `trash/<工作区>/notes/<日期>/`（保留 90 天）；
  `Notes/`（或 `NotesMirror/`）整个目录不在了不当成「全删了」。
- **引用目录镜像**（`MARKDOWN-NOTES-PLAN.md §11`）：本机有这个引用目录 → 把里面的文件整个传到 `NotesMirror/<id>/…`（本机为准，`base` 取服务器现在的 `rev`，不吵冲突；本机没扫到任何文件时什么都不动）；
  本机没有 → 把镜像拉到工作区的 `NotesMirror/<id>/`，**只读**（不往里写、不往服务器推）。
- 老服务器没有这些接口：路由不存在的 404 / 405（不带说明）→ 客户端当没有笔记同步，库与 PDF 照常。
- 安卓：2026-11-10 做了内建 `Notes/` 那一半（`android/…/local/server/NoteSync.kt`，判定表逐行照 Mac；引用目录镜像没做，`SERVER-MODE-PLAN.md §13.13`）。
  现状：引用目录镜像（`NotesMirror/`，订阅为主、只读）与引用源列表同步 2026-12-01 已在安卓补上（`MARKDOWN-NOTES-PLAN.md §26`）。
  线格式以本节为准；Mac 实现 `Packages/UniReaderKit/Sources/UniSync/SyncNotes.swift`（判定）+ `Packages/UniReaderKit/Sources/UniSyncClient/ServerNoteSync.swift`（读写本机文件、调接口）。

### 9.6 变更通知：长轮询 `GET wait`（S4，2026-11-03，`SERVER-MODE-PLAN.md §13.12`）

设备**开着**一个服务器工作区时，挂一个请求等服务器说「有改动」，不必隔几十秒问一次：

`GET /v1/workspaces/{ws}/wait?rows={R}&notes={N}&timeout={秒}` → `{"rows":R',"notes":N',"changed":true|false}`

- `R` = 本机已经拉到的行修订号（`meta.srv_pulled_rev`），`N` = 本机已经处理到的笔记文件修订号（`GET notes` 的 `head`；还没处理过传 0）。
- 服务器上任何一个和传来的**不一样**（不是「更大」：服务器数据被还原过、修订号变小也要答）就**立刻**回 `changed:true`；都一样就挂着，最多 `timeout` 秒（默认 25，上限 55，太长会被反向代理切断）后回 `changed:false`。
- 触发改动的有：别的设备的推送、网页写入、笔记文件上传 / 删除（含服务器上手动改了 `Notes/`）、改名。通知不丢：改动发生在「读状态」和「挂上」之间也会立刻答。
- 答了 `changed:true` → 设备按平常的拉取（`GET pull?since=`、`GET notes`）去取，**取完把新的 `rows` / `notes` 传给下一次 `wait`**。拉完修订号仍没往前走（数据被还原过）要停几秒再挂，别空转。
- 请求断开（取消）就不再等。要令牌。**老服务器没有这个接口**：不带说明的 404 / 405 → 客户端当它不支持，退回原来的「每分钟推一次、重新打开才拉」。
- 推送侧：本机改动**停手 2 秒后推**（至少隔 5 秒；每分钟兜底一次），不必等定时器。Mac：`SQLiteDB.totalChanges`；安卓：`total_changes()`。
- Mac 实现 `ServerSyncCoordinator.watchLoop` / `pullWhileOpen`；安卓 `ServerSync.watch` / `pullWhileOpen`。


### 9.7 块向量同步（2026-11-16，`SEMANTIC-SYNC-PLAN.md`）

Mac 把搜索索引里本机模型算的块向量传到服务器，安卓搜索时只算查询向量、块向量从服务器拉。**按内容寻址**：
键 = (模型标识, `SHA-256(块正文的 UTF-8 字节)`，32 字节)，值 = Int8 × 维数（单位向量 ×127 取整，与 Mac 索引 `vec.v` 同一份字节）。
块正文 = 切块结果 `chunk.body` 原文（截 1500 字之前）；🔴 两端切块（`SearchText`）必须逐字一致，否则查不到（不会挂错）。

实现：Swift `Packages/UniReaderKit/Sources/UniSync/SyncVecWire.swift`（App 与服务器共用）、Kotlin `android/…/local/server/SyncWire.kt`；跨端向量 `vec_*` 五条在 `spike/sync-wire-vectors.txt`。

```
VecHashes   u8 版本 · str 模型 · u32 条数 · 每条 32 字节哈希
VecMissing  u8 版本 · u32 服务器上这个模型的总条数 · u32 条数 · 每条 32 字节哈希
VecPut      u8 版本 · str 模型 · u16 维数 · u32 条数 · 每条（32 字节哈希 + 维数字节 Int8）
VecPage     u8 版本 · str epoch · u64 下一页的 since · u8 还有没有 · u16 维数 · u32 条数 · 每条（32 字节哈希 + 维数字节 Int8）
```

| 接口 | 请求体 → 响应体 |
|---|---|
| `POST /v1/workspaces/{ws}/vectors/missing` | `VecHashes` → `VecMissing`（服务器没有的那些 + 这个模型的总条数） |
| `POST /v1/workspaces/{ws}/vectors` | `VecPut`（每次最多 2000 条）→ JSON `{"added":n,"head":h}`；已有的键跳过，维数与已有的不同 → 400 |
| `GET /v1/workspaces/{ws}/vectors?model=&since=&epoch=&limit=` | → `VecPage`：`rev > since` 按 rev 排，`limit` 默认 / 上限 2000；传来的 `epoch` 与服务器的不同 → 从头给（since 当 0），客户端见到新 epoch 先清空本地再收 |
| `POST /v1/workspaces/{ws}/vectors/prune` | `VecHashes`（这个模型**仍在用**的全部）→ JSON `{"removed":n,"epoch":"…"}`；删掉其余并换新 epoch |

- 服务器存 `<数据目录>/vectors/<workspace_id>.sqlite`，不进工作区包、备份、快照；工作区删除时一起删。
- 一个服务器工作区里还没有任何向量时 `GET` 照常回空页（`epoch` 也照常给）。**老服务器没有这些接口**：404 → 客户端当它不支持，只用关键词。

### 9.8 网页文件（2026-11-19，`WEB-DOC-PLAN.md §4`）

网页（静态 HTML 课件）= `web_doc` 一行（清单 `manifest` 随行同步）+ `Web/<sha256>` 下的文件本体，**按内容寻址**。
页面存的数据 `web_kv`（一个键一行，行 id = `web_id␟key`，`␟` = 0x1F）也是普通的三方判定表。两张表都在 `MirrorFp.specs` 里，线格式不变。

| 接口 | 说明 |
|---|---|
| `HEAD /v1/workspaces/{ws}/web/{sha256}` | 有没有（续传时回已收到多少，同 `image`） |
| `GET /v1/workspaces/{ws}/web/{sha256}` | 下载（支持 `Range`） |
| `PUT /v1/workspaces/{ws}/web/{sha256}` | 上传（可续传；收齐后核对 SHA-256，对不上 → 400） |

- 推送 `web_doc` 行**之前**先把清单里服务器没有的文件传上去（客户端 `ServerSyncIO.uploadFiles`）；服务器收行**不要求**文件已在。
- 拉到 `web_doc` 行之后按清单补本机没有的文件，下完核对哈希再改名（`ServerSyncIO.downloadMissingWebFiles`）。
- 上传整个工作区时 `Web/` 也在允许的目录里（`uploads/:u/file?path=Web/<sha256>`）。
- **老服务器没有这些接口**：404 → 客户端不传 / 不下文件，行照常同步（别的设备上那份网页显示「有 N 个文件还没下载」）。
