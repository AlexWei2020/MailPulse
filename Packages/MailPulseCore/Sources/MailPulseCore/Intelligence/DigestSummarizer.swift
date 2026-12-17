import Foundation

public final class DigestSummarizer: Sendable {
    public init() {}

    public func buildDigest(
        emails: [EmailMessage],
        scheduleItems: [ScheduleItem],
        date: Date = Date(),
        usedLLM: Bool = false
    ) -> DailyDigest {
        let dateKey = Self.formatDateKey(date)

        var summaries: [EmailSummaryItem] = emails.map { email in
            let relatedSchedules = scheduleItems.filter { item in
                item.sourceEmailID == email.id
                    || Self.normalizedSubject(item.sourceEmailSubject) == Self.normalizedSubject(email.subject)
            }
            let category = Self.classifyCategory(email: email, schedules: relatedSchedules)
            let priority = Self.classifyPriority(email: email, category: category, schedules: relatedSchedules)
            let summaryText = Self.buildEmailSummary(email: email, schedules: relatedSchedules)
            let senderDisplay = email.senderName.isEmpty ? email.senderAddress : email.senderName

            return EmailSummaryItem(
                id: email.id,
                subject: email.subject,
                senderDisplay: senderDisplay,
                receivedAt: email.receivedAt,
                summary: summaryText,
                priority: priority,
                category: category,
                hasSchedule: !relatedSchedules.isEmpty,
                isUnread: email.isUnread,
                source: email.source
            )
        }

        summaries.sort {
            if $0.priority != $1.priority {
                return $0.priority < $1.priority
            }
            return $0.receivedAt > $1.receivedAt
        }

        let sortedSchedules = scheduleItems.sorted {
            if $0.startDate != $1.startDate {
                return $0.startDate < $1.startDate
            }
            return $0.priority < $1.priority
        }

        let sortedEmails = emails.sorted { $0.receivedAt > $1.receivedAt }
        let unreadCount = emails.filter(\.isUnread).count
        let urgentCount = summaries.filter { $0.priority == .urgent }.count

        let (headline, overview) = Self.synthesizeHeadlineAndOverview(
            totalEmails: emails.count,
            summaries: summaries,
            activeSchedules: sortedSchedules,
            unreadCount: unreadCount
        )

        return DailyDigest(
            dateKey: dateKey,
            generatedAt: Date(),
            headline: headline,
            overviewSummary: overview,
            totalEmailsToday: emails.count,
            unreadCount: unreadCount,
            urgentCount: urgentCount,
            emailSummaries: summaries,
            scheduleItems: sortedSchedules,
            emails: sortedEmails,
            usedLLM: usedLLM,
            summaryUsedLLM: false,
            scheduleUsedLLM: false,
            classificationUsedLLM: false,
            llmFallbackNote: nil
        )
    }

    // MARK: - Classification (Weighted Subject/Body + Word-Boundary + Noise Penalty)

    private static func classifyCategory(email: EmailMessage, schedules: [ScheduleItem]) -> MailCategory {
        let subject = email.subject
        let body = ScheduleExtractor.stripQuotedReply(email.bodyPlainText)

        if ScheduleExtractor.isNoiseEmail(subject: subject, body: body) {
            return .notice
        }

        let categoryKeywords: [(MailCategory, [String])] = [
            (.deadline, ["截止", "DDL", "deadline", "due", "前提交", "逾期", "前完成", "submit"]),
            (.travel, ["航班", "机票", "高铁", "车次", "酒店", "值机", "登机", "行程", "flight", "itinerary", "boarding", "hotel", "train"]),
            (.approval, ["审批", "报销", "预算", "付款", "发票", "签署", "合同", "approval", "approve", "reimburse", "invoice", "budget", "expense"]),
            (.meeting, ["会议", "评审", "周会", "研讨会", "座谈", "腾讯会议", "飞书会议", "钉钉", "meeting", "review", "seminar", "workshop", "zoom", "teams"]),
            (.notice, ["通知", "公告", "周报", "简报", "维护", "newsletter", "digest", "notice", "announcement", "maintenance"])
        ]

        var bestCategory: MailCategory?
        var bestScore = 0

        for (category, keywords) in categoryKeywords {
            var score = 0
            for kw in keywords {
                if matchesKeyword(subject, keyword: kw) {
                    score += 3
                } else if matchesKeyword(body, keyword: kw) {
                    score += 1
                }
            }
            if score > bestScore {
                bestScore = score
                bestCategory = category
            }
        }

        if let matched = bestCategory, bestScore > 0 {
            return matched
        }

        if !schedules.isEmpty {
            return .meeting
        }

        return .other
    }

    private static func classifyPriority(
        email: EmailMessage,
        category: MailCategory,
        schedules: [ScheduleItem]
    ) -> MailPriority {
        let subject = email.subject
        let body = ScheduleExtractor.stripQuotedReply(email.bodyPlainText)

        // Noise / promo / OTP / newsletter emails always stay normal
        if ScheduleExtractor.isNoiseEmail(subject: subject, body: body) {
            return .normal
        }

        let urgentKeywords = ["紧急", "urgent", "asap", "立即", "马上", "务必", "今晚", "今日截止", "action required", "critical", "逾期"]
        var urgentScore = 0
        for kw in urgentKeywords {
            if matchesKeyword(subject, keyword: kw) { urgentScore += 3 }
            if matchesKeyword(body, keyword: kw) { urgentScore += 2 }
        }
        if schedules.contains(where: { $0.priority == .urgent }) {
            urgentScore += 3
        }
        if urgentScore >= 3 {
            return .urgent
        }

        if category == .deadline || category == .approval || category == .meeting || category == .travel || email.isFlagged || !schedules.isEmpty {
            return .important
        }

        return .normal
    }

