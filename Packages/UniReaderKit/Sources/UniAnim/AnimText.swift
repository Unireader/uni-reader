import Foundation

// 笔记里 ```anim 分步演示块的文字 → 场景描述（方案 `ANIM-BLOCK-PLAN.md`）。
// 只依赖 Foundation（`UniAnim` 模块，模块测试 `AnimTests`）。写法全文在 `AnimText.reference`（MCP 原样给 Agent）。

/// 某一行的问题。行号从 1 起，按块里的文字算（不含围栏行）。
public struct AnimDiagnostic: Equatable {
    public let line: Int
    public let message: String
}

/// 语义颜色状态：不写色值，由画的时候映射到系统动态色。
public enum AnimTone: String, CaseIterable {
    case normal, active, done, wrong, muted, new
}

/// 红黑树结点的颜色（`color T[8] red|black`），与标色 `mark` 互不影响：颜色画成实心底，标色画成外圈。
public enum AnimNodeColor: String {
    case red, black
}

/// 动作的目标：`A`、`A[2]`、`A[1..3]`、`T[8]`（树：按值）、`G[A]` / `G[A-B]`（图：节点 / 边）、`D[1,2]` / `D[0..2,1]`（二维表）、
/// 消息的 `as=` 名字、变量名。方括号里原样记在 `key`，按元素种类到执行时再解释。
public struct AnimTarget: Equatable {
    public let name: String
    public let key: String?

    public init(name: String, key: String? = nil) {
        self.name = name
        self.key = key
    }

    /// `key` 是数字或数字范围时的上下界（数组、序号条、链表下标）。
    public var lower: Int? { key.flatMap(AnimText.parseRange)?.0 }
    public var upper: Int? { key.flatMap(AnimText.parseRange)?.1 }
    public var isRange: Bool { lower != nil }

    /// 二维表：`r,c`、`r1..r2,c1..c2`（任一边可以是单个数）。
    public var gridRange: (rows: ClosedRange<Int>, cols: ClosedRange<Int>)? {
        guard let parts = key?.components(separatedBy: ","), parts.count == 2,
              let r = AnimText.parseRange(parts[0].trimmingCharacters(in: .whitespaces)),
              let c = AnimText.parseRange(parts[1].trimmingCharacters(in: .whitespaces)), r.0 <= r.1, c.0 <= c.1 else { return nil }
        return (r.0...r.1, c.0...c.1)
    }

    public var text: String { key.map { "\(name)[\($0)]" } ?? name }
}

/// 树的括号写法解析结果：`(值 孩子…)`，孩子是值、`_`（空）或子树。
public indirect enum AnimTreeDecl: Equatable {
    case node(String, [AnimTreeDecl?])
}

public struct AnimGraphEdgeDecl: Equatable {
    public let a: String
    public let b: String
    public let directed: Bool
    public let weight: String?
}

public enum AnimGraphLayout: String {
    case circle, layers
}

/// 树 / 分层图往哪边长：`down` 根（第一层）在上，`up` 在下，`right` 在左、往右长，`left` 反过来。
public enum AnimDirection: String {
    case down, up, right, left

    public var horizontal: Bool { self == .right || self == .left }
}

/// 首部格式图（`bits`）的一个字段：占几位；`variable` = 长度可变（虚线框，`*` 写法）。
public struct AnimBitField: Equatable {
    public let name: String
    public let bits: Int
    public let variable: Bool
    public let value: String
}

/// 分组图（`packet`）的一段：名字 + 长度（原样显示；宽度按开头的数字算）。
public struct AnimSegmentDecl: Equatable {
    public let name: String
    public let length: String
}

public enum AnimElementKind: Equatable {
    case lanes([String])
    case seq(lower: Int, upper: Int, window: Int, modulo: Int?, lane: String?)
    case array([String])
    case stack([String])
    case queue([String])
    case variable(String)
    case text(String)
    case list([String])
    case tree(AnimTreeDecl?, dir: AnimDirection)
    /// `ranks` 非空 = 手动分层（`layers=[[…],[…]]`），每层里按写的顺序排。
    case graph(nodes: [String], edges: [AnimGraphEdgeDecl], layout: AnimGraphLayout, dir: AnimDirection, ranks: [[String]])
    case pointer(AnimTarget?)
    case grid(values: [[String]], rowLabels: [String], colLabels: [String])
    /// 竖式（草算纸）：按列对齐的字符，逐步往下写（`write` / `rule` / `arrow` / `label`）。
    case sheet
    /// 首部格式图：每行 `width` 位，字段按位数占格（IP / TCP / UDP 首部、指令格式）。
    case bits(fields: [AnimBitField], width: Int)
    /// 分组（封装）图：横向一条，按段排；`group` 在下方画括号（「IP 数据报」「以太网帧」）。
    case packet([AnimSegmentDecl], unit: String)
    /// B 树 / B+ 树（`ANIM-BLOCK-PLAN.md §17`）：括号写法同 `tree`，结点值里用 `|` 分隔多个关键字；
    /// `order` 只用来标阶数、校验关键字个数；`linked` = 叶子之间画横向链（B+ 树）。
    case btree(AnimTreeDecl?, order: Int?, linked: Bool)
}

public struct AnimElement: Equatable {
    public let name: String
    public let kind: AnimElementKind
    public let line: Int
}

public enum AnimLaneEventKind: String {
    case deliver, discard, buffer, note
}

public enum AnimTimerOp: String {
    case start, stop, expire
}

public enum AnimSide: String {
    case left, right
}

