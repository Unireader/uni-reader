import Foundation

/// 工作区库的结构（清理方案第 63.2 项）：建表 / 建索引一条一条列出来 + 老库补列的清单 + 一个短的 `apply`。
/// 原来是 `LibraryStore.migrate()` 里一整段 DDL 字符串加一串 `addColumnIfMissing`（385 行一个函数）；安卓 `Schema.kt`
/// 早就是这种「语句列表 + 补列列表」的形状，两边形状一致之后「逐字相同」由 `LibrarySchemaTests` 自动比对，不再只靠人看。
///
/// 🔴 **跨端契约**：`createStatements`（去掉 `macOnly` 那几条）与安卓 `local/store/Schema.kt` 的 `DDL` 逐字相同（空白不计），
/// `addedColumns` 与它的 `ADD_COLUMNS` 逐条同序。改结构两端同一次一起改、版本号同步，并同步 `REQUIREMENTS.md §8`。
/// 版本、事务、只升不降这些规矩在 `LibraryStore.migrate`。
enum LibrarySchema {
    /// 库结构的版本号（`meta.schema_version`），= 安卓 `Schema.VERSION`。
    static let version = 29

    /// 老库补的一列：`version` = 哪一版加的（只作记录，补不补只看这一列在不在）。
    struct AddedColumn: Equatable {
        let version: Int
        let table: String
        let column: String
        let decl: String
    }

    /// 只有 Mac 建、不进跨端契约的语句（按名字认）：`page_geom` 是 Mac 私有的纯缓存表；两条按类读的索引是 Mac 的查询要的，
    /// 不是数据契约（安卓不建也照样能读写同一个库）。
    static let macOnly: Set<String> = ["page_geom", "idx_note_kind", "idx_board_item_kind"]

