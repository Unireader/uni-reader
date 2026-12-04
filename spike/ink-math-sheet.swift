// 把一批 PNG 拼成总览图（每张 4×3 格，格子左上角写文件名），挑手写公式实测样本用（`HANDWRITING-MATH-PLAN.md §5`）。
// 运行（Mac）：swift spike/ink-math-sheet.swift <输出目录> <png>…
// 产物：<输出目录>/sheet-01.png、sheet-02.png …
import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3 else { print("用法：swift spike/ink-math-sheet.swift <输出目录> <png>…"); exit(1) }
let outDir = args[1]
let files = Array(args.dropFirst(2))
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let cols = 4, rowsPerSheet = 3, cellW = 420, cellH = 240, label: CGFloat = 22
for (sheet, start) in stride(from: 0, to: files.count, by: cols * rowsPerSheet).enumerated() {
    let batch = files[start..<min(files.count, start + cols * rowsPerSheet)]
    let W = cols * cellW, H = rowsPerSheet * cellH
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    for (i, path) in batch.enumerated() {
        let c = i % cols, r = i / cols
        let cell = CGRect(x: c * cellW, y: H - (r + 1) * cellH, width: cellW, height: cellH)
        ctx.setStrokeColor(CGColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1))
        ctx.stroke(cell)
        let name = (path as NSString).lastPathComponent.replacingOccurrences(of: ".png", with: "")
        let font = CTFontCreateWithName("Menlo" as CFString, 15, nil)
        let attr = NSAttributedString(string: name, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.8, green: 0, blue: 0, alpha: 1),
        ])
        ctx.textPosition = CGPoint(x: cell.minX + 6, y: cell.maxY - 17)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
        let avail = CGRect(x: cell.minX + 6, y: cell.minY + 6, width: cell.width - 12, height: cell.height - 12 - label)
        let s = min(avail.width / CGFloat(img.width), avail.height / CGFloat(img.height), 1)
        let w = CGFloat(img.width) * s, h = CGFloat(img.height) * s
        ctx.draw(img, in: CGRect(x: avail.midX - w / 2, y: avail.midY - h / 2, width: w, height: h))
    }
    let url = URL(fileURLWithPath: String(format: "%@/sheet-%02d.png", outDir, sheet + 1))
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
}
print("拼了 \(files.count) 张 → \(outDir)")
