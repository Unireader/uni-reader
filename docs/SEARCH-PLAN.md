# 全工作区搜索（MCP `search`）+ 语义搜索

> 2026-11-12 用户：「把搜索这块整体都强化下。适当的话还可以做一下 vector 支持。」
> 本轮只做 Agent 用的 MCP 工具与设置页一节；App 里没有加搜索界面（⌘F 仍是单篇、⌘P 仍只搜标题）。（2026-12-01 核对：⌘P 后来加了单道题与目录项的搜索，见 `QUICK-OPEN-PLAN.md §6`；仍不搜 PDF 正文。）

## 现状摘要（2026-12-01 对照代码核对，2026-12-10 再核对一次）

**是什么**：Agent 用的全工作区搜索（MCP `search`）+ 可选的语义搜索。索引是**派生数据**，单独放 `~/Library/Application Support/UniReader/SearchIndex/<workspace_id>.sqlite`，🔴 不进 `library.sqlite`、不同步（唯一例外：本机算的块向量按正文哈希另传服务器给安卓，见 `SEMANTIC-SYNC-PLAN.md`）（§3）。

**索引内容**（`Sources/Search/SearchSources.swift`，每个来源一个键 + 指纹，指纹变了才重建）：`pdf:<文档 id>`（OCR 优先、少于 8 字的页用 PDF 自带文字；与 `read_pages` 的 auto 同一条规则 `DocReader.pick`，2026-12 统一）、`ann:<文档 id>`、`md:<note key>`、`ex:all`、`ctx:all`、`mem:all`（Agent 记忆）、`conv:<id>`（每段对话一个来源）；块 ≤ 约 500 字；画板不进索引（§2）。

**表与版本**：`source`、`chunk`、`chunk_fts`（FTS5 trigram）、`vec`、`meta`，另有知识关联用的 `edge` 表；索引库、切块与向量量化在 `Packages/UniReaderKit/Sources/UniCore/Search/`（`SearchIndex` / `SearchText` / `Embedding`），来源与后台对账在 App 的 `Sources/Search/`（`SearchSources` / `SearchService`）；`SearchIndex.schemaVersion` 现为 `"4"`（改了切块 / 归一化规则就加一，旧库整个丢掉重建）；`chunk.id` 必须 AUTOINCREMENT（向量按 id 挂）（§3；`KNOWLEDGE-LINKS-PLAN.md §4`）。

**关键词**：归一化（兼容分解、小写、去全部空白）与查询同一套；≥3 字走 FTS5，1~2 字退回 `LIKE`；所有词都要出现，没有就退回「任一词」（`relaxed`）；打分 tf-idf + 标题加权；摘要前后各 60 字、命中词用 `[ ]` 括起来（§4）。每次 `search` 先 `refresh`，最多等 `wait` 秒（默认 20），没建完先用已有结果（`index.complete=false`）（§4.1）。

**语义**（`UniCore/Search/Embedding.swift`、App 的 `Sources/Search/LocalEmbedding.swift` / `SemanticSearchSettings.swift`）：默认关；开了一律「关键词 + 语义」倒数排名融合（k=60，关键词 `relaxed` 时降权 0.5）；本机模型 = 下载的 Qwen3-Embedding-0.6B bf16（钉提交 `97b0c614`，放 `~/Library/Application Support/UniReader/Models/`，MLX，🔴 加载前必须设 `Memory.cacheLimit = 512 MB`）；另可选 OpenAI 兼容接口（密钥在钥匙串 `searchEmbeddingKey`，PDF 与笔记文字会发给该服务）。向量 Int8 量化存 `vec`；来源整批重建时正文没变的块留着原向量；系统 `NLContextualEmbedding` 已去掉（§5）。

**MCP `search`**（`Sources/MCP/MCPTools+Search.swift`）：`query` / `kinds`（七种：pdf / markdown / annotation / exercise / context / memory / conversation，取自 `SearchIndex.Kind`）/ `document_ids` / `note_source` / `note_folder` / `mode`（auto / keyword / semantic / hybrid）/ `limit` / `wait` / `workspace`；结果带 `link` 与各自身份字段（§6）。`search_text` 不变（单篇、给框）。

