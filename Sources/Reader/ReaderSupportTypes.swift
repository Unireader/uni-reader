import CoreGraphics
import Foundation
import UniCore

// 阅读区的几样纯数据类型（2026-09 从原 SwiftUI 版各视图文件里搬出来，内容未改）。编辑菜单的落点见 `EditSurface`。

/// Inspector 里点一条笔记的「编辑 / 查看」：交给同一扇窗口的阅读区弹 sheet（`ReaderWindowController` 接上，
/// 清理方案 66.3；原来发全局通知、每扇窗口的阅读区各自比会话 id 认领）。
enum NoteCommand {
    case editImage, viewImage, editText
}

/// 高倍清晰贴片：normRect = 页内归一化区域（0~1，左上原点）→ 显示时 × 页尺寸，随缩放拉伸。
struct PageTile: Equatable {
    var normRect: CGRect
    var image: CGImage
}

/// 一次文字选择的结果：逐页归一化行框 / 行内片段框（画高亮）+ 选中纯文本（⌘C 复制）。
/// 归一化 0~1 左上原点；原生页由 PDFKit 选择引擎产出，OCR 页由 `OCRTextSelect` 行内字符级裁剪产出。
struct TextSelection: Equatable {
    var rects: [Int: [CGRect]]   // page → 该页归一化行框
    var text: String
}

/// 一个可选中的最小单位：OCR 一行裁剪出的字符片段，或 PDF 原生页 `selectionsByLine()` 的一行。
/// rect + text 成对存放，是框选能做「再框一遍就取消」的关键：删哪项就精确少哪项文本。
struct BoxSelectItem: Equatable {
    var rect: CGRect
    var text: String
}

/// 「添加批注」草稿：捕获选区起始页 + 归一化锚点 / 行框 + 原文，待编辑器填批注后落成 `TextNote`。
/// 由高亮转来的草稿额外带上颜色 / 画法与原高亮 id——保存时删掉那条高亮。
struct PendingNote: Identifiable {
    let id = UUID()
    var page: Int
    var anchor: CGRect       // 归一化包围盒 0~1（页局部）
    var rects: [CGRect]      // 选区逐行归一化框（页局部）
    var quote: String        // 选中原文
    var color: InkColor? = nil            // 显式铺色（高亮转来的带上高亮色；选区新建为 nil = 按类型色）
    var style: HighlightStyle = .fill     // 画法（高亮转来的带上原画法）
    var replacesHighlight: UUID? = nil    // 非空 = 这份草稿是由这条高亮转来的，保存即删它
}

/// 批注编辑器目标：新建（选区草稿）或编辑（已存在注解）。
enum NoteEditorTarget: Identifiable {
    case new(PendingNote)
    case edit(TextNote)

    var id: UUID {
        switch self {
        case .new(let p): return p.id
        case .edit(let n): return n.id
        }
    }
    var quote: String {
        switch self {
        case .new(let p): return p.quote
        case .edit(let n): return n.quote
        }
    }
    var initialText: String {
        switch self {
        case .new: return ""
        case .edit(let n): return n.text
        }
    }
    var initialTypeId: UUID? {
        switch self {
        case .new: return nil
        case .edit(let n): return n.typeId
        }
    }
    /// 展开方式：新建按默认（tap），编辑取这条笔记自己的。
    var initialDisplay: NoteDisplay {
        switch self {
        case .new: return .tap
        case .edit(let n): return n.display
        }
    }
    /// 显式铺色：新建取草稿的（高亮转来的带高亮色，否则 nil），编辑取这条笔记自己的。
    var initialColor: InkColor? {
        switch self {
        case .new(let p): return p.color
        case .edit(let n): return n.color
        }
    }
    /// 画法（铺色 / 画线 / 画框）：同上。
    var initialStyle: HighlightStyle {
        switch self {
        case .new(let p): return p.style
        case .edit(let n): return n.style
        }
    }
    /// 有没有行框：点注解（无行框）没有可画的东西，编辑器里不给颜色 / 画法那一行。
    var hasRects: Bool {
        switch self {
        case .new(let p): return !p.rects.isEmpty
        case .edit(let n): return !n.rects.isEmpty
        }
    }
    /// 编辑已存在注解时才给「删除」入口（新建草稿没有可删的东西）。
    var editedNote: TextNote? {
        if case .edit(let n) = self { return n }
        return nil
    }
}

/// 编辑器保存时交出去的整包：正文 + 类型（nil=通用）+ 展开方式 + 显式铺色（nil=按类型色）+ 画法。
struct NoteEditorOutput {
    var text: String
    var typeId: UUID?
    var display: NoteDisplay
    var color: InkColor?
    var style: HighlightStyle
}

/// 框选移动（仅页内）的选中集：同页笔迹 id + 文字注解 id + 联合包围盒（页内归一化 0~1）。瞬态，不持久化。
/// 手势形态 `LassoDragMode` 与手柄 `LassoHandle` 在 `UniCore/Ink/LassoGeometry.swift`（与草稿纸视图共用）。
struct LassoSelection: Equatable {
    var page: Int
    var strokeIDs: Set<UUID>
    var noteIDs: Set<UUID>
    var bounds: CGRect
}

/// 框选截图松手后做什么：问 Agent / 问网页 AI / 复制图片 / 存为图片笔记（同一个菜单里选，2026-09-24 用户定）。
enum SnipTarget: String { case agent, copy, imageNote }

/// 页图不在本机：iOS 输入板跟着 Mac 看，页由 Mac 出图、经局域网取（`ios/Sources/Pad/`）。本机的书没有它。
@MainActor
protocol RemotePages: AnyObject {
    /// 每页高 ÷ 宽。
    var aspects: [Double] { get }
    /// 取一页（像素宽在 `PageWidthPolicy.ladder` 里）；取不到不回调，下次要时再取。
    func fetch(page: Int, width: Int, night: Bool, done: @escaping (CGImage) -> Void)
    /// 眼下要哪些页：不在里面的、还没开始取的不用取了。
    func want(_ pages: ClosedRange<Int>)
}

/// 笔迹的真源在别处（iOS 输入板，真源在 Mac）：框选的移动 / 缩放本机先做，同时报过去。本机的书没有它。
@MainActor
protocol RemoteInkEdits: AnyObject {
    /// 改之前调：要改哪几样（这时它们还在原处，据此告诉对面是谁）。纸上的 `page` 是 0、没有批注。
    func willEdit(_ e: RemoteInkEdit, page: Int, strokes: Set<UUID>, notes: Set<UUID>)
    /// 本机改完了（也可能没改动）。
    func didEdit()
}

enum RemoteInkEdit {
    case move(dx: Double, dy: Double)
    case scale(anchor: SIMD2<Double>, sx: Double, sy: Double)
}
