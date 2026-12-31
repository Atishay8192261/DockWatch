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
                        // Stay On Top cleanly right after onboarding so users land directly in the live dashboard
                        vm.showTransientBanner("Ready — drag top bar to move, any edge/corner to resize, or click Wallpaper")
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
            FourEdgeAndCornerResizeOverlay()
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
            // Standard macOS controls: Red closes/quits cleanly; Yellow minimizes to Dock & Menu Bar
            HStack(spacing: 5) {
                Button(action: onQuit) {
                    Circle()
                        .fill(Color.red.opacity(0.92))
                        .frame(width: 13, height: 13)
                        .overlay(
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .heavy))
                                .foregroundStyle(.black.opacity(isHoveringTraffic ? 0.90 : 0.62))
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
                                .foregroundStyle(.black.opacity(isHoveringTraffic ? 0.90 : 0.64))
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut("m", modifiers: .command)
                .help("Minimize to Dock & Menu Bar (⌘M — click Dock, ⌘Tab, or ⌥⌘D to reopen)")
            }
            .onHover { isHoveringTraffic = $0 }
            .fixedSize()

            // Branding passes pointer hits through to WindowDragHandle so dragging "DockWatch" moves cleanly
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
            .allowsHitTesting(false)

            Spacer(minLength: 2)

            if !showOnboarding {
                pureSwiftSegmentedTabs
            }

            Spacer(minLength: 2)

            // Explicit plain-English mode pill: On Top vs Wallpaper
            Button {
                vm.togglePinnedMode()
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: vm.isPinnedToDesktop ? "pin.fill" : "macwindow.on.rectangle")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(vm.isPinnedToDesktop ? "Wallpaper" : "On Top")
                        .font(.system(size: 10, weight: .semibold))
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
            .help(
                vm.isPinnedToDesktop
                    ? "Pinned on Wallpaper behind apps (click or ⌥⌘D to float On Top)"
                    : "Floating On Top of windows (click or ⌥⌘D to pin behind apps on Wallpaper)"
            )

            // Explicitly labeled Ghost Auto-Fade pill
            Button {
                vm.toggleGhostFade()
            } label: {
                let activeGhost = vm.isGhostFadeEnabled && !vm.isPinnedToDesktop
                HStack(spacing: 3.5) {
                    Image(systemName: vm.isGhostFadeEnabled ? "eye" : "eye.slash")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Ghost")
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(activeGhost ? .teal : (vm.isGhostFadeEnabled ? .primary.opacity(0.85) : .secondary))
                .padding(.horizontal, 7)
                .frame(height: 25)
                .background(
                    activeGhost ? Color.teal.opacity(0.22) : Color.primary.opacity(0.10),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(
                vm.isGhostFadeEnabled
                    ? "Ghost ON: fades see-through when On Top & unhovered (click to stay solid frosted)"
                    : "Ghost OFF: click to auto-fade transparent unless hovered"
            )

            Button {
                Task { await vm.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 24, height: 24)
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

                Toggle("Ghost Mode (Transparent Until Hovered)", isOn: Binding(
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

                Toggle("Menu Bar Only (Hide Dock Icon)", isOn: Binding(
                    get: { vm.hideDockIcon },
                    set: { vm.setHideDockIcon($0) }
                ))

                Toggle("Start at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, _ in
                        launchAtLogin = onToggleLaunchAtLogin()
                    }

                Divider()

                Button(vm.isPinnedToDesktop ? "Float On Top (⌥⌘D)" : "Pin Behind Apps on Wallpaper") {
                    vm.togglePinnedMode()
                }
                Button("Show Quick Tour") {
                    showOnboarding = true
                }
                Button("Minimize to Dock & Menu Bar") {
                    onHidePanel()
                }
                Divider()
                Button("Quit DockWatch", role: .destructive) {
                    onQuit()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.10), in: Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 24, height: 24)
            .fixedSize()
        }
        .padding(.horizontal, 14)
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
                    .font(.system(size: 11, weight: isActive ? .bold : .medium))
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
            .padding(.horizontal, 7)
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

struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableAreaView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DraggableAreaView: NSView {
        private var startPoint: NSPoint = .zero
        private var startOrigin: NSPoint = .zero

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            startPoint = NSEvent.mouseLocation
            startOrigin = window.frame.origin
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let cur = NSEvent.mouseLocation
            applyDragDelta(dx: cur.x - startPoint.x, dy: cur.y - startPoint.y, from: startOrigin, on: window)
        }

        func applyDragDelta(dx: CGFloat, dy: CGFloat, from origin: NSPoint, on window: NSWindow) {
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
            let w = window.frame.width
            let h = window.frame.height
            let newX = min(max(visible.minX + 12, origin.x + dx), visible.maxX - w - 12)
            let newY = min(max(visible.minY + 12, origin.y + dy), visible.maxY - h - 12)
            window.setFrameOrigin(NSPoint(x: newX, y: newY))
        }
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

struct ResizeEdges: OptionSet {
    let rawValue: Int
    static let left = ResizeEdges(rawValue: 1 << 0)
    static let right = ResizeEdges(rawValue: 1 << 1)
    static let top = ResizeEdges(rawValue: 1 << 2)
    static let bottom = ResizeEdges(rawValue: 1 << 3)

    static let topLeft: ResizeEdges = [.top, .left]
    static let topRight: ResizeEdges = [.top, .right]
    static let bottomLeft: ResizeEdges = [.bottom, .left]
    static let bottomRight: ResizeEdges = [.bottom, .right]
}

private struct FourEdgeAndCornerResizeOverlay: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                CornerResizeGrip(edges: .topLeft, baseOpacity: 0.28, hitSize: 12)
                EdgeResizeHandle(edges: .top)
                    .frame(height: 5)
                    .frame(maxWidth: .infinity)
                CornerResizeGrip(edges: .topRight, baseOpacity: 0.28, hitSize: 12)
            }
            HStack(spacing: 0) {
                EdgeResizeHandle(edges: .left)
                    .frame(width: 5)
                    .frame(maxHeight: .infinity)
                Spacer()
                EdgeResizeHandle(edges: .right)
                    .frame(width: 5)
                    .frame(maxHeight: .infinity)
            }
            HStack(alignment: .bottom, spacing: 0) {
                CornerResizeGrip(edges: .bottomLeft, baseOpacity: 0.52, hitSize: 16)
                EdgeResizeHandle(edges: .bottom)
                    .frame(height: 5)
                    .frame(maxWidth: .infinity)
                CornerResizeGrip(edges: .bottomRight, baseOpacity: 0.52, hitSize: 16)
            }
        }
        .allowsHitTesting(true)
    }
}

