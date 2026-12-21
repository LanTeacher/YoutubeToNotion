import Darwin
import FluidAudio
import Foundation

struct ModeConfig {
    let name: String
    let transcriptMode: CohereAsrConfig.TranscriptMode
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
        "--retries", "5", url,
    ])
    let files = try FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)
    guard let audio = files.first(where: { ["mp3", "m4a", "opus", "webm", "wav"].contains($0.pathExtension) }) else {
        throw NSError(domain: "yt-dlp", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio file found"])
    }
    return audio
}

@main
struct Bench {
    static func deviceRAMGB() -> Int {
        var size: Int = 0
        var len = MemoryLayout<Int>.size
        sysctlbyname("hw.memsize", &size, &len, nil, 0)
        return size / (1_024 * 1_024 * 1_024)
    }

    static func makeModes() -> [ModeConfig] {
        [
            ModeConfig(name: "standard", transcriptMode: .clean),
            ModeConfig(name: "quality", transcriptMode: .verbatim),
        ]
    }

    static func main() async throws {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        guard CommandLine.arguments.count >= 2 else {
            print("Usage: BenchTool <youtube-url>")
            exit(1)
        }
        let youtubeURL = CommandLine.arguments[1]
        print("URL: \(youtubeURL)")

        let ytdlp = "/Users/larry/Documents/github/YoutubeToNotion/YoutubeToNotion/Resources/Binaries/yt-dlp"
        let isNano = deviceRAMGB() < 16
        let cohereModel: CohereAsrConfig.Model = isNano ? .transcribe2Nano : .transcribe2
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let modelsDir = appSupport.appendingPathComponent("YoutubeToNotion/models")
        let cohereDir = modelsDir.appendingPathComponent(cohereModel.repo.folderName)

        print("[1/3] Downloading audio…")
        let audioURL = try downloadAudio(url: youtubeURL, ytdlp: ytdlp)
        print("  → \(audioURL.lastPathComponent)")

        print("[2/3] Converting audio & loading Cohere Transcribe 2 (\(cohereModel.rawValue))…")
        let samples = try AudioConverter().resampleAudioFile(audioURL)
        let models = try await CoherePipeline.loadModels(
            encoderDir: cohereDir,
            decoderDir: cohereDir,
            vocabDir: cohereDir,
            model: cohereModel,
            wordTimestamps: true
        )

        let pipeline = CoherePipeline()

        struct Row {
            let mode: String
            let seconds: Double
            let chars: Int
            let words: Int
            let start: String
            let end: String
            let text: String
        }
        var rows: [Row] = []

        print("[3/3] Running benchmark modes…")
        for mode in makeModes() {
            print("\n── Running mode: \(mode.name) (\(mode.transcriptMode.rawValue)) ──")
            let t0 = Date()
            let result = try await pipeline.transcribeLong(
                audio: samples,
                models: models,
                language: nil,
                transcriptMode: mode.transcriptMode,
                chunking: .automatic,
                skipSilentWindows: true
            )
            let elapsed = Date().timeIntervalSince(t0)
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let wordCount = result.wordTimings?.count ?? 0
            rows.append(Row(
                mode: mode.name,
                seconds: elapsed,
                chars: text.count,
                words: wordCount,
                start: String(text.prefix(200)),
                end: String(text.suffix(200)),
                text: text
            ))
            print("  time=\(String(format: "%.2f", elapsed))s  words=\(wordCount)  chars=\(text.count)")
        }

        print("\n========================= SUMMARY =========================")
        for r in rows {
            let name = r.mode.padding(toLength: 9, withPad: " ", startingAt: 0)
            let t = String(format: "%6.2f", r.seconds)
            print("\(name) | time \(t)s | words \(r.words) | chars \(r.chars)")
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
