#[derive(Debug, Clone)]
pub struct TcpSocketEntry {
    pub pid: i32,
    pub local_port: u16,
    pub remote_port: u16,
    pub is_listening: bool,
}

pub fn list_tcp_sockets(pids: &[i32]) -> Vec<TcpSocketEntry> {
    #[cfg(target_os = "macos")]
    {
        macos::list_tcp_sockets(pids)
    }
    #[cfg(target_os = "linux")]
    {
        linux::list_tcp_sockets(pids)
    }
    #[cfg(target_os = "windows")]
    {
        windows::list_tcp_sockets(pids)
    }
    #[cfg(not(any(target_os = "macos", target_os = "linux", target_os = "windows")))]
    {
        let _ = pids;
        Vec::new()
    }
}

#[cfg(target_os = "macos")]
mod macos {
    use super::TcpSocketEntry;

    #[repr(C)]
    #[derive(Clone, Copy, Default)]
    struct DwCTcpSocket {
        pid: i32,
        local_port: u16,
        remote_port: u16,
        is_listening: u8,
    }

    unsafe extern "C" {
        fn dw_macos_list_tcp_sockets(pid: i32, out_buf: *mut DwCTcpSocket, max_count: i32) -> i32;
    }

    pub fn list_tcp_sockets(pids: &[i32]) -> Vec<TcpSocketEntry> {
        let mut results = Vec::new();
        let mut buf = [DwCTcpSocket::default(); 128];
        for &pid in pids {
            if pid <= 0 {
                continue;
            }
            let count = unsafe { dw_macos_list_tcp_sockets(pid, buf.as_mut_ptr(), 128) };
            if count > 0 {
                for item in &buf[..(count as usize).min(buf.len())] {
                    results.push(TcpSocketEntry {
                        pid: item.pid,
                        local_port: item.local_port,
                        remote_port: item.remote_port,
                        is_listening: item.is_listening != 0,
                    });
                }
            }
        }
        results
    }
}

#[cfg(target_os = "linux")]
mod linux {
    use super::TcpSocketEntry;
    use std::collections::HashMap;
    use std::fs;

    #[derive(Clone, Copy)]
    struct InodeSocket {
        local_port: u16,
        remote_port: u16,
        is_listening: bool,
    }

    pub fn list_tcp_sockets(pids: &[i32]) -> Vec<TcpSocketEntry> {
        let mut inodes: HashMap<u64, InodeSocket> = HashMap::new();
        parse_proc_net_tcp("/proc/net/tcp", &mut inodes);
        parse_proc_net_tcp("/proc/net/tcp6", &mut inodes);

        let mut results = Vec::new();
        if inodes.is_empty() {
            return results;
        }

        for &pid in pids {
            if pid <= 0 {
                continue;
            }
            let fd_dir = format!("/proc/{pid}/fd");
            let Ok(entries) = fs::read_dir(&fd_dir) else {
                continue;
            };
            for entry in entries.flatten() {
                let Ok(link) = fs::read_link(entry.path()) else {
                    continue;
                };
                let s = link.to_string_lossy();
                if let Some(rest) = s.strip_prefix("socket:[")
                    && let Some(ino_str) = rest.strip_suffix(']')
                    && let Ok(inode) = ino_str.parse::<u64>()
                    && let Some(sock) = inodes.get(&inode)
                {
                    results.push(TcpSocketEntry {
                        pid,
                        local_port: sock.local_port,
                        remote_port: sock.remote_port,
                        is_listening: sock.is_listening,
                    });
                }
            }
        }
        results
    }

    fn parse_proc_net_tcp(path: &str, out: &mut HashMap<u64, InodeSocket>) {
        let Ok(content) = fs::read_to_string(path) else {
            return;
        };
        for line in content.lines().skip(1) {
            let cols: Vec<&str> = line.split_whitespace().collect();
            if cols.len() < 10 {
                continue;
            }
            let st = cols[3];
            let is_listening = match st {
                "0A" => true,
                "01" => false,
                _ => continue,
            };
            let Some(local_port) = parse_hex_port(cols[1]) else {
                continue;
            };
            let remote_port = parse_hex_port(cols[2]).unwrap_or(0);
            let Ok(inode) = cols[9].parse::<u64>() else {
                continue;
            };
            out.insert(
                inode,
                InodeSocket {
                    local_port,
                    remote_port,
                    is_listening,
                },
            );
        }
    }

    fn parse_hex_port(addr_port: &str) -> Option<u16> {
        let (_, port_hex) = addr_port.split_once(':')?;
        u16::from_str_radix(port_hex, 16).ok()
    }
}

#[cfg(target_os = "windows")]
mod windows {
    use super::TcpSocketEntry;
    use std::collections::HashSet;
    use std::ffi::c_void;

    const AF_INET: u32 = 2;
    const AF_INET6: u32 = 23;
    const TCP_TABLE_OWNER_PID_ALL: u32 = 5;
    const ERROR_INSUFFICIENT_BUFFER: u32 = 122;
    const MIB_TCP_STATE_LISTEN: u32 = 2;
    const MIB_TCP_STATE_ESTAB: u32 = 5;

