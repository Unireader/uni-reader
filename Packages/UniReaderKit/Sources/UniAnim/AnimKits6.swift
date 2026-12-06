import Foundation

// 套件第六批（2026-11-30，`ANIM-BLOCK-PLAN.md §16`）：会旋转的查找树。
// `bst` 二叉排序树插入 / 删除；`avl` 平衡二叉树插入 / 删除（结点右上角写平衡因子，逐步讲失衡、类型判断、每一次旋转、子树高度）；
// `rbt` 红黑树插入（叔结点红 → 变色上移，叔结点黑 → LL / RR / LR / RL 旋转 + 变色）。
// 做法：套件里自带一份二叉树模型，按算法推演，同时写出对应的 anim 动作（insert / rotate / swap / splice / label / color / mark / move），
// 模型与画面一一对应。规矩同 `AnimKits.swift`；生成的文字与安卓 `AnimKits6.kt` 逐字相同（跨端向量）。

extension AnimKits {
    public static let names6 = ["bst", "avl", "rbt"]

    public static func generate6(_ name: String, _ a: inout Args, _ L: Words) throws -> Kit? {
        switch name {
        case "bst", "avl", "rbt": return try searchTreeKit(name, &a, L)
        default: return nil
        }
    }

    // MARK: - 模型

    public final class BNode {
        public var key: Int
        public var left: BNode?
        public var right: BNode?
        public var red = false
        public init(_ key: Int) { self.key = key }
    }

    public final class BTree {
        public var root: BNode?

        public func find(_ k: Int) -> BNode? {
            var n = root
            while let c = n { if k == c.key { return c }; n = k < c.key ? c.left : c.right }
            return nil
        }

        public func parent(of x: BNode) -> BNode? {
            var n = root, p: BNode? = nil
            while let c = n, c !== x { p = c; n = x.key < c.key ? c.left : c.right }
            return n == nil ? nil : p
        }

        public func height(_ n: BNode?) -> Int { n.map { 1 + max(height($0.left), height($0.right)) } ?? 0 }
        public func bf(_ n: BNode) -> Int { height(n.left) - height(n.right) }

        public func inorder() -> [BNode] {
            var out: [BNode] = []
            func walk(_ n: BNode?) { guard let n else { return }; walk(n.left); out.append(n); walk(n.right) }
            walk(root)
            return out
        }

        /// 把 `old` 在父结点（或根）上的位置换成 `new`。
        public func replace(_ old: BNode, with new: BNode?) {
            if let p = parent(of: old) {
                if p.left === old { p.left = new } else { p.right = new }
            } else {
                root = new
            }
        }

        /// 左旋：右孩子 y 上来，y 的左子树挂到 x 的右边。返回 y。
        @discardableResult public func rotateLeft(_ x: BNode) -> BNode {
            let y = x.right!
            replace(x, with: y)
            x.right = y.left
            y.left = x
            return y
        }

        @discardableResult public func rotateRight(_ x: BNode) -> BNode {
            let y = x.left!
            replace(x, with: y)
            x.left = y.right
            y.right = x
            return y
        }

        /// 二叉排序树插入：返回比较路径（不含新结点）与新结点。
        public func insert(_ k: Int) -> (path: [BNode], node: BNode) {
            let node = BNode(k)
            var path: [BNode] = []
            var n = root
            while let c = n { path.append(c); n = k < c.key ? c.left : c.right }
            if let p = path.last { if k < p.key { p.left = node } else { p.right = node } } else { root = node }
            return (path, node)
        }

        public func decl() -> String? {
            func d(_ n: BNode) -> String {
                if n.left == nil && n.right == nil { return "\(n.key)" }
                return "(\(n.key) " + (n.left.map(d) ?? "_") + (n.right.map { " " + d($0) } ?? "") + ")"
            }
            return root.map(d)
        }
    }

    // MARK: - 套件

