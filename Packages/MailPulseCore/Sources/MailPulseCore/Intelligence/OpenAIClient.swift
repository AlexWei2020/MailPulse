import Foundation

public final class OpenAIClient: Sendable {
    public init() {}

    public func enhanceDigest(
        emails: [EmailMessage],
        fallbackDigest: DailyDigest,
        config: LLMConfig,
        apiKey: String
    ) async throws -> DailyDigest {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard config.isEnabled, !trimmedKey.isEmpty, !emails.isEmpty else {
            return fallbackDigest
        }

        guard let endpointURL = Self.buildChatCompletionsURL(from: config.baseURL) else {
            return fallbackDigest
        }

        let modelName = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = modelName.isEmpty ? "gpt-4o-mini" : modelName

        let compactEmails: [[String: String]] = emails.prefix(20).map { email in
            [
                "id": email.id,
                "subject": email.subject,
                "sender": email.senderName.isEmpty ? email.senderAddress : email.senderName,
                "body": String(email.bodyPlainText.prefix(500))
            ]
        }

        guard let emailsJSONData = try? JSONSerialization.data(withJSONObject: compactEmails, options: []),
              let emailsJSONString = String(data: emailsJSONData, encoding: .utf8)
        else {
            return fallbackDigest
        }

        let systemPrompt = """
        You are MailPulse's executive email briefing assistant. Summarize today's emails concisely in Chinese (preserving English proper nouns/links).
        Return ONLY valid JSON with this exact schema:
        {
          "headline": "string (concise 1-line Chinese briefing)",
          "overviewSummary": "string (2-3 sentence Chinese overview)",
          "summaries": [
            {
              "id": "matching email id",
              "summary": "concise 1-2 sentence Chinese summary",
              "priority": "urgent | important | normal",
              "category": "meeting | deadline | travel | approval | notice | other"
            }
          ]
        }
        """

        let requestBody: [String: Any] = [
            "model": effectiveModel,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": "Emails:\n\(emailsJSONString)"]
            ]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: requestBody, options: []) else {
            return fallbackDigest
        }

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            return fallbackDigest
        }

        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode),
              !data.isEmpty
        else {
            return fallbackDigest
        }

        return Self.mergeResponseData(data, into: fallbackDigest) ?? fallbackDigest
    }

    // MARK: - Helpers

    static func buildChatCompletionsURL(from baseURL: String) -> URL? {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if !trimmed.hasSuffix("/chat/completions") {
            trimmed += "/chat/completions"
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil
        else {
            return nil
        }
        return url
    }

    static func mergeResponseData(_ data: Data, into fallback: DailyDigest) -> DailyDigest? {
        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                }
                let message: Message
            }
            let choices: [Choice]
        }

        struct LLMPayload: Decodable {
            struct SummaryUpdate: Decodable {
                let id: String
                let summary: String?
                let priority: String?
                let category: String?
            }
            let headline: String?
            let overviewSummary: String?
            let summaries: [SummaryUpdate]?
        }

        guard let chatResp = try? JSONDecoder().decode(ChatResponse.self, from: data),
              let rawContent = chatResp.choices.first?.message.content
        else {
            return nil
        }

        let cleanedJSON = stripMarkdownCodeFence(rawContent)
        guard let payloadData = cleanedJSON.data(using: .utf8),
              let payload = try? JSONDecoder().decode(LLMPayload.self, from: payloadData)
        else {
            return nil
        }

        let updatesByID = Dictionary(
            (payload.summaries ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let updatedSummaries: [EmailSummaryItem] = fallback.emailSummaries.map { item in
            guard let upd = updatesByID[item.id] else { return item }
            let newSummary = upd.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
            let newPriority = upd.priority.flatMap { MailPriority(rawValue: $0.lowercased()) }
            let newCategory = upd.category.flatMap { MailCategory(rawValue: $0.lowercased()) }

            return EmailSummaryItem(
                id: item.id,
                subject: item.subject,
                senderDisplay: item.senderDisplay,
                receivedAt: item.receivedAt,
                summary: (newSummary?.isEmpty == false) ? newSummary! : item.summary,
                priority: newPriority ?? item.priority,
                category: newCategory ?? item.category,
                hasSchedule: item.hasSchedule,
                isUnread: item.isUnread,
                source: item.source
            )
        }.sorted {
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return $0.receivedAt > $1.receivedAt
        }

        let newHeadline = payload.headline?.trimmingCharacters(in: .whitespacesAndNewlines)
        let newOverview = payload.overviewSummary?.trimmingCharacters(in: .whitespacesAndNewlines)

        let hasAnyChange = (newHeadline?.isEmpty == false)
            || (newOverview?.isEmpty == false)
            || !updatesByID.isEmpty
        guard hasAnyChange else { return nil }

        return DailyDigest(
            dateKey: fallback.dateKey,
            generatedAt: Date(),
            headline: (newHeadline?.isEmpty == false) ? newHeadline! : fallback.headline,
            overviewSummary: (newOverview?.isEmpty == false) ? newOverview! : fallback.overviewSummary,
            totalEmailsToday: fallback.totalEmailsToday,
            unreadCount: fallback.unreadCount,
            urgentCount: updatedSummaries.filter { $0.priority == .urgent }.count,
            emailSummaries: updatedSummaries,
            scheduleItems: fallback.scheduleItems,
            emails: fallback.emails,
            usedLLM: true
        )
    }

    private static func stripMarkdownCodeFence(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let firstNewline = s.firstIndex(of: "\n") {
                s = String(s[s.index(after: firstNewline)...])
            }
            if s.hasSuffix("```") {
                s = String(s.dropLast(3))
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
