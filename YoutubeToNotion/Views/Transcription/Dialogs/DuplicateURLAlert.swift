import SwiftUI

struct DuplicateURLAlert: ViewModifier {
    @Binding var request: DuplicateCheckRequest?
    let resolve: (UUID, Bool) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "이미 전사된 영상",
            isPresented: Binding(
                get: { request != nil },
                set: { newValue in
                    if !newValue, let currentId = request?.id {
                        resolve(currentId, false)
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("다시 전사하기") {
                if let currentId = request?.id {
                    resolve(currentId, true)
                }
            }
            Button("건너뛰기", role: .cancel) {
                if let currentId = request?.id {
                    resolve(currentId, false)
                }
            }
        } message: {
            if let req = request {
                let prefix = req.reviewProgressText.map { "[\($0)]\n" } ?? ""
                Text("\(prefix)'\(req.existingTitle)'\n상태: \(req.existingStatus)\n다시 전사하시겠습니까?")
            }
        }
    }
}

extension View {
    func duplicateURLAlert(
        request: Binding<DuplicateCheckRequest?>,
        resolve: @escaping (UUID, Bool) -> Void
    ) -> some View {
        modifier(DuplicateURLAlert(request: request, resolve: resolve))
    }
}
