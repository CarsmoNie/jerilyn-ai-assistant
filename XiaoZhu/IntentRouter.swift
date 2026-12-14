import Foundation

// MARK: - 指令类型

enum CommandKind {
    case weather
    case route
    case createEvent
    case querySchedule
    case guide
    case shopping
    case help
}

struct ParsedCommand {
    var kind: CommandKind
    var city: String?
    var dayOffset: Int = 0
    var origin: String?
    var destination: String?
    var mode: RouteMode = .automobile
    var eventTitle: String?
    var eventStart: Date?
    var eventLocation: String?
    var queryDate: Date?
    /// 找攻略的关键词
    var keyword: String?
    /// 淘宝搜索关键词
    var shoppingKeyword: String?
}

// MARK: - 正则小工具

func zhuFirstMatch(_ pattern: String, in text: String) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
    var groups: [String] = []
    for index in 0..<match.numberOfRanges {
        if let r = Range(match.range(at: index), in: text) {
            groups.append(String(text[r]))
        } else {
            groups.append("")
        }
    }
    return groups
}

func zhuRemove(_ pattern: String, from text: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
    let range = NSRange(text.startIndex..., in: text)
    return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
}

// MARK: - 意图路由

final class IntentRouter {
    static let shared = IntentRouter()

    private let cities: [String] = [
        "呼和浩特", "乌鲁木齐", "石家庄", "哈尔滨", "秦皇岛", "张家界", "景德镇",
        "广州", "深圳", "珠海", "佛山", "东莞", "中山", "惠州", "汕头", "湛江", "江门", "肇庆", "清远",
        "北京", "上海", "天津", "重庆", "香港", "澳门", "台北", "高雄",
        "杭州", "南京", "苏州", "无锡", "宁波", "温州", "绍兴", "合肥", "福州", "厦门", "泉州",
        "南昌", "长沙", "武汉", "郑州", "洛阳", "开封", "济南", "青岛", "烟台", "太原",
        "沈阳", "大连", "长春", "西安", "兰州", "西宁", "银川", "拉萨",
        "成都", "昆明", "贵阳", "南宁", "桂林", "海口", "三亚", "大理", "丽江", "敦煌",
        "东京", "大阪", "首尔", "曼谷", "新加坡", "吉隆坡", "悉尼", "伦敦", "巴黎", "纽约"
    ].sorted { $0.count > $1.count }

    func parse(_ input: String) -> ParsedCommand {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ParsedCommand(kind: .help) }

