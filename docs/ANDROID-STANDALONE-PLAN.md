# 安卓模式1 独立版 — 设计与实施方案

> 「整体优化」需求③。目标：安卓平板**不依赖 Mac** 直接打开同一个 `.unrd` 工作区读 PDF、写笔迹。
> 这是当初弃 SwiftData、选「自有 schema 的跨平台 SQLite」时就预留好的那一步（`REQUIREMENTS.md §8`）。
> 代码进现有 `android/` 仓库（与模式2 输入板同一个 App）。**Mac 端不需要任何改动。**

## 0. 一句话

同一个 App 启动二选一：「打开工作区」= 本地读 `library.sqlite` + Pdfium 渲染 PDF + 笔迹直接落库；
「连 Mac」= 现有输入板模式。两条路**共用同一套几何 / 输入 / 渲染 / 笔迹算法**，只换两个注入口。

## 1. 已定决策（2026-07-29 用户拍板）

| 项 | 选择 | 含义 |
|---|---|---|
| 数据来源 | **全盘文件权限直接开工作区文件夹** | `MANAGE_EXTERNAL_STORAGE`，安卓端直接打开 `.unrd/UniReader/library.sqlite` 与 `.unrd/PDFs/`，与 Mac 是同一份数据、同一套 schema。工作区靠 U 盘/SMB/同步盘搬到平板。自用侧载，不上商店 |
| App 形态 | **同一个 App，启动二选一** | 共用 `WireCodec`/`InkRenderer`/`PadOverlays`/笔触公式。笔触公式已经是 Mac+JS+Kotlin 三份实现，再分裂就是第四份 |
| 首版范围 | **阅读 + 手写** | 见 §3。目录/搜索/文字选择/OCR/书库管理留给下一版 |

技术选型（本方案定，理由见 §4）：**PdfiumAndroid 渲染** · **裸 `SQLiteDatabase`（不用 Room）** ·
**全程经典 View（不引 Compose）+ `res/` 主题与自绘设计系统**。

## 2. 必读契约与参考实现

| 材料 | 内容 |
|---|---|
| `REQUIREMENTS.md §8` | **工作区/schema 的唯一契约**：三层模型 document→variant→location、note 表、进度列、`in_workspace`/`is_relative` 语义 |
| `Sources/Store/LibraryStore.swift` | schema v7 的 DDL 与全部 DAO。安卓端照它写一份 Kotlin 版，**表结构一个字都不能改** |
| `Sources/App/InkModel.swift` | 笔迹落库形态（`note` kind=2 + payload JSON），§6 抄的就是它 |
| `Sources/App/InkEdit.swift` | `splitStroke`（局部擦除）/ `translated`（框选平移）/ `rulerSnap`——本地权威执行要用同一套算法 |
| `Sources/App/PageBitmap.swift` | **页面尺寸口径**：CropBox 有效则用 CropBox，否则 MediaBox。两端不一致 = 笔迹全漂（§9.1） |
| `android/app/src/main/java/.../PadView.kt` | 已有的连续页流几何/输入/惯性/缩放/擦除/框选，模式1 原样复用 |
| `Sources/Views/RadialMenuView.swift` + `AppModel` 的长按检测 | 环形选笔盘的判定逻辑，模式1 要搬到本地（模式2 是 Mac 判、平板画） |

## 3. 首版范围

**做**：
- 权限引导 + 启动页（打开工作区 / 最近工作区 / 连 Mac 当输入板）
- 工作区文档列表（标题、页数、上次打开、阅读进度）
- 阅读：连续页流、fit-width、双指缩放、单指平移 + 惯性、跳页、**进度恢复与保存**
- 手写：四种笔（圆珠/钢笔/马克/铅笔）、压感、尺子（45° 吸附）、**笔迹落 `note` 表**
- 擦除：整笔 / 局部两模式（与 Mac `splitStroke` 同一算法）
- 多图层：`ink_layer` 表读写、切换/显示隐藏/新建
- 框选移动（笔迹 + 文字注解），本地权威执行
- 文字注解（kind=0 点注解）：新建 / 编辑 / 删除
- 已有高亮（kind=3）**只渲染不新建**——新建高亮要先有文字选择，属下一版
- 环形选笔盘 + 长按进度环（判定搬到本地）

**不做**（下一版）：目录/书签、全文搜索、文字选择与复制、新建高亮、OCR、
书库导入/合并/重定位/多路径探测、笔记侧栏、设置页、深色主题打磨。

**明确不做**：Mac↔安卓的实时同步。工作区是**单写者**模型，约束见 §9.2。

## 4. 技术选型

| 模块 | 选型 | 理由 |
|---|---|---|
| PDF 渲染 | **PdfiumAndroid**（`io.legere:pdfiumandroid`，Apache/BSD 系） | 内置 `PdfRenderer` 只能出图，**没有文字层、没有书签**，下一版的搜索/选择/目录会全部卡死，届时换引擎等于重做。MuPDF 功能最全但 **AGPL**，自用也污染分发。Pdfium 出图 + `TextPage` 文字层 + 书签，一次到位 |
| 本地存储 | **`android.database.sqlite.SQLiteDatabase` 裸用** | schema 是 Mac 那边写死的跨平台契约，Room 要反过来拥有 schema、还会塞自己的 `room_master_table`，属于往共享库里拉屎。照 Mac 的 `SQLite.swift + LibraryStore.swift` 写一份薄封装即可 |
| UI 外壳 | **经典 View（原定 Compose，2026-07-30 改）** | 一路做下来一次都没真用上 Compose：M0 为了不把 compose 编译器插件拉进 AGP 9 的内置 Kotlin 先用经典 View 顶了启动页，M2 书库、M3 顶栏与面板也就顺着写下去了，最后**零 compose 依赖**却在文档里挂着 Compose，属于口径没跟上实现。现在正式定为经典 View：跑得好、离线可构建、也没有第二套 UI 要写。做「现代化」不靠框架，靠 `res/` 主题 + `shared/Ui.kt` 的构件（见下） |
| 视觉层 | **`res/values{,-night}` 色板 + 框架 `Theme.Material` + `shared/Ui.kt` 自绘构件** | 四个 Activity 都继承 `android.app.Activity`，`Theme.AppCompat.*` 会直接崩；Material 3 组件库（`com.google.android.material`）是一条新依赖、本机 gradle 缓存里也没有，**离线构建会当场断**——UI 好看不值得拿构建可用性换。涟漪/弹层/勾选一律用系统的（`RippleDrawable`/`PopupMenu`），图标用框架的 `VectorDrawable`，零新依赖 |
| 阅读+书写画布 | **自定义 `View`（沿用 `PadView` 血统）** | 手写笔的 `MotionEvent`（toolType/pressure/历史点/hover）掌控最直接，这条结论模式2 已经验证过（`ANDROID-MODE2-PLAN.md §3`）。Compose 在高压感采样和 hover 上反而绕 |
| 权限 | `MANAGE_EXTERNAL_STORAGE`（API 30+）+ 旧版 `READ/WRITE_EXTERNAL_STORAGE` | 直开任意路径的工作区（含 U 盘/SD/同步目录）。小米等国产 ROM 需在设置里额外允许，启动页要有引导 |

> ⚠️ **依赖我不装**：`io.legere:pdfiumandroid` 要加进 `android/app/build.gradle.kts` 后由你执行同步
> （首次要联网，不能 `--offline`）。命令见 §10 M0。

## 5. 工程结构

单 app module，按职责分包。`shared/` 是两种模式共用的部分——**改这里两边一起受益，这是「同一个 App」的全部意义**。

```
android/app/src/main/java/com/xvan/unireader/
  Launcher.kt              // 启动页：打开工作区 / 最近 / 连 Mac；权限引导
  shared/
    Ink.kt                 // Pen / Pt3 / Stroke / Layer / TextNote —— 中立模型（见 §5.1）
    InkRenderer.kt         // 笔迹绘制（已存在，改成吃中立模型）
    PadOverlays.kt         // 环形盘/进度环/笔记标记/橡皮圈/框选框（已存在）
    PadConst.kt            // 常量与公式（已存在）
    InkEdit.kt             // ✚ splitStroke / translated / rulerSnap（从 Mac 搬）
    PageCanvasView.kt      // ✚ 由现 PadView 抽出：几何+输入+渲染，不含"提交给谁"
    PageImageSource.kt     // ✚ 接口：request(page, widthPx) -> Bitmap?
    InkBackend.kt          // ✚ 接口：落笔/擦除/框选/注解的提交口 + 真源回推
  pad/                     // 模式2 输入板（现有代码，收敛到这两个接口的实现）
    WireCodec.kt  MacClient.kt  UdpSender.kt  PageFetcher.kt(=PageImageSource)
    WireInkBackend.kt      // ✚ 发帧 + 等 Mac 回传 strokes
    PadActivity.kt         // 现 MainActivity 改名
  local/                   // 模式1 独立版
    store/  Sqlite.kt  LibraryStore.kt  Models.kt      // schema v7 的 Kotlin 版
    Workspace.kt           // 打开/校验 .unrd、最近列表、PDFs/ 路径解析
    PdfSource.kt           // Pdfium 渲染 + 位图 LRU（=PageImageSource）
    LocalInkBackend.kt     // 本地权威执行 + 落库（=InkBackend）
    RadialController.kt    // ✚ 长按检测/扇区判定（从 Mac 搬，模式2 里这段在 Mac）
    LibraryActivity.kt  ReaderActivity.kt              // 经典 View 外壳（原定 Compose，见 §4）
```

### 5.1 核心设计：两种模式只差两个注入口

现在的 `PadView` 里，"这一笔提交给谁"和"页图哪来"是写死的（发 UDP / HTTP 取图）。抽成两个接口后，
**几何、输入、惯性、缩放、渲染、擦除命中、框选判定、尺子吸附全部原样共用**：

```kotlin
interface PageImageSource { fun request(page: Int, widthPx: Int, cb: (Bitmap?) -> Unit) }

interface InkBackend {
    fun inkBegin(page: Int, pen: Pen, pt: Pt3, line: Boolean)
    fun inkMove(pts: List<Pt3>)
    fun inkEnd()
    fun erase(page: Int, pts: List<Pt2>)
    fun lassoMove(page: Int, box: FloatArray, dx: Float, dy: Float)
    fun upsertNote(n: TextNote); fun deleteNote(id: String)
    /** 权威笔迹回推（模式2 = Mac 的 strokes 广播；模式1 = 本地提交后自己回推） */
    var onStrokes: (List<Stroke>) -> Unit
    var onNotes: (List<TextNote>) -> Unit
}
```

这不是为抽象而抽象——**Mac 端「客户端乐观预览 + 服务端复判执行」的既有惯例，在模式1 里天然退化成
「服务端就在进程内」**。`PadView` 里那套"本地先画、等真源回推再清"的代码一行都不用改：模式1 的
`LocalInkBackend` 只是把「发帧等 Mac」换成「就地算完立刻回推」，回推路径完全一样。
框选移动尤其如此：模式2 里 Mac 不信任平板的本地命中、要用真源复判（`PROTOCOL.md lassoMove`），
模式1 里这个"复判"就是 `LocalInkBackend` 拿自己那份 `strokes` 跑同一个 `lassoHitTest`。

## 6. 数据层：跨平台 schema 契约

**红线：安卓端只能读写 Mac 已定义的表和 payload 形状，不得新增列/表/键。** 需要新字段 = 先改
`REQUIREMENTS.md §8` + Mac 端 + 升 `schema_version`，两端一起动（同 `PROTOCOL.md` 的线格式红线）。

工作区布局（`.unrd` 在 macOS 上是包，在安卓上就是普通目录）：
```
<名字>.unrd/
  UniReader/library.sqlite      # 全部元数据、笔记、笔迹、图层
  PDFs/<uuid>.pdf               # 拷进工作区的文件（location.in_workspace=1，path 为工作区相对路径）
```

**schema v7 的表**（DDL 见 `LibraryStore.swift`，逐字照搬）：
`meta` · `document` · `variant` · `location` · `note` · `ocr_page` · `ink_layer`

**坐标系**：所有 anchor / points / rects 一律**页内归一化 0~1、左上原点**，与线格式、与 Mac 完全同系。
页面尺寸口径见 §9.1。

**`note` 的四种 kind 与 payload JSON**（首版用到 0/2/3）：

| kind | 含义 | anchor 列 | payload JSON |
|---|---|---|---|
| 0 | 文字注解 | 点注解为零尺寸（anchor=落点）；选区注解为 anchor 矩形 | `{quote, text, rects:[[x,y,w,h]], color:{r,g,b,a}, type_id}` |
| 1 | 会话笔记（预留 AI） | — | 用户已明确暂不做 |
| 2 | 手写笔迹 | 归一化点的**包围盒** | `{color:{r,g,b,a}, width, type, points:[[x,y,pressure]], layerId}` |
| 3 | 高亮 | 选区包围盒 | `{quote, rects:[[x,y,w,h]], color:{r,g,b,a}}` |

- `color.r/g/b` 是 **0~255 的浮点数**，`a` 是 0~1（Mac 的 `InkColor` 就这么存的，别当成 0~1 的 rgb）。
- `type` 是笔型**字符串**：`ballpoint` / `fountain` / `marker` / `pencil`（Swift enum 的 rawValue）。
  线格式那边是 u8 编号，两者的映射表在 `PROTOCOL.md §2`——**转换点只此一处，别到处散**。
- `layerId` / `type_id` 是 UUID 串；缺键要按 Mac 的兜底走（`layerId` 缺 → `InkLayer.defaultID`
  = `00000000-0000-0000-0000-000000000001`；`type_id` 缺 → null）。
- ⚠️ **`ink_layer` 存的是色名不是 RGB**：真库里该列是 `color_key='red'` 这种字符串键，
  而线格式的 `Layer` 原语是 u8 r/g/b（`PROTOCOL.md §4`）。模式1 必须把 Mac 那份
  **key → RGB 映射表**一起搬过来（M3），否则图层列表的色点与 Mac 上不是一个颜色。
  （2026-07-29 用真工作区实测发现，本节原先漏了这层转换。）
- `note.id` 是 UUID 串，**擦除靠它一一映射删除**，重开加载必须按 `note.id` 复原，不能重新生成。
- 时间戳一律 **ISO-8601 文本**。

**进度**：`document.read_page` / `read_frac` / `read_zoom`（相对 fit-width 的倍率）/ `read_hfrac`。
安卓端写同样四列，Mac 重开即续上。

**首版的简化**（写进代码注释，别装作支持了）：
- `location.in_workspace=1` 与 `is_relative=1` 两者都是"相对工作区文件夹的路径"，拼接方式相同
  （见 `Workspace.resolvePdf`）；~~is_relative 首版按路径失效处理~~ **2026-08-05 已修**——此前
  误以为要靠猜挂载点拼绝对路径，实际两端拼接基准都是当前已打开的工作区目录本身，不存在这个问题，
  错误地把工作区内的合法相对路径文件全部误报"路径失效"（用户反馈的 bug）。只有真正的 Mac 端
  绝对路径才按失效处理。
- 不做 variant 探测/合并/重定位——一个文档取**第一条能打开的 location** 即可。

## 7. 渲染层

- 几何完全沿用 `PadView`：连续页列、`GAP=8dp`、`dispH/offY/totalH`、`scrollY/scrollX` 单一真源、
  `topVisiblePage()` 的严格 `<` 边界。模式2 已经跑通，不重新发明。
- `layout` 的来源改为：打开 PDF 后一次性取全部页的 `(w, h)`（Pdfium `getPageSize`，
  **注意 §9.1 的 box 口径**），塞进同一个 `pagesWH`。
- 页图：`PdfSource` 按 `(page, 目标宽度档位)` 渲染并 LRU 缓存（按字节数上限，参考 Mac 的
  `PageRenderEngine` 512MB 口径按平板内存下调，建议 128~192MB）。渲染在后台线程池（2~3 线程），
  可见页优先、上下各一屏预取——与 `ensureImages()` 现有策略一致。
- 缩放时先用已有低清位图拉伸顶着，高清出来再换（Mac 端缩放掉帧那次的教训：**别在缩放过程中
  同步等渲染**，见 `HISTORY.md` 0.1.5）。

## 8. 笔迹层：复用与新写

| 能力 | 来源 |
|---|---|
| 笔触宽度/透明度公式、尺子吸附、盘/环几何常量 | `PadConst.kt` **原样复用**（已与 Mac/JS 对齐） |
| 笔迹绘制（marker 整条成 path、单点圆点、补末段） | `InkRenderer.kt` **原样复用** |
| 盘/环/笔记标记/橡皮圈/框选框绘制 | `PadOverlays.kt` **原样复用** |
| 擦除命中（整笔/局部）、框选命中、坐标 clamp | `PadView.kt` 现有实现**原样复用**（它本来就是 Mac 算法的复刻） |
| `splitStroke` / `translated` | ✚ 从 `Sources/App/InkEdit.swift` 搬一份 Kotlin 版 |
| 长按检测 → 进度环 → 环形盘 → 扇区判定 → 提交 | ✚ 从 Mac 的 `AppModel` 搬（模式2 里这段跑在 Mac，模式1 得自己判） |
| 笔迹持久化（增量落库、擦除后的增删映射） | ✚ 新写 `LocalInkBackend` + `LibraryStore` |

