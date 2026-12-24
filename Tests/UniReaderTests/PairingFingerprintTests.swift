import XCTest
import UniCore
@testable import UniReader

/// 配对码指纹（`PadPairing.fingerprint`）跨端向量——Bonjour 广播的 TXT `tk`（`PROTOCOL.md §8`）。
/// 安卓 `MacDiscoveryTest.fingerprintVectors` 是同两条，改算法两边一起改。
/// （由 `spike/pairing-fp-test.swift` 迁来，2026-12-06，清理方案第 49 项。）
final class PairingFingerprintTests: XCTestCase {
    func testFingerprintVectors() {
        XCTAssertEqual(PadPairing.fingerprint("0123456789abcdef0123456789abcdef"), "3eb1bd43", "向量 1")
        XCTAssertEqual(PadPairing.fingerprint("ffffffffffffffffffffffffffffffff"), "35230248", "向量 2")
        XCTAssertEqual(PadPairing.fingerprint(Pairing.makeToken()).count, 8, "长度恒 8")
    }
}
