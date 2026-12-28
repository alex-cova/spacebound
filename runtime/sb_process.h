// Stack traces as objects, processes and what java.lang.management asks.
// Included by spacebound_runtime.c.

// Texts that outlive the strings they come from. Each is kept once.
static const char *keep_text(void *string) {
    typedef struct kept {
        struct kept *next;
        char text[];
    } kept_t;
    static kept_t *table[256];
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    if (!string) {
        return NULL;
    }
    const string_t *s = string;
    unsigned hash = 0;
    for (int i = 0; i < s->len; i++) {
        hash = hash * 31 + (unsigned char)s->data[i];
    }
    pthread_mutex_lock(&lock);
    kept_t *k = table[hash % 256];
    while (k && strcmp(k->text, s->data) != 0) {
        k = k->next;
    }
    if (!k) {
        k = malloc(sizeof *k + (size_t)s->len + 1);
        if (!k) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        memcpy(k->text, s->data, (size_t)s->len + 1);
        k->next = table[hash % 256];
        table[hash % 256] = k;
    }
    pthread_mutex_unlock(&lock);
    return k->text;
}

int spacebound_trace_length(void *error) {
    const trace_entry_t *trace = NULL;
    size_t count = 0;
    fill_trace_now(error, 0);
    lookup_exception_trace(error, &trace, &count);
    return (int)count;
}

// The runtime keeps the innermost frame last.
static call_place_t trace_frame(void *error, int frame) {
    const trace_entry_t *trace = NULL;
    size_t count = 0;
    lookup_exception_trace(error, &trace, &count);
    return place_of(&trace[count - 1 - (size_t)frame]);
}

void *spacebound_trace_text(void *error, int frame, int part) {
    call_place_t entry = trace_frame(error, frame);
    const char *text = part == 0 ? entry.cls : part == 1 ? entry.method : entry.file;
    if (!text) {
        return NULL;
    }
    size_t length = strlen(text);
    if (part != 0) {
        return spacebound_new_string(text, (int)length);
    }
    char *dotted = strdup(text);
    for (char *p = dotted; *p; p++) {
        if (*p == '/') {
            *p = '.';
        }
    }
    void *name = spacebound_new_string(dotted, (int)length);
    free(dotted);
    return name;
}

int spacebound_trace_line(void *error, int frame) {
    int line = trace_frame(error, frame).line;
    return line > 0 || line == -2 ? line : -1;
}

// A place that a program made up, kept as `keep_text` keeps its texts.
static const call_place_t *keep_place(call_place_t place) {
    typedef struct kept_place {
        call_place_t place;
        struct kept_place *next;
    } kept_place_t;
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    static kept_place_t *table[256];
    size_t hash = (((uintptr_t)place.cls ^ (uintptr_t)place.method * 31) >> 4) + (size_t)place.line;
    pthread_mutex_lock(&lock);
    kept_place_t *k = table[hash % 256];
    while (k && (k->place.cls != place.cls || k->place.method != place.method || k->place.file != place.file
               || k->place.line != place.line)) {
        k = k->next;
    }
    if (!k) {
        k = malloc(sizeof *k);
        if (!k) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        k->place = place;
        k->next = table[hash % 256];
        table[hash % 256] = k;
    }
    pthread_mutex_unlock(&lock);
    return &k->place;
}

void spacebound_trace_set(void *error, void *texts, void *lines) {
    int count = ((array_header_t *)lines)->length;
    trace_entry_t *trace = calloc((size_t)count + 1, sizeof(trace_entry_t));
    for (int i = 0; i < count; i++) {
        trace[count - 1 - i].given = keep_place((call_place_t){
            .cls = keep_text(objarray_get(texts, 3 * i)),
            .method = keep_text(objarray_get(texts, 3 * i + 1)),
            .file = keep_text(objarray_get(texts, 3 * i + 2)),
            .line = ((int32_t *)ARRAY_DATA(lines))[i],
        });
    }
    remember_exception_trace_mode(error, trace, (size_t)count, 1);
    free(trace);
}

void spacebound_throw_missing_native(const char *signature) {
    spacebound_throw_builtin("java/lang/UnsatisfiedLinkError", signature);
}

typedef struct {
    int parent;
    int zombie;
    long long started; // in milliseconds, or 0 if not known
    long long age;     // in milliseconds
} process_t;

static long long clock_millis(clockid_t clock) {
    struct timespec now;
    clock_gettime(clock, &now);
    return now.tv_sec * 1000LL + now.tv_nsec / 1000000;
}

