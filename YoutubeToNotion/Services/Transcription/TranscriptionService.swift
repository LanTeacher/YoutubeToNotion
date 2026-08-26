import Foundation
import WhisperKit
import SpeakerKit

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

/// App-level transcription output. (Named to avoid colliding with WhisperKit's
/// TranscriptionResult, which this file also works with.)
struct TranscriptOutput {
    let text: String
    let language: String
}

actor TranscriptionService {
    private let modelManager: ModelManagerService
    private var speakerKit: SpeakerKit?

    init(modelManager: ModelManagerService) {
        self.modelManager = modelManager
    }

    func transcribe(audioPath: URL, isLive: Bool = false, durationSeconds: Int = 0) async throws -> TranscriptOutput {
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
        let diarizationEnabled = ConfigService.shared.speakerDiarization
        var options = mode.decodingOptions(language: detectedLanguage)
        if diarizationEnabled {
            // Speaker-to-text matching works on word timings; without them every
            // segment is skipped during the merge.
            options.wordTimestamps = true
        }

        // Stream the file from disk in bounded-memory chunks instead of decoding the
        // whole thing into RAM first — a 3-hour video drops peak memory by 70%+.
        // Only for the .vad path: incremental loading always cuts chunks at VAD
        // boundaries, so the transcript is identical there, whereas the unchunked
        // quality mode would silently start behaving like .vad. WhisperKit intends
        // to make this the default in a future major version.
        let audioInputOptions = options.chunkingStrategy == .vad
            ? AudioInputOptions(audioLoadingMode: .incremental)
            : nil

        let results = try await pipe.transcribe(
            audioPath: audioPath.path,
            audioInputOptions: audioInputOptions,
            decodeOptions: options
        )

        guard !results.isEmpty else {
            return TranscriptOutput(text: "", language: "unknown")
        }

        // VAD chunking returns one TranscriptionResult per chunk; nil/.none returns one.
        // Segment timestamps are already in absolute time via updateSeekOffsetsForResults.
        let allSegments = results.flatMap { $0.segments }
        let language = results.first?.language ?? "unknown"

        // Speaker diarization: on success the labeled text replaces the plain
        // transcript; any failure silently falls back to the plain path below.
        if diarizationEnabled, !allSegments.isEmpty {
            if let labeled = await speakerLabeledText(
                results: results,
                audioPath: audioPath,
                compressionRatioThreshold: options.compressionRatioThreshold ?? 2.4,
                noSpeechThreshold: options.noSpeechThreshold ?? 0.6
            ) {
                return TranscriptOutput(text: labeled, language: language)
            }
        }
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

        return TranscriptOutput(text: cleanText, language: language)
    }

    // MARK: - Speaker Diarization

    private func loadSpeakerKit() async throws -> SpeakerKit {
        if let kit = speakerKit { return kit }
        // Models download to the same base folder as the Whisper models
        // (…/Application Support/YoutubeToNotion/models/argmaxinc/speakerkit-coreml).
        let kit = try await SpeakerKit(PyannoteConfig(
            downloadBase: ConfigService.baseDirectory.path,
            verbose: false
        ))
        speakerKit = kit
        return kit
    }

    /// Diarizes the audio and rebuilds the transcript as "화자 N:" labeled paragraphs
    /// (one per speaker turn, separated by newlines). Returns nil when diarization
    /// fails or no speaker could be matched, so the caller falls back to plain text.
    private func speakerLabeledText(
        results: [TranscriptionResult],
        audioPath: URL,
        compressionRatioThreshold: Float,
        noSpeechThreshold: Float
    ) async -> String? {
        do {
            let buffer = try AudioProcessor.loadAudio(
                fromPath: audioPath.path,
                channelMode: .sumChannels(nil),
                startTime: nil,
                endTime: nil,
                maxReadFrameSize: nil
            )
            let samples = AudioProcessor.convertBufferToArray(buffer: buffer)
            let kit = try await loadSpeakerKit()
            let diarization = try await kit.diarize(audioArray: samples)
            let groups = diarization.addSpeakerInfo(to: results, strategy: .segment)

            // Merge consecutive same-speaker segments into turns, applying the same
            // hallucination and near-duplicate filters as HallucinationFilter.buildText.
            var turns: [(speaker: Int?, text: String)] = []
            var lastAcceptedText: String? = nil
            for group in groups {
                for segment in group {
                    guard let t = segment.transcription else { continue }
                    if t.compressionRatio > compressionRatioThreshold { continue }
                    if t.noSpeechProb > noSpeechThreshold { continue }
                    let text = t.text.trimmingCharacters(in: .whitespaces)
                    if text.isEmpty { continue }
                    if let last = lastAcceptedText,
                       HallucinationFilter.textSimilarity(last, text) > 0.9 { continue }
                    lastAcceptedText = text

                    // Majority speaker among the segment's word timings
                    var counts: [Int: Int] = [:]
                    for word in segment.speakerWords {
                        if let id = word.speaker.speakerId { counts[id, default: 0] += 1 }
                    }
                    let speaker = counts.max(by: { $0.value < $1.value })?.key

                    if !turns.isEmpty, turns[turns.count - 1].speaker == speaker {
                        turns[turns.count - 1].text += " " + text
                    } else {
                        turns.append((speaker, text))
                    }
                }
            }

            // Labels only add information when at least two distinct speakers were
            // found. This also keeps output clean while macOS 27's CoreML regression
            // collapses every clustering to a single speaker (argmax-oss-swift #488).
            let distinctSpeakers = Set(turns.compactMap { $0.speaker })
            guard distinctSpeakers.count >= 2 else { return nil }

            // Number speakers 1, 2, … in order of first appearance
            var numbering: [Int: Int] = [:]
            for turn in turns {
                if let id = turn.speaker, numbering[id] == nil {
                    numbering[id] = numbering.count + 1
                }
            }

            let paragraphs = turns.compactMap { turn -> String? in
                let cleaned = Self.cleanSegmentText(turn.text)
                guard !cleaned.isEmpty else { return nil }
                if let id = turn.speaker, let n = numbering[id] {
                    return "화자 \(n): \(cleaned)"
                }
                return cleaned
            }
            guard !paragraphs.isEmpty else { return nil }
            return paragraphs.joined(separator: "\n")
        } catch {
            return nil
        }
    }

    /// Same cleanup the plain path applies globally: strip Whisper special tokens,
    /// collapse whitespace, remove repetitions — but per speaker turn.
    private static func cleanSegmentText(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: #"<\|[^|]+\|>"#, with: "", options: .regularExpression)
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return RepetitionRemover.remove(from: stripped)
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
