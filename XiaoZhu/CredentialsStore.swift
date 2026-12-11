import Foundation
import Security

// MARK: - 钥匙串

enum Keychain {
    @discardableResult
    static func save(_ value: String, service: String, account: String) -> OSStatus {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]

        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        return status
    }

    static func read(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - MCP 服务器

struct MCPServer: Identifiable, Hashable {
    var id: String
    var name: String
    var url: String
    var token: String

    var isReady: Bool {
        !url.trimmingCharacters(in: .whitespaces).isEmpty && !token.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// 落盘用的轻量结构：只放不敏感的 id / 名称 / 地址，Token 单独进钥匙串
private struct MCPServerMeta: Codable {
    var id: String
    var name: String
    var url: String
}

// MARK: - 凭证仓库

@MainActor
final class CredentialsStore {
    static let shared = CredentialsStore()

    private(set) var amapKey: String = ""
    private(set) var servers: [MCPServer] = []
    /// 写盘失败时给界面看，别让用户以为保存成功了
    private(set) var storageError: String?

    private let service = "com.jerilyn.xiaozhu.credentials"
    private let amapAccount = "amap_key"
    private let metaKey = "xiaozhu_mcp_servers_v2"

    private init() {
        load()
        #if DEBUG
        // 只在调试构建里跑存储自检，正式版不写任何探针数据
        diagnose()
        #endif
    }

    /// 启动时自检三条存储通道，写到 Documents/diag.log，方便直接捞日志排查
    private func diagnose() {
        var lines: [String] = []
        lines.append("=== \(ISO8601DateFormatter().string(from: Date())) ===")

        UserDefaults.standard.set("probe", forKey: "xiaozhu_probe")
        UserDefaults.standard.synchronize()
        let udOK = UserDefaults.standard.string(forKey: "xiaozhu_probe") == "probe"
        lines.append("UserDefaults 读写正常: \(udOK)")

        let base = fileURL.deletingLastPathComponent()
        let probe = base.appendingPathComponent("probe.txt")
        try? Data("probe".utf8).write(to: probe, options: .atomic)
        let fileOK = (try? String(contentsOf: probe, encoding: .utf8)) == "probe"
        lines.append("文件读写正常: \(fileOK)")

        let status = Keychain.save("probe", service: "com.jerilyn.xiaozhu.probe", account: "probe")
        let keyOK = Keychain.read(service: "com.jerilyn.xiaozhu.probe", account: "probe") == "probe"
        lines.append("钥匙串 save=\(status) read正常=\(keyOK)")
        lines.append("当前条数: \(decodedMetas()?.count ?? -1)")

        // 走一遍真实保存路径：写 -> 回读 -> 删
        let probeServer = MCPServer(id: "diag-probe", name: "自检条目", url: "https://example.com/mcp", token: "probe")
        upsert(probeServer)
        lines.append("保存后条数: \(decodedMetas()?.count ?? -1)")
        remove(id: "diag-probe")
        lines.append("删除后条数: \(decodedMetas()?.count ?? -1)")

        let log = base.appendingPathComponent("diag.log")
        let text = lines.joined(separator: "\n") + "\n"
        if let handle = try? FileHandle(forWritingTo: log) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: log, options: .atomic)
        }
    }

    // 双保险：UserDefaults 之外再写一份 JSON 文件，任一路能读到就算成功
    private var fileURL: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("mcp_servers.json")
    }

    private func decodedMetas() -> [MCPServerMeta]? {
        if let data = UserDefaults.standard.data(forKey: metaKey),
           let metas = try? JSONDecoder().decode([MCPServerMeta].self, from: data) {
            return metas
        }
        if let data = try? Data(contentsOf: fileURL),
           let metas = try? JSONDecoder().decode([MCPServerMeta].self, from: data) {
            return metas
        }
        return nil
    }

    func load() {
        if let saved = Keychain.read(service: service, account: amapAccount),
           !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            amapKey = saved
        } else {
            amapKey = Self.bundledKey()
        }

        guard let metas = decodedMetas() else {
            servers = []
            return
        }
        servers = metas.map { meta in
            MCPServer(
                id: meta.id,
                name: meta.name,
                url: meta.url,
                token: Keychain.read(service: service, account: tokenAccount(meta.id)) ?? ""
            )
        }
    }

    func setAmapKey(_ value: String) {
        amapKey = value.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.save(amapKey, service: service, account: amapAccount)
    }

    func upsert(_ server: MCPServer) {
        var list = servers
        if let index = list.firstIndex(where: { $0.id == server.id }) {
            list[index] = server
        } else {
            list.append(server)
        }
        servers = list

        let status = Keychain.save(server.token, service: service, account: tokenAccount(server.id))
        if status != errSecSuccess {
            storageError = "Token 写入钥匙串失败（\(status)），这次只存了地址"
        }
        persist()
    }

    func remove(id: String) {
        servers = servers.filter { $0.id != id }
        Keychain.delete(service: service, account: tokenAccount(id))
        persist()
    }

    var readyServers: [MCPServer] {
        servers.filter { $0.isReady }
    }

    private func tokenAccount(_ id: String) -> String {
        "mcp_token_\(id)"
    }

    private func persist() {
        let metas = servers.map { MCPServerMeta(id: $0.id, name: $0.name, url: $0.url) }
        guard let data = try? JSONEncoder().encode(metas) else {
            storageError = "列表编码失败"
            return
        }
        UserDefaults.standard.set(data, forKey: metaKey)
        UserDefaults.standard.synchronize()
        try? data.write(to: fileURL, options: .atomic)

        let check = UserDefaults.standard.data(forKey: metaKey)
            .flatMap { try? JSONDecoder().decode([MCPServerMeta].self, from: $0) }
        if check?.count != metas.count {
            storageError = "列表回读不一致：写入 \(metas.count) 条，读回 \(check?.count ?? -1) 条"
        }
    }

    /// 优先用设置里存过的 Key，其次回落到编译期注入的 Secrets.xcconfig
    nonisolated static func effectiveAmapKey() -> String {
        if let saved = Keychain.read(service: "com.jerilyn.xiaozhu.credentials", account: "amap_key"),
           !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return saved
        }
        return bundledKey()
    }

    nonisolated static func bundledKey() -> String {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "AMapKey") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty || raw.hasPrefix("$(") { return "" }
        return raw
    }
}
