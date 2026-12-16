import Foundation

public protocol MailProviderProtocol: Sendable {
    func fetchTodayEmails(referenceDate: Date, includeLast24Hours: Bool) async throws -> [EmailMessage]
}

public extension MailProviderProtocol {
    func fetchTodayEmails(referenceDate: Date = Date(), includeLast24Hours: Bool = false) async throws -> [EmailMessage] {
        try await fetchTodayEmails(referenceDate: referenceDate, includeLast24Hours: includeLast24Hours)
    }
}
