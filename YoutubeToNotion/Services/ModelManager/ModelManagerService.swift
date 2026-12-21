import CoreML
import Darwin
import FluidAudio
import Foundation

// MARK: - RAM-based Single Model Profile

/// Single automatic ASR + diarization stack chosen from device RAM.
enum TranscriptionModelProfile: Sendable, Equatable {
    case nano // < 16GB RAM (e.g. 8GB Mac)
    case full // >= 16GB RAM

    static func resolved(forRAMGB ramGB: Int) -> TranscriptionModelProfile {
        ramGB < 16 ? .nano : .full
    }

    var cohereModel: CohereAsrConfig.Model {
        switch self {
        case .nano: return .transcribe2Nano
        case .full: return .transcribe2
        }
    }

    var cohereRepo: Repo {
        cohereModel.repo
    }

    var diarizerConfig: Nemotron3Config {
        switch self {
        case .nano: return Nemotron3Config.preset(named: "c128-split-w8a8")!
        case .full: return .fast128
        }
    }

    var displayName: String {
        switch self {
        case .nano: return "Cohere Transcribe 2 Nano"
        case .full: return "Cohere Transcribe 2"
        }
    }

    var tierLabel: String {
        switch self {
        case .nano: return "경량·고속 (8GB RAM 최적화)"
        case .full: return "고품질 (16GB+ RAM)"
        }
    }

    var asrSizeDisplay: String {
        switch self {
        case .nano: return "약 0.5GB"
        case .full: return "약 4.3GB"
        }
    }

    var diarizerSizeDisplay: String {
        switch self {
        case .nano: return "약 95MB"
        case .full: return "약 190MB"
        }
    }

    var totalSizeDisplay: String {
        switch self {
        case .nano: return "약 0.6GB"
        case .full: return "약 4.5GB"
        }
    }

    var requiredCohereBundles: [String] {
        let decoderBundle: String
        switch self {
        case .nano:
            decoderBundle = ModelNames.CohereTranscribe.decoderCacheExternalV5Int8CompiledFile
        case .full:
            decoderBundle = ModelNames.CohereTranscribe.decoderCacheExternalV5CompiledFile
        }
        return [
            ModelNames.CohereTranscribe.encoderV3CompiledFile,
            decoderBundle,
            ModelNames.CohereTranscribe.crossKVCompiledFile,
            ModelNames.CohereTranscribe.alignmentHeadCompiledFile,
        ]
    }

    var requiredCohereFiles: [String] {
        [
            ModelNames.CohereTranscribe.vocab,
            ModelNames.CohereTranscribe.alignmentTokenizer,
        ]
    }
}

// MARK: - Service

@MainActor
final class ModelManagerService: ObservableObject {
    static let shared = ModelManagerService()

    @Published var isDownloading = false
    @Published var isLoadingModel = false
    @Published var downloadProgress: Double = 0
    @Published var statusMessage: String = ""
    @Published var isModelReady = false

    nonisolated let activeProfile: TranscriptionModelProfile
    nonisolated let modelsDirectory: URL

    private var cohereModels: CoherePipeline.LoadedModels?

    private init() {
        activeProfile = TranscriptionModelProfile.resolved(forRAMGB: Self.deviceRAMGB())
        modelsDirectory = ConfigService.baseDirectory.appendingPathComponent("models")
    }

    private var cohereModelDirectory: URL {
        modelsDirectory.appendingPathComponent(activeProfile.cohereRepo.folderName)
    }

    // MARK: - RAM Detection

    nonisolated static func deviceRAMGB() -> Int {
        var size: Int = 0
        var len = MemoryLayout<Int>.size
        sysctlbyname("hw.memsize", &size, &len, nil, 0)
        return size / (1_024 * 1_024 * 1_024)
    }

    // MARK: - Startup & Legacy Cleanup

    func checkOnStartup() async {
        cleanupLegacyWhisperModels()
        guard isModelDownloaded() else { return }
        isLoadingModel = true
        statusMessage = "전사 모델 메모리 로딩 중..."
        await loadModel()
        isLoadingModel = false
    }

    private func cleanupLegacyWhisperModels() {
        let legacyDir = modelsDirectory.appendingPathComponent("argmaxinc")
        if FileManager.default.fileExists(atPath: legacyDir.path) {
            try? FileManager.default.removeItem(at: legacyDir)
        }
    }

    func isModelDownloaded() -> Bool {
        let fm = FileManager.default
        let dir = cohereModelDirectory

        for bundle in activeProfile.requiredCohereBundles {
            let bundleURL = dir.appendingPathComponent(bundle)
            let manifestURL = bundleURL.appendingPathComponent("coremldata.bin")
            guard fm.fileExists(atPath: manifestURL.path),
                  !Self.containsPartialFiles(in: bundleURL) else {
                return false
            }
        }

        for file in activeProfile.requiredCohereFiles {
            let fileURL = dir.appendingPathComponent(file)
            guard fm.fileExists(atPath: fileURL.path) else {
                return false
            }
        }

        return true
    }

