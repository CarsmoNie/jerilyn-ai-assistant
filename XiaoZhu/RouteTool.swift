import CoreLocation
import Foundation

/// 路线：走高德地图 Web 服务 API（restapi.amap.com）
/// 需要一个「Web服务」类型的 Key，放在 Secrets.xcconfig 的 AMAP_KEY 里。
struct RouteTool {

    /// 高德坐标一律是 GCJ-02
    struct Place {
        var name: String
        var coordinate: CLLocationCoordinate2D
        var adcode: String?
    }

    // MARK: - 对外入口

    static func plan(origin: String?, destination: String, mode: RouteMode) async throws -> RouteSummary {
        let start = try await resolve(origin)
        let end = try await resolve(destination)
        return try await option(start: start, end: end, mode: mode)
    }

    /// 一次算多种方式，能算出来的都留着，供卡片并排比较
    static func compare(origin: String?, destination: String, prefer: RouteMode) async throws -> RouteComparison {
        let start = try await resolve(origin)
        let end = try await resolve(destination)

        let modes: [RouteMode] = [.automobile, .transit, .walking, .riding]
        var found: [RouteMode: RouteSummary] = [:]

        await withTaskGroup(of: (RouteMode, RouteSummary?).self) { group in
            for mode in modes {
                group.addTask {
                    let summary = try? await option(start: start, end: end, mode: mode)
                    return (mode, summary)
                }
            }
            for await pair in group {
                if let summary = pair.1 { found[pair.0] = summary }
            }
        }

        let ordered = modes.compactMap { found[$0] }
        guard !ordered.isEmpty else {
            throw AssistantError.route("这段路的几种方式都没算出来，换个更具体的地点名再试，比如「正佳广场」。")
        }
        return RouteComparison(
            originName: start.name,
            destinationName: end.name,
            options: ordered,
            requestedMode: prefer
        )
    }

    private static func option(start: Place, end: Place, mode: RouteMode) async throws -> RouteSummary {
        switch mode {
        case .walking:
            return try await singlePath(start: start, end: end, mode: .walking, path: "walking")
        case .riding:
            return try await singlePath(start: start, end: end, mode: .riding, path: "bicycling")
        case .automobile:
            return try await singlePath(start: start, end: end, mode: .automobile, path: "driving")
        case .transit:
            return try await transit(start: start, end: end)
        }
    }

    // MARK: - 驾车 / 步行 / 骑行

    private static func singlePath(start: Place, end: Place, mode: RouteMode, path: String) async throws -> RouteSummary {
        let json = try await get(
            "https://restapi.amap.com/v5/direction/\(path)",
            [
                URLQueryItem(name: "key", value: try apiKey()),
                URLQueryItem(name: "origin", value: lngLat(start.coordinate)),
                URLQueryItem(name: "destination", value: lngLat(end.coordinate)),
                URLQueryItem(name: "show_fields", value: "cost")
            ]
        )

        guard
            let route = json["route"] as? [String: Any],
            let paths = route["paths"] as? [[String: Any]],
            let first = paths.first
        else {
            throw AssistantError.route("这段路没算出来，换成更具体的地点名再试一次。")
        }

        let distance = number(first["distance"])
        let cost = first["cost"] as? [String: Any]
        let rawDuration = number(cost?["duration"])
        let durationWasAdjusted = isDurationImplausible(distanceMeters: distance, seconds: rawDuration, mode: mode)
        let duration = durationWasAdjusted
            ? estimatedDuration(distanceMeters: distance, mode: mode)
            : rawDuration
        let tolls = number(cost?["tolls"])

        let steps = (first["steps"] as? [[String: Any]] ?? [])
            .compactMap { $0["instruction"] as? String }
            .map(stripTags)
            .filter { !$0.isEmpty }
            .prefix(4)

        return RouteSummary(
            originName: start.name,
            destinationName: end.name,
            distanceMeters: distance,
            travelSeconds: duration,
            requestedMode: mode,
            steps: Array(steps),
            mapsURL: mapsURL(from: start, to: end, mode: mode),
            extraCostText: tolls > 0 && mode == .automobile ? "过路费约 \(Int(tolls.rounded())) 元" : nil,
            sourceNote: "数据来自高德地图" + (mode == .automobile ? "，含实时路况" : "") + (durationWasAdjusted ? "；耗时异常，已按距离估算" : "")
        )
    }

    // MARK: - 公交 / 地铁

