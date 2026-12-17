import XCTest
import CoreFoundation
@testable import MailPulseCore

final class MailProvidersTests: XCTestCase {
    // MARK: - RFC 2047 Header Decoding

    func testDecodeHeaderUTF8Base64AndAdjacentWords() {
        let part1 = Data("项目进度".utf8).base64EncodedString()
        let part2 = Data("评审会议".utf8).base64EncodedString()
        let raw = "=?UTF-8?B?\(part1)?= \r\n =?UTF-8?B?\(part2)?="
        XCTAssertEqual(MIMEDecoder.decodeHeader(raw), "项目进度评审会议")
    }

    func testDecodeHeaderUTF8QuotedPrintable() {
        // "Weekly Sync 会议"
        let raw = "=?UTF-8?Q?Weekly_Sync_=E4=BC=9A=E8=AE=AE?="
        XCTAssertEqual(MIMEDecoder.decodeHeader(raw), "Weekly Sync 会议")
    }

    func testDecodeHeaderGBKAndGB2312() {
        let cfEncoding = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        let nsEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
        let chinese = "紧急通知：今天下午3点开会"
        guard let gbkData = chinese.data(using: nsEncoding) else {
            XCTFail("Failed to encode test string as GB18030/GBK")
            return
        }
        let b64 = gbkData.base64EncodedString()
        XCTAssertEqual(MIMEDecoder.decodeHeader("=?GBK?B?\(b64)?="), chinese)
        XCTAssertEqual(MIMEDecoder.decodeHeader("=?gb2312?B?\(b64)?="), chinese)
    }

    func testDecodeHeaderISO88591QEncoding() {
        // "Café Résumé" in ISO-8859-1: é = 0xE9
        let raw = "=?ISO-8859-1?Q?Caf=E9_R=E9sum=E9?="
        XCTAssertEqual(MIMEDecoder.decodeHeader(raw), "Café Résumé")
    }

    func testParseAddressHeaderWithEncodedName() {
        let nameB64 = Data("张敏".utf8).base64EncodedString()
        let raw = "=?UTF-8?B?\(nameB64)?= <zhangmin@example.com>"
        let parsed = MIMEDecoder.parseAddressHeader(raw)
        XCTAssertEqual(parsed.name, "张敏")
        XCTAssertEqual(parsed.address, "zhangmin@example.com")
    }

    // MARK: - Multipart & HTML-to-Text Body Extraction

    func testExtractPlainTextPrefersTextPlainInMultipartAlternative() {
        let mime = """
        Content-Type: multipart/alternative; boundary="ALT-BOUNDARY"

        --ALT-BOUNDARY
        Content-Type: text/plain; charset="UTF-8"
        Content-Transfer-Encoding: quoted-printable

        =E4=BB=8A=E5=A4=A9=E4=B8=8B=E5=8D=883=E7=82=B9=E5=9C=A8A302=E5=BC=80=E4=BC=9A=E3=80=82
        --ALT-BOUNDARY
        Content-Type: text/html; charset="UTF-8"

        <html><body><p>HTML 版本</p></body></html>
        --ALT-BOUNDARY--
        """.replacingOccurrences(of: "\n", with: "\r\n")

        let extracted = MIMEDecoder.extractPlainTextBody(from: Data(mime.utf8))
        XCTAssertEqual(extracted, "今天下午3点在A302开会。")
    }

    func testExtractPlainTextFromBase64HTMLWithEntitiesAndAttachments() {
        let html = """
        <html>
        <head><style>.hidden{display:none;}</style><script>alert(1);</script></head>
        <body>
        <div>各位同事：</div>
        <p>明天上午10:30召开研发评审&amp;对齐会&#39;议。<br/>地点：腾讯会议 &nbsp; 882-310-449</p>
        </body>
        </html>
        """
        let htmlB64 = Data(html.utf8).base64EncodedString(options: .lineLength76Characters)

        let mime = """
        Content-Type: multipart/mixed; boundary="MIX-123"

        --MIX-123
        Content-Type: multipart/alternative; boundary="ALT-456"

        --ALT-456
        Content-Type: text/html; charset=UTF-8
        Content-Transfer-Encoding: base64

        \(htmlB64)
        --ALT-456--
        --MIX-123
        Content-Type: application/pdf; name="agenda.pdf"
        Content-Disposition: attachment; filename="agenda.pdf"
        Content-Transfer-Encoding: base64

        JVBERi0xLjQK
        --MIX-123--
        """.replacingOccurrences(of: "\n", with: "\r\n")

        let extracted = MIMEDecoder.extractPlainTextBody(from: Data(mime.utf8))
        XCTAssertTrue(extracted.contains("各位同事："), "Actual extracted: [\(extracted)]")
        XCTAssertTrue(extracted.contains("明天上午10:30召开研发评审&对齐会'议。"), "Actual extracted: [\(extracted)]")
        XCTAssertTrue(extracted.contains("地点：腾讯会议 882-310-449"), "Actual extracted: [\(extracted)]")
        XCTAssertFalse(extracted.contains("display:none"))
        XCTAssertFalse(extracted.contains("alert(1)"))
    }

