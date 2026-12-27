import CDockWatchSys
import Foundation

public struct TerminationResult: Sendable {
    public let resourceID: String
    public let succeeded: Bool
    public let message: String
}

public enum ProcessTerminator {
    public static func stop(resource: TrackedResource, force: Bool = false) -> TerminationResult {
        if resource.isDockerContainer, let cid = resource.dockerContainerID {
            return stopDockerContainer(resourceID: resource.id, containerID: cid)
        }

        guard resource.pid > 1 else {
            return TerminationResult(resourceID: resource.id, succeeded: false, message: "Invalid process ID")
        }

        // Stop child workers first so they don't get orphaned to PPID 1
        for childPID in resource.childPIDs.reversed() {
            _ = dw_send_signal(childPID, force ? 1 : 0)
        }

        let rc = dw_send_signal(resource.pid, force ? 1 : 0)
        if rc == 0 {
            return TerminationResult(
                resourceID: resource.id,
                succeeded: true,
                message: force ? "Force stopped \(resource.friendlyName)" : "Sent clean stop signal to \(resource.friendlyName)"
            )
        } else {
            let errText = String(cString: strerror(errno))
            return TerminationResult(
                resourceID: resource.id,
                succeeded: false,
                message: "Could not stop \(resource.friendlyName): \(errText)"
            )
        }
    }

    public static func stopBatch(resources: [TrackedResource], force: Bool = false) -> [TerminationResult] {
        resources.map { stop(resource: $0, force: force) }
    }

    private static func stopDockerContainer(resourceID: String, containerID: String) -> TerminationResult {
        let dockerPaths = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker"]
        guard let dockerBin = dockerPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return TerminationResult(resourceID: resourceID, succeeded: false, message: "Docker CLI not found")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: dockerBin)
        process.arguments = ["stop", containerID]
        do {
            try process.run()
            process.waitUntilExit()
            let ok = process.terminationStatus == 0
            return TerminationResult(
                resourceID: resourceID,
                succeeded: ok,
                message: ok ? "Stopped container \(containerID)" : "Failed to stop container \(containerID)"
            )
        } catch {
            return TerminationResult(resourceID: resourceID, succeeded: false, message: error.localizedDescription)
        }
    }
}