> 环形盘的取消区半径/长按位移阈值在模式2 里是 Mac 用 `padGeom.pageW`（dp）换算的；
> 模式1 里没有这层换算——直接用 `PadConst.RD.HUB` 的 dp 值即可，**两模式的手感因此天然一致**。

## 9. 关键风险与坑

### 9.1 页面尺寸口径必须两端一致（最要命）

Mac 用 **CropBox 有效则 CropBox、否则 MediaBox**（`PageBitmap.effectiveBox`）。
安卓端 Pdfium 的页尺寸若取了另一个 box，同一份 PDF 两端算出的宽高比就不同 →
归一化坐标换算出的位置不同 → **Mac 上写的笔迹在平板上整体偏移/缩放**，且是那种"看着差一点点、
说不清哪错了"的 bug。
**M2 的硬验收项**：拿 `tools/flatten-cropbox-pdf.swift` 处理前的那种「MediaBox 跨页 + CropBox 裁半」
的扫描件（Mac 端为此修过一次，见 `HISTORY.md` 0.1.2）在两端对比页宽高比，必须逐页相等。
若 Pdfium 口径不同，就在安卓端显式读 box 自己算，别指望默认值。

### 9.2 单写者约束（本方案不解决，只约束）

工作区没有任何同步/加锁机制。**同一时间只能有一端打开同一个工作区。**
- Mac 用 WAL 模式。安卓端**打开时与退出时各做一次 `PRAGMA wal_checkpoint(TRUNCATE)`**，
  让 `-wal`/`-shm` 落回主库文件——否则用同步盘/U 盘搬运时只搬 `.sqlite` 会丢掉最近的写入。
- 工作区放在**云盘同步目录**上尤其危险：文件级冲突会整库回退。建议 U 盘物理搬运，或 Syncthing 单向。
- 首版就在启动页写一行提醒即可，不做锁。将来要做，方向是 `meta` 里记 `last_writer`+租约。

### 9.3 其余

- `MANAGE_EXTERNAL_STORAGE` 在小米/HyperOS 上需要用户去设置里单独授予，且系统会警告。启动页要有
  「去授权」按钮 + 说明，不能默默失败（**静默失效先打点**：授权状态、选中路径、库打开结果都要有日志）。
- SQLite 放在 FAT32/exFAT 的 U 盘上时 WAL 可能建不起来（缺共享内存）。打开失败要给出明确文案，
  而不是"打不开"。**2026-07-30 已做**：`Db.open` 带 WAL 标志失败时**退一步不用 WAL 再开一次**
  （能打开总比打不开好），仍失败才抛，且异常消息里列出四种可能原因（卷被拔/FAT32/只读/损坏）
  ——`LibraryActivity` 的表头与 `ReaderActivity` 的弹窗直接显示这句。开成功但 WAL 没启用时，
  阅读界面弹一条 Toast 说明「checkpoint 变成空操作，搬运前整个文件夹一起拷」。
  **真 FAT32 U 盘上的表现模拟器验不了**（模拟器 `/sdcard` 是 FUSE，WAL 正常），进 §11.1。
- Pdfium 是 native 库，**不同 ABI 的 so 会把 APK 撑大**；自用只保留 `arm64-v8a` 即可。
- 笔迹落库频率：一笔一次 `INSERT`（同 Mac 的增量落库），别每帧写；擦除是"删若干 + 插若干"，
  放一个事务里。
- **模式2 的顶栏在竖屏下按钮全被挤没**（2026-07-30 发现，**同日已修**）：`topbar` 里
  `Space(weight=1)` 把装按钮的 `HorizontalScrollView` 压成 0 宽，1080 竖屏下 ◀▶/模式/笔/夜间…
  一个都点不到（胶囊和 PageUp 键还能用）。
  改成模式1 的排法：**按钮组 `weight=1` 可横滑、页码 wrap 钉最右**，去掉 `Space`。
  - 只做这一步还不够：真正的宽度大户是**延迟指标那行字**（`rtt/e2e/nackRTT/mv-s/nack/resend`
    整行要 650px，比竖屏能给按钮的还多）。`LinearLayout` 按顺序量非加权的孩子，排在后面的只能
    捡剩下的——所以第一版改完页码又被顶出屏幕了。最终：**窄屏给 `latText` 加 `maxWidth=120dp`
    + 省略号**，宽屏（模式2 的正常场景＝横屏）保持整行不变；旋转会重建 Activity，判一次即可。
  - 模拟器实测（`uiautomator dump` 的 bounds 为凭据）：竖屏 1080 下按钮组落在 x=645~872 之间、
    可横滑（滑一下就露出 ▶/笔记），页码固定在 [872,1054]；横屏 2400 下指标整行不截断、
    ◀▶/模式/笔/夜间/文字 一次全露出，页码在 [2192,2374]。

### 9.4 笔迹渲染观感与 Mac/网页不一致——**2026-07-30 已修**

2026-07-29 M2 实测发现，**两种模式都受影响**（共用 `shared/InkRenderer.kt`）。

> 口径变更（2026-07-30）：原先记的是「后面随三端算法统一一并处理」，而那条路线（`TODO.md` 路线图 ⑤
> Rust 笔迹核心）**用户已拍板搁置**——所以按下面的本地修法处理，不再等谁。

**现象**：同一条 marker（荧光笔，`rgba(255,214,40,0.4)`）在平板上偏暗发浊（近深橄榄），
Mac/网页上是浅黄透亮。ballpoint 那几条肉眼看一致。

**根因**：`InkRenderer` 用的是 `PorterDuffXfermode(PorterDuff.Mode.MULTIPLY)`——那是在**预乘 alpha**
上做 `Sc*Dc` 的老式合成；而网页 Canvas 的 `globalCompositeOperation='multiply'` 与 Mac 的 `.multiply`
是 W3C 规定的**混合模式**（先按 blend 公式混色，再按 alpha 走 source-over 合成）。
黄 40% 压白底：期望 `0.6*255 + 0.4*255 = (255,238,169)`，PorterDuff 实际给出 `0.4*黄 × 白 ≈ (102,86,16)`。

**修法（已落地）**：API 29+ 用 `paint.blendMode = BlendMode.MULTIPLY`（Skia 的规范混合模式，
与 CSS/Core Graphics 同义），API 26~28 保留 PorterDuff 兜底。开关两条路**统一收在一个
`multiply(on)` 私有函数里**——`xfermode` 与 `blendMode` 写的是 Paint 同一处状态，一处设、
另一处忘了清，下一条笔画就会继承上一条的混合模式。

**模拟器凭据（这条不是「看着对」，是算出来的）**：用 `adb exec-out screencap` 取原始 RGBA
逐像素读（脚本见提交记录）：
- 荧光笔压在纯白页上量到 `rgba(255,239,169)`，与 W3C multiply 公式 `0.4×(255,214,40)+0.6×255`
  **逐位相同**（旧的 PorterDuff 给的是 ≈(102,86,16) 的深橄榄）。
- 白底那次证明不了 multiply 真的生效（乘白等于不乘），所以又拿荧光笔**横穿一条蓝色圆珠笔**
  （实测底色 `rgba(36,98,212)`）：交叉处量到 `rgba(36,92,141)`，与 multiply 的预期 (36,92,140)
  差 1（取整），而普通 source-over 会给 (124,144,143)——差得一眼分得清。

**仍要真机看的**（模拟器只证明了数值，证明不了并排观感）：
- pencil 的 `opacityMultFor = 0.85`、fountain 的 `0.3 + p^1.6 * w * 1.3` 压感曲线，三端并排对同一条笔迹；
- 模式2 的真机观感（改的是共用文件，Mac 回传的笔迹也走这条路）；
- 夜间模式下 marker 的表现（`nightFilter` 只反页面层，墨迹不反，混合模式换了要重看一眼）。

### 9.5 打开工作区的 I/O 在主线程（慢卷上会 ANR）——**2026-07-30 已修**

2026-07-29 M3 实测：模拟器上点「最近打开」到书库列表出来要 **3 秒**，其中 `Workspace.check`
（几个 `File.exists/isFile/length`）在 `/sdcard`（FUSE）冷缓存下就花了 **2.1 秒**，`LibraryStore.open`
又一秒。全部跑在主线程上。

真机内部存储会快得多，但**工作区放 U 盘/SD/同步盘是本方案的常规用法**（§1 的数据来源就是这么定的），
那种卷上几秒起步，够触发 ANR。

**已修（2026-07-30）**：新增 `shared/Bg.kt`——`Activity.runInBackground(what, work, ok, fail, discard)`
（单发 I/O + 主线程回调，不引协程；耗时一律打点，超 700ms 打 warn）与 `Bg.submit`（甩出去的收尾 I/O）。
挪到后台的五处：

| 位置 | 挪走的活儿 | 界面上的反馈 |
| --- | --- | --- |
| `Launcher.openWorkspace` | `Workspace.check` | 不可取消的「正在打开…」（兼作连点保护，否则会开出两个书库） |
| `Launcher.browse` 的 `render` | `listFiles` + 逐条 `isDirectory` | 「正在读取目录…」；旧结果按 token 丢弃 |
| `LibraryActivity.reload` | 开库 + `allDocuments` + 每篇的 `noteCount`/`firstOpenablePdf` | 首次「正在读取工作区…」，之后**保留旧列表**（清空会闪几秒白屏） |
| `ReaderActivity.load` | 开库、找 PDF、`PdfSource` 构造（读全部页尺寸）、图层、笔迹 | 居中「正在打开…」；失败弹原因再退（原先静默 finish） |
| `ReaderActivity.onDestroy` / `Opened.discard` | 关库（含 `wal_checkpoint(TRUNCATE)`）+ 关 Pdfium | 无（退出动画不再等它） |

真机实测（模拟器 `/sdcard`，logcat 里 `UniReader/Bg` 逐项带耗时与 tid）：打开文档 **0.8~1.4s**、
返回书库重读一次撞上并发 checkpoint 实测 **4.6s**（比原记录的 3 秒更糟，主线程上这就是确定的 ANR）、
关库 **1.1s**——全部跑在 `unireader-io` 线程，主线程 `Choreographer: Skipped` 归零。

**顺手修掉一个由此暴露的时序 BUG**（`PageCanvasView.onFirstGeometry`）：它原先只在 `onSizeChanged`
里判「视口有尺寸 + 页表已到」，隐含假设页表先到。改成异步打开后顺序反了——布局时 `pageCount`
还是 0、页表 1.4 秒后才来，钩子于是**永不触发**，表现是阅读进度静默不复原（每次打开都停在页顶），
而日志照旧写着「复原到第 8 页」。现在 `setPages` 里也判一次，**谁后到都算**；对应地
`ReaderActivity` 必须在 `setPages` **之前**挂钩子，挂晚一步就永远等不到第二次机会。

**残留的主线程写库也修完了（2026-07-30）**：新增 `local/store/StoreQueue.kt`——一条单线程
executor（`unireader-store`）**独占** `LibraryStore`。给出去的是所有权不是一把锁：库开出来之后
主线程一次都不碰它，**读也走队列**（读同样要走磁盘）。`submit(what, work)` 是甩出去的写，
`submit(what, work, then)` 的 `work` 在队列线程跑、结果 `post` 回主线程给 `then`。
挪走的七处：落笔 INSERT、擦除事务、框选移动事务、文字注解 upsert/delete、图层可见性/新建、
进度 UPDATE，外加它们各自后面那次「重读回推」（原先也在主线程）。

顺带解决与顺带暴露的三件事：

- **顺序不再靠主线程消息队列排**：写完接着 `submit` 一次重读，FIFO 保证读到的是写之后的状态；
  原先靠 `post { reloadStrokes() }` 绕开「还在 `endPen` 里」的时序，现在天然满足。
  退出时 `close()` 也排在队尾——`onDestroy` 里刚提交的那次进度一定先落盘，再走关库的 checkpoint。
- **擦除的差异算法从 `LocalCanvasView` 挪进 `LibraryStore.reconcileStrokes`**（可插桩测试），
  并改成**头一段沿用原 id**（`updateStrokePoints`）而不是「删原条 + 全部新插」。
  必须改：写库放到后台之后，「擦 → 落库 → 回推」这条链变长了，用户完全可能在回推到达之前又擦一笔，
  而第二次的期望状态是照着**旧 id** 算出来的；原 id 若已被换成随机新 id，第二次比对会认定
  「库里这些 id 期望状态里一个都没有」，把整页笔迹删光。插桩测试 `回推没到就再擦一次不会把整页笔迹删光`
  在旧实现上实测 **3 段变 0 段**。顺带也对上了 `upsertNote` 那句注释的原意（`created_at` 不被擦除刷新）。
- **修掉一个由此暴露的丢数据 BUG**：`reconcileStrokes` 的入参是**画布上看得见的**笔迹
  （`applyStrokes` 按图层可见性滤过），而它遍历的是库里**全部**笔迹——隐藏图层的笔迹不在入参里，
  于是被当成「被擦光了」全删掉。**藏一个图层再随便擦一下，那一层就没了，界面上什么都看不出来。**
  现在按 Mac `eraseNear` 的 `vis.contains(layerId)` 口径跳过隐藏层。模拟器实测：藏掉 Layer 2
  再擦 7 次，`可见=N/N+1 隐藏图层=1` 的比例始终差 1，`sqlite3` 查 `layerId` 分组那条仍在。

实测凭据（模拟器，`logcat -v threadtime` 的 tid = 18089 = `unireader-store`，主线程是 17814）：
`落笔 page=10 点数=3` 与 `擦除落库：删 0 条，改 1 条，插 1 段`、`框选移动落库：笔迹 2 条 …`
全在 18089；紧随其后的 `回推笔迹 可见=…` 全在 17814。滑动两秒后 `sqlite3` 查 `read_page`
由 9 变 11——进度也确实是经队列写进去的。21 条插桩测试（含新增的 2 条 `StoreQueueTest`：
「只许一条线程碰库 + 执行顺序 = 提交顺序 + 关库排队尾」和 3 条擦除对齐）全绿。

### 9.6 UI 是 demo 品相（2026-07-30 用户提，已重做）

四个界面全是手搓经典 View、布局内联在 `onCreate` 里，**连 `res/` 目录都没有**——主题是框架默认的
`@android:style/Theme.Material.Light.NoActionBar`，于是满屏灰色填充按钮 + 蓝色链接文字，
是 2015 年的样子。顶栏九个纯文字按钮挤在一条横滑条里，两模式还各写了一份、文案要求"逐字一致"
却靠人肉同步——已经飘了（模式2 是 `笔:圆珠笔`、模式1 是 `圆珠笔`）。

用户 2026-07-30 定了两条：**跟随系统深浅色**、顶栏做成**全图标单行 + 溢出菜单**。落地：

- **`res/`**（从无到有）：`values{,-night}/colors.xml` 语义色板（surface / surface_container /
  on_surface / outline / accent / bar_* …）+ `values{,-night}/themes.xml` + **28 个手写
  `VectorDrawable` 图标**。代码里取色一律 `Ui.col(ctx, R.color.xxx)`，深浅色由资源系统自己切，
  没有一处 `if (isDark)`——判断了就一定会漏掉某处。
- **`shared/Ui.kt`**：设计系统（图标按钮/填充按钮/卡片/整行/分隔线/标题体例 + 涟漪与圆角），
  三条硬规矩写在类注释里：扁平（不许渐变高光投影）、原生（涟漪用 `RippleDrawable`、弹层用
  `PopupMenu`）、颜色只走语义名。
- **`shared/TopBar.kt`**：两模式共用的顶栏。各自只声明"我有哪几个键、按下去干什么"；
  模式键的图标随当前模式变（✎⌫✋⬚），开关键（尺子/文字）按下去是 accent 底色而不是给文案加"✓"，
  低频项（夜间/页图/锁缩放/图层/跳页/连接设置/收起顶栏）进 ⋯ 的系统 `PopupMenu`，
  勾选态**每次弹出现算**。页码与缩放的格式化也收敛到这里（100% 时不显示缩放）。
- **窄屏自动收纳**：竖屏 411dp 下六个 48dp 触摸目标 + 页码 + ⋯ 排不下，实测「文字笔记」被裁成
  42px 宽。现在 `reflow()` 在宽度不够时把键收进 ⋯，**触摸目标不缩**（48dp 是无障碍下限，
  为多塞一个键把它压小是拿手指准头换排版）。◀▶ 标了 `spillFirst`（滚动就能翻页，有替代路径），
  且**整组一起收**——只收走一个会让人以为是 BUG。
