import Foundation

public struct DigestProcessOutcome: Sendable {
    public let digest: DailyDigest
    public let updatedCache: [String: CachedEmailAnalysis]
    public let newlyProcessedCount: Int
    public let reusedCachedCount: Int
    public let skippedWork: Bool

    public init(
        digest: DailyDigest,
        updatedCache: [String: CachedEmailAnalysis],
        newlyProcessedCount: Int,
        reusedCachedCount: Int,
        skippedWork: Bool
    ) {
        self.digest = digest
        self.updatedCache = updatedCache
        self.newlyProcessedCount = newlyProcessedCount
        self.reusedCachedCount = reusedCachedCount
        self.skippedWork = skippedWork
    }
}

public final class DigestPipeline: Sendable {
    public init() {}

    public func process(
        emails: [EmailMessage],
        settings: AppSettings,
        existingCalendarMap: [String: AddedCalendarRecord],
        referenceDate: Date = Date()
    ) async -> DailyDigest {
        let outcome = await processIncremental(
            emails: emails,
            settings: settings,
            existingCalendarMap: existingCalendarMap,
            ignoredRecords: [],
            analysisCache: [:],
            previousDigest: nil,
            mode: .forceFullRecompute,
            referenceDate: referenceDate
        )
        return outcome.digest
    }

