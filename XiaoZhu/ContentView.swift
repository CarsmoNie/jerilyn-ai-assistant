import SwiftUI

struct ContentView: View {
    @StateObject private var speech = SpeechRecognizer()
    @State private var messages: [ChatMessage] = []
    @State private var input = ""
    @State private var showSettings = false
    @FocusState private var inputFocused: Bool

    private let router = IntentRouter.shared

    private static let starters = [
        "明天广州天气",
        "从当前位置到太古汇的路线查询",
        "明天下午三点提醒我开会",
        "太古汇附近有什么好吃的探店帖"
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            conversation
            suggestions
            inputBar
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            seedGreeting()
            // 启动就把凭证仓库读起来，顺便跑一次存储自检
            _ = CredentialsStore.shared
            // 启动时先把定位授权要到，免得第一次问路线卡在弹窗上
            LocationProvider.shared.warmUp()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("小助").font(.title2.bold())
                Text("天气 · 路线 · 日程 · 攻略").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if speech.isRecording {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text("正在听…").font(.caption).foregroundStyle(.secondary)
                }
            }
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("设置")
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    // MARK: 消息列表

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(messages) { message in
                        MessageRow(message: message)
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onChange(of: speech.transcript) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }

    // MARK: 示例指令

    private var suggestions: some View {
        Group {
            if messages.count <= 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.starters, id: \.self) { text in
                            Button {
                                send(text)
                            } label: {
                                Text(text)
                                    .font(.footnote)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 6)
            }
        }
    }

    // MARK: 输入区

    private var inputBar: some View {
        VStack(spacing: 6) {
            if let errorText = speech.errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("说点什么…", text: currentTextBinding, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .submitLabel(.send)
                    .onSubmit(sendCurrent)
                    // 多行输入框的 Return 默认是换行，onSubmit 不会触发，
                    // 所以盯住文本末尾的换行符，收到就直接发出去
                    .onChange(of: currentText) { _, value in
                        guard value.hasSuffix("\n") else { return }
                        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        input = ""
                        speech.transcript = ""
                        if speech.isRecording { speech.stop() }
                        if !cleaned.isEmpty { send(cleaned) }
                    }

                micButton
                sendButton
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .padding(.top, 8)
        .background(.bar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("发送") { sendCurrent() }
                    .fontWeight(.semibold)
                    .disabled(!canSend)
            }
        }
    }

    private var currentTextBinding: Binding<String> {
        if speech.isRecording {
            return Binding(get: { speech.transcript }, set: { speech.transcript = $0 })
        }
        return $input
    }

    private var micButton: some View {
        Button {
            if speech.isRecording {
                speech.stop()
                let text = speech.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                speech.transcript = ""
                if !text.isEmpty { send(text) }
            } else {
                inputFocused = false
                Task { await speech.start() }
            }
        } label: {
            Image(systemName: speech.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(speech.isRecording ? Color.red : Color.accentColor)
        }
        .accessibilityLabel(speech.isRecording ? "停止录音" : "语音输入")
    }

    private var sendButton: some View {
        Button(action: sendCurrent) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(canSend ? Color.accentColor : Color.secondary.opacity(0.4))
        }
        .disabled(!canSend)
        .accessibilityLabel("发送")
    }

    private var canSend: Bool {
        !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var currentText: String {
        speech.isRecording ? speech.transcript : input
    }

    // MARK: 交互

    private func sendCurrent() {
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if speech.isRecording { speech.stop() }
        send(text)
    }

    private func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        input = ""
        speech.transcript = ""
        inputFocused = false

        messages.append(ChatMessage(role: .user, text: text))
        let pending = ChatMessage(role: .assistant, text: "正在处理…", pending: true)
        messages.append(pending)

        Task { @MainActor in
            let result = await replyWithTimeout(text)
            guard let index = messages.firstIndex(where: { $0.id == pending.id }) else { return }
            messages[index].pending = false
            messages[index].text = result.text
            messages[index].card = result.card
            messages[index].isError = result.isError
        }
    }

    /// 给整条指令兜一个总超时，避免气泡一直停在「正在处理…」
    private final class ReplyBox: @unchecked Sendable {
        var value: (text: String, card: AssistantCard?, isError: Bool)?
    }

    private func replyWithTimeout(_ text: String, seconds: UInt64 = 45) async -> (text: String, card: AssistantCard?, isError: Bool) {
        let box = ReplyBox()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.fillReply(text, into: box) }
            group.addTask { await self.fillTimeout(seconds, into: box) }
            _ = await group.next()
            group.cancelAll()
        }
        return box.value ?? ("没拿到结果，再说一次试试。", nil, true)
    }

    @MainActor
    private func fillReply(_ text: String, into box: ReplyBox) async {
        let result = await reply(to: text)
        if box.value == nil { box.value = result }
    }

    private func fillTimeout(_ seconds: UInt64, into box: ReplyBox) async {
        try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
        if Task.isCancelled { return }
        if box.value == nil {
            box.value = ("这条超过 \(seconds) 秒还没算完，多半是定位没返回或高德没响应。把起点也说清楚再试一次，比如「从体育西路到太古汇」。", nil, true)
        }
    }

    private func seedGreeting() {
        guard messages.isEmpty else { return }
        messages.append(
            ChatMessage(
                role: .assistant,
                text: "我是小助。现在能帮你查天气、算路线、记日程、找攻略。点下面话筒说话，或者直接打字。"
            )
        )
    }

    // MARK: 指令分发

    @MainActor
    private func reply(to text: String) async -> (text: String, card: AssistantCard?, isError: Bool) {
        let command = router.parse(text)

        switch command.kind {
        case .weather:
            do {
                let snapshot = try await WeatherTool.snapshot(city: command.city, dayOffset: command.dayOffset)
                let lines = [snapshot.headline, snapshot.umbrellaTip].compactMap { $0 }
                return (lines.joined(separator: " "), .weather(snapshot), false)
            } catch {
                return (error.localizedDescription, nil, true)
            }

        case .route:
            guard let destination = command.destination else {
                return ("要去哪儿？可以这样说：「从太古汇到正佳广场怎么走」。", nil, false)
            }
            do {
                let comparison = try await RouteTool.compare(origin: command.origin, destination: destination, prefer: command.mode)
                let head = "\(comparison.originName) → \(comparison.destinationName)：\(comparison.headline)"
                return (head, .routes(comparison), false)
            } catch {
                return (error.localizedDescription, nil, true)
            }

        case .createEvent:
            guard let start = command.eventStart else {
                return ("没抓到具体时间。说「明天下午三点提醒我开会」这种格式最稳。", nil, false)
            }
            do {
                let draft = try await CalendarTool.create(
                    title: command.eventTitle ?? "新日程",
                    start: start,
                    location: command.eventLocation
                )
                return ("已经写进系统日历了。", .eventSaved(draft), false)
            } catch {
                return (error.localizedDescription, nil, true)
            }

        case .querySchedule:
            let date = command.queryDate ?? Date()
            do {
                let items = try await CalendarTool.events(on: date)
                let title = date.zhuDayText
                let summary = items.isEmpty ? "\(title)没有日程。" : "\(title)有 \(items.count) 个日程。"
                return (summary, .eventList(title: title, items: items), false)
            } catch {
                return (error.localizedDescription, nil, true)
            }

        case .guide:
            let keyword = command.keyword ?? text
            do {
                let result = try await GuideTool.search(keyword: keyword, servers: CredentialsStore.shared.servers)
                let summary = result.notes.isEmpty
                    ? "「\(keyword)」这次没搜到结构化笔记。"
                    : "「\(keyword)」找到 \(result.notes.count) 条笔记，点开看原文。"
                return (summary, .notes(result), false)
            } catch {
                return (error.localizedDescription, nil, true)
            }

        case .help:
            return (Self.helpText, nil, false)
        }
    }

    private static let helpText = """
    我目前只认四件事：

    • 天气：「明天广州天气」「这里会下雨吗」
    • 路线：「从当前位置到太古汇的路线查询」「太古汇怎么走」
    • 日程：「明天下午三点提醒我开会」「今天有什么安排」
    • 攻略：「太古汇附近有什么好吃的探店帖」（需要先在设置里配 MCP 服务）
    """
}

