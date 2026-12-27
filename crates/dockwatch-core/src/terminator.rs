use crate::models::{TerminationResult, TrackedResource};
use std::process::Command;

#[cfg(not(unix))]
use sysinfo::{Pid, ProcessRefreshKind, ProcessesToUpdate, Signal, System};

pub fn stop(resource: &TrackedResource, force: bool) -> TerminationResult {
    if resource.is_docker_container
        && let Some(ref cid) = resource.docker_container_id
    {
        return stop_docker_container(&resource.id, cid);
    }

    if resource.pid <= 1 {
        return TerminationResult {
            resource_id: resource.id.clone(),
            succeeded: false,
            message: "Invalid process ID".to_string(),
        };
    }

    // Stop child workers first so they don't get orphaned
    for &child_pid in resource.child_pids.iter().rev() {
        let _ = send_os_signal(child_pid, force);
    }

    match send_os_signal(resource.pid, force) {
        Ok(()) => TerminationResult {
            resource_id: resource.id.clone(),
            succeeded: true,
            message: if force {
                format!("Force stopped {}", resource.friendly_name)
            } else {
                format!("Sent clean stop signal to {}", resource.friendly_name)
            },
        },
        Err(err) => TerminationResult {
            resource_id: resource.id.clone(),
            succeeded: false,
            message: format!("Could not stop {}: {err}", resource.friendly_name),
        },
    }
}

pub fn stop_batch(resources: &[TrackedResource], force: bool) -> Vec<TerminationResult> {
    resources.iter().map(|r| stop(r, force)).collect()
}

fn send_os_signal(pid: i32, force: bool) -> Result<(), String> {
    if pid <= 1 {
        return Err("Refusing to signal PID <= 1".to_string());
    }

    #[cfg(unix)]
    {
        let sig = if force { libc::SIGKILL } else { libc::SIGTERM };
        let rc = unsafe { libc::kill(pid as libc::pid_t, sig) };
        if rc == 0 {
            return Ok(());
        }
        return Err(std::io::Error::last_os_error().to_string());
    }

    #[cfg(not(unix))]
    {
        let mut sys = System::new().map_err(|e| e.to_string())?;
        let target = Pid::from_u32(pid as u32);
        sys.refresh_processes_specifics(
            ProcessesToUpdate::Some(&[target]),
            true,
            ProcessRefreshKind::nothing(),
        );
        let Some(proc_ref) = sys.process(target) else {
            return Err("Process already exited".to_string());
        };
        let sig = if force { Signal::Kill } else { Signal::Term };
        if proc_ref.kill_with(sig).unwrap_or(false) || proc_ref.kill() {
            Ok(())
        } else {
            Err("Failed to terminate process".to_string())
        }
    }
}

fn stop_docker_container(resource_id: &str, container_id: &str) -> TerminationResult {
    match Command::new("docker").args(["stop", container_id]).output() {
        Ok(out) if out.status.success() => TerminationResult {
            resource_id: resource_id.to_string(),
            succeeded: true,
            message: format!("Stopped container {container_id}"),
        },
        Ok(out) => TerminationResult {
            resource_id: resource_id.to_string(),
            succeeded: false,
            message: format!(
                "Failed to stop container {container_id}: {}",
                String::from_utf8_lossy(&out.stderr).trim()
            ),
        },
        Err(err) => TerminationResult {
            resource_id: resource_id.to_string(),
            succeeded: false,
            message: err.to_string(),
        },
    }
}
