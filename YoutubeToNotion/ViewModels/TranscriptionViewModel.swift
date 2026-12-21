import Foundation
import Combine

enum SubtitleUserSelection: Sendable {
    case language(String)
    case ignoreSubtitles
    case cancelled
}

struct SubtitleChoiceRequest: Identifiable {
    let id = UUID()
    let title: String
    let languages: [String]
    let autoSubtitleEnabled: Bool
    let reviewProgressText: String?
    let continuation: CheckedContinuation<SubtitleUserSelection, Never>
}

struct ErrorReviewRequest: Identifiable {
    let id = UUID()
    let url: String
    let message: String
    let reviewProgressText: String?
    let continuation: CheckedContinuation<Bool, Never>
}

struct DuplicateCheckRequest: Identifiable {
    let id = UUID()
    let existingTitle: String
    let existingStatus: String
    let reviewProgressText: String?
    let continuation: CheckedContinuation<Bool, Never>
}

enum ActiveDialogSheet: Identifiable {
    case subtitleChoice(SubtitleChoiceRequest)
    case errorReview(ErrorReviewRequest)

    var id: UUID {
        switch self {
        case .subtitleChoice(let req): return req.id
        case .errorReview(let req): return req.id
        }
    }
}

private enum DeferredQueueItem {
    case duplicate(url: String, existingTitle: String, existingStatus: String)
    case subtitleChoice(url: String, metadata: YouTubeMetadata)
    case failed(url: String, message: String)
}

@MainActor
final class TranscriptionViewModel: ObservableObject {
    // MARK: - Input
    @Published var urlText: String = ""

    // MARK: - State
    @Published var isRunning = false
    @Published var progressPercent: Double = 0
    @Published var statusMessage: String = ""
    @Published var deferredCount: Int = 0

    // MARK: - Results
    @Published var results: [PipelineItemResult] = []

    // MARK: - Dialogs
    @Published var activeSheet: ActiveDialogSheet? = nil
    @Published var pendingDuplicateCheck: DuplicateCheckRequest? = nil

    // MARK: - Queue
    private var urlQueue: [String] = []
    private var runningTask: Task<Void, Never>? = nil
    private var lastDialogDismissedAt: Date? = nil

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
        results = []
        deferredCount = 0
        isRunning = true
        progressPercent = 0
        statusMessage = ""

