import SwiftUI
import MailPulseCore

enum PulseTheme {
    static let indigo = Color(red: 0.24, green: 0.28, blue: 0.85)
    static let cobalt = Color(red: 0.14, green: 0.45, blue: 0.94)
    static let coral = Color(red: 0.95, green: 0.40, blue: 0.28)
    static let amber = Color(red: 0.95, green: 0.62, blue: 0.14)
    static let emerald = Color(red: 0.12, green: 0.68, blue: 0.44)

    static let heroGradient = LinearGradient(
        colors: [
            Color(red: 0.17, green: 0.21, blue: 0.68),
            Color(red: 0.14, green: 0.43, blue: 0.88)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func priorityColor(_ priority: MailPriority) -> Color {
        switch priority {
        case .urgent: return coral
        case .important: return amber
        case .normal: return .secondary
        }
    }

    static func priorityBackground(_ priority: MailPriority) -> Color {
        switch priority {
        case .urgent: return coral.opacity(0.14)
        case .important: return amber.opacity(0.15)
        case .normal: return Color.secondary.opacity(0.10)
        }
    }

    static func categoryColor(_ category: MailCategory) -> Color {
        switch category {
        case .meeting: return cobalt
        case .deadline: return coral
        case .travel: return .teal
        case .approval: return .purple
        case .notice: return .indigo
        case .other: return .secondary
        }
    }
}

enum PulseFormatters {
    static let timeOnly: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    static let monthDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f
    }()

    static let monthDayWeekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f
    }()

    static let fullDateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 HH:mm"
        return f
    }()

    static func scheduleTimeRange(_ item: ScheduleItem) -> String {
        if item.isAllDay {
            return "全天"
        }
        let start = timeOnly.string(from: item.startDate)
        let end = timeOnly.string(from: item.endDate)
        if Calendar.current.isDate(item.startDate, inSameDayAs: item.endDate) {
            return "\(start) - \(end)"
        }
        return "\(monthDay.string(from: item.startDate)) \(start) - \(monthDay.string(from: item.endDate)) \(end)"
    }

    static func relativeDayLabel(for date: Date, reference: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: reference) {
            return "今天"
        }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: reference),
           cal.isDate(date, inSameDayAs: tomorrow) {
            return "明天"
        }
        if let dayAfter = cal.date(byAdding: .day, value: 2, to: reference),
           cal.isDate(date, inSameDayAs: dayAfter) {
            return "后天"
        }
        return monthDayWeekday.string(from: date)
    }
}

struct PriorityBadge: View {
    let priority: MailPriority

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(PulseTheme.priorityColor(priority))
                .frame(width: 6, height: 6)
            Text(priority.displayName)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(PulseTheme.priorityBackground(priority), in: Capsule())
        .foregroundStyle(priority == .normal ? Color.secondary : PulseTheme.priorityColor(priority))
    }
}

struct CategoryPill: View {
    let category: MailCategory

    var body: some View {
        Label(category.displayName, systemImage: category.symbolName)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(PulseTheme.categoryColor(category).opacity(0.12), in: Capsule())
            .foregroundStyle(PulseTheme.categoryColor(category))
    }
}

struct SourceBadge: View {
    let source: MailSourceKind

    var body: some View {
        Label(source.displayName, systemImage: source == .appleMail ? "apple.logo" : "server.rack")
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.quaternary.opacity(0.6), in: Capsule())
            .foregroundStyle(.secondary)
    }
}

struct PulseCardModifier: ViewModifier {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
    }
}

extension View {
    func pulseCard(padding: CGFloat = 16, cornerRadius: CGFloat = 14) -> some View {
        modifier(PulseCardModifier(padding: padding, cornerRadius: cornerRadius))
    }
}
