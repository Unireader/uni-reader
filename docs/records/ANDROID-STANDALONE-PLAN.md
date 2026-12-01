# 安卓模式1 独立版 · 实现记录

> 从 docs/ANDROID-STANDALONE-PLAN.md 挪出（2026-12-01）；编号与原文件一致。现状以原文件「现状摘要」为准。

## 9. 关键风险与坑

> 本文件只收这一章里挪出来的小节（9.4 / 9.5 / 9.6 / 9.8 / 9.9 / 9.10），其余小节（9.1~9.3、9.7、9.11、9.12）仍在原文件。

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

## 13. 多标签页 + 快捷切工作区

> 本文件只收这一章里挪出来的 13.6，其余小节仍在原文件。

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
