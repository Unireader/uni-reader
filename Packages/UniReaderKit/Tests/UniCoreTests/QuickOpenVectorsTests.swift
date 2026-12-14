import Foundation
import Testing
import UniTestSupport
@testable import UniCore

/// 快速打开匹配的跨端向量（`QUICK-OPEN-PLAN.md §10`）：Mac `QuickOpenMatch` 跑一遍写进 `spike/quick-open-vectors.txt`，
/// 安卓 `QuickOpenMatchTest`（JVM）逐行比对，拼音那几列另由安卓插桩测试 `QuickOpenPinyinTest` 比（安卓的拼音走系统 ICU）。
///
/// 改了匹配规则：`UNIREADER_WRITE_VECTORS=1 swift test --package-path Packages/UniReaderKit --filter QuickOpenVectorsTests` 重写，
/// 再改安卓 `shared/QuickOpenMatch.kt` 让它的测试过。
///
/// 行格式（制表符分列，`\t` `\n` `\\` 转义；多值列用 `|` 连）：
/// - `item id kind 名字 所在位置 长内容 别名 拼音? 模糊? 要自己中? 全拼 首字母`（条目原样字段，安卓自己规整）
/// - `norm 输入 结果` · `split 输入 块` · `find 找 在 位置|-` · `ordinal 章节 序号|-` · `alias 题号 章节 别名`
/// - `parse 输入 类别 只比名字? 剩下的字 段`（段 = `整段/块,块` 用 `|` 连）
/// - `q 输入 范围|- 最佳匹配? 每组条数 结果`（结果 = 组名与条目 id，`|` 连；组名前加 `#`）
/// - `kinds 输入 范围|- 条目类别|nil 正文类别|nil`
@Suite struct QuickOpenVectorsTests {
    typealias M = QuickOpenMatch

    struct It {
        var id: String, kind: M.Kind, name: String, context = "", keys: [String] = [], aliases: [String] = []
        var pinyin = true, fuzzy = true, own = false
        var f: M.Fields { .init(kind: kind, name: name, context: context, keys: keys, aliases: aliases, pinyin: pinyin, fuzzy: fuzzy, needsOwnHit: own) }
    }

    static func ex(_ id: String, number: String, section: String = "", stem: String, book: String, chapter: [String]) -> It {
        let label = [section, number].filter { !$0.isEmpty }.joined(separator: " ")
        return It(id: id, kind: .exercise, name: label + "  " + String(stem.prefix(8)), context: ([book] + chapter).joined(separator: " "),
                  keys: [stem], aliases: [number + section] + M.exerciseAliases(number: number, chapter: chapter),
                  pinyin: false, fuzzy: false, own: true)
    }
    static func toc(_ label: String, book: String, path: [String] = []) -> It {
        It(id: "toc:" + label, kind: .toc, name: label, context: ([book] + path).joined(separator: " "), pinyin: false, fuzzy: false, own: true)
    }

