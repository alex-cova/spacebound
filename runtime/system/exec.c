// Programs that a Java program starts: the native methods of ProcessImpl.
//

#include "internal/common.h"
#include "internal/core.h"
#include "internal/gc.h"
#include "internal/object.h"
#include <fcntl.h>
#include <signal.h>
#include <sys/stat.h>
#include <pwd.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif

extern char **environ;

#include <sys/syscall.h>
#include <sys/wait.h>

enum { EXEC_FAIL = 3, EXEC_NOT_A_CHILD = -2 };

typedef struct {
    int in, out, err;    // of the new program
    int fail;            // gets the number of an error
    int joined;          // whether errors go to its output
    const char *directory;
    char **paths;        // where the program can be, in order
    char **arguments;    // with room for one before the first
    char **environment;
} exec_plan_t;

static void exec_move(int from, int to) {
    if (from != to) {
        while (dup2(from, to) < 0 && errno == EINTR) {
        }
        close(from);
    }
}

static void exec_close_from(int first) {
#ifdef SYS_close_range
    if (syscall(SYS_close_range, first, ~0U, 0) == 0) {
        return;
    }
#endif
    int limit = getdtablesize();
    for (int fd = first; fd < limit; fd++) {
        close(fd);
    }
}

// Runs in the new process, which has only this thread. It may call nothing
// that takes a lock.
__attribute__((noreturn)) static void exec_child(exec_plan_t *plan) {
    exec_move(plan->in, STDIN_FILENO);
    exec_move(plan->out, STDOUT_FILENO);
    if (plan->joined) {
        dup2(STDOUT_FILENO, STDERR_FILENO);
    } else {
        exec_move(plan->err, STDERR_FILENO);
    }
    exec_move(plan->fail, EXEC_FAIL);
    exec_close_from(EXEC_FAIL + 1);
    fcntl(EXEC_FAIL, F_SETFD, FD_CLOEXEC);
    int error = 0;
    if (plan->directory && chdir(plan->directory) < 0) {
        error = errno;
    } else {
        signal(SIGPIPE, SIG_DFL);
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        int denied = 0;
        for (char **path = plan->paths; *path; path++) {
            execve(*path, plan->arguments + 1, plan->environment);
            if (errno == ENOEXEC) {
                // A script without a first line that names its shell.
                char *first = plan->arguments[1];
                plan->arguments[0] = "/bin/sh";
                plan->arguments[1] = *path;
                execve("/bin/sh", plan->arguments, plan->environment);
                plan->arguments[1] = first;
            }
            error = errno;
            denied |= error == EACCES;
            if (error != EACCES && error != ENOENT && error != ENOTDIR && error != ELOOP && error != ESTALE
                && error != ENODEV && error != ETIMEDOUT)
            {
                break;
            }
        }
        error = denied && error != EACCES ? EACCES : error;
    }
    while (write(EXEC_FAIL, &error, sizeof error) < 0 && errno == EINTR) {
    }
    _exit(-1);
}

static void *exec_allocate(size_t size) {
    void *memory = calloc(1, size);
    if (!memory) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    return memory;
}

// The texts of a block, each with a zero at its end, after `room` empty places.
static char **exec_texts(const char *block, int count, int room) {
    char **texts = exec_allocate(((size_t)count + (size_t)room + 1) * sizeof *texts);
    for (int i = 0; i < count; i++) {
        texts[room + i] = (char *)block;
        block += strlen(block) + 1;
    }
    return texts;
}

