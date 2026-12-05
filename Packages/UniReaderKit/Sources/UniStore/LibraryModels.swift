import Foundation
#if canImport(CoreGraphics)
import CoreGraphics    // Linux 上 CGRect 等由 Foundation 提供（服务器经符号链接编这个文件）
#endif

/// 工作区数据模型（纯值类型，映射 `library.sqlite` 的表；跨平台可读）。
/// 与旧 SwiftData `@Model` 无关——工作区改用自有 schema 的 SQLite 单库。

/// 逻辑文档「一本书」。可含多个内容版本（variant），笔记全版本共用。
public struct LibDocument: Identifiable, Equatable {
    public var id: String              // UUID
    public var title: String
    public var pageCount: Int
    public var addedAt: Date
    public var lastOpenedAt: Date
    public var sortOrder: Int
    public var readPage: Int = 0       // 阅读进度：视口顶部所在页
    public var readFrac: Double = 0    // 阅读进度：页内归一化比例（0 顶 1 底）
    public var readZoom: Double = 1    // 上次缩放倍率（相对 fit-width，1=贴合宽度）
    public var readHFrac: Double = 0   // 上次横向滚动比例（offsetX / pageW，缩放态才非 0）
    public var group: String = ""      // 一级分组名（v11；空串 = 未分组）
    public var canvasMode: Bool = false // 画板模式（v12）：页面两侧空白也可书写
}

/// 一个内容版本＝一个 content hash（加 TOC 等致 hash 变即新增一个 variant）。
public struct LibVariant: Identifiable, Equatable {
    public var id: String              // UUID
    public var documentId: String
    public var contentHash: String     // SHA-256
    public var pageCount: Int
    public var addedAt: Date
}

/// 一个物理路径（移动/复制产生多条）。非沙盒 + 跨平台 → 不存 macOS security-scoped bookmark。
/// `inWorkspace=true` 时 `path` 为**工作区相对路径**（如 `PDFs/xxx.pdf`），随文件夹移动仍有效。
/// `isRelative=true` 时 `path` 也是**相对工作区文件夹**的路径（可含 `..`）——外部文件但与工作区
/// 同属一块可移动卷（移动硬盘等）时使用，换机器/换挂载点仍可解析；否则为绝对路径。
public struct LibLocation: Identifiable, Equatable {
    public var id: String              // UUID
    public var variantId: String
    public var path: String
    public var isValid: Bool
    public var lastValidatedAt: Date?
    public var inWorkspace: Bool = false
    public var isRelative: Bool = false
}

/// 笔记（挂逻辑文档，全版本共用）。payload 为 JSON（跨平台可读）。
public struct LibNote: Identifiable, Equatable {
    public var id: String              // UUID
    public var documentId: String
    public var kind: Int               // 0 text / 1 chat / 2 ink
    public var page: Int
    public var anchor: CGRect          // PDF 页面坐标
    public var payload: Data           // JSON
    public var createdAt: Date
    public var updatedAt: Date
    /// 笔迹点集的二进制形态（v18 `points` 列，`InkPointsBlob`；非笔迹行 / 还没迁移 = nil）。
    /// 写库时 `points_at` 自动取这一行的 `updated_at`（`BINARY-INK-PLAN.md §2`）。
    public var points: Data? = nil
    /// 读出来时二进制是否最新（`points_at == updated_at`，库里直接比原始字符串）。写库时不看。
    public var pointsValid: Bool = false

    public init(
        id: String,
        documentId: String,
        kind: Int,
        page: Int,
        anchor: CGRect,
        payload: Data,
        createdAt: Date,
        updatedAt: Date,
        points: Data? = nil,
        pointsValid: Bool = false
    ) {
        self.id = id
        self.documentId = documentId
        self.kind = kind
        self.page = page
        self.anchor = anchor
        self.payload = payload
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.points = points
        self.pointsValid = pointsValid
    }
}

/// 笔迹行的窄读法（`note` 表 kind=2 / 4）：只取 `InkStroke(row:)` 真正要用的四列，
/// 不读 anchor 与两个时间戳（`LibraryStore.inkRows`）。开文档读几千行时，整行 `LibNote`
/// 那条路每行多七列的装箱 + 两次时间戳解析，全是白做的。
public struct LibInkRow {
    public var id: String              // UUID
    public var kind: Int               // 2 页内 / 4 草稿纸
    public var page: Int
    public var payload: Data           // JSON
    public var points: Data? = nil     // v18 二进制点集（同 `LibNote.points`）
    public var pointsValid: Bool = false
}

