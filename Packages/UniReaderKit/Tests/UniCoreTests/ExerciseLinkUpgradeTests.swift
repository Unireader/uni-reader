import Foundation
import Testing
@testable import UniCore

/// 数据升级：习题长链接改短（`ExerciseLinkUpgrade`）。🔴 安卓 `ExLinkUpgradeTest` 用同一组例子，改一边要同步另一边。
@Suite struct ExerciseLinkUpgradeTests {
    let ws = "FADCCB32-8652-4668-9471-6A6EB96EB8A7"
    let a = "09C0A673-958B-498B-B063-F4E53FC10EA1"
    let b = "ABCDEF12-0000-4000-8000-000000000001"
    let c = "ABCDEF12-1111-4000-8000-000000000002"
    var ids: [String: String] { ExerciseLinkUpgrade.shortIds([a, b, c.lowercased()]) }

    @Test func shortIds() {
        #expect(ids[a] == "09C0A673", "不撞：8 位")
        #expect(ids[b] == "ABCDEF12-000" && ids[c] == "ABCDEF12-111", "前 8 位撞了：12 位（键是大写的完整 id）")
        let same12 = ["ABCDEF12-0000-4000-8000-000000000001", "ABCDEF12-0000-4000-8000-000000000009"]
        #expect(Set(ExerciseLinkUpgrade.shortIds(same12).values) == Set(same12), "12 位也撞：写全长")
    }

    @Test func rewrite() {
        let long = "unireader://open?ws=%2FUsers%2Fxvan%2FLibrary%2FApplication%20Support%2FUniReader%2FServers%2Fu%2F408%E5%AD%A6%E4%B9%A0%E5%8C%BA.unrd&wsid=\(ws)&ex=\(a)"
        let text = """
        | 年份 | 题 |
        |---|---|
        | 2024 | [2024 #21](\(long)) |
        | 2023 | [2023 #1](unireader://open?ws=%2Fa.unrd&ex=\(b)&redo=1) |
        尖括号 <unireader://open?ex=\(c.lowercased())> 光秃 unireader://open?wsid=\(ws)&ex=\(a)
        `[代码](\(long))`
        ```
        \(long)
        ```
        别的工作区 [x](unireader://open?wsid=00000000-0000-0000-0000-000000000000&ex=\(a))
        带页码 [p](unireader://open?ws=%2Fa.unrd&doc=D1&page=3&ex=\(a))
        没有的题 [n](unireader://open?ws=%2Fa.unrd&ex=99999999-0000-0000-0000-000000000000)
        已是短的 [s](unireader://open?wsid=\(ws)&ex=09C0A673)
        """
        let r = ExerciseLinkUpgrade.rewrite(text, workspaceId: ws, shortIds: ids)
        #expect(r?.count == 4, "表格里的、带 redo 的、尖括号、光秃的（得到 \(r?.count ?? 0)）")
        let out = r?.text ?? ""
        #expect(out.contains("| 2024 | [2024 #21](unireader://open?wsid=\(ws)&ex=09C0A673) |"), "表格那一行只换地址")
        #expect(out.contains("[2023 #1](unireader://open?wsid=\(ws)&ex=ABCDEF12-000&redo=1)"), "撞了用 12 位；redo 照留")
        #expect(out.contains("<unireader://open?wsid=\(ws)&ex=ABCDEF12-111>"), "尖括号的、小写 id")
        #expect(out.contains("`[代码](\(long))`") && out.contains("```\n\(long)\n```"), "代码里的不动")
        #expect(out.contains("wsid=00000000-0000-0000-0000-000000000000&ex=\(a)"), "别的工作区的不动")
        #expect(out.contains("doc=D1&page=3&ex=\(a)"), "带别的定位参数的不动")
        #expect(out.contains("ex=99999999-0000-0000-0000-000000000000"), "认不出的题不动")
        #expect(ExerciseLinkUpgrade.rewrite(out, workspaceId: ws, shortIds: ids) == nil, "再跑一遍：没有要改的（幂等）")
        #expect(ExerciseLinkUpgrade.rewrite("没有链接", workspaceId: ws, shortIds: ids) == nil)
        #expect(ExerciseLinkUpgrade.rewrite(text, workspaceId: "", shortIds: ids) == nil, "没有工作区 UUID：不改")
        #expect(ExerciseLinkUpgrade.rewrite("---\nsrc: \(long)\n---\n正文\n", workspaceId: ws, shortIds: ids) == nil, "frontmatter 里的不动")
        #expect(ExerciseLinkUpgrade.rewrite("[x](unireader://open?wsid=\(ws.lowercased())&ex=\(a))", workspaceId: ws, shortIds: ids)?.count == 1,
                "工作区 UUID 大小写不同也算同一个（安卓建的是小写）")
        // 别的字一个不动：把改过的地址换回去就是原文
        let back = (r?.text ?? "")
            .replacingOccurrences(of: "[2024 #21](unireader://open?wsid=\(ws)&ex=09C0A673)", with: "[2024 #21](\(long))")
        #expect(back.components(separatedBy: "\n").filter { $0.contains("2024 #21") } == text.components(separatedBy: "\n").filter { $0.contains("2024 #21") })
    }
}
