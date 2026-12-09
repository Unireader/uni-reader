import Combine
import XCTest
@testable import UniReader

/// 偏好设置按键订阅（`Prefs.changes`，清理方案 66.2）：关心的键值真变了才来一次；别的键、写同样的值不来；带点的键也认。
final class PrefsTests: XCTestCase {
    private let a = "selftest.prefs.a", b = "selftest.prefs.b"

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: a)
        UserDefaults.standard.removeObject(forKey: b)
        super.tearDown()
    }

    @MainActor func testFiresOnlyWhenAWatchedValueChanges() {
        let d = UserDefaults.standard
        d.removeObject(forKey: a); d.removeObject(forKey: b)
        var hits = 0
        let sub = Prefs.changes(a).sink { hits += 1 }
        defer { sub.cancel() }

        d.set(1, forKey: a)
        XCTAssertEqual(hits, 1, "关心的键（带点）从没设过变成 1：来一次")
        d.set(1, forKey: a)
        XCTAssertEqual(hits, 1, "写同样的值：不来")
        d.set("x", forKey: b)
        XCTAssertEqual(hits, 1, "别的键变了：不来")
        d.set(2, forKey: a)
        XCTAssertEqual(hits, 2, "再变：再来")
        d.removeObject(forKey: a)
        XCTAssertEqual(hits, 3, "删掉（回到没设过）也算变了")
    }

    @MainActor func testSeveralKeysAndSubscribers() {
        let d = UserDefaults.standard
        d.removeObject(forKey: a); d.removeObject(forKey: b)
        var both = 0, onlyB = 0
        let s1 = Prefs.changes(a, b).sink { both += 1 }
        let s2 = Prefs.changes(b).sink { onlyB += 1 }
        defer { s1.cancel(); s2.cancel() }
        d.set(true, forKey: a)
        XCTAssertEqual([both, onlyB], [1, 0])
        d.set(true, forKey: b)
        XCTAssertEqual([both, onlyB], [2, 1], "订了同一个键的各自都来")
    }
}
