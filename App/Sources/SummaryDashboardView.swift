import SwiftUI
import MailPulseCore

struct SummaryDashboardView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let digest = viewModel.digest {
                    heroCard(digest)
                    kpiGrid(digest)

                    if !viewModel.activeSchedules.isEmpty {
                        upcomingSchedulesSection
                    }

                    if !digest.emailSummaries.isEmpty {
                        priorityHighlightsSection(digest)
                    }
                } else {
                    emptyStateView
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func heroCard(_ digest: DailyDigest) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                HStack(spacing: 8) {
                    Image(systemName: "sun.max.fill")
                        .foregroundStyle(.yellow)
                    Text("今日邮件脉搏 · \(digest.dateKey)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                Spacer()
                HStack(spacing: 6) {
                    enginePill(title: "摘要", usedLLM: digest.summaryUsedLLM)
                    enginePill(title: "日程", usedLLM: digest.scheduleUsedLLM)
                    enginePill(title: "分类", usedLLM: digest.classificationUsedLLM)
                }
            }

            Text(digest.headline)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)

            Text(digest.overviewSummary)
                .font(.body)
                .foregroundStyle(.white.opacity(0.92))
                .lineSpacing(4)

            if let fallbackNote = digest.llmFallbackNote, !fallbackNote.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(fallbackNote)
                        .font(.caption)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 12) {
                Button {
                    viewModel.selectedSection = .schedules
                } label: {
                    Label("查看 \(viewModel.activeSchedules.count) 个日程时间节点", systemImage: "calendar.badge.clock")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(PulseTheme.indigo)

                if viewModel.unaddedScheduleCount > 0 {
                    Button {
                        Task { await viewModel.addAllSchedulesToCalendar() }
                    } label: {
                        Label("一键全部加入日历 (\(viewModel.unaddedScheduleCount))", systemImage: "calendar.badge.plus")
                            .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .foregroundStyle(.white)
                }

                Spacer()

                Text("更新于 \(PulseFormatters.timeOnly.string(from: digest.generatedAt))")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.top, 2)
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(PulseTheme.heroGradient)
        )
        .shadow(color: PulseTheme.indigo.opacity(0.22), radius: 14, y: 6)
    }

    private func enginePill(title: String, usedLLM: Bool) -> some View {
        Label("\(title)：\(usedLLM ? "大模型" : "本地")", systemImage: usedLLM ? "brain.head.profile" : "bolt.fill")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.white.opacity(usedLLM ? 0.24 : 0.16), in: Capsule())
            .foregroundStyle(.white)
    }

    private func kpiGrid(_ digest: DailyDigest) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
            kpiCard(
                title: "今日邮件",
                value: "\(digest.totalEmailsToday)",
                subtitle: "已聚合全部来源",
                icon: "envelope.fill",
                tint: PulseTheme.cobalt
            ) {
                viewModel.selectedSection = .emails
            }
            kpiCard(
                title: "待添日程",
                value: "\(viewModel.unaddedScheduleCount)",
                subtitle: "共显示 \(viewModel.activeSchedules.count) 个节点",
                icon: "calendar.badge.clock",
                tint: PulseTheme.indigo
            ) {
                viewModel.selectedSection = .schedules
            }
            kpiCard(
                title: "紧急重要",
                value: "\(digest.urgentCount)",
                subtitle: "需优先关注处理",
                icon: "exclamationmark.circle.fill",
                tint: PulseTheme.coral
            ) {
                viewModel.emailPriorityFilter = .urgent
                viewModel.selectedSection = .emails
            }
            kpiCard(
                title: "未读邮件",
                value: "\(digest.unreadCount)",
                subtitle: "今日尚未阅读",
                icon: "envelope.badge.fill",
                tint: PulseTheme.amber
            ) {
                viewModel.emailPriorityFilter = nil
                viewModel.selectedSection = .emails
            }
        }
    }

    private func kpiCard(
        title: String,
        value: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(7)
                        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                Text(value)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pulseCard(padding: 15, cornerRadius: 14)
        }
        .buttonStyle(.plain)
    }

    private var upcomingSchedulesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("近期日程节点", systemImage: "clock.badge.checkmark")
                    .font(.headline)
                Spacer()
                Button("查看全部时间线 →") {
                    viewModel.selectedSection = .schedules
                }
                .buttonStyle(.link)
            }

            VStack(spacing: 10) {
                ForEach(Array(viewModel.activeSchedules.prefix(4))) { item in
                    ScheduleCompactRow(item: item, viewModel: viewModel)
                }
            }
        }
    }

    private func priorityHighlightsSection(_ digest: DailyDigest) -> some View {
        let highlights = digest.emailSummaries
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                return lhs.receivedAt > rhs.receivedAt
            }
            .prefix(5)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("重点邮件摘要", systemImage: "text.alignleft")
                    .font(.headline)
                Spacer()
                Button("查看全部今日邮件 →") {
                    viewModel.selectedSection = .emails
                }
                .buttonStyle(.link)
            }

            VStack(spacing: 10) {
                ForEach(Array(highlights)) { summary in
                    Button {
                        viewModel.selectedEmailID = summary.id
                        viewModel.selectedSection = .emails
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(PulseTheme.priorityColor(summary.priority))
                                .frame(width: 4)
                                .padding(.vertical, 2)

                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    PriorityBadge(priority: summary.priority)
                                    CategoryPill(category: summary.category)
                                    SourceBadge(source: summary.source)
                                    if summary.hasSchedule {
                                        Label("含日程", systemImage: "calendar")
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(PulseTheme.indigo)
                                    }
                                    Spacer()
                                    Text(PulseFormatters.timeOnly.string(from: summary.receivedAt))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Text(summary.subject)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Text(summary.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                Text("发件人：\(summary.senderDisplay)")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .pulseCard(padding: 13, cornerRadius: 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(PulseTheme.indigo.opacity(0.10))
                    .frame(width: 82, height: 82)
                Image(systemName: "envelope.badge.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(PulseTheme.indigo)
            }

            VStack(spacing: 6) {
                Text("欢迎使用 MailPulse")
                    .font(.title2.weight(.bold))
                Text("自动梳理今日邮件重点，智能提取会议、截止时间与行程节点，并一键写入 macOS 日历。")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
            }

            HStack(spacing: 12) {
                Button {
                    Task { await viewModel.syncNow() }
                } label: {
                    Label("同步邮件", systemImage: "arrow.clockwise")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
                .controlSize(.large)

                Button {
                    viewModel.selectedSection = .settings
                } label: {
                    Label("配置邮箱与智能引擎", systemImage: "gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
        .pulseCard(padding: 24, cornerRadius: 18)
    }
}

private struct ScheduleCompactRow: View {
    let item: ScheduleItem
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        let addedRecord = viewModel.addedCalendarRecord(for: item)

        HStack(spacing: 14) {
            VStack(alignment: .center, spacing: 2) {
                Text(PulseFormatters.relativeDayLabel(for: item.startDate))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(PulseTheme.indigo)
                Text(item.isAllDay ? "全天" : PulseFormatters.timeOnly.string(from: item.startDate))
                    .font(.system(.callout, design: .rounded).weight(.bold))
            }
            .frame(width: 68)
            .padding(.vertical, 6)
            .background(PulseTheme.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    PriorityBadge(priority: item.priority)
                }

                HStack(spacing: 10) {
                    if let location = item.location, !location.isEmpty {
                        Label(location, systemImage: "mappin.and.ellipse")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Label(item.sourceSender, systemImage: "person")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                if let record = addedRecord {
                    Label("已加入「\(record.calendarName)」", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(PulseTheme.emerald)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(PulseTheme.emerald.opacity(0.12), in: Capsule())

                    Button("打开日历") {
                        viewModel.openInCalendar(item)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button {
                        Task { await viewModel.addScheduleToCalendar(item) }
                    } label: {
                        Label("添加到日历", systemImage: "calendar.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PulseTheme.indigo)
                    .controlSize(.small)
                }

                Button {
                    viewModel.ignoreSchedule(item)
                } label: {
                    Image(systemName: "eye.slash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("忽略并移入已隐藏日程")
            }
        }
        .pulseCard(padding: 12, cornerRadius: 12)
    }
}
