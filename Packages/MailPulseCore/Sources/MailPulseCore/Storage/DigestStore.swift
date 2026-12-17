import Foundation

public struct IgnoredScheduleRecord: Codable, Sendable, Equatable {
    public var scheduleID: String
    public var sourceEmailID: String?
    public var title: String?
    public var startDate: Date?
    public var ignoredAt: Date

    private enum CodingKeys: String, CodingKey {
        case scheduleID
        case sourceEmailID
        case title
        case startDate
        case ignoredAt
    }

    public init(
        scheduleID: String,
        sourceEmailID: String? = nil,
        title: String? = nil,
        startDate: Date? = nil,
        ignoredAt: Date = Date()
    ) {
        self.scheduleID = scheduleID
        self.sourceEmailID = sourceEmailID
        self.title = title
        self.startDate = startDate
        self.ignoredAt = ignoredAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.scheduleID = try container.decode(String.self, forKey: .scheduleID)
        self.sourceEmailID = try container.decodeIfPresent(String.self, forKey: .sourceEmailID)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.startDate = try container.decodeIfPresent(Date.self, forKey: .startDate)
        self.ignoredAt = try container.decodeIfPresent(Date.self, forKey: .ignoredAt) ?? Date()
    }
}

public final class DigestStore: @unchecked Sendable {
    public static let shared = DigestStore()