// The places of a program, and the texts of all of them in the same memory.
static char **exec_paths(const char *program) {
    const char *all = strchr(program, '/') ? "" : getenv("PATH");
    all = all ? all : "/usr/bin:/bin";
    size_t count = 1;
    for (const char *c = all; *c; c++) {
        count += *c == ':';
    }
    char **paths = exec_allocate((count + 1) * sizeof *paths + strlen(all) + count * (strlen(program) + 3));
    char *text = (char *)(paths + count + 1);
    for (size_t i = 0; i < count; i++) {
        size_t length = strcspn(all, ":");
        paths[i] = text;
        if (strchr(program, '/')) {
            strcpy(text, program);
            break;
        }
        // An empty place is the current directory.
        text += sprintf(text, "%.*s%s%s", length ? (int)length : 1, length ? all : ".",
                        length && all[length - 1] == '/' ? "" : "/", program)
            + 1;
        all += length + (all[length] == ':');
    }
    return paths;
}

static void exec_close(int fd) {
    if (fd >= 0) {
        close(fd);
    }
}

static void exec_throw(int error, const char *what) {
    char message[256];
    if (sb_java_release.exec_says_error_equals) {
        snprintf(message, sizeof message, "error=%d, %s", error, strerror(error));
    } else {
        snprintf(message, sizeof message, "%s, error: %d (%s) ", what, error, strerror(error));
    }
    spacebound_throw_builtin("java/io/IOException", message);
}

static const char *exec_bytes(void *array) { return array ? (const char *)ARRAY_DATA(array) : NULL; }

// `descriptors` holds what the program gets as its input, output and errors,
// or -1 for a pipe. Then it gets the other ends of the pipes.
int spacebound_process_start_program(
    void *receiver, int mode, void *helper, void *program, void *arguments, int argument_count, void *environment,
    int environment_count, void *directory, void *descriptors, int joined) {
    (void)receiver;
    (void)mode;
    (void)helper;
    int32_t *fds = (int32_t *)ARRAY_DATA(descriptors);
    int pipes[4][2] = {{-1, -1}, {-1, -1}, {-1, -1}, {-1, -1}};
    for (int i = 0; i < 4; i++) {
        if ((i == 3 || fds[i] == -1) && !(i == 2 && joined) && pipe(pipes[i]) < 0) {
            int error = errno;
            for (int k = 0; k < i; k++) {
                exec_close(pipes[k][0]);
                exec_close(pipes[k][1]);
            }
            exec_throw(error, "Bad file descriptor");
            return -1;
        }
        // Another program that starts at the same time must not keep them open.
        for (int end = 0; end < 2 && pipes[i][end] >= 0; end++) {
            fcntl(pipes[i][end], F_SETFD, FD_CLOEXEC);
        }
    }
    exec_plan_t plan = {
        .in = fds[0] == -1 ? pipes[0][0] : fds[0],
        .out = fds[1] == -1 ? pipes[1][1] : fds[1],
        .err = fds[2] == -1 ? pipes[2][1] : fds[2],
        .fail = pipes[3][1],
        .joined = joined,
        .directory = exec_bytes(directory),
        .paths = exec_paths(exec_bytes(program)),
        .arguments = exec_texts(exec_bytes(arguments), argument_count, 2),
        .environment = environment ? exec_texts(exec_bytes(environment), environment_count, 0) : environ,
    };
    plan.arguments[1] = (char *)exec_bytes(program);

    // No handler of this program may run in the new one.
    sigset_t every, before;
    sigfillset(&every);
    pthread_sigmask(SIG_SETMASK, &every, &before);
    pid_t pid = fork();
    if (pid == 0) {
        exec_child(&plan);
    }
    int error = errno;
    pthread_sigmask(SIG_SETMASK, &before, NULL);
    free(plan.paths);
    free(plan.arguments);
    if (environment) {
        free(plan.environment);
    }
    exec_close(pipes[0][0]);
    exec_close(pipes[1][1]);
    exec_close(pipes[2][1]);
    exec_close(pipes[3][1]);
    int failed = pid < 0;
    if (!failed) {
        ssize_t got;
        while ((got = read(pipes[3][0], &error, sizeof error)) < 0 && errno == EINTR) {
        }
        failed = got > 0;
        while (failed && waitpid(pid, NULL, 0) < 0 && errno == EINTR) {
        }
    }
    exec_close(pipes[3][0]);
    if (failed) {
        exec_close(pipes[0][1]);
        exec_close(pipes[1][0]);
        exec_close(pipes[2][0]);
        exec_throw(error, pid < 0 ? "fork failed" : "Exec failed");
        return -1;
    }
    fds[0] = pipes[0][1];
    fds[1] = pipes[1][0];
    fds[2] = pipes[2][0];
    return pid;
}

