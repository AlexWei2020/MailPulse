import CryptoKit
import Foundation

public final class ScheduleExtractor: Sendable {
    public init() {}

    public func extractSchedules(from emails: [EmailMessage], referenceDate: Date = Date()) -> [ScheduleItem] {
        var candidates: [ScheduleItem] = []
        let calendar = Calendar.current

        for email in emails {
            let cleanedBody = Self.stripQuotedReply(email.bodyPlainText)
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
        let globalLocation = Self.extractLocation(from: text)
        let segments = Self.splitSegments(text)
        var results: [ScheduleItem] = []

        for segment in segments {
            let dateMatches = Self.findDateMatches(in: segment, anchorDate: anchorDate, calendar: calendar)
            guard !dateMatches.isEmpty else { continue }

            let segmentLocation = Self.extractLocation(from: segment) ?? globalLocation

            for (index, dateMatch) in dateMatches.enumerated() {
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

                let title = Self.buildTitle(
                    segment: segment,
                    subject: email.subject,
                    isDeadline: isDeadline,
                    isFromSubject: isFromSubject
                )
                let priority = Self.classifyPriority(
                    segment: segment,
                    subject: email.subject,
                    isFlagged: email.isFlagged,
                    isDeadline: isDeadline,
                    startDate: startDate,
                    referenceDate: referenceDate
                )
                let confidence = Self.computeConfidence(
                    hasExplicitDate: dateMatch.isExplicit,
                    hasTime: parsedTime != nil,
                    hasLocation: segmentLocation != nil,
                    segment: segment,
                    isDeadline: isDeadline
                )
                let id = Self.deterministicID(title: title, startDate: startDate)
                let senderDisplay = email.senderName.isEmpty ? email.senderAddress : email.senderName
                let notes = segment.trimmingCharacters(in: .whitespacesAndNewlines)

                results.append(
                    ScheduleItem(
                        id: id,
                        title: title,
                        startDate: startDate,
                        endDate: endDate,
                        isAllDay: isAllDay,
                        location: segmentLocation,
                        notes: notes,
                        sourceEmailID: email.id,
                        sourceEmailSubject: email.subject,
                        sourceSender: senderDisplay,
                        priority: priority,
                        confidence: confidence,
                        calendarEventIdentifier: nil,
                        addedCalendarName: nil
                    )
                )
            }
        }

        return results
    }

    // MARK: - Quoted Reply Stripping & Segmentation

    static func stripQuotedReply(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var kept: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(">") {
                continue
            }
            if Self.matchesRegex(trimmed, pattern: #"(?i)^-{3,}\s*original\s+message\s*-{3,}$"#)
                || Self.matchesRegex(trimmed, pattern: #"^在\s*\d{4}年\d{1,2}月\d{1,2}日.*写道[：:]?$"#)
                || Self.matchesRegex(trimmed, pattern: #"(?i)^on\s+.+wrote:\s*$"#)
                || Self.matchesRegex(trimmed, pattern: #"^-{5,}\s*转发的邮件\s*-{5,}$"#)
                || Self.matchesRegex(trimmed, pattern: #"^发件人[：:].+$"#)
                || Self.matchesRegex(trimmed, pattern: #"(?i)^from:\s+.+$"#)
            {
                break
            }
            kept.append(line)
        }

        let joined = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? text : joined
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

    // MARK: - Date Matching

    private struct DateMatch {
        let range: Range<String.Index>
        let date: Date
        let isExplicit: Bool
        let impliedEvening: Bool
    }

    private static func findDateMatches(in text: String, anchorDate: Date, calendar: Calendar) -> [DateMatch] {
        var matches: [DateMatch] = []
        let anchorYear = calendar.component(.year, from: anchorDate)

        // 1. Full YYYY年MM月DD日 / YYYY-MM-DD / YYYY/MM/DD
        let fullDatePattern = #"(\d{4})\s*[年\-/]\s*(\d{1,2})\s*[月\-/]\s*(\d{1,2})\s*日?"#
        for m in regexMatches(fullDatePattern, in: text) {
            if let y = Int(group(m, 1, in: text)),
               let mo = Int(group(m, 2, in: text)),
               let d = Int(group(m, 3, in: text)),
               let date = validDate(year: y, month: mo, day: d, calendar: calendar),
               let range = Range(m.range, in: text)
            {
                matches.append(DateMatch(range: range, date: date, isExplicit: true, impliedEvening: false))
            }
        }

        // 2. Chinese M月D日 / M月D号
        let zhMonthDayPattern = #"(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]"#
        for m in regexMatches(zhMonthDayPattern, in: text) {
            guard let range = Range(m.range, in: text), !overlaps(range, existing: matches) else { continue }
            if let mo = Int(group(m, 1, in: text)),
               let d = Int(group(m, 2, in: text)),
               let date = inferYearDate(month: mo, day: d, anchorYear: anchorYear, anchorDate: anchorDate, calendar: calendar)
            {
                matches.append(DateMatch(range: range, date: date, isExplicit: true, impliedEvening: false))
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
                matches.append(DateMatch(range: range, date: date, isExplicit: true, impliedEvening: false))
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
                    matches.append(DateMatch(range: range, date: valid, isExplicit: true, impliedEvening: false))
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
                matches.append(DateMatch(range: range, date: date, isExplicit: false, impliedEvening: false))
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
                matches.append(DateMatch(range: range, date: date, isExplicit: false, impliedEvening: evening))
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
                    matches.append(DateMatch(range: range, date: valid, isExplicit: false, impliedEvening: false))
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
                matches.append(DateMatch(range: range, date: date, isExplicit: false, impliedEvening: token == "tonight"))
            }
        }

        return matches.sorted { $0.range.lowerBound < $1.range.lowerBound }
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
        // 1. Online meeting URLs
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

        // 2. Named meeting platform with ID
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

        // 3. Explicit label: 地点 / 会议室 / Location / Room / Venue
        var physicalLocation: String?
        let labelPattern = #"(?i)(?:地点|会议室|地址|Location|Room|Venue)\s*[：:]\s*([^\n\r。；;]{2,60})"#
        if let m = regexMatches(labelPattern, in: text).first {
            let captured = group(m, 1, in: text).trimmingCharacters(in: .whitespacesAndNewlines)
            if !captured.isEmpty {
                physicalLocation = captured
            }
        }

        // 4. Inline room pattern if no labeled location found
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

        // 5. Fallback platform name mention if no URL or ID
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
        isFromSubject: Bool
    ) -> String {
        let cleanedSubject = stripSubjectPrefixes(subject)
        if isFromSubject {
            return truncateTitle(cleanedSubject)
        }

        if isDeadline && !cleanedSubject.isEmpty {
            return cleanedSubject.contains("截止") || cleanedSubject.localizedCaseInsensitiveContains("deadline")
                ? truncateTitle(cleanedSubject)
                : truncateTitle("截止：\(cleanedSubject)")
        }

        if !cleanedSubject.isEmpty && cleanedSubject.count <= 36 {
            return cleanedSubject
        }

        let trimmedSegment = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        return truncateTitle(trimmedSegment.isEmpty ? cleanedSubject : trimmedSegment)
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
        return keywords.contains { text.range(of: $0, options: .caseInsensitive) != nil }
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
        if urgentKeywords.contains(where: { combined.range(of: $0, options: .caseInsensitive) != nil }) {
            return .urgent
        }
        if isDeadline && startDate.timeIntervalSince(referenceDate) <= 36 * 3600 {
            return .urgent
        }
        if isFlagged && isDeadline {
            return .urgent
        }

        let importantKeywords = ["会议", "评审", "审批", "汇报", "研讨会", "航班", "高铁", "行程", "面试", "meeting", "review", "approval", "flight", "seminar", "interview"]
        if isFlagged || isDeadline || importantKeywords.contains(where: { combined.range(of: $0, options: .caseInsensitive) != nil }) {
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
        if isDeadline || eventKeywords.contains(where: { segment.range(of: $0, options: .caseInsensitive) != nil }) {
            score += 0.05
        }
        return min(0.99, (score * 100).rounded() / 100)
    }

    private static func deduplicate(_ items: [ScheduleItem]) -> [ScheduleItem] {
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

    private static func deterministicID(title: String, startDate: Date) -> String {
        let normalizedTitle = normalizeForComparison(title)
        let minuteBucket = Int(startDate.timeIntervalSince1970 / 60)
        let seed = "\(normalizedTitle)|\(minuteBucket)"
        let digest = SHA256.hash(data: Data(seed.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func normalizeForComparison(_ text: String) -> String {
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
        if str.hasPrefix("十"), str.count == 2, let ones = map[str.last!] {
            return 10 + ones
        }
        if str.hasPrefix("二十"), str.count == 3, let ones = map[str.last!] {
            return 20 + ones
        }
        if str == "二十" { return 20 }
        if str.count == 1, let val = map[str.first!] {
            return val
        }
        return nil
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