static int read_process(long long pid, process_t *process) {
#ifdef __APPLE__
    struct kinfo_proc info;
    size_t size = sizeof info;
    int name[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, (int)pid};
    if (sysctl(name, 4, &info, &size, NULL, 0) != 0 || size == 0) {
        return 0;
    }
    process->parent = info.kp_eproc.e_ppid;
    process->zombie = info.kp_proc.p_stat == SZOMB;
    process->started =
        info.kp_proc.p_starttime.tv_sec * 1000LL + info.kp_proc.p_starttime.tv_usec / 1000;
    process->age = clock_millis(CLOCK_REALTIME) - process->started;
    return 1;
#else
    char path[64], text[1024];
    snprintf(path, sizeof path, "/proc/%lld/stat", pid);
    FILE *file = fopen(path, "r");
    if (!file) {
        return 0;
    }
    size_t length = fread(text, 1, sizeof text - 1, file);
    fclose(file);
    text[length] = 0;
    // The name of the program is in parentheses, and can hold any character.
    const char *after = strrchr(text, ')');
    char state = 0;
    unsigned long long ticks = 0;
    if (!after
        || sscanf(
               after + 1, " %c %d %*d %*d %*d %*d %*u %*u %*u %*u %*u %*u %*u %*d %*d %*d %*d %*d %*d %llu", &state,
               &process->parent, &ticks)
            != 3)
    {
        return 0;
    }
    process->zombie = state == 'Z' || state == 'X';
    static long long booted;
    if (!booted) {
        FILE *system = fopen("/proc/stat", "r");
        char line[256];
        while (system && fgets(line, sizeof line, system)) {
            if (sscanf(line, "btime %lld", &booted) == 1) {
                break;
            }
        }
        if (system) {
            fclose(system);
        }
    }
    long long after_boot = (long long)(ticks * 1000 / (unsigned long long)sysconf(_SC_CLK_TCK));
    // The system tells the second in which it started, and no more.
    process->started = booted * 1000 + after_boot;
    process->age = clock_millis(CLOCK_BOOTTIME) - after_boot;
    return 1;
#endif
}

long long spacebound_process_current(void) { return getpid(); }

int spacebound_process_id(void *receiver) {
    (void)receiver;
    return getpid();
}

// When a running process started, 0 if that is not known, and -1 if it does
// not run.
long long spacebound_process_start(long long pid) {
    process_t process;
    if (!read_process(pid, &process) || process.zombie) {
        return -1;
    }
    return process.started;
}

// Another process can get the number of one that ended.
static int is_same_process(const process_t *process, long long started) {
    return started == 0 || process->started == 0 || process->started == started;
}

long long spacebound_process_parent(long long pid, long long started) {
    if (pid == getpid()) {
        return getppid();
    }
    process_t process;
    if (!read_process(pid, &process) || !is_same_process(&process, started)) {
        return -1;
    }
    return process.parent;
}

// All processes, or the children of one, as many as the arrays hold. Returns how
// many there are, or -1. The arrays of parents and start times can be null.
int spacebound_process_list(long long of, void *pids, void *parents, void *starts) {
    if (!pids) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    int room = array_length_of(pids), count = 0;
    if ((parents && array_length_of(parents) != room)
        || (starts && array_length_of(starts) != room))
    {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "array sizes not equal");
        return -1;
    }
#ifdef __APPLE__
    int name[] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
    size_t size = 0;
    if (sysctl(name, 3, NULL, &size, NULL, 0) != 0) {
        return -1;
    }
    // More can have started since.
    size += size / 4 + sizeof(struct kinfo_proc);
    struct kinfo_proc *all = malloc(size);
    if (!all || sysctl(name, 3, all, &size, NULL, 0) != 0) {
        free(all);
        return -1;
    }
    for (size_t i = 0; i < size / sizeof *all; i++) {
        long long pid = all[i].kp_proc.p_pid;
#else
    DIR *all = opendir("/proc");
    if (!all) {
        return -1;
    }
    for (struct dirent *entry; (entry = readdir(all));) {
        long long pid = atoll(entry->d_name);
#endif
        process_t process;
        if (pid <= 0 || !read_process(pid, &process) || (of && process.parent != of)) {
            continue;
        }
        if (count < room) {
            ((long long *)ARRAY_DATA(pids))[count] = pid;
            if (parents) {
                ((long long *)ARRAY_DATA(parents))[count] = process.parent;
            }
            if (starts) {
                ((long long *)ARRAY_DATA(starts))[count] = process.started;
            }
        }
        count++;
    }
#ifdef __APPLE__
    free(all);
#else
    closedir(all);
#endif
    return count;
}