    private static func searchTreeKit(_ kind: String, _ a: inout Args, _ L: Words) throws -> Kit {
        let usage: String
        switch kind {
        case "avl": usage = "usage: kit avl insert=[50, 30, 40] [delete=[…]] [init=[…]] [replace=succ|pred]"
        case "rbt": usage = "usage: kit rbt insert=[10, 20, 30] [init=[…]]"
        default: usage = "usage: kit bst insert=[50, 30, 70] [delete=[…]] [init=[…]] [replace=succ|pred]"
        }
        func ints(_ k: String) throws -> [Int] {
            guard let s = a.string(k) else { return [] }
            var out: [Int] = []
            for part in s.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).components(separatedBy: ",") {
                let t = part.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { continue }
                guard let v = Int(t), (-999...999).contains(v) else { throw AnimParseError("\(k)= takes whole numbers in -999…999, like 50,30,40") }
                out.append(v)
            }
            return out
        }
        let initial = try ints("init"), inserts = try ints("insert")
        let deletes = kind == "rbt" ? [] : try ints("delete")
        let usePred = kind == "rbt" ? false : try choice(&a, "replace", ["succ", "pred"], default: "succ") == "pred"
        try a.checkUnused(kind == "rbt" ? ["insert", "init", "lang"] : ["insert", "delete", "init", "replace", "lang"])
        guard !inserts.isEmpty || !deletes.isEmpty else { throw AnimParseError(usage) }
        var present = Set<Int>()
        for k in initial + inserts {
            guard present.insert(k).inserted else { throw AnimParseError("\(k) appears twice: keys must be different") }
        }
        guard present.count <= 15 else { throw AnimParseError("\(kind): at most 15 keys in the tree") }
        for k in deletes {
            guard present.remove(k) != nil else { throw AnimParseError("delete \(k): \(k) is not in the tree") }
        }

        let g = TreeKitGen(kind: kind, L: L, usePred: usePred)
        for k in initial { g.silentInsert(k) }
        g.declare()
        for k in inserts { g.insert(k) }
        for k in deletes { g.delete(k) }
        g.finish()

