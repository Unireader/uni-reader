import Foundation

/// 手写公式识别里「用户自己填的视觉接口」那条（`HANDWRITING-MATH-PLAN.md §9`）：把一张图交给 OpenAI 兼容的对话接口
/// （`…/chat/completions`，图片以 data URL 放在消息里），取回 LaTeX。
///
/// 请求怎么拼（`request`）、回答怎么取（`latex(fromResponse:)` / `clean`）都是纯函数，模块测试 `FormulaVisionTests` 直接核对；
/// 真正发请求的只有 `recognize`。一问一答，不带工具、不留上下文。
public struct FormulaVision: Sendable {
    public let baseURL: String
    public let model: String
    public let apiKey: String

    public init(baseURL: String, model: String, apiKey: String) {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
    }

    public enum Failure: Error, Equatable {
        /// 接口地址写得不对
        case badAddress(String)
        /// 接口回了错误（状态码 + 它说的话，截到 300 字）
        case http(Int, String)
        /// 回的不是认得的样子
        case unexpectedAnswer
        /// 回答里没有内容
        case empty
    }

    /// 给模型的话。只要 LaTeX：解释、`$`、代码围栏都会被 `clean` 去掉，但少说一点它错得也少。
    public static let instruction = """
        You transcribe handwritten mathematics into LaTeX. Output ONLY the LaTeX for what is written in the image: \
        no explanation, no surrounding $ or \\[ \\], no code fences. \
        If there are several lines, put them in an aligned environment and separate lines with \\\\. \
        Write Chinese or other words that appear between formulas with \\text{...}. \
        Where the handwriting is unclear, write the most likely reading.
        """

    /// 让模型少想一点（`reasoning_effort`，用户 2026-12-24 定「要设置低思考」）：转写手写式子不需要长篇推理，
    /// 默认的思考强度下 DeepSeek 的 flash 模型一段要想上万字、最慢 27 秒（`HANDWRITING-MATH-PLAN.md §9.4`）。
    /// `low` 在 OpenAI 与 DeepSeek 的对话接口里都是合法取值；不认这个参数的服务见 `recognize` 里的退路。
    static let reasoningEffort = "low"

    /// 拼一次识别的请求。`hint` = 帮着辨认的上下文（题干、这一页的文字），可以不给；`reasoningEffort` nil = 不带这个参数。
    static func request(baseURL: String, model: String, apiKey: String, png: Data, hint: String? = nil,
                        reasoningEffort: String? = FormulaVision.reasoningEffort) throws -> URLRequest {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        // 有人填的是整条地址（带 /chat/completions），有人只填到 /v1：两种都认
        let full = base.hasSuffix("/chat/completions") ? base : base + "/chat/completions"
        guard !base.isEmpty, let url = URL(string: full), let scheme = url.scheme, scheme == "http" || scheme == "https", url.host != nil else {
            throw Failure.badAddress(baseURL)
        }
        var ask = "Transcribe the handwriting in this image into LaTeX."
        if let h = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty {
            ask += "\n\nContext, only to help you read the handwriting (do not copy it into the answer):\n" + String(h.prefix(FormulaContext.budget))
        }
        var body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0,
            "messages": [
                ["role": "system", "content": instruction],
                ["role": "user", "content": [
                    ["type": "text", "text": ask],
                    ["type": "image_url", "image_url": ["url": "data:image/png;base64," + png.base64EncodedString()]],
                ] as [[String: Any]]],
            ] as [[String: Any]],
        ]
        if let reasoningEffort { body["reasoning_effort"] = reasoningEffort }
        var req = URLRequest(url: url, timeoutInterval: 90)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// 从接口的回答里取出 LaTeX（`choices[0].message.content`，是字符串或一串分段都认）。
    public static func latex(fromResponse data: Data) throws -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else { throw Failure.unexpectedAnswer }
        var text = ""
        if let s = message["content"] as? String {
            text = s
        } else if let parts = message["content"] as? [[String: Any]] {
            text = parts.compactMap { $0["text"] as? String }.joined()
        }
        let out = clean(text)
        guard !out.isEmpty else { throw Failure.empty }
        return out
    }

    /// 把模型的回答收拾成光秃秃的 LaTeX：有代码围栏取围栏里的；有 `$$…$$` / `\[…\]` 取第一块里的；
    /// 否则整段去掉两头的 `$…$` / `\(…\)`。模型常在前面加一句「识别结果：」，所以块在中间也认。
    public static func clean(_ reply: String) -> String {
        var s = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let inner = between(s, open: "```", close: "```") {
            // 围栏第一行可能是语言名（latex / tex / math）
            var body = inner
            if let nl = body.firstIndex(of: "\n") {
                let first = body[..<nl].trimmingCharacters(in: .whitespaces)
                if first.allSatisfy({ $0.isLetter }) { body = String(body[body.index(after: nl)...]) }
            }
            s = body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let inner = between(s, open: "$$", close: "$$") ?? between(s, open: "\\[", close: "\\]") {
            return inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (open, close) in [("\\(", "\\)"), ("$", "$")] where s.hasPrefix(open) && s.hasSuffix(close) && s.count >= open.count + close.count {
            let inner = String(s.dropFirst(open.count).dropLast(close.count))
            // 整段只有一对：里面不能再有这个定界符（`$a$ 和 $b$` 不是一对）
            if !inner.contains(open == "$" ? "$" : close) { return inner.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return s
    }

    /// `open` 之后到下一个 `close` 之前的那一段（第一处）；没有成对的 = nil。
    private static func between(_ s: String, open: String, close: String) -> String? {
        guard let a = s.range(of: open), let b = s.range(of: close, range: a.upperBound..<s.endIndex) else { return nil }
        return String(s[a.upperBound..<b.lowerBound])
    }

    /// 识别一次。`session` 留给测试换成假的。
    /// 先带着「少想一点」发；服务不认这个参数（回 400、报错里点了它的名）就去掉再发一次——有的 OpenAI 兼容服务见到不认识的参数直接拒绝。
    public func recognize(png: Data, hint: String? = nil, session: URLSession = .shared) async throws -> String {
        do {
            return try await send(png: png, hint: hint, reasoningEffort: Self.reasoningEffort, session: session)
        } catch Failure.http(400, let said) where said.contains("reasoning_effort") {
            return try await send(png: png, hint: hint, reasoningEffort: nil, session: session)
        }
    }

    private func send(png: Data, hint: String?, reasoningEffort: String?, session: URLSession) async throws -> String {
        let req = try Self.request(baseURL: baseURL, model: model, apiKey: apiKey, png: png, hint: hint, reasoningEffort: reasoningEffort)
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw Failure.http(code, String(data: data.prefix(300), encoding: .utf8) ?? "")
        }
        return try Self.latex(fromResponse: data)
    }
}
