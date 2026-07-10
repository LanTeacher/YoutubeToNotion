import SwiftUI

struct ContentView: View {
    @EnvironmentObject var appEnv: AppEnvironment
    @State private var selectedTab: Int = 0
    @State private var hoveringTranscription = false

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                tabBar
                Divider()
                content
            }

            // 힌트 레이어 — 탭바 바로 아래에 떠있는 형태
            if hoveringTranscription && !appEnv.isNotionConfigured {
                Text("노션 설정을 완료해주세요")
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                    .padding(.top, 46)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                    .zIndex(1)
            }
        }
        .frame(minWidth: 480, minHeight: 500)
        .animation(.easeInOut(duration: 0.15), value: hoveringTranscription)
        .onAppear {
            selectedTab = appEnv.isNotionConfigured ? 0 : 1
        }
        .onChange(of: appEnv.isNotionConfigured) { _, isConfigured in
            if !isConfigured { selectedTab = 1 }
        }
    }

    // MARK: - Tab Bar

    private var tabBar: some View {
        HStack(spacing: 2) {
            tabButton("전사", systemImage: "waveform", tag: 0)
            tabButton("설정", systemImage: "gear", tag: 1)
        }
        .padding(3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func tabButton(_ label: String, systemImage: String, tag: Int) -> some View {
        let isSelected = selectedTab == tag
        let isDisabled = tag == 0 && !appEnv.isNotionConfigured

        Button {
            if !isDisabled { selectedTab = tag }
        } label: {
            Label(label, systemImage: systemImage)
                .font(.subheadline)
                .padding(.horizontal, 16)
                .padding(.vertical, 5)
                .background(
                    isSelected
                        ? Color(nsColor: .windowBackgroundColor)
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .foregroundStyle(isDisabled ? .tertiary : (isSelected ? .primary : .secondary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if tag == 0 { hoveringTranscription = hovering }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if selectedTab == 0 {
            TranscriptionView(vm: appEnv.transcriptionVM)
        } else {
            SettingsView()
        }
    }
}