- **画布底色跟随主题**：`PageCanvasView` 页与页之间从前写死 `#0D1117`，浅色主题下就成了
  「白顶栏 + 黑画布」两个 App 拼在一起。改取 `surface_dim` 并**缓存成字段**——`onDraw` 每帧都跑，
  在里面查资源等于每帧做一次主题解析（同 `reader-perframe` 那类教训）。
- **启动页/书库**：两种模式各一张卡（图标+标题+一句话+主操作），最近打开整行可点、
  右侧只留一个删除图标；书库一条书带一条 3dp 读进度条。
- **十处弹窗全换**（第一轮只改了各界面外壳，弹窗还是裸 `AlertDialog.Builder`——点开哪个都掉回
  2015 年）。新增 `shared/Sheet.kt`：圆角 surface 卡片 + 标题 + 限高滚动的主体 + 右下操作行，
  **仍用 `AlertDialog` 托着**（外点关闭/返回键/输入法顶起/焦点/旋转重建都是系统已经做好的，
  自绘一遍只会漏），只把窗口背景设成透明、外观完全接管。改到的：笔/橡皮、图层、文字笔记编辑器、
  跳页、文档下拉、连接 Mac、目录浏览器、正在打开、两处提示。顺带：
  - 输入框从 Holo 遗风的下划线换成圆角描边框（`PadPanels.inputBox`，各处共用）；
  - 橡皮的「整笔/局部」从给文案加「✓」换成分段控件（选中格 accent 底）；
  - 图层显隐从 `👁`/`🚫` emoji 换成图标（emoji 在不同 ROM 上大小与基线都不一样），
    当前作画层从名字前拼「● 」换成行首一枚 accent 点（名字长了不会被挤掉）；
  - 文档下拉不再用系统 `setSingleChoiceItems`（一列单选圆点，与全 App 语汇不搭），改成勾图标；
  - **连接失败的提示挪进弹层内**：原先写进顶栏的 `statusMsg`，而弹窗正盖着顶栏，用户根本看不见。
- 图标最后按实际引用清了一遍：一开始批量生成 28 枚，溢出菜单走系统 `PopupMenu`（纯文字）之后
  有 11 枚没人用，删掉；补了 `ic_eye/ic_eye_off`（图层显隐语义得是眼睛，不能拿页图那枚顶）
  与 `ic_sync`（「跟随 Mac」）。

过程中踩到并已修的两个真 BUG：
1. **胶囊被截断**（「翻页 · 拖动平移」显示成「翻页 · 拖动平」）：竖向容器里没给 `penStat` 显式
   `LayoutParams`，默认 `MATCH_PARENT` 在 wrap 的父容器里被夹成"最宽那颗"的宽度。两模式都有。
2. **收纳算对了却没生效**：`reflow()` 在 layout 回调里改可见性，触发的 `requestLayout` 会被
   本轮布局吞掉（系统只打一行 `requestLayout() improperly called during layout`）——
   日志说收了「上一页」，屏幕上它还在。改成 `post {}` 到下一帧。

模拟器实测（`uiautomator dump` 的 bounds + `screencap` 原始 RGBA）：收纳后四个图标各 126px 全宽、
无裁切；⋯ 菜单里「上一页/下一页」排在设置项之前；页间缝隙取到 `(242,244,247)` = 浅色 `surface_dim`、
系统切深色后顶栏与胶囊整体转深。**好不好看仍要你自己看**（§11.2）。

### 9.7 PDF 书签（outline）本身可能是坏的——做目录必踩（2026-07-30 Mac 端已踩完并修好）

首版不做目录（§3），下一版做（§12）。这坑 Mac 端刚整个踩过一遍，抄结论即可，别重踩。

**现象**：用户的 `/Volumes/SSD/2027考研/408/408 图书/2027数据结构_高清带书签版.pdf`（404 页、478 个
书签），侧栏目录**不论翻到哪一页，高亮永远钉在最后一项「思维拓展」**；它和「归纳总结」两项的页码
都显示成 1，点了跳回首页。

**根因不在追踪逻辑，在「解不出目标页」被静默当成了第 0 页**。这两项在 PDF 里是**空 destination**
（书签制作工具留下的残项），两个解析器看到的样子还不一样——所以别指望"换个库就没这问题"：

| 解析器 | 这两项的样子 | 其余 476 项 |
|---|---|---|
| PyMuPDF | `page=0, to=Point(0.0, 0.0)` | `to` 都是真实页内坐标 |
| PDFKit | `outline.destination == nil`（直接拒了这个 dest） | `destination` 正常 |

Mac 端 `TOCEntry.build` 当时写的是 `var pageIndex = 0`，解不出就留默认值——「无目标」于此变成
「第 1 页」。而当前项判定是 `flat.last { $0.pageIndex <= currentPage }`，**这个写法隐含要求先序
遍历的页码单调不减**；两个 `pageIndex = 0` 的项又正好排在先序最末，`0 ≤ 任何页` 恒成立，高亮就
永远落在最后一项。页码显示 1、点击跳首页，都是同一个默认值的连带伤害。

**安卓做目录时的三条硬约束**（Mac 已按此修完，见 `Sources/Views/TOCView.swift`）：

1. **目录项的页码必须可空**（Kotlin `Int?`），解不出目标页就是 null，**不许 fallback 到 0**。
   Mac 那边顺手还挡了另一种坏形态：`doc.index(for:)` 返回 `NSNotFound`（= `Int.max`）的越界项。
   安卓侧对应的问题是 **Pdfium 的 bookmark 取不到 dest 时 `pageIdx` 给什么**（0？-1？）
   ——**必须实测，不许假定**，拿上面这本书当样本，它末尾正好有两个坏项。
2. **当前项判定用 argmax，不要用 last**：取「页码 ≤ 当前页」里**页码最大**的那项，并列时取先序
   靠后的（＝更深一层）。正常单调目录下与 `last` 完全等价，但对坏项和乱序书签都免疫——现实里的
   PDF 书签页码**不保证单调**，别把单调当前提。
3. **UI 如实表现**：页码列留空、整行 disabled（Mac 用 `.disabled`；安卓侧 `isEnabled=false`
   + 文字降透明度）、点击不跳。死书签只能如实表现，**不许猜一个页码替它跳**。

**离线验证手法**（不起 App，也别起 App 自己当测试员）：写个二十行脚本把「build + 判定」两段逻辑
照抄一遍，喂真实 PDF，对一串页码把新旧逻辑并排打出来。Mac 端用的是 `swift probe.swift`（PDFKit
可直接 import）；安卓侧等价物是 instrumented test 或 `adb shell` 里跑一次带日志的解析（Pdfium 是
native 库，得在设备/模拟器上跑）。Mac 实测输出（旧逻辑每一行都是「思维拓展」）：

```
page   NEW (fixed)              | OLD (buggy)
p1     (none)                   | [1] 思维拓展
p13    [p13] 2．数据元素          | [1] 思维拓展
p207   [p207] 6.1.1　图的定义     | [1] 思维拓展
p403   [p403] 二、综合应用题       | [1] 思维拓展
```

p1 那行是 `(none)` 而不是某一项：这本书第一个有效书签是 p4「前言」，第 1 页确实无归属。
**别为了"总得高亮点什么"兜底选第一项**——那又是一次拿默认值掩盖真相。

> 这坑属于「静默失效」家族：`pageIndex = 0` 这种默认值不报错、不打日志，只会在下游某个假设
> （页码单调）上炸出一个看起来毫不相干的症状（高亮不动）。**解析外部数据时，"解不出"必须能被
> 表达成一个值，而不是塞个合法的默认值糊过去。**

### 9.8 找工作区：外部存储 / 只认 `.unrd` / 扫描（2026-08-03 用户提，已落地）

用户提了三条：**要能读外部存储上的库**、**选择弹窗必须选到 `.unrd` 才算数**、**拿到权限后可以自动扫描**。

原先的毛病：① 目录浏览器从 `Environment.getExternalStorageDirectory()`（＝内置那块
`/storage/emulated/0`）起步，而 §1 说得很清楚，工作区的常态是放在 **SD 卡 / OTG U 盘 / 同步盘**
上——想够到 `/storage/XXXX-XXXX` 得一级级往上点，中间还夹着 `emulated`/`self` 这种点进去毫无
意义的目录，部分 ROM 干脆列不出来；② 弹窗底下有颗「选当前目录」，等于宣称随便哪个文件夹都能
当工作区，选错换来的只是一句「这里没有 library.sqlite」；③ 找库全靠手翻。

落地：

- **新增 `local/StorageScan.kt`**。
  - `volumes()`：**四条来源合并去重**（按 `canonicalPath`，否则 `/sdcard` 与 `/storage/emulated/0`
    会算成两块）——`StorageManager.storageVolumes`（名字最准，API 30+ 有公开的 `getDirectory()`，
    30 以下只能反射 `getPath()`，被拦就算了）、`getExternalFilesDirs()`（把
    `…/Android/data/<pkg>/files` 剥到 `Android` 的父目录＝卷根，这是 API 30 以下最可靠的一条）、
    `Environment.getExternalStorageDirectory()`、直接列 `/storage` 与 `/mnt/media_rw`（**OTG U 盘**
    在部分 ROM 上只有这条看得见）。**不挑一条用，是全都试**：哪条在哪个 ROM 上失灵事先猜不到。
  - `scan()`：**广度优先**找 `.unrd`（工作区一般就在盘根或 `Documents/` 这种浅处，广度优先
    让最可能要开的那个先出结果，因为是边扫边显示的）。深度上限 6、时限 45s、上限 2 万个文件夹，
    跳过 `Android/`、`.` 开头、`LOST.DIR` 这类；`.unrd` 命中后不再往里钻。
  - **不许静默截断**：没走完（超时/超上限/被停止）时 `Result.truncated` 带原因，界面照原文显示；
    因深度上限没钻的个数也打进日志——「扫不到我的库」十有八九就是埋得比 6 层还深。
  - `.unrd` 里缺 `UniReader/library.sqlite` 的**照样报出来**（日志打 warn）：让用户点开时看到
    `Workspace.check` 给的具体原因，比在这里悄悄滤掉、用户以为「扫不到」要好。
- **浏览器改两层**：第一层是**存储卷**（内部存储 / SD 卡 / U 盘，卷根按「上一级」回到卷列表），
  第二层起才是目录。**只有 `.unrd` 能选中**（accent 书本图标 + 行尾「打开」），普通文件夹只能
  点进去继续找，「选当前目录」已删。进到一个**自己就有 `UniReader/library.sqlite`、名字却不是
  `.unrd`** 的文件夹时，当场说清「改名成 xxx.unrd 再来打开」——否则用户会站在自己的库里点不动。
- **扫描三个入口**：拿到权限且从没扫过 → **自动扫一遍全部卷**（不弹窗，结果落到卡片里的「扫描到
  的工作区」；凭空盖个模态上来是打扰）；卡片上的「重新扫描存储」→ 实时弹层，边扫边冒结果，
  找到就能点开不必等扫完，**关掉窗＝停止扫描**（慢卷上一次几十秒，不给停就只能干等）；
  浏览器里的「在这里扫描」→ 只扫当前这一支。结果存进 `Workspace.scanned`（**全盘扫才置
  `scan_done`**，局部扫只并结果——否则用户就再也等不到那次全盘自动扫描了）；已经在「最近打开」
  里的不在扫描栏重复列一行。

**模拟器能证明的部分**（§11.2）：授权后自动扫描跑起来，`可用存储卷 1 块：Internal shared
storage=/storage/emulated/0` → `找到工作区：…/搬走了.unrd`、`…/Download/内覆盖.unrd`，
`扫描结束：找到 2 个，走过 16 个文件夹，7501ms`（`UniReader/Bg` 同时打了「8358ms（慢卷）」）；
`uiautomator dump` 的 bounds 证明：卷列表→目录→`.unrd` 行尾有「打开」而普通文件夹没有、
「没有后缀」那条提示会出现、扫描结果整行可点并能一路开进书库、开过之后它从扫描栏挪进最近打开
（不重复列）。**证明不了的**：这台模拟器只有一块内置卷，**SD 卡 / OTG U 盘的枚举（来源 ①④）
在真机上到底给不给得到，只能拿真设备验**——见 §11.1 第 28~30 条。

### 9.9 有笔迹就卡 + 连写/擦除闪烁（2026-08-05 用户提，**同日第二版修**）

用户报两条，都在**模式2**（连 Mac 当输入板）：① 有笔迹显示时滚动很卡；② 连续写字上一笔会闪、
擦除时也闪。当天的第一版修（`§11.1` 旧 34/35 条）**效果为零**，两条都没打中根因——记在这里，
因为「没打中」本身是这次最值钱的信息。

**① 卡顿：可见页裁剪救不了正在写字的那一页**

第一版给笔迹层补了可见页裁剪（页图/铺色/图钉本来就有）。方向没错但**减不掉用户实际遇到的那部分**：
你正盯着的、写满字的那一页恰恰就是可见页，一条都裁不掉。

真根因在 `InkRenderer.drawStroke`：压感变宽的三种笔是**每两个点一次 `path.reset()` + `drawPath()`**，
一条 50 点的笔迹就是 50 次 drawPath，一页字几十条就是**每帧几千次**；而且 Path 建在**视口坐标**上，
滚动一像素全部几何都变，HWUI 的路径缓存 100% 落空，每帧从零 tessellate。
（模式2 的 `broadcastStrokes` 还是**整篇**发过来的，所以裁页仍要留着，只是它治的是另一半问题。）

修法两件事，都在 `InkRenderer`：
- **逐段描边 → 逐段轮廓 + 一次 FILL**：每段的描边先用 `Paint.getFillPath` 转成填充轮廓攒进同一条
  Path，整条笔迹收尾只 `drawPath(FILL)` 一次。**这正是 Mac 端已经落地的那一版**
  （`Sources/Views/InkLayers.swift` 的 pencil / default 分支），顺带把一个观感 bug 一起修了——
  逐段各自半透明合成会让相邻段共享的圆头越叠越黑（Mac 那边记的「黑点瑕疵」根因）。
  同时**去掉了安卓这边多出来的「起笔圆点」**：攒轮廓之后它不能留（见下方红线），Mac 的 default 分支
  本来也没有，第一段的 ROUND 线帽天然铺出起点半圆。
- **几何缓存**：轮廓存在**页局部像素坐标**里（原点＝页左上角），画的时候只 `translate`。于是滚动
  不改变任何几何，Path 对象原样复用。缓存 key 直接用 `Stroke` 本身（data class 按内容比较）——
  模式2 每次回传都是新解码出来的对象，按对象身份做 key 会全部落空。
  缩放会改 pw/ph 使几何失效（线宽是屏幕 px、不随缩放变，轮廓必然跟着 zoom 走），
  所以捏合进行中由 `deferRebuild` 挡住重建、改用 canvas 缩放顶一拍，松手后自然重建回精确几何。

> ⚠️ **红线：攒进一条 Path 的子路径不能混绕向**。填充按 WINDING 规则算，`Path.Direction` 与 stroker
> 生成的轮廓绕向若反号，重叠区 winding 抵消成 0，笔迹上会破白洞。stroker 自己产的轮廓绕向恒定
> （「左侧」是相对路径方向定义的，折返段也同号），但**手动 `addCircle` 混进去就不保证**了。
> `InkRendererTest`（插桩）就是守这条：原路折返 / 压感变宽 / 直线三种形状逐像素查中心线不许露白。

**② 闪烁：第一版改错了模式**

第一版改的是 `LocalCanvasView`（模式1，笔迹落本机 SQLite），而用户在**模式2**——`PadView` 一行没动，
所以效果为零。两个现象各有各的根因：

- **连写上一笔闪**：模式2 的真源在 Mac，抬笔后本地只能留着活体层那半笔顶着等 `strokes` 广播。
  但活体层只有**一个槽**，下一笔的 `penDown()` 会无条件清空它——连续快写时上一笔就落进
  「活体层已清、真源还没到」的空窗。修法搬到基类 `PageCanvasView`：收笔即把这一笔乐观并入
  `strokes`（带 `opt:` 前缀的本地 id），擦除/框选/命中判定因此全都自动覆盖到它。
  认领规则是 **FIFO 一条换一条**——Mac 每处理完一条 ink end 就 `broadcastStrokes()` 一次
  （`AppModel.inkEnd`，平板的 e2e 计时正基于这个一一对应），ink 又走 UDP 可靠**有序**流，
  所以「收到一次广播」就意味着最早那条乐观笔必然已在真源里。3 秒兜底超时防 Mac 掉线时挂死笔迹。
  模式1 的这份表恒空（它在 `onInkEnd` 里就自己落地并 `clearCur` 了），第一版的修法照旧有效。