/// 某页页内笔迹的汇总（`LibraryStore.inkPageSummaries`，一条 GROUP BY 出全篇）：
/// 笔迹按页窗口装载后（`INK-PAGING-PLAN.md §4.6`），检查器的「按页列表」不再能从内存数出来，
/// 改看这个——库里怎么算都不读 payload 里的点。
public struct LibInkPageSummary {
    public var page: Int
    public var count: Int
    /// 该页笔迹包围盒的最小归一化 y（跳转落点用；`note.anchor_y` 列）。
    public var minY: Double
    /// 该页出现过的笔色（去重），JSON 数组文本 `[{"r":..,"g":..,"b":..,"a":..}, …]`——
    /// 由 `json_group_array(DISTINCT json_extract(payload,'$.color'))` 直接给出，App 层解成 `InkColor`。
    public var colorsJSON: String
}

/// 一个笔迹图层（`ink_layer` 表，v7）。挂逻辑文档；`colorKey` 复用 `NoteType.palette`。
public struct LibInkLayer: Identifiable, Equatable {
    public var id: String              // UUID
    public var documentId: String
    public var name: String
    public var colorKey: String
    public var sortOrder: Int
    public var visible: Bool
    public var createdAt: Date

    public init(id: String, documentId: String, name: String, colorKey: String, sortOrder: Int, visible: Bool, createdAt: Date) {
        self.id = id
        self.documentId = documentId
        self.name = name
        self.colorKey = colorKey
        self.sortOrder = sortOrder
        self.visible = visible
        self.createdAt = createdAt
    }
}

/// 一张草稿纸（`scratch_pad` 表，v8）。挂逻辑文档，全版本共用（同 note/ink_layer）。
/// 锚点＝创建时所在页 + 页内归一化点（图钉位置）；`bg` 为 CSS `rgba(...)` 串（跨平台易读）。
/// 草稿纸上的笔迹在 `note` 表 kind=4，payload 里带 `padId` 指回这里，坐标是**画布坐标**
/// （逻辑点，可负无界，见 `ScratchPad` 的坐标系契约）。
public struct LibScratchPad: Identifiable, Equatable {
    public var id: String              // UUID
    public var documentId: String
    public var title: String
    public var anchorPage: Int
    public var anchorX: Double
    public var anchorY: Double
    public var bg: String
    /// 底纹 `ScratchPattern.rawValue`（"plain"/"dots"/"grid"，v9）。老行为空 → 解码兜底 dots。
    public var pattern: String
    /// 页面底图（v10）：要不要把这张纸锚定的那一页垫在纸下面（几何契约见 `ScratchPad.pageRefWidth`）。
    /// v9 迁移过来的老纸补列即 0（关），新建的纸默认开——见 `ScratchPad.showPage`。
    public var showPage: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        documentId: String,
        title: String,
        anchorPage: Int,
        anchorX: Double,
        anchorY: Double,
        bg: String,
        pattern: String,
        showPage: Bool,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.documentId = documentId
        self.title = title
        self.anchorPage = anchorPage
        self.anchorX = anchorX
        self.anchorY = anchorY
        self.bg = bg
        self.pattern = pattern
        self.showPage = showPage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 一篇画板笔记（`board_note` 表，v16，`BOARD-NOTE-PLAN.md §2`）。独立于 PDF，挂在工作区。
/// 纸样 `bg` / `pattern` 与 `LibScratchPad` 同语义。`lastOpenedAt` 只给侧栏排序（打开不改 `updatedAt`）。
/// 一份网页（静态 HTML 课件，`web_doc` 表，`WEB-DOC-PLAN.md §2`）。文件在 `Web/`，`manifest` 是清单 JSON（`WebAssets`）。
public struct LibWebDoc: Identifiable, Equatable {
    public var id: String              // UUID
    public var title: String
    public var entry: String           // 入口页相对路径
    public var manifest: String        // JSON 清单
    public var bytes: Int64
    public var groupName: String = ""
    public var createdAt: Date
    public var updatedAt: Date
    public var lastOpenedAt: Date?

    public var entries: [WebAssets.Entry] { WebAssets.decode(manifest) }

