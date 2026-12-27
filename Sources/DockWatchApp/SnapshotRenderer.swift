import AppKit
import DockWatchCore
import SwiftUI

@MainActor
enum SnapshotRenderer {
    static func renderAll(to dirPath: String) {
        let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let liveResources = RustEngine.scan(includeSystemProcesses: false)
        let liveAI = RustEngine.localAISnapshot(from: liveResources)

        // 1. Onboarding Step 1
        renderCard(
            name: "01_onboarding.png",
            dirURL: dirURL,
            width: 500,
            height: 540
        ) {
            let vm = DockWatchViewModel()
            vm.resources = liveResources
            vm.localAI = liveAI
            return ContentView(
                vm: vm,
                onHidePanel: {},
                onToggleLaunchAtLogin: { false },
                isLaunchAtLoginEnabled: { false },
                onQuit: {},
                initialOnboarding: true
            )
            .preferredColorScheme(.dark)
        }

        // 2. Running Tab with live Mac data
        renderCard(
            name: "02_running_tab.png",
            dirURL: dirURL,
            width: 500,
            height: 560
        ) {
            let vm = DockWatchViewModel()
            vm.resources = liveResources
            vm.localAI = liveAI
            vm.activePage = .running
            return ContentView(
                vm: vm,
                onHidePanel: {},
                onToggleLaunchAtLogin: { false },
                isLaunchAtLoginEnabled: { false },
                onQuit: {},
                initialOnboarding: false
            )
            .preferredColorScheme(.dark)
        }

        // 3. Local AI Tab with live server.log metrics
        renderCard(
            name: "03_local_ai_tab.png",
            dirURL: dirURL,
            width: 500,
            height: 560
        ) {
            let vm = DockWatchViewModel()
            vm.resources = liveResources
            vm.localAI = liveAI
            vm.activePage = .localAI
            return ContentView(
                vm: vm,
                onHidePanel: {},
                onToggleLaunchAtLogin: { false },
                isLaunchAtLoginEnabled: { false },
                onQuit: {},
                initialOnboarding: false
            )
            .preferredColorScheme(.dark)
        }

        // 4. Narrow minimum width (460px) stress test
        renderCard(
            name: "04_running_narrow_460.png",
            dirURL: dirURL,
            width: 460,
            height: 560
        ) {
            let vm = DockWatchViewModel()
            vm.resources = liveResources
            vm.localAI = liveAI
            vm.activePage = .running
            return ContentView(
                vm: vm,
                onHidePanel: {},
                onToggleLaunchAtLogin: { false },
                isLaunchAtLoginEnabled: { false },
                onQuit: {},
                initialOnboarding: false
            )
            .preferredColorScheme(.dark)
        }
    }

    private static func renderCard<V: View>(
        name: String,
        dirURL: URL,
        width: CGFloat,
        height: CGFloat,
        @ViewBuilder content: () -> V
    ) {
        let totalW = width + 48
        let totalH = height + 48
        let wrapped = ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.12, blue: 0.19),
                    Color(red: 0.14, green: 0.09, blue: 0.18),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            content()
                .frame(width: width, height: height)
        }
        .frame(width: totalW, height: totalH)

        let hosting = NSHostingView(rootView: wrapped)
        hosting.sizingOptions = []
        hosting.appearance = NSAppearance(named: .darkAqua)
        let rect = NSRect(x: 0, y: 0, width: totalW, height: totalH)
        hosting.frame = rect

        // Host inside an offscreen window so AppKit-backed ScrollView, Picker, Charts & Materials render properly
        let window = NSWindow(
            contentRect: rect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        if let rep = hosting.bitmapImageRepForCachingDisplay(in: rect) {
            hosting.cacheDisplay(in: rect, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: dirURL.appendingPathComponent(name))
            }
        }
    }
}