- **擦除闪**：根因在 **Mac 端** ——`AppModel.inkErase` 是**每收到一批擦除点就 `broadcastStrokes()` 一次**，
  回来的必然是滞后一个 RTT 的旧快照，应用它等于把刚擦掉的笔迹恢复出来、下一份再擦掉。
  （不改 Mac：这条协议对别的客户端没毛病，是平板的乐观预览跑在了前面。）

  **这一处连着修错了两刀，都是「客户端单边对账」，值得单独记下来当反面教材：**

  - **第一刀**只挡了「擦除手势进行中」。抬笔时在途还有好几份中途快照，闸门一开挨个应用——
    「删掉了又出现，过一会才真的被删除」（比原来的连续闪更像"删除失败"）。
  - **第二刀**改成**按发出批数记账**：发一批擦除帧记一笔，收一次回声销一笔，账没销完就丢弃。
    它靠猜「一批擦除恰好回一次广播」这个**没写进协议的隐含契约**，还得配超时兜底防回声丢失——
    而那个兜底给每笔账各挂一个「到点减一」的定时器，擦除是 8ms 一批，按住擦一秒就是上百笔账、
    上百个定时器，到点后与正常回声**双份销账**，把账提前销光；账一归零，在途的中途快照就被当成
    「最终状态」应用了。用户实测：「删除笔迹当时被删除了，过一会（切了笔模式等）又出现，然后又消失」。

  > **教训（用户当场点破的）：协议有问题就扩协议，别在单边打补丁。** 客户端根本没有分辨
  > 「这份全量快照是不是含我刚发的输入」所需的信息，缺的这条信息只有真源侧给得出——
  > 靠时序、批数、超时去猜，猜法本身就是 bug 的来源。

  **第三刀（当前实现）：扩协议。** `strokes` 帧加首字段 `u32 ackRel` = 生成这份快照时 Mac 已连续
  处理到的**该客户端** REL 序号（`= UDPReorder.relExpected - 1`），按收件人逐连接填在
  `LANServer.rawSend`（每个客户端的可靠流进度不同，不能由 `AppModel` 填一个值发给所有人）。
  客户端判据收敛成一行：

  ```kotlin
  if (ackRel > 0L && sentRel > ackRel) return   // 这份快照比我本地的乐观状态旧 → 丢弃
  ```

  `sentRel` 取 `UdpSender.sentRel`（已发出的最后一个 REL seq）。这条判据：
  - **不需要超时兜底**——`ackRel` 单调递增且由真源给出，最终必然追上；
  - **不依赖任何隐含契约**——Mac 广播几次、什么时候广播，都不影响判据成立；
  - **顺带收掉了乐观笔迹的逐条配对**：快照一旦满足判据，就说明所有已发出的 `ink end` 都已进真源，
    `pendingInk` 整批清空即可（原先那套 FIFO 认领 + 3 秒超时连同 `pendingErase` 一起删掉了）；
  - `ackRel == 0` = 不适用（模式1、浏览器、UDP 会话还没建起来）→ 照单全收，退回旧行为。

  唯一保留的本地判断是「擦除手势进行中一律信本地」：那一批擦除帧可能还没 flush 出去（8ms 一批），
  `sentRel` 还没涨，判据会误判成「含我全部输入」。

**打点**：`PageCanvasView.onDraw` 每 120 帧记一条 `绘制 N帧 均X.Xms 最差Y.Yms 笔迹=N条(可见页 a~b)
几何重建=N条`。「卡不卡」不能靠感觉——均值和最差值是这次唯一能横向对比的凭据。

### 9.10 手写笔侧键「按了没反应，要按好几次」（2026-08-05 用户提，已修）

用户原话：「app 的触控笔按钮很不灵敏，对比网页来说，特别是写字之后切换橡皮擦要按压多次」；
追问后补充的关键条件是——**笔尖一直压在屏幕上不断笔时，按侧键完全没反应**。

这一条排查里我连着提了三个假设，**前两个都被数据推翻**，过程比结论更值得留：

| 假设 | 怎么否掉的 |
|---|---|
| ① 侧键走 `MotionEvent`（`toolType=ERASER` 或 `buttonState` 置位） | 打点实测：按侧键时 `toolType` 恒 2(STYLUS)、`buttonState` 恒 0x0，一动不动 |
| ② 事件没到应用（沉浸式全屏下系统栏抢焦点） | `getevent -lt /dev/input/event13` 证明内核层 DOWN/UP 一直是齐的、网页也收得到；补了 `窗口焦点=` 打点后实测全程 `true` |
| ③ 见下，成立 | 打点覆盖**所有** action 之后，一眼看出来 |

> 打点自身的盲区也栽过一次：第一版 `dispatchKeyEvent` 的日志只在 `ACTION_DOWN` 时打，而下面正好
> 是「DOWN 丢了只剩 UP」——于是用户按了半天，日志里什么都没有，得出「事件没到应用」的错误结论。
> **打点要覆盖全部分支，否则它自己就是下一个盲区。**

真根因是两件独立的事，凑在一起才成了「很不灵敏」：

- **DOWN 会被系统吞掉，只透传 UP。** 真机日志（书写中按三次侧键）：
  ```
  action=1(UP)                 ← 第一次，DOWN 整个没到
  action=0(DOWN) + action=1(UP)  ← 第二、三次齐全
  ```
  典型的系统全局快捷键行为（在 DOWN 上先判要不要自己吃掉）。而 `PadActivity.dispatchKeyEvent`
  此前**只认 `ACTION_DOWN`**，那一次就静默失效。
  改法：**DOWN 与 UP 谁先到就认谁**，用 `KeyEvent.getDownTime()` 去重——一次按下的 DOWN 与它配对的
  UP 共享同一个 `downTime`，拿它判比时间窗精确：既不会同一次触发两遍，也不误吞快速连按的第二下。
- **`cyclePen()` 少了收笔。** `cycleMode()` 一直有 `if (activePen) endPen()`，`cyclePen()` 没有。
  而 `curStrokePen` 是**落笔那一刻**锁进这一笔的，中途换笔不改写已经在画的这条——所以「一直写字
  不断笔时按切笔」`penIndex` 明明变了、画面却毫无变化，看着就是「没反应」。补上收笔即可。

> 排查工具：`adb shell getevent -p` 列输入设备（本机 `event13` = "Xiaomi Smart Pen Keyboard"，
> KEY 位图里的 `0068`/`006d` 就是两个侧键；笔尖是另一个设备 `NVTCapacitiveTouchScreen`）。
> **侧键与笔尖是两个独立设备**，所以 `getevent -lt /dev/input/event13` 能一刀切开
> 「系统/固件没发」和「应用没收到」——这一步省掉了整条往系统层硬钻的弯路。

### 9.11 一个工作区里**只有第一篇文档能有默认图层**（2026-08-05 发现，**两端都中，未修**）

做 §13 多标签页时撞见的：同时开着两篇，第二篇的图层胶囊显示「图层」而不是「图层：Layer 1」。

根因不在安卓这边的新代码，是**跨平台 schema 的语义问题**（Mac 端同款）：

- `ink_layer.id` 是**全局主键**，而默认图层用的是一个**固定** id
  （`00000000-0000-0000-0000-000000000001`，Mac `InkLayer.defaultID` / 安卓 `LibInkLayer.DEFAULT_ID`，
  作用是「payload 里没有 layerId 的老笔迹隐式归到这一层」）；
- `ensureDefaultLayer` 的插入语句两端都是 `ON CONFLICT(id) DO UPDATE SET name/color/sort/visible`
  ——**不更新 `document_id`**。于是第二篇文档执行它时，只是把第一篇那行的名字原样改了一遍，
  自己一行也没有。

模拟器实证（工作区里先后开 doc-a1、doc-a2）：

```
$ sqlite3 library.sqlite "select id,document_id,name from ink_layer;"
00000000-0000-0000-0000-000000000001|doc-a1|Layer 1     ← 只有第一篇有
$ adb logcat | grep 缺默认图层
I/UniReader/Store: doc-a2 缺默认图层，补建一条        ← 补了，但没插进去
```

**影响**：第二篇起的文档图层面板是空的；它的笔迹落库时 `layerId` 仍写这个固定 id，
指向的却是**别人家**的那一行。当前不会丢数据、也不会串图层可见性（可见性过滤按
`inkLayers(documentId)` 取，取不到就是"全可见"），但只要将来按 id 关联去做重命名/删除/改色，
就会跨文档互相影响。

**这是既有 bug，不是多标签页引入的**（从前一次只开一篇，同样只有工作区里第一篇建得起来），
所以没有顺手在这次改动里动它——**默认图层 id 的语义是三端契约，要改得两端一起改**。
两种改法待定：① 默认图层也用随机 UUID，"没有 layerId 的老笔迹"改成兜底到该文档的第一层；
② `ink_layer` 主键改成 `(id, document_id)`（要迁移，且 Mac 端按 id 删除的地方都要带上 document_id）。

### 9.12 笔侧键长按：小米系统截走、游戏模式放行（2026-11-29 用户提，已写、待实测）

用户要「长按上键弹出工具选择、长按下键弹出选笔」。真机（Pad 6 + 小米智能触控笔）逐层量下来：

- **按键本身**：两个侧键是 BLE 键盘（`Xiaomi Smart Pen Keyboard`，`event13`），`KEY_PAGEUP` / `KEY_PAGEDOWN`，
  内核层的按下 / 松开带真实时长（量到 0.72～1.44 秒），不是一按就发一对。
- **系统截走**：`system_server` 里的 `MiuiStylusShortcutManager`（`miui-services.jar`，jadx 反编译看过）对小米笔的这两个键：
  按下先扣住最多 400ms（于是短按的 DOWN 总是晚到约 144ms、和 UP 一起放行）；**按满 380ms** 触发快捷方式
  （上键 `stylus_partial_screenshot`、下键全屏手写 `note`），这次按键的 DOWN / UP 都不给 App。
  没有设置项能关；例外只有三条：开机向导没走完、下键在 `com.miui.notes` 等三个小米笔记 App 里、**`Settings.Secure gb_boosting = 1`（游戏模式）**。
  曾怀疑是「随手写」辅助服务（`com.miui.handwriting`）截的，不是：它没申请过滤按键的能力，`settings put` 关它也会被系统立刻改回。
- **游戏模式下**：按住期间 DOWN 约 300ms 起每 50ms 重发一次，DOWN 不再被扣（约 5ms 送到），长按完整到 App。
- 🔴 **别用「游戏加速」把 App 加进去**：游戏加速除了置 `gb_boosting` 还会把触摸屏切到只认手指的模式，
  **笔在硬件层就没信号了**（`getevent` 实测：游戏加速里写字 `NVTCapacitivePen` 0 条事件，退回桌面同样写有 1300+ 条）。
  只改 `gb_boosting` 一项：笔照常（60 秒 8356 条），长按不被截。
- **代价**：`MiuiEventBlockerManager`（写字防误触，笔连着时手指先扣 40ms / 8px，见 `PALM-REJECTION-PLAN.md §2.2`）
  在 `gb_boosting = 1` 时关闭，只剩触摸屏芯片自己的手掌识别 + App 的 `TouchGuard`。

做法：

- `shared/StylusGameMode`：阅读界面（`ReaderActivity` / `PadActivity`）`onResume` 置 1、`onPause` 改回 0，**只还原自己设的**
  （进来已是 1 就不接管）；设过的事记 prefs，进程被杀没改回，启动页 `Launcher.onCreate` 里 `recover` 补改。
  要 `WRITE_SECURE_SETTINGS`，用户 adb 授一次：`adb shell pm grant com.xvan.unireader android.permission.WRITE_SECURE_SETTINGS`；
  没授予什么都不做（长按到不了、单击照旧）。日志 `UniReader/GameMode`。
- `shared/StylusSideKeys`（两模式共用）：按满 300ms（比系统的 380ms 短）当场判长按（定时器按 `downTime` 算，重复 DOWN 兜底），
  否则松手判单击；**单击因此改在松手时做**。DOWN 丢了只到 UP 时按 `eventTime - downTime` 判（§9.10 那种情况）。
- 上键：单击切模式 / 长按 `PadPanels.showToolPicker`（模式列表，书写锁定只能点笔记 / 擦除）；
  下键：单击切笔 / 长按 `PadPanels.showPenPicker`（笔列表）。Esc 与键盘快捷键仍走原来的判定。
- 选择窗开着时按键送给对话框，侧键不起作用（点外面或选一项关掉）。
- **2026-11-30 改（模式1，同日用户实测通过）**：用户报「切笔有时有延迟，导致丢笔」。单击原先在松手时做，加上系统扣住按下约 144ms，切换总是晚半拍。
  · 单击改为**按下就切**（`StylusSideKeys` 给了 `onRevertShort`）；按成长按先退回按下前的模式 / 笔（`PageCanvasView.restoreTool`）再弹选择窗。
  · 长按改成**倒计时**（同落笔长按的进度环，`shared/HoldRingView`，画在笔悬停处、不在悬停范围就画在正中）：游戏模式开着 700ms，没开只能 300ms（系统 380ms 截走）。
    起因：实测短按 1～140ms，有一次按了 411ms 被判成长按弹窗。
  · **笔压在屏幕上时侧键一律不认**（用户定）：按下时笔在纸上 → 整次按键丢掉；倒计时中笔落下 → 长按作废（单击已做的留着）。
    中间试过「写字中途切工具、后半段用新工具接着写」，画板上没生效（画板是 `ScratchCanvas`，那版只改了页面画布），用户随后定为写字时完全不处理，那版已撤掉。
  · 日志 `侧键 … 笔在纸上=… → …`（「笔在纸上，忽略这次按键」/「倒计时中笔落下，长按作废」）。
  · 同日模式2 也改成这套（用户要求）：两个阅读界面的接法收进 `shared/SideKeyGlue`（笔在不在纸上 / 悬停位置 / 倒计时环 / 退回）；模式2 切过去再退回都照常同步给 Mac。

## 10. 实施顺序

> 下面各条的「已完成」= **代码完成 + 模拟器/日志/`sqlite3` 对账能证明的部分**。
> 凡要人眼或手感判定的都攒在 **§11.1 待真机验证清单**，不算进「已完成」。

- **M0 骨架**：加 Pdfium 依赖、包结构重排（`shared/` `pad/` `local/`）、启动页 + 权限引导。
  模式2 必须重排后仍能跑通（这是回归基线）。
  ```
  # 依赖同步（首次要联网，不能 --offline）
  # ⚠️ 当时还没有 gradlew，故用 ~/.gradle 缓存里的裸 gradle；2026-08-12 wrapper 已补齐，
  #    现在一律 `cd android && ./gradlew :app:assembleDebug`（见 android/AGENTS.md）
  G=$(echo ~/.gradle/wrapper/dists/gradle-9.5.1-bin/*/gradle-9.5.1/bin/gradle)
  "$G" -p ~/agent-home/uni-reader/android :app:assembleDebug
  ```
  **状态：已完成（2026-07-29）**，离线构建 + 5 条 codec 单测全绿，真机手感待验。落地内容：
  - `shared/Ink.kt` 抽出中立模型（`Pen`/`Pt3`/`Pt2`/`Stroke`/`TextNote`/`Layer`/`RadialItem` +
    `MODE_*`/`RK_*` + 笔型编号↔名字唯一转换点），原先它们嵌在 `pad/WireCodec` 里，
    绘制被绑在线格式上。`PadConst`/`InkRenderer`/`PadOverlays` 一并进 `shared/`；
    **依赖方向已单向：`pad`/`local` → `shared`，`shared` 不 import 任何一边（有 grep 红线可复查）**。
  - `MainActivity` → `pad/PadActivity`；新增 `Launcher`（两模式入口 + 全盘权限引导 + 目录浏览器
    + 最近工作区）与 `local/Workspace.kt`（`.unrd` 校验：库文件在否/可读可写/`-wal` 残留字节数）。
  - `namespace`/`applicationId` 由 `com.xvan.unireader.pad` 改为 `com.xvan.unireader`
    → **旧 demo 是不同包名，需 `adb uninstall com.xvan.unireader.pad`**（host/token 偏好会重置）。
  - 与本方案的两处刻意偏差：① 启动页用**经典 View 而非 Compose**——不为两个按钮把 compose
    编译器插件拉进 AGP 9 的内置 Kotlin 里（后来一路都没引，2026-07-30 索性把 §4 的口径改成经典 View）；
    ② `abiFilters` 只留 `arm64-v8a`（§9.3），**x86_64 模拟器因此装不上**。
  - `PRAGMA wal_checkpoint(TRUNCATE)`（§9.2）属数据层，M1 随 `Sqlite.kt` 一起落地。