    func testExtractPlainTextBodyGBKBase64() {
        let cfEncoding = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        let nsEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
        let content = "请于今晚20:00前提交项目材料。"
        guard let gbkData = content.data(using: nsEncoding) else {
            XCTFail("Failed to encode GBK body")
            return
        }
        let mime = """
        Content-Type: text/plain; charset="gbk"
        Content-Transfer-Encoding: base64

        \(gbkData.base64EncodedString())
        """.replacingOccurrences(of: "\n", with: "\r\n")

        let extracted = MIMEDecoder.extractPlainTextBody(from: Data(mime.utf8))
        XCTAssertEqual(extracted, content)
    }

    // MARK: - IMAP Response Parsing

    func testIMAPSelectAndSearchParsing() {
        let selectLines = [
            "* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)",
            "* 148 EXISTS",
            "* 3 RECENT",
            "A003 OK [READ-ONLY] SELECT completed"
        ]
        XCTAssertEqual(IMAPClient.parseSelectMessageCount(selectLines), 148)

        let searchLines = [
            "* SEARCH 145 146 148",
            "A004 OK SEARCH completed"
        ]
        XCTAssertEqual(IMAPClient.parseSearchResponse(searchLines), [145, 146, 148])
    }

    func testIMAPFetchLiteralParsingAndEmailConversion() {
        let subjB64 = Data("项目周会通知".utf8).base64EncodedString()
        let rawRFC822 = (
            "From: =?UTF-8?B?\(Data("李雷".utf8).base64EncodedString())?= <lilei@example.com>\r\n" +
            "Subject: =?UTF-8?B?\(subjB64)?=\r\n" +
            "Date: Wed, 16 Dec 2026 09:15:00 +0800\r\n" +
            "Content-Type: text/plain; charset=UTF-8\r\n" +
            "\r\n" +
            "请于今天下午3点准时参会，包含字面量干扰 {999} 测试。\r\n"
        )
        let rawRFC822Data = Data(rawRFC822.utf8)

        var streamData = Data()
        let fetchHeader = "* 148 FETCH (UID 9021 FLAGS (\\Flagged) INTERNALDATE \"16-Dec-2026 09:15:05 +0800\" BODY[] {\(rawRFC822Data.count)}\r\n"
        streamData.append(Data(fetchHeader.utf8))
        streamData.append(rawRFC822Data)
        streamData.append(Data(")\r\nA005 OK FETCH completed\r\n".utf8))

        let records = IMAPClient.parseFetchRecords(from: streamData)
        XCTAssertEqual(records.count, 1)

        let config = IMAPAccountConfig(
            id: "acc-1",
            displayName: "工作邮箱",
            emailAddress: "me@example.com",
            username: "me@example.com",
            imapHost: "imap.example.com",
            smtpHost: "smtp.example.com"
        )
        let msg = IMAPClient.parseFetchedRecord(records[0], config: config)
        XCTAssertNotNil(msg)
        XCTAssertEqual(msg?.subject, "项目周会通知")
        XCTAssertEqual(msg?.senderName, "李雷")
        XCTAssertEqual(msg?.senderAddress, "lilei@example.com")
        XCTAssertEqual(msg?.source, .imapSMTP)
        XCTAssertTrue(msg?.isUnread == true)
        XCTAssertTrue(msg?.isFlagged == true)
        XCTAssertTrue(msg?.bodyPlainText.contains("{999}") == true)
    }

    // MARK: - AppleScript Output Parsing

