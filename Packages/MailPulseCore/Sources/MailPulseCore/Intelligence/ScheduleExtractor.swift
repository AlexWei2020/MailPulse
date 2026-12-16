import CryptoKit
import Foundation

public final class ScheduleExtractor: Sendable {
    public init() {}

    public func extractSchedules(from emails: [EmailMessage], referenceDate: Date = Date()) -> [ScheduleItem] {
        var candidates: [ScheduleItem] = []
        let calendar = Calendar.current

        for email in emails {
            let cleanedBody = Self.stripQuotedReply(email.bodyPlainText)
            if Self.isNoiseEmail(subject: email.subject, body: cleanedBody) {
                continue
            }

            let anchorDate = email.receivedAt
            let bodyItems = extractFromText(
                cleanedBody,
                email: email,
                anchorDate: anchorDate,
                referenceDate: referenceDate,
                calendar: calendar,
                isFromSubject: false
            )
            candidates.append(contentsOf: bodyItems)

            if bodyItems.isEmpty {
                let subjectItems = extractFromText(
                    email.subject,
                    email: email,
                    anchorDate: anchorDate,
                    referenceDate: referenceDate,
                    calendar: calendar,
                    isFromSubject: true
                )
                candidates.append(contentsOf: subjectItems)
            }
        }

        let deduplicated = Self.deduplicate(candidates)
        return deduplicated.sorted {
            if $0.startDate != $1.startDate {
                return $0.startDate < $1.startDate
            }
            if $0.priority != $1.priority {
                return $0.priority < $1.priority
            }
            return $0.confidence > $1.confidence
        }
    }

    // MARK: - Text Extraction