        if isWeather(text) { return parseWeather(text) }
        if isCreateEvent(text) { return parseCreateEvent(text) }
        if isQuerySchedule(text) { return parseQuerySchedule(text) }
        if isRoute(text) { return parseRoute(text) }
        if isShopping(text) { return parseShopping(text) }
        if isGuide(text) { return parseGuide(text) }
        if let city = detectCity(text), text.count <= 12 {
            // 只说「广州」也当成天气查询
            var command = ParsedCommand(kind: .weather)
            command.city = city
            return command
        }
        return ParsedCommand(kind: .help)
    }

    // MARK: 天气

    private func isWeather(_ text: String) -> Bool {
        let keys = ["天气", "气温", "温度", "几度", "下雨", "带伞", "冷不冷", "热不热", "穿什么", "要不要带"]
        return keys.contains { text.contains($0) }
    }

    private func detectCity(_ text: String) -> String? {
        for city in cities where text.contains(city) {
            return city
        }
        return nil
    }

    private func parseWeather(_ text: String) -> ParsedCommand {
        var command = ParsedCommand(kind: .weather)
        command.city = detectCity(text)
        command.dayOffset = dayOffset(in: text) ?? 0
        return command
    }

    private func dayOffset(in text: String) -> Int? {
        if text.contains("大后天") { return 3 }
        if text.contains("后天") { return 2 }
        if text.contains("明天") || text.contains("明日") { return 1 }
        if text.contains("今天") || text.contains("今日") || text.contains("现在") || text.contains("当前") { return 0 }
        return nil
    }

    // MARK: 路线

    // MARK: 淘宝搜索

    private func isShopping(_ text: String) -> Bool {
        let keys = ["淘宝", "买", "购买", "商品", "搜一下", "搜索一下", "搜索", "帮我搜", "帮我搜索", "比价"]
        return keys.contains { text.contains($0) }
    }

    private func parseShopping(_ text: String) -> ParsedCommand {
        var command = ParsedCommand(kind: .shopping)
        var keyword = text
        keyword = zhuRemove("^(帮我|请帮我|帮我在淘宝|在淘宝|淘宝上|淘宝里|淘宝|帮我)\\s*", from: keyword)
        keyword = zhuRemove("(搜索一下|搜索|搜一下|搜|找一下|找|买|购买|比价|商品|可以吗|好吗)[：:，,。！？!?]?", from: keyword)
        command.shoppingKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        return command
    }

    private func isRoute(_ text: String) -> Bool {
        let keys = ["怎么走", "怎么去", "怎么到", "如何走", "如何到", "路线", "导航", "多远", "多久能到", "多久到",
                    "带我去", "我要去", "怎么过去", "打车", "开车过去", "坐地铁", "坐公交", "步行过去", "走过去",
                    "骑车", "骑行", "单车", "自行车"]
        if keys.contains(where: { text.contains($0) }) { return true }

        // 「从 A 到 B」这种不带动词的说法也算路线
        let pair = "从\\s*[^，,。？?！!\\s]{2,20}\\s*到\\s*[^，，,。？?！!\\s]{2,20}"
        return zhuFirstMatch(pair, in: text) != nil
    }

    private func parseRoute(_ text: String) -> ParsedCommand {
        var command = ParsedCommand(kind: .route)
        command.mode = detectMode(text)

        if let groups = zhuFirstMatch("从\\s*([^，,。？?！!\\s]{2,20}?)\\s*到\\s*([^，,。？?！!\\s]{2,20})", in: text) {
            command.origin = cleanPlace(groups[1])
            command.destination = cleanPlace(groups[2])
        } else if let groups = zhuFirstMatch("([^，,。？?！!\\s]{2,20}?)\\s*到\\s*([^，,。？?！!\\s]{2,20})", in: text) {
            command.origin = cleanPlace(groups[1])
            command.destination = cleanPlace(groups[2])
        } else if let groups = zhuFirstMatch("(?:去|到|往|回)\\s*([^，,。？?！!\\s]{2,20})", in: text) {
            command.destination = cleanPlace(groups[1])
        } else if let groups = zhuFirstMatch("^\\s*(?:请问|帮我|查一下)?\\s*([^，,。？?！!\\s]{2,20}?)\\s*(?:怎么走|怎么去|怎么到|怎么过去|如何走|如何到|如何过去|多远|多久)", in: text) {
            // 「太古汇怎么走」这种地名在前的说法
            command.destination = cleanPlace(groups[1])
        }

        if let destination = command.destination {
            let stopwords = ["过去", "这边", "那边", "那里", "这里", "哪里", "哪儿", "哪", "这", "那", "一下"]
            if destination.isEmpty || stopwords.contains(destination) {
                command.destination = nil
            }
        }
        if let origin = command.origin {
            let stopwords = ["走过去", "开车过去", "打车过去", "过去", "这边", "那里", "这里"]
            if origin.isEmpty || stopwords.contains(origin) {
                command.origin = nil
            }
        }
        return command
    }

    private func detectMode(_ text: String) -> RouteMode {
        if text.contains("步行") || text.contains("走路") || text.contains("走过去") { return .walking }
        if ["骑车", "骑行", "单车", "自行车", "骑过去"].contains(where: { text.contains($0) }) { return .riding }
        if ["公交", "地铁", "坐车", "大巴", "巴士", "公车"].contains(where: { text.contains($0) }) { return .transit }
        return .automobile
    }

    private func cleanPlace(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixes = ["路线查询", "路线规划", "的路线", "路线", "查询", "查一下", "规划",
                        "走过去", "开车过去", "打车过去", "步行过去", "坐地铁", "坐公交", "坐车",
                        "打车", "开车", "骑车", "骑行", "步行",
                        "怎么走", "怎么去", "怎么到", "如何走", "如何到", "多久能到", "多久到", "要多久",
                        "导航", "多远", "多久", "怎么", "呢", "啊", "呀", "？", "?", "。", "，", ",", "的"]
        let prefixes = ["请问", "帮我查一下", "帮我查", "帮我", "查一下", "导航到", "带我去", "我要去", "从",
                        // 时间词不该混进地名：「明天早上去太古汇」里的「明天早上」
                        "明天早上", "明天上午", "明天下午", "明天晚上", "明天",
                        "今天早上", "今天上午", "今天下午", "今天晚上", "今天",
                        "后天早上", "后天", "大后天", "早上", "上午", "中午", "下午", "傍晚", "晚上", "凌晨",
                        "等会", "一会", "现在", "马上"]

        // 「明天早上从家」剥到只剩「从家」时，把单字的「从」也去掉
        if text.hasPrefix("从") && text.count >= 2 {
            text = String(text.dropFirst())
        }

        var didChange = true
        while didChange {
            didChange = false
            for suffix in suffixes where text.hasSuffix(suffix) {
                text = String(text.dropLast(suffix.count))
                didChange = true
            }
            for prefix in prefixes where text.hasPrefix(prefix) && text.count > prefix.count + 1 {
                text = String(text.dropFirst(prefix.count))
                didChange = true
            }
        }

        // 句中夹着的查询词/出行方式词一起清掉，例如「太古汇的路线查询」→「太古汇」
        for noise in ["路线查询", "路线规划", "路线", "导航", "查询", "走过去", "开车过去", "打车过去"] {
            text = text.replacingOccurrences(of: noise, with: "")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 找攻略

    private func isGuide(_ text: String) -> Bool {
        let keys = ["攻略", "探店", "小红书", "笔记", "种草", "安利", "必吃", "打卡", "好玩"]
        return keys.contains { text.contains($0) }
    }

    private func parseGuide(_ text: String) -> ParsedCommand {
        var command = ParsedCommand(kind: .guide)
        var keyword = text
        let noise = ["小红书", "探店帖", "探店", "攻略", "笔记", "帖子", "种草",
                     "帮我找", "帮我搜", "帮我", "搜一下", "搜索", "找一下", "看看", "推荐", "搜"]
        for word in noise {
            keyword = keyword.replacingOccurrences(of: word, with: " ")
        }
        keyword = keyword.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        command.keyword = keyword.isEmpty ? text : keyword
        return command
    }

    // MARK: 日程

    private func isCreateEvent(_ text: String) -> Bool {
        let keys = ["提醒我", "提醒一下", "帮我记", "记一下", "记下", "加个", "添加", "新增", "安排一下", "定个", "建个", "别忘", "设个"]
        if keys.contains(where: { text.contains($0) }) { return true }

        // 「周五下午三点在珠江新城开会」这类没有动词的自然说法
        let meetingWords = ["开会", "会议"]
        let queryWords = ["有什么", "有没有", "查", "看看", "看下", "几个", "我的日程"]
        if meetingWords.contains(where: { text.contains($0) }),
           !queryWords.contains(where: { text.contains($0) }),
           ChineseDateTimeParser.parse(text) != nil {
            return true
        }
        return false
    }

    private func isQuerySchedule(_ text: String) -> Bool {
        if ["我的日程", "看看日程", "查一下日程", "今天的日程", "明天的日程", "这周日程", "本周日程"].contains(where: { text.contains($0) }) {
            return true
        }
        let hasScheduleWord = text.contains("日程") || text.contains("安排") || text.contains("会议")
        let hasQueryWord = text.contains("有") || text.contains("查") || text.contains("看") || text.contains("什么") || text.contains("几个")
        return hasScheduleWord && hasQueryWord
    }

    private func parseQuerySchedule(_ text: String) -> ParsedCommand {
        var command = ParsedCommand(kind: .querySchedule)
        let offset = dayOffset(in: text) ?? 0
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        let base = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date())) ?? Date()
        command.queryDate = base
        return command
    }

    private func parseCreateEvent(_ text: String) -> ParsedCommand {
        var command = ParsedCommand(kind: .createEvent)
        command.eventStart = ChineseDateTimeParser.parse(text)

        // 顺手识别地点：「在珠江新城开会」
        if let groups = zhuFirstMatch("在\\s*([^，,。？?\\s的]{2,15})", in: text) {
            var location = groups[1]
            // 地点后面常直接跟动作词，切掉
            let actionSuffixes = ["开会", "会议", "见面", "吃饭", "聚餐", "上课", "上班", "下班",
                                  "办事", "谈事", "取件", "面试", "看病", "健身", "排练", "看房", "加班"]
            for suffix in actionSuffixes where location.hasSuffix(suffix) {
                location = String(location.dropLast(suffix.count))
            }
            command.eventLocation = location.isEmpty ? nil : location
        }
        command.eventTitle = extractEventTitle(text, removingLocation: command.eventLocation)
        return command
    }

    private func extractEventTitle(_ text: String, removingLocation location: String?) -> String {
        var result = text

        if let location, !location.isEmpty {
            result = result.replacingOccurrences(of: "在\(location)", with: "")
        }

        let timePatterns = [
            "大后天", "后天", "明天", "明日", "今天", "今日", "今晚", "明晚",
            "(?:下下|下|本|这)?(?:周|星期|礼拜)[一二三四五六日天]",
            "上午|早上|早晨|中午|下午|傍晚|晚上|夜里|凌晨",
            "[0-9]{1,2}\\s*[:：]\\s*[0-9]{2}",
            "(?:[0-9]{1,2}|[零一二三四五六七八九十两]{1,3})\\s*[点時时]\\s*(?:半|[0-9]{1,2}\\s*分?|[零一二三四五六七八九十]{1,2}\\s*分)?"
        ]
        for pattern in timePatterns {
            result = zhuRemove(pattern, from: result)
        }

        let commandPatterns = ["提醒我一下", "提醒我", "提醒一下", "提醒", "帮我", "麻烦你", "麻烦", "请", "安排一下", "安排", "加上", "加个", "添加", "新增", "记一下", "记下", "设个", "定个", "建个", "一条", "一个", "的日程", "日程", "待办", "事情", "提醒事项"]
        for pattern in commandPatterns {
            result = result.replacingOccurrences(of: pattern, with: "")
        }

        result = result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        result = result.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,。.、：:；;的")))
        return result.isEmpty ? "新日程" : result
    }
}

