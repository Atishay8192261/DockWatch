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
                                onStop: { force in vm.requestStop(item, force: force) }
                            )
                        }
                    }
                    .padding(12)
                }
            }

            if !vm.selectedIDs.isEmpty {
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
                        Button {
                            vm.filterScope = scope
                        } label: {
                            Text(scope.rawValue)
                                .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    isSelected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06),
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelected ? .primary : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("Search name, port, Claude, folder...", text: $vm.searchText)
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
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                Picker("", selection: $vm.sortMode) {
                    ForEach(SortMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 112)
                .controlSize(.small)

                if vm.orphanedCount > 0 {
                    Button {
                        vm.selectAllOrphaned()
                    } label: {
                        Text("Pick Orphans")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .help("Select all orphaned or 6d+ idle background tasks")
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
            Button("Clear") {
                vm.clearSelection()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Stop \(vm.selectedIDs.count) Selected") {
                vm.requestStopSelected()
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.red.opacity(0.08))
    }
}

private struct ResourceRow: View {
    let item: TrackedResource
    let isSelected: Bool
    let isExpanded: Bool
    let onToggleSelect: () -> Void
    let onToggleExpand: () -> Void
    let onOpenURL: (URL) -> Void
    let onStop: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Button(action: onToggleSelect) {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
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

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.friendlyName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)

                        if let port = item.primaryPort {
                            Text(":\(String(port))\(item.ports.count > 1 ? " +\(item.ports.count - 1)" : "")")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }

                        if item.isProtected {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.blue)
                                .help("Protected database/service — asks confirmation before stopping")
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
                    }

                    // Human ownership + date subtitle
                    Text(secondLineText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(item.tone.color)
                            .frame(width: 6, height: 6)
                        Text("\(Formatters.shortDate(item.startDate)) • \(Formatters.ageBadge(item.startDate))")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(item.isOrphaned || item.ageDays() >= 6 ? .orange : .primary)
                    }
                    Text(Formatters.memory(item.rssBytes))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Button {
                    onStop(false)
                } label: {
                    Text("Stop")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.red.opacity(0.14), in: Capsule())
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)

                Button(action: onToggleExpand) {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                expandedDetails
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(item.isOrphaned ? Color.orange.opacity(0.32) : Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var secondLineText: String {
        var parts: [String] = []
        if item.isOrphaned {
            parts.append("Orphaned (parent closed)")
        }
        if let spawner = item.spawnedBy {
            parts.append("Started by \(spawner)")
        }
        if let client = item.lastClientApp {
            let activeAgo = item.activeClientCount > 0 ? "using now" : Formatters.ageBadge(item.lastActiveAt) + " ago"
            parts.append("Last app: \(client) (\(activeAgo))")
        }
        if !item.subtitle.isEmpty && parts.count < 2 {
            parts.append(item.subtitle)
        }
        return parts.joined(separator: " • ")
    }

    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider().opacity(0.2)
            HStack {
                Text("Started: \(Formatters.exactDate(item.startDate))")
                Spacer()
                if item.pid > 0 {
                    Text("PID \(item.pid) • PPID \(item.ppid)")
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
                Text("Folder: \(item.workingDirectory)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(item.commandLine)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack {
                Spacer()
                Button("Force Kill (SIGKILL)") {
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