- **M1 数据层**：`Sqlite.kt` + `LibraryStore.kt`（schema v7 只读优先）+ `Workspace.kt`。
  **先写单测**：拿一个 Mac 造的真工作区，断言文档数/笔迹条数/payload 字段与 `sqlite3` CLI 一致。
  **状态：已完成（2026-07-29）**。`local/store/` 四件套（Sqlite/LibraryModels/Payloads/LibraryStore）
  + `Workspace.resolvePdf`。10 条**插桩**测试（数据层只能跑在设备上，`android.database.sqlite`
  在 JVM 单测里是空壳）全绿，fixture 用 Mac 真造的工作区、写路径只动 cacheDir 副本。
  实测对上了真 payload：键集恰好 `{color,width,type,points,layerId}`、`color` 的 r/g/b 是 0~255
  而 a 是 0~1、anchor 正是点集包围盒；5 条真笔迹全部解码（ballpoint×3 marker×2 共 142 点）。
  两处踩到的坑已写进代码注释：① Mac 的 `ISO8601DateFormatter` 开了 `.withFractionalSeconds`，
  **不带毫秒的时间戳它解析不出来**会静默回落成「现在」，于是按 `created_at` 排的绘制顺序就乱了
  → 安卓写库固定三位毫秒，不能用 `Instant.toString()`；② payload 一律在原始 JSONObject 上改，
  本端不认识的键必须原样保留。
- **M2 阅读**：`PdfSource` + 抽出 `PageCanvasView` + 文档列表 + 打开 + 进度恢复/保存。
  **验收含 §9.1 的 box 口径比对。**
  **状态：已完成（2026-07-29）**。
  - §9.1 **已验收**：47 页真文档（portrait 与 rotation 后变横向的页混排）两端 47/47 行逐字节相同
    （`tools/dump-page-sizes.swift` vs 安卓 logcat 的 PAGESIZE 行）。做法是**不信 Pdfium 的
    `getPageWidthPoint()`**，自己读 `getPageCropBox()/getPageMediaBox()/getPageRotation()`
    复刻 Mac 的 `PageBitmap.displaySize`。
  - `PageCanvasView` 的抽法：把整个 `PadView` **原地下移**成基类，只把 ~20 处发帧调用换成
    `protected open fun` 钩子——钩子长在原先发帧的同一位置，模式2 行为按构造不变；
    `PadView` 由 1389 行缩到 160 行。`PageImageSource` 同时落地（模式2 包住 PageFetcher）。
  - 进度双向续接实测通过（复原第 1 页 22% → 滑到第 4 页 → 重开落回第 4 页，文件层面核对过）。
  - 两个实测才暴露的 bug：只读连接上不能 checkpoint（FUSE 卷直接 IOERR）；进度复原必须等
    首次真实布局之后（否则 offY 是 width=0 时算的，等于滚到页顶）。
- **M3 手写**：`LocalInkBackend` 落库 + 读盘渲染 + 图层表 + 笔架/图层面板。
  验收：Mac 写的笔迹平板能显示，平板写的 Mac 能显示，形状/粗细/颜色一致。
  **状态：已完成（落笔/擦除/图层归属/回推 2026-07-29；笔架与图层面板 2026-07-30）**。
  - 面板不是新写的：`pad/PadPanels.kt` → `shared/PadPanels.kt`，笔面板参数从 `PadView` 改成基类
    `PageCanvasView`，图层面板的空表文案改由宿主给（两模式的「为什么空」不是一回事）；
    胶囊工厂与 `setTextIfChanged` 进 `shared/Widgets.kt`。**文档下拉没跟着进 shared**——它是纯
    线格式概念（模式1 的书库来自 SQLite），拆成 `pad/PadDocsPicker.kt`，`shared` 不许认识
    `WireCodec`（依赖方向红线，grep 可复查）。
  - 图层三个动作在模式2 里只是「请求」（等 Mac 回权威），模式1 **直接写 `ink_layer` 再整表重读**；
    新建即切为作画图层（同 Mac `layerAdd`）；隐藏只改 `visible`，笔迹数据一条不动。
    面板按**下标**交互（线格式就是按下标发的），所以给面板的列表与宿主换 id 用的列表必须同源
    → `List<LibInkLayer>.toUiLayers()` 是唯一转换点（各查一次库看着等价，实则给了两条能分叉的路，
    错位的表现是「点了图层 2 改到了图层 3」）。
- **M4 编辑**：擦除两模式、尺子、框选移动（含 `InkEdit` 搬运）。
  **状态：核心已完成（2026-07-30）**——擦除两模式随 M3 落地；尺子入口（顶栏「尺子✓」，
  走基类 `toggleRuler`，吸附算法仍是 `PadConst.rulerSnap` 一份）；框选移动落库
  （`LocalCanvasView.onLassoMoveCommit`，与 Mac `applyLassoMove` 逐条对齐）。
  - `InkEdit.translated` 搬成 `shared/InkEdit.kt`。**逐点 clamp**（不是整条按包围盒推回来），
    实测：把一条 h=0.1263 的笔迹上移 0.4692 出界后，`anchor_y=0`、`h` 收缩成 0.1061
    = 0.1263−0.0202，与 Mac 的 `min(1,max(0,…))` 逐位对齐；整体推回的话 h 会保持不变。
  - 命中口径「任一点落框内 + 只动锚定页 + dx/dy 全零不动 + 退化框（宽或高为 0）不动」照抄 Mac；
    可见性过滤靠基类 `strokes`（已滤掉隐藏图层）＝ Mac 的 `vis.contains(layerId)`，
    **实测同一个框在图层可见时命中 1 条、隐藏后命中 0 条**。
  - 落库是 `updateStrokePoints`（id 不变、`created_at` 不变、只 bump `updated_at`），
    整批一个事务；回推后基类自己清预览偏移，与模式2 「等 Mac 广播回来才归位」同构。
  - **剩下的**：文字注解那一半（`rect.intersects(anchor)` 分支）要等 M5 把 kind=0 读进 `notes`。
  - 顺带修：阅读顶栏按钮组改成可横滑 + 页码固定右侧。竖屏 1080 宽下第五个按钮就把页码
    （也是跳页入口）挤出屏幕了，而按钮以后还会加。
- **M5 注解**：文字注解 CRUD + 已有高亮渲染。
  **状态：已完成（2026-07-30）**。
  - `LibraryStore` 补四个门面：`textNotes`（kind=0 → 中立模型，`nx/ny` 取 `anchor_x/anchor_y`，
    **与 Mac `broadcastNotes` 发给平板的两列相同**，两模式标记落点因此一致）、`upsertTextNote`、
    `translateTextNote`、`textFills`。
  - **`upsertTextNote` 的红线：已有注解只改正文**。Mac 建的选区注解带 `quote/rects/color/type_id`
    与有宽高的 anchor，平板上点开改一句话若按「点注解」重建，这些字段连同 anchor 尺寸一起没了，
    且不可逆——与 Mac `applyTextNote` 逐条对齐（新建才是零尺寸 anchor 的点注解；空文本＝删除）。
  - 渲染多了一层 `TextFill`（页图之上、墨迹之下，同 Mac `PageCellView` 层序）：高亮按自身颜色
    0.38，选区注解按类型色/通用暖黄 0.32（`PadConst.FILL`）。**笔记类型是一条 `meta`（`note_types`）
    不是表**，查不到的 `type_id` 回落通用色。首版**只渲染不新建**高亮。
  - M4 剩下的那一半补齐：框选移动现在也移注解。**命中判定必须回库里取带宽高的 anchor**
    （`noteAnchors`）——内存里的 `TextNote` 只有落点一个坐标，拿它判的话 Mac 建的选区注解
    只有左上角那一个点落框才算命中。口径照抄 Mac：`rect ∩ anchor ≠ ∅ || rect ∋ anchor 中心`。
  - 编辑器面板/文字模式开关都是**模式2 那一份**（`shared/PadPanels.showNoteEditor` + 基类
    `noteMode`），模式1 只接了「保存去哪」这一根线。
  - 模拟器凭据（§11.2 的「能证明」那一栏）：插桩测试 16 条全绿（新增 6 条）+ 手工跑完一遍 CRUD——
    落库那行是 `kind=0 page=10 anchor=(0.4546,0.5325,0,0) payload={"quote":"","text":…,"rects":[]}`；
    往库里塞一条 Mac 形状的高亮 + 选区注解后重开，日志 `注解 1 条 铺色 2 片`；框选拖动
    `dx=0.0909 dy=0.1286` 后 anchor 与 payload 里的行框**同步**变成 0.2409/0.4286，
    `quote`/`type_id` 原样在，高亮（kind=3）没被动。人眼的部分（铺色好不好看、图钉位置）进 §11.1。
- **M6 手势**：长按 → 进度环 → 环形选笔盘（本地判定）。
  **状态：已完成（2026-07-30）**。`local/RadialController.kt` 是 Mac `AppModel` 那段判定的
  Kotlin 版：落笔起 1s 定时（`PadConst.LP`）、位移超 14dp 判为在画、呼出即丢弃半笔
  （调基类 `onInkCancel`，等价 Mac 广播的 `inkCancel`）、选择只看角度、中心 hub 为取消区、
  抬笔提交（选笔顺带回笔记模式）。**画盘的代码一行没动**——仍是 `PadOverlays.drawRadial`，
  两模式看到同一个盘。
  - 接线：笔记模式用 ink 流兼作探针，擦除/翻页模式用 probe 流——与模式2 上行给 Mac 的是同一批
    钩子、同一个时机。`RadialController.end()` 返回「这一笔被盘吃掉了」，`LocalCanvasView`
    据此**不落库**：它是一次选择，不是笔迹。
  - 阈值换算：模式2 是 Mac 拿平板上报的 `padGeom.pageW` 折成平板屏幕 dp，模式1 直接用
    `contentWidthDp()`，同一组常量、同一套公式（§8），手感天然一致；y 一律先乘
    `pageAspect(page)` 折成与 x 同尺度再量角/量距。
  - 模拟器凭据：用 `adb shell input stylus motionevent DOWN/MOVE/UP`（分几次调用，中间真的过 1 秒）
    跑完整条链路——按住 1s `长按呼出选笔盘 … 扇区=6`（4 笔 + 橡皮 + 翻页）；原地抬笔
    `选笔盘提交 → 取消区（不选）`；拖向 1 号扇区抬笔 `→ 第 2 支笔` 且顶栏与胶囊变成「钢笔 · 9.0pt」；
    拖向 4 号扇区 `→ 橡皮`，模式变「擦除」；**笔记模式下长按那一次日志里没有 `落笔`**
    （半笔确实没落库），随后快速划一笔照常 `落笔 点数=4`。
    手感（1s 长不长、会不会误触、扇区好不好选）模拟器证明不了，进 §11.1 第 14/15 条。
  - 踩到的坑（已修，留作凭据）：`end()` 里先 `close()` 复位 `highlight` 再提交，于是笔下标恒为 -1
    ——**日志照旧写着「选中第 N 支笔」，笔却没换**。而且只测 0 号扇区发现不了（0 号本来就是当前笔），
    必须换一个扇区才暴露。改法是提交前先把下标取出来。
- **M7 收尾**：最近工作区、异常态文案、日志、真机手感调参。
  **状态：进行中（2026-07-30 做掉三件不依赖设备的）**，剩下的是真机手感调参（等设备）。
  - 阅读顶栏补上**夜间 / 页图显隐 / 锁缩放**：能力早在基类（模式2 一直有这三个键），模式1 只是
    没接按钮。文案与模式2 逐字一致（`日间`/`页图✕`/`🔒`）——两模式得看起来是同一个 App。
    模拟器实测：切夜间后页面像素从 255 变成 26（`nightFilter` 只反页图那一层，墨迹不反）。
  - **工具状态持久化**（`local/ToolPrefs.kt`）：笔（含笔宽与当前选中那支）、橡皮设置、夜间模式
    存 SharedPreferences。模式2 不需要——它的笔架真源在 Mac，连上就整体推下来；模式1 没有 Mac，
    不存的话每次启动都回到基类那四支内置兜底笔，**拖完笔宽一退出就白拖了**。
    设备级、不挂工作区（同 Mac 的 `PenPreset` 存 UserDefaults，不进 `library.sqlite`——
    笔不是工作区的数据，往共享库里塞是越界）。存坏了一律按「没存过」走。
    模拟器实测：把圆珠笔拖到 37pt + 开夜间 → 退出重进，日志 `工具状态已复原：笔 4 支 当前=0
    夜间=true`，胶囊仍是「圆珠笔 · 37.0pt」。
  - **WAL 建不起来的异常态文案**（§9.3 那条）。

## 11. 验收标准（真机）

1. 同一个 `.unrd` 工作区，在 Mac 写一段笔迹 + 一条文字注解 → 拷到平板打开：**位置、粗细、颜色、
   图层归属、页码全部一致**；反向同理。
2. 平板上擦除（局部模式）切出的碎段，回到 Mac 打开与平板所见完全一致（同一套 `splitStroke`）。
3. 阅读进度双向续接：平板读到第 37 页 60% → Mac 打开即在该位置。
4. 页宽高比逐页比对通过（§9.1），含拼页扫描件那种畸形 PDF。
5. 200 页以上大文档：滚动不掉帧、缩放不白屏、内存不爆（LRU 生效）。
6. 模式2 输入板在重构后功能无回归（M0 起每个里程碑都跑一次）。

## 11.1 待真机验证清单（积压，2026-07-30 起攒）

用户 2026-07-30：**设备不在手上，后面统一测试**——所以每个里程碑照旧只做到「模拟器 + 日志 +
宿主机 `sqlite3` 能证明的部分」，凡是要人眼/手感判定的一律记到这里攒着，别在结论里写成「已验收」。
模拟器能证明的和不能证明的边界见 §11.2。

拿到设备后按这个顺序跑，每项都带**要回传的日志**（先 `adb logcat -c`，再
`adb logcat -v threadtime | grep UniReader`）：