    func testAppleScriptOutputParsingDayVs24Hours() {
        let fld = AppleMailProvider.fieldDelimiter
        let rec = AppleMailProvider.recordDelimiter

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        // Reference: 2026-12-16 14:00:00 local time
        let refDate = formatter.date(from: "2026-12-16 14:00:00")!
        let todayStr = "2026-12-16 10:30:00"
        let yesterdayEveningStr = "2026-12-15 21:00:00"
        let oldStr = "2026-12-14 10:00:00"

        let row1 = ["101", "Work iCloud", "INBOX", "架构评审会议", "王芳 <wangfang@corp.com>", todayStr, "true", "true", "今天下午4点在会议室B讨论架构方案。"].joined(separator: fld)
        let row2 = ["102", "Work iCloud", "INBOX", "昨晚补充材料", "alex@corp.com", yesterdayEveningStr, "false", "false", "请查收附件。"].joined(separator: fld)
        let row3 = ["103", "Work iCloud", "INBOX", "两天前旧邮件", "old@corp.com", oldStr, "false", "false", "过期邮件。"].joined(separator: fld)

        let combined = [row1, row2, row3].joined(separator: rec)

        let todayOnly = AppleMailProvider.parseScriptOutput(combined, referenceDate: refDate, includeLast24Hours: false)
        XCTAssertEqual(todayOnly.count, 1)
        XCTAssertEqual(todayOnly[0].id, "apple-101")
        XCTAssertEqual(todayOnly[0].senderName, "王芳")
        XCTAssertEqual(todayOnly[0].senderAddress, "wangfang@corp.com")
        XCTAssertTrue(todayOnly[0].isUnread)
        XCTAssertTrue(todayOnly[0].isFlagged)

        let last24h = AppleMailProvider.parseScriptOutput(combined, referenceDate: refDate, includeLast24Hours: true)
        XCTAssertEqual(last24h.count, 2)
        XCTAssertEqual(last24h.map(\.id), ["apple-101", "apple-102"])
    }

    func testAppleScriptErrorClassification() {
        let err1743 = AppleMailProvider.classifyError(
            stderr: "execution error: Not authorized to send Apple events to Mail. (-1743)",
            exitCode: 1
        )
        XCTAssertEqual(err1743, .automationPermissionDenied)

        let err600 = AppleMailProvider.classifyError(
            stderr: "execution error: Application isn't running. (-600)",
            exitCode: 1
        )
        XCTAssertEqual(err600, .mailAppUnavailable)
    }

    // MARK: - DigestStore & SharedSnapshotStore Round-Trips

    func testDigestStoreSettingsDigestAndCalendarMapRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MailPulseTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DigestStore(directory: tempDir)

        // Default settings fallback
        XCTAssertEqual(store.loadSettings(), .default)

        var settings = AppSettings.default
        settings.refreshIntervalMinutes = 30
        settings.includeLast24Hours = true
        settings.imapAccounts = [
            IMAPAccountConfig(
                id: "qq-1",
                displayName: "QQ 工作",
                emailAddress: "user@qq.com",
                username: "user@qq.com",
                imapHost: "imap.qq.com",
                smtpHost: "smtp.qq.com"
            )
        ]
        try store.saveSettings(settings)
        XCTAssertEqual(store.loadSettings(), settings)

        let now = Date(timeIntervalSince1970: 1_797_400_000)
        let email = EmailMessage(
            id: "m1",
            accountID: "qq-1",
            accountName: "QQ 工作",
            source: .imapSMTP,
            subject: "项目例会",
            senderName: "赵敏",
            senderAddress: "zhaomin@example.com",
            receivedAt: now,
            bodyPlainText: "下午3点开会",
            snippet: "下午3点开会",
            isUnread: true,
            isFlagged: false,
            mailboxName: "INBOX"
        )
        let sched = ScheduleItem(
            id: "s1",
            title: "项目例会",
            startDate: now.addingTimeInterval(3600),
            endDate: now.addingTimeInterval(7200),
            location: "腾讯会议 123456",
            notes: "讨论里程碑",
            sourceEmailID: "m1",
            sourceEmailSubject: "项目例会",
            sourceSender: "赵敏",
            priority: .urgent,
            confidence: 0.95
        )
        let summary = EmailSummaryItem(
            id: "m1",
            subject: "项目例会",
            senderDisplay: "赵敏",
            receivedAt: now,
            summary: "今天下午3点线上例会",
            priority: .urgent,
            category: .meeting,
            hasSchedule: true,
            isUnread: true,
            source: .imapSMTP
        )
        let digest = DailyDigest(
            dateKey: "2026-12-16",
            generatedAt: now,
            headline: "今日 1 封邮件，1 个日程",
            overviewSummary: "包含 1 场紧急项目例会。",
            totalEmailsToday: 1,
            unreadCount: 1,
            urgentCount: 1,
            emailSummaries: [summary],
            scheduleItems: [sched],
            emails: [email],
            usedLLM: false
        )

