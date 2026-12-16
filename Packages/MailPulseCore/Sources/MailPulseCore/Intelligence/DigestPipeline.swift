import Foundation

public final class DigestPipeline: Sendable {
    public init() {}

    public func process(
        emails: [EmailMessage],
        settings: AppSettings,
        existingCalendarMap: [String: AddedCalendarRecord],
        referenceDate: Date = Date()
    ) async -> DailyDigest {
        let localSchedules = ScheduleExtractor().extractSchedules(from: emails, referenceDate: referenceDate)
        let mergedLocalSchedules = Self.mergeCalendarRecords(
            into: localSchedules,
            existingCalendarMap: existingCalendarMap,
            referenceSchedules: []
        )

        let localDigest = DigestSummarizer().buildDigest(
            emails: emails,
            scheduleItems: mergedLocalSchedules,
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

        let mergedFinalSchedules = Self.mergeCalendarRecords(
            into: analyzedDigest.scheduleItems,
            existingCalendarMap: existingCalendarMap,
            referenceSchedules: localSchedules
        )

        let scheduleSourceIDs = Set(mergedFinalSchedules.map(\.sourceEmailID))
        let scheduleSubjects = Set(mergedFinalSchedules.map { DigestSummarizer.normalizedSubject($0.sourceEmailSubject) })
        let syncedSummaries = analyzedDigest.emailSummaries.map { summary in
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
        }

        return DailyDigest(
            dateKey: analyzedDigest.dateKey,
            generatedAt: analyzedDigest.generatedAt,
            headline: analyzedDigest.headline,
            overviewSummary: analyzedDigest.overviewSummary,
            totalEmailsToday: analyzedDigest.totalEmailsToday,
            unreadCount: analyzedDigest.unreadCount,
            urgentCount: analyzedDigest.urgentCount,
            emailSummaries: syncedSummaries,
            scheduleItems: mergedFinalSchedules,
            emails: analyzedDigest.emails,
            usedLLM: analyzedDigest.summaryUsedLLM || analyzedDigest.scheduleUsedLLM || analyzedDigest.classificationUsedLLM,
            summaryUsedLLM: analyzedDigest.summaryUsedLLM,
            scheduleUsedLLM: analyzedDigest.scheduleUsedLLM,
            classificationUsedLLM: analyzedDigest.classificationUsedLLM,
            llmFallbackNote: fallbackNote
        )
    }

    // MARK: - Helpers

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
