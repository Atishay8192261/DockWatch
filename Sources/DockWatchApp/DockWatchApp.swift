import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

@main
struct DockWatchAppEntry {
    static func main() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-previews"), idx + 1 < args.count {
            let outDir = args[idx + 1]
            let _ = NSApplication.shared
            MainActor.assumeIsolated {
                SnapshotRenderer.renderAll(to: outDir)
            }
            return
        }

        if args.contains("--verify-ui") {
            let _ = NSApplication.shared
            MainActor.assumeIsolated {
                LiveUIVerifier.runAllChecksAndExit()
            }
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

final class DesktopWidgetWindow<Content: View>: NSWindow {
    private let hostingView: NSHostingView<Content>
    private let hoverContainer: HoverTrackingView

    init(contentRect: NSRect, rootView: Content, onHoverChanged: @escaping (Bool) -> Void) {
        self.hostingView = NSHostingView(rootView: rootView)
        self.hostingView.sizingOptions = []
        self.hoverContainer = HoverTrackingView(frame: NSRect(origin: .zero, size: contentRect.size))
        self.hoverContainer.onHoverChanged = onHoverChanged

        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )

        title = "DockWatch"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        minSize = NSSize(width: 500, height: 390)
        setMaxBoundsToScreen()
        setDesktopLevel(false)

        hostingView.frame = hoverContainer.bounds
        hostingView.autoresizingMask = [.width, .height]
        hoverContainer.autoresizingMask = [.width, .height]
        hoverContainer.addSubview(hostingView)
        contentView = hoverContainer
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func setMaxBoundsToScreen() {
        if let screen = NSScreen.main?.visibleFrame {
            maxSize = NSSize(width: max(500, screen.width - 40), height: max(400, screen.height - 40))
        }
    }

    func setDesktopLevel(_ pinnedToDesktop: Bool) {
        if pinnedToDesktop {
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            level = NSWindow.Level(rawValue: desktopLevel)
            collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        } else {
            level = .floating
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
    }
}

final class HoverTrackingView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let viewModel = DockWatchViewModel()
    private var panel: DesktopWidgetWindow<ContentView>?
    private var statusItem: NSStatusItem?
    private var hotKeyRef: EventHotKeyRef?
    private let frameDefaultsKey = "DockWatchPanelFrame_v3"
    private var isMouseInsidePanel = false
    private var summaryLine = "0 running"

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyActivationPolicy(hideDockIcon: viewModel.hideDockIcon)
        setupMainMenu()
        setupPanel()
        setupStatusItem()
        setupObservers()
        registerGlobalHotkey()

        viewModel.onWindowLevelChanged = { [weak self] pinned in
            self?.panel?.setDesktopLevel(pinned)
            self?.updateGhostAlpha()
        }
        viewModel.onGhostStateChanged = { [weak self] in
            self?.updateGhostAlpha()
        }
        viewModel.onDockVisibilityChanged = { [weak self] hidden in
            self?.applyActivationPolicy(hideDockIcon: hidden)
            if !hidden {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        viewModel.onStatusSummaryChanged = { [weak self] total, attention, models in
            self?.updateStatusButton(total: total, attention: attention, models: models)
        }

        viewModel.startMonitoring()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        restorePanelOnTop()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel.stopMonitoring()
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
    }

    private func applyActivationPolicy(hideDockIcon: Bool) {
        NSApp.setActivationPolicy(hideDockIcon ? .accessory : .regular)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "DockWatch")
        appMenu.addItem(withTitle: "Bring DockWatch to Front", action: #selector(bringToFrontMenuAction), keyEquivalent: "0")
        appMenu.addItem(withTitle: "Minimize to Tray", action: #selector(minimizeMenuAction), keyEquivalent: "m")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit DockWatch", action: #selector(quitApp), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupPanel() {
        let needsOnboarding = !UserDefaults.standard.bool(forKey: "DockWatchHasCompletedOnboarding")
        let initialFrame = clampToScreen(loadSavedFrame() ?? defaultFrame())
        let rootView = ContentView(
            vm: viewModel,
            onHidePanel: { [weak self] in self?.hidePanel() },
            onToggleLaunchAtLogin: { [weak self] in self?.toggleLaunchAtLogin() ?? false },
            isLaunchAtLoginEnabled: { SMAppService.mainApp.status == .enabled },
            onQuit: { NSApp.terminate(nil) }
        )

        let created = DesktopWidgetWindow(
            contentRect: initialFrame,
            rootView: rootView,
            onHoverChanged: { [weak self] hovering in
                Task { @MainActor in
                    self?.isMouseInsidePanel = hovering
                    self?.updateGhostAlpha()
                }
            }
        )
        created.delegate = self

        // Never drop behind apps on initial launch or before onboarding is complete
        let startPinned = !needsOnboarding && viewModel.isPinnedToDesktop
        viewModel.isPinnedToDesktop = startPinned
        created.setDesktopLevel(startPinned)
        created.setFrame(initialFrame, display: true)
        self.panel = created
        viewModel.isPanelVisible = true

        if !startPinned {
            created.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            created.orderFrontRegardless()
        }
        updateGhostAlpha()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "DockWatch")
            button.toolTip = "DockWatch (Click to bring on top • Right-click for menu)"
            button.target = self
            button.action = #selector(handleStatusBarClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item
    }

    private func updateStatusButton(total: Int, attention: Int, models: Int) {
        summaryLine = "\(total) running • \(attention) left behind • \(models) AI awake"
        statusItem?.button?.toolTip = "DockWatch: \(summaryLine) (Click to show • ⌥⌘D)"
    }

    @objc private func handleStatusBarClick() {
        guard let event = NSApp.currentEvent else {
            restorePanelOnTop()
            return
        }
        if event.type == .rightMouseUp {
            let menu = NSMenu()
            let header = NSMenuItem(title: summaryLine, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(.separator())
            menu.addItem(withTitle: viewModel.isPanelVisible ? "Minimize to Tray" : "Show DockWatch On Top", action: #selector(toggleVisibility), keyEquivalent: "")
            menu.addItem(withTitle: viewModel.isPinnedToDesktop ? "Float On Top (⌥⌘D)" : "Pin to Wallpaper Behind Apps", action: #selector(togglePinMode), keyEquivalent: "")
            let ghostItem = NSMenuItem(
                title: "Ghost Mode (Fade Until Hovered)",
                action: #selector(toggleGhostMenu),
                keyEquivalent: ""
            )
            ghostItem.state = viewModel.isGhostFadeEnabled ? .on : .off
            menu.addItem(ghostItem)
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit DockWatch", action: #selector(quitApp), keyEquivalent: "q")
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else {
            restorePanelOnTop()
        }
    }

    @objc private func bringToFrontMenuAction() {
        restorePanelOnTop()
    }

    @objc private func minimizeMenuAction() {
        hidePanel()
    }

    @objc private func toggleGhostMenu() {
        viewModel.toggleGhostFade()
    }

    @objc private func toggleVisibility() {
        if viewModel.isPanelVisible {
            hidePanel()
        } else {
            showPanel(floating: true)
        }
    }

    @objc private func togglePinMode() {
        viewModel.togglePinnedMode()
        showPanel(floating: !viewModel.isPinnedToDesktop)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func restorePanelOnTop() {
        showPanel(floating: true)
    }

    private func toggleSummonFloat() {
        if !viewModel.isPanelVisible {
            showPanel(floating: true)
            return
        }
        viewModel.togglePinnedMode()
        if !viewModel.isPinnedToDesktop {
            panel?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func showPanel(floating: Bool) {
        viewModel.isPinnedToDesktop = !floating
        UserDefaults.standard.set(!floating, forKey: "DockWatchPinnedToDesktop")
        panel?.setDesktopLevel(!floating)
        if let frame = panel?.frame {
            panel?.setFrame(clampToScreen(frame), display: true)
        }
        if floating {
            panel?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            panel?.orderFrontRegardless()
        }
        viewModel.isPanelVisible = true
        updateGhostAlpha()
        Task { await viewModel.refreshNow() }
    }

    private func hidePanel() {
        panel?.orderOut(nil)
        viewModel.isPanelVisible = false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        updateGhostAlpha()
    }

    func windowDidResignKey(_ notification: Notification) {
        updateGhostAlpha()
    }

    private func updateGhostAlpha() {
        guard let panel else { return }
        let pointerInside = isMouseInsidePanel || NSPointInRect(NSEvent.mouseLocation, panel.frame)
        let typingInSearch = panel.isKeyWindow && (panel.firstResponder is NSTextView)
        let shouldFade = !viewModel.isPinnedToDesktop
            && viewModel.isGhostFadeEnabled
            && !viewModel.isOnboardingActive
            && !viewModel.isMenuTracking
            && viewModel.pendingProtectedStop == nil
            && viewModel.retryForceTargets == nil
            && !pointerInside
            && !typingInSearch

        let targetAlpha: CGFloat = shouldFade ? 0.30 : 1.0
        if abs(panel.alphaValue - targetAlpha) < 0.01 { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = shouldFade ? 0.22 : 0.12
            panel.animator().alphaValue = targetAlpha
        }
    }

    private func setupObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.viewModel.isScreenAsleep = true }
        }
        wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.isScreenAsleep = false
                await self?.viewModel.refreshNow()
            }
        }

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.isMenuTracking = true
                self?.updateGhostAlpha()
            }
        }
        nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.isMenuTracking = false
                self?.updateGhostAlpha()
            }
        }
    }

    private func registerGlobalHotkey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in delegate.toggleSummonFloat() }
                return noErr
            },
            1,
            &spec,
            selfPtr,
            nil
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x44574B59), id: 1)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_D),
            UInt32(optionKey | cmdKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    private func toggleLaunchAtLogin() -> Bool {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                return false
            } else {
                try SMAppService.mainApp.register()
                return true
            }
        } catch {
            return SMAppService.mainApp.status == .enabled
        }
    }

    func windowDidMove(_ notification: Notification) {
        saveFrame()
    }

    func windowDidResize(_ notification: Notification) {
        saveFrame()
    }

    private func saveFrame() {
        guard let frame = panel?.frame else { return }
        UserDefaults.standard.set(NSStringFromRect(clampToScreen(frame)), forKey: frameDefaultsKey)
    }

    private func loadSavedFrame() -> NSRect? {
        guard let str = UserDefaults.standard.string(forKey: frameDefaultsKey) else { return nil }
        let rect = NSRectFromString(str)
        return rect.width >= 500 && rect.height >= 390 ? rect : nil
    }

    private func defaultFrame() -> NSRect {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width: CGFloat = min(540, screen.width - 40)
        let height: CGFloat = min(590, screen.height - 60)
        return NSRect(
            x: screen.maxX - width - 20,
            y: screen.maxY - height - 20,
            width: width,
            height: height
        )
    }

    private func clampToScreen(_ rect: NSRect) -> NSRect {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let maxW = max(500, screen.width - 24)
        let maxH = max(390, screen.height - 24)
        let w = min(max(500, rect.width), maxW)
        let h = min(max(390, rect.height), maxH)
        let x = min(max(screen.minX + 12, rect.origin.x), screen.maxX - w - 12)
        let y = min(max(screen.minY + 12, rect.origin.y), screen.maxY - h - 12)
        return NSRect(x: x, y: y, width: w, height: h)
    }
}