public enum AnimAction: Equatable {
    case mark(AnimTarget, AnimTone)
    case unmark(AnimTarget)
    case set(AnimTarget, String)
    case swap(AnimTarget, AnimTarget)
    case push(String, String)
    case pop(String)
    case enqueue(String, String)
    case dequeue(String)
    case say(String)
    case send(from: String, to: String, label: String, id: String?, lost: Bool, tone: AnimTone?, arriveNext: Bool)
    case slide(String, to: Int?, by: Int?)
    case timer(lane: String, label: String, op: AnimTimerOp)
    case laneEvent(lane: String, label: String, kind: AnimLaneEventKind, tone: AnimTone?)
    /// 链表：在第 i 个位置插入 / 删掉第 i 个；树：插到某节点下（左 / 右 / 末尾）、删掉某节点及其子树。
    case insertAt(String, index: Int, value: String)
    case insertTree(String, value: String, parent: String?, side: AnimSide?)
    /// 链表：`key` 是下标；树：`key` 是节点的值（执行时按元素种类解释）。
    case remove(String, key: String)
    /// 链表改指向：`link L[2] -> L[0]` / `link L[2] -> null`。
    case link(AnimTarget, AnimTarget?)
    case rotate(String, key: String, side: AnimSide)
    /// 树：只删这一个结点（至多一个孩子），孩子顶上它的位置（二叉排序树删除用）。
    case splice(String, key: String)
    /// 树：结点的颜色（红黑树）；nil = 不着色。
    case color(AnimTarget, AnimNodeColor?)
    /// 指针挪到别处（`null` = 不指向任何东西）。
    case move(String, AnimTarget?)
    /// 竖式：从 `S[行,列]` 起逐字写（空格 = 跳过）、行下（或上）画线、某列往下落的箭头、行尾注释。
    case write(AnimTarget, String)
    case rule(AnimTarget, above: Bool)
    case arrow(AnimTarget)
    case label(AnimTarget, String)
    /// 分组图：在 `P[i..j]` 这几段下方画括号并标名字。
    case group(AnimTarget, String)
    /// B 树（§17）：把关键字按大小插进 `into` 所在的结点。
    case insertKey(String, value: String, into: String)
    /// B 树：`key` 所在结点在 `at` 处一分为二，`at` 上升到父结点；`copy` = 408 的 B+ 树写法（`at` 留在左半边、复制一份上去）。
    case split(String, key: String, at: String, copy: Bool)
    /// B 树：`key` 所在结点与右兄弟 `with` 所在结点合并，父结点里夹在中间的关键字降下来（B+ 树则去掉）。
    case merge(String, key: String, with: String)
    /// B 树：`key` 所在结点向左 / 右兄弟借一个关键字（父结点的降下来、兄弟的升上去）。
    case borrow(String, key: String, side: AnimSide)
}

public struct AnimStepDecl: Equatable {
    public let caption: String
    public var actions: [(line: Int, action: AnimAction)]
    public let line: Int

    public static func == (a: AnimStepDecl, b: AnimStepDecl) -> Bool {
        a.caption == b.caption && a.line == b.line && a.actions.map(\.line) == b.actions.map(\.line)
            && a.actions.map(\.action) == b.actions.map(\.action)
    }
}

public struct AnimSceneDecl: Equatable {
    public var title: String?
    public var elements: [AnimElement] = []
    /// 写在第一个 `step` 之前的动作（write / rule / arrow / label / mark / unmark，只对竖式、链表、树、图、二维表）：第 0 步就有的内容。
    public var setup: [AnimStepDecl] = []
    /// 排版：每一行是几个元素名（`row` 声明的横排；其余一个元素一行），按声明顺序。
    public var rows: [[String]] = []
    public var steps: [AnimStepDecl] = []
}

public struct AnimScript: Equatable {
    public var title: String?
    public var scenes: [AnimSceneDecl] = []
    public var errors: [AnimDiagnostic] = []

    /// 步数（含第 0 步初始画面）：各场景里最多的那个。
    public var stepCount: Int { (scenes.map(\.steps.count).max() ?? 0) + 1 }
}

public enum AnimText {
    public static let language = "anim"

    // MARK: - 解析

    public static func parse(_ source: String) -> AnimScript {
        var script = AnimScript()
        var scene: AnimSceneDecl?
        var explicitScenes = false
        var textCounter = 0
        // 套件（`kit …`）先展开成普通文字；展开出来的行都记在 kit 那一行上
        let expanded = AnimKits.expand(source)
        script.errors += expanded.errors
        let lines = expanded.text.components(separatedBy: "\n")

        func error(_ line: Int, _ message: String) {
            script.errors.append(AnimDiagnostic(line: line, message: message))
        }

        func closeScene() {
            if let s = scene { script.scenes.append(s) }
            scene = nil
        }

        for (offset, raw) in lines.enumerated() {
            let lineNo = offset < expanded.lineMap.count ? expanded.lineMap[offset] : offset + 1
            let tokens: [String]
            do {
                tokens = try tokenize(raw)
            } catch let e as AnimParseError {
                error(lineNo, e.message)
                continue
            } catch {
                continue
            }
            guard let head = tokens.first else { continue }
            let keyword = head.lowercased()
            let rest = Array(tokens.dropFirst())

            switch keyword {
            case "title":
                let text = rest.joined(separator: " ")
                if scene == nil && script.scenes.isEmpty { script.title = text } else if scene?.title == nil { scene?.title = text }
                continue
            case "size":
                continue   // 旧草案里的宽高比：现在高度按内容算，接受但不用
            case "scene":
                if scene != nil, !explicitScenes, scene?.elements.isEmpty == false || scene?.steps.isEmpty == false {
                    error(lineNo, "`scene` must come before any element or step (or put everything inside scenes)")
                }
                if explicitScenes || scene != nil { closeScene() }
                explicitScenes = true
                scene = AnimSceneDecl(title: rest.isEmpty ? nil : rest.joined(separator: " "))
                continue
            default:
                break
            }

            if scene == nil { scene = AnimSceneDecl() }

            if keyword == "step" {
                scene!.steps.append(AnimStepDecl(caption: rest.joined(separator: " "), actions: [], line: lineNo))
                continue
            }

            if scene!.steps.isEmpty {
                // 声明区
                do {
                    if ["write", "rule", "arrow", "label", "mark", "unmark", "group", "color"].contains(keyword) {
                        let action = try parseAction(keyword: keyword, rest: rest)
                        if scene!.setup.isEmpty { scene!.setup.append(AnimStepDecl(caption: "", actions: [], line: lineNo)) }
                        scene!.setup[0].actions.append((lineNo, action))
                    } else if keyword == "row" {
                        try declareRow(rest, in: &scene!)
                    } else {
                        let element = try parseElement(keyword: keyword, rest: rest, line: lineNo, textCounter: &textCounter)
                        if scene!.elements.contains(where: { $0.name == element.name }) {
                            throw AnimParseError("“\(element.name)” is already declared")
                        }
                        if case .lanes = element.kind, scene!.elements.contains(where: { if case .lanes = $0.kind { return true }; return false }) {
                            throw AnimParseError("only one `lanes` per scene")
                        }
                        scene!.elements.append(element)
                        if case .pointer = element.kind {
                            // 指针画在它指的东西旁边，不单独占一行
                        } else if case .seq(_, _, _, _, let lane?) = element.kind {
                            guard scene!.elements.contains(where: { if case .lanes(let names) = $0.kind { return names.contains(lane) }; return false }) else {
                                scene!.elements.removeLast()
                                throw AnimParseError("seq at=\(lane): no such lane (declare `lanes` first)")
                            }
                        } else {
                            scene!.rows.append([element.name])
                        }
                    }
                } catch let e as AnimParseError {
                    error(lineNo, e.message)
                } catch {}
            } else {
                do {
                    let action = try parseAction(keyword: keyword, rest: rest)
                    scene!.steps[scene!.steps.count - 1].actions.append((lineNo, action))
                } catch let e as AnimParseError {
                    error(lineNo, e.message)
                } catch {}
            }
        }
        closeScene()
        if script.scenes.isEmpty || script.scenes.allSatisfy({ $0.elements.isEmpty }) {
            script.errors.append(AnimDiagnostic(line: 1, message: "nothing to show: declare at least one element (lanes, seq, array, stack, queue, var, text)"))
        }
        return script
    }

