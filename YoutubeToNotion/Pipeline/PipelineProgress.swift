import Foundation

enum PipelineStage {
    case fetchingMetadata       // 0–5%
    case checkingDuplicate      // 5–8%
    case downloading            // 8–35%
    case transcribing           // 35–90%
    case uploading              // 90–100%
}

struct PipelineProgress {
    let stage: PipelineStage
    let percent: Double        // 0.0 – 1.0
    let message: String
}

struct PipelineResult: Identifiable {
    let id = UUID()
    let url: String
    let title: String
    let text: String
    let language: String
    let notionPageUrl: String
    let durationSeconds: Int
    let elapsedSeconds: Int
    let usedSubtitle: Bool
}

struct PipelineError: Identifiable {
    let id = UUID()
    let url: String
    let message: String
}

// Result of processing a single URL — success or failure
enum PipelineItemResult {
    case success(PipelineResult)
    case failure(PipelineError)
}
