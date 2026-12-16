import Foundation

public final class IMAPClient: @unchecked Sendable {
    public struct FetchedRecord: Sendable {
        public let metadataLine: String
        public let rawMessage: Data

        public init(metadataLine: String, rawMessage: Data) {
            self.metadataLine = metadataLine
            self.rawMessage = rawMessage
        }
    }

    private let config: IMAPAccountConfig
    private let password: String

    public init(config: IMAPAccountConfig, password: String) {
        self.config = config
        self.password = password
    }

    public func testConnection() async throws -> (messageCount: Int, latencyMs: Int) {
        let start = Date()
        let session = NetworkSession()
        defer { session.close() }

        try await connectAndAuthenticate(session: session)
        let selectResponse = try await sendCommand(session: session, tag: "A003", command: #"SELECT "INBOX""#)
        let messageCount = Self.parseSelectMessageCount(selectResponse.lines)
        _ = try? await sendCommand(session: session, tag: "A004", command: "LOGOUT")

        let elapsedMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
        return (messageCount, elapsedMs)
    }

    public func fetchTodayEmails(
        referenceDate: Date = Date(),
        includeLast24Hours: Bool = false
    ) async throws -> [EmailMessage] {
        let session = NetworkSession()
        defer { session.close() }

        try await connectAndAuthenticate(session: session)
        _ = try await sendCommand(session: session, tag: "A003", command: #"SELECT "INBOX""#)

        let calendar = Calendar.current
        // Search 1 day earlier to account for server vs local timezone differences; exact filtering happens below.
        let searchAnchor = calendar.date(byAdding: .day, value: -1, to: referenceDate) ?? referenceDate
        let searchDateStr = Self.formatIMAPSearchDate(searchAnchor)
        let searchResp = try await sendCommand(session: session, tag: "A004", command: "SEARCH SINCE \(searchDateStr)")

        let sequenceNumbers = Self.parseSearchResponse(searchResp.lines)
        guard !sequenceNumbers.isEmpty else {
            _ = try? await sendCommand(session: session, tag: "A005", command: "LOGOUT")
            return []
        }

        let targetSeqs = Array(sequenceNumbers.suffix(60))
        let seqSet = targetSeqs.map(String.init).joined(separator: ",")
        let fetchResp = try await sendCommand(
            session: session,
            tag: "A005",
            command: "FETCH \(seqSet) (UID FLAGS INTERNALDATE BODY.PEEK[])",
            timeout: 45
        )
        _ = try? await sendCommand(session: session, tag: "A006", command: "LOGOUT")

        let lowerBound = referenceDate.addingTimeInterval(-24 * 3600)
        let upperBound = referenceDate.addingTimeInterval(3600)

        var emails: [EmailMessage] = []
        for record in fetchResp.records {
            guard let msg = Self.parseFetchedRecord(record, config: config) else { continue }
            if includeLast24Hours {
                guard msg.receivedAt >= lowerBound && msg.receivedAt <= upperBound else { continue }
            } else {
                guard calendar.isDate(msg.receivedAt, inSameDayAs: referenceDate) else { continue }
            }
            emails.append(msg)
        }

        return emails.sorted { $0.receivedAt > $1.receivedAt }
    }

    // MARK: - Connection & Command Execution

    private func connectAndAuthenticate(session: NetworkSession) async throws {
        let useImplicitTLS = config.imapUseTLS && config.imapPort != 143
        if config.imapUseTLS && config.imapPort == 143 {
            // Support STARTTLS on port 143 via URLSessionStreamTask
            session.connectStreamForSTARTTLS(host: config.imapHost, port: config.imapPort)
            let greeting = try await session.readLine()
            guard greeting.hasPrefix("*") else {
                throw MailNetworkError.protocolError("IMAP 握手异常：\(greeting)")
            }
            _ = try await sendCommand(session: session, tag: "A000", command: "STARTTLS")
            session.upgradeToTLS()
        } else {
            try await session.connect(host: config.imapHost, port: config.imapPort, useTLS: useImplicitTLS)
            let greeting = try await session.readLine()
            guard greeting.hasPrefix("*") else {
                throw MailNetworkError.protocolError("IMAP 握手异常：\(greeting)")
            }
        }

        let loginUser = config.username.isEmpty ? config.emailAddress : config.username
        let escapedUser = Self.escapeIMAPString(loginUser)
        let escapedPass = Self.escapeIMAPString(password)
        do {
            _ = try await sendCommand(session: session, tag: "A001", command: #"LOGIN "\#(escapedUser)" "\#(escapedPass)""#)
        } catch let error as MailNetworkError {
            throw error
        } catch {
            throw MailNetworkError.authenticationFailed(error.localizedDescription)
        }

        // NetEase (163/126/yeah) requires IMAP ID command before SELECT
        let hostLower = config.imapHost.lowercased()
        if hostLower.contains("163.com") || hostLower.contains("126.com") || hostLower.contains("yeah.net") {
            _ = try? await sendCommand(
                session: session,
                tag: "A002",
                command: #"ID ("name" "MailPulse" "version" "1.0.0" "vendor" "MailPulse")"#
            )
        }
    }

    private struct TaggedResponse {
        let lines: [String]
        let records: [FetchedRecord]
    }

    private func sendCommand(
        session: NetworkSession,
        tag: String,
        command: String,
        timeout: TimeInterval = 25
    ) async throws -> TaggedResponse {
        try await session.sendLine("\(tag) \(command)")

        var lines: [String] = []
        var records: [FetchedRecord] = []

        while true {
            let line = try await session.readLine(timeout: timeout)

            if let literalByteCount = Self.extractTrailingLiteralCount(from: line) {
                let literalData = try await session.readExactBytes(literalByteCount, timeout: timeout)
                // Read trailing remainder of the FETCH line (e.g. ")" or " FLAGS (...)")
                let tailLine = try await session.readLine(timeout: timeout)
                let combinedHeader = line + " " + tailLine
                lines.append(combinedHeader)
                records.append(FetchedRecord(metadataLine: combinedHeader, rawMessage: literalData))
                continue
            }

            lines.append(line)

            if line.hasPrefix("\(tag) ") {
                let rest = line.dropFirst(tag.count + 1)
                if rest.hasPrefix("OK") {
                    return TaggedResponse(lines: lines, records: records)
                } else if rest.hasPrefix("NO") || rest.hasPrefix("BAD") {
                    if command.hasPrefix("LOGIN") {
                        throw MailNetworkError.authenticationFailed(String(rest))
                    }
                    throw MailNetworkError.protocolError(String(rest))
                } else {
                    throw MailNetworkError.protocolError(line)
                }
            }
        }
    }

    // MARK: - Static Parsers (Tested Directly in Unit Tests)

    public static func extractTrailingLiteralCount(from line: String) -> Int? {
        guard line.hasSuffix("}"),
              let openBrace = line.lastIndex(of: "{") else {
            return nil
        }
        let inner = line[line.index(after: openBrace)..<line.index(before: line.endIndex)]
        let trimmed = inner.trimmingCharacters(in: CharacterSet(charactersIn: "+"))
        return Int(trimmed)
    }

    public static func parseSelectMessageCount(_ lines: [String]) -> Int {
        for line in lines {
            // Example: "* 128 EXISTS"
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("*") && trimmed.uppercased().hasSuffix("EXISTS") {
                let parts = trimmed.split(separator: " ")
                if parts.count >= 3, let count = Int(parts[1]) {
                    return count
                }
            }
        }
        return 0
    }

    public static func parseSearchResponse(_ lines: [String]) -> [Int] {
        var numbers: [Int] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.uppercased().hasPrefix("* SEARCH") else { continue }
            let remainder = trimmed.dropFirst("* SEARCH".count)
            for token in remainder.split(separator: " ") {
                if let seq = Int(token) {
                    numbers.append(seq)
                }
            }
        }
        return numbers
    }

    public static func parseFetchRecords(from rawResponse: Data) -> [FetchedRecord] {
        var cursor = 0
        var records: [FetchedRecord] = []
        let lfByte: UInt8 = 0x0A

        func readNextLine() -> String? {
            guard cursor < rawResponse.count else { return nil }
            var end = cursor
            while end < rawResponse.count && rawResponse[end] != lfByte {
                end += 1
            }
            var sliceEnd = end
            if sliceEnd > cursor && rawResponse[sliceEnd - 1] == 0x0D {
                sliceEnd -= 1
            }
            let slice = rawResponse.subdata(in: cursor..<sliceEnd)
            cursor = (end < rawResponse.count) ? end + 1 : rawResponse.count
            return String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1) ?? ""
        }

        while let line = readNextLine() {
            if let byteCount = extractTrailingLiteralCount(from: line) {
                let endByte = min(rawResponse.count, cursor + byteCount)
                let literal = rawResponse.subdata(in: cursor..<endByte)
                cursor = endByte
                let tail = readNextLine() ?? ""
                records.append(FetchedRecord(metadataLine: line + " " + tail, rawMessage: literal))
            }
        }

        return records
    }

    public static func parseFetchedRecord(_ record: FetchedRecord, config: IMAPAccountConfig) -> EmailMessage? {
        let headers = MIMEDecoder.parseHeaders(from: record.rawMessage)
        let subjectRaw = headers["subject"] ?? "(无主题)"
        let subject = MIMEDecoder.decodeHeader(subjectRaw)

        let fromRaw = headers["from"] ?? ""
        let (senderName, senderAddress) = MIMEDecoder.parseAddressHeader(fromRaw)

        let uid = extractUID(from: record.metadataLine)
        let flags = extractFlags(from: record.metadataLine)
        let internalDate = extractInternalDate(from: record.metadataLine)
        let headerDate = headers["date"].flatMap { parseRFC2822Date($0) }
        guard let receivedAt = internalDate ?? headerDate else {
            return nil
        }

        let bodyText = MIMEDecoder.extractPlainTextBody(from: record.rawMessage)
        let snippet = makeSnippet(from: bodyText)

        let isUnread = !flags.contains("\\seen")
        let isFlagged = flags.contains("\\flagged")
        let msgID = "imap-\(config.id)-\(uid ?? String(Int(receivedAt.timeIntervalSince1970)))-\(abs(subject.hashValue))"

        return EmailMessage(
            id: msgID,
            accountID: config.id,
            accountName: config.displayName.isEmpty ? config.emailAddress : config.displayName,
            source: .imapSMTP,
            subject: subject.isEmpty ? "(无主题)" : subject,
            senderName: senderName.isEmpty ? senderAddress : senderName,
            senderAddress: senderAddress,
            receivedAt: receivedAt,
            bodyPlainText: bodyText,
            snippet: snippet,
            isUnread: isUnread,
            isFlagged: isFlagged,
            mailboxName: "INBOX"
        )
    }

    // MARK: - Metadata Extraction Helpers

    private static func extractUID(from metadata: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"\bUID\s+(\d+)"#, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: metadata, range: NSRange(location: 0, length: (metadata as NSString).length)) else {
            return nil
        }
        return (metadata as NSString).substring(with: match.range(at: 1))
    }

