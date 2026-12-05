import Foundation
import Testing
@testable import UniCore

/// Agent 输入框 `@` 提及的纯逻辑（`Sources/Agent/AgentMention.swift`，只依赖 Foundation）。
/// 覆盖：「光标前正在输入的 @」的判定（行首 / 空白后 / 邮箱不算 / 中间有空白不算 / 中文）、
/// 排序分档（开头 > 含 > 第二行含 > 模糊）、大小写与变音符号、空查询保持原顺序、条数上限、
/// 发送时只附上正文里还留着的、按身份去重。
/// （由 `spike/agent-mention-test.swift` 迁来，2026-12-05，清理方案 §2.4。）
@Suite struct AgentMentionTests {
    @Test func agentMention() throws {

        var pass = 0, fail = 0
        func check(_ cond: Bool, _ msg: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation) {
            if cond { pass += 1 } else { fail += 1 }
            #expect(cond, Comment(rawValue: msg()), sourceLocation: sourceLocation)
        }
        func q(_ s: String, _ caret: Int? = nil) -> String? {
            let ns = s as NSString
            return AgentMentionMatch.activeQuery(in: ns, caret: caret ?? ns.length)?.query
        }
        func m(_ name: String, _ detail: String = "", kind: AgentMention.Kind = .note, id: String? = nil) -> AgentMention {
            AgentMention(kind: kind, id: id ?? name, name: name, detail: detail, uri: "file:///x/\(name)")
        }

        print("认出正在输入的 @")
        check(q("@") == "", "只打了 @ = 空查询")
        check(q("@abc") == "abc", "行首 @abc")
        check(q("看看 @极限") == "极限", "空白后的 @，中文查询")
        check(q("第一行\n@note") == "note", "换行后的 @")
        check(q("mail a@b.com") == nil, "邮箱里的 @ 不算")
        check(q("@ab cd") == nil, "@ 与光标之间有空白 = 已经不在输入提及了")
        check(q("@abc def", 4) == "abc", "光标在中间：只看光标前")
        check(q("hello") == nil, "没有 @")
        check(q("") == nil, "空串")
        check(q("@a@b") == nil, "紧挨着的第二个 @ 前面不是空白，不算")
        let r = AgentMentionMatch.activeQuery(in: "问 @lim" as NSString, caret: 6)
        check(r?.range == NSRange(location: 2, length: 4), "范围从 @ 起到光标（整段替换用）")

        print("排序")
        let items = [m("Calculus Notes.md", "Notes / 数学"), m("limit.md", "Notes"), m("Linear Algebra.pdf", "线性代数", kind: .pdf),
                     m("sublime.md", "Notes"), m("Élan.md", "Notes"), m("极限.md", "Notes / 数学")]
        check(AgentMentionMatch.rank(items, query: "").map(\.name) == items.map(\.name), "空查询 = 原顺序")
        check(AgentMentionMatch.rank(items, query: "li").first?.name == "limit.md", "开头命中排第一（短的在前）")
        let li = AgentMentionMatch.rank(items, query: "li").map(\.name)
        check(li.firstIndex(of: "Linear Algebra.pdf")! < li.firstIndex(of: "sublime.md")!, "开头命中 > 中间含")
        check(AgentMentionMatch.rank(items, query: "LIM").first?.name == "limit.md", "不分大小写")
        check(AgentMentionMatch.rank(items, query: "elan").first?.name == "Élan.md", "不分变音符号")
        check(AgentMentionMatch.rank(items, query: "极限").first?.name == "极限.md", "中文名")
        check(AgentMentionMatch.rank(items, query: "数学").map(\.name) == ["Calculus Notes.md", "极限.md"], "第二行（所在目录）也能搜到，同分保持原顺序")
        check(AgentMentionMatch.rank(items, query: "线性").first?.name == "Linear Algebra.pdf", "PDF 按书名搜到")
        check(AgentMentionMatch.rank(items, query: "cln").first?.name == "Calculus Notes.md", "模糊：按顺序出现各字")
        check(AgentMentionMatch.rank(items, query: "zzz").isEmpty, "都不中 = 空（浮窗收起）")
        let many = (0..<120).map { m("n\($0).md") }
        check(AgentMentionMatch.rank(many, query: "").count == 50, "空查询最多 50 条")
        check(AgentMentionMatch.rank(many, query: "n", limit: 8).count == 8, "limit 生效")
        check(AgentMentionMatch.subsequenceGaps("ac", in: "abc") == 1, "模糊的间隔数")
        check(AgentMentionMatch.subsequenceGaps("ca", in: "abc") == nil, "顺序不对不中")

        print("发送时附哪些")
        let a = m("a.md"), b = m("b b.md"), c = m("c.pdf", kind: .pdf)
        let sent = AgentMention.stillReferenced([a, b, c, a], in: "看 @a.md 和 @b b.md 的区别")
        check(sent.map(\.name) == ["a.md", "b b.md"], "删掉的不附、重复的去重、保持先后（名字带空格也行）")
        check(AgentMention.stillReferenced([a], in: "没有提及").isEmpty, "正文里没了就不附")
        let samePdf = m("x.pdf", kind: .pdf, id: "D1"), sameNote = m("x.pdf", kind: .note, id: "D1")
        check(AgentMention.stillReferenced([samePdf, sameNote], in: "@x.pdf").count == 2, "种类不同的同 id 不算重复")
        check(c.token == "@c.pdf" && c.mimeType == "application/pdf" && a.mimeType == "text/markdown", "token / mimeType")

        print("侧栏「在 Agent 中引用」的几种（2026-10-31，ACP-AGENT-PLAN.md §11）")
        let folder = AgentMention(kind: .folder, id: "ws\u{1}数学", name: "数学/", detail: "笔记 / 数学", uri: "file:///n/数学",
                                  info: "A folder of Markdown notes … list_markdown_notes")
        check(folder.agentDescription == folder.info && folder.mimeType == "inode/directory", "目录：说明用构造时写好的那句、mime 是目录")
        let ex = AgentMention(kind: .exercises, id: "ex:all", name: "全部习题", detail: "", uri: "unireader://open", info: "exercises …")
        check(ex.mimeType == nil && ex.agentDescription == "exercises …" && ex.token == "@全部习题", "习题组：没有 mime、名字可以是中文")
        check(m("p.pdf", kind: .pdf).agentDescription.contains("document_id"), "PDF 的说明仍是固定那句（不看 info）")
        check(AgentMention.stillReferenced([ex, folder], in: "@全部习题 和 @数学/ 有什么").count == 2, "新几种照样按正文里还在不在附上")

        print("PDF 的名字用书名（2026-11-10：工作区副本文件名是 UUID / 哈希，插进去像编号）")
        check(AgentMention.pdfName(title: "高等数学 上册") == "高等数学 上册.pdf", "书名 + .pdf（带空格也行）")
        check(AgentMention.pdfName(title: "Notes.PDF") == "Notes.PDF", "书名自己带 .pdf（不分大小写）就不再加")
        let gs = m(AgentMention.pdfName(title: "高数"), kind: .pdf, id: "G1")
        let gsx = m(AgentMention.pdfName(title: "高数习题"), kind: .pdf, id: "G2")
        check(AgentMention.stillReferenced([gs, gsx], in: "看 @高数习题.pdf").map(\.id) == ["G2"], "名字是另一本的前缀也不会误附")

        print("@ 候选里的目录（2026-11-10「@ 引用目录」）")
        let pool = [m("极限.md", "笔记 / 数学"), m("数学/", "笔记 / 数学", kind: .folder, id: "ws\u{1}数学"),
                    m("数学分析.pdf", kind: .pdf, id: "P1")]
        check(AgentMentionMatch.rank(pool, query: "数学").map(\.name) == ["数学/", "数学分析.pdf", "极限.md"],
              "打目录名：目录（名字最短）排在最前，第二行命中的笔记在后")

        print("引用某一道题（2026-11-12，ACP-AGENT-PLAN.md §15）")
        let q1 = AgentMention(kind: .exercise, id: "E1", name: "高数 · 第 12 页 · 题号 3", detail: "第一章",
                              uri: "unireader://open?doc=D&page=12", info: "One exercise … exercise_id E1 …")
        let q2 = AgentMention(kind: .exercise, id: "E2", name: "高数 · 第 12 页 · 题号 4", detail: "第一章",
                              uri: "unireader://open?doc=D&page=12", info: "One exercise … exercise_id E2 …")
        check(q1.mimeType == nil && q1.agentDescription.contains("exercise_id E1"), "单题：没有 mime、说明里带 exercise_id")
        let qs = AgentMention.stillReferenced([q1, q2, q1], in: "比较 @高数 · 第 12 页 · 题号 3 和 @高数 · 第 12 页 · 题号 4 有什么不同")
        check(qs.map(\.id) == ["E1", "E2"], "名字里有空格和 ·：照样按正文认出来、去重")
        check(AgentMention.stillReferenced([q1, q2], in: "只问 @高数 · 第 12 页 · 题号 4").map(\.id) == ["E2"], "删掉一道 = 不附它")
        check(AgentMention.stillReferenced([q1, ex], in: "@高数 · 第 12 页 · 题号 3 @全部习题").count == 2, "单题与习题组是两种，不互相去重")

        print("通用排序（⌘P 快速打开也用，QUICK-OPEN-PLAN.md）")
        struct Row { var title: String; var detail: String }
        let rows = [Row(title: "高等数学 上册", detail: "PDF"), Row(title: "极限笔记", detail: "Markdown 笔记 · 数学"),
                    Row(title: "高数 · 第一章 函数与极限", detail: "习题 · 共 12 题"), Row(title: "草稿", detail: "画板笔记")]
        let rk = { (q: String) in AgentMentionMatch.rank(rows, query: q, name: \.title, detail: \.detail).map(\.title) }
        check(rk("") == rows.map(\.title), "空查询 = 原顺序")
        check(rk("极限") == ["极限笔记", "高数 · 第一章 函数与极限"], "名字开头 > 名字里含")
        check(rk("画板") == ["草稿"], "第二行里含也算（按类别搜）")
        check(rk("高数").first == "高数 · 第一章 函数与极限", "开头命中排第一")
        check(rk("gdsx").isEmpty, "都不中 → 没有")
        check(AgentMentionMatch.rank(rows, query: "", limit: 2, name: \.title, detail: \.detail).count == 2, "条数上限")

        print("— 回放：Agent 把 @ 附件转成的文字（isLinkEcho，ACP-AGENT-PLAN §17）")
        check(AgentMention.isLinkEcho("/Users/xvan/Library/Application Support/UniReader/Servers/x.tech/101学习区.unrd/PDFs/d858.pdf"), "Kimi：本机绝对路径（带空格、中文）")
        check(AgentMention.isLinkEcho("  /Users/xvan/Project/ObsidianVault/思修/06. 法律建设.md\n"), "前后空白 / 换行剪掉")
        check(AgentMention.isLinkEcho("[@06. 法律建设.md](file:///Users/xvan/Project/a%20b/06.%20x.md)"), "Claude Code：[@名字](file://…)")
        check(AgentMention.isLinkEcho("file:///Users/xvan/a.pdf") && AgentMention.isLinkEcho("unireader://open?ws=%2Fa&doc=1"), "原样的 file:// / unireader:// 链接")
        check(AgentMention.isLinkEcho("@/Users/xvan/notes/a.md") && AgentMention.isLinkEcho("~/Documents/读书/a.pdf"), "@/路径、~/路径")
        check(!AgentMention.isLinkEcho("/compact") && !AgentMention.isLinkEcho("/model kimi"), "斜杠命令不算（不到三级）")
        check(!AgentMention.isLinkEcho("继续"), "普通的话不算")
        check(!AgentMention.isLinkEcho("看看 /Users/xvan/a/b.pdf 这个文件"), "一句话里提到路径不算")
        check(!AgentMention.isLinkEcho("/Users/xvan/a/b.pdf\n/Users/xvan/a/c.pdf"), "多行不算（整块只能是一样东西）")
        check(!AgentMention.isLinkEcho("[文档](https://example.com/a)"), "网页链接不算")
        let kimiTag = #"<resource_link uri="unireader://open?ws=%2FUsers%2Fxvan%2F408.unrd&amp;wsid=FADC&amp;doc=4810&amp;page=22" name="2027计算机网络_高清带书签版 · Page 22 · No. 11" />"#
        check(AgentMention.isLinkEcho(kimiTag), "Kimi：<resource_link uri=… name=… />（习题引用，用户截图原样）")
        check(AgentMention.isLinkEcho(kimiTag + "\n" + kimiTag), "几个标签一块（中间换行）也认")
        check(AgentMention.isLinkEcho(#"<resource_link uri="file:///a/b.pdf" name="b.pdf">PDF</resource_link>"#), "成对写法也认")
        check(!AgentMention.isLinkEcho(kimiTag + " 用这一题来测试"), "标签后面还有话不算")
        check(!AgentMention.isLinkEcho("<resource_linker />"), "名字不对的标签不算")

        print("\n\(pass) 通过，\(fail) 失败")
    }
}
