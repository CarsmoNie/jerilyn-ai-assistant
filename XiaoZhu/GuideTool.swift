import Foundation

// MARK: - 数据

struct GuideNote: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var desc: String
    var author: String
    var likes: String
    var url: URL?
}

struct GuideResult {
    var keyword: String
    var serverName: String
    var toolName: String
    var notes: [GuideNote]
    var rawText: String?
}

// MARK: - 工具

enum GuideTool {
    private static let keywordFields: Set<String> = [
        "keyword", "keywords", "query", "q", "search_keyword", "kw", "text", "word", "topic", "search_query"
    ]
    private static let countFields: Set<String> = [
        "limit", "page_size", "count", "num", "size", "pagesize"
    ]

    /// 依次尝试所有已配置的 MCP 服务，第一个成功的直接返回
    static func search(keyword: String, servers: [MCPServer]) async throws -> GuideResult {
        let usable = servers.filter { $0.isReady }
        guard !usable.isEmpty else {
            throw AssistantError.guide("还没配 MCP 服务。右上角齿轮里填一个（小红书数据服务的地址 + Token），再点测试连接。")
        }

        var lastError: Error?
        for server in usable {
            do {
                return try await search(keyword: keyword, server: server)
            } catch {
                lastError = error
            }
        }
        throw AssistantError.guide(lastError?.localizedDescription ?? "所有 MCP 服务都调用失败")
    }

    static func search(keyword: String, server: MCPServer) async throws -> GuideResult {
        let client = try MCPClient(server: server)
        _ = try await client.initialize()
        let tools = try await client.listTools()
        guard !tools.isEmpty else {
            throw AssistantError.guide("「\(server.name)」没有返回任何工具")
        }
        guard let tool = pickSearchTool(tools),
              let toolName = tool["name"] as? String else {
            let names = tools.compactMap { $0["name"] as? String }
            if names.contains(where: { $0.lowercased().contains("digest") }) {
                throw AssistantError.guide("「\(server.name)」只有链接转文字的工具（\(names.joined(separator: "、"))），不能按关键词搜索。想搜探店帖得换成带搜索能力的服务。")
            }
            throw AssistantError.guide("「\(server.name)」里没找到搜索类工具，它提供的工具是：\(names.joined(separator: "、"))")
        }

        let arguments = buildArguments(tool: tool, keyword: keyword)
        let result = try await client.callTool(name: toolName, arguments: arguments)
        let parsed = extractNotes(result, serverName: server.name, toolName: toolName)
        return GuideResult(
            keyword: keyword,
            serverName: server.name,
            toolName: toolName,
            notes: parsed.notes,
            rawText: parsed.raw
        )
    }

    // MARK: 挑工具

    static func pickSearchTool(_ tools: [[String: Any]]) -> [String: Any]? {
        func score(_ tool: [String: Any]) -> Int {
            let name = (tool["name"] as? String ?? "").lowercased()
            var value = 0
            if name.contains("search") { value += 3 }
            if name.contains("note") || name.contains("xhs") || name.contains("red") { value += 3 }
            if name.contains("detail") { value -= 2 }
            if name.contains("comment") { value -= 3 }
            if name.contains("user") || name.contains("creator") { value -= 2 }
            return value
        }
        return tools.max { score($0) < score($1) }
    }

    // MARK: 参数

    static func buildArguments(tool: [String: Any], keyword: String) -> [String: Any] {
        let schema = tool["inputSchema"] as? [String: Any] ?? [:]
        let properties = schema["properties"] as? [String: Any] ?? [:]
        var arguments: [String: Any] = [:]
        var filled = false

        for key in properties.keys {
            let lower = key.lowercased()
            if keywordFields.contains(lower) {
                arguments[key] = keyword
                filled = true
            } else if countFields.contains(lower) {
                arguments[key] = 10
            }
        }

        if !filled, let first = properties.keys.sorted().first {
            arguments[first] = keyword
        }
        return arguments
    }

