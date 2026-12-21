import SwiftUI

struct NotionSetupGuideView: View {
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup("Notion 연동 설정 방법", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "notion.so/my-integrations 에서 새 통합(Integration)을 만드세요.")
                    step(2, "통합의 '내부 통합 시크릿(Internal Integration Secret)'을 복사해 API 키 입력란에 붙여넣으세요.")
                    step(3, "전사 결과를 저장할 Notion 데이터베이스를 여세요.")
                    step(4, "데이터베이스 페이지 오른쪽 상단 '···' 메뉴 → '연결 추가' → 방금 만든 통합을 선택하세요.")
                    step(5, "데이터베이스 URL을 복사해 위 입력란에 붙여넣으세요.")
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("필요한 데이터베이스 속성")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    property("이름", "제목(Title)")
                    property("URL", "URL")
                    property("업로드 날짜", "날짜(Date)")
                    property("상태", "선택(Select) — 대기, 다운로드, 전사, 완료, 실패")
                    property("결과", "텍스트(Text)")
                }
            }
            .padding(.top, 8)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, height: 20)
                .background(Color.accentColor.opacity(0.14), in: Circle())
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func property(_ name: String, _ type: String) -> some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(type)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
