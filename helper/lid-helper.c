// Root-owned launchd helper. Its sole protocol is a connected Unix socket:
// a peer with the configured UID holds a lease for as long as it stays connected.
// No requests, commands or paths are accepted from the client.
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <poll.h>
#include <launch.h>
#include <fcntl.h>
#include <unistd.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>

#define MARKER "/var/db/com.grantjenks.caffeine-lid-preview.owned"
static volatile sig_atomic_t stopping = 0;
static int owned = 0;
static void stop(int sig) { (void)sig; stopping = 1; }

static int sleep_state(void) {
    // Fixed command, with no external input or substitutions.
    FILE *p = popen("/usr/sbin/ioreg -r -n IOPMrootDomain -d 1", "r");
    if (!p) return -1;
    char line[1024]; int state = -1;
    while (fgets(line, sizeof(line), p)) {
        if (strstr(line, "\"SleepDisabled\" = Yes")) state = 1;
        if (strstr(line, "\"SleepDisabled\" = No")) state = 0;
    }
    if (pclose(p) != 0) return -1;
    return state;
}

static int allowed_power(void) {
    FILE *p = popen("/usr/bin/pmset -g batt", "r");
    if (!p) return 0;
    char line[1024]; int allowed = 0;
    while (fgets(line, sizeof(line), p)) {
        if (strstr(line, "'AC Power'")) allowed = 1;
        char *percent = strchr(line, '%');
        if (percent) {
            char *start = percent;
            while (start > line && start[-1] >= '0' && start[-1] <= '9') --start;
            if (start < percent && atoi(start) > 10) allowed = 1;
        }
    }
    return pclose(p) == 0 && allowed;
}
static int set_sleep(int disabled) {
    return system(disabled ? "/usr/bin/pmset -a disablesleep 1" :
                             "/usr/bin/pmset -a disablesleep 0") == 0;
}
static int restore(void) {
    if (!owned) return 1;
    if (!set_sleep(0)) return 0;
    if (unlink(MARKER) != 0 && errno != ENOENT) return 0;
    owned = 0;
    return 1;
}
static int acquire(void) {
    int state = sleep_state();
    if (state < 0) return 0;
    if (!owned) {
        if (state != 0) return 0; // never claim another app's override
        int fd = open(MARKER, O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW, 0600);
        if (fd < 0) return 0;
        // Marker exists before touching power settings, so launchd restart
        // repairs interrupted sessions even if the helper itself is killed.
        if (fsync(fd) != 0) { close(fd); unlink(MARKER); return 0; }
        close(fd); owned = 1;
    }
    return state == 1 || set_sleep(1);
}
static int trusted_peer(int fd, uid_t allowed_uid) {
    uid_t uid; gid_t gid;
    return getpeereid(fd, &uid, &gid) == 0 && uid == allowed_uid;
}
int main(int argc, char **argv) {
    if (geteuid() != 0 || argc != 2) return 1;
    char *end = NULL; unsigned long uid = strtoul(argv[1], &end, 10);
    if (!end || *end || uid == 0 || uid > 2147483647UL) return 1;
    struct stat st;
    if (lstat(MARKER, &st) == 0) {
        if (!S_ISREG(st.st_mode) || st.st_uid != 0) return 1;
        owned = 1;
        if (!restore()) return 1;
    }
    signal(SIGTERM, stop); signal(SIGINT, stop); signal(SIGPIPE, SIG_IGN);
    int *fds = NULL; size_t count = 0;
    if (launch_activate_socket("Listener", &fds, &count) != 0 || count != 1) {
        free(fds); return 1;
    }
    int listener = fds[0]; free(fds);
    int client = -1;
    while (!stopping) {
        struct pollfd watched[2] = {{listener, POLLIN, 0}, {client, POLLIN|POLLHUP, 0}};
        int result = poll(watched, 2, 1000);
        if (result < 0 && errno != EINTR) break;
        if (stopping) break;
        if (client >= 0 && watched[1].revents) {
            // Any client data is unexpected; EOF or errors also end the lease.
            close(client); client = -1;
        }
        if (watched[0].revents & POLLIN) {
            int fd = accept(listener, NULL, NULL);
            if (fd >= 0) {
                if (client < 0 && trusted_peer(fd, (uid_t)uid)) client = fd;
                else close(fd);
            }
        }
        if (client >= 0 && allowed_power()) {
            if (!acquire()) { close(client); client = -1; if (!restore()) break; }
        } else if (!restore()) break;
    }
    if (client >= 0) close(client);
    close(listener);
    return restore() ? 0 : 1;
}
