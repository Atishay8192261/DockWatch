import AppKit
import DockWatchCore
import SwiftUI

struct ContentView: View {
    @Bindable var vm: DockWatchViewModel
    let onHidePanel: () -> Void
    let onToggleLaunchAtLogin: () -> Bool
    let isLaunchAtLoginEnabled: () -> Bool
    let onQuit: () -> Void

    @State private var launchAtLogin = false
    @State private var showOnboarding: Bool
    @State private var isReopenTour: Bool = false
    @State private var isHoveringClose: Bool = false

    init(
        vm: DockWatchViewModel,
        onHidePanel: @escaping () -> Void,
        onToggleLaunchAtLogin: @escaping () -> Bool,
        isLaunchAtLoginEnabled: @escaping () -> Bool,
        onQuit: @escaping () -> Void,
        initialOnboarding: Bool? = nil
    ) {
        self.vm = vm
        self.onHidePanel = onHidePanel
        self.onToggleLaunchAtLogin = onToggleLaunchAtLogin
        self.isLaunchAtLoginEnabled = isLaunchAtLoginEnabled
        self.onQuit = onQuit
        let shouldShow = initialOnboarding ?? !UserDefaults.standard.bool(forKey: "DockWatchHasCompletedOnboarding")
        _showOnboarding = State(initialValue: shouldShow)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.22)

            if showOnboarding {
                OnboardingOverlayView(
                    vm: vm,
                    isPresented: $showOnboarding,
                    launchAtLogin: $launchAtLogin,
                    onToggleLaunchAtLogin: onToggleLaunchAtLogin,
                    onComplete: {
                        // Only auto-pin on first launch; don't yank Floating users back to Desktop when re-viewing the tour
                        if !isReopenTour && !vm.isPinnedToDesktop {
                            vm.togglePinnedMode()
                            vm.showTransientBanner("Pinned to Desktop — press ⌥⌘D anytime to float")
                        }
                        isReopenTour = false
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Group {
                    switch vm.activePage {
                    case .running:
                        RunningView(vm: vm)
                    case .localAI:
                        LocalAIView(vm: vm)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let banner = vm.statusBanner {
                    infoBanner(banner)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(nsColor: .windowBackgroundColor).opacity(0.62)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 14, y: 5)
        .onAppear {
            launchAtLogin = isLaunchAtLoginEnabled()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            // Red traffic-light button: hides cleanly to Menu Bar (standard macOS accessory pattern)
            Button(action: onHidePanel) {
                Circle()
                    .fill(Color.red.opacity(0.88))
                    .frame(width: 13, height: 13)
                    .overlay(
                        Image(systemName: "xmark")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(.black.opacity(0.65))
                            .opacity(isHoveringClose ? 1 : 0)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isHoveringClose = $0 }
            .help("Hide to Menu Bar (stays watching in background)")

            HStack(spacing: 5) {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.teal)
                Text("DockWatch")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .fixedSize()

            Spacer(minLength: 4)

            if !showOnboarding {
                pureSwiftSegmentedTabs
            }

            Spacer(minLength: 4)

            // Explicit Pin/Float mode pill
            Button {
                vm.togglePinnedMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: vm.isPinnedToDesktop ? "pin.fill" : "macwindow.on.rectangle")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(vm.isPinnedToDesktop ? "Desktop" : "Floating")
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(vm.isPinnedToDesktop ? .orange : .blue)
                .padding(.horizontal, 7)
                .frame(height: 28)
                .background(Color.primary.opacity(0.09), in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(vm.isPinnedToDesktop ? "Pinned on Desktop wallpaper (click or ⌥⌘D to float)" : "Floating above windows (click or ⌥⌘D to pin to Desktop)")

            Button {
                Task { await vm.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.09), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Refresh now")

            Menu {
                Toggle("Show App & System Ports", isOn: $vm.showSystemProcesses)
                    .onChange(of: vm.showSystemProcesses) { _, _ in
                        Task { await vm.refreshNow() }
                    }

                Toggle("Start at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, _ in
                        launchAtLogin = onToggleLaunchAtLogin()
                    }

                Divider()

                Button(vm.isPinnedToDesktop ? "Float Above Windows (⌥⌘D)" : "Pin to Desktop") {
                    vm.togglePinnedMode()
                }
                Button("Show Quick Tour") {
                    isReopenTour = true
                    showOnboarding = true
                }
                Button("Hide to Menu Bar") {
                    onHidePanel()
                }
                Divider()
                Button("Quit DockWatch", role: .destructive) {
                    onQuit()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.09), in: Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 28)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(WindowDragHandle())
    }

    private var pureSwiftSegmentedTabs: some View {
        HStack(spacing: 2) {
            tabPill(
                page: .running,
                label: "Running",
                badge: vm.resources.isEmpty ? nil : "\(vm.resources.count)",
                badgeTint: vm.attentionCount > 0 ? .orange : .secondary
            )
            let aiCount = vm.localAI.loadedModels.count
            tabPill(
                page: .localAI,
                label: "Local AI",
                badge: aiCount > 0 ? "\(aiCount)" : nil,
                badgeTint: .purple
            )
        }
        .padding(3)
        .background(Color.primary.opacity(0.08), in: Capsule())
        .fixedSize()
    }

    private func tabPill(page: AppPage, label: String, badge: String?, badgeTint: Color) -> some View {
        let isActive = vm.activePage == page
        return Button {
            vm.activePage = page
        } label: {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 11.5, weight: isActive ? .bold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if let badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(badgeTint.opacity(isActive ? 0.25 : 0.18), in: Capsule())
                        .foregroundStyle(isActive ? .primary : badgeTint)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(isActive ? Color.primary.opacity(0.16) : Color.clear, in: Capsule())
            .foregroundStyle(isActive ? .primary : .secondary)
            .fixedSize()
        }
        .buttonStyle(.plain)
    }

    private func infoBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: vm.retryForceTargets == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(vm.retryForceTargets == nil ? .teal : .orange)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Spacer()
            if vm.retryForceTargets != nil {
                Button("Force Stop") {
                    vm.forceStopPending()
                }
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.red, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background((vm.retryForceTargets == nil ? Color.teal : Color.orange).opacity(0.16))
    }
}

private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableAreaView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DraggableAreaView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
}
