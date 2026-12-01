// 笔迹绘制对比工具（Mac ↔ 安卓）的 **macOS 出图端**。读 `vectors.json`，用**产品代码本身**
// （`Sources/Reader/InkRenderCG.swift` 的 `InkRenderCG.drawStroke`，阅读区 / 草稿纸实际用的那份）把每条笔画渲成 PNG。
// 2026-12-01 从 SwiftUI `inkDrawStroke`（`Sources/Views/InkLayers.swift`，随 AppKit 重写删除）改接 CoreGraphics 版。
//
// 🔴 **绝不在这里复刻渲染算法**——对比工具比的是真源，复刻一份就等于自己跟自己比，
// 两端分叉照样藏着。这个文件只做三件事：解析向量、构造 `InkStroke`、往位图上下文里调真源。
//
// 运行（`run.sh` 会自动跑，手动跑用这条）：
//   cp spike/ink-cross/mac.swift /tmp/main.swift && \
//   swiftc Sources/Reader/InkRenderCG.swift Sources/App/InkModel.swift Sources/App/InkLayerModel.swift \
//          Sources/App/PenPreset.swift Sources/App/NoteTypeModel.swift Sources/App/TextNoteModel.swift \
//          Sources/Store/LibraryModels.swift Sources/Store/InkPointsBlob.swift Sources/Store/InkPayloadFast.swift \
//          Sources/Store/WebAssets.swift Sources/Support/L.swift /tmp/main.swift -o /tmp/inkcross-mac && \
//   /tmp/inkcross-mac spike/ink-cross/vectors.json spike/ink-cross/out/mac
//
// 产物：`<outDir>/<name>.png`，尺寸 = canvas.w × canvas.h × canvas.scale 物理像素，不透明白底。

import AppKit
import CoreGraphics

// MARK: - 向量解析

struct VecColor: Decodable { let r: Double, g: Double, b: Double, a: Double }
struct VecCanvas: Decodable { let w: Double, h: Double, scale: Double }
struct VecStroke: Decodable {
    let name: String
    let type: String
    let color: VecColor
    let width: Double
    let points: [[Double]]
}
struct VecDoc: Decodable { let canvas: VecCanvas, strokes: [VecStroke] }

// MARK: - 出图

/// 一条笔画一张图：白底 + 该笔画铺满画布。
/// `inkScale = 1`：向量里的 `width` 就是最终笔宽（逻辑点），物理像素倍率只由 `canvas.scale` 给，
/// 两端不许各自再乘一个自己的系数。
func render(_ v: VecStroke, canvas: VecCanvas, to dir: URL) -> Bool {
    let type = PenBrushType(rawValue: v.type) ?? .ballpoint
    let st = InkStroke(page: 0,
                       color: InkColor(r: v.color.r, g: v.color.g, b: v.color.b, a: v.color.a),
                       width: v.width, type: type,
                       points: v.points.map { InkPoint($0[0], $0[1], $0.count > 2 ? $0[2] : 0.5) })
    let pw = Int(canvas.w * canvas.scale), ph = Int(canvas.h * canvas.scale)
    // 🔴 sRGB + 不透明白底：安卓那端画的是不透明白底位图，比出来的差异必须全是笔迹的、不是底色的。
    guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        FileHandle.standardError.write(Data("✗ \(v.name) 建位图失败\n".utf8))
        return false
    }
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
    // 左上原点、单位 = 逻辑点（同阅读区 flipped 页层）：先翻 y，再按 scale 放大。
    ctx.translateBy(x: 0, y: CGFloat(ph))
    ctx.scaleBy(x: canvas.scale, y: -canvas.scale)
    // 归一化点 × 画布尺寸，x / y 各乘各的（同产品里页内笔迹的映射）。
    let w = CGFloat(canvas.w), h = CGFloat(canvas.h)
    InkRenderCG.drawStroke(st, in: ctx, inkScale: 1, fast: false) {
        CGPoint(x: CGFloat($0.x) * w, y: CGFloat($0.y) * h)
    }
    guard let img = ctx.makeImage(),
          let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write(Data("✗ \(v.name) 渲染失败\n".utf8))
        return false
    }
    do {
        try png.write(to: dir.appendingPathComponent(v.name + ".png"))
        print("✓ mac/\(v.name).png")
        return true
    } catch {
        FileHandle.standardError.write(Data("✗ \(v.name) 写盘失败：\(error)\n".utf8))
        return false
    }
}

// MARK: - main

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write(Data("用法：inkcross-mac <vectors.json> <outDir>\n".utf8))
    exit(2)
}
let vecURL = URL(fileURLWithPath: args[1])
let outDir = URL(fileURLWithPath: args[2])

guard let data = try? Data(contentsOf: vecURL),
      let doc = try? JSONDecoder().decode(VecDoc.self, from: data) else {
    FileHandle.standardError.write(Data("✗ 读不出向量：\(vecURL.path)\n".utf8))
    exit(1)
}
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

var ok = 0
for s in doc.strokes where render(s, canvas: doc.canvas, to: outDir) { ok += 1 }
print("macOS 端出图 \(ok)/\(doc.strokes.count)")
exit(ok == doc.strokes.count ? 0 : 1)
