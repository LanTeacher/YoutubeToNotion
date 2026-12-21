import SwiftUI

struct ResultListView: View {
    let results: [PipelineItemResult]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(results.indices, id: \.self) { i in
                switch results[i] {
                case .success(let r):
                    ResultItemView(result: r)
                case .failure(let e):
                    ErrorItemView(error: e)
                }
            }
        }
    }
}

struct ResultItemView: View {
    let result: PipelineResult

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title3)
                Text(result.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if !result.notionPageUrl.isEmpty, let url = URL(string: result.notionPageUrl) {
                    Link(destination: url) {
                        Label("Notion에서 열기", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.medium))
                    }
                }
            }

            HStack(spacing: 8) {
                metaPill(NotionBlockBuilder.formatTime(result.durationSeconds), systemImage: "video.fill")
                metaPill(NotionBlockBuilder.formatTime(result.elapsedSeconds), systemImage: "clock")
                metaPill(result.language, systemImage: "globe")
                metaPill(
                    result.usedSubtitle ? "자막 추출" : "AI 전사",
                    systemImage: result.usedSubtitle ? "captions.bubble.fill" : "waveform",
                    tint: result.usedSubtitle ? .accentColor : .secondary
                )
            }

            if !result.text.isEmpty {
                Text(result.text.prefix(220) + (result.text.count > 220 ? "..." : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(
                        Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
            }
        }
        .padding(14)
        .modernCardSurface(cornerRadius: 12)
    }

    private func metaPill(_ text: String, systemImage: String, tint: Color = .secondary) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                tint == .secondary ? Color.primary.opacity(0.05) : tint.opacity(0.12),
                in: Capsule()
            )
    }
}

struct ErrorItemView: View {
    let error: PipelineError

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(error.url)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                Text(error.message)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .modernCardSurface(cornerRadius: 12, borderColor: Color.red.opacity(0.25))
    }
}
