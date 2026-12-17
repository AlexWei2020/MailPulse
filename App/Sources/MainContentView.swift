import SwiftUI
import MailPulseCore

struct MainContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailContainer
        }
        .navigationSplitViewStyle(.balanced)
        .task {
            viewModel.openMainWindowHandler = { [openWindow] in
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
                if let existing = NSApp.windows.first(where: { MailPulseAppDelegate.isMainAppWindow($0) }) {
                    existing.makeKeyAndOrderFront(nil)
                } else {
                    openWindow(id: "main")
                }
            }
        }
        .onOpenURL { url in
            viewModel.requestOpenMainWindow()
            viewModel.handleDeepLink(url)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if viewModel.selectedSection == .schedules,
                   !viewModel.activeSchedules.isEmpty {
                    Button {
                        Task { await viewModel.addAllSchedulesToCalendar() }
                    } label: {
                        Label(
                            viewModel.unaddedScheduleCount > 0
                                ? "全部加入日历 (\(viewModel.unaddedScheduleCount))"
                                : "已全部加入日历",
                            systemImage: viewModel.unaddedScheduleCount > 0 ? "calendar.badge.plus" : "checkmark.circle.fill"
                        )
                    }
                    .disabled(viewModel.unaddedScheduleCount == 0)
                }

                if viewModel.digest != nil && !viewModel.settings.imapAccounts.filter(\.isEnabled).isEmpty {
                    Button {
                        viewModel.showSendSummarySheet = true
                    } label: {
                        Label("发送摘要", systemImage: "paperplane")
                    }
                    .help("通过已配置的 SMTP 账号发送今日摘要到指定邮箱")
                }

                Button {
                    Task { await viewModel.reprocessDigest() }
                } label: {
                    if viewModel.isReprocessing {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.horizontal, 4)
                    } else {
                        Label("重新整理", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(viewModel.isSyncing || viewModel.isReprocessing)
                .help("增量整理：仅对切换了引擎或尚未缓存的邮件重新处理，已整理且配置未变的邮件自动跳过（⌘⇧R）")

                Button {
                    Task { await viewModel.syncNow() }
                } label: {
                    if viewModel.isSyncing {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.horizontal, 4)
                    } else {
                        Label("同步邮件", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
                .disabled(viewModel.isSyncing || viewModel.isReprocessing)
                .help("从 Apple Mail 与 IMAP 邮箱拉取最新今日邮件（⌘R）")
            }
        }
        .sheet(item: $viewModel.editingSchedule) { item in
            ScheduleEditSheet(item: item, viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showSendSummarySheet) {
            SendSummaryEmailSheet(viewModel: viewModel)
        }
        .overlay(alignment: .bottom) {
            if let toast = viewModel.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(PulseTheme.emerald)
                    Text(toast)
                        .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .padding(.bottom, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: viewModel.toastMessage)
    }

    private var sidebar: some View {
        List(AppViewModel.SidebarSection.allCases, selection: $viewModel.selectedSection) { section in
            NavigationLink(value: section) {
                HStack {
                    Label(section.title, systemImage: section.systemImage)
                        .font(.body.weight(.medium))
                    Spacer()
                    if let badge = badgeCount(for: section), badge > 0 {
                        Text("\(badge)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(badgeColor(for: section).opacity(0.16), in: Capsule())
                            .foregroundStyle(badgeColor(for: section))
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 260)
        .safeAreaInset(edge: .top) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(PulseTheme.heroGradient)
                            .frame(width: 34, height: 34)
                        Image(systemName: "envelope.badge.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("MailPulse")
                            .font(.headline)
                        Text("每日邮件智能脉搏")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                if !viewModel.sourceStatuses.isEmpty {
                    ForEach(viewModel.sourceStatuses) { status in
                        HStack(spacing: 6) {
                            sourceStatusDot(status.state)
                            Text(status.name)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Text(sourceStatusText(status.state))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("未启用邮件来源")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let lastSync = viewModel.lastSyncDate {
                    Text("上次整理：\(PulseFormatters.timeOnly.string(from: lastSync))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Divider()

                Toggle(isOn: $viewModel.keepRunningInMenuBar) {
                    Label("后台常驻菜单栏", systemImage: "menubar.rectangle")
                        .font(.caption.weight(.medium))
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private var detailContainer: some View {
        VStack(spacing: 0) {
            if viewModel.engineSettingsDirty, viewModel.digest != nil {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(PulseTheme.indigo)
                    Text("智能引擎设置已更改，点击「重新整理」立即应用新配置。")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Button("重新整理") {
                        Task { await viewModel.reprocessDigest() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PulseTheme.indigo)
                    .controlSize(.small)
                    .disabled(viewModel.isReprocessing || viewModel.isSyncing)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(PulseTheme.indigo.opacity(0.10))
                Divider()
            }

            if let errorBanner = viewModel.syncErrorBanner {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(PulseTheme.coral)
                    Text(errorBanner)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button("前往设置") {
                        viewModel.selectedSection = .settings
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button {
                        viewModel.syncErrorBanner = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(PulseTheme.coral.opacity(0.11))
                Divider()
            }

            Group {
                switch viewModel.selectedSection {
                case .summary:
                    SummaryDashboardView(viewModel: viewModel)
                case .schedules:
                    ScheduleTimelineView(viewModel: viewModel)
                case .emails:
                    EmailListView(viewModel: viewModel)
                case .settings:
                    SettingsView(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(viewModel.selectedSection.title)
    }

    private func badgeCount(for section: AppViewModel.SidebarSection) -> Int? {
        guard let digest = viewModel.digest else { return nil }
        switch section {
        case .summary: return digest.urgentCount > 0 ? digest.urgentCount : nil
        case .schedules: return viewModel.unaddedScheduleCount > 0 ? viewModel.unaddedScheduleCount : nil
        case .emails: return digest.totalEmailsToday > 0 ? digest.totalEmailsToday : nil
        case .settings: return nil
        }
    }

    private func badgeColor(for section: AppViewModel.SidebarSection) -> Color {
        switch section {
        case .summary: return PulseTheme.coral
        case .schedules: return PulseTheme.indigo
        case .emails: return .secondary
        case .settings: return .secondary
        }
    }

    @ViewBuilder
    private func sourceStatusDot(_ state: AppViewModel.SourceSyncStatus.State) -> some View {
        switch state {
        case .idle:
            Circle().fill(Color.secondary.opacity(0.45)).frame(width: 7, height: 7)
        case .syncing:
            ProgressView().controlSize(.mini)
        case .success:
            Circle().fill(PulseTheme.emerald).frame(width: 7, height: 7)
        case .failed:
            Circle().fill(PulseTheme.coral).frame(width: 7, height: 7)
        }
    }

    private func sourceStatusText(_ state: AppViewModel.SourceSyncStatus.State) -> String {
        switch state {
        case .idle: return "待同步"
        case .syncing: return "同步中"
        case .success(let count): return "\(count) 封"
        case .failed: return "异常"
        }
    }
}
