import CoreImage
import ImageIO
import UIKit
import UniCore

/// Mac 出的页图：`GET /page.png?i=页&v=版本&w=像素宽`（`PROTOCOL.md`，不带配对码）。
/// 只管取和解码；留哪些、要多宽由 `ReaderView` 那套规则定，内存里的缓存是 `PageRenderEngine` 那一份。
@MainActor
final class PadPages: RemotePages {
    let aspects: [Double]
    private let base: URL
    private let version: String
    private var tasks: [String: Task<Void, Never>] = [:]
    private var wanted: ClosedRange<Int>?
    private static let web: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: c)
    }()

    init?(target: PadPairing.Target, version: String, sizes: [[Double]]) {
        guard let u = URL(string: "http://\(target.host):\(target.port)/page.png") else { return nil }
        base = u
        self.version = version
        aspects = sizes.map { $0.count > 1 && $0[0] > 0 ? $0[1] / $0[0] : PageAspect.fallback }
    }

    func want(_ pages: ClosedRange<Int>) { wanted = pages }

    func fetch(page: Int, width: Int, night: Bool, done: @escaping (CGImage) -> Void) {
        let key = "\(page)@\(width)\(night ? "n" : "")"
        guard tasks[key] == nil else { return }
        let url = base.appending(queryItems: [.init(name: "i", value: "\(page)"), .init(name: "v", value: version), .init(name: "w", value: "\(width)")])
        tasks[key] = Task { [weak self] in
            defer { self?.tasks[key] = nil }
            // Mac 正忙 / 刚断线：隔一会儿再要，页滚走了就算了
            for wait in [0, 0.6, 1.5, 4] {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard let self, !Task.isCancelled, self.wanted?.contains(page) != false else { return }
                if let img = await Self.load(url, night: night) {
                    if !Task.isCancelled { done(img) }
                    return
                }
            }
        }
    }

    func cancel() {
        for t in tasks.values { t.cancel() }
        tasks = [:]
    }

    private nonisolated static func load(_ url: URL, night: Bool) async -> CGImage? {
        guard let (d, r) = try? await web.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200,
              let src = CGImageSourceCreateWithData(d as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        return night ? PageBitmap.invert(img, ci: CIContext()) : img
    }
}
