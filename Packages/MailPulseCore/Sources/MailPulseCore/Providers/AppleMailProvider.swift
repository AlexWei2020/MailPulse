import Foundation

public enum AppleMailError: LocalizedError, Sendable, Equatable {
    case automationPermissionDenied
    case mailAppUnavailable
    case timeout
    case scriptFailed(String)

    public var errorDescription: String? {
        switch self {
        case .automationPermissionDenied:
            return "未获得控制 Apple Mail 的「自动化」权限（错误 -1743）。请在「系统设置 → 隐私与安全性 → 自动化」中允许 MailPulse 控制「邮件」。"
        case .mailAppUnavailable:
            return "未能连接到 macOS「邮件」(Mail.app)，请确认系统邮箱应用已安装并配置账号。"
        case .timeout:
            return "读取 Apple Mail 超时（超过 25 秒），请稍后重试或缩小账号过滤范围。"
        case .scriptFailed(let detail):
            return "读取 Apple Mail 失败：\(detail)"
        }
    }
}

public final class AppleMailProvider: MailProviderProtocol, @unchecked Sendable {
    public static let recordDelimiter = "<<<MP_REC_91F4>>>"
    public static let fieldDelimiter = "<<<MP_FLD_91F4>>>"
    private static let scriptTimeoutSeconds: TimeInterval = 25

    private let accountFilter: String

    public init(accountFilter: String = "") {
        self.accountFilter = accountFilter.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func fetchTodayEmails(
        referenceDate: Date = Date(),
        includeLast24Hours: Bool = false
    ) async throws -> [EmailMessage] {
        let lookbackHours = includeLast24Hours ? 25 : 26
        let script = buildAppleScript(lookbackHours: lookbackHours, accountFilter: accountFilter)
        let output = try await runOsascript(script: script, timeout: Self.scriptTimeoutSeconds)
        var parsed = Self.parseScriptOutput(
            output,
            referenceDate: referenceDate,
            includeLast24Hours: includeLast24Hours
        )

        if !accountFilter.isEmpty {
            let needle = accountFilter.lowercased()
            parsed = parsed.filter {
                $0.accountName.lowercased().contains(needle) ||
                $0.accountID.lowercased().contains(needle)
            }
        }

        return parsed
    }

    public static func parseScriptOutput(
        _ output: String,
        referenceDate: Date,
        includeLast24Hours: Bool
    ) -> [EmailMessage] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let records = trimmed.components(separatedBy: recordDelimiter)
        let calendar = Calendar.current
        let lowerBound = referenceDate.addingTimeInterval(-24 * 3600)
        let upperBound = referenceDate.addingTimeInterval(3600)

        var messages: [EmailMessage] = []
        var seenIDs = Set<String>()

        for rawRecord in records {
            let record = rawRecord.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !record.isEmpty else { continue }

            let fields = record.components(separatedBy: fieldDelimiter)
            guard fields.count >= 8 else { continue }

            let rawID = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let accountName = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let mailboxName = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
            let subject = fields[3].trimmingCharacters(in: .whitespacesAndNewlines)
            let senderRaw = fields[4].trimmingCharacters(in: .whitespacesAndNewlines)
            let dateRaw = fields[5].trimmingCharacters(in: .whitespacesAndNewlines)
            let unreadRaw = fields[6].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let flaggedRaw = fields[7].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let bodyRaw = fields.count > 8 ? fields[8] : ""

            guard let receivedAt = parseAppleScriptDate(dateRaw) else {
                continue
            }

            if includeLast24Hours {
                guard receivedAt >= lowerBound && receivedAt <= upperBound else {
                    continue
                }
            } else {
                guard calendar.isDate(receivedAt, inSameDayAs: referenceDate) else {
                    continue
                }
            }

            let (senderName, senderAddress) = MIMEDecoder.parseAddressHeader(senderRaw)
            let cleanBody = bodyRaw
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let snippet = makeSnippet(from: cleanBody)
            let acctID = accountName.isEmpty ? "apple-mail" : "apple-\(accountName)"
            let msgID = rawID.isEmpty
                ? "apple-\(acctID)-\(Int(receivedAt.timeIntervalSince1970))-\(subject.hashValue)"
                : "apple-\(rawID)"

            guard !seenIDs.contains(msgID) else { continue }
            seenIDs.insert(msgID)

            let msg = EmailMessage(
                id: msgID,
                accountID: acctID,
                accountName: accountName.isEmpty ? "Apple Mail" : accountName,
                source: .appleMail,
                subject: subject.isEmpty ? "(无主题)" : subject,
                senderName: senderName.isEmpty ? senderAddress : senderName,
                senderAddress: senderAddress,
                receivedAt: receivedAt,
                bodyPlainText: cleanBody,
                snippet: snippet,
                isUnread: unreadRaw == "true" || unreadRaw == "yes" || unreadRaw == "1",
                isFlagged: flaggedRaw == "true" || flaggedRaw == "yes" || flaggedRaw == "1",
                mailboxName: mailboxName.isEmpty ? "INBOX" : mailboxName
            )
            messages.append(msg)
        }

        return messages.sorted { $0.receivedAt > $1.receivedAt }
    }