    private static func transit(start: Place, end: Place) async throws -> RouteSummary {
        var originCity = start.adcode
        if originCity == nil {
            originCity = try? await reverseAdcode(start.coordinate)
        }
        let city1 = originCity ?? ""
        let city2 = end.adcode ?? city1

        guard !city1.isEmpty else {
            throw AssistantError.route("算公交需要知道你所在的城市，定位没拿到城市编码，换成具体地名再试。")
        }

        let json = try await get(
            "https://restapi.amap.com/v5/direction/transit/integrated",
            [
                URLQueryItem(name: "key", value: try apiKey()),
                URLQueryItem(name: "origin", value: lngLat(start.coordinate)),
                URLQueryItem(name: "destination", value: lngLat(end.coordinate)),
                URLQueryItem(name: "city1", value: city1),
                URLQueryItem(name: "city2", value: city2),
                URLQueryItem(name: "show_fields", value: "cost")
            ]
        )

        guard
            let route = json["route"] as? [String: Any],
            let transits = route["transits"] as? [[String: Any]],
            let first = transits.first
        else {
            throw AssistantError.route("这一段没查到公交方案，试试「开车」或「走过去」。")
        }

        let distance = number(first["distance"])
        let cost = first["cost"] as? [String: Any]
        var duration = number(cost?["duration"])
        if duration <= 0 {
            duration = Double(number(first["duration"]))
        }

        let lines = transitLines(from: first)
        let fee = number(cost?["transit_fee"])

        return RouteSummary(
            originName: start.name,
            destinationName: end.name,
            distanceMeters: distance,
            travelSeconds: duration,
            requestedMode: .transit,
            steps: lines,
            mapsURL: mapsURL(from: start, to: end, mode: .transit),
            extraCostText: fee > 0 ? "票价约 \(Int(fee.rounded())) 元" : nil,
            sourceNote: "高德公交方案，含换乘与步行段"
        )
    }

    private static func transitLines(from transit: [String: Any]) -> [String] {
        var lines: [String] = []
        for segment in transit["segments"] as? [[String: Any]] ?? [] {
            if
                let bus = segment["bus"] as? [String: Any],
                let buslines = bus["buslines"] as? [[String: Any]],
                let line = buslines.first
            {
                let rawName = line["name"] as? String ?? "公交"
                let name = String(rawName.split(separator: "(").first ?? Substring(rawName))
                let dep = (line["departure_stop"] as? [String: Any])?["name"] as? String ?? ""
                let arr = (line["arrival_stop"] as? [String: Any])?["name"] as? String ?? ""
                let via = number(line["via_num"])
                let stationText = via > 0 ? "（\(Int(via)) 站）" : ""
                lines.append("\(name)：\(dep) → \(arr)\(stationText)")
            } else if let walking = segment["walking"] as? [String: Any] {
                let meters = number(walking["distance"])
                if meters >= 50 {
                    lines.append("步行 \(Int(meters.rounded())) 米")
                }
            }
        }
        return lines
    }

    // MARK: - 地点解析

    private static func resolve(_ query: String?) async throws -> Place {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let currentKeywords = ["", "我", "我的位置", "当前位置", "这里", "我这边"]

        if currentKeywords.contains(trimmed) {
            let location = try await LocationProvider.shared.current()
            // 手机给的是 WGS-84，高德要 GCJ-02，不转换会整体偏移几百米
            let gcj = CoordinateConverter.wgs84ToGcj02(location.coordinate)
            return Place(name: "当前位置", coordinate: gcj, adcode: nil)
        }

        let json = try await get(
            "https://restapi.amap.com/v5/place/text",
            [
                URLQueryItem(name: "key", value: try apiKey()),
                URLQueryItem(name: "keywords", value: trimmed),
                URLQueryItem(name: "page_size", value: "1"),
                URLQueryItem(name: "show_fields", value: "business")
            ]
        )

        guard
            let pois = json["pois"] as? [[String: Any]],
            let first = pois.first,
            let location = first["location"] as? String,
            let coordinate = parseLngLat(location)
        else {
            throw AssistantError.route("没找到「\(trimmed)」。换成更完整的名字试试，比如「正佳广场」而不是「正佳」。")
        }

        let name = first["name"] as? String ?? trimmed
        let adcode = first["adcode"] as? String
        return Place(name: name, coordinate: coordinate, adcode: adcode)
    }

    /// 反查 adcode，公交算路要城市编码
    private static func reverseAdcode(_ coordinate: CLLocationCoordinate2D) async throws -> String {
        let json = try await get(
            "https://restapi.amap.com/v3/geocode/regeo",
            [
                URLQueryItem(name: "key", value: try apiKey()),
                URLQueryItem(name: "location", value: lngLat(coordinate))
            ]
        )
        guard
            let regeocode = json["regeocode"] as? [String: Any],
            let component = regeocode["addressComponent"] as? [String: Any],
            let adcode = component["adcode"] as? String,
            !adcode.isEmpty
        else {
            return ""
        }
        return adcode
    }

    // MARK: - 跳转高德

    private static func mapsURL(from: Place, to: Place, mode: RouteMode) -> URL? {
        let flag: String
        switch mode {
        case .automobile: flag = "car"
        case .walking: flag = "walk"
        case .riding: flag = "ride"
        case .transit: flag = "bus"
        }
        var components = URLComponents(string: "https://uri.amap.com/navigation")
        components?.queryItems = [
            URLQueryItem(name: "from", value: "\(lngLat(from.coordinate)),\(from.name)"),
            URLQueryItem(name: "to", value: "\(lngLat(to.coordinate)),\(to.name)"),
            URLQueryItem(name: "mode", value: flag),
            URLQueryItem(name: "coordinate", value: "gaode"),
            URLQueryItem(name: "callnative", value: "1")
        ]
        return components?.url
    }

