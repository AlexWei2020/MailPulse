import SwiftUI
import MailPulseCore

struct MenuBarView: View {
    @ObservedObject var viewModel: AppViewModel
    let onOpenMainWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "envelope.badge.clock.fill")
                        .foregroundStyle(PulseTheme.indigo)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("MailPulse 邮脉")
                            .font(.headline)
                        if let lastSync = viewModel.lastSyncDate {
                            Text("更新于 \(PulseFormatters.timeOnly.string(from: lastSync))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("尚未整理今日邮件")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                if viewModel.isDemoMode {
                    Text("示例")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(PulseTheme.amber.opacity(0.18), in: Capsule())
                        .foregroundStyle(PulseTheme.amber)
                }
            }

            Divider()

            if let digest = viewModel.digest {
                // Top summary + mini KPIs
                VStack(alignment: .leading, spacing: 6) {
                    Text(digest.headline)
                        .font(.callout.weight(.semibold))
                        .lineLimit(2)

                    HStack(spacing: 12) {
                        Label("今日 \(digest.totalEmailsToday) 封", systemImage: "envelope")
                        Label("紧急 \(digest.urgentCount)", systemImage: "exclamationmark.circle")
                            .foregroundStyle(digest.urgentCount > 0 ? PulseTheme.coral : .secondary)
                        Label("日程 \(digest.scheduleItems.count)", systemImage: "calendar")
                            .foregroundStyle(PulseTheme.indigo)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PulseTheme.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))

                // Next 3 schedule nodes
                VStack(alignment: .leading, spacing: 6) {
                    Text("近期日程节点")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    let topSchedules = Array(viewModel.sortedSchedules.prefix(3))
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
                    Text("点击「立即整理」获取今日邮件摘要与日程时间节点。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }

            Divider()

            HStack {
                Button {
                    Task { await viewModel.syncNow() }
                } label: {
                    if viewModel.isSyncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("立即整理", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isSyncing)

                Spacer()

                Button {
                    onOpenMainWindow()
                } label: {
                    Label("打开主窗口", systemImage: "macwindow")
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
            }
        }
        .padding(14)
        .frame(width: 360)
    }
}
