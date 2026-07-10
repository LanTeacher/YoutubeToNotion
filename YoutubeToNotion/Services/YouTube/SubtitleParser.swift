import Foundation

/// Parses VTT/SRT subtitle files into plain text.
/// Direct port of Python's _parse_subtitle_to_text.
enum SubtitleParser {
    static func parse(_ raw: String) -> String {
        var textLines: [String] = []
        var seen = Set<String>()

        for rawLine in raw.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)

            // Skip VTT header lines
            if line.hasPrefix("WEBVTT") || line.hasPrefix("Kind:") || line.hasPrefix("Language:") {
                continue
            }
            // Skip SRT sequence numbers (pure digit lines)
            if line.range(of: #"^\d+$"#, options: .regularExpression) != nil {
                continue
            }
            // Skip timestamp lines (VTT and SRT)
            if line.range(of: #"\d{2}:\d{2}[:.]\d{2}"#, options: .regularExpression) != nil {
                continue
            }
            // Skip empty lines
            if line.isEmpty { continue }

            // Remove VTT inline tags like <c>, </c>, <00:01:02.345>
            line = line.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            line = line.trimmingCharacters(in: .whitespaces)

            if !line.isEmpty && !seen.contains(line) {
                seen.insert(line)
                textLines.append(line)
            }
        }

        return textLines.joined(separator: " ")
    }
}
