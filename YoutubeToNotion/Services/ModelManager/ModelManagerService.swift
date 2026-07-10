import Foundation
import WhisperKit
import Darwin

// MARK: - Model Metadata

struct WhisperModelInfo: Identifiable, Equatable {
    let name: String
    var id: String { name }

    var approximateSizeMB: Int {
        // Extract explicit size from name (e.g. openai_whisper-large-v3_947MB → 947)
        if let range = name.range(of: #"_(\d+)MB"#, options: .regularExpression) {
            let sizeStr = String(name[range]).dropFirst(1).dropLast(2)
            if let size = Int(sizeStr) { return size }
        }
        if name.contains("large") { return name.contains("turbo") ? 1600 : 3100 }
        if name.contains("medium") { return 1500 }
        if name.contains("small")  { return 580 }
        if name.contains("base")   { return 290 }
        return 150 // tiny
    }

    var minRAMGB: Int {
        let mb = approximateSizeMB
        if mb >= 3000 { return 16 }
        if mb >= 1500 { return 12 }
        if mb >= 900  { return 8 }
        if mb >= 600  { return 6 }
        if mb >= 500  { return 6 }
        if mb >= 250  { return 4 }
        return 4
    }

    var displayName: String {
        name
            .replacingOccurrences(of: "openai_whisper-", with: "")
            .replacingOccurrences(of: "distil-whisper_distil-", with: "Distil-")
            .replacingOccurrences(of: "-v20240930_turbo", with: " Turbo 2024")
            .replacingOccurrences(of: "-v20240930", with: " Oct24")
            .replacingOccurrences(of: "_turbo", with: " Turbo")
            .replacingOccurrences(of: "-turbo", with: " Turbo")
            .replacingOccurrences(of: #"_\d+MB"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    var sizeDisplay: String {
        approximateSizeMB >= 1024
            ? String(format: "%.1fGB", Double(approximateSizeMB) / 1024)
            : "\(approximateSizeMB)MB"
    }
}

// MARK: - Service

@MainActor
final class ModelManagerService: ObservableObject {
    static let shared = ModelManagerService()

    @Published var isDownloading = false
    @Published var isLoadingModel = false      // startup load in progress
    @Published var downloadProgress: Double = 0
    @Published var statusMessage: String = ""
    @Published var isModelReady = false
    @Published var updateAvailable: String? = nil

    @Published var modelList: [WhisperModelInfo] = []
    @Published var selectedModelName: String = ""
    @Published var recommendedModelName: String = ""
    @Published var isFetchingModels = false

    private var whisperPipeline: WhisperKit?
    private let downloadBase: URL

    private init() {
        downloadBase = ConfigService.baseDirectory
    }

    /// Absolute path to the on-disk model folder for a given model name.
    private func modelPath(for name: String) -> URL {
        downloadBase
            .appendingPathComponent("models/argmaxinc/whisperkit-coreml")
            .appendingPathComponent(name)
    }

    // MARK: - RAM Detection

    static func deviceRAMGB() -> Int {
        var size: Int = 0
        var len = MemoryLayout<Int>.size
        sysctlbyname("hw.memsize", &size, &len, nil, 0)
        return size / (1_024 * 1_024 * 1_024)
    }

    // MARK: - Startup

    func checkOnStartup() async {
        guard isModelDownloaded() else { return }
        isLoadingModel = true
        await loadModel()
        isLoadingModel = false
        if isModelReady { await checkForUpdate() }
    }

    func isModelDownloaded() -> Bool {
        let savedName = ConfigService.shared.whisperModelName
        guard !savedName.isEmpty else { return false }
        var isDir: ObjCBool = false
        let path = modelPath(for: savedName)
        return FileManager.default.fileExists(atPath: path.path, isDirectory: &isDir) && isDir.boolValue
    }

    // MARK: - WhisperKit factory (nonisolated = runs on cooperative thread pool, not main thread)

    nonisolated private func initWhisperKit(at modelPath: String) async throws -> WhisperKit {
        try await WhisperKit(
            modelFolder: modelPath,
            verbose: false,
            prewarm: false,
            load: true,
            download: false
        )
    }

    // MARK: - Model List

    func fetchModelList() async {
        isFetchingModels = true
        defer { isFetchingModels = false }

        let supported = WhisperKit.recommendedModels()
        let disabledSet = Set(supported.disabled)

        do {
            let names = try await WhisperKit.fetchAvailableModels()
            modelList = names
                .filter { !disabledSet.contains($0) }
                .filter { !$0.hasSuffix(".en") }
                .map { WhisperModelInfo(name: $0) }
                .sorted { $0.approximateSizeMB < $1.approximateSizeMB }
        } catch {
            let fallback = [
                "openai_whisper-tiny",
                "openai_whisper-base",
                "openai_whisper-small",
                "openai_whisper-medium",
                "openai_whisper-large-v3_947MB",
                "openai_whisper-large-v3_turbo",
                "openai_whisper-large-v3-v20240930_turbo_632MB",
            ]
            modelList = fallback
                .filter { !disabledSet.contains($0) }
                .map { WhisperModelInfo(name: $0) }
        }

        let ram = Self.deviceRAMGB()
        let rec = bestModel(from: modelList.map { $0.name }, ramGB: ram)
        recommendedModelName = rec
        selectedModelName = rec
    }

