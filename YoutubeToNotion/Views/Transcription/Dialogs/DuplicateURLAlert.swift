import SwiftUI

struct DuplicateURLAlert: ViewModifier {
    @Binding var request: DuplicateCheckRequest?
    let resolve: (Bool) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "이미 전사된 영상",
            isPresented: Binding(
                get: { request != nil },
                set: { if !$0 { resolve(false) } }
            ),
            titleVisibility: .visible
        ) {
            Button("다시 전사하기") { resolve(true) }
            Button("건너뛰기", role: .cancel) { resolve(false) }
        } message: {
            if let req = request {
                Text("'\(req.existingTitle)'\n상태: \(req.existingStatus)\n다시 전사하시겠습니까?")
            }
        }
    }
}

extension View {
    func duplicateURLAlert(
        request: Binding<DuplicateCheckRequest?>,
        resolve: @escaping (Bool) -> Void
    ) -> some View {
        modifier(DuplicateURLAlert(request: request, resolve: resolve))
    }
}
