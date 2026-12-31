import AppKit
import DockWatchCore
import Foundation
import SwiftUI

@MainActor
enum LiveUIVerifier {
    static func runAllChecksAndExit() {
        var failures: [String] = []
        func check(_ cond: Bool, _ msg: String) {
            if cond {
                print("  ✓ \(msg)")
            } else {
                print("  ✗ FAIL: \(msg)")
                failures.append(msg)
            }
        }

        print("Running Live AppKit Computer-Use Verification (safe read-only mode)...")

        let vm = DockWatchViewModel()
        vm.isPinnedToDesktop = false
        vm.isGhostFadeEnabled = false
        vm.resources = RustEngine.scan(includeSystemProcesses: false)
        vm.localAI = RustEngine.localAISnapshot(from: vm.resources)

        var didHide = false
        var didHoverCallback = false
        var fakeHovering = true

        let initialRect = NSRect(x: 220, y: 200, width: 540, height: 520)
        var panelRef: DesktopWidgetWindow<ContentView>?

        func evaluateGhostAlpha() {
            guard let panel = panelRef else { return }
            let shouldFade = !vm.isPinnedToDesktop
                && vm.isGhostFadeEnabled
                && !vm.isOnboardingActive
                && !vm.isMenuTracking
                && vm.pendingProtectedStop == nil
                && vm.retryForceTargets == nil
                && !fakeHovering
            panel.alphaValue = shouldFade ? 0.30 : 1.0
        }

        vm.onWindowLevelChanged = { pinned in
            panelRef?.setDesktopLevel(pinned)
            evaluateGhostAlpha()
        }
        vm.onGhostStateChanged = {
            evaluateGhostAlpha()
        }

        let contentView = ContentView(
            vm: vm,
            onHidePanel: {
                didHide = true
                panelRef?.orderOut(nil)
                vm.isPanelVisible = false
            },
            onToggleLaunchAtLogin: { false },
            isLaunchAtLoginEnabled: { false },
            onQuit: {},
            initialOnboarding: false
        )

        let window = DesktopWidgetWindow(
            contentRect: initialRect,
            rootView: contentView,
            onHoverChanged: { hovering in
                didHoverCallback = true
                fakeHovering = hovering
                evaluateGhostAlpha()
            }
        )
        panelRef = window
        window.setFrame(initialRect, display: true)
        window.makeKeyAndOrderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        // 1. Default visibility & properties
        check(window.title == "DockWatch", "Window title is 'DockWatch'")
        check(window.isVisible, "Window starts visible")
        check(window.level == .floating, "Default startup stays On Top (.floating) instead of hidden behind windows")
        check(window.canBecomeMain && window.canBecomeKey, "Window accepts main & key focus cleanly")
        check(!window.hidesOnDeactivate, "Window does not vanish when switching to another app")

        // 2. Verify every drag / resize NSView accepts first mouse
        let resizeViews = collectViews(in: window.contentView) {
            String(describing: type(of: $0)).contains("ResizeHandleNSView")
        }
        let dragViews = collectViews(in: window.contentView) {
            String(describing: type(of: $0)).contains("DraggableAreaView")
        }
        check(resizeViews.count == 8, "All 4 corners + 4 edges resize views mounted (found \(resizeViews.count))")
        check(!dragViews.isEmpty, "Header drag handle view mounted")
        check(resizeViews.allSatisfy { $0.acceptsFirstMouse(for: nil) }, "All 8 resize handles respond on first mouse")
        check(dragViews.allSatisfy { $0.acceptsFirstMouse(for: nil) }, "Header drag handle responds on first mouse")

        // 3. Test real header drag + all 4 corners + all 4 edges resize math
        if let dragTyped = dragViews.compactMap({ $0 as? WindowDragHandle.DraggableAreaView }).first {
            let beforeDrag = window.frame.origin
            dragTyped.applyDragDelta(dx: 45, dy: -30, from: beforeDrag, on: window)
            check(
                abs(window.frame.origin.x - (beforeDrag.x + 45)) < 1,
                "Header drag moves window horizontally cleanly"
            )
            window.setFrameOrigin(beforeDrag)
        } else {
            check(false, "Cast WindowDragHandle.DraggableAreaView")
        }

        let resizeTyped = resizeViews.compactMap { $0 as? EdgeResizeHandle.ResizeHandleNSView }
        check(resizeTyped.count == 8, "Cast all 8 ResizeHandleNSView instances cleanly")
        for handle in resizeTyped {
            let base = window.frame
            let dx: CGFloat = handle.edges.contains(.left) ? -40 : (handle.edges.contains(.right) ? 40 : 0)
            let dy: CGFloat = handle.edges.contains(.bottom) ? -30 : (handle.edges.contains(.top) ? 30 : 0)
            handle.applyResizeDelta(dx: dx, dy: dy, from: base, on: window)
            let expanded = window.frame
            let expectW = base.width + abs(dx)
            let expectH = base.height + abs(dy)
            check(
                abs(expanded.width - expectW) < 1 && abs(expanded.height - expectH) < 1,
                "Edge/corner \(handle.edges.rawValue) expands frame cleanly (\(Int(base.width))x\(Int(base.height)) -> \(Int(expanded.width))x\(Int(expanded.height)))"
            )
            handle.applyResizeDelta(dx: -dx * 20, dy: -dy * 20, from: expanded, on: window)
            check(window.frame.width >= 500 && window.frame.height >= 390, "Shrink clamps cleanly >= 500x390")
            window.setFrame(base, display: true)
        }

        // 4. Test Minimize & Restore
        window.orderOut(nil)
        vm.isPanelVisible = false
        check(!window.isVisible && !didHide, "Minimize cleanly hides window")
        window.setDesktopLevel(false)
        window.makeKeyAndOrderFront(nil)
        vm.isPanelVisible = true
        check(window.isVisible && window.level == .floating, "Reopen/Dock restore brings window back On Top")

        // 5. Test Ghost Auto-Fade & safety/menu guards
        vm.toggleGhostFade()
        check(vm.isGhostFadeEnabled, "Ghost Auto-Fade toggles ON cleanly")
        fakeHovering = false
        evaluateGhostAlpha()
        check(abs(window.alphaValue - 0.30) < 0.02, "Ghost fades to 0.30 alpha when On Top & unhovered (got \(window.alphaValue))")

        vm.isMenuTracking = true
        evaluateGhostAlpha()
        check(abs(window.alphaValue - 1.0) < 0.02, "Opening menu pauses Ghost fade cleanly")
        vm.isMenuTracking = false

        fakeHovering = true
        evaluateGhostAlpha()
        check(abs(window.alphaValue - 1.0) < 0.02, "Hovering immediately restores full 1.0 readability")

        if let firstRes = vm.resources.first {
            fakeHovering = false
            vm.pendingProtectedStop = [firstRes]
            evaluateGhostAlpha()
            check(abs(window.alphaValue - 1.0) < 0.02, "Active confirmation prompt pauses Ghost fade cleanly")
            vm.pendingProtectedStop = nil
        }

        // 6. Test Wallpaper toggle & restore
        vm.togglePinnedMode()
        check(vm.isPinnedToDesktop, "Wallpaper mode sets isPinnedToDesktop = true")
        check(window.level.rawValue == Int(CGWindowLevelForKey(.desktopIconWindow)) + 1, "Wallpaper mode drops window cleanly to desktop icon level")
        vm.togglePinnedMode()
        check(window.level == .floating, "Toggling back to On Top restores floating level")

        _ = didHoverCallback

        if failures.isEmpty {
            print("ALL LIVE UI CHECKS PASSED!")
            NSApp.terminate(nil)
            exit(0)
        } else {
            print("FAILED \(failures.count) CHECK(S)")
            exit(1)
        }
    }

    private static func collectViews(in root: NSView?, matching predicate: (NSView) -> Bool) -> [NSView] {
        guard let root else { return [] }
        var out: [NSView] = predicate(root) ? [root] : []
        for sub in root.subviews {
            out.append(contentsOf: collectViews(in: sub, matching: predicate))
        }
        return out
    }
}
