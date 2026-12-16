import Foundation

public struct EmailMessage: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var accountID: String
    public var accountName: String
    public var source: MailSourceKind
    public var subject: String
    public var senderName: String
    public var senderAddress: String
    public var receivedAt: Date
    public var bodyPlainText: String
    public var snippet: String
    public var isUnread: Bool
    public var isFlagged: Bool
    public var mailboxName: String

    public init(
        id: String,
        accountID: String,
        accountName: String,
        source: MailSourceKind,
        subject: String,
        senderName: String,
        senderAddress: String,
        receivedAt: Date,
        bodyPlainText: String,
        snippet: String,
        isUnread: Bool,
        isFlagged: Bool,
        mailboxName: String
    ) {
        self.id = id
        self.accountID = accountID
        self.accountName = accountName
        self.source = source
        self.subject = subject
        self.senderName = senderName
        self.senderAddress = senderAddress
        self.receivedAt = receivedAt
        self.bodyPlainText = bodyPlainText
        self.snippet = snippet
        self.isUnread = isUnread
        self.isFlagged = isFlagged
        self.mailboxName = mailboxName
    }
}

public struct ScheduleItem: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String
    public var sourceEmailID: String
    public var sourceEmailSubject: String
    public var sourceSender: String
    public var priority: MailPriority
    public var confidence: Double
    public var calendarEventIdentifier: String?
    public var addedCalendarName: String?

    public var isAddedToCalendar: Bool {
        calendarEventIdentifier != nil
    }

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        notes: String = "",
        sourceEmailID: String,
        sourceEmailSubject: String,
        sourceSender: String,
        priority: MailPriority = .normal,
        confidence: Double = 0.8,
        calendarEventIdentifier: String? = nil,
        addedCalendarName: String? = nil
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.sourceEmailID = sourceEmailID
        self.sourceEmailSubject = sourceEmailSubject
        self.sourceSender = sourceSender
        self.priority = priority
        self.confidence = confidence
        self.calendarEventIdentifier = calendarEventIdentifier
        self.addedCalendarName = addedCalendarName
    }
}

public struct EmailSummaryItem: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var subject: String
    public var senderDisplay: String
    public var receivedAt: Date
    public var summary: String
    public var priority: MailPriority
    public var category: MailCategory
    public var hasSchedule: Bool
    public var isUnread: Bool
    public var source: MailSourceKind

    public init(
        id: String,
        subject: String,
        senderDisplay: String,
        receivedAt: Date,
        summary: String,
        priority: MailPriority,
        category: MailCategory,
        hasSchedule: Bool,
        isUnread: Bool,
        source: MailSourceKind
    ) {
        self.id = id
        self.subject = subject
        self.senderDisplay = senderDisplay
        self.receivedAt = receivedAt
        self.summary = summary
        self.priority = priority
        self.category = category
        self.hasSchedule = hasSchedule
        self.isUnread = isUnread
        self.source = source
    }
}

public struct DailyDigest: Codable, Sendable, Equatable {
    public var dateKey: String
    public var generatedAt: Date
    public var headline: String
    public var overviewSummary: String
    public var totalEmailsToday: Int
    public var unreadCount: Int
    public var urgentCount: Int
    public var emailSummaries: [EmailSummaryItem]
    public var scheduleItems: [ScheduleItem]
    public var emails: [EmailMessage]
    public var usedLLM: Bool
    public var summaryUsedLLM: Bool
    public var scheduleUsedLLM: Bool
    public var classificationUsedLLM: Bool
    public var llmFallbackNote: String?

    private enum CodingKeys: String, CodingKey {
        case dateKey
        case generatedAt
        case headline
        case overviewSummary
        case totalEmailsToday
        case unreadCount
        case urgentCount
        case emailSummaries
        case scheduleItems
        case emails
        case usedLLM
        case summaryUsedLLM
        case scheduleUsedLLM
        case classificationUsedLLM
        case llmFallbackNote
    }

    public init(
        dateKey: String,
        generatedAt: Date,
        headline: String,
        overviewSummary: String,
        totalEmailsToday: Int,
        unreadCount: Int,
        urgentCount: Int,
        emailSummaries: [EmailSummaryItem],
        scheduleItems: [ScheduleItem],
        emails: [EmailMessage],
        usedLLM: Bool,
        summaryUsedLLM: Bool = false,
        scheduleUsedLLM: Bool = false,
        classificationUsedLLM: Bool = false,
        llmFallbackNote: String? = nil
    ) {
        self.dateKey = dateKey
        self.generatedAt = generatedAt
        self.headline = headline
        self.overviewSummary = overviewSummary
        self.totalEmailsToday = totalEmailsToday
        self.unreadCount = unreadCount
        self.urgentCount = urgentCount
        self.emailSummaries = emailSummaries
        self.scheduleItems = scheduleItems
        self.emails = emails
        self.usedLLM = usedLLM
        self.summaryUsedLLM = summaryUsedLLM
        self.scheduleUsedLLM = scheduleUsedLLM
        self.classificationUsedLLM = classificationUsedLLM
        self.llmFallbackNote = llmFallbackNote
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.dateKey = try container.decode(String.self, forKey: .dateKey)
        self.generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        self.headline = try container.decode(String.self, forKey: .headline)
        self.overviewSummary = try container.decode(String.self, forKey: .overviewSummary)
        self.totalEmailsToday = try container.decode(Int.self, forKey: .totalEmailsToday)
        self.unreadCount = try container.decode(Int.self, forKey: .unreadCount)
        self.urgentCount = try container.decode(Int.self, forKey: .urgentCount)
        self.emailSummaries = try container.decode([EmailSummaryItem].self, forKey: .emailSummaries)
        self.scheduleItems = try container.decode([ScheduleItem].self, forKey: .scheduleItems)
        self.emails = try container.decode([EmailMessage].self, forKey: .emails)
        self.usedLLM = try container.decodeIfPresent(Bool.self, forKey: .usedLLM) ?? false
        self.summaryUsedLLM = try container.decodeIfPresent(Bool.self, forKey: .summaryUsedLLM) ?? false
        self.scheduleUsedLLM = try container.decodeIfPresent(Bool.self, forKey: .scheduleUsedLLM) ?? false
        self.classificationUsedLLM = try container.decodeIfPresent(Bool.self, forKey: .classificationUsedLLM) ?? false
        self.llmFallbackNote = try container.decodeIfPresent(String.self, forKey: .llmFallbackNote)
    }
}
