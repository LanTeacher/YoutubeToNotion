import Foundation

/// Post-processing cleanup for transcription text.
/// Direct port of Python's _remove_repetitions (4-stage pipeline).
enum RepetitionRemover {
    static func remove(from text: String) -> String {
        var result = text

        // Stage 1: Single words repeated 3+ times ("talk talk talk talk" → "talk")
        result = result.replacingOccurrences(
            of: #"\b(\w+)([\s,]+\1){2,}\b"#,
            with: "$1",
            options: .regularExpression
        )

        // Stage 2: "X and X and X" connector patterns (case-insensitive)
        result = result.replacingOccurrences(
            of: #"((?:\w+\s+){1,8}?\w+?)(?:\s+[Aa][Nn][Dd]\s+\1){2,}"#,
            with: "$1",
            options: .regularExpression
        )

        // Stage 3: Sentence-level deduplication
        let sentencePattern = try? NSRegularExpression(pattern: #"(?<=[.!?。])\s+"#)
        let range = NSRange(result.startIndex..., in: result)
        var sentences: [String]
        if let pattern = sentencePattern {
            let parts = pattern.splitString(result, range: range)
            sentences = parts
        } else {
            sentences = [result]
        }

        if sentences.count > 1 {
            var deduped = [sentences[0]]
            for sentence in sentences.dropFirst() {
                let normS = normalize(sentence)
                let normPrev = normalize(deduped.last ?? "")
                if !normS.isEmpty && normS != normPrev {
                    deduped.append(sentence)
                }
            }
            result = deduped.joined(separator: " ")
        }

        // Stage 4: Collapse multiple spaces
        result = result.replacingOccurrences(
            of: #"\s{2,}"#,
            with: " ",
            options: .regularExpression
        )
        result = result.trimmingCharacters(in: .whitespaces)

        return result
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: #"[^\w\s]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}

private extension NSRegularExpression {
    func splitString(_ string: String, range: NSRange) -> [String] {
        var result: [String] = []
        var lastEnd = string.startIndex
        let matches = self.matches(in: string, range: range)
        for match in matches {
            if let matchRange = Range(match.range, in: string) {
                result.append(String(string[lastEnd..<matchRange.lowerBound]))
                lastEnd = matchRange.upperBound
            }
        }
        result.append(String(string[lastEnd...]))
        return result.filter { !$0.isEmpty }
    }
}
