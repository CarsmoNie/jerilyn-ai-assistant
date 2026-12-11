import CoreLocation
import Foundation

// MARK: - Open-Meteo 响应模型

private struct OpenMeteoForecast: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double
        let relative_humidity_2m: Double?
        let apparent_temperature: Double?
        let weather_code: Int
        let wind_speed_10m: Double?
    }

    struct Daily: Decodable {
        let time: [String]
        let weather_code: [Int]
        let temperature_2m_max: [Double]
        let temperature_2m_min: [Double]
        let precipitation_probability_max: [Double]?
    }

    let current: Current
    let daily: Daily
}

private struct OpenMeteoGeocode: Decodable {
    struct Item: Decodable {
        let latitude: Double
        let longitude: Double
    }

    let results: [Item]?
}

// MARK: - 天气工具

/// 走 Open-Meteo 公开接口，不需要申请任何 Key
struct WeatherTool {
    static func snapshot(city: String?, dayOffset: Int) async throws -> WeatherSnapshot {
        var displayName = "当前位置"
        let latitude: Double
        let longitude: Double

        let trimmed = city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            let location = try await LocationProvider.shared.current()
            latitude = location.coordinate.latitude
            longitude = location.coordinate.longitude
            if let name = await reverseName(location) {
                displayName = name
            }
        } else {
            displayName = trimmed
            let coordinate = try await geocode(trimmed)
            latitude = coordinate.latitude
            longitude = coordinate.longitude
        }

        return try await forecast(city: displayName, latitude: latitude, longitude: longitude, dayOffset: dayOffset)
    }

    // MARK: 城市 -> 经纬度

    private static func geocode(_ city: String) async throws -> (latitude: Double, longitude: Double) {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "name", value: city),
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "language", value: "zh"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else {
            throw AssistantError.weather("城市名解析失败，换个城市名试试。")
        }

        let data = try await fetch(url)
        let decoded: OpenMeteoGeocode
        do {
            decoded = try JSONDecoder().decode(OpenMeteoGeocode.self, from: data)
        } catch {
            throw AssistantError.weather("城市查询解析失败，稍后再试。")
        }

        guard let first = decoded.results?.first else {
            throw AssistantError.weather("没找到「\(city)」，换个城市名，或者直接说「这里」。")
        }
        return (first.latitude, first.longitude)
    }

    // MARK: 预报

    private static func forecast(city: String, latitude: Double, longitude: Double, dayOffset: Int) async throws -> WeatherSnapshot {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "timezone", value: "Asia/Shanghai"),
            URLQueryItem(name: "forecast_days", value: "3")
        ]
        guard let url = components?.url else {
            throw AssistantError.weather("天气请求构造失败。")
        }

        let data = try await fetch(url)
        let decoded: OpenMeteoForecast
        do {
            decoded = try JSONDecoder().decode(OpenMeteoForecast.self, from: data)
        } catch {
            throw AssistantError.weather("天气数据解析失败，稍后再试。")
        }

        let days = buildDays(from: decoded.daily)
        let focus = min(max(dayOffset, 0), max(decoded.daily.time.count - 1, 0))

        return WeatherSnapshot(
            city: city,
            focusIndex: focus,
            temperature: decoded.current.temperature_2m,
            feelsLike: decoded.current.apparent_temperature ?? decoded.current.temperature_2m,
            humidity: Int((decoded.current.relative_humidity_2m ?? 0).rounded()),
            windSpeed: decoded.current.wind_speed_10m ?? 0,
            code: decoded.current.weather_code,
            days: days
        )
    }

    private static func buildDays(from daily: OpenMeteoForecast.Daily) -> [WeatherDay] {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"

        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "zh_CN")
        dayFormatter.dateFormat = "M月d日"

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = Locale(identifier: "zh_CN")
        weekdayFormatter.dateFormat = "EEE"

        var result: [WeatherDay] = []
        for index in daily.time.indices where index < daily.temperature_2m_max.count {
            let raw = daily.time[index]
            let date = parser.date(from: raw)
            let rain = daily.precipitation_probability_max?[safe: index] ?? 0
            result.append(
                WeatherDay(
                    date: date.map { dayFormatter.string(from: $0) } ?? raw,
                    weekday: index == 0 ? "今天" : (index == 1 ? "明天" : (date.map { weekdayFormatter.string(from: $0) } ?? "")),
                    code: daily.weather_code[safe: index] ?? 0,
                    max: daily.temperature_2m_max[index],
                    min: daily.temperature_2m_min[safe: index] ?? daily.temperature_2m_max[index],
                    rainProbability: Int(rain.rounded())
                )
            )
        }
        return result
    }

    // MARK: 反查地名

    private static func reverseName(_ location: CLLocation) async -> String? {
        let geocoder = CLGeocoder()
        guard let placemarks = try? await geocoder.reverseGeocodeLocation(location) else { return nil }
        guard let placemark = placemarks.first else { return nil }
        return placemark.locality ?? placemark.subAdministrativeArea ?? placemark.administrativeArea
    }

    // MARK: 网络

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("XiaoZhu/1.0 (personal use)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw AssistantError.weather("天气服务返回异常状态 \(http.statusCode)，稍后再试。")
            }
            return data
        } catch let error as AssistantError {
            throw error
        } catch {
            throw AssistantError.weather("网络请求失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - 越界安全取值

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
