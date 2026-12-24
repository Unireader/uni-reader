# 手写公式识别 — 调研

> 状态：**2026-12-04 调研 + 用户真实草稿实测完（§5.2）；2026-12-24 用户定识别走两条：交给 Agent、用户自己填的视觉接口，不做本机模型（§8）；同日第一期在 Mac 上做完（§9：框选笔迹 → 识别为公式），待用户拿真的接口试**。§2 的准确率是论文 / 厂商自报，用户笔迹上的实测见 §5.2。

## 现状摘要

- 用户要「手写公式识别」：把笔迹认成 LaTeX。用在哪已定（§7）：Markdown 笔记里的手写块 + PDF 上的手写笔记，用笔在平板上写，笔迹存工作区按 id 引用，识别后保不保留笔迹由用户选。
- 我们手里的笔迹：每笔是有序的点列 `[x, y, 压力]`（`InkModel.swift`，`InkPoint = SIMD3<Float>`），**笔画先后有、每点时间戳没有**。
  所以两条路都走得通：直接交笔画（在线识别），或者先画成图再识别（离线识别，和公式 OCR 同一类问题）。
- 已有的可复用件：本机 OCR 服务 `ocr-services`（用户自己的仓库，PP-OCRv6 跑在 MLX 上，job 接口同 Paddle 云端，`LocalOCR.swift`）；
  App 已带 `mlx-swift-lm`，里面的 **MLXVLM 能跑 Qwen2.5-VL / Qwen3-VL / GLM-OCR 等视觉模型**（现在只用了 MLXEmbedders）；Agent 面板（ACP）本身能看图。
- **识别怎么做（§8，2026-12-24 用户定）**：两条——① 把笔迹出图交给 Agent 认；② 用户在设置里填一个支持图片输入的接口，App 直接调。**不做本机模型**
  （§4 里「本机优先」那套建议、§2.2 / §2.3 的本机模型都不接了，留着只当调研记录）。
- **实测结论（§5.2，301 工作区草稿 45 段）**：PP-FormulaNet 不能用（最好 5 段完全一致）；本机最好的是 Uni-MuMER-Qwen3-VL-4B（19 段、字符错误率 10.0%、1.2 秒 / 段）
  和 TexTeller（16 段、11.1%、0.29 秒 / 段、约 1.1 GB）；微调模型带题干反而更差。都还不够好（完全一致四成上下）。
- 原先列的三项本机后续实验（Uni-MuMER 量化再测、Qwen3-VL 原版带题干、TexTeller 初稿 + Uni-MuMER 复核）随 §8 不做了。
  §7 的两个入口（Markdown 手写块、PDF 手写笔记 = 草稿纸子类 §7.1）不依赖识别，可以先做；动手前还要和用户对的几处列在 §8.3。
- 复现：样本导出 `spike/ink-math-export.swift`、挑样 `spike/ink-math-sheet.swift`、答案 `spike/ink-math-truth.tsv`、识别与打分 `spike/ink-math-eval/`（环境装在 `build/ink-math-venv*`，模型在 `~/.cache/huggingface`）。
  三个 Python 环境 2026-12-23 删掉腾地方，要再跑先 `bash spike/ink-math-eval/restore-envs.sh`（按 `requirements-*.txt` 里当时的确切版本装回来，用户跑）。

## 1. 两类做法

| | 在线（交笔画） | 离线（画成图再认） |
|---|---|---|
| 输入 | 每笔的点列（有先后） | 笔迹按包围盒渲染成 PNG |
| 优点 | 笔画先后能帮着区分连笔 / 重叠；能边写边出结果 | 和印刷公式 OCR 共用模型，选择多；Mac / 安卓 / 服务器都能接 |
| 缺点 | 现成可用的基本只有商业产品（MyScript、Mathpix） | 丢掉笔画先后；写得挤时比在线差一些 |

## 2. 候选方案

### 2.1 商业 / 云端

