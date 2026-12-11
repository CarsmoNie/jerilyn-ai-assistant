import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    private let store = CredentialsStore.shared

    /// 列表用视图自己的状态，不依赖任何发布者，改完就立刻重新渲染
    @State private var servers: [MCPServer] = []
    @State private var storageError: String?

    @State private var amapInput = ""
    @State private var amapStatus: StatusLine = .idle

    @State private var adding = false
    @State private var draftName = ""
    @State private var draftURL = ""
    @State private var draftToken = ""

    @State private var testingID: String?
    @State private var statuses: [String: StatusLine] = [:]
    @State private var saveNote: StatusLine = .idle

    private let draftKey = "__draft__"

    enum StatusLine: Equatable {
        case idle
        case running(String)
        case ok(String)
        case warn(String)
        case bad(String)

        var text: String {
            switch self {
            case .idle: return ""
            case .running(let m), .ok(let m), .warn(let m), .bad(let m): return m
            }
        }

        var color: Color {
            switch self {
            case .idle: return .secondary
            case .running: return .secondary
            case .ok: return .green
            case .warn: return .orange
            case .bad: return .red
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                mapSection
                mcpSection
                aboutSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                refresh()
            }
        }
    }

    // MARK: 高德

    private var mapSection: some View {
        Section {
            SecureField("高德 Web服务 Key", text: $amapInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Button {
                store.setAmapKey(amapInput)
                amapStatus = .ok("已保存，下次算路线就用这个 Key")
            } label: {
                Text("保存")
            }

            Button {
                testAmap()
            } label: {
                HStack {
                    Text("测试连通")
                    Spacer()
                    if case .running = amapStatus {
                        ProgressView().controlSize(.small)
                    }
                }
            }

            if !amapStatus.text.isEmpty {
                Text(amapStatus.text)
                    .font(.caption)
                    .foregroundStyle(amapStatus.color)
            }
        } header: {
            Text("高德地图")
        } footer: {
            Text("Web服务类型的 Key 才能算路线。留空时回落到编译期写入的 Secrets.xcconfig。")
        }
    }

    // MARK: MCP

    private var mcpSection: some View {
        Section {
            if let error = storageError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if servers.isEmpty {
                Text("还没有添加 MCP 服务。加一个小红书数据服务的地址和 Token，就能用「找攻略」。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(servers) { server in
                serverRow(server)
            }
            .onDelete { offsets in
                for index in offsets.sorted(by: >) {
                    store.remove(id: servers[index].id)
                }
                refresh()
            }

            if adding {
                TextField("名称，例如 小红书数据", text: $draftName)
                TextField("地址，https://mcp.example.com/mcp", text: $draftURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("Token", text: $draftToken)

                // 三个按钮各占一行：Form 里同一行放多个按钮，点击会串到别的按钮上
                Button {
                    testDraft()
                } label: {
                    HStack {
                        Label("测试连接（不保存）", systemImage: "antenna.radiowaves.left.and.right")
                        Spacer()
                        if testingID == draftKey {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .buttonStyle(.borderless)
                .disabled(draftURL.isEmpty || draftToken.isEmpty || testingID != nil)

                if !(statuses[draftKey] ?? .idle).text.isEmpty {
                    statusLine(statuses[draftKey] ?? .idle)
                }

                Button {
                    saveDraft()
                } label: {
                    Text("保存到列表").fontWeight(.semibold)
                }
                .buttonStyle(.borderless)
                .disabled(draftName.isEmpty || draftURL.isEmpty || draftToken.isEmpty)

                Button(role: .cancel) {
                    resetDraft()
                } label: {
                    Text("取消")
                }
                .buttonStyle(.borderless)
            } else {
                Button {
                    adding = true
                } label: {
                    Label("添加 MCP 服务", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)

                Button {
                    refresh()
                    saveNote = servers.isEmpty ? .warn("磁盘上读到 0 条") : .ok("从磁盘读到 \(servers.count) 条")
                } label: {
                    Label("从磁盘重读列表", systemImage: "arrow.clockwise")
                }
                .font(.footnote)
                .buttonStyle(.borderless)
            }

            if !saveNote.text.isEmpty {
                statusLine(saveNote)
            }
        } header: {
            Text("MCP 服务器 · \(servers.count) 条")
        } footer: {
            Text("Token 存在系统钥匙串里，不进代码仓库。「测试连接」不写盘，只跑一遍 initialize 和 tools/list；地址可省略 https://。")
        }
    }

    private func serverRow(_ server: MCPServer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(server.name).font(.subheadline.weight(.medium))
                Spacer()
                Text(server.isReady ? "已配置" : "待填 Token")
                    .font(.caption2)
                    .foregroundStyle(server.isReady ? .green : .orange)
            }

            Text(server.url)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(spacing: 12) {
                Button("测试连接") { test(server) }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .disabled(testingID != nil)

                if testingID == server.id {
                    ProgressView().controlSize(.mini)
                }

                Spacer()

                Button("删除", role: .destructive) {
                    store.remove(id: server.id)
                    refresh()
                }
                .font(.caption)
                .buttonStyle(.borderless)
            }

            if let status = statuses[server.id], !status.text.isEmpty {
                statusLine(status)
            }
        }
        .padding(.vertical, 2)
    }

    private func statusLine(_ status: StatusLine) -> some View {
        HStack(alignment: .top, spacing: 6) {
            if case .running = status {
                ProgressView().controlSize(.mini)
            }
            Text(status.text)
                .font(.caption2)
                .foregroundStyle(status.color)
        }
    }

    // MARK: 关于

    private var aboutSection: some View {
        Section {
            LabeledContent("版本", value: "第一阶段 · 四工具")
            LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "-")
        } header: {
            Text("关于")
        } footer: {
            Text("意图解析是本地规则匹配，不联网、零成本。天气走 Open-Meteo，路线走高德，日程走系统日历。")
        }
    }

    // MARK: 动作

    private func refresh() {
        store.load()
        servers = store.servers
        storageError = store.storageError
        amapInput = store.amapKey
    }

    private func resetDraft() {
        adding = false
        draftName = ""
        draftURL = ""
        draftToken = ""
        statuses[draftKey] = .idle
    }

    private func saveDraft() {
        guard let url = MCPURL.normalize(draftURL) else {
            statuses[draftKey] = .bad("地址不合法：「\(draftURL)」")
            return
        }
        let server = MCPServer(
            id: UUID().uuidString,
            name: draftName.trimmingCharacters(in: .whitespacesAndNewlines),
            url: url.absoluteString,
            token: draftToken.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        store.upsert(server)
        refresh()

        let ok = servers.contains { $0.id == server.id }
        saveNote = ok ? .ok("已保存「\(server.name)」，共 \(servers.count) 条")
                     : .bad("保存后读回不到这条，写盘失败")
        if ok, let status = statuses[draftKey], !status.text.isEmpty {
            statuses[server.id] = status
        }
        resetDraft()
    }

    /// 还没保存就先试连，用的 id 是 draftKey，不写盘
    private func testDraft() {
        guard let url = MCPURL.normalize(draftURL) else {
            statuses[draftKey] = .bad("地址不合法：「\(draftURL)」")
            return
        }
        let server = MCPServer(
            id: draftKey,
            name: draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "临时测试" : draftName,
            url: url.absoluteString,
            token: draftToken.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        test(server, statusKey: draftKey)
    }

    private func test(_ server: MCPServer, statusKey: String? = nil) {
        let key = statusKey ?? server.id
        testingID = server.id
        statuses[key] = .running("正在握手 initialize…")
        Task {
            do {
                let client = try MCPClient(server: server)
                let info = try await client.initialize()
                let serverInfo = info["serverInfo"] as? [String: Any] ?? [:]
                let name = serverInfo["name"] as? String ?? "MCP 服务"
                statuses[key] = .ok("已连上「\(name)」，正在取工具列表…")

                let tools = try await client.listTools()
                if tools.isEmpty {
                    statuses[key] = .warn("握手成功，但没取到工具列表（可能是权限或协议版本差异）")
                } else {
                    let names = tools.compactMap { $0["name"] as? String }.prefix(6).joined(separator: "、")
                    let more = tools.count > 6 ? " …" : ""
                    statuses[key] = .ok("可用工具 \(tools.count) 个：\(names)\(more)")
                }
            } catch {
                statuses[key] = .bad(error.localizedDescription)
            }
            testingID = nil
        }
    }

    private func testAmap() {
        store.setAmapKey(amapInput)
        amapStatus = .running("正在请求高德…")
        Task {
            do {
                var components = URLComponents(string: "https://restapi.amap.com/v5/place/text")!
                components.queryItems = [
                    URLQueryItem(name: "key", value: amapInput),
                    URLQueryItem(name: "keywords", value: "广州"),
                    URLQueryItem(name: "page_size", value: "1")
                ]
                let (data, _) = try await URLSession.shared.data(from: components.url!)
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
                let status = json["status"] as? String ?? ""
                if status == "1" {
                    let count = json["count"] as? String ?? "0"
                    amapStatus = .ok("Key 可用，已返回 \(count) 条结果")
                } else {
                    let info = json["info"] as? String ?? "未知错误"
                    amapStatus = .bad("不可用：\(info)")
                }
            } catch {
                amapStatus = .bad("请求失败：\(error.localizedDescription)")
            }
        }
    }
}
