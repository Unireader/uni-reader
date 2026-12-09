import Foundation
import UniCore

/// 一类标注在内存（`DocSession` 上的列表）和库之间怎么搬（清理方案第 64.1 项 / T2）。
///
/// 原来文字批注、高亮、图片笔记、书签、图层每类各写一遍「清空 / 装载 / 对账 / 收远端」，
/// 「对账快照必须先于列表赋值」这条纪律在每个 `load…` 的注释里各讲一遍。现在每类只写一份「怎么读、怎么写、怎么删」
/// （`AnnotationTracks` 里一行一类），四件事都在这里，顺序由代码保证：
/// 🔴 列表一赋值就触发订阅 → 对账；快照若还是上一篇的，会拿它对账新列表、把上一篇的行当成「没了」去删库。
/// 所以 `load` / `clear` / `reloadIfClean` 一律**先换快照、再给列表赋值**。
@MainActor
struct AnnotationTrack<Item: Identifiable & Equatable> {
    /// 写库失败时日志里叫它什么。
    let what: String
    let items: ReferenceWritableKeyPath<DocSession, [Item]>
    let saved: ReferenceWritableKeyPath<DocSession, PersistedList<Item>>
    /// 这篇文档在库里的样子（按显示顺序）。
    let read: (WorkspaceManager, _ documentId: String) -> [Item]
    let upsert: (WorkspaceManager, _ documentId: String, Item) throws -> Void
    /// 删一条：带快照里的旧值（图片笔记要拿它指向的那张图去对账引用）。
    let delete: (WorkspaceManager, _ documentId: String, Item.ID, _ old: Item) throws -> Void

    /// 没有文档 / 换文档前：快照清空、列表清空。
    func clear(_ s: DocSession) {
        s[keyPath: saved].clear()
        s[keyPath: items] = []
    }

    /// 从库里装这一篇。返回装进来的。
    @discardableResult
    func load(_ s: DocSession, from ws: WorkspaceManager, documentId id: String) -> [Item] {
        let loaded = read(ws, id)
        s[keyPath: saved].load(loaded)
        s[keyPath: items] = loaded
        return loaded
    }

    /// 内存 ↔ 库对账：新加 / 变了的写，没了的删；没写成的留在差异里下次再写（清理方案 P0-3）。
    func persist(_ s: DocSession, to ws: WorkspaceManager, documentId id: String) {
        let current = s[keyPath: items]
        logPersistFailure(what, s[keyPath: saved].write(current,
            upsert: { try upsert(ws, id, $0) },
            delete: { gone, old in try delete(ws, id, gone, old) }))
    }

    /// 库被别处改过之后（同步拉下来、回收站放回）：库里变了、本机又没有没落库的改动，就换成库里的。返回换没换。
    @discardableResult
    func reloadIfClean(_ s: DocSession, from ws: WorkspaceManager, documentId id: String) -> Bool {
        let loaded = read(ws, id)
        guard s[keyPath: saved].reloadIfClean(loaded, current: s[keyPath: items]) else { return false }
        s[keyPath: items] = loaded
        return true
    }
}

/// 每类标注一行：读、写、删各用工作区的哪个方法。
@MainActor
enum AnnotationTracks {
    static let textNotes = AnnotationTrack<TextNote>(
        what: "文字批注", items: \.textNotes, saved: \.persistedTextNotes,
        read: { ws, id in ws.textNotes(documentId: id) },
        upsert: { ws, id, n in try ws.saveTextNote(documentId: id, n) },
        delete: { ws, _, gone, _ in try ws.deleteTextNote(id: gone) })

    static let highlights = AnnotationTrack<Highlight>(
        what: "高亮", items: \.highlights, saved: \.persistedHighlights,
        read: { ws, id in ws.highlights(documentId: id) },
        upsert: { ws, id, h in try ws.saveHighlight(documentId: id, h) },
        delete: { ws, _, gone, _ in try ws.deleteHighlight(id: gone) })

    static let imageNotes = AnnotationTrack<ImageNote>(
        what: "图片笔记", items: \.imageNotes, saved: \.persistedImageNotes,
        read: { ws, id in ws.imageNotes(documentId: id) },
        upsert: { ws, id, n in try ws.saveImageNote(documentId: id, n) },
        // 最后一条引用没了，那张图当场进待删除
        delete: { ws, _, gone, old in try ws.deleteImageNote(id: gone, image: old.image) })

    static let bookmarks = AnnotationTrack<Bookmark>(
        what: "书签", items: \.bookmarks, saved: \.persistedBookmarks,
        read: { ws, id in ws.bookmarks(documentId: id) },   // 已按 Bookmark.before 排好
        upsert: { ws, id, b in try ws.saveBookmark(documentId: id, b) },
        delete: { ws, _, gone, _ in try ws.deleteBookmark(id: gone) })

    /// 图层：另有「当前作画图层」与自愈补建，调用方（`DocTabModel.loadInkLayers` 等）在前后各做一步。
    static let inkLayers = AnnotationTrack<InkLayer>(
        what: "图层", items: \.inkLayers, saved: \.persistedInkLayers,
        read: { ws, id in ws.inkLayers(documentId: id).sorted { $0.sortOrder < $1.sortOrder } },
        upsert: { ws, id, l in try ws.saveInkLayer(documentId: id, l) },
        delete: { ws, id, gone, _ in try ws.deleteInkLayer(id: gone, documentId: id) })
}