// MARK: - 单条消息

struct MessageRow: View {
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

        case .assistant:
            VStack(alignment: .leading, spacing: 10) {
                if message.pending {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(message.text).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    if !message.text.isEmpty {
                        Text(message.text)
                            .font(.body)
                            .foregroundStyle(message.isError ? Color.red : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    if let card = message.card {
                        CardView(card: card)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 卡片分发

struct CardView: View {
    let card: AssistantCard

    var body: some View {
        switch card {
        case .weather(let snapshot):
            WeatherCardView(snapshot: snapshot)
        case .route(let summary):
            RouteCardView(summary: summary)
        case .routes(let comparison):
            RouteOptionsCardView(comparison: comparison)
        case .eventSaved(let draft):
            EventSavedCardView(draft: draft)
        case .eventList(let title, let items):
            EventListCardView(title: title, items: items)
        case .notes(let result):
            NoteCardView(result: result)
        }
    }
}

// MARK: - 天气卡片

struct WeatherCardView: View {
    let snapshot: WeatherSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(snapshot.city).font(.headline)
                    Text(snapshot.conditionText).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: snapshot.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 34))
                Text("\(Int(snapshot.temperature.rounded()))°")
                    .font(.system(size: 38, weight: .light, design: .rounded))
            }

            HStack(spacing: 18) {
                metric("体感", "\(Int(snapshot.feelsLike.rounded()))°")
                metric("湿度", "\(snapshot.humidity)%")
                metric("风速", "\(Int(snapshot.windSpeed.rounded())) km/h")
            }

            Divider()

            HStack(spacing: 0) {
                ForEach(snapshot.days) { day in
                    VStack(spacing: 5) {
                        Text(day.weekday).font(.caption2).foregroundStyle(.secondary)
                        Image(systemName: day.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 18))
                        Text("\(Int(day.min.rounded()))° ~ \(Int(day.max.rounded()))°").font(.caption2)
                        Text("降水 \(day.rainProbability)%").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.medium))
        }
    }
}

// MARK: - 路线卡片

struct RouteCardView: View {
    let summary: RouteSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(summary.originName).lineLimit(1)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                Text(summary.destinationName).lineLimit(1)
            }
            .font(.subheadline.weight(.medium))

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(summary.durationText)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                Text(summary.distanceText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(summary.requestedMode.rawValue)
                    .font(.caption2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
            }

            if let extra = summary.extraCostText {
                Text(extra)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let note = summary.sourceNote {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if !summary.steps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(summary.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(index + 1).")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(step)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if let url = summary.mapsURL {
                Link(destination: url) {
                    Label("在高德地图中打开", systemImage: "map")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// MARK: - 多方案路线卡片

struct RouteOptionsCardView: View {
    let comparison: RouteComparison

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(comparison.originName).lineLimit(1)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                Text(comparison.destinationName).lineLimit(1)
            }
            .font(.subheadline.weight(.medium))

            ForEach(comparison.options) { option in
                optionRow(option)
            }

            Text("点右侧按钮在高德地图里看实时路况和完整走法")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func optionRow(_ option: RouteSummary) -> some View {
        let isFastest = comparison.fastest?.requestedMode == option.requestedMode
        let asked = option.requestedMode == comparison.requestedMode

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: symbol(for: option.requestedMode))
                    .font(.system(size: 16))
                    .frame(width: 22)
                    .foregroundStyle(.tint)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(option.requestedMode.rawValue)
                            .font(.subheadline.weight(.medium))
                        if isFastest {
                            Text("最快")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.16), in: Capsule())
                        }
                        if asked && !isFastest {
                            Text("你问的")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                    }
                    Text("\(option.durationText) · \(option.distanceText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let url = option.mapsURL {
                    Link(destination: url) {
                        Label("高德", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                }
            }

            if let extra = option.extraCostText {
                Text(extra)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 32)
            }

            if asked, !option.steps.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(option.steps.prefix(3).enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 5) {
                            Text("\(index + 1).").font(.caption2).foregroundStyle(.tertiary)
                            Text(step).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.leading, 32)
            }
        }
        .padding(.vertical, 4)
    }

