// The figures of com.sun.management.OperatingSystemMXBean and of
// jdk.internal.platform.Metrics, and the search for locks in the heap.

#include <sys/resource.h>
#ifdef __APPLE__
#include <TargetConditionals.h>
#if !TARGET_OS_IPHONE
#include <libproc.h>
#endif
#include <mach/mach.h>
#include <mach/mach_host.h>
#else
#include <sys/sysinfo.h>
#include <sys/times.h>
#endif

// ---------------------------------------------------------------------------
// Memory, in bytes.
// ---------------------------------------------------------------------------

static long long system_page(void) { return sysconf(_SC_PAGESIZE); }

long long spacebound_system_memory(void) {
#ifdef __APPLE__
    long long bytes = 0;
    size_t size = sizeof bytes;
    return sysctlbyname("hw.memsize", &bytes, &size, NULL, 0) == 0 ? bytes : -1;
#else
    return (long long)sysconf(_SC_PHYS_PAGES) * system_page();
#endif
}

// `free` asks for what no program uses, and not for all of it.
static long long system_swap(int free) {
#ifdef __APPLE__
    struct xsw_usage usage;
    size_t size = sizeof usage;
    if (sysctlbyname("vm.swapusage", &usage, &size, NULL, 0) != 0) {
        return -1;
    }
    return (long long)(free ? usage.xsu_avail : usage.xsu_total);
#else
    struct sysinfo info;
    if (sysinfo(&info) != 0) {
        return -1;
    }
    return (long long)(free ? info.freeswap : info.totalswap) * info.mem_unit;
#endif
}

long long spacebound_system_swap(void) { return system_swap(0); }

long long spacebound_system_memory_of(void *self) {
    (void)self;
    return spacebound_system_memory();
}

long long spacebound_system_swap_of(void *self) {
    (void)self;
    return system_swap(0);
}

long long spacebound_system_free_swap(void *self) {
    (void)self;
    return system_swap(1);
}

long long spacebound_system_free_memory(void *self) {
    (void)self;
#ifdef __APPLE__
    vm_statistics64_data_t memory;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&memory, &count) != KERN_SUCCESS) {
        return -1;
    }
    return (long long)memory.free_count * system_page();
#else
    return (long long)sysconf(_SC_AVPHYS_PAGES) * system_page();
#endif
}

// The addresses that the program has, used or not.
long long spacebound_system_virtual(void *self) {
    (void)self;
#ifdef __APPLE__
    struct task_basic_info info;
    mach_msg_type_number_t count = TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_BASIC_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) {
        return -1;
    }
    return (long long)info.virtual_size;
#else
    FILE *file = fopen("/proc/self/statm", "r");
    long long pages = -1;
    if (file) {
        if (fscanf(file, "%lld", &pages) != 1) {
            pages = -1;
        }
        fclose(file);
    }
    return pages < 0 ? -1 : pages * system_page();
#endif
}

// ---------------------------------------------------------------------------
// Files.
// ---------------------------------------------------------------------------

long long spacebound_system_most_files(void *self) {
    (void)self;
    struct rlimit limit;
    return getrlimit(RLIMIT_NOFILE, &limit) == 0 ? (long long)limit.rlim_cur : -1;
}

long long spacebound_system_open_files(void *self) {
    (void)self;
#if defined(__APPLE__) && TARGET_OS_IPHONE
    return -1;
#elif defined(__APPLE__)
    int bytes = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, NULL, 0);
    struct proc_fdinfo *all = bytes > 0 ? malloc((size_t)bytes) : NULL;
    int used = all ? proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, all, bytes) : -1;
    free(all);
    return used < 0 ? -1 : used / (int)sizeof(struct proc_fdinfo);
#else
    DIR *all = opendir("/proc/self/fd");
    if (!all) {
        return -1;
    }
    long long count = 0;
    for (struct dirent *entry; (entry = readdir(all));) {
        count += entry->d_name[0] >= '0' && entry->d_name[0] <= '9';
    }
    closedir(all);
    return count - 1; // without this directory
#endif
}

// ---------------------------------------------------------------------------
// Processors.
// ---------------------------------------------------------------------------

