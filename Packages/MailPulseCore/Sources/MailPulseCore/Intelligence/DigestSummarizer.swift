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

        let headline = Self.buildHeadline(
            total: emails.count,
            urgentCount: urgentCount,
            scheduleCount: sortedSchedules.count
        )
        let overview = Self.buildOverview(
            summaries: summaries,
            schedules: sortedSchedules,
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
            usedLLM: usedLLM
        )
    }

    // MARK: - Classification

    private static func classifyCategory(email: EmailMessage, schedules: [ScheduleItem]) -> MailCategory {
        let text = "\(email.subject) \(email.bodyPlainText)"

        let deadlineKeywords = ["截止", "DDL", "deadline", "due", "前提交", "逾期", "前完成"]
        if deadlineKeywords.contains(where: { text.range(of: $0, options: .caseInsensitive) != nil }) {
            return .deadline
        }

        let travelKeywords = ["航班", "机票", "高铁", "车次", "酒店", "值机", "登机", "行程", "flight", "itinerary", "boarding", "hotel"]
        if travelKeywords.contains(where: { text.range(of: $0, options: .caseInsensitive) != nil }) {
            return .travel
        }

        let approvalKeywords = ["审批", "报销", "预算", "付款", "发票", "签署", "合同", "approval", "approve", "reimburse", "invoice", "budget", "expense"]
        if approvalKeywords.contains(where: { text.range(of: $0, options: .caseInsensitive) != nil }) {
            return .approval
        }

        let meetingKeywords = ["会议", "评审", "周会", "研讨会", "座谈", "zoom", "teams", "腾讯会议", "飞书会议", "钉钉", "meeting", "review", "seminar", "workshop"]
        if meetingKeywords.contains(where: { text.range(of: $0, options: .caseInsensitive) != nil }) {
            return .meeting
        }

        let noticeKeywords = ["通知", "公告", "周报", "简报", "维护", "newsletter", "digest", "notice", "announcement", "maintenance"]
        if noticeKeywords.contains(where: { text.range(of: $0, options: .caseInsensitive) != nil }) {
            return .notice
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
        let text = "\(email.subject) \(email.bodyPlainText)"

        let urgentKeywords = ["紧急", "urgent", "ASAP", "立即", "马上", "务必", "今晚", "今日截止", "action required", "critical", "逾期"]
        if urgentKeywords.contains(where: { text.range(of: $0, options: .caseInsensitive) != nil })
            || schedules.contains(where: { $0.priority == .urgent })
        {
            return .urgent
        }

        if category == .deadline || category == .approval || category == .meeting || category == .travel || email.isFlagged || !schedules.isEmpty {
            return .important
        }

        return .normal
    }

    // MARK: - Summary Generation

    private static func buildEmailSummary(email: EmailMessage, schedules: [ScheduleItem]) -> String {
        let bodyLines = ScheduleExtractor.stripQuotedReply(email.bodyPlainText)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                guard !line.isEmpty else { return false }
                let lower = line.lowercased()
                let greetings = ["hi ", "hello", "dear ", "您好", "你好", "各位好", "大家好"]
                if line.count <= 16 && greetings.contains(where: { lower.hasPrefix($0) }) {
                    return false
                }
                return true
            }

        var coreSentence = bodyLines.first ?? email.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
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
            return "暂未获取到今日邮件，可点击刷新或载入示例邮件查看效果。"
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

    // MARK: - Formatting Helpers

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

    private static func normalizedSubject(_ subject: String) -> String {
        var result = subject.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["re:", "fwd:", "fw:", "回复：", "转发：", "回复:", "转发:"] {
            while result.hasPrefix(prefix) {
                result = String(result.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return result
    }
}
