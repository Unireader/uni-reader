import Foundation
import UniStore
import UniSync

/// 同步拉下来的行里，**一篇开着的文档**哪几类要从库里重读（清理方案 64.2 / `app-session.md` F15）。
/// 原来写在 `DocTabModel.applyRemote` 里、没法单测；这里是纯函数：输入拉下来的行 + 这篇文档在内存里已落库的各类 id，
/// 输出要重读的类、要重读的笔迹页、被删的笔迹。
///
/// - 只认这一篇的行：新增 / 修改看行里的 `document_id`；**删除行不带内容**，只能按 id 去对内存里已落库的各类（`Known`）。
/// - 默认图层在库里的行 id 是文档 id（v29，`LibraryStore.inkLayerRowID`），删除行按 `inkLayerModelID` 换回模型 id 再对。
public struct RemoteNoteChanges: Equatable {
    public enum Kind: Hashable {
        case text, highlight, image, bookmark, layers, noteTypes, customTOC, review
    }

    /// 内存里这篇文档**已落库**的各类 id（删除行按它归类）。
    public struct Known {
        public var text: Set<UUID> = []
        public var highlight: Set<UUID> = []
        public var image: Set<UUID> = []
        public var bookmark: Set<UUID> = []
        public var strokes: Set<UUID> = []
        public var layers: Set<UUID> = []
        public var customTOC: Set<UUID> = []
        public var review: Set<UUID> = []
        public init() {}
    }

    /// 要整类重读的。
    public var kinds: Set<Kind> = []
    /// 改到的页内笔迹在哪几页（只重读已装载的页，见 `DocTabModel.applyRemoteInk`）。
    public var inkPages: Set<Int> = []
    /// 被删的页内笔迹。
    public var inkDeletes: Set<UUID> = []

    public init() {}

    public var isEmpty: Bool { kinds.isEmpty && inkPages.isEmpty && inkDeletes.isEmpty }

    public static func classify(_ rows: [SyncWire.PulledRow], documentId docId: String, known: Known) -> RemoteNoteChanges {
        var out = RemoteNoteChanges()
        for r in rows {
            switch r.table {
            case "note":
                if r.deleted {
                    guard let u = UUID(uuidString: r.rowId) else { continue }
                    if known.text.contains(u) { out.kinds.insert(.text) }
                    else if known.highlight.contains(u) { out.kinds.insert(.highlight) }
                    else if known.image.contains(u) { out.kinds.insert(.image) }
                    else if known.bookmark.contains(u) { out.kinds.insert(.bookmark) }
                    else if known.strokes.contains(u) { out.inkDeletes.insert(u) }
                    else if known.customTOC.contains(u) { out.kinds.insert(.customTOC) }
                    else if known.review.contains(u) { out.kinds.insert(.review) }
                } else if let row = r.row.map(SyncWire.sqliteRow), row["document_id"] as? String == docId,
                          let kind = row["kind"] as? Int64 {
                    switch Int(kind) {
                    case NoteKind.text: out.kinds.insert(.text)
                    case NoteKind.highlight: out.kinds.insert(.highlight)
                    case NoteKind.image: out.kinds.insert(.image)
                    case NoteKind.bookmark: out.kinds.insert(.bookmark)
                    case NoteKind.ink: if let p = row["page"] as? Int64 { out.inkPages.insert(Int(p)) }
                    case NoteKind.tocEntry: out.kinds.insert(.customTOC)
                    case NoteKind.reviewMark: out.kinds.insert(.review)
                    default: break   // 草稿纸笔迹等：开着的文档这一轮不管
                    }
                }
            case "ink_layer":
                if r.deleted {
                    let mid = LibraryStore.inkLayerModelID(rowId: r.rowId, documentId: docId)
                    if let u = UUID(uuidString: mid), known.layers.contains(u) { out.kinds.insert(.layers) }
                } else if let row = r.row.map(SyncWire.sqliteRow), row["document_id"] as? String == docId {
                    out.kinds.insert(.layers)
                }
            case "meta":
                if r.rowId == "note_types" { out.kinds.insert(.noteTypes) }
            default:
                break
            }
        }
        return out
    }
}
