import SwiftUI
import MailPulseCore

struct EmailListView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            filterToolbar
            Divider()

            if viewModel.digest == nil {
                emptyView
            } else {
                HSplitView {
                    emailListPane
                        .frame(minWidth: 320, idealWidth: 370, maxWidth: 460)
                    emailDetailPane
                        .frame(minWidth: 400, maxWidth: .infinity)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var filterToolbar: some View {
        HStack(spacing: 12) {
            Picker("来源", selection: $viewModel.emailSourceFilter) {
                ForEach(AppViewModel.EmailSourceFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 240)

            HStack(spacing: 6) {
                priorityFilterChip(title: "全部", priority: nil)
                priorityFilterChip(title: "紧急", priority: .urgent)
                priorityFilterChip(title: "重要", priority: .important)
                priorityFilterChip(title: "普通", priority: .normal)
            }

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索主题、发件人或摘要...", text: $viewModel.emailSearchText)
                    .textFieldStyle(.plain)
                    .frame(width: 200)
                if !viewModel.emailSearchText.isEmpty {
                    Button {
                        viewModel.emailSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.secondary.opacity(0.2))
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    private func priorityFilterChip(title: String, priority: MailPriority?) -> some View {
        let isSelected = viewModel.emailPriorityFilter == priority
        return Button {
            viewModel.emailPriorityFilter = priority
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    isSelected ? PulseTheme.indigo.opacity(0.16) : Color.secondary.opacity(0.08),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? PulseTheme.indigo : .primary)
        }
        .buttonStyle(.plain)
    }

    private var emailListPane: some View {
        let summaries = viewModel.filteredEmailSummaries
        return Group {
            if summaries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("没有匹配的今日邮件")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(summaries, selection: $viewModel.selectedEmailID) { item in
                    let hasVisibleSchedule = !viewModel.schedules(forEmailID: item.id).isEmpty
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            if item.isUnread {
                                Circle()
                                    .fill(PulseTheme.cobalt)
                                    .frame(width: 7, height: 7)
                            }
                            Text(item.senderDisplay)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text(PulseFormatters.timeOnly.string(from: item.receivedAt))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }

                        Text(item.subject)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)

                        Text(item.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        HStack(spacing: 6) {
                            PriorityBadge(priority: item.priority)
                            CategoryPill(category: item.category)
                            if hasVisibleSchedule {
                                Label("含日程", systemImage: "calendar")
                                    .font(.caption2)
                                    .foregroundStyle(PulseTheme.indigo)
                            }
                            Spacer()
                            SourceBadge(source: item.source)
                        }
                    }
                    .padding(.vertical, 5)
                    .tag(item.id)
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    private var emailDetailPane: some View {
        let activeID = viewModel.selectedEmailID ?? viewModel.filteredEmailSummaries.first?.id
        if let activeID,
           let summary = viewModel.digest?.emailSummaries.first(where: { $0.id == activeID }),
           let email = viewModel.fullEmail(for: activeID) {
            let relatedSchedules = viewModel.schedules(forEmailID: email.id)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            PriorityBadge(priority: summary.priority)
                            CategoryPill(category: summary.category)
                            SourceBadge(source: email.source)
                            if email.isUnread {
                                Text("未读")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(PulseTheme.cobalt.opacity(0.14), in: Capsule())
                                    .foregroundStyle(PulseTheme.cobalt)
                            }
                            Spacer()
                            Text(PulseFormatters.fullDateTime.string(from: email.receivedAt))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Text(email.subject)
                            .font(.title3.weight(.bold))
                            .textSelection(.enabled)

                        HStack(spacing: 12) {
                            Label(
                                email.senderName.isEmpty
                                    ? email.senderAddress
                                    : "\(email.senderName) <\(email.senderAddress)>",
                                systemImage: "person.circle"
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                            Spacer()

                            Text("账户：\(email.accountName) · \(email.mailboxName)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Label("智能摘要", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(PulseTheme.indigo)
                        Text(summary.summary)
                            .font(.body)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(PulseTheme.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if !relatedSchedules.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("从此邮件提取的日程节点 (\(relatedSchedules.count))", systemImage: "calendar.badge.clock")
                                .font(.subheadline.weight(.semibold))

                            ForEach(relatedSchedules) { item in
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.callout.weight(.semibold))
                                        Text("\(PulseFormatters.relativeDayLabel(for: item.startDate)) \(PulseFormatters.scheduleTimeRange(item))\(item.location.map { " · \($0)" } ?? "")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if viewModel.isScheduleAdded(item) {
                                        Label("已加入日历", systemImage: "checkmark.circle.fill")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(PulseTheme.emerald)
                                        Button("打开日历") {
                                            viewModel.openInCalendar(item)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    } else {
                                        Button("添加到日历") {
                                            Task { await viewModel.addScheduleToCalendar(item) }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(PulseTheme.indigo)
                                        .controlSize(.small)

                                        Button("编辑") {
                                            viewModel.editingSchedule = item
                                        }
                                        .buttonStyle(.bordered)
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
                                .pulseCard(padding: 12, cornerRadius: 10)
                            }
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("邮件正文")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Text(email.bodyPlainText.isEmpty ? email.snippet : email.bodyPlainText)
                            .font(.body)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(22)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "envelope.open")
                    .font(.system(size: 38))
                    .foregroundStyle(.secondary)
                Text("选择一封邮件查看详情与提取日程")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyView: some View {
        VStack(spacing: 14) {
            Image(systemName: "tray.full")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("尚未同步今日邮件")
                .font(.title3.weight(.semibold))
            Text("点击右上角「同步邮件」获取今日邮件摘要。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
