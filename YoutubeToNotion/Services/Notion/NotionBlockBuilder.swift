import Foundation

enum NotionBlockBuilder {
    /// Split transcript text into Notion paragraph blocks (max 2000 chars each).
    /// Mirrors Python's _split_to_blocks logic exactly.
    static func splitToBlocks(_ text: String, maxChars: Int = 2000) -> [NotionBlock] {
        var blocks: [NotionBlock] = []
        let paragraphs = text.components(separatedBy: "\n")
        var current = ""

        for para in paragraphs {
            if current.count + para.count + 1 > maxChars {
                if !current.isEmpty {
                    blocks.append(.paragraph(text: current))
                }
                var remaining = para
                while remaining.count > maxChars {
                    let endIndex = remaining.index(remaining.startIndex, offsetBy: maxChars)
                    blocks.append(.paragraph(text: String(remaining[..<endIndex])))
                    remaining = String(remaining[endIndex...])
                }
                current = remaining
            } else {
                current = current.isEmpty ? para : "\(current)\n\(para)"
            }
        }

        if !current.isEmpty {
            blocks.append(.paragraph(text: current))
        }

        return blocks
    }

    /// Build the full content block list: embed + divider + transcript paragraphs.
    static func contentBlocks(youtubeUrl: String, transcript: String) -> [NotionBlock] {
        var blocks: [NotionBlock] = [
            .embed(url: youtubeUrl),
            .divider(),
        ]
        if transcript.range(of: speakerLabelPattern, options: .regularExpression) != nil {
            blocks.append(contentsOf: speakerBlocks(transcript))
        } else {
            blocks.append(contentsOf: splitToBlocks(transcript))
        }
        return blocks
    }

    // MARK: - Speaker-labeled transcript

    /// Matches the "화자 N: " prefix TranscriptionService emits when diarization is on.
    private static let speakerLabelPattern = #"(?m)^화자 \d+: "#

    /// One paragraph block per speaker turn, with the "화자 N:" label in bold.
    /// Turns longer than Notion's 2000-char rich-text limit are split into
    /// continuation paragraphs (label only on the first).
    static func speakerBlocks(_ text: String, maxChars: Int = 2000) -> [NotionBlock] {
        var blocks: [NotionBlock] = []
        for line in text.components(separatedBy: "\n") where !line.isEmpty {
            var label: String? = nil
            var body = line
            if let range = line.range(of: speakerLabelPattern, options: .regularExpression) {
                label = String(line[range]).trimmingCharacters(in: .whitespaces)
                body = String(line[range.upperBound...])
            }

            var remaining = body
            var isFirstChunk = true
            repeat {
                let chunkEnd = remaining.index(remaining.startIndex,
                                               offsetBy: min(maxChars, remaining.count))
                let chunk = String(remaining[..<chunkEnd])
                remaining = String(remaining[chunkEnd...])

                if isFirstChunk, let label {
                    blocks.append(.paragraph(richText: [
                        NotionRichTextItem(content: label + " ", bold: true),
                        NotionRichTextItem(content: chunk),
                    ]))
                } else {
                    blocks.append(.paragraph(text: chunk))
                }
                isFirstChunk = false
            } while !remaining.isEmpty
        }
        return blocks
    }

    /// Extract YouTube video ID from various URL formats.
    static func extractVideoId(from url: String) -> String? {
        let patterns = [
            #"youtu\.be/([a-zA-Z0-9_-]{11})"#,
            #"youtube\.com/watch\?.*v=([a-zA-Z0-9_-]{11})"#,
            #"youtube\.com/embed/([a-zA-Z0-9_-]{11})"#,
            #"youtube\.com/shorts/([a-zA-Z0-9_-]{11})"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)),
                  let range = Range(match.range(at: 1), in: url) else { continue }
            return String(url[range])
        }
        return nil
    }

    static func formatTime(_ seconds: Int) -> String {
        if seconds >= 3600 {
            let h = seconds / 3600
            let m = (seconds % 3600) / 60
            let s = seconds % 60
            return "\(h)시간 \(m)분 \(s)초"
        } else if seconds >= 60 {
            let m = seconds / 60
            let s = seconds % 60
            return "\(m)분 \(s)초"
        } else {
            return "\(seconds)초"
        }
    }
}
