import Foundation

// 套件第七批（2026-12-01，`ANIM-BLOCK-PLAN.md §17`）：B 树 / B+ 树。
// `btree` m 阶 B 树的查找 / 插入（分裂）/ 删除（借关键字、合并）；`bplus` 408 写法的 m 阶 B+ 树的查找（自根随机 + 叶子链顺序）/ 插入（分裂）。
// 做法同 `AnimKits6`：套件里自带一份模型，按算法推演，同时写出 `btree` 元素的动作（insert / remove / swap / split / merge / borrow / set / mark），
// 模型与画面一一对应（结点、关键字都是对象，身份与画面上的 id 一致）。生成的文字与安卓 `AnimKits7.kt` 逐字相同（跨端向量）。

extension AnimKits {
    public static let names7 = ["btree", "bplus"]

    public static func generate7(_ name: String, _ a: inout Args, _ L: Words) throws -> Kit? {
        switch name {
        case "btree", "bplus": return try bTreeKit(name, &a, L)
        default: return nil
        }
    }

    // MARK: - 模型

    public final class MKey {
        public var v: Int
        public init(_ v: Int) { self.v = v }
    }

    public final class MNode {
        public var keys: [MKey]
        public var kids: [MNode]
        public init(_ keys: [MKey], _ kids: [MNode] = []) { self.keys = keys; self.kids = kids }
        public var leaf: Bool { kids.isEmpty }
        public var text: String { "[" + keys.map { String($0.v) }.joined(separator: ", ") + "]" }
    }

    // MARK: - 套件

    private static func bTreeKit(_ kind: String, _ a: inout Args, _ L: Words) throws -> Kit {
        let plus = kind == "bplus"
        let usage = plus ? "usage: kit bplus order=3 insert=[…] [search=[…]] [init=[…]]"
                         : "usage: kit btree order=3 insert=[…] [delete=[…]] [search=[…]] [init=[…]] [replace=pred|succ]"
        func ints(_ k: String) throws -> [Int] {
            guard let s = a.string(k) else { return [] }
            var out: [Int] = []
            for part in s.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).components(separatedBy: ",") {
                let t = part.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { continue }
                guard let v = Int(t), (-999...999).contains(v) else { throw AnimParseError("\(k)= takes whole numbers in -999…999, like 10,20,30") }
                out.append(v)
            }
            return out
        }
        let m = try a.int("order", default: 3, 3...7)
        let initial = try ints("init"), inserts = try ints("insert"), searches = try ints("search")
        let deletes = plus ? [] : try ints("delete")
        let useSucc = plus ? false : try choice(&a, "replace", ["pred", "succ"], default: "pred") == "succ"
        try a.checkUnused(plus ? ["order", "insert", "search", "init", "lang"] : ["order", "insert", "delete", "search", "init", "replace", "lang"])
        guard !inserts.isEmpty || !deletes.isEmpty || !searches.isEmpty else { throw AnimParseError(usage) }
        var present = Set<Int>()
        for k in initial + inserts {
            guard present.insert(k).inserted else { throw AnimParseError("\(k) appears twice: keys must be different") }
        }
        guard present.count <= 30 else { throw AnimParseError("\(kind): at most 30 keys in the tree") }
        for k in deletes {
            guard present.remove(k) != nil else { throw AnimParseError("delete \(k): \(k) is not in the tree") }
        }

        let g = BKitGen(plus: plus, m: m, L: L, useSucc: useSucc)
        g.quiet = true
        for k in initial { g.insert(k) }
        g.quiet = false
        g.declare()
        for k in inserts { g.insert(k) }
        for k in deletes { g.delete(k) }
        for k in searches { g.search(k) }
        g.finish()

