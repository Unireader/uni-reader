#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）：那边的视图是 `WebDocViewController`
#endif
import UniCore
import UniStore
import WebKit

/// 网页（静态 HTML 课件）视图里和平台无关的那一半（`docs/WEB-DOC-PLAN.md §3`）：地址、`WKWebView` 的配置、
/// 页面发来的消息怎么答、本机记着的东西（上次停在哪页、滚到哪、各页标题）。
@MainActor
enum WebDocPage {
    nonisolated static let scheme = "unireader-web"
    private static let scrollHandler = "unireaderScroll"

    // MARK: 配置

    /// 取文件的协议、`window.unireader`、记住滚动位置的脚本。
    static func configuration(webId: String, title: String, files: WebDocSchemeHandler) -> WKWebViewConfiguration {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(files, forURLScheme: scheme)
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.addUserScript(WKUserScript(source: WebBridgeScript.source(webId: webId, title: title, transport: .webkit),
                                                             injectionTime: .atDocumentStart, forMainFrameOnly: false))
        // 记住滚动位置：放在隔离的脚本环境（`.defaultClient`）里，页面自己的脚本看不到、也改不了它
        cfg.userContentController.addUserScript(WKUserScript(source: WebBridgeScript.scrollSource(
            post: "function (o) { o.op = 'save'; window.webkit.messageHandlers.\(scrollHandler).postMessage(o); }",
            ask: "function () { return window.webkit.messageHandlers.\(scrollHandler).postMessage({ op: 'target' }); }"),
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        return cfg
    }

    /// 消息处理挂一个弱引用的中转：`WKUserContentController` 强持有处理者，直接挂视图会循环引用。
    static func listen(_ c: WKUserContentController, _ target: WKScriptMessageHandlerWithReply) {
        c.addScriptMessageHandler(WeakScriptHandler(target), contentWorld: .page, name: "unireader")
        c.addScriptMessageHandler(WeakScriptHandler(target), contentWorld: .defaultClient, name: scrollHandler)
    }

    // MARK: 页面发来的消息

    /// - restore: 这次载入要不要滚回上次的位置（页面加载好后来问，只给一次）。
    static func answer(_ message: WKScriptMessage, webId: String, workspace: WorkspaceManager, restore: inout Bool) -> (value: Any?, error: String?) {
        // 只认自己这份网页的页面发来的（别的源 = 页面里嵌了外面的网站，不给它碰数据）
        guard message.frameInfo.securityOrigin.protocol == scheme,
              message.frameInfo.securityOrigin.host.lowercased() == webId.lowercased() else {
            return (nil, "unireader is only available to the web page itself")
        }
        guard let body = message.body as? [String: Any], let op = body["op"] as? String else { return (nil, "bad request") }
        if message.name == scrollHandler {
            guard message.frameInfo.isMainFrame else { return (nil, nil) }
            switch op {
            case "save":
                if let pos = WebBridgeScript.sanitizeScroll(body) { UserDefaults.standard.set(pos, forKey: scrollKey(webId)) }
            case "target" where restore:
                restore = false
                return (UserDefaults.standard.dictionary(forKey: scrollKey(webId)).flatMap(WebBridgeScript.sanitizeScroll), nil)
            default: break
            }
            return (nil, nil)
        }
        do {
            return (try workspace.webKV(webId: webId, op: op, key: body["key"] as? String, value: body["value"] as? String), nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    // MARK: 地址与本机记着的东西

    /// [anchor] = 页内锚点（元素的 `id` / `<a name>`，不带 `#`）。
    static func url(webId: String, path: String, anchor: String? = nil) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = webId.lowercased()
        c.path = "/" + path
        if let anchor, !anchor.isEmpty { c.fragment = anchor }
        return c.url
    }

    static func lastPathKey(_ id: String) -> String { "web.lastPath." + id.uppercased() }
    /// 上次滚到哪（本机记忆，不同步）：`{ p: 页面的 location.pathname, x, y, s?, sx?, sy? }`，见 `WebBridgeScript.scrollSource`。
    private static func scrollKey(_ id: String) -> String { "web.scroll." + id.uppercased() }
    static func titlesKey(_ id: String) -> String { "web.titles." + id.uppercased() }

    /// 这份网页在本机记着的东西（上次停在哪页、滚到哪、各页标题）的 UserDefaults 键。
    static func rememberedKeys(webId: String) -> [String] { [lastPathKey(webId), scrollKey(webId), titlesKey(webId)] }

    /// 网页删掉了：本机记着的那几样一并清掉（原来每份网页留 3 个键、删了也不清，清理方案 P0-27）。
    static func forgetRememberedState(webId: String) {
        for k in rememberedKeys(webId: webId) { UserDefaults.standard.removeObject(forKey: k) }
    }

    /// 下次打开这份网页时会停在哪一页（本机记忆；没有 = 首页）。
    static func lastPath(webId: String) -> String? { UserDefaults.standard.string(forKey: lastPathKey(webId)) }
}

/// `WKUserContentController` 强持有消息处理者：中转一层弱引用，视图拆掉时不被它留着。
private final class WeakScriptHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: WKScriptMessageHandlerWithReply?
    init(_ t: WKScriptMessageHandlerWithReply) { target = t }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        guard let target else { replyHandler(nil, "gone"); return }
        target.userContentController(userContentController, didReceive: message, replyHandler: replyHandler)
    }
}

/// `unireader-web://<网页 id>/<路径>` → 工作区 `Web/` 里的文件（`WebDocFiles`，支持 Range：视频要用）。
/// 读文件在后台队列；回给 WebKit 回到主线程，任务被停掉了就不回（回了会抛异常）。
final class WebDocSchemeHandler: NSObject, WKURLSchemeHandler {
    private weak var workspace: WorkspaceManager?
    private var files: [String: WebDocFiles] = [:]
    /// 还在等回答的任务（停掉的从这里拿走，读完文件时不在了就不回）。
    private var active = Set<ObjectIdentifier>()
    private let queue = DispatchQueue(label: "unireader.web-scheme", qos: .userInitiated, attributes: .concurrent)

    init(workspace: WorkspaceManager) { self.workspace = workspace }

    /// 清单变了：下次请求重新建表。
    @MainActor func invalidate() { files = [:] }

    @MainActor private func files(for host: String) -> WebDocFiles? {
        let key = host.lowercased()
        if let f = files[key] { return f }
        guard let ws = workspace, let folder = ws.folder,
              let doc = ws.webDocs.first(where: { $0.id.lowercased() == key }) ?? ws.webDoc(id: key.uppercased()) ?? ws.webDoc(id: key)
        else { return nil }
        let f = WebDocFiles(doc: doc, folder: folder)
        files[key] = f
        return f
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        MainActor.assumeIsolated {
            let req = urlSchemeTask.request
            guard let url = req.url, let host = url.host, let f = files(for: host) else {
                respond(urlSchemeTask, url: req.url, reply: WebDocFiles.Reply(status: 404, headers: [:], file: nil, range: nil,
                                                                              body: Data("Not found".utf8)), data: Data("Not found".utf8))
                return
            }
            let reply = f.reply(path: url.path, rangeHeader: req.value(forHTTPHeaderField: "Range"))
            let id = ObjectIdentifier(urlSchemeTask)
            active.insert(id)
            queue.async { [weak self] in
                let data = (try? f.body(of: reply)) ?? Data()
                DispatchQueue.main.async {
                    guard let self else { return }
                    MainActor.assumeIsolated {
                        guard self.active.remove(id) != nil else { return }
                        self.respond(urlSchemeTask, url: url, reply: reply, data: data)
                    }
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        MainActor.assumeIsolated { _ = active.remove(ObjectIdentifier(urlSchemeTask)) }
    }

    @MainActor private func respond(_ task: any WKURLSchemeTask, url: URL?, reply: WebDocFiles.Reply, data: Data) {
        guard let url, let resp = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                                   headerFields: reply.headers) else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        task.didReceive(resp)
        task.didReceive(data)
        task.didFinish()
    }
}
