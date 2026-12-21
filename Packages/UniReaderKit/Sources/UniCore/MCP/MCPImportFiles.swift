import Foundation

/// 从本机文件批量导入的纯逻辑（2026-12-21 用户要：Agent 别把两三万字的笔记、整个题库塞进对话里一遍遍传，`MCP-PLAN.md §41`）：
/// 解析路径、读文件、`import_exercises` 的题库文件与调用参数合并、整套资料清单（`import_materials`）解析。
/// 碰 App 状态的执行在 `MCPFacade+Import.swift`。报错是英文（原样回给 Agent）。
public enum MCPImportFiles {
    /// 一个题库文件最多多少道题：从文件导入不受每次 50 题的限制，这里只防误把巨型文件塞进来。
    public static let maxExercisesPerFile = 5000
    /// 读进来的单个文本 / JSON 文件上限（字节）。
    public static let maxFileBytes = 64 * 1024 * 1024

    /// 本机路径：`~` 展开；相对路径按 `base`（清单所在目录）算，`base` 为 nil 时必须是绝对路径。
    public static func resolve(_ path: String, base: URL?, what: String) throws -> URL {
        let p = (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard !p.isEmpty else { throw MCPInvalidParams("\(what): the path is empty") }
        if p.hasPrefix("/") { return URL(fileURLWithPath: p).standardizedFileURL }
        guard let base else { throw MCPInvalidParams("\(what): give an absolute path (got \"\(path)\")") }
        return base.appendingPathComponent(p).standardizedFileURL
    }

    /// 读一个文本文件（UTF-8）。不在 / 是目录 / 太大 / 不是 UTF-8 → 说清楚是哪一种。
    public static func readText(_ url: URL, what: String) throws -> String {
        let data = try readData(url, what: what)
        guard let s = String(data: data, encoding: .utf8) else {
            throw MCPToolError("\(what) \(url.path) is not UTF-8 text")
        }
        return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
    }

    /// 读一个 JSON 文件。
    public static func readJSON(_ url: URL, what: String) throws -> Any {
        let data = try readData(url, what: what)
        do { return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) } catch {
            let ns = error as NSError
            let detail = (ns.userInfo[NSDebugDescriptionErrorKey] as? String) ?? ns.localizedDescription
            throw MCPToolError("\(what) \(url.path) is not valid JSON: \(detail)")
        }
    }

    private static func readData(_ url: URL, what: String) throws -> Data {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw MCPToolError("\(what) not found: \(url.path)")
        }
        guard !isDir.boolValue else { throw MCPToolError("\(what) \(url.path) is a folder, not a file") }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maxFileBytes else { throw MCPToolError("\(what) \(url.path) is larger than \(maxFileBytes / 1024 / 1024) MB") }
        do { return try Data(contentsOf: url) } catch {
            throw MCPToolError("cannot read \(what) \(url.path): \(error.localizedDescription)")
        }
    }

    // MARK: - import_exercises 的 file

    /// 题库文件里认的键（其余报错，免得拼错的键被悄悄忽略）。
    static let exerciseFileKeys = ["exercises", "passages", "group", "document_id", "chapters", "workspace"]

    /// `import_exercises` 带 `file`：文件里是题目数组，或一个对象 `{exercises, passages?, group?, document_id?, chapters?, workspace?}`
    /// （与工具入参同一套结构）。合并成一份入参：**调用里明给的优先**，文件里的补空缺；`exercises` 只能来自文件。
    public static func exerciseArguments(fileJSON: Any, call: MCPObject, file: String) throws -> MCPObject {
        var fromFile: MCPObject
        if let arr = fileJSON as? [Any] {
            fromFile = ["exercises": arr]
        } else if let obj = fileJSON as? [String: Any] {
            let unknown = obj.keys.filter { !exerciseFileKeys.contains($0) }.sorted()
            guard unknown.isEmpty else {
                throw MCPToolError("\(file): unknown key(s) \(unknown.joined(separator: ", ")); allowed: \(exerciseFileKeys.joined(separator: ", "))")
            }
            fromFile = obj
        } else {
            throw MCPToolError("\(file) must hold an array of exercises, or an object with an exercises array")
        }
        guard let list = fromFile["exercises"] as? [Any], !list.isEmpty else {
            throw MCPToolError("\(file) has no exercises (expected a non-empty exercises array)")
        }
        guard list.count <= maxExercisesPerFile else {
            throw MCPToolError("\(file) has \(list.count) exercises; at most \(maxExercisesPerFile) per file — split it into several files")
        }
        var out = fromFile
        for (k, v) in call where k != "file" && !(v is NSNull) { out[k] = v }
        return out
    }
}

/// 整套资料清单（`import_materials`）：一个 JSON 文件写明笔记目录、网页目录和题库文件，一次导进一个工作区。
/// 路径可写相对清单所在目录的。各项可以写成一个路径字符串，也可以写成带选项的对象。
public struct ImportManifest: Equatable {
    public struct Notes: Equatable {
        public var folder: URL
        /// 放进笔记源的哪个目录（相对源根）；nil = 用这个目录自己的名字；"" = 源根。
        public var into: String?
        /// 笔记源 id 或名字；nil = 工作区内建的 Notes。
        public var source: String?
        public var overwrite: Bool
    }

