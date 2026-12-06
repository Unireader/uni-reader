import Foundation

// B 树 / B+ 树元素 `btree`（`ANIM-BLOCK-PLAN.md §17`）：状态与动作。只依赖 Foundation。
// 结点、关键字各有稳定 id：分裂 / 合并 / 借关键字时关键字按 id 配对，画面上是关键字从旧格子滑到新格子。
// 孩子数 = 关键字数 + 1 是 B 树写法（孩子挂在关键字之间的缝里）；孩子数 = 关键字数是 408 的 B+ 树写法
// （分支结点里每个关键字是对应子树的最大值，孩子挂在那一格正下方）。动作按父结点是哪种写法各自处理。

public struct AnimBKey: Equatable {
    public let id: Int
    public var value: String
    public var tone: AnimTone
}

public struct AnimBNode: Equatable {
    public let id: Int
    public var keys: [AnimBKey]
    public var children: [Int]
    public var tone: AnimTone
    /// 结点右上角的小字（`label T[@20] "…"`）；空 = 不画。
    public var label = ""
}

public struct AnimBTreeState: Equatable {
    public var nodes: [Int: AnimBNode] = [:]
    public var root: Int?

    /// 按层（自根而下、每层从左到右）列出结点和它在第几层。
    public func levels() -> [(id: Int, depth: Int)] {
        guard let root else { return [] }
        var out: [(Int, Int)] = []
        var queue = [(root, 0)]
        while !queue.isEmpty {
            let (id, d) = queue.removeFirst()
            guard let n = nodes[id] else { continue }
            out.append((id, d))
            queue += n.children.map { ($0, d + 1) }
        }
        return out
    }

    /// 关键字的写法：`25` = 离根最近的那个（同层取最左），`25/2` = 第 2 层（根是第 0 层）的那个。返回（结点, 第几个关键字）。
    public func locate(_ ref: String) -> (node: Int, index: Int)? {
        var value = ref
        var depth: Int?
        if let slash = ref.lastIndex(of: "/"), let d = Int(ref[ref.index(after: slash)...]) {
            value = String(ref[..<slash])
            depth = d
        }
        for (id, d) in levels() where depth == nil || d == depth {
            if let i = nodes[id]!.keys.firstIndex(where: { $0.value == value }) { return (id, i) }
        }
        return nil
    }

    /// 结点的写法：`25` / `25/2` = 这个关键字所在的结点；`<30` / `>30`（也可带 `/层`）= 关键字 30 左边 / 右边的那个孩子
    /// （空结点里没有关键字可写，借它父结点里的关键字指过去）。
    public func locateNode(_ ref: String) -> Int? {
        if let c = ref.first, c == "<" || c == ">" {
            guard let (n, i) = locate(String(ref.dropFirst())), let node = nodes[n] else { return nil }
            let slot = c == "<" ? i : i + 1
            return node.children.indices.contains(slot) ? node.children[slot] : nil
        }
        return locate(ref)?.node
    }

    public func parent(of id: Int) -> (parent: Int, slot: Int)? {
        for (pid, n) in nodes {
            if let slot = n.children.firstIndex(of: id) { return (pid, slot) }
        }
        return nil
    }

    public var depth: Int { (levels().map(\.depth).max() ?? -1) + 1 }

    public var keyCount: Int { nodes.values.reduce(0) { $0 + $1.keys.count } }

    /// 叶子（没有孩子的结点）从左到右。
    public func leaves() -> [Int] {
        var out: [Int] = []
        func walk(_ id: Int) {
            guard let n = nodes[id] else { return }
            if n.children.isEmpty { out.append(id) } else { n.children.forEach(walk) }
        }
        if let root { walk(root) }
        return out
    }

    /// 整棵树的括号写法（状态摘要用）：`值|值:色(孩子 …)`。
    public func serialized(_ keyText: (AnimBKey) -> String, _ nodeText: (AnimBNode) -> String) -> String {
        func ser(_ id: Int) -> String {
            guard let n = nodes[id] else { return "?" }
            return n.keys.map(keyText).joined(separator: "|") + nodeText(n) + "(" + n.children.map(ser).joined(separator: " ") + ")"
        }
        return root.map(ser) ?? "_"
    }
}