    static let items: [It] = [
        It(id: "1000题", kind: .pdf, name: "1000题"),
        It(id: "高数", kind: .pdf, name: "高等数学同济第七版"),
        It(id: "LA", kind: .pdf, name: "Linear Algebra"),
        It(id: "核心考案", kind: .pdf, name: "27徐涛《核心考案》", context: "学习"),
        It(id: "18讲", kind: .pdf, name: "27张宇《高数18讲》强化", context: "强化阶段"),
        It(id: "30讲", kind: .pdf, name: "27张宇基础30讲概率", context: "基础阶段"),
        It(id: "第一章", kind: .pdf, name: "第一章 函数与极限（2026版）"),
        It(id: "Café", kind: .pdf, name: "Café Résumé ＰＤＦ"),
        It(id: "md:识记", kind: .markdown, name: "识记知识点", context: "101思想政治理论/马原"),
        It(id: "md:极限", kind: .markdown, name: "数列极限的十二种求法", context: "数学/第一章"),
        It(id: "md:Straße", kind: .markdown, name: "Straße notes"),
        It(id: "b:错题", kind: .board, name: "高数错题板"),
        It(id: "b:草稿", kind: .board, name: "草稿 3"),
        It(id: "w:网络", kind: .web, name: "计算机网络 · 实验", context: "408"),
        It(id: "w:anim", kind: .web, name: "TCP 三次握手动画"),
        It(id: "g:all", kind: .exerciseGroup, name: "全部习题"),
        It(id: "g:错题", kind: .exerciseGroup, name: "错题本"),
        It(id: "g:1000基础", kind: .exerciseGroup, name: "1000题 · 基础篇"),
        It(id: "g:概率", kind: .exerciseGroup, name: "27张宇基础30讲概率"),
        It(id: "g:概率1", kind: .exerciseGroup, name: "第1讲 随机事件与概率", context: "27张宇基础30讲概率", own: true),
        ex("e1", number: "2.7", stem: "设函数 f(x) 在 x=0 处连续", book: "1000题", chapter: ["基础篇", "第二章 一元函数微分学"]),
        ex("e2", number: "12.7", stem: "求极限", book: "1000题", chapter: ["基础篇", "第十二章"]),
        ex("e3", number: "2.71", stem: "求导数", book: "1000题", chapter: ["基础篇", "第二章"]),
        ex("e4", number: "2.7", stem: "计算二重积分", book: "1000题", chapter: ["强化篇", "第二章"]),
        ex("e5", number: "例2.7", stem: "证明不等式", book: "高等数学同济第七版", chapter: ["第二章 导数与微分"]),
        ex("e6", number: "7", section: "例题", stem: "判断级数敛散性", book: "660题", chapter: ["基础", "第2章 级数"]),
        ex("e7", number: "7", stem: "3 的倍数有几个", book: "1000题", chapter: ["基础篇", "第一章"]),
        ex("e8", number: "2", stem: "设 X 服从二项分布，已知 P{X≥1} = 5/9，求 p", book: "27张宇基础30讲概率", chapter: ["第2讲 一维随机变量"]),
        toc("第二章 导数与微分", book: "高等数学同济第七版"),
        toc("2.7 隐函数的导数", book: "高等数学同济第七版", path: ["第二章 导数与微分"]),
        toc("1 前言", book: "27徐涛《核心考案》"),
        toc("2 第一章 辩证唯物论", book: "27徐涛《核心考案》", path: ["2 马克思主义基本原理"]),
        toc("3 第二章 唯物辩证法", book: "27徐涛《核心考案》", path: ["2 马克思主义基本原理"]),
        toc("目录", book: "27张宇基础30讲概率"),
    ]

    static let norms = [
        "27张宇《高数18讲》强化", "模考一测试 解析版（8.31）", "7  3 的倍数", "Linear  Algebra", "ＰＤＦ", "Café Résumé",
        "Straße", "第一章 1.2节", "1.2.3", ".5", "3.", "a-b_c/d", "全角　空格", "TCP/IP（第5版）",
    ]
    static let splits = ["基础2.7", "例2.7", "1000题", "7 3", "第一章", "第12章", "2.7.1节", "abc", "十二种"]
    static let finds: [(String, String)] = [
        ("2.7", "2.7隐函数"), ("2.7", "12.7"), ("2.7", "2.71"), ("2.7", "1.2.7"), ("2.7", "12.7与例2.7"),
        ("100", "1000题"), ("7", "7 3的倍数"), ("一", "第一章"), ("一", "十一"), ("章", "第一章"), ("ab", "xxabyy"), ("", "abc"),
    ]
    static let ordinals = ["第二章 一元函数微分学", "第12章", "第十二章", "第一百零五讲", "2.3 导数", "Chapter 4 Limits", "§3 习题", "前言", "第 3 节"]
    static let aliases: [(String, [String])] = [("7", ["基础", "第2章 级数"]), ("例2.7", ["第二章"]), ("12", ["第十章", "前言"]), ("3", ["绪论"])]
    static let parses = ["kind:pdf 高数", "种类：笔记 极限", "类型:习题", "kind:p", "name:极限 数列", "模板：37题", "kind:网页 网络",
                         "  多个   空格  ", "名称:", "kind:目录 唯物"]
    static let modes: [M.Mode?] = [nil, .files, .content, .toc, .exercises]
    static let queries: [String] = [
        "核心考案", "核心考案 唯物论", "张宇高数18讲强化", "概率9讲", "二项分布", "27张宇基础30讲概率", "基础30讲概率 第1讲", "马原",
        "1000题 基础2.7", "例2.7", "2.7", "660题 2.7", "1000题 7", "导数", "张宇", "第", "唯物", "1000", "kind:习题 2.7",
        "gdsx", "gaodeng", "高数同济", "同济", "学习", "name:学习", "name:核心考案", "",
        "网页", "kind:网页", "jsj", "jisuanji", "wl", "握手", "tcp", "kind:画板", "错题", "ctb", "草稿3", "3",
        "第一章", "一章", "函数极限", "hsjx", "十二种", "12种", "cafe", "resume pdf", "strasse", "STRASSE", "ＰＤＦ",
        "408", "kind:pdf 张宇", "kind:笔记", "数学 极限", "Linear", "lin alg", "la",
    ]

