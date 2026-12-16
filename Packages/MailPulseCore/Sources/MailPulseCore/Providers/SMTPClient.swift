import Foundation

public final class SMTPClient: @unchecked Sendable {
    private let config: IMAPAccountConfig
    private let password: String

    public init(config: IMAPAccountConfig, password: String) {
        self.config = config
        self.password = password
    }

    public func testConnection() async throws -> Int {
        let start = Date()
        let session = NetworkSession()
        defer { session.close() }

        try await connectAndAuthenticate(session: session)
        _ = try? await sendCommand(session: session, command: "QUIT", expectedPrefix: "221")
        return max(1, Int(Date().timeIntervalSince(start) * 1000))
    }

    public func sendEmail(to: String, subject: String, body: String) async throws {
        let recipient = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipient.isEmpty else {
            throw MailNetworkError.protocolError("收件人地址不能为空")
        }

        let session = NetworkSession()
        defer { session.close() }

        try await connectAndAuthenticate(session: session)

        let fromAddress = config.emailAddress.isEmpty ? config.username : config.emailAddress
        try await sendCommand(session: session, command: "MAIL FROM:<\(fromAddress)>", expectedPrefix: "250")
        try await sendCommand(session: session, command: "RCPT TO:<\(recipient)>", expectedPrefixes: ["250", "251"])
        try await sendCommand(session: session, command: "DATA", expectedPrefix: "354")

        let rawMessage = buildRFC5322Message(fromAddress: fromAddress, to: recipient, subject: subject, body: body)
        try await session.send(Data(rawMessage.utf8))
        _ = try await readSMTPResponse(session: session, expectedPrefixes: ["250"])
        _ = try? await sendCommand(session: session, command: "QUIT", expectedPrefix: "221")
    }

    // MARK: - Connection & Auth

    private func connectAndAuthenticate(session: NetworkSession) async throws {
        var ehloLines: [String]

        if config.smtpUseTLS && config.smtpPort == 587 {
            // Port 587 STARTTLS with plain fallback if server does not advertise STARTTLS
            session.connectStreamForSTARTTLS(host: config.smtpHost, port: config.smtpPort)
            _ = try await readSMTPResponse(session: session, expectedPrefixes: ["220"])
            ehloLines = try await sendCommand(session: session, command: "EHLO mailpulse.local", expectedPrefix: "250")

            let supportsSTARTTLS = ehloLines.contains { $0.uppercased().contains("STARTTLS") }
            if supportsSTARTTLS {
                _ = try await sendCommand(session: session, command: "STARTTLS", expectedPrefix: "220")
                session.upgradeToTLS()
                ehloLines = try await sendCommand(session: session, command: "EHLO mailpulse.local", expectedPrefix: "250")
            }
        } else {
            let useImplicitTLS = config.smtpUseTLS
            try await session.connect(host: config.smtpHost, port: config.smtpPort, useTLS: useImplicitTLS)
            _ = try await readSMTPResponse(session: session, expectedPrefixes: ["220"])
            ehloLines = try await sendCommand(session: session, command: "EHLO mailpulse.local", expectedPrefix: "250")
        }

        let authUser = config.username.isEmpty ? config.emailAddress : config.username
        let capsJoined = ehloLines.joined(separator: "\n").uppercased()

        if capsJoined.contains("AUTH") && capsJoined.contains("PLAIN") && !capsJoined.contains("LOGIN") {
            let plainToken = Data("\0\(authUser)\0\(password)".utf8).base64EncodedString()
            do {
                _ = try await sendCommand(session: session, command: "AUTH PLAIN \(plainToken)", expectedPrefix: "235")
            } catch {
                throw MailNetworkError.authenticationFailed(error.localizedDescription)
            }
        } else {
            do {
                _ = try await sendCommand(session: session, command: "AUTH LOGIN", expectedPrefix: "334")
                let userB64 = Data(authUser.utf8).base64EncodedString()
                _ = try await sendCommand(session: session, command: userB64, expectedPrefix: "334")
                let passB64 = Data(password.utf8).base64EncodedString()
                _ = try await sendCommand(session: session, command: passB64, expectedPrefix: "235")
            } catch {
                throw MailNetworkError.authenticationFailed(error.localizedDescription)
            }
        }
    }

    @discardableResult
    private func sendCommand(
        session: NetworkSession,
        command: String,
        expectedPrefix: String
    ) async throws -> [String] {
        try await sendCommand(session: session, command: command, expectedPrefixes: [expectedPrefix])
    }

    @discardableResult
    private func sendCommand(
        session: NetworkSession,
        command: String,
        expectedPrefixes: [String]
    ) async throws -> [String] {
        try await session.sendLine(command)
        return try await readSMTPResponse(session: session, expectedPrefixes: expectedPrefixes)
    }

    private func readSMTPResponse(
        session: NetworkSession,
        expectedPrefixes: [String]
    ) async throws -> [String] {
        var lines: [String] = []
        while true {
            let line = try await session.readLine(timeout: 25)
            lines.append(line)
            // Multiline SMTP response lines have '-' at index 3 (e.g. "250-PIPELINING");
            // final line has space ' ' at index 3 (e.g. "250 OK") or length 3.
            if line.count >= 4 {
                let fourthChar = line[line.index(line.startIndex, offsetBy: 3)]
                if fourthChar == "-" {
                    continue
                }
            }
            break
        }

        guard let lastLine = lines.last else {
            throw MailNetworkError.disconnected
        }
        let code = String(lastLine.prefix(3))
        if !expectedPrefixes.contains(code) {
            throw MailNetworkError.protocolError(lines.joined(separator: " | "))
        }
        return lines
    }

    // MARK: - Message Formatting

    private func buildRFC5322Message(fromAddress: String, to: String, subject: String, body: String) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        let dateStr = dateFormatter.string(from: Date())

        let encodedSubject = "=?UTF-8?B?\(Data(subject.utf8).base64EncodedString())?="
        let displayName = config.displayName.isEmpty ? fromAddress : config.displayName
        let encodedDisplayName = "=?UTF-8?B?\(Data(displayName.utf8).base64EncodedString())?="

        let bodyBase64 = Data(body.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn])

        let headers = [
            "From: \(encodedDisplayName) <\(fromAddress)>",
            "To: <\(to)>",
            "Subject: \(encodedSubject)",
            "Date: \(dateStr)",
            "Message-ID: <\(UUID().uuidString)@mailpulse.local>",
            "MIME-Version: 1.0",
            "Content-Type: text/plain; charset=UTF-8",
            "Content-Transfer-Encoding: base64"
        ].joined(separator: "\r\n")

        return "\(headers)\r\n\r\n\(bodyBase64)\r\n.\r\n"
    }
}
