import SwiftUI

struct TranscriptionView: View {
    @ObservedObject var vm: TranscriptionViewModel

    var body: some View {
        VStack(spacing: 16) {
            // URL Input
            TextEditor(text: $vm.urlText)
                .font(.body.monospaced())
                .frame(minHeight: 80, maxHeight: 160)
                .disabled(vm.isRunning)
                .overlay(alignment: .topLeading) {
                    if vm.urlText.isEmpty {
                        Text("YouTube URL을 입력하세요 (여러 개는 줄바꿈으로 구분)")
                            .foregroundStyle(.tertiary)
                            .font(.body.monospaced())
                            .padding(.top, 5)
                            .padding(.leading, 4)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(vm.isRunning ? Color.secondary.opacity(0.15) : Color.secondary.opacity(0.3), lineWidth: 1)
                )

            // Start / Stop Button
            Button(action: vm.start) {
                Label(
                    vm.isRunning ? "중지" : "전사 시작",
                    systemImage: vm.isRunning ? "stop.fill" : "play.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(vm.isRunning ? .red : .accentColor)
            .disabled(vm.urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !vm.isRunning)

            // Progress
            if vm.isRunning || vm.progressPercent > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: vm.progressPercent)
                    if !vm.statusMessage.isEmpty {
                        Text(vm.statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Results
            if !vm.results.isEmpty {
                ScrollView {
                    ResultListView(results: vm.results)
                        .padding(.horizontal, 2)
                }
            }

            Spacer()
        }
        .padding(16)
        // Subtitle choice sheet
        .sheet(item: $vm.pendingSubtitleChoice) { req in
            SubtitleChoiceDialog(request: req) { choice in
                vm.resolveSubtitleChoice(choice)
            }
        }
        // Duplicate URL confirmation dialog
        .duplicateURLAlert(request: $vm.pendingDuplicateCheck) { proceed in
            vm.resolveDuplicateCheck(proceed: proceed)
        }
    }
}
