import Foundation

public struct IMAPAccountConfig: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var displayName: String
    public var emailAddress: String
    public var username: String
    public var imapHost: String
    public var imapPort: Int
    public var imapUseTLS: Bool
    public var smtpHost: String
    public var smtpPort: Int
    public var smtpUseTLS: Bool
    public var isEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        displayName: String,
        emailAddress: String,
        username: String,
        imapHost: String,
        imapPort: Int = 993,
        imapUseTLS: Bool = true,
        smtpHost: String,
        smtpPort: Int = 465,
        smtpUseTLS: Bool = true,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.emailAddress = emailAddress
        self.username = username
        self.imapHost = imapHost
        self.imapPort = imapPort
        self.imapUseTLS = imapUseTLS
        self.smtpHost = smtpHost
        self.smtpPort = smtpPort
        self.smtpUseTLS = smtpUseTLS
        self.isEnabled = isEnabled
    }
}

public struct LLMConfig: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var baseURL: String
    public var model: String

    public init(
        isEnabled: Bool = false,
        baseURL: String = "https://api.openai.com/v1",
        model: String = "gpt-4o-mini"
    ) {
        self.isEnabled = isEnabled
        self.baseURL = baseURL
        self.model = model
    }
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var enableAppleMail: Bool
    public var appleMailAccountFilter: String
    public var imapAccounts: [IMAPAccountConfig]
    public var refreshIntervalMinutes: Int
    public var defaultCalendarIdentifier: String?
    public var defaultReminderMinutesBefore: Int
    public var enableNotifications: Bool
    public var llmConfig: LLMConfig
    public var includeLast24Hours: Bool

    public init(
        enableAppleMail: Bool = true,
        appleMailAccountFilter: String = "",
        imapAccounts: [IMAPAccountConfig] = [],
        refreshIntervalMinutes: Int = 15,
        defaultCalendarIdentifier: String? = nil,
        defaultReminderMinutesBefore: Int = 15,
        enableNotifications: Bool = true,
        llmConfig: LLMConfig = LLMConfig(),
        includeLast24Hours: Bool = false
    ) {
        self.enableAppleMail = enableAppleMail
        self.appleMailAccountFilter = appleMailAccountFilter
        self.imapAccounts = imapAccounts
        self.refreshIntervalMinutes = refreshIntervalMinutes
        self.defaultCalendarIdentifier = defaultCalendarIdentifier
        self.defaultReminderMinutesBefore = defaultReminderMinutesBefore
        self.enableNotifications = enableNotifications
        self.llmConfig = llmConfig
        self.includeLast24Hours = includeLast24Hours
    }

    public static var `default`: AppSettings {
        AppSettings()
    }
}

public struct AddedCalendarRecord: Codable, Sendable, Equatable {
    public var eventIdentifier: String
    public var calendarName: String
    public var addedAt: Date

    public init(
        eventIdentifier: String,
        calendarName: String,
        addedAt: Date = Date()
    ) {
        self.eventIdentifier = eventIdentifier
        self.calendarName = calendarName
        self.addedAt = addedAt
    }
}

public struct ConnectionTestResult: Sendable, Equatable {
    public var imapOK: Bool
    public var imapDetail: String
    public var smtpOK: Bool
    public var smtpDetail: String
    public var latencyMs: Int

    public init(
        imapOK: Bool,
        imapDetail: String,
        smtpOK: Bool,
        smtpDetail: String,
        latencyMs: Int
    ) {
        self.imapOK = imapOK
        self.imapDetail = imapDetail
        self.smtpOK = smtpOK
        self.smtpDetail = smtpDetail
        self.latencyMs = latencyMs
    }
}

public struct MailProviderPreset: Identifiable, Sendable {
    public var id: String
    public var name: String
    public var imapHost: String
    public var imapPort: Int
    public var imapUseTLS: Bool
    public var smtpHost: String
    public var smtpPort: Int
    public var smtpUseTLS: Bool
    public var note: String

    public init(
        id: String,
        name: String,
        imapHost: String,
        imapPort: Int,
        imapUseTLS: Bool,
        smtpHost: String,
        smtpPort: Int,
        smtpUseTLS: Bool,
        note: String
    ) {
        self.id = id
        self.name = name
        self.imapHost = imapHost
        self.imapPort = imapPort
        self.imapUseTLS = imapUseTLS
        self.smtpHost = smtpHost
        self.smtpPort = smtpPort
        self.smtpUseTLS = smtpUseTLS
        self.note = note
    }
}
