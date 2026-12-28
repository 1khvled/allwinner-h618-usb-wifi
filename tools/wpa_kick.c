/*
 * Minimal UNIX datagram client for Android's wpa_supplicant control socket.
 *
 * Cross-compile: aarch64-linux-gnu-gcc -static -O2 wpa_kick.c -o wpa_kick
 * Usage:         ./wpa_kick /data/local/tmp/wpa_ctrl/wlan0 "ENABLE_NETWORK 0" "SCAN" "STATUS"
 */
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

static void send_cmd(int fd, struct sockaddr_un *dst, const char *cmd) {
    char buf[2048];
    sendto(fd, cmd, strlen(cmd), 0, (struct sockaddr *)dst, sizeof(*dst));
    struct timeval tv = {2, 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    ssize_t n = recv(fd, buf, sizeof(buf) - 1, 0);
    if (n > 0) {
        buf[n] = '\0';
        printf(">>> %s:\n%s\n", cmd, buf);
    } else {
        printf(">>> %s: (no reply)\n", cmd);
    }
}

int main(int argc, char **argv) {
    const char *sock = argc > 1 ? argv[1] : "/data/local/tmp/wpa_ctrl/wlan0";
    int fd = socket(AF_UNIX, SOCK_DGRAM, 0);
    if (fd < 0) {
        perror("socket");
        return 1;
    }

    struct sockaddr_un local = {0}, dst = {0};
    local.sun_family = AF_UNIX;
    snprintf(local.sun_path, sizeof(local.sun_path), "/data/local/tmp/wpa_cli_%d", getpid());
    unlink(local.sun_path);
    bind(fd, (struct sockaddr *)&local, sizeof(local));

    dst.sun_family = AF_UNIX;
    strncpy(dst.sun_path, sock, sizeof(dst.sun_path) - 1);

    for (int i = 2; i < argc; i++) {
        send_cmd(fd, &dst, argv[i]);
    }

    unlink(local.sun_path);
    close(fd);
    return 0;
}
