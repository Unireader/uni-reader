import Foundation

/// 一组兄弟节点从旧的身份序列变成新的，要对 `NSOutlineView` 做哪几步（清理方案 T5）。测试 `SidebarTreeTests`。
///
/// 依次照做（每一步都按做完前面几步之后的下标）就得到新序列：先从后往前删掉新序列里没有的，再自前往后摆——
/// 该在第 i 位的已经在了就跳过，在后面就挪上来，没有就插进来。身份在一组里不重复（`SidebarTree.Kind.identity`）。
public enum SidebarDiff {
    public enum Step: Equatable {
        case remove(Int)
        case insert(Int)
        /// 从 `from` 挪到 `to`（`to < from`，挪上来；先拿出来再放进去和直接放进去下标一样）。
        case move(from: Int, to: Int)
    }

    public static func steps(from old: [String], to new: [String]) -> [Step] {
        var cur = old
        var out: [Step] = []
        let keep = Set(new)
        for i in cur.indices.reversed() where !keep.contains(cur[i]) {
            out.append(.remove(i))
            cur.remove(at: i)
        }
        for (i, id) in new.enumerated() {
            if i < cur.count, cur[i] == id { continue }
            if i + 1 < cur.count, let j = cur[(i + 1)...].firstIndex(of: id) {
                out.append(.move(from: j, to: i))
                cur.insert(cur.remove(at: j), at: i)
            } else {
                out.append(.insert(i))
                cur.insert(id, at: i)
            }
        }
        return out
    }

    /// 照 `steps` 改一个数组（测试与侧栏共用同一套语义：`make(i)` 给第 i 位要插的新元素）。
    public static func apply<T>(_ steps: [Step], to a: inout [T], make: (Int) -> T) {
        for s in steps {
            switch s {
            case .remove(let i): a.remove(at: i)
            case .insert(let i): a.insert(make(i), at: i)
            case .move(let from, let to): a.insert(a.remove(at: from), at: to)
            }
        }
    }
}

/// 侧栏的展开记忆（清理方案 T5，WC F5）：笔记目录 / 有章节的习题行**默认收起**，记用户展开过的；
/// PDF 分组默认展开，记收起了谁。本机界面状态，按工作区存 `UserDefaults`（存取在侧栏），不进库。
public struct SidebarExpansion: Equatable {
    /// 展开着的笔记目录（`folderKey`）与习题行（选中键；前缀不同不会撞）。
    public var expanded: Set<String>
    /// 收起的 PDF 分组（组名；"" = 未分组）。
    public var collapsedGroups: Set<String>

    public init(expanded: Set<String> = [], collapsedGroups: Set<String> = []) {
        self.expanded = expanded
        self.collapsedGroups = collapsedGroups
    }

    static func folderKey(source: String, path: String) -> String { "\(source):\(path)" }

    /// 让某个笔记目录展开，连同上面每一级（父目录收着就展不开它）。源根（`path` 空）不用记：段头恒展开。
    public mutating func expandFolder(source: String, path: String) {
        var p = path
        while !p.isEmpty {
            expanded.insert(Self.folderKey(source: source, path: p))
            p = (p as NSString).deletingLastPathComponent
        }
    }

    /// 引用目录转为导入（整个搬进 `Notes/<folderName>/`）：它底下开着的目录，在新位置照样开着；新目录本身也开着。
    public mutating func moveSource(_ id: String, intoNotesFolder folderName: String) {
        let ws = NoteRoot.workspaceID
        let prefix = id + ":"
        let moved = expanded.filter { $0.hasPrefix(prefix) }
        expanded.subtract(moved)
        for k in moved { expanded.insert(Self.folderKey(source: ws, path: folderName + "/" + k.dropFirst(prefix.count))) }
        expandFolder(source: ws, path: folderName)
    }
}