| # | 操作 | 期望 | 日志凭据 |
|---|---|---|---|
| 1 | 工作区放 **U 盘/SD/同步盘**，从「最近打开」进书库、再开一篇几百页的文档 | 界面不卡死，各步有「正在打开…」，不出 ANR | `UniReader/Bg` 每步耗时；超 700ms 会带「（慢卷）」 |
| 2 | 读到某页某位置 → 退出 → 重进 | 落回原处（**这条曾静默失效**，见 §9.5 的 `onFirstGeometry`） | `复原滚动 → 第 N 页 x.xxx ok=true` |
| 3 | 开档过程中立刻按返回 | 不崩、不卡；再打开同一工作区正常 | `完成（…ms）但界面已关，丢弃结果` + 紧随其后的 `关闭…`/`wal_checkpoint` |
| 4 | 四种笔各写几笔，与 Mac 并排比 | 形状/粗细/颜色/压感一致。**marker 的混合模式 §9.4 已修**（像素值算准了），这次是看并排观感：荧光笔压在文字/彩图/别的笔迹上，浓淡与 Mac 一致；夜间模式下再看一眼 | `落笔 page=… 点数=… layer=…` |
| 5 | 开尺子写一笔 | 直线 + 45° 吸附是**看上去**的角度 | 落笔 `点数=2` |
| 6 | 局部擦除横穿一条笔迹 | 切成两段，回 Mac 打开与平板所见一致 | `擦除落库：删 N 条，改 M 条，插 K 段` |
| 7 | 框选一片笔迹 → 拖动 → 松手 | **松手到归位之间不该有回弹/跳位**（预览→权威回推那一下） | `框选 page=… 命中 笔迹=N` → `框选移动落库：N 条 dx=… dy=…` |
| 8 | 把笔迹拖出页边 | **形状不变，整团停在边界上**（2026-08-30 改：整团平移先经 `InkEdit.fitTranslation` 夹位移，不再逐点 clamp 压扁；Mac 与模式1 两条权威路径同改，两端仍一致）；画板模式下往页边深处拖再拖回来，形状同样一丝不变 | 同上 + 回 Mac 比对 |
| 8.1 | **画板模式**下把一团笔迹拖进页边扩展区 | ① 形状不变、不挤成一条（渲染档位本地自愈）；② **选中框贴着笔迹**，不从 PDF 页边起算（包围盒 ±∞ 起算）；③ 松手到归位之间不跳位 | Mac 侧 `touch ~/Library/Logs/UniReader-pad.log`：`框选移动 …` + `页边档位 … → …（pad=true）` 各一行 |
| 9 | 图层面板：切换 / 隐藏 / 新建 | 隐藏后那层笔迹不画但数据不丢；新建即成为作画层 | `回推笔迹 可见=N/总数 隐藏图层=K` |
| 10 | 笔面板拖笔宽、改橡皮直径/整笔↔局部/圆环 | 即时生效，胶囊文案跟着变 | 胶囊 = 「笔型 · Xpt」 |
| 11 | 200 页以上大文档滚动/缩放 | 不掉帧、不白屏、内存不爆 | `Choreographer: Skipped` 应为零 |
| 12 | 模式2 输入板连 Mac 跑一遍 | 面板搬进 `shared` 后功能无回归 | 三个面板能开 + 笔迹上行正常 |
| 13 | 竖屏拿平板进阅读界面 | 顶栏按钮可横滑、页码始终在右 | — |
| 14 | 长按呼盘的**手感**（M6）：停 1s 呼出、写字时不该误呼、盘上选扇区 | 进度环起显示的时机不烦人；正常书写一次都不误触发；扇区好选（角度判定） | `长按呼出选笔盘 …` / `选笔盘提交 → …` |
| 15 | 呼出盘那一瞬间**半笔的消失是否突兀**（M6） | 环展开成盘、本地那半笔同时撤掉，不该看到残影或闪一下 | 同上 + 该次没有 `落笔` |
| 16 | Mac 上建一条**选区注解**与一条**高亮**（最好再建个自定义笔记类型），拷到平板打开（M5） | 铺色位置/颜色与 Mac 并排一致；图钉落在 anchor 左上角（与模式2 同）；自定义类型是类型色不是暖黄 | `回推文字注解 N 条，铺色 M 片` |
| 17 | 平板上新建/编辑/删除文字注解，回 Mac 打开（M5） | 位置、正文一致；**Mac 建的选区注解在平板上改完正文，回 Mac 仍是选区注解**（引文/行框/类型/颜色都在） | `文字注解落库 …` / `文字注解删除 …` |
| 18 | 框选一片含注解的区域拖动（M5 补齐的那一半） | 注解跟着走、铺色跟着走；松手到归位之间不回弹 | `框选移动落库：笔迹 N 条，注解 M 条 …` |
| 19 | 阅读顶栏新加的**夜间 / 页图 / 🔒**（M7） | 夜间只反页图不反墨迹（笔迹颜色不变）；关页图＝纯白手写板；锁缩放后双指只能整体拖动 | — |
| 20 | 改笔宽/橡皮/夜间 → 杀进程重开（M7 `ToolPrefs`） | 笔宽、当前那支笔、橡皮档位、夜间都还在 | `工具状态已复原：笔 N 支 当前=i 夜间=…` |
| 21 | 工作区放**真 FAT32/exFAT U 盘**（模拟器的 `/sdcard` 是 FUSE，验不了这条） | 能打开就正常用 + 弹一条「这个卷不支持 WAL」的 Toast；打不开则弹出的原因里列着四种可能，而不是一句「打不开」 | `WAL 没能启用（journal_mode=…）` 或 `带 WAL 标志打不开，退一步…` |
| 22 | **竖屏**拿平板进模式2 输入板（§9.3 已修） | ◀▶/模式/笔/夜间… 能横滑点到，页码固定在右；横屏下延迟指标整行不截断 | — |
| 23 | 工作区放**慢卷**（U 盘/同步盘），连着快写快擦十几笔（§9.5 的队列） | 写的当下不掉帧；**回推晚一拍是否看得出来**——落笔后那一笔从「活体层」换成「库里读回来的」的一瞬有没有闪/挪位；连续擦除时笔迹有没有反复出现又消失 | `StoreQ` 的「等 Xms 跑 Yms（慢卷）」；`落笔`/`擦除落库` 在 `unireader-store`，`回推笔迹` 在主线程 |
| 24 | 慢卷上写完一笔**立刻**按返回退出 | 那一笔不丢（关库排在队尾） | 退出时 `wal_checkpoint(TRUNCATE) → 0` 之前应先有 `落笔 …` |
| 25 | **平板横屏**进阅读区看新顶栏（§9.6） | 六个图标一次排开、不该有键被收进 ⋯；图标认不认得出是哪个功能（尤其"笔尖"这颗墨滴 = 切笔）；开关态的 accent 底色够不够显眼 | 若被收了会有 `顶栏宽度不够（可用 …px），收进溢出菜单：…` |
| 26 | 深浅色各看一遍全 App（§9.6） | 启动页/书库/阅读/输入板四个界面在两种模式下都协调；阅读时页面白底与顶栏的对比度；**夜间模式（反转页图）与系统深色是两件事**，两两组合四种都过一眼 | — |
| 27 | 平板上手指按每个图标（§9.6） | 48dp 触摸目标够不够、误触多不多；⋯ 菜单在横屏下的位置顺不顺手 | — |
| 28 | **插 SD 卡 / OTG U 盘**，进「选择 .unrd 文件夹…」（§9.8，**模拟器只有一块内置卷，这条完全没验**） | 卷列表里除「内部存储」外能看到该卷（名字是卷标而不是一串 UUID 最好），点进去能列目录 | `StorageManager 卷：… → /storage/XXXX-XXXX 状态=mounted` 与 `可用存储卷 N 块：…`；给不到时看是哪条来源缺（`跳过不可读的卷` / `列不了 /storage`） |
| 29 | 在**真 U 盘/大盘**上按「重新扫描存储」（§9.8） | 结果陆续冒出来、界面不卡；45s 时限够不够（不够就会显示「没扫完」，那就得把上限调大或提示进具体文件夹再扫） | `扫描结束：找到 N 个，走过 M 个文件夹，Xms`；没走完会带 `**没走完**：…`；埋太深会有 `有 K 个文件夹超过 6 层没往下钻` |
| 30 | 扫描进行中**关掉扫描窗**（§9.8） | 立刻停，不在后台继续磨 U 盘；已找到的仍留在卡片里 | `用户关掉扫描窗 → 停止扫描` 紧跟 `扫描结束：…**没走完**：被停止` |
| 31 | 用户报的 bug（2026-08-05 已修，编译过未真机验）：平板连着 Mac，Mac 端切换到**另一个窗口**（另一个工作区或同工作区的另一篇文档）再切回来 | 平板不该被重置到文档顶部；来回切几次进度始终跟手（`AppModel.setActive`/`unregister` 补了 `pushCurrentViewport`） | 无专用日志点，肉眼看平板画面是否跳回第 1 页 |
| 32 | 用户报的 bug（2026-08-05 已修，编译+单测过未真机验）：工作区文件夹放在**移动硬盘/外置卷**上、且有文档是「外部文件但与工作区同卷」（`is_relative=1`，不是拷进工作区的那种），在安卓打开 | 不再提示「路径失效」，能正常打开（`Workspace.resolvePdf` 把 `is_relative` 并入 `in_workspace` 同一分支解析） | 打不开会有 `相对路径文件缺失：…`；此前必现的 `location 是外置卷相对路径，首版不解析` 这行日志应彻底消失 |
| 33 | 用户报的 bug（2026-08-05 已修，编译过未真机验）：模式1/模式2 笔记模式下看左下角笔胶囊 | 文字前多一个圆点色块，颜色跟手上这支笔一致；切到翻页/橡皮/框选模式色块消失 | — |
| 34 | ~~笔迹多时滚动/缩放/书写卡~~ **第一版修（可见页裁剪）用户实测效果为零**，真根因与第二版修见 §9.9；本条并入 36 | — | — |
| 35 | ~~连续快速写好几笔上一笔闪~~ **第一版只改了模式1，用户在模式2，效果为零**，见 §9.9；模式1 那半边的修法仍有效但同样未真机验；本条并入 37 | — | — |
| 36 | 用户报的 bug（2026-08-05 **第二版**修，编译+单测+插桩测试过未真机验）：模式2 下文档笔迹多时滚动/缩放/书写（§9.9①） | 明显不卡了。笔迹的**长相不能变**：粗细、浓淡、起收笔与 Mac 并排一致；半透明笔（pencil / 调低了 alpha 的笔）此前每个中点会叠出深色点，现在应当均匀——这一条是**往 Mac 的观感靠**，不是走样 | `绘制 120帧 均X.Xms 最差Y.Yms 笔迹=N条(可见页 a~b) 几何重建=N条`。**要的就是这条**：滚动时「几何重建」应≈0，均值应远小于 16ms；捏合中允许重建为 0（用缩放近似）、松手后一次性重建 |
| 37 | 用户报的 bug（2026-08-05 **第三版**修＝扩协议加 `ackRel`，三端编译+单测+插桩+跨语言向量过，未真机验）：模式2 下连续快速写好几笔 / **按住橡皮擦一片（要擦够 3 秒以上——第二版正是在这个时长上翻车的）** / 擦完立刻切模式或写一笔（§9.9②） | 连写时上一笔不该闪一下再出现；擦除抬笔后笔迹不该"删掉了又出现、过一会才真的删掉"；**切笔/切模式后已删的笔迹不该复活**；擦完立刻写的那一笔不该消失 | 正常情况**不该**出现 `乐观笔迹 opt:N 等真源超时，撤掉` |
| 38 | 第二版顺带改了笔迹几何的构建方式（§9.9①），**模式1 也走同一份代码** | 模式1 写字/擦除/框选一切照旧，笔迹长相与改动前一致 | 同 36 的绘制打点 |
| 39 | **扩了协议，三端必须一起换**：Mac 与平板都装当天的新版；浏览器采集页也**必须重新打包**（`scripts/build-web.sh`，`capture.html` 里内嵌着 `wire.js`） | 新旧混搭时 `strokes` 帧会整体错位 4 字节——症状是笔迹全乱/解不出来；三端都换新后一切正常 | 平板 `WireCodec` 解不出会静默丢帧；浏览器看 devtools 控制台 |
| 40 | 用户报的 bug（2026-08-05 已修，**用户当日真机验过：切换问题已解决**）：**笔尖压在屏幕上不断笔**时按笔杆侧键（§9.10） | 每一次按下都该生效，不用按好几次（DOWN 被系统吞掉时靠 UP 兜底）；书写中按切笔键会**先收笔**，下一笔立刻是新笔——此前 penIndex 变了但正在画的这条仍是旧笔，看着像没反应 | `侧键 keyCode=… action=… 书写中=… 生效=true/false`：连按两次若第二次 `生效=false`，说明 downTime 去重误判，把日志发我 |
| 41 | **标签页栏的观感与触摸**（§13，模拟器只能证明点得到、点得对，证明不了顺不顺手）：横屏/竖屏各看一遍 | 两条栏（57+44dp）叠起来会不会太吃阅读区；34dp 的 × 会不会误触（想切标签结果关掉了）；标签多了横滑找起来烦不烦；工作区芯片够不够显眼 | — |
| 42 | **切标签页的快慢**（§13 的懒装载/LRU）：工作区放 U 盘/同步盘，来回切三四篇（含被卸载过的那篇） | 保活着的应当是**瞬间**；被卸载过的会重开 Pdfium，慢卷上那一下有多长要有个数（超过 1s 就得考虑把 `MAX_LIVE` 调大或加个「正在打开」的过渡） | `保活上限 3 篇：卸载《…》` / `开 PDF …用了 Xms` / `复原滚动 → 第 N 页 … ok=true` |
| 43 | **多标签页的内存**（§13）：开满 8 个标签页、其中两三篇是几百页的大书，来回切 + 各写几笔 | 不 OOM、不卡；切回来那一屏是**缓存命中**（不该白闪一下再出来） | `缓存上限 → 32MB（前台=false）` / `→ 64MB（前台=true）`；OOM 会有 `Choreographer: Skipped` 与 GC 日志 |
| 44 | **切工作区的耗时**（§13）：两个工作区都放在慢卷上，用芯片来回切 | 「正在打开 X…」压得住（不出现连点开出两个）；切回来标签页组与各篇进度都在原处 | `切换工作区 → …` → `库已关，队列结束` → `开工作区库 … 用了 Xms` → `恢复标签页 N 个` |
| 45 | 用户报的 bug（2026-08-12 已修，编译过未真机验）：**模式1** 按笔杆侧键没反应——§9.10 的 `dispatchKeyEvent` 当时只加在了模式2 的 `PadActivity`，模式1 的 `ReaderActivity` 一直没有这个入口，这次照搬同一份（DOWN/UP 谁先到认谁 + downTime 去重；PageUp 切模式 / PageDown 切笔 / Esc 清框选） | 模式1 每次按下都生效，不用按好几次；书写中按切笔键先收笔、下一笔是新笔（`cyclePen` 的收笔逻辑在共享基类，两模式同一份） | `侧键 keyCode=… action=… 书写中=… 生效=true/false`：连按两次若第二次 `生效=false`，说明 downTime 去重误判，把日志发我 |
| 46 | **双指滚动模式**（2026-08-12 用户需求，§14，编译过未真机验）：模式1 / 模式2 的 ⋯ 里开「双指滚动（防误触）」，然后按平时写字的姿势用一段 | 落笔前虎口/小指蹭到屏幕**不再滑走页面**；两指滚动跟手、同时还能捏合缩放；单指轻点图钉仍能开草稿纸、按住图钉仍能拖；**划一道再抬手不该开出一张草稿纸**（`gestureBlocked`）。关掉开关一切回到原样 | — |
| 47 | **草稿纸上双指整体挪动**（§14.2 顺带修的旧缺陷，两端都改了） | 双指齐挪能拖动纸（此前纹丝不动，只有捏合才动）；双指滚动模式下这条是纸唯一的平移方式，务必确认跟手、不漂 | — |
| 48 | **顶栏新增的 🔒**（§14.3）：横屏/竖屏各看一眼，开着锁双指捏合 | 图标认得出是锁；开着时是 accent 底色；捏合只整体拖动、倍率不变；**杀进程重开后锁与双指滚动都还在**（模式1） | `工具状态已复原：… 锁缩放=true 双指滚动=…`；窄屏被收进 ⋯ 会有 `顶栏宽度不够…收进溢出菜单：锁定缩放` |
| 49 | **模式2 历史设备**（2026-08-12 用户需求，§15，名单规则已在平板上跑过插桩测试，**整条链路未真机验**）：连一次 Mac，退出重进看弹窗顶部；**再把 Mac 的 UniReader 关掉重开**，点同一条 | ① 列表主行是**机器名**（如「xVan 的 MacBook Pro」）而不是 IP——显示 IP 就说明 `/info` 没通，看日志那条；② 点一行直接连上；③ 垃圾桶点了立刻消失、重进不复现；④ **Mac 重开 App 之后点同一条仍能连上**（配对码已持久化，这是这次的重点）；⑤ 面板点「重置配对码」→ 二维码变了、平板被踢，此时点历史条目应当 authFail 且弹窗**带着那台的 host** 重开，重扫后照常连上 | `记入历史设备：<ip>（名字=…）` / `历史设备改名：<ip> → …` / 探测失败会有 `/info 探测失败（<ip>）…` / `移除历史设备：<ip>`；Mac 侧配对码看 `defaults read tech.xvanturing.UniReader pairingToken` |
| 50 | **模式2 页图清晰度**（2026-08-13，§16）：平板不再吃 Mac 写死的 1600px，改按 `pw()` 归档报 `?w=`。Pad 6 横屏 zoom=1 现在拿 2381px（受「窄页最多放大 4 倍」上限，A4 到不了满 2880）。**同一本书跟模式1 并排看** | ① 字比改动前锐；② 与模式1 观感应基本一致（此前模式2 明显糊一档）；③ **翻页/滚动等不等得住**——这是取舍的另一头：模拟器实测高清那趟 537~744ms。真嫌慢就降档，只改 `shared/PageWidths.kt` 的 `STEPS` 末档 | `页图 #N@2880 等 Mac Xms + 下载 Yms + 解码 Zms = Wms，KKKB → 2381x3367 30MB`；Mac 侧 `touch ~/Library/Logs/UniReader-pad.log` 后看 `[PAD]` 行 |
| 51 | **两趟取图的观感**（2026-08-13，§16）：先贴 1080 低清、再换目标档。滚动一段、翻几页 | 占位不再是灰块；**「先糊后清」这一下扎不扎眼**——若觉得跳变明显，把 `PageWidths.PREVIEW` 从 1080 提到 1440（代价是低清那趟也变慢）。高清到货后**不该再变糊**（`hiDone` 判据挡住了低清后到） | 同 50，一页会有**两行**日志（`@1080` 与 `@2880`），低清那行应当明显早到 |
| 52 | **JPEG q85 的画质**（2026-08-13，§16）：默认从 PNG 换成 JPEG，理由是高分辨率下 PNG 编码要 130~260ms 且占 `LANServer` 那条串行队列（字节数**没省**，反多 7~11%） | 扫描件正文/公式/细线上有没有可见压缩痕迹。对照组直接改 URL：`http://<mac>:8770/page.png?i=N&w=2880&f=png` 是无损原样。觉得糊只调 `PageRenderer.defaultJPEGQuality` 一个数 | `栅格 X + JPEG q85 编码 Y，2381×3367px → KKKB` |
| 53 | **模式2 长时间用的内存**（2026-08-13，§16）：位图从 14.5MB/页涨到 30MB/页，缓存改成按字节（堆的 1/3，Pad 6 约 85MB）。连着读半小时、切后台再回来 | 不卡、不闪白；**切后台回来 App 还在**（被系统杀掉就说明 PSS 太高，要么降档要么上区域解码）。模拟器实测 PSS 277MB、native heap 204MB、无 OOM——但那是 8GB 平板之外的口径 | `页图缓存额度 XXMB（堆上限 YYMB）`（连上时打一行）；被杀看 `logcat -b events | grep am_kill` |
| 54 | **新建工作区**（2026-08-30）：启动页「打开工作区」卡上的「新建」→ 选存放位置 → 起名 → 创建。**分别在内部存储、SD 卡、U 盘上各建一个** | ① 建出 `<名字>.unrd/{UniReader/library.sqlite, PDFs/}`；② 建完直接进书库、书库是空的；③ 重名当场报「这里已经有…」而**不覆盖**；④ **建出来的库拿回 Mac 能直接打开**（这条是整件事的验收点） | `UniReader/WS` 的 `新建工作区：…` + `UniReader/Schema` 的 `建库 … schema=v12 name=…` |
| 55 | **添加 PDF**（2026-08-30）：书库右上「＋」→ 浏览到几个 PDF 逐个点。**挑一个 200MB 以上的**，再挑一个放在 U 盘上的 | ① 点下去那行立刻变「添加中…」、完事变「已添加」，**窗不关**能接着加下一本；② 关窗后书库列出这几本，页数正确；③ 大文件期间界面不卡死（hash + 拷贝都在队列线程）；④ 同一个文件再点一次 → 「已在库中」，**不会多出一本书** | `UniReader/Import` 的 `已添加《…》N 页 …B → PDFs/<uuid>.pdf`；`UniReader/StoreQ` 的耗时（超 700ms 带「（慢卷）」） |
| 56 | **建库 + 加书 + 写笔迹一条龙，然后把整个 .unrd 拷回 Mac 打开** | 文档、页数、笔迹、图层全在，Mac 侧不报 schema 错。（宿主机已验：安卓建的 8 张表 / 5 个索引 / 每一列与 Mac 全新 v12 库逐列一致，但**真库跑一遍**才算数） | Mac 侧 `LibraryStore` 不出 `schema_version=…` 警告 |
| 57 | **文案瘦身后的观感**（2026-08-30）：启动页、权限卡、书库空态、目录浏览器 | 长段落换成一行 ⓘ 小提示之后，**该说的还说得清吗**——尤其没授权时那张卡、和第一次进空工作区那一屏 | 无（纯观感） |
| 59 | ✅ 09-27 用户实测效果不错。**双指滚动不带缩放（2026-09-27 第三版，`shared/TouchGuard.kt` 的 `PinchSplit`，两模式 + 草稿纸/画板）**：阅读页与画板上双指往上/往下滚，再正常捏合放大缩小 | 双指滚动时倍率不再抖；捏合（含一指按住一指外拉）仍然立刻跟手，**起手没有要先挪一段才生效的感觉**；边滚边捏只缩一部分 | `UniReader/Pinch`：`双指 N帧 指距×a 实际缩放×b 中点走了Cdp`——滚动时 a 偏离 1 而 b≈1；若仍抖，把几行原样发来调 `R0/R1` |
| 60 | ✅ 09-27 用户实测效果不错。**笔靠近时屏蔽手指（2026-09-27，`PenProximity`）**：开着 / 关着双指滚动各写一段，重点是落笔前手侧面先着屏 | 笔在悬停范围内时手侧面碰屏不再滚动 / 缩放；手先着屏、笔随后靠近或落下时，画面回到手着屏之前（1 秒内）；笔拿开 0.3 秒后手指滚动恢复正常 | `UniReader/Palm`：`笔进入/离开悬停范围`、`手指落下 … 接触长/短 … → 忽略（笔在附近）`、`手指手势判为误触（笔靠近/笔落下/系统判为手掌），画面还原`。**如果从来没有「笔进入悬停范围」**＝这台设备在手指按着时不报悬停，那就只剩「笔落下还原」那一道 |
| 61 | 09-27 用户初测「目前还不错」，细节待后续反馈。**手背误触单指滚动三开关（2026-09-27，`PalmSettings`，⋯ 里四颗键，默认前三开、左手关）**：关掉双指滚动，按平时姿势写一段 | 写字过程中手背蹭屏不再滚走（②③挡住）；即使滚了也只挪一点、不甩出去（①）；笔离开悬停范围 0.6s 后单指滚动、快速翻页照常带惯性；写完字马上双指滚动不被③挡；顶栏小手在手指被挡时变灰、能用时正常；左手开关打开后屏蔽区到笔尖左下方；每个开关单独关掉后对应行为恢复原样 | `UniReader/Palm`：`→ 忽略（在书写手的位置）`、`短促划动（…ms …dp）判为误触，不甩惯性`、启动时 `防误触设置：…` |
| 62 | **Markdown 笔记的 callout + 引用里的块公式（2026-11-20，`MARKDOWN-NOTES-PLAN.md §23`，JVM 单测过，未真机验）**：笔记里写 `> [!example]` / `> [!warning]- 标题` / `> [!tip]+` 各一段，再写一段 `> $$x^2$$` 与多行 `> $$` ⏎ `> \frac{a}{b}` ⏎ `> $$`；模式1 阅读态看、模式2 让 Mac 开着这篇看 | ① callout 是类型色淡底 + 左边竖条 + 粗体类型色标题，没写标题显示类型名（Example）；② 带 `-` 的一开始只有标题、点标题展开，`+` 的反过来，▸ / ▾ 跟着变；③ 深色模式下颜色看得清（蓝 / 紫换亮一档）；④ 引用里的公式按块显示（分式不缩小）、留在引用的竖条里；⑤ 气泡 / 习题里写 callout 显示成一行粗体标题 | 无（观感） |
| 63 | **手机小屏四项（2026-11-20，§17，编译过，未真机验）**：iQOO 手机上开一个有分组、有画板 / 笔记 / 网页的服务器工作区 | ① ~~书库页的分段折叠 / 紧凑行~~（同日书库页去掉，作废，见 §17.1）；② 点一本没下载的书：弹层有「取消下载」「后台下载」，取消 = 只停这一本、列表照旧；后台下载 = 弹层收起、提示一句、通知栏有进度，下完提示「《…》下载完成」、列表刷新、**不自动跳进阅读界面**；返回键 / 点弹层外面同「后台下载」；③ 阅读界面标签栏：左边只剩文件夹图标，中间整条是当前那篇（带类型图标），右边一个数字方块；点标题或方块出整屏卡片（两列，横屏三列），卡片有缩略图（切走过 / 开总览时截的）、× 能关、点了切过去，右上 + 新开一篇、返回键收起；平板 / 分屏拖宽后自动换回横排标签；④ 抽屉「书库」下面一排「文档 / 画板 / 笔记 / 网页」，带条数；在画板 / 笔记 / 网页标签上开抽屉直接停对应那一类；文档分组标题也能收起，和书库页收起状态是同一份 | 无（观感）；缩略图截不了时 `UniReader/Reader` 有 `截标签缩略图失败` |
| 64 | **书库页去掉（2026-11-20，§17.1，编译过，未真机验）** | ① 启动页点工作区直接进阅读界面、停在上次那篇；全新 / 空工作区直接弹出抽屉书库；关掉最后一个标签不退出、弹出抽屉书库；返回键回启动页；② 抽屉「书库 → 文档」表头：「+」能添加 PDF（窗不关可连加，关窗后列表出现）、「工作区操作」里各项能用（服务器工作区：立即同步；本地：上传到服务器后同步状态一行出现、做成离线副本）；表头下同步状态随同步变化；③ 长按书 → 改名后标签标题跟着变、移到分组、删除（开着的标签先关、回收站能找回）；长按分组标题 → 改名 / 解散；④ 没下载的书行尾「未下载」，点开问要不要下载；⑤ 「+」里有网页、笔记（目录能展开收起、和抽屉同步）、添加 PDF | 无（观感） |
| 58 | **扫描页对齐（模式1 只读，2026-09-17，`SCAN-ALIGN-PLAN.md`，编译 + JVM 单测 111/0 过，未真机验；用户同日：「安卓先标记一下待测试」）**：Mac 上对一本扫描书开「对齐扫描页」并写几笔 / 加几条高亮，把工作区给平板打开（直接开或建离线副本） | ① 页面是**转正**的，转的方向与 Mac 相同（不是反向更斜）；② 笔迹 / 高亮 / 图钉位置与 Mac 并排一致；③ 文字清晰度可接受（多了一次重采样，可能略软）；④ 最大缩放档来回滚不卡、不闪退（出图时多一张中间位图）；⑤ 参考窗里看同一本也是转正的；⑥ 离线副本：Mac 上切开关后同步，报告里有「扫描页对齐设置」一条，平板再开跟着变 | `UniReader/Pdf` 的 `…扫描页对齐已开：W=… 戳=…，原始页尺寸与表不符 N 页`（N 应为 0）；`PAGESIZE（扫描页对齐已开…）` |
| 65 | **笔侧键长按（2026-11-29，§9.12，已装到 Pad 6、未实测）**：先 `adb shell pm grant com.xvan.unireader android.permission.WRITE_SECURE_SETTINGS`，App **不要**加进「游戏加速」 | ① 两种模式里上键单击切模式、下键单击切笔；② 上键按住约 0.3 秒弹「选择工具」、下键弹「选择笔」，不再出截图 / 全屏手写；③ 阅读界面里笔照常写；④ 回到桌面后长按上键又会截图（gb_boosting 改回了 0）；⑤ 写字时手掌误触有没有变多（系统那层防误触关了） | `UniReader/GameMode` 进入 / 离开各一行；`侧键 … → 按下… / 松开 → 单击（按住 Nms）/ … 长按` |
| 66 | **侧键按下就切 + 长按倒计时 + 写字时不认侧键（2026-11-30，§9.12 末条，模式1，**用户同日真机实测通过**）** | ① 侧键一按下工具 / 笔立刻变（顶栏同步），不等松手；② 按住侧键：笔尖处出现进度环，走满（约 0.7 秒）才弹选择窗，弹窗前工具先退回原来的；③ 平常的快按不会再误弹窗；④ 笔压在屏幕上写字时按侧键完全没反应；⑤ 倒计时中笔落下写字 → 不弹窗 | `侧键 … 笔在纸上=… → 按下 → 单击（满 700ms 改判长按）` / `笔在纸上，忽略这次按键` / `倒计时中笔落下，长按作废` |
| 67 | **模式2 侧键同模式1（2026-11-30，§9.12 末条，已装到 Pad 6；模式1 换成共用代码后用户确认不闪退，模式2 本身未测）**：连着 Mac | 同 66 的 ①～⑤；另看 ⑥ Mac 上的工具 / 笔跟着变，长按退回后 Mac 也是原来的那支 | 同 66 |