| 方案 | 输入 | 平台 | 费用 / 许可 | 评价 |
|---|---|---|---|---|
| **Mathpix Strokes API**（`v3/strokes`） | 笔画（x、y 数组） | 任意（HTTP） | 按会话计：每月前 1000 次免费，之后约 $0.01 / 次，量大更便宜 | 最省事、业界口碑最好；要联网、要账号，笔迹会发到对方服务器 |
| **MyScript iink SDK** | 笔画，实时 | **只有 Android / iOS / Windows**，没有 macOS | 商业授权，价格要询价 | 体验最好（边写边认、涂改手势、能解算），但 Mac 端用不了，只能给安卓独立模式用 |
| 通用多模态大模型（Claude / Gemini / Qwen 等） | 图 | 任意 | 按 token | 不用额外接：画成图交给 Agent 就行；零样本的手写公式准确率明显不如专用模型（Uni-MuMER 论文里 Gemini 2.5 Flash 零样本比微调模型低约 24 个百分点），每次要几秒 |

### 2.2 本机开源模型（离线，图片输入）

| 模型 | 规模 | 许可 | 手写 | 接法 |
|---|---|---|---|---|
| **TexTeller** | ViT 编码 + Transformer 解码（解码器 ONNX 约 900 MB） | Apache-2.0 | 训练里混了手写数据，作者称手写 / 印刷基准都领先；支持中英混排公式 | 加进 `ocr-services`（Python / ONNX），或转 Core ML 进 App |
| **UniMERNet** | 约 100M～325M 参数 | Apache-2.0 | 训练集 UniMER-1M 含手写子集 | 同上 |
| **PP-FormulaNet**（S / L / plus） | S 很小、L 较大 | Apache-2.0 | 训练数据主要是 arXiv 印刷公式，手写没看到公开数字 | 和现有 PaddleOCR 体系最近，`ocr-services` 接它改动最小 |
| **Texo** | 20M 参数，浏览器里都能跑 | **AGPL-3.0**（要注意许可） | 论文只报印刷公式 | 小，但许可和手写效果都不合适 |

### 2.3 本机视觉小模型（MLX，App 里已有依赖）

| 模型 | 说明 |
|---|---|
| **Uni-MuMER**（NeurIPS 2025） | 在 Qwen2.5-VL-3B 上全量微调的手写公式专用模型，CROHME / HME100K（HME100K 是中文场景手写）上报告的成绩最好；作者说数据、模型、代码都放在 GitHub（`BFlameSwift/Uni-MuMER`），**权重许可待核对**。Qwen2.5-VL 正是 MLXVLM 支持的结构，4 位量化约 2 GB 内存 |
| Qwen3-VL（2B / 4B / 8B）零样本 | 通用模型，不用训练；手写公式零样本不如 Uni-MuMER。有论文用 LoRA 在 CROHME 上微调 Qwen3-VL（报告 CROHME 2019 完全一致约 44%，没用官方评测工具，参考价值有限） |
| GLM-OCR | MLXVLM 也支持，主打文档 OCR，手写公式效果未知 |

### 2.4 走不通的

- **Apple 系统接口**：WWDC26 给 PencilKit 加了设备端手写识别，但只认文字、只认 PencilKit 画布里的笔迹（我们的阅读区不是 PencilKit）；
  「数学笔记」的识别没有开放给第三方；Foundation Models 新加了图片输入，但它是通用模型，数学公式识别效果没有资料，macOS 上能不能用也没核实。
- **Google ML Kit 数字墨水识别**：只认文字、表情、形状，不认公式。
- **自己训练在线模型**：Google 的 MathWriting 数据集（23 万条手写 + 40 万条合成，笔画 + LaTeX）是 **CC BY-NC-SA**（不许商用），而且训练、部署工作量大，不划算。

## 3. 和现有结构的关系

- **笔迹来源**：平板笔迹以 Mac 为真源（平板模式 1 / 2 的笔都落在 Mac），安卓独立模式在平板本机。Mac 侧做一次就能覆盖平板模式。
- **截取**：按选区里的笔画求包围盒，白底黑笔渲染成图（线宽统一、留边），扫描页对齐的变换照规矩带上（`SCAN-ALIGN-PLAN.md`）。在线接口直接交选中的笔画。
- **后端可换**：仿 `OCRBackend` 做一个「公式识别后端」设置（关 / 本机服务 / App 内模型 / Mathpix），结果统一成 LaTeX 字符串。
- **显示 / 校对**：识别结果用 Markdown 引擎（RaTeX）当场预览，用户改完再插入；不自动改任何正文（红线 9 的精神）。
- **安卓**：本机服务 / Mathpix 这两类走 HTTP，安卓能直接复用；App 内 MLX 模型只有 Mac 能用。