    private static func declareRow(_ names: [String], in scene: inout AnimSceneDecl) throws {
        guard names.count >= 2 else { throw AnimParseError("`row` needs two or more element names") }
        for name in names {
            guard scene.rows.contains(where: { $0 == [name] }) else {
                throw AnimParseError("row: “\(name)” is not a declared element on its own row")
            }
        }
        let first = scene.rows.firstIndex { $0 == [names[0]] }!
        scene.rows.removeAll { $0.count == 1 && names.contains($0[0]) }
        scene.rows.insert(names, at: min(first, scene.rows.count))
    }

    // MARK: 元素

    private static func parseElement(keyword: String, rest: [String], line: Int, textCounter: inout Int) throws -> AnimElement {
        switch keyword {
        case "lanes":
            let names = rest.filter { $0 != "|" }
            guard names.count >= 2 else { throw AnimParseError("`lanes` needs two or more names") }
            guard Set(names).count == names.count else { throw AnimParseError("lane names must differ") }
            return AnimElement(name: "lanes", kind: .lanes(names), line: line)
        case "seq":
            guard rest.count >= 2 else { throw AnimParseError("usage: seq NAME 0..7 window=4 [mod=8] [at=LANE]") }
            let name = try checkedName(rest[0])
            guard let (lo, hi) = parseRange(rest[1]), hi >= lo else { throw AnimParseError("seq range must look like 0..7") }
            guard hi - lo < 64 else { throw AnimParseError("seq: at most 64 numbers") }
            let opts = try options(Array(rest.dropFirst(2)), allowed: ["window", "mod", "at"])
            guard let w = opts["window"].flatMap(Int.init), w >= 1 else { throw AnimParseError("seq needs window=N (N ≥ 1)") }
            var modulo: Int?
            if let m = opts["mod"] {
                guard let v = Int(m), v >= 2 else { throw AnimParseError("mod must be a number ≥ 2") }
                modulo = v
            }
            return AnimElement(name: name, kind: .seq(lower: lo, upper: hi, window: w, modulo: modulo, lane: opts["at"]), line: line)
        case "array", "stack", "queue":
            guard rest.count >= 1 else { throw AnimParseError("usage: \(keyword) NAME = [a, b, c]") }
            let name = try checkedName(rest[0])
            var values: [String] = []
            if rest.count > 1 {
                guard rest[1] == "=" else { throw AnimParseError("usage: \(keyword) NAME = [a, b, c]") }
                values = try parseList(Array(rest.dropFirst(2)).joined(separator: " "))
            }
            guard values.count <= 40 else { throw AnimParseError("\(keyword): at most 40 items") }
            let kind: AnimElementKind = keyword == "array" ? .array(values) : keyword == "stack" ? .stack(values) : .queue(values)
            return AnimElement(name: name, kind: kind, line: line)
        case "var":
            guard rest.count >= 3, rest[1] == "=" else { throw AnimParseError("usage: var NAME = VALUE") }
            return AnimElement(name: try checkedName(rest[0]), kind: .variable(rest.dropFirst(2).joined(separator: " ")), line: line)
        case "text":
            guard !rest.isEmpty else { throw AnimParseError("usage: text \"…\"") }
            textCounter += 1
            return AnimElement(name: "#text\(textCounter)", kind: .text(rest.joined(separator: " ")), line: line)
        case "list":
            guard rest.count >= 1 else { throw AnimParseError("usage: list NAME = a -> b -> c") }
            let name = try checkedName(rest[0])
            var values: [String] = []
            if rest.count > 1 {
                guard rest[1] == "=" else { throw AnimParseError("usage: list NAME = a -> b -> c") }
                let words = Array(rest.dropFirst(2))
                for (i, w) in words.enumerated() {
                    if i % 2 == 1 {
                        guard w == "->" else { throw AnimParseError("list items are joined by ->, like a -> b -> c") }
                    } else {
                        guard w != "->" else { throw AnimParseError("list items are joined by ->, like a -> b -> c") }
                        values.append(w)
                    }
                }
                if words.last == "->" { throw AnimParseError("list ends with ->") }
            }
            guard values.count <= 16 else { throw AnimParseError("list: at most 16 nodes") }
            return AnimElement(name: name, kind: .list(values), line: line)
        case "tree":
            let usage = "usage: tree NAME [dir=down|up|right|left] = (root (left …) (right …))"
            guard rest.count >= 1 else { throw AnimParseError(usage) }
            let name = try checkedName(rest[0])
            let eq = rest.firstIndex(of: "=") ?? rest.count
            let opts = try options(Array(rest[1..<eq]), allowed: ["dir"])
            let dir = try direction(opts["dir"], default: .down)
            var tree: AnimTreeDecl?
            if eq < rest.count {
                tree = try parseTree(rest[(eq + 1)...].joined(separator: " "))
            }
            return AnimElement(name: name, kind: .tree(tree, dir: dir), line: line)
        case "btree":
            let usage = "usage: btree NAME [order=3] [leaves=linked] = (30 (10|20) (40|50))"
            guard rest.count >= 1 else { throw AnimParseError(usage) }
            let name = try checkedName(rest[0])
            let eq = rest.firstIndex(of: "=") ?? rest.count
            let opts = try options(Array(rest[1..<eq]), allowed: ["order", "leaves"])
            var order: Int?
            if let v = opts["order"] {
                guard let n = Int(v), (3...10).contains(n) else { throw AnimParseError("order= takes 3…10") }
                order = n
            }
            if let v = opts["leaves"], v.lowercased() != "linked" { throw AnimParseError("leaves= only takes linked") }
            let linked = opts["leaves"] != nil
            var tree: AnimTreeDecl?
            if eq < rest.count {
                tree = try parseTree(rest[(eq + 1)...].joined(separator: " "))
                try checkBTree(tree, order: order, linked: linked)
            }
            return AnimElement(name: name, kind: .btree(tree, order: order, linked: linked), line: line)
        case "graph":
            let usage = "usage: graph NAME [layout=circle|layers] [dir=right|left|down|up] [layers=[[A], [B, C]]] = A-B:4, B-C, A->C"
            guard rest.count >= 3, let eq = rest.firstIndex(of: "=") else { throw AnimParseError(usage) }
            let name = try checkedName(rest[0])
            // layers=[[…], […]] 里可以有空格：先整段取出来，剩下的照常按 key=value 解析
            var head = rest[1..<eq].joined(separator: " ")
            var ranks: [[String]] = []
            if let r = head.range(of: "layers=[") {
                var depth = 0
                var end = head.endIndex
                var i = head.index(before: r.upperBound)
                while i < head.endIndex {
                    if head[i] == "[" { depth += 1 }
                    if head[i] == "]" { depth -= 1; if depth == 0 { end = head.index(after: i); break } }
                    i = head.index(after: i)
                }
                guard depth == 0 else { throw AnimParseError("layers= looks like [[A], [B, C], [D]]") }
                ranks = try parseNestedList(String(head[head.index(r.lowerBound, offsetBy: 7)..<end]))
                head.removeSubrange(r.lowerBound..<end)
            }
            let words = head.split(whereSeparator: { $0 == " " }).map(String.init)
            let opts = try options(words, allowed: ["layout", "dir"])
            var layout = ranks.isEmpty ? AnimGraphLayout.circle : .layers
            if let l = opts["layout"] {
                guard let v = AnimGraphLayout(rawValue: l.lowercased()) else { throw AnimParseError("layout= takes circle or layers") }
                guard ranks.isEmpty || v == .layers else { throw AnimParseError("layers=[…] needs layout=layers") }
                layout = v
            }
            let dir = try direction(opts["dir"], default: .right)
            if opts["dir"] != nil, layout != .layers { throw AnimParseError("dir= only works with layout=layers") }
            var (nodes, edges) = try parseGraph(rest[(eq + 1)...].joined(separator: " "))
            if !ranks.isEmpty {
                var seen = Set<String>()
                for rank in ranks {
                    guard !rank.isEmpty else { throw AnimParseError("layers=: a layer is empty") }
                    for n in rank {
                        guard !n.isEmpty, !n.contains(where: { "[]=\"#|:-> ".contains($0) }) else { throw AnimParseError("layers=: bad node name “\(n)”") }
                        guard seen.insert(n).inserted else { throw AnimParseError("layers=: \(n) is listed twice") }
                        if !nodes.contains(n) { nodes.append(n) }
                    }
                }
                if let missing = nodes.first(where: { !seen.contains($0) }) { throw AnimParseError("layers=: \(missing) is not in any layer") }
            }
            guard nodes.count <= 16 else { throw AnimParseError("graph: at most 16 nodes") }
            return AnimElement(name: name, kind: .graph(nodes: nodes, edges: edges, layout: layout, dir: dir, ranks: ranks), line: line)
        case "bits":
            let usage = "usage: bits NAME [width=32] = 版本:4, 首部长度:4, 总长度:16, 选项:*"
            guard rest.count >= 3, let eq = rest.firstIndex(of: "=") else { throw AnimParseError(usage) }
            let name = try checkedName(rest[0])
            let opts = try options(Array(rest[1..<eq]), allowed: ["width"])
            var width = 32
            if let v = opts["width"] {
                guard let n = Int(v), (4...64).contains(n) else { throw AnimParseError("width= takes 4…64 (bits per row)") }
                width = n
            }
            let fields = try parseBitFields(rest[(eq + 1)...].joined(separator: " "), width: width)
            return AnimElement(name: name, kind: .bits(fields: fields, width: width), line: line)
        case "packet":
            let usage = "usage: packet NAME [unit=B] = 首部:20, 数据:100   (or just: packet NAME)"
            guard rest.count >= 1 else { throw AnimParseError(usage) }
            let name = try checkedName(rest[0])
            let eq = rest.firstIndex(of: "=") ?? rest.count
            let opts = try options(Array(rest[1..<eq]), allowed: ["unit"])
            var segments: [AnimSegmentDecl] = []
            if eq < rest.count {
                let body = rest[(eq + 1)...].joined(separator: " ")
                for part in body.components(separatedBy: ",") {
                    let t = part.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty { continue }
                    segments.append(try parseSegment(t))
                }
            }
            guard segments.count <= 16 else { throw AnimParseError("packet: at most 16 parts") }
            return AnimElement(name: name, kind: .packet(segments, unit: opts["unit"] ?? ""), line: line)
        case "sheet":
            guard rest.count == 1 else { throw AnimParseError("usage: sheet NAME  (then write / rule / arrow / label)") }
            return AnimElement(name: try checkedName(rest[0]), kind: .sheet, line: line)
        case "pointer":
            guard rest.count == 1 || (rest.count == 3 && rest[1] == "->") else { throw AnimParseError("usage: pointer NAME -> A[2]  (or just: pointer NAME)") }
            let name = try checkedName(rest[0])
            let target: AnimTarget? = rest.count == 3 && rest[2].lowercased() != "null" ? try parseTarget(rest[2]) : nil
            return AnimElement(name: name, kind: .pointer(target), line: line)
        case "grid":
            guard rest.count >= 3, let eq = rest.firstIndex(of: "=") else { throw AnimParseError("usage: grid NAME [rows=[…]] [cols=[…]] = 3x4  (or = [[a, b], [c, d]])") }
            let name = try checkedName(rest[0])
            let labels = try parseGridLabels(rest[1..<eq].joined(separator: " "))
            let body = rest[(eq + 1)...].joined(separator: " ").trimmingCharacters(in: .whitespaces)
            var values: [[String]]
            if body.hasPrefix("[") {
                values = try parseNestedList(body)
            } else {
                let dims = body.lowercased().components(separatedBy: "x")
                guard dims.count == 2, let r = Int(dims[0].trimmingCharacters(in: .whitespaces)), let c = Int(dims[1].trimmingCharacters(in: .whitespaces)),
                      r >= 1, c >= 1 else { throw AnimParseError("grid size looks like 3x4") }
                values = Array(repeating: Array(repeating: "", count: c), count: r)
            }
            let cols = values.map(\.count).max() ?? 0
            guard !values.isEmpty, cols > 0 else { throw AnimParseError("grid is empty") }
            guard values.count <= 20, cols <= 20 else { throw AnimParseError("grid: at most 20x20") }
            values = values.map { $0 + Array(repeating: "", count: cols - $0.count) }
            if !labels.rows.isEmpty, labels.rows.count != values.count { throw AnimParseError("rows=[…] has \(labels.rows.count) labels for \(values.count) rows") }
            if !labels.cols.isEmpty, labels.cols.count != cols { throw AnimParseError("cols=[…] has \(labels.cols.count) labels for \(cols) columns") }
            return AnimElement(name: name, kind: .grid(values: values, rowLabels: labels.rows, colLabels: labels.cols), line: line)
        default:
            throw AnimParseError("unknown element “\(keyword)” (lanes, seq, array, stack, queue, var, text, list, tree, btree, graph, pointer, grid, sheet, bits, packet, row; actions go after a `step` line)")
        }
    }