int spacebound_process_wait(long long pid, int reap) {
    siginfo_t info;
    memset(&info, 0, sizeof info);
    int status = 0;
    int failure = 0;
    sb_gc_enter_safe();
    while (reap ? waitpid((pid_t)pid, &status, 0) < 0 : waitid(P_PID, (id_t)pid, &info, WEXITED | WNOWAIT) < 0) {
        if (errno != EINTR) {
            failure = errno;
            break;
        }
    }
    sb_gc_leave_safe();
    if (failure) {
        return failure == ECHILD ? EXEC_NOT_A_CHILD : -1;
    }
    if (reap) {
        return WIFEXITED(status) ? WEXITSTATUS(status) : WIFSIGNALED(status) ? 0x80 + WTERMSIG(status) : status;
    }
    return info.si_code == CLD_EXITED ? info.si_status : 0x80 + info.si_status;
}

// The end of the name in an entry of the environment. A name can start with "=".
static const char *exec_name_end(const char *entry) { return *entry ? strchr(entry + 1, '=') : NULL; }

// The names and values of the environment, in turn.
void *spacebound_process_environment(void) {
    int count = 0;
    for (char **entry = environ; *entry; entry++) {
        count += exec_name_end(*entry) != NULL;
    }
    void *all = spacebound_new_objarray(spacebound_array_class("[B"), 2 * count);
    int at = 0;
    for (char **entry = environ; all && *entry; entry++) {
        const char *equals = exec_name_end(*entry);
        if (!equals || at >= 2 * count) {
            continue;
        }
        const char *parts[] = {*entry, equals + 1};
        int lengths[] = {(int)(equals - *entry), (int)strlen(equals + 1)};
        for (int part = 0; part < 2; part++) {
            void *bytes = spacebound_new_primitive_array('B', lengths[part]);
            if (!bytes) {
                return NULL;
            }
            memcpy(ARRAY_DATA(bytes), parts[part], (size_t)lengths[part]);
            ((void **)ARRAY_DATA(all))[at++] = bytes;
        }
    }
    return all;
}

#if defined(__APPLE__)
#include <TargetConditionals.h>
#include <mach/mach_time.h>
#if !TARGET_OS_IPHONE
#include <libproc.h>
#endif
#endif

// The processor time of a process in nanoseconds, or -1. The JDK for macOS
// only tells that of the program itself.
long long spacebound_process_time(long long pid) {
#if defined(__APPLE__) && TARGET_OS_IPHONE
    (void)pid;
    return -1;
#elif defined(__APPLE__)
    struct proc_taskinfo task;
    if (pid != getpid() || proc_pidinfo((int)pid, PROC_PIDTASKINFO, 0, &task, sizeof task) != (int)sizeof task) {
        return -1;
    }
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    return (long long)((task.pti_total_user + task.pti_total_system) * base.numer / base.denom);
#else
    char path[64], text[1024];
    snprintf(path, sizeof path, "/proc/%lld/stat", pid);
    FILE *file = fopen(path, "r");
    if (!file) {
        return -1;
    }
    size_t length = fread(text, 1, sizeof text - 1, file);
    fclose(file);
    text[length] = 0;
    const char *after = strrchr(text, ')');
    unsigned long long user = 0, system = 0;
    if (!after
        || sscanf(after + 1, " %*c %*d %*d %*d %*d %*d %*u %*u %*u %*u %*u %llu %llu", &user, &system) != 2)
    {
        return -1;
    }
    return (long long)((user + system) * (1000000000ULL / (unsigned long long)sysconf(_SC_CLK_TCK)));
#endif
}

