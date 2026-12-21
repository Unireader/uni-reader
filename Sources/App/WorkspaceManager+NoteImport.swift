import Foundation
import CryptoKit
import UniCore
import UniStore

/// 把现有笔记目录复制进工作区、引用转为导入（清理方案 T18 从 WorkspaceManager+Markdown 拆出）。
extension WorkspaceManager {
    // MARK: - 导入（把一个现有笔记目录**复制**进工作区）

    struct MarkdownImportReport {
        var folderName = ""
        var notes = 0
        var files = 0
        /// 正文里 `[[…]]` 指到的名字里，导完之后仍然解析不到的那些。
        var unresolved: [String] = []
        var failed: [(path: String, reason: String)] = []
        /// `Notes/` 下已有同名目录、合并进去了。
        var merged = false
        /// 合并时内容没变、没动的文件数。
        var unchanged = 0
        /// 合并时内容不同、旧的先进废纸篓再覆盖的文件（相对导入目录）。
        var replaced: [String] = []
        /// 合并时内容不同、因为不许覆盖留着没动的文件（相对导入目录；只有 MCP `import_markdown` 不带 overwrite 时会有）。
        var skipped: [String] = []
        /// 目录外（vault 别处）一起搬进来的图片数。
        var externalImages = 0
        /// 正文里引用了、哪儿都找不到的图片。
        var missingImages: [String] = []
        var isEmpty: Bool { notes == 0 && unchanged == 0 && failed.isEmpty }
    }

    /// 把一个目录**整个复制**进 `Notes/<目录名>/`，一个字节都不改（红线：`[[…]]` 不许动）。
    /// 附件跟着原相对路径一起进来，所以 `![[attachments/图.png]]` 照样能显示。
    /// 选的是 vault 里的子目录时，笔记引用到的 vault 别处的图片按 vault 内相对路径一起搬进来；
    /// `Notes/` 下已有同名目录就合并进去（内容不同的旧文件先进废纸篓再覆盖）。2026-11-17 用户定。
    /// `folderName`：放进 `Notes/` 用的目录名，nil = 选中目录自己的名字（「转为导入」传引用源的显示名）。
    @discardableResult
    func importMarkdown(from sourceDir: URL, folderName: String? = nil) throws -> MarkdownImportReport {
        guard let folder else { throw MarkdownError.noWorkspace }
        let src = sourceDir.standardizedFileURL
        if src.path == folder.standardizedFileURL.path
            || src.path.hasPrefix(folder.standardizedFileURL.path + "/") {
            throw MarkdownError.sourceInsideWorkspace
        }
        let notesRoot = folder.appendingPathComponent(NoteRoot.workspaceDir, isDirectory: true)
        let target = importFolderName(in: notesRoot, want: folderName?.trimmed.nonEmpty ?? src.lastPathComponent)
        return try copyNotesFolder(src, to: notesRoot, folder: target.name, sourceID: NoteRoot.workspaceID,
                                   merged: target.merged, overwrite: true)
    }

    /// 导入目录在 `root` 下叫什么：已有同名**目录**（不分大小写，沿用它原来的写法）→ 合并进去；同名的是文件 → 避让成 `-2`。
    private func importFolderName(in root: URL, want raw: String) -> (name: String, merged: Bool) {
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let want = MarkdownImport.safeFileName(raw)
        if let same = existing.first(where: { $0.lowercased() == want.lowercased()
            && NoteRoot.directoryExists(root.appendingPathComponent($0).path) }) {
            return (same, true)
        }
        var used = Set(existing.map { $0.lowercased() })
        return (MarkdownImport.availablePath(want, used: &used), false)
    }

