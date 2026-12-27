import SwiftUI

struct OnboardingOverlayView: View {
    @Binding var isPresented: Bool
    @Binding var launchAtLogin: Bool
    let onToggleLaunchAtLogin: () -> Bool
    let onComplete: () -> Void

    @State private var step: Int = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Quick Start", systemImage: "sparkles")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.teal)
                    Spacer()
                    Text("Step \(step + 1) of 3")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Button("Skip") {
                        finishOnboarding()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }

                Divider().opacity(0.25)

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

                Divider().opacity(0.25)

                HStack {
                    if step > 0 {
                        Button("Back") {
                            step -= 1
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Spacer()
                    if step < 2 {
                        Button("Next") {
                            step += 1
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        .controlSize(.small)
                    } else {
                        Button("Show My Mac") {
                            finishOnboarding()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        .controlSize(.small)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: 400)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 22, y: 8)
            .padding(24)
        }
    }

    private var stepOneView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("1. See Everything Hiding in the Background")
                .font(.system(size: 15, weight: .bold, design: .rounded))

            Text("AI agents and dev servers often stay open quietly after you close a terminal. DockWatch puts your oldest tasks at the top so forgotten stuff stands out.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                legendRow(color: .green, title: "Active now", detail: "An app or client is talking to it right now")
                legendRow(color: .orange, title: "Orphaned / Forgotten", detail: "Parent closed — usually safe to stop")
                legendRow(color: .blue, title: "Protected Database", detail: "Asks first before stopping Postgres / Redis")
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var stepTwoView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("2. Clean Up Multiple Items in 1 Click")
                .font(.system(size: 15, weight: .bold, design: .rounded))

            Text("Check boxes next to anything you want gone and tap Stop Selected — or tap Pick Orphans to grab leftover tasks in one go.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                tipRow(icon: "pin.fill", tint: .orange, text: "Click the pin icon (or press ⌥⌘D) to float DockWatch over apps or stick it to your desktop.")
                tipRow(icon: "person.badge.clock", tint: .teal, text: "DockWatch remembers who started each server (Claude, Codex, Cursor) even after they exit.")
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var stepThreeView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("3. Live Local AI Speed & Chats")
                .font(.system(size: 15, weight: .bold, design: .rounded))

            Text("Flip to the Local AI tab anytime a model is running to watch Think Wait (TTFT), Writing Speed (tok/s), your speed graph, and Ollama chats.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Start DockWatch automatically when I log in", isOn: $launchAtLogin)
                .font(.system(size: 12, weight: .medium))
                .onChange(of: launchAtLogin) { _, _ in
                    launchAtLogin = onToggleLaunchAtLogin()
                }
                .padding(10)
                .background(Color.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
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
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 14)
            Text(text)
                .font(.system(size: 11))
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