**设置**（设置 › Agent › 搜索）：语义开关、模型、搜索索引一行、「查看索引内容…」窗口（`Sources/Window/SearchIndexWindow.swift`）、闲置卸载等（§7）。

**各端**：Mac 全部。安卓模式1 现在有 `local/search/`（`WorkspaceSearch` / `SearchText` / `Semantic*` / `QueryEmbedder` / `EmbedNative` / `EmbedModel`）与 Agent 的 `search` 工具；安卓语义搜索只算查询向量（llama.cpp + Q8_0 GGUF，只认 `vec.model = local|Qwen3-Embedding-0.6B@97b0c614`），块向量由 Mac 算好经服务器同步（§5.5；`SEMANTIC-SYNC-PLAN.md`，线格式 `PROTOCOL.md §9.7`，🔴 改 `SearchText` 切块要两端一起改）。服务器 / 网页不做。

**测试**：`Packages/UniReaderKit/Tests/UniCoreTests/SearchTests.swift`、`spike/semantic-eval.swift`、`spike/embed-bench/`、界面测试 `TextSearchTests`（原 spike）。§8 实测清单 141~145 状态保留原样（没对着运行中的 App 跑过）。清单已登记在 `MANUAL-CHECKS.md` M-037。

**没做**：App 里的全局搜索界面（⌘P 已搜标题、目录项与单道题，见 `QUICK-OPEN-PLAN.md §6`，但不搜 PDF 正文）、`search_text` 的 OCR 路仍按行比对（§9）。


## 1. 现状与问题（做之前）

- `search_text` 只能搜**一篇** PDF：先查 OCR 缓存、再 `PDFDocument.findString`；OCR 那路按**行**比对，一句话被版面换行切开就搜不到；
  要跨全库只能一本本循环，私有 `PDFDocument` 缓存 4 份 / OCR 缓存 2 本会反复换进换出，还占住 `mcp.doc` 队列。
- Markdown 笔记只能一篇篇 `read_markdown search=`；`list_markdown_notes query=` 只比标题 / 路径。批注、习题、Agent 上下文没有文字查询。
- 没有任何全文索引（没有 FTS 表）。

## 2. 索引什么（`Sources/Search/SearchSources.swift`）

每个**来源**有一个键和一个「指纹」，指纹变了才重建这个来源的块：

| 来源键 | 内容 | 指纹 |
|---|---|---|
| `pdf:<文档 id>` | 每页文字：OCR 缓存优先（滤水印、按版面拼行，与 `read_pages` 同一套 `DocReader.ocrTexts`）；OCR 少于 8 个字的页用 PDF 自带文字（每 40 页一批取，别长时间占住读 PDF 的队列） | 当前版本 hash · OCR 引擎 · `ocrStamp` · 文件在不在 |
| `ann:<文档 id>` | 文字笔记（原文 + 正文）、高亮原文、书签名、图片笔记说明 | 条数 · 最新修改时间 |
| `md:<note key>` | Markdown 笔记，按标题 / 约 500 字切块，块带**起始行号**与所在标题 | 文件修改时间 · 大小 |
| `ex:all` | 全部习题：题干、选项、答案、解析、笔记、标签 | 条数 · 最新修改时间 |
| `ctx:all` | Agent 上下文：标题 + 摘要 | 条数 · 最新修改时间 |

- 块不超过约 500 字（`SearchText.chunks` / `markdownChunks`）：语义检索的本机模型一次只看约 256 个字。结果给人看时 PDF 同一页、笔记同一段只留分最高的一块。
- 画板（手写）不进索引：没有文字。

- 2026-11-13 加两种（`ACP-AGENT-PLAN.md §21–22`）：**Agent 记忆**（`mem:all`，整个工作区一个来源，块的种类 `memory`）与
  **Agent 对话记录**（**每段对话一个来源** `conv:<id>`，指纹 = 轮数 + 最后一轮时间，块的种类 `conversation`，`line` = 第几轮）。
  对话按段分来源是为了多一轮只重建、只重算那一段的向量。