    private let directory: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library", isDirectory: true)
                    .appendingPathComponent("Application Support", isDirectory: true)
            self.directory = base.appendingPathComponent("MailPulse", isDirectory: true)
        }

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public static func dateKey(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    // MARK: - Settings

    public func loadSettings() -> AppSettings {
        lock.lock()
        defer { lock.unlock() }

        let url = directory.appendingPathComponent("settings.json")
        guard let data = try? Data(contentsOf: url),
              let settings = try? decoder.decode(AppSettings.self, from: data) else {
            return .default
        }
        return settings
    }

    public func saveSettings(_ settings: AppSettings) throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        let data = try encoder.encode(settings)
        let url = directory.appendingPathComponent("settings.json")
        try data.write(to: url, options: .atomic)
    }

    // MARK: - DailyDigest

    public func loadDigest(forDateKey dateKey: String? = nil) -> DailyDigest? {
        lock.lock()
        defer { lock.unlock() }

        if let dateKey {
            let url = digestFileURL(forDateKey: dateKey)
            guard let data = try? Data(contentsOf: url),
                  let digest = try? decoder.decode(DailyDigest.self, from: data) else {
                return nil
            }
            return digest
        }

        let todayURL = digestFileURL(forDateKey: Self.dateKey(for: Date()))
        if let data = try? Data(contentsOf: todayURL),
           let digest = try? decoder.decode(DailyDigest.self, from: data) {
            return digest
        }

        let latestURL = directory.appendingPathComponent("latest_digest.json")
        if let data = try? Data(contentsOf: latestURL),
           let digest = try? decoder.decode(DailyDigest.self, from: data) {
            return digest
        }

        return nil
    }

    public func saveDigest(_ digest: DailyDigest) throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        let data = try encoder.encode(digest)
        let datedURL = digestFileURL(forDateKey: digest.dateKey)
        let latestURL = directory.appendingPathComponent("latest_digest.json")
        try data.write(to: datedURL, options: .atomic)
        try data.write(to: latestURL, options: .atomic)
    }

    // MARK: - Added Calendar Records

    public func loadAddedCalendarMap() -> [String: AddedCalendarRecord] {
        lock.lock()
        defer { lock.unlock() }

        let url = directory.appendingPathComponent("added_calendar_map.json")
        guard let data = try? Data(contentsOf: url),
              let map = try? decoder.decode([String: AddedCalendarRecord].self, from: data) else {
            return [:]
        }
        return map
    }

    public func saveAddedCalendarRecord(_ record: AddedCalendarRecord, forScheduleID scheduleID: String) throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        let url = directory.appendingPathComponent("added_calendar_map.json")
        var map: [String: AddedCalendarRecord] = [:]
        if let data = try? Data(contentsOf: url),
           let existing = try? decoder.decode([String: AddedCalendarRecord].self, from: data) {
            map = existing
        }
        map[scheduleID] = record
        let encoded = try encoder.encode(map)
        try encoded.write(to: url, options: .atomic)
    }

    // MARK: - Ignored Schedules

    public func loadIgnoredRecords() -> [IgnoredScheduleRecord] {
        lock.lock()
        defer { lock.unlock() }

        return loadIgnoredRecordsLocked()
    }

    public func loadIgnoredScheduleIDs() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }

        let records = loadIgnoredRecordsLocked()
        return Set(records.map(\.scheduleID))
    }

    public func ignoreSchedule(id: String) throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        var records = loadIgnoredRecordsLocked().filter { $0.scheduleID != id }
        records.append(IgnoredScheduleRecord(scheduleID: id, ignoredAt: Date()))
        try saveIgnoredRecordsLocked(records)
    }

    public func ignoreSchedule(_ item: ScheduleItem) throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        var records = loadIgnoredRecordsLocked().filter { $0.scheduleID != item.id }
        records.append(
            IgnoredScheduleRecord(
                scheduleID: item.id,
                sourceEmailID: item.sourceEmailID,
                title: item.title,
                startDate: item.startDate,
                ignoredAt: Date()
            )
        )
        try saveIgnoredRecordsLocked(records)
    }

    public func restoreIgnoredSchedule(id: String) throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        let records = loadIgnoredRecordsLocked().filter { $0.scheduleID != id }
        try saveIgnoredRecordsLocked(records)
    }

    public func restoreIgnoredSchedule(_ item: ScheduleItem) throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        let records = loadIgnoredRecordsLocked().filter { !Self.isScheduleIgnored(item, records: [$0]) }
        try saveIgnoredRecordsLocked(records)
    }

    public func clearIgnoredSchedules() throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        try saveIgnoredRecordsLocked([])
    }

    public static func isScheduleIgnored(_ item: ScheduleItem, records: [IgnoredScheduleRecord]) -> Bool {
        let itemNormTitle = normalizeScheduleTitle(item.title)
        let calendar = Calendar.current

        for record in records {
            if record.scheduleID == item.id {
                return true
            }
            guard let recEmailID = record.sourceEmailID,
                  recEmailID == item.sourceEmailID,
                  let recDate = record.startDate else {
                continue
            }

            let timeDiff = abs(recDate.timeIntervalSince(item.startDate))
            let withinWindow = timeDiff <= 6 * 3600 || calendar.isDate(recDate, inSameDayAs: item.startDate)
            guard withinWindow else { continue }

            if timeDiff <= 30 * 60 {
                return true
            }

            if let recTitle = record.title {
                let recNormTitle = normalizeScheduleTitle(recTitle)
                if !recNormTitle.isEmpty && !itemNormTitle.isEmpty &&
                    (recNormTitle == itemNormTitle || recNormTitle.contains(itemNormTitle) || itemNormTitle.contains(recNormTitle)) {
                    return true
                }
            }
        }

        return false
    }

    private static func normalizeScheduleTitle(_ title: String) -> String {
        let punctuation = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
        return title
            .lowercased()
            .components(separatedBy: punctuation)
            .joined()
    }

    private func loadIgnoredRecordsLocked() -> [IgnoredScheduleRecord] {
        let url = directory.appendingPathComponent("ignored_schedules.json")
        guard let data = try? Data(contentsOf: url),
              let records = try? decoder.decode([IgnoredScheduleRecord].self, from: data) else {
            return []
        }
        return records
    }

    private func saveIgnoredRecordsLocked(_ records: [IgnoredScheduleRecord]) throws {
        let url = directory.appendingPathComponent("ignored_schedules.json")
        let encoded = try encoder.encode(records)
        try encoded.write(to: url, options: .atomic)
    }

    // MARK: - Per-Email Analysis Cache

    public func loadEmailAnalysisCache() -> [String: CachedEmailAnalysis] {
        lock.lock()
        defer { lock.unlock() }

        let url = directory.appendingPathComponent("email_analysis_cache.json")
        guard let data = try? Data(contentsOf: url),
              let cache = try? decoder.decode([String: CachedEmailAnalysis].self, from: data) else {
            return [:]
        }

        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        return cache.filter { $0.value.analyzedAt >= cutoff }
    }

    public func saveEmailAnalysisCache(_ cache: [String: CachedEmailAnalysis]) throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        let pruned = cache.filter { $0.value.analyzedAt >= cutoff }
        let url = directory.appendingPathComponent("email_analysis_cache.json")
        let encoded = try encoder.encode(pruned)
        try encoded.write(to: url, options: .atomic)
    }

    public func clearEmailAnalysisCache() throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        let url = directory.appendingPathComponent("email_analysis_cache.json")
        let encoded = try encoder.encode([String: CachedEmailAnalysis]())
        try encoded.write(to: url, options: .atomic)
    }

    // MARK: - Helpers

    private func ensureDirectoryExists() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func digestFileURL(forDateKey dateKey: String) -> URL {
        let sanitized = dateKey.replacingOccurrences(of: "/", with: "-")
        return directory.appendingPathComponent("digest_\(sanitized).json")
    }
}