    // MARK: 解析结果

    struct Parsed {
        var notes: [GuideNote]
        var raw: String?
    }

    static func extractNotes(_ result: [String: Any], serverName: String, toolName: String) -> Parsed {
        var texts: [String] = []
        if let content = result["content"] as? [[String: Any]] {
            for item in content {
                if let text = item["text"] as? String, !text.isEmpty {
                    texts.append(text)
                }
            }
        }

        var candidates: [[String: Any]] = []
        for text in texts {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else { continue }
            if let data = trimmed.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                candidates.append(object)
            } else if let data = trimmed.data(using: .utf8),
                      let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                candidates.append(["items": array])
            }
        }
        if let structured = result["structuredContent"] as? [String: Any] {
            candidates.append(structured)
        }

        var notes: [GuideNote] = []
        var seen = Set<String>()

        func walk(_ node: Any, _ depth: Int) {
            guard depth <= 4 else { return }
            if let array = node as? [Any] {
                for item in array {
                    if let dict = item as? [String: Any], looksLikeNote(dict) {
                        let note = makeNote(dict)
                        let key = (note.url?.absoluteString ?? "") + "|" + note.title
                        if !seen.contains(key) {
                            seen.insert(key)
                            notes.append(note)
                        }
                    } else {
                        walk(item, depth + 1)
                    }
                }
                return
            }
            if let dict = node as? [String: Any] {
                for value in dict.values {
                    walk(value, depth + 1)
                }
            }
        }

        for candidate in candidates {
            walk(candidate, 0)
        }

        let raw = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return Parsed(notes: notes, raw: raw.isEmpty ? nil : String(raw.prefix(1200)))
    }

    private static func looksLikeNote(_ dict: [String: Any]) -> Bool {
        let keys = ["title", "display_title", "desc", "note_card", "note_id", "noteId"]
        return keys.contains { dict[$0] != nil }
    }

    private static func makeNote(_ dict: [String: Any]) -> GuideNote {
        let card = dict["note_card"] as? [String: Any] ?? dict["noteCard"] as? [String: Any] ?? [:]
        let user = dict["user"] as? [String: Any] ?? dict["author"] as? [String: Any] ?? [:]

        var title = (dict["title"] as? String)
            ?? (dict["display_title"] as? String)
            ?? (card["display_title"] as? String)
            ?? (dict["name"] as? String)
            ?? ""
        let desc = (dict["desc"] as? String) ?? (dict["description"] as? String) ?? (card["desc"] as? String) ?? ""
        if title.isEmpty && !desc.isEmpty {
            title = String(desc.prefix(40))
        }

        let noteId = (dict["note_id"] as? String) ?? (dict["noteId"] as? String) ?? (dict["id"] as? String) ?? ""
        var urlString = (dict["url"] as? String)
            ?? (dict["link"] as? String)
            ?? (dict["note_url"] as? String)
            ?? (dict["share_url"] as? String)
            ?? ""
        if urlString.isEmpty && !noteId.isEmpty {
            urlString = "https://www.xiaohongshu.com/explore/\(noteId)"
        }

        let author = (user["nickname"] as? String)
            ?? (user["nick_name"] as? String)
            ?? (user["name"] as? String)
            ?? (dict["nickname"] as? String)
            ?? ""

        var likes = ""
        if let value = dict["liked_count"] as? String ?? dict["likes"] as? String ?? dict["like_count"] as? String {
            likes = value
        } else if let number = dict["liked_count"] as? Int {
            likes = "\(number)"
        } else if let info = dict["interact_info"] as? [String: Any] {
            likes = (info["liked_count"] as? String) ?? (info["likedCount"] as? String) ?? ""
        }

        return GuideNote(
            title: title.isEmpty ? "（无标题）" : title,
            desc: String(desc.prefix(80)),
            author: author,
            likes: likes,
            url: URL(string: urlString)
        )
    }
}
