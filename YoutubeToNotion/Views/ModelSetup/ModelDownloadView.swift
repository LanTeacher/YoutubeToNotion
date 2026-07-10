import SwiftUI

struct ModelDownloadView: View {
    @ObservedObject var modelManager: ModelManagerService

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)

            Text("AI 전사 모델 다운로드")
                .font(.title2).bold()

            if modelManager.isLoadingModel {
                // Startup: model already downloaded, loading into memory
                VStack(spacing: 8) {
                    ProgressView()
                    Text("모델 메모리 로딩 중...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 300)

            } else if modelManager.isFetchingModels {
                ProgressView("모델 목록 불러오는 중...")
                    .frame(width: 300)

            } else if modelManager.isDownloading {
                VStack(spacing: 8) {
                    ProgressView(value: modelManager.downloadProgress > 0 ? modelManager.downloadProgress : nil)
                        .progressViewStyle(.linear)
                        .frame(width: 300)
                    Text(modelManager.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            } else {
                // Model picker
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("모델 선택")
                            .font(.headline)
                        Spacer()
                        Text("현재 RAM: \(ModelManagerService.deviceRAMGB())GB")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(modelManager.modelList) { model in
                                ModelRow(
                                    model: model,
                                    isSelected: modelManager.selectedModelName == model.name,
                                    isRecommended: modelManager.recommendedModelName == model.name
                                ) {
                                    modelManager.selectedModelName = model.name
                                }
                            }
                        }
                    }
                    .frame(height: 220)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
                }
                .frame(width: 360)

                Button("다운로드 시작") {
                    Task { await modelManager.downloadModel() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(modelManager.selectedModelName.isEmpty)
            }

            if !modelManager.statusMessage.isEmpty && !modelManager.isDownloading {
                Text(modelManager.statusMessage)
                    .font(.caption)
                    .foregroundStyle(modelManager.statusMessage.contains("실패") ? .red : .secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(32)
        .frame(minWidth: 440)
        .task {
            if modelManager.modelList.isEmpty {
                await modelManager.fetchModelList()
            }
        }
    }
}

// MARK: - Model Change Sheet (used from Settings)

struct ModelChangeSheet: View {
    @ObservedObject var modelManager: ModelManagerService
    @Environment(\.dismiss) private var dismiss
    @State private var selectedName: String = ""
    @State private var showConfirm = false

    var body: some View {
        VStack(spacing: 20) {
            Text("모델 변경")
                .font(.title2).bold()

            if modelManager.isFetchingModels {
                ProgressView("목록 불러오는 중...")
                    .frame(width: 300)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("모델 선택")
                            .font(.headline)
                        Spacer()
                        Text("현재 RAM: \(ModelManagerService.deviceRAMGB())GB")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(modelManager.modelList) { model in
                                ModelRow(
                                    model: model,
                                    isSelected: selectedName == model.name,
                                    isRecommended: modelManager.recommendedModelName == model.name,
                                    isCurrent: modelManager.currentModelName == model.name
                                ) {
                                    selectedName = model.name
                                }
                            }
                        }
                    }
                    .frame(height: 220)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
                }
                .frame(width: 360)
            }

            HStack(spacing: 12) {
                Button("취소") { dismiss() }
                    .buttonStyle(.bordered)
                Button("변경") { showConfirm = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedName.isEmpty || selectedName == modelManager.currentModelName)
            }
        }
        .padding(32)
        .frame(minWidth: 440)
        .alert("모델 변경", isPresented: $showConfirm) {
            Button("취소", role: .cancel) {}
            Button("변경", role: .destructive) {
                modelManager.changeModel(to: selectedName)
                dismiss()
            }
        } message: {
            let curr = WhisperModelInfo(name: modelManager.currentModelName).displayName
            let next = WhisperModelInfo(name: selectedName).displayName
            Text("기존 '\(curr)' 모델을 삭제하고 '\(next)' 모델을 새로 다운로드합니다.")
        }
        .onAppear {
            selectedName = modelManager.currentModelName
            if modelManager.modelList.isEmpty {
                Task { await modelManager.fetchModelList() }
            }
        }
    }
}

// MARK: - Model Row

struct ModelRow: View {
    let model: WhisperModelInfo
    let isSelected: Bool
    let isRecommended: Bool
    var isCurrent: Bool = false
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : Color(nsColor: .tertiaryLabelColor))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.displayName)
                        .font(.system(.body, design: .default))
                        .fontWeight(isSelected ? .semibold : .regular)
                    if isRecommended {
                        Text("추천")
                            .font(.caption2).bold()
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    if isCurrent {
                        Text("현재")
                            .font(.caption2).bold()
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.15))
                            .foregroundStyle(Color.green)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text("약 \(model.sizeDisplay)  ·  최소 \(model.minRAMGB)GB RAM")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

// MARK: - Update Alert

struct ModelUpdateAlert: View {
    let version: String
    let onUpdate: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 36))
                .foregroundStyle(.orange)
            Text("모델 업데이트 가능")
                .font(.headline)
            Text("새 버전의 전사 모델이 있습니다.\n업데이트하시겠습니까?")
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("나중에") { onDismiss() }
                    .buttonStyle(.bordered)
                Button("업데이트") { onUpdate() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
    }
}