    /// MCP `import_markdown`（2026-12-21 用户要，`MCP-PLAN.md §41`）：把一个本机目录复制进**任意笔记源的任意目录**，子目录原样保留。
    /// `folder`：相对源根的落点，nil = 源根下用这个目录自己的名字（同界面「导入笔记目录…」，已有同名目录就合并）、"" = 直接放进源根。
    /// `overwrite`：内容不同的同名文件——true 旧的先进废纸篓再覆盖（同界面），false 留着不动、记进 `skipped`。
    /// 内容一样的永远不动；正文一个字节不改（红线 9）。镜像（只读）的源、本机没有的引用目录不收。
    func importMarkdown(from sourceDir: URL, sourceID: String, folder: String?, overwrite: Bool) throws -> MarkdownImportReport {
        try requireWritable(sourceID)
        guard let srcRoot = noteSource(id: sourceID), let root = noteRootURL(srcRoot),
              srcRoot.kind == .workspace || NoteRoot.directoryExists(root.path) else { throw MarkdownError.referenceNotHere }
        let src = sourceDir.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: src.path, isDirectory: &isDir), isDir.boolValue else { throw MarkdownError.notAFolder }
        let rootPath = root.standardizedFileURL.path
        let inside = { (a: String, b: String) in a == b || a.hasPrefix(b + "/") }
        if let ws = self.folder?.standardizedFileURL.path, inside(src.path, ws) { throw MarkdownError.sourceInsideWorkspace }
        if inside(src.path, rootPath) || inside(rootPath, src.path) { throw MarkdownError.overlapsTarget }
        let rel: String
        var merged = false
        if let folder {
            let parts = folder.split(separator: "/").map { $0.trimmed }.filter { !$0.isEmpty }
            guard !parts.contains(where: { $0 == "." || $0 == ".." }) else { throw MarkdownError.badFolder }
            rel = parts.joined(separator: "/")
            merged = rel.isEmpty || NoteRoot.directoryExists(root.appendingPathComponent(rel).path)
        } else {
            (rel, merged) = importFolderName(in: root, want: src.lastPathComponent)
        }
        return try copyNotesFolder(src, to: root, folder: rel, sourceID: sourceID, merged: merged, overwrite: overwrite)
    }

    /// 两种导入共用的那一段：复制（连同 vault 里目录外的图片）、重扫、查没接上的链接、记日志。`folder` 相对 `root`，"" = 根。
    private func copyNotesFolder(_ src: URL, to root: URL, folder name: String, sourceID: String,
                                 merged: Bool, overwrite: Bool) throws -> MarkdownImportReport {
        var report = MarkdownImportReport(folderName: name)
        report.merged = merged
        let images = MarkdownImport.externalImages(in: src, vault: MarkdownImport.vaultRoot(containing: src))
        let dst = name.isEmpty ? root : root.appendingPathComponent(name)
        let out = try MarkdownImport.copyTree(from: src, to: dst, extra: images.extra, overwrite: overwrite)
        report.files = out.files
        report.notes = out.notes
        report.unchanged = out.unchanged
        report.replaced = out.replaced
        report.skipped = out.skipped
        report.failed = out.failed.map { (path: $0.0, reason: $0.1) }
        report.externalImages = images.extra.count
        report.missingImages = images.missing

        refreshNotes()
        report.unresolved = unresolvedLinks(sourceID: sourceID, underPrefix: name)
        DiagLog.ws("[MD] 导入「\(name)」\(report.merged ? "（合并）" : "")：\(report.notes) 篇、\(report.files) 个文件、"
              + "未变 \(report.unchanged)、覆盖 \(report.replaced.count)、留着 \(report.skipped.count)、目录外图片 \(report.externalImages)、"
              + "缺图 \(report.missingImages.count)、\(report.unresolved.count) 个链接没解析到")
        return report
    }

    // MARK: - 引用转为导入

    /// 把一个引用目录**转为导入**（2026-11-18 用户要的）：整个目录复制进 `Notes/<显示名>/`（同「导入笔记目录…」，
    /// 同名目录合并、目录外图片一起搬、一个字节不改），**全部复制成功**才取消引用；有失败的就留着引用，原样报告。
    ///
    /// - 外部原目录一个字节都不动（不删、不进废纸篓）——它是用户自己的，转完之后两边各是各的。
    /// - 本机没有这个目录、只有服务器镜像时，从镜像复制（那就是服务器上最新的一份）。
    /// - 侧栏手动顺序跟过去；返回每篇笔记的新旧位置，调用方据此让开着的标签 / 小窗跟过去
    ///   （🔴 同 `moveNote` 的两件事：调之前先存盘 `MarkdownDocView.flushEditors(inSource:)`，调完同步调 `noteMoved`）。
    /// - 引用源列表跟着工作区同步（§10），别的电脑同步之后也不再引用、改看导进来的这份。
    func convertReferenceToImported(id: String) throws
        -> (report: MarkdownImportReport, converted: Bool, moves: [(from: NoteRef, to: NoteRef)]) {
        guard let store else { throw MarkdownError.noWorkspace }
        guard let source = referencedNoteSources.first(where: { $0.id == id }) else { throw MarkdownError.notReferenced }
        guard let root = noteRootURL(source), NoteRoot.directoryExists(root.path) else { throw MarkdownError.referenceNotHere }
        let before = allNotes.filter { $0.ref.sourceID == id }.map(\.ref)
        let report = try importMarkdown(from: root, folderName: source.name)
        guard report.failed.isEmpty else {
            DiagLog.ws("[MD] 引用转导入「\(source.name)」：\(report.failed.count) 个文件没复制成功，保留引用")
            return (report, false, [])
        }
        let name = report.folderName
        moveNoteOrderIntoNotes(source: id, folder: name)
        saveReferencedSources(referencedNoteSources.filter { $0.id != id }, store: store)
        refreshNotes()
        DiagLog.ws("[MD] 引用转导入「\(source.name)」→ Notes/\(name)：\(report.notes) 篇，已取消引用")
        let moves = before.map { ($0, NoteRef(sourceID: NoteRoot.workspaceID, relPath: name + "/" + $0.relPath)) }
        return (report, true, moves)
    }

    /// 刚导进来那批笔记里，指不到任何一篇的 `[[名字]]`（导入报告用；**不改正文**，只是告诉用户）。`prefix` 空 = 整个源。
    private func unresolvedLinks(sourceID: String, underPrefix prefix: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in allNotes where item.ref.sourceID == sourceID
            && (prefix.isEmpty || item.ref.relPath.hasPrefix(prefix + "/")) {
            guard let text = noteBody(item.ref) else { continue }
            for name in MarkdownLink.wikiReferences(text) where wiki.target(for: name) == nil {   // 书名也算接上了
                let k = name.trimmed
                if !k.isEmpty, seen.insert(k).inserted { out.append(k) }
            }
        }
        return out
    }

    enum MarkdownError: LocalizedError {
        case noWorkspace
        case sourceInsideWorkspace
        case notReferenced
        case referenceNotHere
        // 下面三个只有 MCP `import_markdown` 会碰到（报给 Agent，不进界面）
        case notAFolder
        case overlapsTarget
        case badFolder

        var errorDescription: String? {
            switch self {
            case .noWorkspace: return L("No workspace is open.")
            case .sourceInsideWorkspace: return L("That folder is already inside this workspace.")
            case .notReferenced: return L("That folder is no longer referenced.")
            case .referenceNotHere: return L("This folder is not on this Mac and has no copy from the server.")
            case .notAFolder: return "the path is not a folder"
            case .overlapsTarget: return "the folder overlaps the note source it would be copied into"
            case .badFolder: return "folder must not contain . or .. parts"
            }
        }
    }
}
