import Foundation
import WhisperKit

enum TranscriptionMode: String, Codable, CaseIterable {
    case standard // 기본
    case quality  // 품질 우선

    var displayName: String {
        switch self {
        case .standard: return "기본"
        case .quality:  return "품질 우선"
        }
    }

    var description: String {
        switch self {
        case .standard: return "빠른 전사, 자동 정돈"
        case .quality:  return "원문 충실, 시간 더 소요"
        }
    }

    func decodingOptions(language: String?) -> DecodingOptions {
        switch self {
        case .standard:
            return DecodingOptions(
                verbose: false,
                task: .transcribe,
                language: language,
                temperature: 0.0,
                temperatureIncrementOnFallback: 0.2,
                temperatureFallbackCount: 3,
                usePrefillPrompt: true,
                skipSpecialTokens: true,
                wordTimestamps: false,
                suppressBlank: true,
                compressionRatioThreshold: 2.4,
                logProbThreshold: -1.0,
                noSpeechThreshold: 0.6,
                concurrentWorkerCount: 4,
                chunkingStrategy: .vad
            )
        case .quality:
            return DecodingOptions(
                verbose: false,
                task: .transcribe,
                language: language,
                temperature: 0.0,
                temperatureIncrementOnFallback: 0.2,
                temperatureFallbackCount: 5,
                usePrefillPrompt: true,
                skipSpecialTokens: true,
                wordTimestamps: false,
                suppressBlank: true,
                compressionRatioThreshold: 2.4,
                logProbThreshold: -1.0,
                noSpeechThreshold: 0.6,
                concurrentWorkerCount: 1,
                chunkingStrategy: nil
            )
        }
    }
}

struct TranscriptionResult {
    let text: String
    let language: String
}

actor TranscriptionService {
    private let modelManager: ModelManagerService

    init(modelManager: ModelManagerService) {
        self.modelManager = modelManager
    }

    func transcribe(audioPath: URL, isLive: Bool = false, durationSeconds: Int = 0) async throws -> TranscriptionResult {
        let pipe = try await modelManager.pipeline()

        // Language detection. For live streams, the first 30s is often intro/BGM/silence,
        // so sample from the midpoint instead. Otherwise use the default (first 30s).
        let detectedLanguage: String?
        if isLive && durationSeconds > 60 {
            detectedLanguage = try? await detectLanguageAtMidpoint(
                pipe: pipe,
                audioPath: audioPath,
                durationSeconds: durationSeconds
            )
        } else {
            detectedLanguage = try? await pipe.detectLanguage(audioPath: audioPath.path).language
        }

        let mode = ConfigService.shared.transcriptionMode
        let options = mode.decodingOptions(language: detectedLanguage)

        let results = try await pipe.transcribe(audioPath: audioPath.path, decodeOptions: options)

        guard !results.isEmpty else {
            return TranscriptionResult(text: "", language: "unknown")
        }

        // VAD chunking returns one TranscriptionResult per chunk; nil/.none returns one.
        // Segment timestamps are already in absolute time via updateSeekOffsetsForResults.
        let allSegments = results.flatMap { $0.segments }
        let rawText: String
        if !allSegments.isEmpty {
            rawText = HallucinationFilter.buildText(
                from: allSegments,
                compressionRatioThreshold: options.compressionRatioThreshold ?? 2.4,
                noSpeechThreshold: options.noSpeechThreshold ?? 0.6
            )
        } else {
            rawText = results.map { $0.text }.joined(separator: " ")
                .trimmingCharacters(in: CharacterSet.whitespaces)
        }

        // Remove all Whisper special tokens: <|8.08|>, <|en|>, <|startoftranscript|>, etc.
        let strippedText = rawText
            .replacingOccurrences(of: #"<\|[^|]+\|>"#, with: "", options: .regularExpression)
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let cleanText = RepetitionRemover.remove(from: strippedText)
        let language = results.first?.language ?? "unknown"

        return TranscriptionResult(text: cleanText, language: language)
    }

    /// Detects language from a 30-second window centered at the midpoint of the audio.
    /// Used for live streams where the first 30s is often intro/BGM, not spoken content.
    private func detectLanguageAtMidpoint(
        pipe: WhisperKit,
        audioPath: URL,
        durationSeconds: Int
    ) async throws -> String {
        let midpoint = Double(durationSeconds) / 2.0
        let start = max(0, midpoint - 15)
        let end = midpoint + 15
        let buffer = try AudioProcessor.loadAudio(
            fromPath: audioPath.path,
            channelMode: .sumChannels(nil),
            startTime: start,
            endTime: end,
            maxReadFrameSize: nil
        )
        let samples = AudioProcessor.convertBufferToArray(buffer: buffer)
        return try await pipe.detectLangauge(audioArray: samples).language
    }
}