## 3. 放哪：单独一个库，不进 `library.sqlite`

`~/Library/Application Support/UniReader/SearchIndex/<workspace_id>.sqlite`（老库没有 `workspace_id` 就按路径算一个）。

- 🔴 不进 `library.sqlite`：那个库每次备份 / 建离线镜像都整库 `VACUUM INTO`，同步按表白名单走；存储层（现在的 `UniStore` 模块）服务器也依赖。
  索引是**派生数据**，随时能重建——不该跟着备份、同步，也不该成为三端的表结构契约。删掉这个文件只是下次搜索重建。
  例外（2026-11-16）：服务器工作区里本机模型算的**块向量**按正文哈希另传服务器给安卓用（`SEMANTIC-SYNC-PLAN.md`），索引库本身仍不同步。
- 表：`source(key, stamp, title)`、`chunk(id AUTOINCREMENT, source, kind, owner, sub, page, line, title, heading, body, norm, title_norm)`、
  `chunk_fts`（FTS5 外部内容表，`tokenize='trigram'`，两个触发器同步）、`vec(chunk_id, model, v)`、`meta(schema)`。
  `chunk.id` 用 AUTOINCREMENT：向量按 id 挂，id 被复用就会挂到别的块上。
- 表结构版本 `SearchIndex.schemaVersion`（现为 4，2026-12-01 核对更正；加了知识关联用的 `edge` 表）：改了切块 / 归一化规则就加一，旧库整个丢掉重建。

## 4. 关键词查法（`SearchIndex.keyword` + `SearchText`）

- **归一化**（建索引与查询同一套）：兼容分解（全角 → 半角）、小写、**去掉全部空白**。去空白是为 OCR：一句中文常被换行 / 版面空格切开，
  去掉后整句照样搜得中；西文词连起来（`matrixrank`）不影响子串匹配。
- **词**：空白分开；`"…"` / `“…”` 括起来的算一个词；去重。
- **候选**：三个字及以上的词走 FTS5 trigram（`MATCH "词"`，`AND` 连接）；一两个字的词 trigram 用不上，退回 `LIKE`（正文或标题）。
  所有词都要真的出现（正文或标题）——在 Swift 里再核实一遍；一个结果都没有、又不止一个词 → 自动退回「任一词」，结果里 `relaxed = true`。
  候选最多 4000 块。
- **打分**（`SearchText.score`）：每个词 `(1 + ln tf) × idf` 累加（idf 按候选集算），标题里出现再加 0.8 × idf；乘「命中词占比」的平方；按块长略压。
- **摘要**（`SearchText.snippet`）：在归一化文本里找命中，再映射回原文，前后各 60 字，命中词用 `[ ]` 括起来，换行变空格。
- **筛选**：种类、文档（PDF 页与批注按 owner、习题按所属文档 `sub = doc:<id>`；限定文档时笔记 / 上下文不出现）、笔记来源（note key 前缀）、
  笔记目录（只给目录不给来源时在结果里再筛）。

### 4.1 何时更新

每次 `search` 先 `refresh`：在索引自己的线程上算全部来源的指纹，删掉没了的、重建变了的。最多等 `wait` 秒（默认 20），没建完就先用已有的结果，
结果里 `index.complete = false`、`pending = 还剩几个来源`，后台接着建。同时只有一轮在建；建的过程中又来一份清单就排在后面（只留最新一份）。

### 4.2 实测（`Packages/UniReaderKit/Tests/UniCoreTests/SearchTests.swift` 外另做的规模测试，2026-11-12，Release 编译）

30 本 × 500 页、每页约 800 字（约 1200 万字、3 万块，随机汉字）：建索引 14 秒；查「拉格朗日中值定理」1 ms、「中值」（两个字走 LIKE）41 ms、
「理论 实践」（退回任一词，候选 339）129 ms；指纹没变时再对一遍 0 ms。索引文件 242 MB（随机汉字的三字组合远多于真实文字，真实书会小不少）。
试过 FTS5 `detail='none'`：只省 15%，而且多字词（三字组合连成的短语）查不出来了，放弃。

