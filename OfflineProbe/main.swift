// Probe: verifies Cohere Transcribe 2 + Nemotron 3 Diarization load and run from local disk
// with zero network access.
import Darwin
import FluidAudio
import Foundation

@main
struct OfflineProbe {
    static func deviceRAMGB() -> Int {
        var size: Int = 0
        var len = MemoryLayout<Int>.size
        sysctlbyname("hw.memsize", &size, &len, nil, 0)
        return size / (1_024 * 1_024 * 1_024)
    }

    static func main() async throws {
        setbuf(stdout, nil)
        guard CommandLine.arguments.count >= 2 else {
            print("Usage: OfflineProbe <audio-path>")
            exit(1)
        }
        let audioPath = CommandLine.arguments[1]
        let isNano = deviceRAMGB() < 16

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let modelsDir = appSupport.appendingPathComponent("YoutubeToNotion/models")
        let cohereModel: CohereAsrConfig.Model = isNano ? .transcribe2Nano : .transcribe2
        let cohereDir = modelsDir.appendingPathComponent(cohereModel.repo.folderName)
        let diarizerConfig = isNano ? Nemotron3Config.preset(named: "c128-split-w8a8")! : .fast128

        ModelHub.offlineMode = true

        print("[1] Loading Cohere Transcribe 2 (\(cohereModel.rawValue)) from local disk…")
        let cohereModels = try await CoherePipeline.loadModels(
            encoderDir: cohereDir,
            decoderDir: cohereDir,
            vocabDir: cohereDir,
            model: cohereModel,
            wordTimestamps: true
        )
        print("    ✓ loaded")

        print("[2] Loading Nemotron 3 Diarization from local disk…")
        let diarizerModels = try await Nemotron3Models.loadFromHuggingFace(
            config: diarizerConfig,
            cacheDirectory: modelsDir,
            computeUnits: .all
        )
        let diarizer = Nemotron3Diarizer(config: diarizerConfig, models: diarizerModels)
        print("    ✓ loaded")

        print("[3] Converting audio to 16 kHz mono…")
        let samples = try AudioConverter().resampleAudioFile(path: audioPath)
        print("    ✓ \(samples.count) samples")

        print("[4] Transcribing…")
        let pipeline = CoherePipeline()
        let result = try await pipeline.transcribeLong(
            audio: samples,
            models: cohereModels,
            language: nil,
            transcriptMode: .clean,
            chunking: .automatic,
            skipSilentWindows: true
        )
        print("    ✓ transcribed: \(result.text.count) chars, \(result.wordTimings?.count ?? 0) word timings")

        print("[5] Diarizing…")
        let (probs, frames) = try diarizer.processComplete(samples)
        let segments = Nemotron3Diarizer.segments(probabilities: probs, frameCount: frames)
        let speakerCount = Set(segments.map(\.speakerIndex)).count
        print("    ✓ diarized: \(segments.count) segments, \(speakerCount) speaker(s)")

        print("\nALL STEPS COMPLETED FULLY OFFLINE")
    }
}
