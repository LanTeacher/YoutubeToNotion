import SwiftUI

struct NotionSetupGuideView: View {
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup("Notion 연동 설정 방법", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                step(1, "notion.so/my-integrations 에서 새 통합(Integration)을 만드세요.")
                step(2, "통합의 '내부 통합 시크릿(Internal Integration Secret)'을 복사해 API 키 입력란에 붙여넣으세요.")
                step(3, "전사 결과를 저장할 Notion 데이터베이스를 여세요.")
                step(4, "데이터베이스 페이지 오른쪽 상단 '···' 메뉴 → '연결 추가' → 방금 만든 통합을 선택하세요.")
                step(5, "데이터베이스 URL을 복사해 위 입력란에 붙여넣으세요.")

                Divider()

                Text("필요한 데이터베이스 속성")
                    .font(.subheadline).bold()
                VStack(alignment: .leading, spacing: 4) {
                    property("이름", "제목(Title)")
                    property("URL", "URL")
                    property("업로드 날짜", "날짜(Date)")
                    property("상태", "선택(Select) — 대기, 다운로드, 전사, 완료, 실패")
                    property("결과", "텍스트(Text)")
                }
                .font(.caption)
            }
            .padding(.top, 8)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n).")
                .bold()
                .frame(width: 18, alignment: .trailing)
            Text(text)
        }
        .font(.callout)
    }

    private func property(_ name: String, _ type: String) -> some View {
        HStack(spacing: 4) {
            Text("•")
            Text(name).bold()
            Text("(\(type))")
                .foregroundStyle(.secondary)
        }
    }
}
