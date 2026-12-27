import CDockWatchSys
import Foundation

public final class ProcessScanner: @unchecked Sendable {
    private let ledger: LedgerStore
    private let lock = NSLock()
    private var previousCPUTimeNs: [String: UInt64] = [:]

    public init(ledger: LedgerStore = LedgerStore()) {
        self.ledger = ledger
    }

    public func scan(includeSystemProcesses: Bool = false) -> [TrackedResource] {
        let uid = getuid()
        var pids = [Int32](repeating: 0, count: 4096)
        let pidCount = dw_list_user_pids(uid, &pids, Int32(pids.count))
        guard pidCount > 0 else { return [] }

        var rawByPID: [Int32: RawProcessSnapshot] = [:]
        var childrenByPID: [Int32: [Int32]] = [:]
        var portToClients: [UInt16: [String]] = [:]

        for index in 0..<Int(pidCount) {
            let pid = pids[index]
            var info = dw_proc_info_t()
            guard dw_get_proc_info(pid, &info) == 0 else { continue }

            var sockets = [dw_socket_info_t](repeating: dw_socket_info_t(), count: 128)
            let socketCount = dw_list_tcp_sockets(pid, &sockets, Int32(sockets.count))

            var listenPorts: [UInt16] = []
            var estLocal: [UInt16] = []
            var estRemote: [UInt16] = []

            if socketCount > 0 {
                for sIdx in 0..<Int(socketCount) {
                    let s = sockets[sIdx]
                    if s.is_listening != 0 {
                        if !listenPorts.contains(s.local_port) {
                            listenPorts.append(s.local_port)
                        }
                    } else {
                        estLocal.append(s.local_port)
                        estRemote.append(s.remote_port)
                    }
                }
            }

            listenPorts.sort()
            let name = cString(from: &info.name)
            let execPath = cString(from: &info.exec_path)
            let cwd = cString(from: &info.cwd)
            let cmdline = cString(from: &info.cmdline)

            let snap = RawProcessSnapshot(
                pid: pid,
                ppid: info.ppid,
                uid: info.uid,
                startDate: Date(timeIntervalSince1970: TimeInterval(info.start_epoch_sec)),
                rssBytes: info.rss_bytes,
                cpuTotalNs: info.cpu_total_ns,
                name: name,
                execPath: execPath,
                cwd: cwd,
                cmdline: cmdline,
                listeningPorts: listenPorts,
                establishedLocalPorts: estLocal,
                establishedRemotePorts: estRemote
            )
            rawByPID[pid] = snap
            childrenByPID[info.ppid, default: []].append(pid)

            if !estRemote.isEmpty {
                let appLabel = ProcessClassifier.detectAppLabel(name: name, path: execPath, cmd: cmdline)
                for port in estRemote {
                    portToClients[port, default: []].append(appLabel)
                }
            }
        }

        let now = Date()
        var results: [TrackedResource] = []

        for (pid, raw) in rawByPID {
            let ancestors = ancestorChain(for: raw, map: rawByPID)
            let gitBranch = ProcessClassifier.readGitBranch(cwd: raw.cwd)
            let classification = ProcessClassifier.classify(
                raw: raw,
                ancestorNames: ancestors.map(\.name),
                gitBranch: gitBranch
            )

            if !classification.isRelevant && !(includeSystemProcesses && !raw.listeningPorts.isEmpty) {
                continue
            }

            let spawner = ProcessClassifier.detectSpawner(ancestorChain: ancestors)
            var activeClients: [String] = []
            for port in raw.listeningPorts {
                if let peers = portToClients[port] {
                    activeClients.append(contentsOf: peers)
                }
            }
            let uniqueClients = Array(Set(activeClients)).filter { $0 != classification.friendlyName && $0 != raw.name }

            let identityKey = "pid:\(pid):\(Int64(raw.startDate.timeIntervalSince1970))"
            let cpuDelta = updateCPUDelta(key: identityKey, currentNs: raw.cpuTotalNs)
            let isBusyNow = !uniqueClients.isEmpty || cpuDelta > 25_000_000

            let ownership = ledger.recordObservation(
                identityKey: identityKey,
                observedSpawner: spawner,
                observedClientApp: uniqueClients.first,
                isActiveNow: isBusyNow,
                now: now
            )

            let descendants = collectDescendants(root: pid, childrenByPID: childrenByPID)
            let childRAM = descendants.reduce(UInt64(0)) { partial, childPID in
                partial + (rawByPID[childPID]?.rssBytes ?? 0)
            }

            let resource = TrackedResource(
                id: identityKey,
                pid: pid,
                ppid: raw.ppid,
                friendlyName: classification.friendlyName,
                subtitle: classification.subtitle,
                category: classification.category,
                ports: raw.listeningPorts,
                primaryPort: raw.listeningPorts.first,
                startDate: raw.startDate,
                rssBytes: raw.rssBytes + childRAM,
                isOrphaned: raw.ppid == 1 && !classification.isSystemProcess && classification.category != .database,
                isProtected: classification.isProtected,
                isSystemProcess: classification.isSystemProcess,
                isDockerContainer: false,
                dockerContainerID: nil,
                activeClientCount: uniqueClients.count,
                spawnedBy: ownership.spawnedBy,
                lastClientApp: ownership.lastClientApp,
                lastActiveAt: ownership.lastActiveAt,
                workingDirectory: raw.cwd,
                gitBranch: gitBranch,
                commandLine: raw.cmdline.isEmpty ? raw.execPath : raw.cmdline,
                childPIDs: descendants
            )
            results.append(resource)
        }

        results.append(contentsOf: scanRunningDockerContainersIfAlive())
        return results
    }

