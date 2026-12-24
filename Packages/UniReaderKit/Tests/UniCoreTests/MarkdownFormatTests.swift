import Foundation
import Testing
@testable import UniCore

/// iOS 键盘上方工具条的几个按钮。
@Suite struct MarkdownFormatTests {
    /// `|` 标出选区（一个 = 光标，两个 = 选中一段）；结果同样标出来。
    func run(_ s: String, _ f: (String, NSRange) -> MarkdownFormat) -> String {
        let parts = s.components(separatedBy: "|"), text = parts.joined()
        let a = (parts[0] as NSString).length, b = parts.count > 2 ? (parts[1] as NSString).length : 0
        let r = f(text, NSRange(location: a, length: b))
        let out = NSMutableString(string: (text as NSString).replacingCharacters(in: r.range, with: r.replacement))
        if r.selection.length > 0 { out.insert("|", at: NSMaxRange(r.selection)) }
        out.insert("|", at: r.selection.location)
        return out as String
    }
    func bold(_ s: String) -> String { run(s) { MarkdownFormat.wrap($0, $1, open: "**", close: "**") } }
    func line(_ s: String, _ k: MarkdownFormat.Line) -> String { run(s) { MarkdownFormat.toggleLines($0, $1, k) } }

    @Test func boldTogglesAndKeepsSelection() {
        #expect(bold("求|极限|吧") == "求**|极限|**吧")
        #expect(bold("求**|极限|**吧") == "求|极限|吧")
        #expect(bold("求|**极限**|吧") == "求|极限|吧")
        #expect(bold("空|") == "空**|**")
        #expect(bold("空**|**") == "空|")
        #expect(bold("😀|极限|") == "😀**|极限|**")   // 位置按 UTF-16 算
    }

    @Test func headingCycles() {
        #expect(line("极|限", .heading) == "# 极|限")
        #expect(line("# 极|限", .heading) == "## 极|限")
        #expect(line("### 极|限", .heading) == "极|限")
        #expect(line("前\n- 极|限\n后", .heading) == "前\n# 极|限\n后")
        #expect(line("|", .heading) == "# |")
    }

    @Test func listAndTask() {
        #expect(line("极|限", .bullet) == "- 极|限")
        #expect(line("- 极|限", .bullet) == "极|限")
        #expect(line("- [x] 极|限", .bullet) == "- 极|限")        // 待办换成普通列表
        #expect(line("  1. 极|限", .task) == "  - [ ] 极|限")      // 缩进留着
        #expect(line("- [ ] 极|限", .task) == "极|限")
        #expect(line("- |极限", .task) == "- [ ] |极限")
    }

    /// 几行一起：空行跳过；有一行不是就全改成是，全都是才去掉。
    @Test func manyLines() {
        #expect(line("|一\n\n- 二|\n三", .bullet) == "|- 一\n\n- 二|\n三")
        #expect(line("|- 一\n- 二|\n三", .bullet) == "|一\n二|\n三")
    }
}
