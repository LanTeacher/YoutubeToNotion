import Foundation
import Combine

/// Dependency injection container. Holds shared service instances and wires them together.
@MainActor
final class AppEnvironment: ObservableObject {
    let modelManager = ModelManagerService.shared
    let config = ConfigService.shared

    // Services — created once, shared
    let youtubeService = YouTubeService()

    lazy var transcriptionService = TranscriptionService(modelManager: modelManager)
    lazy var pipeline = TranscriptionPipeline(
        youtube: youtubeService,
        transcription: transcriptionService
    )
    lazy var transcriptionVM = TranscriptionViewModel(pipeline: pipeline)

    @Published var isNotionConfigured: Bool = false

    private var cancellables = Set<AnyCancellable>()

    init() {
        isNotionConfigured = !config.notionApiKey.isEmpty && !config.notionDbId.isEmpty

        modelManager.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        NotificationCenter.default
            .publisher(for: .notionConfigDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.objectWillChange.send()
                self.isNotionConfigured = !self.config.notionApiKey.isEmpty && !self.config.notionDbId.isEmpty
            }
            .store(in: &cancellables)
    }
}
