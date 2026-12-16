import Foundation

public struct IgnoredScheduleRecord: Codable, Sendable, Equatable {
    public var scheduleID: String
    public var ignoredAt: Date

    public init(scheduleID: String, ignoredAt: Date = Date()) {
        self.scheduleID = scheduleID
        self.ignoredAt = ignoredAt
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

    public func restoreIgnoredSchedule(id: String) throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        let records = loadIgnoredRecordsLocked().filter { $0.scheduleID != id }
        try saveIgnoredRecordsLocked(records)
    }

    public func clearIgnoredSchedules() throws {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExists()
        try saveIgnoredRecordsLocked([])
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

    // MARK: - Helpers

    private func ensureDirectoryExists() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func digestFileURL(forDateKey dateKey: String) -> URL {
        let sanitized = dateKey.replacingOccurrences(of: "/", with: "-")
        return directory.appendingPathComponent("digest_\(sanitized).json")
    }
}
