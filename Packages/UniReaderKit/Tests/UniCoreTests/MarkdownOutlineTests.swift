import Foundation
import Testing
@testable import UniCore

/// Markdown 笔记的标题大纲（`MarkdownOutline`：认 `#` 标题、跳过 frontmatter 与代码块、建树）。
/// （由 `spike/markdown-outline-test.swift` 迁来，2026-12-06，清理方案第 49 项。）
@Suite struct MarkdownOutlineTests {
    @Test func markdownOutline() throws {
        var fails = 0
        func check(_ cond: Bool, _ msg: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation) {
            if !cond { fails += 1 }
            #expect(cond, Comment(rawValue: msg()), sourceLocation: sourceLocation)
        }
        let t = """
        ---
        title: x
        # not heading
        ---
        # 一级 #
        ## 二级
        #tag
        ```
        # code
        ```
           ### 三级 ##
        ####### 七
        ~~~
        ## in tilde
        ~~~
        ## 末尾
        """
        let h = MarkdownOutline.headings(in: t)
        check(h.map(\.title) == ["一级", "二级", "三级", "末尾"], "titles \(h.map(\.title))")
        check(h.map(\.level) == [1, 2, 3, 2], "levels")
        let tree = MarkdownOutlineNode.tree(from: h)
        check(tree.count == 1 && tree[0].children.count == 2 && tree[0].children[0].children.count == 1, "tree")
        print(fails == 0 ? "ALL PASS" : "\(fails) FAILED")
    }
}
