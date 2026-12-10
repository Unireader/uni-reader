import AppKit
import Combine
import Quartz
import UniCore
import UniStore


/// 侧栏里的一个节点（`NSOutlineView` 要引用类型的 item）。种类与身份见 `SidebarTree`。
final class SidebarNode: NSObject {
    typealias Kind = SidebarTree.Kind
    /// 按段更新时换成新值（身份不变，`SidebarViewController.patch`）。
    var kind: Kind   // 只由 `SidebarViewController.patch` 换（节点身份不变、显示的值变了）
    var children: [SidebarNode] = []

    init(kind: Kind) { self.kind = kind }

    convenience init(_ node: SidebarTree.Node) {
        self.init(kind: node.kind)
        children = node.children.map(SidebarNode.init)
    }

    var id: String { kind.identity }
    var isSection: Bool { kind.isSection }
    /// 展开后默认摊开的层（段头与子目录）。
    var isExpandable: Bool {
        switch kind {
        case .section, .noteSection, .noteFolder, .boardSection, .exerciseSection, .webSection: return true
        case .exercise: return !children.isEmpty
        default: return false
        }
    }
    var expansionKey: String? { SidebarTree.expansionKey(kind, hasChildren: !children.isEmpty) }
    var docID: String? { if case .doc(let d) = kind { return d.id } else { return nil } }
    var note: NoteItem? { if case .md(let n) = kind { return n } else { return nil } }
    var board: BoardNote? { if case .board(let b) = kind { return b } else { return nil } }
    /// 这一行点开是什么（段头、目录、提示行这类没有）。
    var content: TabContent? { kind.content }
    /// 选中键（几类条目在同一张表里，得能区分）。与 `DocTabModel.rowID` 同一份规则（`TabContent.rowID`）。
    var rowID: String? { content?.rowID }
}
