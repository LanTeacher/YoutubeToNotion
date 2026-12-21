import SwiftUI

struct SettingsView: View {
    @StateObject private var vm = SettingsViewModel()
    @EnvironmentObject var appEnv: AppEnvironment

    var body: some View {
        Form {
            if !appEnv.isNotionConfigured {
                Section {
                    Label(
                        "Notion API 키와 데이터베이스 URL을 저장하면 전사 화면을 사용할 수 있습니다.",
                        systemImage: "info.circle.fill"
                    )
                    .symbolRenderingMode(.hierarchical)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }

            Section("Notion 연동") {
                SecureField("API 키", text: $vm.apiKey, prompt: Text("ntn_xxxxxxxx..."))
                TextField("데이터베이스 URL", text: $vm.dbUrl, prompt: Text("https://www.notion.so/..."))

                HStack(alignment: .center, spacing: 12) {
                    if !vm.dbId.isEmpty {
                        Text("DB ID: \(vm.dbId)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } else {
                        Text("URL에서 데이터베이스 ID를 자동으로 추출합니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if vm.isValidating {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Button("저장") { vm.save() }
                        .adaptiveProminentButtonStyle()
                        .disabled(!vm.canSave)
                }

                if !vm.savedMessage.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: vm.saveError ? "exclamationmark.triangle.fill" : (vm.isValidating ? "hourglass" : "checkmark.circle.fill"))
                            .foregroundStyle(vm.saveError ? .red : (vm.isValidating ? .secondary : .green))
                            .padding(.top, 2)
                        Text(vm.savedMessage)
                            .font(.callout)
                            .foregroundStyle(vm.saveError ? .red : (vm.isValidating ? .secondary : .green))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                NotionSetupGuideView()
            }

            Section("AI 음성 전사") {
                LabeledContent {
                    let profile = appEnv.modelManager.activeProfile
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(profile.displayName)
                            .foregroundStyle(.secondary)
                        Text("\(profile.tierLabel) · \(profile.asrSizeDisplay)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("전사 모델")
                        Text("시스템 메모리 \(ModelManagerService.deviceRAMGB())GB 기준 자동 최적화")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Picker(selection: $vm.transcriptionMode) {
                    ForEach(TranscriptionMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("전사 모드")
                        Text(vm.transcriptionMode.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $vm.speakerDiarization) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("화자 분리")
                        Text("인터뷰·대담 영상에서 화자 라벨을 표시합니다 (NVIDIA Nemotron 3, 최대 8명)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("YouTube 자막") {
                Toggle(isOn: $vm.autoSubtitle) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("자막 자동 다운로드")
                        Text("유튜브에 자막이 있으면 AI 전사 대신 자막을 자동으로 받아옵니다")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if vm.autoSubtitleLanguages.isEmpty {
                    Text("기억된 자동 자막 언어가 없습니다. 자막이 있는 영상에서 언어를 한 번 선택하면 이후 자동으로 받아옵니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("기억된 언어 (우선순위 순)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("초기화") {
                                vm.clearAutoSubtitleLanguages()
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 76), spacing: 8)],
                            alignment: .leading,
                            spacing: 8
                        ) {
                            ForEach(vm.autoSubtitleLanguages, id: \.self) { lang in
                                HStack(spacing: 4) {
                                    Text(lang)
                                        .font(.caption.monospaced())
                                    Button {
                                        vm.removeAutoSubtitleLanguage(lang)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.quaternary, in: Capsule())
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
