import Foundation
import Combine

struct SubtitleChoiceRequest: Identifiable {
    let id = UUID()
    let title: String
    let languages: [String]
    let continuation: CheckedContinuation<String?, Never>
}

struct DuplicateCheckRequest: Identifiable {
    let id = UUID()
    let existingTitle: String
    let existingStatus: String
    let continuation: CheckedContinuation<Bool, Never>
}

@MainActor
final class TranscriptionViewModel: ObservableObject {
    // MARK: - Input
    @Published var urlText: String = ""

    // MARK: - State
    @Published var isRunning = false
    @Published var progressPercent: Double = 0
    @Published var statusMessage: String = ""

    // MARK: - Results
    @Published var results: [PipelineItemResult] = []

    // MARK: - Dialogs
    @Published var pendingSubtitleChoice: SubtitleChoiceRequest? = nil
    @Published var pendingDuplicateCheck: DuplicateCheckRequest? = nil

    // MARK: - Queue
    private var urlQueue: [String] = []
    private var currentIndex = 0
    private var runningTask: Task<Void, Never>? = nil

    private let pipeline: TranscriptionPipeline

    init(pipeline: TranscriptionPipeline) {
        self.pipeline = pipeline
    }

    // MARK: - Start / Stop

    func start() {
        guard !isRunning else { stop(); return }

        let urls = urlText
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard !urls.isEmpty else { return }

        urlQueue = urls
        currentIndex = 0
        results = []
        isRunning = true
        progressPercent = 0

        runningTask = Task {
            await processQueue()
            await MainActor.run {
                isRunning = false
                progressPercent = isRunning ? progressPercent : 1.0
            }
        }
    }

    func stop() {
        runningTask?.cancel()
        runningTask = nil
        isRunning = false
        statusMessage = "취소됨"
    }

    // MARK: - Queue Processing

    private func processQueue() async {
        // Prefetch task for the next URL while current transcribes
        var prefetchTask: Task<AudioDownloadResult?, Never>? = nil

        for (i, url) in urlQueue.enumerated() {
            guard !Task.isCancelled else { break }
            currentIndex = i
            let total = urlQueue.count

            let prefix = total > 1 ? "[\(i+1)/\(total)] " : ""

            // ── Duplicate check ──────────────────────────────────────────────
            if let existing = await pipeline.checkDuplicate(url: url) {
                let proceed = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                    pendingDuplicateCheck = DuplicateCheckRequest(
                        existingTitle: existing["title"] ?? "",
                        existingStatus: existing["status"] ?? "",
                        continuation: cont
                    )
                }
                pendingDuplicateCheck = nil
                if !proceed { continue }
            }

            // ── Run pipeline ─────────────────────────────────────────────────
            do {
                let result = try await pipeline.run(
                    url: url,
                    onProgress: { [weak self] progress in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            let overall = (Double(i) + progress.percent) / Double(total)
                            self.progressPercent = overall
                            self.statusMessage = prefix + progress.message
                        }
                    },
                    onSubtitleChoice: { [weak self] title, langs in
                        guard let self else { return nil }
                        return await withCheckedContinuation { cont in
                            Task { @MainActor [weak self] in
                                self?.pendingSubtitleChoice = SubtitleChoiceRequest(
                                    title: title,
                                    languages: langs,
                                    continuation: cont
                                )
                            }
                        }
                    }
                )
                results.append(.success(result))
            } catch is CancellationError {
                break
            } catch {
                results.append(.failure(PipelineError(url: url, message: error.localizedDescription)))
            }

            pendingSubtitleChoice = nil
        }
    }

    // MARK: - Dialog Resolutions

    func resolveSubtitleChoice(_ choice: String?) {
        pendingSubtitleChoice?.continuation.resume(returning: choice)
        pendingSubtitleChoice = nil
    }

    func resolveDuplicateCheck(proceed: Bool) {
        pendingDuplicateCheck?.continuation.resume(returning: proceed)
        pendingDuplicateCheck = nil
    }
}