    // MARK: - Summary Generation

    private static func buildEmailSummary(email: EmailMessage, schedules: [ScheduleItem]) -> String {
        let candidates = ScheduleExtractor.stripQuotedReply(email.bodyPlainText)
            .components(separatedBy: CharacterSet.newlines.union(CharacterSet(charactersIn: "。；;")))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                guard line.count >= 4 else { return false }
                let lower = line.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                    return false
                }
                let greetings = ["hi ", "hello", "dear ", "您好", "你好", "各位好", "大家好", "各位同事", "各位老师"]
                if line.count <= 20 && greetings.contains(where: { lower.hasPrefix($0) }) {
                    return false
                }
                let signoffs = ["此致", "敬礼", "best regards", "regards,", "thanks,", "thank you", "--", "___"]
                if signoffs.contains(where: { lower.hasPrefix($0) }) {
                    return false
                }
                return true
            }

        let scored = candidates.map { sentence -> (String, Int) in
            var score = min(sentence.count, 40) / 10
            let highInfoCues = ["请", "截止", "时间", "地点", "会议", "评审", "审批", "起飞", "航班", "提交", "确认", "通知", "维护", "zoom", "deadline", "meeting", "review", "please"]
            for cue in highInfoCues where matchesKeyword(sentence, keyword: cue) {
                score += 3
            }
            if sentence.range(of: #"\d{1,2}[:：]\d{2}|\d+点|\d+月\d+日"#, options: .regularExpression) != nil {
                score += 3
            }
            return (sentence, score)
        }

        var coreSentence = scored.max(by: { $0.1 < $1.1 })?.0
            ?? email.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if coreSentence.isEmpty {
            coreSentence = email.subject
        }
        if coreSentence.count > 95 {
            coreSentence = String(coreSentence.prefix(94)) + "…"
        }

        if let firstSchedule = schedules.first {
            let timeStr = formatTime(firstSchedule.startDate, isAllDay: firstSchedule.isAllDay)
            if let location = firstSchedule.location, !location.isEmpty {
                return "\(coreSentence)（时间：\(timeStr)，地点：\(location)）"
            }
            return "\(coreSentence)（时间：\(timeStr)）"
        }

        return coreSentence
    }

    static func synthesizeHeadlineAndOverview(
        totalEmails: Int,
        summaries: [EmailSummaryItem],
        activeSchedules: [ScheduleItem],
        unreadCount: Int
    ) -> (headline: String, overviewSummary: String) {
        let urgentCount = summaries.filter { $0.priority == .urgent }.count
        let headline = buildHeadline(
            total: totalEmails,
            urgentCount: urgentCount,
            scheduleCount: activeSchedules.count
        )
        let overview = buildOverview(
            summaries: summaries,
            schedules: activeSchedules,
            unreadCount: unreadCount
        )
        return (headline, overview)
    }

    private static func buildHeadline(total: Int, urgentCount: Int, scheduleCount: Int) -> String {
        if total == 0 {
            return "今日暂无新邮件"
        }
        var parts = ["今日共 \(total) 封邮件"]
        if urgentCount > 0 {
            parts.append("\(urgentCount) 项紧急")
        }
        if scheduleCount > 0 {
            parts.append("\(scheduleCount) 个日程节点")
        }
        return parts.joined(separator: "，")
    }

    private static func buildOverview(
        summaries: [EmailSummaryItem],
        schedules: [ScheduleItem],
        unreadCount: Int
    ) -> String {
        if summaries.isEmpty {
            return "暂未获取到今日邮件，请点击「同步邮件」获取最新收件箱并自动整理。"
        }

        var sentences: [String] = []
        let urgentItems = summaries.filter { $0.priority == .urgent }
        if !urgentItems.isEmpty {
            let titles = urgentItems.prefix(2).map(\.subject).joined(separator: "、")
            sentences.append("紧急事项：\(titles)。")
        }

        if let nextSchedule = schedules.first {
            let timeStr = formatTime(nextSchedule.startDate, isAllDay: nextSchedule.isAllDay)
            sentences.append("近期日程：\(timeStr)「\(nextSchedule.title)」。")
        }

        if unreadCount > 0 {
            sentences.append("当前共有 \(unreadCount) 封未读邮件待处理。")
        } else {
            sentences.append("所有邮件均已查阅。")
        }

        return sentences.joined(separator: " ")
    }

    // MARK: - Formatting & Matching Helpers

    static func formatDateKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar.current
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func formatTime(_ date: Date, isAllDay: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = isAllDay ? "M月d日 全天" : "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    static func normalizedSubject(_ subject: String) -> String {
        var result = subject.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["re:", "fwd:", "fw:", "回复：", "转发：", "回复:", "转发:"] {
            while result.hasPrefix(prefix) {
                result = String(result.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return result
    }

    private static func matchesKeyword(_ text: String, keyword: String) -> Bool {
        let isASCIIWord = keyword.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == " " || $0 == "-") }
        if isASCIIWord {
            let escaped = NSRegularExpression.escapedPattern(for: keyword)
            return text.range(of: "(?i)\\b\(escaped)\\b", options: .regularExpression) != nil
        }
        return text.range(of: keyword, options: .caseInsensitive) != nil
    }
}