## 4. 初步建议

1. **识别后端**：先接两类，按 §5 实测结果定默认。
   - 本机：在 `ocr-services` 里加一个公式识别接口（TexTeller 或 UniMERNet，二选一按实测），Mac 和安卓都能用、笔迹不出局域网；
     或者 App 内用 MLXVLM 跑 Uni-MuMER（不用另起服务，但只有 Mac，要下载约 2 GB 模型）。
   - 云端：Mathpix Strokes（交笔画、准确率高、每月 1000 次以内免费），给不想装服务的情况兜底。
2. **使用流程**：框选笔迹 → 识别 → 预览 LaTeX、可改 → 插入笔记 / 批注 / 作答框。
3. 先不做「边写边认」：要么上 MyScript（Mac 没有），要么在线模型自己训练，都不划算。

## 5. 下一步：用真实笔迹实测

- 从用户工作区里挑 30～50 段手写公式（考研数学 / 408 常见的：分式、根号、积分、求和、矩阵、上下标、中文夹公式），导出成「笔画 JSON + 渲染 PNG + 人工写的标准 LaTeX」。
- 候选：TexTeller、UniMERNet、PP-FormulaNet、Uni-MuMER（MLX）、Qwen3-VL-4B 零样本、Mathpix Strokes（要用户开账号）。
- 指标：完全一致率、按 RaTeX 渲染后看起来一样的比例、单条耗时、内存。
- 测试脚本放 `spike/`，模型和依赖由用户装（按项目规矩给安装脚本）。

### 5.1 样本（2026-12-04，用户指定 301 工作区的习题草稿纸）

- 来源：301 工作区（数学）65 道题的草稿纸（每题一篇画板，`group_name = 'exercise'`），共 13271 笔。草稿写得快、摆得散、有涂改和圈画，比框选好的公式难。
- 导出：`spike/ink-math-export.swift`（库先 `sqlite3 .backup` 复制再读，只读）→ `build/spike-out/ink-math/`：整张图 + 笔画 JSON，
  并按「落笔先后 + 位置远近」自动切段（1429 段；分式偶尔被拆开、旁边的箭头会带进来——正式功能里由用户框选，不靠自动切段）。
- 挑样：`spike/ink-math-sheet.swift` 拼总览图，从 120 段候选里挑出 46 段写完整的式子；标准答案在 `spike/ink-math-truth.tsv`。
  覆盖分式、上下标、积分、极限、矩阵 / 行列式、希腊字母、分段函数、一段中文夹公式。
- 答案由 Claude 看图写初稿（看得到题干），用户在本地核对页（`build/spike-out/ink-math/review.html`，KaTeX 渲染 + 可改）核对后定稿 **45 段**：
  剔除 1 段（F857884C-07：用户原本就漏写了加号，Claude 照题干补上了），改 1 段（FD2ED9ED-05 的指数是 `x_n+1`）。
  顺带的结论：**Claude 看图 + 题干，46 段里 44 段和用户定稿一致**；另有一段只写了半截的汉字「有非零解」是照题干补全的——题干对草稿识别帮助很大。
  （答案以 Claude 初稿为底核对，可能有没被发现的错，同一错法会让「Claude 看图」这一组的成绩偏高。）
- 打分：`spike/ink-math-eval/score.py`（规整写法差异后比完全一致 + 字符错误率 + 每段秒数）；PP-FormulaNet：`setup-paddle.sh`（用户跑）+ `run_paddle.py`。

### 5.2 结果（2026-12-04，45 段，Mac 36 GB 内存）

