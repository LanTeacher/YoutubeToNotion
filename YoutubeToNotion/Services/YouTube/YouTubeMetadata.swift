import Foundation

struct YouTubeMetadata: Decodable, Sendable {
    let title: String
    let duration: Double?
    let channel: String?
    let uploader: String?
    let upload_date: String?
    let subtitles: [String: [AnyDecodable]]?
    let is_live: Bool?
    let was_live: Bool?

    var durationSeconds: Int { Int(duration ?? 0) }
    var channelName: String { channel ?? uploader ?? "Unknown" }
    var subtitleLanguages: [String] { (subtitles?.keys).map { $0.sorted() } ?? [] }
    var isLiveOrWasLive: Bool { (is_live ?? false) || (was_live ?? false) }

    /// Converts yt-dlp's YYYYMMDD string to "YYYY-MM-DD" for Notion date property.
    var uploadDateISO: String? {
        guard let d = upload_date, d.count == 8 else { return nil }
        return "\(d.prefix(4))-\(d.dropFirst(4).prefix(2))-\(d.suffix(2))"
    }
}

/// Type-erased Decodable for JSON values we don't care about.
struct AnyDecodable: Decodable, Sendable {
    init(from decoder: Decoder) throws {
        _ = try? decoder.singleValueContainer()
    }
}

struct AudioDownloadResult: Sendable {
    let audioPath: URL
    let title: String
    let durationSeconds: Int
    let channel: String
    let uploadDate: String
    let youtubeUrl: String
    let isLive: Bool
}
