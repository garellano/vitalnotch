// Forwards one Claude Code hook event to the running app and exits.
//
// Claude Code starts this on every tool call, in every session, so it must be cheap and must
// never get in the way: plain C, no JSON parsing, short timeouts, always exit code 0.
//
// Only PermissionRequest waits for an answer. Claude Code shows its own prompt in the terminal
// at the same time, and the first answer wins. The app may reply "allow" or "deny", or just hang
// up. If it is closed or crashes the connection drops and this exits.
//
// Message: event \t parent pid \t job id \t bundle id \t body length \n body
//
// usage: vitalnotch-hook <event-name>   (hook JSON on stdin)

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

#define MAX_BODY (1024 * 1024)

static int connect_to_app(void) {
    struct sockaddr_un addr = {.sun_family = AF_UNIX};
#ifdef VITALNOTCH_TESTING
    const char *path = getenv("VITALNOTCH_SOCKET");
#else
    const char *path = NULL; // whoever owns the socket answers permission requests, so releases use one place
#endif
    const char *home = getenv("HOME");
    int n = path ? snprintf(addr.sun_path, sizeof addr.sun_path, "%s", path)
                 : snprintf(addr.sun_path, sizeof addr.sun_path,
                            "%s/Library/Application Support/VitalNotch/events.sock", home ? home : "");
    if (n < 0 || (size_t)n >= sizeof addr.sun_path) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int on = 1;
    struct timeval timeout = {.tv_usec = 200 * 1000};
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout);
    // A project can change HOME for its sessions, so make sure that this user owns the other end.
    uid_t uid;
    gid_t gid;
    if (connect(fd, (struct sockaddr *)&addr, sizeof addr) != 0 || getpeereid(fd, &uid, &gid) != 0 || uid != getuid()) {
        close(fd);
        return -1;
    }
    return fd;
}

static int send_all(int fd, const char *data, size_t length) {
    while (length > 0) {
        ssize_t sent = write(fd, data, length);
        if (sent <= 0) return -1;
        data += sent;
        length -= (size_t)sent;
    }
    return 0;
}

// The environment can come from a project. A tab or a line break in it would forge the header.
static const char *plain(const char *text) {
    if (!text) return "";
    for (const char *c = text; *c; c++)
        if ((unsigned char)*c < 0x20) return "";
    return text;
}

// The only two things this can ever say. Nothing that arrives here can allow more than one request.
static void print_decision(const char *reply, size_t length) {
    const char *decision = NULL;
    if (length == 5 && memcmp(reply, "allow", 5) == 0) decision = "{\"behavior\":\"allow\"}";
    if (length == 4 && memcmp(reply, "deny", 4) == 0)
        decision = "{\"behavior\":\"deny\",\"message\":\"The user denied this request from VitalNotch.\"}";
    if (decision) printf("{\"hookSpecificOutput\":{\"hookEventName\":\"PermissionRequest\",\"decision\":%s}}", decision);
}

int main(int argc, char **argv) {
    if (argc < 2) return 0;
    char *body = malloc(MAX_BODY);
    if (!body) return 0;

    // Read everything even if the app is closed, so Claude Code never writes to a broken pipe.
    size_t length = 0;
    int too_big = 0;
    for (;;) {
        char overflow[4096];
        int full = length == MAX_BODY;
        ssize_t got = full ? read(STDIN_FILENO, overflow, sizeof overflow)
                           : read(STDIN_FILENO, body + length, MAX_BODY - length);
        if (got <= 0) break;
        if (full) too_big = 1;
        else length += (size_t)got;
    }
    if (too_big) return 0;

    int fd = connect_to_app();
    if (fd < 0) return 0;
    const char *bundle = plain(getenv("__CFBundleIdentifier"));
    const char *job = plain(getenv("CLAUDE_JOB_DIR")); // set in background sessions, ends in the job id
    if (strrchr(job, '/')) job = strrchr(job, '/') + 1;
    char header[512];
    int n = snprintf(header, sizeof header, "%s\t%d\t%s\t%s\t%zu\n", argv[1], (int)getppid(), job, bundle, length);
    if (n > 0 && (size_t)n < sizeof header && send_all(fd, header, (size_t)n) == 0 && send_all(fd, body, length) == 0 &&
        strcmp(argv[1], "PermissionRequest") == 0) {
        char reply[16];
        size_t size = 0;
        ssize_t got;
        while (size < sizeof reply && (got = read(fd, reply + size, sizeof reply - size)) > 0) size += (size_t)got;
        print_decision(reply, size);
    }
    close(fd);
    return 0;
}