    // MARK: - 网络

    private static func apiKey() throws -> String {
        let key = CredentialsStore.effectiveAmapKey()
        if key.isEmpty {
            throw AssistantError.route("还没配置高德 Key：右上角齿轮里填一个，或者在 XiaoZhu/Secrets.xcconfig 里写 AMAP_KEY。")
        }
        return key
    }

    private static func get(_ base: String, _ items: [URLQueryItem]) async throws -> [String: Any] {
        var components = URLComponents(string: base)
        components?.queryItems = items
        guard let url = components?.url else {
            throw AssistantError.route("请求地址拼装失败。")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AssistantError.route("高德返回的数据解析失败。")
            }
            let status = json["status"] as? String ?? "0"
            if status != "1" {
                let info = json["info"] as? String ?? "UNKNOWN"
                throw AssistantError.route(hint(for: info))
            }
            return json
        } catch let error as AssistantError {
            throw error
        } catch {
            throw AssistantError.route("连不上高德：\(error.localizedDescription)")
        }
    }

    private static func hint(for info: String) -> String {
        switch info.uppercased() {
        case "INVALID_USER_KEY", "INVALID_USER_SCODE":
            return "高德 Key 无效，检查 Secrets.xcconfig 里的 AMAP_KEY。"
        case "INSUFFICIENT_PRIVILEGES":
            return "这个 Key 没有该接口权限，确认创建时选的是「Web服务」类型。"
        case "DAILY_QUERY_OVER_LIMIT", "OVER_QUOTA":
            return "高德今天的调用配额用完了，明天再试。"
        case "USER_KEY_RECYCLED", "SERVICE_NOT_AVAILABLE":
            return "高德服务暂时不可用，过一会儿再试。"
        default:
            return "高德接口报错：\(info)"
        }
    }

    // MARK: - 小工具

    private static func lngLat(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.6f,%.6f", coordinate.longitude, coordinate.latitude)
    }

    private static func parseLngLat(_ text: String) -> CLLocationCoordinate2D? {
        let parts = text.split(separator: ",")
        guard parts.count == 2,
              let lng = Double(parts[0]),
              let lat = Double(parts[1]) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private static func number(_ value: Any?) -> Double {
        if let text = value as? String, let parsed = Double(text) { return parsed }
        if let parsed = value as? Double { return parsed }
        if let parsed = value as? Int { return Double(parsed) }
        return 0
    }

    /// 防止第三方接口偶发返回 0/60 秒等明显不合理的耗时，直接展示成「1 分钟」。
    private static func isDurationImplausible(distanceMeters: Double, seconds: Double, mode: RouteMode) -> Bool {
        guard distanceMeters > 1000 else { return seconds <= 0 }
        let minimumSpeedMetersPerSecond: Double
        switch mode {
        case .walking: minimumSpeedMetersPerSecond = 3.0
        case .riding: minimumSpeedMetersPerSecond = 8.0
        case .automobile: minimumSpeedMetersPerSecond = 35.0
        case .transit: minimumSpeedMetersPerSecond = 25.0
        }
        return seconds <= 0 || seconds < distanceMeters / minimumSpeedMetersPerSecond * 0.5
    }

    private static func estimatedDuration(distanceMeters: Double, mode: RouteMode) -> Double {
        let metersPerSecond: Double
        switch mode {
        case .walking: metersPerSecond = 1.25
        case .riding: metersPerSecond = 5.0
        case .automobile: metersPerSecond = 8.0
        case .transit: metersPerSecond = 4.0
        }
        return max(distanceMeters / metersPerSecond, 60)
    }

    private static func stripTags(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 坐标系转换

/// 高德用 GCJ-02，CLLocation 给的是 WGS-84
enum CoordinateConverter {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    static func wgs84ToGcj02(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        let lat = coordinate.latitude
        let lon = coordinate.longitude
        guard !outOfChina(lat: lat, lon: lon) else { return coordinate }

        var deltaLat = transformLat(x: lon - 105.0, y: lat - 35.0)
        var deltaLon = transformLng(x: lon - 105.0, y: lat - 35.0)

        let radLat = lat / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)

        deltaLat = (deltaLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * Double.pi)
        deltaLon = (deltaLon * 180.0) / (a / sqrtMagic * cos(radLat) * Double.pi)

        return CLLocationCoordinate2D(latitude: lat + deltaLat, longitude: lon + deltaLon)
    }

    private static func outOfChina(lat: Double, lon: Double) -> Bool {
        lon < 72.004 || lon > 137.8347 || lat < 0.8293 || lat > 55.8271
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * Double.pi) + 40.0 * sin(y / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * Double.pi) + 320 * sin(y * Double.pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLng(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * Double.pi) + 40.0 * sin(x / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * Double.pi) + 300.0 * sin(x / 30.0 * Double.pi)) * 2.0 / 3.0
        return ret
    }
}