## 5. 语义搜索（向量）

### 5.1 模型选型实测（2026-11-12，本机）

拿考研政治 / 数学 10 段、两组问题测「首位命中」：

| | 问法与原文字面重合多（10 问） | 换说法、字面不同（12 问） |
|---|---|---|
| `NLEmbedding.sentenceEmbedding(.simplifiedChinese)` | 4/10 | 2/12 |
| `NLContextualEmbedding`（中日韩模型，按字向量取平均） | 10/10 | 4/12 |
| 字的二元组词袋（不用模型，当关键词基线） | 9/10 | 2/12 |

结论：系统自带的上下文模型**能用，但只比关键词好一点**（换说法那组随机猜约 1.2/12）。所以：

- 语义搜索**默认关**，开了也一律「关键词 + 语义」两路按排名合并（倒数排名融合 k = 60），不单靠向量；
- 另给一种 **OpenAI 兼容接口**（`POST <地址>/embeddings`，默认 SiliconFlow `BAAI/bge-m3`，本机 Ollama 也行），中文效果好得多。
  🔴 代价：PDF 与笔记的文字会发给那个服务——设置页写明，用户自己选。

### 5.2 实现（`Sources/Search/Embedding.swift`、`LocalEmbedding.swift`、`SemanticSearchSettings.swift`、`SearchIndex` 的向量部分）

> 2026-11-14 起本机那种换成下载的 Qwen3-Embedding（§5.4），系统自带的 `NLContextualEmbedding` 去掉了（§5.3 实测只比随机好一倍）。

- 接口：一次 32 段；输入截到 1500 字；密钥在钥匙串（`searchEmbeddingKey`），地址 / 模型在 UserDefaults。
- 存盘：单位向量量化成 Int8（×127），一维一字节；查询时整批读进内存（按模型分），点积排序；向量一变内存那份作废。
- 何时算：关键词索引建完后在后台接着算还没有向量的块（由短到长取，同一批长度相近）；换了模型 → 别的模型算的向量先全部删掉（`vec.model <> 当前`）；
  出错（没网、密钥不对、模型没下载）就停下、记下原因，下次搜索再接着算。设置里关掉语义搜索 → 正在算的停下。
- 设置单独一个文件 `SemanticSearchSettings.swift`：`Embedding.swift` 不碰 MLX，`Packages/UniReaderKit/Tests/UniCoreTests/SearchTests.swift` 能直接编。
  （现状：`Embedding.swift` 在 `UniCore` 模块里、模块测试直接用；`SemanticSearchSettings.swift` 依赖 MLX 模型与钥匙串，留在 App 的 `Sources/Search/`，测试编不到它。）

### 5.3 真实书库复测 + 本机 MLX 嵌入模型（2026-11-14）

用户的 408 工作区（王道四本 + 习题 + 批注，6714 块），33 句「换说法、不含术语」的问题 + 6 句字面相同的对照，
前 10 块里有块含目标术语算命中。测试：`spike/semantic-eval.swift`（现有向量）、`spike/embed-bench/`（MLX，M3 Max）。

| | 换说法 前10 | 首位 | MRR@10 | 字面 前10 | 算完 6714 块 | 峰值内存 | 下载 |
|---|---|---|---|---|---|---|---|
| 系统 `NLContextualEmbedding`（现状） | 12/33 | 2 | 0.16 | 3/6 | — | — | — |
| 字二元组词袋（关键词基线） | 29/33 | 11 | — | 6/6 | — | — | — |
| 随机抽 10 块（期望） | 5.9/33 | — | — | 0.9/6 | — | — | — |
| **Qwen3-Embedding-0.6B bf16**（官方） | **30/33** | **19** | **0.70** | 6/6 | 305 秒（22 块/秒） | 2.5 GB | 1.19 GB |
| Qwen3-Embedding-0.6B 4bit DWQ | 30/33 | 17 | 0.66 | 6/6 | 360 秒（19 块/秒） | 1.7 GB | 0.34 GB |
| bge-m3 fp16（`mlx-community` 转换版） | 28/33 | 11 | 0.48 | 6/6 | 240 秒（28 块/秒） | 2.5 GB | 1.14 GB |