> **真机（Pad 6，WiFi，竖屏 1800→2160 档）与模拟器的账完全不同，别拿模拟器的数去排优先级**：
> 堆上限 256MB / 缓存额度 85MB / 位图 25MB 一页；**下载+解码只要 97~216ms**（模拟器要 152~770ms，
> 它的解码慢 3~5 倍），而 `等 Mac` 是 **205~716ms**——8 张页图并发时，慢的全在 Mac 那条**串行**
> 服务队列上排队（每张栅格~30ms + JPEG 编码~16ms，串起来就是几百 ms）。
> 也就是说：**真机上的下一个瓶颈在服务端队列，不在平板解码**。要动就是把页图渲染挪出
> `LANServer` 那条 queue（PDFKit 单文档不能并行，但至少别再和 WS/笔迹 RT 抢同一条），
> 这跟区域解码是两件事，别混。
>
> §16 那批（50~53）**没做**第二步「`BitmapRegionDecoder` 只解可见带」：两趟取图上去之后它的性价比明显变差
> （首屏已经不等了，剩下的只是高清早到 ~180ms + 内存 30MB→5MB），而它要动 `shared/PageCanvasView`
> 的绘制热路径、**模式1 也吃同一份代码**。用户 2026-08-13 拍板：先真机用一段，真觉得卡或被后台杀再上。

## 11.2 模拟器能证明什么、不能证明什么

**能**（所以这些已经算验过了，不必重跑）：落库字段与 Mac 逐字段一致（宿主机 `sqlite3` 对账）、
线程归属（`logcat -v threadtime` 的 tid）、命中判定的数量与范围（框选/擦除的日志）、
时序（谁先谁后）、数据不丢（条数与 id）。

> 补充（2026-07-30）：**像素值是能证明的**——`adb exec-out screencap` 出原始 RGBA 逐点读，
> 拿去对混合公式，§9.4 就是这么定的案（白底 + 压在蓝笔上两组，与 W3C multiply 逐位相符）。
> 「颜色对不对」和「好不好看」是两件事，前者算得出来，后者仍要人眼。
> 布局同理：`uiautomator dump` 的 bounds 能证明按钮点得到、页码没被顶出屏幕（§9.3），
> 但证明不了比例好不好看。

**不能**：笔迹观感（浓淡在真实纸面/夜间下顺不顺眼——数值对了不等于好看）、手感（吸附/惯性/拖动回弹）、
真实慢卷的耗时（production 模拟器上 `adb root` 与 `drop_caches` 都不可用，冷缓存复现不了）、
横屏平板的布局比例、手写笔硬件（压感曲线、侧键、hover）。

> 三个模拟器验证的坑（会让人误判成 bug）：核对库必须连 `-wal`/`-shm` 一起 pull，否则读到旧数据；
> 点击要按 `uiautomator dump` 出的文本定位而不是记坐标（最近列表会重排）；
> `input stylus swipe` 的终点只走到全程 ~80%，短行程更夸张——靠日志里的实际归一化框对，别信自己给的坐标。

## 12. 未决 / 下一版

- 文字层相关：目录（**动手前先读 §9.7**，Mac 端踩过的坏书签坑照抄结论即可）、全文搜索、
  文字选择与复制、**新建高亮**（首版只渲染已有的）。
- OCR（Paddle 云 API，无桌面依赖，`ocr_page` 表已在 schema 里预留）。
- 书库管理：导入 PDF、多路径探测、variant 合并、重定位、`is_relative` 外置卷路径。
- 两端并发写的真正方案（租约 / 增量同步 / 走局域网）。
- 标签页的二期（见 §13.7）：拖拽排序、长按菜单（关闭其它/全部关闭）；跨工作区混排一条栏（首版明确不做）。
- **默认图层的 id 语义（§9.11）**：一个工作区里只有第一篇文档建得起默认图层行，两端同病，要一起改。
- Windows 版——schema 已经是跨平台契约，这份文档的 §6 对它同样适用。

## 13. 多标签页 + 快捷切工作区（2026-08-05 用户需求，已落地）

用户原话：「安卓模式1，做下 可以多tab 打开工作区的多个pdf，也可以快捷切换多个工作区」。

### 13.1 两条拍板（问过用户）

- **标签页属于工作区**（不是「浏览器那样跨工作区混排一条栏」）：同一时刻只开**一个**工作区的库，
  切到另一个工作区时整组标签页收起、换成那个工作区自己的一组，**切回来原样恢复**。
  混排要同时挂多份 `library.sqlite` 连接（各带一份 WAL），与 §9.2 的单写者约束顶着来，
  内存与句柄也翻倍——用户选了前者。
- **切工作区的入口 = 标签页栏最左的工作区芯片**（`[考研资料 ⌄]`），点开列「最近打开 + 上次扫描到的」，
  末尾一项「打开其它 .unrd…」跳启动页（目录浏览器与扫描都在那儿，不在阅读界面里重造一遍）。

### 13.2 界面

顶栏（`shared/TopBar`，两模式共用）下面加一条 44dp 的标签页栏 `local/DocTabsBar.kt`：

```
┌──────────────────────────────────────────┐
│ [考研资料 ⌄] │ 线性代数讲义 ×│ 概率论笔记 ×│ + │   ← 44dp，只有模式1 有
├──────────────────────────────────────────┤
│  ◀ ▶   ✎ 笔 尺 文              3/412  ⋯  │   ← 原顶栏 57dp
```

- 工作区芯片与「+」**不随标签横滑**（芯片是切工作区的唯一入口，必须常驻；标签多了中间那段自己滚）。
- 当前标签 = accent 底 + accent 字；重建后自动把当前标签滚进视野。
- **触摸目标这里破例低于 48dp**（芯片高 34、× 命中 34）：顶栏已经 57dp，再叠一条 56dp 就吃掉 113dp
  的阅读区。标签栏是次级导航且每个动作都有替代路径（切标签也能从「+」的列表点，关标签不影响数据），
  **顶栏那条 48dp 下限不动**。观感与误触待真机（§11.1 第 41 条）。
- 「+」弹的是本工作区的文档列表（顺序同书库，与 Mac 一致），已开着的标「已在标签页里」，点它＝切过去。
- 书库列表（`LibraryActivity`）也标出来了：标题变 accent + 行尾「已在标签页里」，顶部计数带「N 个在标签页里」。

### 13.3 架构：`ReaderActivity` 从「一篇文档」变成「一个工作区」

