import Foundation

enum YouTubeError: LocalizedError {
    case privateVideo
    case videoUnavailable
    case ageRestricted
    case notYetAvailable
    case invalidURL
    case rateLimited
    case networkError
    case diskFull
    case audioFileMissing
    case subtitleMissing
    case processError(String)

    var errorDescription: String? {
        switch self {
        case .privateVideo:     return "비공개 영상입니다. 공개 영상만 전사할 수 있습니다."
        case .videoUnavailable: return "영상을 찾을 수 없습니다. 삭제되었거나 지역 제한이 있는 영상일 수 있습니다."
        case .ageRestricted:    return "연령 제한 영상입니다. 로그인이 필요한 영상은 전사할 수 없습니다."
        case .notYetAvailable:  return "아직 공개되지 않은 영상입니다. 공개 후 다시 시도해주세요."
        case .invalidURL:       return "올바른 YouTube URL이 아닙니다. URL을 확인해주세요."
        case .rateLimited:      return "YouTube 요청이 너무 많습니다. 잠시 후 다시 시도해주세요."
        case .networkError:     return "네트워크 연결에 실패했습니다. 인터넷 연결을 확인해주세요."
        case .diskFull:         return "디스크 공간이 부족합니다. 저장 공간을 확보해주세요."
        case .audioFileMissing: return "오디오 파일을 찾을 수 없습니다."
        case .subtitleMissing:  return "자막 파일을 다운로드할 수 없습니다."
        case .processError(let msg): return "다운로드 실패: \(msg)"
        }
    }

    static func from(output: String) -> YouTubeError {
        let lower = output.lowercased()
        if lower.contains("private video") { return .privateVideo }
        if lower.contains("video unavailable") || lower.contains("this video is not available") { return .videoUnavailable }
        if lower.contains("sign in to confirm") || lower.contains("age") { return .ageRestricted }
        if lower.contains("premiere") || lower.contains("live event") { return .notYetAvailable }
        if lower.contains("not a valid url") { return .invalidURL }
        if lower.contains("429") { return .rateLimited }
        if lower.contains("403") { return .rateLimited }
        if lower.contains("urlopen error") || lower.contains("connection") || lower.contains("timed out") { return .networkError }
        if lower.contains("no space left") { return .diskFull }
        return .processError(output)
    }
}

