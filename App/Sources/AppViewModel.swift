import Foundation
import SwiftUI
import Combine
import AppKit
import WidgetKit
@preconcurrency import UserNotifications
import MailPulseCore

@MainActor
final class AppViewModel: ObservableObject {
    enum SidebarSection: String, CaseIterable, Identifiable {
        case summary
        case schedules
        case emails
        case settings

        var id: String { rawValue }

        var title: String {
            switch self {
            case .summary: return "今日摘要"
            case .schedules: return "日程时间节点"
            case .emails: return "今日邮件"
            case .settings: return "邮箱与设置"
            }
        }

        var systemImage: String {
            switch self {
            case .summary: return "sparkles.rectangle.stack"
            case .schedules: return "calendar.badge.clock"
            case .emails: return "tray.full"
            case .settings: return "gearshape.2"
            }
        }
    }

    enum EmailSourceFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case appleMail = "Apple Mail"
        case imapSMTP = "IMAP"

        var id: String { rawValue }
    }

    struct SourceSyncStatus: Identifiable, Equatable {
        enum State: Equatable {
            case idle
            case syncing
            case success(count: Int)
            case failed(String)
        }

        let id: String
        let name: String
        let kind: MailSourceKind
        var state: State
        var updatedAt: Date?
    }

    static let llmKeychainAccount = "llm_api_key"
    static func imapKeychainAccount(for id: String) -> String { "imap_password_\(id)" }

    @Published var selectedSection: SidebarSection = .summary
    @Published var selectedEmailID: String?
    @Published var highlightedScheduleID: String?
    @Published var editingSchedule: ScheduleItem?

    @Published var isSyncing: Bool = false
    @Published var isReprocessing: Bool = false
    @Published var engineSettingsDirty: Bool = false
    @Published var lastSyncDate: Date?
    @Published var syncErrorBanner: String?
    @Published var toastMessage: String?

    @Published var digest: DailyDigest?
    @Published var settings: AppSettings
    @Published var addedCalendarMap: [String: AddedCalendarRecord]
    @Published var ignoredRecords: [IgnoredScheduleRecord]
    @Published var sourceStatuses: [SourceSyncStatus] = []

    @Published var calendarAuthStatus: CalendarAuthStatus = .notDetermined
    @Published var writableCalendars: [CalendarInfo] = []

    @Published var emailSourceFilter: EmailSourceFilter = .all
    @Published var emailPriorityFilter: MailPriority? = nil
    @Published var emailSearchText: String = ""

    @Published var llmAPIKeyInput: String = ""
    @Published var isFetchingModels: Bool = false
    @Published var llmModelsError: String?
    @Published var isTestingLLM: Bool = false
    @Published var llmTestResult: LLMConnectionTestResult?

    @Published var appleMailTestStatus: String?
    @Published var isTestingAppleMail: Bool = false

    @Published var isSendingSummaryEmail: Bool = false
    @Published var showSendSummarySheet: Bool = false

    @Published var keepRunningInMenuBar: Bool {
        didSet {
            guard keepRunningInMenuBar != oldValue else { return }
            settings.keepRunningInMenuBar = keepRunningInMenuBar
            onKeepRunningInMenuBarChanged?(keepRunningInMenuBar)
            saveSettings()
            if keepRunningInMenuBar {
                showToast("已开启后台常驻菜单栏，关闭窗口后将继续在后台同步")
            } else {
                NSApp.setActivationPolicy(.regular)
                let hasVisibleMain = NSApp.windows.contains {
                    $0.isVisible && MailPulseAppDelegate.isMainAppWindow($0)
                }
                if !hasVisibleMain {
                    requestOpenMainWindow()
                }
            }
        }
    }

    var allowForceQuit: Bool = false
    var openMainWindowHandler: (() -> Void)?
    var onKeepRunningInMenuBarChanged: ((Bool) -> Void)?

    private var emailAnalysisCache: [String: CachedEmailAnalysis]
    private var pollingTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private let pipeline = DigestPipeline()

    init() {
        let store = DigestStore.shared
        let loadedSettings = store.loadSettings()
        self.settings = loadedSettings
        self.keepRunningInMenuBar = loadedSettings.keepRunningInMenuBar
        self.addedCalendarMap = store.loadAddedCalendarMap()
        self.ignoredRecords = store.loadIgnoredRecords()
        self.emailAnalysisCache = store.loadEmailAnalysisCache()
        self.llmAPIKeyInput = KeychainStore.loadSecret(account: Self.llmKeychainAccount) ?? ""
        self.digest = store.loadDigest()
        self.lastSyncDate = self.digest?.generatedAt

        refreshCalendarState()
        rebuildIdleSourceStatuses()
        restartPollingTimer()
    }

    deinit {
        pollingTask?.cancel()
        toastDismissTask?.cancel()
    }

    // MARK: - Window & App Lifecycle

    func requestOpenMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let existing = NSApp.windows.first(where: { MailPulseAppDelegate.isMainAppWindow($0) }) {
            existing.isReleasedWhenClosed = false
            existing.makeKeyAndOrderFront(nil)
        } else if let handler = openMainWindowHandler {
            handler()
        }
    }

    func quitCompletely() {
        allowForceQuit = true
        NSApp.terminate(nil)
    }

    // MARK: - Computed Helpers

    var sortedSchedules: [ScheduleItem] {
        guard let digest else { return [] }
        return digest.scheduleItems.sorted { lhs, rhs in
            if lhs.startDate != rhs.startDate {
                return lhs.startDate < rhs.startDate
            }
            return lhs.priority < rhs.priority
        }
    }

    var activeSchedules: [ScheduleItem] {
        sortedSchedules.filter { !DigestStore.isScheduleIgnored($0, records: ignoredRecords) }
    }

    var ignoredSchedules: [ScheduleItem] {
        sortedSchedules.filter { DigestStore.isScheduleIgnored($0, records: ignoredRecords) }
    }

    var unaddedScheduleCount: Int {
        activeSchedules.filter { !isScheduleAdded($0) }.count
    }

    var filteredEmailSummaries: [EmailSummaryItem] {
        guard let digest else { return [] }
        return digest.emailSummaries.filter { item in
            switch emailSourceFilter {
            case .all:
                break
            case .appleMail:
                if item.source != .appleMail { return false }
            case .imapSMTP:
                if item.source != .imapSMTP { return false }
            }

            if let priority = emailPriorityFilter, item.priority != priority {
                return false
            }

            let query = emailSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty {
                let hay = "\(item.subject) \(item.senderDisplay) \(item.summary)".lowercased()
                if !hay.contains(query.lowercased()) {
                    return false
                }
            }
            return true
        }
    }

    func fullEmail(for id: String) -> EmailMessage? {
        digest?.emails.first(where: { $0.id == id })
    }

    func schedules(forEmailID emailID: String) -> [ScheduleItem] {
        activeSchedules.filter { $0.sourceEmailID == emailID }
    }

    func isScheduleAdded(_ item: ScheduleItem) -> Bool {
        item.isAddedToCalendar || addedCalendarMap[item.id] != nil
    }

    func addedCalendarRecord(for item: ScheduleItem) -> AddedCalendarRecord? {
        if let rec = addedCalendarMap[item.id] {
            return rec
        }
        if let eventID = item.calendarEventIdentifier {
            return AddedCalendarRecord(
                eventIdentifier: eventID,
                calendarName: item.addedCalendarName ?? "日历",
                addedAt: Date()
            )
        }
        return nil
    }

    // MARK: - Deep Links

    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == SharedConstants.urlScheme else { return }
        let host = url.host?.lowercased() ?? ""
        let pathParts = url.pathComponents.filter { $0 != "/" }

        switch host {
        case "summary":
            selectedSection = .summary
        case "event":
            selectedSection = .schedules
            if let eventID = pathParts.first, !eventID.isEmpty {
                highlightedScheduleID = eventID
            }
        case "refresh":
            Task { await syncNow() }
        default:
            selectedSection = .summary
        }
    }

    // MARK: - Polling, Lazy Sync & Incremental Reprocess

    func restartPollingTimer() {
        pollingTask?.cancel()
        let minutes = max(1, settings.refreshIntervalMinutes)
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
                guard !Task.isCancelled, let self else { break }
                await self.syncNow()
            }
        }
    }

    func rebuildIdleSourceStatuses() {
        var list: [SourceSyncStatus] = []
        if settings.enableAppleMail {
            list.append(SourceSyncStatus(
                id: "apple-mail",
                name: "macOS 邮件 (Apple Mail)",
                kind: .appleMail,
                state: .idle,
                updatedAt: nil
            ))
        }
        for acc in settings.imapAccounts where acc.isEnabled {
            list.append(SourceSyncStatus(
                id: acc.id,
                name: acc.displayName.isEmpty ? acc.emailAddress : acc.displayName,
                kind: .imapSMTP,
                state: .idle,
                updatedAt: nil
            ))
        }
        sourceStatuses = list
    }

    func syncNow() async {
        guard !isSyncing, !isReprocessing else { return }
        isSyncing = true
        syncErrorBanner = nil

        let enabledIMAP = settings.imapAccounts.filter(\.isEnabled)
        if !settings.enableAppleMail && enabledIMAP.isEmpty {
            isSyncing = false
            syncErrorBanner = "尚未启用任何邮箱来源，请在「邮箱与设置」中开启 Apple Mail 或添加 IMAP 邮箱账号。"
            return
        }

        var initialStatuses: [SourceSyncStatus] = []
        if settings.enableAppleMail {
            initialStatuses.append(SourceSyncStatus(
                id: "apple-mail",
                name: "macOS 邮件 (Apple Mail)",
                kind: .appleMail,
                state: .syncing,
                updatedAt: nil
            ))
        }
        for acc in enabledIMAP {
            initialStatuses.append(SourceSyncStatus(
                id: acc.id,
                name: acc.displayName.isEmpty ? acc.emailAddress : acc.displayName,
                kind: .imapSMTP,
                state: .syncing,
                updatedAt: nil
            ))
        }
        sourceStatuses = initialStatuses

        let referenceDate = Date()
        let include24h = settings.includeLast24Hours
        let accountFilter = settings.appleMailAccountFilter
        let enableAppleMail = settings.enableAppleMail

        struct SourceOutcome: Sendable {
            let id: String
            let name: String
            let kind: MailSourceKind
            let emails: [EmailMessage]
            let errorMessage: String?
        }

        var collectedEmails: [EmailMessage] = []
        var errors: [String] = []

        await withTaskGroup(of: SourceOutcome.self) { group in
            if enableAppleMail {
                group.addTask {
                    let provider = AppleMailProvider(accountFilter: accountFilter)
                    do {
                        let msgs = try await provider.fetchTodayEmails(
                            referenceDate: referenceDate,
                            includeLast24Hours: include24h
                        )
                        return SourceOutcome(
                            id: "apple-mail",
                            name: "Apple Mail",
                            kind: .appleMail,
                            emails: msgs,
                            errorMessage: nil
                        )
                    } catch {
                        return SourceOutcome(
                            id: "apple-mail",
                            name: "Apple Mail",
                            kind: .appleMail,
                            emails: [],
                            errorMessage: error.localizedDescription
                        )
                    }
                }
            }

            for acc in enabledIMAP {
                let password = KeychainStore.loadSecret(account: Self.imapKeychainAccount(for: acc.id)) ?? ""
                let name = acc.displayName.isEmpty ? acc.emailAddress : acc.displayName
                group.addTask {
                    if password.isEmpty {
                        return SourceOutcome(
                            id: acc.id,
                            name: name,
                            kind: .imapSMTP,
                            emails: [],
                            errorMessage: "未配置邮箱密码或授权码，请重新保存账号密码"
                        )
                    }
                    let provider = IMAPMailProvider(config: acc, password: password)
                    do {
                        let msgs = try await provider.fetchTodayEmails(
                            referenceDate: referenceDate,
                            includeLast24Hours: include24h
                        )
                        return SourceOutcome(
                            id: acc.id,
                            name: name,
                            kind: .imapSMTP,
                            emails: msgs,
                            errorMessage: nil
                        )
                    } catch {
                        return SourceOutcome(
                            id: acc.id,
                            name: name,
                            kind: .imapSMTP,
                            emails: [],
                            errorMessage: error.localizedDescription
                        )
                    }
                }
            }

            for await outcome in group {
                if let idx = sourceStatuses.firstIndex(where: { $0.id == outcome.id }) {
                    if let err = outcome.errorMessage {
                        sourceStatuses[idx].state = .failed(err)
                        errors.append("\(outcome.name)：\(err)")
                    } else {
                        sourceStatuses[idx].state = .success(count: outcome.emails.count)
                    }
                    sourceStatuses[idx].updatedAt = Date()
                }
                collectedEmails.append(contentsOf: outcome.emails)
            }
        }

        let dedupedEmails = deduplicateEmails(collectedEmails)

        let outcome = await pipeline.processIncremental(
            emails: dedupedEmails,
            settings: settings,
            existingCalendarMap: addedCalendarMap,
            ignoredRecords: ignoredRecords,
            analysisCache: emailAnalysisCache,
            previousDigest: digest,
            mode: .lazySync,
            referenceDate: referenceDate
        )

        self.emailAnalysisCache = outcome.updatedCache
        self.digest = outcome.digest
        self.lastSyncDate = outcome.digest.generatedAt
        self.engineSettingsDirty = false
        if selectedEmailID == nil || !outcome.digest.emails.contains(where: { $0.id == selectedEmailID }) {
            selectedEmailID = outcome.digest.emailSummaries.first?.id
        }

        do {
            try DigestStore.shared.saveEmailAnalysisCache(outcome.updatedCache)
            try DigestStore.shared.saveDigest(outcome.digest)
        } catch {
            errors.append("本地缓存保存失败：\(error.localizedDescription)")
        }

        publishWidgetSnapshot(from: outcome.digest)

        if !errors.isEmpty {
            syncErrorBanner = errors.joined(separator: " ｜ ")
        } else if outcome.skippedWork {
            showToast("今日邮件已是最新（无新邮件，已跳过重复整理）")
        } else {
            let activeCount = activeSchedules.count
            showToast("新增整理 \(outcome.newlyProcessedCount) 封邮件（复用 \(outcome.reusedCachedCount) 封缓存），当前 \(activeCount) 个日程节点")
            if outcome.newlyProcessedCount > 0 {
                sendUrgentNotificationIfNeeded(for: outcome.digest)
            }
        }

        isSyncing = false
    }

    func reprocessDigest() async {
        guard !isSyncing, !isReprocessing else { return }
        guard let existingDigest = digest, !existingDigest.emails.isEmpty else {
            await syncNow()
            return
        }

        isReprocessing = true
        syncErrorBanner = nil

        let outcome = await pipeline.processIncremental(
            emails: existingDigest.emails,
            settings: settings,
            existingCalendarMap: addedCalendarMap,
            ignoredRecords: ignoredRecords,
            analysisCache: emailAnalysisCache,
            previousDigest: existingDigest,
            mode: .lazyReprocess,
            referenceDate: Date()
        )

        self.emailAnalysisCache = outcome.updatedCache
        self.digest = outcome.digest
        self.lastSyncDate = outcome.digest.generatedAt
        self.engineSettingsDirty = false
        if selectedEmailID == nil || !outcome.digest.emails.contains(where: { $0.id == selectedEmailID }) {
            selectedEmailID = outcome.digest.emailSummaries.first?.id
        }

        do {
            try DigestStore.shared.saveEmailAnalysisCache(outcome.updatedCache)
            try DigestStore.shared.saveDigest(outcome.digest)
        } catch {
            syncErrorBanner = "保存重新整理结果失败：\(error.localizedDescription)"
        }

        publishWidgetSnapshot(from: outcome.digest)

        if outcome.skippedWork {
            showToast("当前所有邮件均已按此引擎整理完成，无需重复处理")
        } else {
            let activeCount = activeSchedules.count
            showToast("已增量重新整理：新处理 \(outcome.newlyProcessedCount) 封（复用 \(outcome.reusedCachedCount) 封缓存），当前 \(activeCount) 个日程节点")
        }
        isReprocessing = false
    }

    func clearCacheAndRecomputeAll() async {
        guard !isSyncing, !isReprocessing else { return }

        do {
            try DigestStore.shared.clearEmailAnalysisCache()
        } catch {
            syncErrorBanner = "清空缓存失败：\(error.localizedDescription)"
            return
        }
        emailAnalysisCache = [:]

        guard let existingDigest = digest, !existingDigest.emails.isEmpty else {
            showToast("已清空分析缓存，正在重新同步今日邮件...")
            await syncNow()
            return
        }

        isReprocessing = true
        syncErrorBanner = nil

        let outcome = await pipeline.processIncremental(
            emails: existingDigest.emails,
            settings: settings,
            existingCalendarMap: addedCalendarMap,
            ignoredRecords: ignoredRecords,
            analysisCache: [:],
            previousDigest: existingDigest,
            mode: .forceFullRecompute,
            referenceDate: Date()
        )

        self.emailAnalysisCache = outcome.updatedCache
        self.digest = outcome.digest
        self.lastSyncDate = outcome.digest.generatedAt
        self.engineSettingsDirty = false
        if selectedEmailID == nil || !outcome.digest.emails.contains(where: { $0.id == selectedEmailID }) {
            selectedEmailID = outcome.digest.emailSummaries.first?.id
        }

        do {
            try DigestStore.shared.saveEmailAnalysisCache(outcome.updatedCache)
            try DigestStore.shared.saveDigest(outcome.digest)
        } catch {
            syncErrorBanner = "保存全量重算结果失败：\(error.localizedDescription)"
        }

        publishWidgetSnapshot(from: outcome.digest)
        showToast("已清空缓存并全量重算 \(outcome.digest.totalEmailsToday) 封邮件（已保留日历关联与隐藏日程）")
        isReprocessing = false
    }

    private func publishWidgetSnapshot(from digest: DailyDigest) {
        let snapshot = WidgetSnapshot.from(
            digest: digest,
            isSampleData: false,
            ignoredRecords: ignoredRecords
        )
        do {
            try SharedSnapshotStore.save(snapshot)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // Non-blocking snapshot failure
        }
    }

    private func deduplicateEmails(_ emails: [EmailMessage]) -> [EmailMessage] {
        var seen = Set<String>()
        var result: [EmailMessage] = []
        for email in emails.sorted(by: { $0.receivedAt > $1.receivedAt }) {
            let bucket = Int(email.receivedAt.timeIntervalSince1970 / 60)
            let key = "\(email.subject.lowercased())|\(email.senderAddress.lowercased())|\(bucket)"
            if seen.insert(email.id).inserted && seen.insert(key).inserted {
                result.append(email)
            }
        }
        return result
    }

    // MARK: - Ignore / Restore Schedules

    func ignoreSchedule(_ item: ScheduleItem) {
        do {
            try DigestStore.shared.ignoreSchedule(item)
            ignoredRecords = DigestStore.shared.loadIgnoredRecords()
            if let digest {
                publishWidgetSnapshot(from: digest)
            }
            showToast("已隐藏「\(item.title)」，可在「已隐藏日程」中恢复")
        } catch {
            syncErrorBanner = "隐藏日程失败：\(error.localizedDescription)"
        }
    }

    func restoreSchedule(_ item: ScheduleItem) {
        do {
            try DigestStore.shared.restoreIgnoredSchedule(item)
            ignoredRecords = DigestStore.shared.loadIgnoredRecords()
            if let digest {
                publishWidgetSnapshot(from: digest)
            }
            showToast("已恢复显示「\(item.title)」")
        } catch {
            syncErrorBanner = "恢复日程失败：\(error.localizedDescription)"
        }
    }

    func restoreAllIgnoredSchedules() {
        do {
            try DigestStore.shared.clearIgnoredSchedules()
            ignoredRecords = []
            if let digest {
                publishWidgetSnapshot(from: digest)
            }
            showToast("已恢复全部隐藏日程")
        } catch {
            syncErrorBanner = "恢复全部日程失败：\(error.localizedDescription)"
        }
    }

    // MARK: - EventKit Calendar

    func refreshCalendarState() {
        calendarAuthStatus = CalendarService.shared.authorizationStatus()
        if calendarAuthStatus == .authorized {
            writableCalendars = CalendarService.shared.writableCalendars()
        } else {
            writableCalendars = []
        }
    }

    func requestCalendarAccess() async -> Bool {
        let granted = await CalendarService.shared.requestAccess()
        refreshCalendarState()
        if !granted {
            syncErrorBanner = "日历访问权限未授予，请前往「系统设置 → 隐私与安全性 → 日历」允许 MailPulse 访问。"
        }
        return granted
    }

    func addScheduleToCalendar(
        _ item: ScheduleItem,
        calendarID: String? = nil,
        reminderMinutes: Int? = nil
    ) async {
        if calendarAuthStatus != .authorized {
            let ok = await requestCalendarAccess()
            guard ok else { return }
        }

        let targetCalendarID = calendarID ?? settings.defaultCalendarIdentifier
        let reminder = reminderMinutes ?? settings.defaultReminderMinutesBefore

        do {
            let record = try CalendarService.shared.addEvent(
                from: item,
                calendarID: targetCalendarID,
                reminderMinutes: reminder
            )
            try DigestStore.shared.saveAddedCalendarRecord(record, forScheduleID: item.id)
            addedCalendarMap[item.id] = record
            updateScheduleItemInDigest(id: item.id, updatedItem: nil, record: record)
            if let digest {
                publishWidgetSnapshot(from: digest)
            }
            showToast("已将「\(item.title)」添加到「\(record.calendarName)」")
        } catch {
            syncErrorBanner = "添加到日历失败：\(error.localizedDescription)"
        }
    }

    func saveEditedScheduleAndAddToCalendar(
        original: ScheduleItem,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool,
        location: String?,
        notes: String,
        calendarID: String?,
        reminderMinutes: Int
    ) async {
        if calendarAuthStatus != .authorized {
            let ok = await requestCalendarAccess()
            guard ok else { return }
        }

        let cleanLocation = location?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let edited = ScheduleItem(
            id: original.id,
            title: trimmedTitle.isEmpty ? original.title : trimmedTitle,
            startDate: startDate,
            endDate: max(endDate, startDate.addingTimeInterval(isAllDay ? 0 : 1800)),
            isAllDay: isAllDay,
            location: (cleanLocation?.isEmpty ?? true) ? nil : cleanLocation,
            notes: notes,
            sourceEmailID: original.sourceEmailID,
            sourceEmailSubject: original.sourceEmailSubject,
            sourceSender: original.sourceSender,
            priority: original.priority,
            confidence: original.confidence,
            calendarEventIdentifier: original.calendarEventIdentifier,
            addedCalendarName: original.addedCalendarName
        )

        do {
            let record = try CalendarService.shared.addEvent(
                from: edited,
                calendarID: calendarID ?? settings.defaultCalendarIdentifier,
                reminderMinutes: reminderMinutes
            )
            try DigestStore.shared.saveAddedCalendarRecord(record, forScheduleID: edited.id)
            addedCalendarMap[edited.id] = record
            updateScheduleItemInDigest(id: edited.id, updatedItem: edited, record: record)
            if let digest {
                try? DigestStore.shared.saveDigest(digest)
                publishWidgetSnapshot(from: digest)
            }
            editingSchedule = nil
            showToast("已更新并添加「\(edited.title)」到「\(record.calendarName)」")
        } catch {
            syncErrorBanner = "保存日程失败：\(error.localizedDescription)"
        }
    }

    func addAllSchedulesToCalendar() async {
        if calendarAuthStatus != .authorized {
            let ok = await requestCalendarAccess()
            guard ok else { return }
        }

        let pending = activeSchedules.filter { !isScheduleAdded($0) }
        guard !pending.isEmpty else {
            showToast("当前所有可见日程节点均已加入日历")
            return
        }

        var addedCount = 0
        var lastError: String?

        for item in pending {
            do {
                let record = try CalendarService.shared.addEvent(
                    from: item,
                    calendarID: settings.defaultCalendarIdentifier,
                    reminderMinutes: settings.defaultReminderMinutesBefore
                )
                try DigestStore.shared.saveAddedCalendarRecord(record, forScheduleID: item.id)
                addedCalendarMap[item.id] = record
                updateScheduleItemInDigest(id: item.id, updatedItem: nil, record: record)
                addedCount += 1
            } catch {
                lastError = error.localizedDescription
            }
        }

        if let updatedDigest = self.digest {
            try? DigestStore.shared.saveDigest(updatedDigest)
            publishWidgetSnapshot(from: updatedDigest)
        }

        if let lastError, addedCount == 0 {
            syncErrorBanner = "批量添加到日历失败：\(lastError)"
        } else if let lastError {
            syncErrorBanner = "已添加 \(addedCount) 个日程，部分失败：\(lastError)"
        } else {
            showToast("已将 \(addedCount) 个日程节点全部加入日历")
        }
    }

    func openInCalendar(_ item: ScheduleItem) {
        CalendarService.shared.openCalendarApp(at: item.startDate)
    }

    private func updateScheduleItemInDigest(id: String, updatedItem: ScheduleItem?, record: AddedCalendarRecord) {
        guard var current = digest else { return }
        var items = current.scheduleItems
        if let idx = items.firstIndex(where: { $0.id == id }) {
            let base = updatedItem ?? items[idx]
            items[idx] = ScheduleItem(
                id: base.id,
                title: base.title,
                startDate: base.startDate,
                endDate: base.endDate,
                isAllDay: base.isAllDay,
                location: base.location,
                notes: base.notes,
                sourceEmailID: base.sourceEmailID,
                sourceEmailSubject: base.sourceEmailSubject,
                sourceSender: base.sourceSender,
                priority: base.priority,
                confidence: base.confidence,
                calendarEventIdentifier: record.eventIdentifier,
                addedCalendarName: record.calendarName
            )
            current = DailyDigest(
                dateKey: current.dateKey,
                generatedAt: current.generatedAt,
                headline: current.headline,
                overviewSummary: current.overviewSummary,
                totalEmailsToday: current.totalEmailsToday,
                unreadCount: current.unreadCount,
                urgentCount: current.urgentCount,
                emailSummaries: current.emailSummaries,
                scheduleItems: items,
                emails: current.emails,
                usedLLM: current.usedLLM,
                summaryUsedLLM: current.summaryUsedLLM,
                scheduleUsedLLM: current.scheduleUsedLLM,
                classificationUsedLLM: current.classificationUsedLLM,
                llmFallbackNote: current.llmFallbackNote
            )
            self.digest = current
        }
    }

    // MARK: - LLM API & Engines

    func markEngineSettingsDirty() {
        if digest != nil {
            engineSettingsDirty = true
        }
    }

    func fetchLLMModels() async {
        guard !isFetchingModels else { return }
        isFetchingModels = true
        llmModelsError = nil

        let key = llmAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            saveLLMAPIKey(key)
        }

        do {
            let models = try await OpenAIClient().fetchModels(
                baseURL: settings.llmConfig.baseURL,
                apiKey: key
            )
            settings.llmConfig.availableModels = models
            if !models.isEmpty && (settings.llmConfig.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !models.contains(settings.llmConfig.model)) {
                if settings.llmConfig.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    settings.llmConfig.model = models[0]
                }
            }
            saveSettings()
            showToast("成功获取 \(models.count) 个可用模型")
        } catch {
            llmModelsError = error.localizedDescription
        }

        isFetchingModels = false
    }

    func testLLMConnection() async {
        guard !isTestingLLM else { return }
        isTestingLLM = true
        llmTestResult = nil

        let key = llmAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            saveLLMAPIKey(key)
        }

        let result = await OpenAIClient().testConnection(config: settings.llmConfig, apiKey: key)
        llmTestResult = result
        isTestingLLM = false
    }

    // MARK: - Settings & Accounts

    func saveSettings() {
        do {
            try DigestStore.shared.saveSettings(settings)
            rebuildIdleSourceStatuses()
            restartPollingTimer()
        } catch {
            syncErrorBanner = "保存设置失败：\(error.localizedDescription)"
        }
    }

    func saveLLMAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        llmAPIKeyInput = trimmed
        if trimmed.isEmpty {
            KeychainStore.deleteSecret(account: Self.llmKeychainAccount)
        } else {
            try? KeychainStore.saveSecret(trimmed, account: Self.llmKeychainAccount)
        }
        markEngineSettingsDirty()
    }

    func upsertIMAPAccount(_ account: IMAPAccountConfig, password: String) {
        if let idx = settings.imapAccounts.firstIndex(where: { $0.id == account.id }) {
            settings.imapAccounts[idx] = account
        } else {
            settings.imapAccounts.append(account)
        }
        if !password.isEmpty {
            try? KeychainStore.saveSecret(password, account: Self.imapKeychainAccount(for: account.id))
        }
        saveSettings()
        showToast("已保存邮箱账号「\(account.displayName.isEmpty ? account.emailAddress : account.displayName)」")
    }

    func deleteIMAPAccount(_ account: IMAPAccountConfig) {
        settings.imapAccounts.removeAll { $0.id == account.id }
        KeychainStore.deleteSecret(account: Self.imapKeychainAccount(for: account.id))
        saveSettings()
    }

    func toggleIMAPAccount(_ account: IMAPAccountConfig, isEnabled: Bool) {
        guard let idx = settings.imapAccounts.firstIndex(where: { $0.id == account.id }) else { return }
        settings.imapAccounts[idx].isEnabled = isEnabled
        saveSettings()
    }

    func loadIMAPPassword(for id: String) -> String {
        KeychainStore.loadSecret(account: Self.imapKeychainAccount(for: id)) ?? ""
    }

    func testAppleMailConnection() async {
        isTestingAppleMail = true
        appleMailTestStatus = "正在读取 Apple Mail 今日邮件..."
        let provider = AppleMailProvider(accountFilter: settings.appleMailAccountFilter)
        let started = Date()
        do {
            let messages = try await provider.fetchTodayEmails(
                referenceDate: Date(),
                includeLast24Hours: settings.includeLast24Hours
            )
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            appleMailTestStatus = "连接成功：读取到 \(messages.count) 封今日邮件（耗时 \(ms) ms）"
        } catch {
            appleMailTestStatus = "读取失败：\(error.localizedDescription)"
        }
        isTestingAppleMail = false
    }

    func openAutomationPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    func openCalendarPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Send Daily Summary via SMTP

    func sendDigestEmail(using account: IMAPAccountConfig, to recipient: String) async throws {
        guard let digest else {
            throw NSError(domain: "MailPulse", code: 1, userInfo: [NSLocalizedDescriptionKey: "当前暂无可发送的每日摘要"])
        }
        let password = loadIMAPPassword(for: account.id)
        guard !password.isEmpty else {
            throw NSError(domain: "MailPulse", code: 2, userInfo: [NSLocalizedDescriptionKey: "该账号尚未保存密码或授权码"])
        }

        isSendingSummaryEmail = true
        defer { isSendingSummaryEmail = false }

        let client = SMTPClient(config: account, password: password)
        let subject = "[MailPulse] 今日邮件摘要（\(digest.dateKey)）"
        let body = buildPlainTextSummaryEmail(digest)
        try await client.sendEmail(to: recipient, subject: subject, body: body)
        showToast("已通过 \(account.emailAddress) 发送今日摘要至 \(recipient)")
    }

    private func buildPlainTextSummaryEmail(_ digest: DailyDigest) -> String {
        var lines: [String] = []
        lines.append("MailPulse · 每日邮件摘要")
        lines.append("日期：\(digest.dateKey)")
        lines.append("统计：今日邮件 \(digest.totalEmailsToday) 封 | 未读 \(digest.unreadCount) 封 | 紧急 \(digest.urgentCount) 封 | 日程节点 \(activeSchedules.count) 个")
        lines.append("")
        lines.append("【核心摘要】")
        lines.append(digest.headline)
        lines.append(digest.overviewSummary)
        lines.append("")

        if !activeSchedules.isEmpty {
            lines.append("【日程时间节点】")
            for item in activeSchedules {
                let day = PulseFormatters.relativeDayLabel(for: item.startDate)
                let time = PulseFormatters.scheduleTimeRange(item)
                let loc = item.location.map { " | 地点/链接：\($0)" } ?? ""
                let added = isScheduleAdded(item) ? " [已加日历]" : ""
                lines.append("• \(day) \(time)  \(item.title)\(loc)\(added)")
            }
            lines.append("")
        }

        if !digest.emailSummaries.isEmpty {
            lines.append("【重点邮件速览】")
            for item in digest.emailSummaries.prefix(10) {
                lines.append("• [\(item.priority.displayName)] \(item.subject) — \(item.senderDisplay)")
                lines.append("  摘要：\(item.summary)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Notifications & Toast

    private func sendUrgentNotificationIfNeeded(for digest: DailyDigest) {
        guard settings.enableNotifications else { return }
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let activeCount = digest.scheduleItems.filter { !DigestStore.isScheduleIgnored($0, records: ignoredRecords) }.count
        guard digest.urgentCount > 0 || activeCount > 0 else { return }

        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "MailPulse 今日邮件已整理"
            content.body = "共 \(digest.totalEmailsToday) 封邮件（紧急 \(digest.urgentCount) 封），提取到 \(activeCount) 个日程节点。"
            content.sound = .default
            let req = UNNotificationRequest(identifier: "mailpulse-digest-\(digest.dateKey)", content: content, trigger: nil)
            center.add(req)
        }
    }

    func showToast(_ message: String) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