    // MARK: - AppleScript Construction & Execution

    private func buildAppleScript(lookbackHours: Int, accountFilter: String) -> String {
        let escapedFilter = accountFilter
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        return """
        on pad2(n)
            if n < 10 then return "0" & (n as string)
            return n as string
        end pad2

        on formatDate(d)
            set y to year of d
            set m to (month of d) as integer
            set dy to day of d
            set t to time of d
            set hh to t div 3600
            set mm to (t mod 3600) div 60
            set ss to t mod 60
            return (y as string) & "-" & my pad2(m) & "-" & my pad2(dy) & " " & my pad2(hh) & ":" & my pad2(mm) & ":" & my pad2(ss)
        end formatDate

        on cleanText(txt, maxLen)
            if txt is missing value then return ""
            set s to txt as string
            if (length of s) > maxLen then
                set s to text 1 thru maxLen of s
            end if
            return s
        end cleanText

        set recSep to "\(Self.recordDelimiter)"
        set fldSep to "\(Self.fieldDelimiter)"
        set acctFilter to "\(escapedFilter)"
        set cutoffDate to (current date) - (\(lookbackHours) * 3600)
        set outputChunks to {}

        tell application "Mail"
            set allAccounts to every account
            repeat with acc in allAccounts
                try
                    set accEnabled to enabled of acc
                on error
                    set accEnabled to true
                end try
                if accEnabled then
                    set accName to ""
                    try
                        set accName to (name of acc) as string
                    end try
                    set matchesFilter to true
                    if acctFilter is not "" then
                        ignoring case
                            if accName does not contain acctFilter then
                                set matchesFilter to false
                            end if
                        end ignoring
                    end if

                    if matchesFilter then
                        set targetMailboxes to {}
                        try
                            set mbx to mailbox "INBOX" of acc
                            set end of targetMailboxes to mbx
                        on error
                            try
                                set mbx to mailbox "收件箱" of acc
                                set end of targetMailboxes to mbx
                            end try
                        end try

                        repeat with mbx in targetMailboxes
                            set mbxName to "INBOX"
                            try
                                set mbxName to (name of mbx) as string
                            end try
                            set recentMsgs to {}
                            try
                                set recentMsgs to (every message of mbx whose date received ≥ cutoffDate)
                            on error
                                try
                                    set totalCount to count of messages of mbx
                                    if totalCount > 0 then
                                        set upperIdx to totalCount
                                        if upperIdx > 60 then set upperIdx to 60
                                        set recentMsgs to (messages 1 thru upperIdx of mbx)
                                    end if
                                end try
                            end try

                            set processedCount to 0
                            repeat with msg in recentMsgs
                                if processedCount ≥ 80 then exit repeat
                                try
                                    set recvDate to date received of msg
                                    if recvDate ≥ cutoffDate then
                                        set msgID to ""
                                        try
                                            set msgID to (id of msg) as string
                                        end try
                                        set subj to my cleanText(subject of msg, 300)
                                        set sndr to my cleanText(sender of msg, 200)
                                        set dateTxt to my formatDate(recvDate)
                                        set isUnreadStr to "false"
                                        try
                                            if (read status of msg) is false then set isUnreadStr to "true"
                                        end try
                                        set isFlaggedStr to "false"
                                        try
                                            if (flagged status of msg) is true then set isFlaggedStr to "true"
                                        end try
                                        set bodyTxt to ""
                                        try
                                            set bodyTxt to my cleanText(content of msg, 6000)
                                        end try

                                        set rowStr to msgID & fldSep & accName & fldSep & mbxName & fldSep & subj & fldSep & sndr & fldSep & dateTxt & fldSep & isUnreadStr & fldSep & isFlaggedStr & fldSep & bodyTxt
                                        set end of outputChunks to rowStr
                                        set processedCount to processedCount + 1
                                    end if
                                end try
                            end repeat
                        end repeat
                    end if
                end if
            end repeat
        end tell

        set AppleScript's text item delimiters to recSep
        set joinedOutput to outputChunks as string
        set AppleScript's text item delimiters to ""
        return joinedOutput
        """
    }

