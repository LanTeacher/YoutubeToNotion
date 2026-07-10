import Foundation
import WhisperKit

struct ModeConfig {
    let name: String
    let compressionRatioThreshold: Float
    let noSpeechThreshold: Float
    let makeOptions: (String?) -> DecodingOptions
}

func jaccard(_ a: String, _ b: String) -> Double {
    let wa = Set(a.lowercased().split(separator: " ").map(String.init))
    let wb = Set(b.lowercased().split(separator: " ").map(String.init))
    guard !wa.isEmpty && !wb.isEmpty else { return 0 }
    return Double(wa.intersection(wb).count) / Double(wa.union(wb).count)
}

func buildText(from segments: [TranscriptionSegment], crThresh: Float, nsThresh: Float) -> String {
    var filtered: [String] = []
    for s in segments {
        if s.compressionRatio > crThresh { continue }
        if s.noSpeechProb > nsThresh { continue }
        let t = s.text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { continue }
        if let last = filtered.last, jaccard(last, t) > 0.9 { continue }
        filtered.append(t)
    }
    return filtered.joined(separator: " ")
}

func runProcess(_ path: String, _ args: [String]) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let out = Pipe()
    let err = Pipe()
    p.standardOutput = out
    p.standardError = err
    try p.run()
    p.waitUntilExit()
    let outData = out.fileHandleForReading.readDataToEndOfFile()
    if p.terminationStatus != 0 {
        let errStr = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        throw NSError(domain: "proc", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: errStr])
    }
    return String(data: outData, encoding: .utf8) ?? ""
}

func downloadAudio(url: String, ytdlp: String) throws -> URL {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let outTpl = tmp.appendingPathComponent("%(id)s.%(ext)s").path
    _ = try runProcess(ytdlp, [
        "--format", "bestaudio[ext=m4a]/bestaudio[ext=webm]/bestaudio/best",
        "--output", outTpl, "--quiet", "--no-warnings",
        "--retries", "5", url
    ])
    let files = try FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)
    guard let audio = files.first(where: { ["mp3","m4a","opus","webm","wav"].contains($0.pathExtension) }) else {
        throw NSError(domain: "yt-dlp", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio file found"])
    }
    return audio
}

@main
struct Bench {
    static func makeModes() -> [ModeConfig] {
        [
            ModeConfig(name: "speed", compressionRatioThreshold: 2.8, noSpeechThreshold: 0.6, makeOptions: { lang in
                DecodingOptions(
                    verbose: false, task: .transcribe, language: lang,
                    temperature: 0.0, temperatureIncrementOnFallback: 0.2, temperatureFallbackCount: 0,
                    usePrefillPrompt: true, skipSpecialTokens: true,
                    wordTimestamps: false, suppressBlank: true,
                    compressionRatioThreshold: 2.8, logProbThreshold: -1.5, noSpeechThreshold: 0.6,
                    concurrentWorkerCount: 4, chunkingStrategy: .vad
                )
            }),
            ModeConfig(name: "standard", compressionRatioThreshold: 2.4, noSpeechThreshold: 0.6, makeOptions: { lang in
                DecodingOptions(
                    verbose: false, task: .transcribe, language: lang,
                    temperature: 0.0, temperatureIncrementOnFallback: 0.2, temperatureFallbackCount: 3,
                    usePrefillPrompt: true, skipSpecialTokens: true,
                    wordTimestamps: false, suppressBlank: true,
                    compressionRatioThreshold: 2.4, logProbThreshold: -1.0, noSpeechThreshold: 0.6,
                    concurrentWorkerCount: 4, chunkingStrategy: .vad
                )
            }),
            ModeConfig(name: "quality", compressionRatioThreshold: 2.4, noSpeechThreshold: 0.6, makeOptions: { lang in
                DecodingOptions(
                    verbose: false, task: .transcribe, language: lang,
                    temperature: 0.0, temperatureIncrementOnFallback: 0.2, temperatureFallbackCount: 5,
                    usePrefillPrompt: true, skipSpecialTokens: true,
                    wordTimestamps: false, suppressBlank: true,
                    compressionRatioThreshold: 2.4, logProbThreshold: -1.0, noSpeechThreshold: 0.6,
                    concurrentWorkerCount: 1, chunkingStrategy: nil
                )
            }),
        ]
    }

    static func main() async throws {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        print("START args=\(CommandLine.arguments.count)"); fflush(stdout)
        guard CommandLine.arguments.count >= 2 else {
            print("Usage: BenchTool <youtube-url>")
            exit(1)
        }
        let youtubeURL = CommandLine.arguments[1]
        print("URL: \(youtubeURL)"); fflush(stdout)

        let ytdlp = "/Users/larry/Documents/github/YoutubeToNotion/YoutubeToNotion/Resources/Binaries/yt-dlp"
        let modelPath = "/Users/larry/Library/Application Support/YoutubeToNotion/models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3-v20240930"

        print("[1/3] Downloading audio…"); fflush(stdout)
        let audioURL = try downloadAudio(url: youtubeURL, ytdlp: ytdlp)
        print("  → \(audioURL.lastPathComponent)"); fflush(stdout)

        print("[2/3] Loading WhisperKit model…"); fflush(stdout)
        let pipe = try await WhisperKit(modelFolder: modelPath, verbose: false, prewarm: false, load: true, download: false)

        print("[3/3] Detecting language…"); fflush(stdout)
        let lang = try? await pipe.detectLanguage(audioPath: audioURL.path).language
        print("  → language: \(lang ?? "unknown")"); fflush(stdout)

        struct Row { let mode: String; let seconds: Double; let chars: Int; let segments: Int; let chunks: Int; let start: String; let end: String; let text: String }
        var rows: [Row] = []

        for mode in makeModes() {
            print("\n── Running mode: \(mode.name) ──"); fflush(stdout)
            let opts = mode.makeOptions(lang)
            let t0 = Date()
            let results = try await pipe.transcribe(audioPath: audioURL.path, decodeOptions: opts)
            let elapsed = Date().timeIntervalSince(t0)

            let allSegments = results.flatMap { $0.segments }
            let text = buildText(from: allSegments, crThresh: mode.compressionRatioThreshold, nsThresh: mode.noSpeechThreshold)
            rows.append(Row(mode: mode.name, seconds: elapsed, chars: text.count, segments: allSegments.count, chunks: results.count, start: String(text.prefix(200)), end: String(text.suffix(200)), text: text))
            print("  time=\(String(format: "%.2f", elapsed))s  chunks=\(results.count)  segments=\(allSegments.count)  chars=\(text.count)"); fflush(stdout)
        }

        print("\n========================= SUMMARY =========================")
        for r in rows {
            let name = r.mode.padding(toLength: 9, withPad: " ", startingAt: 0)
            let t = String(format: "%6.2f", r.seconds)
            print("\(name) | time \(t)s | chunks \(r.chunks) | segs \(r.segments) | chars \(r.chars)")
        }
        print("\n--- Start of each transcript (first 200 chars) ---")
        for r in rows { print("[\(r.mode)] \(r.start)") }
        print("\n--- End of each transcript (last 200 chars) ---")
        for r in rows { print("[\(r.mode)] \(r.end)") }

        let outDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench_output_\(Int(Date().timeIntervalSince1970))")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        for r in rows {
            try r.text.write(to: outDir.appendingPathComponent("\(r.mode).txt"), atomically: true, encoding: .utf8)
        }
        print("\nFull transcripts saved to: \(outDir.path)")
    }
}
