import SwiftUI

struct ErrorReviewDialog: View {
    let request: ErrorReviewRequest
    let resolve: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .symbolRenderingMode(.hierarchical)
                Text("오류 항목 확인")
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

            VStack(alignment: .leading, spacing: 6) {
                Text(request.url)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                Text(request.message)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            Text("이 항목을 다시 시도하시겠습니까?")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Spacer()
                Button("건너뛰기") {
                    resolve(false)
                }
                .adaptiveSecondaryButtonStyle()
                .keyboardShortcut(.cancelAction)

                Button("다시 시도") {
                    resolve(true)
                }
                .adaptiveProminentButtonStyle()
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 380, maxWidth: 460)
        .interactiveDismissDisabled()
    }
}
