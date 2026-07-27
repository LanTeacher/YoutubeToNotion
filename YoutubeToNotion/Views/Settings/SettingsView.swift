import SwiftUI

struct SettingsView: View {
    @StateObject private var vm = SettingsViewModel()
    @EnvironmentObject var appEnv: AppEnvironment
    @State private var showModelPicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Notion API Key
                Group {
                    Text("Notion API 키")
                        .font(.headline)
                    SecureField("ntn_xxxxxxxx...", text: $vm.apiKey)
                        .textFieldStyle(.roundedBorder)
                }

                // Notion DB URL
                Group {
                    Text("데이터베이스 URL")
                        .font(.headline)
                    TextField("https://www.notion.so/...", text: $vm.dbUrl)
                        .textFieldStyle(.roundedBorder)
                    if !vm.dbId.isEmpty {
                        Text("데이터베이스 ID: \(vm.dbId)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Save button — the message sits below it, since a schema problem
                // lists one line per property and needs the full width.
                VStack(alignment: .leading, spacing: 8) {
                    Button("저장") { vm.save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!vm.canSave)
                    if !vm.savedMessage.isEmpty {
                        Text(vm.savedMessage)
                            .font(vm.saveError ? .callout : .body)
                            .foregroundStyle(vm.saveError ? .red : (vm.isValidating ? .secondary : .green))
                            .textSelection(.enabled)
                            .transition(.opacity)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .animation(.easeInOut, value: vm.savedMessage)

                Divider()

                // AI Model
                Group {
                    Text("전사 모델")
                        .font(.headline)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            let name = appEnv.modelManager.currentModelName
                            Text(name.isEmpty ? "모델 없음" : WhisperModelInfo(name: name).displayName)
                            Text("RAM \(ModelManagerService.deviceRAMGB())GB 기기")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("변경") { showModelPicker = true }
                            .buttonStyle(.bordered)
                            .disabled(appEnv.modelManager.currentModelName.isEmpty)
                    }
                }
                .sheet(isPresented: $showModelPicker) {
                    ModelChangeSheet(modelManager: appEnv.modelManager)
                }

                Divider()

                // Transcription Mode
                Group {
                    Text("전사 모드")
                        .font(.headline)
                    Picker("전사 모드", selection: Binding(
                        get: { ConfigService.shared.transcriptionMode },
                        set: { ConfigService.shared.transcriptionMode = $0 }
                    )) {
                        ForEach(TranscriptionMode.allCases, id: \.self) { mode in
                            Text("\(mode.displayName) — \(mode.description)")
                                .tag(mode)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }

                Divider()

                // Speaker Diarization
                Group {
                    Text("화자 분리")
                        .font(.headline)
                    Toggle(isOn: Binding(
                        get: { ConfigService.shared.speakerDiarization },
                        set: { ConfigService.shared.speakerDiarization = $0 }
                    )) {
                        Text("전사문에 화자 라벨 표시 (인터뷰·대담 영상용, 처리 시간 증가)")
                    }
                    .toggleStyle(.switch)
                }

                Divider()

                NotionSetupGuideView()

                Spacer()
            }
            .padding(24)
        }
        .frame(minWidth: 400)
    }
}
