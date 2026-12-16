import Foundation

public enum MailSourceKind: String, Codable, Sendable, CaseIterable {
    case appleMail
    case imapSMTP

    public var displayName: String {
        switch self {
        case .appleMail:
            return "Apple Mail"
        case .imapSMTP:
            return "IMAP / SMTP"
        }
    }
}

public enum MailPriority: String, Codable, Sendable, CaseIterable, Comparable {
    case urgent
    case important
    case normal

    public var sortRank: Int {
        switch self {
        case .urgent:
            return 0
        case .important:
            return 1
        case .normal:
            return 2
        }
    }

    public static func < (lhs: MailPriority, rhs: MailPriority) -> Bool {
        lhs.sortRank < rhs.sortRank
    }

    public var displayName: String {
        switch self {
        case .urgent:
            return "紧急"
        case .important:
            return "重要"
        case .normal:
            return "普通"
        }
    }
}

public enum MailCategory: String, Codable, Sendable, CaseIterable {
    case meeting
    case deadline
    case travel
    case approval
    case notice
    case other

    public var displayName: String {
        switch self {
        case .meeting:
            return "会议"
        case .deadline:
            return "截止"
        case .travel:
            return "行程"
        case .approval:
            return "审批"
        case .notice:
            return "通知"
        case .other:
            return "其他"
        }
    }

    public var symbolName: String {
        switch self {
        case .meeting:
            return "video.fill"
        case .deadline:
            return "clock.badge.exclamationmark"
        case .travel:
            return "airplane"
        case .approval:
            return "checkmark.seal"
        case .notice:
            return "bell.fill"
        case .other:
            return "envelope.fill"
        }
    }
}