    private static func extractFlags(from metadata: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: #"\bFLAGS\s+\(([^)]*)\)"#, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: metadata, range: NSRange(location: 0, length: (metadata as NSString).length)) else {
            return []
        }
        let raw = (metadata as NSString).substring(with: match.range(at: 1))
        let tokens = raw.split(separator: " ").map { String($0).lowercased() }
        return Set(tokens)
    }

    private static func extractInternalDate(from metadata: String) -> Date? {
        guard let regex = try? NSRegularExpression(pattern: #"\bINTERNALDATE\s+"([^"]+)""#, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: metadata, range: NSRange(location: 0, length: (metadata as NSString).length)) else {
            return nil
        }
        let dateStr = (metadata as NSString).substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return formatter.date(from: dateStr)
    }

    private static func parseRFC2822Date(_ raw: String) -> Date? {
        // Strip trailing parenthetical timezone comment like "(CST)"
        let cleaned = raw
            .replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let formats = [
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss z",
            "d MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss Z"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            formatter.dateFormat = fmt
            if let date = formatter.date(from: cleaned) {
                return date
            }
        }
        return nil
    }

    private static func formatIMAPSearchDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "d-MMM-yyyy"
        return formatter.string(from: date)
    }

    private static func escapeIMAPString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func makeSnippet(from text: String) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.count <= 160 {
            return collapsed
        }
        let idx = collapsed.index(collapsed.startIndex, offsetBy: 160)
        return String(collapsed[..<idx]) + "…"
    }
}
