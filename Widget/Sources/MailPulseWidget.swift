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
        let snapshot = SharedSnapshotStore.load() ?? .empty
        completion(MailPulseTimelineEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MailPulseTimelineEntry>) -> Void) {
        let now = Date()
        let snapshot = SharedSnapshotStore.load() ?? .empty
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

struct SmallWidgetView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "envelope.badge.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.indigo)
                Text("MailPulse")
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(snapshot.totalEmailsToday)")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text("今日邮件")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if snapshot.urgentCount > 0 {
                    Label("\(snapshot.urgentCount) 紧急", systemImage: "exclamationmark.circle.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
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
                            .lineLimit(1)
                    }
                    Text(next.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            } else {
                Text(snapshot.overviewSummary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(1.5)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .widgetURL(URL(string: "\(SharedConstants.urlScheme)://summary"))
    }
}

// MARK: - Medium Widget

struct MediumWidgetView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "envelope.badge.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.indigo)
                    Text("MailPulse")
                        .font(.system(size: 12.5, weight: .bold))
                        .lineLimit(1)
                }

                Text(snapshot.headline)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(snapshot.overviewSummary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.primary.opacity(0.86))
                    .lineSpacing(1.5)
                    .lineLimit(4)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 0)

                HStack(spacing: 5) {
                    KPIBadge(label: "邮件", value: "\(snapshot.totalEmailsToday)", tint: .indigo)
                    KPIBadge(label: "未读", value: "\(snapshot.unreadCount)", tint: .blue)
                    if snapshot.urgentCount > 0 {
                        KPIBadge(label: "紧急", value: "\(snapshot.urgentCount)", tint: .orange)
                    }
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("近期日程")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if snapshot.upcomingSchedules.isEmpty {
                    Spacer(minLength: 0)
                    Text("暂无提取的日程节点")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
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
            .frame(width: 142, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .widgetURL(URL(string: "\(SharedConstants.urlScheme)://summary"))
    }
}

// MARK: - Large Widget

struct LargeWidgetView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "envelope.badge.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.indigo)
                    Text("MailPulse 今日简报")
                        .font(.system(size: 13.5, weight: .bold))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    KPIBadge(label: "今日", value: "\(snapshot.totalEmailsToday)", tint: .indigo)
                    if snapshot.unreadCount > 0 {
                        KPIBadge(label: "未读", value: "\(snapshot.unreadCount)", tint: .blue)
                    }
                    if snapshot.urgentCount > 0 {
                        KPIBadge(label: "紧急", value: "\(snapshot.urgentCount)", tint: .orange)
                    }
                }
                .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(snapshot.headline)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(snapshot.overviewSummary)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.86))
                    .lineSpacing(2)
                    .lineLimit(5)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("日程时间节点")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if snapshot.upcomingSchedules.isEmpty {
                    Text("今日暂无提取的日程安排")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    ForEach(Array(snapshot.upcomingSchedules.prefix(4))) { item in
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
        .clipped()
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
        .lineLimit(1)
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

private struct ScheduleCompactRow: View {
    let item: WidgetScheduleEntry

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(item.isAddedToCalendar ? Color.green : priorityColor(item.priority))
                .frame(width: 6, height: 6)
            Text(formatTime(item.startDate, isAllDay: item.isAllDay))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .leading)
                .lineLimit(1)
            Text(item.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
    }
}

private struct ScheduleLargeRow: View {
    let item: WidgetScheduleEntry

    var body: some View {
        HStack(spacing: 6) {
            Text(formatDateAndTime(item.startDate, isAllDay: item.isAllDay))
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.indigo)
                .frame(width: 84, alignment: .leading)
                .lineLimit(1)

            Text(item.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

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