| 方案 | 完全一致 | 字符错误率 | 每段耗时 | 模型大小 | 备注 |
|---|---|---|---|---|---|
| PP-FormulaNet_plus-S | 1 | 58.2% | 0.13 秒 | 小 | CPU（PaddlePaddle 3.2，paddleocr 3.8） |
| PP-FormulaNet_plus-M | 3 | 39.3% | 0.47 秒 | 中 | 同上 |
| PP-FormulaNet_plus-L | 5 | 37.9% | 4.25 秒 | 大 | 同上 |
| **TexTeller** | 16 | 11.1% | **0.29 秒** | 约 1.1 GB | GPU（MPS，PyTorch），`run_texteller.py` |
| Uni-MuMER-Qwen2.5-VL-3B | 18 | 15.6% | 1.06 秒 | 约 15 GB（fp32 原样） | MLX（mlx-vlm 0.8.2），`--lenient` |
| Uni-MuMER-Qwen2.5-VL-3B 带题干 | 12 | 66.2% | 1.38 秒 | 同上 | 12 段把题干里的式子抄进输出——微调模型不会把题干当参考 |
| **Uni-MuMER-Qwen3-VL-4B** | **19** | **10.0%** | 1.20 秒 | 约 17 GB（fp32 原样） | MLX，先 `prep_qwen3vl.py` 改配置 |
| Claude 看图（带题干） | 44 / 46 | — | — | — | 答案初稿，见 §5.1（有偏高的可能） |

- 打分的规整（`score.py`）只抹显示一样的写法差异：空白、`\left`/`\right`、外层 `\[ \]`、`\dfrac`、单字符花括号、句末点 / 逗号、
  `[\begin{matrix}…]` = `bmatrix`、`|…|` = `vmatrix`、`\{\begin{matrix}…` = `cases`、不带反斜杠的函数名（`ln` = `\ln`，只差正体 / 斜体）。
- PP-FormulaNet 三档都不能用：训练数据是印刷公式，草稿手写错得离谱（`[\frac{\arcsin x-x}{x}` → `\int\frac{d\tan x}{x}`）。
- 共同难点：连笔的字母（`\ln`、`a_n` 写成一笔）、潦草的 `|A|`、只写了半截的汉字（「有非零解」三个模型都认不出）。
- Uni-MuMER 两个模型的权重是 fp32 原样存的，量化到 8 / 4 位能小很多、也可能更快，准确率要再测。
- 跑通时的坑：paddleocr 要 `paddlex[ocr]`；Uni-MuMER-3B 的权重多存了一份 `lm_head`（与词嵌入逐位相同，`--lenient` 跳过）；
  Uni-MuMER-Qwen3-VL-4B 的配置是 transformers 5 的写法（`rope_parameters`），mlx-vlm 0.8.2 不认，`prep_qwen3vl.py` 改成旧写法、权重不动。

## 6. 待用户定

> 2026-12-24：第 1 问 §7 已定；第 2、3 问 §8 已定（能用云端，不做本机）。下面是当时的原文。

1. 主要用在哪：转进笔记 / 批注？习题手写作答识别后给 Agent 判？还是让笔迹能被搜到？（决定要不要上边写边认、要不要整页识别）
2. 能不能用云端（笔迹会发到 Mathpix 之类的第三方）？
3. 本机方案偏向哪种：加进 `ocr-services`（Mac + 安卓都能用），还是 App 内模型（只 Mac，不用起服务）？

## 7. 用在哪：Markdown 手写块 + PDF 手写笔记（2026-12-04 用户定）

用户原话：「md 输入公式的时候可以先绘制（自定义块），然后还可以识别为文字」；「pdf 还需要加一个手写笔记（不在 pdf 上直接写，类似文字笔记可以隐藏，控制显示区域大小）」；
「实际写入肯定是用笔在 pad 上写入的」；「保存还是存到工作区，然后引用，后面如果需要做导出 md，那么就渲染为图片去替换」；「识别后用户自己处理是否保留」。

已定：
- **两个入口**：① Markdown 笔记里的手写块（自定义块，同 ```grapher / ```anim 的接法）；② PDF 上的手写笔记（钉在页上，同文字笔记一样能隐藏、能调显示区域大小，不往 PDF 页面上直接写）。
- **用笔在平板上写**（Pad 6）。Mac 只显示、整理、识别。
- **笔迹存工作区、按 id 引用**：笔记正文 / PDF 笔记里只存引用。导出 Markdown 时把手写块渲染成图片替换掉。
- **识别后保不保留笔迹由用户选**（识别结果预览、可改；插入后笔迹留着还是删掉，每次让用户选）。

