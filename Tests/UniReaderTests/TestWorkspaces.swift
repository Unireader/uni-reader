import AppKit
import XCTest
@testable import UniReader
import UniCore

/// 界面测试里用的临时工作区：建在测试宿主的临时家目录里，测试结束删掉（改过权限的目录先改回来）。
@MainActor
final class TestWorkspaces {
    private var folders: [URL] = []
    private var workspaces: [WorkspaceManager] = []
    private var locked: [URL] = []

    func make() throws -> WorkspaceManager {
        let folder = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("ws-\(UInt64.random(in: 0..<1_000_000_000)).\(WorkspaceManager.packageExtension)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        let ws = try WorkspaceManager(folder: folder)
        workspaces.append(ws)
        return ws
    }

    /// 把一个目录设成只读（里面的东西写不进去、删不掉）；`cleanUp` 时改回来。
    func lock(_ dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        locked.append(dir)
    }

    func unlock(_ dir: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        locked.removeAll { $0 == dir }
    }

    func cleanUp() {
        for ws in workspaces { ws.teardown() }   // 先关库再删目录（开着的库被删会出错，还会连累下一个测试）
        workspaces = []
        for d in locked { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: d.path) }
        for f in folders { try? FileManager.default.removeItem(at: f) }
        locked = []
        folders = []
    }
}

/// 视图树里的按钮（按标题找）与全部文字。
@MainActor
enum ViewTree {
    static func button(_ title: String, in v: NSView) -> NSButton? {
        if let b = v as? NSButton, b.title == title { return b }
        for s in v.subviews { if let b = button(title, in: s) { return b } }
        return nil
    }

    static func texts(_ v: NSView) -> [String] {
        ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts)
    }
}