- 系统模型在真实书库上**只比随机好一倍、远不如关键词**，连「死锁的四个必要条件」都排不进前 10；前几名总是几条很短的批注（按字平均后短文本挤在一起）。
  另外它只看每块前 250 字。混合排序里它是噪声。
- Qwen3 bf16 最好；4bit 反而更慢（解量化开销），只省下载。bge-m3 官方仓库只有 `pytorch_model.bin`（MLX 读不了），得用第三方转换版，效果也差一截。
- 🔴 **MLX 默认把用过的显存全留着复用**：不设 `Memory.cacheLimit` 时同一个测试峰值 27.6 GB，设 512 MB 后 1.7~2.5 GB、结果不变。接进 App 必须设。
- Qwen3 查询要带任务说明（`Instruct: …\nQuery:`，模型自带的那句），正文不带；末尾必须是 `<|endoftext|>`、取最后一个 token。bge-m3 取第一个 token（不过 pooler）。
- 编译 MLX 要 Xcode 的 Metal 工具链（`xcodebuild -downloadComponent MetalToolchain`，新版 Xcode 默认不带）。
- 从用户的 Mac 连不上 huggingface.co，hf-mirror.com 能连：App 里下载模型要能换地址。

### 5.4 本机模型（`LocalEmbedding.swift`，2026-11-14）

- 模型：**Qwen3-Embedding-0.6B 官方 bf16**（Apache-2.0），钉提交 `97b0c614`；只下 7 个文件（1.2 GB），放 `~/Library/Application Support/UniReader/Models/Qwen3-Embedding-0.6B/`，不打进 App 包。
  `vec.model` = `local|Qwen3-Embedding-0.6B@97b0c614`——换版本改 `LocalEmbeddingModel`，旧向量自动作废重算。
- 下载（`LocalModelDownloader`，设置页点「下载」）：地址可选 Hugging Face / hf-mirror.com；逐个文件下到 `.part`，断了接着下（HTTP Range，服务器回 200 就从头写）；
  下完对大小，权重与分词表另验 SHA-256，对了才改名。文件齐且大小对 = 装好了；没装好时 `SemanticSearchSettings.current()` = nil，MCP 回话与设置页说明原因。
- 自己放文件（用户要求，不想重下）：设置页「模型文件夹」一行给出目录 +「在访达中显示」+「检查文件」——别处下好的 7 个文件按原样放进去
  （`1_Pooling/config.json` 带子目录），点检查对大小与 SHA-256，对了就算装好、开始算向量。下载时已在目录里且大小对的文件也会跳过。
- 下载进度每 0.2 秒最多报一次、只增不减，进度文字固定宽度（每块数据都报时进度条与文字闪烁，2026-11-14 用户报）。
- 何时接着算：语义搜索开着时，打开工作区 10 秒后自动在后台接着算（`WorkspaceRegistry.acquire`）；退出时已算好的向量都在库里，下次只算剩下的。
  设置页「搜索索引」那一行页面开着时每 2 秒刷新。
- 来源整批重建时**正文没变的块留着原来的向量**（`SearchIndex.write`：临时表 `keep_vec` 按正文对上、搬到新块）。习题整个工作区一个来源，
  改一道题就整批重建，不留的话 2500 多块全部重算（2026-11-14 实测撞到：MCP 回话里已算好的向量从 6840 掉到 4041）。改笔记同理，只重算改过的段。
- 混合排序：关键词退回「任一词」（`relaxed`）时，关键词那路在倒数排名融合里按 0.5 算（`fuse(keywordWeight:)`）——只对上一个泛泛的词时，
  满屏泛泛结果会把向量找到的对题内容挤下去（「选一个基准 分成两部分 排序」：混合只剩一条快速排序、排第 4；只按意思 5 条里 3 条是快速排序）。
