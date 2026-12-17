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

    private func makeSampleWorkEmails(referenceDate: Date) -> [EmailMessage] {
        let startOfDay = calendar.startOfDay(for: referenceDate)
        func todayAt(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(byAdding: DateComponents(hour: hour, minute: minute), to: startOfDay) ?? referenceDate
        }

        return [
            EmailMessage(
                id: "sample-email-01",
                accountID: "apple-mail-work",
                accountName: "Apple Mail (工作)",
                source: .appleMail,
                subject: "Q4核心产品项目评审会通知",
                senderName: "张敏 (PMO)",
                senderAddress: "min.zhang@corp.cn",
                receivedAt: todayAt(8, 30),
                bodyPlainText: "请准时参加今天下午3点的Q4核心产品项目评审会，地点：科研楼3楼302会议室（腾讯会议 882-391-004）。",
                snippet: "今天下午3点Q4核心产品项目评审会",
                isUnread: true,
                isFlagged: true,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "sample-email-02",
                accountID: "imap-work",
                accountName: "工作邮箱 (IMAP)",
                source: .imapSMTP,
                subject: "【紧急】年度科研基金申报材料最终确认",
                senderName: "科研办李老师",
                senderAddress: "research-office@univ.edu.cn",
                receivedAt: todayAt(9, 15),
                bodyPlainText: "截止时间：今晚20:00前提交至申报系统，逾期将无法补交。",
                snippet: "截止时间：今晚20:00前提交至申报系统",
                isUnread: true,
                isFlagged: true,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "sample-email-03",
                accountID: "apple-mail-personal",
                accountName: "Apple Mail (个人)",
                source: .appleMail,
                subject: "行程确认单：CA1501 北京首都T3 -> 上海虹桥T2",
                senderName: "国航商旅服务",
                senderAddress: "booking@airchina.com",
                receivedAt: todayAt(9, 50),
                bodyPlainText: "起飞时间：明天上午10:30（CA1501），地点：北京首都国际机场 T3 航站楼。",
                snippet: "明天上午10:30 CA1501起飞",
                isUnread: false,
                isFlagged: false,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "sample-email-04",
                accountID: "imap-work",
                accountName: "工作邮箱 (IMAP)",
                source: .imapSMTP,
                subject: "Re: 实验室设备采购报销审批复核",
                senderName: "陈财务",
                senderAddress: "finance@corp.cn",
                receivedAt: todayAt(10, 25),
                bodyPlainText: "请于本周五 16:00前在OA系统完成二级审批签字。",
                snippet: "本周五 16:00前完成审批签字",
                isUnread: true,
                isFlagged: false,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "sample-email-05",
                accountID: "imap-academic",
                accountName: "学术邮箱 (IMAP)",
                source: .imapSMTP,
                subject: "Weekly AI & Systems Seminar",
                senderName: "Prof. David Lin",
                senderAddress: "d.lin@cs-lab.edu",
                receivedAt: todayAt(11, 10),
                bodyPlainText: "Our weekly seminar will be held next Monday at 9:30 AM (下周一上午9点半). Zoom: https://zoom.us/j/9482716350",
                snippet: "Next Monday at 9:30 AM via Zoom",
                isUnread: false,
                isFlagged: false,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "sample-email-06",
                accountID: "apple-mail-work",
                accountName: "Apple Mail (工作)",
                source: .appleMail,
                subject: "信息中心系统例行维护及技术周报通知",
                senderName: "IT运维中心",
                senderAddress: "it-notice@corp.cn",
                receivedAt: todayAt(11, 45),
                bodyPlainText: "信息中心将于12月20日 09:00至11:00进行核心网络例行升级维护，请提前做好准备。",
                snippet: "12月20日 09:00至11:00核心网络维护",
                isUnread: false,
                isFlagged: false,
                mailboxName: "INBOX"
            )
        ]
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

    func testRound2RecallEnhancements() {
        let ref = makeReferenceDate() // Wed 2026-12-16
        let extractor = ScheduleExtractor()

        // 1. Forwarded email body dates preserved while metadata headers stripped
        let forwarded = makeEmail(
            id: "fwd-1",
            subject: "Fwd: 课题组中期答辩安排",
            body: """
            请查收转发通知。

            ---------- 转发的邮件 ----------
            发件人: 教务处 <jwc@univ.edu.cn>
            发送时间: 2026年12月14日 18:00
            主题: 课题组中期答辩安排

            各位老师同学，中期答辩将于明天上午10:30在信息楼402会议室举行。
            """,
            receivedAt: ref
        )
        let fwdItems = extractor.extractSchedules(from: [forwarded], referenceDate: ref)
        XCTAssertEqual(fwdItems.count, 1, "Should extract forwarded body schedule and ignore Sent header")
        XCTAssertEqual(fwdItems.first?.startDate, makeDate(year: 2026, month: 12, day: 17, hour: 10, minute: 30))
        XCTAssertEqual(fwdItems.first?.location, "信息楼402会议室")

        // 2. Multi-line 日期： / 时间：
        let multiLine = makeEmail(
            id: "multiline-1",
            subject: "年度战略研讨会",
            body: """
            日期：2026年12月18日
            时间：14:00-15:30
            地点：主楼B座501会议室
            """,
            receivedAt: ref
        )
        let multiItems = extractor.extractSchedules(from: [multiLine], referenceDate: ref)
        XCTAssertEqual(multiItems.count, 1)
        XCTAssertEqual(multiItems.first?.startDate, makeDate(year: 2026, month: 12, day: 18, hour: 14, minute: 0))
        XCTAssertEqual(multiItems.first?.endDate, makeDate(year: 2026, month: 12, day: 18, hour: 15, minute: 30))
        XCTAssertEqual(multiItems.first?.location, "主楼B座501会议室")

        // 3. Weekday annotations between date & time
        let weekdayAnnotated = makeEmail(
            id: "wk-1",
            subject: "技术架构评审",
            body: "会议时间定在12月18日（周五）14:00。",
            receivedAt: ref
        )
        let wkItems = extractor.extractSchedules(from: [weekdayAnnotated], referenceDate: ref)
        XCTAssertEqual(wkItems.count, 1)
        XCTAssertEqual(wkItems.first?.startDate, makeDate(year: 2026, month: 12, day: 18, hour: 14, minute: 0))

        let enAnnotated = makeEmail(
            id: "wk-2",
            subject: "Design Sync",
            body: "Meeting on 2026-12-18 (Fri) 14:00.",
            receivedAt: ref
        )
        let enWkItems = extractor.extractSchedules(from: [enAnnotated], referenceDate: ref)
        XCTAssertEqual(enWkItems.count, 1)
        XCTAssertEqual(enWkItems.first?.startDate, makeDate(year: 2026, month: 12, day: 18, hour: 14, minute: 0))

        // 4. Dot format, bare weekday, Chinese numerals, multi-day range, time-only today cue
        let dotEmail = makeEmail(id: "dot-1", subject: "产品发布沟通", body: "会议时间：12.22 14:30", receivedAt: ref)
        XCTAssertEqual(extractor.extractSchedules(from: [dotEmail], referenceDate: ref).first?.startDate,
                       makeDate(year: 2026, month: 12, day: 22, hour: 14, minute: 30))

        let bareWeekday = makeEmail(id: "bare-wk", subject: "周会", body: "周五 14:00准时开会。", receivedAt: ref)
        XCTAssertEqual(extractor.extractSchedules(from: [bareWeekday], referenceDate: ref).first?.startDate,
                       makeDate(year: 2026, month: 12, day: 18, hour: 14, minute: 0))

        let zhNumeral = makeEmail(id: "zh-num", subject: "学术年会", body: "学术年会将于十二月十八日上午9点开幕。", receivedAt: ref)
        XCTAssertEqual(extractor.extractSchedules(from: [zhNumeral], referenceDate: ref).first?.startDate,
                       makeDate(year: 2026, month: 12, day: 18, hour: 9, minute: 0))

        let rangeEmail = makeEmail(id: "range-1", subject: "冬季学术论坛", body: "论坛将于12月18日-20日举行。", receivedAt: ref)
        let rangeItems = extractor.extractSchedules(from: [rangeEmail], referenceDate: ref)
        XCTAssertEqual(rangeItems.count, 1)
        XCTAssertEqual(rangeItems.first?.isAllDay, true)
        XCTAssertEqual(rangeItems.first?.startDate, makeDate(year: 2026, month: 12, day: 18, hour: 0, minute: 0))
        XCTAssertEqual(rangeItems.first?.endDate, makeDate(year: 2026, month: 12, day: 21, hour: 0, minute: 0))

        let timeOnly = makeEmail(id: "time-only", subject: "临时沟通", body: "下午3点在302会议室开会。", receivedAt: ref)
        let timeOnlyItems = extractor.extractSchedules(from: [timeOnly], referenceDate: ref)
        XCTAssertEqual(timeOnlyItems.count, 1)
        XCTAssertEqual(timeOnlyItems.first?.startDate, makeDate(year: 2026, month: 12, day: 16, hour: 15, minute: 0))

        // 5. Multiple body milestones produce distinct titles
        let multiMilestone = makeEmail(
            id: "milestones",
            subject: "项目结题工作安排",
            body: """
            请各位注意以下节点：
            12月18日 10:00：初稿提交；
            12月22日 14:00：专家评审。
            """,
            receivedAt: ref
        )
        let milestoneItems = extractor.extractSchedules(from: [multiMilestone], referenceDate: ref)
        XCTAssertEqual(milestoneItems.count, 2)
        XCTAssertNotEqual(milestoneItems[0].title, milestoneItems[1].title)
        XCTAssertTrue(milestoneItems[0].title.contains("初稿提交"))
        XCTAssertTrue(milestoneItems[1].title.contains("专家评审"))
    }

    func testRound2PrecisionAndNoiseRejection() {
        let ref = makeReferenceDate() // Wed 2026-12-16
        let extractor = ScheduleExtractor()

        let nonScheduleEmails: [EmailMessage] = [
            makeEmail(
                id: "noise-promo",
                subject: "【双十二特惠】限时满300减50优惠券今日生效",
                body: "限时特惠12月18日20:00开抢，点击立减！退订请点击 unsubscribe。",
                receivedAt: ref
            ),
            makeEmail(
                id: "noise-otp",
                subject: "安全提醒：您的登录验证码",
                body: "您的验证码为 839201，5分钟内有效。发送时间：2026-12-16 09:30。",
                receivedAt: ref
            ),
            makeEmail(
                id: "noise-newsletter",
                subject: "Swift Weekly Digest #412",
                body: "技术周刊本期看点：Version 6.1 release notes and community highlights. Published: Dec 16, 2026.",
                receivedAt: ref
            ),
            makeEmail(
                id: "noise-receipt",
                subject: "您的订单已签收",
                body: "快递已到达驿站并已签收，交易成功，下单时间：2026-12-15 12:00。",
                receivedAt: ref
            ),
            makeEmail(
                id: "noise-signature",
                subject: "项目进展说明",
                body: """
                相关材料已整理完毕，请查收附件。
                此致
                张三
                2026年12月16日
                """,
                receivedAt: ref
            ),
            makeEmail(
                id: "noise-copyright",
                subject: "系统公告",
                body: "感谢您使用本平台服务。\nCopyright 2026 Example Corp. 版权所有。",
                receivedAt: ref
            ),
            makeEmail(
                id: "noise-historical",
                subject: "往期会议纪要归档",
                body: "2026年12月10日 14:00的项目例会纪要已完成归档。",
                receivedAt: ref
            ),
            makeEmail(
                id: "noise-casual",
                subject: "问候",
                body: "今天天气不错，明天我们有空再聊。版本 v2.5 已更新，费用约 12.5 元。",
                receivedAt: ref
            )
        ]

        let extracted = extractor.extractSchedules(from: nonScheduleEmails, referenceDate: ref)
        XCTAssertEqual(extracted.count, 0, "Expected 0 schedules from noise/non-schedule emails, got: \(extracted.map { "\($0.sourceEmailID): \($0.title)" })")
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

        XCTAssertEqual(extractor.extractSchedules(from: [zoomEmail], referenceDate: ref).first?.location, "https://zoom.us/j/1234567890")
        XCTAssertTrue(extractor.extractSchedules(from: [tencentEmail], referenceDate: ref).first?.location?.contains("科研楼3楼302会议室") == true)
        XCTAssertEqual(extractor.extractSchedules(from: [teamsEmail], referenceDate: ref).first?.location, "https://teams.microsoft.com/l/meetup-join/abc123")
        XCTAssertEqual(extractor.extractSchedules(from: [feishuEmail], referenceDate: ref).first?.location, "https://vc.feishu.cn/j/99887766")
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

    func testDigestSummarizerClassificationAndMarketingPriority() {
        let ref = makeReferenceDate()
        let workEmails = makeSampleWorkEmails(referenceDate: ref)
        let promo = makeEmail(
            id: "promo-1",
            subject: "【紧急抢购】今晚限时满减优惠券",
            body: "立即抢购，满200立减50，退订点击 unsubscribe。",
            receivedAt: ref
        )
        let otp = makeEmail(
            id: "otp-1",
            subject: "登录验证码提醒",
            body: "您的验证码为 123456，请立即确认是否本人操作。",
            receivedAt: ref
        )

        let allEmails = workEmails + [promo, otp]
        let schedules = ScheduleExtractor().extractSchedules(from: allEmails, referenceDate: ref)
        let digest = DigestSummarizer().buildDigest(emails: allEmails, scheduleItems: schedules, date: ref, usedLLM: false)

        XCTAssertEqual(digest.totalEmailsToday, 8)
        XCTAssertFalse(digest.headline.isEmpty)
        XCTAssertFalse(digest.overviewSummary.contains("示例邮件"))

        let promoSummary = digest.emailSummaries.first { $0.id == "promo-1" }
        XCTAssertEqual(promoSummary?.priority, .normal)
        XCTAssertEqual(promoSummary?.hasSchedule, false)

        let otpSummary = digest.emailSummaries.first { $0.id == "otp-1" }
        XCTAssertEqual(otpSummary?.priority, .normal)
        XCTAssertEqual(otpSummary?.hasSchedule, false)

        let emptyDigest = DigestSummarizer().buildDigest(emails: [], scheduleItems: [], date: ref)
        XCTAssertFalse(emptyDigest.overviewSummary.contains("示例"))

        let categories = Set(digest.emailSummaries.map(\.category))
        XCTAssertTrue(categories.contains(.deadline))
        XCTAssertTrue(categories.contains(.travel))
        XCTAssertTrue(categories.contains(.approval))
        XCTAssertTrue(categories.contains(.meeting))
        XCTAssertTrue(categories.contains(.notice))
    }

    // MARK: - OpenAIClient

    func testOpenAIClientModelsAndAnalyzeParsing() async throws {
        XCTAssertEqual(
            OpenAIClient.buildModelsURL(from: "https://api.openai.com/v1/chat/completions")?.absoluteString,
            "https://api.openai.com/v1/models"
        )
        XCTAssertEqual(
            OpenAIClient.buildModelsURL(from: "https://api.openai.com/v1/")?.absoluteString,
            "https://api.openai.com/v1/models"
        )

        let modelsJSON = """
        {
          "data": [
            {"id": "gpt-4o"},
            {"id": "gpt-4o-mini"},
            {"id": "gpt-4o"}
          ]
        }
        """.data(using: .utf8)!
        XCTAssertEqual(OpenAIClient.parseModelsResponse(modelsJSON), ["gpt-4o", "gpt-4o-mini"])

        let ref = makeReferenceDate()
        let e1 = makeEmail(id: "e1", subject: "项目评审会", body: "今天下午3点开会。", receivedAt: ref)
        let e2 = makeEmail(id: "e2", subject: "技术周刊", body: "本周精选阅读。", receivedAt: ref)
        let localSchedules = ScheduleExtractor().extractSchedules(from: [e1, e2], referenceDate: ref)
        let fallback = DigestSummarizer().buildDigest(emails: [e1, e2], scheduleItems: localSchedules, date: ref)

        let analyzeJSON = """
        {
          "choices": [
            {
              "message": {
                "content": "```json\\n{\\"headline\\": \\"AI摘要：今日1场项目评审\\", \\"overviewSummary\\": \\"重点关注下午3点评审。\\", \\"summaries\\": [{\\"id\\": \\"e1\\", \\"summary\\": \\"下午3点召开项目评审会。\\", \\"priority\\": \\"urgent\\", \\"category\\": \\"meeting\\"}, {\\"id\\": \\"e2\\", \\"summary\\": \\"本周技术周刊，可稍后阅读。\\", \\"priority\\": \\"normal\\", \\"category\\": \\"notice\\"}], \\"schedules\\": [{\\"sourceEmailID\\": \\"e1\\", \\"title\\": \\"项目评审会\\", \\"startISO8601\\": \\"2026-12-16 15:00\\", \\"endISO8601\\": \\"2026-12-16 16:30\\", \\"isAllDay\\": false, \\"location\\": \\"302会议室\\", \\"notes\\": \\"准备评审材料\\", \\"priority\\": \\"urgent\\"}]}\\n```"
              }
            }
          ]
        }
        """.data(using: .utf8)!

        // Schedule-only LLM mode preserves local summaries & classification while replacing schedules
        let scheduleOnly = OpenAIClient.parseAndApplyAnalyzeResponse(
            analyzeJSON,
            emails: [e1, e2],
            fallback: fallback,
            summaryWithLLM: false,
            scheduleWithLLM: true,
            classificationWithLLM: false,
            referenceDate: ref
        )
        XCTAssertNotNil(scheduleOnly)
        XCTAssertEqual(scheduleOnly?.scheduleUsedLLM, true)
        XCTAssertEqual(scheduleOnly?.summaryUsedLLM, false)
        XCTAssertEqual(scheduleOnly?.classificationUsedLLM, false)
        XCTAssertEqual(scheduleOnly?.usedLLM, true)
        XCTAssertEqual(scheduleOnly?.headline, fallback.headline)
        XCTAssertEqual(scheduleOnly?.scheduleItems.count, 1)
        XCTAssertEqual(scheduleOnly?.scheduleItems.first?.location, "302会议室")

        // All 3 LLM modes active
        let fullLLM = OpenAIClient.parseAndApplyAnalyzeResponse(
            analyzeJSON,
            emails: [e1, e2],
            fallback: fallback,
            summaryWithLLM: true,
            scheduleWithLLM: true,
            classificationWithLLM: true,
            referenceDate: ref
        )
        XCTAssertEqual(fullLLM?.summaryUsedLLM, true)
        XCTAssertEqual(fullLLM?.scheduleUsedLLM, true)
        XCTAssertEqual(fullLLM?.classificationUsedLLM, true)
        XCTAssertEqual(fullLLM?.headline, "AI摘要：今日1场项目评审")
        XCTAssertEqual(fullLLM?.urgentCount, 1)
    }

    // MARK: - DigestPipeline Engine Flags & Calendar Map Preservation

    func testDigestPipelineEngineFlagsAndCalendarMapPreservation() async {
        let ref = makeReferenceDate()
        let emails = makeSampleWorkEmails(referenceDate: ref)
        let pipeline = DigestPipeline()

        // 1. Local engines only
        let localSettings = AppSettings.default
        let firstDigest = await pipeline.process(
            emails: emails,
            settings: localSettings,
            existingCalendarMap: [:],
            referenceDate: ref
        )
        XCTAssertFalse(firstDigest.usedLLM)
        XCTAssertFalse(firstDigest.summaryUsedLLM)
        XCTAssertFalse(firstDigest.scheduleUsedLLM)
        XCTAssertFalse(firstDigest.classificationUsedLLM)
        XCTAssertNil(firstDigest.llmFallbackNote)
        XCTAssertGreaterThanOrEqual(firstDigest.scheduleItems.count, 6)

        // 2. Calendar map preservation across refreshes
        guard let targetItem = firstDigest.scheduleItems.first else {
            XCTFail("Expected schedule item")
            return
        }
        let record = AddedCalendarRecord(eventIdentifier: "ek-123", calendarName: "工作", addedAt: ref)
        let secondDigest = await pipeline.process(
            emails: emails,
            settings: localSettings,
            existingCalendarMap: [targetItem.id: record],
            referenceDate: ref
        )
        let matched = secondDigest.scheduleItems.first { $0.id == targetItem.id }
        XCTAssertEqual(matched?.isAddedToCalendar, true)
        XCTAssertEqual(matched?.calendarEventIdentifier, "ek-123")
        XCTAssertEqual(matched?.addedCalendarName, "工作")

        // 3. Selecting LLM engine without valid config/key falls back cleanly with note
        var llmSettings = AppSettings.default
        llmSettings.scheduleEngine = .llm
        llmSettings.llmConfig.baseURL = "invalid-url"
        let fallbackDigest = await pipeline.process(
            emails: emails,
            settings: llmSettings,
            existingCalendarMap: [targetItem.id: record],
            referenceDate: ref
        )
        XCTAssertFalse(fallbackDigest.usedLLM)
        XCTAssertNotNil(fallbackDigest.llmFallbackNote)
        XCTAssertEqual(fallbackDigest.scheduleItems.first(where: { $0.id == targetItem.id })?.isAddedToCalendar, true)
    }

    // MARK: - Round 3: Lazy Incremental Processing & Fuzzy Ignore

    func testLazySyncSkipPartialAndLightweightMetadataRefresh() async {
        let ref = makeReferenceDate()
        var emails = makeSampleWorkEmails(referenceDate: ref)
        let pipeline = DigestPipeline()
        let settings = AppSettings.default

        // Initial lazy sync (all 6 emails new)
        let initial = await pipeline.processIncremental(
            emails: emails,
            settings: settings,
            existingCalendarMap: [:],
            ignoredRecords: [],
            analysisCache: [:],
            previousDigest: nil,
            mode: .lazySync,
            referenceDate: ref
        )
        XCTAssertFalse(initial.skippedWork)
        XCTAssertEqual(initial.newlyProcessedCount, 6)
        XCTAssertEqual(initial.reusedCachedCount, 0)
        XCTAssertEqual(initial.updatedCache.count, 6)

        // Second lazy sync with identical emails + updated isUnread & new calendar record -> skips work!
        emails[0].isUnread = false
        guard let firstSchedule = initial.digest.scheduleItems.first else {
            XCTFail("Expected schedule item")
            return
        }
        let calRecord = AddedCalendarRecord(eventIdentifier: "cal-lazy-1", calendarName: "工作", addedAt: ref)

        let skipped = await pipeline.processIncremental(
            emails: emails,
            settings: settings,
            existingCalendarMap: [firstSchedule.id: calRecord],
            ignoredRecords: [],
            analysisCache: initial.updatedCache,
            previousDigest: initial.digest,
            mode: .lazySync,
            referenceDate: ref
        )
        XCTAssertTrue(skipped.skippedWork)
        XCTAssertEqual(skipped.newlyProcessedCount, 0)
        XCTAssertEqual(skipped.reusedCachedCount, 6)
        XCTAssertEqual(skipped.digest.unreadCount, 2)
        XCTAssertEqual(skipped.digest.scheduleItems.first(where: { $0.id == firstSchedule.id })?.isAddedToCalendar, true)

        // Third lazy sync with 1 brand-new email -> processes ONLY the 1 new email, reuses 6 cached!
        let newEmail = makeEmail(
            id: "sample-email-07",
            subject: "临时项目对齐会",
            body: "请于明天下午4点在401会议室参加临时项目对齐会。",
            receivedAt: ref
        )
        let partial = await pipeline.processIncremental(
            emails: emails + [newEmail],
            settings: settings,
            existingCalendarMap: [firstSchedule.id: calRecord],
            ignoredRecords: [],
            analysisCache: skipped.updatedCache,
            previousDigest: skipped.digest,
            mode: .lazySync,
            referenceDate: ref
        )
        XCTAssertFalse(partial.skippedWork)
        XCTAssertEqual(partial.newlyProcessedCount, 1)
        XCTAssertEqual(partial.reusedCachedCount, 6)
        XCTAssertEqual(partial.updatedCache.count, 7)
        XCTAssertTrue(partial.digest.scheduleItems.contains(where: { $0.sourceEmailID == "sample-email-07" }))
        XCTAssertEqual(partial.digest.scheduleItems.first(where: { $0.id == firstSchedule.id })?.isAddedToCalendar, true)
    }

    func testLazyReprocessSelectiveAndForceRecomputeWithFuzzyIgnore() async {
        let ref = makeReferenceDate()
        let emails = makeSampleWorkEmails(referenceDate: ref)
        let pipeline = DigestPipeline()
        let localSettings = AppSettings.default

        let initial = await pipeline.processIncremental(
            emails: emails,
            settings: localSettings,
            existingCalendarMap: [:],
            ignoredRecords: [],
            analysisCache: [:],
            previousDigest: nil,
            mode: .lazySync,
            referenceDate: ref
        )

        // 1. Lazy reprocess with same stamp -> skips all work
        let noChangeReprocess = await pipeline.processIncremental(
            emails: emails,
            settings: localSettings,
            existingCalendarMap: [:],
            ignoredRecords: [],
            analysisCache: initial.updatedCache,
            previousDigest: initial.digest,
            mode: .lazyReprocess,
            referenceDate: ref
        )
        XCTAssertTrue(noChangeReprocess.skippedWork)
        XCTAssertEqual(noChangeReprocess.newlyProcessedCount, 0)
        XCTAssertEqual(noChangeReprocess.reusedCachedCount, 6)

        // 2. Simulate 2 emails having an older/different stamp in cache -> selective recompute of ONLY those 2
        var mixedCache = initial.updatedCache
        let staleStamp = EmailEngineStamp(
            summaryEngine: .llm,
            scheduleEngine: .local,
            classificationEngine: .local,
            llmModel: "gpt-4o-mini"
        )
        for id in ["sample-email-01", "sample-email-02"] {
            if var entry = mixedCache[id] {
                entry.stamp = staleStamp
                mixedCache[id] = entry
            }
        }

        let selective = await pipeline.processIncremental(
            emails: emails,
            settings: localSettings,
            existingCalendarMap: [:],
            ignoredRecords: [],
            analysisCache: mixedCache,
            previousDigest: initial.digest,
            mode: .lazyReprocess,
            referenceDate: ref
        )
        XCTAssertFalse(selective.skippedWork)
        XCTAssertEqual(selective.newlyProcessedCount, 2)
        XCTAssertEqual(selective.reusedCachedCount, 4)
        XCTAssertEqual(selective.updatedCache["sample-email-01"]?.stamp, EmailEngineStamp.from(settings: localSettings))

        // 3. Force full recompute preserves calendar map AND fuzzy ignored records in headline/overview
        guard let ignoredTarget = initial.digest.scheduleItems.first,
              let calendarTarget = initial.digest.scheduleItems.last
        else {
            XCTFail("Expected schedule items")
            return
        }

        // Fuzzy ignore record (different scheduleID, same sourceEmailID + startDate + containing title)
        let fuzzyIgnored = IgnoredScheduleRecord(
            scheduleID: "old-llm-id-999",
            sourceEmailID: ignoredTarget.sourceEmailID,
            title: ignoredTarget.title,
            startDate: ignoredTarget.startDate,
            ignoredAt: ref
        )
        let calRecord = AddedCalendarRecord(eventIdentifier: "ek-force-1", calendarName: "工作", addedAt: ref)

        let forced = await pipeline.processIncremental(
            emails: emails,
            settings: localSettings,
            existingCalendarMap: [calendarTarget.id: calRecord],
            ignoredRecords: [fuzzyIgnored],
            analysisCache: selective.updatedCache,
            previousDigest: selective.digest,
            mode: .forceFullRecompute,
            referenceDate: ref
        )
        XCTAssertFalse(forced.skippedWork)
        XCTAssertEqual(forced.newlyProcessedCount, 6)
        XCTAssertEqual(forced.reusedCachedCount, 0)
        XCTAssertEqual(forced.digest.scheduleItems.first(where: { $0.id == calendarTarget.id })?.isAddedToCalendar, true)

        // Ignored target stays in scheduleItems (for the Hidden folder) AND is matched by fuzzy ignore,
        // while headline counts only the active (non-ignored) schedules!
        let activeCount = forced.digest.scheduleItems.filter {
            !DigestStore.isScheduleIgnored($0, records: [fuzzyIgnored])
        }.count
        XCTAssertEqual(activeCount, forced.digest.scheduleItems.count - 1)
        XCTAssertTrue(forced.digest.headline.contains("\(activeCount) 个日程节点"))
    }

    // MARK: - CalendarService

    func testCalendarServiceStatusAndModels() {
        let status = CalendarService.shared.authorizationStatus()
        let validStatuses: [CalendarAuthStatus] = [.authorized, .denied, .restricted, .notDetermined]
        XCTAssertTrue(validStatuses.contains(status))

        let info = CalendarInfo(id: "cal-1", title: "工作", sourceTitle: "iCloud", colorHex: "#2563EB")
        XCTAssertEqual(info.id, "cal-1")
        XCTAssertFalse(CalendarService.shared.eventExists(identifier: ""))
    }
}