| | 从前 | 现在 |
|---|---|---|
| 库连接 | 每开一篇开一份 | **一个工作区一份**，全部标签页共用同一条 `StoreQueue` |
| 画布 | 一块 `LocalCanvasView` | 一篇一块，同一个 `FrameLayout` 里只有当前那块 `VISIBLE` |
| 打开 | 一跳（库 + Pdfium 同一个后台作业） | **两跳**：库队列上读文档行/路径/笔迹 → 回主线程 → `Bg` 开 Pdfium |
| 进度 | Activity 上一份 | 每个标签页各一份，切走即落库 |

两跳不合并的理由：开 Pdfium 要读**全部**页尺寸表（几百页是秒级），压在库队列上会连带堵住别的标签页的
落笔与进度写入。

**懒装载 + LRU 保活**（内存账，`MAX_LIVE = 3`）：

- 标签页只有被激活过才装载；没装载的在内存里只有 id 和标题。
- 装载过的留着（切回来是瞬间的），超过 3 篇就把最久没看的那篇**卸掉**（关 Pdfium、移除画布）；
  卸载前进度已落库，下次点它就是一次普通的打开，落回原处。
- 退到背景的标签页：`PageCanvasView.trimImages()` 丢掉页图位图（一页 1080×1500 就是 6MB），
  `PdfSource.setForeground(false)` 把 Pdfium 位图缓存从「堆的 1/3」缩到 32MB。
  **不缩就是三份各占堆的 1/3 = 必然 OOM**；缩到 32MB 又刚好留住刚才那一屏，切回来是缓存命中不闪白。
  切回前台必须显式 `refreshImages()`——`GONE→VISIBLE` 尺寸没变不会走 `onSizeChanged`，
  没人调 `ensureImages` 的话那一屏永远补不回来。
- 工具（笔/橡皮/夜间/模式…）是**设备级**的：新开一篇从已经开着的那块画布抄一份（`copyTools`），
  一块都没有才从 `ToolPrefs` 复原。不这么做的话每开一篇都跳回默认笔、夜间模式还会闪一下白。

**队列是全工作区共用的，所以每个作业都得认准自己那一篇**：图层/笔迹/进度的闭包里捏着 `Tab` 与它的
`docId`，作业在队列里排队时用户完全可能已经切到别的标签页了（回调里再用「当前标签页」就写错文档了）。

### 13.4 持久化：`local/TabSet.kt`

`SharedPreferences("tabs")`，**键 = 工作区绝对路径**，值 = `{docs:[document.id…], active:i}`。

- **只存开着哪几篇 + 当前是第几篇，不存进度**：读到第几页/缩放多少是文档自己的属性，真源在
  `document` 的四列上（与 Mac 同一份），存两份必然分叉。
- **不进 `library.sqlite`**：这是本机这台设备的界面状态，塞进库会跟着 `.unrd` 搬到 Mac 上去
  （同 `ToolPrefs` 的理由，§6 的红线）。
- 恢复时**库里没有的 id 直接丢掉**（Mac 上删过文档），否则栏上会挂一个点开就报错的标签页。
- 关掉最后一个标签页 = 退出阅读界面回书库，同时把这条记录删掉（不留空壳）。

### 13.5 入口与返回栈

`ReaderActivity.start()` 带 `REORDER_TO_FRONT | SINGLE_TOP`（manifest 里也声明 `singleTop`）：
已经开着就把**同一个实例**调到前台走 `onNewIntent`（同工作区＝加/切标签页；换了工作区＝整组换掉），
叠第二个实例等于同一个库开两份。**不用 `CLEAR_TOP`**：那会把书库从栈里清掉，返回键就直接回启动页了。

按返回键仍是「退出阅读界面回书库」（标签页组留在 prefs 里，下次开这个工作区照旧恢复）。

### 13.6 已在模拟器上验过的（§11.2 口径：数据/时序/栈状态能证明，观感手感不能）

开 2 个测试工作区（A：3 篇 / B：4 篇）跑完整条链路，全程无崩溃、无 `WindowLeaked`：

- 开/切/关标签页；切走再切回来**页码与滚动位置原样**（5/8 → 1/12 → 5/8）。
- 进度按篇落库（`document.read_page/read_frac` 逐条对过）；标签页组 prefs 逐字对过。
- 切工作区：旧库 `库已关，队列结束` → 新库开出来 → 恢复它自己的那组；切回来又原样恢复
  （含「复原滚动 → 第 5 页 0.441 ok=true」）。
- LRU：开第 4 篇时 `保活上限 3 篇：卸载《…》（最久没看）` + `关闭 b1.pdf`；再点回被卸的那篇能重新装载。
- 前后台缓存额度：`缓存上限 → 64MB（前台=true）` / `→ 32MB（前台=false）`。
- 两个标签页各写一笔，`note` 表里**各自挂在自己的 document_id 上**（共用队列没串档）。
- `打开其它 .unrd…` → 启动页 → 另一个工作区 → 点文档：栈里始终只有**一个** `ReaderActivity`
  记录，走的是 `onNewIntent` → `切换工作区 →`。
- 冷启（`am force-stop` 后重进）标签页组照旧恢复。

### 13.7 没做 / 取舍

- 标签页**上限 8**，满了提示「先关掉一个」——不自动关（悄悄关掉用户开着的东西比拒绝更糟）。
- 不做标签拖拽排序、不做长按菜单（关闭其它/全部关闭）——首版先看用得顺不顺。
- 不做跨工作区混排（见 13.1）。
- 空标签页组（第一次开这个工作区）会**自动弹文档列表**，不停在一块空白上让人猜。

## 14. 防误触：双指滚动模式 + 锁缩放常驻（2026-08-12 用户需求）

用户两条：**① 模式1 的缩放锁定提到顶栏并持久化；② 网站与平板都加「双指滚动」模式减少误触
（双指滚动仍可缩放）**。②「三端都加」是问过用户后定的（逻辑本来就在两模式共用的基类里，
模式1 只多一行菜单声明）。

### 14.1 双指滚动模式在挡什么

已有两道防线挡的是**书写期间**：笔落下后忽略一切手指（`activePen`）、接触面积超
`PadConst.PALM` 的忽略。挡不住的是**落笔之前**——虎口/小指先蹭到屏幕那一下面积不大、笔也还
没 down，于是被当成正经的单指平移，页面直接滑走。

所以这个模式只做一件事：**单指划动不再平移**。滚动与缩放一律双指（双指本来就同时管缩放和整体
拖动，`pinchMove` 的锚点比例始终跟随中点，所以「双指滚动依然可以缩放」是天然成立的，不必另做）。

单指仍然能做的两件事都是**刻意动作**、不会是误触，故不挡：
- 轻点草稿纸图钉 = 打开那张纸；
- 按住图钉拖过死区 = 页内拖动图钉（`pinDragCandidate` 分支在平移判定之前）。

一个坑：单指划一道再抬手，`panStarted` 仍是 false，**会掉进「单击」那条路去开图钉**。所以挡下
的那一下要记一笔（`gestureBlocked` / web 的 `G.gestureBlocked`），抬手时把单击判定一起否掉，
否则误触换个门又进来了。

### 14.2 三端落点

| 端 | 开关放哪 | 实现 |
|---|---|---|
| 模式1 独立版 | ⋯ 菜单「双指滚动（防误触）」，**存 `ToolPrefs`** | 基类 `PageCanvasView.twoFingerScroll` |
| 模式2 输入板 | ⋯ 菜单同名项（不持久化，同该模式其它开关） | 同上，两模式共用这一份 |
| 网页采集页 | 顶栏图标（两个指尖 + 上下箭头），`S.twoFinger` 回显 | `G.twoFinger`，闸门在 `input.ts` 的死区判定处 |

草稿纸那块画布**跟着页内画布走**（宿主每次 `refreshHud`/`refresh` 幂等抄一次
`scratch.canvas.twoFingerScroll`）——用户开的是一个模式，不是两个。

顺带修掉一个原来就有的缺陷：**草稿纸上双指整体挪动拖不动纸**。两处 `pinchMove`（安卓
`ScratchCanvas` / web `scratch.ts`）都只按中点做缩放锚点，两指齐挪时 factor≈1、`zoomAt` 原地
返回，于是纸纹丝不动——页内那份不受影响（它用的是「固定内容比例跟随中点」的算法）。现在两处都
按中点位移补一次平移。不修的话双指滚动模式下草稿纸等于被钉死。

### 14.3 锁缩放常驻

`ReaderActivity`/`PadActivity` 顶栏都加了 🔒 图标（`res/drawable/ic_lock.xml`，几何抄网页那把
锁），原 ⋯ 里的那一项撤掉——窄屏排不下时 `TopBar` 会自己把它收回 ⋯，行为不丢。**两模式一起加**：
顶栏是共用那一份，键的顺序刻意保持一致（`shared/TopBar.kt` 的开篇纪律）。

持久化只做模式1（`ToolPrefs` 新增 `zoomLocked`/`twoFingerScroll`）：模式2 的工具真源在 Mac，
它自己那几个本地开关一向不存。改完即存、不等 `onPause`——设一次用很久的偏好，被系统杀在后台就
白设了（`saveTools()`）。

## 15. 模式2「历史设备」（2026-08-12 用户需求）

用户：**连 Mac 时做历史设备记录，方便选择，设备名就用连接的那台机器的主机名**。

原先连接弹窗只记住**最后一次**成功的 host/token（`prefs("conn")` 两个键），家里/办公室两台 Mac
来回换就得重新扫码或者背 IP。现在每次 authOK 都往名单里记一条，弹窗顶部列出来点一下就连。

### 15.1 机器名从哪来：新增 HTTP `/info`，**不动线格式**

Mac 侧 `LANServer.route` 加一条 `GET /info` →
`{"name":"xVan 的 MacBook Pro","hostName":"xvans-macbook-pro.local"}`
（`Host.current().localizedName` + `ProcessInfo.hostName`，`JSONSerialization` 拼——机器名里
带中文/引号是常态，手拼字符串一定漏转义）。

**为什么不塞进 `authOK`**：线格式动一个字节就是三端同步 + 重出字节向量（`PROTOCOL.md` 开头的
红线），而这只是一句展示用的文本，不值得。不校验 token，与 `/page.png`、`/health` 同级——机器名
在同一局域网里本来就是公开的（Bonjour/SMB 都在广播）。

安卓侧 `KnownMacs.probeName` 在 authOK 之后问一句（OkHttp，3s 超时）。**探不到不是错误**：名字
留空，列表退回显示 IP（`Entry.label`），下次连上再补。连的是**旧版 Mac**（没有这条路由）时也是
这个下场，功能不残废。

### 15.2 名单规则（`pad/KnownMacs.kt`，纯函数那半截有测试）

- 存 `prefs("conn")` 的 `devices` 键（与 host/token/showGraph 同一份——都是「连接设置」）：
  `[{host, token, name, at}]`，最多 8 条，**存的时候就截断**。
- **重连同一台保留已探到的名字**：不然每次重连列表都会先闪回 IP、等 `/info` 回来才变回机器名。
- **换了 IP 就清掉同名的旧地址**（`renamed`）：DHCP 换个地址就多一条僵尸记录（token 还是旧的，
  点了必失败）。代价是同一局域网里两台**电脑名称完全相同**的 Mac 会互相顶掉——真撞上重扫一次码
  就回来，比堆死条目划算。
- **Mac 侧 token 已改成持久**（2026-08-12 用户拍板，`Pairing.persistentToken` 存 `UserDefaults`）：
  原先每次启动现生成，Mac 重开 App 后名单里的 token 就不认了 → 点历史条目必 authFail，名单只剩
  「省了打 IP」这点用。现在同一台 Mac 长期是同一个码，点一下就真能连上。要作废旧码用面板上的
  **「重置配对码」**（`LANServer.resetToken()`，旧码立即失效、连着的平板被踢，需重扫）。
- 即便如此，**authFail 之后弹窗要带着这次尝试的 host/token 重开**（原先是从 prefs 里读最后一次
  **成功**的那组，等于把刚点的那台冲掉了）——重置过配对码、或名单里存着更早的旧码时都会走到这条。
  条目本身不删：IP 通常没变，扫个码就接上。

`KnownMacsTest` 是**插桩**测试而不是 JVM 单测：这几个函数落在 `org.json` 与 `android.util.Log`
上，两者在 JVM 单测里都是空壳，一调就抛 not mocked。

### 15.3 界面

连接弹窗顶部「历史设备」：`ic_monitor` + 机器名 + 灰色一行 IP，右侧垃圾桶移除；点整行 = 回填输入
框并直接连（连不上时弹窗重开，手上还是这组值）。行的样式走 `PadPanels.twoLineRow`——启动页的
「最近打开 / 扫描结果 / 存储卷」原本各写了一份私有实现，这次一并挪进 `shared` 共用。

## 17. 手机小屏适配（2026-11-20 用户需求，模式1 为主，标签栏 / 抽屉两模式共用）

用户在 iQOO 手机（360dp 宽）上用模式1 报了四条：书库页没有分组折叠、太长；下载 PDF 不能取消也不能收起弹层；
标签栏连一个标签都显示不全，要「浏览器那种页面卡片」；抽屉的书库要再拆开（画板 / Markdown 笔记 / 网页作为二级页签）。

- **窄屏的判定**：`Ui.isCompact`（`screenWidthDp < 600`，同习题页 `setCompact` 的口径）；标签栏按**条自己的宽度**切（`DocTabsBar.view.onSizeChanged`），转屏 / 分屏拖宽跟着换。平板的排法一律不变。
- **书库页**（`LibraryActivity`）：每段一个能收起的标题 `Ui.foldHeader`（箭头 + 组名 + 条数，整行点）。段 = 文档的每个分组（没有分组时整个文档列表一段「文档」）+ 画板笔记 / 笔记 / 习题 / 网页。
  收起状态 `local/LibFoldState`（prefs `libFolds`，按工作区路径，存**收起了的**键，默认全展开），文档分组的键 `DocGroups.foldKey` 与抽屉共用。
  窄屏下一行书收紧：标题一行省略、信息行短写法并进「未下载」，约 110dp → 70dp。
- **下载弹层**（`ServerUi.downloadPdf`）：「取消下载」= `PdfDownloadService.cancel(ws, id)` 只停这一本（排队的照下；通知上的「取消」仍是全部停，`cancelDropsQueue` 区分）；
  「后台下载」/ 返回键 / 点外面 = 收起弹层、照下。回调多一个 `hidden`：书库页收起过的下完不自动打开、只刷新 + 提示；阅读界面照旧（下完还停在那个标签就装上）。
- **标签总览**（`shared/TabOverview`，`DocTabsBar.compact` 时用）：标签栏 `[📁⌄] │ [当前那篇] [N] +`，点标题或数字出整屏卡片；卡片 = 类型图标 + 标题 + 一行小字（`DocTabsBar.TabInfo`）+ ×（`closable`）+ 缩略图。
  缩略图由宿主截（模式1 `ReaderActivity.captureThumb`：`PixelCopy` 取顶栏以下、上面一截，缩到 170dp 宽；切走那一篇时截一次、开总览前截当前这篇），模式2 不截、显示类型图标。返回键先收总览（两个宿主的 `onBackPressed`）。
- **抽屉书库二级页签**（`ReaderDrawer.libSub`）：文档 / 画板 / 笔记 / 网页，只列宿主设过的那几类（模式2 只有文档 + 画板），只有一类时不显示；
  `pageKind` 多三种 `KIND_BOARD / NOTE / WEB`：在这些标签上开抽屉直接停「书库」里对应那一类，PDF 标签沿用上次。文档分组标题能收起（`docCollapsed`，宿主读写 `LibFoldState` 里 `doc:` 开头的键）。
- 待真机验：§11.1 第 63 条。

### 17.1 书库页去掉（同日用户：「首页直接移除吧，打开就是工作区」）

- 启动页点工作区（或新建完）直接 `ReaderActivity.start(dir, "")`：恢复上次的标签页；一个都没有（含关掉最后一个）就留在工作区里、
  打开抽屉的「书库」（`ReaderActivity.showNoTabs`）。返回键回启动页。`LibraryActivity` 整个删掉，书库页的折叠那一节随之作废（只剩抽屉文档分组的收起，`LibFoldState`）。
- 书库页上独有的东西搬进阅读界面（`local/WorkspaceActions`，写库走阅读界面那条队列）：抽屉「书库 → 文档」表头 = 工作区名 +「添加 PDF」+「工作区操作」（立即同步 / 变回本地 / 上传到服务器 /
  做成离线副本 / 同步预览 / 回收站）+ 下一行同步状态（点 = 立即同步，删得太多时 = 确认）；长按一本书 = 改名 / 移到分组 / 删除，长按分组标题 = 改名 / 解散；
  本机没有 PDF 的书行尾一句「未下载 / 没有离线 / 找不到 PDF」。上传 / 变回本地做完把工作区关了再开（`reopenWorkspace`），同步会话按新身份重建。
- 「+」选择框补全：文档 / 画板 / 网页（+ 导入网页文件夹）/ Markdown 笔记（按目录折叠，展开状态与抽屉同一份）/ 添加 PDF。
- 待真机验：§11.1 第 64 条。
