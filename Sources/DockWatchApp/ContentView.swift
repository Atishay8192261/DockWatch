import DockWatchCore
import SwiftUI

struct ContentView: View {
    @Bindable var vm: DockWatchViewModel
    let onHidePanel: () -> Void
    let onToggleLaunchAtLogin: () -> Bool
    let isLaunchAtLoginEnabled: () -> Bool
    let onQuit: () -> Void

    @State private var launchAtLogin = false
    @State private var showOnboarding = !UserDefaults.standard.bool(forKey: "DockWatchHasCompletedOnboarding")

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.25)

            if showOnboarding {
                OnboardingOverlayView(
                    isPresented: $showOnboarding,
                    launchAtLogin: $launchAtLogin,
                    onToggleLaunchAtLogin: onToggleLaunchAtLogin,
                    onComplete: {
                        if !vm.isPinnedToDesktop {
                            vm.togglePinnedMode()
                        }
                        vm.showTransientBanner("Pinned to Desktop — press ⌥⌘D anytime to bring forward")
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if let pending = vm.pendingProtectedStop {
                    protectedConfirmBanner(pending)
                } else if let banner = vm.statusBanner {
                    infoBanner(banner)
                }

                Group {
                    switch vm.activePage {
                    case .running:
                        RunningView(vm: vm)
                    case .localAI:
                        LocalAIView(vm: vm)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        )
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.secondary.opacity(0.45))
                .padding(6)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
        .onAppear {
            launchAtLogin = isLaunchAtLoginEnabled()
        }
    }

    private var headerBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                // Explicit top-left macOS-style Close (Quit) & Minimize (Hide to Menu Bar) buttons
                Button(action: onQuit) {
                    Circle()
                        .fill(Color.red.opacity(0.85))
                        .frame(width: 12, height: 12)
                        .overlay(
                            Image(systemName: "xmark")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(.black.opacity(0.65))
                        )
                }
                .buttonStyle(.plain)
                .help("Quit DockWatch")

                Button(action: onHidePanel) {
                    Circle()
                        .fill(Color.yellow.opacity(0.88))
                        .frame(width: 12, height: 12)
                        .overlay(
                            Image(systemName: "minus")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(.black.opacity(0.65))
                        )
                }
                .buttonStyle(.plain)
                .help("Minimize to Menu Bar")

                HStack(spacing: 5) {
                    Image(systemName: "waveform.path.ecg.rectangle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.teal)
                    Text("DockWatch")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                }
                .padding(.leading, 4)

                Spacer()

                if !showOnboarding {
                    Picker("", selection: $vm.activePage) {
                        ForEach(AppPage.allCases) { page in
                            Text(page.rawValue).tag(page)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 162)
                }

                Spacer()

                Button {
                    vm.togglePinnedMode()
                } label: {
                    Image(systemName: vm.isPinnedToDesktop ? "pin.fill" : "macwindow.on.rectangle")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(vm.isPinnedToDesktop ? .orange : .blue)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help(vm.isPinnedToDesktop ? "Pinned on Desktop (click or ⌥⌘D to float)" : "Floating above apps (click or ⌥⌘D to pin to Desktop)")

                Button {
                    Task { await vm.refreshNow() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Refresh now")

                Menu {
                    Toggle("Show System Ports", isOn: $vm.showSystemProcesses)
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
                        showOnboarding = true
                    }
                    Button("Minimize to Menu Bar") {
                        onHidePanel()
                    }
                    Divider()
                    Button("Quit DockWatch", role: .destructive) {
                        onQuit()
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)
            }

            if !showOnboarding {
                HStack(spacing: 8) {
                    summaryPill(
                        icon: "circle.fill",
                        iconColor: .green,
                        text: "\(vm.resources.count) Running • \(Formatters.memory(vm.totalMemoryBytes))"
                    ) {
                        vm.activePage = .running
                        vm.filterScope = .all
                    }

                    if vm.orphanedCount > 0 {
                        summaryPill(
                            icon: "exclamationmark.triangle.fill",
                            iconColor: .orange,
                            text: "\(vm.orphanedCount) Orphaned"
                        ) {
                            vm.activePage = .running
                            vm.filterScope = .orphaned
                        }
                    }

                    let modelCount = vm.localAI.loadedModels.count
                    summaryPill(
                        icon: "brain.head.profile",
                        iconColor: modelCount > 0 ? .purple : .secondary,
                        text: modelCount > 0 ? "\(modelCount) AI Awake" : "Local AI"
                    ) {
                        vm.activePage = .localAI
                    }

                    Spacer()

                    Text(vm.isPinnedToDesktop ? "Desktop" : "Floating")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func summaryPill(icon: String, iconColor: Color, text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(iconColor)
                Text(text)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func protectedConfirmBanner(_ items: [TrackedResource]) -> some View {
        let names = items.filter(\.isProtected).map(\.friendlyName).joined(separator: ", ")
        return HStack(spacing: 8) {
            Image(systemName: "shield.lefthalf.filled")
                .foregroundStyle(.blue)
            Text("Protected item (\(names)). Stopping a database can interrupt active data writes.")
                .font(.system(size: 11, weight: .medium))
                .lineLimit(2)
            Spacer()
            Button("Cancel") {
                vm.cancelProtectedStop()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button("Stop Anyway") {
                vm.confirmProtectedStop()
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.blue.opacity(0.14))
    }

    private func infoBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.teal)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.teal.opacity(0.14))
    }
}