private struct CornerResizeGrip: View {
    let edges: ResizeEdges
    let baseOpacity: Double
    let hitSize: CGFloat
    @State private var isHovering = false

    var body: some View {
        ZStack {
            EdgeResizeHandle(edges: edges)
                .frame(width: hitSize, height: hitSize)

            cornerArcIndicator
                .allowsHitTesting(false)
        }
        .frame(width: hitSize, height: hitSize)
        .onHover { isHovering = $0 }
        .help("Drag corner or edge to resize")
    }

    private var cornerArcIndicator: some View {
        let radius: CGFloat = hitSize >= 15 ? 9 : 7
        let (center, startAngle, endAngle): (CGPoint, Angle, Angle) = {
            if edges == .topLeft {
                return (CGPoint(x: hitSize - 2, y: hitSize - 2), .degrees(190), .degrees(260))
            } else if edges == .topRight {
                return (CGPoint(x: 2, y: hitSize - 2), .degrees(280), .degrees(350))
            } else if edges == .bottomRight {
                return (CGPoint(x: 3, y: 3), .degrees(10), .degrees(80))
            } else {
                return (CGPoint(x: hitSize - 3, y: 3), .degrees(100), .degrees(170))
            }
        }()

        return Path { path in
            path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        }
        .stroke(Color.white.opacity(isHovering ? 0.95 : baseOpacity), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        .frame(width: hitSize, height: hitSize)
    }
}

struct EdgeResizeHandle: NSViewRepresentable {
    let edges: ResizeEdges

    func makeNSView(context: Context) -> ResizeHandleNSView {
        ResizeHandleNSView(edges: edges)
    }

    func updateNSView(_ nsView: ResizeHandleNSView, context: Context) {
        if nsView.edges != edges {
            nsView.edges = edges
        }
        nsView.window?.invalidateCursorRects(for: nsView)
    }

    final class ResizeHandleNSView: NSView {
        var edges: ResizeEdges
        private var startPoint: NSPoint = .zero
        private var startFrame: NSRect = .zero

        init(edges: ResizeEdges) {
            self.edges = edges
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: resizeCursor)
        }

        private var resizeCursor: NSCursor {
            let isCorner = (edges.contains(.left) || edges.contains(.right)) && (edges.contains(.top) || edges.contains(.bottom))
            if isCorner {
                if #available(macOS 15.0, *) {
                    if edges == .topLeft { return .frameResize(position: .topLeft, directions: .all) }
                    if edges == .topRight { return .frameResize(position: .topRight, directions: .all) }
                    if edges == .bottomLeft { return .frameResize(position: .bottomLeft, directions: .all) }
                    return .frameResize(position: .bottomRight, directions: .all)
                }
                return .resizeLeftRight
            }
            if edges.contains(.left) || edges.contains(.right) {
                return .resizeLeftRight
            }
            return .resizeUpDown
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            startPoint = NSEvent.mouseLocation
            startFrame = window.frame
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let current = NSEvent.mouseLocation
            applyResizeDelta(
                dx: current.x - startPoint.x,
                dy: current.y - startPoint.y,
                from: startFrame,
                on: window
            )
        }

        func applyResizeDelta(dx: CGFloat, dy: CGFloat, from baseFrame: NSRect, on window: NSWindow) {
            let minW = window.minSize.width
            let minH = window.minSize.height
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

            var newFrame = baseFrame

            if edges.contains(.left) {
                let maxLeftW = baseFrame.maxX - (visible.minX + 12)
                let w = min(max(minW, baseFrame.width - dx), maxLeftW)
                newFrame.origin.x = baseFrame.maxX - w
                newFrame.size.width = w
            } else if edges.contains(.right) {
                let maxRightW = (visible.maxX - 12) - baseFrame.origin.x
                newFrame.size.width = min(max(minW, baseFrame.width + dx), maxRightW)
            }

            if edges.contains(.bottom) {
                let maxBottomH = baseFrame.maxY - (visible.minY + 12)
                let h = min(max(minH, baseFrame.height - dy), maxBottomH)
                newFrame.origin.y = baseFrame.maxY - h
                newFrame.size.height = h
            } else if edges.contains(.top) {
                let maxTopH = (visible.maxY - 12) - baseFrame.origin.y
                newFrame.size.height = min(max(minH, baseFrame.height + dy), maxTopH)
            }

            window.setFrame(newFrame, display: true)
        }
    }
}