int spacebound_process_signal(long long pid, long long started, int force) {
    process_t process;
    if (!read_process(pid, &process) || !is_same_process(&process, started)) {
        return 0;
    }
    return kill((pid_t)pid, force ? SIGKILL : SIGTERM) == 0;
}

// The version of the management interface, not of the JVM.
void *spacebound_management_version(void) { return LITERAL("4.0"); }

long long spacebound_management_start(void *receiver) {
    (void)receiver;
    static _Atomic long long started;
    long long known = atomic_load(&started);
    process_t process;
    if (!known && read_process(getpid(), &process)
        && atomic_compare_exchange_strong(&started, &known, clock_millis(CLOCK_REALTIME) - process.age))
    {
        known = atomic_load(&started);
    }
    return known;
}

int spacebound_management_on(void *receiver) {
    (void)receiver;
    return 1;
}

long long spacebound_management_uptime(void *receiver) {
    return clock_millis(CLOCK_REALTIME) - spacebound_management_start(receiver);
}

int spacebound_management_processors(void *receiver) { return spacebound_runtime_available_processors(receiver); }

#ifdef __APPLE__
#include <mach/mach.h>
#endif

// The nanoseconds of processor time that a thread has had, or only those in the
// program and not in the system. -1 if it does not run.
long long spacebound_management_cpu_time(void *thread, int user) {
    spacebound_thread_obj_t *t = thread;
    int is_main = t == &spacebound_main_thread;
    long long time = -1;
    // The system forgets a thread only after it has finished.
    pthread_mutex_lock(&t->sleep_mu);
    if ((t->started || is_main) && !t->finished) {
        pthread_t id = t == spacebound_thread_self() ? pthread_self() : t->pthread;
#ifdef __APPLE__
        thread_basic_info_data_t info;
        mach_msg_type_number_t size = THREAD_BASIC_INFO_COUNT;
        if (thread_info(pthread_mach_thread_np(id), THREAD_BASIC_INFO, (thread_info_t)&info, &size) == KERN_SUCCESS) {
            time_value_t spent = info.user_time;
            if (!user) {
                time_value_add(&spent, &info.system_time);
            }
            time = spent.seconds * 1000000000LL + spent.microseconds * 1000LL;
        }
#else
        clockid_t clock;
        struct timespec spent;
        if (!user) {
            if (pthread_getcpuclockid(id, &clock) == 0 && clock_gettime(clock, &spent) == 0) {
                time = spent.tv_sec * 1000000000LL + spent.tv_nsec;
            }
        } else {
            char path[64];
            char text[1024];
            snprintf(path, sizeof path, "/proc/self/task/%d/stat", is_main ? getpid() : t->task);
            FILE *file = fopen(path, "r");
            size_t length = file ? fread(text, 1, sizeof text - 1, file) : 0;
            if (file) {
                fclose(file);
            }
            text[length] = 0;
            // The name is in parentheses, and can have some itself.
            char *rest = strrchr(text, ')');
            unsigned long long ticks;
            if (rest && sscanf(rest + 1, " %*c %*d %*d %*d %*d %*d %*u %*u %*u %*u %*u %llu", &ticks) == 1) {
                time = (long long)(ticks * (1000000000ULL / (unsigned long long)sysconf(_SC_CLK_TCK)));
            }
        }
#endif
    }
    pthread_mutex_unlock(&t->sleep_mu);
    return time;
}

// sun.management.VMManagementImpl.
static long long thread_count_of(const int *count) {
    pthread_mutex_lock(&thread_counts.mu);
    long long value = count ? *count : thread_counts.all;
    pthread_mutex_unlock(&thread_counts.mu);
    return value;
}

int spacebound_management_live_threads(void *self) {
    (void)self;
    return (int)thread_count_of(&thread_counts.live);
}

int spacebound_management_daemons(void *self) {
    (void)self;
    return (int)thread_count_of(&thread_counts.daemons);
}

int spacebound_management_peak_threads(void *self) {
    (void)self;
    return (int)thread_count_of(&thread_counts.peak);
}

long long spacebound_management_all_threads(void *self) {
    (void)self;
    return thread_count_of(NULL);
}

void spacebound_management_reset_peak(void) {
    pthread_mutex_lock(&thread_counts.mu);
    thread_counts.peak = thread_counts.live;
    pthread_mutex_unlock(&thread_counts.mu);
}

int spacebound_management_off(void *self) {
    (void)self;
    return 0;
}

long long spacebound_management_classes(void *self) {
    (void)self;
    long long count = 0;
    for (int b = 0; b < CLASS_BUCKETS; b++) {
        for (reg_t *each = registry[b]; each; each = each->next) {
            count++;
        }
    }
    return count;
}