    /// 侧栏 / 标签的选中键前缀（同 `BoardNote.rowPrefix`）。
    public static let rowPrefix = "web:"

    public init(
        id: String,
        title: String,
        entry: String,
        manifest: String,
        bytes: Int64,
        groupName: String = "",
        createdAt: Date,
        updatedAt: Date,
        lastOpenedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.entry = entry
        self.manifest = manifest
        self.bytes = bytes
        self.groupName = groupName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastOpenedAt = lastOpenedAt
    }
}

public struct LibBoard: Identifiable, Equatable {
    public var id: String              // UUID
    public var title: String
    public var bg: String
    public var pattern: String
    public var groupName: String
    public var createdAt: Date
    public var updatedAt: Date
    /// 上次离开时的视口（v19）：原点 x/y（画布坐标）+ 缩放。`viewportZoom <= 0` = 从没存过
    /// （新建的画板/老库补列），打开时按原来的规矩摆（无限画布回原点、分页停第一页顶）。
    public var viewportX: Double = 0
    public var viewportY: Double = 0
    public var viewportZoom: Double = 0
    public var lastOpenedAt: Date?

    public init(
        id: String,
        title: String,
        bg: String,
        pattern: String,
        groupName: String,
        createdAt: Date,
        updatedAt: Date,
        viewportX: Double = 0,
        viewportY: Double = 0,
        viewportZoom: Double = 0,
        lastOpenedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.bg = bg
        self.pattern = pattern
        self.groupName = groupName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.viewportX = viewportX
        self.viewportY = viewportY
        self.viewportZoom = viewportZoom
        self.lastOpenedAt = lastOpenedAt
    }
}

/// 画板笔记上的一条东西（`board_item` 表，v16）：kind 1 = 笔迹、2 = 图片。
/// `rect` = 画布坐标包围盒（逻辑点，左上原点）；`payload` = JSON（笔迹同草稿纸 kind=4 的 payload，图片见方案 §2.3）。
public struct LibBoardItem: Identifiable, Equatable {
    public var id: String              // UUID
    public var boardId: String
    public var kind: Int
    public var rect: CGRect
    public var payload: Data
    public var createdAt: Date
    public var updatedAt: Date
    public var points: Data? = nil     // v18 二进制点集（笔迹条目才有，同 `LibNote.points`）
    public var pointsValid: Bool = false

    public init(
        id: String,
        boardId: String,
        kind: Int,
        rect: CGRect,
        payload: Data,
        createdAt: Date,
        updatedAt: Date,
        points: Data? = nil,
        pointsValid: Bool = false
    ) {
        self.id = id
        self.boardId = boardId
        self.kind = kind
        self.rect = rect
        self.payload = payload
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.points = points
        self.pointsValid = pointsValid
    }
}

/// 分页画板的一页（`board_page` 表，v17，`BOARD-NOTE-PLAN.md §9`）。尺寸整本统一（每页存同一个值）。
public struct LibBoardPage: Identifiable, Equatable {
    public var id: String              // UUID
    public var boardId: String
    public var sortKey: Double
    public var width: Double
    public var height: Double
    public var template: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        boardId: String,
        sortKey: Double,
        width: Double,
        height: Double,
        template: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.boardId = boardId
        self.sortKey = sortKey
        self.width = width
        self.height = height
        self.template = template
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 一道习题（`exercise` 表，v20，`EXERCISE-PLAN.md §2`）。题目内容在 `payload`（JSON，解码走 App 层的
/// `ExercisePayload`）；`starred` / `wrong` 是用户状态，重导题目不动它们。
public struct LibExercise: Identifiable, Equatable {
    public var id: String              // UUID
    public var documentId: String?
    public var page: Int?              // 0 起
    public var seq: Int
    public var kind: Int               // 0 单选 / 1 多选
    public var number: String
    public var section: String
    public var payload: Data
    public var starred: Bool
    public var wrong: Bool
    public var source: String
    public var createdAt: Date
    public var updatedAt: Date
    /// 所属章节在目录里的路径（顶层 → 最深一级）；空 = 没设。库里存 JSON 字符串数组（`EXERCISE-PLAN.md §2.3`）。
    public var chapter: [String] = []
    /// v22：用户给这道题写的笔记（Markdown + `$…$`）；空 = 没写（`EXERCISE-PLAN.md §12`）。
    public var note: String = ""
    /// v24：题目标签（自由添加，如「真题」）；空 = 没有。库里存 JSON 字符串数组，同 `chapter`。
    public var tags: [String] = []
    /// v27：用户在题干 / 文章 / 选项上划的高亮（JSON 数组，原样存取；解析在 `ExerciseMark`）；空串 = 没有。
    public var marks: String = ""

