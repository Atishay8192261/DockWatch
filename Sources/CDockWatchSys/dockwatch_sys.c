#include "dockwatch_sys.h"

#include <arpa/inet.h>
#include <errno.h>
#include <libproc.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>
#include <unistd.h>

int dw_list_user_pids(uint32_t target_uid, int32_t *out_pids, int max_pids) {
    if (!out_pids || max_pids <= 0) {
        return -1;
    }

    int byte_count = proc_listallpids(NULL, 0);
    if (byte_count <= 0) {
        return 0;
    }

    int capacity = byte_count + 128;
    int32_t *all_pids = (int32_t *)calloc((size_t)capacity, sizeof(int32_t));
    if (!all_pids) {
        return -1;
    }

    int actual_bytes = proc_listallpids(all_pids, capacity * (int)sizeof(int32_t));
    if (actual_bytes <= 0) {
        free(all_pids);
        return 0;
    }

    int count = actual_bytes / (int)sizeof(int32_t);
    int written = 0;
    for (int i = 0; i < count && written < max_pids; i++) {
        int32_t pid = all_pids[i];
        if (pid <= 0) {
            continue;
        }
        struct proc_bsdshortinfo short_info;
        int ret = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &short_info, sizeof(short_info));
        if (ret == (int)sizeof(short_info) && short_info.pbsi_uid == target_uid) {
            out_pids[written++] = pid;
        }
    }

    free(all_pids);
    return written;
}

static void dw_read_cmdline(int32_t pid, char *out_buf, size_t out_cap) {
    if (!out_buf || out_cap == 0) {
        return;
    }
    out_buf[0] = '\0';

    int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size == 0) {
        return;
    }
    if (size > 65536) {
        size = 65536;
    }

    char *raw = (char *)malloc(size);
    if (!raw) {
        return;
    }
    if (sysctl(mib, 3, raw, &size, NULL, 0) != 0 || size < sizeof(int)) {
        free(raw);
        return;
    }

    int argc = 0;
    memcpy(&argc, raw, sizeof(int));
    if (argc <= 0 || argc > 512) {
        free(raw);
        return;
    }

    size_t pos = sizeof(int);
    // Skip exec_path and trailing NUL padding
    while (pos < size && raw[pos] != '\0') pos++;
    while (pos < size && raw[pos] == '\0') pos++;

    size_t out_pos = 0;
    int arg_index = 0;
    while (pos < size && arg_index < argc && out_pos + 2 < out_cap) {
        const char *arg = raw + pos;
        size_t len = strnlen(arg, size - pos);
        if (len == 0) {
            pos++;
            continue;
        }
        if (arg_index > 0 && out_pos + 1 < out_cap) {
            out_buf[out_pos++] = ' ';
        }
        size_t copy_len = len;
        if (out_pos + copy_len >= out_cap) {
            copy_len = out_cap - out_pos - 1;
        }
        memcpy(out_buf + out_pos, arg, copy_len);
        out_pos += copy_len;
        pos += len + 1;
        arg_index++;
    }
    out_buf[out_pos] = '\0';
    free(raw);
}

int dw_get_proc_info(int32_t pid, dw_proc_info_t *out_info) {
    if (!out_info || pid <= 0) {
        return -1;
    }
    memset(out_info, 0, sizeof(*out_info));

    struct proc_bsdinfo bsd;
    int ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd));
    if (ret != (int)sizeof(bsd)) {
        return -1;
    }

    out_info->pid = pid;
    out_info->ppid = (int32_t)bsd.pbi_ppid;
    out_info->uid = bsd.pbi_uid;
    out_info->start_epoch_sec = (int64_t)bsd.pbi_start_tvsec;

    if (bsd.pbi_name[0] != '\0') {
        strlcpy(out_info->name, bsd.pbi_name, sizeof(out_info->name));
    } else {
        strlcpy(out_info->name, bsd.pbi_comm, sizeof(out_info->name));
    }

    struct proc_taskinfo task;
    if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, sizeof(task)) == (int)sizeof(task)) {
        out_info->rss_bytes = task.pti_resident_size;
        out_info->cpu_total_ns = task.pti_total_user + task.pti_total_system;
    }

    proc_pidpath(pid, out_info->exec_path, sizeof(out_info->exec_path));

    struct proc_vnodepathinfo vnode;
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnode, sizeof(vnode)) == (int)sizeof(vnode)) {
        strlcpy(out_info->cwd, vnode.pvi_cdir.vip_path, sizeof(out_info->cwd));
    }

    dw_read_cmdline(pid, out_info->cmdline, sizeof(out_info->cmdline));
    return 0;
}

int dw_list_tcp_sockets(int32_t pid, dw_socket_info_t *out_sockets, int max_sockets) {
    if (!out_sockets || max_sockets <= 0 || pid <= 0) {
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

    for (int i = 0; i < fd_count && written < max_sockets; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) {
            continue;
        }
        struct socket_fdinfo sinfo;
        int sret = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &sinfo, sizeof(sinfo));
        if (sret != (int)sizeof(sinfo)) {
            continue;
        }
        if (sinfo.psi.soi_kind != SOCKINFO_TCP) {
            continue;
        }

        struct in_sockinfo *ini = &sinfo.psi.soi_proto.pri_tcp.tcpsi_ini;
        int state = sinfo.psi.soi_proto.pri_tcp.tcpsi_state;
        if (state != TSI_S_LISTEN && state != TSI_S_ESTABLISHED) {
            continue;
        }

        dw_socket_info_t item;
        memset(&item, 0, sizeof(item));
        item.local_port = (uint16_t)ntohs((uint16_t)ini->insi_lport);
        item.remote_port = (uint16_t)ntohs((uint16_t)ini->insi_fport);
        item.is_listening = (state == TSI_S_LISTEN) ? 1 : 0;

        if (ini->insi_vflag & INI_IPV4) {
            item.is_ipv6 = 0;
            inet_ntop(AF_INET, &ini->insi_laddr.ina_46.i46a_addr4, item.local_addr, sizeof(item.local_addr));
            inet_ntop(AF_INET, &ini->insi_faddr.ina_46.i46a_addr4, item.remote_addr, sizeof(item.remote_addr));
        } else if (ini->insi_vflag & INI_IPV6) {
            item.is_ipv6 = 1;
            inet_ntop(AF_INET6, &ini->insi_laddr.ina_6, item.local_addr, sizeof(item.local_addr));
            inet_ntop(AF_INET6, &ini->insi_faddr.ina_6, item.remote_addr, sizeof(item.remote_addr));
        }

        out_sockets[written++] = item;
    }

    free(fds);
    return written;
}

int dw_send_signal(int32_t pid, int force) {
    if (pid <= 1) {
        return -1;
    }
    struct proc_bsdshortinfo short_info;
    if (proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &short_info, sizeof(short_info)) != (int)sizeof(short_info)) {
        return -1;
    }
    if (short_info.pbsi_uid != getuid()) {
        errno = EPERM;
        return -1;
    }
    int sig = force ? SIGKILL : SIGTERM;
    return kill(pid, sig);
}
