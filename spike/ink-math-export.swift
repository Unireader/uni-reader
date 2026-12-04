// 手写公式识别实测的素材导出（`HANDWRITING-MATH-PLAN.md §5`）：把一个工作区库里「每道题的草稿纸」
// （`board_note.group_name = 'exercise'`）的笔迹导出成整张 PNG + 笔画 JSON。只读库：先用 sqlite3 `.backup` 复制一份再喂给它。
// 运行（Mac）：
//   sqlite3 "file:<工作区>.unrd/UniReader/library.sqlite?mode=ro" ".backup /tmp/ws.sqlite"
//   swift spike/ink-math-export.swift /tmp/ws.sqlite build/spike-out/ink-math
// 产物：<out>/boards/<题目 id>.png（白底黑笔，长边不超过 2400px）、<out>/boards/<题目 id>.json
//（{"id","number","stem","strokes":[{"w":线宽,"pts":[[x,y],…]}…]}，笔画按落笔先后）、<out>/index.tsv；
// <out>/snippets/<题目 id 前 8 位>-<序号>.png / .json：按位置切出来的一段一段（识别模型的输入单位，见文件末 `segments`）。
import Foundation
import SQLite3
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3 else { print("用法：swift spike/ink-math-export.swift <库副本> <输出目录>"); exit(1) }
let dbPath = args[1], outDir = args[2]
let boardsDir = outDir + "/boards", snipDir = outDir + "/snippets"
try FileManager.default.createDirectory(atPath: boardsDir, withIntermediateDirectories: true)
try? FileManager.default.removeItem(atPath: snipDir)
try FileManager.default.createDirectory(atPath: snipDir, withIntermediateDirectories: true)
var snipCount = 0

var db: OpaquePointer?
guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { print("打不开库"); exit(1) }

func rows(_ sql: String, _ bind: [String] = [], _ each: (OpaquePointer) -> Void) {
    var st: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { print("SQL 错：", String(cString: sqlite3_errmsg(db))); exit(1) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (i, b) in bind.enumerated() { sqlite3_bind_text(st, Int32(i + 1), b, -1, transient) }
    while sqlite3_step(st) == SQLITE_ROW { each(st!) }
    sqlite3_finalize(st)
}
func text(_ st: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
func blob(_ st: OpaquePointer, _ i: Int32) -> Data? {
    guard let p = sqlite3_column_blob(st, i) else { return nil }
    return Data(bytes: p, count: Int(sqlite3_column_bytes(st, i)))
}

/// 同 `InkPointsBlob.decode`：版本 1 + 每点 12 字节（x、y、压力，小端 Float）。
func decodePoints(_ d: Data) -> [(Float, Float)]? {
    guard d.count >= 1, (d.count - 1) % 12 == 0, d.first == 1 else { return nil }
    let n = (d.count - 1) / 12
    var out: [(Float, Float)] = []
    out.reserveCapacity(n)
    d.withUnsafeBytes { raw in
        for i in 0..<n {
            let o = 1 + i * 12
            let x = Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self)))
            let y = Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o + 4, as: UInt32.self)))
            out.append((x, y))
        }
    }
    return out
}

struct Stroke { var w: Float; var pts: [(Float, Float)] }

var boards: [(id: String, number: String, stem: String)] = []
rows("""
SELECT b.id, COALESCE(e.number,''), COALESCE(json_extract(e.payload,'$.stem'),'')
FROM board_note b LEFT JOIN exercise e ON e.id = b.id
WHERE b.group_name = 'exercise' ORDER BY b.created_at
""") { st in boards.append((text(st, 0), text(st, 1), text(st, 2))) }

