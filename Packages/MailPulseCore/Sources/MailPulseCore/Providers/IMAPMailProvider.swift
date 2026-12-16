import Foundation

public final class IMAPMailProvider: MailProviderProtocol, @unchecked Sendable {
    private let config: IMAPAccountConfig
    private let password: String

    public init(config: IMAPAccountConfig, password: String) {
        self.config = config
        self.password = password
    }

    public func fetchTodayEmails(
        referenceDate: Date = Date(),
        includeLast24Hours: Bool = false
    ) async throws -> [EmailMessage] {
        let client = IMAPClient(config: config, password: password)
        return try await client.fetchTodayEmails(
            referenceDate: referenceDate,
            includeLast24Hours: includeLast24Hours
        )
    }

    public static func testAccount(config: IMAPAccountConfig, password: String) async -> ConnectionTestResult {
        let overallStart = Date()

        async let imapOutcome: (ok: Bool, detail: String, latency: Int) = {
            let client = IMAPClient(config: config, password: password)
            do {
                let (count, ms) = try await client.testConnection()
                return (true, "连接成功（INBOX 共 \(count) 封邮件，\(ms) ms）", ms)
            } catch {
                return (false, error.localizedDescription, 0)
            }
        }()

        async let smtpOutcome: (ok: Bool, detail: String, latency: Int) = {
            let client = SMTPClient(config: config, password: password)
            do {
                let ms = try await client.testConnection()
                return (true, "连接并认证成功（\(ms) ms）", ms)
            } catch {
                return (false, error.localizedDescription, 0)
            }
        }()

        let (imapRes, smtpRes) = await (imapOutcome, smtpOutcome)
        let totalLatency = max(
            imapRes.latency,
            smtpRes.latency,
            max(1, Int(Date().timeIntervalSince(overallStart) * 1000))
        )

        return ConnectionTestResult(
            imapOK: imapRes.ok,
            imapDetail: imapRes.detail,
            smtpOK: smtpRes.ok,
            smtpDetail: smtpRes.detail,
            latencyMs: totalLatency
        )
    }
}