- 几个搜索同时来：`refresh` 等到那一路空下来为止（别的调用者排的下一轮也等），不再互相判成「还没建完（0 of 0）」。
- 推理（`LocalEmbedding` actor）：MLX（`mlx-swift-lm` 的 `MLXEmbedders`）+ swift-transformers 分词器；用到时才加载，闲置一段时间卸掉。
  闲置卸载（2026-11-14）：设置 › Agent › 搜索里「闲置多久后卸载」（1 / 2 / 5 / 10 / 30 / 60 分钟，默认 2，`searchModelIdleMinutes`）、「模型常驻内存」（`searchModelKeepLoaded`，开着就不卸）、「模型内存」一行显示是否已加载 +「立即卸载」；正在算时不卸（`busy` 计数，actor 在 await 处可重入）；关掉语义搜索或换成接口时当场卸掉。
  🔴 加载前设 `Memory.cacheLimit = 512 MB`（§5.3：不设涨到 27 GB）。每批 16 段、按长度排好；每段最多 1024 个 token，末尾补 `<|endoftext|>`、取最后一个 token、L2 归一。
  查询前面加模型自带的任务说明（`Instruct: …\nQuery:`），正文不加。
- 设置里「模型」只剩两种：本机（下载的模型）/ OpenAI 兼容接口；老设置存的 `"system"` 当本机。

### 5.5 安卓语义搜索：只算查询向量（2026-11-16 定方向 + Mac 上实测一致性）

**分工（用户定）**：安卓**不计算、不更新**工作区的块向量，只在搜索时把查询变成向量；块向量由 Mac 算好，
**补上服务器同步**送到安卓（现在 §3 的索引不进 `library.sqlite`、不同步，这一条要为向量改；同步怎么做待写方案，见 `SERVER-MODE-PLAN.md`）。（2026-12-01 核对：方案已写成 `SEMANTIC-SYNC-PLAN.md`，线格式在 `PROTOCOL.md §9.7`，安卓模式1 的 `local/search/` 已落地。）

**设备**：小米 Pad 6（骁龙 870：1×A77 3.19G + 3×A77 2.42G + 4×A55；16 GB；Adreno 650；Android 14）。
CPU 有 int8 点积指令、没有 bf16 / i8mm → 用 GGUF 的 Q8_0 或 f16，不能直接用 bf16；
NPU（Hexagon 698）不在高通 QNN 跑 Transformer 的支持范围（V68 起），GPU（Adreno 650）llama.cpp 支持差 → **只用 CPU**。
查询只有几十个 token，真机 0.1 秒左右（下面实测）；整库在平板上算要 1.5~2.5 小时，所以不做。

**推理库**：llama.cpp + 官方 GGUF（`Qwen/Qwen3-Embedding-0.6B-GGUF`，Q8_0 639 MB / f16 1.2 GB），NDK + JNI 接入。
llama.cpp 用 `--pooling last` + `--embd-normalize 2`；它**自动在末尾补 `<|endoftext|>`**（id 151643），与 App 的写法一致；
任务说明 `Instruct: …\nQuery:` 一字不差照抄 `LocalEmbedding.queryPrefix`。
🔴 `llama-embedding` 命令行默认按换行把输入切成多条，会把任务说明切断——测试时用 `--embd-separator '<#sep#>'`，库里调用时一条查询就是一段。

**一致性实测**（`build/dev/embed-bench/qvec-compare.sh`：块向量用 App 存的 Int8 向量，只换查询向量的来源；
EmbedBench 新增 `--export-queries` / `--compare`；llama.cpp build 12359 `b1b770d90`；GGUF 两行是 Mac 上用 Metal 跑的，平板 CPU 那一行是真机算的）：

