import MapKit
import CoreLocation
import Foundation

/// 路线：走 MapKit，不需要任何 Key，坐标在中国大陆由苹果地图自动处理
struct RouteTool {
    static func plan(origin: String?, destination: String, mode: RouteMode) async throws -> RouteSummary {
        let start = try await resolve(origin)
        let end = try await resolve(destination)

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: start.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: end.coordinate))
        // 苹果不提供中国大陆的公交路线计算，公交模式用驾车时间做参考，另给一个跳转按钮
        request.transportType = mode == .walking ? .walking : .automobile
        request.requestsAlternateRoutes = false

        let directions = MKDirections(request: request)
        let response: MKDirections.Response
        do {
            response = try await directions.calculate()
        } catch {
            throw AssistantError.route("这段路算不出路线来，可能是跨海、跨城太远，或者地点定位不准。")
        }

        guard let route = response.routes.first else {
            throw AssistantError.route("没有找到可通行的路线。")
        }

        let steps = route.steps
            .map { $0.instructions.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(4)

        return RouteSummary(
            originName: start.name,
            destinationName: end.name,
            distanceMeters: route.distance,
            travelSeconds: route.expectedTravelTime,
            requestedMode: mode,
            steps: Array(steps),
            mapsURL: mapsURL(from: start.coordinate, to: end.coordinate, mode: mode)
        )
    }

    // MARK: 地点解析

    private static func resolve(_ query: String?) async throws -> (coordinate: CLLocationCoordinate2D, name: String) {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let currentKeywords = ["", "我", "我的位置", "当前位置", "这里", "我这边"]

        if currentKeywords.contains(trimmed) {
            let location = try await LocationProvider.shared.current()
            return (location.coordinate, "当前位置")
        }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        let search = MKLocalSearch(request: request)

        do {
            let response = try await search.start()
            guard let item = response.mapItems.first else {
                throw AssistantError.route("没找到「\(trimmed)」。换成更完整的名字试试，比如「正佳广场」而不是「正佳」。")
            }
            return (item.placemark.coordinate, item.name ?? trimmed)
        } catch let error as AssistantError {
            throw error
        } catch {
            throw AssistantError.route("搜索「\(trimmed)」失败：\(error.localizedDescription)")
        }
    }

    // MARK: 跳转苹果地图

    private static func mapsURL(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, mode: RouteMode) -> URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        let flag: String
        switch mode {
        case .walking: flag = "w"
        case .transit: flag = "r"
        case .automobile: flag = "d"
        }
        components?.queryItems = [
            URLQueryItem(name: "saddr", value: "\(from.latitude),\(from.longitude)"),
            URLQueryItem(name: "daddr", value: "\(to.latitude),\(to.longitude)"),
            URLQueryItem(name: "dirflg", value: flag)
        ]
        return components?.url
    }
}
