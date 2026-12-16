import Foundation
import CoreFoundation

public enum MIMEDecoder {
    // MARK: - RFC 2047 Header Decoding

    private struct EncodedWordToken {
        let range: NSRange
        let charset: String
        let encoding: String
        let payload: String
    }

    public static func decodeHeader(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }

        // Unfold RFC 5322 folded headers first
        let unfolded = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"\n[ \t]+"#, with: " ", options: .regularExpression)

        let pattern = #"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return unfolded.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let nsString = unfolded as NSString
        let matches = regex.matches(in: unfolded, options: [], range: NSRange(location: 0, length: nsString.length))
        guard !matches.isEmpty else {
            return unfolded.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var tokens: [EncodedWordToken] = []
        for match in matches {
            let charset = nsString.substring(with: match.range(at: 1))
            let encoding = nsString.substring(with: match.range(at: 2)).uppercased()
            let payload = nsString.substring(with: match.range(at: 3))
            tokens.append(
                EncodedWordToken(
                    range: match.range,
                    charset: charset,
                    encoding: encoding,
                    payload: payload
                )
            )
        }

        // Collapse whitespace-only gaps between consecutive encoded words and merge adjacent same-charset bytes
        var result = ""
        var cursor = 0
        var index = 0

        while index < tokens.count {
            let token = tokens[index]
            if token.range.location > cursor {
                let gapRange = NSRange(location: cursor, length: token.range.location - cursor)
                let gap = nsString.substring(with: gapRange)
                let isOnlyWhitespace = gap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                // Preserve plain text gaps; omit whitespace strictly between adjacent encoded words
                if index == 0 || !isOnlyWhitespace {
                    result += gap
                }
            }

            var combinedBytes = decodeEncodedWordPayload(token.payload, encoding: token.encoding)
            let currentCharset = canonicalCharset(token.charset)
            var lastEnd = token.range.location + token.range.length
            var nextIndex = index + 1

            while nextIndex < tokens.count {
                let nextToken = tokens[nextIndex]
                let betweenRange = NSRange(location: lastEnd, length: nextToken.range.location - lastEnd)
                let between = nsString.substring(with: betweenRange)
                let betweenIsWhitespace = between.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                if betweenIsWhitespace && canonicalCharset(nextToken.charset) == currentCharset {
                    combinedBytes.append(decodeEncodedWordPayload(nextToken.payload, encoding: nextToken.encoding))
                    lastEnd = nextToken.range.location + nextToken.range.length
                    nextIndex += 1
                } else {
                    break
                }
            }

            result += decodeString(from: combinedBytes, charset: currentCharset)
            cursor = lastEnd
            index = nextIndex
        }

        if cursor < nsString.length {
            result += nsString.substring(from: cursor)
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEncodedWordPayload(_ payload: String, encoding: String) -> Data {
        if encoding == "B" {
            let cleaned = payload.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
            if let decoded = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) {
                return decoded
            }
            // Handle unpadded base64 defensively
            let remainder = cleaned.count % 4
            if remainder > 0 {
                let padded = cleaned + String(repeating: "=", count: 4 - remainder)
                if let decoded = Data(base64Encoded: padded, options: .ignoreUnknownCharacters) {
                    return decoded
                }
            }
            return Data(payload.utf8)
        } else {
            // RFC 2047 Q-encoding: '_' -> space (0x20), '=XX' -> hex byte
            return decodeQuotedPrintableBytes(payload, treatUnderscoreAsSpace: true)
        }
    }

    // MARK: - Body Extraction

    public static func extractPlainTextBody(from rawMessage: Data) -> String {
        guard !rawMessage.isEmpty else { return "" }
        let extracted = extractPartText(from: rawMessage)
        return normalizeExtractedText(extracted)
    }

    private static func extractPartText(from partData: Data) -> String {
        let (headers, bodyData) = splitHeadersAndBody(partData)
        let contentTypeRaw = headers["content-type"] ?? "text/plain; charset=utf-8"
        let transferEncoding = (headers["content-transfer-encoding"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let disposition = (headers["content-disposition"] ?? "").lowercased()

        if disposition.hasPrefix("attachment") {
            return ""
        }

        let (mimeType, params) = parseContentType(contentTypeRaw)

        if mimeType.hasPrefix("multipart/") {
            guard let boundary = params["boundary"], !boundary.isEmpty else {
                return decodeLeafText(bodyData, transferEncoding: transferEncoding, charset: params["charset"], isHTML: false)
            }
            let subParts = splitMultipartBody(bodyData, boundary: boundary)

            if mimeType == "multipart/alternative" {
                var plainTexts: [String] = []
                var htmlFallbacks: [String] = []

                for subPart in subParts {
                    let (subHeaders, _) = splitHeadersAndBody(subPart)
                    let subCT = subHeaders["content-type"] ?? "text/plain"
                    let (subMime, _) = parseContentType(subCT)

                    let text = extractPartText(from: subPart)
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

                    if subMime == "text/html" {
                        htmlFallbacks.append(text)
                    } else {
                        plainTexts.append(text)
                    }
                }

                if !plainTexts.isEmpty {
                    return plainTexts.joined(separator: "\n\n")
                }
                return htmlFallbacks.joined(separator: "\n\n")
            } else {
                var collected: [String] = []
                for subPart in subParts {
                    let text = extractPartText(from: subPart)
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        collected.append(text)
                    }
                }
                return collected.joined(separator: "\n\n")
            }
        }

        if mimeType == "text/plain" {
            return decodeLeafText(bodyData, transferEncoding: transferEncoding, charset: params["charset"], isHTML: false)
        }

        if mimeType == "text/html" {
            return decodeLeafText(bodyData, transferEncoding: transferEncoding, charset: params["charset"], isHTML: true)
        }

        // Ignore non-text MIME parts (images, PDFs, calendars without text, etc.)
        if !mimeType.hasPrefix("text/") && headers["content-type"] != nil {
            return ""
        }

        return decodeLeafText(bodyData, transferEncoding: transferEncoding, charset: params["charset"], isHTML: false)
    }

    private static func decodeLeafText(
        _ bodyData: Data,
        transferEncoding: String,
        charset: String?,
        isHTML: Bool
    ) -> String {
        let decodedBytes: Data
        switch transferEncoding {
        case "base64":
            let rawString = String(decoding: bodyData, as: UTF8.self)
            let cleaned = rawString.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
            decodedBytes = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) ?? bodyData
        case "quoted-printable":
            let rawString = String(data: bodyData, encoding: .isoLatin1) ?? String(decoding: bodyData, as: UTF8.self)
            decodedBytes = decodeQuotedPrintableBytes(rawString, treatUnderscoreAsSpace: false)
        default:
            decodedBytes = bodyData
        }

        let text = decodeString(from: decodedBytes, charset: charset)
        if isHTML || looksLikeHTML(text) {
            return htmlToPlainText(text)
        }
        return text
    }

    // MARK: - Header & Multipart Parsing

    public static func parseHeaders(from rawMessage: Data) -> [String: String] {
        splitHeadersAndBody(rawMessage).0
    }

    private static func splitHeadersAndBody(_ data: Data) -> ([String: String], Data) {
        let crlfSep = Data([0x0D, 0x0A, 0x0D, 0x0A])
        let lfSep = Data([0x0A, 0x0A])

        let headerData: Data
        let bodyData: Data

        if let range = data.range(of: crlfSep) {
            headerData = data.subdata(in: 0..<range.lowerBound)
            bodyData = data.subdata(in: range.upperBound..<data.count)
        } else if let range = data.range(of: lfSep) {
            headerData = data.subdata(in: 0..<range.lowerBound)
            bodyData = data.subdata(in: range.upperBound..<data.count)
        } else {
            return ([:], data)
        }

        let headerString = String(data: headerData, encoding: .utf8)
            ?? String(data: headerData, encoding: .isoLatin1)
            ?? ""

        let normalized = headerString.replacingOccurrences(of: "\r\n", with: "\n")
        var unfoldedLines: [String] = []
        for line in normalized.components(separatedBy: "\n") {
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), let last = unfoldedLines.popLast() {
                unfoldedLines.append(last + " " + line.trimmingCharacters(in: .whitespaces))
            } else {
                unfoldedLines.append(line)
            }
        }

        var headers: [String: String] = [:]
        for line in unfoldedLines {
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let key = line[..<colonIndex].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                headers[key] = value
            }
        }

