import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// `InkPayloadFast.splitPoints` 的正确性 + 耗时对比（2026-09-10，开文档「笔迹」段 506ms 的修法）。
///   ① 逐位比对：快路解出的每个 Float（`InkPoint`）与「JSONDecoder 解 `[[Double]]` 再 `Float(d)`」bitPattern 相同；
///   ② 形态：JSONEncoder 原样 / 带空格与换行（别的端写的）/ 两元素点 / 空数组 / 负数与指数 /
///      points 排在最前或最后 / 整数写法；
///   ③ 坏形态一律 nil（调用方回落）；
///   ④ 并行解码（`InkStroke.decodeAll`）与顺序解一致、顺序不乱；
///   ⑤ 计时：2616 笔 × 100 点，JSONDecoder 整段 vs 快路 / 并行。调试编译下比快慢没有意义，只在优化编译下跑：
///      `swift test -c release --package-path Packages/UniReaderKit --filter InkPayloadFastTimingTests`。
/// （由 `spike/ink-payload-fast-test.swift` 迁来，2026-12-05，清理方案 §2.4。）
private struct Payload: Codable {
    struct Color: Codable, Equatable { var r: Double, g: Double, b: Double, a: Double }
    var color: Color
    var width: Double
    var type: String
    var points: [[Double]]
    var layerId: UUID
    var padId: UUID?
}

private func samePoints(_ a: [InkPoint], _ b: [[Double]]) -> Bool {
    guard a.count == b.count else { return false }
    for (p, q) in zip(a, b) {
        // 参照值走与回落路径同一种转换：Double 解出再 Float(d)
        let x = Float(q.count > 0 ? q[0] : 0), y = Float(q.count > 1 ? q[1] : 0), z = Float(q.count > 2 ? q[2] : 0.5)
        if p.x.bitPattern != x.bitPattern || p.y.bitPattern != y.bitPattern || p.z.bitPattern != z.bitPattern { return false }
    }
    return true
}

private func randomStroke(points n: Int) -> Payload {
    let pts = (0..<n).map { _ in [Double.random(in: -0.2...1.2), Double.random(in: 0...1), Double.random(in: 0...1)] }
    return Payload(color: .init(r: 24, g: 90, b: 210, a: 0.95), width: 2.5, type: "pencil", points: pts, layerId: UUID(), padId: nil)
}

/// 2616 笔 × 100 点（打开那本书时的实测规模）编好的 payload。
private func bigBook() throws -> [Data] {
    let enc = JSONEncoder()
    return try (0..<2616).map { _ in try enc.encode(randomStroke(points: 100)) }
}

private func rows(_ strokes: [Data]) -> [LibInkRow] {
    strokes.enumerated().map { i, d in LibInkRow(id: UUID().uuidString, kind: InkStroke.noteKind, page: i / 10, payload: d) }
}

@Suite struct InkPayloadFastTests {
    private let dec = JSONDecoder()
    private let head = "{\"color\":{\"r\":1,\"g\":2,\"b\":3,\"a\":0.5},\"width\":3,\"type\":\"ballpoint\",\"layerId\":\"\(InkPayloadFastTests.uuid)\""
    private static let uuid = UUID().uuidString

    private func split(_ json: String) -> (rest: Data, points: [InkPoint])? {
        InkPayloadFast.splitPoints(Data(json.utf8))
    }