long long spacebound_system_own_time(void *self) {
    (void)self;
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage) != 0) {
        return -1;
    }
    return (usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000000000LL
        + (usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) * 1000LL;
}

int spacebound_system_processors(void *self) {
    (void)self;
    return (int)sysconf(_SC_NPROCESSORS_CONF);
}

int spacebound_system_online_processors(void *self) {
    (void)self;
    return (int)sysconf(_SC_NPROCESSORS_ONLN);
}

typedef struct {
    unsigned long long used, all;
} cpu_ticks_t;

// The ticks of one processor, or of all of them for -1.
static int system_ticks(int processor, cpu_ticks_t *ticks) {
    *ticks = (cpu_ticks_t){0, 0};
#ifdef __APPLE__
    natural_t count = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t length = 0;
    if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &length) != KERN_SUCCESS) {
        return 0;
    }
    processor_cpu_load_info_t each = (processor_cpu_load_info_t)info;
    for (natural_t i = 0; i < count; i++) {
        if (processor >= 0 && (natural_t)processor != i) {
            continue;
        }
        unsigned long long idle = each[i].cpu_ticks[CPU_STATE_IDLE];
        unsigned long long used = (unsigned long long)each[i].cpu_ticks[CPU_STATE_USER]
            + each[i].cpu_ticks[CPU_STATE_SYSTEM] + each[i].cpu_ticks[CPU_STATE_NICE];
        ticks->used += used;
        ticks->all += used + idle;
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, length * sizeof(integer_t));
    return processor < (int)count;
#else
    char name[24], line[512];
    snprintf(name, sizeof name, processor < 0 ? "cpu " : "cpu%d ", processor);
    FILE *file = fopen("/proc/stat", "r");
    int found = 0;
    while (file && !found && fgets(line, sizeof line, file)) {
        if (strncmp(line, name, strlen(name)) != 0) {
            continue;
        }
        // user, nice, system, idle, iowait, irq, softirq and steal.
        unsigned long long t[8] = {0};
        found = sscanf(line, "%*s %llu %llu %llu %llu %llu %llu %llu %llu", &t[0], &t[1], &t[2], &t[3], &t[4], &t[5],
                       &t[6], &t[7])
            >= 4;
        for (int i = 0; i < 8; i++) {
            ticks->all += t[i];
            ticks->used += i == 3 || i == 4 ? 0 : t[i];
        }
    }
    if (file) {
        fclose(file);
    }
    return found;
#endif
}

long long spacebound_system_all_time(void *self) {
    (void)self;
    cpu_ticks_t ticks;
    return system_ticks(-1, &ticks) ? (long long)ticks.all : -1;
}

// The share since the last call, or since the start of the system. A second
// call within the same tick gets the answer of the first.
static double system_share(cpu_ticks_t *before, double *last, const cpu_ticks_t *now) {
    static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&mu);
    if (now->all > before->all) {
        double used = now->used > before->used ? (double)(now->used - before->used) : 0;
        *last = used / (double)(now->all - before->all);
        *last = *last > 1 ? 1 : *last;
        *before = *now;
    }
    double share = *last;
    pthread_mutex_unlock(&mu);
    return share;
}

double spacebound_system_load(void *self) {
    (void)self;
    static cpu_ticks_t before;
    static double last;
    cpu_ticks_t now;
    return system_ticks(-1, &now) ? system_share(&before, &last, &now) : -1;
}

double spacebound_system_load_of_one(void *self, int processor) {
    (void)self;
    static cpu_ticks_t before[1024];
    static double last[1024];
    cpu_ticks_t now;
    return processor >= 0 && processor < 1024 && system_ticks(processor, &now)
        ? system_share(&before[processor], &last[processor], &now) : -1;
}

double spacebound_system_own_load(void *self) {
    static cpu_ticks_t before;
    static double last;
    // The time of the program against that of the clock on all processors.
    struct timespec clock;
    clock_gettime(CLOCK_MONOTONIC, &clock);
    long long own = spacebound_system_own_time(self);
    long processors = sysconf(_SC_NPROCESSORS_ONLN);
    if (own < 0 || processors < 1) {
        return -1;
    }
    cpu_ticks_t now = {
        (unsigned long long)own,
        ((unsigned long long)clock.tv_sec * 1000000000ULL + (unsigned long long)clock.tv_nsec)
            * (unsigned long long)processors};
    return system_share(&before, &last, &now);
}

