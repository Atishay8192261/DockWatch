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

        // 4. Narrow minimum width (500px) On Top + Wallpaper/Ghost labels + Local AI badge stress test
        let narrowVM = DockWatchViewModel()
        narrowVM.resources = liveResources
        let sampleModelJSON = Data(#"{"id":"sample","name":"gpt-oss:20b","runtime":"Ollama","port":11434,"sizeBytes":12000000000,"vramBytes":12000000000}"#.utf8)
        let sampleModel = try? JSONDecoder().decode(LoadedLLMModel.self, from: sampleModelJSON)
        narrowVM.localAI = LocalAISnapshot(
            loadedModels: sampleModel.map { [$0] } ?? liveAI.loadedModels,
            recentRuns: liveAI.recentRuns,
            localChats: liveAI.localChats,
            activeStreamingTokPerSec: liveAI.activeStreamingTokPerSec,
            serverLogPath: liveAI.serverLogPath
        )
        narrowVM.isPinnedToDesktop = true
        narrowVM.isGhostFadeEnabled = true
        narrowVM.activePage = .running

        renderCard(
            name: "04_running_min_500.png",
            dirURL: dirURL,
            width: 500,
            height: 560
        ) {
            ContentView(
                vm: narrowVM,
                onHidePanel: {},
                onToggleLaunchAtLogin: { false },
                isLaunchAtLoginEnabled: { false },
                onQuit: {},
                initialOnboarding: false
            )
            .preferredColorScheme(.dark)
        }

        // 5. Floating Ghost + DB Purpose Expanded view over bright IDE mockup
        renderGhostPreview(
            name: "05_floating_ghost_demo.png",
            dirURL: dirURL,
            resources: liveResources,
            localAI: liveAI
        )
    }

    private static func renderGhostPreview(
        name: String,
        dirURL: URL,
        resources: [TrackedResource],
        localAI: LocalAISnapshot
    ) {
        let totalW: CGFloat = 580
        let totalH: CGFloat = 608
        let codeLines = [
            "import SwiftUI",
            "final class DesktopWidgetPanel: NSPanel {",
            "    func updateGhostAlpha(hovered: Bool) {",
            "        animator().alphaValue = hovered ? 1.0 : 0.26",
            "    }",
            "}",
            "struct ServerHandler: RouteController {",
            "    func handleRequest(_ req: Request) -> Response {",
            "        return Response.ok(redis.get(\"session\"))",
            "    }",
            "}",
        ]

        let vm = DockWatchViewModel()
        vm.resources = resources
        vm.localAI = localAI
        vm.isPinnedToDesktop = false
        vm.isGhostFadeEnabled = true
        vm.glassShade = .clear
        vm.filterScope = .databases
        if let db = resources.first(where: { $0.category == .database }) {
            vm.expandedIDs.insert(db.id)
        }

        let codeBg = VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<3, id: \.self) { _ in
                ForEach(Array(codeLines.enumerated()), id: \.offset) { idx, line in
                    Text("\(idx + 10)  \(line)")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.62))
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        let scene = ZStack {
            // Mock IDE / app behind Floating widget; sharp outside the panel and frosted inside
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.22, blue: 0.34), Color(red: 0.24, green: 0.18, blue: 0.30)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            codeBg
                .mask {
                    ZStack {
                        Rectangle().fill(.white)
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .frame(width: 500, height: 560)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                }
            codeBg
                .blur(radius: 8)
                .mask(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .frame(width: 500, height: 560)
                )

            ContentView(
                vm: vm,
                onHidePanel: {},
                onToggleLaunchAtLogin: { false },
                isLaunchAtLoginEnabled: { false },
                onQuit: {},
                initialOnboarding: false
            )
            .preferredColorScheme(.dark)
            .frame(width: 500, height: 560)
        }
        .frame(width: totalW, height: totalH)

        let hosting = NSHostingView(rootView: scene)
        hosting.sizingOptions = []
        hosting.appearance = NSAppearance(named: .darkAqua)
        let rect = NSRect(x: 0, y: 0, width: totalW, height: totalH)
        hosting.frame = rect

        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: rect) else { return }
        hosting.cacheDisplay(in: rect, to: rep)
        let outURL = dirURL.appendingPathComponent(name)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: outURL)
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