        let ops = (inserts.isEmpty ? [] : [L.t("插入 ", "insert ") + inserts.map(String.init).joined(separator: L.listSep)])
            + (deletes.isEmpty ? [] : [L.t("删除 ", "delete ") + deletes.map(String.init).joined(separator: L.listSep)])
            + (searches.isEmpty ? [] : [L.t("查找 ", "search ") + searches.map(String.init).joined(separator: L.listSep)])
        let title = (plus ? L.t("\(m) 阶 B+ 树：", "B+ tree of order \(m): ") : L.t("\(m) 阶 B 树：", "B-tree of order \(m): ")) + ops.joined(separator: L.sep)
        return Kit(title: title, lines: g.lines)
    }

    /// 推演 + 写 anim 文字。每一步开头取消上一步的标色。`quiet` = 只改模型、不写（`init=` 建初始树）。
    public final class BKitGen {
        public let plus: Bool
        public let m: Int
        public let L: Words
        public let useSucc: Bool
        public var quiet = false
        public var root: MNode?
        public var lines: [String] = []
        private var acts: [String] = []
        private var markedNodes: [MNode] = []
        private var markedKeys: [MKey] = []

        public init(plus: Bool, m: Int, L: Words, useSucc: Bool) {
            self.plus = plus
            self.m = m
            self.L = L
            self.useSucc = useSucc
        }

        /// 一个结点最多几个关键字：B 树 m − 1，408 的 B+ 树 m。
        public var maxKeys: Int { plus ? m : m - 1 }
        /// 非根结点至少几个关键字：⌈m/2⌉ − 1（只有 B 树的删除用）。
        public var minKeys: Int { (m + 1) / 2 - 1 }

        // MARK: 模型上的查询

        public func parent(of n: MNode) -> (MNode, Int)? {
            func walk(_ x: MNode) -> (MNode, Int)? {
                if let i = x.kids.firstIndex(where: { $0 === n }) { return (x, i) }
                for c in x.kids { if let hit = walk(c) { return hit } }
                return nil
            }
            return root.flatMap(walk)
        }

        public func depth(of n: MNode) -> Int {
            var d = 0, x = n
            while let (p, _) = parent(of: x) { d += 1; x = p }
            return d
        }

        public func node(of k: MKey) -> MNode? {
            func walk(_ x: MNode) -> MNode? {
                if x.keys.contains(where: { $0 === k }) { return x }
                for c in x.kids { if let hit = walk(c) { return hit } }
                return nil
            }
            return root.flatMap(walk)
        }

        public func leaves() -> [MNode] {
            var out: [MNode] = []
            func walk(_ x: MNode) { if x.leaf { out.append(x) } else { x.kids.forEach(walk) } }
            if let root { walk(root) }
            return out
        }

        /// 动作里怎么写这个关键字：B 树关键字不重复，写值就行；B+ 树分支结点里有同值的索引，带上层号（`50/2`）。
        public func ref(_ k: MKey) -> String {
            guard plus, let n = node(of: k) else { return String(k.v) }
            return "\(k.v)/\(depth(of: n))"
        }

        /// 动作里怎么写这个结点：写它的第一个关键字；空结点借父结点里的关键字（`<30` / `>30`）。
        public func nodeRef(_ n: MNode) -> String {
            if let k = n.keys.first { return ref(k) }
            guard let (p, i) = parent(of: n) else { return "?" }
            return i < p.keys.count ? "<" + ref(p.keys[i]) : ">" + ref(p.keys[i - 1])
        }

        // MARK: 输出

        public func declare() {
            func d(_ n: MNode) -> String {
                let keys = n.keys.map { String($0.v) }.joined(separator: "|")
                return n.leaf ? keys : "(\(keys) " + n.kids.map(d).joined(separator: " ") + ")"
            }
            lines.append("btree T order=\(m)" + (plus ? " leaves=linked" : "") + (root.map { " = " + d($0) } ?? ""))
        }

        private func act(_ s: String) { if !quiet { acts.append(s) } }

        /// 新的一步开始：取消上一步的标色（还在树里的）。在改模型之前调。
        private func begin() {
            guard !quiet else { return }
            for n in markedNodes where root != nil && (n === root || parent(of: n) != nil) { acts.append("unmark T[@\(nodeRef(n))]") }
            for k in markedKeys where node(of: k) != nil { acts.append("unmark T[\(ref(k))]") }
            markedNodes = []
            markedKeys = []
        }

        private func mark(_ n: MNode, _ tone: String) {
            guard !quiet else { return }
            acts.append("mark T[@\(nodeRef(n))] \(tone)")
            if !markedNodes.contains(where: { $0 === n }) { markedNodes.append(n) }
        }

        private func mark(_ k: MKey, _ tone: String) {
            guard !quiet else { return }
            acts.append("mark T[\(ref(k))] \(tone)")
            if !markedKeys.contains(where: { $0 === k }) { markedKeys.append(k) }
        }

        private func emit(_ caption: String) {
            guard !quiet else { return }
            lines += ["step " + caption.replacingOccurrences(of: "#", with: "＃")] + acts.map { "  " + $0 }
            acts = []
        }

        private func nth(_ i: Int) -> String { L.t("第 \(i) 棵子树", "subtree \(i)") }

        /// B 树在结点 n 里找 k：命中返回关键字；否则返回往哪个孩子走（0 起）与说明。
        private func bStep(_ n: MNode, _ k: Int) -> (hit: MKey?, child: Int, why: String) {
            if let h = n.keys.first(where: { $0.v == k }) { return (h, -1, L.t("\(n.text) 里有 \(k)", "\(n.text) contains \(k)")) }
            let i = n.keys.firstIndex { k < $0.v } ?? n.keys.count
            let cmp: String
            if i == 0 { cmp = "\(k) < \(n.keys[0].v)" }
            else if i == n.keys.count { cmp = "\(k) > \(n.keys[i - 1].v)" }
            else { cmp = "\(n.keys[i - 1].v) < \(k) < \(n.keys[i].v)" }
            if n.leaf { return (nil, i, L.t("\(n.text)：\(cmp)", "\(n.text): \(cmp)")) }
            return (nil, i, L.t("\(n.text)：\(cmp) → \(nth(i + 1))", "\(n.text): \(cmp) → \(nth(i + 1))"))
        }

        /// 408 的 B+ 树在分支结点 n 里找 k：第一个 ≥ k 的索引对应的子树；比最大的还大走最后一棵。
        private func plusStep(_ n: MNode, _ k: Int) -> (child: Int, why: String) {
            if let i = n.keys.firstIndex(where: { k <= $0.v }) {
                let cmp = i == 0 ? "\(k) ≤ \(n.keys[0].v)" : "\(n.keys[i - 1].v) < \(k) ≤ \(n.keys[i].v)"
                return (i, L.t("\(n.text)：\(cmp) → \(nth(i + 1))", "\(n.text): \(cmp) → \(nth(i + 1))"))
            }
            let i = n.keys.count - 1
            return (i, L.t("\(n.text)：\(k) > \(n.keys[i].v)，比最大的还大 → \(nth(i + 1))", "\(n.text): \(k) > \(n.keys[i].v), larger than all → \(nth(i + 1))"))
        }

        // MARK: 查找

        public func search(_ k: Int) {
            guard let r = root else {
                begin()
                emit(L.t("查找 \(k)：树为空，查找失败", "Search \(k): the tree is empty, not found"))
                return
            }
            var n = r, level = 1
            while true {
                begin()
                mark(n, "active")
                if plus && !n.leaf {
                    let (i, why) = plusStep(n, k)
                    emit(L.t("查找 \(k)（从根随机查找）：", "Search \(k) (from the root): ") + why)
                    n = n.kids[i]
                } else if plus {
                    if let h = n.keys.first(where: { $0.v == k }) {
                        mark(h, "done")
                        emit(L.t("查找 \(k)：到达叶结点 \(n.text)，找到 \(k)（分支结点里的只是索引，B+ 树要一直走到叶结点）",
                                 "Search \(k): leaf \(n.text) contains \(k), found (keys in branch nodes are only an index; a B+ tree search always ends at a leaf)"))
                    } else {
                        emit(L.t("查找 \(k)：叶结点 \(n.text) 里没有 \(k)，查找失败", "Search \(k): the leaf \(n.text) has no \(k), not found"))
                    }
                    break
                } else {
                    let s = bStep(n, k)
                    if let h = s.hit {
                        mark(h, "done")
                        emit(L.t("查找 \(k)：", "Search \(k): ") + s.why + L.t("，找到（读了 \(level) 个结点）", ", found (\(level) node(s) read)"))
                        break
                    }
                    if n.leaf {
                        emit(L.t("查找 \(k)：", "Search \(k): ") + s.why + L.t("，已是叶结点、没有 \(k) → 查找失败", "; it is a leaf without \(k) → not found"))
                        break
                    }
                    emit(L.t("查找 \(k)：", "Search \(k): ") + s.why)
                    n = n.kids[s.child]
                }
                level += 1
            }
            guard plus else { return }
            // B+ 树还能从叶子链的头顺序查找
            var visited: [String] = []
            for leaf in leaves() {
                begin()
                mark(leaf, "active")
                visited.append(leaf.text)
                let path = visited.joined(separator: " → ")
                if let h = leaf.keys.first(where: { $0.v == k }) {
                    mark(h, "done")
                    emit(L.t("查找 \(k)（顺序查找，从最左边的叶子沿链往右）：", "Search \(k) (sequential, along the leaf chain from the left): ") + path + L.t("，找到", ", found"))
                    return
                }
                if let big = leaf.keys.first(where: { $0.v > k }) {
                    emit(L.t("查找 \(k)（顺序查找，从最左边的叶子沿链往右）：", "Search \(k) (sequential, along the leaf chain from the left): ") + path
                         + L.t("，遇到比 \(k) 大的 \(big.v)，后面不会再有 → 查找失败", ": reached \(big.v), larger than \(k), so it is not further on → not found"))
                    return
                }
                if leaf === leaves().last {
                    emit(L.t("查找 \(k)（顺序查找，从最左边的叶子沿链往右）：", "Search \(k) (sequential, along the leaf chain from the left): ") + path
                         + L.t("，到了链尾 → 查找失败", ": end of the chain → not found"))
                    return
                }
                emit(L.t("查找 \(k)（顺序查找，从最左边的叶子沿链往右）：", "Search \(k) (sequential, along the leaf chain from the left): ") + path
                     + L.t(" → 下一个叶子", " → next leaf"))
            }
        }

        // MARK: 插入

        public func insert(_ k: Int) {
            begin()
            let key = MKey(k)
            guard let r = root else {
                root = MNode([key])
                act("insert T \(k)")
                mark(key, "new")
                emit(L.t("插入 \(k)：树为空，\(k) 作根", "Insert \(k): the tree is empty, \(k) becomes the root"))
                return
            }
            var n = r
            var why: [String] = []
            var path: [MNode] = []
            while !n.leaf {
                path.append(n)
                mark(n, "active")
                if plus {
                    let (i, w) = plusStep(n, k)
                    why.append(w)
                    n = n.kids[i]
                } else {
                    let s = bStep(n, k)
                    why.append(s.why)
                    n = n.kids[s.child]
                }
            }
            let at = n.keys.firstIndex { k < $0.v } ?? n.keys.count
            let oldMax = n.keys.last!.v
            act("insert T \(k) into \(nodeRef(n))")
            n.keys.insert(key, at: at)
            var cap = L.t("插入 \(k)：", "Insert \(k): ") + (why.isEmpty ? "" : why.joined(separator: L.sep) + L.sep)
            cap += L.t("插入叶结点 \(n.text)", "into the leaf, now \(n.text)")
            if plus && at == n.keys.count - 1 && !path.isEmpty {
                // 新的最大值：沿途等于原最大值的索引都改成 k（分支结点里存的是子树的最大关键字）
                var changed = false
                for p in path {
                    if let idx = p.keys.firstIndex(where: { $0.v == oldMax }) {
                        act("set T[\(ref(p.keys[idx]))] = \(k)")
                        p.keys[idx].v = k
                        mark(p.keys[idx], "new")
                        changed = true
                    }
                }
                if changed { cap += L.sep + L.t("\(k) 成了新的最大值，沿途的索引 \(oldMax) 改成 \(k)", "\(k) is the new largest key, so the index \(oldMax) on the way becomes \(k)") }
            }
            mark(key, "new")
            if n.keys.count > maxKeys {
                mark(n, "wrong")
                cap += L.sep + L.t("结点有 \(n.keys.count) 个关键字，超过上限 \(maxKeys)，要分裂", "the node has \(n.keys.count) keys, more than the limit \(maxKeys): split it")
            }
            emit(cap)
            while n.keys.count > maxKeys { n = split(n) }
        }

        /// 分裂 n，返回它的父结点（父结点可能因此也超了）。
        private func split(_ n: MNode) -> MNode {
            begin()
            let p = parent(of: n)
            let right: MNode
            var cap: String
            if plus {
                let leftCount = (m + 2) / 2          // ⌈(m+1)/2⌉
                let mid = n.keys[leftCount - 1]
                act("split T \(nodeRef(n)) at \(mid.v) copy")
                right = MNode(Array(n.keys[leftCount...]), n.leaf ? [] : Array(n.kids[leftCount...]))
                n.keys = Array(n.keys[..<leftCount])
                if !n.leaf { n.kids = Array(n.kids[..<leftCount]) }
                cap = L.t("分裂：前 ⌈(m+1)/2⌉ = \(leftCount) 个 \(n.text) 留在原结点，其余 \(right.text) 成为新结点",
                          "Split: the first ⌈(m+1)/2⌉ = \(leftCount) keys \(n.text) stay, the rest \(right.text) form a new node")
                let up = MKey(mid.v)
                if let (pp, i) = p {
                    pp.keys.insert(up, at: i)
                    pp.kids.insert(right, at: i + 1)
                    cap += L.sep + L.t("父结点加一条索引 \(mid.v)（左半边的最大值），变成 \(pp.text)", "the parent gets the index \(mid.v) (the left half's largest), now \(pp.text)")
                } else {
                    let top = MKey(right.keys.last!.v)
                    root = MNode([up, top], [n, right])
                    cap += L.sep + L.t("没有父结点：新建根 \(root!.text)（两半各自的最大值），树长高一层", "no parent: a new root \(root!.text) (each half's largest), the tree grows one level")
                }
                if n.leaf { cap += L.sep + L.t("叶子链接上新结点", "the leaf chain links the new node in") }
            } else {
                let idx = (m + 1) / 2 - 1            // 第 ⌈m/2⌉ 个关键字
                let mid = n.keys[idx]
                act("split T \(nodeRef(n)) at \(mid.v)")
                right = MNode(Array(n.keys[(idx + 1)...]), n.leaf ? [] : Array(n.kids[(idx + 1)...]))
                n.keys = Array(n.keys[..<idx])
                if !n.leaf { n.kids = Array(n.kids[...idx]) }
                cap = L.t("从第 ⌈m/2⌉ = \(idx + 1) 个关键字 \(mid.v) 处分裂：\(n.text) 留在原结点，\(right.text) 成为新结点",
                          "Split at key ⌈m/2⌉ = \(idx + 1), \(mid.v): \(n.text) stays, \(right.text) forms a new node")
                if let (pp, i) = p {
                    pp.keys.insert(mid, at: i)
                    pp.kids.insert(right, at: i + 1)
                    cap += L.sep + L.t("\(mid.v) 上升到父结点，父结点变成 \(pp.text)", "\(mid.v) moves up into the parent, now \(pp.text)")
                } else {
                    root = MNode([mid], [n, right])
                    cap += L.sep + L.t("没有父结点：\(mid.v) 成为新的根，树长高一层", "no parent: \(mid.v) becomes the new root, the tree grows one level")
                }
                mark(mid, "active")
            }
            let up = p?.0 ?? root!
            if up.keys.count > maxKeys {
                mark(up, "wrong")
                cap += L.sep + L.t("父结点有 \(up.keys.count) 个关键字，也超过上限 \(maxKeys)，继续分裂", "the parent has \(up.keys.count) keys, also over \(maxKeys): split it too")
            }
            emit(cap)
            return up
        }

        // MARK: 删除（只有 B 树）

        public func delete(_ k: Int) {
            begin()
            var n = root!
            var why: [String] = []
            while true {
                let s = bStep(n, k)
                if s.hit != nil { break }
                why.append(s.why)
                mark(n, "active")
                n = n.kids[s.child]
            }
            let key = n.keys.first { $0.v == k }!
            mark(key, "wrong")
            emit(L.t("删除 \(k)：", "Delete \(k): ") + (why.isEmpty ? "" : why.joined(separator: L.sep) + L.sep) + L.t("在 \(n.text) 里找到 \(k)", "found \(k) in \(n.text)"))

            if !n.leaf {
                // 非叶结点：用直接前驱（左子树里最大的）或直接后继（右子树里最小的）替换，转成删叶结点里的关键字
                begin()
                let i = n.keys.firstIndex { $0 === key }!
                var x = n.kids[useSucc ? i + 1 : i]
                while !x.leaf { x = useSucc ? x.kids.first! : x.kids.last! }
                let sub = useSucc ? x.keys.first! : x.keys.last!
                act("swap T[\(k)] T[\(sub.v)]")
                let j = x.keys.firstIndex { $0 === sub }!
                n.keys[i] = sub
                x.keys[j] = key
                mark(key, "wrong")
                mark(sub, "active")
                emit(L.t("\(k) 在非叶结点：用", "\(k) is in a branch node: swap it with ")
                     + (useSucc ? L.t("直接后继 \(sub.v)（右子树里最小的：先往右一步，再一路向左）", "its successor \(sub.v) (smallest in the right subtree: one step right, then left all the way)")
                                : L.t("直接前驱 \(sub.v)（左子树里最大的：先往左一步，再一路向右）", "its predecessor \(sub.v) (largest in the left subtree: one step left, then right all the way)"))
                     + L.t("替换，转成删除叶结点里的 \(k)", ", so we delete \(k) from a leaf instead"))
                n = x
            }

            begin()
            act("remove T \(k)")
            n.keys.removeAll { $0 === key }
            var cap = L.t("从叶结点删去 \(k)，剩 \(n.text)", "Remove \(k) from the leaf, leaving \(n.text)")
            if n === root {
                if n.keys.isEmpty { root = nil; cap += L.sep + L.t("树空了", "the tree is now empty") }
                emit(cap)
                return
            }
            if n.keys.count >= minKeys {
                cap += L.sep + L.t("还有 \(n.keys.count) 个 ≥ ⌈m/2⌉−1 = \(minKeys)，不用调整", "\(n.keys.count) key(s) ≥ ⌈m/2⌉−1 = \(minKeys), nothing to fix")
                emit(cap)
                return
            }
            mark(n, "wrong")
            cap += L.sep + L.t("只剩 \(n.keys.count) 个，少于 ⌈m/2⌉−1 = \(minKeys)，要调整", "only \(n.keys.count) key(s), fewer than ⌈m/2⌉−1 = \(minKeys): fix it")
            emit(cap)
            fix(n)
        }

        /// 结点 n 关键字不够：兄弟够借就借（先看右兄弟），都不够就与兄弟合并，父结点因此不够时继续往上。
        private func fix(_ start: MNode) {
            var n = start
            while n !== root, n.keys.count < minKeys, let (p, i) = parent(of: n) {
                begin()
                let left = i > 0 ? p.kids[i - 1] : nil
                let right = i < p.kids.count - 1 ? p.kids[i + 1] : nil
                if let r = right, r.keys.count > minKeys {
                    let sep = p.keys[i], up = r.keys[0]
                    act("borrow T \(nodeRef(n)) right")
                    n.keys.append(sep)
                    p.keys[i] = r.keys.removeFirst()
                    if !r.leaf { n.kids.append(r.kids.removeFirst()) }
                    mark(sep, "active")
                    mark(up, "active")
                    emit(L.t("右兄弟有 \(r.keys.count + 1) 个关键字 > \(minKeys)，够借：父结点里的 \(sep.v) 下移到本结点，右兄弟最小的 \(up.v) 上移到父结点",
                             "The right sibling has \(r.keys.count + 1) keys > \(minKeys), so borrow: \(sep.v) comes down from the parent, the sibling's smallest \(up.v) goes up")
                         + (r.leaf ? "" : L.t("，右兄弟最左的子树改挂到本结点", ", and the sibling's leftmost subtree moves over")))
                    return
                }
                if let l = left, l.keys.count > minKeys {
                    let sep = p.keys[i - 1], up = l.keys.last!
                    act("borrow T \(nodeRef(n)) left")
                    n.keys.insert(sep, at: 0)
                    p.keys[i - 1] = l.keys.removeLast()
                    if !l.leaf { n.kids.insert(l.kids.removeLast(), at: 0) }
                    mark(sep, "active")
                    mark(up, "active")
                    emit(L.t("左兄弟有 \(l.keys.count + 1) 个关键字 > \(minKeys)，够借：父结点里的 \(sep.v) 下移到本结点，左兄弟最大的 \(up.v) 上移到父结点",
                             "The left sibling has \(l.keys.count + 1) keys > \(minKeys), so borrow: \(sep.v) comes down from the parent, the sibling's largest \(up.v) goes up")
                         + (l.leaf ? "" : L.t("，左兄弟最右的子树改挂到本结点", ", and the sibling's rightmost subtree moves over")))
                    return
                }
                // 借不了：与右兄弟（没有就与左兄弟）合并，父结点里夹在中间的关键字下移
                let (a, b, s) = right != nil ? (n, right!, i) : (left!, n, i - 1)
                let sep = p.keys[s]
                act("merge T \(nodeRef(a)) \(nodeRef(b))")
                a.keys += [sep] + b.keys
                a.kids += b.kids
                p.keys.remove(at: s)
                p.kids.remove(at: s + 1)
                mark(sep, "active")
                var cap = L.t("兄弟结点都只有 \(minKeys) 个关键字，借不了 → 与\(right != nil ? "右" : "左")兄弟合并：父结点里的 \(sep.v) 下移，合成 \(a.text)",
                              "No sibling can lend (each has only \(minKeys)) → merge with the \(right != nil ? "right" : "left") sibling: \(sep.v) comes down from the parent, giving \(a.text)")
                if p === root && p.keys.isEmpty {
                    root = a
                    cap += L.sep + L.t("根被拿空，合并后的结点成为新根，树变矮一层", "the root is now empty, the merged node becomes the root and the tree loses a level")
                    emit(cap)
                    return
                }
                if p !== root && p.keys.count < minKeys {
                    mark(p, "wrong")
                    cap += L.sep + L.t("父结点只剩 \(p.keys.count) 个，也要调整", "the parent is left with \(p.keys.count), fix it too")
                }
                emit(cap)
                n = p
            }
        }

        public func finish() {
            begin()
            if !acts.isEmpty {
                let h = root == nil ? 0 : depth(of: leaves()[0]) + 1
                emit(L.t("完成：树高 \(h)", "Done: height \(h)"))
            }
        }
    }
}