    public init(
        id: String,
        documentId: String? = nil,
        page: Int? = nil,
        seq: Int,
        kind: Int,
        number: String,
        section: String,
        payload: Data,
        starred: Bool,
        wrong: Bool,
        source: String,
        createdAt: Date,
        updatedAt: Date,
        chapter: [String] = [],
        note: String = "",
        tags: [String] = [],
        marks: String = ""
    ) {
        self.id = id
        self.documentId = documentId
        self.page = page
        self.seq = seq
        self.kind = kind
        self.number = number
        self.section = section
        self.payload = payload
        self.starred = starred
        self.wrong = wrong
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.chapter = chapter
        self.note = note
        self.tags = tags
        self.marks = marks
    }
}

/// 一次作答（`exercise_attempt` 表，v20）。`answer`：选择题 = 选中的选项键按字母序拼起来；填空 = JSON 字符串数组（每空一格）；
/// 主观题 = 写的文字（`ExerciseResponse.answerString`）。`correct` nil = 还没判（没答案没法判 / 等自己判或 Agent 判）。
public struct LibExerciseAttempt: Identifiable, Equatable {
    public var id: String              // UUID
    public var exerciseId: String
    public var answer: String
    public var correct: Bool?
    public var elapsedMs: Int
    public var createdAt: Date
    /// '' = 在 App 里练的；`markSource` = 从用户在文档上的作答认出来的（每道题至多一条）。
    public var source: String = ""
    /// v21：手写（`ExerciseInk` 的 JSON），nil = 没写。
    public var ink: Data? = nil
    /// v21：谁判的（`ExerciseJudge`：'' 程序判或还没判 / `self` / `agent`）。
    public var judgedBy: String = ""
    /// v21：Agent 批改时写的评语（Markdown），空 = 没有。
    public var feedback: String = ""

    public static let markSource = "mark"

    public init(
        id: String,
        exerciseId: String,
        answer: String,
        correct: Bool? = nil,
        elapsedMs: Int,
        createdAt: Date,
        source: String = "",
        ink: Data? = nil,
        judgedBy: String = "",
        feedback: String = ""
    ) {
        self.id = id
        self.exerciseId = exerciseId
        self.answer = answer
        self.correct = correct
        self.elapsedMs = elapsedMs
        self.createdAt = createdAt
        self.source = source
        self.ink = ink
        self.judgedBy = judgedBy
        self.feedback = feedback
    }
}

/// 一道题的作答统计（列表 / 练习界面显示用，一条 GROUP BY 算出来）。
public struct ExerciseAttemptStats: Equatable {
    public var attempts = 0
    public var correct = 0
    public var wrong = 0
    /// 最近一次的结果（nil = 没做过或最近一次没法判）。
    public var lastCorrect: Bool?
    /// 书上的作答（从高亮 / 手写认出来的那一条，`source = mark`）：选了什么、对不对（nil = 没法判）。
    public var markedAnswer: String?
    public var markedCorrect: Bool?
    /// 在 App 里练的最近一次（不含书上的作答）：选了什么、什么时候。练习页翻到做过的题时显示它（「上次作答」）。
    /// 不拿书上那条算「最近」：它的时间是导入那一刻，重导一次就会盖过真正后做的练习。
    public var lastAnswer: String?
    public var lastAt: Date?
    /// v21（填空 / 主观题要用）：上面那次的 id、库里记的对错、谁判的。选择题的对错仍按现在的答案现判，用不着这几个。
    public var lastId: String?
    public var lastPracticedCorrect: Bool?
    public var lastJudgedBy: String = ""
    /// v21：书上那条的 id、谁判的。
    public var markedId: String?
    public var markedJudgedBy: String = ""
    /// v21：还没判的作答有几次（填空 / 主观题等自己判或 Agent 判的）。
    public var ungraded = 0