// MARK: - 中文时间解析

struct ChineseDateTimeParser {
    static func parse(_ text: String, now: Date = Date()) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = TimeZone.current

        var offset: Int?
        if text.contains("大后天") {
            offset = 3
        } else if text.contains("后天") {
            offset = 2
        } else if text.contains("明天") || text.contains("明日") {
            offset = 1
        } else if text.contains("今天") || text.contains("今日") || text.contains("今晚") {
            offset = 0
        }

        let weekdayInfo = weekday(from: text)
        let time = timeComponents(from: text)

        guard offset != nil || weekdayInfo != nil || time != nil else { return nil }

        var base = calendar.startOfDay(for: now)

        if let weekdayInfo {
            let current = calendar.component(.weekday, from: base)
            var delta = (weekdayInfo.weekday - current + 7) % 7
            if delta == 0 { delta = 7 }
            base = calendar.date(byAdding: .day, value: delta + weekdayInfo.weekShift * 7, to: base) ?? base
        } else if let offset {
            base = calendar.date(byAdding: .day, value: offset, to: base) ?? base
        }

        var hour = time?.hour ?? 9
        let minute = time?.minute ?? 0

        // 只说时间没说日期，且时间已过，顺延到明天
        if offset == nil, weekdayInfo == nil, time != nil {
            let components = calendar.dateComponents([.hour, .minute], from: now)
            let nowMinutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            if hour * 60 + minute <= nowMinutes {
                base = calendar.date(byAdding: .day, value: 1, to: base) ?? base
            }
        }