    private func ancestorChain(
        for start: RawProcessSnapshot,
        map: [Int32: RawProcessSnapshot]
    ) -> [(name: String, path: String, cmd: String)] {
        var chain: [(String, String, String)] = []
        var cursorPID = start.ppid
        var visited = Set<Int32>([start.pid])

        for _ in 0..<8 {
            guard cursorPID > 1, !visited.contains(cursorPID), let parent = map[cursorPID] else { break }
            visited.insert(cursorPID)
            chain.append((parent.name, parent.execPath, parent.cmdline))
            cursorPID = parent.ppid
        }
        return chain
    }

    private func collectDescendants(root: Int32, childrenByPID: [Int32: [Int32]]) -> [Int32] {
        var queue = childrenByPID[root] ?? []
        var collected: [Int32] = []
        var seen = Set<Int32>([root])

        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard !seen.contains(next) else { continue }
            seen.insert(next)
            collected.append(next)
            if let grand = childrenByPID[next] {
                queue.append(contentsOf: grand)
            }
        }
        return collected
    }

    private func updateCPUDelta(key: String, currentNs: UInt64) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        let prev = previousCPUTimeNs[key] ?? currentNs
        previousCPUTimeNs[key] = currentNs
        return currentNs >= prev ? (currentNs - prev) : 0
    }

    /// Reads Docker containers ONLY when a local Docker/OrbStack/Colima socket exists and responds quickly.
    /// Never launches Docker Desktop if stopped.
    private func scanRunningDockerContainersIfAlive() -> [TrackedResource] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let socketCandidates = [
            "/var/run/docker.sock",
            "\(home)/.docker/run/docker.sock",
            "\(home)/.orbstack/run/docker.sock",
            "\(home)/.colima/default/docker.sock"
        ]
        guard socketCandidates.contains(where: { FileManager.default.fileExists(atPath: $0) }) else {
            return []
        }

        let dockerPaths = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker"]
        guard let dockerBin = dockerPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return []
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: dockerBin)
        process.arguments = ["ps", "--format", "{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Ports}}\t{{.CreatedAt}}"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return []
        }

        let deadline = Date().addingTimeInterval(0.8)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }
        if process.isRunning {
            process.terminate()
            return []
        }
        guard process.terminationStatus == 0 else { return [] }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return [] }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z zzz"

        var containers: [TrackedResource] = []
        for line in output.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 5 else { continue }
            let cid = cols[0]
            let cname = cols[1]
            let image = cols[2]
            let portsText = cols[3]
            let createdText = cols[4]

            let parsedPorts = extractDockerPorts(portsText)
            let createdDate = formatter.date(from: createdText) ?? Date()
            let lower = "\(cname) \(image)".lowercased()
            let isDB = ["postgres", "redis", "qdrant", "chroma", "milvus", "weaviate", "mongo", "mysql", "neo4j"]
                .contains(where: { lower.contains($0) })

            containers.append(
                TrackedResource(
                    id: "docker:\(cid)",
                    pid: 0,
                    ppid: 1,
                    friendlyName: "Docker: \(cname)",
                    subtitle: "Container (\(image))",
                    category: isDB ? .database : .server,
                    ports: parsedPorts,
                    primaryPort: parsedPorts.first,
                    startDate: createdDate,
                    rssBytes: 0,
                    isOrphaned: false,
                    isProtected: isDB,
                    isSystemProcess: false,
                    isDockerContainer: true,
                    dockerContainerID: cid,
                    activeClientCount: 0,
                    spawnedBy: "Docker",
                    lastClientApp: nil,
                    lastActiveAt: createdDate,
                    workingDirectory: "",
                    gitBranch: nil,
                    commandLine: "docker run \(image)",
                    childPIDs: []
                )
            )
        }
        return containers
    }

    private func extractDockerPorts(_ raw: String) -> [UInt16] {
        var ports: [UInt16] = []
        for segment in raw.split(separator: ",") {
            if let arrow = segment.range(of: "->"),
               let colon = segment[..<arrow.lowerBound].lastIndex(of: ":") {
                let portSlice = segment[segment.index(after: colon)..<arrow.lowerBound]
                if let p = UInt16(portSlice.trimmingCharacters(in: .whitespaces)), !ports.contains(p) {
                    ports.append(p)
                }
            }
        }
        return ports.sorted()
    }

    private func cString<T>(from tuplePtr: UnsafePointer<T>) -> String {
        tuplePtr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { ptr in
            String(cString: ptr)
        }
    }
}