初步落点（待确认，动手前先和用户对一遍）：
- 笔迹本体复用**画板**（`board_note` + `board_item`）：习题草稿纸已经是「一篇画板，`board_note.id` 被别处引用、`group_name` 标用途、画板列表滤掉它」（`EXERCISE-PLAN.md §29`），
  手写块 / 手写笔记照此各占一个 `group_name`。好处：存储、离线镜像同步、平板模式 2 的画板写入链路、分块出图都是现成的。
- PDF 手写笔记：见 §7.1（用户提议并让我定：在 PDF 草稿纸上加子类，不另起画板）。
- Markdown 手写块：围栏里只写画板 id（加可选的显示高度），编辑区里显示画板出图、点它到平板上写；识别后把整块换成 `$$…$$`（或保留块、在下面插入公式，按用户当次的选择）。
- 待查：引擎自定义块的 `replaceSource` 能不能换掉整个块（含围栏）；安卓模式 1 / 独立模式怎么写进这种画板；导出 Markdown 现在有没有入口。

### 7.1 PDF 手写笔记 = 草稿纸的子类（2026-12-04 定）

用户：「pdf 的手写笔记，就用 pdf 的草稿纸，改一下应该就好了」「或者在这个基础上加一个子分类。你来决定吧」。定为**子类**，不改现有草稿纸：
现有草稿纸是打开后盖满阅读区的无限白板（演算用，`REQUIREMENTS.md §1.8`），手写笔记是钉在页上的小卡片，直接改会让已有的草稿纸行为变掉；
两者笔迹、存储、平板写入、出图完全一样，差的只是「怎么显示」，所以做成同一张表里的一种显示方式，互相能转。

- **数据**：`scratch_pad` 表尾加一列 `card TEXT NOT NULL DEFAULT ''`（升 schema 版本，安卓 `Schema.kt` 同步，进离线镜像 `MirrorFp.specs`）：
  空串 = 普通草稿纸；非空 = 手写笔记，JSON `{"display": "tap"|"hover"|"always", "region": [x, y, w, h], "card": {"dx","dy","w","h"}}`——
  `display` / `card` 同文字笔记、图片笔记的同名键（`NoteCard`）；`region` = 卡片里显示的画布区域（画布坐标），缺省 = 按内容自动框（写多少显示多少）。
  旧版 App / 不认这一列的端照普通草稿纸显示（图钉 + 打开），不丢东西。
- **显示（Mac）**：图钉 + 卡片，展开方式同文字笔记（点击 / 悬停 / 始终）、能拖位置改大小；卡片内容 = 草稿纸笔迹按 `region` 出图、按卡片宽缩放，白底照纸色。
- **写**：点卡片打开草稿纸（现有的全屏覆盖层），平板上用笔写；关掉回到卡片。在草稿纸里可以「把当前视口设为显示区域」，也可以回到「按内容自动」。
- **入口**：阅读区右键「在此新建手写笔记」；草稿纸 ⇄ 手写笔记互转（只改 `card`）；Inspector「笔记」页的草稿纸分区里一起列出、标明是哪种。
- **识别**：卡片右键 / 草稿纸里「识别为公式」（整张或框选的部分）→ 预览、可改 → 复制或插进文字笔记 → 笔迹留不留由用户选。
- **各端**：第一期 Mac + 平板模式 2（走 Mac）；安卓模式 1 / 独立模式先当普通草稿纸（能看能写，卡片后补），线格式要不要带 `card` 动手前查 `PROTOCOL.md` 里草稿纸那几条消息再定。

## 8. 识别怎么做：交给 Agent + 用户自己填的视觉接口（2026-12-24 用户定）

用户原话：「我的想法是做两套 AI，一个是直接用 agent 去识别，一个就是用户直接提供支持视觉的 API，不搞本地模型了」。