// ---------------------------------------------------------------------------
// Containers. The JDK reads the limits from the files of the control groups.
// ---------------------------------------------------------------------------

int spacebound_system_uses_containers(void) { return 1; }

#ifndef __APPLE__
// Whether a file of the program's own group, such as memory.max, has a limit.
static int group_has_limit(const char *file) {
    char line[4096], path[4352] = "";
    FILE *groups = fopen("/proc/self/cgroup", "r");
    while (groups && fgets(line, sizeof line, groups)) {
        if (strncmp(line, "0::", 3) == 0) {
            line[strcspn(line, "\n")] = 0;
            snprintf(path, sizeof path, "/sys/fs/cgroup%s/%s", strcmp(line + 3, "/") == 0 ? "" : line + 3, file);
        }
    }
    if (groups) {
        fclose(groups);
    }
    FILE *limit = path[0] ? fopen(path, "r") : NULL;
    int has = limit && fgets(line, sizeof line, limit) && strncmp(line, "max", 3) != 0;
    if (limit) {
        fclose(limit);
    }
    return has;
}
#endif

// As in the JVM: the control groups cannot be written, or have a limit.
int spacebound_system_is_container(void) {
#ifdef __APPLE__
    return 0;
#else
    char line[4096];
    int groups = 0, writable = 0;
    FILE *mounts = fopen("/proc/self/mountinfo", "r");
    while (mounts && fgets(line, sizeof line, mounts)) {
        char options[256], type[64];
        const char *after = strstr(line, " - ");
        if (!after || sscanf(line, "%*s %*s %*s %*s %*s %255s", options) != 1 || sscanf(after + 3, "%63s", type) != 1
            || strncmp(type, "cgroup", 6) != 0)
        {
            continue;
        }
        groups++;
        writable += strncmp(options, "ro", 2) != 0;
    }
    if (mounts) {
        fclose(mounts);
    }
    return (groups > 0 && writable == 0) || group_has_limit("memory.max") || group_has_limit("cpu.max");
#endif
}

// ---------------------------------------------------------------------------
// The heap.
// ---------------------------------------------------------------------------

long long spacebound_management_collections(void *self) {
    (void)self;
    return (long long)__atomic_load_n(&sb_gc_cycles, __ATOMIC_RELAXED);
}

// Fills `found` with the objects of a class, or of one that extends it, whose
// field at `offset` holds something, and tells how many there are. The world
// is stopped. Cells that a thread has not handed out yet are zero.
static size_t find_owned(spacebound_class_t *type, int64_t offset, void **found, size_t room) {
    size_t count = 0;
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->kind != SB_GC_OBJECT && c->kind != SB_GC_NATIVE) {
            continue;
        }
        for (size_t w = 0; w < (c->ncells + 63) / 64; w++) {
            for (uint64_t used = __atomic_load_n(&c->used[w], __ATOMIC_RELAXED); used; used &= used - 1) {
                char *obj = sb_gc_data(c) + (w * 64 + (size_t)__builtin_ctzll(used)) * c->cell;
                spacebound_class_t *each = *(spacebound_class_t **)obj;
                while (each && each != type) {
                    each = each->super;
                }
                if (!each || !*(void **)(obj + offset)) {
                    continue;
                }
                if (count < room) {
                    found[count] = obj;
                }
                count++;
            }
        }
    }
    return count;
}

void *spacebound_management_owned(void *type, int64_t offset) {
    size_t room = 64;
    while (1) {
        void *array = spacebound_new_objarray(&spacebound_Object_class, (int)room);
        if (!array || !sb_gc_pause_world()) {
            return array;
        }
        // The array keeps them alive once the other threads go on.
        size_t count = find_owned(type, offset, (void **)ARRAY_DATA(array), room);
        sb_gc_resume_world();
        if (count <= room) {
            void *exact = spacebound_new_objarray(&spacebound_Object_class, (int)count);
            if (exact) {
                memcpy(ARRAY_DATA(exact), ARRAY_DATA(array), count * sizeof(void *));
            }
            return exact;
        }
        room = count * 2;
    }
}
