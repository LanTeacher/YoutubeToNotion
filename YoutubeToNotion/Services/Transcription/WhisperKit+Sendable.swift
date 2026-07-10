import WhisperKit

/// WhisperKit's top-level kit classes are not yet Sendable (conformance is planned
/// upstream — see the argmax-oss-swift v1.0.0 release notes). The app creates one
/// pipeline on the main actor and transcribes with it from the TranscriptionService
/// actor one video at a time, so crossing the boundary is safe in practice.
/// Delete this once upstream adds the conformance.
extension WhisperKit: @retroactive @unchecked Sendable {}