    // MARK: 动作

    private static func parseAction(keyword: String, rest: [String]) throws -> AnimAction {
        switch keyword {
        case "mark":
            guard rest.count == 2 else { throw AnimParseError("usage: mark TARGET \(toneList)") }
            guard let tone = AnimTone(rawValue: rest[1].lowercased()) else { throw AnimParseError("unknown state “\(rest[1])”: \(toneList)") }
            return .mark(try parseTarget(rest[0]), tone)
        case "unmark":
            guard rest.count == 1 else { throw AnimParseError("usage: unmark TARGET") }
            return .unmark(try parseTarget(rest[0]))
        case "set":
            guard rest.count >= 3, rest[1] == "=" else { throw AnimParseError("usage: set TARGET = VALUE") }
            return .set(try parseTarget(rest[0]), rest.dropFirst(2).joined(separator: " "))
        case "swap":
            guard rest.count == 2 else { throw AnimParseError("usage: swap A[i] A[j]") }
            let a = try parseTarget(rest[0]), b = try parseTarget(rest[1])
            guard a.key != nil, b.key != nil, a.name == b.name, a.lower == a.upper, b.lower == b.upper else {
                throw AnimParseError("swap takes two single cells of one element, like A[0] A[3] or T[8] T[3]")
            }
            return .swap(a, b)
        case "insert":
            // insert L 2 x  ·  insert T 5 under 6 [left|right]  ·  insert T 5（空树的根）  ·  insert B 25 into 20（B 树）
            if rest.count == 3, let i = Int(rest[1]) { return .insertAt(rest[0], index: i, value: rest[2]) }
            if rest.count == 4, rest[2].lowercased() == "into" { return .insertKey(rest[0], value: rest[1], into: rest[3]) }
            if rest.count == 2 { return .insertTree(rest[0], value: rest[1], parent: nil, side: nil) }
            guard rest.count == 4 || rest.count == 5, rest[2].lowercased() == "under" else {
                throw AnimParseError("usage: insert LIST INDEX VALUE  ·  insert TREE VALUE under PARENT [left|right]  ·  insert BTREE KEY into KEY")
            }
            var side: AnimSide?
            if rest.count == 5 {
                guard let v = AnimSide(rawValue: rest[4].lowercased()) else { throw AnimParseError("side is left or right") }
                side = v
            }
            return .insertTree(rest[0], value: rest[1], parent: rest[3], side: side)
        case "remove":
            guard rest.count == 2 else { throw AnimParseError("usage: remove LIST INDEX  ·  remove TREE VALUE") }
            return .remove(rest[0], key: rest[1])
        case "link":
            guard rest.count == 3, rest[1] == "->" else { throw AnimParseError("usage: link L[i] -> L[j]  (or -> null)") }
            let from = try parseTarget(rest[0])
            let to: AnimTarget? = rest[2].lowercased() == "null" ? nil : try parseTarget(rest[2])
            guard from.key != nil else { throw AnimParseError("link needs a node, like L[1]") }
            return .link(from, to)
        case "rotate":
            guard rest.count == 3, let side = AnimSide(rawValue: rest[2].lowercased()) else { throw AnimParseError("usage: rotate TREE VALUE left|right") }
            return .rotate(rest[0], key: rest[1], side: side)
        case "splice":
            guard rest.count == 2 else { throw AnimParseError("usage: splice TREE VALUE") }
            return .splice(rest[0], key: rest[1])
        case "split":
            guard rest.count == 4 || (rest.count == 5 && rest[4].lowercased() == "copy"), rest[2].lowercased() == "at" else {
                throw AnimParseError("usage: split BTREE KEY at KEY [copy]")
            }
            return .split(rest[0], key: rest[1], at: rest[3], copy: rest.count == 5)
        case "merge":
            guard rest.count == 3 else { throw AnimParseError("usage: merge BTREE KEY KEY  (a node and its right sibling)") }
            return .merge(rest[0], key: rest[1], with: rest[2])
        case "borrow":
            guard rest.count == 3, let side = AnimSide(rawValue: rest[2].lowercased()) else { throw AnimParseError("usage: borrow BTREE KEY left|right") }
            return .borrow(rest[0], key: rest[1], side: side)
        case "color":
            guard rest.count == 2 else { throw AnimParseError("usage: color T[8] red|black|none") }
            let t = try parseTarget(rest[0])
            guard t.key != nil else { throw AnimParseError("color takes a tree node, like \(t.name)[8]") }
            let v = rest[1].lowercased()
            if v == "none" { return .color(t, nil) }
            guard let c = AnimNodeColor(rawValue: v) else { throw AnimParseError("color is red, black or none") }
            return .color(t, c)
        case "move":
            guard rest.count == 3, rest[1] == "->" else { throw AnimParseError("usage: move POINTER -> A[3]  (or -> null)") }
            return .move(rest[0], rest[2].lowercased() == "null" ? nil : try parseTarget(rest[2]))
        case "write", "label":
            guard rest.count == 2 else { throw AnimParseError(keyword == "write" ? "usage: write S[row,col] \"text\"" : "usage: label S[row] \"text\"") }
            let t = try parseTarget(rest[0])
            return keyword == "write" ? .write(t, rest[1]) : .label(t, rest[1])
        case "rule":
            guard rest.count == 1 || (rest.count == 2 && rest[1].lowercased() == "above") else { throw AnimParseError("usage: rule S[row,col1..col2] [above]") }
            return .rule(try parseTarget(rest[0]), above: rest.count == 2)
        case "arrow":
            guard rest.count == 1 else { throw AnimParseError("usage: arrow S[row1..row2,col]") }
            return .arrow(try parseTarget(rest[0]))
        case "group":
            guard rest.count == 2 else { throw AnimParseError("usage: group P[1..3] \"IP datagram\"") }
            let t = try parseTarget(rest[0])
            guard t.key != nil else { throw AnimParseError("group takes a range of parts, like \(t.name)[1..3]") }
            return .group(t, rest[1])
        case "push", "enqueue":
            guard rest.count >= 2 else { throw AnimParseError("usage: \(keyword) NAME VALUE") }
            let value = rest.dropFirst().joined(separator: " ")
            return keyword == "push" ? .push(rest[0], value) : .enqueue(rest[0], value)
        case "pop", "dequeue":
            guard rest.count == 1 else { throw AnimParseError("usage: \(keyword) NAME") }
            return keyword == "pop" ? .pop(rest[0]) : .dequeue(rest[0])
        case "say":
            guard !rest.isEmpty else { throw AnimParseError("usage: say \"…\"") }
            return .say(rest.joined(separator: " "))
        case "send":
            // send A -> B "label" [as=ID] [lost] [state=TONE] [arrive=next]
            guard rest.count >= 4, rest[1] == "->" else { throw AnimParseError("usage: send A -> B \"label\" [as=NAME] [lost] [state=…] [arrive=next]") }
            var lost = false
            var flags: [String] = []
            for word in rest.dropFirst(4) {
                if word.lowercased() == "lost" { lost = true } else { flags.append(word) }
            }
            let opts = try options(flags, allowed: ["as", "state", "arrive"])
            var tone: AnimTone?
            if let s = opts["state"] {
                guard let t = AnimTone(rawValue: s.lowercased()) else { throw AnimParseError("unknown state “\(s)”: \(toneList)") }
                tone = t
            }
            if let a = opts["arrive"], a != "next" { throw AnimParseError("arrive= only takes next") }
            if let id = opts["as"] { _ = try checkedName(id) }
            return .send(from: rest[0], to: rest[2], label: rest[3], id: opts["as"], lost: lost, tone: tone, arriveNext: opts["arrive"] == "next")
        case "slide":
            guard rest.count == 2 else { throw AnimParseError("usage: slide SEQ to=N | by=N") }
            let opts = try options([rest[1]], allowed: ["to", "by"])
            if let v = opts["to"] {
                guard let n = Int(v) else { throw AnimParseError("to= takes a number") }
                return .slide(rest[0], to: n, by: nil)
            }
            guard let v = opts["by"], let n = Int(v) else { throw AnimParseError("by= takes a number") }
            return .slide(rest[0], to: nil, by: n)
        case "timer":
            guard rest.count == 3, let op = AnimTimerOp(rawValue: rest[2].lowercased()) else {
                throw AnimParseError("usage: timer LANE \"T0\" start|stop|expire")
            }
            return .timer(lane: rest[0], label: rest[1], op: op)
        case "deliver", "discard", "buffer", "note":
            guard rest.count >= 2 else { throw AnimParseError("usage: \(keyword) LANE \"label\"" + (keyword == "note" ? " [state=…]" : "")) }
            var tone: AnimTone?
            if rest.count > 2 {
                let opts = try options(Array(rest.dropFirst(2)), allowed: ["state"])
                if let s = opts["state"] {
                    guard let t = AnimTone(rawValue: s.lowercased()) else { throw AnimParseError("unknown state “\(s)”: \(toneList)") }
                    tone = t
                }
            }
            return .laneEvent(lane: rest[0], label: rest[1], kind: AnimLaneEventKind(rawValue: keyword)!, tone: tone)
        default:
            throw AnimParseError("unknown action “\(keyword)” (mark, unmark, set, swap, push, pop, enqueue, dequeue, insert, remove, link, rotate, splice, split, merge, borrow, color, move, write, rule, arrow, label, group, say, send, slide, timer, deliver, discard, buffer, note)")
        }
    }