    public func processIncremental(
        emails: [EmailMessage],
        settings: AppSettings,
        existingCalendarMap: [String: AddedCalendarRecord],
        ignoredRecords: [IgnoredScheduleRecord],
        analysisCache: [String: CachedEmailAnalysis],
        previousDigest: DailyDigest? = nil,
        mode: DigestProcessingMode,
        referenceDate: Date = Date()
    ) async -> DigestProcessOutcome {
        let dateKey = DigestStore.dateKey(for: referenceDate)
        let targetStamp = EmailEngineStamp.from(settings: settings)

        let toProcess: [EmailMessage]
        let reusedEmails: [EmailMessage]

        switch mode {
        case .lazySync:
            reusedEmails = emails.filter { analysisCache[$0.id] != nil }
            toProcess = emails.filter { analysisCache[$0.id] == nil }

            if toProcess.isEmpty,
               let prev = previousDigest,
               Set(prev.emails.map(\.id)) == Set(emails.map(\.id)),
               prev.dateKey == dateKey
            {
                let refreshed = Self.refreshLightweightMetadata(
                    digest: prev,
                    emails: emails,
                    existingCalendarMap: existingCalendarMap,
                    ignoredRecords: ignoredRecords
                )
                return DigestProcessOutcome(
                    digest: refreshed,
                    updatedCache: analysisCache,
                    newlyProcessedCount: 0,
                    reusedCachedCount: emails.count,
                    skippedWork: true
                )
            }

        case .lazyReprocess:
            reusedEmails = emails.filter { analysisCache[$0.id]?.stamp == targetStamp }
            toProcess = emails.filter { analysisCache[$0.id]?.stamp != targetStamp }

            if toProcess.isEmpty,
               let prev = previousDigest,
               Set(prev.emails.map(\.id)) == Set(emails.map(\.id)),
               prev.dateKey == dateKey
            {
                let refreshed = Self.refreshLightweightMetadata(
                    digest: prev,
                    emails: emails,
                    existingCalendarMap: existingCalendarMap,
                    ignoredRecords: ignoredRecords
                )
                return DigestProcessOutcome(
                    digest: refreshed,
                    updatedCache: analysisCache,
                    newlyProcessedCount: 0,
                    reusedCachedCount: emails.count,
                    skippedWork: true
                )
            }

        case .forceFullRecompute:
            reusedEmails = []
            toProcess = emails
        }

        var updatedCache = analysisCache
        var fallbackNote: String? = nil

        // Analyze only `toProcess`
        if !toProcess.isEmpty {
            let batchDigest = await analyzeBatch(
                emails: toProcess,
                settings: settings,
                referenceDate: referenceDate
            )
            fallbackNote = batchDigest.llmFallbackNote

            let actualStamp = EmailEngineStamp(
                summaryEngine: batchDigest.summaryUsedLLM ? .llm : .local,
                scheduleEngine: batchDigest.scheduleUsedLLM ? .llm : .local,
                classificationEngine: batchDigest.classificationUsedLLM ? .llm : .local,
                llmModel: (batchDigest.summaryUsedLLM || batchDigest.scheduleUsedLLM || batchDigest.classificationUsedLLM)
                    ? settings.llmConfig.model.trimmingCharacters(in: .whitespacesAndNewlines)
                    : ""
            )

            let summariesByID = Dictionary(
                batchDigest.emailSummaries.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            var schedulesByEmailID: [String: [ScheduleItem]] = [:]
            for schedule in batchDigest.scheduleItems {
                schedulesByEmailID[schedule.sourceEmailID, default: []].append(schedule)
            }

            let now = Date()
            for email in toProcess {
                let summaryItem = summariesByID[email.id] ?? EmailSummaryItem(
                    id: email.id,
                    subject: email.subject,
                    senderDisplay: email.senderName.isEmpty ? email.senderAddress : email.senderName,
                    receivedAt: email.receivedAt,
                    summary: email.snippet.isEmpty ? email.subject : email.snippet,
                    priority: .normal,
                    category: .other,
                    hasSchedule: !(schedulesByEmailID[email.id]?.isEmpty ?? true),
                    isUnread: email.isUnread,
                    source: email.source
                )
                updatedCache[email.id] = CachedEmailAnalysis(
                    emailID: email.id,
                    summaryItem: summaryItem,
                    schedules: schedulesByEmailID[email.id] ?? [],
                    stamp: actualStamp,
                    analyzedAt: now
                )
            }
        }

        // Merge cached + newly processed entries for current `emails`
        var mergedSummaries: [EmailSummaryItem] = []
        var rawSchedules: [ScheduleItem] = []
        var usedStamps: [EmailEngineStamp] = []

        for email in emails {
            if let entry = updatedCache[email.id] {
                let updatedSummary = EmailSummaryItem(
                    id: entry.summaryItem.id,
                    subject: email.subject,
                    senderDisplay: email.senderName.isEmpty ? email.senderAddress : email.senderName,
                    receivedAt: email.receivedAt,
                    summary: entry.summaryItem.summary,
                    priority: entry.summaryItem.priority,
                    category: entry.summaryItem.category,
                    hasSchedule: entry.summaryItem.hasSchedule,
                    isUnread: email.isUnread,
                    source: email.source
                )
                mergedSummaries.append(updatedSummary)
                rawSchedules.append(contentsOf: entry.schedules)
                usedStamps.append(entry.stamp)
            }
        }

        let deduplicatedSchedules = ScheduleExtractor.deduplicate(rawSchedules).sorted {
            if $0.startDate != $1.startDate {
                return $0.startDate < $1.startDate
            }
            if $0.priority != $1.priority {
                return $0.priority < $1.priority
            }
            return $0.confidence > $1.confidence
        }

        let previousSchedules = previousDigest?.scheduleItems ?? []
        let mergedSchedules = Self.mergeCalendarRecords(
            into: deduplicatedSchedules,
            existingCalendarMap: existingCalendarMap,
            referenceSchedules: previousSchedules
        )

        let scheduleSourceIDs = Set(mergedSchedules.map(\.sourceEmailID))
        let scheduleSubjects = Set(mergedSchedules.map { DigestSummarizer.normalizedSubject($0.sourceEmailSubject) })

        let syncedSummaries = mergedSummaries.map { summary in
            let hasSchedule = scheduleSourceIDs.contains(summary.id)
                || scheduleSubjects.contains(DigestSummarizer.normalizedSubject(summary.subject))
            return EmailSummaryItem(
                id: summary.id,
                subject: summary.subject,
                senderDisplay: summary.senderDisplay,
                receivedAt: summary.receivedAt,
                summary: summary.summary,
                priority: summary.priority,
                category: summary.category,
                hasSchedule: hasSchedule,
                isUnread: summary.isUnread,
                source: summary.source
            )
        }.sorted {
            if $0.priority != $1.priority {
                return $0.priority < $1.priority
            }
            return $0.receivedAt > $1.receivedAt
        }

        let activeSchedules = mergedSchedules.filter {
            !DigestStore.isScheduleIgnored($0, records: ignoredRecords)
        }

        let sortedEmails = emails.sorted { $0.receivedAt > $1.receivedAt }
        let unreadCount = emails.filter(\.isUnread).count
        let urgentCount = syncedSummaries.filter { $0.priority == .urgent }.count

        let shouldKeepPreviousText = (mode == .lazySync)
            && toProcess.isEmpty
            && previousDigest != nil
            && previousDigest?.dateKey == dateKey
            && activeSchedules.count == previousDigest?.scheduleItems.filter({ !DigestStore.isScheduleIgnored($0, records: ignoredRecords) }).count

        let headline: String
        let overviewSummary: String
        if shouldKeepPreviousText, let prev = previousDigest {
            headline = prev.headline
            overviewSummary = prev.overviewSummary
        } else {
            let synthesized = DigestSummarizer.synthesizeHeadlineAndOverview(
                totalEmails: emails.count,
                summaries: syncedSummaries,
                activeSchedules: activeSchedules,
                unreadCount: unreadCount
            )
            headline = synthesized.headline
            overviewSummary = synthesized.overviewSummary
        }

        let summaryUsedLLM = usedStamps.contains { $0.summaryEngine == .llm }
        let scheduleUsedLLM = usedStamps.contains { $0.scheduleEngine == .llm }
        let classificationUsedLLM = usedStamps.contains { $0.classificationEngine == .llm }

        let finalDigest = DailyDigest(
            dateKey: dateKey,
            generatedAt: Date(),
            headline: headline,
            overviewSummary: overviewSummary,
            totalEmailsToday: emails.count,
            unreadCount: unreadCount,
            urgentCount: urgentCount,
            emailSummaries: syncedSummaries,
            scheduleItems: mergedSchedules,
            emails: sortedEmails,
            usedLLM: summaryUsedLLM || scheduleUsedLLM || classificationUsedLLM,
            summaryUsedLLM: summaryUsedLLM,
            scheduleUsedLLM: scheduleUsedLLM,
            classificationUsedLLM: classificationUsedLLM,
            llmFallbackNote: fallbackNote
        )

        return DigestProcessOutcome(
            digest: finalDigest,
            updatedCache: updatedCache,
            newlyProcessedCount: toProcess.count,
            reusedCachedCount: reusedEmails.count,
            skippedWork: false
        )
    }

    // MARK: - Helpers

    private func analyzeBatch(
        emails: [EmailMessage],
        settings: AppSettings,
        referenceDate: Date
    ) async -> DailyDigest {
        let localSchedules = ScheduleExtractor().extractSchedules(from: emails, referenceDate: referenceDate)
        let localDigest = DigestSummarizer().buildDigest(
            emails: emails,
            scheduleItems: localSchedules,
            date: referenceDate,
            usedLLM: false
        )

        let wantSummaryLLM = settings.summaryEngine == .llm
        let wantScheduleLLM = settings.scheduleEngine == .llm
        let wantClassificationLLM = settings.classificationEngine == .llm
        let usesAnyLLM = wantSummaryLLM || wantScheduleLLM || wantClassificationLLM

        guard usesAnyLLM, !emails.isEmpty else {
            return localDigest
        }

        let apiKey = (KeychainStore.loadSecret(account: "llm_api_key")
            ?? KeychainStore.loadSecret(account: "openai_api_key")
            ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        guard !apiKey.isEmpty else {
            return Self.withFallbackNote(
                localDigest,
                note: "未配置 LLM API Key，已自动回退至本地智能引擎"
            )
        }

        let (analyzedDigest, fallbackNote) = await OpenAIClient().analyze(
            emails: emails,
            fallbackDigest: localDigest,
            config: settings.llmConfig,
            apiKey: apiKey,
            summaryWithLLM: wantSummaryLLM,
            scheduleWithLLM: wantScheduleLLM,
            classificationWithLLM: wantClassificationLLM,
            referenceDate: referenceDate
        )

        return DailyDigest(
            dateKey: analyzedDigest.dateKey,
            generatedAt: analyzedDigest.generatedAt,
            headline: analyzedDigest.headline,
            overviewSummary: analyzedDigest.overviewSummary,
            totalEmailsToday: analyzedDigest.totalEmailsToday,
            unreadCount: analyzedDigest.unreadCount,
            urgentCount: analyzedDigest.urgentCount,
            emailSummaries: analyzedDigest.emailSummaries,
            scheduleItems: analyzedDigest.scheduleItems,
            emails: analyzedDigest.emails,
            usedLLM: analyzedDigest.summaryUsedLLM || analyzedDigest.scheduleUsedLLM || analyzedDigest.classificationUsedLLM,
            summaryUsedLLM: analyzedDigest.summaryUsedLLM,
            scheduleUsedLLM: analyzedDigest.scheduleUsedLLM,
            classificationUsedLLM: analyzedDigest.classificationUsedLLM,
            llmFallbackNote: fallbackNote
        )
    }

    private static func refreshLightweightMetadata(
        digest: DailyDigest,
        emails: [EmailMessage],
        existingCalendarMap: [String: AddedCalendarRecord],
        ignoredRecords: [IgnoredScheduleRecord]
    ) -> DailyDigest {
        let emailsByID = Dictionary(emails.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let updatedSummaries = digest.emailSummaries.map { item in
            let liveEmail = emailsByID[item.id]
            return EmailSummaryItem(
                id: item.id,
                subject: item.subject,
                senderDisplay: item.senderDisplay,
                receivedAt: item.receivedAt,
                summary: item.summary,
                priority: item.priority,
                category: item.category,
                hasSchedule: item.hasSchedule,
                isUnread: liveEmail?.isUnread ?? item.isUnread,
                source: item.source
            )
        }

        let mergedSchedules = mergeCalendarRecords(
            into: digest.scheduleItems,
            existingCalendarMap: existingCalendarMap,
            referenceSchedules: []
        )

        let activeSchedules = mergedSchedules.filter {
            !DigestStore.isScheduleIgnored($0, records: ignoredRecords)
        }

        let unreadCount = emails.filter(\.isUnread).count
        let urgentCount = updatedSummaries.filter { $0.priority == .urgent }.count
        let sortedEmails = emails.sorted { $0.receivedAt > $1.receivedAt }

        // Keep LLM headline/overview if LLM generated them, otherwise refresh counts cleanly if active schedules changed
        let headline: String
        let overviewSummary: String
        if digest.summaryUsedLLM {
            headline = digest.headline
            overviewSummary = digest.overviewSummary
        } else {
            let synthesized = DigestSummarizer.synthesizeHeadlineAndOverview(
                totalEmails: emails.count,
                summaries: updatedSummaries,
                activeSchedules: activeSchedules,
                unreadCount: unreadCount
            )
            headline = synthesized.headline
            overviewSummary = synthesized.overviewSummary
        }

        return DailyDigest(
            dateKey: digest.dateKey,
            generatedAt: digest.generatedAt,
            headline: headline,
            overviewSummary: overviewSummary,
            totalEmailsToday: emails.count,
            unreadCount: unreadCount,
            urgentCount: urgentCount,
            emailSummaries: updatedSummaries,
            scheduleItems: mergedSchedules,
            emails: sortedEmails,
            usedLLM: digest.usedLLM,
            summaryUsedLLM: digest.summaryUsedLLM,
            scheduleUsedLLM: digest.scheduleUsedLLM,
            classificationUsedLLM: digest.classificationUsedLLM,
            llmFallbackNote: digest.llmFallbackNote
        )
    }

    private static func mergeCalendarRecords(
        into schedules: [ScheduleItem],
        existingCalendarMap: [String: AddedCalendarRecord],
        referenceSchedules: [ScheduleItem]
    ) -> [ScheduleItem] {
        schedules.map { item in
            let matchedRecord: AddedCalendarRecord?
            if let direct = existingCalendarMap[item.id] {
                matchedRecord = direct
            } else {
                let normTitle = ScheduleExtractor.normalizeForComparison(item.title)
                let matchingRef = referenceSchedules.first { ref in
                    guard existingCalendarMap[ref.id] != nil else { return false }
                    let timeDiff = abs(ref.startDate.timeIntervalSince(item.startDate))
                    guard timeDiff <= 15 * 60 else { return false }
                    let refNorm = ScheduleExtractor.normalizeForComparison(ref.title)
                    return refNorm == normTitle || refNorm.contains(normTitle) || normTitle.contains(refNorm)
                }
                matchedRecord = matchingRef.flatMap { existingCalendarMap[$0.id] }
            }

            guard let record = matchedRecord else {
                return item
            }

            return ScheduleItem(
                id: item.id,
                title: item.title,
                startDate: item.startDate,
                endDate: item.endDate,
                isAllDay: item.isAllDay,
                location: item.location,
                notes: item.notes,
                sourceEmailID: item.sourceEmailID,
                sourceEmailSubject: item.sourceEmailSubject,
                sourceSender: item.sourceSender,
                priority: item.priority,
                confidence: item.confidence,
                calendarEventIdentifier: record.eventIdentifier,
                addedCalendarName: record.calendarName
            )
        }
    }

    private static func withFallbackNote(_ digest: DailyDigest, note: String) -> DailyDigest {
        DailyDigest(
            dateKey: digest.dateKey,
            generatedAt: digest.generatedAt,
            headline: digest.headline,
            overviewSummary: digest.overviewSummary,
            totalEmailsToday: digest.totalEmailsToday,
            unreadCount: digest.unreadCount,
            urgentCount: digest.urgentCount,
            emailSummaries: digest.emailSummaries,
            scheduleItems: digest.scheduleItems,
            emails: digest.emails,
            usedLLM: false,
            summaryUsedLLM: false,
            scheduleUsedLLM: false,
            classificationUsedLLM: false,
            llmFallbackNote: note
        )
    }
}