    private static func containsPartialFiles(in directory: URL) -> Bool {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: nil
        ) else {
            return false
        }
        for case let item as URL in enumerator where item.pathExtension == "partial" {
            return true
        }
        return false
    }

    // MARK: - Download & Load

    func downloadModel() async {
        guard !isDownloading else { return }

        cleanupLegacyWhisperModels()
        isDownloading = true
        downloadProgress = 0
        statusMessage = "\(activeProfile.displayName) 다운로드 준비 중..."

        let profile = activeProfile
        let modelsDir = modelsDirectory
        let cohereDir = cohereModelDirectory

        do {
            try FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)

            // Stage 1 (0.00 -> 0.90): Cohere Transcribe 2 ASR
            if !isModelDownloaded() {
                statusMessage = "\(profile.displayName) 다운로드 중... 0%"
                try await Self.downloadCohereModels(repo: profile.cohereRepo, to: modelsDir) { [weak self] progress in
                    // ModelHub.download(_:to:...) uses downloadPhaseWeight = 0.5, so
                    // fractionCompleted spans 0.0...0.5 during network download.
                    let normalized = min(max(progress.fractionCompleted * 2.0, 0), 1.0)
                    let overall = normalized * 0.90
                    let pct = Int((overall * 100).rounded())
                    Task { @MainActor [weak self] in
                        self?.downloadProgress = overall
                        self?.statusMessage = "\(profile.displayName) 다운로드 중... \(pct)%"
                    }
                }
            }

            downloadProgress = 0.90
            statusMessage = "화자 분리 모델(Nemotron 3) 다운로드 중..."

            // Stage 2 (0.90 -> 0.98): NVIDIA Nemotron 3 Diarization
            try await Self.cacheDiarizerModels(
                config: profile.diarizerConfig,
                cacheDirectory: modelsDir
            ) { [weak self] progress in
                let overall = 0.90 + min(max(progress.fractionCompleted, 0), 1.0) * 0.08
                let pct = Int((overall * 100).rounded())
                Task { @MainActor [weak self] in
                    self?.downloadProgress = overall
                    self?.statusMessage = "화자 분리 모델(Nemotron 3) 준비 중... \(pct)%"
                }
            }

            // Stage 3 (0.98 -> 1.00): Load Cohere model into memory on ANE
            downloadProgress = 0.98
            statusMessage = "전사 모델 메모리 로딩 중..."
            let loaded = try await Self.loadCohereModels(at: cohereDir, model: profile.cohereModel)
            cohereModels = loaded
            downloadProgress = 1.0
            isModelReady = true
            statusMessage = ""
        } catch {
            statusMessage = "실패: \(error.localizedDescription)"
        }

        isDownloading = false
    }

    func loadModel() async {
        guard cohereModels == nil else {
            isModelReady = true
            return
        }
        let cohereDir = cohereModelDirectory
        let model = activeProfile.cohereModel

        do {
            let loaded = try await Self.loadCohereModels(at: cohereDir, model: model)
            cohereModels = loaded
            isModelReady = true
            statusMessage = ""
        } catch {
            statusMessage = "모델 로드 실패: \(error.localizedDescription)"
            isModelReady = false
        }
    }

    func loadedCohereModels() async throws -> CoherePipeline.LoadedModels {
        if let cohereModels { return cohereModels }
        await loadModel()
        guard let cohereModels else {
            let message = statusMessage.isEmpty ? "모델 로드 실패" : statusMessage
            throw NSError(
                domain: "ModelManager",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
        return cohereModels
    }

    // MARK: - Nonisolated FluidAudio Helpers

    nonisolated private static func downloadCohereModels(
        repo: Repo,
        to directory: URL,
        progressHandler: @escaping ProgressHandler
    ) async throws {
        try await ModelHub.download(
            repo,
            to: directory,
            progressHandler: progressHandler
        )
    }

    nonisolated private static func cacheDiarizerModels(
        config: Nemotron3Config,
        cacheDirectory: URL,
        progressHandler: @escaping ProgressHandler
    ) async throws {
        _ = try await Nemotron3Models.loadFromHuggingFace(
            config: config,
            cacheDirectory: cacheDirectory,
            computeUnits: .all,
            progressHandler: progressHandler
        )
    }

    /// Loads Cohere models using FluidAudio's default compute units
    /// (`.cpuAndNeuralEngine` for both encoder and decoder) so INT8 Nano avoids
    /// ~10GB GPU materialization spikes.
    nonisolated private static func loadCohereModels(
        at cohereDir: URL,
        model: CohereAsrConfig.Model
    ) async throws -> CoherePipeline.LoadedModels {
        try await CoherePipeline.loadModels(
            encoderDir: cohereDir,
            decoderDir: cohereDir,
            vocabDir: cohereDir,
            model: model,
            wordTimestamps: true
        )
    }
}