    public init(
        attempts: Int = 0,
        correct: Int = 0,
        wrong: Int = 0,
        lastCorrect: Bool? = nil,
        markedAnswer: String? = nil,
        markedCorrect: Bool? = nil,
        lastAnswer: String? = nil,
        lastAt: Date? = nil,
        lastId: String? = nil,
        lastPracticedCorrect: Bool? = nil,
        lastJudgedBy: String = "",
        markedId: String? = nil,
        markedJudgedBy: String = "",
        ungraded: Int = 0
    ) {
        self.attempts = attempts
        self.correct = correct
        self.wrong = wrong
        self.lastCorrect = lastCorrect
        self.markedAnswer = markedAnswer
        self.markedCorrect = markedCorrect
        self.lastAnswer = lastAnswer
        self.lastAt = lastAt
        self.lastId = lastId
        self.lastPracticedCorrect = lastPracticedCorrect
        self.lastJudgedBy = lastJudgedBy
        self.markedId = markedId
        self.markedJudgedBy = markedJudgedBy
        self.ungraded = ungraded
    }
}

/// 一张图片本体（`image` 表，v13）。**主键就是内容 SHA-256**：同一张图导两次只有一行一文件；
/// 两端各自导入同一张图在离线镜像合并时也天然合一。文件在 `<工作区>/Images/<sha256>.<ext>`。
/// 引用 = `note` 表 kind=6 的 payload 里 `image` 键指向这里，**不存计数列**（数出来的永远对，
/// 见 `IMAGE-NOTE-PLAN.md §2.2`）。`orphanedAt` 非 nil = 从那一刻起没有任何引用（待删除，30 天后清）。
public struct LibImage: Identifiable, Equatable {
    public var id: String { sha256 }
    public var sha256: String
    public var ext: String             // png / jpg / gif / webp
    public var width: Int
    public var height: Int
    public var bytes: Int
    public var createdAt: Date
    public var orphanedAt: Date?

    public init(sha256: String, ext: String, width: Int, height: Int, bytes: Int, createdAt: Date, orphanedAt: Date? = nil) {
        self.sha256 = sha256
        self.ext = ext
        self.width = width
        self.height = height
        self.bytes = bytes
        self.createdAt = createdAt
        self.orphanedAt = orphanedAt
    }
}

/// 一页的 OCR 缓存（`ocr_page` 表，v3）。按内容 hash（= variant 物理内容）+ 页 + 引擎缓存，
/// 随文件移动/换机复用。`payload` = JSON `OCRPagePayload`（归一化 0~1 文本框，见 `OCR.swift`）。
public struct OCRPage: Equatable {
    public var contentHash: String     // SHA-256（对应 variant.content_hash）
    public var page: Int
    public var provider: String        // OCR 引擎标识（"vision" / "paddle-http" / …）
    public var payload: Data           // JSON
    public var lang: String?
    public var createdAt: Date

    public init(contentHash: String, page: Int, provider: String, payload: Data, lang: String? = nil, createdAt: Date) {
        self.contentHash = contentHash
        self.page = page
        self.provider = provider
        self.payload = payload
        self.lang = lang
        self.createdAt = createdAt
    }
}

/// 一份文件的扫描页对齐参数（`page_align` 表，v14，`SCAN-ALIGN-PLAN.md §3`）。
public struct PageAlignRow: Equatable {
    public var contentHash: String
    public var enabled: Bool
    public var pageCount: Int
    public var payload: Data           // JSON，解码走 `ScanAlignTable.decode`
    public var createdAt: Date         // 测量时刻
    public var updatedAt: Date         // 最近一次开 / 关（离线镜像按它取新）
    // 解码成 `ScanAlignTable` 在 `WorkspaceManager.scanAlign(contentHash:pageCount:)`：本文件被一堆只编 Store 层的
    // spike 直接编译，别让它依赖 App 层的类型。

