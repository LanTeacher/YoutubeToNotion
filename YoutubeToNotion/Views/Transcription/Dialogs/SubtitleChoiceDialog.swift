import SwiftUI

struct SubtitleChoiceDialog: View {
    let request: SubtitleChoiceRequest
    let resolve: (SubtitleUserSelection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "captions.bubble.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .symbolRenderingMode(.hierarchical)
                Text("자막 발견")
                    .font(.title3.weight(.semibold))
                Spacer()
                if let progress = request.reviewProgressText {
                    Text(progress)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                }
            }

            Text("'\(request.title)'에서 자막을 발견했습니다.\n자막을 사용하시겠습니까?")
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)

            if request.autoSubtitleEnabled {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.accentColor)
                    Text("선택한 자막 언어는 기억되어 이후 자동으로 다운로드됩니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.accentColor.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            }

            if request.languages.count > 6 {
                ScrollView {
                    languageButtons
                }
                .frame(maxHeight: 240)
            } else {
                languageButtons
            }

            Divider()

            Button {
                resolve(.ignoreSubtitles)
            } label: {
                Label("자막 무시하고 AI 음성 전사", systemImage: "waveform")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .adaptiveSecondaryButtonStyle()
        }
        .padding(24)
        .frame(minWidth: 380, maxWidth: 460)
        .interactiveDismissDisabled()
    }

    private var languageButtons: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(request.languages, id: \.self) { lang in
                Button {
                    resolve(.language(lang))
                } label: {
                    HStack {
                        Label("\(lang) 자막 다운로드", systemImage: "captions.bubble")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .opacity(0.8)
                    }
                    .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .adaptiveProminentButtonStyle()
            }
        }
    }
}