    private func runOsascript(script: String, timeout: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-"]

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            final class State: @unchecked Sendable {
                let lock = NSLock()
                var finished = false
                var timedOut = false
                var stdoutData = Data()
                var stderrData = Data()
            }
            let state = State()
            let ioGroup = DispatchGroup()

            ioGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                state.stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                ioGroup.leave()
            }

            ioGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                state.stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                ioGroup.leave()
            }

            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                state.lock.lock()
                let alreadyDone = state.finished
                if !alreadyDone {
                    state.timedOut = true
                    state.finished = true
                }
                state.lock.unlock()

                if !alreadyDone {
                    if process.isRunning {
                        process.terminate()
                    }
                    continuation.resume(throwing: AppleMailError.timeout)
                }
            }

            process.terminationHandler = { proc in
                timer.cancel()
                ioGroup.wait()

                state.lock.lock()
                let alreadyDone = state.finished
                if !alreadyDone {
                    state.finished = true
                }
                let didTimeOut = state.timedOut
                let outData = state.stdoutData
                let errData = state.stderrData
                state.lock.unlock()

                if alreadyDone || didTimeOut {
                    return
                }

                let stdout = String(data: outData, encoding: .utf8) ?? ""
                let stderr = String(data: errData, encoding: .utf8) ?? ""

                if proc.terminationStatus == 0 {
                    continuation.resume(returning: stdout)
                } else {
                    continuation.resume(throwing: Self.classifyError(stderr: stderr, exitCode: proc.terminationStatus))
                }
            }

            do {
                try process.run()
                timer.resume()
                if let inputData = script.data(using: .utf8) {
                    try? stdinPipe.fileHandleForWriting.write(contentsOf: inputData)
                }
                try? stdinPipe.fileHandleForWriting.close()
            } catch {
                timer.cancel()
                state.lock.lock()
                let alreadyDone = state.finished
                state.finished = true
                state.lock.unlock()
                if !alreadyDone {
                    continuation.resume(throwing: AppleMailError.scriptFailed(error.localizedDescription))
                }
            }
        }
    }

    public static func classifyError(stderr: String, exitCode: Int32) -> AppleMailError {
        let lower = stderr.lowercased()
        if stderr.contains("-1743") ||
            lower.contains("not authorized to send apple events") ||
            lower.contains("not permitted") ||
            lower.contains("未经授权") {
            return .automationPermissionDenied
        }
        if stderr.contains("-600") ||
            stderr.contains("-10810") ||
            lower.contains("can't get application") ||
            lower.contains("application isn't running") ||
            lower.contains("unable to find application") {
            return .mailAppUnavailable
        }
        let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .scriptFailed(message.isEmpty ? "osascript exit code \(exitCode)" : message)
    }

    // MARK: - Date & Snippet Helpers

    private static func parseAppleScriptDate(_ raw: String) -> Date? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let localFormatter = DateFormatter()
        localFormatter.locale = Locale(identifier: "en_US_POSIX")
        localFormatter.timeZone = TimeZone.current
        localFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let d = localFormatter.date(from: cleaned) {
            return d
        }

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFormatter.date(from: cleaned) {
            return d
        }
        isoFormatter.formatOptions = [.withInternetDateTime]
        if let d = isoFormatter.date(from: cleaned) {
            return d
        }

        let fallbackFormats = [
            "yyyy-MM-dd HH:mm",
            "yyyy/MM/dd HH:mm:ss",
            "EEE, d MMM yyyy HH:mm:ss Z"
        ]
        for fmt in fallbackFormats {
            localFormatter.dateFormat = fmt
            if let d = localFormatter.date(from: cleaned) {
                return d
            }
        }
        return nil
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
