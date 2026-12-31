import DockWatchCore
import SwiftUI

struct OnboardingOverlayView: View {
    @Bindable var vm: DockWatchViewModel
    @Binding var isPresented: Bool
    @Binding var launchAtLogin: Bool
    let onToggleLaunchAtLogin: () -> Bool
    let onComplete: () -> Void

    @State private var step: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Welcome to DockWatch", systemImage: "sparkles")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.teal)
                Spacer()
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { idx in
                        Circle()
                            .fill(idx == step ? Color.teal : Color.primary.opacity(0.22))
                            .frame(width: 6, height: 6)
                    }
                }
                Button("Skip Tour") {
                    finishOnboarding()
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
            }

            Divider().opacity(0.22)

            Group {
                if step == 0 {
                    stepOneView
                } else if step == 1 {
                    stepTwoView
                } else {
                    stepThreeView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider().opacity(0.22)

            HStack {
                if step > 0 {
                    Button {
                        step -= 1
                    } label: {
                        Text("Back")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button {
                    if step < 2 {
                        step += 1
                    } else {
                        finishOnboarding()
                    }
                } label: {
                    Text(step < 2 ? "Next" : "Start Using DockWatch")
                        .font(.system(size: 12.5, weight: .bold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Color.teal, in: Capsule())
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stepOneView: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("1. See Everything Hiding on Your Mac")
                .font(.system(size: 16, weight: .bold, design: .rounded))

            Text("AI agents and dev servers often stay alive silently after you close a terminal. DockWatch spots them automatically:")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !vm.resources.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg")
                        .foregroundStyle(.teal)
                    Text("Live scan: \(vm.resources.count) background items (\(Formatters.memory(vm.totalMemoryBytes))) • \(vm.attentionCount) look idle or left behind")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.teal.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
            }

            // Visual annotated row anatomy
            VStack(alignment: .leading, spacing: 6) {
                Text("HOW TO READ EVERY ROW")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                HStack {
                    Image(systemName: "square")
                        .foregroundStyle(.secondary)
                    Text("Node Worker")
                        .font(.system(size: 12, weight: .bold))
                    Text("Left Behind")
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.20), in: Capsule())
                        .foregroundStyle(.orange)
                    Spacer()
                    Text("Nov 19 · 37d  18 MB")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Text("clients/cli (main) • Started by Claude Code")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 22)
            }
            .padding(10)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 7) {
                legendRow(color: .green, title: "Active", detail: "Busy or recently started in an open terminal")
                legendRow(color: .orange, title: "Left Behind", detail: "Original terminal exited or untouched 6+ days")
                legendRow(color: .blue, title: "Protected DB", detail: "Asks first before stopping Postgres / Redis")
            }
            .padding(10)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var stepTwoView: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("2. Clean Up & Control Your Panel")
                .font(.system(size: 16, weight: .bold, design: .rounded))

            Text("Check boxes next to forgotten apps and click Stop Selected — or click Select Left Behind to pick leftover background tasks in one go.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 9) {
                tipRow(icon: "xmark.circle.fill", tint: .red, text: "Red (×) quits DockWatch (⌘Q); Yellow (−) minimizes to your Dock & Menu Bar (click Dock, ⌘Tab, or ⌥⌘D to reopen).")
                tipRow(icon: "eye.fill", tint: .purple, text: "Starts On Top in clear glass so it won't vanish behind apps. Toggle Wallpaper to pin behind windows, or Ghost to fade see-through until hovered.")
                tipRow(icon: "arrow.up.left.and.arrow.down.right", tint: .teal, text: "Drag anywhere on the top bar to move, or drag any edge or corner cleanly to resize.")
                tipRow(icon: "shield.lefthalf.filled", tint: .blue, text: "Click any row to see what it's for (including Homebrew services). Protected DBs ask first before stopping.")
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var stepThreeView: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("3. Watch Local AI Speed & Chats")
                .font(.system(size: 16, weight: .bold, design: .rounded))

            Text("Open the Local AI tab anytime to see loaded models, Think Wait (TTFT), Writing Speed (tok/s), your speed graph, and Ollama chats — with zero API keys.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                tipRow(icon: "brain.head.profile", tint: .purple, text: "1-click Sleep unloads awake Ollama models from GPU/RAM immediately.")
                tipRow(icon: "chart.xyaxis.line", tint: .green, text: "Reads your local Ollama logs directly — never slows down inference or sits in front of your ports.")
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            Toggle("Start DockWatch automatically when I log in", isOn: $launchAtLogin)
                .font(.system(size: 12.5, weight: .semibold))
                .onChange(of: launchAtLogin) { _, _ in
                    launchAtLogin = onToggleLaunchAtLogin()
                }
                .padding(12)
                .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func legendRow(color: Color, title: String, detail: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
            Text("— \(detail)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func tipRow(icon: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: "DockWatchHasCompletedOnboarding")
        isPresented = false
        onComplete()
    }
}
