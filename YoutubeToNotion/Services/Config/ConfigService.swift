import Foundation

extension Notification.Name {
    static let notionConfigDidChange = Notification.Name("notionConfigDidChange")
}

/// Manages app configuration. All settings stored in a JSON file under Application Support.
/// `config` is guarded by `lock` so the singleton can be read from any actor
/// (settings UI on the main actor, TranscriptionService actor during transcription).
final class ConfigService: @unchecked Sendable {
    static let shared = ConfigService()

    // MARK: - App Paths

    static let baseDirectory: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("YoutubeToNotion")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let tempDirectory: URL = {
        let dir = baseDirectory.appendingPathComponent("temp")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    // MARK: - Config Model

    private struct Config: Codable {
        var notionApiKey: String = ""
        var notionDbUrl: String = ""
        var notionDbId: String = ""
        var keepAudio: Bool = false
        var transcriptionMode: String = "standard"
        // Optional so config.json files written before this field existed still decode
        var speakerDiarization: Bool? = true
        var ytdlpBundledStamp: String? = nil
        var ytdlpLastUpdateCheck: Double? = nil
        var autoSubtitle: Bool? = false
        var autoSubtitleLanguages: [String]? = nil
    }

    private let configFile = ConfigService.baseDirectory.appendingPathComponent("config.json")
    private let lock = NSLock()
    private var config: Config

    private init() {
        if let data = try? Data(contentsOf: ConfigService.baseDirectory.appendingPathComponent("config.json")),
           let decoded = try? JSONDecoder().decode(Config.self, from: data) {
            config = decoded
        } else {
            config = Config()
        }
    }

    private func save() {
        let snapshot = lock.withLock { config }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: configFile, options: .atomic)
        }
        NotificationCenter.default.post(name: .notionConfigDidChange, object: nil)
    }

    // MARK: - Notion API Key

    var notionApiKey: String {
        get { lock.withLock { config.notionApiKey } }
        set { lock.withLock { config.notionApiKey = newValue }; save() }
    }

    // MARK: - Notion DB

    var notionDbUrl: String {
        get { lock.withLock { config.notionDbUrl } }
        set { lock.withLock { config.notionDbUrl = newValue }; save() }
    }

    var notionDbId: String {
        get { lock.withLock { config.notionDbId } }
        set { lock.withLock { config.notionDbId = newValue }; save() }
    }

    var keepAudio: Bool {
        get { lock.withLock { config.keepAudio } }
        set { lock.withLock { config.keepAudio = newValue }; save() }
    }

    // MARK: - Speaker Diarization

    var speakerDiarization: Bool {
        get { lock.withLock { config.speakerDiarization ?? true } }
        set {
            let changed = lock.withLock {
                let current = config.speakerDiarization ?? true
                guard current != newValue else { return false }
                config.speakerDiarization = newValue
                return true
            }
            if changed { save() }
        }
    }

    // MARK: - yt-dlp Working Copy

    /// Identifies the bundled yt-dlp the working copy was cloned from, so an app
    /// update that ships a new binary replaces the stale working copy.
    var ytdlpBundledStamp: String {
        get { lock.withLock { config.ytdlpBundledStamp ?? "" } }
        set { lock.withLock { config.ytdlpBundledStamp = newValue }; save() }
    }

    var ytdlpLastUpdateCheck: Double {
        get { lock.withLock { config.ytdlpLastUpdateCheck ?? 0 } }
        set { lock.withLock { config.ytdlpLastUpdateCheck = newValue }; save() }
    }

    // MARK: - Transcription Mode

    var transcriptionMode: TranscriptionMode {
        get { lock.withLock { TranscriptionMode(rawValue: config.transcriptionMode) ?? .standard } }
        set {
            let changed = lock.withLock {
                let current = TranscriptionMode(rawValue: config.transcriptionMode) ?? .standard
                guard current != newValue else { return false }
                config.transcriptionMode = newValue.rawValue
                return true
            }
            if changed { save() }
        }
    }

    // MARK: - Auto Subtitle

    var autoSubtitle: Bool {
        get { lock.withLock { config.autoSubtitle ?? false } }
        set {
            let changed = lock.withLock {
                let current = config.autoSubtitle ?? false
                guard current != newValue else { return false }
                config.autoSubtitle = newValue
                return true
            }
            if changed { save() }
        }
    }

    var autoSubtitleLanguages: [String] {
        get { lock.withLock { config.autoSubtitleLanguages ?? [] } }
        set {
            let changed = lock.withLock {
                let current = config.autoSubtitleLanguages ?? []
                guard current != newValue else { return false }
                config.autoSubtitleLanguages = newValue
                return true
            }
            if changed { save() }
        }
    }

    func addAutoSubtitleLanguage(_ language: String) {
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let changed = lock.withLock {
            var current = config.autoSubtitleLanguages ?? []
            if current.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                return false
            }
            current.append(trimmed)
            config.autoSubtitleLanguages = current
            return true
        }
        if changed { save() }
    }

    func removeAutoSubtitleLanguage(_ language: String) {
        let changed = lock.withLock {
            var current = config.autoSubtitleLanguages ?? []
            let beforeCount = current.count
            current.removeAll { $0.caseInsensitiveCompare(language) == .orderedSame }
            guard current.count != beforeCount else { return false }
            config.autoSubtitleLanguages = current
            return true
        }
        if changed { save() }
    }

    func clearAutoSubtitleLanguages() {
        let changed = lock.withLock {
            let current = config.autoSubtitleLanguages ?? []
            guard !current.isEmpty else { return false }
            config.autoSubtitleLanguages = []
            return true
        }
        if changed { save() }
    }

    func matchingAutoSubtitleLanguage(in available: [String]) -> String? {
        let saved = autoSubtitleLanguages
        for preferred in saved {
            if let match = available.first(where: { $0.caseInsensitiveCompare(preferred) == .orderedSame }) {
                return match
            }
        }
        return nil
    }

    // MARK: - DB ID Extraction

    /// Extracts a 32-character Notion database ID from a URL or raw ID string.
    static func extractDbId(from input: String) -> String {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)

        // Already a raw 32-char hex string
        if clean.count == 32, clean.allSatisfy({ $0.isHexDigit }) {
            return clean
        }

        // UUID format with dashes (xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx)
        let uuidPattern = #"([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})"#
        if let range = clean.range(of: uuidPattern, options: .regularExpression) {
            return clean[range].replacingOccurrences(of: "-", with: "")
        }

        // 32-char hex anywhere in the URL
        let hexPattern = #"([0-9a-fA-F]{32})"#
        if let range = clean.range(of: hexPattern, options: .regularExpression) {
            return String(clean[range])
        }

        return ""
    }
}