    public init(contentHash: String, enabled: Bool, pageCount: Int, payload: Data, createdAt: Date, updatedAt: Date) {
        self.contentHash = contentHash
        self.enabled = enabled
        self.pageCount = pageCount
        self.payload = payload
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// ISO-8601（带小数秒）读写，供 SQLite TEXT 时间列使用；跨平台标准。
public enum ISO {
    private static let fmt: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    public static func string(_ d: Date) -> String { fmt.string(from: d) }

    /// 🔴 **规范形态走手写解析，别走 formatter**：`ISO8601DateFormatter.date(from:)` 一次约 30µs，
    /// 而 `note` 表每行有**两个**时间戳。2026-09-02 实测（一篇 3506 行的文档）：`notes(documentId:)`
    /// 单次 270ms 里，光这 7012 次解析就占 **209ms（77%）**——而笔迹那 99% 的行
    /// （`InkStroke(note:)` 只取 id/page/payload）根本不读这两个字段。
    /// 手写解析约 0.2µs，快两个数量级；不认识的形态照旧回落到 formatter，语义不变。
    public static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        return fast(s) ?? fmt.date(from: s)
    }

    /// 只认 `string(_:)` 产出的那一种：`YYYY-MM-DDTHH:MM:SS.sssZ`（24 字符，UTC）。
    /// 任何一位对不上就返回 nil，交给 formatter 去认（别的端写进来的、老数据的其它写法）。
    private static func fast(_ s: String) -> Date? {
        if let r = s.utf8.withContiguousStorageIfAvailable({ parseCanonical($0) }) { return r }
        return Array(s.utf8).withUnsafeBufferPointer { parseCanonical($0) }
    }

    private static func parseCanonical(_ b: UnsafeBufferPointer<UInt8>) -> Date? {
        guard b.count == 24,
              b[4] == 0x2D, b[7] == 0x2D, b[10] == 0x54,      // '-' '-' 'T'
              b[13] == 0x3A, b[16] == 0x3A, b[19] == 0x2E,    // ':' ':' '.'
              b[23] == 0x5A                                    // 'Z'
        else { return nil }
        func num(_ i: Int, _ n: Int) -> Int? {
            var v = 0
            for k in i..<(i + n) {
                let c = Int(b[k]) &- 48
                guard c >= 0, c <= 9 else { return nil }
                v = v * 10 + c
            }
            return v
        }
        guard let y = num(0, 4), let mo = num(5, 2), let d = num(8, 2),
              let h = num(11, 2), let mi = num(14, 2), let se = num(17, 2), let msec = num(20, 3),
              mo >= 1, mo <= 12, d >= 1, d <= 31, h <= 23, mi <= 59, se <= 59
        else { return nil }   // 秒上界取 59 而不是 60：闰秒 `…:60Z` 被 formatter 判为非法，两边要一致
        // days-from-civil（Howard Hinnant 的公历算法）：直接算 1970-01-01 起的天数，
        // 不碰 `Calendar`/`DateComponents`（那两位比 formatter 还慢）。
        let yy = y - (mo <= 2 ? 1 : 0)
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400                                        // [0, 399]
        let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1      // [0, 365]
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy                 // [0, 146096]
        let days = era * 146_097 + doe - 719_468
        return Date(timeIntervalSince1970:
            Double(days * 86_400 + h * 3600 + mi * 60 + se) + Double(msec) / 1000)
    }
}

/// 工作区里的一篇 Markdown 笔记（v15，`MARKDOWN-NOTES-PLAN.md §2`）。
///
/// 🔴 **正文不在这里，也不在库里**——它就是 `<工作区>/<relPath>` 那个文件。这一行只是元数据；
/// 库与文件对不上时以文件系统为真源。
/// `id` 就是笔记正文里 `[[名字|<id>]]` 的那个 id，**一旦写进文件就不许换**。
public struct LibMarkdownDoc: Identifiable, Equatable {
    public var id: String              // UUID
    public var title: String           // 显示名 = `[[…]]` 解析的名字（默认 = 文件名去扩展名）
    public var relPath: String         // 工作区相对路径，如 `Notes/数学/极限.md`（库内唯一）
    public var group: String = ""      // 一级分组名（与 LibDocument.group 同义；空串 = 未分组）
    public var sortOrder: Int = 0
    public var createdAt: Date
    public var updatedAt: Date         // 正文最后修改（离线镜像 LWW 依据）
    public var lastOpenedAt: Date
}

/// 一份 Agent 上下文（`agent_context` 表，v23，`ACP-AGENT-PLAN.md §12`）：一段 Agent 对话的交接摘要，
/// 换一个 Agent 新开对话时带上它接着聊。工作区级，不挂文档。
public struct LibAgentContext: Identifiable, Equatable {
    public var id: String              // UUID
    public var title: String
    /// 摘要正文（Markdown，那个 Agent 写的；不含标题那一行）。
    public var summary: String
    /// 写摘要的 Agent 的名字（Kimi / Claude Code …）；外部 Agent 经 MCP 存的 = 它的 clientInfo 名字。
    public var agent: String
    /// 那段对话在原 Agent 里的会话 id（只对同一个 Agent 有意义）；空 = 不知道。
    public var sessionId: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String, title: String, summary: String, agent: String, sessionId: String, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.title = title
        self.summary = summary
        self.agent = agent
        self.sessionId = sessionId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 一条 Agent 记忆（`agent_memory` 表，v25，`ACP-AGENT-PLAN.md §21`）：Agent 记下的长期备忘，
/// 每段新对话自动带上。工作区级，不挂文档。
public struct LibAgentMemory: Identifiable, Equatable {
    public var id: String              // UUID
    /// 记忆正文（一两句话，Markdown）。
    public var content: String
    /// 写下它的 Agent 的名字；用户在管理窗里改过的 = 原来的名字不变。
    public var agent: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String, content: String, agent: String, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.content = content
        self.agent = agent
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Agent 对话的一轮（`agent_turn` 表，v25，`ACP-AGENT-PLAN.md §22`）：用户那句话 + Agent 的回复。只追加。
public struct LibAgentTurn: Identifiable, Equatable {
    public var id: String              // UUID
    /// App 这边的一段对话（几轮共用）。
    public var conversationId: String
    public var agent: String
    /// 那个 Agent 的会话 id（空 = 不知道）。
    public var sessionId: String
    /// 用户看得见的那句话（不含随它发出去的隐藏上下文块）。
    public var userText: String
    /// Agent 这一轮的回复正文（不含工具输出、思考过程）。
    public var replyText: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        conversationId: String,
        agent: String,
        sessionId: String,
        userText: String,
        replyText: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.conversationId = conversationId
        self.agent = agent
        self.sessionId = sessionId
        self.userText = userText
        self.replyText = replyText
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 日程里的一份计划（`schedule_plan` 表，v26，`SCHEDULE-PLAN.md`）：一组事项，多半是 Agent 一次排出来的。
public struct LibSchedulePlan: Identifiable, Equatable {
    public var id: String              // UUID
    public var title: String
    /// 这份计划要达成什么（Agent 写；可空）。
    public var goal: String
    /// 排它的 Agent 的名字（用户自己建的 = 空）。
    public var agent: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String, title: String, goal: String, agent: String, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.title = title
        self.goal = goal
        self.agent = agent
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 日程里的一件事（`schedule_item` 表，v26）。
public struct LibScheduleItem: Identifiable, Equatable {
    public var id: String              // UUID
    /// 属于哪份计划（空 = 不属于哪份，用户随手加的）。
    public var planId: String
    public var title: String
    /// 说明（Markdown，可写 `[[书名#page=12]]` 这类链接）。
    public var detail: String
    /// 哪天做：`YYYY-MM-DD`（本地日历日）；空 = 还没排日期。
    public var day: String
    /// 当天第几分钟开始（-1 = 不定时）。
    public var startMin: Int
    /// 预计多少分钟（0 = 没说）。
    public var durationMin: Int
    /// 做完的时间（nil = 没做完）。
    public var doneAt: Date?
    /// 做完后写的一句「做得怎样」。
    public var result: String
    /// 同一天里的先后（不定时的按它排）。
    public var seq: Int
    /// 写下它的 Agent 的名字（用户自己加的 = 空）。
    public var agent: String
    public var createdAt: Date
    public var updatedAt: Date

    public var isDone: Bool { doneAt != nil }

    public init(
        id: String,
        planId: String,
        title: String,
        detail: String,
        day: String,
        startMin: Int,
        durationMin: Int,
        doneAt: Date? = nil,
        result: String,
        seq: Int,
        agent: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.planId = planId
        self.title = title
        self.detail = detail
        self.day = day
        self.startMin = startMin
        self.durationMin = durationMin
        self.doneAt = doneAt
        self.result = result
        self.seq = seq
        self.agent = agent
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 一段对话的概况（`recentAgentConversations`）。
public struct LibAgentConversation: Identifiable, Equatable {
    public var id: String
    public var firstUserText: String
    public var agent: String
    public var turns: Int
    public var startedAt: Date
    public var lastAt: Date
}