        if hour == 24 { hour = 0 }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base)
    }

    private static func weekday(from text: String) -> (weekday: Int, weekShift: Int)? {
        let map: [Character: Int] = ["一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7, "日": 1, "天": 1]
        guard let groups = zhuFirstMatch("(下下|下|本|这)?\\s*(?:周|星期|礼拜)\\s*([一二三四五六日天])", in: text),
              let character = groups[2].first,
              let value = map[character] else { return nil }
        var shift = 0
        if groups[1] == "下" { shift = 1 } else if groups[1] == "下下" { shift = 2 }
        return (value, shift)
    }

    private static func timeComponents(from text: String) -> (hour: Int, minute: Int)? {
        if let groups = zhuFirstMatch("([0-9]{1,2})\\s*[:：]\\s*([0-9]{2})", in: text),
           let hour = Int(groups[1]), let minute = Int(groups[2]) {
            return applyPeriod(hour: hour, minute: minute, text: text)
        }

        if let groups = zhuFirstMatch("([0-9]{1,2}|[零一二三四五六七八九十两]{1,3})\\s*[点時时]\\s*(半|[0-9]{1,2}\\s*分?|[零一二三四五六七八九十]{1,2}\\s*分)?", in: text),
           let hour = chineseNumber(groups[1]) {
            let raw = groups[2].trimmingCharacters(in: .whitespacesAndNewlines)
            var minute = 0
            if raw == "半" {
                minute = 30
            } else if !raw.isEmpty {
                let digits = raw.replacingOccurrences(of: "分", with: "").trimmingCharacters(in: .whitespaces)
                minute = chineseNumber(digits) ?? 0
            }
            return applyPeriod(hour: hour, minute: minute, text: text)
        }
        return nil
    }

    private static func applyPeriod(hour: Int, minute: Int, text: String) -> (hour: Int, minute: Int)? {
        var value = hour
        if ["下午", "傍晚", "晚上", "夜里", "晚", "夜"].contains(where: { text.contains($0) }) {
            if value < 12 { value += 12 }
        } else if text.contains("中午") {
            if value <= 6 { value += 12 }
        } else if text.contains("凌晨") {
            if value == 12 { value = 0 }
        }
        guard (0...23).contains(value), (0...59).contains(minute) else { return nil }
        return (value, minute)
    }

    /// 中文数字转整数，支持 十二、二十三、两 等写法
    static func chineseNumber(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        if let value = Int(text) { return value }

        let map: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
                                     "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if text == "十" { return 10 }
        if text.hasPrefix("十") {
            let rest = text.dropFirst()
            return 10 + (rest.first.flatMap { map[$0] } ?? 0)
        }
        if text.hasSuffix("十") {
            return (text.first.flatMap { map[$0] } ?? 1) * 10
        }
        let characters = Array(text)
        if characters.count == 3, characters[1] == "十" {
            let tens = map[characters[0]] ?? 0
            let ones = map[characters[2]] ?? 0
            return tens * 10 + ones
        }
        if let first = characters.first, let value = map[first] {
            return value
        }
        return nil
    }
}
