import Foundation
import UniStore

/// 随 App 发的示例工作区（`docs/STARTER-WORKSPACE.md`）：一本使用指南 PDF、几篇笔记、一张画板，第一次打开 App 时拷一份出来用。
/// 内容在仓库 `starter/seed/<平台>/Starter/<语言>/`，编译时原样放进 App 包（包里只读，所以要先拷出来再开）。
/// Mac 与 iOS 共用；什么算「第一次打开」、放哪、开哪几个标签归各端自己。安卓对照实现 `local/StarterWorkspace.kt`。
public enum StarterWorkspace {
    /// 装好的一份：工作区在哪、那本指南的文档 id、清单那篇笔记。
    public struct Installed {
        public let folder: URL
        public let documentId: String
        public let note: NoteRef
    }

    /// 每种语言一份：目录名 → 清单那篇笔记（`Notes/` 里的文件名）。
    static let checklists = ["zh-Hans": "从这里开始.md", "en": "Start here.md"]

    /// App 包里跟界面语言对应的那一份；没带 → nil。
    public static func seed(in bundle: Bundle = .main) -> URL? {
        let zh = bundle.preferredLocalizations.first?.hasPrefix("zh") ?? false
        guard let dir = bundle.resourceURL?.appendingPathComponent("Starter/\(zh ? "zh-Hans" : "en")", isDirectory: true),
              FileManager.default.fileExists(atPath: dir.appendingPathComponent("UniReader/library.sqlite").path) else { return nil }
        return dir
    }

    /// 拷到 `dest`（`….unrd`，不许已存在）。先拷到旁边的临时目录、改好再挪过去：中途失败不留半个工作区。
    /// 🔴 每一份都给新的 `workspace_id`：同步、离线副本、搜索索引都按它认工作区，两台设备各拷一份不能被当成同一个。
    public static func install(seed: URL, to dest: URL, name: String, now: Date = .now) throws -> Installed {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: dest.path) else { throw CocoaError(.fileWriteFileExists) }
        let parent = dest.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let tmp = parent.appendingPathComponent(".starter-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        try fm.copyItem(at: seed, to: tmp)
        guard let documentId = try personalize(tmp, name: name, now: now), let note = checklists[seed.lastPathComponent] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try fm.moveItem(at: tmp, to: dest)
        return Installed(folder: dest, documentId: documentId, note: NoteRef(sourceID: NoteRoot.workspaceID, relPath: note))
    }

    /// 给身份、起名字，时间改成现在（不然「添加于」显示的是做这份示例的那天）。返回那本指南的文档 id。
    private static func personalize(_ folder: URL, name: String, now: Date) throws -> String? {
        let store = try LibraryStore(workspaceFolder: folder)   // 示例的库结构比本版本旧时在这里升级
        defer { store.close() }
        try store.setMeta("workspace_id", UUID().uuidString)
        try store.setMeta("created_at", ISO.string(now))
        try store.setWorkspaceName(name)
        let at = SQLiteDB.Value.text(ISO.string(now))
        try store.connection.transaction {
            try store.connection.run("UPDATE document SET added_at=?, last_opened_at=?", [at, at])
            try store.connection.run("UPDATE variant SET added_at=?", [at])
            try store.connection.run("UPDATE board_note SET created_at=?", [at])
        }
        store.checkpointTruncate()
        return try store.allDocuments().first?.id
    }
}
