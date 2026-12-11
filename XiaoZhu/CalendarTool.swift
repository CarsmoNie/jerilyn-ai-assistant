import EventKit
import Foundation

/// 日程：直接读写系统日历，不需要任何 Key
enum CalendarTool {
    static let store = EKEventStore()

    static func requestAccess() async -> Bool {
        do {
            return try await store.requestFullAccessToEvents()
        } catch {
            return false
        }
    }

    static func create(title: String, start: Date, duration: TimeInterval = 3600, location: String? = nil) async throws -> CalendarEventDraft {
        guard await requestAccess() else {
            throw AssistantError.calendar("日历权限没开。到「设置 > 小助 > 日历」里打开「完整访问」。")
        }
        guard let calendar = store.defaultCalendarForNewEvents else {
            throw AssistantError.calendar("没有可写入的日历，先在系统日历里建一个。")
        }

        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = title
        event.startDate = start
        event.endDate = start.addingTimeInterval(duration)
        if let location, !location.isEmpty {
            event.location = location
        }
        event.addAlarm(EKAlarm(relativeOffset: -600))

        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw AssistantError.calendar("写入日历失败：\(error.localizedDescription)")
        }

        return CalendarEventDraft(title: title, start: start, end: event.endDate, location: location)
    }

    static func events(on date: Date) async throws -> [CalendarItem] {
        guard await requestAccess() else {
            throw AssistantError.calendar("日历权限没开。到「设置 > 小助 > 日历」里打开「完整访问」。")
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = .current

        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }

        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
        return store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .map {
                CalendarItem(
                    id: $0.eventIdentifier ?? UUID().uuidString,
                    title: $0.title ?? "未命名日程",
                    start: $0.startDate,
                    end: $0.endDate,
                    location: $0.location,
                    isAllDay: $0.isAllDay
                )
            }
    }
}
