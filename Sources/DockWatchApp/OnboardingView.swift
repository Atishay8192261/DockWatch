import SwiftUI

struct OnboardingOverlayView: View {
    @Binding var isPresented: Bool
    @Binding var launchAtLogin: Bool
    let onToggleLaunchAtLogin: () -> Bool
    let onComplete: () -> Void

    @State private var step: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Welcome to DockWatch", systemImage: "sparkles")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.teal)
                Spacer()
                Text("Step \(step + 1) of 3")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Button("Skip Tour") {
                    finishOnboarding()
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            Divider().opacity(0.25)

            ScrollView {
                Group {
                    if step == 0 {
                        stepOneView
                    } else if step == 1 {
                        stepTwoView
                    } else {
                        stepThreeView
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }

            Divider().opacity(0.25)

            HStack {
                if step > 0 {
                    Button("Back") {
                        step -= 1
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
                Spacer()
                if step < 2 {
                    Button("Next") {
                        step += 1
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .controlSize(.regular)
                } else {
                    Button("Start Using DockWatch") {
                        finishOnboarding()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .controlSize(.regular)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stepOneView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("1. See Everything Hiding in the Background")
                .font(.system(size: 16, weight: .bold, design: .rounded))

            Text("AI agents and dev tools often leave servers, databases, and listeners running quietly after you close a terminal. DockWatch lists your oldest tasks at the top so forgotten apps stand out right away.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                legendRow(color: .green, title: "Active now", detail: "Another app is connected to it right now")
                legendRow(color: .orange, title: "Orphaned / Forgotten", detail: "Parent closed — usually safe to stop")
                legendRow(color: .blue, title: "Protected Database", detail: "Asks first before stopping Postgres / Redis")
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var stepTwoView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("2. Clean Up & Control Window Position")
                .font(.system(size: 16, weight: .bold, design: .rounded))

            Text("Check boxes next to anything you want gone and click Stop Selected — or click Pick Orphans to grab leftover background tasks in one go.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                tipRow(icon: "xmark.circle.fill", tint: .red, text: "Use the red (×) button to quit DockWatch, or yellow (−) to hide it cleanly to your Menu Bar.")
                tipRow(icon: "pin.fill", tint: .orange, text: "Click the pin button or press ⌥⌘D anytime to float DockWatch above apps or pin it to your Desktop wallpaper.")
                tipRow(icon: "person.badge.clock", tint: .teal, text: "Drag any edge or bottom-right corner to resize, and DockWatch remembers your layout.")
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var stepThreeView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("3. Live Local AI Speed & Chats")
                .font(.system(size: 16, weight: .bold, design: .rounded))

            Text("Switch to the Local AI tab anytime to see how many models are awake, Think Wait (TTFT), Writing Speed (tok/s), your speed graph, and Ollama chats.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Start DockWatch automatically when I log in", isOn: $launchAtLogin)
                .font(.system(size: 12.5, weight: .medium))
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
                .font(.system(size: 12, weight: .semibold))
            Text("— \(detail)")
                .font(.system(size: 11.5))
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