### 8.1 定了的

- **不做本机模型**：§2.2 / §2.3 的本机模型、往 `ocr-services` 里加公式接口、App 内用 MLXVLM 跑、§5.2 之后列的三项后续实验，都不做。
  §5.2 的数字也支持这个取舍：本机最好的完全一致只有四成上下，Claude 看图带题干 46 段里 44 段一致。Mathpix、MyScript 这类专用商业接口按「两套」的说法也不接（这句是我的理解，用户没单独说）。
- **两条识别的路**：
  1. **交给 Agent**：笔迹按选区出图，交给 Agent 面板里用户正在用的那个 Agent（ACP，本身能看图），让它回 LaTeX。
     好处是能带上下文（习题草稿带题干、PDF 笔记带那一页的文字），§5.1 已经看到题干对草稿识别帮助很大。
  2. **用户自己填的视觉接口**：设置里填一个支持图片输入的接口（地址、密钥、模型名），App 直接把图发过去、取回 LaTeX，不经过 Agent。
     给没开 Agent、或者想要快一点、固定一个便宜模型的情况用。
- 两条的结果都统一成 LaTeX 字符串，后面的流程一样（§3）：用 Markdown 引擎当场预览、用户可改、确认了才插入；笔迹留不留由用户当次选（§7）。

### 8.2 和现有代码的关系（按现状推的，动手时以代码为准）

- 出图：笔迹按包围盒白底黑笔渲染成 PNG（§3「截取」），两条路共用一份。
- Agent 那条：Mac 走 Agent 面板现有的 ACP 会话；安卓的 Agent 面板不走 ACP，是平板直连 OpenAI 兼容接口（`ANDROID-AGENT-PLAN.md`），
  所以安卓上「交给 Agent」和「视觉接口」可能就是同一条，动手前核对。
- 视觉接口那条：纯 HTTP，Mac 和安卓都能做；密钥照现有密钥的存法（不进工作区库、不同步）。

### 8.3 动手前还要和用户对的

1. 视觉接口认哪种格式：只认 OpenAI 兼容的对话接口（图片放在消息里），还是还要别的写法。
2. Agent 那条的结果怎么交回：让 Agent 调一个 MCP 工具把 LaTeX 交回来（能进预览框），还是只在 Agent 面板里回答、用户自己复制。
3. 两条都配了的时候默认用哪条，要不要每次让用户选。
4. 第一期先接哪个入口：§7 的 Markdown 手写块、§7.1 的 PDF 手写笔记，还是现有的框选笔迹 / 习题草稿纸直接加「识别为公式」。
   §7 的「初步落点」和 §7.1 改 `scratch_pad` 表本来就写着动手前先对一遍，一起对。

## 9. 第一期：框选笔迹 → 识别为公式（2026-12-24 用户：「开始做」）

### 9.1 §8.3 那四处怎么取的

用户没逐条答、只说开始做，下面是我先按的取法，都好改：

1. **视觉接口的格式**：只认 OpenAI 兼容的对话接口（`…/chat/completions`，图片以 `data:image/png;base64,…` 放在消息里）。
   月之暗面、通义、智谱、硅基流动这些都有这种接口，安卓的 Agent 用的也是同一种。
2. **Agent 那条结果怎么回来**：把图和一句话放进这扇窗的 Agent 输入框（`AgentPanelModel.prepare`，同「请 Agent 安排…」），用户看一眼再发；
   回答就在 Agent 面板里（公式排好版、能复制）。不另加 MCP 工具。
3. **两条都配了用哪条**：不设默认，菜单里各占一项——「识别为公式…」（视觉接口；没配过点了去设置）、「让〈Agent 名〉识别公式」。
4. **第一期的入口**：现有的框选（PDF 页上的笔迹）。不改表结构、不加新的笔记种类。
   §7 的 Markdown 手写块、§7.1 的 PDF 手写笔记（要改 `scratch_pad` 表，Mac / 安卓 / 服务器得一起发版）放第二期，动手前再对一遍。

### 9.2 做什么

