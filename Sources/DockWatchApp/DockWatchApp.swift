import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

@main
struct DockWatchAppEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

final class DesktopWidgetPanel<Content: View>: NSPanel {
    init(contentRect: NSRect, rootView: Content) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isMovableByWindowBackground = true
        minSize = NSSize(width: 440, height: 380)
        setDesktopLevel(true)

        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        contentView = hosting
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func setDesktopLevel(_ pinnedToDesktop: Bool) {
        if pinnedToDesktop {
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            level = NSWindow.Level(rawValue: desktopLevel)
        } else {
            level = .floating
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let viewModel = DockWatchViewModel()
    private var panel: DesktopWidgetPanel<ContentView>?
    private var statusItem: NSStatusItem?
    private var hotKeyRef: EventHotKeyRef?
    private let frameDefaultsKey = "DockWatchPanelFrame"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupPanel()
        setupStatusItem()
        setupPowerObservers()
        registerGlobalHotkey()

        viewModel.onWindowLevelChanged = { [weak self] pinned in
            self?.panel?.setDesktopLevel(pinned)
        }
        viewModel.onStatusSummaryChanged = { [weak self] total, orphans, models in
            self?.updateStatusButton(total: total, orphans: orphans, models: models)
        }

        viewModel.startMonitoring()
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel.stopMonitoring()
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
    }

    private func setupPanel() {
        let needsOnboarding = !UserDefaults.standard.bool(forKey: "DockWatchHasCompletedOnboarding")
        let initialFrame = loadSavedFrame() ?? defaultFrame()
        let rootView = ContentView(
            vm: viewModel,
            onHidePanel: { [weak self] in self?.hidePanel() },
            onToggleLaunchAtLogin: { [weak self] in self?.toggleLaunchAtLogin() ?? false },
            isLaunchAtLoginEnabled: { SMAppService.mainApp.status == .enabled },
            onQuit: { NSApp.terminate(nil) }
        )

        let created = DesktopWidgetPanel(contentRect: initialFrame, rootView: rootView)
        created.delegate = self
        // Float above windows during first launch so the user immediately sees the guided tour;
        // once completed, ContentView pins to Desktop level unless user toggles Floating.
        viewModel.isPinnedToDesktop = !needsOnboarding
        created.setDesktopLevel(!needsOnboarding)
        created.orderFrontRegardless()
        self.panel = created
        viewModel.isPanelVisible = true
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "DockWatch")
            button.imagePosition = .imageLeading
            button.title = " 0"
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            button.target = self
            button.action = #selector(handleStatusBarClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item
    }

    private func updateStatusButton(total: Int, orphans: Int, models: Int) {
        guard let button = statusItem?.button else { return }
        var title = " \(total)"
        if models > 0 {
            title += " • AI \(models)"
        } else if orphans > 0 {
            title += " • !\(orphans)"
        }
        button.title = title
    }

    @objc private func handleStatusBarClick() {
        guard let event = NSApp.currentEvent else {
            toggleSummonFloat()
            return
        }
        if event.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: viewModel.isPanelVisible ? "Hide Panel" : "Show Panel", action: #selector(toggleVisibility), keyEquivalent: "")
            menu.addItem(withTitle: viewModel.isPinnedToDesktop ? "Float Above Apps (⌥⌘D)" : "Pin to Desktop", action: #selector(togglePinMode), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit DockWatch", action: #selector(quitApp), keyEquivalent: "q")
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else {
            toggleSummonFloat()
        }
    }

    @objc private func toggleVisibility() {
        if viewModel.isPanelVisible {
            hidePanel()
        } else {
            showPanel(floating: !viewModel.isPinnedToDesktop)
        }
    }

    @objc private func togglePinMode() {
        viewModel.togglePinnedMode()
        showPanel(floating: !viewModel.isPinnedToDesktop)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func toggleSummonFloat() {
        if !viewModel.isPanelVisible {
            showPanel(floating: true)
            return
        }
        if viewModel.isPinnedToDesktop {
            viewModel.isPinnedToDesktop = false
            panel?.setDesktopLevel(false)
            panel?.orderFrontRegardless()
        } else {
            viewModel.isPinnedToDesktop = true
            panel?.setDesktopLevel(true)
        }
    }

    private func showPanel(floating: Bool) {
        viewModel.isPinnedToDesktop = !floating
        panel?.setDesktopLevel(!floating)
        panel?.orderFrontRegardless()
        viewModel.isPanelVisible = true
        Task { await viewModel.refreshNow() }
    }

    private func hidePanel() {
        panel?.orderOut(nil)
        viewModel.isPanelVisible = false
    }

    private func setupPowerObservers() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.viewModel.isScreenAsleep = true }
        }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.isScreenAsleep = false
                await self?.viewModel.refreshNow()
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

        let hotKeyID = EventHotKeyID(signature: OSType(0x44574B59), id: 1) // 'DWKY'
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
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: frameDefaultsKey)
    }

    private func loadSavedFrame() -> NSRect? {
        guard let str = UserDefaults.standard.string(forKey: frameDefaultsKey) else { return nil }
        let rect = NSRectFromString(str)
        return rect.width >= 360 && rect.height >= 320 ? rect : nil
    }

    private func defaultFrame() -> NSRect {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = 520
        let height: CGFloat = 620
        return NSRect(
            x: screen.maxX - width - 24,
            y: screen.maxY - height - 24,
            width: width,
            height: height
        )
    }
}
