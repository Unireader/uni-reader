import Foundation
import Testing
@testable import UniCore

/// 从本机文件批量导入的纯逻辑（`MCP-PLAN.md §41`）：路径、读文件、题库文件与调用参数合并、整套资料清单。
@Suite struct MCPImportFilesTests {
    func reason(_ f: () throws -> Void) -> String? {
        do { try f(); return nil } catch let e as MCPInvalidParams { return e.message } catch let e as MCPToolError { return e.message } catch { return "\(error)" }
    }

    let base = URL(fileURLWithPath: "/tmp/资料")

    @Test func resolvePaths() throws {
        #expect(try MCPImportFiles.resolve("/a/b/../c", base: nil, what: "x").path == "/a/c", "绝对路径照用（规整掉 ..）")
        #expect(try MCPImportFiles.resolve("笔记/第一章", base: base, what: "x").path == "/tmp/资料/笔记/第一章", "相对路径按清单目录算")
        #expect(try MCPImportFiles.resolve("~/x", base: nil, what: "x").path.hasSuffix("/x"), "~ 展开")
        #expect(reason { _ = try MCPImportFiles.resolve("rel", base: nil, what: "file") }?.contains("absolute path") == true, "工具参数要绝对路径")
        #expect(reason { _ = try MCPImportFiles.resolve("  ", base: base, what: "file") } == "file: the path is empty")
    }

    @Test func readFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcpimport-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let md = dir.appendingPathComponent("a.md")
        try Data("\u{FEFF}# 标题\n正文".utf8).write(to: md)
        #expect(try MCPImportFiles.readText(md, what: "file") == "# 标题\n正文", "去掉 BOM")
        let bad = dir.appendingPathComponent("b.json")
        try Data("{\"exercises\": [".utf8).write(to: bad)
        #expect(reason { _ = try MCPImportFiles.readJSON(bad, what: "file") }?.contains("is not valid JSON") == true)
        #expect(reason { _ = try MCPImportFiles.readText(dir.appendingPathComponent("无.md"), what: "file") }?.hasPrefix("file not found") == true)
        #expect(reason { _ = try MCPImportFiles.readText(dir, what: "file") }?.contains("is a folder") == true)
        let latin = dir.appendingPathComponent("c.md")
        try Data([0xFF, 0xFE, 0x00]).write(to: latin)
        #expect(reason { _ = try MCPImportFiles.readText(latin, what: "file") }?.contains("not UTF-8") == true)
    }

    @Test func exerciseFileMerge() throws {
        let q: [String: Any] = ["stem": "1+1=?", "type": "subjective"]
        // 数组 = 题目
        let a = try MCPImportFiles.exerciseArguments(fileJSON: [q, q], call: ["file": "/f.json", "group": "数学"], file: "f")
        #expect((a["exercises"] as? [Any])?.count == 2 && a["group"] as? String == "数学" && a["file"] == nil)
        // 对象：文件里的补空缺，调用里明给的优先；null 不算给了
        let obj: [String: Any] = ["exercises": [q], "group": "文件里的", "chapters": "none", "passages": []]
        let b = try MCPImportFiles.exerciseArguments(fileJSON: obj, call: ["group": "调用里的", "chapters": NSNull()], file: "f")
        #expect(b["group"] as? String == "调用里的" && b["chapters"] as? String == "none" && b["passages"] != nil)
        // 拼错的键、空题、超上限、不是数组也不是对象
        #expect(reason { _ = try MCPImportFiles.exerciseArguments(fileJSON: ["exercise": [q]], call: [:], file: "f") }?.contains("unknown key(s) exercise") == true)
        #expect(reason { _ = try MCPImportFiles.exerciseArguments(fileJSON: [Any](), call: [:], file: "f") }?.contains("has no exercises") == true)
        let many = Array(repeating: q as Any, count: MCPImportFiles.maxExercisesPerFile + 1)
        #expect(reason { _ = try MCPImportFiles.exerciseArguments(fileJSON: many, call: [:], file: "f") }?.contains("split it") == true)
        #expect(reason { _ = try MCPImportFiles.exerciseArguments(fileJSON: "x", call: [:], file: "f") }?.contains("must hold an array") == true)
        // 多于 50 题照收（工具参数里那个上限不管文件）
        #expect((try MCPImportFiles.exerciseArguments(fileJSON: Array(repeating: q as Any, count: 120), call: [:], file: "f")["exercises"] as? [Any])?.count == 120)
    }

    @Test func manifestParse() throws {
        let json: [String: Any] = [
            "workspace": "13009", "overwrite": true,
            "notes": ["笔记", ["folder": "/abs/讲义", "into": "13009/讲义", "source": "Obsidian", "overwrite": false]],
            "web_pages": [["folder": "网页", "each_subfolder": true], ["folder": "课件/一", "title": "第一课", "start_page": "a.html"]],
            "exercises": "题库/第一章.json",
        ]
        let m = try ImportManifest.parse(json, base: base)
        #expect(m.workspace == "13009")
        #expect(m.notes.count == 2 && m.notes[0].folder.path == "/tmp/资料/笔记" && m.notes[0].into == nil && m.notes[0].overwrite,
                "字符串项：相对清单目录、用总的 overwrite")
        #expect(m.notes[1].folder.path == "/abs/讲义" && m.notes[1].into == "13009/讲义" && m.notes[1].source == "Obsidian" && !m.notes[1].overwrite,
                "对象项：自己的 overwrite 优先")
        #expect(m.webPages[0].eachSubfolder && m.webPages[0].overwrite && m.webPages[1].title == "第一课" && m.webPages[1].startPage == "a.html")
        #expect(m.exercises.count == 1 && m.exercises[0].file.path == "/tmp/资料/题库/第一章.json", "只有一项时可以不写成数组")
        let plain = try ImportManifest.parse(["notes": "n"], base: base)
        #expect(plain.notes[0].overwrite == false, "默认不覆盖")
    }

    @Test func manifestErrors() {
        func err(_ j: Any) -> String { reason { _ = try ImportManifest.parse(j, base: base) } ?? "未报错" }
        #expect(err([Any]()).contains("must be a JSON object"))
        #expect(err([String: Any]()).contains("lists nothing"))
        #expect(err(["note": ["a"]]).contains("unknown key(s) note"), "拼错的顶层键")
        #expect(err(["notes": [["path": "a"]]]).contains("notes[0]: unknown key(s) path"))
        #expect(err(["notes": [["into": "a"]]]) == "notes[0].folder is required")
        #expect(err(["notes": [3]]).contains("notes[0] must be a path or an object"))
        #expect(err(["web_pages": [["folder": "a", "each_subfolder": true, "title": "t"]]]).contains("cannot be used with each_subfolder"))
        #expect(err(["exercises": [["file": "a.json", "chapters": "byhand"]]]) == "exercises[0].chapters must be \"toc\" or \"none\"")
        #expect(err(["notes": ["a"], "overwrite": "yes"]) == "manifest.overwrite must be true or false")
    }
}