        try store.saveDigest(digest)
        XCTAssertEqual(store.loadDigest(forDateKey: "2026-12-16"), digest)
        XCTAssertEqual(store.loadDigest(), digest)

        let record = AddedCalendarRecord(eventIdentifier: "ek-evt-99", calendarName: "工作", addedAt: now)
        try store.saveAddedCalendarRecord(record, forScheduleID: "s1")
        let map = store.loadAddedCalendarMap()
        XCTAssertEqual(map["s1"], record)
    }

    func testSharedSnapshotStoreRoundTripAndFromDigest() throws {
        let now = Date(timeIntervalSince1970: 1_797_400_000)
        let digest = DailyDigest(
            dateKey: "2026-12-16",
            generatedAt: now,
            headline: "今日 2 封邮件",
            overviewSummary: "摘要文本",
            totalEmailsToday: 2,
            unreadCount: 1,
            urgentCount: 1,
            emailSummaries: [
                EmailSummaryItem(
                    id: "e1",
                    subject: "紧急审批",
                    senderDisplay: "财务",
                    receivedAt: now,
                    summary: "请今日审批报销单",
                    priority: .urgent,
                    category: .approval,
                    hasSchedule: false,
                    isUnread: true,
                    source: .appleMail
                )
            ],
            scheduleItems: [
                ScheduleItem(
                    id: "s1",
                    title: "产品对齐会",
                    startDate: now.addingTimeInterval(1800),
                    endDate: now.addingTimeInterval(5400),
                    sourceEmailID: "e1",
                    sourceEmailSubject: "紧急审批",
                    sourceSender: "财务",
                    priority: .important,
                    confidence: 0.9,
                    calendarEventIdentifier: "ek-1",
                    addedCalendarName: "日历"
                )
            ],
            emails: [],
            usedLLM: false
        )

        let snapshot = WidgetSnapshot.from(digest: digest, isSampleData: false)
        XCTAssertEqual(snapshot.dateKey, "2026-12-16")
        XCTAssertEqual(snapshot.upcomingSchedules.first?.isAddedToCalendar, true)
        XCTAssertEqual(snapshot.highlightEmails.first?.category, .approval)

        // Preserve any existing snapshot on disk before testing save/load
        let primaryPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MailPulse/\(SharedConstants.snapshotFileName)")
        let backupData = try? Data(contentsOf: primaryPath)
        defer {
            if let backupData {
                try? backupData.write(to: primaryPath, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: primaryPath)
            }
        }

        try SharedSnapshotStore.save(snapshot)
        let loaded = SharedSnapshotStore.load()
        XCTAssertEqual(loaded, snapshot)
    }

    func testPrioritySortingAndPresets() {
        XCTAssertTrue(MailPriority.urgent < MailPriority.important)
        XCTAssertTrue(MailPriority.important < MailPriority.normal)
        XCTAssertEqual(MailProviderPresets.all.count, 8)
        XCTAssertTrue(MailProviderPresets.all.contains { $0.id == "qq" && $0.imapPort == 993 })
        XCTAssertTrue(MailProviderPresets.all.contains { $0.id == "163" && $0.smtpPort == 465 })
    }

    // MARK: - Round 2 Backward-Compatible Decoding, Engines, Ignored Schedules & Empty Snapshot

    func testBackwardCompatibleDecodingForSettingsLLMAndDigest() throws {
        let legacySettingsJSON = """
        {
          "enableAppleMail": false,
          "appleMailAccountFilter": "Work",
          "imapAccounts": [],
          "refreshIntervalMinutes": 30,
          "defaultCalendarIdentifier": "cal-1",
          "defaultReminderMinutesBefore": 10,
          "enableNotifications": true,
          "llmConfig": {
            "isEnabled": true,
            "baseURL": "https://api.example.com/v1",
            "model": "gpt-4o"
          },
          "includeLast24Hours": true
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decodedSettings = try decoder.decode(AppSettings.self, from: Data(legacySettingsJSON.utf8))
        XCTAssertFalse(decodedSettings.enableAppleMail)
        XCTAssertEqual(decodedSettings.appleMailAccountFilter, "Work")
        XCTAssertEqual(decodedSettings.refreshIntervalMinutes, 30)
        XCTAssertEqual(decodedSettings.llmConfig.availableModels, [])
        XCTAssertEqual(decodedSettings.summaryEngine, .local)
        XCTAssertEqual(decodedSettings.scheduleEngine, .local)
        XCTAssertEqual(decodedSettings.classificationEngine, .local)
        XCTAssertFalse(decodedSettings.usesAnyLLMEngine)
        XCTAssertTrue(decodedSettings.keepRunningInMenuBar)

        let legacyDigestJSON = """
        {
          "dateKey": "2026-12-16",
          "generatedAt": "2026-12-16T10:00:00Z",
          "headline": "今日 1 封邮件",
          "overviewSummary": "测试摘要",
          "totalEmailsToday": 1,
          "unreadCount": 0,
          "urgentCount": 0,
          "emailSummaries": [],
          "scheduleItems": [],
          "emails": [],
          "usedLLM": false
        }
        """
        let decodedDigest = try decoder.decode(DailyDigest.self, from: Data(legacyDigestJSON.utf8))
        XCTAssertEqual(decodedDigest.dateKey, "2026-12-16")
        XCTAssertFalse(decodedDigest.summaryUsedLLM)
        XCTAssertFalse(decodedDigest.scheduleUsedLLM)
        XCTAssertFalse(decodedDigest.classificationUsedLLM)
        XCTAssertNil(decodedDigest.llmFallbackNote)
    }

    func testEngineChoicesAndKeepRunningInMenuBarPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MailPulseR2Settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DigestStore(directory: tempDir)
        var settings = AppSettings.default
        settings.summaryEngine = .llm
        settings.scheduleEngine = .local
        settings.classificationEngine = .llm
        settings.keepRunningInMenuBar = false
        settings.llmConfig.availableModels = ["gpt-4o-mini", "deepseek-chat"]

        XCTAssertTrue(settings.usesAnyLLMEngine)
        XCTAssertEqual(AnalysisEngineChoice.local.displayName, "本地智能引擎")
        XCTAssertEqual(AnalysisEngineChoice.llm.shortName, "大模型")

        try store.saveSettings(settings)
        let loaded = store.loadSettings()
        XCTAssertEqual(loaded, settings)
        XCTAssertFalse(loaded.keepRunningInMenuBar)
        XCTAssertEqual(loaded.llmConfig.availableModels, ["gpt-4o-mini", "deepseek-chat"])
    }

    func testIgnoredSchedulesPersistenceAndWidgetSnapshotFiltering() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MailPulseR2Ignored-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DigestStore(directory: tempDir)
        XCTAssertTrue(store.loadIgnoredScheduleIDs().isEmpty)

        try store.ignoreSchedule(id: "sched-1")
        try store.ignoreSchedule(id: "sched-1") // idempotent
        try store.ignoreSchedule(id: "sched-2")
        XCTAssertEqual(store.loadIgnoredScheduleIDs(), Set(["sched-1", "sched-2"]))

        try store.restoreIgnoredSchedule(id: "sched-1")
        XCTAssertEqual(store.loadIgnoredScheduleIDs(), Set(["sched-2"]))

        let now = Date(timeIntervalSince1970: 1_797_400_000)
        let s1 = ScheduleItem(
            id: "sched-1",
            title: "项目评审会",
            startDate: now.addingTimeInterval(3600),
            endDate: now.addingTimeInterval(7200),
            sourceEmailID: "e1",
            sourceEmailSubject: "评审",
            sourceSender: "张敏",
            priority: .urgent
        )
        let s2 = ScheduleItem(
            id: "sched-2",
            title: "误识别促销日期",
            startDate: now.addingTimeInterval(7200),
            endDate: now.addingTimeInterval(10800),
            sourceEmailID: "e2",
            sourceEmailSubject: "促销",
            sourceSender: "商城",
            priority: .normal
        )
        let digest = DailyDigest(
            dateKey: "2026-12-16",
            generatedAt: now,
            headline: "今日 2 封邮件",
            overviewSummary: "摘要",
            totalEmailsToday: 2,
            unreadCount: 1,
            urgentCount: 1,
            emailSummaries: [],
            scheduleItems: [s1, s2],
            emails: [],
            usedLLM: false
        )

        let filteredSnapshot = WidgetSnapshot.from(
            digest: digest,
            isSampleData: false,
            ignoredScheduleIDs: store.loadIgnoredScheduleIDs()
        )
        XCTAssertEqual(filteredSnapshot.upcomingSchedules.map(\.id), ["sched-1"])

        try store.clearIgnoredSchedules()
        XCTAssertTrue(store.loadIgnoredScheduleIDs().isEmpty)

        let emptySnapshot = WidgetSnapshot.empty
        XCTAssertEqual(emptySnapshot.totalEmailsToday, 0)
        XCTAssertEqual(emptySnapshot.headline, "等待同步今日邮件")
        XCTAssertTrue(emptySnapshot.upcomingSchedules.isEmpty)
        XCTAssertTrue(emptySnapshot.highlightEmails.isEmpty)
        XCTAssertFalse(emptySnapshot.isSampleData)
    }

    func testKeychainStoreTestRuntimeRoundTripWithoutPrompts() throws {
        let account = "test_account_\(UUID().uuidString)"
        XCTAssertNil(KeychainStore.loadSecret(account: account))

        try KeychainStore.saveSecret("super-secret-token-123", account: account)
        XCTAssertEqual(KeychainStore.loadSecret(account: account), "super-secret-token-123")

        try KeychainStore.saveSecret("updated-token-456", account: account)
        XCTAssertEqual(KeychainStore.loadSecret(account: account), "updated-token-456")

        KeychainStore.deleteSecret(account: account)
        XCTAssertNil(KeychainStore.loadSecret(account: account))
    }

    // MARK: - Round 3 EmailEngineStamp, Analysis Cache, Backward-Compatible & Fuzzy IgnoredScheduleRecord

    func testEmailEngineStampAndEmailAnalysisCacheRoundTripWithPruning() throws {
        var localSettings = AppSettings.default
        localSettings.llmConfig.model = "  gpt-4o  "
        let localStamp = EmailEngineStamp.from(settings: localSettings)
        XCTAssertEqual(localStamp.summaryEngine, .local)
        XCTAssertEqual(localStamp.scheduleEngine, .local)
        XCTAssertEqual(localStamp.classificationEngine, .local)
        XCTAssertEqual(localStamp.llmModel, "")

        var mixedSettings = localSettings
        mixedSettings.scheduleEngine = .llm
        let mixedStamp = EmailEngineStamp.from(settings: mixedSettings)
        XCTAssertEqual(mixedStamp.scheduleEngine, .llm)
        XCTAssertEqual(mixedStamp.llmModel, "gpt-4o")

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MailPulseR3Cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DigestStore(directory: tempDir)
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let freshSummary = EmailSummaryItem(
            id: "e-fresh",
            subject: "项目评审",
            senderDisplay: "张敏",
            receivedAt: now,
            summary: "下午3点开会",
            priority: .important,
            category: .meeting,
            hasSchedule: true,
            isUnread: true,
            source: .appleMail
        )
        let freshSchedule = ScheduleItem(
            id: "s-fresh",
            title: "项目评审",
            startDate: now.addingTimeInterval(3600),
            endDate: now.addingTimeInterval(7200),
            sourceEmailID: "e-fresh",
            sourceEmailSubject: "项目评审",
            sourceSender: "张敏",
            priority: .important
        )
        let freshEntry = CachedEmailAnalysis(
            emailID: "e-fresh",
            summaryItem: freshSummary,
            schedules: [freshSchedule],
            stamp: mixedStamp,
            analyzedAt: now
        )
        let staleEntry = CachedEmailAnalysis(
            emailID: "e-stale",
            summaryItem: freshSummary,
            schedules: [],
            stamp: localStamp,
            analyzedAt: now.addingTimeInterval(-8 * 24 * 3600)
        )

        try store.saveEmailAnalysisCache([
            "e-fresh": freshEntry,
            "e-stale": staleEntry
        ])

        let loaded = store.loadEmailAnalysisCache()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded["e-fresh"], freshEntry)
        XCTAssertNil(loaded["e-stale"])

        try store.clearEmailAnalysisCache()
        XCTAssertTrue(store.loadEmailAnalysisCache().isEmpty)
    }

    func testBackwardCompatibleIgnoredScheduleRecordAndFuzzyIgnoreMatching() throws {
        let legacyJSON = """
        [
          {
            "scheduleID": "legacy-sched-1",
            "ignoredAt": "2026-12-16T08:00:00Z"
          }
        ]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacyRecords = try decoder.decode([IgnoredScheduleRecord].self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyRecords.count, 1)
        XCTAssertEqual(legacyRecords[0].scheduleID, "legacy-sched-1")
        XCTAssertNil(legacyRecords[0].sourceEmailID)
        XCTAssertNil(legacyRecords[0].title)
        XCTAssertNil(legacyRecords[0].startDate)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MailPulseR3Ignored-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DigestStore(directory: tempDir)
        let cal = Calendar.current
        let baseStart = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 14, minute: 0))!

        let originalItem = ScheduleItem(
            id: "sched-orig-1",
            title: "【重要】产品季度评审会",
            startDate: baseStart,
            endDate: baseStart.addingTimeInterval(3600),
            sourceEmailID: "email-100",
            sourceEmailSubject: "产品季度评审会通知",
            sourceSender: "李敏"
        )
        try store.ignoreSchedule(originalItem)
        let records = store.loadIgnoredRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].sourceEmailID, "email-100")

        // 1. Exact ID match
        XCTAssertTrue(DigestStore.isScheduleIgnored(originalItem, records: records))

        // 2. Rephrased title + slightly shifted time (within 2h on same day) from same email
        let rephrasedTitleSameDay = ScheduleItem(
            id: "sched-llm-new-id",
            title: "产品季度评审会",
            startDate: baseStart.addingTimeInterval(2 * 3600),
            endDate: baseStart.addingTimeInterval(3 * 3600),
            sourceEmailID: "email-100",
            sourceEmailSubject: "产品季度评审会通知",
            sourceSender: "李敏"
        )
        XCTAssertTrue(DigestStore.isScheduleIgnored(rephrasedTitleSameDay, records: records))

        // 3. Completely different title but within 30min on same email
        let within30MinDiffTitle = ScheduleItem(
            id: "sched-llm-diff-title",
            title: "Q4 汇报讨论",
            startDate: baseStart.addingTimeInterval(20 * 60),
            endDate: baseStart.addingTimeInterval(3600),
            sourceEmailID: "email-100",
            sourceEmailSubject: "产品季度评审会通知",
            sourceSender: "李敏"
        )
        XCTAssertTrue(DigestStore.isScheduleIgnored(within30MinDiffTitle, records: records))

        // 4. Different email should NOT match
        let differentEmail = ScheduleItem(
            id: "sched-other-email",
            title: "产品季度评审会",
            startDate: baseStart,
            endDate: baseStart.addingTimeInterval(3600),
            sourceEmailID: "email-200",
            sourceEmailSubject: "产品季度评审会",
            sourceSender: "王五"
        )
        XCTAssertFalse(DigestStore.isScheduleIgnored(differentEmail, records: records))

        // 5. WidgetSnapshot filtering with ignoredRecords
        let digest = DailyDigest(
            dateKey: "2026-12-17",
            generatedAt: baseStart,
            headline: "今日日程",
            overviewSummary: "摘要",
            totalEmailsToday: 2,
            unreadCount: 1,
            urgentCount: 0,
            emailSummaries: [],
            scheduleItems: [rephrasedTitleSameDay, differentEmail],
            emails: [],
            usedLLM: true
        )
        let snapshot = WidgetSnapshot.from(digest: digest, isSampleData: false, ignoredRecords: records)
        XCTAssertEqual(snapshot.upcomingSchedules.map(\.id), ["sched-other-email"])

        // 6. Restore by ScheduleItem clears fuzzy-matched record
        try store.restoreIgnoredSchedule(rephrasedTitleSameDay)
        XCTAssertTrue(store.loadIgnoredRecords().isEmpty)
    }
}
