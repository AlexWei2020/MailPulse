import MailPulseCore
import SwiftUI
import WidgetKit

struct MailPulseTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct MailPulseTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> MailPulseTimelineEntry {
        MailPulseTimelineEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (MailPulseTimelineEntry) -> Void) {
        let snapshot = SharedSnapshotStore.load() ?? .placeholder
        completion(MailPulseTimelineEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MailPulseTimelineEntry>) -> Void) {
        let now = Date()
        let snapshot = SharedSnapshotStore.load() ?? .placeholder
        let entry = MailPulseTimelineEntry(date: now, snapshot: snapshot)
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: now)
            ?? now.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }
}

struct MailPulseWidget: Widget {
    let kind = SharedConstants.widgetBundleID

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MailPulseTimelineProvider()) { entry in
            MailPulseWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("MailPulse 邮件日程")
        .description("实时展示今日邮件摘要与关键日程节点")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct MailPulseWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MailPulseTimelineEntry

    var body: some View {
        switch family {
        case .systemSmall:
            SmallWidgetView(snapshot: entry.snapshot)
        case .systemMedium:
            MediumWidgetView(snapshot: entry.snapshot)
        case .systemLarge:
            LargeWidgetView(snapshot: entry.snapshot)
        default:
            MediumWidgetView(snapshot: entry.snapshot)
        }
    }
}

// MARK: - Small Widget

private struct SmallWidgetView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "envelope.badge.clock")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.indigo)
                Text("MailPulse")
                    .font(.system(size: 12, weight: .bold))
                Spacer()
                if snapshot.isSampleData {
                    Text("示例")
                        .font(.system(size: 9, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(snapshot.totalEmailsToday)")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("今日邮件")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if snapshot.urgentCount > 0 {
                    Label("\(snapshot.urgentCount) 紧急", systemImage: "exclamationmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.orange, in: Capsule())
                }
            }

            Divider()

            if let next = snapshot.upcomingSchedules.first {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(next.isAddedToCalendar ? Color.green : Color.indigo)
                            .frame(width: 6, height: 6)
                        Text(formatTime(next.startDate, isAllDay: next.isAllDay))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.indigo)
                    }
                    Text(next.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(2)
                }
            } else {
                Text("今日暂无待办日程")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "\(SharedConstants.urlScheme)://summary"))
    }
}

// MARK: - Medium Widget

private struct MediumWidgetView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "envelope.badge.clock")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.indigo)
                    Text("MailPulse")
                        .font(.system(size: 13, weight: .bold))
                    if snapshot.isSampleData {
                        Text("示例")
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }
                }

                Text(snapshot.headline)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)

                Text(snapshot.overviewSummary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    KPIBadge(label: "邮件", value: "\(snapshot.totalEmailsToday)", tint: .indigo)
                    KPIBadge(label: "未读", value: "\(snapshot.unreadCount)", tint: .blue)
                    if snapshot.urgentCount > 0 {
                        KPIBadge(label: "紧急", value: "\(snapshot.urgentCount)", tint: .orange)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            Divider()

            VStack(alignment: .leading, spacing: 7) {
                Text("近期日程")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                if snapshot.upcomingSchedules.isEmpty {
                    Spacer()
                    Text("暂无提取的日程节点")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ForEach(Array(snapshot.upcomingSchedules.prefix(3))) { item in
                        if let url = eventURL(for: item.id) {
                            Link(destination: url) {
                                ScheduleCompactRow(item: item)
                            }
                        } else {
                            ScheduleCompactRow(item: item)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .widgetURL(URL(string: "\(SharedConstants.urlScheme)://summary"))
    }
}

// MARK: - Large Widget

private struct LargeWidgetView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "envelope.badge.clock")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.indigo)
                    Text("MailPulse 今日简报")
                        .font(.system(size: 14, weight: .bold))
                }
                Spacer()
                HStack(spacing: 6) {
                    KPIBadge(label: "今日", value: "\(snapshot.totalEmailsToday)", tint: .indigo)
                    KPIBadge(label: "紧急", value: "\(snapshot.urgentCount)", tint: .orange)
                }
            }

            Text(snapshot.overviewSummary)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if !snapshot.highlightEmails.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("重点邮件")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ForEach(Array(snapshot.highlightEmails.prefix(2))) { email in
                        HStack(alignment: .top, spacing: 6) {
                            Circle()
                                .fill(priorityColor(email.priority))
                                .frame(width: 6, height: 6)
                                .padding(.top, 5)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack {
                                    Text(email.subject)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(email.senderDisplay)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Text(email.summary)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("日程时间节点")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                if snapshot.upcomingSchedules.isEmpty {
                    Text("今日暂无提取的日程安排")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(snapshot.upcomingSchedules.prefix(5))) { item in
                        if let url = eventURL(for: item.id) {
                            Link(destination: url) {
                                ScheduleLargeRow(item: item)
                            }
                        } else {
                            ScheduleLargeRow(item: item)
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "\(SharedConstants.urlScheme)://summary"))
    }
}

// MARK: - Helper Subviews

private struct KPIBadge: View {
    let label: String
    let value: String
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
            Text(value)
                .font(.system(size: 10, weight: .bold, design: .rounded))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

private struct ScheduleCompactRow: View {
    let item: WidgetScheduleEntry

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(item.isAddedToCalendar ? Color.green : priorityColor(item.priority))
                .frame(width: 6, height: 6)
            Text(formatTime(item.startDate, isAllDay: item.isAllDay))
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .leading)
            Text(item.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

private struct ScheduleLargeRow: View {
    let item: WidgetScheduleEntry

    var body: some View {
        HStack(spacing: 8) {
            Text(formatDateAndTime(item.startDate, isAllDay: item.isAllDay))
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.indigo)
                .frame(width: 72, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let location = item.location, !location.isEmpty {
                    Text(location)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: item.isAddedToCalendar ? "checkmark.circle.fill" : "calendar.badge.plus")
                .font(.system(size: 11))
                .foregroundStyle(item.isAddedToCalendar ? .green : .secondary)
        }
    }
}

private func priorityColor(_ priority: MailPriority) -> Color {
    switch priority {
    case .urgent:
        return .orange
    case .important:
        return .indigo
    case .normal:
        return .blue
    }
}

private func formatTime(_ date: Date, isAllDay: Bool) -> String {
    if isAllDay { return "全天" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

private func formatDateAndTime(_ date: Date, isAllDay: Bool) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = isAllDay ? "MM/dd 全天" : "MM/dd HH:mm"
    return formatter.string(from: date)
}

private func eventURL(for id: String) -> URL? {
    let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
    return URL(string: "\(SharedConstants.urlScheme)://event/\(encoded)")
}
