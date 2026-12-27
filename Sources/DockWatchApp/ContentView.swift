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
    @State private var isHoveringTraffic: Bool = false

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
                BehindWindowBlurView(alphaValue: vm.glassShade.materialAlpha)
                Color(white: 0.05).opacity(vm.glassShade.overlayOpacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        )
        .overlay {
            FourCornerResizeOverlay()
        }
        .shadow(color: .black.opacity(0.24), radius: 14, y: 5)
        .onAppear {
            launchAtLogin = isLaunchAtLoginEnabled()
            vm.isOnboardingActive = showOnboarding
            vm.onGhostStateChanged?()
        }
        .onChange(of: showOnboarding) { _, newValue in
            vm.isOnboardingActive = newValue
            vm.onGhostStateChanged?()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 5) {
            // Standard macOS controls: Red closes/quits cleanly; Yellow minimizes to Menu Bar
            HStack(spacing: 5) {
                Button(action: onQuit) {
                    Circle()
                        .fill(Color.red.opacity(0.92))
                        .frame(width: 13, height: 13)
                        .overlay(
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .heavy))
                                .foregroundStyle(.black.opacity(isHoveringTraffic ? 0.90 : 0.60))
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut("q", modifiers: .command)
                .help("Quit DockWatch completely (⌘Q)")

                Button(action: onHidePanel) {
                    Circle()
                        .fill(Color.orange.opacity(0.92))
                        .frame(width: 13, height: 13)
                        .overlay(
                            Image(systemName: "minus")
                                .font(.system(size: 8, weight: .heavy))
                                .foregroundStyle(.black.opacity(isHoveringTraffic ? 0.90 : 0.62))
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut("m", modifiers: .command)
                .help("Minimize to Menu Bar (⌘M — keeps watching silently)")
            }
            .onHover { isHoveringTraffic = $0 }
            .fixedSize()

            HStack(spacing: 4) {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.teal)
                Text("DockWatch")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .fixedSize()

            Spacer(minLength: 2)

            if !showOnboarding {
                pureSwiftSegmentedTabs
            }

            Spacer(minLength: 2)

            // Explicit Pin/Float mode pill
            Button {
                vm.togglePinnedMode()
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: vm.isPinnedToDesktop ? "pin.fill" : "macwindow.on.rectangle")
                        .font(.system(size: 10, weight: .semibold))
                    Text(vm.isPinnedToDesktop ? "Desktop" : "Floating")
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(vm.isPinnedToDesktop ? .orange : .blue)
                .padding(.horizontal, 7)
                .frame(height: 25)
                .background(Color.primary.opacity(0.11), in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(vm.isPinnedToDesktop ? "Pinned on Desktop wallpaper (click or ⌥⌘D to float)" : "Floating above apps (click or ⌥⌘D to pin to Desktop)")

            // Ghost Auto-Fade toggle: fades Floating panel see-through unless hovered
            Button {
                vm.toggleGhostFade()
            } label: {
                let activeGhost = vm.isGhostFadeEnabled && !vm.isPinnedToDesktop
                Image(systemName: vm.isGhostFadeEnabled ? "eye" : "eye.slash")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(activeGhost ? .teal : (vm.isGhostFadeEnabled ? .primary.opacity(0.8) : .secondary))
                    .frame(width: 25, height: 25)
                    .background(
                        activeGhost ? Color.teal.opacity(0.20) : Color.primary.opacity(0.10),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(
                vm.isGhostFadeEnabled
                    ? "Ghost Float ON: fades transparent while Floating unless hovered (click to turn off)"
                    : "Ghost Float OFF: click to fade see-through when Floating & unhovered"
            )

            Button {
                Task { await vm.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 25, height: 25)
                    .background(Color.primary.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Refresh now")

            Menu {
                Toggle("Show App & System Ports", isOn: $vm.showSystemProcesses)
                    .onChange(of: vm.showSystemProcesses) { _, _ in
                        Task { await vm.refreshNow() }
                    }

                Toggle("Ghost Auto-Fade (Transparent When Unhovered)", isOn: Binding(
                    get: { vm.isGhostFadeEnabled },
                    set: { _ in vm.toggleGhostFade() }
                ))

                Menu("Backdrop Shade") {
                    ForEach(GlassShade.allCases) { shade in
                        Button {
                            vm.setGlassShade(shade)
                        } label: {
                            if vm.glassShade == shade {
                                Label(shade.rawValue, systemImage: "checkmark")
                            } else {
                                Text(shade.rawValue)
                            }
                        }
                    }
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
                Button("Minimize to Menu Bar") {
                    onHidePanel()
                }
                Divider()
                Button("Quit DockWatch", role: .destructive) {
                    onQuit()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 25, height: 25)
                    .background(Color.primary.opacity(0.10), in: Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 25, height: 25)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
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
            .padding(.horizontal, 7.5)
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

private struct BehindWindowBlurView: NSViewRepresentable {
    let alphaValue: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        view.alphaValue = alphaValue
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.blendingMode = .behindWindow
        nsView.material = .hudWindow
        nsView.state = .active
        nsView.alphaValue = alphaValue
    }
}

private struct FourCornerResizeOverlay: View {
    var body: some View {
        VStack {
            HStack {
                CornerResizeGrip(corner: .topLeft, baseOpacity: 0.24, hitSize: 11)
                Spacer()
                CornerResizeGrip(corner: .topRight, baseOpacity: 0.24, hitSize: 11)
            }
            Spacer()
            HStack {
                CornerResizeGrip(corner: .bottomLeft, baseOpacity: 0.48, hitSize: 16)
                Spacer()
                CornerResizeGrip(corner: .bottomRight, baseOpacity: 0.48, hitSize: 16)
            }
        }
        .allowsHitTesting(true)
    }
}

private enum ResizeCorner {
    case topLeft, topRight, bottomLeft, bottomRight
}

private struct CornerResizeGrip: View {
    let corner: ResizeCorner
    let baseOpacity: Double
    let hitSize: CGFloat
    @State private var isHovering = false

    var body: some View {
        ZStack {
            CornerResizeNSView(corner: corner)
                .frame(width: hitSize, height: hitSize)

            cornerArcIndicator
                .allowsHitTesting(false)
        }
        .frame(width: hitSize, height: hitSize)
        .onHover { isHovering = $0 }
        .help("Drag any corner to resize")
    }

    private var cornerArcIndicator: some View {
        let radius: CGFloat = hitSize >= 15 ? 9 : 7
        let (center, startAngle, endAngle): (CGPoint, Angle, Angle) = switch corner {
        case .topLeft:
            (CGPoint(x: hitSize - 2, y: hitSize - 2), .degrees(190), .degrees(260))
        case .topRight:
            (CGPoint(x: 2, y: hitSize - 2), .degrees(280), .degrees(350))
        case .bottomRight:
            (CGPoint(x: 3, y: 3), .degrees(10), .degrees(80))
        case .bottomLeft:
            (CGPoint(x: hitSize - 3, y: 3), .degrees(100), .degrees(170))
        }

        return Path { path in
            path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        }
        .stroke(Color.white.opacity(isHovering ? 0.95 : baseOpacity), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        .frame(width: hitSize, height: hitSize)
    }
}

private struct CornerResizeNSView: NSViewRepresentable {
    let corner: ResizeCorner

    func makeNSView(context: Context) -> CornerHandleView {
        CornerHandleView(corner: corner)
    }

    func updateNSView(_ nsView: CornerHandleView, context: Context) {
        nsView.corner = corner
    }

    final class CornerHandleView: NSView {
        var corner: ResizeCorner
        private var startPoint: NSPoint = .zero
        private var startFrame: NSRect = .zero

        init(corner: ResizeCorner) {
            self.corner = corner
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: resizeCursor)
        }

        private var resizeCursor: NSCursor {
            if #available(macOS 15.0, *) {
                switch corner {
                case .topLeft:
                    return .frameResize(position: .topLeft, directions: .all)
                case .topRight:
                    return .frameResize(position: .topRight, directions: .all)
                case .bottomLeft:
                    return .frameResize(position: .bottomLeft, directions: .all)
                case .bottomRight:
                    return .frameResize(position: .bottomRight, directions: .all)
                }
            } else {
                return .crosshair
            }
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            startPoint = NSEvent.mouseLocation
            startFrame = window.frame
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let current = NSEvent.mouseLocation
            let dx = current.x - startPoint.x
            let dy = current.y - startPoint.y

            let minW = window.minSize.width
            let minH = window.minSize.height
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

            var newFrame = startFrame

            switch corner {
            case .topLeft:
                let maxLeftW = startFrame.maxX - (visible.minX + 12)
                let w = min(max(minW, startFrame.width - dx), maxLeftW)
                newFrame.origin.x = startFrame.maxX - w
                newFrame.size.width = w

                let maxTopH = (visible.maxY - 12) - startFrame.origin.y
                let h = min(max(minH, startFrame.height + dy), maxTopH)
                newFrame.size.height = h
            case .topRight:
                let maxRightW = (visible.maxX - 12) - startFrame.origin.x
                newFrame.size.width = min(max(minW, startFrame.width + dx), maxRightW)

                let maxTopH = (visible.maxY - 12) - startFrame.origin.y
                newFrame.size.height = min(max(minH, startFrame.height + dy), maxTopH)
            case .bottomLeft:
                let maxLeftW = startFrame.maxX - (visible.minX + 12)
                let w = min(max(minW, startFrame.width - dx), maxLeftW)
                newFrame.origin.x = startFrame.maxX - w
                newFrame.size.width = w

                let maxBottomH = startFrame.maxY - (visible.minY + 12)
                let h = min(max(minH, startFrame.height - dy), maxBottomH)
                newFrame.origin.y = startFrame.maxY - h
                newFrame.size.height = h
            case .bottomRight:
                let maxRightW = (visible.maxX - 12) - startFrame.origin.x
                newFrame.size.width = min(max(minW, startFrame.width + dx), maxRightW)

                let maxBottomH = startFrame.maxY - (visible.minY + 12)
                let h = min(max(minH, startFrame.height - dy), maxBottomH)
                newFrame.origin.y = startFrame.maxY - h
                newFrame.size.height = h
            }

            window.setFrame(newFrame, display: true)
        }
    }
}
