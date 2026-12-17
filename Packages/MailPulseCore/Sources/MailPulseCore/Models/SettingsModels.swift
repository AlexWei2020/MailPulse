import Foundation

public enum AnalysisEngineChoice: String, Codable, Sendable, CaseIterable, Identifiable {
    case local = "local"
    case llm = "llm"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .local:
            return "本地智能引擎"
        case .llm:
            return "大模型 (LLM API)"
        }
    }

    public var shortName: String {
        switch self {
        case .local:
            return "本地"
        case .llm:
            return "大模型"
        }
    }
}

public struct EmailEngineStamp: Codable, Sendable, Equatable {
    public var summaryEngine: AnalysisEngineChoice
    public var scheduleEngine: AnalysisEngineChoice
    public var classificationEngine: AnalysisEngineChoice
    public var llmModel: String

    public init(
        summaryEngine: AnalysisEngineChoice,
        scheduleEngine: AnalysisEngineChoice,
        classificationEngine: AnalysisEngineChoice,
        llmModel: String
    ) {
        self.summaryEngine = summaryEngine
        self.scheduleEngine = scheduleEngine
        self.classificationEngine = classificationEngine
        self.llmModel = llmModel
    }

    public static func from(settings: AppSettings) -> EmailEngineStamp {
        let model = settings.usesAnyLLMEngine
            ? settings.llmConfig.model.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        return EmailEngineStamp(
            summaryEngine: settings.summaryEngine,
            scheduleEngine: settings.scheduleEngine,
            classificationEngine: settings.classificationEngine,
            llmModel: model
        )
    }
}

public enum DigestProcessingMode: String, Sendable {
    case lazySync
    case lazyReprocess
    case forceFullRecompute
}

public struct CachedEmailAnalysis: Codable, Sendable, Equatable {
    public var emailID: String
    public var summaryItem: EmailSummaryItem
    public var schedules: [ScheduleItem]
    public var stamp: EmailEngineStamp
    public var analyzedAt: Date

    public init(
        emailID: String,
        summaryItem: EmailSummaryItem,
        schedules: [ScheduleItem],
        stamp: EmailEngineStamp,
        analyzedAt: Date = Date()
    ) {
        self.emailID = emailID
        self.summaryItem = summaryItem
        self.schedules = schedules
        self.stamp = stamp
        self.analyzedAt = analyzedAt
    }
}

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
    public var availableModels: [String]

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case baseURL
        case model
        case availableModels
    }

    public init(
        isEnabled: Bool = false,
        baseURL: String = "https://api.openai.com/v1",
        model: String = "gpt-4o-mini",
        availableModels: [String] = []
    ) {
        self.isEnabled = isEnabled
        self.baseURL = baseURL
        self.model = model
        self.availableModels = availableModels
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? "https://api.openai.com/v1"
        self.model = try container.decodeIfPresent(String.self, forKey: .model) ?? "gpt-4o-mini"
        self.availableModels = try container.decodeIfPresent([String].self, forKey: .availableModels) ?? []
    }
}

public struct LLMConnectionTestResult: Sendable, Equatable {
    public var isSuccess: Bool
    public var detail: String
    public var latencyMs: Int
    public var modelUsed: String

    public init(
        isSuccess: Bool,
        detail: String,
        latencyMs: Int,
        modelUsed: String
    ) {
        self.isSuccess = isSuccess
        self.detail = detail
        self.latencyMs = latencyMs
        self.modelUsed = modelUsed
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
    public var summaryEngine: AnalysisEngineChoice
    public var scheduleEngine: AnalysisEngineChoice
    public var classificationEngine: AnalysisEngineChoice
    public var keepRunningInMenuBar: Bool

    public var usesAnyLLMEngine: Bool {
        summaryEngine == .llm || scheduleEngine == .llm || classificationEngine == .llm
    }

    private enum CodingKeys: String, CodingKey {
        case enableAppleMail
        case appleMailAccountFilter
        case imapAccounts
        case refreshIntervalMinutes
        case defaultCalendarIdentifier
        case defaultReminderMinutesBefore
        case enableNotifications
        case llmConfig
        case includeLast24Hours
        case summaryEngine
        case scheduleEngine
        case classificationEngine
        case keepRunningInMenuBar
    }

    public init(
        enableAppleMail: Bool = true,
        appleMailAccountFilter: String = "",
        imapAccounts: [IMAPAccountConfig] = [],
        refreshIntervalMinutes: Int = 15,
        defaultCalendarIdentifier: String? = nil,
        defaultReminderMinutesBefore: Int = 15,
        enableNotifications: Bool = true,
        llmConfig: LLMConfig = LLMConfig(),
        includeLast24Hours: Bool = false,
        summaryEngine: AnalysisEngineChoice = .local,
        scheduleEngine: AnalysisEngineChoice = .local,
        classificationEngine: AnalysisEngineChoice = .local,
        keepRunningInMenuBar: Bool = true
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
        self.summaryEngine = summaryEngine
        self.scheduleEngine = scheduleEngine
        self.classificationEngine = classificationEngine
        self.keepRunningInMenuBar = keepRunningInMenuBar
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enableAppleMail = try container.decodeIfPresent(Bool.self, forKey: .enableAppleMail) ?? true
        self.appleMailAccountFilter = try container.decodeIfPresent(String.self, forKey: .appleMailAccountFilter) ?? ""
        self.imapAccounts = try container.decodeIfPresent([IMAPAccountConfig].self, forKey: .imapAccounts) ?? []
        self.refreshIntervalMinutes = try container.decodeIfPresent(Int.self, forKey: .refreshIntervalMinutes) ?? 15
        self.defaultCalendarIdentifier = try container.decodeIfPresent(String.self, forKey: .defaultCalendarIdentifier)
        self.defaultReminderMinutesBefore = try container.decodeIfPresent(Int.self, forKey: .defaultReminderMinutesBefore) ?? 15
        self.enableNotifications = try container.decodeIfPresent(Bool.self, forKey: .enableNotifications) ?? true
        self.llmConfig = try container.decodeIfPresent(LLMConfig.self, forKey: .llmConfig) ?? LLMConfig()
        self.includeLast24Hours = try container.decodeIfPresent(Bool.self, forKey: .includeLast24Hours) ?? false
        self.summaryEngine = try container.decodeIfPresent(AnalysisEngineChoice.self, forKey: .summaryEngine) ?? .local
        self.scheduleEngine = try container.decodeIfPresent(AnalysisEngineChoice.self, forKey: .scheduleEngine) ?? .local
        self.classificationEngine = try container.decodeIfPresent(AnalysisEngineChoice.self, forKey: .classificationEngine) ?? .local
        self.keepRunningInMenuBar = try container.decodeIfPresent(Bool.self, forKey: .keepRunningInMenuBar) ?? true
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
