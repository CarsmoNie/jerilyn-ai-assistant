import Foundation

// MARK: - 错误

enum MCPError: LocalizedError {
    case badURL(String)
    case http(Int)
    case unauthorized(String)
    case protocolError(String)
    case toolError(String)

    var errorDescription: String? {
        switch self {
        case .badURL(let raw):
            return "地址不合法：「\(raw)」。要写成 https://域名/路径，注意别用中文冒号或全角斜杠"
        case .http(let code):
            return "MCP 返回 HTTP \(code)"
        case .unauthorized(let detail):
            return detail.isEmpty
                ? "Token 被拒绝（401/403），检查 Token 是否有效或额度是否用完"
                : "Token 被拒绝（401/403）：\(detail)"
        case .protocolError(let msg):
            return "MCP 协议错误：\(msg)"
        case .toolError(let msg):
            return "MCP 工具调用失败：\(msg)"
        }
    }
}

// MARK: - Streamable HTTP 客户端

/// 极简 MCP 客户端：只实现 initialize / tools/list / tools/call，
/// 够用来调第三方小红书数据服务。
final class MCPClient {
    private let endpoint: URL
    private let token: String
    private var sessionId: String?
    private var nextId = 1

    init(server: MCPServer) throws {
        guard let url = MCPURL.normalize(server.url) else {
            throw MCPError.badURL(server.url)
        }
        endpoint = url
        token = MCPURL.cleanToken(server.token)
    }

    // MARK: 公开方法

    @discardableResult
    func initialize() async throws -> [String: Any] {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": nextRequestId(),
            "method": "initialize",
            "params": [
                "protocolVersion": "2025-06-18",
                "capabilities": [String: Any](),
                "clientInfo": ["name": "xiaozhu-ios", "version": "1.0"]
            ]
        ]
        let response = try await post(payload)
        if let error = response["error"] as? [String: Any] {
            throw MCPError.protocolError(error["message"] as? String ?? "握手被拒")
        }
        let result = response["result"] as? [String: Any] ?? [:]

        // 通知服务端初始化完成，失败不影响后续
        let notify: [String: Any] = ["jsonrpc": "2.0", "method": "notifications/initialized"]
        _ = try? await post(notify)

        return result
    }

    func listTools() async throws -> [[String: Any]] {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": nextRequestId(),
            "method": "tools/list",
            "params": [String: Any]()
        ]
        let response = try await post(payload)
        if let error = response["error"] as? [String: Any] {
            throw MCPError.protocolError(error["message"] as? String ?? "拿不到工具列表")
        }
        let result = response["result"] as? [String: Any] ?? [:]
        return result["tools"] as? [[String: Any]] ?? []
    }

    func callTool(name: String, arguments: [String: Any]) async throws -> [String: Any] {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": nextRequestId(),
            "method": "tools/call",
            "params": ["name": name, "arguments": arguments]
        ]
        let response = try await post(payload)
        if let error = response["error"] as? [String: Any] {
            throw MCPError.toolError(error["message"] as? String ?? "未知错误")
        }
        return response["result"] as? [String: Any] ?? [:]
    }

    // MARK: 网络

    private func nextRequestId() -> Int {
        nextId += 1
        return nextId
    }

    private func post(_ payload: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 40
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let sessionId {
            request.setValue(sessionId, forHTTPHeaderField: "Mcp-Session-Id")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MCPError.http(-1)
        }
        if let sid = http.value(forHTTPHeaderField: "Mcp-Session-Id"), !sid.isEmpty {
            sessionId = sid
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            let body = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(160) ?? ""
            let hint = "已发送 \(token.count) 位 Token"
            throw MCPError.unauthorized(body.isEmpty ? hint : "\(hint)；服务端说 \(body)")
        }
        if http.statusCode >= 400 && http.statusCode != 202 {
            throw MCPError.http(http.statusCode)
        }
        if data.isEmpty {
            return [:]
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("text/event-stream") {
            if let object = Self.parseSSE(data) {
                return object
            }
            throw MCPError.protocolError("流式响应里没解析出 JSON")
        }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }
        // 少数服务返回 SSE 但头写 JSON，兜底再试一次
        if let object = Self.parseSSE(data) {
            return object
        }
        throw MCPError.protocolError("响应不是 JSON")
    }

    private static func parseSSE(_ data: Data) -> [String: Any]? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let json = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if json.isEmpty || json == "[DONE]" { continue }
            if let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
                return object
            }
        }
        return nil
    }
}

// MARK: - 地址规整

/// 用户手打或粘贴出来的地址经常带全角符号、零宽字符、缺 https://、首字母大写，
/// 直接用 URL(string:) 加大小写敏感判断会把合法地址判成非法，所以先洗一遍。
enum MCPURL {
    /// 用户常把整条 "Bearer ld_live_xxx" 连引号一起粘进来，这里洗掉
    static func cleanToken(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for junk in ["\u{200B}", "\u{FEFF}", "\u{00A0}", "\"", "'", "\n", "\r", "\t", " "] {
            text = text.replacingOccurrences(of: junk, with: "")
        }
        if text.lowercased().hasPrefix("bearer") {
            text = String(text.dropFirst("bearer".count))
        }
        while text.hasPrefix(":") { text.removeFirst() }
        return text
    }

    static func normalize(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for junk in ["\u{200B}", "\u{FEFF}", "\u{00A0}", "\n", "\r", "\t", " "] {
            text = text.replacingOccurrences(of: junk, with: "")
        }
        text = text
            .replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: "／", with: "/")
            .replacingOccurrences(of: "。", with: ".")
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "？", with: "?")

        guard !text.isEmpty else { return nil }

        let lower = text.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            text = "https://" + text
        }
        if text.lowercased().hasPrefix("http://") {
            text = "https://" + text.dropFirst("http://".count)
        }

        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           scheme == "https", url.host?.contains(".") == true {
            return url
        }
        if let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
           let url = URL(string: encoded), url.host != nil {
            return url
        }
        return nil
    }
}