- **出图**：选中的笔迹按包围盒画成一张白底黑笔的 PNG——线宽统一（不带笔的颜色和粗细）、四周留边、长边不超过 1024 像素。两条路共用。
- **视觉接口那条**：设置 › Agent ›「手写公式识别」填接口地址、模型、密钥（密钥存钥匙串）。请求一问一答、不带工具；提示词要它只回 LaTeX。
  回答里的代码围栏、`$$…$$`、`\[…\]` 去掉后就是结果。
- **结果面板**：上面是排好版的预览（Markdown 引擎画 `$$…$$`），下面是能改的原文；「复制」「插入为文字笔记」（落在选中笔迹的位置）；
  「插入后删除这些笔迹」每次让用户选，默认不删（§7：保不保留由用户定）。失败当场说原因。
- **Agent 那条**：图 + 一句「把这张手写的式子转写成 LaTeX」进输入框，隐藏说明里写清只要 LaTeX、这一页的页码。
- **这一期不做**：边写边认、整页识别、草稿纸与画板里的框选（下一步接）、安卓（模式1 跟在 Mac 之后做，接口设置沿用安卓 Agent 那一套）。

### 9.3 代码落点与测试（Mac，2026-12-24）

- `Packages/UniReaderKit/Sources/UniCore/Formula/`：`FormulaVision`（拼请求、取回答、把回答收拾成光秃秃的 LaTeX；真正发请求只有 `recognize`）、
  `FormulaInkImage`（笔迹 → PNG）。都是纯逻辑，模块测试 `FormulaVisionTests`（7 条，含用假接口真的发一次）、`FormulaInkImageTests`（3 条）。
- `Sources/App/FormulaRecognition.swift`：`FormulaRecognitionSettings`——地址与模型名存偏好设置，密钥存钥匙串；地址和模型名都填了才算配好
  （密钥可以空，本机起的服务不要密钥）；识别没做成时给用户看的那句话也在这里。
- `Sources/Window/Sheets/FormulaSheet.swift`：`FormulaSheetController`，结果面板（选中的那块笔迹、排好版的预览、能改的 LaTeX、复制、插入为文字笔记、
  「插入后删掉这些笔迹」、失败原因 + 重试）。界面测试 `FormulaSheetTests`（4 条）。
- `Sources/Reader/ReaderView+Formula.swift`：阅读区右键菜单的两项（选中集里有笔迹才出现）、走视觉接口 / 交给 Agent 两条流程、
  `insertFormulaNote`（文字笔记落在那块笔迹的右上角，正文是 `$$…$$` 一块；删笔迹是另一步撤销）。自测 `formula`。
- 设置：`Sources/Settings/MCPSettingsView.swift` 的「手写公式识别」一段（设置 › Agent）。
- 给模型的话（`FormulaVision.instruction`）是英文写的：只要 LaTeX、多行用 `aligned`、夹着的汉字放进 `\text{}`、看不清按最可能的写。
- **还没验的**：拿真的视觉模型认用户的草稿准不准（要用户填接口后试，`MANUAL-CHECKS.md` M-049）；§5.1 那 45 段样本可以拿来对着跑一遍打分。
- **接下来**：草稿纸与画板里的框选也接上；安卓模式1；带上这一页的文字当上下文（`FormulaVision` 已留了 `hint`，现在没传）。

### 9.4 拿真的模型试了 10 段（2026-12-24，用户配的 `deepseek-flash`）

用户在设置里填了 DeepSeek（`https://api.deepseek.com`、`deepseek-flash`）。取 §5.1 那批样本的前 10 段，图和请求都由 App 的同一份代码出
（`FormulaInkImage` / `FormulaVision.request`，不带题干），回答也由 `FormulaVision.latex(fromResponse:)` 收拾，再用 `score.py` 的规整对着标准答案比。

| 指标 | 结果 |
|---|---|
| 完全一致（`score.py` 的口径） | 2 / 10 |
| 字符错误率 | 13.0% |
| 每段耗时 | 平均 9.3 秒（2.8～27.3 秒） |

