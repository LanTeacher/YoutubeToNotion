import SwiftUI

struct SubtitleChoiceDialog: View {
    let request: SubtitleChoiceRequest
    let resolve: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("자막 발견")
                .font(.headline)
            Text("'\(request.title)'에서 자막을 발견했습니다.\n자막을 사용하시겠습니까?")
                .fixedSize(horizontal: false, vertical: true)

            // Language buttons
            ForEach(request.languages, id: \.self) { lang in
                Button("자막 사용: \(lang)") {
                    resolve(lang)
                }
                .buttonStyle(.borderedProminent)
            }

            Button("자막 무시하고 AI 전사") {
                resolve(nil)
            }
            .buttonStyle(.bordered)
        }
        .padding(24)
        .frame(minWidth: 320)
    }
}
