import XCTest
@testable import MailPulseCore

final class IntelligenceCalendarTests: XCTestCase {
    private var calendar: Calendar {
        Calendar.current
    }

    // Wednesday, Dec 16, 2026 09:00:00
    private func makeReferenceDate() -> Date {
        makeDate(year: 2026, month: 12, day: 16, hour: 9, minute: 0)
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int, minute: Int) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps)!
    }

    private func makeEmail(
        id: String = UUID().uuidString,
        subject: String,
        body: String,
        receivedAt: Date? = nil,
        isUnread: Bool = true,
        isFlagged: Bool = false,
        source: MailSourceKind = .appleMail
    ) -> EmailMessage {
        let date = receivedAt ?? makeReferenceDate()
        return EmailMessage(
            id: id,
            accountID: "acc-1",
            accountName: "Test Account",
            source: source,
            subject: subject,
            senderName: "测试发件人",
            senderAddress: "sender@example.com",
            receivedAt: date,
            bodyPlainText: body,
            snippet: String(body.prefix(80)),
            isUnread: isUnread,
            isFlagged: isFlagged,
            mailboxName: "INBOX"
        )
    }

    // MARK: - ScheduleExtractor Date & Time Parsing

    func testChineseRelativeDateAndTimePatterns() {
        let ref = makeReferenceDate() // Wed 2026-12-16
        let extractor = ScheduleExtractor()

        let cases: [(subject: String, body: String, expectedStart: Date, expectedEnd: Date?, isAllDay: Bool)] = [
            (
                "项目同步会",
                "请参加今天下午3点的项目同步会。",
                makeDate(year: 2026, month: 12, day: 16, hour: 15, minute: 0),
                makeDate(year: 2026, month: 12, day: 16, hour: 16, minute: 0),
                false
            ),
            (
                "系统发布窗口",
                "部署将于今晚20:00开始。",
                makeDate(year: 2026, month: 12, day: 16, hour: 20, minute: 0),
                nil,
                false
            ),
            (
                "设计评审",
                "请于明天上午10:30准时参会。",
                makeDate(year: 2026, month: 12, day: 17, hour: 10, minute: 30),
                nil,
                false
            ),
            (
                "园区开放日",
                "园区开放日安排在后天。",
                makeDate(year: 2026, month: 12, day: 18, hour: 0, minute: 0),
                makeDate(year: 2026, month: 12, day: 19, hour: 0, minute: 0),
                true
            ),
            (
                "财务审批节点",
                "请于本周五 16:00前提交审批单。",
                makeDate(year: 2026, month: 12, day: 18, hour: 16, minute: 0),
                nil,
                false
            ),
            (
                "学术研讨会",
                "下周一上午9点半召开组会。",
                makeDate(year: 2026, month: 12, day: 21, hour: 9, minute: 30),
                nil,
                false
            ),
            (
                "紧急材料提交",
                "截止时间：今晚20:00",
                makeDate(year: 2026, month: 12, day: 16, hour: 20, minute: 0),
                makeDate(year: 2026, month: 12, day: 16, hour: 20, minute: 30),
                false
            )
        ]

        for (index, testCase) in cases.enumerated() {
            let email = makeEmail(id: "zh-\(index)", subject: testCase.subject, body: testCase.body, receivedAt: ref)
            let items = extractor.extractSchedules(from: [email], referenceDate: ref)
            XCTAssertEqual(items.count, 1, "Expected 1 schedule for case \(index): \(testCase.body)")
            guard let item = items.first else { continue }
            XCTAssertEqual(item.startDate, testCase.expectedStart, "Start mismatch for: \(testCase.body)")
            if let expectedEnd = testCase.expectedEnd {
                XCTAssertEqual(item.endDate, expectedEnd, "End mismatch for: \(testCase.body)")
            }
            XCTAssertEqual(item.isAllDay, testCase.isAllDay, "isAllDay mismatch for: \(testCase.body)")
        }
    }

    func testExplicitAndEnglishDateTimePatterns() {
        let ref = makeReferenceDate() // Wed 2026-12-16
        let extractor = ScheduleExtractor()

        let cases: [(body: String, start: Date, end: Date?)] = [
            (
                "年度总结会定于 2026年12月18日 14:00-15:30 举行。",
                makeDate(year: 2026, month: 12, day: 18, hour: 14, minute: 0),
                makeDate(year: 2026, month: 12, day: 18, hour: 15, minute: 30)
            ),
            (
                "核心网络维护将于 12月20日 09:00至11:00 进行。",
                makeDate(year: 2026, month: 12, day: 20, hour: 9, minute: 0),
                makeDate(year: 2026, month: 12, day: 20, hour: 11, minute: 0)
            ),
            (
                "Project sync scheduled on 12/22 14:30.",
                makeDate(year: 2026, month: 12, day: 22, hour: 14, minute: 30),
                nil
            ),
            (
                "Architecture review on Dec 18 at 2:30 PM.",
                makeDate(year: 2026, month: 12, day: 18, hour: 14, minute: 30),
                nil
            ),
            (
                "Let us catch up tomorrow at 10am.",
                makeDate(year: 2026, month: 12, day: 17, hour: 10, minute: 0),
                nil
            )
        ]

        for (index, testCase) in cases.enumerated() {
            let email = makeEmail(id: "en-\(index)", subject: "Schedule \(index)", body: testCase.body, receivedAt: ref)
            let items = extractor.extractSchedules(from: [email], referenceDate: ref)
            XCTAssertEqual(items.count, 1, "Expected 1 schedule for: \(testCase.body)")
            guard let item = items.first else { continue }
            XCTAssertEqual(item.startDate, testCase.start, "Start mismatch for: \(testCase.body)")
            if let expectedEnd = testCase.end {
                XCTAssertEqual(item.endDate, expectedEnd, "End mismatch for: \(testCase.body)")
            }
        }
    }

    func testLocationAndOnlineMeetingLinkExtraction() {
        let ref = makeReferenceDate()
        let extractor = ScheduleExtractor()

        let zoomEmail = makeEmail(
            id: "loc-zoom",
            subject: "Zoom Architecture Sync",
            body: "Join us tomorrow at 10am via https://zoom.us/j/1234567890",
            receivedAt: ref
        )
        let tencentEmail = makeEmail(
            id: "loc-tencent",
            subject: "项目评审会",
            body: "今天下午3点开会，地点：科研楼3楼302会议室，腾讯会议 882-391-004。",
            receivedAt: ref
        )
        let teamsEmail = makeEmail(
            id: "loc-teams",
            subject: "Partner Call",
            body: "Meeting on Dec 18 at 2:30 PM: https://teams.microsoft.com/l/meetup-join/abc123",
            receivedAt: ref
        )
        let feishuEmail = makeEmail(
            id: "loc-feishu",
            subject: "周例会",
            body: "明天上午10:30 飞书会议 https://vc.feishu.cn/j/99887766",
            receivedAt: ref
        )

        let zoomItems = extractor.extractSchedules(from: [zoomEmail], referenceDate: ref)
        XCTAssertEqual(zoomItems.first?.location, "https://zoom.us/j/1234567890")

        let tencentItems = extractor.extractSchedules(from: [tencentEmail], referenceDate: ref)
        XCTAssertTrue(tencentItems.first?.location?.contains("科研楼3楼302会议室") == true)

        let teamsItems = extractor.extractSchedules(from: [teamsEmail], referenceDate: ref)
        XCTAssertEqual(teamsItems.first?.location, "https://teams.microsoft.com/l/meetup-join/abc123")

        let feishuItems = extractor.extractSchedules(from: [feishuEmail], referenceDate: ref)
        XCTAssertEqual(feishuItems.first?.location, "https://vc.feishu.cn/j/99887766")
    }

    func testDeduplicationAcrossReplyThreadsAndQuotedText() {
        let ref = makeReferenceDate()
        let extractor = ScheduleExtractor()

        let original = makeEmail(
            id: "thread-1",
            subject: "Q4产品评审会",
            body: "各位好，请于明天上午10:30在3楼302会议室参加Q4产品评审会。",
            receivedAt: ref
        )
        let reply = makeEmail(
            id: "thread-2",
            subject: "Re: Q4产品评审会",
            body: """
            收到，我会准时参加明天上午10:30的Q4产品评审会。

            -----Original Message-----
            From: 张敏
            各位好，请于明天上午10:30在3楼302会议室参加Q4产品评审会。
            """,
            receivedAt: ref.addingTimeInterval(1800)
        )

        let items = extractor.extractSchedules(from: [original, reply], referenceDate: ref)
        XCTAssertEqual(items.count, 1, "Overlapping schedules from reply threads should deduplicate to 1")
        XCTAssertEqual(items.first?.location, "3楼302会议室")
    }

    // MARK: - DigestSummarizer

    func testDigestSummarizerClassificationAndHeadline() {
        let ref = makeReferenceDate()
        let emails = DigestPipeline.demoEmails(referenceDate: ref)
        let schedules = ScheduleExtractor().extractSchedules(from: emails, referenceDate: ref)
        let digest = DigestSummarizer().buildDigest(emails: emails, scheduleItems: schedules, date: ref, usedLLM: false)

        XCTAssertEqual(digest.totalEmailsToday, 6)
        XCTAssertEqual(digest.unreadCount, 3)
        XCTAssertGreaterThanOrEqual(digest.urgentCount, 1)
        XCTAssertFalse(digest.headline.isEmpty)
        XCTAssertFalse(digest.overviewSummary.isEmpty)
        XCTAssertFalse(digest.usedLLM)

        let categories = Set(digest.emailSummaries.map(\.category))
        XCTAssertTrue(categories.contains(.deadline))
        XCTAssertTrue(categories.contains(.travel))
        XCTAssertTrue(categories.contains(.approval))
        XCTAssertTrue(categories.contains(.meeting))
        XCTAssertTrue(categories.contains(.notice))

        // Sorted by priority first (urgent before normal)
        if let firstPriority = digest.emailSummaries.first?.priority,
           let lastPriority = digest.emailSummaries.last?.priority
        {
            XCTAssertLessThanOrEqual(firstPriority, lastPriority)
        }
    }

    // MARK: - OpenAIClient

    func testOpenAIClientURLAndResponseMergeAndFallback() async throws {
        let url1 = OpenAIClient.buildChatCompletionsURL(from: "https://api.openai.com/v1/")
        XCTAssertEqual(url1?.absoluteString, "https://api.openai.com/v1/chat/completions")

        let url2 = OpenAIClient.buildChatCompletionsURL(from: "https://example.com/v1/chat/completions")
        XCTAssertEqual(url2?.absoluteString, "https://example.com/v1/chat/completions")

        XCTAssertNil(OpenAIClient.buildChatCompletionsURL(from: "not-a-url"))

        let ref = makeReferenceDate()
        let emails = [
            makeEmail(id: "e1", subject: "项目评审会", body: "今天下午3点开会。", receivedAt: ref)
        ]
        let schedules = ScheduleExtractor().extractSchedules(from: emails, referenceDate: ref)
        let fallback = DigestSummarizer().buildDigest(emails: emails, scheduleItems: schedules, date: ref)

        // Disabled config falls back immediately without network call
        let disabledResult = try await OpenAIClient().enhanceDigest(
            emails: emails,
            fallbackDigest: fallback,
            config: LLMConfig(isEnabled: false, baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
            apiKey: "sk-test"
        )
        XCTAssertEqual(disabledResult.headline, fallback.headline)
        XCTAssertFalse(disabledResult.usedLLM)

        // Empty API key falls back gracefully
        let emptyKeyResult = try await OpenAIClient().enhanceDigest(
            emails: emails,
            fallbackDigest: fallback,
            config: LLMConfig(isEnabled: true, baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
            apiKey: "   "
        )
        XCTAssertEqual(emptyKeyResult.headline, fallback.headline)
        XCTAssertFalse(emptyKeyResult.usedLLM)

        // Merge JSON response wrapped in markdown fence
        let responseJSON = """
        {
          "choices": [
            {
              "message": {
                "content": "```json\\n{\\"headline\\": \\"AI精炼：今日1场核心评审\\", \\"overviewSummary\\": \\"重点关注下午3点项目评审会。\\", \\"summaries\\": [{\\"id\\": \\"e1\\", \\"summary\\": \\"下午3点参加项目评审会。\\", \\"priority\\": \\"urgent\\", \\"category\\": \\"meeting\\"}]}\\n```"
              }
            }
          ]
        }
        """.data(using: .utf8)!

        let merged = OpenAIClient.mergeResponseData(responseJSON, into: fallback)
        XCTAssertNotNil(merged)
        XCTAssertEqual(merged?.headline, "AI精炼：今日1场核心评审")
        XCTAssertEqual(merged?.overviewSummary, "重点关注下午3点项目评审会。")
        XCTAssertEqual(merged?.usedLLM, true)
        XCTAssertEqual(merged?.urgentCount, 1)
        XCTAssertEqual(merged?.emailSummaries.first?.summary, "下午3点参加项目评审会。")
    }

    // MARK: - DigestPipeline & Demo Emails

    func testDigestPipelineDemoEmailsAndCalendarMapPreservation() async {
        let ref = makeReferenceDate()
        let demo = DigestPipeline.demoEmails(referenceDate: ref)
        XCTAssertEqual(demo.count, 6)

        let pipeline = DigestPipeline()
        var settings = AppSettings.default
        settings.llmConfig.isEnabled = false

        let firstDigest = await pipeline.process(
            emails: demo,
            settings: settings,
            existingCalendarMap: [:],
            referenceDate: ref
        )
        XCTAssertGreaterThanOrEqual(firstDigest.scheduleItems.count, 6)
        XCTAssertTrue(firstDigest.scheduleItems.allSatisfy { !$0.isAddedToCalendar })

        guard let targetItem = firstDigest.scheduleItems.first else {
            XCTFail("Expected at least one extracted schedule item from demo emails")
            return
        }

        let record = AddedCalendarRecord(
            eventIdentifier: "ek-event-12345",
            calendarName: "工作",
            addedAt: ref
        )
        let secondDigest = await pipeline.process(
            emails: demo,
            settings: settings,
            existingCalendarMap: [targetItem.id: record],
            referenceDate: ref
        )

        let matched = secondDigest.scheduleItems.first { $0.id == targetItem.id }
        XCTAssertNotNil(matched)
        XCTAssertEqual(matched?.isAddedToCalendar, true)
        XCTAssertEqual(matched?.calendarEventIdentifier, "ek-event-12345")
        XCTAssertEqual(matched?.addedCalendarName, "工作")
    }

    // MARK: - CalendarService

    func testCalendarServiceStatusAndModels() {
        let status = CalendarService.shared.authorizationStatus()
        let validStatuses: [CalendarAuthStatus] = [.authorized, .denied, .restricted, .notDetermined]
        XCTAssertTrue(validStatuses.contains(status))

        let info = CalendarInfo(id: "cal-1", title: "工作", sourceTitle: "iCloud", colorHex: "#2563EB")
        XCTAssertEqual(info.id, "cal-1")
        XCTAssertEqual(info.title, "工作")

        XCTAssertFalse(CalendarService.shared.eventExists(identifier: ""))
    }
}
