import Foundation
import Testing
@testable import UniCore

/// ⌘P 快速打开的匹配与分组（`Sources/App/QuickOpenMatch.swift`，只依赖 Foundation）。
///
/// 覆盖：规整（去标点、数字间留空）、多段都要中、字 ↔ 数字拆块、数字边界、拼音、模糊、章节序号别名、
/// `kind:` / `name:` 解析、范围与正文开关、分组（最佳匹配 / 组序 / 每组条数）、目录项与题「书名只缩小范围」（2026-12-02 用户报的「搜书名只有 toc」）。
/// （由 `spike/quick-open-match-test.swift` 迁来，2026-12-06，清理方案第 49 项。）
@Suite struct QuickOpenMatchTests {
    @Test func quickOpenMatch() throws {

        var pass = 0, fail = 0
        func check(_ cond: Bool, _ msg: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation) {
            if cond { pass += 1 } else { fail += 1 }
            #expect(cond, Comment(rawValue: msg()), sourceLocation: sourceLocation)
        }

        typealias K = QuickOpenMatch.Kind
        typealias S = QuickOpenMatch.Section
        struct It { var id: String; var f: QuickOpenMatch.Fields }

        func doc(_ name: String, group: String = "") -> It {
            It(id: name, f: .init(kind: .pdf, name: name, context: group, pinyin: true))
        }
        func note(_ name: String, folder: String = "") -> It {
            It(id: "md:" + name, f: .init(kind: .markdown, name: name, context: folder, pinyin: true))
        }
        func group(_ id: String, name: String, context: String = "", own: Bool = false) -> It {
            It(id: id, f: .init(kind: .exerciseGroup, name: name, context: context, pinyin: true, needsOwnHit: own))
        }
        func ex(_ id: String, number: String, section: String = "", stem: String, book: String, chapter: [String]) -> It {
            let label = [section, number].filter { !$0.isEmpty }.joined(separator: " ")
            let aliases = [number + section] + QuickOpenMatch.exerciseAliases(number: number, chapter: chapter)
            return It(id: id, f: .init(kind: .exercise, name: label + "  " + String(stem.prefix(8)), context: ([book] + chapter).joined(separator: " "),
                                       keys: [stem], aliases: aliases, fuzzy: false, needsOwnHit: true))
        }
        func toc(_ label: String, book: String, path: [String] = []) -> It {
            It(id: "toc:" + label, f: .init(kind: .toc, name: label, context: ([book] + path).joined(separator: " "),
                                            fuzzy: false, needsOwnHit: true))
        }

        let items: [It] = [
            doc("1000题"),
            doc("高等数学同济第七版"),
            doc("Linear Algebra"),
            doc("27徐涛《核心考案》", group: "学习"),
            doc("27张宇《高数18讲》强化", group: "强化阶段"),
            doc("27张宇基础30讲概率", group: "基础阶段"),
            note("识记知识点", folder: "101思想政治理论/马原"),
            group("g:1000基础", name: "1000题 · 基础篇"),
            group("g:概率", name: "27张宇基础30讲概率"),
            group("g:概率1", name: "第1讲 随机事件与概率", context: "27张宇基础30讲概率", own: true),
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
        let fields = items.map(\.f)

        /// 分组结果拍平成 id（组之间插「|组名」）。
        func run(_ q: String, mode: QuickOpenMatch.Mode? = nil, topHit: Bool = true, limit: Int = 50) -> [String] {
            QuickOpenMatch.groups(fields, query: QuickOpenMatch.parse(q), mode: mode, topHit: topHit, limit: { _ in limit })
                .flatMap { ["|\($0.section)"] + $0.items.map { items[$0].id } }
        }
        func ids(_ q: String, mode: QuickOpenMatch.Mode? = nil) -> [String] {
            run(q, mode: mode, topHit: false).filter { !$0.hasPrefix("|") }
        }

        print("规整")
        check(QuickOpenMatch.normalize("27张宇《高数18讲》强化") == "27张宇高数18讲强化", "去掉书名号")
        check(QuickOpenMatch.normalize("模考一测试 解析版（8.31）") == "模考一测试解析版8.31", "去掉空白、括号，数字里的点留着")
        check(QuickOpenMatch.normalize("7  3 的倍数") == "7 3的倍数", "两个数字之间留一个空格")
        check(QuickOpenMatch.normalize("Linear  Algebra") == "linearalgebra", "英文小写、去空白")
        check(QuickOpenMatch.normalize("ＰＤＦ") == "pdf", "全角变半角")

        print("拆块与数字边界")
        check(QuickOpenMatch.split("基础2.7") == ["基础", "2.7"], "「基础2.7」→ 基础 / 2.7")
        check(QuickOpenMatch.split("例2.7") == ["例", "2.7"], "「例2.7」→ 例 / 2.7")
        check(QuickOpenMatch.split("1000题") == ["1000", "题"], "「1000题」→ 1000 / 题")
        check(QuickOpenMatch.split("7 3") == ["7", "3"], "数字间的空格不成块")
        check(QuickOpenMatch.find("2.7", in: "2.7隐函数") == 0, "开头的 2.7")
        check(QuickOpenMatch.find("2.7", in: "12.7") == nil, "2.7 不中 12.7")
        check(QuickOpenMatch.find("2.7", in: "2.71") == nil, "2.7 不中 2.71")
        check(QuickOpenMatch.find("2.7", in: "1.2.7") == nil, "2.7 不中 1.2.7")
        check(QuickOpenMatch.find("2.7", in: "12.7与例2.7") == 6, "跳过不合格的、找到后面合格的")
        check(QuickOpenMatch.find("100", in: "1000题") == nil, "100 不中 1000")
        check(QuickOpenMatch.find("7", in: "7 3的倍数") == 0, "「7」中「7 3的倍数」（没粘成 73）")

        print("章节序号别名")
        check(QuickOpenMatch.ordinal(of: "第二章 一元函数微分学") == "2", "第二章 → 2")
        check(QuickOpenMatch.ordinal(of: "第12章") == "12", "第12章 → 12")
        check(QuickOpenMatch.ordinal(of: "第十二章") == "12", "第十二章 → 12")
        check(QuickOpenMatch.ordinal(of: "2.3 导数") == "2.3", "2.3 导数 → 2.3")
        check(QuickOpenMatch.ordinal(of: "Chapter 4 Limits") == "4", "Chapter 4 → 4")
        check(QuickOpenMatch.exerciseAliases(number: "7", chapter: ["基础", "第2章 级数"]) == ["2.7"], "第2章第 7 题 → 2.7")
        check(QuickOpenMatch.exerciseAliases(number: "例2.7", chapter: ["第二章"]).isEmpty, "题号不是纯数字不加别名")

        print("解析 kind: / name:")
        let p1 = QuickOpenMatch.parse("kind:pdf 高数")
        check(p1.kinds == [.pdf] && p1.text == "高数" && p1.pieces.map(\.whole) == ["高数"], "kind:pdf 高数")
        check(QuickOpenMatch.parse("种类：笔记 极限").kinds == [.markdown], "中文 种类：笔记（全角冒号）")
        check(QuickOpenMatch.parse("类型:习题").kinds == [.exerciseGroup, .exercise] && QuickOpenMatch.parse("类型:习题").isEmpty, "类型:习题，只有运算符 = 空输入")
        let p2 = QuickOpenMatch.parse("kind:p")
        check(p2.kinds.isEmpty && p2.isEmpty, "还没打完的 kind:p 先不筛，也不当字搜")
        let p3 = QuickOpenMatch.parse("name:极限 数列")
        check(p3.nameOnly && p3.text == "极限 数列", "name:极限 数列 → 只比名字")
        check(QuickOpenMatch.parse("模板：37题").pieces.map(\.whole) == ["模板37题"], "不认识的冒号前缀照常当字")

        print("范围与正文开关")
        let q0 = QuickOpenMatch.parse("唯物")
        check(QuickOpenMatch.itemKinds(q0, mode: nil) == nil, "全部：条目不限")
        check(QuickOpenMatch.contentKinds(q0, mode: nil) == ["pdf", "annotation", "markdown"], "全部：正文都搜")
        check(QuickOpenMatch.itemKinds(q0, mode: .files) == [.pdf, .markdown, .board, .web], "文件名范围：只列文件")
        check(QuickOpenMatch.contentKinds(q0, mode: .files) == nil, "文件名范围：不搜正文")
        check(QuickOpenMatch.itemKinds(q0, mode: .content) == [], "正文范围：不列条目")
        check(QuickOpenMatch.contentKinds(QuickOpenMatch.parse("kind:pdf 唯物"), mode: .content) == ["pdf", "annotation"], "正文范围 + kind:pdf：只搜 PDF 页与批注")
        check(QuickOpenMatch.contentKinds(QuickOpenMatch.parse("kind:笔记 唯物"), mode: nil) == ["markdown"], "kind:笔记：笔记名字 + 笔记正文")
        check(QuickOpenMatch.itemKinds(QuickOpenMatch.parse("kind:笔记 唯物"), mode: nil) == [.markdown], "kind:笔记：条目只列笔记")
        check(QuickOpenMatch.contentKinds(QuickOpenMatch.parse("kind:目录 唯物"), mode: nil) == nil, "kind:目录：不搜正文")
        check(QuickOpenMatch.contentKinds(QuickOpenMatch.parse("name:唯物"), mode: nil) == nil, "name:：不搜正文")
        check(QuickOpenMatch.itemKinds(QuickOpenMatch.parse("kind:pdf 唯物"), mode: .toc) == [], "目录范围 + kind:pdf：交集为空")

        print("搜书名不再被目录项淹没（用户 2026-12-02）")
        check(ids("核心考案") == ["27徐涛《核心考案》"], "「核心考案」只出这本书，不列它的目录项")
        check(ids("核心考案 唯物论") == ["toc:2 第一章 辩证唯物论"], "「核心考案 唯物论」= 这本书里叫唯物论的目录项")
        check(ids("张宇高数18讲强化") == ["27张宇《高数18讲》强化"], "不打书名号也中")
        check(!ids("概率9讲").contains("toc:目录"), "「概率9讲」不再因为第二行的「第 9 页」捞出目录项")
        check(!ids("概率9讲").contains("e8"), "「概率9讲」不因题干里碰巧有个 9 捞出题")
        check(ids("二项分布") == ["e8"], "整段还是能搜题干")
        check(ids("27张宇基础30讲概率") == ["27张宇基础30讲概率", "g:概率"], "书名 = 书 + 它那一组题，不列每一章")
        check(ids("基础30讲概率 第1讲") == ["g:概率1"], "书名 + 章节 = 那一章")
        check(ids("马原") == ["md:识记知识点"], "笔记所在文件夹也能缩小范围（文件不要求中在名字上）")

        print("习题（2026-11-28 的两个例子照旧）")
        let r1 = ids("1000题 基础2.7")
        check(r1.first == "e1", "「1000题 基础2.7」第一条是 e1")
        check(!r1.contains("e2") && !r1.contains("e3") && !r1.contains("e4"), "不出 12.7、2.71、强化篇的 2.7")
        check(ids("例2.7").first == "e5", "「例2.7」：题号 例2.7 的题在最前")
        check(!ids("例2.7").contains("toc:2.7 隐函数的导数"), "「例2.7」：「例」也要中，目录里的「2.7 隐函数」不算")
        check(ids("2.7").contains("toc:2.7 隐函数的导数"), "「2.7」：目录里的 2.7 列出来")
        check(ids("660题 2.7") == ["e6"], "章节序号别名：第2章第 7 题 = 2.7")
        check(ids("1000题 7").contains("e7"), "题干以数字开头时题号还能中（「7」「3」没粘起来）")

        print("分组")
        let g1 = run("2.7")
        check(g1.first == "|top", "有两条以上时先列最佳匹配")
        check(g1.firstIndex(of: "|exercises")! < g1.firstIndex(of: "|toc")!, "组序：习题在目录前")
        let g2 = run("导数")
        check(g2.prefix(2) == ["|top", "toc:第二章 导数与微分"], "「导数」最佳匹配是分最高的目录项")
        check(g2.filter { $0 == "toc:第二章 导数与微分" }.count == 1, "最佳匹配那条不在它那一组里重复")
        let g3 = run("张宇")
        check(g3.prefix(2) == ["|top", "27张宇《高数18讲》强化"], "同分时最佳匹配取 PDF 组里排前的那条")
        check(g3.contains("|pdf") && g3.contains("27张宇基础30讲概率"), "PDF 组里剩下另一本")
        check(run("核心考案") == ["|pdf", "27徐涛《核心考案》"], "只有一条时不单列最佳匹配")
        let capped = QuickOpenMatch.groups(fields, query: QuickOpenMatch.parse("第"), mode: nil, topHit: false, limit: { _ in 1 })
        check(capped.allSatisfy { $0.items.count <= 1 } && capped.contains { $0.total > 1 }, "每组按上限截，total 记一共几条")
        check(Set(ids("唯物", mode: .toc)) == ["toc:2 第一章 辩证唯物论", "toc:3 第二章 唯物辩证法"], "目录范围只列目录项")
        check(ids("1000", mode: .files) == ["1000题"], "文件名范围只列文件")
        check(ids("kind:习题 2.7").allSatisfy { $0.hasPrefix("e") || $0.hasPrefix("g:") }, "kind:习题 只列习题")

        print("拼音 / 模糊 / name:")
        check(ids("gdsx").first == "高等数学同济第七版", "首字母 gdsx")
        check(ids("gaodeng").first == "高等数学同济第七版", "全拼开头 gaodeng")
        check(ids("高数同济").first == "高等数学同济第七版", "跳着打几个字（模糊）")
        check(!ids("同济").contains("toc:第二章 导数与微分"), "目录项不做模糊、也不靠书名命中")
        check(ids("学习") == ["27徐涛《核心考案》"], "PDF 分组能缩小范围")
        check(ids("name:学习").isEmpty, "name: 只比名字，不比分组")
        check(ids("name:核心考案") == ["27徐涛《核心考案》"], "name:核心考案")
        check(ids("").isEmpty, "空输入没有分组（由面板列最近打开）")

        print("\n\(pass) 项通过，\(fail) 项失败")
    }
}