actor YouTubeService {
    private let ytdlpURL: URL

    private static let maxRetries = 3
    private static let retryDelay: UInt64 = 5_000_000_000 // 5 seconds in nanoseconds

    init() {
        ytdlpURL = Self.resolveYtdlpURL()
    }

    // MARK: - Fetch Metadata

    func fetchMetadata(url: String) async throws -> YouTubeMetadata {
        let args = ["--dump-json", "--no-warnings", "--quiet", url]
        let output = try await runProcess(args: args)
        guard let data = output.data(using: .utf8) else {
            throw YouTubeError.processError("JSON 파싱 실패")
        }
        return try JSONDecoder().decode(YouTubeMetadata.self, from: data)
    }

    // MARK: - Download Audio

    func downloadAudio(
        url: String,
        progressHandler: @Sendable @escaping (String) -> Void
    ) async throws -> AudioDownloadResult {
        let tempDir = ConfigService.tempDirectory
            .appendingPathComponent("mac_transcription_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let outputTemplate = tempDir.appendingPathComponent("%(id)s.%(ext)s").path

        let args = [
            "--format", "bestaudio[ext=m4a]/bestaudio[ext=webm]/bestaudio/best",
            "--output", outputTemplate,
            "--quiet", "--no-warnings",
            "--newline",
            "--retries", "5",
            "--fragment-retries", "5",
            url
        ]

        // Retry loop
        var lastError: Error = YouTubeError.processError("알 수 없는 오류")
        for attempt in 1...Self.maxRetries {
            do {
                try await runProcessStreaming(args: args) { line in
                    if line.contains("[download]") && line.contains("%") {
                        progressHandler("다운로드 중... \(Self.parsePercent(line))")
                    }
                }

                // Find metadata
                let metaArgs = ["--dump-json", "--no-warnings", "--quiet", url]
                let metaOutput = (try? await runProcess(args: metaArgs)) ?? "{}"
                let meta = (try? JSONDecoder().decode(YouTubeMetadata.self, from: metaOutput.data(using: .utf8)!))

                // Find audio file
                let files = (try? FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)) ?? []
                guard let audioFile = files.first(where: { ["mp3","m4a","opus","webm","wav"].contains($0.pathExtension) }) else {
                    throw YouTubeError.audioFileMissing
                }

                return AudioDownloadResult(
                    audioPath: audioFile,
                    title: meta?.title ?? "Unknown",
                    durationSeconds: meta?.durationSeconds ?? 0,
                    channel: meta?.channelName ?? "Unknown",
                    uploadDate: meta?.upload_date ?? "",
                    youtubeUrl: url,
                    isLive: meta?.isLiveOrWasLive ?? false
                )
            } catch {
                let errMsg = error.localizedDescription
                let ytErr = YouTubeError.from(output: errMsg)
                // Non-retryable
                if case .privateVideo = ytErr { throw ytErr }
                if case .videoUnavailable = ytErr { throw ytErr }
                if case .ageRestricted = ytErr { throw ytErr }
                if case .notYetAvailable = ytErr { throw ytErr }
                if case .invalidURL = ytErr { throw ytErr }

                lastError = ytErr
                if attempt < Self.maxRetries {
                    progressHandler("다운로드 실패, 5초 후 재시도... (\(attempt)/\(Self.maxRetries))")
                    try await Task.sleep(nanoseconds: Self.retryDelay)
                }
            }
        }
        throw lastError
    }

    // MARK: - Download Subtitles

    func downloadSubtitles(url: String, lang: String) async throws -> String {
        let tempDir = ConfigService.tempDirectory
            .appendingPathComponent("mac_transcription_sub_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outputTemplate = tempDir.appendingPathComponent("%(id)s.%(ext)s").path
        let args = [
            "--write-subs", "--sub-langs", lang,
            "--sub-format", "vtt/srt/best",
            "--skip-download",
            "--output", outputTemplate,
            "--quiet", "--no-warnings",
            url
        ]
        try await runProcess(args: args)

        let files = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
        guard let subFile = files.first(where: { ["vtt","srt","ass"].contains($0.pathExtension) }),
              let raw = try? String(contentsOf: subFile, encoding: .utf8) else {
            throw YouTubeError.subtitleMissing
        }
        let text = SubtitleParser.parse(raw)
        guard !text.isEmpty else { throw YouTubeError.subtitleMissing }
        return text
    }

    // MARK: - Process Helpers

    @discardableResult
    private func runProcess(args: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = ytdlpURL
            process.arguments = args
            let pipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = pipe
            process.standardError = errPipe

            // Accumulate stdout data as it arrives to prevent pipe buffer deadlock.
            // yt-dlp --dump-json can output 500KB+ which exceeds the 64KB pipe buffer,
            // causing the child process to block on write() and never terminate.
            let output = OutputBuffer()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty {
                    output.append(chunk)
                }
            }

            process.terminationHandler = { p in
                pipe.fileHandleForReading.readabilityHandler = nil
                // Drain any remaining bytes after process exits
                output.append(pipe.fileHandleForReading.readDataToEndOfFile())
                let out = output.text()
                let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                if p.terminationStatus == 0 {
                    continuation.resume(returning: out)
                } else {
                    continuation.resume(throwing: YouTubeError.from(output: err.isEmpty ? out : err))
                }
            }
            do { try process.run() } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private func runProcessStreaming(args: [String], onLine: @Sendable @escaping (String) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = ytdlpURL
            process.arguments = args
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if let line = String(data: data, encoding: .utf8) {
                    for l in line.components(separatedBy: "\n") where !l.isEmpty {
                        onLine(l)
                    }
                }
            }

            process.terminationHandler = { p in
                outPipe.fileHandleForReading.readabilityHandler = nil
                if p.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    continuation.resume(throwing: YouTubeError.from(output: err))
                }
            }
            do { try process.run() } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private static func parsePercent(_ line: String) -> String {
        // "[download]  45.3% of ..." → "45.3%"
        if let range = line.range(of: #"\d+\.\d+%"#, options: .regularExpression) {
            return String(line[range])
        }
        return ""
    }

    // MARK: - Binary Resolution

    private static func resolveYtdlpURL() -> URL {
        // 1. Main bundle resources (Contents/Resources/Binaries/yt-dlp)
        if let url = Bundle.main.url(forResource: "yt-dlp", withExtension: nil, subdirectory: "Binaries") {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }
        // 2. SPM resource bundle (Contents/Resources/YoutubeToNotion_YoutubeToNotion.bundle/Binaries/yt-dlp)
        if let url = Bundle.module.url(forResource: "yt-dlp", withExtension: nil, subdirectory: "Binaries") {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }
        // 3. System fallback
        for path in ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"] {
            if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return URL(fileURLWithPath: "/usr/local/bin/yt-dlp")
    }

}

/// Accumulates pipe output across the @Sendable readability/termination handlers.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.withLock { data.append(chunk) }
    }

    func text() -> String {
        lock.withLock { String(data: data, encoding: .utf8) ?? "" }
    }
}
