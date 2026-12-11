import SwiftUI

struct ContentView: View {
    @StateObject private var speech = SpeechRecognizer()
    @State private var messages: [ChatMessage] = []
    @State private var input = ""
    @FocusState private var inputFocused: Bool

    private let router = IntentRouter.shared

    private static let starters = [
        "明天广州天气",
        "从太古汇到正佳广场怎么走",
        "明天下午三点提醒我开会",
        "今天有什么安排"
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            conversation
            suggestions
            inputBar
        }
        .background(Color(.systemGroupedBackground))
        .onAppear(perform: seedGreeting)
    }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("小助").font(.title2.bold())
                Text("天气 · 路线 · 日程").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if speech.isRecording {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text("正在听…").font(.caption).foregroundStyle(.secondary)
                }
            }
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

                micButton
                sendButton
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .padding(.top, 8)
        .background(.bar)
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
            let result = await reply(to: text)
            guard let index = messages.firstIndex(where: { $0.id == pending.id }) else { return }
            messages[index].pending = false
            messages[index].text = result.text
            messages[index].card = result.card
            messages[index].isError = result.isError
        }
    }

    private func seedGreeting() {
        guard messages.isEmpty else { return }
        messages.append(
            ChatMessage(
                role: .assistant,
                text: "我是小助。现在能帮你查天气、算路线、记日程。点下面话筒说话，或者直接打字。"
            )
        )
    }

    // MARK: 指令分发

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
                let summary = try await RouteTool.plan(origin: command.origin, destination: destination, mode: command.mode)
                return ("\(summary.originName) → \(summary.destinationName)", .route(summary), false)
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

        case .help:
            return (Self.helpText, nil, false)
        }
    }

    private static let helpText = """
    我目前只认三件事：

    • 天气：「明天广州天气」「这里会下雨吗」
    • 路线：「从太古汇到正佳广场怎么走」「走过去要多久」
    • 日程：「明天下午三点提醒我开会」「今天有什么安排」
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
        case .eventSaved(let draft):
            EventSavedCardView(draft: draft)
        case .eventList(let title, let items):
            EventListCardView(title: title, items: items)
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