// The arguments of a process, each with a zero at its end, and their count. The
// caller frees them.
static char *exec_arguments(long long pid, char *command, size_t room, int *count) {
    size_t length = 0;
    char *all = NULL;
    *count = 0;
    command[0] = 0;
#if defined(__APPLE__) && TARGET_OS_IPHONE
    (void)pid;
    (void)room;
    return NULL;
#elif defined(__APPLE__)
    int limit = 0;
    size_t size = sizeof limit;
    if (sysctl((int[]){CTL_KERN, KERN_ARGMAX}, 2, &limit, &size, NULL, 0) != 0) {
        return NULL;
    }
    length = (size_t)limit;
    char *raw = exec_allocate(length + 1);
    if (sysctl((int[]){CTL_KERN, KERN_PROCARGS2, (int)pid}, 3, raw, &length, NULL, 0) != 0 || length < sizeof(int)) {
        free(raw);
        return NULL;
    }
    // A count, the path of the program, zeros, and the arguments.
    memcpy(count, raw, sizeof(int));
    const char *at = raw + sizeof(int), *end = raw + length;
    snprintf(command, room, "%s", at);
    at += strlen(at);
    while (at < end && !*at) {
        at++;
    }
    all = exec_allocate((size_t)(end - at) + 1);
    memcpy(all, at, (size_t)(end - at));
    free(raw);
#else
    char path[64];
    snprintf(path, sizeof path, "/proc/%lld/exe", pid);
    ssize_t named = readlink(path, command, room - 1);
    command[named > 0 ? named : 0] = 0;
    snprintf(path, sizeof path, "/proc/%lld/cmdline", pid);
    FILE *file = fopen(path, "r");
    for (size_t got = 1; file && got > 0; length += got) {
        char *more = realloc(all, length + 4097);
        if (!more) {
            break;
        }
        all = more;
        got = fread(all + length, 1, 4096, file);
        all[length + got] = 0;
    }
    if (file) {
        fclose(file);
    }
    for (size_t i = 0; i < length; i++) {
        *count += all[i] == 0;
    }
#endif
    return all;
}

void *spacebound_process_texts(long long pid) {
    uid_t owner;
#if defined(__APPLE__) && TARGET_OS_IPHONE
    (void)pid;
    return NULL;
#elif defined(__APPLE__)
    struct proc_bsdshortinfo known;
    if (proc_pidinfo((int)pid, PROC_PIDT_SHORTBSDINFO, 0, &known, sizeof known) != (int)sizeof known) {
        return NULL;
    }
    owner = known.pbsi_uid;
#else
    char path[64];
    struct stat known;
    snprintf(path, sizeof path, "/proc/%lld", pid);
    if (stat(path, &known) != 0) {
        return NULL;
    }
    owner = known.st_uid;
#endif
    char command[4096], buffer[4096], number[24];
    int count = 0;
    char *arguments = exec_arguments(pid, command, sizeof command, &count);
    void *texts = spacebound_new_objarray(&spacebound_String_class, count > 0 ? 2 + count : 2);
    if (texts) {
        struct passwd entry, *found = NULL;
        getpwuid_r(owner, &entry, buffer, sizeof buffer, &found);
        snprintf(number, sizeof number, "%u", (unsigned)owner);
        const char *user = found ? found->pw_name : number;
        void **slots = (void **)ARRAY_DATA(texts);
        slots[0] = spacebound_new_string(user, (int)strlen(user));
        if (command[0]) {
            slots[1] = spacebound_new_string(command, (int)strlen(command));
        }
        const char *at = arguments;
        for (int i = 0; i < count; i++, at += strlen(at) + 1) {
            slots[2 + i] = spacebound_new_string(at, (int)strlen(at));
        }
    }
    free(arguments);
    return texts;
}
