import CoreLocation
import Foundation

/// 一次性取当前位置，供天气与路线使用。
/// 三条经验：
/// 1. 授权弹窗还没点的时候就开始倒计时，用户手慢一点必然超时，所以等待授权和等待定位要分开计时；
/// 2. requestLocation() 是单次请求，室内容易静默失败，改用 startUpdatingLocation 直到拿到第一个点；
/// 3. 系统缓存的位置三分钟内可直接用，省掉一次等待。
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    static let shared = LocationProvider()

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var waitingForPermission = false

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.pausesLocationUpdatesAutomatically = false
    }

    /// App 启动时先要权限，等用户真问路线时就不会卡在弹窗上
    func warmUp() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    func current() async throws -> CLLocation {
        let status = manager.authorizationStatus
        if status == .denied || status == .restricted {
            throw AssistantError.location("定位权限没开。到「设置 > 小助 > 位置」里选「使用 App 期间」，或者直接说清起点，比如「从体育西路到太古汇」。")
        }

        // 最近三分钟的缓存位置直接用
        if let cached = manager.location, abs(cached.timestamp.timeIntervalSinceNow) < 180 {
            return cached
        }

        // 上一次请求还没结束，先让位
        continuation?.resume(throwing: AssistantError.location("定位请求被新的请求取代了，请再说一次。"))
        continuation = nil
        timeoutTask?.cancel()

        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont

            if status == .notDetermined {
                // 等用户点弹窗，这段不算定位时间
                waitingForPermission = true
                manager.requestWhenInUseAuthorization()
                scheduleTimeout(
                    seconds: 90,
                    message: "定位权限的弹窗还挂着。允许之后再说一次，或者到「设置 > 小助 > 位置」里打开。"
                )
            } else {
                startLocating()
            }
        }
    }

    // MARK: 内部

    private func startLocating() {
        waitingForPermission = false
        manager.startUpdatingLocation()
        scheduleTimeout(
            seconds: 20,
            message: "20 秒内没拿到定位，室内或地下信号差时会这样。可以直接说清起点，比如「从体育西路到太古汇」。"
        )
    }

    private func scheduleTimeout(seconds: UInt64, message: String) {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled, let self, let pending = self.continuation else { return }
            self.continuation = nil
            self.manager.stopUpdatingLocation()
            pending.resume(throwing: AssistantError.location(message))
        }
    }

    private func finish(with result: Result<CLLocation, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        manager.stopUpdatingLocation()
        guard let pending = continuation else { return }
        continuation = nil
        switch result {
        case .success(let location): pending.resume(returning: location)
        case .failure(let error): pending.resume(throwing: error)
        }
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard continuation != nil else { return }

        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            startLocating()
        case .denied, .restricted:
            finish(with: .failure(AssistantError.location("定位权限被拒绝。到「设置 > 小助 > 位置」里打开，或者直接说清起点。")))
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        // 精度太差的点先不要，等更好的
        if location.horizontalAccuracy > 500 && !waitingForPermission { return }
        finish(with: .success(location))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 授权弹窗期间的失败交给超时和授权回调处理
        if waitingForPermission { return }
        finish(with: .failure(AssistantError.location("暂时拿不到当前位置，换个说法告诉我起点吧，比如「从体育西路到太古汇」。")))
    }
}