    #[repr(C)]
    struct MibTcpRowOwnerPid {
        dw_state: u32,
        dw_local_addr: u32,
        dw_local_port: u32,
        dw_remote_addr: u32,
        dw_remote_port: u32,
        dw_owning_pid: u32,
    }

    #[repr(C)]
    struct MibTcp6RowOwnerPid {
        uc_local_addr: [u8; 16],
        dw_local_scope_id: u32,
        dw_local_port: u32,
        uc_remote_addr: [u8; 16],
        dw_remote_scope_id: u32,
        dw_remote_port: u32,
        dw_state: u32,
        dw_owning_pid: u32,
    }

    #[link(name = "iphlpapi")]
    unsafe extern "system" {
        fn GetExtendedTcpTable(
            p_tcp_table: *mut c_void,
            pdw_size: *mut u32,
            b_order: i32,
            ul_af: u32,
            table_class: u32,
            reserved: u32,
        ) -> u32;
    }

    pub fn list_tcp_sockets(pids: &[i32]) -> Vec<TcpSocketEntry> {
        let wanted: HashSet<u32> = pids.iter().filter(|&&p| p > 0).map(|&p| p as u32).collect();
        let mut out = Vec::new();
        read_v4(&wanted, &mut out);
        read_v6(&wanted, &mut out);
        out
    }

    fn read_v4(wanted: &HashSet<u32>, out: &mut Vec<TcpSocketEntry>) {
        let mut size: u32 = 0;
        let first = unsafe {
            GetExtendedTcpTable(
                std::ptr::null_mut(),
                &mut size,
                0,
                AF_INET,
                TCP_TABLE_OWNER_PID_ALL,
                0,
            )
        };
        if first != ERROR_INSUFFICIENT_BUFFER || size < 4 {
            return;
        }
        let mut buf = vec![0u8; size as usize];
        let rc = unsafe {
            GetExtendedTcpTable(
                buf.as_mut_ptr().cast(),
                &mut size,
                0,
                AF_INET,
                TCP_TABLE_OWNER_PID_ALL,
                0,
            )
        };
        if rc != 0 {
            return;
        }
        let num = u32::from_ne_bytes(buf[0..4].try_into().unwrap_or([0; 4])) as usize;
        let row_size = std::mem::size_of::<MibTcpRowOwnerPid>();
        for i in 0..num {
            let offset = 4 + i * row_size;
            if offset + row_size > buf.len() {
                break;
            }
            let row = unsafe { std::ptr::read_unaligned(buf.as_ptr().add(offset).cast::<MibTcpRowOwnerPid>()) };
            if !wanted.contains(&row.dw_owning_pid) {
                continue;
            }
            let is_listening = match row.dw_state {
                MIB_TCP_STATE_LISTEN => true,
                MIB_TCP_STATE_ESTAB => false,
                _ => continue,
            };
            out.push(TcpSocketEntry {
                pid: row.dw_owning_pid as i32,
                local_port: u16::from_be((row.dw_local_port & 0xFFFF) as u16),
                remote_port: u16::from_be((row.dw_remote_port & 0xFFFF) as u16),
                is_listening,
            });
        }
    }

    fn read_v6(wanted: &HashSet<u32>, out: &mut Vec<TcpSocketEntry>) {
        let mut size: u32 = 0;
        let first = unsafe {
            GetExtendedTcpTable(
                std::ptr::null_mut(),
                &mut size,
                0,
                AF_INET6,
                TCP_TABLE_OWNER_PID_ALL,
                0,
            )
        };
        if first != ERROR_INSUFFICIENT_BUFFER || size < 4 {
            return;
        }
        let mut buf = vec![0u8; size as usize];
        let rc = unsafe {
            GetExtendedTcpTable(
                buf.as_mut_ptr().cast(),
                &mut size,
                0,
                AF_INET6,
                TCP_TABLE_OWNER_PID_ALL,
                0,
            )
        };
        if rc != 0 {
            return;
        }
        let num = u32::from_ne_bytes(buf[0..4].try_into().unwrap_or([0; 4])) as usize;
        let row_size = std::mem::size_of::<MibTcp6RowOwnerPid>();
        for i in 0..num {
            let offset = 4 + i * row_size;
            if offset + row_size > buf.len() {
                break;
            }
            let row = unsafe { std::ptr::read_unaligned(buf.as_ptr().add(offset).cast::<MibTcp6RowOwnerPid>()) };
            if !wanted.contains(&row.dw_owning_pid) {
                continue;
            }
            let is_listening = match row.dw_state {
                MIB_TCP_STATE_LISTEN => true,
                MIB_TCP_STATE_ESTAB => false,
                _ => continue,
            };
            out.push(TcpSocketEntry {
                pid: row.dw_owning_pid as i32,
                local_port: u16::from_be((row.dw_local_port & 0xFFFF) as u16),
                remote_port: u16::from_be((row.dw_remote_port & 0xFFFF) as u16),
                is_listening,
            });
        }
    }
}
