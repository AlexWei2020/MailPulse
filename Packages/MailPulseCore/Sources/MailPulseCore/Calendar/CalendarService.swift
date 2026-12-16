import AppKit
import EventKit
import Foundation

public enum CalendarAuthStatus: String, Sendable {
    case authorized
    case denied
    case restricted
    case notDetermined
}

public struct CalendarInfo: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let sourceTitle: String
    public let colorHex: String

    public init(id: String, title: String, sourceTitle: String, colorHex: String) {
        self.id = id
        self.title = title
        self.sourceTitle = sourceTitle
        self.colorHex = colorHex
    }
}

public enum CalendarServiceError: LocalizedError, Sendable {
    case permissionDenied
    case noWritableCalendar
    case saveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未获得日历访问权限，请在系统设置 > 隐私与安全性 > 日历中允许 MailPulse 访问。"
        case .noWritableCalendar:
            return "未找到可写入的 macOS 日历账户。"
        case .saveFailed(let reason):
            return "写入日历失败：\(reason)"
        }
    }
}

public final class CalendarService: @unchecked Sendable {
    public static let shared = CalendarService()

    private let eventStore = EKEventStore()

    private init() {}

    public func authorizationStatus() -> CalendarAuthStatus {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .writeOnly, .authorized:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    public func requestAccess() async -> Bool {
        let current = authorizationStatus()
        if current == .authorized {
            return true
        }
        if current == .denied || current == .restricted {
            return false
        }
        do {
            return try await eventStore.requestFullAccessToEvents()
        } catch {
            return false
        }
    }

    public func writableCalendars() -> [CalendarInfo] {
        guard authorizationStatus() == .authorized else {
            return []
        }
        return eventStore.calendars(for: .event)
            .filter(\.allowsContentModifications)
            .map { cal in
                CalendarInfo(
                    id: cal.calendarIdentifier,
                    title: cal.title,
                    sourceTitle: cal.source?.title ?? "本地",
                    colorHex: Self.hexString(from: cal.cgColor)
                )
            }
            .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    public func addEvent(
        from item: ScheduleItem,
        calendarID: String?,
        reminderMinutes: Int
    ) throws -> AddedCalendarRecord {
        guard authorizationStatus() == .authorized else {
            throw CalendarServiceError.permissionDenied
        }

        let writable = eventStore.calendars(for: .event).filter(\.allowsContentModifications)
        let targetCalendar: EKCalendar?
        if let calendarID, !calendarID.isEmpty {
            targetCalendar = writable.first(where: { $0.calendarIdentifier == calendarID })
                ?? eventStore.defaultCalendarForNewEvents
                ?? writable.first
        } else {
            targetCalendar = (eventStore.defaultCalendarForNewEvents?.allowsContentModifications == true
                ? eventStore.defaultCalendarForNewEvents
                : nil) ?? writable.first
        }

        guard let calendar = targetCalendar else {
            throw CalendarServiceError.noWritableCalendar
        }

        let event = EKEvent(eventStore: eventStore)
        event.title = item.title
        event.isAllDay = item.isAllDay
        event.startDate = item.startDate
        if item.isAllDay {
            event.endDate = max(item.endDate, item.startDate.addingTimeInterval(86400))
        } else {
            event.endDate = max(item.endDate, item.startDate.addingTimeInterval(1800))
        }
        event.location = item.location
        event.notes = "来源邮件：\(item.sourceEmailSubject)\n发件人：\(item.sourceSender)\n\n\(item.notes)"
        event.calendar = calendar

        if reminderMinutes > 0 && !item.isAllDay {
            event.addAlarm(EKAlarm(relativeOffset: -TimeInterval(reminderMinutes * 60)))
        }

        do {
            try eventStore.save(event, span: .thisEvent, commit: true)
            return AddedCalendarRecord(
                eventIdentifier: event.eventIdentifier ?? UUID().uuidString,
                calendarName: calendar.title,
                addedAt: Date()
            )
        } catch {
            throw CalendarServiceError.saveFailed(error.localizedDescription)
        }
    }

    public func eventExists(identifier: String) -> Bool {
        guard authorizationStatus() == .authorized, !identifier.isEmpty else {
            return false
        }
        return eventStore.event(withIdentifier: identifier) != nil
    }

    public func openCalendarApp(at date: Date) {
        let interval = Int(date.timeIntervalSinceReferenceDate)
        if let url = URL(string: "calshow://\(interval)"),
           NSWorkspace.shared.urlForApplication(toOpen: url) != nil
        {
            NSWorkspace.shared.open(url)
            return
        }

        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        }
    }

    private static func hexString(from cgColor: CGColor?) -> String {
        guard let cgColor,
              let nsColor = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB)
        else {
            return "#3B82F6"
        }
        let r = Int((nsColor.redComponent * 255).rounded())
        let g = Int((nsColor.greenComponent * 255).rounded())
        let b = Int((nsColor.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
