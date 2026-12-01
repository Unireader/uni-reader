import Foundation

/// 服务器工作区里每本书在**这台设备**上的下载偏好（方案 `SERVER-MODE-PLAN.md §2`「书库里每本书」、§13.15）。
///
/// | 状态 | 后台补文件（`ServerSyncCoordinator.prefetchSmallPDFs`、启动页「下载到本机」） |
/// |---|---|
/// | 默认 | 只自动下小于「自动下载的 PDF 大小上限」的（§4.1，默认 50MB） |
/// | 保持离线 | 不管多大都下，保证本机有 |
/// | 只在服务器上（「移除本机文件」之后） | 不自动下；用户点「从服务器下载」/ 勾「保持离线」就回到前两种 |
///
/// 🔴 是**本设备**的偏好，不随同步走：存在 UserDefaults（按 `workspace_id` 分），不进库、不进同步的表。
/// 两个集合互斥（设一个就把另一个里的去掉）。
enum ServerOfflinePrefs {
    private static let keepKey = "serverKeepOffline"
    private static let onlineKey = "serverOnlineOnly"

    static func keepOffline(_ wid: String?) -> Set<String> { read(keepKey, wid) }
    static func onlineOnly(_ wid: String?) -> Set<String> { read(onlineKey, wid) }

    /// 勾上 / 取消「保持离线」。勾上的同时不再是「只在服务器上」。
    static func setKeepOffline(_ ids: Set<String>, _ on: Bool, wid: String?) {
        update(keepKey, wid, ids, on)
        if on { update(onlineKey, wid, ids, false) }
    }

    /// 记成 / 不再是「只在服务器上」（移除本机文件之后不自动下回来）。记上的同时取消「保持离线」。
    static func setOnlineOnly(_ ids: Set<String>, _ on: Bool, wid: String?) {
        update(onlineKey, wid, ids, on)
        if on { update(keepKey, wid, ids, false) }
    }

    private static func read(_ key: String, _ wid: String?) -> Set<String> {
        guard let wid, let all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] else { return [] }
        return Set(all[wid] ?? [])
    }

    private static func update(_ key: String, _ wid: String?, _ ids: Set<String>, _ on: Bool) {
        guard let wid, !ids.isEmpty else { return }
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
        var set = Set(all[wid] ?? [])
        if on { set.formUnion(ids) } else { set.subtract(ids) }
        all[wid] = set.isEmpty ? nil : set.sorted()
        UserDefaults.standard.set(all, forKey: key)
    }
}
