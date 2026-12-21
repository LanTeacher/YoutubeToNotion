import SwiftUI
import AppKit

struct TranscriptionView: View {
    @ObservedObject var vm: TranscriptionViewModel
    @EnvironmentObject var appEnv: AppEnvironment
    @FocusState private var isInputFocused: Bool

    private var parsedUrlCount: Int {
        vm.urlText
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .count
    }

    var body: some View {
        VStack(spacing: 16) {
            // URL Input Card
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label("YouTube 링크", systemImage: "play.rectangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .symbolRenderingMode(.hierarchical)

                    if parsedUrlCount > 0 {
                        Text("\(parsedUrlCount)개")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }

                    Spacer()

                    if !vm.isRunning {
                        Button {
                            pasteFromClipboard()
                        } label: {
                            Label("붙여넣기", systemImage: "doc.on.clipboard")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)

                        if !vm.urlText.isEmpty {
                            Button {
                                vm.urlText = ""
                            } label: {
                                Label("지우기", systemImage: "xmark.circle")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                TextEditor(text: $vm.urlText)
                    .focused($isInputFocused)
                    .scrollContentBackground(.hidden)
                    .font(.system(.callout, design: .monospaced))
                    .padding(8)
                    .frame(minHeight: 88, maxHeight: 140)
                    .disabled(vm.isRunning)
                    .overlay(alignment: .topLeading) {
                        if vm.urlText.isEmpty {
                            Text("YouTube URL을 한 줄에 하나씩 입력하세요")
                                .foregroundStyle(.tertiary)
                                .font(.system(.callout, design: .monospaced))
                                .padding(.top, 9)
                                .padding(.leading, 13)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(
                        Color(nsColor: .textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isInputFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1),
                                lineWidth: isInputFocused ? 1.5 : 1
                            )
                    )

                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        configBadge(appEnv.config.transcriptionMode.displayName, systemImage: "slider.horizontal.3")
                        if appEnv.config.speakerDiarization {
                            configBadge("화자 분리", systemImage: "person.2.fill")
                        }
                        if appEnv.config.autoSubtitle {
                            configBadge("자동 자막", systemImage: "captions.bubble.fill", tint: .accentColor)
                        }
                    }

                    Spacer()

                    Button(action: vm.start) {
                        Label(
                            vm.isRunning ? "중지" : "전사 시작",
                            systemImage: vm.isRunning ? "stop.fill" : "play.fill"
                        )
                        .fontWeight(.medium)
                        .padding(.horizontal, 6)
                    }
                    .controlSize(.large)
                    .adaptiveProminentButtonStyle()
                    .tint(vm.isRunning ? .red : .accentColor)
                    .disabled(parsedUrlCount == 0 && !vm.isRunning)
                }
            }
            .padding(16)
            .modernCardSurface(cornerRadius: 14)

            // Live Progress Card
            if vm.isRunning || (vm.progressPercent > 0 && vm.progressPercent < 1.0) {
                let clampedProgress = min(max(vm.progressPercent, 0), 1)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if vm.isRunning {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(vm.statusMessage.isEmpty ? "준비 중..." : vm.statusMessage)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        Text("\(Int((clampedProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    ProgressView(value: clampedProgress)
                        .progressViewStyle(.linear)

                    if vm.deferredCount > 0 && vm.isRunning {
                        Label("마지막에 확인할 항목 \(vm.deferredCount)개 대기 중", systemImage: "clock.badge.exclamationmark")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(14)
                .modernCardSurface(cornerRadius: 12)
            }

            // Results or Empty State
            if !vm.results.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("처리 결과")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("\(vm.results.count)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                        Spacer()
                        if !vm.isRunning {
                            Button("목록 비우기") {
                                vm.results.removeAll()
                                vm.progressPercent = 0
                                vm.statusMessage = ""
                            }
                            .buttonStyle(.plain)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }

                    ScrollView {
                        ResultListView(results: vm.results)
                            .padding(.vertical, 2)
                    }
                }
            } else if !vm.isRunning {
                ContentUnavailableView {
                    Label("전사할 영상을 추가하세요", systemImage: "waveform.badge.mic")
                        .symbolRenderingMode(.hierarchical)
                } description: {
                    Text("YouTube 링크를 입력하고 전사를 시작하면\n자막 추출 또는 AI 음성 인식 후 Notion에 저장됩니다.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(20)
        // Interactive review sheets (subtitle choice or error retry)
        .sheet(item: $vm.activeSheet) { sheet in
            switch sheet {
            case .subtitleChoice(let req):
                SubtitleChoiceDialog(request: req) { selection in
                    vm.resolveSubtitleChoice(id: req.id, selection: selection)
                }
            case .errorReview(let req):
                ErrorReviewDialog(request: req) { retry in
                    vm.resolveErrorReview(id: req.id, retry: retry)
                }
            }
        }
        // Duplicate URL confirmation dialog
        .duplicateURLAlert(request: $vm.pendingDuplicateCheck) { id, proceed in
            vm.resolveDuplicateCheck(id: id, proceed: proceed)
        }
    }

    // MARK: - Helpers

    private func pasteFromClipboard() {
        guard let raw = NSPasteboard.general.string(forType: .string) else { return }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if vm.urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            vm.urlText = cleaned
        } else {
            let suffix = vm.urlText.hasSuffix("\n") ? "" : "\n"
            vm.urlText += suffix + cleaned
        }
    }

    private func configBadge(_ text: String, systemImage: String, tint: Color = .secondary) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                tint == .secondary ? Color.primary.opacity(0.06) : tint.opacity(0.12),
                in: Capsule()
            )
    }
}