    private func extractFromText(
        _ text: String,
        email: EmailMessage,
        anchorDate: Date,
        referenceDate: Date,
        calendar: Calendar,
        isFromSubject: Bool
    ) -> [ScheduleItem] {
        let mergedText = Self.preMergeDateAndTimeLines(text)
        let globalLocation = Self.extractLocation(from: mergedText)
        let segments = Self.splitSegments(mergedText)

        struct RawMatch {
            let segmentIndex: Int
            let segment: String
            let startDate: Date
            let endDate: Date
            let isAllDay: Bool
            let isExplicitDate: Bool
            let hasExplicitTime: Bool
            let isDeadline: Bool
            let isDateRange: Bool
            let location: String?
            let matchedDateRange: Range<String.Index>?
        }

        var rawMatches: [RawMatch] = []
        let anchorDayStart = calendar.startOfDay(for: anchorDate)
        let pastCutoff = calendar.date(byAdding: .day, value: -1, to: anchorDayStart) ?? anchorDayStart.addingTimeInterval(-86400)

        for (segIdx, segment) in segments.enumerated() {
            if Self.isMetadataOrFooterSegment(segment) {
                continue
            }

            let neighborContext = Self.neighborContext(segments: segments, index: segIdx)
            let segmentLocation = Self.extractLocation(from: segment) ?? globalLocation
            let dateMatches = Self.findDateMatches(in: segment, anchorDate: anchorDate, calendar: calendar)

            if dateMatches.isEmpty {
                // Handle explicit time-only cues on today's meetings (e.g. "下午3点在302会议室开会")
                if !isFromSubject,
                   let timeRange = Self.parseTimeRange(in: segment, impliedEvening: false),
                   Self.hasStrongEventOrDeadlineCue(in: segment, context: neighborContext, subject: email.subject),
                   !Self.isMetadataOrFooterSegment(segment)
                {
                    var comps = calendar.dateComponents([.year, .month, .day], from: anchorDate)
                    comps.hour = timeRange.startHour
                    comps.minute = timeRange.startMinute
                    comps.second = 0
                    if let startDate = calendar.date(from: comps) {
                        let isDeadline = Self.containsDeadlineKeyword(segment) || Self.containsDeadlineKeyword(email.subject)
                        let endDate: Date
                        if let eh = timeRange.endHour, let em = timeRange.endMinute {
                            var endComps = comps
                            endComps.hour = eh
                            endComps.minute = em
                            endDate = (calendar.date(from: endComps).flatMap { $0 > startDate ? $0 : nil })
                                ?? startDate.addingTimeInterval(3600)
                        } else {
                            endDate = startDate.addingTimeInterval(isDeadline ? 1800 : 3600)
                        }

                        if startDate >= pastCutoff {
                            rawMatches.append(RawMatch(
                                segmentIndex: segIdx,
                                segment: segment,
                                startDate: startDate,
                                endDate: endDate,
                                isAllDay: false,
                                isExplicitDate: false,
                                hasExplicitTime: true,
                                isDeadline: isDeadline,
                                isDateRange: false,
                                location: segmentLocation,
                                matchedDateRange: nil
                            ))
                        }
                    }
                }
                continue
            }

            for (index, dateMatch) in dateMatches.enumerated() {
                if dateMatch.isMultiDayRange, let rangeEnd = dateMatch.rangeEndDate {
                    let startOfFirst = calendar.startOfDay(for: dateMatch.date)
                    let endExclusive = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: rangeEnd))
                        ?? rangeEnd.addingTimeInterval(86400)
                    guard startOfFirst >= pastCutoff else { continue }
                    guard Self.passesActionableGate(
                        segment: segment,
                        context: neighborContext,
                        subject: email.subject,
                        hasExplicitTime: false,
                        isAllDay: true,
                        isDateRange: true,
                        dateToken: String(segment[dateMatch.range])
                    ) else { continue }

                    rawMatches.append(RawMatch(
                        segmentIndex: segIdx,
                        segment: segment,
                        startDate: startOfFirst,
                        endDate: endExclusive,
                        isAllDay: true,
                        isExplicitDate: dateMatch.isExplicit,
                        hasExplicitTime: false,
                        isDeadline: Self.containsDeadlineKeyword(segment) || Self.containsDeadlineKeyword(email.subject),
                        isDateRange: true,
                        location: segmentLocation,
                        matchedDateRange: dateMatch.range
                    ))
                    continue
                }

                let sliceStart = dateMatch.range.upperBound
                let sliceEnd = index + 1 < dateMatches.count
                    ? dateMatches[index + 1].range.lowerBound
                    : segment.endIndex
                let trailingSlice = String(segment[sliceStart..<sliceEnd])

                var parsedTime = Self.parseTimeRange(
                    in: trailingSlice,
                    impliedEvening: dateMatch.impliedEvening
                )
                if parsedTime == nil {
                    let prefixStart = index > 0
                        ? dateMatches[index - 1].range.upperBound
                        : segment.startIndex
                    let prefixSlice = String(segment[prefixStart..<dateMatch.range.lowerBound])
                    parsedTime = Self.parseTimeRange(
                        in: prefixSlice,
                        impliedEvening: dateMatch.impliedEvening
                    )
                }

                let isDeadline = Self.containsDeadlineKeyword(segment) || Self.containsDeadlineKeyword(email.subject)
                let startDate: Date
                let endDate: Date
                let isAllDay: Bool

                if let time = parsedTime {
                    var comps = calendar.dateComponents([.year, .month, .day], from: dateMatch.date)
                    comps.hour = time.startHour
                    comps.minute = time.startMinute
                    comps.second = 0
                    guard let s = calendar.date(from: comps) else { continue }
                    startDate = s

                    if let endHour = time.endHour, let endMinute = time.endMinute {
                        var endComps = comps
                        endComps.hour = endHour
                        endComps.minute = endMinute
                        if let e = calendar.date(from: endComps), e > startDate {
                            endDate = e
                        } else {
                            endDate = startDate.addingTimeInterval(3600)
                        }
                    } else {
                        endDate = startDate.addingTimeInterval(isDeadline ? 1800 : 3600)
                    }
                    isAllDay = false
                } else {
                    let startOfDay = calendar.startOfDay(for: dateMatch.date)
                    startDate = startOfDay
                    endDate = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay.addingTimeInterval(86400)
                    isAllDay = true
                }

                guard startDate >= pastCutoff else { continue }
                guard Self.passesActionableGate(
                    segment: segment,
                    context: neighborContext,
                    subject: email.subject,
                    hasExplicitTime: parsedTime != nil,
                    isAllDay: isAllDay,
                    isDateRange: false,
                    dateToken: String(segment[dateMatch.range])
                ) else { continue }

                rawMatches.append(RawMatch(
                    segmentIndex: segIdx,
                    segment: segment,
                    startDate: startDate,
                    endDate: endDate,
                    isAllDay: isAllDay,
                    isExplicitDate: dateMatch.isExplicit,
                    hasExplicitTime: parsedTime != nil,
                    isDeadline: isDeadline,
                    isDateRange: false,
                    location: segmentLocation,
                    matchedDateRange: dateMatch.range
                ))
            }
        }

        let hasMultipleItemsInEmail = rawMatches.count > 1
        let senderDisplay = email.senderName.isEmpty ? email.senderAddress : email.senderName

        return rawMatches.map { match in
            let title = Self.buildTitle(
                segment: match.segment,
                subject: email.subject,
                isDeadline: match.isDeadline,
                isFromSubject: isFromSubject,
                preferSegmentClause: hasMultipleItemsInEmail,
                matchedDateRange: match.matchedDateRange
            )
            let priority = Self.classifyPriority(
                segment: match.segment,
                subject: email.subject,
                isFlagged: email.isFlagged,
                isDeadline: match.isDeadline,
                startDate: match.startDate,
                referenceDate: referenceDate
            )
            let confidence = Self.computeConfidence(
                hasExplicitDate: match.isExplicitDate,
                hasTime: match.hasExplicitTime,
                hasLocation: match.location != nil,
                segment: match.segment,
                isDeadline: match.isDeadline
            )
            let id = Self.deterministicID(title: title, startDate: match.startDate)
            let notes = match.segment.trimmingCharacters(in: .whitespacesAndNewlines)

            return ScheduleItem(
                id: id,
                title: title,
                startDate: match.startDate,
                endDate: match.endDate,
                isAllDay: match.isAllDay,
                location: match.location,
                notes: notes,
                sourceEmailID: email.id,
                sourceEmailSubject: email.subject,
                sourceSender: senderDisplay,
                priority: priority,
                confidence: confidence,
                calendarEventIdentifier: nil,
                addedCalendarName: nil
            )
        }
    }

    // MARK: - Quoted Reply Stripping, Metadata Filtering & Segmentation

    static func stripQuotedReply(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var kept: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(">") {
                continue
            }
            // Strip email metadata header lines (but KEEP forwarded body text!)
            if Self.matchesRegex(trimmed, pattern: #"(?i)^-{3,}\s*(?:original\s+message|forwarded\s+message|转发的邮件|原始邮件)\s*-{3,}$"#)
                || Self.matchesRegex(trimmed, pattern: #"^在\s*\d{4}年\d{1,2}月\d{1,2}日.*写道[：:]?$"#)
                || Self.matchesRegex(trimmed, pattern: #"(?i)^on\s+.+wrote:\s*$"#)
                || Self.matchesRegex(trimmed, pattern: #"^(?:发件人|发送时间|发件时间|收件时间|收件人|抄送|密送|主题)\s*[：:].+$"#)
                || Self.matchesRegex(trimmed, pattern: #"(?i)^(?:from|sent|date|to|cc|bcc|subject|reply-to)\s*:\s*.+$"#)
            {
                continue
            }
            kept.append(line)
        }

        let joined = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? text : joined
    }

    private static func preMergeDateAndTimeLines(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var merged: [String] = []
        var i = 0
        let dateLabelPattern = #"^(?:日期|会议日期|活动日期|时间日期|日程日期|Date)\s*[：:]\s*.+$"#
        let timeLabelPattern = #"^(?:时间|会议时间|具体时间|活动时间|Time)\s*[：:]\s*.+$"#

        while i < lines.count {
            let current = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if i + 1 < lines.count {
                let next = lines[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                if matchesRegex(current, pattern: "(?i)" + dateLabelPattern),
                   matchesRegex(next, pattern: "(?i)" + timeLabelPattern)
                {
                    merged.append("\(current) \(next)")
                    i += 2
                    continue
                }
            }
            merged.append(lines[i])
            i += 1
        }
        return merged.joined(separator: "\n")
    }

    private static func splitSegments(_ text: String) -> [String] {
        var segments: [String] = []
        let lines = text.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line.components(separatedBy: CharacterSet(charactersIn: "。；;"))
            for part in parts {
                let cleaned = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    segments.append(cleaned)
                }
            }
        }
        return segments
    }

    private static func neighborContext(segments: [String], index: Int) -> String {
        var parts: [String] = []
        if index > 0 { parts.append(segments[index - 1]) }
        if index + 1 < segments.count { parts.append(segments[index + 1]) }
        return parts.joined(separator: " ")
    }

    // MARK: - Precision & Noise Guards

    static func isNoiseEmail(subject: String, body: String) -> Bool {
        let combined = "\(subject)\n\(body)"
        let realScheduleExceptions = [
            "航班", "高铁", "动车", "火车票", "值机", "登机", "面试", "体检", "预约",
            "考试", "答辩", "截止", "会议邀请",
            "flight", "boarding", "interview", "appointment", "deadline", "exam"
        ]
        if realScheduleExceptions.contains(where: { matchesWordOrSubstring(combined, keyword: $0) }) {
            return false
        }

        let promoSignals = [
            "退订", "取消订阅", "unsubscribe", "优惠券", "满减", "限时特惠", "立减",
            "秒杀", "促销", "折扣码", "立即抢购", "好物推荐", "会员专享", "双十二", "双十一"
        ]
        let otpSignals = [
            "验证码", "verification code", "one-time password", "动态口令",
            "异地登录", "登录提醒", "password reset"
        ]
        let newsletterSignals = [
            "newsletter", "weekly digest", "每日精选", "技术周刊", "本周精选", "本期看点"
        ]
        let receiptSignals = [
            "已签收", "已扣款", "交易成功", "发票已开具", "快递已到达", "订单已支付",
            "账单明细", "消费提醒", "您的包裹"
        ]

        let hasOTP = otpSignals.contains(where: { matchesWordOrSubstring(combined, keyword: $0) })
        if hasOTP || matchesRegex(combined, pattern: #"(?i)\bOTP\b"#) {
            return true
        }

        let promoHits = promoSignals.filter { matchesWordOrSubstring(combined, keyword: $0) }.count
        if promoHits >= 2 || (promoHits >= 1 && (combined.contains("退订") || combined.localizedCaseInsensitiveContains("unsubscribe"))) {
            return true
        }

        if newsletterSignals.contains(where: { matchesWordOrSubstring(combined, keyword: $0) }) {
            return true
        }

        if receiptSignals.contains(where: { matchesWordOrSubstring(combined, keyword: $0) }) {
            return true
        }

        return false
    }

    private static func isMetadataOrFooterSegment(_ segment: String) -> Bool {
        let patterns = [
            #"(?i)(?:发送时间|发件时间|收件时间|下单时间|支付时间|付款时间|交易时间|登录时间|注册时间|发布于|更新于|出票日期|账单日期|开票日期|打印时间|生成时间)\s*[：:]?"#,
            #"(?i)\b(?:sent|date|order\s+date|payment\s+date|invoice\s+date|published|updated)\s*:"#,
            #"(?i)(?:copyright|版权所有|©)"#
        ]
        return patterns.contains { matchesRegex(segment, pattern: $0) }
    }

    private static func hasStrongEventOrDeadlineCue(in segment: String, context: String, subject: String) -> Bool {
        let cues = [
            "会议", "评审", "研讨", "讲座", "沙龙", "例会", "周会", "组会", "同步",
            "沟通", "对接", "答辩", "面试", "培训", "考试", "体检", "预约", "拜访",
            "出差", "值机", "起飞", "航班", "高铁", "车次", "火车", "入住", "退房",
            "截止", "DDL", "提交", "汇报", "演示", "发布", "维护", "升级", "审批",
            "签字", "签署", "开放日", "参会", "开会", "举行", "召开", "日程",
            "日期：", "日期:", "时间：", "时间:", "地点：", "地点:", "会议室",
            "腾讯会议", "飞书", "钉钉", "zoom", "teams",
            "meeting", "review", "seminar", "workshop", "sync", "call", "interview",
            "appointment", "flight", "train", "boarding", "check-in", "deadline",
            "due", "submit", "defense", "exam", "schedule", "event", "agenda", "catch up"
        ]
        let combined = "\(segment) \(context)"
        if cues.contains(where: { matchesWordOrSubstring(combined, keyword: $0) }) {
            return true
        }
        return cues.contains(where: { matchesWordOrSubstring(subject, keyword: $0) })
    }

    private static func passesActionableGate(
        segment: String,
        context: String,
        subject: String,
        hasExplicitTime: Bool,
        isAllDay: Bool,
        isDateRange: Bool,
        dateToken: String
    ) -> Bool {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)

        // Reject bare signature dates like "张三 2026年12月16日" or standalone date lines without event cues
        if isAllDay && !isDateRange {
            let stripped = trimmed
                .replacingOccurrences(of: dateToken, with: "")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            if stripped.count <= 6 && !hasStrongEventOrDeadlineCue(in: segment, context: "", subject: "") {
                return false
            }
        }

        if hasStrongEventOrDeadlineCue(in: segment, context: context, subject: subject) {
            return true
        }

        // Bare casual relative words ("今天", "明天", "today", "tomorrow") without clock time & without event cue are rejected
        if !hasExplicitTime {
            return false
        }

        // Explicit clock time in non-noise, non-metadata context passes
        return true
    }

    // MARK: - Date Matching

    private struct DateMatch {
        let range: Range<String.Index>
        let date: Date
        let rangeEndDate: Date?
        let isExplicit: Bool
        let impliedEvening: Bool

        var isMultiDayRange: Bool { rangeEndDate != nil }
    }

    private static func findDateMatches(in text: String, anchorDate: Date, calendar: Calendar) -> [DateMatch] {
        var matches: [DateMatch] = []
        let anchorYear = calendar.component(.year, from: anchorDate)

        // 0a. Chinese date range: (2026年)?12月18日-20日 / 12月18日至12月20日
        let zhRangePattern = #"(?:(\d{4})\s*年\s*)?(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]?\s*(?:-|–|—|~|～|至|到)\s*(?:(\d{1,2})\s*月\s*)?(\d{1,2})\s*[日号]"#
        for m in regexMatches(zhRangePattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            let explicitYear = Int(group(m, 1, in: text))
            guard let m1 = Int(group(m, 2, in: text)),
                  let d1 = Int(group(m, 3, in: text)),
                  let d2 = Int(group(m, 5, in: text))
            else { continue }
            let m2 = Int(group(m, 4, in: text)) ?? m1
            let start: Date?
            let end: Date?
            if let y = explicitYear {
                start = validDate(year: y, month: m1, day: d1, calendar: calendar)
                end = validDate(year: y, month: m2, day: d2, calendar: calendar)
            } else {
                start = inferYearDate(month: m1, day: d1, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar)
                end = inferYearDate(month: m2, day: d2, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar)
            }
            if let s = start, let e = end, e > s {
                matches.append(DateMatch(range: range, date: s, rangeEndDate: e, isExplicit: true, impliedEvening: false))
            }
        }

        // 0b. English date range: Dec 18-20 / Dec 18 - Dec 20
        let enRangePattern = #"(?i)\b(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+(\d{1,2})(?:st|nd|rd|th)?\s*(?:-|–|—|to)\s*(?:(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+)?(\d{1,2})(?:st|nd|rd|th)?\b"#
        for m in regexMatches(enRangePattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            guard let m1 = englishMonth(group(m, 1, in: text)),
                  let d1 = Int(group(m, 2, in: text)),
                  let d2 = Int(group(m, 4, in: text))
            else { continue }
            let m2Str = group(m, 3, in: text)
            let m2 = m2Str.isEmpty ? m1 : (englishMonth(m2Str) ?? m1)
            if let s = inferYearDate(month: m1, day: d1, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar),
               let e = inferYearDate(month: m2, day: d2, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar),
               e > s
            {
                matches.append(DateMatch(range: range, date: s, rangeEndDate: e, isExplicit: true, impliedEvening: false))
            }
        }

        // 1. Full YYYY年MM月DD日 / YYYY-MM-DD / YYYY/MM/DD / YYYY.MM.DD
        let fullDatePattern = #"(?<![\d.])(\d{4})\s*(?:年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日?|([\-/.])(\d{1,2})\4(\d{1,2}))(?![\d.])"#
        for m in regexMatches(fullDatePattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            guard let y = Int(group(m, 1, in: text)) else { continue }
            let moStr = group(m, 2, in: text).isEmpty ? group(m, 5, in: text) : group(m, 2, in: text)
            let dStr = group(m, 3, in: text).isEmpty ? group(m, 6, in: text) : group(m, 3, in: text)
            if let mo = Int(moStr), let d = Int(dStr),
               let date = validDate(year: y, month: mo, day: d, calendar: calendar)
            {
                matches.append(DateMatch(range: range, date: date, rangeEndDate: nil, isExplicit: true, impliedEvening: false))
            }
        }

        // 2. Chinese M月D日 / M月D号 (numeric)
        let zhMonthDayPattern = #"(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]"#
        for m in regexMatches(zhMonthDayPattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            if let mo = Int(group(m, 1, in: text)),
               let d = Int(group(m, 2, in: text)),
               let date = inferYearDate(month: mo, day: d, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar)
            {
                matches.append(DateMatch(range: range, date: date, rangeEndDate: nil, isExplicit: true, impliedEvening: false))
            }
        }

        // 2b. Chinese numeral month/day: 十二月十八日
        let zhNumeralDatePattern = #"([一二三四五六七八九十]{1,2})\s*月\s*([一二三四五六七八九十]{1,3})\s*[日号]"#
        for m in regexMatches(zhNumeralDatePattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            if let mo = parseChineseNumber(group(m, 1, in: text)),
               let d = parseChineseNumber(group(m, 2, in: text)),
               let date = inferYearDate(month: mo, day: d, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar)
            {
                matches.append(DateMatch(range: range, date: date, rangeEndDate: nil, isExplicit: true, impliedEvening: false))
            }
        }

        // 3. Numeric M/D (avoiding URLs and times)
        let slashPattern = #"(?<![\d/:A-Za-z])(\d{1,2})/(\d{1,2})(?![\d/])"#
        for m in regexMatches(slashPattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            if let mo = Int(group(m, 1, in: text)),
               let d = Int(group(m, 2, in: text)),
               let date = inferYearDate(month: mo, day: d, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar)
            {
                matches.append(DateMatch(range: range, date: date, rangeEndDate: nil, isExplicit: true, impliedEvening: false))
            }
        }

        // 3b. Dot M.D (strictly guarded against version numbers, IPs, currency, decimals)
        let dotPattern = #"(?<![\d.vV/])(\d{1,2})\.(\d{1,2})(?![\d.%元万千亿a-zA-Z])"#
        for m in regexMatches(dotPattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            if let mo = Int(group(m, 1, in: text)),
               let d = Int(group(m, 2, in: text)),
               (1...12).contains(mo), (1...31).contains(d),
               let date = inferYearDate(month: mo, day: d, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar)
            {
                // Require at least a time or schedule cue in the text so random decimals never match
                if parseTimeRange(in: String(text[range.upperBound...]), impliedEvening: false) != nil
                    || containsScheduleLabel(in: text)
                {
                    matches.append(DateMatch(range: range, date: date, rangeEndDate: nil, isExplicit: true, impliedEvening: false))
                }
            }
        }

        // 4. English Month Day (, Year)
        let enMonthPattern = #"(?i)\b(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+(\d{1,2})(?:st|nd|rd|th)?(?:\s*,?\s*(\d{4}))?\b"#
        for m in regexMatches(enMonthPattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            if let mo = englishMonth(group(m, 1, in: text)),
               let d = Int(group(m, 2, in: text))
            {
                let explicitYear = Int(group(m, 3, in: text))
                let date: Date?
                if let y = explicitYear {
                    date = validDate(year: y, month: mo, day: d, calendar: calendar)
                } else {
                    date = inferYearDate(month: mo, day: d, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar)
                }
                if let valid = date {
                    matches.append(DateMatch(range: range, date: valid, rangeEndDate: nil, isExplicit: true, impliedEvening: false))
                }
            }
        }

        // 5. Chinese relative weekdays: 本周五, 这周三, 下周一, 下星期二
        let zhWeekdayPattern = #"(本|这|下)(?:周|星期)([一二三四五六日天])"#
        for m in regexMatches(zhWeekdayPattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            let prefix = group(m, 1, in: text)
            let dayChar = group(m, 2, in: text)
            if let targetIdx = chineseWeekdayMondayIndex(dayChar),
               let date = resolveRelativeWeekday(targetMondayIndex: targetIdx, isNextWeek: prefix == "下", anchorDate: anchorDate, calendar: calendar)
            {
                matches.append(DateMatch(range: range, date: date, rangeEndDate: nil, isExplicit: false, impliedEvening: false))
            }
        }

        // 5b. Bare Chinese weekdays: 周五 14:00, 星期三下午3点 (skip if immediately following an explicit date as annotation!)
        let bareZhWeekdayPattern = #"(?<![本这下上])(?:周|星期)([一二三四五六日天])"#
        for m in regexMatches(bareZhWeekdayPattern, in: text) {
            guard let range = Range(m.range, in: text),
                  !overlaps(range, existing: matches),
                  !isImmediateAnnotation(range, afterAnyOf: matches, in: text)
            else { continue }
            let dayChar = group(m, 1, in: text)
            if let targetIdx = chineseWeekdayMondayIndex(dayChar) {
                let currentIdx = (calendar.component(.weekday, from: anchorDate) + 5) % 7
                var delta = targetIdx - currentIdx
                if delta < 0 { delta += 7 }
                if let date = calendar.date(byAdding: .day, value: delta, to: calendar.startOfDay(for: anchorDate)) {
                    matches.append(DateMatch(range: range, date: date, rangeEndDate: nil, isExplicit: false, impliedEvening: false))
                }
            }
        }

        // 6. Chinese relative days: 今天, 今晚, 明天, 后天, 大后天
        let zhRelDayPattern = #"(大后天|今天|今日|今晚|今早|今晨|今午|明天|明日|明晚|明早|后天|后日)"#
        for m in regexMatches(zhRelDayPattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            let token = group(m, 1, in: text)
            let offset: Int
            switch token {
            case "今天", "今日", "今晚", "今早", "今晨", "今午": offset = 0
            case "明天", "明日", "明晚", "明早": offset = 1
            case "后天", "后日": offset = 2
            case "大后天": offset = 3
            default: continue
            }
            if let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: anchorDate)) {
                let evening = token == "今晚" || token == "明晚"
                matches.append(DateMatch(range: range, date: date, rangeEndDate: nil, isExplicit: false, impliedEvening: evening))
            }
        }

        // 7. English relative weekdays: this Friday, next Monday, on Thursday
        let enWeekdayPattern = #"(?i)\b(this|next|on)\s+(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#
        for m in regexMatches(enWeekdayPattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            let prefix = group(m, 1, in: text).lowercased()
            let dayName = group(m, 2, in: text).lowercased()
            if let targetIdx = englishWeekdayMondayIndex(dayName) {
                let date: Date?
                if prefix == "on" {
                    let currentIdx = (calendar.component(.weekday, from: anchorDate) + 5) % 7
                    var delta = targetIdx - currentIdx
                    if delta < 0 { delta += 7 }
                    date = calendar.date(byAdding: .day, value: delta, to: calendar.startOfDay(for: anchorDate))
                } else {
                    date = resolveRelativeWeekday(targetMondayIndex: targetIdx, isNextWeek: prefix == "next", anchorDate: anchorDate, calendar: calendar)
                }
                if let valid = date {
                    matches.append(DateMatch(range: range, date: valid, rangeEndDate: nil, isExplicit: false, impliedEvening: false))
                }
            }
        }

        // 8. English relative days: today, tonight, tomorrow
        let enRelDayPattern = #"(?i)\b(today|tonight|tomorrow)\b"#
        for m in regexMatches(enRelDayPattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            let token = group(m, 1, in: text).lowercased()
            let offset = token == "tomorrow" ? 1 : 0
            if let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: anchorDate)) {
                matches.append(DateMatch(range: range, date: date, rangeEndDate: nil, isExplicit: false, impliedEvening: token == "tonight"))
            }
        }

        return matches.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func isImmediateAnnotation(
        _ range: Range<String.Index>,
        afterAnyOf existing: [DateMatch],
        in text: String
    ) -> Bool {
        for match in existing where match.range.upperBound <= range.lowerBound {
            let between = String(text[match.range.upperBound..<range.lowerBound])
            let stripped = between.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "()（）,，")))
            if stripped.isEmpty && between.count <= 6 {
                return true
            }
        }
        return false
    }

    private static func containsScheduleLabel(in text: String) -> Bool {
        let cues = ["日期", "时间", "会议", "评审", "截止", "航班", "研讨", "日程", "meeting", "deadline", "schedule"]
        return cues.contains { matchesWordOrSubstring(text, keyword: $0) }
    }

    // MARK: - Time Matching

    private struct ParsedTimeRange {
        let startHour: Int
        let startMinute: Int
        let endHour: Int?
        let endMinute: Int?
    }

    private struct TimeToken {
        let range: Range<String.Index>
        let hour: Int
        let minute: Int
        let hasMeridiemOrPeriod: Bool
        let periodText: String
    }

    private static func parseTimeRange(in slice: String, impliedEvening: Bool) -> ParsedTimeRange? {
        guard !slice.isEmpty else { return nil }
        guard let first = findFirstTimeToken(in: slice, impliedEvening: impliedEvening) else {
            return nil
        }

        let afterFirst = String(slice[first.range.upperBound...])
        let sepPattern = #"^\s*(?:-|–|—|~|～|至|到|to)\s*"#
        var endHour: Int?
        var endMinute: Int?
        var startHour = first.hour

        if let sepMatch = regexMatches(sepPattern, in: afterFirst).first,
           let sepRange = Range(sepMatch.range, in: afterFirst)
        {
            let rest = String(afterFirst[sepRange.upperBound...])
            if let second = findFirstTimeToken(in: rest, impliedEvening: impliedEvening && !first.hasMeridiemOrPeriod),
               rest.startIndex == second.range.lowerBound
            {
                var adjustedEndHour = second.hour
                if !second.hasMeridiemOrPeriod && !first.periodText.isEmpty {
                    let isPM = ["下午", "晚上", "今晚", "明晚", "傍晚", "晚间", "pm", "p.m."].contains(first.periodText.lowercased())
                    if isPM && adjustedEndHour >= 1 && adjustedEndHour <= 11 {
                        adjustedEndHour += 12
                    }
                }
                if !first.hasMeridiemOrPeriod && second.hasMeridiemOrPeriod && adjustedEndHour >= 12 && startHour >= 1 && startHour <= 11 && (startHour + 12) <= adjustedEndHour {
                    startHour += 12
                }
                if adjustedEndHour < startHour && adjustedEndHour + 12 <= 23 {
                    adjustedEndHour += 12
                }
                endHour = adjustedEndHour
                endMinute = second.minute
            }
        }

        return ParsedTimeRange(
            startHour: startHour,
            startMinute: first.minute,
            endHour: endHour,
            endMinute: endMinute
        )
    }

    private static func findFirstTimeToken(in text: String, impliedEvening: Bool) -> TimeToken? {
        var candidates: [TimeToken] = []

        // 1. Colon time: (period?) HH:MM (am/pm?)
        let colonPattern = #"(?i)(?:(凌晨|早上|清晨|上午|中午|下午|晚上|今晚|明晚|傍晚|晚间)\s*)?(?<!\d)(\d{1,2})\s*[:：]\s*(\d{2})(?:\s*(am|pm|a\.m\.|p\.m\.))?"#
        if let m = regexMatches(colonPattern, in: text).first, let range = Range(m.range, in: text) {
            let period = group(m, 1, in: text)
            let rawH = Int(group(m, 2, in: text)) ?? -1
            let rawM = Int(group(m, 3, in: text)) ?? -1
            let ampm = group(m, 4, in: text).lowercased()
            if let (h, min) = normalizeTime(hour: rawH, minute: rawM, period: period, ampm: ampm, impliedEvening: impliedEvening) {
                candidates.append(TimeToken(range: range, hour: h, minute: min, hasMeridiemOrPeriod: !period.isEmpty || !ampm.isEmpty, periodText: !ampm.isEmpty ? ampm : period))
            }
        }

        // 2. Chinese 点/时: (period?) H点(半|一刻|三刻|MM分?)
        let zhTimePattern = #"(?:(凌晨|早上|清晨|上午|中午|下午|晚上|今晚|明晚|傍晚|晚间)\s*)?(\d{1,2}|[一二三四五六七八九十两]{1,3})\s*[点时](?:\s*(半|一刻|三刻|(\d{1,2})\s*分?))?"#
        if let m = regexMatches(zhTimePattern, in: text).first, let range = Range(m.range, in: text) {
            let period = group(m, 1, in: text)
            let hourStr = group(m, 2, in: text)
            let tail = group(m, 3, in: text)
            let explicitMin = group(m, 4, in: text)
            if let rawH = Int(hourStr) ?? parseChineseNumber(hourStr) {
                let rawM: Int
                if tail == "半" {
                    rawM = 30
                } else if tail == "一刻" {
                    rawM = 15
                } else if tail == "三刻" {
                    rawM = 45
                } else if let mVal = Int(explicitMin) {
                    rawM = mVal
                } else {
                    rawM = 0
                }
                if let (h, min) = normalizeTime(hour: rawH, minute: rawM, period: period, ampm: "", impliedEvening: impliedEvening) {
                    candidates.append(TimeToken(range: range, hour: h, minute: min, hasMeridiemOrPeriod: !period.isEmpty, periodText: period))
                }
            }
        }

        // 3. English bare am/pm: 10am, 2 PM
        let ampmPattern = #"(?i)(?<!\d)(\d{1,2})\s*(am|pm|a\.m\.|p\.m\.)\b"#
        if let m = regexMatches(ampmPattern, in: text).first, let range = Range(m.range, in: text) {
            let rawH = Int(group(m, 1, in: text)) ?? -1
            let ampm = group(m, 2, in: text).lowercased()
            if let (h, min) = normalizeTime(hour: rawH, minute: 0, period: "", ampm: ampm, impliedEvening: impliedEvening) {
                candidates.append(TimeToken(range: range, hour: h, minute: min, hasMeridiemOrPeriod: true, periodText: ampm))
            }
        }

        return candidates.min { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func normalizeTime(
        hour: Int,
        minute: Int,
        period: String,
        ampm: String,
        impliedEvening: Bool
    ) -> (Int, Int)? {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var h = hour

        if ampm.hasPrefix("p") {
            if h >= 1 && h <= 11 { h += 12 }
        } else if ampm.hasPrefix("a") {
            if h == 12 { h = 0 }
        } else if !period.isEmpty {
            switch period {
            case "下午", "晚上", "今晚", "明晚", "傍晚", "晚间":
                if h >= 1 && h <= 11 { h += 12 }
            case "中午":
                if h >= 1 && h <= 5 { h += 12 }
            case "凌晨", "早上", "清晨", "上午":
                if h == 12 && period == "凌晨" { h = 0 }
            default:
                break
            }
        } else if impliedEvening && h >= 1 && h <= 11 {
            h += 12
        }

        return (h, minute)
    }

    // MARK: - Location Extraction

    static func extractLocation(from text: String) -> String? {
        let urlPatterns = [
            #"https?://[^\s<>")\]）]*zoom\.us/[^\s<>")\]）]+"#,
            #"https?://teams\.microsoft\.com/[^\s<>")\]）]+"#,
            #"https?://meeting\.tencent\.com/[^\s<>")\]）]+"#,
            #"https?://vc\.feishu\.cn/[^\s<>")\]）]+"#,
            #"https?://[^\s<>")\]）]*dingtalk\.com/[^\s<>")\]）]+"#,
            #"https?://meet\.google\.com/[^\s<>")\]）]+"#
        ]
        var onlineLink: String?
        for pattern in urlPatterns {
            if let m = regexMatches(pattern, in: text).first, let range = Range(m.range, in: text) {
                onlineLink = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;。；"))
                break
            }
        }

        var meetingPlatform: String?
        let platformPatterns = [
            #"(腾讯会议\s*(?:会议号)?[：:\s]*[\d\s-]{6,20})"#,
            #"(Zoom\s*(?:Meeting\s*ID|会议号)?[：:\s]*[\d\s-]{6,20})"#,
            #"(飞书会议[：:\s]*[\d\s-]{6,20})"#,
            #"(钉钉会议[：:\s]*[\d\s-]{6,20})"#
        ]
        for pattern in platformPatterns {
            if let m = regexMatches(pattern, in: text).first {
                let captured = group(m, 1, in: text).trimmingCharacters(in: .whitespacesAndNewlines)
                if !captured.isEmpty {
                    meetingPlatform = captured
                    break
                }
            }
        }

        var physicalLocation: String?
        let labelPattern = #"(?i)(?:地点|会议室|地址|Location|Room|Venue)\s*[：:]\s*([^\n\r。；;]{2,60})"#
        if let m = regexMatches(labelPattern, in: text).first {
            let captured = group(m, 1, in: text).trimmingCharacters(in: .whitespacesAndNewlines)
            if !captured.isEmpty {
                physicalLocation = captured
            }
        }

        if physicalLocation == nil {
            let inlineRoomPatterns = [
                #"(?:^|[在于到\s，,：:])((?:[\u4e00-\u9fa5&&[^在于到的从去]]{1,8}楼\s*)?(?:\d{1,2}楼\s*)?[A-Za-z0-9-]{2,10}\s*会议室)"#,
                #"([A-Za-z]?\d{3,4}\s*会议室)"#,
                #"(第?[一二三四五六七八九十\d]+会议室)"#,
                #"(?i)\b(Room\s+[A-Za-z0-9-]+)"#,
                #"(?i)\b(Building\s+[A-Za-z0-9-]+(?:\s+Room\s+[A-Za-z0-9-]+)?)"#
            ]
            for pattern in inlineRoomPatterns {
                if let m = regexMatches(pattern, in: text).first {
                    let captured = group(m, 1, in: text).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !captured.isEmpty {
                        physicalLocation = captured
                        break
                    }
                }
            }
        }

        if onlineLink == nil && meetingPlatform == nil {
            let platformMentions = ["腾讯会议", "飞书会议", "钉钉会议", "Microsoft Teams", "Zoom"]
            for mention in platformMentions {
                if text.range(of: mention, options: .caseInsensitive) != nil {
                    meetingPlatform = mention
                    break
                }
            }
        }

        if let physical = physicalLocation, let link = onlineLink {
            return "\(physical) (\(link))"
        }
        if let link = onlineLink {
            return link
        }
        if let physical = physicalLocation, let platform = meetingPlatform, !physical.contains(platform) {
            return "\(physical) / \(platform)"
        }
        return physicalLocation ?? meetingPlatform
    }

    // MARK: - Title, Priority, Confidence & Deduplication

    private static func buildTitle(
        segment: String,
        subject: String,
        isDeadline: Bool,
        isFromSubject: Bool,
        preferSegmentClause: Bool,
        matchedDateRange: Range<String.Index>?
    ) -> String {
        let cleanedSubject = stripSubjectPrefixes(subject)
        if isFromSubject {
            return truncateTitle(cleanedSubject)
        }

        if preferSegmentClause {
            let clause = extractMilestoneClause(from: segment, matchedDateRange: matchedDateRange)
            if clause.count >= 3 {
                return truncateTitle(clause)
            }
        }

        if isDeadline && !cleanedSubject.isEmpty {
            return cleanedSubject.contains("截止") || cleanedSubject.localizedCaseInsensitiveContains("deadline")
                ? truncateTitle(cleanedSubject)
                : truncateTitle("截止：\(cleanedSubject)")
        }

        if !cleanedSubject.isEmpty && cleanedSubject.count <= 36 {
            return cleanedSubject
        }

        let clause = extractMilestoneClause(from: segment, matchedDateRange: matchedDateRange)
        if clause.count >= 3 {
            return truncateTitle(clause)
        }

        let trimmedSegment = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        return truncateTitle(trimmedSegment.isEmpty ? cleanedSubject : trimmedSegment)
    }

    private static func extractMilestoneClause(
        from segment: String,
        matchedDateRange: Range<String.Index>?
    ) -> String {
        var text = segment
        if let range = matchedDateRange {
            let before = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let after = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            // Prefer the side after a colon ("12月18日：初稿提交") or meaningful clause
            if after.hasPrefix("：") || after.hasPrefix(":") {
                text = String(after.dropFirst())
            } else if after.count >= 4 {
                text = after
            } else {
                text = "\(before) \(after)"
            }
        }

        // Strip leading weekday annotations, times, prepositions, and trailing boilerplate
        let cleanupPatterns = [
            #"^[（(]?(?:周|星期)[一二三四五六日天][）)]?\s*"#,
            #"(?i)^[（(]?(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*[）)]?\s*"#,
            #"^(?:凌晨|早上|清晨|上午|中午|下午|晚上|今晚|明晚|傍晚|晚间)?\s*\d{1,2}\s*[:：]\s*\d{2}(?:\s*(?:-|–|—|~|～|至|到)\s*\d{1,2}\s*[:：]\s*\d{2})?\s*"#,
            #"^(?:凌晨|早上|清晨|上午|中午|下午|晚上|今晚|明晚|傍晚|晚间)?\s*\d{1,2}\s*[点时](?:半|一刻|三刻|\d{1,2}分?)?\s*"#,
            #"^[：:，,、\s]+"#,
            #"^(?:前|将|于|请于|将于|定于|安排在|在|进行|召开|举行|完成)+"#
        ]
        for pattern in cleanupPatterns {
            while let m = regexMatches(pattern, in: text).first,
                  let range = Range(m.range, in: text),
                  range.lowerBound == text.startIndex,
                  !range.isEmpty
            {
                text.removeSubrange(range)
            }
        }

        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "：:，,。；;")))
        return trimmed
    }

    private static func stripSubjectPrefixes(_ subject: String) -> String {
        var result = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixPattern = #"(?i)^((?:re|fwd?|回复|转发)\s*[:：]\s*|\[[^\]]+\]\s*|【[^】]+】\s*)+"#
        if let m = regexMatches(prefixPattern, in: result).first, let range = Range(m.range, in: result) {
            result.removeSubrange(range)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func truncateTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 42 { return trimmed }
        return String(trimmed.prefix(41)) + "…"
    }

    private static func containsDeadlineKeyword(_ text: String) -> Bool {
        let keywords = ["截止", "DDL", "deadline", "due by", "due date", "前提交", "前完成", "逾期"]
        return keywords.contains { matchesWordOrSubstring(text, keyword: $0) }
    }

    private static func classifyPriority(
        segment: String,
        subject: String,
        isFlagged: Bool,
        isDeadline: Bool,
        startDate: Date,
        referenceDate: Date
    ) -> MailPriority {
        let combined = "\(subject) \(segment)"
        let urgentKeywords = ["紧急", "urgent", "ASAP", "立即", "马上", "务必", "今晚", "action required", "critical", "逾期", "最后期限"]
        if urgentKeywords.contains(where: { matchesWordOrSubstring(combined, keyword: $0) }) {
            return .urgent
        }
        if isDeadline && startDate.timeIntervalSince(referenceDate) <= 36 * 3600 {
            return .urgent
        }
        if isFlagged && isDeadline {
            return .urgent
        }

        let importantKeywords = ["会议", "评审", "审批", "汇报", "研讨会", "航班", "高铁", "行程", "面试", "meeting", "review", "approval", "flight", "seminar", "interview"]
        if isFlagged || isDeadline || importantKeywords.contains(where: { matchesWordOrSubstring(combined, keyword: $0) }) {
            return .important
        }

        return .normal
    }

    private static func computeConfidence(
        hasExplicitDate: Bool,
        hasTime: Bool,
        hasLocation: Bool,
        segment: String,
        isDeadline: Bool
    ) -> Double {
        var score = 0.58
        if hasExplicitDate { score += 0.14 } else { score += 0.08 }
        if hasTime { score += 0.18 }
        if hasLocation { score += 0.06 }
        let eventKeywords = ["会议", "评审", "截止", "航班", "研讨会", "审批", "meeting", "seminar", "deadline", "flight", "zoom", "腾讯会议"]
        if isDeadline || eventKeywords.contains(where: { matchesWordOrSubstring(segment, keyword: $0) }) {
            score += 0.05
        }
        return min(0.99, (score * 100).rounded() / 100)
    }

    static func deduplicate(_ items: [ScheduleItem]) -> [ScheduleItem] {
        var kept: [ScheduleItem] = []

        for item in items {
            if let existingIndex = kept.firstIndex(where: { isDuplicate($0, item) }) {
                let existing = kept[existingIndex]
                kept[existingIndex] = mergeDuplicate(existing, item)
            } else {
                kept.append(item)
            }
        }

        return kept
    }

    private static func isDuplicate(_ lhs: ScheduleItem, _ rhs: ScheduleItem) -> Bool {
        let timeDiff = abs(lhs.startDate.timeIntervalSince(rhs.startDate))
        guard timeDiff <= 15 * 60 else { return false }

        if lhs.isAllDay != rhs.isAllDay {
            return false
        }

        let normL = normalizeForComparison(lhs.title)
        let normR = normalizeForComparison(rhs.title)
        if normL == normR || normL.contains(normR) || normR.contains(normL) {
            return true
        }

        if let locL = lhs.location, let locR = rhs.location, !locL.isEmpty, locL.caseInsensitiveCompare(locR) == .orderedSame {
            return true
        }

        let subjL = normalizeForComparison(stripSubjectPrefixes(lhs.sourceEmailSubject))
        let subjR = normalizeForComparison(stripSubjectPrefixes(rhs.sourceEmailSubject))
        if !subjL.isEmpty && subjL == subjR {
            return true
        }

        return false
    }

    private static func mergeDuplicate(_ a: ScheduleItem, _ b: ScheduleItem) -> ScheduleItem {
        let primary = (a.confidence, a.priority == .urgent ? 2 : 1, a.location != nil ? 1 : 0)
            >= (b.confidence, b.priority == .urgent ? 2 : 1, b.location != nil ? 1 : 0) ? a : b
        let secondary = primary.id == a.id ? b : a

        return ScheduleItem(
            id: primary.id,
            title: primary.title,
            startDate: primary.startDate,
            endDate: primary.endDate,
            isAllDay: primary.isAllDay,
            location: primary.location ?? secondary.location,
            notes: primary.notes.count >= secondary.notes.count ? primary.notes : secondary.notes,
            sourceEmailID: primary.sourceEmailID,
            sourceEmailSubject: primary.sourceEmailSubject,
            sourceSender: primary.sourceSender,
            priority: min(a.priority, b.priority),
            confidence: max(a.confidence, b.confidence),
            calendarEventIdentifier: primary.calendarEventIdentifier ?? secondary.calendarEventIdentifier,
            addedCalendarName: primary.addedCalendarName ?? secondary.addedCalendarName
        )
    }

    public static func deterministicID(title: String, startDate: Date) -> String {
        let normalizedTitle = normalizeForComparison(title)
        let minuteBucket = Int(startDate.timeIntervalSince1970 / 60)
        let seed = "\(normalizedTitle)|\(minuteBucket)"
        let digest = SHA256.hash(data: Data(seed.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func normalizeForComparison(_ text: String) -> String {
        let lowered = text.lowercased()
        let allowed = lowered.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || ($0.value >= 0x4E00 && $0.value <= 0x9FFF) }
        return String(String.UnicodeScalarView(allowed))
    }

    // MARK: - Calendar & Regex Helpers

    private static func validDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        guard let date = calendar.date(from: comps) else { return nil }
        guard calendar.component(.year, from: date) == year,
              calendar.component(.month, from: date) == month,
              calendar.component(.day, from: date) == day
        else { return nil }
        return date
    }

    private static func inferYearDate(
        month: Int,
        day: Int,
        anchorYear: Int,
        anchorDate: Date,
        calendar: Calendar
    ) -> Date? {
        guard let candidate = validDate(year: anchorYear, month: month, day: day, calendar: calendar) else {
            return nil
        }
        let sixMonths: TimeInterval = 180 * 86400
        if anchorDate.timeIntervalSince(candidate) > sixMonths {
            return validDate(year: anchorYear + 1, month: month, day: day, calendar: calendar) ?? candidate
        }
        return candidate
    }

    private static func resolveRelativeWeekday(
        targetMondayIndex: Int,
        isNextWeek: Bool,
        anchorDate: Date,
        calendar: Calendar
    ) -> Date? {
        let currentMondayIndex = (calendar.component(.weekday, from: anchorDate) + 5) % 7
        var delta = targetMondayIndex - currentMondayIndex
        if isNextWeek {
            delta += 7
        }
        return calendar.date(byAdding: .day, value: delta, to: calendar.startOfDay(for: anchorDate))
    }

    private static func chineseWeekdayMondayIndex(_ char: String) -> Int? {
        switch char {
        case "一": return 0
        case "二": return 1
        case "三": return 2
        case "四": return 3
        case "五": return 4
        case "六": return 5
        case "日", "天": return 6
        default: return nil
        }
    }

    private static func englishWeekdayMondayIndex(_ word: String) -> Int? {
        switch word.lowercased() {
        case "monday": return 0
        case "tuesday": return 1
        case "wednesday": return 2
        case "thursday": return 3
        case "friday": return 4
        case "saturday": return 5
        case "sunday": return 6
        default: return nil
        }
    }

    private static func englishMonth(_ word: String) -> Int? {
        switch word.lowercased().prefix(3) {
        case "jan": return 1
        case "feb": return 2
        case "mar": return 3
        case "apr": return 4
        case "may": return 5
        case "jun": return 6
        case "jul": return 7
        case "aug": return 8
        case "sep": return 9
        case "oct": return 10
        case "nov": return 11
        case "dec": return 12
        default: return nil
        }
    }

    private static func parseChineseNumber(_ str: String) -> Int? {
        let map: [Character: Int] = [
            "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
            "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
        ]
        if str == "十" { return 10 }
        if str == "二十" { return 20 }
        if str == "三十" { return 30 }
        if str.hasPrefix("十"), str.count == 2, let ones = map[str.last!] {
            return 10 + ones
        }
        if str.hasPrefix("二十"), str.count == 3, let ones = map[str.last!] {
            return 20 + ones
        }
        if str.hasPrefix("三十"), str.count == 3, let ones = map[str.last!] {
            return 30 + ones
        }
        if str.count == 1, let val = map[str.first!] {
            return val
        }
        return nil
    }

    private static func matchesWordOrSubstring(_ text: String, keyword: String) -> Bool {
        let isASCIIWord = keyword.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == " " || $0 == "-") }
        if isASCIIWord {
            let escaped = NSRegularExpression.escapedPattern(for: keyword)
            return matchesRegex(text, pattern: "(?i)\\b\(escaped)\\b")
        }
        return text.range(of: keyword, options: .caseInsensitive) != nil
    }

    private static func overlaps(_ range: Range<String.Index>, existing: [DateMatch]) -> Bool {
        existing.contains { $0.range.overlaps(range) }
    }

    private static func regexMatches(_ pattern: String, in text: String) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return []
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: nsRange)
    }

    private static func matchesRegex(_ text: String, pattern: String) -> Bool {
        !regexMatches(pattern, in: text).isEmpty
    }

    private static func group(_ result: NSTextCheckingResult, _ index: Int, in text: String) -> String {
        guard index < result.numberOfRanges,
              let range = Range(result.range(at: index), in: text)
        else { return "" }
        return String(text[range])
    }
}
