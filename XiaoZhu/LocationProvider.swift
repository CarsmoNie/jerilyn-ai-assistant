import CoreLocation
import Foundation

/// 一次性取当前位置，供天气与路线使用
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    static let shared = LocationProvider()

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func current() async throws -> CLLocation {
        let status = manager.authorizationStatus
        if status == .denied || status == .restricted {
            throw AssistantError.location("定位权限没开。到「设置 > 小助 > 位置」里选「使用 App 期间」，或者直接告诉我城市名。")
        }
        // 上一次请求还没结束，先让位
        continuation?.resume(throwing: AssistantError.location("定位请求被新的请求取代了，请再说一次。"))
        continuation = nil

        if status == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }

        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        continuation?.resume(returning: location)
        continuation = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        continuation?.resume(throwing: AssistantError.location("暂时拿不到当前位置，换个说法告诉我城市或起点吧。"))
        continuation = nil
    }
}
