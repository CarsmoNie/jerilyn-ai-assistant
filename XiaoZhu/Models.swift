import Foundation

// MARK: - 会话消息

struct ChatMessage: Identifiable {
    enum Role {
        case user
        case assistant
    }

    let id = UUID()
    let role: Role
    var text: String
    var card: AssistantCard?
    var pending: Bool = false
    /// 出错时用红色提示，而不是普通气泡
    var isError: Bool = false
}

// MARK: - 结果卡片

enum AssistantCard {
    case weather(WeatherSnapshot)
    case route(RouteSummary)
    case routes(RouteComparison)
    case eventSaved(CalendarEventDraft)
    case eventList(title: String, items: [CalendarItem])
    case notes(GuideResult)
    case taobaoSearch(keyword: String, url: URL)
}

// MARK: - 天气

struct WeatherSnapshot {
    var city: String
    /// 用户问的是第几天：0 今天，1 明天…
    var focusIndex: Int
    var temperature: Double
    var feelsLike: Double
    var humidity: Int
    var windSpeed: Double
    var code: Int
    var days: [WeatherDay]

    var conditionText: String { WeatherCode.describe(code).text }
    var symbol: String { WeatherCode.describe(code).symbol }

    /// 一句话结论，直接当气泡文字用
    var headline: String {
        let dayText = focusIndex == 0 ? "今天" : (focusIndex == 1 ? "明天" : "\(focusIndex) 天后")
        if focusIndex == 0 {
            return "\(city)现在\(conditionText)，\(Int(temperature.rounded()))°，体感 \(Int(feelsLike.rounded()))°。"
        }
        guard focusIndex < days.count else {
            return "\(city)现在\(conditionText)，\(Int(temperature.rounded()))°。"
        }
        let d = days[focusIndex]
        return "\(city)\(dayText)\(d.conditionText)，\(Int(d.min.rounded()))° ~ \(Int(d.max.rounded()))°。"
    }

    /// 是否需要带伞
    var umbrellaTip: String? {
        guard focusIndex < days.count else { return nil }
        let prob = days[focusIndex].rainProbability
        if prob >= 50 { return "降水概率 \(prob)%，记得带伞。" }
        if prob >= 30 { return "降水概率 \(prob)%，包里放把折叠伞更稳。" }
        return nil
    }
}

struct WeatherDay: Identifiable {
    var id: String { date }
    var date: String
    var weekday: String
    var code: Int
    var max: Double
    var min: Double
    var rainProbability: Int

    var conditionText: String { WeatherCode.describe(code).text }
    var symbol: String { WeatherCode.describe(code).symbol }
}

enum WeatherCode {
    /// WMO 天气代码 -> (中文描述, SF Symbol)
    static func describe(_ code: Int) -> (text: String, symbol: String) {
        switch code {
        case 0: return ("晴", "sun.max.fill")
        case 1: return ("晴间多云", "cloud.sun.fill")
        case 2: return ("多云", "cloud.sun.fill")
        case 3: return ("阴", "cloud.fill")
        case 45, 48: return ("有雾", "cloud.fog.fill")
        case 51, 53, 55: return ("毛毛雨", "cloud.drizzle.fill")
        case 56, 57, 66, 67: return ("冻雨", "cloud.sleet.fill")
        case 61: return ("小雨", "cloud.rain.fill")
        case 63: return ("中雨", "cloud.rain.fill")
        case 65: return ("大雨", "cloud.heavyrain.fill")
        case 71: return ("小雪", "cloud.snow.fill")
        case 73: return ("中雪", "cloud.snow.fill")
        case 75, 77: return ("大雪", "cloud.snow.fill")
        case 80: return ("阵雨", "cloud.sun.rain.fill")
        case 81: return ("强阵雨", "cloud.heavyrain.fill")
        case 82: return ("暴雨", "cloud.heavyrain.fill")
        case 85, 86: return ("阵雪", "cloud.snow.fill")
        case 95: return ("雷阵雨", "cloud.bolt.rain.fill")
        case 96, 99: return ("雷暴伴冰雹", "cloud.bolt.rain.fill")
        default: return ("未知", "questionmark.circle")
        }
    }
}

// MARK: - 路线

enum RouteMode: String {
    case automobile = "驾车"
    case walking = "步行"
    case riding = "骑行"
    case transit = "公交/地铁"
}

struct RouteSummary: Identifiable {
    var id: String { requestedMode.rawValue }
    var originName: String
    var destinationName: String
    var distanceMeters: Double
    var travelSeconds: Double
    var requestedMode: RouteMode
    var steps: [String]
    var mapsURL: URL?
    /// 自驾才有，高德返回的过路费预估
    var extraCostText: String?
    /// 数据来源说明
    var sourceNote: String?

    var distanceText: String {
        distanceMeters >= 1000
            ? String(format: "%.1f 公里", distanceMeters / 1000)
            : "\(Int(distanceMeters.rounded())) 米"
    }

    var durationText: String {
        let minutes = Int((travelSeconds / 60).rounded())
        if minutes < 60 { return "\(max(minutes, 1)) 分钟" }
        return "\(minutes / 60) 小时 \(minutes % 60) 分钟"
    }
}

// MARK: - 多方案路线

/// 一次把驾车、公交、步行（能算出来的都算上）摆在一起比较
struct RouteComparison {
    var originName: String
    var destinationName: String
    /// 顺序固定：驾车、公交、步行、骑行
    var options: [RouteSummary]
    /// 用户这句话里问的方式，用来在卡片上打标
    var requestedMode: RouteMode

    var fastest: RouteSummary? {
        options.min { $0.travelSeconds < $1.travelSeconds }
    }

    /// 气泡里的一句话结论
    var headline: String {
        let parts = options.map { "\($0.requestedMode.rawValue) \($0.durationText)" }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 日历

struct CalendarEventDraft {
    var title: String
    var start: Date
    var end: Date
    var location: String?
}

struct CalendarItem: Identifiable {
    let id: String
    var title: String
    var start: Date
    var end: Date
    var location: String?
    var isAllDay: Bool
}

// MARK: - 错误

enum AssistantError: LocalizedError {
    case weather(String)
    case route(String)
    case calendar(String)
    case location(String)
    case guide(String)

    var errorDescription: String? {
        switch self {
        case .weather(let m), .route(let m), .calendar(let m), .location(let m), .guide(let m):
            return m
        }
    }
}