    /// 每张表 / 每条索引一条语句（含最新的列；已存在的不动）。注释里的 vN = 那张表哪一版加的。
    static let createStatements: [String] = [
        "CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)",
        """
        CREATE TABLE IF NOT EXISTS document (
          id TEXT PRIMARY KEY, title TEXT NOT NULL, page_count INTEGER NOT NULL,
          added_at TEXT NOT NULL, last_opened_at TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0,
          read_page INTEGER NOT NULL DEFAULT 0, read_frac REAL NOT NULL DEFAULT 0,
          read_zoom REAL NOT NULL DEFAULT 1, read_hfrac REAL NOT NULL DEFAULT 0,
          group_name TEXT NOT NULL DEFAULT '', canvas_mode INTEGER NOT NULL DEFAULT 0
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS variant (
          id TEXT PRIMARY KEY,
          document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          content_hash TEXT NOT NULL UNIQUE, page_count INTEGER NOT NULL, added_at TEXT NOT NULL
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_variant_document ON variant(document_id)",
        """
        CREATE TABLE IF NOT EXISTS location (
          id TEXT PRIMARY KEY,
          variant_id TEXT NOT NULL REFERENCES variant(id) ON DELETE CASCADE,
          path TEXT NOT NULL, is_valid INTEGER NOT NULL DEFAULT 1, last_validated_at TEXT,
          in_workspace INTEGER NOT NULL DEFAULT 0, is_relative INTEGER NOT NULL DEFAULT 0
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_location_variant ON location(variant_id)",
        """
        CREATE TABLE IF NOT EXISTS note (
          id TEXT PRIMARY KEY,
          document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          kind INTEGER NOT NULL, page INTEGER NOT NULL,
          anchor_x REAL NOT NULL, anchor_y REAL NOT NULL, anchor_w REAL NOT NULL, anchor_h REAL NOT NULL,
          payload BLOB NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
          points BLOB, points_at TEXT
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_note_document_page ON note(document_id, page)",
        // 2026-09-10：按类读（`notes(documentId:kind:)` / 笔迹按页窗口 `inkRows(pages:)`）走这条。
        // 只有上面那条索引时，`document_id=? AND kind=?` 要把这篇文档**每一行**的表页都翻一遍再筛 kind——
        // 一篇 2616 笔的文档就是三百多个表页；库在外置盘、页缓存冷的时候，开文档第一条碰 note 表的查询
        // 要为此等上百毫秒（账本上先是「笔迹读库 158ms」，笔迹挪到后台后变成「注解 154ms」，同一笔账换了个名字）。
        // 索引不是数据契约（安卓 `Schema.kt` 只管建新库，老库由这里补），故不升 schema_version。
        "CREATE INDEX IF NOT EXISTS idx_note_document_kind_page ON note(document_id, kind, page)",
        // 2026-12-05：不带文档的按类读（`notes(kind:)` 回顾点标签、`imageRefCounts` / `imageRefCount` 图片引用计数）
        // 原来只能整表扫，而 note 表大半是笔迹行；存一张图片笔记、开一次回顾点对话框就把整张表翻一遍。同上，不升 schema_version。
        "CREATE INDEX IF NOT EXISTS idx_note_kind ON note(kind)",
        // v3：扫描页 OCR 结果缓存（跨平台契约）。按内容 hash（= variant 物理内容）+ 页 + 引擎 缓存，
        // 随文件移动/换机复用；payload = JSON {w,h,runs:[{text,x,y,w,h}]}（归一化 0~1，左上原点）。
        """
        CREATE TABLE IF NOT EXISTS ocr_page (
          content_hash TEXT NOT NULL, page INTEGER NOT NULL, provider TEXT NOT NULL,
          payload BLOB NOT NULL, lang TEXT, created_at TEXT NOT NULL,
          PRIMARY KEY (content_hash, page, provider)
        )
        """,
        // v7：多层笔迹的图层注册表（挂逻辑文档，全版本共用，同 note）。笔画本身仍在 note(kind=2)，
        // 靠 payload 里的 layer_id 关联到这里的一行；这张表只存图层的名字/颜色/顺序/可见性。
        """
        CREATE TABLE IF NOT EXISTS ink_layer (
          id TEXT PRIMARY KEY,
          document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          name TEXT NOT NULL, color_key TEXT NOT NULL DEFAULT '',
          sort_order INTEGER NOT NULL DEFAULT 0, visible INTEGER NOT NULL DEFAULT 1,
          created_at TEXT NOT NULL
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_ink_layer_document ON ink_layer(document_id)",
        // v8：草稿纸（盖在 PDF 之上的无限白板，不改 PDF 原文）。挂逻辑文档，全版本共用，同 note。
        // 锚点 = 创建时所在页 + 页内归一化点（页面上那枚图钉）；草稿纸上的笔迹仍在 note，但 kind=4、
        // payload 里带 pad_id 指回这里，且点集是**画布坐标（逻辑点，可负无界）**而非页内 0~1 归一化。
        // 视口（滚动/缩放）刻意不落库：三端各自独立，打开一律回画布原点。
        """
        CREATE TABLE IF NOT EXISTS scratch_pad (
          id TEXT PRIMARY KEY,
          document_id TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
          title TEXT NOT NULL DEFAULT '',
          anchor_page INTEGER NOT NULL DEFAULT 0,
          anchor_x REAL NOT NULL DEFAULT 0, anchor_y REAL NOT NULL DEFAULT 0,
          bg TEXT NOT NULL DEFAULT 'rgba(255,255,255,1.0)',
          pattern TEXT NOT NULL DEFAULT 'dots',
          show_page INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL, updated_at TEXT NOT NULL
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_scratch_pad_document ON scratch_pad(document_id)",
        // 2026-09-10：页面几何缓存（本端私有的纯 additive 缓存表，同 ocr_page 的性质：按内容 hash、
        // 不进镜像基线、不升 schema_version、别的端不必认识）。`PageLayout` 只要每页「高/宽 × 参考宽」
        // 一个数，开文档遍历 340 页 `page.bounds` 在冷的外置盘上要 ~100ms（账本 `布局计算 96(316页)`），
        // 有这张表就一行 5KB 读完开画。heights = JSON 数组（文档单位，见 PageLayout.refWidth）。
        """
        CREATE TABLE IF NOT EXISTS page_geom (
          content_hash TEXT PRIMARY KEY, page_count INTEGER NOT NULL,
          heights BLOB NOT NULL, created_at TEXT NOT NULL
        )
        """,
        // v13：图片本体注册表（`IMAGE-NOTE-PLAN.md §2`，跨端契约）。文件在 `<工作区>/Images/<sha256>.<ext>`，
        // **主键就是内容 SHA-256**（同图只存一份；两端各自导入同一张图在镜像合并时天然合一）。
        // 引用 = note 表 kind=6 的 payload `image` 键指向这里，**不存计数列**——数出来的永远对
        // （`imageRefCounts`）。orphaned_at 非 NULL = 从那一刻起没有引用（待删除），30 天后 `purgeImages` 真删。
        // 离线镜像走 OCR 那条纯 additive 通道（不进 sync_base，`MirrorApply.fillImages`）。
        """
        CREATE TABLE IF NOT EXISTS image (
          sha256 TEXT PRIMARY KEY,
          ext TEXT NOT NULL,
          width INTEGER NOT NULL, height INTEGER NOT NULL, bytes INTEGER NOT NULL,
          created_at TEXT NOT NULL,
          orphaned_at TEXT
        )
        """,
        // v14：扫描页对齐（`SCAN-ALIGN-PLAN.md §3`，跨端契约）。按内容 hash（同 ocr_page）：每页旋转 + 平移参数 +
        // 开关。payload = JSON {"v":1,"w":目标页宽,"pages":[[rot,dx,dy,sw,sh],…]}。**只有 Mac 写**（测量要跑像素统计），
        // 安卓只读。关开关不删行（enabled=0，再开不用重测）。离线镜像按 updated_at 取新（方案 §5），不进 sync_base。
        """
        CREATE TABLE IF NOT EXISTS page_align (
          content_hash TEXT PRIMARY KEY,
          enabled INTEGER NOT NULL DEFAULT 0,
          page_count INTEGER NOT NULL,
          payload BLOB NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
        """,
        // v15：工作区里的 Markdown 笔记（`MARKDOWN-NOTES-PLAN.md §2`）。**与 PDF 分表**，理由见方案 §2.1
        // （`document` 一半的列对 md 是垃圾；`variant/content_hash` 是给不可变文件设计的，md 每存一次就换 hash；
        // 混表还要在 8 处消费方各加一道 kind 过滤，漏一处就是一个 bug）。
        // 🔴 **正文不进库**：就是 `<工作区>/Notes/…` 下的 md 文件本身（那个目录用 Obsidian 打开仍是正常 vault）。
        // 这张表只存元数据；库与文件对不上时**以文件系统为真源**。
        // `id` 就是 `[[名字|<id>]]` 里的那个 id，**一旦写进文件就不许换**（换了所有指向它的链接同时断）。
        """
        CREATE TABLE IF NOT EXISTS md_doc (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          rel_path TEXT NOT NULL,
          group_name TEXT NOT NULL DEFAULT '',
          sort_order INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          last_opened_at TEXT NOT NULL
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_md_doc_path ON md_doc(rel_path)",
        // v16：画板笔记（`BOARD-NOTE-PLAN.md §2`，跨端契约）。工作区里一篇独立的无限白板，**不挂 document**。
        // 纸样两列与 scratch_pad 同语义；group_name 预留一级分组（同 document.group_name）。
        // 🔴 安卓模式1 在没有这两张表的库上会用**逐字相同**的语句补建（方案 §2.4），改这里必须同步 `Schema.kt`。
        """
        CREATE TABLE IF NOT EXISTS board_note (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL DEFAULT '',
          bg TEXT NOT NULL DEFAULT 'rgba(255,255,255,1.0)',
          pattern TEXT NOT NULL DEFAULT 'dots',
          group_name TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          viewport_x REAL NOT NULL DEFAULT 0,
          viewport_y REAL NOT NULL DEFAULT 0,
          viewport_zoom REAL NOT NULL DEFAULT 0,
          last_opened_at TEXT
        )
        """,
        // 画板上的东西，一条一行（离线镜像按行合并）：kind 1 = 笔迹（payload 同草稿纸 kind=4，不带 padId）、
        // 2 = 图片（payload {image,caption,source}）。x/y/w/h = 画布坐标包围盒（左上原点，逻辑点）。
        """
        CREATE TABLE IF NOT EXISTS board_item (
          id TEXT PRIMARY KEY,
          board_id TEXT NOT NULL REFERENCES board_note(id) ON DELETE CASCADE,
          kind INTEGER NOT NULL,
          x REAL NOT NULL, y REAL NOT NULL, w REAL NOT NULL, h REAL NOT NULL,
          payload BLOB NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          points BLOB, points_at TEXT
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_board_item_board ON board_item(board_id)",
        // v17：分页画板的页（`BOARD-NOTE-PLAN.md §9`）。一个画板有页 = 分页模式，没有页 = 无限画布。
        // 分页画板上的条目在 payload 里带 "page"（这里的 id），点与 x/y/w/h 是**页内坐标**。
        // sort_key = 小数排序键（插页取前后两页中点）；width/height 整本统一（每页存同一个值、一起改）；
        // template = 背景模板（blank / lined / grid / dots / cornell / twoColumn）。
        """
        CREATE TABLE IF NOT EXISTS board_page (
          id TEXT PRIMARY KEY,
          board_id TEXT NOT NULL REFERENCES board_note(id) ON DELETE CASCADE,
          sort_key REAL NOT NULL,
          width REAL NOT NULL, height REAL NOT NULL,
          template TEXT NOT NULL DEFAULT 'blank',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_board_page_board ON board_page(board_id, sort_key)",
        // 2026-12-05：画板条目按类读（图片引用计数；条目大半是笔迹），同 `idx_note_kind`。放在 v16 那段外面：
        // 那两张表的建表语句安卓要逐字照抄补建，索引不是契约、不必跟。
        "CREATE INDEX IF NOT EXISTS idx_board_item_kind ON board_item(kind)",
        // v20：习题（`EXERCISE-PLAN.md §2`）。一行一道题；题目内容在 payload（JSON），可筛选 / 排序的放列。
        // page 0 起（可空）；seq = 同页内的先后；kind 0 单选 / 1 多选；starred 收藏；wrong 在错题本里。
        // chapter = 所属章节在目录里的路径，JSON 字符串数组（从顶层到最深一级，`["第二章 导数","2.3 求导法则"]`），
        // 空串 = 没设章节（§2.3）。
        // v24：tags = 题目标签（真题 / 模拟 …，自由添加），JSON 字符串数组，空串 = 没有；重导题目时 Agent 给了才覆盖。
        // v27（§32）：marks = 用户在题干 / 文章 / 选项上划的高亮，JSON 数组 `[{"field","text","nth"}]`，空串 = 没有；
        // 同 note 是用户状态，重导题目不动它。
        // v22（§12）：note = 用户给这道题写的笔记（Markdown + `$…$`），空串 = 没写；同收藏 / 错题是用户状态，重导题目不动它。
        // 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        """
        CREATE TABLE IF NOT EXISTS exercise (
          id TEXT PRIMARY KEY,
          document_id TEXT REFERENCES document(id) ON DELETE CASCADE,
          page INTEGER,
          seq INTEGER NOT NULL DEFAULT 0,
          kind INTEGER NOT NULL DEFAULT 0,
          number TEXT NOT NULL DEFAULT '',
          section TEXT NOT NULL DEFAULT '',
          payload BLOB NOT NULL,
          starred INTEGER NOT NULL DEFAULT 0,
          wrong INTEGER NOT NULL DEFAULT 0,
          source TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          chapter TEXT NOT NULL DEFAULT '',
          note TEXT NOT NULL DEFAULT '',
          tags TEXT NOT NULL DEFAULT '',
          marks TEXT NOT NULL DEFAULT ''
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_exercise_doc ON exercise(document_id, page, seq)",
        // 每次作答一行。answer：选择题 = 选中的选项键按字母序拼起来（"B" / "AC"）；填空 = JSON 字符串数组（每空一格）；
        // 主观题 = 写的文字。correct 1 对 / 0 错 / NULL 还没判（没答案没法判，或等自己判 / Agent 判）。
        // source '' = 在 App 里练的；'mark' = 从用户在文档上的作答（高亮 / 手写）认出来的，每道题至多一条（§2.4）。
        // v21（§11）：ink = 手写（JSON，可空）；judged_by = 谁判的（'' 程序判或还没判 / 'self' / 'agent'，后判的为准）；
        // feedback = Agent 批改的评语（Markdown）。
        """
        CREATE TABLE IF NOT EXISTS exercise_attempt (
          id TEXT PRIMARY KEY,
          exercise_id TEXT NOT NULL REFERENCES exercise(id) ON DELETE CASCADE,
          answer TEXT NOT NULL,
          correct INTEGER,
          elapsed_ms INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          source TEXT NOT NULL DEFAULT '',
          ink BLOB,
          judged_by TEXT NOT NULL DEFAULT '',
          feedback TEXT NOT NULL DEFAULT ''
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_exercise_attempt_ex ON exercise_attempt(exercise_id, created_at)",
        // v23：Agent 上下文（`ACP-AGENT-PLAN.md §12`）。一段 Agent 对话的交接摘要（那个 Agent 自己写的 Markdown），
        // 换一个 Agent（Kimi / Claude Code / Qwen…）新开对话时带上它接着聊。工作区级，不挂文档。
        // agent = 写摘要的 Agent 的名字；session_id = 那段对话在它那边的会话 id（只对同一个 Agent 有意义，空串 = 不知道）。
        // 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        """
        CREATE TABLE IF NOT EXISTS agent_context (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL DEFAULT '',
          summary TEXT NOT NULL DEFAULT '',
          agent TEXT NOT NULL DEFAULT '',
          session_id TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
        """,
        // v25：Agent 记忆（`ACP-AGENT-PLAN.md §21`）。Agent 记下、以后每段新对话自动带上的长期备忘（一两句话，Markdown）：
        // 用户的偏好、学到哪了、某本书的约定……工作区级，不挂文档。agent = 写下它的 Agent 的名字。
        // 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        """
        CREATE TABLE IF NOT EXISTS agent_memory (
          id TEXT PRIMARY KEY,
          content TEXT NOT NULL DEFAULT '',
          agent TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
        """,
        // v25：Agent 对话记录（`ACP-AGENT-PLAN.md §22`）。一轮一行：用户那句话 + Agent 的回复（不含工具输出、思考过程），
        // 只追加不改；进全工作区搜索（开了语义搜索就算向量），Agent 用 search 查以前聊过什么。
        // conversation_id = App 这边的一段对话（几轮共用）；session_id = 那个 Agent 的会话 id（空串 = 不知道）。
        // 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        """
        CREATE TABLE IF NOT EXISTS agent_turn (
          id TEXT PRIMARY KEY,
          conversation_id TEXT NOT NULL DEFAULT '',
          agent TEXT NOT NULL DEFAULT '',
          session_id TEXT NOT NULL DEFAULT '',
          user_text TEXT NOT NULL DEFAULT '',
          reply_text TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_agent_turn_conversation ON agent_turn(conversation_id, created_at)",
        // v26：日程（`SCHEDULE-PLAN.md`）。计划 = 一组事项（多半是 Agent 一次排出来的，比如「第三章复习，两周」），
        // goal = 这份计划要达成什么；agent = 排它的 Agent 的名字（用户自己建的为空串）。
        // 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        """
        CREATE TABLE IF NOT EXISTS schedule_plan (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL DEFAULT '',
          goal TEXT NOT NULL DEFAULT '',
          agent TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
        """,
        // v26：日程事项。plan_id 空串 = 不属于哪份计划（用户随手加的）。day = 'YYYY-MM-DD'（本地日历日，不带时区），
        // 空串 = 还没排日期；start_min = 当天第几分钟开始（-1 = 不定时），duration_min = 预计多少分钟（0 = 没说）；
        // done_at = 做完的时间（ISO 8601，空串 = 没做完），result = 做完后写的一句「做得怎样」（Agent 据此调整后面的计划）；
        // seq = 同一天里的先后。detail 是 Markdown，可写 [[书名#page=12]] 这类链接（关系只从正文里认，不另存）。
        // 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        """
        CREATE TABLE IF NOT EXISTS schedule_item (
          id TEXT PRIMARY KEY,
          plan_id TEXT NOT NULL DEFAULT '',
          title TEXT NOT NULL DEFAULT '',
          detail TEXT NOT NULL DEFAULT '',
          day TEXT NOT NULL DEFAULT '',
          start_min INTEGER NOT NULL DEFAULT -1,
          duration_min INTEGER NOT NULL DEFAULT 0,
          done_at TEXT NOT NULL DEFAULT '',
          result TEXT NOT NULL DEFAULT '',
          seq INTEGER NOT NULL DEFAULT 0,
          agent TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_schedule_item_day ON schedule_item(day)",
        "CREATE INDEX IF NOT EXISTS idx_schedule_item_plan ON schedule_item(plan_id)",
        // v28（随 v28 一起发布，`WEB-DOC-PLAN.md §2`）：网页 = 静态 HTML 课件（一个文件夹：html + 图片 / css / js）。
        // 文件本体在 `<工作区>/Web/<sha256>`（按内容寻址，同 `Images/`）；这里一行一份，manifest = 清单
        // JSON 数组 `[{"p":相对路径,"h":sha256,"n":字节数}]`（按路径排序，`WebAssets.encode`）；entry = 入口页的相对路径；
        // bytes = 全部文件的字节数之和（显示用）。内容只读：改了课件就重新导入（换清单、改 updated_at）。
        // 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        """
        CREATE TABLE IF NOT EXISTS web_doc (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL DEFAULT '',
          entry TEXT NOT NULL DEFAULT 'index.html',
          manifest TEXT NOT NULL DEFAULT '[]',
          bytes INTEGER NOT NULL DEFAULT 0,
          group_name TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          last_opened_at TEXT
        )
        """,
        // 网页自己存的数据（`WEB-DOC-PLAN.md §5`）：页面里的 `window.unireader.set(key, value)` 写到这里，
        // 学到哪了、做题记录之类，随同步到别的设备。一个键一行；id = web_id + 0x1F + key（同步按单列主键认行）；
        // value = JSON 文本。删网页时连它们一起删（进回收站）。
        // 🔴 安卓 `Schema.kt` 逐字相同，改这里必须同步。
        """
        CREATE TABLE IF NOT EXISTS web_kv (
          id TEXT PRIMARY KEY,
          web_id TEXT NOT NULL,
          key TEXT NOT NULL,
          value TEXT NOT NULL DEFAULT 'null',
          updated_at TEXT NOT NULL
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_web_kv_web ON web_kv(web_id)",
    ]

    /// 已有的库缺哪列补哪列（幂等）。🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致（也是离线镜像 / 同步 `MirrorFp.specs` 的列序）。
    /// 没有列出的版本只加了表（`createStatements` 的 `IF NOT EXISTS` 已覆盖）或没改表（v28、v29 只升版本号）。
    static let addedColumns: [AddedColumn] = [
        // 已有库补列（幂等：列已存在则跳过）。v1 → v2 加入 阅读进度 + in_workspace。
        // v2 → v3 只新增 ocr_page 表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        AddedColumn(version: 2, table: "document", column: "read_page", decl: "INTEGER NOT NULL DEFAULT 0"),
        AddedColumn(version: 2, table: "document", column: "read_frac", decl: "REAL NOT NULL DEFAULT 0"),
        AddedColumn(version: 2, table: "location", column: "in_workspace", decl: "INTEGER NOT NULL DEFAULT 0"),
        // v3 → v4：记住上次缩放（相对 fit-width 的倍率，1=贴合宽度）。
        AddedColumn(version: 4, table: "document", column: "read_zoom", decl: "REAL NOT NULL DEFAULT 1"),
        // v4 → v5：记住上次横向滚动比例（offsetX / pageW，缩放态才非 0）。
        AddedColumn(version: 5, table: "document", column: "read_hfrac", decl: "REAL NOT NULL DEFAULT 0"),
        // v5 → v6：外部文件与工作区同盘（移动硬盘等）时，path 存工作区相对路径而非绝对路径。
        AddedColumn(version: 6, table: "location", column: "is_relative", decl: "INTEGER NOT NULL DEFAULT 0"),
        // v7 → v8 只新增 scratch_pad 表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        // 草稿纸笔迹复用 note 表（kind=4），故 note 也不用改结构。
        // v8 → v9：草稿纸加底纹（无/点阵/小格）。已有的纸补列即得默认 dots，与 v8 的观感一致。
        AddedColumn(version: 9, table: "scratch_pad", column: "pattern", decl: "TEXT NOT NULL DEFAULT 'dots'"),
        // v9 → v10：草稿纸可以把它锚定的那一页垫在纸下面当参照。**已有的纸补列即 0（关）**——
        // 老纸的观感一点不变；只有新建的纸默认开（见 `ScratchPad.showPage`）。
        AddedColumn(version: 10, table: "scratch_pad", column: "show_page", decl: "INTEGER NOT NULL DEFAULT 0"),
        // v10 → v11：文档一级分组（工作区内再分组，快速筛选用）。空串 = 未分组；不建分组表——
        // 分组没有独立元数据（顺序按名字排），一个字符串列最省，跨端读取也零成本兼容。
        AddedColumn(version: 11, table: "document", column: "group_name", decl: "TEXT NOT NULL DEFAULT ''"),
        // v11 → v12：画板模式（页面两侧空白也能写字）。逐文档记；已有文档补列即 0（关），观感不变。
        // 页边笔迹仍是页内笔迹（note kind=2），只是归一化 x 越出 0~1，故 note 表不用动。
        AddedColumn(version: 12, table: "document", column: "canvas_mode", decl: "INTEGER NOT NULL DEFAULT 0"),
        // v12 → v13 只新增 image 表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        // 图片笔记复用 note 表（kind=6），故 note 也不用改结构。
        // v13 → v14 只新增 page_align 表（同上，无需 ALTER）。
        // v14 → v15 只新增 md_doc 表（同上，无需 ALTER）。Markdown 笔记正文在文件里，不动其它表。
        // v15 → v16 只新增 board_note / board_item 两张表（同上，无需 ALTER）。
        // v16 → v17 只新增 board_page 表（同上，无需 ALTER）；页内坐标的 "page" 键在 payload 里，不动 board_item 结构。
        // v17 → v18：笔迹点集改存二进制（`BINARY-INK-PLAN.md`）。points = `InkPointsBlob`，points_at = 写它那一刻
        // 这一行的 updated_at（不相等 = 旧版 App 之后改过这一行，二进制已过期，读 JSON）。payload 一个键不删。
        // 🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致。
        AddedColumn(version: 18, table: "note", column: "points", decl: "BLOB"),
        AddedColumn(version: 18, table: "note", column: "points_at", decl: "TEXT"),
        AddedColumn(version: 18, table: "board_item", column: "points", decl: "BLOB"),
        AddedColumn(version: 18, table: "board_item", column: "points_at", decl: "TEXT"),
        // v18 → v19：画板笔记记住上次的视口（原点 + 缩放），打开时回到离开那一刻而不是画布原点
        // （用户 2026-09-26 提；与 `document.read_zoom` 同类，故意不进 `MirrorFingerprint`——
        // 单纯翻看不改内容，进指纹会把「只是看了看」的画板判成「改过」）。
        AddedColumn(version: 19, table: "board_note", column: "viewport_x", decl: "REAL NOT NULL DEFAULT 0"),
        AddedColumn(version: 19, table: "board_note", column: "viewport_y", decl: "REAL NOT NULL DEFAULT 0"),
        AddedColumn(version: 19, table: "board_note", column: "viewport_zoom", decl: "REAL NOT NULL DEFAULT 0"),
        // v19 → v20 新增 exercise / exercise_attempt 两张表（上面 CREATE TABLE IF NOT EXISTS 已覆盖）。
        // 下面两列是 v20 发布前补的（2026-10-11，章节 + 书上作答）：开发包里已经建过这两张表的库靠它们补上。
        // 🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致。
        AddedColumn(version: 20, table: "exercise", column: "chapter", decl: "TEXT NOT NULL DEFAULT ''"),
        AddedColumn(version: 20, table: "exercise_attempt", column: "source", decl: "TEXT NOT NULL DEFAULT ''"),
        // v20 → v21：填空 / 主观题（`EXERCISE-PLAN.md §11`）——作答带手写、谁判的、Agent 评语。
        // 🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致（也是离线镜像 `MirrorFp.specs` 的列序）。
        AddedColumn(version: 21, table: "exercise_attempt", column: "ink", decl: "BLOB"),
        AddedColumn(version: 21, table: "exercise_attempt", column: "judged_by", decl: "TEXT NOT NULL DEFAULT ''"),
        AddedColumn(version: 21, table: "exercise_attempt", column: "feedback", decl: "TEXT NOT NULL DEFAULT ''"),
        // v21 → v22：题目笔记（`EXERCISE-PLAN.md §12`）。🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致（也是 `MirrorFp.specs` 的列序）。
        AddedColumn(version: 22, table: "exercise", column: "note", decl: "TEXT NOT NULL DEFAULT ''"),
        // v22 → v23 只新增 agent_context 表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        // v23 → v24：题目标签。🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致（也是 `MirrorFp.specs` 的列序）。
        AddedColumn(version: 24, table: "exercise", column: "tags", decl: "TEXT NOT NULL DEFAULT ''"),
        // v24 → v25 只新增 agent_memory、agent_turn 两张表（上面 CREATE TABLE IF NOT EXISTS 已覆盖，无需 ALTER）。
        // v25 → v26 只新增 schedule_plan、schedule_item 两张表（同上，无需 ALTER）。
        // v26 → v27：题目上的高亮（`EXERCISE-PLAN.md §32`）。🔴 顺序与安卓 `Schema.ADD_COLUMNS` 一致（也是 `MirrorFp.specs` 的列序）。
        AddedColumn(version: 27, table: "exercise", column: "marks", decl: "TEXT NOT NULL DEFAULT ''"),
        // v27 → v28：不改表。习题可以不关联 PDF（`exercise.document_id` 为空，`EXERCISE-PLAN.md §33`），
        // 删文档 / 解除关联时题目留下——合并写入要先把题从要删的文档上摘下来（`MirrorApply.write`），
        // 老版本没有这一步、会连题带作答级联删掉。升版本号只为让新旧版本不混着同步（服务器要求两边版本号相同）。
    ]

    /// 建缺的表与索引、补缺的列（调用方包在事务里，见 `LibraryStore.migrate`）。
    static func apply(_ db: SQLiteDB) throws {
        for sql in createStatements { try db.exec(sql) }
        var columns: [String: Set<String>] = [:]
        for c in addedColumns {
            if columns[c.table] == nil { columns[c.table] = Set(try db.columns(of: c.table)) }
            guard columns[c.table]?.contains(c.column) == false else { continue }
            try db.exec("ALTER TABLE \(c.table) ADD COLUMN \(c.column) \(c.decl)")
            columns[c.table]?.insert(c.column)
        }
    }

    /// 一条语句建的是哪张表 / 哪条索引（`macOnly` 按它认；测试比对也用它）。
    static func objectName(_ sql: String) -> String? {
        let words = sql.split(whereSeparator: { $0.isWhitespace || $0 == "(" }).map(String.init)
        guard let i = words.firstIndex(where: { $0.uppercased() == "EXISTS" }), i + 1 < words.count else { return nil }
        return words[i + 1]
    }
}