    @Test func vectors() throws {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\t", with: "\\t").replacingOccurrences(of: "\n", with: "\\n")
        }
        func row(_ cols: [String]) -> String { cols.map(esc).joined(separator: "\t") }
        func b(_ v: Bool) -> String { v ? "1" : "0" }
        func kindSet(_ s: Set<M.Kind>?) -> String { s.map { $0.map { "\($0)" }.sorted().joined(separator: "|") } ?? "nil" }

        var lines = ["# 快速打开匹配的跨端向量（Mac 模块测试 QuickOpenVectorsTests 生成，安卓 QuickOpenMatchTest 比对；只许重新生成，别手改）"]
        for it in Self.items {
            let py = it.pinyin ? M.pinyin(of: it.name) : nil
            lines.append(row(["item", it.id, "\(it.kind)", it.name, it.context, it.keys.joined(separator: "|"), it.aliases.joined(separator: "|"),
                              b(it.pinyin), b(it.fuzzy), b(it.own), py?.full ?? "", py?.initials ?? ""]))
        }
        for s in Self.norms { lines.append(row(["norm", s, M.normalize(s)])) }
        for s in Self.splits { lines.append(row(["split", s, M.split(M.normalize(s)).joined(separator: "|")])) }
        for (t, s) in Self.finds { lines.append(row(["find", t, s, M.find(t, in: s).map(String.init) ?? "-"])) }
        for s in Self.ordinals { lines.append(row(["ordinal", s, M.ordinal(of: s) ?? "-"])) }
        for (n, ch) in Self.aliases { lines.append(row(["alias", n, ch.joined(separator: "|"), M.exerciseAliases(number: n, chapter: ch).joined(separator: "|")])) }
        for s in Self.parses {
            let q = M.parse(s)
            let pieces = q.pieces.map { $0.whole + "/" + $0.parts.joined(separator: ",") }.joined(separator: "|")
            lines.append(row(["parse", s, kindSet(q.kinds), b(q.nameOnly), q.text, pieces]))
        }
        let fields = Self.items.map(\.f)
        for s in Self.queries {
            let q = M.parse(s)
            for mode in Self.modes {
                let m = mode.map { "\($0)" } ?? "-"
                lines.append(row(["kinds", s, m, kindSet(M.itemKinds(q, mode: mode)),
                                  M.contentKinds(q, mode: mode).map { $0.sorted().joined(separator: "|") } ?? "nil"]))
                for (top, limit) in [(true, 50), (false, 2)] where mode == nil || top {
                    let out = M.groups(fields, query: q, mode: mode, topHit: top, limit: { _ in limit })
                        .flatMap { ["#\($0.section)/\($0.total)"] + $0.items.map { Self.items[$0].id } }
                    lines.append(row(["q", s, m, b(top), String(limit), out.joined(separator: "|")]))
                }
            }
        }

        let text = lines.joined(separator: "\n") + "\n"
        let url = URL(fileURLWithPath: SpikeFiles.root).appendingPathComponent("spike/quick-open-vectors.txt")
        if ProcessInfo.processInfo.environment["UNIREADER_WRITE_VECTORS"] == "1" {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } else {
            let repo = try String(contentsOf: url, encoding: .utf8)
            #expect(repo == text, "跑出来的向量与仓库里的不一致：改了匹配规则就按文件头的办法重写，并让安卓 QuickOpenMatchTest 过")
        }
    }
}