var index = "id\tnumber\tstrokes\twidth\theight\tstem\n"
for b in boards {
    var strokes: [Stroke] = []
    rows("SELECT payload, points FROM board_item WHERE board_id = ? AND kind = 1 ORDER BY created_at, rowid", [b.id]) { st in
        let payload = blob(st, 0) ?? Data()
        let obj = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] ?? [:]
        let w = Float((obj["width"] as? Double) ?? 2)
        var pts = blob(st, 1).flatMap(decodePoints) ?? []
        if pts.isEmpty, let arr = obj["points"] as? [[Double]] {   // 老行：点还在 payload 里
            pts = arr.compactMap { $0.count >= 2 ? (Float($0[0]), Float($0[1])) : nil }
        }
        if !pts.isEmpty { strokes.append(Stroke(w: w, pts: pts)) }
    }
    guard !strokes.isEmpty else { continue }
    var minX = Float.infinity, minY = Float.infinity, maxX = -Float.infinity, maxY = -Float.infinity
    for s in strokes { for p in s.pts { minX = min(minX, p.0); minY = min(minY, p.1); maxX = max(maxX, p.0); maxY = max(maxY, p.1) } }
    let pad: Float = 20
    let bw = maxX - minX + 2 * pad, bh = maxY - minY + 2 * pad
    let scale = min(1, 2400 / max(bw, bh))
    let W = Int(ceil(bw * scale)), H = Int(ceil(bh * scale))
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    // 画布坐标左上原点 → 位图左下原点：翻一下
    ctx.translateBy(x: 0, y: CGFloat(H))
    ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    ctx.translateBy(x: CGFloat(pad - minX), y: CGFloat(pad - minY))
    ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    for s in strokes {
        ctx.setLineWidth(CGFloat(max(1.5, s.w)))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: CGFloat(s.pts[0].0), y: CGFloat(s.pts[0].1)))
        if s.pts.count == 1 { ctx.addLine(to: CGPoint(x: CGFloat(s.pts[0].0) + 0.1, y: CGFloat(s.pts[0].1))) }
        for p in s.pts.dropFirst() { ctx.addLine(to: CGPoint(x: CGFloat(p.0), y: CGFloat(p.1))) }
        ctx.strokePath()
    }
    let url = URL(fileURLWithPath: "\(boardsDir)/\(b.id).png")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)

    let json: [String: Any] = [
        "id": b.id, "number": b.number, "stem": b.stem,
        "strokes": strokes.map { ["w": $0.w, "pts": $0.pts.map { [$0.0, $0.1] }] as [String: Any] },
    ]
    try JSONSerialization.data(withJSONObject: json).write(to: URL(fileURLWithPath: "\(boardsDir)/\(b.id).json"))
    let stemLine = b.stem.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
    index += "\(b.id)\t\(b.number)\t\(strokes.count)\t\(W)\t\(H)\t\(String(stemLine.prefix(60)))\n"

    // 切段：按落笔先后，新的一笔离当前这段的包围盒够近（横向 30pt、纵向 12pt 以内）就并进去，否则另起一段；
    // 最后把重叠过半的段再并一遍（回头在原处补写的）。只留 ≥ 3 笔的段。
    for (k, seg) in segments(strokes).enumerated() {
        let name = String(b.id.prefix(8)) + String(format: "-%02d", k)
        writePNG(seg, to: "\(snipDir)/\(name).png")
        let sj: [String: Any] = ["board": b.id, "strokes": seg.map { ["w": $0.w, "pts": $0.pts.map { [$0.0, $0.1] }] as [String: Any] }]
        try JSONSerialization.data(withJSONObject: sj).write(to: URL(fileURLWithPath: "\(snipDir)/\(name).json"))
        snipCount += 1
    }
}
try index.write(toFile: outDir + "/index.tsv", atomically: true, encoding: .utf8)
print("导出 \(boards.count) 张草稿纸、\(snipCount) 段 → \(outDir)")

struct Box {
    var x0, y0, x1, y1: Float
    init(_ s: Stroke) {
        x0 = .infinity; y0 = .infinity; x1 = -.infinity; y1 = -.infinity
        for p in s.pts { x0 = min(x0, p.0); y0 = min(y0, p.1); x1 = max(x1, p.0); y1 = max(y1, p.1) }
    }
    mutating func add(_ b: Box) { x0 = min(x0, b.x0); y0 = min(y0, b.y0); x1 = max(x1, b.x1); y1 = max(y1, b.y1) }
    /// 重叠面积 ÷ 较小那个的面积。
    func overlapRatio(_ b: Box) -> Float {
        let w = min(x1, b.x1) - max(x0, b.x0), h = min(y1, b.y1) - max(y0, b.y0)
        guard w > 0, h > 0 else { return 0 }
        let a = max(1, min((x1 - x0) * (y1 - y0), (b.x1 - b.x0) * (b.y1 - b.y0)))
        return w * h / a
    }
    func near(_ b: Box, dx: Float, dy: Float) -> Bool {
        b.x0 <= x1 + dx && b.x1 >= x0 - dx && b.y0 <= y1 + dy && b.y1 >= y0 - dy
    }
}

func segments(_ strokes: [Stroke]) -> [[Stroke]] {
    var segs: [(box: Box, items: [Stroke])] = []
    for s in strokes {
        let b = Box(s)
        if var last = segs.last, last.box.near(b, dx: 30, dy: 12) {
            last.box.add(b); last.items.append(s)
            segs[segs.count - 1] = last
        } else {
            segs.append((b, [s]))
        }
    }
    var merged = true
    while merged {
        merged = false
        outer: for i in 0..<segs.count {
            for j in (i + 1)..<segs.count where segs[i].box.overlapRatio(segs[j].box) >= 0.5 {
                segs[i].box.add(segs[j].box); segs[i].items += segs[j].items
                segs.remove(at: j); merged = true
                break outer
            }
        }
    }
    return segs.filter { $0.items.count >= 3 }.map(\.items)
}

/// 一段笔迹画成图：按原大小 ×2、四周留 16pt、白底黑笔（线宽统一 2.5pt，不随原笔宽变）。
func writePNG(_ strokes: [Stroke], to path: String) {
    var minX = Float.infinity, minY = Float.infinity, maxX = -Float.infinity, maxY = -Float.infinity
    for s in strokes { for p in s.pts { minX = min(minX, p.0); minY = min(minY, p.1); maxX = max(maxX, p.0); maxY = max(maxY, p.1) } }
    let pad: Float = 16, scale: Float = 2
    let W = Int(ceil((maxX - minX + 2 * pad) * scale)), H = Int(ceil((maxY - minY + 2 * pad) * scale))
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    ctx.translateBy(x: 0, y: CGFloat(H))
    ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    ctx.translateBy(x: CGFloat(pad - minX), y: CGFloat(pad - minY))
    ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setLineWidth(2.5)
    for s in strokes {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: CGFloat(s.pts[0].0), y: CGFloat(s.pts[0].1)))
        if s.pts.count == 1 { ctx.addLine(to: CGPoint(x: CGFloat(s.pts[0].0) + 0.1, y: CGFloat(s.pts[0].1))) }
        for p in s.pts.dropFirst() { ctx.addLine(to: CGPoint(x: CGFloat(p.0), y: CGFloat(p.1))) }
        ctx.strokePath()
    }
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
}