        return (headers, bodyData)
    }

    private static func parseContentType(_ raw: String) -> (mimeType: String, params: [String: String]) {
        let parts = raw.split(separator: ";", omittingEmptySubsequences: false)
        let mimeType = parts.first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? "text/plain"

        var params: [String: String] = [:]
        for segment in parts.dropFirst() {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<eq].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var val = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2 {
                val = String(val.dropFirst().dropLast())
            }
            params[key] = val
        }
        return (mimeType, params)
    }

    private static func splitMultipartBody(_ bodyData: Data, boundary: String) -> [Data] {
        let marker = Data("--\(boundary)".utf8)
        var parts: [Data] = []
        var searchStart = 0

        var markerPositions: [Int] = []
        while searchStart < bodyData.count,
              let found = bodyData.range(of: marker, in: searchStart..<bodyData.count) {
            markerPositions.append(found.lowerBound)
            searchStart = found.upperBound
        }

        guard markerPositions.count >= 1 else {
            return []
        }

        for i in 0..<markerPositions.count {
            let markerStart = markerPositions[i]
            let afterMarker = markerStart + marker.count
            if afterMarker + 2 <= bodyData.count,
               bodyData[afterMarker] == 0x2D, bodyData[afterMarker + 1] == 0x2D {
                // Closing boundary "--boundary--"
                break
            }

            // Skip optional CRLF or LF right after boundary line
            var partStart = afterMarker
            while partStart < bodyData.count && bodyData[partStart] != 0x0A {
                partStart += 1
            }
            if partStart < bodyData.count && bodyData[partStart] == 0x0A {
                partStart += 1
            }

            let partEnd: Int
            if i + 1 < markerPositions.count {
                var end = markerPositions[i + 1]
                // Trim trailing CRLF / LF preceding next boundary
                if end > partStart && bodyData[end - 1] == 0x0A {
                    end -= 1
                    if end > partStart && bodyData[end - 1] == 0x0D {
                        end -= 1
                    }
                }
                partEnd = max(partStart, end)
            } else {
                partEnd = bodyData.count
            }

            if partEnd > partStart {
                parts.append(bodyData.subdata(in: partStart..<partEnd))
            }
        }

        return parts
    }

    // MARK: - Encoding & Charset Helpers

    private static func decodeQuotedPrintableBytes(_ input: String, treatUnderscoreAsSpace: Bool) -> Data {
        let bytes = Array(input.utf8)
        var output = Data()
        output.reserveCapacity(bytes.count)

        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x3D { // '='
                if i + 1 < bytes.count && bytes[i + 1] == 0x0A {
                    // Soft line break =\n
                    i += 2
                    continue
                }
                if i + 2 < bytes.count && bytes[i + 1] == 0x0D && bytes[i + 2] == 0x0A {
                    // Soft line break =\r\n
                    i += 3
                    continue
                }
                if i + 2 < bytes.count,
                   let hi = hexValue(bytes[i + 1]),
                   let lo = hexValue(bytes[i + 2]) {
                    output.append((hi << 4) | lo)
                    i += 3
                    continue
                }
            }

            if treatUnderscoreAsSpace && b == 0x5F { // '_'
                output.append(0x20)
            } else {
                output.append(b)
            }
            i += 1
        }

        return output
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x41...0x46: return byte - 0x41 + 10
        case 0x61...0x66: return byte - 0x61 + 10
        default: return nil
        }
    }

    private static func canonicalCharset(_ raw: String?) -> String {
        let cleaned = (raw ?? "utf-8")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch cleaned {
        case "gb2312", "gbk", "gb_2312-80", "csgb2312", "x-gbk", "gb18030":
            return "gb18030"
        case "utf8":
            return "utf-8"
        case "latin1", "iso8859-1", "iso-8859-1":
            return "iso-8859-1"
        default:
            return cleaned
        }
    }

    private static func decodeString(from data: Data, charset: String?) -> String {
        guard !data.isEmpty else { return "" }
        let normalized = canonicalCharset(charset)

        if normalized == "utf-8" {
            if let s = String(data: data, encoding: .utf8) {
                return s
            }
        } else if normalized == "gb18030" {
            let cfEncoding = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            let nsEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
            if let s = String(data: data, encoding: nsEncoding) {
                return s
            }
        } else if normalized == "iso-8859-1" {
            if let s = String(data: data, encoding: .isoLatin1) {
                return s
            }
        } else {
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(normalized as CFString)
            if cfEncoding != kCFStringEncodingInvalidId {
                let nsEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
                if let s = String(data: data, encoding: nsEncoding) {
                    return s
                }
            }
        }

        // Fallbacks
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gb = String(data: data, encoding: gbEncoding) {
            return gb
        }
        return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: - HTML to Plain Text

    private static func looksLikeHTML(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("<html") || lower.contains("<body") || lower.contains("<div") || lower.contains("<p>") || lower.contains("<br")
    }

    public static func htmlToPlainText(_ html: String) -> String {
        var s = html

        // Remove head, style, script blocks
        s = s.replacingOccurrences(of: #"(?is)<(script|style|head)\b[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?is)<!--.*?-->"#, with: " ", options: .regularExpression)

        // Block and break tags -> newlines
        s = s.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)</(p|div|li|tr|h[1-6]|blockquote|section|article)>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)<(li|tr)\b[^>]*>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)</(td|th)>"#, with: " ", options: .regularExpression)

        // Strip remaining tags
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)

        // Decode common HTML entities
        s = decodeHTMLEntities(s)

        return s
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        var s = input
        let named: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&mdash;", "—"),
            ("&ndash;", "–"),
            ("&hellip;", "…")
        ]
        for (entity, replacement) in named {
            s = s.replacingOccurrences(of: entity, with: replacement, options: .caseInsensitive)
        }

        // Numeric entities &#1234; and hex &#x1A2B;
        if let regex = try? NSRegularExpression(pattern: #"&#(x?[0-9a-fA-F]+);"#, options: []) {
            let ns = s as NSString
            let matches = regex.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var mutable = s
                for match in matches.reversed() {
                    let token = ns.substring(with: match.range(at: 1))
                    let scalarValue: UInt32?
                    if token.lowercased().hasPrefix("x") {
                        scalarValue = UInt32(token.dropFirst(), radix: 16)
                    } else {
                        scalarValue = UInt32(token, radix: 10)
                    }
                    if let val = scalarValue, let scalar = UnicodeScalar(val),
                       let swiftRange = Range(match.range, in: mutable) {
                        mutable.replaceSubrange(swiftRange, with: String(scalar))
                    }
                }
                s = mutable
            }
        }

        return s
    }

    private static func normalizeExtractedText(_ text: String) -> String {
        let normalizedNewlines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalizedNewlines.components(separatedBy: "\n").map { line in
            line
                .replacingOccurrences(of: "[ \\t\u{00A0}]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }

        var collapsed: [String] = []
        var blankRun = 0
        for line in lines {
            if line.isEmpty {
                blankRun += 1
                if blankRun <= 1 && !collapsed.isEmpty {
                    collapsed.append("")
                }
            } else {
                blankRun = 0
                collapsed.append(line)
            }
        }

        return collapsed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Address Parsing Utility

    public static func parseAddressHeader(_ raw: String) -> (name: String, address: String) {
        let decoded = decodeHeader(raw)
        if let lt = decoded.firstIndex(of: "<"),
           let gt = decoded[lt...].firstIndex(of: ">") {
            let email = String(decoded[decoded.index(after: lt)..<gt]).trimmingCharacters(in: .whitespacesAndNewlines)
            var name = String(decoded[..<lt]).trimmingCharacters(in: .whitespacesAndNewlines)
            if name.hasPrefix("\"") && name.hasSuffix("\"") && name.count >= 2 {
                name = String(name.dropFirst().dropLast())
            }
            if name.isEmpty {
                name = email
            }
            return (name, email)
        }
        let cleaned = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned, cleaned)
    }
}
