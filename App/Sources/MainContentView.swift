import SwiftUI
import MailPulseCore

struct MainContentView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailContainer
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if viewModel.selectedSection == .schedules,
                   let digest = viewModel.digest,
                   !digest.scheduleItems.isEmpty {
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
                    Task { await viewModel.loadDemoData() }
                } label: {
                    Label(viewModel.isDemoMode ? "刷新示例" : "示例演示", systemImage: "wand.and.stars")
                }
                .help("载入中文/英文工作与学术示例邮件演示")

                Button {
                    Task { await viewModel.syncNow() }
                } label: {
                    if viewModel.isSyncing {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.horizontal, 4)
                    } else {
                        Label("立即整理", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
                .disabled(viewModel.isSyncing)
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
                        Image(systemName: "envelope.badge.clock.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("MailPulse 邮脉")
                            .font(.headline)
                        Text(viewModel.isDemoMode ? "示例演示模式" : "每日邮件脉搏")
                            .font(.caption)
                            .foregroundStyle(viewModel.isDemoMode ? PulseTheme.amber : .secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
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
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private var detailContainer: some View {
        VStack(spacing: 0) {
            if viewModel.isDemoMode {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(PulseTheme.amber)
                    Text("当前正在展示「示例邮件演示」数据，日程加日历等操作均可用，点击右侧可随时切换回真实邮箱同步。")
                        .font(.caption)
                    Spacer()
                    Button("同步真实邮箱") {
                        Task { await viewModel.syncNow() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(PulseTheme.amber.opacity(0.12))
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