        let title: String
        let ops = (inserts.isEmpty ? [] : [L.t("插入 ", "insert ") + inserts.map(String.init).joined(separator: L.listSep)])
            + (deletes.isEmpty ? [] : [L.t("删除 ", "delete ") + deletes.map(String.init).joined(separator: L.listSep)])
        switch kind {
        case "avl": title = L.t("平衡二叉树（AVL）：", "AVL tree: ") + ops.joined(separator: L.sep)
        case "rbt": title = L.t("红黑树：", "Red-black tree: ") + ops.joined(separator: L.sep)
        default: title = L.t("二叉排序树：", "Binary search tree: ") + ops.joined(separator: L.sep)
        }
        return Kit(title: title, lines: g.lines)
    }

    /// 推演 + 写 anim 文字。每一步开头取消上一步的标色；结点小字（平衡因子）只写变了的。
    public final class TreeKitGen {
        public let kind: String
        public let L: Words
        public let usePred: Bool
        public let t = BTree()
        public var lines: [String] = []
        private var acts: [String] = []
        private var marked = Set<Int>()
        private var shownLabel: [Int: String] = [:]
        private var shownRed: [Int: Bool] = [:]
        private var pointers: [String: Int] = [:]
        private let pointerNames: [String]
        public var avl: Bool { kind == "avl" }
        public var rbt: Bool { kind == "rbt" }

        public init(kind: String, L: Words, usePred: Bool) {
            self.kind = kind
            self.L = L
            self.usePred = usePred
            pointerNames = kind == "avl" ? ["A", "B", "C"] : kind == "rbt" ? ["z", "p", "u", "g"] : []
        }

        // MARK: 输出

        public func declare() {
            lines.append("tree T" + (t.decl().map { " = " + $0 } ?? ""))
            for p in pointerNames { lines.append("pointer \(p)") }
            for n in t.inorder() {
                if avl { lines.append("label T[\(n.key)] \(q(String(t.bf(n))))"); shownLabel[n.key] = String(t.bf(n)) }
                if rbt { lines.append("color T[\(n.key)] \(n.red ? "red" : "black")"); shownRed[n.key] = n.red }
            }
        }

        /// 新的一步开始：取消上一步的标色（结点还在的）。在改模型之前调。
        private func begin() {
            for k in marked.sorted() where t.find(k) != nil { acts.append("unmark T[\(k)]") }
            marked = []
        }

        private func mark(_ n: BNode, _ tone: String) { acts.append("mark T[\(n.key)] \(tone)"); marked.insert(n.key) }

        private func point(_ p: String, _ n: BNode?) {
            if let n {
                guard pointers[p] != n.key else { return }
                acts.append("move \(p) -> T[\(n.key)]"); pointers[p] = n.key
            } else if pointers[p] != nil {
                acts.append("move \(p) -> null"); pointers[p] = nil
            }
        }

        private func clearPointers() { for p in pointerNames { point(p, nil) } }

        private func emit(_ caption: String) {
            lines += ["step " + caption.replacingOccurrences(of: "#", with: "＃")] + acts.map { "  " + $0 }
            acts = []
        }

        /// 平衡因子标签：只写变了的；返回变了的「结点: 旧→新」（不含新结点）。
        @discardableResult private func syncLabels() -> [String] {
            guard avl else { return [] }
            var depth: [Int: Int] = [:]
            func walk(_ n: BNode?, _ d: Int) { guard let n else { return }; depth[n.key] = d; walk(n.left, d + 1); walk(n.right, d + 1) }
            walk(t.root, 0)
            var changed: [(depth: Int, text: String)] = []
            for n in t.inorder() {
                let v = String(t.bf(n))
                if shownLabel[n.key] != v {
                    if let old = shownLabel[n.key] { changed.append((depth[n.key]!, "\(n.key): \(old)→\(v)")) }
                    acts.append("label T[\(n.key)] \(q(v))")
                    shownLabel[n.key] = v
                }
            }
            // 自下而上：深的在前（同深度按中序）
            return changed.enumerated().sorted { ($0.element.depth, -$0.offset) > ($1.element.depth, -$1.offset) }.map(\.element.text)
        }

        private func color(_ n: BNode, red: Bool) {
            n.red = red
            if shownRed[n.key] != red { acts.append("color T[\(n.key)] \(red ? "red" : "black")"); shownRed[n.key] = red }
        }

        private func side(_ left: Bool) -> String { left ? L.t("左", "left") : L.t("右", "right") }

        /// 比较路径的说明：`50 < 60，往左；…`。
        private func pathText(_ k: Int, _ path: [BNode]) -> String {
            path.map { c in
                k < c.key ? L.t("\(k) < \(c.key)，往左", "\(k) < \(c.key): go left") : L.t("\(k) > \(c.key)，往右", "\(k) > \(c.key): go right")
            }.joined(separator: L.sep)
        }

        // MARK: 初始树（不出步骤）

        public func silentInsert(_ k: Int) {
            let (_, node) = t.insert(k)
            if avl {
                var cur = t.parent(of: node)
                while let c = cur {
                    if abs(t.bf(c)) > 1 { cur = t.parent(of: silentRotate(c)) } else { cur = t.parent(of: c) }
                }
            }
            if rbt {
                node.red = true
                var z = node
                while let p = t.parent(of: z), p.red, let g = t.parent(of: p) {
                    let pLeft = g.left === p
                    let u = pLeft ? g.right : g.left
                    if let u, u.red { p.red = false; u.red = false; g.red = true; z = g; continue }
                    var pp = p
                    if pLeft && p.right === z { t.rotateLeft(p); pp = z } else if !pLeft && p.left === z { t.rotateRight(p); pp = z }
                    if pLeft { t.rotateRight(g) } else { t.rotateLeft(g) }
                    pp.red = false; g.red = true
                    break
                }
                t.root?.red = false
            }
        }

        private func silentRotate(_ a: BNode) -> BNode {
            let bLeft = t.bf(a) > 0
            let b = bLeft ? a.left! : a.right!
            if bLeft && t.bf(b) < 0 { t.rotateLeft(b) }
            if !bLeft && t.bf(b) > 0 { t.rotateRight(b) }
            return bLeft ? t.rotateRight(a) : t.rotateLeft(a)
        }

        // MARK: 插入

        public func insert(_ k: Int) {
            begin()
            clearPointers()
            let (path, node) = t.insert(k)
            for c in path { mark(c, "active") }
            if let p = path.last {
                acts.append("insert T \(k) under \(p.key) \(k < p.key ? "left" : "right")")
            } else {
                acts.append("insert T \(k)")
            }
            var cap: String
            if let p = path.last {
                cap = L.t("插入 \(k)：", "Insert \(k): ") + pathText(k, path) + L.sep
                    + L.t("\(p.key) 的\(side(k < p.key))子树为空 → 插为 \(p.key) 的\(side(k < p.key))孩子", "\(p.key) has no \(side(k < p.key)) child → insert as its \(side(k < p.key)) child")
            } else {
                cap = L.t("插入 \(k)：树为空，\(k) 作根", "Insert \(k): the tree is empty, \(k) becomes the root")
            }
            if avl {
                acts.append("label T[\(k)] \"0\""); shownLabel[k] = "0"
                cap += L.sep + L.t("新结点的平衡因子为 0", "a new node has balance factor 0")
            }
            if rbt {
                node.red = true
                acts.append("color T[\(k)] red"); shownRed[k] = true
                cap += L.sep + L.t("新结点染红（不改变任何路径上的黑结点数）", "color it red (black-heights stay the same)")
                point("z", node)
            }
            emit(cap)
            if avl { avlFix(from: t.parent(of: node), inserting: true) }
            if rbt { rbFix(node) }
        }

        // MARK: 删除（bst / avl）

        public func delete(_ k: Int) {
            begin()
            clearPointers()
            var path: [BNode] = []
            var n = t.root
            while let c = n, c.key != k { path.append(c); n = k < c.key ? c.left : c.right }
            let z = n!
            for c in path { mark(c, "active") }
            mark(z, "wrong")
            let found = path.isEmpty ? L.t("\(k) 就是根", "\(k) is the root") : pathText(k, path) + L.sep + L.t("找到 \(k)", "found \(k)")
            emit(L.t("删除 \(k)：", "Delete \(k): ") + found)

            var removedParent: BNode?
            begin()
            if z.left != nil && z.right != nil {
                // 两棵子树：直接后继（右子树一路向左）或直接前驱（左子树一路向右）替代
                var s = usePred ? z.left! : z.right!
                var walk = [s]
                while let next = usePred ? s.right : s.left { s = next; walk.append(next) }
                mark(z, "wrong")
                for w in walk { mark(w, "active") }
                mark(s, "done")
                let how = usePred
                    ? L.t("直接前驱 \(s.key)（左子树里最大的：先往左一步，再一路向右）", "its in-order predecessor \(s.key) (largest in the left subtree: one step left, then right all the way)")
                    : L.t("直接后继 \(s.key)（右子树里最小的：先往右一步，再一路向左）", "its in-order successor \(s.key) (smallest in the right subtree: one step right, then left all the way)")
                emit(L.t("\(k) 左右子树都有：用", "\(k) has two children: replace it with ") + how + L.t("替代它", ""))
                begin()
                mark(z, "wrong"); mark(s, "done")
                acts.append("swap T[\(k)] T[\(s.key)]")
                emit(L.t("\(s.key) 换到 \(k) 的位置（中序序列不变）；\(k) 换到 \(s.key) 原来的位置，那里最多只有一棵子树",
                         "\(s.key) takes \(k)'s place (in-order sequence unchanged); \(k) moves to \(s.key)'s old spot, which has at most one child"))
                // 模型里同样交换两个值，再把 s 那个结点（现在装着 k）摘掉、它的孩子顶上
                begin()
                let sParent = t.parent(of: s)!
                let sChild = usePred ? s.left : s.right
                let sKey = s.key
                s.key = k; z.key = sKey
                if sParent.left === s { sParent.left = sChild } else { sParent.right = sChild }
                let lk = shownLabel[k]; shownLabel[k] = shownLabel[sKey]; shownLabel[sKey] = lk
                let rk = shownRed[k]; shownRed[k] = shownRed[sKey]; shownRed[sKey] = rk
                acts.append("splice T \(k)")
                shownLabel[k] = nil; shownRed[k] = nil
                removedParent = sParent
                let rest = sChild.map { L.t("它的孩子 \($0.key) 顶上来", "its child \($0.key) moves up") } ?? L.t("它是叶结点，直接删去", "it is a leaf, just drop it")
                emit(L.t("删去 \(k) 现在所在的结点：", "Remove the node now holding \(k): ") + rest)
            } else {
                let child = z.left ?? z.right
                removedParent = t.parent(of: z)
                t.replace(z, with: child)
                acts.append("splice T \(k)")
                shownLabel[k] = nil
                if let c = child {
                    emit(L.t("\(k) 只有\(side(z.left != nil))子树：让孩子 \(c.key) 顶替它的位置", "\(k) has only a \(side(z.left != nil)) child: \(c.key) takes its place"))
                } else {
                    emit(L.t("\(k) 是叶结点：直接删去", "\(k) is a leaf: just remove it"))
                }
            }
            if avl { avlFix(from: removedParent, inserting: false) }
        }

        // MARK: AVL 调整

        /// 从 `start` 往上：先更新平衡因子，遇到失衡的结点就旋转；插入调整一次就结束，删除可能一路向上。
        private func avlFix(from start: BNode?, inserting: Bool) {
            guard let start else {
                if t.root != nil || !inserting {
                    begin()
                    let changed = syncLabels()
                    if !changed.isEmpty { emit(L.t("更新平衡因子：", "Update balance factors: ") + changed.joined(separator: L.listSep)) }
                }
                return
            }
            begin()
            let changed = syncLabels()
            var unbalanced: BNode?
            var c: BNode? = start
            while let x = c { if abs(t.bf(x)) > 1 { unbalanced = x; break }; c = t.parent(of: x) }
            let rule = L.t("（平衡因子 = 左子树高 − 右子树高）", " (balance factor = left height − right height)")
            var cap = (inserting ? L.t("沿插入路径自下而上更新平衡因子", "Update balance factors bottom-up along the path")
                                 : L.t("从删除位置往上更新平衡因子", "Update balance factors upward from where the node was removed")) + rule
            cap += (L.zh ? "：" : ": ") + (changed.isEmpty ? L.t("都没变", "none changed") : changed.joined(separator: L.listSep))
            if let a = unbalanced {
                mark(a, "wrong")
                cap += L.sep + L.t("\(a.key) 的平衡因子是 \(t.bf(a))，失衡：以 \(a.key) 为根的是最小不平衡子树", "\(a.key) has balance factor \(t.bf(a)): unbalanced, the subtree rooted at \(a.key) is the minimal unbalanced subtree")
            } else {
                cap += L.sep + L.t("每个结点都在 −1～1 之间，仍然平衡", "every node is within −1…1: still balanced")
            }
            emit(cap)
            guard var a = unbalanced else { return }
            while true {
                let top = rebalance(a, inserting: inserting)
                guard !inserting else { return }
                // 删除：子树变矮了，祖先可能接着失衡
                var c = t.parent(of: top)
                var next: BNode?
                while let x = c { if abs(t.bf(x)) > 1 { next = x; break }; c = t.parent(of: x) }
                guard let n = next else { return }
                begin()
                mark(n, "wrong")
                emit(L.t("继续往上检查：\(n.key) 的平衡因子是 \(t.bf(n))，又失衡了，接着调整", "Keep checking upward: \(n.key) has balance factor \(t.bf(n)), unbalanced again"))
                a = n
            }
        }

        /// 以 a 为根的最小不平衡子树：判类型、逐次旋转、更新平衡因子。返回调整后子树的根。
        private func rebalance(_ a: BNode, inserting: Bool) -> BNode {
            let before = t.height(a)
            let bLeft = t.bf(a) > 0
            let b = bLeft ? a.left! : a.right!
            let bfB = t.bf(b)
            let double = bLeft ? bfB < 0 : bfB > 0
            let cLeft = double ? !bLeft : bLeft
            let c = cLeft ? b.left : b.right
            let type = (bLeft ? "L" : "R") + (cLeft ? "L" : "R")
            let name: String
            switch type {
            case "LL": name = L.t("LL 型：右单旋转", "LL case: single right rotation")
            case "RR": name = L.t("RR 型：左单旋转", "RR case: single left rotation")
            case "LR": name = L.t("LR 型：先左旋后右旋", "LR case: left rotation, then right rotation")
            default: name = L.t("RL 型：先右旋后左旋", "RL case: right rotation, then left rotation")
            }

            // 1. 判类型
            begin()
            point("A", a); point("B", b); point("C", c)
            mark(a, "wrong"); mark(b, "active"); if let c { mark(c, "active") }
            var why: String
            if inserting {
                why = L.t("新结点插在 A(\(a.key)) 的\(side(bLeft))孩子 B(\(b.key)) 的\(side(cLeft))子树里", "The new node went into the \(side(cLeft)) subtree of B(\(b.key)), the \(side(bLeft)) child of A(\(a.key))")
            } else {
                why = L.t("A(\(a.key)) 的\(side(bLeft))子树比\(side(!bLeft))子树高 2 → B = \(side(bLeft))孩子 \(b.key)", "A(\(a.key))'s \(side(bLeft)) subtree is 2 taller → B = its \(side(bLeft)) child \(b.key)")
                why += L.sep + (bfB == 0
                    ? L.t("B 的两棵子树一样高，按单旋转处理", "B's subtrees are equally tall: use a single rotation")
                    : L.t("B 的\(side(cLeft))子树更高", "B's \(side(cLeft)) subtree is taller"))
            }
            emit(why + " → " + name)

            // 2. 旋转
            var top: BNode
            if double {
                begin()
                mark(a, "wrong"); mark(b, "active"); mark(c!, "active")
                let inner = cLeft ? c!.right : c!.left   // C 靠 B 那一侧的子树：旋转后挂到 B 上
                if let inner { acts.append("mark T[\(inner.key)] new") }
                if cLeft { t.rotateRight(b) } else { t.rotateLeft(b) }
                acts.append("rotate T \(b.key) \(cLeft ? "right" : "left")")
                let hang = inner.map { L.t("C 原来的\(side(!cLeft))子树（\($0.key)）改挂为 B 的\(side(cLeft))子树", "C's old \(side(!cLeft)) subtree (\($0.key)) becomes B's \(side(cLeft)) subtree") }
                    ?? L.t("C 没有\(side(!cLeft))子树，B 的\(side(cLeft))子树变空", "C has no \(side(!cLeft)) subtree, so B's \(side(cLeft)) becomes empty")
                emit(L.t("第一次：以 B(\(b.key)) 为轴\(cLeft ? "右" : "左")旋，C(\(c!.key)) 上升为 A 的\(side(bLeft))孩子，B 降为 C 的\(side(bLeft))孩子", "First: rotate \(cLeft ? "right" : "left") at B(\(b.key)); C(\(c!.key)) moves up as A's \(side(bLeft)) child, B becomes C's \(side(bLeft)) child")
                     + L.sep + hang + L.sep + L.t("现在变成了 \(bLeft ? "LL" : "RR") 型", "now it is the \(bLeft ? "LL" : "RR") case"))
            }
            let mid = double ? c! : b      // 第二次（或唯一一次）旋转后上来的结点
            begin()
            mark(a, "wrong"); mark(b, "active"); if let c { mark(c, "active") }
            let inner2 = bLeft ? mid.right : mid.left
            if let inner2 { acts.append("mark T[\(inner2.key)] new") }
            top = bLeft ? t.rotateRight(a) : t.rotateLeft(a)
            acts.append("rotate T \(a.key) \(bLeft ? "right" : "left")")
            let label = double ? "C" : "B"
            let hang2 = inner2.map { L.t("\(label) 原来的\(side(!bLeft))子树（\($0.key)）改挂为 A 的\(side(bLeft))子树（比 \(mid.key) \(bLeft ? "大" : "小")、比 \(a.key) \(bLeft ? "小" : "大")，位置正好）",
                                         "\(label)'s old \(side(!bLeft)) subtree (\($0.key)) becomes A's \(side(bLeft)) subtree (it lies between \(mid.key) and \(a.key))") }
                ?? L.t("\(label) 没有\(side(!bLeft))子树，A 的\(side(bLeft))子树变空", "\(label) has no \(side(!bLeft)) subtree, so A's \(side(bLeft)) becomes empty")
            emit((double ? L.t("第二次：", "Second: r") : L.t("", "R"))
                 + L.t("以 A(\(a.key)) 为轴\(bLeft ? "右" : "左")旋，\(label)(\(mid.key)) 上升为这棵子树的根，A 降为 \(label) 的\(side(!bLeft))孩子", "otate \(bLeft ? "right" : "left") at A(\(a.key)); \(label)(\(mid.key)) becomes the subtree's root, A becomes its \(side(!bLeft)) child")
                 + L.sep + hang2)

            // 3. 完成
            begin()
            clearPointers()
            let changed = syncLabels()
            mark(top, "done")
            let after = t.height(top)
            var cap = L.t("旋转完成，更新平衡因子：", "Rotation done, balance factors: ") + changed.joined(separator: L.listSep)
            if inserting {
                cap += L.sep + L.t("子树高度恢复为插入前的 \(after)，上面的祖先不受影响，调整结束", "the subtree is back to its height before the insert (\(after)), ancestors are unaffected, done")
            } else if after < before {
                var c = t.parent(of: top), more = false
                while let x = c { if abs(t.bf(x)) > 1 { more = true; break }; c = t.parent(of: x) }
                cap += L.sep + L.t("子树高度从 \(before) 降到 \(after)，祖先的平衡因子跟着变", "the subtree's height dropped from \(before) to \(after), so ancestors change too")
                    + L.sep + (more ? L.t("继续往上检查", "keep checking upward") : L.t("往上检查，祖先都仍平衡，调整结束", "checking upward, all ancestors are still balanced; done"))
            } else {
                cap += L.sep + L.t("子树高度仍是 \(after)，祖先不受影响", "the subtree's height is still \(after), ancestors are unaffected")
            }
            emit(cap)
            return top
        }

        // MARK: 红黑树插入调整

        private func rbFix(_ node: BNode) {
            var z = node
            while true {
                guard let p = t.parent(of: z) else {
                    begin()
                    point("z", z)
                    if z.red {
                        color(z, red: false)
                        emit(L.t("z(\(z.key)) 是根：根必须是黑色，染黑；插入结束", "z(\(z.key)) is the root: the root must be black, color it black; done"))
                    } else {
                        emit(L.t("根是黑色，插入结束", "the root is black; done"))
                    }
                    break
                }
                if !p.red {
                    begin()
                    point("p", p)
                    emit(L.t("父结点 p(\(p.key)) 是黑色：没有出现「红红相连」，插入结束", "parent p(\(p.key)) is black: no red-red conflict; done"))
                    break
                }
                let g = t.parent(of: p)!   // p 是红色，所以不是根
                let pLeft = g.left === p
                let u = pLeft ? g.right : g.left
                let uText = u.map { "u(\($0.key))" } ?? "u"
                let uBlack = u == nil ? L.t("叔结点 u 是空结点（空结点算黑色）", "uncle u is empty (empty counts as black)") : L.t("叔结点 \(uText) 是黑色", "uncle \(uText) is black")
                begin()
                point("z", z); point("p", p); point("g", g); point("u", u)
                if let u, u.red {
                    color(p, red: false); color(u, red: false); color(g, red: true)
                    emit(L.t("p(\(p.key)) 与 z 都是红色，违反「红结点的孩子必须是黑色」；叔结点 \(uText) 是红色 → 变色：p、u 染黑，祖父 g(\(g.key)) 染红（黑高不变），把 g 当作新的 z 继续向上检查",
                             "p(\(p.key)) and z are both red; uncle \(uText) is red → recolor: p and u black, grandparent g(\(g.key)) red (black-height unchanged); continue with g as the new z"))
                    z = g
                    continue
                }
                let zLeft = p.left === z
                let type = (pLeft ? "L" : "R") + (zLeft ? "L" : "R")
                var pp = p
                if type == "LR" || type == "RL" {
                    emit(L.t("p(\(p.key)) 与 z 都是红色；\(uBlack) → 要旋转：z 是 p 的\(side(zLeft))孩子、p 是 g 的\(side(pLeft))孩子，\(type) 型",
                             "p(\(p.key)) and z are both red; \(uBlack) → rotate: z is p's \(side(zLeft)) child and p is g's \(side(pLeft)) child, \(type) case"))
                    begin()
                    if pLeft { t.rotateLeft(p) } else { t.rotateRight(p) }
                    acts.append("rotate T \(p.key) \(pLeft ? "left" : "right")")
                    point("z", p); point("p", z)
                    emit(L.t("先以 p(\(p.key)) 为轴\(pLeft ? "左" : "右")旋：z(\(z.key)) 上升到 p 的位置，原来的 p 降为它的孩子；两者对调角色，变成 \(pLeft ? "LL" : "RR") 型",
                             "First rotate \(pLeft ? "left" : "right") at p(\(p.key)): z(\(z.key)) moves up into p's place; swap their roles → \(pLeft ? "LL" : "RR") case"))
                    pp = z
                    z = p
                } else {
                    emit(L.t("p(\(p.key)) 与 z 都是红色；\(uBlack) → 要旋转：z 是 p 的\(side(zLeft))孩子、p 是 g 的\(side(pLeft))孩子，\(type) 型",
                             "p(\(p.key)) and z are both red; \(uBlack) → rotate: z is p's \(side(zLeft)) child and p is g's \(side(pLeft)) child, \(type) case"))
                }
                begin()
                if pLeft { t.rotateRight(g) } else { t.rotateLeft(g) }
                acts.append("rotate T \(g.key) \(pLeft ? "right" : "left")")
                emit(L.t("以祖父 g(\(g.key)) 为轴\(pLeft ? "右" : "左")旋：p(\(pp.key)) 上升为这棵子树的根，g 降为 p 的\(side(!pLeft))孩子", "Rotate \(pLeft ? "right" : "left") at grandparent g(\(g.key)): p(\(pp.key)) becomes the subtree's root, g becomes its \(side(!pLeft)) child"))
                begin()
                color(pp, red: false); color(g, red: true)
                emit(L.t("交换 p 与 g 的颜色：p(\(pp.key)) 染黑、g(\(g.key)) 染红；子树根是黑色，不再有红红相连，插入结束",
                         "Swap the colors of p and g: p(\(pp.key)) black, g(\(g.key)) red; the subtree root is black, no red-red conflict; done"))
                break
            }
        }

        public func finish() {
            begin()
            clearPointers()
            if !acts.isEmpty {
                let keys = t.inorder().map { String($0.key) }
                emit(L.t("完成：中序序列 ", "Done: in-order ") + (keys.isEmpty ? L.t("（空树）", "(empty)") : keys.joined(separator: " ")))
            }
        }
    }
}
