import SwiftUI
import MailPulseCore

struct ScheduleTimelineView: View {
    enum FolderTab: String, CaseIterable, Identifiable {
        case active
        case hidden

        var id: String { rawValue }
    }

    @ObservedObject var viewModel: AppViewModel
    @State private var selectedFolder: FolderTab = .active
    @State private var showOnlyUnadded = false

    private struct DayGroup: Identifiable {
        let id: String
        let title: String
        let date: Date
        let items: [ScheduleItem]
    }

    private var groupedActiveDays: [DayGroup] {
        let cal = Calendar.current
        let source = viewModel.activeSchedules.filter { item in
            showOnlyUnadded ? !viewModel.isScheduleAdded(item) : true
        }

        var buckets: [Date: [ScheduleItem]] = [:]
        for item in source {
            let day = cal.startOfDay(for: item.startDate)
            buckets[day, default: []].append(item)
        }

        let today = cal.startOfDay(for: Date())
        return buckets.keys.sorted().map { day in
            let title: String
            if cal.isDate(day, inSameDayAs: today) {
                title = "今天 · \(PulseFormatters.monthDayWeekday.string(from: day))"
            } else if let tomorrow = cal.date(byAdding: .day, value: 1, to: today),
                      cal.isDate(day, inSameDayAs: tomorrow) {
                title = "明天 · \(PulseFormatters.monthDayWeekday.string(from: day))"
            } else if day < today {
                title = "已过时间 · \(PulseFormatters.monthDayWeekday.string(from: day))"
            } else {
                title = PulseFormatters.monthDayWeekday.string(from: day)
            }
            let sortedItems = (buckets[day] ?? []).sorted {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                return $0.priority < $1.priority
            }
            return DayGroup(id: "\(day.timeIntervalSince1970)", title: title, date: day, items: sortedItems)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if selectedFolder == .hidden {
                hiddenSchedulesView
            } else if groupedActiveDays.isEmpty {
                emptyScheduleView
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            ForEach(groupedActiveDays) { group in
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        Text(group.title)
                                            .font(.headline)
                                        Text("\(group.items.count) 项")
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .background(.quaternary, in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }

                                    ForEach(group.items) { item in
                                        ScheduleTimelineRow(
                                            item: item,
                                            isHighlighted: viewModel.highlightedScheduleID == item.id,
                                            viewModel: viewModel
                                        )
                                        .id(item.id)
                                    }
                                }
                            }
                        }
                        .padding(24)
                    }
                    .onChange(of: viewModel.highlightedScheduleID) { _, targetID in
                        if let targetID {
                            selectedFolder = .active
                            withAnimation(.easeInOut(duration: 0.3)) {
                                proxy.scrollTo(targetID, anchor: .center)
                            }
                        }
                    }
                    .onAppear {
                        if let targetID = viewModel.highlightedScheduleID {
                            selectedFolder = .active
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    proxy.scrollTo(targetID, anchor: .center)
                                }
                            }
                        }
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerBar: some View {
        HStack(spacing: 14) {
            Picker("日程文件夹", selection: $selectedFolder) {
                Text("日程节点 (\(viewModel.activeSchedules.count))").tag(FolderTab.active)
                Text("已隐藏日程 (\(viewModel.ignoredSchedules.count))").tag(FolderTab.hidden)
            }
            .pickerStyle(.segmented)
            .frame(width: 280)

            Spacer()

            if selectedFolder == .active {
                Toggle("仅看未加入日历", isOn: $showOnlyUnadded)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                if viewModel.calendarAuthStatus != .authorized {
                    Button {
                        Task { _ = await viewModel.requestCalendarAccess() }
                    } label: {
                        Label("授权日历权限", systemImage: "lock.open")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else if !viewModel.ignoredSchedules.isEmpty {
                Button {
                    viewModel.restoreAllIgnoredSchedules()
                } label: {
                    Label("全部恢复", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    @ViewBuilder
    private var hiddenSchedulesView: some View {
        if viewModel.ignoredSchedules.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 38))
                    .foregroundStyle(.secondary)
                Text("暂无已隐藏日程")
                    .font(.title3.weight(.semibold))
                Text("点击任意日程节点右侧的「忽略」按钮，即可将其收入此文件夹（不再在桌面组件与日程列表显示），随时可恢复。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(viewModel.ignoredSchedules) { item in
                        HStack(alignment: .center, spacing: 14) {
                            VStack(spacing: 2) {
                                Text(PulseFormatters.monthDay.string(from: item.startDate))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(item.isAllDay ? "全天" : PulseFormatters.timeOnly.string(from: item.startDate))
                                    .font(.system(.callout, design: .rounded).weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 72)
                            .padding(.vertical, 8)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(item.title)
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    PriorityBadge(priority: item.priority)
                                }
                                Text("\(item.sourceSender) · \(item.sourceEmailSubject)")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            Button {
                                viewModel.restoreSchedule(item)
                            } label: {
                                Label("恢复显示", systemImage: "arrow.uturn.backward")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .pulseCard(padding: 13, cornerRadius: 12)
                        .opacity(0.86)
                    }
                }
                .padding(24)
            }
        }
    }

    private var emptyScheduleView: some View {
        VStack(spacing: 14) {
            Image(systemName: "calendar.badge.checkmark")
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            Text(showOnlyUnadded ? "没有待添加的日程节点" : "暂未发现日程时间节点")
                .font(.title3.weight(.semibold))
            Text(showOnlyUnadded
                 ? "当前所有可见日程均已加入 macOS 日历。"
                 : "点击右上角「同步邮件」拉取今日邮件，或点击「重新整理」切换智能引擎分析正文时间节点。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ScheduleTimelineRow: View {
    let item: ScheduleItem
    let isHighlighted: Bool
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        let addedRecord = viewModel.addedCalendarRecord(for: item)

        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 3) {
                Text(PulseFormatters.monthDay.string(from: item.startDate))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(PulseTheme.indigo)
                Text(item.isAllDay ? "全天" : PulseFormatters.timeOnly.string(from: item.startDate))
                    .font(.system(.title3, design: .rounded).weight(.bold))
                if !item.isAllDay {
                    Text("至 \(PulseFormatters.timeOnly.string(from: item.endDate))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 84)
            .padding(.vertical, 10)
            .background(PulseTheme.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.headline)
                    PriorityBadge(priority: item.priority)
                    if item.confidence >= 0.85 {
                        Text("高置信度")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary.opacity(0.6), in: Capsule())
                    }
                    Spacer()
                }

                if let location = item.location, !location.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: location.hasPrefix("http") ? "video.fill" : "mappin.and.ellipse")
                            .foregroundStyle(PulseTheme.cobalt)
                            .font(.caption)
                        if let url = URL(string: location), location.hasPrefix("http") {
                            Link(location, destination: url)
                                .font(.callout)
                                .lineLimit(1)
                        } else {
                            Text(location)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                    }
                }

                if !item.notes.isEmpty {
                    Text(item.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 12) {
                    Label("发件人：\(item.sourceSender)", systemImage: "person.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        viewModel.selectedEmailID = item.sourceEmailID
                        viewModel.selectedSection = .emails
                    } label: {
                        Label("来源邮件：\(item.sourceEmailSubject)", systemImage: "envelope")
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .buttonStyle(.link)
                }
            }

            VStack(alignment: .trailing, spacing: 8) {
                if let record = addedRecord {
                    Label("已加入日历", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PulseTheme.emerald)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(PulseTheme.emerald.opacity(0.14), in: Capsule())

                    Text("日历：\(record.calendarName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Button("在日历中打开") {
                            viewModel.openInCalendar(item)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("编辑") {
                            viewModel.editingSchedule = item
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            viewModel.ignoreSchedule(item)
                        } label: {
                            Label("忽略", systemImage: "eye.slash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else {
                    Button {
                        Task { await viewModel.addScheduleToCalendar(item) }
                    } label: {
                        Label("添加到日历", systemImage: "calendar.badge.plus")
                            .frame(minWidth: 106)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PulseTheme.indigo)
                    .controlSize(.regular)

                    HStack(spacing: 6) {
                        Button("编辑后添加") {
                            viewModel.editingSchedule = item
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            viewModel.ignoreSchedule(item)
                        } label: {
                            Label("忽略", systemImage: "eye.slash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .pulseCard(padding: 15, cornerRadius: 14)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isHighlighted ? PulseTheme.indigo : Color.clear, lineWidth: 2)
        )
    }
}

struct ScheduleEditSheet: View {
    let item: ScheduleItem
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var isAllDay: Bool
    @State private var location: String
    @State private var notes: String
    @State private var selectedCalendarID: String
    @State private var reminderMinutes: Int

    private let reminderOptions = [0, 5, 10, 15, 30, 60]

    init(item: ScheduleItem, viewModel: AppViewModel) {
        self.item = item
        self.viewModel = viewModel
        _title = State(initialValue: item.title)
        _startDate = State(initialValue: item.startDate)
        _endDate = State(initialValue: item.endDate)
        _isAllDay = State(initialValue: item.isAllDay)
        _location = State(initialValue: item.location ?? "")
        _notes = State(initialValue: item.notes)
        _selectedCalendarID = State(
            initialValue: viewModel.settings.defaultCalendarIdentifier
                ?? viewModel.writableCalendars.first?.id
                ?? ""
        )
        _reminderMinutes = State(initialValue: viewModel.settings.defaultReminderMinutesBefore)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("编辑日程并加入日历", systemImage: "calendar.badge.plus")
                    .font(.title3.weight(.semibold))
                Spacer()
                PriorityBadge(priority: item.priority)
            }

            Form {
                TextField("日程标题", text: $title)
                Toggle("全天事件", isOn: $isAllDay)

                DatePicker(
                    "开始时间",
                    selection: $startDate,
                    displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute]
                )
                DatePicker(
                    "结束时间",
                    selection: $endDate,
                    in: startDate...,
                    displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute]
                )

                TextField("地点或线上会议链接", text: $location)

                if !viewModel.writableCalendars.isEmpty {
                    Picker("目标日历", selection: $selectedCalendarID) {
                        ForEach(viewModel.writableCalendars) { cal in
                            Text("\(cal.title) (\(cal.sourceTitle))").tag(cal.id)
                        }
                    }
                } else {
                    LabeledContent("目标日历") {
                        HStack {
                            Text("系统默认日历")
                                .foregroundStyle(.secondary)
                            if viewModel.calendarAuthStatus != .authorized {
                                Button("授权日历") {
                                    Task {
                                        _ = await viewModel.requestCalendarAccess()
                                        if selectedCalendarID.isEmpty {
                                            selectedCalendarID = viewModel.writableCalendars.first?.id ?? ""
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Picker("提前提醒", selection: $reminderMinutes) {
                    ForEach(reminderOptions, id: \.self) { min in
                        Text(min == 0 ? "准时提醒" : "提前 \(min) 分钟").tag(min)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("备注说明")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $notes)
                        .frame(height: 84)
                        .font(.body)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Color.secondary.opacity(0.25))
                        )
                }
            }
            .formStyle(.grouped)

            HStack {
                Text("来源：\(item.sourceSender) · \(item.sourceEmailSubject)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("取消") {
                    dismiss()
                }
                Button("保存并加入日历") {
                    Task {
                        await viewModel.saveEditedScheduleAndAddToCalendar(
                            original: item,
                            title: title,
                            startDate: startDate,
                            endDate: endDate,
                            isAllDay: isAllDay,
                            location: location,
                            notes: notes,
                            calendarID: selectedCalendarID.isEmpty ? nil : selectedCalendarID,
                            reminderMinutes: reminderMinutes
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
            }
        }
        .padding(20)
        .frame(width: 520, height: 520)
    }
}
