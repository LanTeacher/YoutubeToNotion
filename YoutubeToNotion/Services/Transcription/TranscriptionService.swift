import FluidAudio
import Foundation
import NaturalLanguage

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
        case .standard: return "빠른 전사, 추임새·반복 자동 정돈"
        case .quality:  return "원문 그대로 충실하게 전사"
        }
    }

    var cohereTranscriptMode: CohereAsrConfig.TranscriptMode {
        switch self {
        case .standard: return .clean
        case .quality:  return .verbatim
        }
    }
}

/// App-level transcription output.
struct TranscriptOutput {
    let text: String
    let language: String
}

actor TranscriptionService {
    private let modelManager: ModelManagerService
    private let coherePipeline = CoherePipeline()
    // Owned exclusively inside this actor because Nemotron3Diarizer is not thread-safe.
    private var diarizer: Nemotron3Diarizer?

    init(modelManager: ModelManagerService) {
        self.modelManager = modelManager
    }

    func transcribe(audioPath: URL, isLive: Bool = false, durationSeconds: Int = 0) async throws -> TranscriptOutput {
        let samples = try AudioConverter().resampleAudioFile(audioPath)
        let models = try await modelManager.loadedCohereModels()

        let mode = ConfigService.shared.transcriptionMode
        let diarizationEnabled = ConfigService.shared.speakerDiarization

        let result = try await coherePipeline.transcribeLong(
            audio: samples,
            models: models,
            language: nil,
            transcriptMode: mode.cohereTranscriptMode,
            chunking: .automatic,
            skipSilentWindows: true,
            maxConcurrency: 1
        )

        let plainText = Self.cleanText(result.text)
        let language = Self.detectLanguageCode(from: plainText)

        if diarizationEnabled, let words = result.wordTimings, !words.isEmpty {
            if let labeled = await speakerLabeledText(
                words: words,
                audioSamples: samples,
                plainText: plainText
            ) {
                return TranscriptOutput(text: labeled, language: language)
            }
        }

        return TranscriptOutput(text: plainText, language: language)
    }

    // MARK: - Speaker Diarization (NVIDIA Nemotron 3)

    private func loadDiarizer() async throws -> Nemotron3Diarizer {
        if let diarizer { return diarizer }
        let config = modelManager.activeProfile.diarizerConfig
        let cacheDirectory = modelManager.modelsDirectory
        let models = try await Nemotron3Models.loadFromHuggingFace(
            config: config,
            cacheDirectory: cacheDirectory,
            computeUnits: .all
        )
        let instance = Nemotron3Diarizer(config: config, models: models)
        diarizer = instance
        return instance
    }

    /// Diarizes 16 kHz mono samples with Nemotron 3 and aligns Cohere's 10 ms word
    /// timings into "화자 N:" turns. Returns nil if fewer than 2 speakers are
    /// detected or diarization fails, falling back to plain text.
    private func speakerLabeledText(
        words: [WordTiming],
        audioSamples: [Float],
        plainText: String
    ) async -> String? {
        do {
            let diarizer = try await loadDiarizer()
            let (probs, frameCount) = try diarizer.processComplete(audioSamples)
            let numSpeakers = diarizer.config.numSpeakers
            guard frameCount > 0,
                  !audioSamples.isEmpty,
                  probs.count >= frameCount * numSpeakers else {
                return nil
            }

            let totalDuration = Double(audioSamples.count) / Double(CohereAsrConfig.sampleRate)
            let minActiveSeconds = min(2.0, max(0.5, totalDuration * 0.15))
            let minActiveFrames = Int(minActiveSeconds * 100.0)

            var activeFrameCounts = [Int](repeating: 0, count: numSpeakers)
            for frame in 0..<frameCount {
                let base = frame * numSpeakers
                for spk in 0..<numSpeakers where probs[base + spk] > 0.5 {
                    activeFrameCounts[spk] += 1
                }
            }

            let validSpeakers = (0..<numSpeakers).filter { activeFrameCounts[$0] >= minActiveFrames }
            guard validSpeakers.count >= 2 else { return nil }

            // Assign each word to a valid speaker slot.
            var assigned: [(speaker: Int?, word: String)] = []
            assigned.reserveCapacity(words.count)
            var lastAssignedSpeaker: Int? = nil

            for wordTiming in words {
                let trimmedWord = wordTiming.word.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedWord.isEmpty else { continue }

                let startFrame = max(0, min(frameCount - 1, Int((wordTiming.startTime * 100.0).rounded(.down))))
                let endFrame = max(startFrame + 1, min(frameCount, Int((wordTiming.endTime * 100.0).rounded(.up))))

                var chosen = Self.bestSpeaker(
                    in: probs,
                    numSpeakers: numSpeakers,
                    candidates: validSpeakers,
                    frameRange: startFrame..<endFrame,
                    minAverageProb: 0.20
                )

                if chosen == nil {
                    let windowStart = max(0, startFrame - 100)
                    let windowEnd = min(frameCount, endFrame + 100)
                    chosen = Self.bestSpeaker(
                        in: probs,
                        numSpeakers: numSpeakers,
                        candidates: validSpeakers,
                        frameRange: windowStart..<windowEnd,
                        minAverageProb: 0.05
                    )
                }

                if chosen == nil {
                    chosen = lastAssignedSpeaker
                }
                if let chosen {
                    lastAssignedSpeaker = chosen
                }
                assigned.append((chosen, trimmedWord))
            }

            guard !assigned.isEmpty else { return nil }

            // Backfill leading unassigned words if any.
            if let firstKnown = assigned.first(where: { $0.speaker != nil })?.speaker {
                for idx in assigned.indices where assigned[idx].speaker == nil {
                    assigned[idx].speaker = firstKnown
                }
            }

            // Merge consecutive same-speaker words into turns.
            var turns = Self.mergeConsecutiveTurns(assigned)

            // Smooth 1-2 word outlier turns sandwiched between identical speaker turns.
            turns = Self.smoothShortOutlierTurns(turns)

            let distinctSpeakers = Set(turns.compactMap(\.speaker))
            guard distinctSpeakers.count >= 2 else { return nil }

            // Number speakers 1, 2, ... in order of first appearance.
            var numbering: [Int: Int] = [:]
            for turn in turns {
                if let spk = turn.speaker, numbering[spk] == nil {
                    numbering[spk] = numbering.count + 1
                }
            }

            let wordSeparator = Self.isNoSpaceCJK(plainText) ? "" : " "
            let paragraphs = turns.compactMap { turn -> String? in
                let joined = turn.words.joined(separator: wordSeparator)
                let cleaned = Self.cleanText(joined)
                guard !cleaned.isEmpty else { return nil }
                if let spk = turn.speaker, let number = numbering[spk] {
                    return "화자 \(number): \(cleaned)"
                }
                return cleaned
            }

            guard !paragraphs.isEmpty else { return nil }
            return paragraphs.joined(separator: "\n")
        } catch {
            return nil
        }
    }

    private static func bestSpeaker(
        in probs: [Float],
        numSpeakers: Int,
        candidates: [Int],
        frameRange: Range<Int>,
        minAverageProb: Float
    ) -> Int? {
        guard !frameRange.isEmpty, !candidates.isEmpty else { return nil }
        let spanCount = Float(frameRange.count)
        var bestSpeaker: Int? = nil
        var bestAvg: Float = -1

        for spk in candidates {
            var sum: Float = 0
            for frame in frameRange {
                sum += probs[frame * numSpeakers + spk]
            }
            let avg = sum / spanCount
            if avg > bestAvg {
                bestAvg = avg
                bestSpeaker = spk
            }
        }

        guard bestAvg >= minAverageProb else { return nil }
        return bestSpeaker
    }

    private static func mergeConsecutiveTurns(
        _ assigned: [(speaker: Int?, word: String)]
    ) -> [(speaker: Int?, words: [String])] {
        var turns: [(speaker: Int?, words: [String])] = []
        for item in assigned {
            if !turns.isEmpty, turns[turns.count - 1].speaker == item.speaker {
                turns[turns.count - 1].words.append(item.word)
            } else {
                turns.append((item.speaker, [item.word]))
            }
        }
        return turns
    }

    private static func smoothShortOutlierTurns(
        _ initialTurns: [(speaker: Int?, words: [String])]
    ) -> [(speaker: Int?, words: [String])] {
        var turns = initialTurns
        var changed = true
        while changed, turns.count >= 3 {
            changed = false
            var smoothed: [(speaker: Int?, words: [String])] = []
            var i = 0
            while i < turns.count {
                if i > 0, i + 1 < turns.count,
                   turns[i].words.count <= 2,
                   let prevSpeaker = smoothed.last?.speaker,
                   let nextSpeaker = turns[i + 1].speaker,
                   prevSpeaker == nextSpeaker,
                   turns[i].speaker != prevSpeaker
                {
                    smoothed[smoothed.count - 1].words.append(contentsOf: turns[i].words)
                    smoothed[smoothed.count - 1].words.append(contentsOf: turns[i + 1].words)
                    i += 2
                    changed = true
                    continue
                }
                if let last = smoothed.last, last.speaker == turns[i].speaker {
                    smoothed[smoothed.count - 1].words.append(contentsOf: turns[i].words)
                } else {
                    smoothed.append(turns[i])
                }
                i += 1
            }
            turns = smoothed
        }
        return turns
    }

    // MARK: - Text & Language Helpers

    static func cleanText(_ raw: String) -> String {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return RepetitionRemover.remove(from: collapsed)
    }

    static func detectLanguageCode(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "auto" }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(trimmed.prefix(2000)))
        guard let dominant = recognizer.dominantLanguage, dominant != .undetermined else {
            return "auto"
        }

        let raw = dominant.rawValue
        if raw.hasPrefix("zh") { return "zh" }
        return raw.split(separator: "-").first.map(String.init) ?? raw
    }

    private static func isNoSpaceCJK(_ text: String) -> Bool {
        var totalLetters = 0
        var cjkLetters = 0

        for scalar in text.unicodeScalars {
            // Hangul uses spaces in Korean; never treat Hangul text as spaceless.
            if (0xAC00...0xD7AF).contains(scalar.value)
                || (0x1100...0x11FF).contains(scalar.value)
                || (0x3130...0x318F).contains(scalar.value)
            {
                return false
            }

            if scalar.properties.isAlphabetic || CharacterSet.decimalDigits.contains(scalar) {
                totalLetters += 1
                if (0x4E00...0x9FFF).contains(scalar.value)
                    || (0x3400...0x4DBF).contains(scalar.value)
                    || (0x3040...0x30FF).contains(scalar.value)
                    || (0x31F0...0x31FF).contains(scalar.value)
                    || (0xFF66...0xFF9F).contains(scalar.value)
                {
                    cjkLetters += 1
                }
            }
        }

        guard totalLetters > 0 else { return false }
        return Double(cjkLetters) / Double(totalLetters) > 0.5
    }
}
