import SwiftUI

struct ModelDownloadView: View {
    @ObservedObject var modelManager: ModelManagerService

    private var profile: TranscriptionModelProfile {
        modelManager.activeProfile
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(Color.accentColor)
                .symbolRenderingMode(.hierarchical)

            Text("AI 전사 모델 준비")
                .font(.title2.weight(.semibold))

            if modelManager.isLoadingModel {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("모델 메모리 로딩 중...")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 340)

            } else if modelManager.isDownloading {
                VStack(spacing: 10) {
                    ProgressView(value: modelManager.downloadProgress > 0 ? modelManager.downloadProgress : nil)
                        .progressViewStyle(.linear)
                        .frame(width: 340)
                    Text(modelManager.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

            } else {
                profileSummaryCard
                    .frame(width: 400)

                Button("다운로드 시작") {
                    Task { await modelManager.downloadModel() }
                }
                .controlSize(.large)
                .adaptiveProminentButtonStyle()
            }

            if !modelManager.statusMessage.isEmpty && !modelManager.isDownloading && !modelManager.isLoadingModel {
                Text(modelManager.statusMessage)
                    .font(.caption)
                    .foregroundStyle(modelManager.statusMessage.contains("실패") ? .red : .secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(32)
        .frame(minWidth: 460)
    }

    private var profileSummaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("자동 선택된 AI 구성")
                    .font(.headline)
                Spacer()
                Text("기기 RAM \(ModelManagerService.deviceRAMGB())GB")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.accentColor)
            }

            Divider()

            specRow(
                icon: "waveform",
                title: "음성 전사",
                value: profile.displayName,
                detail: "\(profile.tierLabel) · \(profile.asrSizeDisplay)"
            )

            specRow(
                icon: "person.2.wave.2",
                title: "화자 분리",
                value: "NVIDIA Nemotron 3 Diarization",
                detail: "최대 8명 구분 · \(profile.diarizerSizeDisplay)"
            )

            specRow(
                icon: "globe",
                title: "지원 언어",
                value: "한국어·영어·일본어·중국어 등 14개 주요 언어 지원",
                detail: "Apple Silicon 온디바이스 처리 (외부 전송 없음)"
            )

            Divider()

            HStack {
                Text("총 다운로드 용량")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(profile.totalSizeDisplay)
                    .font(.callout.weight(.semibold))
            }
        }
        .padding(16)
        .modernCardSurface(cornerRadius: 12)
    }

    private func specRow(icon: String, title: String, value: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, alignment: .center)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