long long spacebound_management_unloaded(void *self) {
    (void)self;
    return 0;
}

// The heap is not divided into pools with managers.
static void *management_none(const char *name) {
    spacebound_class_t *type = lookup(name);
    return spacebound_new_objarray(type ? type : &spacebound_Object_class, 0);
}

void *spacebound_management_no_options(void *self) {
    (void)self;
    return management_none("java/lang/String");
}

void *spacebound_management_no_pools(void) { return management_none("java/lang/management/MemoryPoolMXBean"); }
void *spacebound_management_no_managers(void) { return management_none("java/lang/management/MemoryManagerMXBean"); }

// jdk.internal.misc.Signal.

static int signal_pipe[2] = {-1, -1};

void spacebound_signal_open(void) {
    if (pipe(signal_pipe) != 0) {
        fprintf(stderr, "spacebound: cannot wait for signals: %s\n", strerror(errno));
        exit(1);
    }
    for (int i = 0; i < 2; i++) {
        fcntl(signal_pipe[i], F_SETFD, FD_CLOEXEC);
    }
    fcntl(signal_pipe[1], F_SETFL, O_NONBLOCK);
}

static void pass_signal(int number) {
    int error = errno;
    unsigned char byte = (unsigned char)number;
    if (write(signal_pipe[1], &byte, 1) < 0) {
        // The thread that reads has many of them to do already.
    }
    errno = error;
}

int spacebound_signal_await(void) {
    unsigned char byte = 0;
    sb_gc_enter_safe();
    while (read(signal_pipe[0], &byte, 1) != 1) {
    }
    sb_gc_leave_safe();
    return byte;
}

int spacebound_signal_number(void *name) {
    static const struct {
        const char *name;
        int number;
    } known[] = {
        {"HUP", SIGHUP}, {"INT", SIGINT}, {"QUIT", SIGQUIT}, {"ILL", SIGILL}, {"TRAP", SIGTRAP}, {"ABRT", SIGABRT},
        {"FPE", SIGFPE}, {"KILL", SIGKILL}, {"BUS", SIGBUS}, {"SEGV", SIGSEGV}, {"SYS", SIGSYS}, {"PIPE", SIGPIPE},
        {"ALRM", SIGALRM}, {"TERM", SIGTERM}, {"URG", SIGURG}, {"STOP", SIGSTOP}, {"TSTP", SIGTSTP},
        {"CONT", SIGCONT}, {"CHLD", SIGCHLD}, {"TTIN", SIGTTIN}, {"TTOU", SIGTTOU}, {"IO", SIGIO},
        {"XCPU", SIGXCPU}, {"XFSZ", SIGXFSZ}, {"VTALRM", SIGVTALRM}, {"PROF", SIGPROF}, {"WINCH", SIGWINCH},
        {"USR1", SIGUSR1}, {"USR2", SIGUSR2}};
    const char *text = ((string_t *)name)->data;
    for (size_t i = 0; i < sizeof(known) / sizeof(known[0]); i++) {
        if (strcmp(text, known[i].name) == 0) {
            return known[i].number;
        }
    }
    return -1;
}

// 0 is the way of the system, 1 ignores the signal, and 2 has the dispatcher
// know. Answers what it was before, or -1 for a signal that belongs to the
// JVM or the system.
long long spacebound_signal_install(int number, long long kind) {
    if (number == SIGFPE || number == SIGILL || number == SIGSEGV || number == SIGQUIT) {
        return -1;
    }
    struct sigaction now = {.sa_flags = SA_RESTART}, before;
    now.sa_handler = kind == 0 ? SIG_DFL : kind == 1 ? SIG_IGN : pass_signal;
    if (sigaction(number, &now, &before) != 0) {
        return -1;
    }
    return before.sa_handler == SIG_DFL ? 0
        : before.sa_handler == SIG_IGN  ? 1
        : before.sa_handler == pass_signal ? 2 : (long long)(intptr_t)before.sa_handler;
}

void spacebound_signal_send(int number) { raise(number); }

// The file of the program, for java.lang.ProgramDomains.
void *spacebound_program_path(void) {
    char path[4096] = "";
#ifdef __APPLE__
    uint32_t size = sizeof(path);
    char found[4096];
    if (_NSGetExecutablePath(found, &size) != 0 || !realpath(found, path)) {
        path[0] = 0;
    }
#else
    ssize_t length = readlink("/proc/self/exe", path, sizeof(path) - 1);
    path[length < 0 ? 0 : length] = 0;
#endif
    return spacebound_new_string(path, (int)strlen(path));
}
