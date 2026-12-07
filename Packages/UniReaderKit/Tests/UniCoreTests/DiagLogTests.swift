import Foundation
import Testing
@testable import UniCore

/// 诊断日志（清理方案第 61 项：原来四支各写一套，合成一个分通道的 `DiagLog`）：文件在不在就是开关、各通道互不串、关着时消息不拼。
/// 目录是全局的，所以整组串行、跑完换回原目录。
@Suite(.serialized) struct DiagLogTests {
    /// 换到一个空的临时目录跑 `body`，跑完换回来。
    private func inTempDir(_ body: (URL) throws -> Void) rethrows {
        let old = DiagLog.directory
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diaglog-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        DiagLog.directory = dir
        defer {
            DiagLog.directory = old
            try? FileManager.default.removeItem(at: dir)
        }
        try body(dir)
    }

    private func lines(_ c: DiagLog.Channel) -> [String] {
        DiagLog.flush()
        guard let s = try? String(contentsOf: DiagLog.url(c), encoding: .utf8) else { return [] }
        return s.split(separator: "\n").map(String.init)
    }

    @Test func fileIsTheSwitchAndChannelsDoNotMix() throws {
        try inTempDir { dir in
            var built = 0
            DiagLog.ws({ built += 1; return "没开时不该写" }())
            #expect(built == 0, "通道关着时消息的文字不拼")
            #expect(!FileManager.default.fileExists(atPath: DiagLog.url(.ws).path), "关着时不建文件")

            // 开进度那条（touch），换目录让开关立刻重探（平时每秒探一次）
            FileManager.default.createFile(atPath: dir.appendingPathComponent("UniReader-progress.log").path, contents: nil)
            DiagLog.directory = dir
            DiagLog.progress("存 \(DiagLog.doc("3f9a21c8deadbeef", "王道计组")) \(DiagLog.pos(11, 0.34))")
            DiagLog.ws("工作区那条没开")
            DiagLog.pad("平板那条没开")

            let got = lines(.progress)
            #expect(got.count == 1)
            #expect(got.first?.hasSuffix("[PROG] 存 3f9a21c8「王道计组」 p12+0.340") == true, "\(got)")
            #expect(lines(.ws).isEmpty && lines(.pad).isEmpty, "别的通道没开就不写，也不写进进度那个文件")
            #expect(DiagLog.progressEnabled && !DiagLog.isOn(.pad))

            // 每个通道一个文件，名字照 `UniReader-<通道>.log`（文档与 `scripts/selftest.sh` 按这个名字 touch）
            #expect(DiagLog.Channel.allCases.map(\.fileName)
                    == ["UniReader-ws.log", "UniReader-pad.log", "UniReader-progress.log", "UniReader-mcp.log"])
        }
    }

    @Test func removingTheFileTurnsTheChannelOff() throws {
        try inTempDir { dir in
            let f = dir.appendingPathComponent("UniReader-mcp.log")
            FileManager.default.createFile(atPath: f.path, contents: nil)
            DiagLog.directory = dir
            DiagLog.mcp("第一行")
            #expect(lines(.mcp).count == 1)
            try FileManager.default.removeItem(at: f)
            DiagLog.directory = dir
            DiagLog.mcp("删了文件之后")
            DiagLog.flush()
            #expect(!FileManager.default.fileExists(atPath: f.path), "rm 之后不再写（也不把文件建回来）")
        }
    }

    @Test func timeReturnsTheBodyValueWhetherOrNotOn() throws {
        try inTempDir { dir in
            #expect(DiagLog.time("关着") { 7 } == 7)
            FileManager.default.createFile(atPath: dir.appendingPathComponent("UniReader-ws.log").path, contents: nil)
            DiagLog.directory = dir
            #expect(DiagLog.time("开库") { 8 } == 8)
            let got = lines(.ws)
            #expect(got.count == 1 && got[0].contains("[WS-OPEN] 耗时 开库 "), "\(got)")
        }
    }
}