        runningTask = Task {
            await processQueue()
            let wasCancelled = Task.isCancelled
            await MainActor.run {
                deferredCount = 0
                isRunning = false
                if !wasCancelled {
                    progressPercent = 1.0
                }
                runningTask = nil
            }
        }
    }

    func stop() {
        cancelPendingDialogs()
        runningTask?.cancel()
        runningTask = nil
        deferredCount = 0
        isRunning = false
        statusMessage = "취소됨"
    }

    // MARK: - Queue Processing

    private func processQueue() async {
        let total = urlQueue.count
        let isBatch = total > 1
        var deferredItems: [DeferredQueueItem] = []

        // ── Pass 1: Run all URLs, deferring prompts and failures in batch mode ──
        for (i, url) in urlQueue.enumerated() {
            guard !Task.isCancelled else { break }
            let prefix = isBatch ? "[\(i + 1)/\(total)] " : ""

            // Duplicate check
            if let existing = await pipeline.checkDuplicate(url: url) {
                let existingTitle = existing["title"] ?? ""
                let existingStatus = existing["status"] ?? ""
                if isBatch {
                    deferredItems.append(.duplicate(
                        url: url,
                        existingTitle: existingTitle,
                        existingStatus: existingStatus
                    ))
                    deferredCount = deferredItems.count
                    statusMessage = "\(prefix)중복 영상 — 마지막에 다시 확인"
                    progressPercent = Double(i + 1) / Double(total)
                    continue
                } else {
                    let proceed = await promptDuplicateCheck(
                        existingTitle: existingTitle,
                        existingStatus: existingStatus,
                        reviewProgressText: nil
                    )
                    guard proceed, !Task.isCancelled else { continue }
                }
            }

            // Run pipeline
            do {
                let outcome = try await pipeline.run(
                    url: url,
                    onProgress: { [weak self] progress in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.progressPercent = (Double(i) + progress.percent) / Double(total)
                            self.statusMessage = prefix + progress.message
                        }
                    },
                    onSubtitleChoice: { [weak self] meta, langs in
                        guard let self else { return .cancelled }
                        if isBatch {
                            return .deferToEnd
                        }
                        return await self.promptSubtitleChoiceInteractively(
                            title: meta.title,
                            languages: langs,
                            reviewProgressText: nil
                        )
                    }
                )

                switch outcome {
                case .completed(let result):
                    results.append(.success(result))
                case .deferredSubtitle(let meta):
                    deferredItems.append(.subtitleChoice(url: url, metadata: meta))
                    deferredCount = deferredItems.count
                    statusMessage = "\(prefix)자막 선택 보류 — 마지막에 확인"
                    progressPercent = Double(i + 1) / Double(total)
                }
            } catch is CancellationError {
                break
            } catch {
                if isBatch {
                    deferredItems.append(.failed(url: url, message: error.localizedDescription))
                    deferredCount = deferredItems.count
                    statusMessage = "\(prefix)오류 발생 — 마지막에 다시 확인"
                    progressPercent = Double(i + 1) / Double(total)
                } else {
                    results.append(.failure(PipelineError(url: url, message: error.localizedDescription)))
                }
            }
        }

        // ── Pass 2: Sequentially review deferred items at the end ─────────────
        guard !deferredItems.isEmpty, !Task.isCancelled else { return }

        let reviewTotal = deferredItems.count
        for (idx, item) in deferredItems.enumerated() {
            guard !Task.isCancelled else { break }
            deferredCount = reviewTotal - idx
            let reviewLabel = "확인 \(idx + 1)/\(reviewTotal)"
            let prefix = "[\(reviewLabel)] "
            progressPercent = Double(idx) / Double(reviewTotal)

            switch item {
            case .duplicate(let url, let existingTitle, let existingStatus):
                statusMessage = "\(prefix)중복 영상 확인 중..."
                let proceed = await promptDuplicateCheck(
                    existingTitle: existingTitle,
                    existingStatus: existingStatus,
                    reviewProgressText: reviewLabel
                )
                guard proceed, !Task.isCancelled else { continue }
                await runInteractiveWithErrorReview(
                    url: url,
                    preloadedMetadata: nil,
                    prefix: prefix,
                    reviewLabel: reviewLabel,
                    reviewIndex: idx,
                    reviewTotal: reviewTotal
                )

            case .subtitleChoice(let url, let metadata):
                statusMessage = "\(prefix)자막 선택 확인 중..."
                await runInteractiveWithErrorReview(
                    url: url,
                    preloadedMetadata: metadata,
                    prefix: prefix,
                    reviewLabel: reviewLabel,
                    reviewIndex: idx,
                    reviewTotal: reviewTotal
                )

            case .failed(let url, let message):
                statusMessage = "\(prefix)오류 항목 확인 중..."
                await reviewAndRetryFailure(
                    url: url,
                    initialMessage: message,
                    prefix: prefix,
                    reviewLabel: reviewLabel,
                    reviewIndex: idx,
                    reviewTotal: reviewTotal
                )
            }
        }
        deferredCount = 0
    }

    private func executeInteractivePipeline(
        url: String,
        preloadedMetadata: YouTubeMetadata?,
        prefix: String,
        reviewLabel: String,
        reviewIndex: Int,
        reviewTotal: Int
    ) async throws -> PipelineResult? {
        let outcome = try await pipeline.run(
            url: url,
            preloadedMetadata: preloadedMetadata,
            onProgress: { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.progressPercent = (Double(reviewIndex) + progress.percent) / Double(reviewTotal)
                    self.statusMessage = prefix + progress.message
                }
            },
            onSubtitleChoice: { [weak self] meta, langs in
                guard let self else { return .cancelled }
                return await self.promptSubtitleChoiceInteractively(
                    title: meta.title,
                    languages: langs,
                    reviewProgressText: reviewLabel
                )
            }
        )
        if case .completed(let result) = outcome {
            return result
        }
        return nil
    }

    private func runInteractiveWithErrorReview(
        url: String,
        preloadedMetadata: YouTubeMetadata?,
        prefix: String,
        reviewLabel: String,
        reviewIndex: Int,
        reviewTotal: Int
    ) async {
        do {
            if let result = try await executeInteractivePipeline(
                url: url,
                preloadedMetadata: preloadedMetadata,
                prefix: prefix,
                reviewLabel: reviewLabel,
                reviewIndex: reviewIndex,
                reviewTotal: reviewTotal
            ) {
                results.append(.success(result))
            }
        } catch is CancellationError {
            return
        } catch {
            await reviewAndRetryFailure(
                url: url,
                initialMessage: error.localizedDescription,
                prefix: prefix,
                reviewLabel: reviewLabel,
                reviewIndex: reviewIndex,
                reviewTotal: reviewTotal
            )
        }
    }

    private func reviewAndRetryFailure(
        url: String,
        initialMessage: String,
        prefix: String,
        reviewLabel: String,
        reviewIndex: Int,
        reviewTotal: Int
    ) async {
        var currentMessage = initialMessage
        while !Task.isCancelled {
            let shouldRetry = await promptErrorReview(
                url: url,
                message: currentMessage,
                reviewProgressText: reviewLabel
            )
            guard !Task.isCancelled else { return }
            guard shouldRetry else {
                results.append(.failure(PipelineError(url: url, message: currentMessage)))
                return
            }

            do {
                if let result = try await executeInteractivePipeline(
                    url: url,
                    preloadedMetadata: nil,
                    prefix: prefix,
                    reviewLabel: reviewLabel,
                    reviewIndex: reviewIndex,
                    reviewTotal: reviewTotal
                ) {
                    results.append(.success(result))
                }
                return
            } catch is CancellationError {
                return
            } catch {
                currentMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Interactive Dialog Prompts

    private func waitForDialogTransitionIfNeeded() async {
        guard let lastDismissed = lastDialogDismissedAt else { return }
        let elapsed = Date().timeIntervalSince(lastDismissed)
        let minimumDelay: TimeInterval = 0.3
        if elapsed < minimumDelay {
            let remainingMs = Int(((minimumDelay - elapsed) * 1000).rounded(.up))
            try? await Task.sleep(for: .milliseconds(max(remainingMs, 1)))
        }
    }

    private func promptDuplicateCheck(
        existingTitle: String,
        existingStatus: String,
        reviewProgressText: String?
    ) async -> Bool {
        await waitForDialogTransitionIfNeeded()
        guard !Task.isCancelled else { return false }
        return await withCheckedContinuation { cont in
            pendingDuplicateCheck = DuplicateCheckRequest(
                existingTitle: existingTitle,
                existingStatus: existingStatus,
                reviewProgressText: reviewProgressText,
                continuation: cont
            )
        }
    }

    private func promptSubtitleChoiceInteractively(
        title: String,
        languages: [String],
        reviewProgressText: String?
    ) async -> SubtitleChoiceDecision {
        await waitForDialogTransitionIfNeeded()
        guard !Task.isCancelled else { return .cancelled }

        let autoEnabled = ConfigService.shared.autoSubtitle
        let selection: SubtitleUserSelection = await withCheckedContinuation { cont in
            let req = SubtitleChoiceRequest(
                title: title,
                languages: languages,
                autoSubtitleEnabled: autoEnabled,
                reviewProgressText: reviewProgressText,
                continuation: cont
            )
            activeSheet = .subtitleChoice(req)
        }

        switch selection {
        case .language(let lang):
            if ConfigService.shared.autoSubtitle {
                ConfigService.shared.addAutoSubtitleLanguage(lang)
            }
            return .useSubtitle(lang)
        case .ignoreSubtitles:
            return .transcribeWithAI
        case .cancelled:
            return .cancelled
        }
    }

    private func promptErrorReview(
        url: String,
        message: String,
        reviewProgressText: String?
    ) async -> Bool {
        await waitForDialogTransitionIfNeeded()
        guard !Task.isCancelled else { return false }
        return await withCheckedContinuation { cont in
            let req = ErrorReviewRequest(
                url: url,
                message: message,
                reviewProgressText: reviewProgressText,
                continuation: cont
            )
            activeSheet = .errorReview(req)
        }
    }

    private func cancelPendingDialogs() {
        if let sheet = activeSheet {
            activeSheet = nil
            lastDialogDismissedAt = Date()
            switch sheet {
            case .subtitleChoice(let req):
                req.continuation.resume(returning: .cancelled)
            case .errorReview(let req):
                req.continuation.resume(returning: false)
            }
        }
        if let dup = pendingDuplicateCheck {
            pendingDuplicateCheck = nil
            lastDialogDismissedAt = Date()
            dup.continuation.resume(returning: false)
        }
    }

    // MARK: - Dialog Resolutions

    func resolveSubtitleChoice(id: UUID, selection: SubtitleUserSelection) {
        guard case .subtitleChoice(let req) = activeSheet, req.id == id else { return }
        activeSheet = nil
        lastDialogDismissedAt = Date()
        req.continuation.resume(returning: selection)
    }

    func resolveErrorReview(id: UUID, retry: Bool) {
        guard case .errorReview(let req) = activeSheet, req.id == id else { return }
        activeSheet = nil
        lastDialogDismissedAt = Date()
        req.continuation.resume(returning: retry)
    }

    func resolveDuplicateCheck(id: UUID, proceed: Bool) {
        guard let req = pendingDuplicateCheck, req.id == id else { return }
        pendingDuplicateCheck = nil
        lastDialogDismissedAt = Date()
        req.continuation.resume(returning: proceed)
    }
}
