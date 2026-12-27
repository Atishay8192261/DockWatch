import DockWatchCore
import SwiftUI

struct RunningView: View {
    @Bindable var vm: DockWatchViewModel

    var body: some View {
        VStack(spacing: 0) {
            controlsBar
            Divider().opacity(0.2)

            if vm.filteredResources.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(vm.filteredResources) { item in
                            ResourceRow(
                                item: item,
                                isSelected: vm.selectedIDs.contains(item.id),
                                isExpanded: vm.expandedIDs.contains(item.id),
                                onToggleSelect: { vm.toggleSelection(item.id) },
                                onToggleExpand: {
                                    if vm.expandedIDs.contains(item.id) {
                                        vm.expandedIDs.remove(item.id)
                                    } else {
                                        vm.expandedIDs.insert(item.id)
                                    }
                                },
                                onOpenURL: { url in vm.openInBrowser(url) },
                                onRevealFolder: { path in vm.revealInFinder(path) },
                                onCopyCommand: { cmd in vm.copyToClipboard(cmd, label: "command") },
                                onStop: { force in vm.requestStop(item, force: force) }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
                }
            }

            if let pending = vm.pendingProtectedStop {
                Divider().opacity(0.25)
                protectedConfirmBanner(pending)
            } else if !vm.selectedIDs.isEmpty {
                Divider().opacity(0.2)
                batchActionBar
            }
        }
    }

