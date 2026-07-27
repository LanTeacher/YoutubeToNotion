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

    private let config = ConfigService.shared
    private var cancellables = Set<AnyCancellable>()

    init() {
        apiKey = config.notionApiKey
        dbUrl = config.notionDbUrl
        dbId = config.notionDbId

        // Auto-extract DB ID when URL changes
        $dbUrl
            .map { ConfigService.extractDbId(from: $0) }
            .assign(to: &$dbId)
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

    var canSave: Bool {
        !isValidating &&
        !apiKey.trimmingCharacters(in: .whitespaces).isEmpty &&
        !dbId.trimmingCharacters(in: .whitespaces).isEmpty
    }
}
