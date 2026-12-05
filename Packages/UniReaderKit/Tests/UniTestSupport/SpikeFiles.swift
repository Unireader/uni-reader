import Foundation

/// 仓库里的 `spike/` 目录：跨端向量文件放在那里（`mirror-fp-vectors.txt`、`sync-wire-vectors.txt` 等），
/// 安卓 / 网页的测试也按这个路径读，**别挪**（要挪得同时改安卓与网页测试，清理方案 §2.4）。
public enum SpikeFiles {
    /// 仓库根目录：本文件在 `Packages/UniReaderKit/Tests/UniTestSupport/` 下，往上五级。
    public static let root: String = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.path
    }()
}