    private var controlsBar: some View {
        VStack(spacing: 7) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FilterScope.allCases) { scope in
                        let isSelected = vm.filterScope == scope
                        let cnt = vm.count(for: scope)
                        Button {
                            vm.filterScope = scope
                        } label: {
                            HStack(spacing: 4) {
                                Text(scope.rawValue)
                                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                if cnt > 0 {
                                    Text("\(cnt)")
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(scope == .needsAttention && !isSelected ? .orange : .secondary)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(
                                isSelected ? Color.teal.opacity(0.24) : Color.primary.opacity(0.065),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? .primary : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 7) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("Search name, :port, folder...", text: $vm.searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                    if !vm.searchText.isEmpty {
                        Button {
                            vm.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 8))

                Menu {
                    ForEach(SortMode.allCases) { mode in
                        Button {
                            vm.sortMode = mode
                        } label: {
                            if vm.sortMode == mode {
                                Label(mode.rawValue, systemImage: "checkmark")
                            } else {
                                Text(mode.rawValue)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(vm.sortMode.rawValue)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                if vm.attentionCount > 0 {
                    Button {
                        vm.selectAllAttention()
                    } label: {
                        Text("Select Left Behind")
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Select all left-behind or 6d+ idle background tasks")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "checkmark.seal")
                .font(.system(size: 28))
                .foregroundStyle(.teal)
            Text("Everything looks clean here")
                .font(.system(size: 13, weight: .semibold))
            Text("Nothing matching this filter is running in the background.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(24)
    }

    private var batchActionBar: some View {
        HStack(spacing: 10) {
            Text("\(vm.selectedIDs.count) selected • \(Formatters.memory(vm.selectedMemoryBytes))")
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            Button {
                vm.clearSelection()
            } label: {
                Text("Clear")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                vm.requestStopSelected()
            } label: {
                Text("Stop \(vm.selectedIDs.count) Selected")
                    .font(.system(size: 11.5, weight: .bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.red, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.red.opacity(0.09))
    }

    private func protectedConfirmBanner(_ items: [TrackedResource]) -> some View {
        let protectedItems = items.filter(\.isProtected)
        let safeItems = items.filter { !$0.isProtected }
        let names = (protectedItems.isEmpty ? items : protectedItems).map(\.friendlyName).joined(separator: ", ")

        let hasBrew = protectedItems.contains { $0.brewStopCommand != nil }
        let brewHint = hasBrew ? " Homebrew services may auto-restart unless stopped via brew." : ""

        let warningText: String
        if !protectedItems.isEmpty && !safeItems.isEmpty {
            warningText = "Selection includes protected database (\(names)) plus \(safeItems.count) regular item(s).\(brewHint)"
        } else if !protectedItems.isEmpty {
            warningText = "Protected database (\(names)). Usually keep running; stopping may interrupt active writes.\(brewHint)"
        } else {
            warningText = "Heavy active task (\(names)). Make sure no unsaved work is running before stopping."
        }

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(.blue)
                Text(warningText)
                    .font(.system(size: 11, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if let brewCmd = protectedItems.first(where: { $0.brewStopCommand != nil })?.brewStopCommand {
                    Button {
                        vm.copyToClipboard(brewCmd, label: "brew stop command")
                    } label: {
                        Text("Copy brew stop")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.22), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button {
                    vm.cancelProtectedStop()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)

                if !protectedItems.isEmpty && !safeItems.isEmpty {
                    Button {
                        vm.confirmStopSafeOnly()
                    } label: {
                        Text("Stop \(safeItems.count) Safe (Keep DB)")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.orange, in: Capsule())
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    vm.confirmStopAll()
                } label: {
                    Text(!protectedItems.isEmpty && !safeItems.isEmpty ? "Stop All" : "Stop Anyway")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.red, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.blue.opacity(0.14))
    }
}

private struct ResourceRow: View {
    let item: TrackedResource
    let isSelected: Bool
    let isExpanded: Bool
    let onToggleSelect: () -> Void
    let onToggleExpand: () -> Void
    let onOpenURL: (URL) -> Void
    let onRevealFolder: (String) -> Void
    let onCopyCommand: (String) -> Void
    let onStop: (Bool) -> Void

    @State private var isHoveringStop = false

    var body: some View {
        let attention = item.needsAttention()
        let isHeavy = item.rssBytes >= 500 * 1024 * 1024

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Button(action: onToggleSelect) {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundStyle(isSelected ? Color.teal : Color.secondary)
                }
                .buttonStyle(.plain)

                ZStack {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(item.category.tint.opacity(0.16))
                        .frame(width: 26, height: 26)
                    Image(systemName: item.category.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(item.category.tint)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.friendlyName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if attention {
                            statusPill("Left Behind", tint: .orange)
                        } else if item.isProtected {
                            statusPill("Protected DB", tint: .blue)
                        } else if item.activeClientCount > 0 {
                            statusPill("Active", tint: .green)
                        }

                        Spacer(minLength: 4)
                    }

                    // Line 2: port + Open + folder/branch + spawner/last-app (never wiped out!)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let port = item.primaryPort {
                            Text(":\(String(port))\(item.ports.count > 1 ? " +\(item.ports.count - 1)" : "")")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }

                        if let url = item.primaryURL {
                            Button {
                                onOpenURL(url)
                            } label: {
                                Label("Open", systemImage: "arrow.up.right.square")
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Color.teal.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.teal)
                            }
                            .buttonStyle(.plain)
                        }

                        Text(contextLine)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(item.tone.color)
                            .frame(width: 6, height: 6)
                        Text("\(Formatters.shortDate(item.startDate)) · \(Formatters.ageBadge(item.startDate))")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(attention ? .orange : .primary)
                            .lineLimit(1)
                    }
                    Text(Formatters.memory(item.rssBytes, isDocker: item.isDockerContainer))
                        .font(.system(size: 10.5, weight: isHeavy ? .bold : .regular, design: .monospaced))
                        .foregroundStyle(isHeavy ? .orange : .secondary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)

                Button {
                    onStop(false)
                } label: {
                    Text("Stop")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            (isHoveringStop ? Color.red.opacity(0.24) : Color.primary.opacity(0.08)),
                            in: Capsule()
                        )
                        .foregroundStyle(isHoveringStop ? .red : .secondary)
                }
                .buttonStyle(.plain)
                .onHover { isHoveringStop = $0 }

                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onToggleExpand)

            if isExpanded {
                expandedDetails
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isSelected ? Color.teal.opacity(0.11) : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(attention ? Color.orange.opacity(0.32) : Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func statusPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint)
    }

    private var contextLine: String {
        var parts: [String] = []
        if !item.subtitle.isEmpty && !item.subtitle.hasPrefix("Listening on :") {
            parts.append(item.subtitle)
        }
        if let spawner = item.spawnedBy {
            parts.append("From \(spawner)")
        }
        if let client = item.lastClientApp {
            let activeAgo = item.activeClientCount > 0 ? "using now" : "\(Formatters.ageBadge(item.lastActiveAt)) ago"
            parts.append("Last: \(client) (\(activeAgo))")
        }
        if parts.isEmpty {
            return item.category.simpleLabel
        }
        return parts.joined(separator: " • ")
    }

    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider().opacity(0.2)
            if !item.plainPurpose.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(item.isProtected ? .blue : .teal)
                        .padding(.top, 1.5)
                    Text(item.plainPurpose)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let brewCmd = item.brewStopCommand {
                HStack(spacing: 5) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.orange)
                    Text("Managed by Homebrew — macOS auto-restarts if killed directly. Run `\(brewCmd)` to disable.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange.opacity(0.95))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Text("Started: \(Formatters.exactDate(item.startDate))")
                Spacer()
                if item.pid > 0 {
                    Text("Process #\(String(item.pid))")
                        .font(.system(size: 10, design: .monospaced))
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)

            if !item.ports.isEmpty {
                Text("Open ports: \(item.ports.map { ":\(String($0))" }.joined(separator: ", "))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if !item.workingDirectory.isEmpty {
                let branchSuffix = item.gitBranch.map { " (\($0))" } ?? ""
                Text("Folder: \(item.workingDirectory)\(branchSuffix)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(item.commandLine)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack(spacing: 10) {
                if !item.workingDirectory.isEmpty {
                    Button("Reveal Folder") {
                        onRevealFolder(item.workingDirectory)
                    }
                    .font(.system(size: 10, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(.teal)
                }
                if let brewCmd = item.brewStopCommand {
                    Button("Copy brew stop") {
                        onCopyCommand(brewCmd)
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.orange)
                }
                Button("Copy Command") {
                    onCopyCommand(item.commandLine)
                }
                .font(.system(size: 10, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Spacer()
                Button("Force Stop (Immediate)") {
                    onStop(true)
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.red)
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 2)
        .padding(.leading, 22)
    }
}