    @Test func bitExactWithJSONDecoder() throws {
        let p = randomStroke(points: 200)
        let data = try JSONEncoder().encode(p)
        let fast = try #require(InkPayloadFast.splitPoints(data), "解得出")
        let ref = try dec.decode(Payload.self, from: data)
        #expect(samePoints(fast.points, ref.points), "200 点逐位相同")
        let rest = try dec.decode(Payload.self, from: fast.rest)
        #expect(rest.color == p.color && rest.width == p.width && rest.type == p.type
                && rest.layerId == p.layerId && rest.padId == nil && rest.points.isEmpty, "其余字段不变")
    }

    @Test(arguments: [
        ("带空格与换行", ", \"points\" : [ [0.1, 0.2, 0.3],\n [0.4 ,0.5 , 0.6] ] }", [[0.1, 0.2, 0.3], [0.4, 0.5, 0.6]]),
        ("两元素点补压感 0.5", ",\"points\":[[0.1,0.2],[0.3,0.4]]}", [[0.1, 0.2], [0.3, 0.4]]),
        ("空数组", ",\"points\":[]}", []),
        ("负数与指数", ",\"points\":[[-0.25,1e-05,5E+2],[2,-3,1.5e0]]}", [[-0.25, 1e-05, 5e2], [2, -3, 1.5]]),
        ("整数写法", ",\"points\":[[0,1,1],[1,0,0]]}", [[0, 1, 1], [1, 0, 0]]),
        ("四元素点只取前三", ",\"points\":[[0.1,0.2,0.3,0.9]]}", [[0.1, 0.2, 0.3]]),
        ("空点 [] 按 0,0,0.5", ",\"points\":[[]]}", [[]]),
    ] as [(String, String, [[Double]])])
    func acceptsEveryForm(name: String, tail: String, expect: [[Double]]) throws {
        let fast = try #require(split(head + tail), "\(name)：快路返回 nil")
        #expect(samePoints(fast.points, expect), "\(name)：\(fast.points)")
    }

    @Test func keepsTheOtherFields() throws {
        let spaced = try #require(split(head + ", \"points\" : [ [0.1, 0.2, 0.3],\n [0.4 ,0.5 , 0.6] ] }"))
        let r1 = try dec.decode(Payload.self, from: spaced.rest)
        #expect(r1.width == 3 && r1.points.isEmpty, "带空格与换行：其余字段")

        let first = try #require(split("{\"points\":[[0.5,0.5,0.5]],\"color\":{\"r\":1,\"g\":2,\"b\":3,\"a\":0.5},\"width\":3,\"type\":\"ballpoint\",\"layerId\":\"\(Self.uuid)\"}"))
        #expect(samePoints(first.points, [[0.5, 0.5, 0.5]]), "points 在最前")
        #expect(try dec.decode(Payload.self, from: first.rest).type == "ballpoint", "points 在最前：其余字段")

        let pad = try #require(split(head + ",\"padId\":\"\(Self.uuid)\",\"points\":[[0.5,0.5,0.5]]}"))
        #expect(samePoints(pad.points, [[0.5, 0.5, 0.5]]), "草稿纸 padId")
        #expect(try dec.decode(Payload.self, from: pad.rest).padId?.uuidString == Self.uuid, "草稿纸 padId：其余字段")
    }

    @Test(arguments: [
        ("没有 points 键", "}"),
        ("points 不是数组", ",\"points\":3}"),
        ("内层不是数组", ",\"points\":[0.1,0.2]}"),
        ("数组没闭合", ",\"points\":[[0.1,0.2,0.3]"),
        ("数字里混字母", ",\"points\":[[0.1,abc,0.3]]}"),
    ])
    func malformedFallsBack(name: String, tail: String) {
        #expect(split(head + tail) == nil, "\(name)：本该 nil（调用方回落到 JSONDecoder）")
    }

    @Test func parallelDecodeMatchesSequential() throws {
        let strokes = try bigBook()
        var refPts = 0, fastPts = 0
        for d in strokes {
            refPts += try dec.decode(Payload.self, from: d).points.count
            let f = try #require(InkPayloadFast.splitPoints(d))
            _ = try dec.decode(Payload.self, from: f.rest)
            fastPts += f.points.count
        }
        #expect(refPts == fastPts, "点数一致")
        let notes = rows(strokes)
        let seq = notes.compactMap(InkStroke.init(row:))
        let par = InkStroke.decodeAll(notes)
        #expect(seq.count == par.count && par.count == notes.count, "条数一致")
        #expect(seq == par, "逐条相同且顺序一致")
    }
}

#if !DEBUG
/// 计时只在优化编译下比（见文件头）。单线程只求明显更快；真正的收益在并行（strtod 版单线程更快但多线程不伸缩，见 `InkPayloadFast` 注释）。
@Suite struct InkPayloadFastTimingTests {
    @Test func fastPathAndParallelAreFaster() throws {
        let strokes = try bigBook()
        let dec = JSONDecoder()
        var t = CFAbsoluteTimeGetCurrent()
        for d in strokes { _ = try dec.decode(Payload.self, from: d) }
        let slow = (CFAbsoluteTimeGetCurrent() - t) * 1000
        t = CFAbsoluteTimeGetCurrent()
        for d in strokes {
            let f = try #require(InkPayloadFast.splitPoints(d))
            _ = try dec.decode(Payload.self, from: f.rest)
        }
        let quick = (CFAbsoluteTimeGetCurrent() - t) * 1000
        #expect(quick * 2 < slow, "快路单线程至少快 2 倍（\(Int(quick)) vs \(Int(slow)) ms）")

        let notes = rows(strokes)
        t = CFAbsoluteTimeGetCurrent()
        _ = InkStroke.decodeAll(notes)
        let parMs = (CFAbsoluteTimeGetCurrent() - t) * 1000
        if ProcessInfo.processInfo.activeProcessorCount >= 4 {
            #expect(parMs * 5 < slow, "并行比 JSONDecoder 整段至少快 5 倍（\(Int(parMs)) vs \(Int(slow)) ms）")
        }
    }
}
#endif
