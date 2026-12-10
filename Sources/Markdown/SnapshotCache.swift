import CoreGraphics
import Foundation

/// 一张静态图与它的显示高度（点）。
struct SnapshotPicture {
    let image: CGImage
    let height: CGFloat
}

/// 笔记里自定义块（```anim / ```grapher）的静态图缓存骨架（清理方案 T16 / AM B.3：原来两份一样的 `Picture` / 锁 /
/// 「满了整个清空」）。引擎量高度、只读视图画图都会来要，出一张要几十毫秒，不能每次都画。
/// 键里要含出图用到的全部输入（正文、宽、深浅色、倍率……）；张数超了整个清掉重新攒（屏上这几块下次排版时会重画）。
final class SnapshotCache<Key: Hashable>: @unchecked Sendable {
    typealias Picture = SnapshotPicture

    private var pictures: [Key: Picture] = [:]
    private let lock = NSLock()
    private let limit: Int

    init(limit: Int) { self.limit = limit }

    /// 有就给缓存的；没有就 `make()` 出一张存下（出图在锁外做，两处同时要同一张时可能各画一次，结果一样）。
    func picture(_ key: Key, make: () -> Picture?) -> Picture? {
        lock.lock()
        if let hit = pictures[key] { lock.unlock(); return hit }
        lock.unlock()
        guard let picture = make() else { return nil }
        lock.lock()
        if pictures.count >= limit { pictures.removeAll() }
        pictures[key] = picture
        lock.unlock()
        return picture
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return pictures.count }

    /// 窗口倍率换成整数倍（至少 1）：键与出图都用它。
    static func scale(_ backing: CGFloat) -> Int { max(1, Int(backing.rounded())) }
}
