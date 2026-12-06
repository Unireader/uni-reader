import Foundation

/// 界面测试读仓库里的文件（样本、向量、对照样例）：按本文件的位置往上找仓库根目录（测试宿主跑在副本里，当前目录不可靠）。
enum RepoFiles {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static func url(_ relative: String) -> URL { root.appendingPathComponent(relative) }
}
