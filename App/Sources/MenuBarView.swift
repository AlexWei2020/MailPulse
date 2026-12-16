import SwiftUI
import MailPulseCore

struct MenuBarView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "envelope.badge.fill")
                        .foregroundStyle(PulseTheme.indigo)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("MailPulse")
                            .font(.headline)
                        if let lastSync = viewModel.lastSyncDate {
                            Text("更新于 \(PulseFormatters.timeOnly.string(from: lastSync))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("尚未同步今日邮件")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            }

            Divider()

            if let digest = viewModel.digest {
                VStack(alignment: .leading, spacing: 6) {
                    Text(digest.headline)
                        .font(.callout.weight(.semibold))
                        .lineLimit(2)

                    HStack(spacing: 12) {
                        Label("今日 \(digest.totalEmailsToday) 封", systemImage: "envelope")
                        Label("紧急 \(digest.urgentCount)", systemImage: "exclamationmark.circle")
                            .foregroundStyle(digest.urgentCount > 0 ? PulseTheme.coral : .secondary)
                        Label("日程 \(viewModel.activeSchedules.count)", systemImage: "calendar")
                            .foregroundStyle(PulseTheme.indigo)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PulseTheme.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 6) {
                    Text("近期日程节点")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    let topSchedules = Array(viewModel.activeSchedules.prefix(3))
                    if topSchedules.isEmpty {
                        Text("今日邮件中暂未检测到日程节点")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(topSchedules) { item in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Text("\(PulseFormatters.relativeDayLabel(for: item.startDate)) \(PulseFormatters.scheduleTimeRange(item))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if viewModel.isScheduleAdded(item) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(PulseTheme.emerald)
                                        .help("已加入日历")
                                } else {
                                    Button {
                                        Task { await viewModel.addScheduleToCalendar(item) }
                                    } label: {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.body)
                                            .foregroundStyle(PulseTheme.indigo)
                                    }
                                    .buttonStyle(.plain)
                                    .help("一键添加到日历")
                                }
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("点击「同步邮件」获取今日邮件摘要与日程时间节点。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }

            Divider()

            Toggle(isOn: $viewModel.keepRunningInMenuBar) {
                Label("后台常驻菜单栏", systemImage: "menubar.rectangle")
                    .font(.caption.weight(.medium))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            HStack(spacing: 8) {
                Button {
                    Task { await viewModel.syncNow() }
                } label: {
                    if viewModel.isSyncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("同步邮件", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isSyncing || viewModel.isReprocessing)

                Spacer()

                Button("彻底退出") {
                    viewModel.quitCompletely()
                }
                .buttonStyle(.bordered)
                .foregroundStyle(PulseTheme.coral)

                Button {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    if let existing = NSApp.windows.first(where: { MailPulseAppDelegate.isMainAppWindow($0) }) {
                        existing.makeKeyAndOrderFront(nil)
                    } else {
                        openWindow(id: "main")
                    }
                } label: {
                    Label("打开主窗口", systemImage: "macwindow")
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
            }
        }
        .padding(14)
        .frame(width: 375)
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
    }
}
