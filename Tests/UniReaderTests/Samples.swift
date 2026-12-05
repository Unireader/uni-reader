import Foundation

/// 界面测试顺带出的样张（浅 / 深两种外观的截图，给人看观感用，`docs/SELFTEST.md`「界面测试」）。
/// `bash scripts/uitest.sh --samples <目录>` 时写到那个目录；平时写进这次运行的临时家目录（脚本只留最近 5 次）。
enum Samples {
    /// 某个测试的样张目录（不存在就建）。
    static func dir(_ name: String) -> String {
        let base = ProcessInfo.processInfo.environment["UNIREADER_SAMPLES"] ?? (NSHomeDirectory() + "/samples")
        let path = base + "/" + name
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }
}
