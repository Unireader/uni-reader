import Foundation
import Testing
@testable import UniCore

/// 题目内容编码失败时抛错（清理方案 P0-33）：原来兜底成 `"{}"`，原题框里混进 NaN 这类 JSON 写不了的数，整道题就被写空了。
@Suite struct ExercisePayloadEncodingTests {
    @Test func aPayloadJSONCannotHoldThrowsInsteadOfBecomingEmpty() {
        var p = ExercisePayload(stem: "1 + 1 = ?", options: [ExerciseOption(key: "A", text: "2")])
        p.region = [0.1, .nan, 0.5, 0.3]
        #expect(throws: (any Error).self, "写不了就报错，别写成空的 {}") { _ = try p.data() }
    }

    @Test func aNormalPayloadRoundTrips() throws {
        var p = ExercisePayload(stem: "1 + 1 = ?", options: [ExerciseOption(key: "A", text: "2")])
        p.region = [0.1, 0.2, 0.5, 0.3]
        #expect(try JSONDecoder().decode(ExercisePayload.self, from: p.data()) == p)
    }
}