| 查询向量 | 换说法 33 问（前10命中 / 首位 / MRR） | 字面 6 问 | 与 MLX 查询向量的余弦（平均 / 最低） | 前 10 与 MLX 的重合（三个工作区） |
|---|---|---|---|---|
| MLX bf16（App 现状） | 30 / 20 / 0.71 | 6/6 | — | — |
| GGUF f16 | 30 / 20 / 0.71 | 6/6 | 0.99987 / 0.99984 | 9.6~9.7 / 10 |
| GGUF Q8_0 | 30 / 20 / 0.72 | 6/6 | 0.99956 / 0.99942 | 9.6~9.7 / 10 |
| GGUF Q8_0，**平板 CPU 算** | 30 / 19 / 0.70 | 6/6 | 0.99922 / 0.99901 | 9.5~9.6 / 10 |

（命中数只看 7194 块的那个工作区，评测题是操作系统 / 网络 / 数据结构 / 组成原理；另外两个工作区科目不同，只看余弦和重合。）
结论：**Q8_0 与 bf16 查询向量搜出来的效果一样**，前 10 里平均只有半条不同（都在排名接近、分数几乎相等的尾部）。安卓用 Q8_0（小一半）。
- 模型标识：安卓只认 `vec.model = local|Qwen3-Embedding-0.6B@97b0c614` 的向量；Mac 换了模型（标识变了）而安卓的模型没跟上 → 不做语义、退回关键词并说明原因。
**真机速度（2026-11-16，Pad 6，接着电源，Q8_0）**：llama.cpp 同一提交用 NDK 30 交叉编译（`-march=armv8.2-a+dotprod+fp16`，静态、无 OpenMP），
程序与源码在 `build/dev/llama-android/`，平板测试目录 `/data/local/tmp/embed/`，脚本 `build/dev/embed-bench/qvec/pad-latency.sh`。

| 项 | 实测 |
|---|---|
| 纯计算（`llama-bench -embd 1`，32~128 token） | 1 线程 ~108、2 线程 ~160、**4 线程 300~320**、8 线程 ~240 token/秒（小核拖后腿）→ 用 4 线程 |
| 一条查询（任务说明 17 token + 问题，共 24~37 token） | **85~128 ms**（39 条全在这个范围） |
| 加载模型 | 文件已在系统缓存 0.71 秒；清掉缓存后冷启动 1.1 秒 |
| 进程内存峰值 | 1.3 GB（内存映射的权重 604 MB + 按 CPU 重排的一份 446 MB + 输出缓冲 149 MB：命令行默认最多 256 段，App 里只要 1 段，会小很多） |
| 关掉重排（`--no-repack`） | 内存峰值 858 MB、加载 0.3 秒，但查询变 143~221 ms |

结论：**平板上算查询向量完全够用**——搜索时第一次加载约 1 秒，之后每次 0.1 秒左右；模型用到时才加载、闲置卸载（照 Mac）。默认开着重排（快 70%），16 GB 的平板不缺这 0.4 GB。
- 待做：向量同步方案；安卓端接入（JNI 封装、模型下载 / 放文件、`vec.model` 校验、关键词 + 语义合并照 Mac）。

## 6. MCP 工具 `search`（`Sources/MCP/MCPTools+Search.swift`，`.read`）

- 入参：`query`（必填）、`kinds`（pdf / markdown / annotation / exercise / context；现状：另有 2026-11-13 加的 memory / conversation，共七种，取自 `SearchIndex.Kind`）、`document_ids`、`note_source`、`note_folder`、
  `mode`（auto / keyword / semantic / hybrid；auto = 语义开着且有向量就 hybrid，否则 keyword）、`limit`（默认 20，最多 100）、`wait`（秒，默认 20）、`workspace`。
- 每条结果：`kind`、`title`、`snippet`、`score`、`link`，以及各自的身份字段：PDF `document_id` + `page`；笔记 `note_ref` + `line` + `heading`；
  批注 `annotation_id` + `annotation_kind` + `document_id` + `page`；习题 `exercise_id`（+ 所属文档 / 页 / 章节）；上下文 `context_id` + `agent`；
  （现状：另有）记忆 `memory_id`；对话 `conversation_id` + `turn`（第几轮，接 `read_conversation` 的 `offset`）。