    private static let toneList = "normal, active, done, wrong, muted, new"

    // MARK: 词法

    /// 按空白切词；双引号里的是一个词（去掉引号）；引号外的 `#` 起是注释；`->` `=` `[` … `]` 的写法见各处。
    /// `A->B` 不加空格也行：引号外的 `->` 先补成独立的词。`key=value` 保持一个词。
    public static func tokenize(_ line: String) throws -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuote = false
        var quoted = false
        var bracket = 0   // 方括号里（`G[A->B]`）的 -> 不拆
        var chars = Array(line)
        var i = 0
        func flush() {
            if !current.isEmpty || quoted { tokens.append(current) }
            current = ""
            quoted = false
        }
        while i < chars.count {
            let c = chars[i]
            if inQuote {
                if c == "\"" { inQuote = false } else { current.append(c) }
            } else if c == "\"" {
                inQuote = true
                quoted = true
            } else if c == "#" && current.isEmpty && !quoted {
                break
            } else if c.isWhitespace {
                flush()
            } else if c == "[" || c == "]" {
                bracket = max(0, bracket + (c == "[" ? 1 : -1))
                current.append(c)
            } else if c == "-" && bracket == 0 && i + 1 < chars.count && chars[i + 1] == ">" {
                flush()
                tokens.append("->")
                i += 1
            } else if c == "=" && current.isEmpty && !quoted {
                tokens.append("=")
            } else if c == "|" && current.isEmpty {
                tokens.append("|")
            } else {
                current.append(c)
            }
            i += 1
        }
        if inQuote { throw AnimParseError("unclosed quote") }
        flush()
        chars.removeAll()
        return tokens
    }

    private static func options(_ words: [String], allowed: Set<String>) throws -> [String: String] {
        var out: [String: String] = [:]
        for word in words {
            guard let eq = word.firstIndex(of: "="), eq != word.startIndex else { throw AnimParseError("unexpected “\(word)”") }
            let key = String(word[..<eq]).lowercased(), value = String(word[word.index(after: eq)...])
            guard allowed.contains(key) else { throw AnimParseError("unknown option “\(key)=” (allowed: \(allowed.sorted().joined(separator: ", ")))") }
            guard !value.isEmpty else { throw AnimParseError("\(key)= needs a value") }
            out[key] = value
        }
        return out
    }

    public static func parseRange(_ s: String) -> (Int, Int)? {
        let parts = s.components(separatedBy: "..")
        if parts.count == 1, let v = Int(parts[0]) { return (v, v) }
        guard parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]) else { return nil }
        return (a, b)
    }

    public static func parseTarget(_ s: String) throws -> AnimTarget {
        guard let open = s.firstIndex(of: "[") else { return AnimTarget(name: try checkedName(s)) }
        guard s.hasSuffix("]"), open != s.startIndex else { throw AnimParseError("bad target “\(s)” (use A, A[2], A[1..3], T[8], G[A-B] or D[1,2])") }
        let name = String(s[..<open])
        let inner = String(s[s.index(after: open)..<s.index(before: s.endIndex)]).trimmingCharacters(in: .whitespaces)
        guard !inner.isEmpty, !inner.contains("[") else { throw AnimParseError("bad index in “\(s)”") }
        if let (lo, hi) = parseRange(inner), hi < lo { throw AnimParseError("bad range in “\(s)” (low..high)") }
        return AnimTarget(name: try checkedName(name), key: inner)
    }

    /// 树：`(8 (3 1 6) (10 _ 14))`、单个值、`_`（空树）。
    public static func parseTree(_ s: String) throws -> AnimTreeDecl? {
        var tokens: [String] = []
        var word = ""
        for c in s {
            if c == "(" || c == ")" {
                if !word.isEmpty { tokens.append(word); word = "" }
                tokens.append(String(c))
            } else if c.isWhitespace || c == "," {
                if !word.isEmpty { tokens.append(word); word = "" }
            } else {
                word.append(c)
            }
        }
        if !word.isEmpty { tokens.append(word) }
        var i = 0
        var count = 0
        func item() throws -> AnimTreeDecl? {
            guard i < tokens.count else { throw AnimParseError("tree: unexpected end (missing “)”?)") }
            let t = tokens[i]
            i += 1
            if t == ")" { throw AnimParseError("tree: unexpected “)”") }
            if t == "_" { return nil }
            if t != "(" {
                count += 1
                return .node(t, [])
            }
            guard i < tokens.count, tokens[i] != "(", tokens[i] != ")", tokens[i] != "_" else { throw AnimParseError("tree: “(” must be followed by the node's value") }
            let value = tokens[i]
            i += 1
            count += 1
            var children: [AnimTreeDecl?] = []
            while i < tokens.count, tokens[i] != ")" { children.append(try item()) }
            guard i < tokens.count else { throw AnimParseError("tree: missing “)”") }
            i += 1
            while children.last == .some(nil) { children.removeLast() }
            return .node(value, children)
        }
        guard !tokens.isEmpty else { return nil }
        let root = try item()
        guard i == tokens.count else { throw AnimParseError("tree: extra text after the root's “)”") }
        guard count <= 40 else { throw AnimParseError("tree: at most 40 nodes") }
        return root
    }

    /// B 树的括号写法：每个结点的关键字用 `|` 分隔、都不空；孩子不能是 `_`；孩子数 = 0、关键字数或关键字数 + 1；
    /// 给了阶数时关键字不超过 m − 1（`linked` 的 B+ 树按 408 写法不超过 m）。关键字合计至多 60 个。
    public static func checkBTree(_ d: AnimTreeDecl?, order: Int?, linked: Bool) throws {
        var total = 0
        func walk(_ d: AnimTreeDecl?) throws {
            guard case .node(let value, let children)? = d else { throw AnimParseError("btree: no empty children (_)") }
            let keys = value.components(separatedBy: "|")
            guard !keys.contains(where: \.isEmpty) else { throw AnimParseError("btree: “\(value)” has an empty key (keys are joined by |, like 10|20)") }
            total += keys.count
            if let m = order {
                let most = linked ? m : m - 1
                guard keys.count <= most else { throw AnimParseError("btree: “\(value)” has \(keys.count) keys, order \(m) allows at most \(most)") }
            }
            guard children.isEmpty || children.count == keys.count || children.count == keys.count + 1 else {
                throw AnimParseError("btree: “\(value)” has \(keys.count) key(s) and \(children.count) children (give \(keys.count + 1), or \(keys.count) for a B+ tree)")
            }
            for c in children { try walk(c) }
        }
        guard d != nil else { return }
        try walk(d)
        guard total <= 60 else { throw AnimParseError("btree: at most 60 keys") }
    }

    /// 图：逗号分隔的 `A-B`、`A->B`、`A-B:4`、单独的 `D`。
    public static func parseGraph(_ s: String) throws -> ([String], [AnimGraphEdgeDecl]) {
        var nodes: [String] = []
        var edges: [AnimGraphEdgeDecl] = []
        func node(_ n: String) throws {
            let name = n.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.contains(where: { "[]=\"#|:-> ".contains($0) }) else { throw AnimParseError("graph: bad node name “\(n)”") }
            if !nodes.contains(name) { nodes.append(name) }
        }
        for raw in s.components(separatedBy: ",") {
            var item = raw.trimmingCharacters(in: .whitespaces)
            guard !item.isEmpty else { continue }
            var weight: String?
            if let colon = item.firstIndex(of: ":") {
                weight = String(item[item.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                item = String(item[..<colon]).trimmingCharacters(in: .whitespaces)
                if weight?.isEmpty == true { throw AnimParseError("graph: “:” needs a weight after it") }
            }
            let directed = item.contains("->")
            let parts = directed ? item.components(separatedBy: "->") : item.components(separatedBy: "-")
            if parts.count == 1 {
                guard weight == nil else { throw AnimParseError("graph: a weight belongs to an edge") }
                try node(parts[0])
                continue
            }
            guard parts.count == 2 else { throw AnimParseError("graph: “\(item)” is not an edge (A-B or A->B)") }
            try node(parts[0]); try node(parts[1])
            let a = parts[0].trimmingCharacters(in: .whitespaces), b = parts[1].trimmingCharacters(in: .whitespaces)
            guard a != b else { throw AnimParseError("graph: an edge needs two different nodes") }
            edges.append(AnimGraphEdgeDecl(a: a, b: b, directed: directed, weight: weight))
        }
        guard !nodes.isEmpty else { throw AnimParseError("graph has no nodes") }
        return (nodes, edges)
    }

    /// `[[a, b], [c, d]]`。
    public static func parseNestedList(_ s: String) throws -> [[String]] {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("["), t.hasSuffix("]") else { throw AnimParseError("rows look like [[a, b], [c, d]]") }
        let inner = String(t.dropFirst().dropLast())
        var rows: [[String]] = []
        var depth = 0
        var current = ""
        for c in inner {
            if c == "[" {
                depth += 1
                if depth == 1 { current = ""; continue }
            }
            if c == "]" {
                depth -= 1
                if depth == 0 { rows.append(try parseList("[" + current + "]")); continue }
            }
            if depth >= 1 { current.append(c) }
            guard depth <= 1, depth >= 0 else { throw AnimParseError("rows look like [[a, b], [c, d]]") }
        }
        guard depth == 0 else { throw AnimParseError("unbalanced [ ] in grid") }
        return rows
    }

    private static func parseGridLabels(_ s: String) throws -> (rows: [String], cols: [String]) {
        var rows: [String] = [], cols: [String] = []
        var rest = s.trimmingCharacters(in: .whitespaces)
        while !rest.isEmpty {
            guard let eq = rest.firstIndex(of: "="), let close = rest.firstIndex(of: "]") else { throw AnimParseError("grid options look like rows=[a, b] cols=[x, y]") }
            let key = rest[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let list = try parseList(String(rest[rest.index(after: eq)...close]))
            switch key {
            case "rows": rows = list
            case "cols": cols = list
            default: throw AnimParseError("unknown grid option “\(key)=” (rows, cols)")
            }
            rest = String(rest[rest.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        }
        return (rows, cols)
    }

    /// `[a, b, "c d"]`：逗号分隔，项两边空白去掉；项里的双引号去掉。
    public static func parseList(_ s: String) throws -> [String] {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("["), t.hasSuffix("]") else { throw AnimParseError("a list looks like [a, b, c]") }
        let inner = t.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        if inner.isEmpty { return [] }
        return inner.components(separatedBy: ",").map {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
    }

    private static func direction(_ s: String?, default d: AnimDirection) throws -> AnimDirection {
        guard let s else { return d }
        guard let v = AnimDirection(rawValue: s.lowercased()) else { throw AnimParseError("dir= takes down, up, right or left") }
        return v
    }

    /// 首部字段：`名字:位数`、`名字:位数=值`、`名字:*`（长度可变，占到这一行末尾）、`名字:*24`（长度可变，画 24 位宽）。逗号分隔。
    public static func parseBitFields(_ s: String, width: Int) throws -> [AnimBitField] {
        var fields: [AnimBitField] = []
        var offset = 0
        for raw in s.components(separatedBy: ",") {
            let item = raw.trimmingCharacters(in: .whitespaces)
            if item.isEmpty { continue }
            guard let colon = item.lastIndex(of: ":"), colon != item.startIndex else { throw AnimParseError("bits: a field looks like 名字:4 (got “\(item)”)") }
            let name = String(item[..<colon]).trimmingCharacters(in: .whitespaces)
            var spec = String(item[item.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            var value = ""
            if let eq = spec.firstIndex(of: "=") {
                value = String(spec[spec.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                spec = String(spec[..<eq]).trimmingCharacters(in: .whitespaces)
            }
            let variable = spec.hasPrefix("*")
            if variable { spec.removeFirst() }
            let n: Int
            if variable && spec.isEmpty {
                n = width - offset % width
            } else {
                guard let v = Int(spec), v >= 1 else { throw AnimParseError("bits: “\(item)”: the size is a number of bits (or * for variable length)") }
                n = v
            }
            fields.append(AnimBitField(name: name, bits: n, variable: variable, value: value))
            offset += n
        }
        guard !fields.isEmpty else { throw AnimParseError("bits has no fields") }
        guard fields.count <= 40 else { throw AnimParseError("bits: at most 40 fields") }
        guard (offset + width - 1) / width <= 20 else { throw AnimParseError("bits: at most 20 rows of \(width) bits") }
        return fields
    }

    /// 分组图的一段：`名字:长度`（长度原样显示）或只有名字。
    public static func parseSegment(_ s: String) throws -> AnimSegmentDecl {
        let t = s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        guard !t.isEmpty else { throw AnimParseError("packet: empty part") }
        if let colon = t.lastIndex(of: ":"), colon != t.startIndex {
            return AnimSegmentDecl(name: String(t[..<colon]).trimmingCharacters(in: .whitespaces),
                                   length: String(t[t.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
        }
        return AnimSegmentDecl(name: t, length: "")
    }

    private static func checkedName(_ s: String) throws -> String {
        guard !s.isEmpty, !s.contains(where: { "[]=\"#|".contains($0) || $0.isWhitespace }), s != "->" else {
            throw AnimParseError("bad name “\(s)”")
        }
        return s
    }
}

public struct AnimParseError: Error {
    public let message: String
    public init(_ message: String) { self.message = message }
}
