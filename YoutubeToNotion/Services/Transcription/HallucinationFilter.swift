import Foundation
import WhisperKit

/// Filters hallucinated segments from WhisperKit transcription results.
/// Direct port of Python's _build_text_from_segments.
enum HallucinationFilter {
    static func buildText(
        from segments: [TranscriptionSegment],
        compressionRatioThreshold: Float = 2.4,
        noSpeechThreshold: Float = 0.6
    ) -> String {
        var filtered: [String] = []

        for segment in segments {
            // Skip high compression ratio (nonsense output)
            if segment.compressionRatio > compressionRatioThreshold { continue }
            // Skip high no-speech probability (silence)
            if segment.noSpeechProb > noSpeechThreshold { continue }

            let text = segment.text.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }

            // Skip near-duplicate of previous segment (Jaccard similarity > 0.9)
            if let last = filtered.last, textSimilarity(last, text) > 0.9 { continue }

            filtered.append(text)
        }

        return filtered.joined(separator: " ")
    }

    /// Jaccard word-overlap similarity between two strings.
    static func textSimilarity(_ a: String, _ b: String) -> Double {
        let wa = Set(a.lowercased().components(separatedBy: .whitespaces).filter { !$0.isEmpty })
        let wb = Set(b.lowercased().components(separatedBy: .whitespaces).filter { !$0.isEmpty })
        guard !wa.isEmpty && !wb.isEmpty else { return 0 }
        let intersection = wa.intersection(wb).count
        let union = wa.union(wb).count
        return Double(intersection) / Double(union)
    }
}
