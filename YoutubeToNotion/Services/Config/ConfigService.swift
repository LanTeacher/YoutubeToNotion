import Foundation

extension Notification.Name {
    static let notionConfigDidChange = Notification.Name("notionConfigDidChange")
}

/// Manages app configuration. All settings stored in a JSON file under Application Support.
final class ConfigService {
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
    }

    private let configFile = ConfigService.baseDirectory.appendingPathComponent("config.json")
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
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        if let data = try? encoder.encode(config) {
            try? data.write(to: configFile, options: .atomic)
        }
        NotificationCenter.default.post(name: .notionConfigDidChange, object: nil)
    }

    // MARK: - Notion API Key

    var notionApiKey: String {
        get { config.notionApiKey }
        set { config.notionApiKey = newValue; save() }
    }

    // MARK: - Notion DB

    var notionDbUrl: String {
        get { config.notionDbUrl }
        set { config.notionDbUrl = newValue; save() }
    }

    var notionDbId: String {
        get { config.notionDbId }
        set { config.notionDbId = newValue; save() }
    }

    var keepAudio: Bool {
        get { config.keepAudio }
        set { config.keepAudio = newValue; save() }
    }

    // MARK: - Whisper Model

    var whisperModelName: String {
        get { config.whisperModelName }
        set { config.whisperModelName = newValue; save() }
    }

    // MARK: - Transcription Mode

    var transcriptionMode: TranscriptionMode {
        get { TranscriptionMode(rawValue: config.transcriptionMode) ?? .standard }
        set { config.transcriptionMode = newValue.rawValue; save() }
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
