import CryptoKit
import MarkdownEngineNative
import UIKit
import WebKit

/// 笔记里的 SVG 图。iOS 没有公开的 SVG 读取接口，用系统网页视图在后台画成位图，画过的留在内存里。
/// 图是放在 `<img>` 里画的：里面的脚本不会跑，也不会去取外面的东西。
@MainActor
final class SVGPictures: NSObject, WKNavigationDelegate {
    static let shared = SVGPictures()

    private let cache = NSCache<NSString, UIImage>()
    private var failed = Set<String>()
    private var queue: [(key: String, data: Data)] = []
    private var waiting: [String: [() -> Void]] = [:]
    private var current: String?
    private lazy var web: WKWebView = {
        let c = WKWebViewConfiguration()
        c.defaultWebpagePreferences.allowsContentJavaScript = false
        c.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 150), configuration: c)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.scrollView.backgroundColor = .clear
        w.scrollView.contentInsetAdjustmentBehavior = .never
        w.navigationDelegate = self
        return w
    }()
    /// 画出来的图最宽多少点（再大的缩到这么宽）。
    private static let maxWidth: CGFloat = 1000

    /// 接到一个图片加载器上。画好之前先当没有，画好后让它重问那几张、重排（`refresh`）。
    static func attach(to loader: MDImageLoader, refresh: @escaping () -> Void) {
        var sources = Set<String>()
        let inner = loader.resolve
        loader.resolve = { [weak loader] source, base in
            let url = inner.map { $0(source, base) } ?? loader?.builtInResolve(source)
            if let url, url.pathExtension.lowercased().hasPrefix("svg") { sources.insert(source) }
            return url
        }
        loader.decodeSVG = { [weak loader] data in
            shared.picture(data) {
                loader?.reload(Array(sources))
                refresh()
            }
        }
    }

    /// 有就给；没有就排队去画，画好了调 `ready`（画不出来的不调）。
    func picture(_ data: Data, ready: @escaping () -> Void) -> UIImage? {
        let key = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let i = cache.object(forKey: key as NSString) { return i }
        guard !failed.contains(key) else { return nil }
        if waiting[key] == nil { queue.append((key, data)) }
        waiting[key, default: []].append(ready)
        next()
        return nil
    }

    private func next() {
        guard current == nil, !queue.isEmpty else { return }
        let q = queue.removeFirst()
        current = q.key
        web.loadHTMLString("""
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;background:transparent}img{display:block}</style>
        <img id="i" src="data:image/svg+xml;base64,\(q.data.base64EncodedString())">
        """, baseURL: nil)
    }

    private func finish(_ image: UIImage?) {
        guard let key = current else { return }
        current = nil
        let ready = waiting.removeValue(forKey: key) ?? []
        if let image { cache.setObject(image, forKey: key as NSString) } else { failed.insert(key) }
        if image != nil { for f in ready { f() } }
        next()
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) { Task { finish(await draw()) } }
    func webView(_ w: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(nil) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(nil) }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { finish(nil) }

    private func draw() async -> UIImage? {
        guard let size = try? await web.evaluateJavaScript("[i.naturalWidth, i.naturalHeight]") as? [Double], size.count == 2, size[0] > 0, size[1] > 0 else { return nil }
        // 小图放大一倍来画：笔记里可能被拉宽显示
        let w = CGFloat(size[0]), h = CGFloat(size[1]), k = min(w < 400 ? 2 : 1, Self.maxWidth / w)
        web.frame = CGRect(x: 0, y: 0, width: (w * k).rounded(.up), height: (h * k).rounded(.up))
        _ = try? await web.evaluateJavaScript("i.style.width='\(w * k)px';i.style.height='\(h * k)px';0")
        let c = WKSnapshotConfiguration()
        c.rect = web.bounds
        guard let shot = try? await web.takeSnapshot(configuration: c), let cg = shot.cgImage else { return nil }
        return UIImage(cgImage: cg, scale: CGFloat(cg.width) / w, orientation: .up)
    }
}
