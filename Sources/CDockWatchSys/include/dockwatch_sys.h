#ifndef DOCKWATCH_SYS_H
#define DOCKWATCH_SYS_H

#include <stdint.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t pid;
    int32_t ppid;
    uint32_t uid;
    int64_t start_epoch_sec;
    uint64_t rss_bytes;
    uint64_t cpu_total_ns;
    char name[256];
    char exec_path[1024];
    char cwd[1024];
    char cmdline[2048];
} dw_proc_info_t;

typedef struct {
    uint16_t local_port;
    uint16_t remote_port;
    uint8_t is_listening;
    uint8_t is_ipv6;
    char local_addr[64];
    char remote_addr[64];
} dw_socket_info_t;

/// Returns number of PIDs written to `out_pids` (up to `max_pids`), or -1 on error.
int dw_list_user_pids(uint32_t target_uid, int32_t *out_pids, int max_pids);

/// Populates process metadata for `pid`. Returns 0 on success, -1 on failure.
int dw_get_proc_info(int32_t pid, dw_proc_info_t *out_info);

/// Collects TCP sockets for `pid`. Returns count written (up to `max_sockets`).
int dw_list_tcp_sockets(int32_t pid, dw_socket_info_t *out_sockets, int max_sockets);

/// Sends SIGTERM (force == 0) or SIGKILL (force != 0) safely to `pid` (if owned by current UID).
/// Returns 0 on success, -1 on error.
int dw_send_signal(int32_t pid, int force);

#ifdef __cplusplus
}
#endif

#endif
