import Foundation
import Testing
@testable import UniCore

/// 手写公式识别的视觉接口那条（`HANDWRITING-MATH-PLAN.md §9`）：请求拼得对、回答取得对、接口报错说得清。
@Suite(.serialized) struct FormulaVisionTests {
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])

    private func body(_ req: URLRequest) throws -> [String: Any] {
        let data = try #require(req.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func requestGoesToChatCompletionsWithTheImageInline() throws {
        let req = try FormulaVision.request(baseURL: " https://api.example.com/v1/ ", model: " vision-1 ", apiKey: " sk-abc ", png: png)
        #expect(req.url?.absoluteString == "https://api.example.com/v1/chat/completions")
        #expect(req.httpMethod == "POST")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sk-abc")
        #expect(req.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let b = try body(req)
        #expect(b["model"] as? String == "vision-1")
        #expect(b["reasoning_effort"] as? String == "low", "默认让模型少想一点")
        let plain = try FormulaVision.request(baseURL: "https://api.example.com/v1", model: "m", apiKey: "", png: png, reasoningEffort: nil)
        #expect(try body(plain)["reasoning_effort"] == nil, "不带就是真的没有这个键")
        let messages = try #require(b["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        #expect((messages[0]["content"] as? String)?.contains("LaTeX") == true)
        let parts = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(parts.map { $0["type"] as? String } == ["text", "image_url"])
        let url = try #require((parts[1]["image_url"] as? [String: Any])?["url"] as? String)
        #expect(url == "data:image/png;base64," + png.base64EncodedString())
        #expect((parts[0]["text"] as? String)?.contains("Context") == false, "没给上下文就不提")
    }

    @Test func addressVariantsAndBadOnes() throws {
        // 填的是整条地址也认，不再往后拼一遍
        let full = try FormulaVision.request(baseURL: "http://127.0.0.1:8080/v1/chat/completions", model: "m", apiKey: "", png: png)
        #expect(full.url?.absoluteString == "http://127.0.0.1:8080/v1/chat/completions")
        #expect(full.value(forHTTPHeaderField: "Authorization") == nil, "没有密钥就不带这个头（本机服务）")
        for bad in ["", "   ", "api.example.com/v1", "ftp://x/v1"] {
            #expect(throws: FormulaVision.Failure.badAddress(bad)) {
                _ = try FormulaVision.request(baseURL: bad, model: "m", apiKey: "", png: png)
            }
        }
    }

    @Test func hintIsPassedAsContextAndCapped() throws {
        let req = try FormulaVision.request(baseURL: "https://a.b/v1", model: "m", apiKey: "k", png: png, hint: "  设 A 为三阶矩阵  ")
        let parts = try #require((try body(req)["messages"] as? [[String: Any]])?[1]["content"] as? [[String: Any]])
        let text = try #require(parts[0]["text"] as? String)
        #expect(text.contains("设 A 为三阶矩阵") && text.contains("do not copy"))
        let long = try FormulaVision.request(baseURL: "https://a.b/v1", model: "m", apiKey: "k", png: png, hint: String(repeating: "题", count: 5000))
        let longText = try #require(((try body(long)["messages"] as? [[String: Any]])?[1]["content"] as? [[String: Any]])?[0]["text"] as? String)
        #expect(longText.filter { $0 == "题" }.count == FormulaContext.budget, "上下文太长只带前 \(FormulaContext.budget) 字")
    }

    @Test func cleanStripsWhatModelsWrapAroundTheFormula() {
        #expect(FormulaVision.clean("\\frac{a}{b}") == "\\frac{a}{b}")
        #expect(FormulaVision.clean("  $$\\int_0^1 x\\,dx$$  ") == "\\int_0^1 x\\,dx")
        #expect(FormulaVision.clean("\\[ a^2+b^2=c^2 \\]") == "a^2+b^2=c^2")
        #expect(FormulaVision.clean("$x_n+1$") == "x_n+1")
        #expect(FormulaVision.clean("\\(x\\)") == "x")
        #expect(FormulaVision.clean("```latex\n\\lim_{x\\to 0}\\frac{\\sin x}{x}\n```") == "\\lim_{x\\to 0}\\frac{\\sin x}{x}")
        #expect(FormulaVision.clean("```\n|A| = 0\n```") == "|A| = 0")
        #expect(FormulaVision.clean("识别结果：\n$$\\begin{aligned} a&=1 \\\\ b&=2 \\end{aligned}$$\n希望有帮助") == "\\begin{aligned} a&=1 \\\\ b&=2 \\end{aligned}",
                "前后带话：取第一块公式")
        #expect(FormulaVision.clean("$a$ 和 $b$") == "$a$ 和 $b$", "不是整段一对的不动")
        #expect(FormulaVision.clean("   ") == "")
    }

    @Test func answerIsReadFromStringOrParts() throws {
        func resp(_ content: Any) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
        }
        #expect(try FormulaVision.latex(fromResponse: resp("$$E=mc^2$$")) == "E=mc^2")
        #expect(try FormulaVision.latex(fromResponse: resp([["type": "text", "text": "\\alpha"], ["type": "text", "text": "+\\beta"]])) == "\\alpha+\\beta")
        #expect(throws: FormulaVision.Failure.empty) { _ = try FormulaVision.latex(fromResponse: resp("  ")) }
        #expect(throws: FormulaVision.Failure.unexpectedAnswer) { _ = try FormulaVision.latex(fromResponse: Data("{\"error\":\"x\"}".utf8)) }
        #expect(throws: FormulaVision.Failure.unexpectedAnswer) { _ = try FormulaVision.latex(fromResponse: Data("不是 JSON".utf8)) }
    }

    // MARK: 真的发一次（假接口）

    /// 把请求截下来、回一段预先摆好的话。
    final class Stub: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var status = 200
        nonisolated(unsafe) static var reply = Data()
        /// 排着队的回答（先用完这里的，再用 `status` / `reply`）
        nonisolated(unsafe) static var queue: [(Int, Data)] = []
        nonisolated(unsafe) static var seen: URLRequest?
        nonisolated(unsafe) static var seenBody: Data?
        nonisolated(unsafe) static var bodies: [Data] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.seen = request
            // URLSession 把 body 换成流交给协议：读出来
            if let s = request.httpBodyStream {
                s.open()
                var d = Data()
                var buf = [UInt8](repeating: 0, count: 4096)
                while s.hasBytesAvailable {
                    let n = s.read(&buf, maxLength: buf.count)
                    if n <= 0 { break }
                    d.append(buf, count: n)
                }
                s.close()
                Self.seenBody = d
            } else {
                Self.seenBody = request.httpBody
            }
            Self.bodies.append(Self.seenBody ?? Data())
            let (status, reply) = Self.queue.isEmpty ? (Self.status, Self.reply) : Self.queue.removeFirst()
            let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Stub.self]
        return URLSession(configuration: c)
    }

    @Test func recognizeSendsTheRequestAndReturnsCleanLatex() async throws {
        Stub.queue = []
        Stub.status = 200
        Stub.reply = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": "```latex\n\\sum_{n=0}^{\\infty}\\frac{x^n}{n!}\n```"]]]])
        let v = FormulaVision(baseURL: "https://vision.test/v1", model: "vl-max", apiKey: "sk-1")
        let out = try await v.recognize(png: png, hint: "泰勒展开", session: session())
        #expect(out == "\\sum_{n=0}^{\\infty}\\frac{x^n}{n!}")
        #expect(Stub.seen?.url?.absoluteString == "https://vision.test/v1/chat/completions")
        #expect(Stub.seen?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-1")
        let sentData = try #require(Stub.seenBody)
        let sent = try #require(try JSONSerialization.jsonObject(with: sentData) as? [String: Any])
        #expect(sent["model"] as? String == "vl-max")
    }

    private func sentEffort(_ body: Data) throws -> String? {
        (try JSONSerialization.jsonObject(with: body) as? [String: Any])?["reasoning_effort"] as? String
    }

    /// 服务不认「少想一点」这个参数：去掉再发一次，照样出结果；别的 400 不重发。
    @Test func aServiceThatRejectsReasoningEffortGetsARetryWithoutIt() async throws {
        let ok = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": "a+b"]]]])
        Stub.bodies = []
        Stub.queue = [(400, Data("{\"error\":{\"message\":\"Unrecognized request argument supplied: reasoning_effort\"}}".utf8)), (200, ok)]
        let v = FormulaVision(baseURL: "https://vision.test/v1", model: "old-model", apiKey: "k")
        #expect(try await v.recognize(png: png, session: session()) == "a+b")
        #expect(Stub.bodies.count == 2)
        #expect(try sentEffort(Stub.bodies[0]) == "low")
        #expect(try sentEffort(Stub.bodies[1]) == nil, "第二次不带这个参数")

        Stub.bodies = []
        Stub.queue = [(400, Data("{\"error\":{\"message\":\"image too large\"}}".utf8)), (200, ok)]
        await #expect(throws: FormulaVision.Failure.http(400, "{\"error\":{\"message\":\"image too large\"}}")) {
            _ = try await v.recognize(png: png, session: session())
        }
        #expect(Stub.bodies.count == 1, "别的 400 不重发")
        Stub.queue = []
    }

    @Test func recognizeReportsWhatTheServiceSaid() async throws {
        Stub.queue = []
        Stub.status = 401
        Stub.reply = Data("{\"error\":{\"message\":\"Invalid API key\"}}".utf8)
        let v = FormulaVision(baseURL: "https://vision.test/v1", model: "vl-max", apiKey: "bad")
        await #expect(throws: FormulaVision.Failure.http(401, "{\"error\":{\"message\":\"Invalid API key\"}}")) {
            _ = try await v.recognize(png: png, session: session())
        }
    }
}