- 另有 2 段内容其实对、只是写法不同（分段函数写成 `\left\{\begin{aligned}…`、把手写的下划线也转成了 `\underline{}`），算上是 4 / 10；1 段只差大小写（`o` 认成 `O`）。
- 真认错的 5 段和 §5.2 记的难点是同一类：连笔的字母（`a_n` → `au`、`\ln` → `C_n`）、潦草的 `|A|`（→ `|\alpha|`）、上标 `-1`（→ `t`）、减号认成等号。
- 慢是因为这个模型先「想」再答：回答里的 `reasoning_content` 最长一万多字，输出的 token 九成以上是思考。
- 和 §5.2 比：准确率与本机最好的那两个差不多（约四成、字符错误率一成上下），比 Claude 看图带题干（44 / 46）差得远。这次**没带题干**。
- 下一步值得试的：带上题干 / 这一页的文字当上下文（`FormulaVision` 的 `hint` 已留好，§5.1 的结论是题干帮助很大）；换一个模型对比。
- **思考强度**（用户同日定：「要设置低思考才行」）：请求里带 `reasoning_effort: "low"`（`FormulaVision.reasoningEffort`）。DeepSeek 的对话接口认这个参数
  （`none` 关掉思考，`low` / `high` / `max` 是开着的三档，不带 = 开着）；`low` 也是 OpenAI 的合法取值。服务不认它（回 400、报错里点了它的名）时去掉再发一次。
  上面那 10 段是加这个参数之前跑的。
- **带低思考再跑同样 10 段**（同一天，接口照收、没有回 400）：

  | | 完全一致 | 字符错误率 | 平均每段 | 最慢 | 思考用的 token（10 段合计） |
  |---|---|---|---|---|---|
  | 不带参数（默认思考） | 2 / 10 | 13.0% | 9.3 秒 | 27.3 秒 | 9524 |
  | `reasoning_effort: low` | 3 / 10 | 18.3% | 5.7 秒 | 12.5 秒 | 9287 |

  - 快了，但**思考的总量几乎没变**（有的段少了、有的段反而多了），所以这次变快有多少是这个参数的功劳说不准——每种只跑了一遍，同一段两次之间本来就差很多。
  - 准确率没有实质变化：这次多对一段（`|A|` 认对了），也有一段更差（`A^{-1}` → `A^{T}`，`k` 还认成了 `5`）；内容对只是写法不同的仍是两段。
    字符错误率变高主要是写法上的杂音（把下划线箭头写成 `\underset{\longrightarrow}{…}`、分段函数里多了 `\quad`）。
  - 想明显变快，按 DeepSeek 文档要用 `none`（关掉思考），没试；关掉之后准不准也要另量。
  - 现场文件在 `build/spike-out/ink-math/vision-low/`。
- 现场文件在 `build/spike-out/ink-math/vision/`（图、请求、原样的回答、`cleaned.tsv`）。当时用的是一份临时的测试工具，没进仓库；要常跑的话做成 `spike/ink-math-eval/` 里的正式脚本。

## 参考

- Mathpix Strokes：https://docs.mathpix.com/reference/post-v3-strokes ，价格 https://mathpix.com/pricing/api
- MyScript iink 平台表：https://developer.myscript.com/doc/interactive-ink/4.5/overview/platforms/
- TexTeller：https://huggingface.co/OleehyO/TexTeller ，论文 https://arxiv.org/abs/2508.09220
- UniMERNet：https://arxiv.org/abs/2404.15254
- PP-FormulaNet：https://arxiv.org/abs/2503.18382 ；PaddleOCR-VL：https://arxiv.org/abs/2510.14528
- Texo：https://arxiv.org/abs/2602.17189
- Uni-MuMER：https://arxiv.org/abs/2505.23566 ，代码 https://github.com/BFlameSwift/Uni-MuMER
- Qwen3-VL 微调做手写公式：https://arxiv.org/pdf/2611.27208
- MathWriting 数据集：https://arxiv.org/abs/2404.10690
- ML Kit 数字墨水识别：https://developers.google.com/ml-kit/vision/digital-ink-recognition
- WWDC26 PencilKit 手写识别：https://developer.apple.com/videos/play/wwdc2026/203 ；Foundation Models 图片输入：https://developer.apple.com/documentation/foundationmodels/analyzing-images-with-multimodal-prompting
