import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var appEnv: AppEnvironment
    @State private var selectedTab: Int = 0
    @State private var showConfigHint = false
    @State private var hintTask: Task<Void, Never>? = nil

    var body: some View {
        ZStack(alignment: .top) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))

            if showConfigHint && !appEnv.isNotionConfigured {
                Label("노션 설정을 완료해주세요", systemImage: "exclamationmark.circle")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .adaptiveFloatingToastSurface()
                    .padding(.top, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .zIndex(1)
            }
        }
        .frame(minWidth: 520, minHeight: 540)
        .animation(.easeInOut(duration: 0.2), value: showConfigHint)
        .toolbar {
            ToolbarItem(placement: .principal) {
                ToolbarTabSegmentedControl(selection: tabSelectionBinding)
            }
        }
        .onAppear {
            selectedTab = appEnv.isNotionConfigured ? 0 : 1
        }
        .onChange(of: appEnv.isNotionConfigured) { _, isConfigured in
            if isConfigured {
                hintTask?.cancel()
                showConfigHint = false
            } else {
                selectedTab = 1
            }
        }
    }

    // MARK: - Bindings & Helpers

    private var tabSelectionBinding: Binding<Int> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                if newValue == 0 && !appEnv.isNotionConfigured {
                    triggerConfigHint()
                } else {
                    selectedTab = newValue
                }
            }
        )
    }

    private func triggerConfigHint() {
        hintTask?.cancel()
        showConfigHint = true
        hintTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            showConfigHint = false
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

// MARK: - Toolbar Segmented Control (Icon + Label)

private struct ToolbarTabSegmentedControl: NSViewRepresentable {
    @Binding var selection: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.segmentCount = 2
        control.trackingMode = .selectOne
        control.segmentStyle = .automatic
        control.target = context.coordinator
        control.action = #selector(Coordinator.segmentChanged(_:))

        configureSegment(control, index: 0, title: "전사", symbol: "waveform")
        configureSegment(control, index: 1, title: "설정", symbol: "gearshape")
        control.selectedSegment = selection
        return control
    }

    func updateNSView(_ nsView: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        if nsView.selectedSegment != selection {
            nsView.selectedSegment = selection
        }
    }

    private func configureSegment(_ control: NSSegmentedControl, index: Int, title: String, symbol: String) {
        control.setLabel(title, forSegment: index)
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium)) {
            control.setImage(image, forSegment: index)
        }
        control.setImageScaling(.scaleProportionallyDown, forSegment: index)
        control.setWidth(78, forSegment: index)
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<Int>

        init(selection: Binding<Int>) {
            self.selection = selection
        }

        @objc func segmentChanged(_ sender: NSSegmentedControl) {
            let requested = sender.selectedSegment
            selection.wrappedValue = requested
            if selection.wrappedValue != requested {
                sender.selectedSegment = selection.wrappedValue
            }
        }
    }
}
