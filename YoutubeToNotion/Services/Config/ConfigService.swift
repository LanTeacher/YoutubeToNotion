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
        var whisperModelName: String = ""
        var transcriptionMode: String = "standard"
        // Optional so config.json files written before this field existed still decode
        var speakerDiarization: Bool? = true
        var ytdlpBundledStamp: String? = nil
        var ytdlpLastUpdateCheck: Double? = nil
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

    // MARK: - Whisper Model

    var whisperModelName: String {
        get { lock.withLock { config.whisperModelName } }
        set { lock.withLock { config.whisperModelName = newValue }; save() }
    }

    // MARK: - Speaker Diarization

    var speakerDiarization: Bool {
        get { lock.withLock { config.speakerDiarization ?? true } }
        set { lock.withLock { config.speakerDiarization = newValue }; save() }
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
        set { lock.withLock { config.transcriptionMode = newValue.rawValue }; save() }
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
