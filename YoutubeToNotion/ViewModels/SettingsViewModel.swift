import Foundation
import Combine

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var apiKey: String = ""
    @Published var dbUrl: String = ""
    @Published var dbId: String = ""
    @Published var savedMessage: String = ""
    @Published var isValidating: Bool = false
    @Published var saveError: Bool = false
    @Published var transcriptionMode: TranscriptionMode = .standard
    @Published var speakerDiarization: Bool = true
    @Published var autoSubtitle: Bool = false
    @Published var autoSubtitleLanguages: [String] = []

    private let config = ConfigService.shared
    private var cancellables = Set<AnyCancellable>()

    init() {
        apiKey = config.notionApiKey
        dbUrl = config.notionDbUrl
        dbId = config.notionDbId
        transcriptionMode = config.transcriptionMode
        speakerDiarization = config.speakerDiarization
        autoSubtitle = config.autoSubtitle
        autoSubtitleLanguages = config.autoSubtitleLanguages

        // Auto-extract DB ID when URL changes
        $dbUrl
            .map { ConfigService.extractDbId(from: $0) }
            .assign(to: &$dbId)

        $transcriptionMode
            .dropFirst()
            .sink { [weak self] newValue in
                self?.config.transcriptionMode = newValue
            }
            .store(in: &cancellables)

        $speakerDiarization
            .dropFirst()
            .sink { [weak self] newValue in
                self?.config.speakerDiarization = newValue
            }
            .store(in: &cancellables)

        $autoSubtitle
            .dropFirst()
            .sink { [weak self] newValue in
                self?.config.autoSubtitle = newValue
            }
            .store(in: &cancellables)

        NotificationCenter.default
            .publisher(for: .notionConfigDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let latestMode = self.config.transcriptionMode
                if self.transcriptionMode != latestMode {
                    self.transcriptionMode = latestMode
                }
                let latestDiarization = self.config.speakerDiarization
                if self.speakerDiarization != latestDiarization {
                    self.speakerDiarization = latestDiarization
                }
                let latestAutoSubtitle = self.config.autoSubtitle
                if self.autoSubtitle != latestAutoSubtitle {
                    self.autoSubtitle = latestAutoSubtitle
                }
                let latestLangs = self.config.autoSubtitleLanguages
                if self.autoSubtitleLanguages != latestLangs {
                    self.autoSubtitleLanguages = latestLangs
                }
            }
            .store(in: &cancellables)
    }

    func save() {
        isValidating = true
        saveError = false
        savedMessage = "연결 확인 중..."
        Task {
            let result = await NotionService.validateConnection(
                apiKey: apiKey.trimmingCharacters(in: .whitespaces),
                databaseId: dbId.trimmingCharacters(in: .whitespaces)
            )
            isValidating = false
            switch result {
            case .success:
                config.notionApiKey = apiKey
                config.notionDbUrl = dbUrl
                config.notionDbId = dbId
                saveError = false
                savedMessage = "연결 성공! 저장됐습니다."
                try? await Task.sleep(for: .seconds(2))
                savedMessage = ""
            case .failure(let error):
                // Left on screen until the next attempt — a property checklist is
                // something the user reads while fixing their Notion database.
                saveError = true
                savedMessage = error.localizedDescription
            }
        }
    }

    func removeAutoSubtitleLanguage(_ lang: String) {
        config.removeAutoSubtitleLanguage(lang)
        autoSubtitleLanguages = config.autoSubtitleLanguages
    }

    func clearAutoSubtitleLanguages() {
        config.clearAutoSubtitleLanguages()
        autoSubtitleLanguages = config.autoSubtitleLanguages
    }

    var canSave: Bool {
        !isValidating &&
        !apiKey.trimmingCharacters(in: .whitespaces).isEmpty &&
        !dbId.trimmingCharacters(in: .whitespaces).isEmpty
    }
}