    private func symbol(for mode: RouteMode) -> String {
        switch mode {
        case .automobile: return "car.fill"
        case .transit: return "tram.fill"
        case .walking: return "figure.walk"
        case .riding: return "bicycle"
        }
    }
}

// MARK: - 日程卡片

struct EventSavedCardView: View {
    let draft: CalendarEventDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(draft.title).font(.headline)
            }
            Text("\(draft.start.zhuDayText) \(draft.start.zhuTimeText) - \(draft.end.zhuTimeText)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("已写入系统日历，并设了提前 10 分钟提醒。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct EventListCardView: View {
    let title: String
    let items: [CalendarItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.medium))

            if items.isEmpty {
                Text("这一天是空的，可以给自己安排点事。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.isAllDay ? "全天" : item.start.zhuTimeText)
                                .font(.caption.weight(.medium))
                            if !item.isAllDay {
                                Text(item.end.zhuTimeText)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 46, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.subheadline)
                            if let location = item.location, !location.isEmpty {
                                Text(location).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// MARK: - 日期格式

extension Date {
    var zhuTimeText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: self)
    }

    var zhuDayText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: self)
    }
}
// MARK: - 笔记卡片（找攻略）

struct NoteCardView: View {
    let result: GuideResult

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "book.fill")
                    .font(.caption)
                    .foregroundStyle(.pink)
                Text(result.keyword)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(result.notes.count) 条")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if result.notes.isEmpty {
                if let raw = result.rawText {
                    Text(raw)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(10)
                    Text("返回内容不是标准笔记结构，先原样贴出来。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("这次没有搜到内容。换个说法，或者检查设置里的 MCP 服务。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                let shown = Array(result.notes.prefix(6))
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, note in
                    Group {
                        if let url = note.url {
                            Link(destination: url) { noteRow(note) }
                        } else {
                            noteRow(note)
                        }
                    }
                    if index < shown.count - 1 {
                        Divider()
                    }
                }
            }

            Text("数据来自「\(result.serverName)」的 \(result.toolName)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func noteRow(_ note: GuideNote) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 6) {
                Text(note.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if note.url != nil {
                    Image(systemName: "arrow.up.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            let meta = [note.author, note.likes.isEmpty ? nil : "赞 \(note.likes)", note.desc.isEmpty ? nil : note.desc]
                .compactMap { $0 }
                .joined(separator: " · ")
            if !meta.isEmpty {
                Text(meta)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
