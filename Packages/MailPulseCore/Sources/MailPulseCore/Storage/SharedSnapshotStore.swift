import Foundation

public enum SharedSnapshotStore {
    public static func save(_ snapshot: WidgetSnapshot) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)

        let targets = writeTargetURLs()
        var wroteAtLeastOne = false
        var primaryError: Error?

        for (index, fileURL) in targets.enumerated() {
            do {
                let dirURL = fileURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
                wroteAtLeastOne = true
            } catch {
                if index == 0 {
                    primaryError = error
                }
            }
        }

        if !wroteAtLeastOne, let primaryError {
            throw primaryError
        }
    }

    public static func load() -> WidgetSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for fileURL in readCandidateURLs() {
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                continue
            }
            if let data = try? Data(contentsOf: fileURL),
               let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data) {
                return snapshot
            }
        }
        return nil
    }

    private static func writeTargetURLs() -> [URL] {
        var urls: [URL] = []
        let home = FileManager.default.homeDirectoryForCurrentUser

        // 1. ~/Library/Application Support/MailPulse/widget_snapshot.json
        let appSupport = home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("MailPulse", isDirectory: true)
            .appendingPathComponent(SharedConstants.snapshotFileName)
        urls.append(appSupport)

        // 2. ~/Library/Containers/com.alexwei.mailpulse.widget/Data/Library/Application Support/MailPulse/widget_snapshot.json
        let widgetContainer = home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Containers", isDirectory: true)
            .appendingPathComponent(SharedConstants.widgetBundleID, isDirectory: true)
            .appendingPathComponent("Data", isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("MailPulse", isDirectory: true)
            .appendingPathComponent(SharedConstants.snapshotFileName)
        urls.append(widgetContainer)

        // 3. App Group container if available
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedConstants.appGroupID) {
            let groupFile = groupURL
                .appendingPathComponent("MailPulse", isDirectory: true)
                .appendingPathComponent(SharedConstants.snapshotFileName)
            urls.append(groupFile)
        }

        return urls
    }

    private static func readCandidateURLs() -> [URL] {
        var urls: [URL] = []

        // 1. App Group container if available
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedConstants.appGroupID) {
            urls.append(
                groupURL
                    .appendingPathComponent("MailPulse", isDirectory: true)
                    .appendingPathComponent(SharedConstants.snapshotFileName)
            )
        }

        // 2. Current process applicationSupportDirectory/MailPulse/widget_snapshot.json
        if let processAppSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            urls.append(
                processAppSupport
                    .appendingPathComponent("MailPulse", isDirectory: true)
                    .appendingPathComponent(SharedConstants.snapshotFileName)
            )
        }

        // 3. ~/Library/Application Support/MailPulse/widget_snapshot.json
        let homeAppSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("MailPulse", isDirectory: true)
            .appendingPathComponent(SharedConstants.snapshotFileName)
        if !urls.contains(homeAppSupport) {
            urls.append(homeAppSupport)
        }

        return urls
    }
}