- 还给 `terms`、`mode`、`relaxed`、`index{complete, pending, chunks, semantic{enabled, embedded, error}}`。
- 后续动作写在工具说明里：PDF 页 → `read_pages` / `search_text`（要高亮框）；笔记 → `read_markdown offset=line`；批注 → `list_annotations`；习题 → `list_exercises`。
- `search_text` 不变（单篇、给框）。MCP `instructions` 与 Agent 面板上下文都加了「找东西先用 search」。

## 7. 设置（设置 › Agent › 搜索）

「同时按意思搜索」开关；模型（本机：下载地址、下载 / 进度 / 删除；OpenAI 兼容接口：地址、模型名称、API 密钥）；搜索索引一行（key 窗口工作区的块数、已算向量数、正在建、上次出错）+「重建索引」。
「查看索引内容…」→ 单独一扇 AppKit 窗口（`Sources/Window/SearchIndexWindow.swift`）：种类 → 来源 → 每一块（页码 / 行号 + 开头的字 + 有没有向量），
来源展开时才读块；顶上一行是来源数 / 块数 / 已算向量 / 向量模型，右上「刷新」（不自动刷新：会把展开的层收起来）。数据走 `SearchIndex.sourceSummaries` / `chunkSummaries`。
改开关 / 换模型会让开着的工作区在后台把索引与向量建起来（`SearchService.warmUpOpenWorkspaces`；打开索引、后台对账、设置页的重建与状态都在 `Sources/Search/SearchService.swift`）。中英文案都在 `Localizable.strings`。

## 8. 验证

- `Packages/UniReaderKit/Tests/UniCoreTests/SearchTests.swift` 47 项（归一化 / 切段 / 摘要 / 打分；索引建、查、增量、删来源；短词 LIKE、多词、退回任一词、按种类 / 文档 / 来源筛；
  假模型的向量、语义检索、合并排序（含关键词退回时降权）、重建来源留向量、几个刷新同时来、量化点积）。命令在文件头。
- Mac Debug 编译通过。🔴 没对着运行中的 App 跑过（真实书库的建索引时间、OCR 解码开销、索引大小待用户实测）。清单已登记在 `MANUAL-CHECKS.md` M-037。
- 实测清单（用户）：
  141. 让 Agent「在整个工作区里找讲『矛盾的普遍性』的地方」→ 一次调用就列出书里的页、笔记、批注、习题；点链接能跳过去；扫描书里跨行的句子也能找到。
  142. 第一次搜一个大书库 → 回话里说索引还没建完；过一会儿再搜 → 结果完整；设置 › Agent › 搜索那一行的块数在涨。
  143. 改一篇笔记、加一条批注后马上再搜 → 新内容能搜到。
  144. 打开「同时按意思搜索」、模型选本机 → 那一行显示「未下载（1.2 GB）」；选 hf-mirror.com 点下载 → 进度在走，中途取消再点下载能接着下；
       下完「已下载」，设置里「已算好向量」的数在涨（408 那个工作区约 5 分钟算完），这期间翻书、写笔迹不卡；换个说法搜 → 结果里混进意思相近的段落。
       点删除 → 模型目录没了，搜索退回关键词并说明原因。
  145. 换成 OpenAI 兼容接口、填 SiliconFlow 的密钥 → 向量重算；密钥填错 → 设置那一行显示上次出错的原因，搜索照样能出关键词结果。

## 9. 没做 / 以后

- App 里的全局搜索界面（⌘⇧F 之类）：索引已经有了，界面没做，用户要再排。
- `search_text` 的 OCR 那路仍按行比对：跨行的短语在单篇里给不出框（全库 `search` 能找到那一页，Agent 再用短一点的词取框）。
- ~~安卓 / 服务器 / 网页都不做（索引不是契约，各端要的话各建各的）。~~（2026-12-01 核对更正：安卓模式1 已有自己的 `local/search/` 与语义搜索，见 §5.5 与 `SEMANTIC-SYNC-PLAN.md`；服务器、网页仍不做。）