    private func bestModel(from names: [String], ramGB: Int) -> String {
        // Prefer compact variants (_632MB, _947MB) — faster download, same quality
        let ranked: [(minRAM: Int, name: String)] = [
            (16, "openai_whisper-large-v3-v20240930_turbo_632MB"), // ~632MB compact turbo 2024
            (16, "openai_whisper-large-v3-v20240930_turbo"),       // full precision fallback
            (8,  "openai_whisper-large-v3_947MB"),                 // ~947MB compact large-v3
            (8,  "openai_whisper-large-v3_turbo"),                 // turbo
            (6,  "openai_whisper-small"),
            (4,  "openai_whisper-base"),
            (0,  "openai_whisper-tiny"),
        ]
        for entry in ranked {
            if ramGB >= entry.minRAM, names.contains(entry.name) { return entry.name }
        }
        return names.first ?? "openai_whisper-base"
    }

    // MARK: - Download

    func downloadModel() async {
        guard !isDownloading, !selectedModelName.isEmpty else { return }

        let modelName = selectedModelName

        // If the model folder is already fully on disk, skip download
        let localPath = modelPath(for: modelName)
        if isModelFolderComplete(at: localPath) {
            saveModelName(modelName)
            statusMessage = "모델 로딩 중..."
            isLoadingModel = true
            await loadModel()
            isLoadingModel = false
            return
        }

        isDownloading = true
        downloadProgress = 0
        statusMessage = "\(modelName) 다운로드 중..."

        do {
            let modelFolderURL = try await WhisperKit.download(
                variant: modelName,
                downloadBase: downloadBase
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.downloadProgress = progress.fractionCompleted
                    let pct = Int(progress.fractionCompleted * 100)
                    self?.statusMessage = "\(modelName) 다운로드 중... \(pct)%"
                }
            }

            // Persist model name BEFORE loading — survives crash/kill during load
            saveModelName(modelName)

            statusMessage = "모델 로딩 중..."
            // Run off main thread — prevents blocking UI / Cmd+Q
            let pipe = try await initWhisperKit(at: modelFolderURL.path)
            whisperPipeline = pipe
            isModelReady = true
            statusMessage = ""
        } catch {
            statusMessage = "실패: \(error.localizedDescription)"
        }
        isDownloading = false
    }

    private func saveModelName(_ name: String) {
        ConfigService.shared.whisperModelName = name
    }

    private func isModelFolderComplete(at url: URL) -> Bool {
        let required = ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc"]
        return required.allSatisfy { file in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(
                atPath: url.appendingPathComponent(file).path,
                isDirectory: &isDir
            ) && isDir.boolValue
        }
    }

    // MARK: - Load (already downloaded)

    func loadModel() async {
        let savedName = ConfigService.shared.whisperModelName
        guard whisperPipeline == nil, !savedName.isEmpty else { return }
        let savedPath = modelPath(for: savedName).path
        do {
            // Run off main thread — prevents blocking UI / Cmd+Q
            let pipe = try await initWhisperKit(at: savedPath)
            whisperPipeline = pipe
            isModelReady = true
        } catch {
            statusMessage = "모델 로드 실패: \(error.localizedDescription)"
            isModelReady = false
        }
    }

    // MARK: - Update Check

    func checkForUpdate() async {
        let savedName = ConfigService.shared.whisperModelName
        guard !savedName.isEmpty else { return }
        let localConfigPath = modelPath(for: savedName).appendingPathComponent("config.json")
        guard let localData = try? Data(contentsOf: localConfigPath),
              let localJson = try? JSONSerialization.jsonObject(with: localData) as? [String: Any],
              let localHash = localJson["model_commit_hash"] as? String else { return }

        if let remoteHash = await fetchRemoteCommitHash(), remoteHash != localHash {
            updateAvailable = remoteHash
        }
    }

    private func fetchRemoteCommitHash() async -> String? {
        let modelName = ConfigService.shared.whisperModelName
        guard let url = URL(string: "https://huggingface.co/api/models/argmaxinc/whisperkit-coreml/tree/main/\(modelName)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let oid = json.first?["oid"] as? String else { return nil }
        return oid
    }

    func updateModel() async {
        updateAvailable = nil
        ConfigService.shared.whisperModelName = ""
        whisperPipeline = nil
        isModelReady = false
        await downloadModel()
    }

    // MARK: - Model Change (from Settings)

    var currentModelName: String {
        ConfigService.shared.whisperModelName
    }

    func changeModel(to newModelName: String) {
        let modelsDir = downloadBase.appendingPathComponent("models")
        try? FileManager.default.removeItem(at: modelsDir)
        ConfigService.shared.whisperModelName = ""
        whisperPipeline = nil
        selectedModelName = newModelName
        isModelReady = false
        Task { await self.downloadModel() }
    }

    // MARK: - Pipeline Access

    func pipeline() async throws -> WhisperKit {
        if let pipe = whisperPipeline { return pipe }
        await loadModel()
        guard let pipe = whisperPipeline else {
            throw NSError(domain: "ModelManager", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "모델 로드 실패"])
        }
        return pipe
    }
}
