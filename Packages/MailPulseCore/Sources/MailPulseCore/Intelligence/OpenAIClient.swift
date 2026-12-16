import Foundation

public enum OpenAIClientError: LocalizedError, Sendable {
    case emptyAPIKey
    case invalidBaseURL
    case httpError(statusCode: Int, message: String)
    case networkError(String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .emptyAPIKey:
            return "请先填写 LLM API Key"
        case .invalidBaseURL:
            return "LLM API 地址无效，请检查 Base URL 格式"
        case .httpError(let statusCode, let message):
            if message.isEmpty {
                return "接口返回错误 (HTTP \(statusCode))"
            }
            return "接口返回错误 (HTTP \(statusCode))：\(message)"
        case .networkError(let reason):
            return "网络请求失败：\(reason)"
        case .emptyResponse:
            return "未从接口解析到可用模型列表"
        }
    }
}

public final class OpenAIClient: Sendable {
    public init() {}

    // MARK: - Fetch Models

    public func fetchModels(baseURL: String, apiKey: String) async throws -> [String] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw OpenAIClientError.emptyAPIKey
        }
        guard let url = Self.buildModelsURL(from: baseURL) else {
            throw OpenAIClientError.invalidBaseURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw OpenAIClientError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw OpenAIClientError.networkError("无效的 HTTP 响应")
        }

        guard (200..<300).contains(http.statusCode) else {
            let errMsg = Self.extractAPIErrorMessage(from: data)
            throw OpenAIClientError.httpError(statusCode: http.statusCode, message: errMsg)
        }

        let models = Self.parseModelsResponse(data)
        guard !models.isEmpty else {
            throw OpenAIClientError.emptyResponse
        }
        return models
    }

    // MARK: - Test Connection

    public func testConnection(config: LLMConfig, apiKey: String) async -> LLMConnectionTestResult {
        let effectiveModel = Self.resolvedModelName(config.model)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return LLMConnectionTestResult(
                isSuccess: false,
                detail: "请先填写 API Key",
                latencyMs: 0,
                modelUsed: effectiveModel
            )
        }
        guard let endpointURL = Self.buildChatCompletionsURL(from: config.baseURL) else {
            return LLMConnectionTestResult(
                isSuccess: false,
                detail: "Base URL 格式无效",
                latencyMs: 0,
                modelUsed: effectiveModel
            )
        }

        let requestBody: [String: Any] = [
            "model": effectiveModel,
            "max_tokens": 16,
            "temperature": 0,
            "messages": [
                ["role": "user", "content": "Reply OK"]
            ]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: requestBody, options: []) else {
            return LLMConnectionTestResult(
                isSuccess: false,
                detail: "请求构造失败",
                latencyMs: 0,
                modelUsed: effectiveModel
            )
        }

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let startTime = Date()
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let latencyMs = max(1, Int(Date().timeIntervalSince(startTime) * 1000))

            guard let http = response as? HTTPURLResponse else {
                return LLMConnectionTestResult(
                    isSuccess: false,
                    detail: "无效的服务器响应",
                    latencyMs: latencyMs,
                    modelUsed: effectiveModel
                )
            }

            guard (200..<300).contains(http.statusCode) else {
                let errMsg = Self.extractAPIErrorMessage(from: data)
                let detail = errMsg.isEmpty ? "HTTP \(http.statusCode)" : "HTTP \(http.statusCode): \(errMsg)"
                return LLMConnectionTestResult(
                    isSuccess: false,
                    detail: detail,
                    latencyMs: latencyMs,
                    modelUsed: effectiveModel
                )
            }

            if let reply = Self.extractChatReplyText(from: data), !reply.isEmpty {
                return LLMConnectionTestResult(
                    isSuccess: true,
                    detail: "连接成功，模型响应正常（\(reply.prefix(24))）",
                    latencyMs: latencyMs,
                    modelUsed: effectiveModel
                )
            }

            return LLMConnectionTestResult(
                isSuccess: true,
                detail: "连接成功 (HTTP \(http.statusCode))",
                latencyMs: latencyMs,
                modelUsed: effectiveModel
            )
        } catch {
            let latencyMs = max(1, Int(Date().timeIntervalSince(startTime) * 1000))
            return LLMConnectionTestResult(
                isSuccess: false,
                detail: "请求失败：\(error.localizedDescription)",
                latencyMs: latencyMs,
                modelUsed: effectiveModel
            )
        }
    }

    // MARK: - Full Digest Analysis

    public func analyze(
        emails: [EmailMessage],
        fallbackDigest: DailyDigest,
        config: LLMConfig,
        apiKey: String,
        summaryWithLLM: Bool,
        scheduleWithLLM: Bool,
        classificationWithLLM: Bool,
        referenceDate: Date = Date()
    ) async -> (digest: DailyDigest, fallbackNote: String?) {
        guard !emails.isEmpty else {
            return (fallbackDigest, nil)
        }
        guard summaryWithLLM || scheduleWithLLM || classificationWithLLM else {
            return (fallbackDigest, nil)
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return (fallbackDigest, "大模型调用失败（未配置 API Key），已自动回退至本地引擎")
        }
        guard let endpointURL = Self.buildChatCompletionsURL(from: config.baseURL) else {
            return (fallbackDigest, "大模型调用失败（Base URL 无效），已自动回退至本地引擎")
        }

        let effectiveModel = Self.resolvedModelName(config.model)
        let refFormatter = DateFormatter()
        refFormatter.locale = Locale(identifier: "en_US_POSIX")
        refFormatter.timeZone = TimeZone.current
        refFormatter.dateFormat = "yyyy-MM-dd HH:mm (EEEE)"
        let refString = refFormatter.string(from: referenceDate)
        let tzID = TimeZone.current.identifier

        let compactEmails: [[String: String]] = emails.prefix(25).map { email in
            [
                "id": email.id,
                "subject": email.subject,
                "sender": email.senderName.isEmpty ? email.senderAddress : email.senderName,
                "receivedAt": refFormatter.string(from: email.receivedAt),
                "body": String(email.bodyPlainText.prefix(2800))
            ]
        }

        guard let emailsJSONData = try? JSONSerialization.data(withJSONObject: compactEmails, options: []),
              let emailsJSONString = String(data: emailsJSONData, encoding: .utf8)
        else {
            return (fallbackDigest, "大模型调用失败（邮件序列化失败），已自动回退至本地引擎")
        }

        let systemPrompt = """
        You are MailPulse's executive email & schedule analysis assistant.
        Local reference datetime: \(refString)
        Local timezone: \(tzID)

        Carefully inspect BOTH subject AND full body text (including forwarded email content) of every email.
        Return ONLY valid JSON matching this schema:
        {
          "headline": "concise 1-line Chinese briefing",
          "overviewSummary": "2-3 sentence Chinese overview",
          "summaries": [
            {
              "id": "exact email id",
              "summary": "concise 1-2 sentence Chinese summary",
              "priority": "urgent | important | normal",
              "category": "meeting | deadline | travel | approval | notice | other"
            }
          ],
          "schedules": [
            {
              "sourceEmailID": "exact email id",
              "title": "concise specific milestone/meeting title",
              "startISO8601": "yyyy-MM-dd'T'HH:mm:ssZZZZZ or yyyy-MM-dd for all-day",
              "endISO8601": "yyyy-MM-dd'T'HH:mm:ssZZZZZ or yyyy-MM-dd for all-day",
              "isAllDay": false,
              "location": "room or meeting URL or null",
              "notes": "brief context",
              "priority": "urgent | important | normal"
            }
          ]
        }

        CRITICAL RULES FOR `schedules`:
        1. Examine the entire body text (including forwarded sections) for important dates, deadlines, meetings, flights/travel, exams, interviews, or appointments.
        2. NEVER emit schedules for emails without real actionable events/deadlines/meetings/travel/appointments (skip marketing promos, OTP/verification codes, newsletters, payment/delivery receipts, email metadata/sent timestamps, copyright dates, and signature dates).
        3. Resolve relative dates ("今天", "明天", "下周一", "this Friday") using the local reference datetime and email receivedAt.
        4. If an email has multiple distinct milestones/dates in the body, create separate schedule objects with distinct concise titles.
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
            return (fallbackDigest, "大模型调用失败（请求构造异常），已自动回退至本地引擎")
        }

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            return (fallbackDigest, "大模型调用失败（\(error.localizedDescription)），已自动回退至本地引擎")
        }

        guard let http = response as? HTTPURLResponse else {
            return (fallbackDigest, "大模型调用失败（无效响应），已自动回退至本地引擎")
        }

        guard (200..<300).contains(http.statusCode), !data.isEmpty else {
            let errMsg = Self.extractAPIErrorMessage(from: data)
            let reason = errMsg.isEmpty ? "HTTP \(http.statusCode)" : "HTTP \(http.statusCode) \(errMsg)"
            return (fallbackDigest, "大模型调用失败（\(reason)），已自动回退至本地引擎")
        }

        guard let analyzed = Self.parseAndApplyAnalyzeResponse(
            data,
            emails: emails,
            fallback: fallbackDigest,
            summaryWithLLM: summaryWithLLM,
            scheduleWithLLM: scheduleWithLLM,
            classificationWithLLM: classificationWithLLM,
            referenceDate: referenceDate
        ) else {
            return (fallbackDigest, "大模型调用失败（返回 JSON 格式异常），已自动回退至本地引擎")
        }

        return (analyzed, nil)
    }

    // MARK: - Compatibility Wrapper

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
        let result = await analyze(
            emails: emails,
            fallbackDigest: fallbackDigest,
            config: config,
            apiKey: trimmedKey,
            summaryWithLLM: true,
            scheduleWithLLM: false,
            classificationWithLLM: true
        )
        return result.digest
    }

    // MARK: - Internal URL & JSON Helpers

    static func buildModelsURL(from baseURL: String) -> URL? {
        guard var trimmed = normalizeBaseURLString(baseURL) else { return nil }
        if trimmed.hasSuffix("/chat/completions") {
            trimmed = String(trimmed.dropLast("/chat/completions".count))
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if !trimmed.hasSuffix("/models") {
            trimmed += "/models"
        }
        return validatedHTTPURL(trimmed)
    }

    static func buildChatCompletionsURL(from baseURL: String) -> URL? {
        guard var trimmed = normalizeBaseURLString(baseURL) else { return nil }
        if !trimmed.hasSuffix("/chat/completions") {
            trimmed += "/chat/completions"
        }
        return validatedHTTPURL(trimmed)
    }

    static func parseModelsResponse(_ data: Data) -> [String] {
        struct DataModelsPayload: Decodable {
            struct ModelEntry: Decodable { let id: String }
            let data: [ModelEntry]?
            let models: [ModelEntry]?
        }

        var ids: [String] = []
        if let decoded = try? JSONDecoder().decode(DataModelsPayload.self, from: data) {
            if let list = decoded.data {
                ids.append(contentsOf: list.map(\.id))
            }
            if let list = decoded.models {
                ids.append(contentsOf: list.map(\.id))
            }
        }
        if ids.isEmpty, let plainArray = try? JSONDecoder().decode([String].self, from: data) {
            ids.append(contentsOf: plainArray)
        }

        let cleaned = Set(ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        return cleaned.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func parseAndApplyAnalyzeResponse(
        _ data: Data,
        emails: [EmailMessage],
        fallback: DailyDigest,
        summaryWithLLM: Bool,
        scheduleWithLLM: Bool,
        classificationWithLLM: Bool,
        referenceDate: Date = Date()
    ) -> DailyDigest? {
        guard let rawContent = extractChatReplyText(from: data) else {
            return nil
        }

        struct LLMPayload: Decodable {
            struct SummaryUpdate: Decodable {
                let id: String
                let summary: String?
                let priority: String?
                let category: String?
            }
            struct ScheduleEntry: Decodable {
                let sourceEmailID: String?
                let title: String?
                let startISO8601: String?
                let endISO8601: String?
                let isAllDay: Bool?
                let location: String?
                let notes: String?
                let priority: String?
            }
            let headline: String?
            let overviewSummary: String?
            let summaries: [SummaryUpdate]?
            let schedules: [ScheduleEntry]?
        }

        let cleanedJSON = stripMarkdownCodeFence(rawContent)
        guard let payloadData = cleanedJSON.data(using: .utf8),
              let payload = try? JSONDecoder().decode(LLMPayload.self, from: payloadData)
        else {
            return nil
        }

        let hasAnyPayload = payload.headline != nil
            || payload.overviewSummary != nil
            || payload.summaries != nil
            || payload.schedules != nil
        guard hasAnyPayload else {
            return nil
        }

        // 1. Apply Schedules if requested and `schedules` key is present
        var finalSchedules = fallback.scheduleItems
        var appliedScheduleLLM = false
        if scheduleWithLLM, let llmSchedules = payload.schedules {
            let emailsByID = Dictionary(emails.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var parsed: [ScheduleItem] = []
            for entry in llmSchedules {
                guard let rawTitle = entry.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawTitle.isEmpty,
                      let startStr = entry.startISO8601?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let startDate = parseFlexibleDate(startStr)
                else { continue }

                let isAllDay = entry.isAllDay ?? (startStr.count <= 10)
                let endDate: Date
                if let endStr = entry.endISO8601?.trimmingCharacters(in: .whitespacesAndNewlines),
                   let parsedEnd = parseFlexibleDate(endStr),
                   parsedEnd > startDate
                {
                    endDate = parsedEnd
                } else if isAllDay {
                    endDate = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: startDate))
                        ?? startDate.addingTimeInterval(86400)
                } else {
                    endDate = startDate.addingTimeInterval(3600)
                }

                let sourceEmail = entry.sourceEmailID.flatMap { emailsByID[$0] } ?? emails.first
                let sourceID = sourceEmail?.id ?? entry.sourceEmailID ?? "llm-schedule"
                let sourceSubject = sourceEmail?.subject ?? rawTitle
                let sourceSender = sourceEmail.map { $0.senderName.isEmpty ? $0.senderAddress : $0.senderName } ?? "邮件日程"
                let priority = entry.priority.flatMap { MailPriority(rawValue: $0.lowercased()) } ?? .important
                let id = ScheduleExtractor.deterministicID(title: rawTitle, startDate: startDate)
                let cleanedLoc = entry.location?.trimmingCharacters(in: .whitespacesAndNewlines)

                parsed.append(ScheduleItem(
                    id: id,
                    title: rawTitle,
                    startDate: startDate,
                    endDate: endDate,
                    isAllDay: isAllDay,
                    location: (cleanedLoc?.isEmpty == false) ? cleanedLoc : nil,
                    notes: entry.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    sourceEmailID: sourceID,
                    sourceEmailSubject: sourceSubject,
                    sourceSender: sourceSender,
                    priority: priority,
                    confidence: 0.92,
                    calendarEventIdentifier: nil,
                    addedCalendarName: nil
                ))
            }

            finalSchedules = ScheduleExtractor.deduplicate(parsed).sorted {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                return $0.priority < $1.priority
            }
            appliedScheduleLLM = true
        }

        // 2. Apply Summaries & Classification
        let updatesByID = Dictionary(
            (payload.summaries ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let scheduleSourceIDs = Set(finalSchedules.map(\.sourceEmailID))
        let scheduleSubjects = Set(finalSchedules.map { DigestSummarizer.normalizedSubject($0.sourceEmailSubject) })

        var appliedSummaryLLM = false
        var appliedClassificationLLM = false

        let updatedSummaries: [EmailSummaryItem] = fallback.emailSummaries.map { item in
            let upd = updatesByID[item.id]
            let newSummary = summaryWithLLM ? upd?.summary?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            if let s = newSummary, !s.isEmpty { appliedSummaryLLM = true }

            let newPriority = classificationWithLLM ? upd?.priority.flatMap { MailPriority(rawValue: $0.lowercased()) } : nil
            let newCategory = classificationWithLLM ? upd?.category.flatMap { MailCategory(rawValue: $0.lowercased()) } : nil
            if newPriority != nil || newCategory != nil { appliedClassificationLLM = true }

            let hasSchedule = scheduleSourceIDs.contains(item.id)
                || scheduleSubjects.contains(DigestSummarizer.normalizedSubject(item.subject))

            return EmailSummaryItem(
                id: item.id,
                subject: item.subject,
                senderDisplay: item.senderDisplay,
                receivedAt: item.receivedAt,
                summary: (newSummary?.isEmpty == false) ? newSummary! : item.summary,
                priority: newPriority ?? item.priority,
                category: newCategory ?? item.category,
                hasSchedule: hasSchedule,
                isUnread: item.isUnread,
                source: item.source
            )
        }.sorted {
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return $0.receivedAt > $1.receivedAt
        }

        let newHeadline = summaryWithLLM ? payload.headline?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let newOverview = summaryWithLLM ? payload.overviewSummary?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        if (newHeadline?.isEmpty == false) || (newOverview?.isEmpty == false) {
            appliedSummaryLLM = true
        }

        let anyLLM = appliedSummaryLLM || appliedScheduleLLM || appliedClassificationLLM
        guard anyLLM else { return nil }

        return DailyDigest(
            dateKey: fallback.dateKey,
            generatedAt: Date(),
            headline: (newHeadline?.isEmpty == false) ? newHeadline! : fallback.headline,
            overviewSummary: (newOverview?.isEmpty == false) ? newOverview! : fallback.overviewSummary,
            totalEmailsToday: fallback.totalEmailsToday,
            unreadCount: fallback.unreadCount,
            urgentCount: updatedSummaries.filter { $0.priority == .urgent }.count,
            emailSummaries: updatedSummaries,
            scheduleItems: finalSchedules,
            emails: fallback.emails,
            usedLLM: anyLLM,
            summaryUsedLLM: appliedSummaryLLM,
            scheduleUsedLLM: appliedScheduleLLM,
            classificationUsedLLM: appliedClassificationLLM,
            llmFallbackNote: nil
        )
    }

    static func mergeResponseData(_ data: Data, into fallback: DailyDigest) -> DailyDigest? {
        parseAndApplyAnalyzeResponse(
            data,
            emails: fallback.emails,
            fallback: fallback,
            summaryWithLLM: true,
            scheduleWithLLM: false,
            classificationWithLLM: true
        )
    }

    // MARK: - Private Utilities

    private static func resolvedModelName(_ model: String) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "gpt-4o-mini" : trimmed
    }

    private static func normalizeBaseURLString(_ baseURL: String) -> String? {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    private static func validatedHTTPURL(_ string: String) -> URL? {
        guard let url = URL(string: string),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil
        else {
            return nil
        }
        return url
    }

    private static func extractChatReplyText(from data: Data) -> String? {
        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                }
                let message: Message
            }
            let choices: [Choice]
        }
        guard let decoded = try? JSONDecoder().decode(ChatResponse.self, from: data) else {
            return nil
        }
        return decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractAPIErrorMessage(from data: Data) -> String {
        struct ErrorEnvelope: Decodable {
            struct Detail: Decodable {
                let message: String?
            }
            let error: Detail?
            let message: String?
        }
        if let decoded = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
            return decoded.error?.message ?? decoded.message ?? ""
        }
        return ""
    }

    private static func parseFlexibleDate(_ raw: String) -> Date? {
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: raw) { return d }

        let isoStd = ISO8601DateFormatter()
        isoStd.formatOptions = [.withInternetDateTime]
        if let d = isoStd.date(from: raw) { return d }

        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd"
        ]
        for format in formats {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = TimeZone.current
            fmt.dateFormat = format
            if let d = fmt.date(from: raw) {
                return d
            }
        }
        return nil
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
