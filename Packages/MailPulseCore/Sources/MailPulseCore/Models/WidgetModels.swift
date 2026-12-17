import Foundation

public struct WidgetScheduleEntry: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var isAllDay: Bool
    public var location: String?
    public var sourceSender: String
    public var priority: MailPriority
    public var isAddedToCalendar: Bool

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        sourceSender: String,
        priority: MailPriority,
        isAddedToCalendar: Bool
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.location = location
        self.sourceSender = sourceSender
        self.priority = priority
        self.isAddedToCalendar = isAddedToCalendar
    }
}

public struct WidgetEmailEntry: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var subject: String
    public var senderDisplay: String
    public var summary: String
    public var receivedAt: Date
    public var priority: MailPriority
    public var category: MailCategory

    public init(
        id: String,
        subject: String,
        senderDisplay: String,
        summary: String,
        receivedAt: Date,
        priority: MailPriority,
        category: MailCategory
    ) {
        self.id = id
        self.subject = subject
        self.senderDisplay = senderDisplay
        self.summary = summary
        self.receivedAt = receivedAt
        self.priority = priority
        self.category = category
    }
}

public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public var updatedAt: Date
    public var dateKey: String
    public var headline: String
    public var overviewSummary: String
    public var totalEmailsToday: Int
    public var unreadCount: Int
    public var urgentCount: Int
    public var upcomingSchedules: [WidgetScheduleEntry]
    public var highlightEmails: [WidgetEmailEntry]
    public var isSampleData: Bool

    public init(
        updatedAt: Date,
        dateKey: String,
        headline: String,
        overviewSummary: String,
        totalEmailsToday: Int,
        unreadCount: Int,
        urgentCount: Int,
        upcomingSchedules: [WidgetScheduleEntry],
        highlightEmails: [WidgetEmailEntry],
        isSampleData: Bool
    ) {
        self.updatedAt = updatedAt
        self.dateKey = dateKey
        self.headline = headline
        self.overviewSummary = overviewSummary
        self.totalEmailsToday = totalEmailsToday
        self.unreadCount = unreadCount
        self.urgentCount = urgentCount
        self.upcomingSchedules = upcomingSchedules
        self.highlightEmails = highlightEmails
        self.isSampleData = isSampleData
    }

    public static var placeholder: WidgetSnapshot {
        let now = Date()
        let cal = Calendar.current
        let meetingStart = cal.date(byAdding: .hour, value: 2, to: now) ?? now
        let meetingEnd = cal.date(byAdding: .hour, value: 3, to: now) ?? now
        let deadlineStart = cal.date(byAdding: .hour, value: 5, to: now) ?? now
        let deadlineEnd = cal.date(byAdding: .minute, value: 330, to: now) ?? now

        return WidgetSnapshot(
            updatedAt: now,
            dateKey: DigestStore.dateKey(for: now),
            headline: "今日共有 4 封邮件，含 2 个待确认日程",
            overviewSummary: "包含 1 场项目评审会议、1 项今日截止确认及 1 份差旅审批通知，建议优先将会议加入系统日历。",
            totalEmailsToday: 4,
            unreadCount: 2,
            urgentCount: 1,
            upcomingSchedules: [
                WidgetScheduleEntry(
                    id: "sample-sched-1",
                    title: "项目阶段评审会议",
                    startDate: meetingStart,
                    endDate: meetingEnd,
                    isAllDay: false,
                    location: "腾讯会议 882-310-449",
                    sourceSender: "张敏",
                    priority: .urgent,
                    isAddedToCalendar: false
                ),
                WidgetScheduleEntry(
                    id: "sample-sched-2",
                    title: "提交本周研发周报截止",
                    startDate: deadlineStart,
                    endDate: deadlineEnd,
                    isAllDay: false,
                    location: nil,
                    sourceSender: "PMO 办公室",
                    priority: .important,
                    isAddedToCalendar: true
                )
            ],
            highlightEmails: [
                WidgetEmailEntry(
                    id: "sample-mail-1",
                    subject: "【紧急】今日项目评审会议安排与议程确认",
                    senderDisplay: "张敏",
                    summary: "请于今天参会并提前 10 分钟接入腾讯会议，重点汇报模块联调进度。",
                    receivedAt: now,
                    priority: .urgent,
                    category: .meeting
                ),
                WidgetEmailEntry(
                    id: "sample-mail-2",
                    subject: "差旅报销审批已通过，请核对行程单",
                    senderDisplay: "财务部",
                    summary: "下周出差机票与酒店预订已确认，相关行程单已附在邮件正文。",
                    receivedAt: now,
                    priority: .important,
                    category: .travel
                )
            ],
            isSampleData: true
        )
    }

    public static var empty: WidgetSnapshot {
        let now = Date()
        return WidgetSnapshot(
            updatedAt: now,
            dateKey: DigestStore.dateKey(for: now),
            headline: "等待同步今日邮件",
            overviewSummary: "打开 MailPulse 点击「同步邮件」即可自动整理今日收件箱与日程节点。",
            totalEmailsToday: 0,
            unreadCount: 0,
            urgentCount: 0,
            upcomingSchedules: [],
            highlightEmails: [],
            isSampleData: false
        )
    }

    public static func from(
        digest: DailyDigest,
        isSampleData: Bool = false,
        ignoredScheduleIDs: Set<String> = []
    ) -> WidgetSnapshot {
        let records = ignoredScheduleIDs.map { IgnoredScheduleRecord(scheduleID: $0) }
        return from(digest: digest, isSampleData: isSampleData, ignoredRecords: records)
    }

    public static func from(
        digest: DailyDigest,
        isSampleData: Bool = false,
        ignoredRecords: [IgnoredScheduleRecord]
    ) -> WidgetSnapshot {
        let sortedSchedules = digest.scheduleItems
            .filter { !DigestStore.isScheduleIgnored($0, records: ignoredRecords) }
            .sorted {
                if $0.startDate != $1.startDate {
                    return $0.startDate < $1.startDate
                }
                return $0.priority < $1.priority
            }
        let scheduleEntries = sortedSchedules.prefix(10).map { item in
            WidgetScheduleEntry(
                id: item.id,
                title: item.title,
                startDate: item.startDate,
                endDate: item.endDate,
                isAllDay: item.isAllDay,
                location: item.location,
                sourceSender: item.sourceSender,
                priority: item.priority,
                isAddedToCalendar: item.isAddedToCalendar
            )
        }

        let sortedEmails = digest.emailSummaries.sorted {
            if $0.priority != $1.priority {
                return $0.priority < $1.priority
            }
            return $0.receivedAt > $1.receivedAt
        }
        let emailEntries = sortedEmails.prefix(8).map { item in
            WidgetEmailEntry(
                id: item.id,
                subject: item.subject,
                senderDisplay: item.senderDisplay,
                summary: item.summary,
                receivedAt: item.receivedAt,
                priority: item.priority,
                category: item.category
            )
        }

        return WidgetSnapshot(
            updatedAt: digest.generatedAt,
            dateKey: digest.dateKey,
            headline: digest.headline,
            overviewSummary: digest.overviewSummary,
            totalEmailsToday: digest.totalEmailsToday,
            unreadCount: digest.unreadCount,
            urgentCount: digest.urgentCount,
            upcomingSchedules: scheduleEntries,
            highlightEmails: emailEntries,
            isSampleData: isSampleData
        )
    }
}