    public struct WebPages: Equatable {
        public var folder: URL
        public var title: String?
        public var startPage: String?
        /// 这个目录下每个子目录各是一份网页。
        public var eachSubfolder: Bool
        public var overwrite: Bool
    }

    public struct Exercises: Equatable {
        public var file: URL
        public var group: String?
        public var documentId: String?
        public var chapters: String?
    }

    public var workspace: String?
    public var notes: [Notes] = []
    public var webPages: [WebPages] = []
    public var exercises: [Exercises] = []

    public var isEmpty: Bool { notes.isEmpty && webPages.isEmpty && exercises.isEmpty }

    static let topKeys = ["workspace", "overwrite", "notes", "web_pages", "exercises"]

    /// 解析清单。`base` = 清单所在目录（相对路径按它算）。结构不对一律报错，指出是哪一项。
    public static func parse(_ json: Any, base: URL) throws -> ImportManifest {
        guard let top = json as? [String: Any] else {
            throw MCPToolError("the manifest must be a JSON object with notes, web_pages and/or exercises")
        }
        try checkKeys(top, topKeys, at: "manifest")
        let overwrite = try bool(top["overwrite"], "overwrite", at: "manifest") ?? false
        var m = ImportManifest(workspace: try string(top["workspace"], "workspace", at: "manifest"))
        for (i, item, at) in try items(top["notes"], "notes") {
            let o = try entry(item, pathKey: "folder", keys: ["folder", "into", "source", "overwrite"], at: at)
            m.notes.append(Notes(folder: try MCPImportFiles.resolve(o.path, base: base, what: "notes[\(i)]"),
                                 into: try string(o.obj["into"], "into", at: at),
                                 source: try string(o.obj["source"], "source", at: at),
                                 overwrite: try bool(o.obj["overwrite"], "overwrite", at: at) ?? overwrite))
        }
        for (i, item, at) in try items(top["web_pages"], "web_pages") {
            let o = try entry(item, pathKey: "folder", keys: ["folder", "title", "start_page", "each_subfolder", "overwrite"], at: at)
            let each = try bool(o.obj["each_subfolder"], "each_subfolder", at: at) ?? false
            let title = try string(o.obj["title"], "title", at: at), start = try string(o.obj["start_page"], "start_page", at: at)
            if each, title != nil || start != nil {
                throw MCPToolError("\(at): title and start_page cannot be used with each_subfolder (each page gets its own)")
            }
            m.webPages.append(WebPages(folder: try MCPImportFiles.resolve(o.path, base: base, what: "web_pages[\(i)]"),
                                       title: title, startPage: start, eachSubfolder: each,
                                       overwrite: try bool(o.obj["overwrite"], "overwrite", at: at) ?? overwrite))
        }
        for (i, item, at) in try items(top["exercises"], "exercises") {
            let o = try entry(item, pathKey: "file", keys: ["file", "group", "document_id", "chapters"], at: at)
            let chapters = try string(o.obj["chapters"], "chapters", at: at)
            if let chapters, !["toc", "none"].contains(chapters) {
                throw MCPToolError("\(at).chapters must be \"toc\" or \"none\"")
            }
            m.exercises.append(Exercises(file: try MCPImportFiles.resolve(o.path, base: base, what: "exercises[\(i)]"),
                                         group: try string(o.obj["group"], "group", at: at),
                                         documentId: try string(o.obj["document_id"], "document_id", at: at),
                                         chapters: chapters))
        }
        guard !m.isEmpty else { throw MCPToolError("the manifest lists nothing to import (notes, web_pages, exercises are all empty)") }
        return m
    }

    // MARK: - 小工具

    private static func items(_ v: Any?, _ key: String) throws -> [(Int, Any, String)] {
        guard let v, !(v is NSNull) else { return [] }
        let arr: [Any] = (v as? [Any]) ?? [v]   // 只有一项时也可以不写成数组
        return arr.enumerated().map { ($0.offset, $0.element, "\(key)[\($0.offset)]") }
    }

    /// 一项：路径字符串，或 `{<pathKey>: 路径, 其他选项…}`。
    private static func entry(_ item: Any, pathKey: String, keys: [String], at: String) throws -> (path: String, obj: [String: Any]) {
        if let s = item as? String { return (s, [:]) }
        guard let obj = item as? [String: Any] else { throw MCPToolError("\(at) must be a path or an object with \(pathKey)") }
        try checkKeys(obj, keys, at: at)
        guard let p = obj[pathKey] as? String, !p.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw MCPToolError("\(at).\(pathKey) is required")
        }
        return (p, obj)
    }

    private static func checkKeys(_ obj: [String: Any], _ allowed: [String], at: String) throws {
        let unknown = obj.keys.filter { !allowed.contains($0) }.sorted()
        guard unknown.isEmpty else {
            throw MCPToolError("\(at): unknown key(s) \(unknown.joined(separator: ", ")); allowed: \(allowed.joined(separator: ", "))")
        }
    }

    private static func string(_ v: Any?, _ key: String, at: String) throws -> String? {
        guard let v, !(v is NSNull) else { return nil }
        guard let s = v as? String else { throw MCPToolError("\(at).\(key) must be a string") }
        return s
    }

    private static func bool(_ v: Any?, _ key: String, at: String) throws -> Bool? {
        guard let v, !(v is NSNull) else { return nil }
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw MCPToolError("\(at).\(key) must be true or false") }
        return n.boolValue
    }
}
