#include <arpa/inet.h>
#include <libproc.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/proc_info.h>

typedef struct {
    int32_t pid;
    uint16_t local_port;
    uint16_t remote_port;
    uint8_t is_listening;
} dw_c_tcp_socket_t;

int dw_macos_list_tcp_sockets(int32_t pid, dw_c_tcp_socket_t *out_buf, int max_count) {
    if (pid <= 0 || !out_buf || max_count <= 0) {
        return 0;
    }

    int buf_size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (buf_size <= 0) {
        return 0;
    }

    struct proc_fdinfo *fds = (struct proc_fdinfo *)malloc((size_t)buf_size);
    if (!fds) {
        return 0;
    }

    int actual_bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, buf_size);
    if (actual_bytes <= 0) {
        free(fds);
        return 0;
    }

    int fd_count = actual_bytes / (int)sizeof(struct proc_fdinfo);
    int written = 0;

    for (int i = 0; i < fd_count && written < max_count; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) {
            continue;
        }
        struct socket_fdinfo sinfo;
        int sret = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &sinfo, sizeof(sinfo));
        if (sret != (int)sizeof(sinfo) || sinfo.psi.soi_kind != SOCKINFO_TCP) {
            continue;
        }

        int state = sinfo.psi.soi_proto.pri_tcp.tcpsi_state;
        if (state != TSI_S_LISTEN && state != TSI_S_ESTABLISHED) {
            continue;
        }

        struct in_sockinfo *ini = &sinfo.psi.soi_proto.pri_tcp.tcpsi_ini;
        out_buf[written].pid = pid;
        out_buf[written].local_port = (uint16_t)ntohs((uint16_t)ini->insi_lport);
        out_buf[written].remote_port = (uint16_t)ntohs((uint16_t)ini->insi_fport);
        out_buf[written].is_listening = (state == TSI_S_LISTEN) ? 1 : 0;
        written++;
    }

    free(fds);
    return written;
}
