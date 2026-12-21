import Foundation

/// Runs the full URL → download → transcribe → Notion upload pipeline for a single URL.
/// Progress is reported via the async stream. Subtitle choice is handled via a continuation
/// that suspends until the UI resolves it (see SubtitleChoiceRequest).
final class TranscriptionPipeline: Sendable {
    private let youtube: YouTubeService
    private let transcription: TranscriptionService
    private let config: ConfigService

    init(youtube: YouTubeService, transcription: TranscriptionService, config: ConfigService = .shared) {
        self.youtube = youtube
        self.transcription = transcription
        self.config = config
    }

    // MARK: - Run

    /// Process one URL. Reports progress via `onProgress`. Subtitle choice is requested via
    /// `onSubtitleChoice` when auto-subtitle doesn't resolve a remembered language. Returns the outcome.
    func run(
        url: String,
        preloadedMetadata: YouTubeMetadata? = nil,
        onProgress: @Sendable @escaping (PipelineProgress) -> Void,
        onSubtitleChoice: @Sendable @escaping (YouTubeMetadata, [String]) async -> SubtitleChoiceDecision
    ) async throws -> PipelineRunOutcome {
        let startTime = Date()

        // ── Fetch metadata ───────────────────────────────────────────────────
        let meta: YouTubeMetadata
        if let preloadedMetadata {
            meta = preloadedMetadata
        } else {
            onProgress(.init(stage: .fetchingMetadata, percent: 0.02, message: "메타데이터 가져오는 중..."))
            try Task.checkCancellation()
            meta = try await youtube.fetchMetadata(url: url)
        }

        // ── Duplicate check ──────────────────────────────────────────────────
        onProgress(.init(stage: .checkingDuplicate, percent: 0.05, message: "중복 확인 중..."))
        let notion = NotionService(apiKey: config.notionApiKey, databaseId: config.notionDbId)
        // (Duplicate alert is handled at ViewModel level before calling run())

        // ── Subtitle choice ──────────────────────────────────────────────────
        var usedSubtitle = false
        var transcriptText = ""
        var language = "unknown"

        let subtitleLangs = meta.subtitleLanguages
        var chosenLang: String? = nil

        if !subtitleLangs.isEmpty {
            if config.autoSubtitle,
               let autoLang = config.matchingAutoSubtitleLanguage(in: subtitleLangs) {
                chosenLang = autoLang
            } else {
                let decision = await onSubtitleChoice(meta, subtitleLangs)
                switch decision {
                case .useSubtitle(let lang):
                    chosenLang = lang
                case .transcribeWithAI:
                    chosenLang = nil
                case .deferToEnd:
                    return .deferredSubtitle(meta)
                case .cancelled:
                    throw CancellationError()
                }
            }
        }

        // ── Create Notion page ───────────────────────────────────────────────
        try Task.checkCancellation()
        _ = try await notion.createPage(title: meta.title, youtubeUrl: url, uploadDate: meta.uploadDateISO)

        if let lang = chosenLang {
            // ── Download subtitles ───────────────────────────────────────────
            onProgress(.init(stage: .downloading, percent: 0.10, message: "자막 다운로드 중..."))
            try Task.checkCancellation()
            do {
                transcriptText = try await youtube.downloadSubtitles(url: url, lang: lang)
                language = lang
                usedSubtitle = true
                try await notion.updateStatus("전사")
            } catch {
                // Subtitle download failed → fall back to audio transcription
                usedSubtitle = false
            }
        }

        if !usedSubtitle {
            // ── Download audio ───────────────────────────────────────────────
            try await notion.updateStatus("다운로드")
            let audio = try await youtube.downloadAudio(url: url) { msg in
                // Map yt-dlp progress to pipeline 8–35%
                let pct: Double
                if let p = Self.parseYtdlpPercent(msg) {
                    pct = 0.08 + p * 0.27
                } else {
                    pct = 0.10
                }
                onProgress(.init(stage: .downloading, percent: pct, message: msg))
            }
            defer { try? FileManager.default.removeItem(at: audio.audioPath.deletingLastPathComponent()) }

            // ── Transcribe ───────────────────────────────────────────────────
            try await notion.updateStatus("전사")
            try Task.checkCancellation()

            // Time-based progress estimation (Cohere CoreML speed_factor ≈ 12x real-time)
            let estimatedSecs = Double(audio.durationSeconds) / 12.0
            let transcribeStart = Date()
            let progressTask = Task {
                while !Task.isCancelled {
                    let elapsed = Date().timeIntervalSince(transcribeStart)
                    let pct = min(elapsed / max(estimatedSecs, 1), 1.0)
                    let barPct = 0.35 + pct * 0.55   // 35% → 90%
                    onProgress(.init(stage: .transcribing, percent: barPct, message: "전사 진행 중..."))
                    try? await Task.sleep(for: .seconds(1))
                }
            }

            let transcriptResult = try await transcription.transcribe(
                audioPath: audio.audioPath,
                isLive: audio.isLive,
                durationSeconds: audio.durationSeconds
            )
            progressTask.cancel()

            transcriptText = transcriptResult.text
            language = transcriptResult.language
        }

        // ── Upload to Notion ─────────────────────────────────────────────────
        onProgress(.init(stage: .uploading, percent: 0.92, message: "Notion에 업로드 중..."))
        try Task.checkCancellation()
        try await notion.addContentBlocks(youtubeUrl: url, transcript: transcriptText)

        let elapsed = Int(Date().timeIntervalSince(startTime))
        try await notion.complete(durationSeconds: meta.durationSeconds, elapsedSeconds: elapsed)
        onProgress(.init(stage: .uploading, percent: 1.0, message: "완료"))

        return .completed(
            PipelineResult(
                url: url,
                title: meta.title,
                text: transcriptText,
                language: language,
                notionPageUrl: await notion.pageUrl ?? "",
                durationSeconds: meta.durationSeconds,
                elapsedSeconds: elapsed,
                usedSubtitle: usedSubtitle
            )
        )
    }

    // MARK: - Duplicate Check (call before run())

    func checkDuplicate(url: String) async -> [String: String]? {
        let notion = NotionService(apiKey: config.notionApiKey, databaseId: config.notionDbId)
        return await notion.findByUrl(url)
    }

    // MARK: - Helpers

    private static func parseYtdlpPercent(_ msg: String) -> Double? {
        guard let range = msg.range(of: #"\d+\.?\d*"#, options: .regularExpression) else { return nil }
        return Double(msg[range]).map { $0 / 100.0 }
    }
}