extension AnimEngine {

    public static func initialBTree(_ decl: AnimTreeDecl?, newID: () -> Int) -> AnimBTreeState {
        var t = AnimBTreeState()
        func build(_ d: AnimTreeDecl?) -> Int? {
            guard case .node(let value, let children)? = d else { return nil }
            let id = newID()
            let keys = value.components(separatedBy: "|").map { AnimBKey(id: newID(), value: $0, tone: .normal) }
            let kids = children.compactMap(build)
            t.nodes[id] = AnimBNode(id: id, keys: keys, children: kids, tone: .normal)
            return id
        }
        t.root = build(decl)
        return t
    }

    /// 两个关键字比大小：都是数就按数比，否则按字符串比。
    public static func bkeyLess(_ a: String, _ b: String) -> Bool {
        if let x = Double(a), let y = Double(b) { return x < y }
        return a < b
    }

    /// `btree` 上的动作。返回 false = 不是 btree 的（交给别处）。
    public static func applyBTree(_ action: AnimAction, _ state: inout AnimSceneState, kinds: [String: AnimElementKind],
                           newID: () -> Int) throws -> Bool {
        func isB(_ name: String) -> Bool { if case .btree? = kinds[name] { return true }; return false }
        func key(_ t: AnimBTreeState, _ name: String, _ ref: String) throws -> (node: Int, index: Int) {
            guard let hit = t.locate(ref) else { throw AnimParseError("\(name) has no key \(ref)") }
            return hit
        }
        func nodeRef(_ t: AnimBTreeState, _ name: String, _ ref: String) throws -> Int {
            guard let hit = t.locateNode(ref) else { throw AnimParseError("\(name) has no node \(ref)") }
            return hit
        }
        /// `@25` / `@25/1` = 25 所在的整个结点。
        func target(_ t: AnimTarget) throws -> (tree: AnimBTreeState, node: Int, index: Int?)? {
            guard let tree = state.btrees[t.name], let k = t.key else { return nil }
            if k.hasPrefix("@") {
                return (tree, try nodeRef(tree, t.name, String(k.dropFirst())), nil)
            }
            let hit = try key(tree, t.name, k)
            return (tree, hit.node, hit.index)
        }
        switch action {
        case .mark(let t, _) where isB(t.name) && t.key != nil, .unmark(let t) where isB(t.name) && t.key != nil:
            var tone = AnimTone.normal
            if case .mark(_, let v) = action { tone = v }
            guard let hit = try target(t) else { return true }
            var tree = hit.tree
            let node = hit.node
            if let i = hit.index { tree.nodes[node]!.keys[i].tone = tone } else { tree.nodes[node]!.tone = tone }
            state.btrees[t.name] = tree
        case .label(let t, let text) where isB(t.name):
            guard let hit = try target(t) else { throw AnimParseError("label takes a key of \(t.name), like \(t.name)[20]") }
            var tree = hit.tree
            tree.nodes[hit.node]!.label = text
            state.btrees[t.name] = tree
        case .set(let t, let value) where isB(t.name):
            guard let hit = try target(t), let i = hit.index else { throw AnimParseError("set takes one key, like \(t.name)[20]") }
            var tree = hit.tree
            tree.nodes[hit.node]!.keys[i].value = value
            state.btrees[t.name] = tree
        case .swap(let a, let b) where isB(a.name):
            guard var tree = state.btrees[a.name] else { return true }
            let x = try key(tree, a.name, a.key ?? ""), y = try key(tree, a.name, b.key ?? "")
            let kx = tree.nodes[x.node]!.keys[x.index]
            tree.nodes[x.node]!.keys[x.index] = tree.nodes[y.node]!.keys[y.index]
            tree.nodes[y.node]!.keys[y.index] = kx
            state.btrees[a.name] = tree
        case .insertTree(let name, let value, nil, nil) where isB(name):
            guard var tree = state.btrees[name] else { return true }
            if let r = tree.root {
                guard tree.nodes[r]!.keys.isEmpty, tree.nodes[r]!.children.isEmpty else {
                    throw AnimParseError("\(name) is not empty: use insert \(name) \(value) into KEY")
                }
                tree.nodes[r]!.keys = [AnimBKey(id: newID(), value: value, tone: .new)]
            } else {
                let id = newID()
                tree.nodes[id] = AnimBNode(id: id, keys: [AnimBKey(id: newID(), value: value, tone: .new)], children: [], tone: .normal)
                tree.root = id
            }
            state.btrees[name] = tree
        case .insertTree(let name, _, _, _) where isB(name):
            throw AnimParseError("\(name) is a btree: use insert \(name) KEY into KEY")
        case .insertKey(let name, let value, let into) where isB(name):
            guard var tree = state.btrees[name] else { return true }
            guard tree.keyCount < 60 else { throw AnimParseError("btree: at most 60 keys") }
            let n = try nodeRef(tree, name, into)
            let at = tree.nodes[n]!.keys.firstIndex { bkeyLess(value, $0.value) } ?? tree.nodes[n]!.keys.count
            tree.nodes[n]!.keys.insert(AnimBKey(id: newID(), value: value, tone: .new), at: at)
            state.btrees[name] = tree
        case .remove(let name, let ref) where isB(name):
            guard var tree = state.btrees[name] else { return true }
            let (n, i) = try key(tree, name, ref)
            tree.nodes[n]!.keys.remove(at: i)
            // 根是叶子、被删空了 = 空树；别的结点删空了留着，等合并 / 借关键字收拾（画成虚线空框）
            if n == tree.root, tree.nodes[n]!.keys.isEmpty, tree.nodes[n]!.children.isEmpty {
                tree.nodes[n] = nil
                tree.root = nil
                dropBPointers(to: [n], in: name, &state)
            }
            state.btrees[name] = tree
        case .split(let name, let ref, let atRef, let copy) where isB(name):
            guard var tree = state.btrees[name] else { return true }
            let n = try nodeRef(tree, name, ref)
            var node = tree.nodes[n]!
            guard let idx = node.keys.firstIndex(where: { $0.value == atRef.components(separatedBy: "/")[0] }) else {
                throw AnimParseError("split: \(atRef) is not in the node of \(ref)")
            }
            let parent = tree.parent(of: n)
            let rightID = newID()
            if copy {
                // 408 的 B+ 树：左半边留到 at（含），右半边是新结点；at 复制一份上去，作为左半边的索引
                guard idx < node.keys.count - 1 else { throw AnimParseError("split \(ref) at \(atRef) copy: the right half would be empty") }
                let byKeys = node.children.count == node.keys.count
                let rightKeys = Array(node.keys[(idx + 1)...])
                let rightKids = byKeys ? Array(node.children[(idx + 1)...]) : []
                if byKeys { node.children = Array(node.children[...idx]) }
                node.keys = Array(node.keys[...idx])
                tree.nodes[n] = node
                tree.nodes[rightID] = AnimBNode(id: rightID, keys: rightKeys, children: rightKids, tone: .normal)
                let up = AnimBKey(id: newID(), value: node.keys[idx].value, tone: .new)
                if let (p, slot) = parent {
                    tree.nodes[p]!.keys.insert(up, at: min(slot, tree.nodes[p]!.keys.count))
                    tree.nodes[p]!.children.insert(rightID, at: slot + 1)
                } else {
                    let rootID = newID()
                    let top = AnimBKey(id: newID(), value: rightKeys.last!.value, tone: .new)
                    tree.nodes[rootID] = AnimBNode(id: rootID, keys: [up, top], children: [n, rightID], tone: .normal)
                    tree.root = rootID
                }
            } else {
                // B 树：at 左边的留下，右边的成为新的右兄弟，at 本身上升到父结点（没有父结点就长出新根）
                guard idx > 0, idx < node.keys.count - 1 else { throw AnimParseError("split \(ref) at \(atRef): split at a key in the middle (both halves non-empty)") }
                let up = node.keys[idx]
                let rightKeys = Array(node.keys[(idx + 1)...])
                var rightKids: [Int] = []
                if !node.children.isEmpty {
                    guard node.children.count == node.keys.count + 1 else { throw AnimParseError("split: \(ref)'s node needs one more child than keys") }
                    rightKids = Array(node.children[(idx + 1)...])
                    node.children = Array(node.children[...idx])
                }
                node.keys = Array(node.keys[..<idx])
                tree.nodes[n] = node
                tree.nodes[rightID] = AnimBNode(id: rightID, keys: rightKeys, children: rightKids, tone: .normal)
                if let (p, slot) = parent {
                    tree.nodes[p]!.keys.insert(up, at: min(slot, tree.nodes[p]!.keys.count))
                    tree.nodes[p]!.children.insert(rightID, at: slot + 1)
                } else {
                    let rootID = newID()
                    tree.nodes[rootID] = AnimBNode(id: rootID, keys: [up], children: [n, rightID], tone: .normal)
                    tree.root = rootID
                }
            }
            state.btrees[name] = tree
        case .merge(let name, let aRef, let bRef) where isB(name):
            guard var tree = state.btrees[name] else { return true }
            let a = try nodeRef(tree, name, aRef), b = try nodeRef(tree, name, bRef)
            guard let (p, slot) = tree.parent(of: a), tree.nodes[p]!.children.indices.contains(slot + 1), tree.nodes[p]!.children[slot + 1] == b else {
                throw AnimParseError("merge \(aRef) \(bRef): the node of \(bRef) must be the right sibling of the node of \(aRef)")
            }
            var pn = tree.nodes[p]!
            let nb = tree.nodes[b]!
            if pn.children.count == pn.keys.count {
                // B+ 树：左结点的索引去掉，合并后的最大值仍是右结点原来那条索引
                pn.keys.remove(at: slot)
                tree.nodes[a]!.keys += nb.keys
            } else {
                let sep = pn.keys.remove(at: slot)
                tree.nodes[a]!.keys += [sep] + nb.keys
            }
            tree.nodes[a]!.children += nb.children
            pn.children.remove(at: slot + 1)
            tree.nodes[b] = nil
            dropBPointers(to: [b], in: name, &state)
            if p == tree.root, pn.children.count == 1 {
                // 根被拿空：合并出的结点成为新根，树变矮
                tree.nodes[p] = nil
                tree.root = a
                dropBPointers(to: [p], in: name, &state)
            } else {
                tree.nodes[p] = pn
            }
            state.btrees[name] = tree
        case .borrow(let name, let ref, let side) where isB(name):
            guard var tree = state.btrees[name] else { return true }
            let n = try nodeRef(tree, name, ref)
            guard let (p, slot) = tree.parent(of: n) else { throw AnimParseError("borrow: \(ref)'s node is the root (no siblings)") }
            var pn = tree.nodes[p]!
            guard pn.children.count == pn.keys.count + 1 else { throw AnimParseError("borrow is for B-trees (the parent needs one more child than keys)") }
            let s = side == .right ? slot + 1 : slot - 1
            guard pn.children.indices.contains(s) else { throw AnimParseError("borrow: \(ref)'s node has no \(side.rawValue) sibling") }
            var sib = tree.nodes[pn.children[s]]!, me = tree.nodes[n]!
            guard !sib.keys.isEmpty else { throw AnimParseError("borrow: the \(side.rawValue) sibling has no key to lend") }
            if side == .right {
                me.keys.append(pn.keys[slot])
                pn.keys[slot] = sib.keys.removeFirst()
                if !sib.children.isEmpty { me.children.append(sib.children.removeFirst()) }
            } else {
                me.keys.insert(pn.keys[slot - 1], at: 0)
                pn.keys[slot - 1] = sib.keys.removeLast()
                if !sib.children.isEmpty { me.children.insert(sib.children.removeLast(), at: 0) }
            }
            tree.nodes[p] = pn
            tree.nodes[sib.id] = sib
            tree.nodes[n] = me
            state.btrees[name] = tree
        case .split(let name, _, _, _), .merge(let name, _, _), .borrow(let name, _, _), .insertKey(let name, _, _):
            throw AnimParseError(kinds[name] == nil ? "no element “\(name)”" : "\(name) is not a btree")
        default:
            return false
        }
        return true
    }

    private static func dropBPointers(to ids: [Int], in element: String, _ state: inout AnimSceneState) {
        for (name, target) in state.pointers {
            if case .node(let e, let id)? = target, e == element, ids.contains(id) { state.pointers[name] = .some(nil) }
        }
    }
}
