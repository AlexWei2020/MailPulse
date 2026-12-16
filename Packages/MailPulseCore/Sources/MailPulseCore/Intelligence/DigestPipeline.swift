import Foundation

public final class DigestPipeline: Sendable {
    public init() {}

    public func process(
        emails: [EmailMessage],
        settings: AppSettings,
        existingCalendarMap: [String: AddedCalendarRecord],
        referenceDate: Date = Date()
    ) async -> DailyDigest {
        let extractor = ScheduleExtractor()
        let extracted = extractor.extractSchedules(from: emails, referenceDate: referenceDate)

        let mergedSchedules: [ScheduleItem] = extracted.map { item in
            guard let record = existingCalendarMap[item.id] else {
                return item
            }
            return ScheduleItem(
                id: item.id,
                title: item.title,
                startDate: item.startDate,
                endDate: item.endDate,
                isAllDay: item.isAllDay,
                location: item.location,
                notes: item.notes,
                sourceEmailID: item.sourceEmailID,
                sourceEmailSubject: item.sourceEmailSubject,
                sourceSender: item.sourceSender,
                priority: item.priority,
                confidence: item.confidence,
                calendarEventIdentifier: record.eventIdentifier,
                addedCalendarName: record.calendarName
            )
        }

        let summarizer = DigestSummarizer()
        let fallbackDigest = summarizer.buildDigest(
            emails: emails,
            scheduleItems: mergedSchedules,
            date: referenceDate,
            usedLLM: false
        )

        guard settings.llmConfig.isEnabled else {
            return fallbackDigest
        }

        let apiKey = (KeychainStore.loadSecret(account: "llm_api_key")
            ?? KeychainStore.loadSecret(account: "openai_api_key")
            ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        guard !apiKey.isEmpty else {
            return fallbackDigest
        }

        do {
            return try await OpenAIClient().enhanceDigest(
                emails: emails,
                fallbackDigest: fallbackDigest,
                config: settings.llmConfig,
                apiKey: apiKey
            )
        } catch {
            return fallbackDigest
        }
    }

    public static func demoEmails(referenceDate: Date = Date()) -> [EmailMessage] {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: referenceDate)
        func todayAt(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(byAdding: DateComponents(hour: hour, minute: minute), to: startOfDay) ?? referenceDate
        }

        return [
            EmailMessage(
                id: "demo-email-01",
                accountID: "apple-mail-work",
                accountName: "Apple Mail (工作)",
                source: .appleMail,
                subject: "Q4核心产品项目评审会通知",
                senderName: "张敏 (PMO)",
                senderAddress: "min.zhang@corp-demo.cn",
                receivedAt: todayAt(8, 30),
                bodyPlainText: """
                各位同事好，
                请准时参加今天下午3点的Q4核心产品项目评审会，我们将同步各模块里程碑验收情况与上线排期。
                地点：科研楼3楼302会议室（线上参会可使用腾讯会议 882-391-004）。
                请提前10分钟调试演示材料。
                """,
                snippet: "请准时参加今天下午3点的Q4核心产品项目评审会，地点：科研楼3楼302会议室。",
                isUnread: true,
                isFlagged: true,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "demo-email-02",
                accountID: "imap-work",
                accountName: "工作邮箱 (IMAP)",
                source: .imapSMTP,
                subject: "【紧急】年度科研基金申报材料最终确认",
                senderName: "科研办李老师",
                senderAddress: "research-office@univ-demo.edu.cn",
                receivedAt: todayAt(9, 15),
                bodyPlainText: """
                王博士您好，
                年度科研基金申报系统将于今晚关闭，请务必核对预算表与成员签字页。
                截止时间：今晚20:00前提交至申报系统，逾期将无法补交。
                """,
                snippet: "截止时间：今晚20:00前提交至申报系统，请务必核对预算表与签字页。",
                isUnread: true,
                isFlagged: true,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "demo-email-03",
                accountID: "apple-mail-personal",
                accountName: "Apple Mail (个人)",
                source: .appleMail,
                subject: "行程确认单：CA1501 北京首都T3 -> 上海虹桥T2",
                senderName: "国航商旅服务",
                senderAddress: "booking@airchina-demo.com",
                receivedAt: todayAt(9, 50),
                bodyPlainText: """
                尊敬的旅客您好，您的出差航班行程已出票：
                起飞时间：明天上午10:30（CA1501，北京首都国际机场T3航站楼），预计12:45抵达上海虹桥T2。
                地点：北京首都国际机场 T3 航站楼
                请提前至少90分钟到达机场办理值机手续。
                """,
                snippet: "明天上午10:30 CA1501 北京首都T3飞往上海虹桥T2，请提前90分钟值机。",
                isUnread: false,
                isFlagged: false,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "demo-email-04",
                accountID: "imap-work",
                accountName: "工作邮箱 (IMAP)",
                source: .imapSMTP,
                subject: "Re: 实验室设备采购报销审批复核",
                senderName: "陈财务",
                senderAddress: "finance@corp-demo.cn",
                receivedAt: todayAt(10, 25),
                bodyPlainText: """
                您好，设备采购发票与合同附件已初审通过。
                请于本周五 16:00前在OA系统完成二级审批签字，本周期财务将于下周统一付款。
                地点：行政楼205财务室或OA线上审批。
                """,
                snippet: "发票初审通过，请于本周五 16:00前在OA系统完成二级审批签字。",
                isUnread: true,
                isFlagged: false,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "demo-email-05",
                accountID: "imap-academic",
                accountName: "学术邮箱 (IMAP)",
                source: .imapSMTP,
                subject: "Weekly AI & Systems Seminar: Multimodal Agents",
                senderName: "Prof. David Lin",
                senderAddress: "d.lin@cs-lab.edu",
                receivedAt: todayAt(11, 10),
                bodyPlainText: """
                Hi everyone,
                Our weekly AI & Systems Seminar will be held next Monday at 9:30 AM (下周一上午9点半).
                Topic: Efficient Multimodal Agent Orchestration and On-Device Scheduling.
                Join via Zoom: https://zoom.us/j/9482716350
                """,
                snippet: "Weekly seminar next Monday at 9:30 AM via Zoom https://zoom.us/j/9482716350.",
                isUnread: false,
                isFlagged: false,
                mailboxName: "INBOX"
            ),
            EmailMessage(
                id: "demo-email-06",
                accountID: "apple-mail-work",
                accountName: "Apple Mail (工作)",
                source: .appleMail,
                subject: "信息中心系统例行维护及技术周报通知",
                senderName: "IT运维中心",
                senderAddress: "it-notice@corp-demo.cn",
                receivedAt: todayAt(11, 45),
                bodyPlainText: """
                各位老师、同事：
                本周技术简报已发布，同时信息中心将于12月20日 09:00至11:00进行核心网络例行升级维护，期间校园VPN可能短暂中断10分钟，请提前做好准备。
                """,
                snippet: "12月20日 09:00至11:00进行核心网络例行升级维护，期间VPN可能短暂中断。",
                isUnread: false,
                isFlagged: false,
                mailboxName: "INBOX"
            )
        ]
    }
}
