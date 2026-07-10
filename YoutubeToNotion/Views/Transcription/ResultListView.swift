import SwiftUI

struct ResultListView: View {
    let results: [PipelineItemResult]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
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
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(result.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if !result.notionPageUrl.isEmpty, let url = URL(string: result.notionPageUrl) {
                    Link("Notion에서 보기", destination: url)
                        .font(.caption)
                }
            }

            HStack(spacing: 16) {
                Label(NotionBlockBuilder.formatTime(result.durationSeconds), systemImage: "video")
                Label(NotionBlockBuilder.formatTime(result.elapsedSeconds), systemImage: "clock")
                Label(result.language, systemImage: "globe")
                if result.usedSubtitle {
                    Label("자막", systemImage: "captions.bubble")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Text(result.text.prefix(200) + (result.text.count > 200 ? "..." : ""))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(3)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ErrorItemView: View {
    let error: PipelineError

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 4) {
                Text(error.url)
                    .font(.caption)
                    .lineLimit(1)
                Text(error.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}
