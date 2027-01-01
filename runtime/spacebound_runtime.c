// glibc declares newlocale/fgetxattr/lutimes and friends with this.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#ifdef __APPLE__
#include <compression.h>
#endif
#include <ctype.h>
#include <dlfcn.h>
#include <limits.h>
#include <locale.h>
#include <math.h>
#include <stdarg.h>
#include <stdint.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <limits.h>
#ifdef __APPLE__
#include <xlocale.h>
#endif
#include <dirent.h>
#include <grp.h>
#include <pwd.h>
#include <sys/utsname.h>
#ifndef __APPLE__
#include <sys/random.h>
#endif
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#include <sys/xattr.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#include <sys/attr.h>
#include <sys/mount.h>
#include <sys/sysctl.h>
#include <sys/clonefile.h>
#include <CoreFoundation/CoreFoundation.h>
#endif
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <poll.h>
#include <signal.h>
#include <termios.h>
#include <strings.h>
#include <errno.h>
#include <float.h>
#include <fcntl.h>
#include <stdatomic.h>

static int spacebound_random_fill(void *data, size_t length) {
#if defined(__APPLE__)
    arc4random_buf(data, length);
    return 0;
#else
    return getentropy(data, length);
#endif
}

// Linux compilers predefine `unix` and `linux` as macros, which collide with
// identifiers below.
#undef unix
#undef linux

#include "spacebound_runtime.h"
#include "internal/object.h"
#include "internal/core.h"
#include "internal/inflate.h"
#include "internal/image.h"
#include "internal/io.h"
#include "internal/strings.h"
#include "internal/builders.h"
#include "internal/unicode.h"
#include "sb_jdk21_locales.h"

#include "sb_gc.h"

// Exception and shadow-stack state is per-thread: workers run Java code
// concurrently, so a single global would let one thread's throw unwind
// another's frames. LLVM references @spacebound_pending as a threadlocal
// global (see the module header); everything else here stays in this TU,
// so plain _Thread_local suffices.
_Thread_local spacebound_tls_block_t spacebound_tls_block = {0, NULL};

int spacebound_pending_load(void) {
    return spacebound_tls_block.pending;
}
int spacebound_slot_tostring = -1;
int spacebound_slot_equals = -1;
int spacebound_slot_hashcode = -1;
int spacebound_slot_compare = -1;

void spacebound_set_virtual_slots(int tostring_slot, int equals_slot, int hash_slot, int compare_slot) {
    spacebound_slot_tostring = tostring_slot;
    spacebound_slot_equals = equals_slot;
    spacebound_slot_hashcode = hash_slot;
    spacebound_slot_compare = compare_slot;
}

static int slot_get_message = -1;
static int slot_get_localized_message = -1;
static int slot_get_cause = -1;
static int slot_fill_trace = -1;

void spacebound_set_throwable_slots(int message_slot, int localized_slot, int cause_slot, int fill_slot) {
    slot_fill_trace = fill_slot;
    slot_get_message = message_slot;
    slot_get_localized_message = localized_slot;
    slot_get_cause = cause_slot;
}

void sb_format_fp(char *buf, size_t buflen, double value, int is_float);

// ---------------------------------------------------------------------------
// Class registry and subclass checks.
// ---------------------------------------------------------------------------

typedef struct reg {
    const char *name;
    spacebound_class_t *cls;
    struct reg *next;
} reg_t;

// Each line is written at once, so that the file is right whatever way the
// program ends, and programs can share it.
void spacebound_cover(char *place) {
    static _Atomic int file = -1;
    if (__atomic_exchange_n(place, '1', __ATOMIC_RELAXED) == '1') {
        return;
    }
    int fd = atomic_load(&file);
    if (fd == -1) {
        const char *path = getenv("SPACEBOUND_COVERAGE");
        fd = path ? open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644) : -2;
        int none = -1;
        if (!atomic_compare_exchange_strong(&file, &none, fd)) {
            if (fd >= 0) {
                close(fd);
            }
            fd = none;
        }
    }
    if (fd >= 0) {
        struct iovec parts[] = {{place + 1, strlen(place + 1)}, {"\n", 1}};
        ssize_t written = writev(fd, parts, 2);
        (void)written;
    }
}



// Classes by the hash of their name, the newest first. Threads read a list
// without a lock while another one adds to it under `class_tables_mu`: arrays
// and proxies add classes while the program runs.
#define CLASS_BUCKETS 8192
static void *sb_lazy_table(void *slot, size_t bytes) {
    void **cell = (void **)slot;
    void *value = __atomic_load_n(cell, __ATOMIC_ACQUIRE);
    if (value) return value;
    void *fresh = calloc(1, bytes);
    if (!fresh) {
        fprintf(stderr, "spacebound: out of memory for a runtime table\n");
        exit(1);
    }
    void *expected = NULL;
    if (!__atomic_compare_exchange_n(cell, &expected, fresh, 0, __ATOMIC_RELEASE, __ATOMIC_ACQUIRE)) {
        free(fresh);
        value = expected;
    } else {
        value = fresh;
    }
    return value;
}
#define SB_LAZY_TABLE(var, count) ((__typeof__(var))sb_lazy_table((void *)&(var), (size_t)(count) * sizeof(*(var))))
static reg_t **registry;
static pthread_mutex_t class_tables_mu = PTHREAD_MUTEX_INITIALIZER;

#define NAME_HASH_START 2166136261u

static uint32_t name_hash(uint32_t hash, const char *text, size_t length) {
    for (size_t i = 0; i < length; i++) {
        hash = (hash ^ (uint8_t)text[i]) * 16777619u;
    }
    return hash;
}

static reg_t **registry_bucket(const char *name) {
    return &SB_LAZY_TABLE(registry, CLASS_BUCKETS)[name_hash(NAME_HASH_START, name, strlen(name)) % CLASS_BUCKETS];
}

static reg_t *find_registered(const char *name) {
    for (reg_t *r = __atomic_load_n(registry_bucket(name), __ATOMIC_ACQUIRE); r; r = r->next) {
        if (strcmp(r->name, name) == 0) {
            return r;
        }
    }
    return NULL;
}

// Registration records emitted by code generation into a linker section.
// The section is writable so each record has an atomic "registration started"
// state; the function pointer and roots are immutable.
typedef struct sb_registration {
    spacebound_class_t *meta;
    void (*register_fn)(void);
    void ***roots;
    int32_t root_count;
    int32_t state; // 0 pending, 1 in progress, 2 done
    struct sb_registration *next;
} sb_registration_t;

#ifdef __APPLE__
extern sb_registration_t sb_registrations_start[] __asm("section$start$__DATA$__sb_regs");
extern sb_registration_t sb_registrations_end[] __asm("section$end$__DATA$__sb_regs");
#else
extern sb_registration_t sb_registrations_start[] __asm("__start_sb_regs") __attribute__((weak, visibility("hidden")));
extern sb_registration_t sb_registrations_end[] __asm("__stop_sb_regs") __attribute__((weak, visibility("hidden")));
#endif

static sb_registration_t **registration_buckets;
static int registration_indexed = 0;
static pthread_mutex_t registration_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t registration_cv = PTHREAD_COND_INITIALIZER;
static _Thread_local sb_registration_t *registering_descriptor = NULL;

static size_t registration_count(void) {
    if (!sb_registrations_start) return 0;
    return (size_t)(sb_registrations_end - sb_registrations_start);
}

static void index_registrations_locked(void) {
    if (registration_indexed) return;
    registration_buckets = SB_LAZY_TABLE(registration_buckets, CLASS_BUCKETS);
    size_t count = registration_count();
    for (size_t i = 0; i < count; i++) {
        sb_registration_t *d = &sb_registrations_start[i];
        if (!d->meta || !d->meta->name) continue;
        size_t bucket = name_hash(NAME_HASH_START, d->meta->name, strlen(d->meta->name)) % CLASS_BUCKETS;
        d->next = registration_buckets[bucket];
        registration_buckets[bucket] = d;
    }
    registration_indexed = 1;
}

static sb_registration_t *registration_for_name_locked(const char *name) {
    index_registrations_locked();
    size_t bucket = name_hash(NAME_HASH_START, name, strlen(name)) % CLASS_BUCKETS;
    for (sb_registration_t *d = registration_buckets[bucket]; d; d = d->next) {
        if (d->meta && d->meta->name && strcmp(d->meta->name, name) == 0) return d;
    }
    return NULL;
}

// Run the lazy registration for a class name if a descriptor exists and the
// class is not registered yet. Reentrant lookups are allowed; concurrent
// threads wait for the registering thread.
static void ensure_registered(const char *name) {
    if (!name || !name[0]) return;
    sb_registration_t *d = NULL;
    pthread_mutex_lock(&registration_mu);
    d = registration_for_name_locked(name);
    while (d && d->state == 1 && registering_descriptor != d) {
        pthread_cond_wait(&registration_cv, &registration_mu);
    }
    if (d && d->state == 0) {
        d->state = 1;
        registering_descriptor = d;
        void (*function)(void) = d->register_fn;
        pthread_mutex_unlock(&registration_mu);
        function();
        pthread_mutex_lock(&registration_mu);
        d->state = 2;
        registering_descriptor = NULL;
        pthread_cond_broadcast(&registration_cv);
    }
    pthread_mutex_unlock(&registration_mu);
}

void spacebound_keep_registrations(const void *const *records, size_t count) {
    // Table-driven startup: the launcher hands us every descriptor so the
    // linker keeps them; run their registration functions from one runtime
    // pass instead of one module constructor per class.
    for (size_t i = 0; i < count; i++) {
        const sb_registration_t *record = records[i];
        if (record && record->meta && record->meta->name) {
            ensure_registered(record->meta->name);
        }
    }
}

static void mark_registration_roots(void) {
    size_t count = registration_count();
    for (size_t i = 0; i < count; i++) {
        sb_registration_t *d = &sb_registrations_start[i];
        if (!d->roots || d->root_count <= 0) continue;
        for (int32_t j = 0; j < d->root_count; j++) {
            sb_gc_visit(d->roots[j]);
        }
    }
}

// Every class is itself a java.lang.Class object, so it starts with that class.
#define CLASS_HEADER &spacebound_Class_class

// Object first (others link to it).
spacebound_class_t spacebound_Object_class = {CLASS_HEADER, "java/lang/Object", NULL, NULL, 0};
spacebound_class_t spacebound_Cloneable_class = {CLASS_HEADER, "java/lang/Cloneable", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Serializable_class = {CLASS_HEADER, "java/io/Serializable", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_String_class = {CLASS_HEADER, "java/lang/String", &spacebound_Object_class, NULL, 0};
static spacebound_class_t AbstractStringBuilder_class = {
    CLASS_HEADER, "java/lang/AbstractStringBuilder", &spacebound_Object_class, NULL, 0};
#define BUILDER_BUFFER_OFFSET 16
static const int32_t builder_refs[] = {1, BUILDER_BUFFER_OFFSET};
spacebound_class_t spacebound_StringBuilder_class = {
    CLASS_HEADER, "java/lang/StringBuilder", &AbstractStringBuilder_class, NULL, 0, builder_refs};
spacebound_class_t spacebound_StringBuffer_class = {
    CLASS_HEADER, "java/lang/StringBuffer", &AbstractStringBuilder_class, NULL, 0, builder_refs};

int spacebound_is_builder_class(void *cls) {
    return cls == &spacebound_StringBuilder_class || cls == &spacebound_StringBuffer_class;
}
spacebound_class_t spacebound_Thread_class = {CLASS_HEADER, "java/lang/Thread", &spacebound_Object_class, NULL, 0};
static spacebound_class_t thread_group_class = {
    CLASS_HEADER, "java/lang/ThreadGroup", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_StackWalker_class = {CLASS_HEADER, "java/lang/StackWalker", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Optional_class = {CLASS_HEADER, "java/util/Optional", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Number_class = {CLASS_HEADER, "java/lang/Number", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Integer_class = {CLASS_HEADER, "java/lang/Integer", &spacebound_Number_class, NULL, 0};
spacebound_class_t spacebound_Long_class = {CLASS_HEADER, "java/lang/Long", &spacebound_Number_class, NULL, 0};
spacebound_class_t spacebound_Byte_class = {CLASS_HEADER, "java/lang/Byte", &spacebound_Number_class, NULL, 0};
spacebound_class_t spacebound_Short_class = {CLASS_HEADER, "java/lang/Short", &spacebound_Number_class, NULL, 0};
spacebound_class_t spacebound_Character_class = {CLASS_HEADER, "java/lang/Character", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Float_class = {CLASS_HEADER, "java/lang/Float", &spacebound_Number_class, NULL, 0};
spacebound_class_t spacebound_Double_class = {CLASS_HEADER, "java/lang/Double", &spacebound_Number_class, NULL, 0};
spacebound_class_t spacebound_Class_class = {CLASS_HEADER, "java/lang/Class", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Void_class = {CLASS_HEADER, "java/lang/Void", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_List_class = {CLASS_HEADER, "java/util/List", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Set_class = {CLASS_HEADER, "java/util/Set", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Map_class = {CLASS_HEADER, "java/util/Map", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_LoggingLevel_class = {
    CLASS_HEADER, "java/util/logging/Level", &spacebound_Object_class, NULL, 0};
extern int spacebound_slot_run;
int spacebound_locale_equals(void *locale, void *other);
int spacebound_locale_hash(void *locale);
void *spacebound_builtin_append(void *recv, void *cs);
spacebound_class_t spacebound_Locale_class = {CLASS_HEADER, "java/util/Locale", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_ClassNotFoundException_class = {CLASS_HEADER, "java/lang/ClassNotFoundException",
                                                          &spacebound_Exception_class, NULL, 0};
spacebound_class_t spacebound_AccessibleObject_class = {
    CLASS_HEADER, "java/lang/reflect/AccessibleObject", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Executable_class = {
    CLASS_HEADER, "java/lang/reflect/Executable", &spacebound_AccessibleObject_class, NULL, 0};
spacebound_class_t spacebound_Method_class = {
    CLASS_HEADER, "java/lang/reflect/Method", &spacebound_Executable_class, NULL, 0};
spacebound_class_t spacebound_Field_class = {
    CLASS_HEADER, "java/lang/reflect/Field", &spacebound_AccessibleObject_class, NULL, 0};
spacebound_class_t spacebound_Constructor_class = {
    CLASS_HEADER, "java/lang/reflect/Constructor", &spacebound_Executable_class, NULL, 0};
spacebound_class_t spacebound_Parameter_class = {
    CLASS_HEADER, "java/lang/reflect/Parameter", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_RecordComponent_class = {
    CLASS_HEADER, "java/lang/reflect/RecordComponent", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Annotation_class = {
    CLASS_HEADER, "java/lang/annotation/Annotation", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_GenericDeclaration_class = {
    CLASS_HEADER, "java/lang/reflect/GenericDeclaration", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Type_class = {CLASS_HEADER, "java/lang/reflect/Type", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_TypeVariable_class = {CLASS_HEADER, "java/lang/reflect/TypeVariable", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_CharSequence_class = {CLASS_HEADER, "java/lang/CharSequence", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Comparable_class = {CLASS_HEADER, "java/lang/Comparable", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Enum_class = {CLASS_HEADER, "java/lang/Enum", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_TimeUnit_class = {
    CLASS_HEADER, "java/util/concurrent/TimeUnit", &spacebound_Enum_class, NULL, 0};
spacebound_class_t spacebound_FormatStyle_class = {
    CLASS_HEADER, "java/time/format/FormatStyle", &spacebound_Enum_class, NULL, 0};
spacebound_class_t spacebound_ChronoUnit_class = {
    CLASS_HEADER, "java/time/temporal/ChronoUnit", &spacebound_Enum_class, NULL, 0};
spacebound_class_t spacebound_AccessFlag_class = {
    CLASS_HEADER, "java/lang/reflect/AccessFlag", &spacebound_Enum_class, NULL, 0};
spacebound_class_t spacebound_StackWalker_Option_class = {
    CLASS_HEADER, "java/lang/StackWalker$Option", &spacebound_Enum_class, NULL, 0};
spacebound_class_t spacebound_Locale_Category_class = {
    CLASS_HEADER, "java/util/Locale$Category", &spacebound_Enum_class, NULL, 0};
spacebound_class_t spacebound_Boolean_class = {CLASS_HEADER, "java/lang/Boolean", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Log_class = {
    CLASS_HEADER, "org/apache/commons/logging/Log", &spacebound_Object_class, NULL, 0};
// The superclass of the classes that `proxy_class_for` makes.
spacebound_class_t spacebound_DynamicProxy_class = {
    CLASS_HEADER, "java/lang/reflect/Proxy", &spacebound_Object_class, NULL, 0};

typedef struct {
    spacebound_class_t *cls;
    void *handler;
    spacebound_native_callback_t native_fn;
    void *native_context;
    spacebound_native_release_t native_release;
} spacebound_dynamic_proxy_t;

typedef struct {
    spacebound_class_t *cls;
    int64_t tid;
    const char *name;
    void *context_class_loader;
    void *target;
    pthread_t pthread;
    int started;
    int joined;
    // Interrupt delivery: the flag is sticky until sleep/join consumes it or
    // `interrupted()` clears it. The condvar wakes interruptible sleeps and
    // joiners; `finished` (under sleep_mu) avoids lost wakeups at death.
    _Atomic int interrupted;
    // LockSupport permit, guarded by sleep_mu.
    int permit;
    pthread_mutex_t sleep_mu;
    pthread_cond_t sleep_cond;
    int finished;
    // What the thread waits for, a `thread_wait_t`.
    _Atomic int waits;
    sb_gc_thread_t *gc_thread; // collector record, from start() to exit
    // The Object.wait in progress, guarded by sleep_mu.
    struct monitor_node *waiting_monitor;
    struct monitor_waiter *waiter;
    // The monitor that it waits to enter, guarded by sleep_mu.
    struct monitor_node *wanted_monitor;
    // Maps of ThreadLocal and InheritableThreadLocal values.
    void *locals[2];
    int daemon;
    int priority;
    void *handler; // for exceptions that nothing catches
    void *group; // NULL for the group of the main thread
    void *exit_action; // what its container does at the end
    void *_Atomic blocker; // what LockSupport.getBlocker answers
    void *joining; // the thread whose end it waits for, guarded by sleep_mu
    _Atomic int64_t blocked_count; // waits to lock a monitor
    _Atomic int64_t waited_count; // all other waits
    int task; // its number for the system; Linux only
    // What an interrupt runs, to close the channel that the thread is blocked
    // on. A Runnable, guarded by sleep_mu.
    void *on_interrupt;
    size_t stack_size; // what the constructor asked for; 0 for the default
    // Where `Striped64` of JDK 22 to 24 has a `VarHandle` for
    // `threadLocalRandomProbe`. Its reads and writes are hooks, which keep the
    // number elsewhere.
    int32_t probe_place;
    // What `NativeThread` signals, from JDK 27 on. 0 until it asks.
    long long native_id;
} spacebound_thread_obj_t;

// `threadObjectSize` in ThreadHooks.swift. Fields of a class that extends
// Thread start there.
_Static_assert(sizeof(spacebound_thread_obj_t) <= 512, "the fields of Thread subclasses overlap the runtime's");

typedef enum { RUNS = 0, WAITS, WAITS_WITH_LIMIT, WAITS_FOR_MONITOR } thread_wait_t;

static void begin_waiting(spacebound_thread_obj_t *self, thread_wait_t what) {
    atomic_store(&self->waits, what);
    atomic_fetch_add(what == WAITS_FOR_MONITOR ? &self->blocked_count : &self->waited_count, 1);
}

static spacebound_thread_obj_t spacebound_main_thread = {
    .cls = &spacebound_Thread_class,
    .tid = 1,
    .name = "main",
    .context_class_loader = NULL, /* filled with the application loader on first use */
    .target = NULL,
    .started = 1,
    .joined = 0,
    .interrupted = 0,
    .priority = 5,
    .sleep_mu = PTHREAD_MUTEX_INITIALIZER,
    .sleep_cond = PTHREAD_COND_INITIALIZER,
};

// NULL on the main thread (which never sets it); workers set their record in
// the trampoline before running any Java code.
static _Thread_local spacebound_thread_obj_t *spacebound_cur_thread_obj = NULL;
static spacebound_class_t spacebound_FileWriter_class;
static spacebound_class_t spacebound_FileReader_class;
static spacebound_class_t spacebound_BufferedReader_class;
static spacebound_class_t spacebound_InetSocketAddress_class;
static spacebound_class_t spacebound_ServerSocket_class;
static spacebound_class_t spacebound_Socket_class;
spacebound_class_t spacebound_Throwable_class = {CLASS_HEADER, "java/lang/Throwable", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Exception_class = {CLASS_HEADER, "java/lang/Exception", &spacebound_Throwable_class, NULL, 0};
spacebound_class_t spacebound_RuntimeException_class = {CLASS_HEADER, "java/lang/RuntimeException", &spacebound_Exception_class, NULL, 0};
spacebound_class_t spacebound_MatchException_class = {CLASS_HEADER, "java/lang/MatchException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_NoSuchElementException_class = {CLASS_HEADER, "java/util/NoSuchElementException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_IOException_class = {CLASS_HEADER, "java/io/IOException", &spacebound_Exception_class, NULL, 0};
spacebound_class_t spacebound_InterruptedException_class = {CLASS_HEADER, "java/lang/InterruptedException", &spacebound_Exception_class,
                                                        NULL, 0};
spacebound_class_t spacebound_InterruptedIOException_class = {CLASS_HEADER, "java/io/InterruptedIOException", &spacebound_IOException_class,
                                                          NULL, 0};
spacebound_class_t spacebound_SocketTimeoutException_class = {CLASS_HEADER, "java/net/SocketTimeoutException", &spacebound_InterruptedIOException_class,
                                                          NULL, 0};
spacebound_class_t spacebound_SocketException_class = {CLASS_HEADER, "java/net/SocketException", &spacebound_IOException_class, NULL, 0};
spacebound_class_t spacebound_BindException_class = {CLASS_HEADER, "java/net/BindException", &spacebound_SocketException_class, NULL, 0};
spacebound_class_t spacebound_ConnectException_class = {CLASS_HEADER, "java/net/ConnectException", &spacebound_SocketException_class, NULL, 0};
spacebound_class_t spacebound_UnknownHostException_class = {CLASS_HEADER, "java/net/UnknownHostException", &spacebound_IOException_class,
                                                          NULL, 0};
spacebound_class_t spacebound_ArithmeticException_class = {CLASS_HEADER, "java/lang/ArithmeticException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_NullPointerException_class = {CLASS_HEADER, "java/lang/NullPointerException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_IndexOutOfBoundsException_class = {CLASS_HEADER, "java/lang/IndexOutOfBoundsException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_ArrayIndexOutOfBoundsException_class = {CLASS_HEADER, "java/lang/ArrayIndexOutOfBoundsException", &spacebound_IndexOutOfBoundsException_class, NULL, 0};
spacebound_class_t spacebound_StringIndexOutOfBoundsException_class = {CLASS_HEADER, "java/lang/StringIndexOutOfBoundsException", &spacebound_IndexOutOfBoundsException_class, NULL, 0};
spacebound_class_t spacebound_NegativeArraySizeException_class = {CLASS_HEADER, "java/lang/NegativeArraySizeException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_ClassCastException_class = {CLASS_HEADER, "java/lang/ClassCastException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_ArrayStoreException_class = {CLASS_HEADER, "java/lang/ArrayStoreException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_IllegalArgumentException_class = {CLASS_HEADER, "java/lang/IllegalArgumentException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_UnsupportedOperationException_class = {CLASS_HEADER, "java/lang/UnsupportedOperationException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_UnsupportedEncodingException_class = {CLASS_HEADER, "java/io/UnsupportedEncodingException", &spacebound_IOException_class, NULL, 0};
spacebound_class_t spacebound_Runtime_class = {CLASS_HEADER, "java/lang/Runtime", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_NumberFormatException_class = {CLASS_HEADER, "java/lang/NumberFormatException", &spacebound_IllegalArgumentException_class, NULL, 0};
spacebound_class_t spacebound_IllegalStateException_class = {CLASS_HEADER, "java/lang/IllegalStateException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_IllegalMonitorStateException_class = {CLASS_HEADER, "java/lang/IllegalMonitorStateException",
                                                              &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_IllegalThreadStateException_class = {CLASS_HEADER, "java/lang/IllegalThreadStateException",
    &spacebound_IllegalArgumentException_class, NULL, 0};
spacebound_class_t spacebound_Error_class = {CLASS_HEADER, "java/lang/Error", &spacebound_Throwable_class, NULL, 0};
spacebound_class_t spacebound_AssertionError_class = {CLASS_HEADER, "java/lang/AssertionError", &spacebound_Error_class, NULL, 0};
spacebound_class_t spacebound_VirtualMachineError_class = {CLASS_HEADER, "java/lang/VirtualMachineError", &spacebound_Error_class, NULL, 0};
spacebound_class_t spacebound_InternalError_class = {CLASS_HEADER, "java/lang/InternalError", &spacebound_VirtualMachineError_class, NULL, 0};
spacebound_class_t spacebound_OutOfMemoryError_class = {CLASS_HEADER, "java/lang/OutOfMemoryError", &spacebound_VirtualMachineError_class, NULL, 0};
spacebound_class_t spacebound_StackOverflowError_class = {CLASS_HEADER, "java/lang/StackOverflowError", &spacebound_VirtualMachineError_class, NULL, 0};
spacebound_class_t spacebound_LinkageError_class = {CLASS_HEADER, "java/lang/LinkageError", &spacebound_Error_class, NULL, 0};
spacebound_class_t spacebound_ExceptionInInitializerError_class = {CLASS_HEADER, "java/lang/ExceptionInInitializerError",
                                                               &spacebound_LinkageError_class, NULL, 0};
spacebound_class_t spacebound_ReflectiveOperationException_class = {CLASS_HEADER, "java/lang/ReflectiveOperationException",
                                                                    &spacebound_Exception_class, NULL, 0};
spacebound_class_t spacebound_InvocationTargetException_class = {CLASS_HEADER, "java/lang/reflect/InvocationTargetException",
                                                                 &spacebound_ReflectiveOperationException_class,
                                                                 NULL, 0};
spacebound_class_t spacebound_NoSuchMethodException_class = {CLASS_HEADER, "java/lang/NoSuchMethodException",
                                                             &spacebound_ReflectiveOperationException_class,
                                                             NULL, 0};
spacebound_class_t spacebound_NoSuchFieldException_class = {CLASS_HEADER, "java/lang/NoSuchFieldException",
                                                            &spacebound_ReflectiveOperationException_class,
                                                            NULL, 0};
spacebound_class_t spacebound_InstantiationException_class = {CLASS_HEADER, "java/lang/InstantiationException",
                                                              &spacebound_ReflectiveOperationException_class,
                                                              NULL, 0};
spacebound_class_t spacebound_TypeNotPresentException_class = {CLASS_HEADER, "java/lang/TypeNotPresentException",
                                                               &spacebound_RuntimeException_class,
                                                               NULL, 0};
spacebound_class_t spacebound_IllegalAccessException_class = {CLASS_HEADER, "java/lang/IllegalAccessException",
                                                              &spacebound_ReflectiveOperationException_class,
                                                              NULL, 0};
spacebound_class_t spacebound_NoClassDefFoundError_class = {CLASS_HEADER, "java/lang/NoClassDefFoundError", &spacebound_LinkageError_class,
                                                        NULL, 0};

static int is_proxy_class(spacebound_class_t *cls) {
    return cls && cls->super == &spacebound_DynamicProxy_class;
}

// Enums that a program with their class compiles instead. That is the class
// its constants have, and the one to find by name.
// The type checks that each thread did last. A program repeats few of them, and
// each one compares the names of all supertypes.
typedef struct {
    const spacebound_class_t *cls;
    const void *target; // A name that outlives the program's threads, or an array class.
    uint32_t generation;
    int32_t result;
} type_check_t;

#define TYPE_CHECKS 512

static _Thread_local type_check_t type_checks[TYPE_CHECKS];
static uint32_t type_generation = 1;

// A new class or interface can change the answers.
static void forget_type_checks(void) {
    __atomic_add_fetch(&type_generation, 1, __ATOMIC_RELEASE);
}

// The answer if `known` tells that there is one, or the place for it.
static inline type_check_t *type_check(const spacebound_class_t *cls, const void *target, int *known) {
    uintptr_t mixed = ((uintptr_t)cls >> 4) * 31 + (uintptr_t)target;
    type_check_t *check = &type_checks[(mixed ^ (mixed >> 9)) % TYPE_CHECKS];
    uint32_t generation = __atomic_load_n(&type_generation, __ATOMIC_ACQUIRE);
    *known = check->cls == cls && check->target == target && check->generation == generation;
    if (!*known) {
        // The answer that follows counts for this generation, even if another
        // thread adds a class meanwhile.
        check->cls = cls;
        check->target = target;
        check->generation = generation;
        check->result = 0;
    }
    return check;
}

static int is_replaced_class(const spacebound_class_t *cls) {
    return cls == &spacebound_TimeUnit_class || cls == &spacebound_ChronoUnit_class
        || cls == &spacebound_FormatStyle_class || cls == &spacebound_AccessFlag_class
        || cls == &spacebound_Locale_class || cls == &spacebound_Locale_Category_class;
}

// A program can have the JDK's class, which is then the superclass of the
// enums that the runtime makes too.
static void use_enum_class(spacebound_class_t *cls) {
    static spacebound_class_t *const made[] = {
        &spacebound_TimeUnit_class, &spacebound_FormatStyle_class, &spacebound_ChronoUnit_class,
        &spacebound_AccessFlag_class, &spacebound_StackWalker_Option_class, &spacebound_Locale_Category_class};
    for (size_t i = 0; i < sizeof(made) / sizeof(made[0]); i++) {
        made[i]->super = cls;
    }
}

extern spacebound_class_t spacebound_Module_class;

static void register_builtin(spacebound_class_t *cls) {
    // The constructors of the program can run first.
    reg_t *known = is_replaced_class(cls) || cls == &spacebound_Enum_class ? find_registered(cls->name) : NULL;
    if (known) {
        if (cls == &spacebound_Enum_class) {
            use_enum_class(known->cls);
        }
        return;
    }
    reg_t *r = malloc(sizeof(reg_t));
    if (!r) {
        fprintf(stderr, "spacebound: out of memory in registry\n");
        exit(1);
    }
    r->name = cls->name;
    r->cls = cls;
    reg_t **bucket = registry_bucket(r->name);
    pthread_mutex_lock(&class_tables_mu);
    r->next = *bucket;
    __atomic_store_n(bucket, r, __ATOMIC_RELEASE);
    pthread_mutex_unlock(&class_tables_mu);
    forget_type_checks();
}

extern spacebound_class_t spacebound_AtomicBoolean_class;
static spacebound_class_t spacebound_AtomicReference_class;
extern spacebound_class_t spacebound_Module_class;
static spacebound_class_t var_handle_class;
static spacebound_class_t method_lookup_class;

static void describe_builtin_metadata(void);
static void register_primitive_arrays(void);
static void register_builtin_enum_tables(void);
static void register_builtin_logging_levels(void);
static void register_builtin_locales(void);
static spacebound_class_t *builtin_enum_meta(const char *binary);

__attribute__((constructor)) static void register_builtins(void) {
    register_builtin(&spacebound_Object_class);
    register_builtin(&spacebound_Cloneable_class);
    register_builtin(&spacebound_Serializable_class);
    register_builtin(&spacebound_String_class);
    register_builtin(&AbstractStringBuilder_class);
    register_builtin(&spacebound_StringBuilder_class);
    register_builtin(&spacebound_Module_class);
    register_builtin(&var_handle_class);
    register_builtin(&spacebound_StringBuffer_class);
    register_builtin(&spacebound_Thread_class);
    register_builtin(&thread_group_class);
    register_builtin(&spacebound_StackWalker_class);
    register_builtin(&spacebound_Optional_class);
    register_builtin(&spacebound_Number_class);
    register_builtin(&spacebound_Integer_class);
    register_builtin(&spacebound_Long_class);
    register_builtin(&spacebound_Byte_class);
    register_builtin(&spacebound_Short_class);
    register_builtin(&spacebound_Character_class);
    register_builtin(&spacebound_Float_class);
    register_builtin(&spacebound_Double_class);
    register_builtin(&spacebound_Class_class);
    register_builtin(&spacebound_Void_class);
    register_builtin(&spacebound_List_class);
    register_builtin(&spacebound_Set_class);
    register_builtin(&spacebound_Map_class);
    register_builtin(&spacebound_LoggingLevel_class);
    register_builtin(&spacebound_Locale_class);
    register_builtin_logging_levels();
    register_builtin_locales();
    register_builtin(&spacebound_ClassNotFoundException_class);
    register_builtin(&spacebound_AccessibleObject_class);
    register_builtin(&spacebound_Executable_class);
    register_builtin(&spacebound_Method_class);
    register_builtin(&spacebound_Parameter_class);
    register_builtin(&spacebound_RecordComponent_class);
    register_builtin(&spacebound_Field_class);
    register_builtin(&spacebound_Constructor_class);
    register_builtin(&spacebound_Annotation_class);
    register_builtin(&spacebound_GenericDeclaration_class);
    register_builtin(&spacebound_Type_class);
    register_builtin(&spacebound_TypeVariable_class);
    register_builtin(&spacebound_CharSequence_class);
    register_builtin(&spacebound_Comparable_class);
    register_builtin(&spacebound_Enum_class);
    register_builtin(&spacebound_TimeUnit_class);
    register_builtin(&spacebound_FormatStyle_class);
    register_builtin(&spacebound_ChronoUnit_class);
    register_builtin(&spacebound_AccessFlag_class);
    register_builtin(&spacebound_StackWalker_Option_class);
    register_builtin(&spacebound_Locale_Category_class);
    register_builtin(&spacebound_Boolean_class);
    register_builtin(&spacebound_Log_class);
    register_builtin(&spacebound_DynamicProxy_class);
    register_builtin(&spacebound_MatchException_class);
    register_builtin(&spacebound_IOException_class);
    register_builtin(&spacebound_InterruptedException_class);
    register_builtin(&spacebound_InterruptedIOException_class);
    register_builtin(&spacebound_SocketTimeoutException_class);
    register_builtin(&spacebound_SocketException_class);
    register_builtin(&spacebound_BindException_class);
    register_builtin(&spacebound_ConnectException_class);
    register_builtin(&spacebound_UnknownHostException_class);
    register_builtin(&spacebound_Throwable_class);
    register_builtin(&spacebound_Exception_class);
    register_builtin(&spacebound_RuntimeException_class);
    register_builtin(&spacebound_ArithmeticException_class);
    register_builtin(&spacebound_NullPointerException_class);
    register_builtin(&spacebound_IndexOutOfBoundsException_class);
    register_builtin(&spacebound_ArrayIndexOutOfBoundsException_class);
    register_builtin(&spacebound_StringIndexOutOfBoundsException_class);
    register_builtin(&spacebound_NegativeArraySizeException_class);
    register_builtin(&spacebound_ClassCastException_class);
    register_builtin(&spacebound_ArrayStoreException_class);
    register_builtin(&spacebound_IllegalArgumentException_class);
    register_builtin(&spacebound_UnsupportedOperationException_class);
    register_builtin(&spacebound_NumberFormatException_class);
    register_builtin(&spacebound_IllegalStateException_class);
    register_builtin(&spacebound_IllegalMonitorStateException_class);
    register_builtin(&spacebound_IllegalThreadStateException_class);
    register_builtin(&spacebound_Error_class);
    register_builtin(&spacebound_AssertionError_class);
    register_builtin(&spacebound_VirtualMachineError_class);
    register_builtin(&spacebound_InternalError_class);
    register_builtin(&spacebound_OutOfMemoryError_class);
    register_builtin(&spacebound_StackOverflowError_class);
    register_builtin(&spacebound_LinkageError_class);
    register_builtin(&spacebound_ExceptionInInitializerError_class);
    register_builtin(&spacebound_ReflectiveOperationException_class);
    register_builtin(&spacebound_InvocationTargetException_class);
    register_builtin(&spacebound_NoSuchMethodException_class);
    register_builtin(&spacebound_NoSuchFieldException_class);
    register_builtin(&spacebound_InstantiationException_class);
    register_builtin(&spacebound_TypeNotPresentException_class);
    register_builtin(&spacebound_IllegalAccessException_class);
    register_builtin(&spacebound_NoClassDefFoundError_class);
    register_builtin(&spacebound_NoSuchElementException_class);
    register_builtin(&spacebound_UnsupportedEncodingException_class);
    register_builtin(&spacebound_Runtime_class);
    register_builtin(&spacebound_Module_class);
    register_primitive_arrays();
    register_builtin_enum_tables();
    // JDK supertypes of the builtin value classes, for instanceof,
    // checkcast, and array stores.
    static const char *string_ifaces[] = {"java/io/Serializable", "java/lang/Comparable", "java/lang/CharSequence",
                                         "java/lang/constant/Constable", "java/lang/constant/ConstantDesc"};
    static const char *builder_ifaces[] = {"java/io/Serializable", "java/lang/Appendable", "java/lang/CharSequence",
                                          "java/lang/Comparable"};
    static const char *enum_ifaces[] = {"java/lang/Comparable", "java/io/Serializable", "java/lang/constant/Constable"};
    static const char *number_ifaces[] = {"java/io/Serializable"};
    static const char *class_ifaces[] = {
        "java/io/Serializable", "java/lang/reflect/GenericDeclaration", "java/lang/reflect/Type",
        "java/lang/reflect/AnnotatedElement", "java/lang/invoke/TypeDescriptor$OfField",
        "java/lang/invoke/TypeDescriptor", "java/lang/constant/Constable"};
    static const char *executable_ifaces[] = {
        "java/lang/reflect/Member", "java/lang/reflect/GenericDeclaration", "java/lang/reflect/AnnotatedElement"};
    static const char *field_ifaces[] = {"java/lang/reflect/Member", "java/lang/reflect/AnnotatedElement"};
    static const char *annotated_ifaces[] = {"java/lang/reflect/AnnotatedElement"};
    static const char *box_ifaces[] = {"java/io/Serializable", "java/lang/Comparable", "java/lang/constant/Constable",
                                       "java/lang/constant/ConstantDesc"};
    static const char *set_ifaces[] = {"java/util/Collection", "java/lang/Iterable", "java/io/Serializable"};
    static const char *list_ifaces[] = {"java/util/SequencedCollection", "java/util/Collection", "java/lang/Iterable",
                                        "java/io/Serializable"};
    static const char *type_variable_ifaces[] = {"java/lang/reflect/Type", "java/lang/reflect/AnnotatedElement"};
    static const char *locale_ifaces[] = {"java/lang/Cloneable", "java/io/Serializable"};
    static const char *thread_ifaces[] = {"java/lang/Runnable"};
    spacebound_register_interfaces(&spacebound_TypeVariable_class, type_variable_ifaces, 2);
    spacebound_register_interfaces(&spacebound_GenericDeclaration_class, annotated_ifaces, 1);
    spacebound_register_interfaces(&spacebound_Locale_class, locale_ifaces, 2);
    spacebound_register_interfaces(&spacebound_Thread_class, thread_ifaces, 1);
    spacebound_register_interfaces(&spacebound_Throwable_class, number_ifaces, 1);
    spacebound_register_interfaces(&spacebound_AtomicBoolean_class, number_ifaces, 1);
    spacebound_register_interfaces(&spacebound_AtomicReference_class, number_ifaces, 1);
    spacebound_register_interfaces(&spacebound_LoggingLevel_class, number_ifaces, 1);
    spacebound_register_interfaces(&spacebound_Set_class, set_ifaces, 3);
    spacebound_register_interfaces(&spacebound_List_class, list_ifaces, 4);
    spacebound_register_interfaces(&spacebound_String_class, string_ifaces, 5);
    spacebound_register_interfaces(&spacebound_Class_class, class_ifaces, 7);
    spacebound_register_interfaces(&spacebound_AccessibleObject_class, annotated_ifaces, 1);
    spacebound_register_interfaces(&spacebound_Executable_class, executable_ifaces, 3);
    spacebound_register_interfaces(&spacebound_Field_class, field_ifaces, 2);
    spacebound_register_interfaces(&spacebound_Parameter_class, annotated_ifaces, 1);
    spacebound_register_interfaces(&spacebound_RecordComponent_class, annotated_ifaces, 1);
    spacebound_register_interfaces(&spacebound_StringBuilder_class, builder_ifaces, 4);
    spacebound_register_interfaces(&spacebound_StringBuffer_class, builder_ifaces, 4);
    spacebound_register_interfaces(&spacebound_Enum_class, enum_ifaces, 3);
    spacebound_register_interfaces(&spacebound_Number_class, number_ifaces, 1);
    spacebound_register_interfaces(&spacebound_DynamicProxy_class, number_ifaces, 1);
    spacebound_class_t *boxes[] = {&spacebound_Integer_class, &spacebound_Long_class,      &spacebound_Float_class,
                                 &spacebound_Double_class,  &spacebound_Byte_class,      &spacebound_Short_class,
                                 &spacebound_Character_class, &spacebound_Boolean_class};
    for (size_t i = 0; i < sizeof(boxes) / sizeof(boxes[0]); i++) {
        // Only the first four are constants of the class file format.
        spacebound_register_interfaces(boxes[i], box_ifaces, i < 4 ? 4 : 3);
    }
    describe_builtin_metadata();
}

void spacebound_register_class(spacebound_class_t *cls) {
    // Re-registration (same class linked twice) keeps the first entry.
    reg_t *known = find_registered(cls->name);
    if (known) {
        if (is_replaced_class(known->cls)) {
            known->cls = cls;
        } else if (known->cls == &spacebound_Enum_class) {
            known->cls = cls;
            use_enum_class(cls);
        }
        return;
    }
    register_builtin(cls);
}

// The class of a lambda has a name such as Main$$Lambda+0x0000a1b2c3d4e5f6.
static const char *hidden_part(const char *name) { return strstr(name, "$$Lambda+0x"); }

// A character of the name of a class, as Class.getName shows it.
static char name_char(const char *p) {
    return *p == '/' ? '.' : *p == '+' && p[1] == '0' && p[2] == 'x' ? '/' : *p;
}

// Room for any class name as Java source writes it: 65,535 bytes and 255 "[]".
#define SB_TYPE_NAME_MAX 66560

// Temporary C strings for the runtime's class-name operations. Class names may
// be as long as the JVM limit (65,535 bytes), so fixed 512-byte stack buffers
// would truncate or reject valid programs.
static char *name_copy_n(const char *s, size_t n) {
    char *out = malloc(n + 1);
    if (!out) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    if (n) {
        memcpy(out, s, n);
    }
    out[n] = '\0';
    return out;
}

// SB_TYPE_NAME_MAX bytes for the caller to free.
static char *name_scratch(void) {
    char *out = malloc(SB_TYPE_NAME_MAX);
    if (!out) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    return out;
}

static char *name_copy(const char *s) {
    return name_copy_n(s ? s : "", s ? strlen(s) : 0);
}

static char *dotted_name_copy(const char *binary) {
    if (!binary) {
        binary = "";
    }
    size_t len = strlen(binary);
    char *out = name_copy_n(binary, len);
    for (size_t i = 0; i < len; i++) {
        out[i] = name_char(binary + i);
    }
    return out;
}

static spacebound_class_t *outlined_class(const char *name);

spacebound_class_t *sb_lookup_class(const char *name) {
    reg_t *r = find_registered(name);
    if (!r) {
        ensure_registered(name);
        r = find_registered(name);
    }
    return r ? r->cls : outlined_class(name);
}

// Interface names registered with the class metadata. The class struct
// itself does not hold them; interfaces are a side table so existing field
// indexes do not move.
typedef struct iface_reg {
    spacebound_class_t *cls;
    const char **names;
    int count;
    struct iface_reg *next;
} iface_reg_t;

static iface_reg_t **iface_regs;

// Heap cells and class metadata are 8-byte aligned, so the low 3 bits are zero.
static size_t address_hash(const void *p) {
    uint64_t h = (uint64_t)(uintptr_t)p >> 3;
    h *= 0x9E3779B97F4A7C15ull;
    return (size_t)(h ^ (h >> 32));
}

// The identity hash code of an object that stays where it is: 31 bits of its
// address, mixed. The address alone has its low 3 bits zero (cells and class
// metadata are 8-byte aligned), and HashMap and ConcurrentHashMap take their
// bucket from the low bits.
static int address_identity_hash(const void *p) {
    return (int)((((uint64_t)(uintptr_t)p >> 3) * 0x9E3779B97F4A7C15ull) >> 33);
}

// The next entry of a class after `after`, or its first one.
static iface_reg_t *next_interfaces(const spacebound_class_t *cls, const iface_reg_t *after) {
    iface_reg_t *e = after ? after->next
                           : __atomic_load_n(&SB_LAZY_TABLE(iface_regs, CLASS_BUCKETS)[address_hash(cls) % CLASS_BUCKETS], __ATOMIC_ACQUIRE);
    while (e && e->cls != cls) {
        e = e->next;
    }
    return e;
}

void spacebound_register_interfaces(spacebound_class_t *cls, const char **names, int count) {
    if (!cls || !names || count <= 0) {
        return;
    }
    iface_reg_t *e = malloc(sizeof(iface_reg_t));
    if (!e) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    e->cls = cls;
    e->names = names;
    e->count = count;
    iface_reg_t **bucket = &SB_LAZY_TABLE(iface_regs, CLASS_BUCKETS)[address_hash(cls) % CLASS_BUCKETS];
    pthread_mutex_lock(&class_tables_mu);
    e->next = *bucket;
    __atomic_store_n(bucket, e, __ATOMIC_RELEASE);
    pthread_mutex_unlock(&class_tables_mu);
    forget_type_checks();
}

static int registered_interface(spacebound_class_t *cls, const char *parent) {
    iface_reg_t *e = next_interfaces(cls, NULL);
    for (int i = 0; e && i < e->count; i++) {
        if (e->names[i] && strcmp(e->names[i], parent) == 0) {
            return 1;
        }
    }
    return 0;
}

int spacebound_is_subclass(const char *child, const char *parent) {
    if (strcmp(child, parent) == 0) {
        return 1;
    }
    spacebound_class_t *c = sb_lookup_class(child);
    if (!c) {
        // Runtime-only classes (sockets, readers) are not registered; they
        // are still Objects. Names without a package are primitives.
        return strcmp(parent, "java/lang/Object") == 0 && strchr(child, '/') != NULL;
    }
    // Arrays implement Cloneable and Serializable (any dimensionality).
    if (child[0] == '['
        && (strcmp(parent, "java/lang/Object") == 0 || strcmp(parent, "java/lang/Cloneable") == 0
            || strcmp(parent, "java/io/Serializable") == 0)) {
        return 1;
    }
    for (spacebound_class_t *s = c; s; s = s->super) {
        if (s != c && strcmp(s->name, parent) == 0) {
            return 1;
        }
        if (registered_interface(s, parent)) {
            return 1;
        }
    }
    return 0;
}

// ---------------------------------------------------------------------------
// Allocation.
// ---------------------------------------------------------------------------

static _Thread_local int spacebound_raising_oom = 0;

// Throws OutOfMemoryError when the collector found no memory for the
// allocation, below SPACEBOUND_MAX_HEAP or at all. The memory it returns is
// valid, and compiled code checks for the exception right after the
// allocation. NULL only when there was no memory at all and the caller can
// return the pending error; without that, the process ends.
__attribute__((noinline)) static void *alloc_exhausted(void *p, int nullable) {
    int failed = sb_gc_exhausted;
    sb_gc_exhausted = 0;
    if (failed && !spacebound_raising_oom && !spacebound_pending) {
        spacebound_raising_oom = 1;
        sb_gc_limit_bypass++;
        spacebound_throw_builtin("java/lang/OutOfMemoryError", "Java heap space");
        sb_gc_limit_bypass--;
        spacebound_raising_oom = 0;
    }
    if (!p && (!nullable || !spacebound_pending)) {
        sb_gc_out_of_memory(NULL);
    }
    return p;
}

static inline void *alloc_checked(int64_t size, int kind, int nullable) {
    void *p = nullable ? sb_gc_alloc_or_fail((size_t)size, kind) : sb_gc_alloc((size_t)size, kind);
    if (__builtin_expect(!p || sb_gc_alarm, 0)) {
        return alloc_exhausted(p, nullable);
    }
    return p;
}

static void *alloc_kind(int64_t size, int kind) {
    return alloc_checked(size, kind, 0);
}

void *spacebound_alloc(int64_t size) {
    return alloc_kind(size, SB_GC_OBJECT);
}

// For values without references: strings and primitive arrays.
void *sb_alloc_atomic(int64_t size) {
    return alloc_kind(size, SB_GC_ATOMIC);
}

// For objects that own native resources; sb_gc_release frees those. The
// class pointer must be set before the next allocation.
static void *alloc_native(int64_t size) {
    return alloc_kind(size, SB_GC_NATIVE);
}

// For structs that the runtime changes later, and that a program has few of.
// The collector always scans them, so the changes need no sb_gc_touch.
static void *alloc_struct(int64_t size) {
    return alloc_kind(size, SB_GC_STRUCT);
}

// Buffer of `count` references. The collector scans it, unlike malloc
// memory, and frees it.
static void **alloc_refs(size_t count) {
    return alloc_kind((int64_t)(count * sizeof(void *)), SB_GC_REFS);
}

static void **grow_refs(void **old, size_t count, size_t capacity) {
    void **grown = alloc_refs(capacity);
    if (count > 0) {
        memcpy(grown, old, count * sizeof(void *));
    }
    return grown;
}

// Process-lifetime singletons (box caches, Locale and Level constants).
// They live outside the collected heap; their words are roots.
typedef struct immortal {
    struct immortal *next;
    size_t size;
    void *data[];
} immortal_t;

static _Atomic(immortal_t *) immortals = NULL;

static void *alloc_immortal(size_t size) {
    immortal_t *n = calloc(1, sizeof(immortal_t) + size);
    if (!n) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    n->size = size;
    n->next = atomic_load(&immortals);
    while (!atomic_compare_exchange_weak(&immortals, &n->next, n)) {
    }
    return n->data;
}

// Tables of static reference fields, one per compiled module.
typedef struct static_roots {
    void ***fields;
    int count;
    struct static_roots *next;
} static_roots_t;

static static_roots_t *static_roots = NULL;

void spacebound_gc_register_statics(void ***fields, int count) {
    // Runs in module constructors, before any other thread exists.
    static_roots_t *e = malloc(sizeof(static_roots_t));
    if (!e) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    e->fields = fields;
    e->count = count;
    e->next = static_roots;
    static_roots = e;
}

// ---------------------------------------------------------------------------
// The calls on the stack, and the pending exception.
// ---------------------------------------------------------------------------

// Compiled methods keep no record of themselves. The frame pointers lead from
// each function to its caller and to the place in it where the call returns,
// and the compiler's tables say which method and line that place is. See
// LineTables.swift for what is in them. An address in a table is the distance
// to it from the field, so the loader has nothing to do.
typedef struct {
    int32_t code;
    int32_t place;
} spacebound_method_t;

typedef struct {
    int32_t number;
    int32_t unit;
    char name[];
} method_place_t;

typedef struct {
    int32_t lines;
    int32_t file; // where in `text` it is; 0 if the class doesn't tell
    char text[]; // the class, and then the file
} method_unit_t;

#define FROM_FIELD(field) ((const char *)&(field) + (field))

// The compiler's sections. The linker names where they start and end.
#ifdef __APPLE__
extern const spacebound_method_t methods_start[] __asm("section$start$__TEXT$__sb_methods");
extern const spacebound_method_t methods_end[] __asm("section$end$__TEXT$__sb_methods");
#else
extern const spacebound_method_t methods_start[] __asm("__start_sb_methods") __attribute__((weak, visibility("hidden")));
extern const spacebound_method_t methods_end[] __asm("__stop_sb_methods") __attribute__((weak, visibility("hidden")));
#endif


// All methods, by address. Linkers keep the order of the code in the table, so
// the table itself mostly does.
static struct {
    pthread_once_t once;
    const spacebound_method_t **sorted;
    size_t count;
} method_table = {PTHREAD_ONCE_INIT, NULL, 0};

static int compare_methods(const void *a, const void *b) {
    const char *x = FROM_FIELD((*(const spacebound_method_t *const *)a)->code);
    const char *y = FROM_FIELD((*(const spacebound_method_t *const *)b)->code);
    return x < y ? -1 : x > y;
}

static void find_methods(void) {
    size_t count = methods_start ? (size_t)(methods_end - methods_start) : 0;
    method_table.count = count;
    int in_order = 1;
    for (size_t i = 1; i < count && in_order; i++) {
        in_order = FROM_FIELD(methods_start[i - 1].code) <= FROM_FIELD(methods_start[i].code);
    }
    if (in_order) {
        return;
    }
    method_table.sorted = malloc(count * sizeof(*method_table.sorted));
    if (!method_table.sorted) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (size_t i = 0; i < count; i++) {
        method_table.sorted[i] = &methods_start[i];
    }
    qsort(method_table.sorted, count, sizeof(*method_table.sorted), compare_methods);
}

static uint64_t read_leb(const uint8_t **at, int is_signed) {
    uint64_t value = 0;
    int shift = 0;
    uint8_t byte;
    do {
        byte = *(*at)++;
        value |= (uint64_t)(byte & 0x7F) << shift;
        shift += 7;
    } while (byte & 0x80);
    if (is_signed && (byte & 0x40) && shift < 64) {
        value |= ~(uint64_t)0 << shift;
    }
    return value;
}

// The compiled method with the call that returns to `address`, and how far into
// its code that is. NULL if the code there is something else.
static const method_place_t *find_method(uintptr_t address, size_t *offset) {
    pthread_once(&method_table.once, find_methods);
    // The call is right before the place where it returns to.
    const char *code = (const char *)address - 1;
    size_t low = 0;
    size_t high = method_table.count;
    while (low < high) {
        size_t middle = (low + high) / 2;
        const spacebound_method_t *m = method_table.sorted ? method_table.sorted[middle] : &methods_start[middle];
        if (FROM_FIELD(m->code) <= code) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    if (low == 0) {
        return NULL;
    }
    const spacebound_method_t *m = method_table.sorted ? method_table.sorted[low - 1] : &methods_start[low - 1];
    const method_place_t *method = (const method_place_t *)FROM_FIELD(m->place);
    const method_unit_t *unit = (const method_unit_t *)FROM_FIELD(method->unit);
    const uint32_t *lines = (const uint32_t *)FROM_FIELD(unit->lines);
    *offset = (size_t)(code - FROM_FIELD(m->code));
    return *offset < lines[2 * method->number + 1] ? method : NULL;
}

static call_place_t find_place(uintptr_t address) {
    size_t offset = 0;
    const method_place_t *method = find_method(address, &offset);
    if (!method) {
        return (call_place_t){"", "", NULL, -1};
    }
    const method_unit_t *unit = (const method_unit_t *)FROM_FIELD(method->unit);
    const char *lines = FROM_FIELD(unit->lines);
    const uint8_t *row = (const uint8_t *)lines + ((const uint32_t *)lines)[2 * method->number];
    size_t at = 0;
    int64_t line = 0;
    int64_t found = 1;
    uint64_t skipped;
    while ((skipped = read_leb(&row, 0)) != 0) {
        at += (size_t)skipped - 1;
        if (at > offset) {
            break;
        }
        line += (int64_t)read_leb(&row, 1);
        found = line;
    }
    return (call_place_t){unit->text, method->name, unit->file ? unit->text + unit->file : NULL, (int)found - 2};
}

// Thread.run is a function of the runtime. The ones that run are in this list.
typedef struct run_call {
    uintptr_t frame;
    struct run_call *outer;
} run_call_t;

static _Thread_local run_call_t *run_calls = NULL;


static const call_place_t thread_run_place = {"java.lang.Thread", "run", "Thread.java", -1};

static call_place_t place_of(const trace_entry_t *entry) {
    return entry->given ? *entry->given : find_place(entry->address);
}

// Goes from a function of the runtime outwards.
typedef struct {
    uintptr_t frame;
    const char *base; // of the stack
    const run_call_t *runs;
} call_walk_t;

static _Thread_local const char *stack_base = NULL;

#define WALK_FROM_HERE() ((call_walk_t){(uintptr_t)__builtin_frame_address(0), stack_base, run_calls})

// The next compiled method, with its place if `place` is not NULL. 0 at the
// end of the stack.
static int next_call(call_walk_t *walk, trace_entry_t *entry, call_place_t *place) {
    size_t offset;
    while (walk->frame && walk->frame % sizeof(void *) == 0 && (const char *)walk->frame + 2 * sizeof(void *) <= walk->base) {
        uintptr_t frame = walk->frame;
        if (walk->runs && walk->runs->frame == frame) {
            *entry = (trace_entry_t){0, &thread_run_place};
            if (place) {
                *place = thread_run_place;
            }
            walk->runs = walk->runs->outer;
            return 1;
        }
        const uintptr_t *link = (const uintptr_t *)frame;
        uintptr_t outer = link[0];
        uintptr_t address = link[1];
        walk->frame = outer > frame ? outer : 0;
        if (find_method(address, &offset)) {
            *entry = (trace_entry_t){address, NULL};
            if (place) {
                *place = find_place(address);
            }
            return 1;
        }
    }
    walk->frame = 0;
    return 0;
}

// All calls of a walk, the outermost first. The caller frees them. Keeps the
// innermost `most`.
static trace_entry_t *list_calls(call_walk_t walk, size_t most, size_t *count) {
    trace_entry_t some[64];
    trace_entry_t *all = some;
    size_t room = sizeof(some) / sizeof(some[0]);
    size_t used = 0;
    while (used < most && next_call(&walk, &all[used], NULL)) {
        if (++used == room) {
            room *= 2;
            trace_entry_t *grown = malloc(room * sizeof(trace_entry_t));
            if (!grown) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            memcpy(grown, all, used * sizeof(trace_entry_t));
            if (all != some) {
                free(all);
            }
            all = grown;
        }
    }
    *count = used;
    trace_entry_t *list = used ? malloc(used * sizeof(trace_entry_t)) : NULL;
    for (size_t i = 0; list && i < used; i++) {
        list[i] = all[used - 1 - i];
    }
    if (all != some) {
        free(all);
    }
    return list;
}

#ifdef __APPLE__
static void native_stack_bounds(void **top, size_t *size) {
    pthread_t self = pthread_self();
    *top = pthread_get_stackaddr_np(self);
    *size = pthread_get_stacksize_np(self);
}
#else
static void native_stack_bounds(void **top, size_t *size) {
    pthread_attr_t attr;
    void *base = NULL;
    *top = __builtin_frame_address(0);
    *size = 0;
    if (pthread_getattr_np(pthread_self(), &attr) == 0) {
        if (pthread_attr_getstack(&attr, &base, size) == 0 && base) {
            *top = (char *)base + *size;
        }
        pthread_attr_destroy(&attr);
    }
}
#endif

// What compiled methods compare their frame with. To stop the threads, a
// collection sets that of each above all addresses.
// The real one. The stack of a thread doesn't move, so the thread looks it up
// once, before it runs compiled code. On Linux, that reads a file for the main
// thread.
static _Thread_local const char *stack_limit = NULL;
// The lowest address of the stack, for the collector's checks.
static _Thread_local const char *stack_end = NULL;

// The bounds of the stack that runs this. Returns its base.
static void *measure_stack(void) {
    void *top = NULL;
    size_t size = 0;
    native_stack_bounds(&top, &size);
    stack_base = top;
    stack_end = (char *)top - (ptrdiff_t)size;
    // Leave a margin so the throw path itself still has stack.
    stack_limit = (char *)top - (ptrdiff_t)size + 64 * 1024;
    atomic_store(&spacebound_stack_limit, stack_limit);
    return top;
}

// Sets the limit to what it has to be now. Other threads change it only when
// they change the flag.
static void follow_stop(void) {
    atomic_store(&spacebound_stack_limit, stack_limit);
    if (atomic_load(&spacebound_gc_stop)) {
        atomic_store(&spacebound_stack_limit, (const char *)UINTPTR_MAX);
    }
}

// The start of a method comes here when a collection waits for this thread or
// the stack is nearly full.
void spacebound_enter_slow(void) {
    sb_gc_check();
    follow_stop();
    if ((const char *)__builtin_frame_address(0) < stack_limit) {
        spacebound_throw_builtin("java/lang/StackOverflowError", NULL);
    }
}

static _Thread_local void *pending_obj = NULL;
static _Thread_local const char *pending_class = NULL;
// The recorded message as a String object (or NULL), never a C string.
static _Thread_local void *pending_message = NULL;
static _Thread_local trace_entry_t *captured = NULL;
static _Thread_local size_t captured_count = 0;
static void *lookup_exception_message(void *obj);
static void remember_exception_message(void *obj, void *msg);
void sb_remember_exception_trace(void *obj, const trace_entry_t *trace, size_t count);
int sb_lookup_exception_trace(void *obj, const trace_entry_t **trace, size_t *count);

// Forward declarations (defined below).
static int is_builtin_exception_meta(spacebound_class_t *meta);
void *spacebound_new_string(const char *utf8, int len);
void *sb_new_text(const char *utf8, int len);


__attribute__((noinline)) static void capture(const char *class_name, void *message, void *obj) {
    pending_obj = obj;
    pending_class = class_name;
    pending_message = message;
    free(captured);
    captured = NULL;
    captured_count = 0;
    // Rethrow keeps the trace from the first throw, matching the JVM.
    const trace_entry_t *existing = NULL;
    size_t existing_count = 0;
    if (obj && sb_lookup_exception_trace(obj, &existing, &existing_count)) {
        if (existing_count > 0 && existing) {
            captured = malloc(existing_count * sizeof(trace_entry_t));
            if (captured) {
                memcpy(captured, existing, existing_count * sizeof(trace_entry_t));
                captured_count = existing_count;
            }
        }
        spacebound_pending = 1;
        return;
    }
    captured = list_calls(WALK_FROM_HERE(), SIZE_MAX, &captured_count);
    sb_remember_exception_trace(obj, captured, captured_count);
    spacebound_pending = 1;
}

void *spacebound_throw_obj(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    // Intrinsic exception structs carry {meta, message object}; real
    // objects have no message slot, so only builtins contribute one.
    void *message = lookup_exception_message(obj);
    if (!message && meta && is_builtin_exception_meta(meta)) {
        message = ((void **)obj)[1];
    }
    capture(meta ? meta->name : "java/lang/Throwable", message, obj);
    return NULL;
}

static void throw_builtin_message(const char *class_name, void *message_obj) {
    sb_gc_limit_bypass++;
    void *obj = NULL;
    // Allocate a real exception value so handlers can bind and rethrow it.
    spacebound_class_t *meta = sb_lookup_class(class_name);
    if (meta) {
        // Layout matches the intrinsic struct below: {meta, message object}.
        void **box = spacebound_alloc(16);
        box[0] = meta;
        box[1] = message_obj;
        obj = box;
        remember_exception_message(obj, message_obj);
    }
    capture(class_name, message_obj, obj);
    sb_gc_limit_bypass--;
}

void spacebound_throw_builtin(const char *class_name, const char *message) {
    sb_gc_limit_bypass++;
    void *message_obj = NULL;
    if (message) {
        message_obj = sb_new_text(message, (int)strlen(message));
    }
    throw_builtin_message(class_name, message_obj);
    sb_gc_limit_bypass--;
}

static void spacebound_throw_builtin_len(const char *class_name, const char *message, int len) {
    sb_gc_limit_bypass++;
    void *message_obj = NULL;
    if (message) {
        message_obj = sb_new_text(message, len);
    }
    throw_builtin_message(class_name, message_obj);
    sb_gc_limit_bypass--;
}

// Intrinsic exception layout: {meta, message}. Matches what
// spacebound_new_builtin_exception produces.
void spacebound_throw_arith(const char *message) {
    spacebound_throw_builtin("java/lang/ArithmeticException", message);
}

void *spacebound_new_builtin_exception(const char *class_name) {
    spacebound_class_t *meta = sb_lookup_class(class_name);
    if (!meta) {
        fprintf(stderr, "spacebound: unknown exception %s\n", class_name);
        exit(1);
    }
    void **box = spacebound_alloc(16);
    box[0] = meta;
    box[1] = NULL;
    // The constructor fills the trace after the call site line is known.
    // Filling here would freeze the previous line, and the constructor
    // fill would then keep that stale trace.
    return box;
}

// What the runtime knows about a throwable beyond its fields. Keyed by
// address, so the collector drops the record together with the object: a
// new exception at a reused address must not inherit an old message.
typedef struct exception_record {
    void *obj;
    void *message;
    void *cause;
    trace_entry_t *trace;
    size_t trace_count;
    void **suppressed;
    size_t suppressed_count;
    size_t suppressed_cap;
    int has_cause;
    int has_trace;
    int is_untraced; // made without a trace, which stays empty
    int is_unsuppressed; // made without a list of suppressed exceptions
    int marked; // the collector already visited the references above
    size_t young_cycle; // listed in young_records while this is sb_gc_cycles + 1
    struct exception_record *next;
    struct exception_record *young_next;
} exception_record_t;

static exception_record_t **exception_records = NULL;
static size_t exception_buckets = 0;
static size_t exception_count = 0;
// Records made or written since the last collection. Only they can refer to
// new objects, or be of one. Guarded by exception_memo_mu.
static exception_record_t *young_records = NULL;

static exception_record_t *list_young_record(exception_record_t *n) {
    if (n->young_cycle != sb_gc_cycles + 1) {
        n->young_cycle = sb_gc_cycles + 1;
        n->young_next = young_records;
        young_records = n;
    }
    return n;
}

// Guards the table shape and first writes. No allocation from the
// collected heap happens under it.
static pthread_mutex_t exception_memo_mu = PTHREAD_MUTEX_INITIALIZER;

// Caller holds exception_memo_mu. Callers that write a record ask to create
// it, which lists it as young.
static exception_record_t *exception_record_locked(void *obj, int create) {
    if (exception_buckets > 0) {
        for (exception_record_t *n = exception_records[address_hash(obj) & (exception_buckets - 1)]; n; n = n->next) {
            if (n->obj == obj) {
                return create ? list_young_record(n) : n;
            }
        }
    }
    if (!create) {
        return NULL;
    }
    if (exception_count >= exception_buckets) {
        size_t buckets = exception_buckets ? exception_buckets * 2 : 64;
        exception_record_t **table = calloc(buckets, sizeof(*table));
        if (!table) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        for (size_t i = 0; i < exception_buckets; i++) {
            exception_record_t *n = exception_records[i];
            while (n) {
                exception_record_t *next = n->next;
                size_t slot = address_hash(n->obj) & (buckets - 1);
                n->next = table[slot];
                table[slot] = n;
                n = next;
            }
        }
        free(exception_records);
        exception_records = table;
        exception_buckets = buckets;
    }
    exception_record_t *n = calloc(1, sizeof(exception_record_t));
    if (!n) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    size_t slot = address_hash(obj) & (exception_buckets - 1);
    n->obj = obj;
    n->next = exception_records[slot];
    exception_records[slot] = n;
    exception_count++;
    return list_young_record(n);
}

// The record stays valid while the caller can reach `obj`.
static exception_record_t *exception_record(void *obj, int create) {
    pthread_mutex_lock(&exception_memo_mu);
    exception_record_t *n = exception_record_locked(obj, create);
    pthread_mutex_unlock(&exception_memo_mu);
    return n;
}

static void remember_exception_trace_mode(void *obj, const trace_entry_t *trace, size_t count, int replace) {
    if (!obj) {
        return;
    }
    trace_entry_t *copy = NULL;
    if (count > 0 && trace) {
        copy = malloc(count * sizeof(trace_entry_t));
        if (!copy) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        memcpy(copy, trace, count * sizeof(trace_entry_t));
        sb_gc_note_external(count * sizeof(trace_entry_t));
    }
    pthread_mutex_lock(&exception_memo_mu);
    exception_record_t *n = exception_record_locked(obj, 1);
    if ((n->has_trace && !replace) || n->is_untraced) {
        free(copy);
    } else {
        free(n->trace);
        n->trace = copy;
        n->trace_count = count;
        n->has_trace = 1;
    }
    pthread_mutex_unlock(&exception_memo_mu);
}

void sb_remember_exception_trace(void *obj, const trace_entry_t *trace, size_t count) {
    remember_exception_trace_mode(obj, trace, count, 0);
}

int sb_lookup_exception_trace(void *obj, const trace_entry_t **trace, size_t *count) {
    exception_record_t *n = exception_record(obj, 0);
    if (n && n->has_trace) {
        *trace = n->trace;
        *count = n->trace_count;
        return 1;
    }
    *trace = NULL;
    *count = 0;
    return 0;
}

// True for the constructors running on `obj` itself. The JVM leaves them out
// of the trace.
static int is_own_constructor(void *obj, const trace_entry_t *frame) {
    call_place_t place = place_of(frame);
    if (strcmp(place.method, "<init>") != 0) {
        return 0;
    }
    for (spacebound_class_t *meta = *(spacebound_class_t **)obj; meta && meta->name; meta = meta->super) {
        const char *a = meta->name;
        const char *b = place.cls;
        while (*a && (*a == *b || (*a == '/' && *b == '.'))) {
            a++;
            b++;
        }
        if (!*a && !*b) {
            return 1;
        }
    }
    return 0;
}

// Throwable constructors fill the stack before any throw. printStackTrace
// of an exception that was never thrown still has to show those frames.
__attribute__((noinline)) static void fill_trace_now(void *obj, int replace) {
    if (!obj) {
        return;
    }
    const trace_entry_t *existing = NULL;
    size_t existing_count = 0;
    if (!replace && sb_lookup_exception_trace(obj, &existing, &existing_count)) {
        return;
    }
    size_t count = 0;
    trace_entry_t *copy = list_calls(WALK_FROM_HERE(), SIZE_MAX, &count);
    // A class can have its own `fillInStackTrace`, which the constructor calls.
    while (count > 0 && strcmp(place_of(&copy[count - 1]).method, "fillInStackTrace") == 0) {
        count--;
    }
    while (count > 0 && is_own_constructor(obj, &copy[count - 1])) {
        count--;
    }
    remember_exception_trace_mode(obj, copy, count, replace);
    free(copy);
}

static void *vtable_entry(void *obj, int slot);

// What the constructors of Throwable do. A class can override the method, and
// often does so to leave the trace out.
void spacebound_exception_fill_trace(void *obj) {
    void *fn = vtable_entry(obj, slot_fill_trace);
    if (fn && fn != (void *)spacebound_throwable_fill) {
        ((void *(*)(void *))fn)(obj);
        sb_remember_exception_trace(obj, NULL, 0);
        return;
    }
    fill_trace_now(obj, 0);
}

// Throwable.fillInStackTrace() for a receiver of any class.
void *spacebound_virtual_fill_trace(void *obj) {
    void *fn = vtable_entry(obj, slot_fill_trace);
    return fn ? ((void *(*)(void *))fn)(obj) : spacebound_throwable_fill(obj);
}

// Throwable(String, Throwable, boolean, boolean), without the first two.
void spacebound_exception_init_flags(void *obj, int is_suppressible, int is_traced) {
    if (is_traced) {
        spacebound_exception_fill_trace(obj);
    }
    pthread_mutex_lock(&exception_memo_mu);
    exception_record_t *n = exception_record_locked(obj, 1);
    n->is_unsuppressed = !is_suppressible;
    if (!is_traced) {
        n->has_trace = 1;
        n->is_untraced = 1;
    }
    pthread_mutex_unlock(&exception_memo_mu);
}

void spacebound_add_suppressed(void *exc, void *suppressed) {
    if (!exc) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (suppressed == exc) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "Self-suppression not permitted");
        return;
    }
    if (!suppressed) {
        spacebound_throw_builtin("java/lang/NullPointerException", "Cannot suppress a null exception.");
        return;
    }
    pthread_mutex_lock(&exception_memo_mu);
    exception_record_t *n = exception_record_locked(exc, 1);
    if (n->is_unsuppressed) {
        pthread_mutex_unlock(&exception_memo_mu);
        return;
    }
    if (n->suppressed_count == n->suppressed_cap) {
        size_t cap = n->suppressed_cap == 0 ? 2 : n->suppressed_cap * 2;
        void **items = realloc(n->suppressed, cap * sizeof(void *));
        if (!items) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        n->suppressed = items;
        n->suppressed_cap = cap;
    }
    n->suppressed[n->suppressed_count++] = suppressed;
    pthread_mutex_unlock(&exception_memo_mu);
}

static void remember_exception_message(void *obj, void *msg) {
    if (!obj) {
        return;
    }
    exception_record(obj, 1)->message = msg;
}

static void *lookup_exception_message(void *obj) {
    exception_record_t *n = exception_record(obj, 0);
    return n ? n->message : NULL;
}

void spacebound_exception_init_msg(void *exc, void *message) {
    if (exc) {
        ((void **)exc)[1] = message;
        sb_gc_touch((void **)exc + 1);
        remember_exception_message(exc, message);
    }
}

void spacebound_throw_aioobe(int index, int length) {
    char buf[96];
    snprintf(buf, sizeof(buf), "Index %d out of bounds for length %d", index, length);
    spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
}

// What compiled code calls where it finds a null.
void spacebound_throw_null(const char *message) {
    spacebound_throw_builtin("java/lang/NullPointerException", message);
}

static void throw_negative_array_size(int length) {
    char buf[16];
    snprintf(buf, sizeof(buf), "%d", length);
    spacebound_throw_builtin("java/lang/NegativeArraySizeException", buf);
}

static int is_subclass_of(spacebound_class_t *a, spacebound_class_t *b);

void spacebound_index_exception_init(void *exc, long long index) {
    char buf[64];
    spacebound_class_t *cls = *(spacebound_class_t **)exc;
    snprintf(buf, sizeof(buf), "%s out of range: %lld",
        is_subclass_of(cls, &spacebound_ArrayIndexOutOfBoundsException_class)    ? "Array index"
        : is_subclass_of(cls, &spacebound_StringIndexOutOfBoundsException_class) ? "String index"
                                                                                 : "Index",
        index);
    void *msg = sb_new_text(buf, (int)strlen(buf));
    spacebound_exception_init_msg(exc, msg);
}

int spacebound_has_pending(void) {
    return spacebound_pending;
}

// Cause of the most recent ExceptionInInitializerError, for the report.
static _Thread_local void *eiie_obj = NULL;
static _Thread_local const char *eiie_cause_class = NULL;
static _Thread_local void *eiie_cause_message = NULL;
static _Thread_local trace_entry_t *eiie_cause_trace = NULL;
static _Thread_local size_t eiie_cause_count = 0;

// Class initialization, JVMS 5.5. A guard's state is 0 before, 1 while one
// thread runs the initializer, 2 after it, and 3 when it failed. A thread
// that needs a class another thread is initializing waits for it; the
// initializing thread itself goes on.
typedef struct clinit_frame {
    _Atomic uint8_t *state;
    struct clinit_frame *next;
} clinit_frame_t;

static _Thread_local clinit_frame_t *clinit_running = NULL;
static pthread_mutex_t clinit_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t clinit_cv = PTHREAD_COND_INITIALIZER;

// 1 when the caller must run the initializer and then call
// spacebound_clinit_end, 3 when the class is erroneous, else the class can be
// used.
int spacebound_clinit_begin(void *guard) {
    _Atomic uint8_t *state = guard;
    for (clinit_frame_t *f = clinit_running; f; f = f->next) {
        if (f->state == state) {
            return 0;
        }
    }
    clinit_frame_t *frame = malloc(sizeof(clinit_frame_t));
    if (!frame) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (;;) {
        uint8_t seen = 0;
        if (atomic_compare_exchange_strong(state, &seen, 1)) {
            frame->state = state;
            frame->next = clinit_running;
            clinit_running = frame;
            return 1;
        }
        if (seen != 1) {
            free(frame);
            return seen;
        }
        sb_gc_enter_safe();
        pthread_mutex_lock(&clinit_mu);
        while (atomic_load(state) == 1) {
            pthread_cond_wait(&clinit_cv, &clinit_mu);
        }
        pthread_mutex_unlock(&clinit_mu);
        sb_gc_leave_safe();
    }
}

void spacebound_clinit_end(void *guard, int outcome) {
    _Atomic uint8_t *state = guard;
    clinit_frame_t *frame = clinit_running;
    clinit_running = frame->next;
    free(frame);
    pthread_mutex_lock(&clinit_mu);
    atomic_store(state, (uint8_t)outcome);
    pthread_cond_broadcast(&clinit_cv);
    pthread_mutex_unlock(&clinit_mu);
}

// What the cause of a later NoClassDefFoundError says, for each class whose
// initialization failed. There are few, and they stay.
typedef struct clinit_failure {
    const char *class_name;
    char *text;
    trace_entry_t *trace;
    size_t count;
    struct clinit_failure *next;
} clinit_failure_t;

static _Atomic(clinit_failure_t *) clinit_failures = NULL;

static const char *current_thread_name(void);

static void record_clinit_failure(const char *class_name) {
    int length = 0;
    const char *message = pending_message ? sb_string_bytes(pending_message, &length) : NULL;
    const char *thread = current_thread_name();
    clinit_failure_t *failure = malloc(sizeof(clinit_failure_t));
    size_t size = strlen(pending_class) + (size_t)length + strlen(thread) + 40;
    if (!failure || !(failure->text = malloc(size))) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int used = snprintf(failure->text, size, "Exception %s", pending_class);
    for (int i = 0; i < used; i++) {
        if (failure->text[i] == '/') {
            failure->text[i] = '.';
        }
    }
    snprintf(failure->text + used, size - (size_t)used, "%s%.*s [in thread \"%s\"]", message ? ": " : "", length,
        message ? message : "", thread);
    failure->class_name = class_name;
    failure->count = captured_count;
    failure->trace = malloc((captured_count + 1) * sizeof(trace_entry_t));
    if (failure->trace && captured_count) {
        memcpy(failure->trace, captured, captured_count * sizeof(trace_entry_t));
    }
    failure->next = atomic_load(&clinit_failures);
    while (!atomic_compare_exchange_weak(&clinit_failures, &failure->next, failure)) {
    }
}

// The pending exception ended the initialization of a class. It comes from the
// initializer of the class itself, or from one that had to run before.
void spacebound_clinit_failed(const char *class_name, int is_own) {
    if (spacebound_pending && pending_class) {
        record_clinit_failure(class_name);
    }
    if (!is_own) {
        return;
    }
    if (!spacebound_pending || !pending_class || spacebound_is_subclass(pending_class, "java/lang/Error")) {
        return;
    }
    void *cause = pending_obj;
    free(eiie_cause_trace);
    eiie_cause_class = pending_class;
    eiie_cause_message = pending_message;
    eiie_cause_trace = captured;
    eiie_cause_count = captured_count;
    captured = NULL;
    captured_count = 0;
    void *exc = spacebound_new_builtin_exception("java/lang/ExceptionInInitializerError");
    spacebound_exception_set_cause(exc, cause);
    capture("java/lang/ExceptionInInitializerError", NULL, exc);
    eiie_obj = exc;
}

static int meta_is_throwable(spacebound_class_t *meta) {
    for (spacebound_class_t *cur = meta; cur; cur = cur->super) {
        if (cur->name && strcmp(cur->name, "java/lang/Throwable") == 0) {
            return 1;
        }
    }
    return 0;
}

void spacebound_clinit_erroneous(const char *class_name) {
    const char *prefix = "Could not initialize class ";
    size_t prefix_len = strlen(prefix);
    char *buf = malloc(prefix_len + strlen(class_name) + 1);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    memcpy(buf, prefix, prefix_len);
    strcpy(buf + prefix_len, class_name);
    int n = (int)strlen(buf);
    for (int i = 0; i < n; i++) {
        if (buf[i] == '/') {
            buf[i] = '.';
        }
    }
    void *ncdfe = spacebound_new_builtin_exception("java/lang/NoClassDefFoundError");
    void *msg = sb_new_text(buf, n);
    free(buf);
    spacebound_exception_init_msg(ncdfe, msg);
    // JDK 21 records a fresh ExceptionInInitializerError as the cause.
    // That wrapper's message names the original failure; its own cause is null.
    for (clinit_failure_t *failure = atomic_load(&clinit_failures); failure; failure = failure->next) {
        if (strcmp(failure->class_name, class_name) == 0) {
            void *wrapper = spacebound_new_builtin_exception("java/lang/ExceptionInInitializerError");
            spacebound_exception_init_msg(
                wrapper, sb_new_text(failure->text, (int)strlen(failure->text)));
            remember_exception_trace_mode(wrapper, failure->trace, failure->trace ? failure->count : 0, 1);
            spacebound_exception_set_cause(ncdfe, wrapper);
            break;
        }
    }
    spacebound_throw_obj(ncdfe);
}

void spacebound_throw_missing_class(const char *class_name) {
    const char *element = class_name;
    int len = (int)strlen(class_name);
    if (class_name[0] == '[') {
        element += strspn(class_name, "[") + 1;
        len = (int)strlen(element) - 1; // without the ';'
    }
    char *dotted = malloc((size_t)len + 1);
    if (!dotted) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < len; i++) {
        dotted[i] = element[i] == '/' ? '.' : element[i];
    }
    void *cause = spacebound_new_builtin_exception("java/lang/ClassNotFoundException");
    spacebound_exception_init_msg(cause, spacebound_new_string(dotted, len));
    spacebound_throwable_fill(cause);
    free(dotted);
    void *error = spacebound_new_builtin_exception("java/lang/NoClassDefFoundError");
    spacebound_exception_init_msg(error, spacebound_new_string(class_name, (int)strlen(class_name)));
    spacebound_exception_set_cause(error, cause);
    spacebound_throw_obj(error);
}

void *spacebound_catch_value(void) {
    return pending_obj;
}

int spacebound_catch_matches(const char *catch_name) {
    if (!catch_name) {
        return 1;
    }
    if (!pending_class) {
        return 0;
    }
    return spacebound_is_subclass(pending_class, catch_name);
}

void *spacebound_recorded_message(void) {
    // getMessage semantics: the recorded message String, or null.
    return pending_message;
}

void spacebound_exception_set_cause(void *exc, void *cause) {
    if (!exc) {
        return;
    }
    exception_record_t *n = exception_record(exc, 1);
    n->cause = cause;
    n->has_cause = 1;
}

void *spacebound_exception_get_cause(void *exc) {
    if (!exc) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    exception_record_t *n = exception_record(exc, 0);
    return n ? n->cause : NULL;
}

void *spacebound_exception_get_message(void *exc) {
    if (!exc) {
        return NULL;
    }
    void *stored = lookup_exception_message(exc);
    if (stored) {
        return stored;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)exc;
    if (meta && is_builtin_exception_meta(meta)) {
        return ((void **)exc)[1];
    }
    return NULL;
}

static int is_builtin_exception_meta(spacebound_class_t *meta) {
    return meta == &spacebound_Throwable_class || meta == &spacebound_Exception_class
        || meta == &spacebound_RuntimeException_class || meta == &spacebound_ArithmeticException_class
        || meta == &spacebound_NullPointerException_class
        || meta == &spacebound_IndexOutOfBoundsException_class
        || meta == &spacebound_ArrayIndexOutOfBoundsException_class
        || meta == &spacebound_StringIndexOutOfBoundsException_class
        || meta == &spacebound_NegativeArraySizeException_class || meta == &spacebound_ClassCastException_class
        || meta == &spacebound_ArrayStoreException_class || meta == &spacebound_IllegalArgumentException_class
        || meta == &spacebound_NumberFormatException_class
        || meta == &spacebound_IllegalStateException_class || meta == &spacebound_Error_class
        || meta == &spacebound_AssertionError_class
        || meta == &spacebound_VirtualMachineError_class
        || meta == &spacebound_InternalError_class
        || meta == &spacebound_OutOfMemoryError_class
        || meta == &spacebound_StackOverflowError_class || meta == &spacebound_MatchException_class
        || meta == &spacebound_LinkageError_class || meta == &spacebound_ExceptionInInitializerError_class
        || meta == &spacebound_NoClassDefFoundError_class
        || meta == &spacebound_IOException_class || meta == &spacebound_InterruptedException_class
        || meta == &spacebound_InterruptedIOException_class
        || meta == &spacebound_SocketTimeoutException_class
        || meta == &spacebound_ClassNotFoundException_class
        || meta == &spacebound_NoSuchMethodException_class
        || meta == &spacebound_UnsupportedEncodingException_class;
}

static void print_dotted(FILE *out, const char *binary_name) {
    for (const char *p = binary_name; *p; p++) {
        fputc(name_char(p), out);
    }
}

static int same_frame(const trace_entry_t *a, const trace_entry_t *b) {
    if (a->address == b->address && a->given == b->given) {
        return 1;
    }
    call_place_t x = place_of(a);
    call_place_t y = place_of(b);
    return x.line == y.line && strcmp(x.cls, y.cls) == 0 && strcmp(x.method, y.method) == 0;
}

static void write_trace_indent(FILE *out, int indent) {
    for (int i = 0; i < indent; i++) {
        fputc('\t', out);
    }
}


static const char *throwable_class_name(void *obj, const char *fallback) {
    if (obj) {
        spacebound_class_t *meta = *(spacebound_class_t **)obj;
        if (meta && meta->name) {
            return meta->name;
        }
    }
    return fallback ? fallback : "java/lang/Throwable";
}

static void spacebound_clear_pending(void);

// Calls compiled code, such as an override of `toString`, for a report. That
// code must not see the exception being reported as pending, so the pending
// state steps aside for the call. NULL if the call throws.
static void *shielded_call(void *(*function)(void *), void *obj) {
    int saved_pending = spacebound_pending;
    trace_entry_t *saved_trace = captured;
    size_t saved_count = captured_count;
    void *saved_obj = pending_obj;
    const char *saved_class = pending_class;
    void *saved_message = pending_message;
    captured = NULL;
    spacebound_clear_pending();
    void *result = function(obj);
    if (spacebound_pending) {
        spacebound_clear_pending();
        result = NULL;
    }
    captured = saved_trace;
    captured_count = saved_count;
    pending_obj = saved_obj;
    pending_class = saved_class;
    pending_message = saved_message;
    spacebound_pending = saved_pending;
    return result;
}

static string_t *throwable_text(void *obj) {
    return obj ? shielded_call(spacebound_virtual_tostring, obj) : NULL;
}

static const char *module_of_dotted(const char *class_name);

static void print_trace_entry(FILE *out, const trace_entry_t *entry) {
    call_place_t place = place_of(entry);
    const call_place_t *f = &place;
    const char *module = module_of_dotted(f->cls);
    fprintf(out, "\tat %s%s%s.%s(", module ? module : "", module ? "/" : "", f->cls, f->method);
    if (f->line == -2) {
        fprintf(out, "Native Method)\n");
    } else if (f->file && f->line >= 0) {
        fprintf(out, "%s:%d)\n", f->file, f->line);
    } else {
        fprintf(out, "%s)\n", f->file ? f->file : "Unknown Source");
    }
}

// The calls that led to an abort, innermost first.
__attribute__((noinline)) static void print_current_frames(void) {
    call_walk_t walk = WALK_FROM_HERE();
    trace_entry_t entry;
    for (int i = 0; i < 40 && next_call(&walk, &entry, NULL); i++) {
        print_trace_entry(stderr, &entry);
    }
}

// `shared` outermost frames are also in the enclosing trace; the JVM folds
// them into "... n more". `indent` is the extra tab depth of a suppressed trace.
// `obj` is null for an exception the runtime threw without an object.
static void report_throwable(FILE *out, void *obj, const char *cls, void *message, const trace_entry_t *trace,
                             size_t count, size_t shared, int indent) {
    string_t *text = throwable_text(obj);
    if (text) {
        fprintf(out, "%.*s", sb_string_utf8_length(text), sb_string_utf8(text));
    } else {
        print_dotted(out, throwable_class_name(obj, cls));
        if (message) {
            string_t *m = message;
            fprintf(out, ": %.*s", sb_string_utf8_length(m), sb_string_utf8(m));
        }
    }
    fprintf(out, "\n");
    for (size_t i = count; i > shared; i--) {
        const trace_entry_t *f = &trace[i - 1];
        write_trace_indent(out, indent);
        print_trace_entry(out, f);
    }
    if (shared > 0) {
        write_trace_indent(out, indent);
        fprintf(out, "\t... %zu more\n", shared);
    }
}

static size_t shared_frame_count(const trace_entry_t *inner, size_t inner_count,
                                 const trace_entry_t *outer, size_t outer_count) {
    size_t shared = 0;
    while (shared < inner_count && shared < outer_count && inner && outer
           && same_frame(&inner[shared], &outer[shared])) {
        shared++;
    }
    return shared;
}

// What was printed, in the order of printing, so that a circle of causes ends.
typedef struct {
    void **objects;
    size_t count, capacity;
} printed_t;

static int was_printed(printed_t *printed, void *obj) {
    for (size_t i = 0; i < printed->count; i++) {
        if (printed->objects[i] == obj) {
            return 1;
        }
    }
    if (printed->count == printed->capacity) {
        printed->capacity = printed->capacity ? printed->capacity * 2 : 16;
        printed->objects = realloc(printed->objects, printed->capacity * sizeof(void *));
        if (!printed->objects) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
    }
    sb_gc_stay(obj); // the list compares addresses
    printed->objects[printed->count++] = obj;
    return 0;
}

static void report_enclosed(FILE *out, void *obj, const char *caption, const trace_entry_t *enclosing,
    size_t enclosing_count, int indent, printed_t *printed);

// The suppressed exceptions and the cause, which follow the trace.
static void report_attached(
    FILE *out, void *obj, const trace_entry_t *trace, size_t count, int indent, printed_t *printed) {
    exception_record_t *list = exception_record(obj, 0);
    for (size_t i = 0; list && i < list->suppressed_count; i++) {
        report_enclosed(out, list->suppressed[i], "Suppressed: ", trace, count, indent + 1, printed);
    }
    void *cause = obj ? shielded_call(spacebound_virtual_get_cause, obj) : NULL;
    if (cause && cause != obj) {
        report_enclosed(out, cause, "Caused by: ", trace, count, indent, printed);
    }
}

static void report_enclosed(FILE *out, void *obj, const char *caption, const trace_entry_t *enclosing,
    size_t enclosing_count, int indent, printed_t *printed) {
    write_trace_indent(out, indent);
    fprintf(out, "%s", caption);
    if (was_printed(printed, obj)) {
        string_t *text = throwable_text(obj);
        fprintf(out, "[CIRCULAR REFERENCE: %.*s]\n", text ? sb_string_utf8_length(text) : 0, text ? sb_string_utf8(text) : "");
        return;
    }
    const trace_entry_t *trace = NULL;
    size_t count = 0;
    sb_lookup_exception_trace(obj, &trace, &count);
    size_t shared = shared_frame_count(trace, count, enclosing, enclosing_count);
    report_throwable(out, obj, NULL, NULL, trace, count, shared, indent);
    report_attached(out, obj, trace, count, indent, printed);
}

static void report_all_attached(FILE *out, void *obj, const trace_entry_t *trace, size_t count) {
    printed_t printed = {NULL, 0, 0};
    was_printed(&printed, obj);
    report_attached(out, obj, trace, count, 0, &printed);
    free(printed.objects);
}

void spacebound_report_thread(const char *name) {
    fprintf(stderr, "Exception in thread \"%s\" ", name ? name : "main");
    report_throwable(stderr, pending_obj, pending_class, pending_message, captured, captured_count, 0, 0);
    if (pending_obj && pending_obj == eiie_obj) {
        // Traces are stored outermost first.
        size_t shared = shared_frame_count(eiie_cause_trace, eiie_cause_count, captured, captured_count);
        fprintf(stderr, "Caused by: ");
        report_throwable(stderr, NULL, eiie_cause_class, eiie_cause_message, eiie_cause_trace, eiie_cause_count, shared, 0);
    } else {
        report_all_attached(stderr, pending_obj, captured, captured_count);
    }
}

static void spacebound_clear_pending(void) {
    free(captured);
    captured = NULL;
    captured_count = 0;
    pending_obj = NULL;
    pending_class = NULL;
    pending_message = NULL;
    spacebound_pending = 0;
}

void spacebound_abstract_error(void) {
    fprintf(stderr, "Exception in thread \"main\" java.lang.AbstractMethodError\n");
    exit(1);
}

void spacebound_trap_abstract(void) {
    spacebound_abstract_error();
}

void spacebound_trap_omitted(void) {
    fprintf(stderr, "spacebound: virtual call reached a method omitted from this closed image\n");
    print_current_frames();
    abort();
}

void spacebound_trap_unimplemented_jdk(const char *method) {
    fprintf(stderr, "spacebound: reached JDK method outside the verified subset: %s\n", method);
    print_current_frames();
    abort();
}

int spacebound_is_big_endian(void) {
    const unsigned short probe = 0x0100;
    return *(const unsigned char *)&probe == 0x01;
}

// ---------------------------------------------------------------------------
// Object defaults.
// ---------------------------------------------------------------------------

// A default build compiles `java.lang.Enum` from the JDK with its own metadata,
// so match by name as well as by the builtin symbol.
static int meta_is_enum_root(spacebound_class_t *meta) {
    return meta == &spacebound_Enum_class
        || (meta && meta->name && strcmp(meta->name, "java/lang/Enum") == 0);
}

static int meta_is_enum(spacebound_class_t *meta) {
    for (spacebound_class_t *s = meta; s; s = s->super) {
        if (meta_is_enum_root(s)) {
            return s != meta;
        }
    }
    return 0;
}

static void *vtable_entry(void *obj, int slot) {
    if (!obj || slot < 0) {
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    if (!meta || !meta->vtable || slot >= meta->vtable_len) {
        return NULL;
    }
    return meta->vtable[slot];
}

void *spacebound_object_tostring(void *obj);

void *spacebound_virtual_tostring(void *obj) {
    if (!obj) {
        return spacebound_string_null();
    }
    void *fn = vtable_entry(obj, spacebound_slot_tostring);
    if (fn && fn != (void *)spacebound_object_tostring) {
        void *(*call)(void *) = (void *(*)(void *))fn;
        return call(obj);
    }
    return spacebound_object_tostring(obj);
}

// Built-in exceptions have no vtable and no overrides.
static void *call_throwable_method(void *obj, int slot, void *(*implementation)(void *)) {
    void *fn = obj ? vtable_entry(obj, slot) : NULL;
    return fn ? ((void *(*)(void *))fn)(obj) : implementation(obj);
}

void *spacebound_virtual_get_message(void *obj) {
    return call_throwable_method(obj, slot_get_message, spacebound_exception_get_message);
}

void *spacebound_exception_get_localized_message(void *obj) {
    return spacebound_virtual_get_message(obj);
}

void *spacebound_virtual_get_localized_message(void *obj) {
    return call_throwable_method(
        obj, slot_get_localized_message, spacebound_exception_get_localized_message);
}

void *spacebound_virtual_get_cause(void *obj) {
    return call_throwable_method(obj, slot_get_cause, spacebound_exception_get_cause);
}

// ExceptionInInitializerError.getException().
void *spacebound_initializer_error_cause(void *obj) {
    return spacebound_virtual_get_cause(obj);
}

int spacebound_virtual_equals(void *a, void *b) {
    if (a == b) {
        return 1;
    }
    if (!a || !b) {
        return 0;
    }
    void *fn = vtable_entry(a, spacebound_slot_equals);
    if (fn && fn != (void *)spacebound_object_equals) {
        int (*call)(void *, void *) = (int (*)(void *, void *))fn;
        return call(a, b);
    }
    return spacebound_object_equals(a, b);
}

int spacebound_virtual_hash(void *obj) {
    if (!obj) {
        return 0;
    }
    void *fn = vtable_entry(obj, spacebound_slot_hashcode);
    if (fn && fn != (void *)spacebound_object_hash) {
        int (*call)(void *) = (int (*)(void *))fn;
        return call(obj);
    }
    return spacebound_object_hash(obj);
}

// A lookup makes a new Method, Constructor, Field or Parameter each time, so
// two of the same member are equal by what they name.
static int is_reflect_member(spacebound_class_t *meta) {
    return meta == &spacebound_Method_class || meta == &spacebound_Constructor_class
        || meta == &spacebound_Field_class || meta == &spacebound_Parameter_class;
}

extern spacebound_class_t spacebound_Module_class;
void *spacebound_module_to_string(void *module);
void *spacebound_module_layer_to_string(void *obj);
void *spacebound_proxy_to_string(void *proxy);
int spacebound_proxy_equals(void *proxy, void *other);
int spacebound_proxy_hash(void *proxy);

// Thread, or a class that extends it.
static int is_thread_class(spacebound_class_t *cls) {
    while (cls && cls != &spacebound_Thread_class) {
        cls = cls->super;
    }
    return cls != NULL;
}

// The group of the main thread, if the program has asked for a group, and
// where the class ThreadGroup has its fields.
static void *_Atomic main_group = NULL;
static long long group_priority_offset, group_name_offset;

void spacebound_thread_set_main_group(void *group, long long priority_offset, long long name_offset) {
    group_priority_offset = priority_offset;
    group_name_offset = name_offset;
    atomic_store(&main_group, group);
}

static void *group_of(spacebound_thread_obj_t *t) {
    return t->group ? t->group : atomic_load(&main_group);
}

void *spacebound_thread_group(void *thread) {
    return ((spacebound_thread_obj_t *)thread)->group;
}

int spacebound_thread_is_terminated(void *thread) {
    spacebound_thread_obj_t *t = thread;
    pthread_mutex_lock(&t->sleep_mu);
    int finished = t->finished;
    pthread_mutex_unlock(&t->sleep_mu);
    return finished;
}

int spacebound_thread_is_virtual(void *thread);

// No thread of a group has a higher priority than the group allows.
static int allowed_priority(spacebound_thread_obj_t *t, int priority) {
    if (spacebound_thread_is_virtual(t)) {
        return 5;
    }
    void *group = group_of(t);
    int most = group ? __atomic_load_n((int *)((char *)group + group_priority_offset), __ATOMIC_RELAXED) : 10;
    return priority < most ? priority : most;
}

static void *thread_text(spacebound_thread_obj_t *t);

void *spacebound_object_tostring(void *obj) {
    if (!obj) {
        return spacebound_string_null();
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    if (is_thread_class(meta)) {
        return thread_text(obj);
    }
    if (meta == &spacebound_String_class) {
        return obj;
    }
    if (meta == &spacebound_Integer_class) {
        return spacebound_string_valueof_int(spacebound_integer_intvalue(obj));
    }
    if (meta == &spacebound_Long_class) {
        return spacebound_string_valueof_long(spacebound_long_longvalue(obj));
    }
    if (meta == &spacebound_Byte_class) {
        return spacebound_string_valueof_int(spacebound_byte_bytevalue(obj));
    }
    if (meta == &spacebound_Short_class) {
        return spacebound_string_valueof_int(spacebound_short_shortvalue(obj));
    }
    if (meta == &spacebound_Character_class) {
        return spacebound_string_valueof_char(spacebound_character_charvalue(obj));
    }
    if (meta == &spacebound_Float_class) {
        return spacebound_string_valueof_float((unsigned)spacebound_float_floatvalue(obj));
    }
    if (meta == &spacebound_Double_class) {
        return spacebound_string_valueof_double((unsigned long long)spacebound_double_doublevalue(obj));
    }
    if (meta == &spacebound_Boolean_class) {
        return spacebound_string_valueof_bool(spacebound_boolean_boolean_value(obj));
    }
    if (spacebound_is_builder_class(meta)) {
        return spacebound_sb_tostring(obj);
    }
    if (meta == &spacebound_Optional_class) {
        return spacebound_optional_tostring(obj);
    }
    if (meta == &spacebound_Locale_class) {
        return spacebound_locale_to_string(obj);
    }
    if (meta == &spacebound_Class_class) {
        return spacebound_class_to_string(obj);
    }
    if (is_reflect_member(meta)) {
        return spacebound_member_to_string(obj);
    }
    if (meta == &spacebound_RecordComponent_class) {
        return spacebound_component_to_string(obj);
    }
    if (meta == &spacebound_Module_class) {
        return spacebound_module_to_string(obj);
    }
    void *module_names = spacebound_module_layer_to_string(obj);
    if (module_names) {
        return module_names;
    }
    if (is_proxy_class(meta)) {
        return spacebound_proxy_to_string(obj);
    }
    void *atomic_text = spacebound_atomic_to_string(obj);
    if (atomic_text) {
        return atomic_text;
    }
    if (meta_is_throwable(meta)) {
        return spacebound_exception_tostring(obj);
    }
    if (meta_is_enum(meta)) {
        void *enum_name = spacebound_enum_name(obj);
        if (enum_name) {
            spacebound_class_t *name_meta = *(spacebound_class_t **)enum_name;
            if (name_meta == &spacebound_String_class) {
                return enum_name;
            }
        }
    }
    const char *name = (meta && meta->name) ? meta->name : "java/lang/Object";
    int hash = spacebound_virtual_hash(obj);
    if (spacebound_pending) {
        return NULL;
    }
    char *buf = malloc(strlen(name) + 24);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    size_t pos = 0;
    for (const char *p = name; *p; p++) {
        buf[pos++] = name_char(p);
    }
    pos += (size_t)snprintf(buf + pos, 24, "@%x", (unsigned)hash);
    void *text = sb_new_text(buf, (int)pos);
    free(buf);
    return text;
}

// Builtin boxes keep their value at offset 8: an int32 for the int-like
// boxes and Float bits, an int64 for Long and Double bits.
static int is_box_meta(spacebound_class_t *meta) {
    return meta == &spacebound_Integer_class || meta == &spacebound_Long_class || meta == &spacebound_Byte_class
        || meta == &spacebound_Short_class || meta == &spacebound_Character_class || meta == &spacebound_Float_class
        || meta == &spacebound_Double_class || meta == &spacebound_Boolean_class;
}

static int32_t box_i32(void *obj) {
    return ((int32_t *)((uint8_t *)obj + 8))[0];
}

static int64_t box_i64(void *obj) {
    return ((int64_t *)((uint8_t *)obj + 8))[0];
}

// Float.floatToIntBits / Double.doubleToLongBits: one canonical NaN.
static int32_t canonical_float_bits(int32_t bits) {
    return ((bits & 0x7f800000) == 0x7f800000 && (bits & 0x007fffff) != 0) ? 0x7fc00000 : bits;
}

static int64_t canonical_double_bits(int64_t bits) {
    return ((bits & 0x7ff0000000000000LL) == 0x7ff0000000000000LL && (bits & 0x000fffffffffffffLL) != 0)
        ? 0x7ff8000000000000LL
        : bits;
}

// A method reference took a boxed argument where its target takes a primitive.
static int unboxable(void *obj, const char *box) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    // Only the name of Integer has an I there.
    if (*(spacebound_class_t **)obj == &spacebound_Integer_class && box[sizeof("java/lang/") - 1] == 'I') {
        return 1;
    }
    spacebound_check_cast(obj, box);
    return !spacebound_pending;
}

int spacebound_unbox_i32(void *obj, const char *box) {
    return unboxable(obj, box) ? box_i32(obj) : 0;
}

long long spacebound_unbox_i64(void *obj, const char *box) {
    return unboxable(obj, box) ? box_i64(obj) : 0;
}

static int box_hash(void *obj, spacebound_class_t *meta) {
    if (meta == &spacebound_Long_class) {
        int64_t v = box_i64(obj);
        return (int)(v ^ (int64_t)((uint64_t)v >> 32));
    }
    if (meta == &spacebound_Double_class) {
        int64_t v = canonical_double_bits(box_i64(obj));
        return (int)(v ^ (int64_t)((uint64_t)v >> 32));
    }
    if (meta == &spacebound_Float_class) {
        return canonical_float_bits(box_i32(obj));
    }
    if (meta == &spacebound_Boolean_class) {
        return box_i32(obj) ? 1231 : 1237;
    }
    return box_i32(obj);
}

static int box_equals(void *a, void *b, spacebound_class_t *meta) {
    if (meta == &spacebound_Long_class) {
        return box_i64(a) == box_i64(b);
    }
    if (meta == &spacebound_Double_class) {
        return canonical_double_bits(box_i64(a)) == canonical_double_bits(box_i64(b));
    }
    if (meta == &spacebound_Float_class) {
        return canonical_float_bits(box_i32(a)) == canonical_float_bits(box_i32(b));
    }
    return box_i32(a) == box_i32(b);
}

int spacebound_object_hash(void *obj) {
    // Content hash for Strings and boxes so hashCode agrees with
    // content-based equals (the Java contract HashMap relies on);
    // identity otherwise.
    if (obj) {
        spacebound_class_t *meta = *(spacebound_class_t **)obj;
        if (meta == &spacebound_String_class) {
            return spacebound_string_hash(obj);
        }
        if (is_box_meta(meta)) {
            return box_hash(obj, meta);
        }
        if (is_reflect_member(meta)) {
            return spacebound_member_hash(obj);
        }
        if (meta == &spacebound_Locale_class) {
            return spacebound_locale_hash(obj);
        }
        if (is_proxy_class(meta)) {
            return spacebound_proxy_hash(obj);
        }
    }
    sb_gc_stay(obj);
    return address_identity_hash(obj);
}

int spacebound_identity_hash_code(void *obj) {
    if (!obj) {
        return 0;
    }
    sb_gc_stay(obj);
    return address_identity_hash(obj);
}

void *spacebound_current_thread(void) {
    if (spacebound_cur_thread_obj) {
        return spacebound_cur_thread_obj;
    }
    return &spacebound_main_thread;
}

long long spacebound_thread_native_id(void *access, void *thread) {
    (void)access;
    return __atomic_load_n(&((spacebound_thread_obj_t *)thread)->native_id, __ATOMIC_SEQ_CST);
}

void spacebound_thread_set_native_id(void *access, long long id) {
    (void)access;
    spacebound_thread_obj_t *thread = spacebound_current_thread();
    __atomic_store_n(&thread->native_id, id, __ATOMIC_SEQ_CST);
}

// Any number but 0 will do: it only picks what a full cache drops.
int spacebound_secondary_seed(void *access) {
    (void)access;
    static _Thread_local uint32_t seed = 0x9e3779b9;
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    return (int)seed;
}

// Whether the bytes of a string are already those of a charset. Saying no only
// makes the caller encode them.
int spacebound_bytes_incompatible(void) {
    return 0;
}

long long spacebound_thread_id(void *thread) {
    if (!thread) {
        return 0;
    }
    return ((spacebound_thread_obj_t *)thread)->tid;
}

spacebound_class_t spacebound_AppClassLoader_class = {
    CLASS_HEADER, "jdk/internal/loader/ClassLoaders$AppClassLoader", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_PlatformClassLoader_class = {
    CLASS_HEADER, "jdk/internal/loader/ClassLoaders$PlatformClassLoader", &spacebound_Object_class, NULL, 0};

// The loaders have room for the fields of `ClassLoader`, whose methods they
// get when the program uses it. The application loader is the first.
#define LOADER_SIZE 256
static union {
    spacebound_obj_t object;
    char fields[LOADER_SIZE];
} class_loaders[2] = {{{&spacebound_AppClassLoader_class}}, {{&spacebound_PlatformClassLoader_class}}};
#define spacebound_app_class_loader class_loaders[0].object
#define spacebound_platform_class_loader class_loaders[1].object



static const jdk_pkg_t jdk_pkgs_21[] = {
    {"apple/laf", "java.desktop", 0},
    {"apple/security", "java.base", 0},
    {"com/apple/eawt", "java.desktop", 0},
    {"com/apple/eawt/event", "java.desktop", 0},
    {"com/apple/eio", "java.desktop", 0},
    {"com/apple/laf", "java.desktop", 0},
    {"com/apple/laf/resources", "java.desktop", 0},
    {"com/sun/accessibility/internal/resources", "java.desktop", 0},
    {"com/sun/beans", "java.desktop", 0},
    {"com/sun/beans/decoder", "java.desktop", 0},
    {"com/sun/beans/editors", "java.desktop", 0},
    {"com/sun/beans/finder", "java.desktop", 0},
    {"com/sun/beans/infos", "java.desktop", 0},
    {"com/sun/beans/introspect", "java.desktop", 0},
    {"com/sun/beans/util", "java.desktop", 0},
    {"com/sun/crypto/provider", "java.base", 0},
    {"com/sun/imageio/plugins/bmp", "java.desktop", 0},
    {"com/sun/imageio/plugins/common", "java.desktop", 0},
    {"com/sun/imageio/plugins/gif", "java.desktop", 0},
    {"com/sun/imageio/plugins/jpeg", "java.desktop", 0},
    {"com/sun/imageio/plugins/png", "java.desktop", 0},
    {"com/sun/imageio/plugins/tiff", "java.desktop", 0},
    {"com/sun/imageio/plugins/wbmp", "java.desktop", 0},
    {"com/sun/imageio/spi", "java.desktop", 0},
    {"com/sun/imageio/stream", "java.desktop", 0},
    {"com/sun/java/accessibility/util", "jdk.accessibility", 1},
    {"com/sun/java/accessibility/util/internal", "jdk.accessibility", 1},
    {"com/sun/java/swing", "java.desktop", 0},
    {"com/sun/java/swing/plaf/motif", "java.desktop", 0},
    {"com/sun/java/swing/plaf/motif/icons", "java.desktop", 0},
    {"com/sun/java/swing/plaf/motif/resources", "java.desktop", 0},
    {"com/sun/java_cup/internal/runtime", "java.xml", 0},
    {"com/sun/jdi", "jdk.jdi", 2},
    {"com/sun/jdi/connect", "jdk.jdi", 2},
    {"com/sun/jdi/connect/spi", "jdk.jdi", 2},
    {"com/sun/jdi/event", "jdk.jdi", 2},
    {"com/sun/jdi/request", "jdk.jdi", 2},
    {"com/sun/jmx/defaults", "java.management", 0},
    {"com/sun/jmx/interceptor", "java.management", 0},
    {"com/sun/jmx/mbeanserver", "java.management", 0},
    {"com/sun/jmx/remote/internal", "java.management", 0},
    {"com/sun/jmx/remote/internal/rmi", "java.management.rmi", 0},
    {"com/sun/jmx/remote/protocol/rmi", "java.management.rmi", 0},
    {"com/sun/jmx/remote/security", "java.management", 0},
    {"com/sun/jmx/remote/util", "java.management", 0},
    {"com/sun/jndi/dns", "jdk.naming.dns", 1},
    {"com/sun/jndi/ldap", "java.naming", 0},
    {"com/sun/jndi/ldap/ext", "java.naming", 0},
    {"com/sun/jndi/ldap/pool", "java.naming", 0},
    {"com/sun/jndi/ldap/sasl", "java.naming", 0},
    {"com/sun/jndi/rmi/registry", "jdk.naming.rmi", 0},
    {"com/sun/jndi/toolkit/ctx", "java.naming", 0},
    {"com/sun/jndi/toolkit/dir", "java.naming", 0},
    {"com/sun/jndi/toolkit/url", "java.naming", 0},
    {"com/sun/jndi/url/dns", "jdk.naming.dns", 1},
    {"com/sun/jndi/url/ldap", "java.naming", 0},
    {"com/sun/jndi/url/ldaps", "java.naming", 0},
    {"com/sun/jndi/url/rmi", "jdk.naming.rmi", 0},
    {"com/sun/management", "jdk.management", 0},
    {"com/sun/management/internal", "jdk.management", 0},
    {"com/sun/media/sound", "java.desktop", 0},
    {"com/sun/naming/internal", "java.naming", 0},
    {"com/sun/net/httpserver", "jdk.httpserver", 1},
    {"com/sun/net/httpserver/spi", "jdk.httpserver", 1},
    {"com/sun/nio/file", "jdk.unsupported", 0},
    {"com/sun/nio/sctp", "jdk.sctp", 0},
    {"com/sun/org/apache/bcel/internal", "java.xml", 0},
    {"com/sun/org/apache/bcel/internal/classfile", "java.xml", 0},
    {"com/sun/org/apache/bcel/internal/generic", "java.xml", 0},
    {"com/sun/org/apache/bcel/internal/util", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/extensions", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/lib", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/res", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/templates", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/utils", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/xsltc", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/xsltc/compiler", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/xsltc/compiler/util", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/xsltc/dom", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/xsltc/runtime", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/xsltc/runtime/output", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/xsltc/trax", "java.xml", 0},
    {"com/sun/org/apache/xalan/internal/xsltc/util", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/dom", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/dom/events", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/dtd", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/dtd/models", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/dv", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/dv/dtd", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/dv/util", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/dv/xs", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/io", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/msg", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/validation", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/xpath", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/xpath/regex", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/xs", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/xs/identity", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/xs/models", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/xs/opti", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/xs/traversers", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/impl/xs/util", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/jaxp", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/jaxp/datatype", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/jaxp/validation", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/parsers", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/util", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/utils", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/xinclude", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/xni", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/xni/grammars", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/xni/parser", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/xpointer", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/xs", "java.xml", 0},
    {"com/sun/org/apache/xerces/internal/xs/datatypes", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/dtm", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/dtm/ref", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/dtm/ref/dom2dtm", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/dtm/ref/sax2dtm", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/res", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/security", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/algorithms", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/algorithms/implementations", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/c14n", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/c14n/helper", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/c14n/implementations", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/exceptions", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/keys", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/keys/content", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/keys/content/keyvalues", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/keys/content/x509", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/keys/keyresolver", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/keys/keyresolver/implementations", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/keys/storage", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/keys/storage/implementations", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/parser", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/resource", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/signature", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/signature/reference", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/transforms", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/transforms/implementations", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/transforms/params", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/utils", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/utils/resolver", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/security/utils/resolver/implementations", "java.xml.crypto", 1},
    {"com/sun/org/apache/xml/internal/serialize", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/serializer", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/serializer/dom3", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/serializer/utils", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/utils", "java.xml", 0},
    {"com/sun/org/apache/xml/internal/utils/res", "java.xml", 0},
    {"com/sun/org/apache/xpath/internal", "java.xml", 0},
    {"com/sun/org/apache/xpath/internal/axes", "java.xml", 0},
    {"com/sun/org/apache/xpath/internal/compiler", "java.xml", 0},
    {"com/sun/org/apache/xpath/internal/functions", "java.xml", 0},
    {"com/sun/org/apache/xpath/internal/jaxp", "java.xml", 0},
    {"com/sun/org/apache/xpath/internal/objects", "java.xml", 0},
    {"com/sun/org/apache/xpath/internal/operations", "java.xml", 0},
    {"com/sun/org/apache/xpath/internal/patterns", "java.xml", 0},
    {"com/sun/org/apache/xpath/internal/res", "java.xml", 0},
    {"com/sun/org/slf4j/internal", "java.xml.crypto", 1},
    {"com/sun/rowset", "java.sql.rowset", 1},
    {"com/sun/rowset/internal", "java.sql.rowset", 1},
    {"com/sun/rowset/providers", "java.sql.rowset", 1},
    {"com/sun/security/auth", "jdk.security.auth", 1},
    {"com/sun/security/auth/callback", "jdk.security.auth", 1},
    {"com/sun/security/auth/login", "jdk.security.auth", 1},
    {"com/sun/security/auth/module", "jdk.security.auth", 1},
    {"com/sun/security/jgss", "jdk.security.jgss", 1},
    {"com/sun/security/ntlm", "java.base", 0},
    {"com/sun/security/sasl", "java.security.sasl", 0},
    {"com/sun/security/sasl/digest", "java.security.sasl", 0},
    {"com/sun/security/sasl/gsskerb", "jdk.security.jgss", 1},
    {"com/sun/security/sasl/ntlm", "java.security.sasl", 0},
    {"com/sun/security/sasl/util", "java.security.sasl", 0},
    {"com/sun/source/doctree", "jdk.compiler", 2},
    {"com/sun/source/tree", "jdk.compiler", 2},
    {"com/sun/source/util", "jdk.compiler", 2},
    {"com/sun/swing/internal/plaf/basic/resources", "java.desktop", 0},
    {"com/sun/swing/internal/plaf/metal/resources", "java.desktop", 0},
    {"com/sun/swing/internal/plaf/synth/resources", "java.desktop", 0},
    {"com/sun/tools/attach", "jdk.attach", 2},
    {"com/sun/tools/attach/spi", "jdk.attach", 2},
    {"com/sun/tools/classfile", "jdk.jdeps", 2},
    {"com/sun/tools/doclint", "jdk.compiler", 2},
    {"com/sun/tools/example/debug/expr", "jdk.jdi", 2},
    {"com/sun/tools/example/debug/tty", "jdk.jdi", 2},
    {"com/sun/tools/javac", "jdk.compiler", 2},
    {"com/sun/tools/javac/api", "jdk.compiler", 2},
    {"com/sun/tools/javac/code", "jdk.compiler", 2},
    {"com/sun/tools/javac/comp", "jdk.compiler", 2},
    {"com/sun/tools/javac/file", "jdk.compiler", 2},
    {"com/sun/tools/javac/jvm", "jdk.compiler", 2},
    {"com/sun/tools/javac/launcher", "jdk.compiler", 2},
    {"com/sun/tools/javac/main", "jdk.compiler", 2},
    {"com/sun/tools/javac/model", "jdk.compiler", 2},
    {"com/sun/tools/javac/parser", "jdk.compiler", 2},
    {"com/sun/tools/javac/platform", "jdk.compiler", 2},
    {"com/sun/tools/javac/processing", "jdk.compiler", 2},
    {"com/sun/tools/javac/resources", "jdk.compiler", 2},
    {"com/sun/tools/javac/tree", "jdk.compiler", 2},
    {"com/sun/tools/javac/util", "jdk.compiler", 2},
    {"com/sun/tools/javap", "jdk.jdeps", 2},
    {"com/sun/tools/javap/resources", "jdk.jdeps", 2},
    {"com/sun/tools/jconsole", "jdk.jconsole", 2},
    {"com/sun/tools/jdeprscan", "jdk.jdeps", 2},
    {"com/sun/tools/jdeprscan/resources", "jdk.jdeps", 2},
    {"com/sun/tools/jdeprscan/scan", "jdk.jdeps", 2},
    {"com/sun/tools/jdeps", "jdk.jdeps", 2},
    {"com/sun/tools/jdeps/resources", "jdk.jdeps", 2},
    {"com/sun/tools/jdi", "jdk.jdi", 2},
    {"com/sun/tools/jdi/resources", "jdk.jdi", 2},
    {"com/sun/tools/script/shell", "java.scripting", 1},
    {"com/sun/xml/internal/stream", "java.xml", 0},
    {"com/sun/xml/internal/stream/dtd", "java.xml", 0},
    {"com/sun/xml/internal/stream/dtd/nonvalidating", "java.xml", 0},
    {"com/sun/xml/internal/stream/events", "java.xml", 0},
    {"com/sun/xml/internal/stream/util", "java.xml", 0},
    {"com/sun/xml/internal/stream/writers", "java.xml", 0},
    {"java/applet", "java.desktop", 0},
    {"java/awt", "java.desktop", 0},
    {"java/awt/color", "java.desktop", 0},
    {"java/awt/datatransfer", "java.datatransfer", 0},
    {"java/awt/desktop", "java.desktop", 0},
    {"java/awt/dnd", "java.desktop", 0},
    {"java/awt/dnd/peer", "java.desktop", 0},
    {"java/awt/event", "java.desktop", 0},
    {"java/awt/font", "java.desktop", 0},
    {"java/awt/geom", "java.desktop", 0},
    {"java/awt/im", "java.desktop", 0},
    {"java/awt/im/spi", "java.desktop", 0},
    {"java/awt/image", "java.desktop", 0},
    {"java/awt/image/renderable", "java.desktop", 0},
    {"java/awt/peer", "java.desktop", 0},
    {"java/awt/print", "java.desktop", 0},
    {"java/beans", "java.desktop", 0},
    {"java/beans/beancontext", "java.desktop", 0},
    {"java/io", "java.base", 0},
    {"java/lang", "java.base", 0},
    {"java/lang/annotation", "java.base", 0},
    {"java/lang/constant", "java.base", 0},
    {"java/lang/foreign", "java.base", 0},
    {"java/lang/foreign/snippets", "java.base", 0},
    {"java/lang/instrument", "java.instrument", 0},
    {"java/lang/invoke", "java.base", 0},
    {"java/lang/management", "java.management", 0},
    {"java/lang/module", "java.base", 0},
    {"java/lang/ref", "java.base", 0},
    {"java/lang/reflect", "java.base", 0},
    {"java/lang/runtime", "java.base", 0},
    {"java/math", "java.base", 0},
    {"java/net", "java.base", 0},
    {"java/net/http", "java.net.http", 1},
    {"java/net/spi", "java.base", 0},
    {"java/nio", "java.base", 0},
    {"java/nio/channels", "java.base", 0},
    {"java/nio/channels/spi", "java.base", 0},
    {"java/nio/charset", "java.base", 0},
    {"java/nio/charset/spi", "java.base", 0},
    {"java/nio/file", "java.base", 0},
    {"java/nio/file/attribute", "java.base", 0},
    {"java/nio/file/spi", "java.base", 0},
    {"java/rmi", "java.rmi", 0},
    {"java/rmi/dgc", "java.rmi", 0},
    {"java/rmi/registry", "java.rmi", 0},
    {"java/rmi/server", "java.rmi", 0},
    {"java/security", "java.base", 0},
    {"java/security/cert", "java.base", 0},
    {"java/security/interfaces", "java.base", 0},
    {"java/security/spec", "java.base", 0},
    {"java/sql", "java.sql", 1},
    {"java/text", "java.base", 0},
    {"java/text/spi", "java.base", 0},
    {"java/time", "java.base", 0},
    {"java/time/chrono", "java.base", 0},
    {"java/time/format", "java.base", 0},
    {"java/time/temporal", "java.base", 0},
    {"java/time/zone", "java.base", 0},
    {"java/util", "java.base", 0},
    {"java/util/concurrent", "java.base", 0},
    {"java/util/concurrent/atomic", "java.base", 0},
    {"java/util/concurrent/locks", "java.base", 0},
    {"java/util/function", "java.base", 0},
    {"java/util/jar", "java.base", 0},
    {"java/util/logging", "java.logging", 0},
    {"java/util/prefs", "java.prefs", 0},
    {"java/util/random", "java.base", 0},
    {"java/util/regex", "java.base", 0},
    {"java/util/spi", "java.base", 0},
    {"java/util/stream", "java.base", 0},
    {"java/util/zip", "java.base", 0},
    {"javax/accessibility", "java.desktop", 0},
    {"javax/annotation/processing", "java.compiler", 1},
    {"javax/crypto", "java.base", 0},
    {"javax/crypto/interfaces", "java.base", 0},
    {"javax/crypto/spec", "java.base", 0},
    {"javax/imageio", "java.desktop", 0},
    {"javax/imageio/event", "java.desktop", 0},
    {"javax/imageio/metadata", "java.desktop", 0},
    {"javax/imageio/plugins/bmp", "java.desktop", 0},
    {"javax/imageio/plugins/jpeg", "java.desktop", 0},
    {"javax/imageio/plugins/tiff", "java.desktop", 0},
    {"javax/imageio/spi", "java.desktop", 0},
    {"javax/imageio/stream", "java.desktop", 0},
    {"javax/lang/model", "java.compiler", 1},
    {"javax/lang/model/element", "java.compiler", 1},
    {"javax/lang/model/type", "java.compiler", 1},
    {"javax/lang/model/util", "java.compiler", 1},
    {"javax/management", "java.management", 0},
    {"javax/management/loading", "java.management", 0},
    {"javax/management/modelmbean", "java.management", 0},
    {"javax/management/monitor", "java.management", 0},
    {"javax/management/openmbean", "java.management", 0},
    {"javax/management/relation", "java.management", 0},
    {"javax/management/remote", "java.management", 0},
    {"javax/management/remote/rmi", "java.management.rmi", 0},
    {"javax/management/timer", "java.management", 0},
    {"javax/naming", "java.naming", 0},
    {"javax/naming/directory", "java.naming", 0},
    {"javax/naming/event", "java.naming", 0},
    {"javax/naming/ldap", "java.naming", 0},
    {"javax/naming/ldap/spi", "java.naming", 0},
    {"javax/naming/spi", "java.naming", 0},
    {"javax/net", "java.base", 0},
    {"javax/net/ssl", "java.base", 0},
    {"javax/print", "java.desktop", 0},
    {"javax/print/attribute", "java.desktop", 0},
    {"javax/print/attribute/standard", "java.desktop", 0},
    {"javax/print/event", "java.desktop", 0},
    {"javax/rmi/ssl", "java.rmi", 0},
    {"javax/script", "java.scripting", 1},
    {"javax/security/auth", "java.base", 0},
    {"javax/security/auth/callback", "java.base", 0},
    {"javax/security/auth/kerberos", "java.security.jgss", 1},
    {"javax/security/auth/login", "java.base", 0},
    {"javax/security/auth/spi", "java.base", 0},
    {"javax/security/auth/x500", "java.base", 0},
    {"javax/security/cert", "java.base", 0},
    {"javax/security/sasl", "java.security.sasl", 0},
    {"javax/smartcardio", "java.smartcardio", 1},
    {"javax/sound/midi", "java.desktop", 0},
    {"javax/sound/midi/spi", "java.desktop", 0},
    {"javax/sound/sampled", "java.desktop", 0},
    {"javax/sound/sampled/spi", "java.desktop", 0},
    {"javax/sql", "java.sql", 1},
    {"javax/sql/rowset", "java.sql.rowset", 1},
    {"javax/sql/rowset/serial", "java.sql.rowset", 1},
    {"javax/sql/rowset/spi", "java.sql.rowset", 1},
    {"javax/swing", "java.desktop", 0},
    {"javax/swing/beaninfo/images", "java.desktop", 0},
    {"javax/swing/border", "java.desktop", 0},
    {"javax/swing/colorchooser", "java.desktop", 0},
    {"javax/swing/event", "java.desktop", 0},
    {"javax/swing/filechooser", "java.desktop", 0},
    {"javax/swing/plaf", "java.desktop", 0},
    {"javax/swing/plaf/basic", "java.desktop", 0},
    {"javax/swing/plaf/basic/icons", "java.desktop", 0},
    {"javax/swing/plaf/metal", "java.desktop", 0},
    {"javax/swing/plaf/metal/icons", "java.desktop", 0},
    {"javax/swing/plaf/metal/icons/ocean", "java.desktop", 0},
    {"javax/swing/plaf/metal/sounds", "java.desktop", 0},
    {"javax/swing/plaf/multi", "java.desktop", 0},
    {"javax/swing/plaf/nimbus", "java.desktop", 0},
    {"javax/swing/plaf/synth", "java.desktop", 0},
    {"javax/swing/table", "java.desktop", 0},
    {"javax/swing/text", "java.desktop", 0},
    {"javax/swing/text/html", "java.desktop", 0},
    {"javax/swing/text/html/parser", "java.desktop", 0},
    {"javax/swing/text/rtf", "java.desktop", 0},
    {"javax/swing/text/rtf/charsets", "java.desktop", 0},
    {"javax/swing/tree", "java.desktop", 0},
    {"javax/swing/undo", "java.desktop", 0},
    {"javax/tools", "java.compiler", 1},
    {"javax/transaction/xa", "java.transaction.xa", 1},
    {"javax/xml", "java.xml", 0},
    {"javax/xml/catalog", "java.xml", 0},
    {"javax/xml/crypto", "java.xml.crypto", 1},
    {"javax/xml/crypto/dom", "java.xml.crypto", 1},
    {"javax/xml/crypto/dsig", "java.xml.crypto", 1},
    {"javax/xml/crypto/dsig/dom", "java.xml.crypto", 1},
    {"javax/xml/crypto/dsig/keyinfo", "java.xml.crypto", 1},
    {"javax/xml/crypto/dsig/spec", "java.xml.crypto", 1},
    {"javax/xml/datatype", "java.xml", 0},
    {"javax/xml/namespace", "java.xml", 0},
    {"javax/xml/parsers", "java.xml", 0},
    {"javax/xml/stream", "java.xml", 0},
    {"javax/xml/stream/events", "java.xml", 0},
    {"javax/xml/stream/util", "java.xml", 0},
    {"javax/xml/transform", "java.xml", 0},
    {"javax/xml/transform/dom", "java.xml", 0},
    {"javax/xml/transform/sax", "java.xml", 0},
    {"javax/xml/transform/stax", "java.xml", 0},
    {"javax/xml/transform/stream", "java.xml", 0},
    {"javax/xml/validation", "java.xml", 0},
    {"javax/xml/xpath", "java.xml", 0},
    {"jdk/dynalink", "jdk.dynalink", 1},
    {"jdk/dynalink/beans", "jdk.dynalink", 1},
    {"jdk/dynalink/internal", "jdk.dynalink", 1},
    {"jdk/dynalink/linker", "jdk.dynalink", 1},
    {"jdk/dynalink/linker/support", "jdk.dynalink", 1},
    {"jdk/dynalink/support", "jdk.dynalink", 1},
    {"jdk/editpad", "jdk.editpad", 2},
    {"jdk/editpad/resources", "jdk.editpad", 2},
    {"jdk/internal", "java.base", 0},
    {"jdk/internal/access", "java.base", 0},
    {"jdk/internal/access/foreign", "java.base", 0},
    {"jdk/internal/agent", "jdk.management.agent", 0},
    {"jdk/internal/agent/resources", "jdk.management.agent", 0},
    {"jdk/internal/classfile", "java.base", 0},
    {"jdk/internal/classfile/attribute", "java.base", 0},
    {"jdk/internal/classfile/components", "java.base", 0},
    {"jdk/internal/classfile/constantpool", "java.base", 0},
    {"jdk/internal/classfile/impl", "java.base", 0},
    {"jdk/internal/classfile/impl/verifier", "java.base", 0},
    {"jdk/internal/classfile/instruction", "java.base", 0},
    {"jdk/internal/editor/external", "jdk.internal.ed", 2},
    {"jdk/internal/editor/spi", "jdk.internal.ed", 2},
    {"jdk/internal/event", "java.base", 0},
    {"jdk/internal/foreign", "java.base", 0},
    {"jdk/internal/foreign/abi", "java.base", 0},
    {"jdk/internal/foreign/abi/aarch64", "java.base", 0},
    {"jdk/internal/foreign/abi/aarch64/linux", "java.base", 0},
    {"jdk/internal/foreign/abi/aarch64/macos", "java.base", 0},
    {"jdk/internal/foreign/abi/aarch64/windows", "java.base", 0},
    {"jdk/internal/foreign/abi/fallback", "java.base", 0},
    {"jdk/internal/foreign/abi/ppc64", "java.base", 0},
    {"jdk/internal/foreign/abi/ppc64/linux", "java.base", 0},
    {"jdk/internal/foreign/abi/riscv64", "java.base", 0},
    {"jdk/internal/foreign/abi/riscv64/linux", "java.base", 0},
    {"jdk/internal/foreign/abi/s390", "java.base", 0},
    {"jdk/internal/foreign/abi/s390/linux", "java.base", 0},
    {"jdk/internal/foreign/abi/x64", "java.base", 0},
    {"jdk/internal/foreign/abi/x64/sysv", "java.base", 0},
    {"jdk/internal/foreign/abi/x64/windows", "java.base", 0},
    {"jdk/internal/foreign/layout", "java.base", 0},
    {"jdk/internal/icu/impl", "java.base", 0},
    {"jdk/internal/icu/impl/data/icudt72b", "java.base", 0},
    {"jdk/internal/icu/lang", "java.base", 0},
    {"jdk/internal/icu/text", "java.base", 0},
    {"jdk/internal/icu/util", "java.base", 0},
    {"jdk/internal/io", "java.base", 0},
    {"jdk/internal/javac", "java.base", 0},
    {"jdk/internal/jimage", "java.base", 0},
    {"jdk/internal/jimage/decompressor", "java.base", 0},
    {"jdk/internal/jmod", "java.base", 0},
    {"jdk/internal/joptsimple", "jdk.internal.opt", 2},
    {"jdk/internal/joptsimple/internal", "jdk.internal.opt", 2},
    {"jdk/internal/joptsimple/util", "jdk.internal.opt", 2},
    {"jdk/internal/jrtfs", "java.base", 0},
    {"jdk/internal/jshell/debug", "jdk.jshell", 2},
    {"jdk/internal/jshell/tool", "jdk.jshell", 2},
    {"jdk/internal/jshell/tool/resources", "jdk.jshell", 2},
    {"jdk/internal/loader", "java.base", 0},
    {"jdk/internal/logger", "java.base", 0},
    {"jdk/internal/math", "java.base", 0},
    {"jdk/internal/misc", "java.base", 0},
    {"jdk/internal/module", "java.base", 0},
    {"jdk/internal/net/http", "java.net.http", 1},
    {"jdk/internal/net/http/common", "java.net.http", 1},
    {"jdk/internal/net/http/frame", "java.net.http", 1},
    {"jdk/internal/net/http/hpack", "java.net.http", 1},
    {"jdk/internal/net/http/websocket", "java.net.http", 1},
    {"jdk/internal/opt", "jdk.internal.opt", 2},
    {"jdk/internal/org/jline", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/keymap", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/reader", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/reader/impl", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/reader/impl/completer", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/reader/impl/history", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/terminal", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/terminal/impl", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/terminal/impl/exec", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/terminal/impl/jna", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/terminal/impl/jna/osx", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/terminal/spi", "jdk.internal.le", 2},
    {"jdk/internal/org/jline/utils", "jdk.internal.le", 2},
    {"jdk/internal/org/objectweb/asm", "java.base", 0},
    {"jdk/internal/org/objectweb/asm/commons", "java.base", 0},
    {"jdk/internal/org/objectweb/asm/signature", "java.base", 0},
    {"jdk/internal/org/objectweb/asm/tree", "java.base", 0},
    {"jdk/internal/org/objectweb/asm/tree/analysis", "java.base", 0},
    {"jdk/internal/org/objectweb/asm/util", "java.base", 0},
    {"jdk/internal/org/xml/sax", "java.base", 0},
    {"jdk/internal/org/xml/sax/helpers", "java.base", 0},
    {"jdk/internal/perf", "java.base", 0},
    {"jdk/internal/platform", "java.base", 0},
    {"jdk/internal/ref", "java.base", 0},
    {"jdk/internal/reflect", "java.base", 0},
    {"jdk/internal/shellsupport/doc", "jdk.compiler", 2},
    {"jdk/internal/shellsupport/doc/resources", "jdk.compiler", 2},
    {"jdk/internal/util", "java.base", 0},
    {"jdk/internal/util/random", "java.base", 0},
    {"jdk/internal/util/regex", "java.base", 0},
    {"jdk/internal/util/xml", "java.base", 0},
    {"jdk/internal/util/xml/impl", "java.base", 0},
    {"jdk/internal/vm", "java.base", 0},
    {"jdk/internal/vm/annotation", "java.base", 0},
    {"jdk/internal/vm/vector", "java.base", 0},
    {"jdk/javadoc/doclet", "jdk.javadoc", 2},
    {"jdk/javadoc/internal", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/api", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/formats/html", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/formats/html/markup", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/formats/html/resources", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/toolkit", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/toolkit/builders", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/toolkit/resources", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/toolkit/resources/releases", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/toolkit/taglets", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/toolkit/taglets/snippet", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclets/toolkit/util", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclint", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/doclint/resources", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/tool", "jdk.javadoc", 2},
    {"jdk/javadoc/internal/tool/resources", "jdk.javadoc", 2},
    {"jdk/jfr", "jdk.jfr", 0},
    {"jdk/jfr/consumer", "jdk.jfr", 0},
    {"jdk/jfr/events", "jdk.jfr", 0},
    {"jdk/jfr/internal", "jdk.jfr", 0},
    {"jdk/jfr/internal/consumer", "jdk.jfr", 0},
    {"jdk/jfr/internal/consumer/filter", "jdk.jfr", 0},
    {"jdk/jfr/internal/dcmd", "jdk.jfr", 0},
    {"jdk/jfr/internal/event", "jdk.jfr", 0},
    {"jdk/jfr/internal/instrument", "jdk.jfr", 0},
    {"jdk/jfr/internal/jfc", "jdk.jfr", 0},
    {"jdk/jfr/internal/jfc/model", "jdk.jfr", 0},
    {"jdk/jfr/internal/management", "jdk.jfr", 0},
    {"jdk/jfr/internal/periodic", "jdk.jfr", 0},
    {"jdk/jfr/internal/query", "jdk.jfr", 0},
    {"jdk/jfr/internal/settings", "jdk.jfr", 0},
    {"jdk/jfr/internal/test", "jdk.jfr", 0},
    {"jdk/jfr/internal/tool", "jdk.jfr", 0},
    {"jdk/jfr/internal/types", "jdk.jfr", 0},
    {"jdk/jfr/internal/util", "jdk.jfr", 0},
    {"jdk/jfr/snippets", "jdk.jfr", 0},
    {"jdk/jfr/snippets/consumer", "jdk.jfr", 0},
    {"jdk/jpackage/internal", "jdk.jpackage", 2},
    {"jdk/jpackage/internal/resources", "jdk.jpackage", 2},
    {"jdk/jpackage/main", "jdk.jpackage", 2},
    {"jdk/jshell", "jdk.jshell", 2},
    {"jdk/jshell/execution", "jdk.jshell", 2},
    {"jdk/jshell/execution/impl", "jdk.jshell", 2},
    {"jdk/jshell/resources", "jdk.jshell", 2},
    {"jdk/jshell/spi", "jdk.jshell", 2},
    {"jdk/jshell/tool", "jdk.jshell", 2},
    {"jdk/jshell/tool/resources", "jdk.jshell", 2},
    {"jdk/management/jfr", "jdk.management.jfr", 0},
    {"jdk/management/jfr/internal", "jdk.management.jfr", 0},
    {"jdk/net", "jdk.net", 0},
    {"jdk/nio", "jdk.net", 0},
    {"jdk/nio/mapmode", "jdk.nio.mapmode", 0},
    {"jdk/nio/zipfs", "jdk.zipfs", 1},
    {"jdk/random", "jdk.random", 2},
    {"jdk/security/jarsigner", "jdk.jartool", 2},
    {"jdk/swing/interop", "jdk.unsupported.desktop", 2},
    {"jdk/swing/interop/internal", "jdk.unsupported.desktop", 2},
    {"jdk/tools/jimage", "jdk.jlink", 2},
    {"jdk/tools/jimage/resources", "jdk.jlink", 2},
    {"jdk/tools/jlink/builder", "jdk.jlink", 2},
    {"jdk/tools/jlink/internal", "jdk.jlink", 2},
    {"jdk/tools/jlink/internal/plugins", "jdk.jlink", 2},
    {"jdk/tools/jlink/plugin", "jdk.jlink", 2},
    {"jdk/tools/jlink/resources", "jdk.jlink", 2},
    {"jdk/tools/jmod", "jdk.jlink", 2},
    {"jdk/tools/jmod/resources", "jdk.jlink", 2},
    {"jdk/xml/internal", "java.xml", 0},
    {"netscape/javascript", "jdk.jsobject", 1},
    {"org/ietf/jgss", "java.security.jgss", 1},
    {"org/jcp/xml/dsig/internal", "java.xml.crypto", 1},
    {"org/jcp/xml/dsig/internal/dom", "java.xml.crypto", 1},
    {"org/w3c/dom", "java.xml", 0},
    {"org/w3c/dom/bootstrap", "java.xml", 0},
    {"org/w3c/dom/css", "jdk.xml.dom", 1},
    {"org/w3c/dom/events", "java.xml", 0},
    {"org/w3c/dom/html", "jdk.xml.dom", 1},
    {"org/w3c/dom/ls", "java.xml", 0},
    {"org/w3c/dom/ranges", "java.xml", 0},
    {"org/w3c/dom/stylesheets", "jdk.xml.dom", 1},
    {"org/w3c/dom/traversal", "java.xml", 0},
    {"org/w3c/dom/views", "java.xml", 0},
    {"org/w3c/dom/xpath", "jdk.xml.dom", 1},
    {"org/xml/sax", "java.xml", 0},
    {"org/xml/sax/ext", "java.xml", 0},
    {"org/xml/sax/helpers", "java.xml", 0},
    {"sun/awt", "java.desktop", 0},
    {"sun/awt/datatransfer", "java.desktop", 0},
    {"sun/awt/dnd", "java.desktop", 0},
    {"sun/awt/event", "java.desktop", 0},
    {"sun/awt/geom", "java.desktop", 0},
    {"sun/awt/im", "java.desktop", 0},
    {"sun/awt/image", "java.desktop", 0},
    {"sun/awt/resources", "java.desktop", 0},
    {"sun/awt/resources/cursors", "java.desktop", 0},
    {"sun/awt/shell", "java.desktop", 0},
    {"sun/awt/util", "java.desktop", 0},
    {"sun/awt/www/content", "java.desktop", 0},
    {"sun/awt/www/content/audio", "java.desktop", 0},
    {"sun/awt/www/content/image", "java.desktop", 0},
    {"sun/datatransfer", "java.datatransfer", 0},
    {"sun/datatransfer/resources", "java.datatransfer", 0},
    {"sun/font", "java.desktop", 0},
    {"sun/font/lookup", "java.desktop", 0},
    {"sun/instrument", "java.instrument", 0},
    {"sun/invoke", "java.base", 0},
    {"sun/invoke/empty", "java.base", 0},
    {"sun/invoke/util", "java.base", 0},
    {"sun/java2d", "java.desktop", 0},
    {"sun/java2d/cmm", "java.desktop", 0},
    {"sun/java2d/cmm/lcms", "java.desktop", 0},
    {"sun/java2d/cmm/profiles", "java.desktop", 0},
    {"sun/java2d/loops", "java.desktop", 0},
    {"sun/java2d/marlin", "java.desktop", 0},
    {"sun/java2d/marlin/stats", "java.desktop", 0},
    {"sun/java2d/metal", "java.desktop", 0},
    {"sun/java2d/opengl", "java.desktop", 0},
    {"sun/java2d/pipe", "java.desktop", 0},
    {"sun/java2d/pipe/hw", "java.desktop", 0},
    {"sun/jvmstat", "jdk.internal.jvmstat", 2},
    {"sun/jvmstat/monitor", "jdk.internal.jvmstat", 2},
    {"sun/jvmstat/monitor/event", "jdk.internal.jvmstat", 2},
    {"sun/jvmstat/monitor/remote", "jdk.jstatd", 2},
    {"sun/jvmstat/perfdata/monitor", "jdk.internal.jvmstat", 2},
    {"sun/jvmstat/perfdata/monitor/protocol/file", "jdk.internal.jvmstat", 2},
    {"sun/jvmstat/perfdata/monitor/protocol/local", "jdk.internal.jvmstat", 2},
    {"sun/jvmstat/perfdata/monitor/protocol/rmi", "jdk.jstatd", 2},
    {"sun/jvmstat/perfdata/monitor/v1_0", "jdk.internal.jvmstat", 2},
    {"sun/jvmstat/perfdata/monitor/v2_0", "jdk.internal.jvmstat", 2},
    {"sun/jvmstat/perfdata/resources", "jdk.internal.jvmstat", 2},
    {"sun/launcher", "java.base", 0},
    {"sun/launcher/resources", "java.base", 0},
    {"sun/lwawt", "java.desktop", 0},
    {"sun/lwawt/macosx", "java.desktop", 0},
    {"sun/management", "java.management", 0},
    {"sun/management/counter", "java.management", 0},
    {"sun/management/counter/perf", "java.management", 0},
    {"sun/management/jdp", "jdk.management.agent", 0},
    {"sun/management/jmxremote", "jdk.management.agent", 0},
    {"sun/management/spi", "java.management", 0},
    {"sun/misc", "jdk.unsupported", 0},
    {"sun/net", "java.base", 0},
    {"sun/net/dns", "java.base", 0},
    {"sun/net/ext", "java.base", 0},
    {"sun/net/ftp", "java.base", 0},
    {"sun/net/ftp/impl", "java.base", 0},
    {"sun/net/httpserver", "jdk.httpserver", 1},
    {"sun/net/httpserver/simpleserver", "jdk.httpserver", 1},
    {"sun/net/httpserver/simpleserver/resources", "jdk.httpserver", 1},
    {"sun/net/idn", "java.base", 0},
    {"sun/net/sdp", "java.base", 0},
    {"sun/net/smtp", "java.base", 0},
    {"sun/net/spi", "java.base", 0},
    {"sun/net/util", "java.base", 0},
    {"sun/net/www", "java.base", 0},
    {"sun/net/www/content/text", "java.base", 0},
    {"sun/net/www/http", "java.base", 0},
    {"sun/net/www/protocol/file", "java.base", 0},
    {"sun/net/www/protocol/ftp", "java.base", 0},
    {"sun/net/www/protocol/http", "java.base", 0},
    {"sun/net/www/protocol/http/logging", "java.logging", 0},
    {"sun/net/www/protocol/http/ntlm", "java.base", 0},
    {"sun/net/www/protocol/http/spnego", "java.security.jgss", 1},
    {"sun/net/www/protocol/https", "java.base", 0},
    {"sun/net/www/protocol/jar", "java.base", 0},
    {"sun/net/www/protocol/jmod", "java.base", 0},
    {"sun/net/www/protocol/jrt", "java.base", 0},
    {"sun/net/www/protocol/mailto", "java.base", 0},
    {"sun/nio", "java.base", 0},
    {"sun/nio/ch", "java.base", 0},
    {"sun/nio/ch/sctp", "jdk.sctp", 0},
    {"sun/nio/cs", "java.base", 0},
    {"sun/nio/cs/ext", "jdk.charsets", 1},
    {"sun/nio/fs", "java.base", 0},
    {"sun/print", "java.desktop", 0},
    {"sun/print/resources", "java.desktop", 0},
    {"sun/reflect", "jdk.unsupported", 0},
    {"sun/reflect/annotation", "java.base", 0},
    {"sun/reflect/generics/factory", "java.base", 0},
    {"sun/reflect/generics/parser", "java.base", 0},
    {"sun/reflect/generics/reflectiveObjects", "java.base", 0},
    {"sun/reflect/generics/repository", "java.base", 0},
    {"sun/reflect/generics/scope", "java.base", 0},
    {"sun/reflect/generics/tree", "java.base", 0},
    {"sun/reflect/generics/visitor", "java.base", 0},
    {"sun/reflect/misc", "java.base", 0},
    {"sun/rmi/log", "java.rmi", 0},
    {"sun/rmi/registry", "java.rmi", 0},
    {"sun/rmi/registry/resources", "java.rmi", 0},
    {"sun/rmi/runtime", "java.rmi", 0},
    {"sun/rmi/server", "java.rmi", 0},
    {"sun/rmi/transport", "java.rmi", 0},
    {"sun/rmi/transport/tcp", "java.rmi", 0},
    {"sun/security/action", "java.base", 0},
    {"sun/security/ec", "jdk.crypto.ec", 1},
    {"sun/security/ec/ed", "jdk.crypto.ec", 1},
    {"sun/security/ec/point", "jdk.crypto.ec", 1},
    {"sun/security/internal/interfaces", "java.base", 0},
    {"sun/security/internal/spec", "java.base", 0},
    {"sun/security/jca", "java.base", 0},
    {"sun/security/jgss", "java.security.jgss", 1},
    {"sun/security/jgss/krb5", "java.security.jgss", 1},
    {"sun/security/jgss/krb5/internal", "java.security.jgss", 1},
    {"sun/security/jgss/spi", "java.security.jgss", 1},
    {"sun/security/jgss/spnego", "java.security.jgss", 1},
    {"sun/security/jgss/wrapper", "java.security.jgss", 1},
    {"sun/security/krb5", "java.security.jgss", 1},
    {"sun/security/krb5/internal", "java.security.jgss", 1},
    {"sun/security/krb5/internal/ccache", "java.security.jgss", 1},
    {"sun/security/krb5/internal/crypto", "java.security.jgss", 1},
    {"sun/security/krb5/internal/crypto/dk", "java.security.jgss", 1},
    {"sun/security/krb5/internal/ktab", "java.security.jgss", 1},
    {"sun/security/krb5/internal/rcache", "java.security.jgss", 1},
    {"sun/security/krb5/internal/util", "java.security.jgss", 1},
    {"sun/security/pkcs", "java.base", 0},
    {"sun/security/pkcs10", "java.base", 0},
    {"sun/security/pkcs11", "jdk.crypto.cryptoki", 1},
    {"sun/security/pkcs11/wrapper", "jdk.crypto.cryptoki", 1},
    {"sun/security/pkcs12", "java.base", 0},
    {"sun/security/provider", "java.base", 0},
    {"sun/security/provider/certpath", "java.base", 0},
    {"sun/security/provider/certpath/ldap", "java.naming", 0},
    {"sun/security/provider/certpath/ssl", "java.base", 0},
    {"sun/security/rsa", "java.base", 0},
    {"sun/security/smartcardio", "java.smartcardio", 1},
    {"sun/security/ssl", "java.base", 0},
    {"sun/security/timestamp", "java.base", 0},
    {"sun/security/tools", "java.base", 0},
    {"sun/security/tools/jarsigner", "jdk.jartool", 2},
    {"sun/security/tools/keytool", "java.base", 0},
    {"sun/security/util", "java.base", 0},
    {"sun/security/util/math", "java.base", 0},
    {"sun/security/util/math/intpoly", "java.base", 0},
    {"sun/security/validator", "java.base", 0},
    {"sun/security/x509", "java.base", 0},
    {"sun/swing", "java.desktop", 0},
    {"sun/swing/icon", "java.desktop", 0},
    {"sun/swing/plaf", "java.desktop", 0},
    {"sun/swing/plaf/synth", "java.desktop", 0},
    {"sun/swing/table", "java.desktop", 0},
    {"sun/swing/text", "java.desktop", 0},
    {"sun/swing/text/html", "java.desktop", 0},
    {"sun/text", "java.base", 0},
    {"sun/text/resources", "java.base", 0},
    {"sun/text/resources/cldr", "java.base", 0},
    {"sun/text/resources/cldr/ext", "jdk.localedata", 1},
    {"sun/text/resources/ext", "jdk.localedata", 1},
    {"sun/text/spi", "java.base", 0},
    {"sun/tools/attach", "jdk.attach", 2},
    {"sun/tools/jar", "jdk.jartool", 2},
    {"sun/tools/jar/resources", "jdk.jartool", 2},
    {"sun/tools/jconsole", "jdk.jconsole", 2},
    {"sun/tools/jconsole/inspector", "jdk.jconsole", 2},
    {"sun/tools/jconsole/resources", "jdk.jconsole", 2},
    {"sun/tools/jstatd", "jdk.jstatd", 2},
    {"sun/tools/serialver", "jdk.compiler", 2},
    {"sun/tools/serialver/resources", "jdk.compiler", 2},
    {"sun/usagetracker", "java.base", 0},
    {"sun/util", "java.base", 0},
    {"sun/util/calendar", "java.base", 0},
    {"sun/util/cldr", "java.base", 0},
    {"sun/util/locale", "java.base", 0},
    {"sun/util/locale/provider", "java.base", 0},
    {"sun/util/logging", "java.base", 0},
    {"sun/util/logging/internal", "java.logging", 0},
    {"sun/util/logging/resources", "java.logging", 0},
    {"sun/util/resources", "java.base", 0},
    {"sun/util/resources/cldr", "java.base", 0},
    {"sun/util/resources/cldr/ext", "jdk.localedata", 1},
    {"sun/util/resources/cldr/provider", "jdk.localedata", 1},
    {"sun/util/resources/ext", "jdk.localedata", 1},
    {"sun/util/resources/provider", "jdk.localedata", 1},
    {"sun/util/spi", "java.base", 0},
};
#include "sb_packages_newer.h"

// The packages of the JDK of the program: JDK 21's, until a newer release is set.
const jdk_pkg_t *sb_jdk_pkgs = jdk_pkgs_21;
int sb_jdk_pkg_count = sizeof(jdk_pkgs_21) / sizeof(jdk_pkgs_21[0]);

typedef struct {
    const char *module; // NULL means the unnamed module
    unsigned char loader; // 0 bootstrap, 1 platform, 2 app
} class_origin_t;

static const char *origin_loader_name(unsigned char loader) {
    if (loader == 1) {
        return "platform";
    }
    if (loader == 2) {
        return "app";
    }
    return "bootstrap";
}

static int primitive_class_name(const char *name) {
    return name
        && (strcmp(name, "boolean") == 0 || strcmp(name, "byte") == 0 || strcmp(name, "char") == 0
            || strcmp(name, "short") == 0 || strcmp(name, "int") == 0 || strcmp(name, "long") == 0
            || strcmp(name, "float") == 0 || strcmp(name, "double") == 0 || strcmp(name, "void") == 0);
}

// The loader of a module, which a package that moved into it takes.
static unsigned char module_loader_of(const char *module) {
    for (size_t i = 0; i < sizeof(jdk_pkgs_21) / sizeof(jdk_pkgs_21[0]); i++) {
        if (strcmp(jdk_pkgs_21[i].module, module) == 0) {
            return jdk_pkgs_21[i].loader;
        }
    }
    // A module that JDK 21 does not have is one of the tools.
    return 2;
}

// Makes the table of a newer JDK from that of JDK 21 and what differs, both
// sorted.
static void change_jdk_packages(const jdk_pkg_t *changes, int count) {
    int base_count = sizeof(jdk_pkgs_21) / sizeof(jdk_pkgs_21[0]);
    jdk_pkg_t *table = malloc(sizeof(jdk_pkg_t) * (size_t)(base_count + count));
    if (!table) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int size = 0;
    for (int base = 0, next = 0; base < base_count || next < count;) {
        int order = base == base_count ? 1
            : next == count ? -1 : strcmp(jdk_pkgs_21[base].pkg, changes[next].pkg);
        if (order < 0) {
            table[size++] = jdk_pkgs_21[base++];
            continue;
        }
        if (changes[next].module) {
            table[size] = changes[next];
            table[size++].loader = module_loader_of(changes[next].module);
        }
        next++;
        base += order == 0;
    }
    sb_jdk_pkgs = table;
    sb_jdk_pkg_count = size;
}

static const jdk_pkg_t *find_jdk_pkg(const char *pkg) {
    int lo = 0;
    int hi = sb_jdk_pkg_count - 1;
    while (lo <= hi) {
        int mid = lo + (hi - lo) / 2;
        int cmp = strcmp(pkg, sb_jdk_pkgs[mid].pkg);
        if (cmp == 0) {
            return &sb_jdk_pkgs[mid];
        }
        if (cmp < 0) {
            hi = mid - 1;
        } else {
            lo = mid + 1;
        }
    }
    return NULL;
}

// The module of a class of the JDK by its name with dots, else NULL.
static const char *module_of_dotted(const char *class_name) {
    char package[256];
    const char *last = strrchr(class_name, '.');
    size_t length = last ? (size_t)(last - class_name) : 0;
    if (!length || length >= sizeof(package)) {
        return NULL;
    }
    for (size_t i = 0; i < length; i++) {
        package[i] = class_name[i] == '.' ? '/' : class_name[i];
    }
    package[length] = '\0';
    const jdk_pkg_t *found = find_jdk_pkg(package);
    return found ? found->module : NULL;
}

// Binary names use '/', array descriptors keep '[' and optional 'L...;'.
static class_origin_t origin_of_binary(const char *binary) {
    class_origin_t base = {"java.base", 0};
    class_origin_t app = {NULL, 2};
    if (!binary || !binary[0]) {
        return base;
    }
    const char *name = binary;
    while (name[0] == '[') {
        name++;
    }
    if (name[0] != 'L') {
        if (name != binary && name[0] && strchr("ZBCSIJFD", name[0]) && name[1] == '\0') {
            return base;
        }
        if (primitive_class_name(binary) || primitive_class_name(name)) {
            return base;
        }
    }
    const char *plain = name;
    size_t plain_len = strlen(name);
    if (name[0] == 'L') {
        plain = name + 1;
        plain_len = strlen(plain);
        if (plain_len > 0 && plain[plain_len - 1] == ';') {
            plain_len--;
        }
    }
    const char *slash = plain + plain_len;
    while (slash > plain && slash[-1] != '/') {
        slash--;
    }
    if (slash == plain) {
        return app;
    }
    size_t pkg_len = (size_t)(slash - plain - 1);
    char *pkg = name_copy_n(plain, pkg_len);
    const jdk_pkg_t *found = find_jdk_pkg(pkg);
    free(pkg);
    if (!found) {
        return app;
    }
    class_origin_t origin = {found->module, found->loader};
    return origin;
}

void *spacebound_class_get_class_loader(void *classToken) {
    if (!classToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *meta = (spacebound_class_t *)classToken;
    const char *name = meta->name;
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    class_origin_t origin = origin_of_binary(name);
    if (origin.loader == 1) {
        return &spacebound_platform_class_loader;
    }
    if (origin.loader == 2) {
        return &spacebound_app_class_loader;
    }
    return NULL;
}

void *spacebound_thread_context_class_loader(void *thread) {
    if (!thread) {
        return NULL;
    }
    spacebound_thread_obj_t *obj = thread;
    if (!obj->context_class_loader) {
        obj->context_class_loader = &spacebound_app_class_loader;
    }
    return obj->context_class_loader;
}

void spacebound_thread_set_context_class_loader(void *thread, void *loader) {
    ((spacebound_thread_obj_t *)thread)->context_class_loader = loader;
}

static int is_reflection_get_caller(const call_place_t *f) {
    return strcmp(f->cls, "jdk.internal.reflect.Reflection") == 0
        && strcmp(f->method, "getCallerClass") == 0;
}

static int is_jdk_frame_class(const char *dotted) {
    return dotted
        && (strncmp(dotted, "java.", 5) == 0 || strncmp(dotted, "javax.", 6) == 0
            || strncmp(dotted, "jdk.", 4) == 0 || strncmp(dotted, "sun.", 4) == 0);
}

static void dotted_to_binary(const char *dotted, char *out, size_t out_len) {
    size_t pos = 0;
    for (const char *p = dotted; *p && pos + 1 < out_len; p++) {
        out[pos++] = (*p == '.') ? '/' : *p;
    }
    out[pos] = '\0';
}

__attribute__((noinline)) void *spacebound_get_caller_class(void) {
    call_walk_t walk = WALK_FROM_HERE();
    trace_entry_t entry;
    call_place_t pick;
    do {
        if (!next_call(&walk, &entry, &pick)) {
            return NULL;
        }
    } while (is_reflection_get_caller(&pick));
    if (is_jdk_frame_class(pick.cls)) {
        next_call(&walk, &entry, &pick);
    }
    char binary[512];
    dotted_to_binary(pick.cls, binary, sizeof(binary));
    spacebound_class_t *meta = sb_lookup_class(binary);
    if (meta) {
        return meta;
    }
    spacebound_throw_builtin("java/lang/InternalError", "caller class is not loaded");
    return NULL;
}

int spacebound_object_equals(void *a, void *b) {
    if (a == b) {
        return 1;
    }
    if (!a || !b) {
        return 0;
    }
    spacebound_class_t *ma = *(spacebound_class_t **)a;
    spacebound_class_t *mb = *(spacebound_class_t **)b;
    if (ma == &spacebound_String_class && mb == &spacebound_String_class) {
        return spacebound_string_equals(a, b);
    }
    if (ma == mb && is_box_meta(ma)) {
        return box_equals(a, b, ma);
    }
    if (ma == &spacebound_Locale_class) {
        return spacebound_locale_equals(a, b);
    }
    if (is_proxy_class(ma)) {
        return spacebound_proxy_equals(a, b);
    }
    return is_reflect_member(ma) && spacebound_member_equals(a, b);
}

void *spacebound_exception_tostring(void *exc) {
    // Throwable.toString: the class name and the localized message.
    const char *name = "java/lang/Throwable";
    void *stored = NULL;
    if (exc) {
        spacebound_class_t *meta = *(spacebound_class_t **)exc;
        if (meta && meta->name) {
            name = meta->name;
        }
        stored = spacebound_virtual_get_localized_message(exc);
        if (spacebound_pending) {
            return NULL;
        }
    }
    size_t nlen = strlen(name);
    size_t mlen = stored ? (size_t)sb_string_utf8_length((string_t *)stored) : 0;
    char *buf = malloc(nlen + 2 + mlen + 1);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    size_t pos = 0;
    for (size_t i = 0; i < nlen; i++) {
        buf[pos++] = name[i] == '/' ? '.' : name[i];
    }
    if (stored) {
        string_t *sv = stored;
        buf[pos++] = ':';
        buf[pos++] = ' ';
        memcpy(buf + pos, sb_string_utf8(sv), (size_t)sb_string_utf8_length(sv));
        pos += (size_t)sb_string_utf8_length(sv);
    }
    buf[pos] = '\0';
    void *s = sb_new_text(buf, (int)pos);
    free(buf);
    return s;
}

void *spacebound_default_tostring(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    if (meta && is_builtin_exception_meta(meta)) {
        return spacebound_exception_tostring(obj);
    }
    return spacebound_virtual_tostring(obj);
}

// ---------------------------------------------------------------------------
// Strings.
// ---------------------------------------------------------------------------

static void *thread_text(spacebound_thread_obj_t *t) {
    int finished = spacebound_thread_is_terminated(t);
    const char *name = t->name ? t->name : "";
    string_t *group = finished || !group_of(t) ? NULL : *(string_t **)((char *)group_of(t) + group_name_offset);
    size_t size = strlen(name) + 64 + (group ? (size_t)sb_string_utf8_length(group) : 0);
    char *text = malloc(size);
    if (!text) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    // A thread that has ended has no group.
    int length = snprintf(text, size, "Thread[#%lld,%s,%d,%s]", (long long)t->tid, name, t->priority,
        finished ? "" : group ? sb_string_utf8(group) : group_of(t) ? "null" : "main");
    void *string = sb_new_text(text, length);
    free(text);
    return string;
}


// Interned strings: one object for each text (pointer equality matches JVM
// literal identity).
typedef struct intern {
    string_t *s;
    uint32_t hash;
    struct intern *next;
    struct intern *young_next;
} intern_t;

typedef struct {
    intern_t **buckets;
    size_t size;
    size_t count;
} intern_table_t;

// Literals that ran. They live as long as the program, so that the code that
// uses one can keep its address, and the collector need not look at them.
static intern_table_t literals;
// Strings of `String.intern` and names that the runtime makes. This table is
// weak: the collector drops strings nothing else refers to.
static intern_table_t interned;
// Entries of `interned` added since the last collection. Guarded by intern_mu.
static intern_t *young_interned = NULL;
// Heap strings that became literals after `String.intern` made them unique.
static string_t **kept_strings = NULL;
static size_t kept_count = 0;

// Guards the tables. Nothing under it allocates from the collected heap.
static pthread_mutex_t intern_mu = PTHREAD_MUTEX_INITIALIZER;

// Tables key on Java's hash code of the text, spread as HashMap does.
static uint32_t intern_spread(int32_t code) {
    uint32_t h = (uint32_t)code;
    return h ^ (h >> 16);
}

static uint32_t intern_hash(const char *p, int len) {
    return intern_spread(sb_utf8_hash_code(p, len));
}

static void *intern_memory(size_t count, size_t size) {
    void *p = calloc(count, size);
    if (!p) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    return p;
}

static void *intern_calloc(size_t size) {
    return intern_memory(1, size);
}

static string_t *intern_find_in(const intern_table_t *table, const char *p, int len, uint32_t hash) {
    if (table->size == 0) {
        return NULL;
    }
    for (intern_t *e = table->buckets[hash & (table->size - 1)]; e; e = e->next) {
        if (e->hash == hash && sb_string_equals_utf8(e->s, p, (size_t)len)) {
            return e->s;
        }
    }
    return NULL;
}

static string_t *intern_find_text_in(const intern_table_t *table, const string_t *s, uint32_t hash) {
    if (table->size == 0) {
        return NULL;
    }
    for (intern_t *e = table->buckets[hash & (table->size - 1)]; e; e = e->next) {
        if (e->hash == hash && string_same_text(e->s, s)) {
            return e->s;
        }
    }
    return NULL;
}

// Caller holds intern_mu.
static string_t *intern_find(const char *p, int len, uint32_t hash) {
    string_t *found = intern_find_in(&literals, p, len, hash);
    return found ? found : intern_find_in(&interned, p, len, hash);
}

// Caller holds intern_mu, and the table has no string equal to `s`.
static intern_t *intern_add(intern_table_t *table, string_t *s, uint32_t hash) {
    if (table->count >= table->size) {
        size_t size = table->size ? table->size * 2 : 1024;
        intern_t **buckets = intern_memory(size, sizeof(intern_t *));
        for (size_t i = 0; i < table->size; i++) {
            intern_t *e = table->buckets[i];
            while (e) {
                intern_t *next = e->next;
                e->next = buckets[e->hash & (size - 1)];
                buckets[e->hash & (size - 1)] = e;
                e = next;
            }
        }
        free(table->buckets);
        table->buckets = buckets;
        table->size = size;
    }
    intern_t *e = intern_memory(1, sizeof(intern_t));
    e->s = s;
    e->hash = hash;
    e->next = table->buckets[hash & (table->size - 1)];
    table->buckets[hash & (table->size - 1)] = e;
    table->count++;
    return e;
}

// The interned string equal to `s`, which becomes it if there is none.
static string_t *intern_insert(string_t *s, uint32_t hash) {
    pthread_mutex_lock(&intern_mu);
    string_t *found = intern_find_text_in(&literals, s, hash);
    if (!found) {
        found = intern_find_text_in(&interned, s, hash);
    }
    if (!found) {
        intern_t *e = intern_add(&interned, s, hash);
        e->young_next = young_interned;
        young_interned = e;
        found = s;
    }
    pthread_mutex_unlock(&intern_mu);
    return found;
}

// The String of a literal in the code. `slot` belongs to that place, which
// calls this only while the slot is empty.
void *spacebound_literal(void **slot, const char *utf8, int len) {
    uint32_t hash = intern_hash(utf8, len);
    pthread_mutex_lock(&intern_mu);
    string_t *s = intern_find_in(&literals, utf8, len, hash);
    if (!s) {
        s = intern_find_in(&interned, utf8, len, hash);
        if (s) {
            if (kept_count % 64 == 0) {
                kept_strings = realloc(kept_strings, (kept_count + 64) * sizeof(string_t *));
                if (!kept_strings) {
                    fprintf(stderr, "spacebound: out of memory\n");
                    exit(1);
                }
            }
            kept_strings[kept_count++] = s;
        } else {
            s = sb_string_decode_with(intern_calloc, utf8, len);
        }
        intern_add(&literals, s, hash);
    }
    pthread_mutex_unlock(&intern_mu);
    __atomic_store_n(slot, s, __ATOMIC_RELEASE);
    return s;
}

// The interned string of a text. For names, which the JVM interns too.
void *spacebound_new_string(const char *utf8, int len) {
    uint32_t hash = intern_hash(utf8, len);
    pthread_mutex_lock(&intern_mu);
    string_t *found = intern_find(utf8, len, hash);
    pthread_mutex_unlock(&intern_mu);
    if (found) {
        return found;
    }
    return intern_insert(sb_string_from_utf8(utf8, len), hash);
}

// A new String of its own, as the JVM makes for a text that it computes.
void *sb_new_text(const char *utf8, int len) {
    return sb_string_from_utf8(utf8, len);
}

void *sb_string_of(const char *cstr) {
    return spacebound_new_string(cstr, (int)strlen(cstr));
}


// Writes a number in decimal, without a zero byte, and returns its length.
int sb_put_decimal(char out[20], long long value) {
    static const char pairs[] =
        "00010203040506070809101112131415161718192021222324252627282930313233343536373839404142434445464748"
        "49505152535455565758596061626364656667686970717273747576777879808182838485868788899091929394959697"
        "9899";
    char digits[20];
    int at = 20;
    unsigned long long rest = value < 0 ? 0 - (unsigned long long)value : (unsigned long long)value;
    while (rest >= 100) {
        unsigned pair = (unsigned)(rest % 100) * 2;
        rest /= 100;
        at -= 2;
        digits[at] = pairs[pair];
        digits[at + 1] = pairs[pair + 1];
    }
    if (rest >= 10) {
        at -= 2;
        digits[at] = pairs[rest * 2];
        digits[at + 1] = pairs[rest * 2 + 1];
    } else {
        digits[--at] = (char)('0' + rest);
    }
    int sign = value < 0;
    out[0] = '-';
    copy_text(out + sign, digits + at, (size_t)(20 - at));
    return sign + 20 - at;
}

int spacebound_string_length(void *v) {
    return v ? string_length(v) : 0;
}

int spacebound_string_charat(void *v, int index) {
    string_t *s = v;
    if (!s) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    int units = string_length(s);
    if ((unsigned)index >= (unsigned)units) {
        sb_throw_string_index(index, units);
        return 0;
    }
    return string_unit_at(s, index);
}

// First unit `unit` at or after `from` (which is in range), or -1.
static int string_find_unit(const string_t *s, int unit, int from) {
    int n = string_length(s);
    if (string_is_latin1(s)) {
        if (unit > 0xFF) {
            return -1;
        }
        const uint8_t *p = string_latin1(s);
        const uint8_t *hit = memchr(p + from, unit, (size_t)(n - from));
        return hit ? (int)(hit - p) : -1;
    }
    const uint16_t *p = string_utf16(s);
    for (int i = from; i < n; i++) {
        if (p[i] == unit) {
            return i;
        }
    }
    return -1;
}

// String.indexOf(int ch, int from): a supplementary `ch` matches its
// surrogate pair. Returns a UTF-16 index.
int spacebound_string_indexof(void *v, int ch, int from) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    string_t *s = v;
    int units = string_length(s);
    if (from < 0) {
        from = 0;
    }
    if (from >= units || ch < 0 || ch > 0x10FFFF) {
        return -1;
    }
    if (ch < 0x10000) {
        return string_find_unit(s, ch, from);
    }
    if (string_is_latin1(s)) {
        return -1;
    }
    int high = 0xD800 + ((ch - 0x10000) >> 10);
    int low = 0xDC00 + ((ch - 0x10000) & 0x3FF);
    const uint16_t *p = string_utf16(s);
    for (int i = from; i + 1 < units; i++) {
        if (p[i] == high && p[i + 1] == low) {
            return i;
        }
    }
    return -1;
}

void *spacebound_string_repeat(void *v, int count) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (count < 0) {
        char buf[64];
        snprintf(buf, sizeof(buf), "count is negative: %d", count);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return NULL;
    }
    if (count == 1) {
        return v;
    }
    string_t *s = v;
    int units = string_length(s);
    if (units == 0 || count == 0) {
        return LITERAL("");
    }
    if (units > 2147483647 / count) {
        spacebound_throw_builtin(
            "java/lang/OutOfMemoryError", "Required length exceeds implementation limit");
        return NULL;
    }
    int coder = string_is_latin1(s) ? STRING_LATIN1 : STRING_UTF16;
    size_t width = coder == STRING_LATIN1 ? 1 : 2;
    string_t *out = sb_string_alloc_coder(units * count, coder);
    char *to = coder == STRING_LATIN1 ? (char *)string_latin1_buffer(out) : (char *)string_utf16_buffer(out);
    const char *from = coder == STRING_LATIN1 ? (const char *)string_latin1(s) : (const char *)string_utf16(s);
    size_t bytes = (size_t)units * width;
    for (int i = 0; i < count; i++) {
        memcpy(to + (size_t)i * bytes, from, bytes);
    }
    if (string_is_ascii(s)) {
        string_set_ascii(out, 1);
    }
    return string_done(out);
}

void *spacebound_string_substring(void *v, int begin, int end) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = v;
    int units = string_length(s);
    if (begin < 0 || end > units || begin > end) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, units);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
        return NULL;
    }
    if (begin == 0 && end == units) {
        return s;
    }
    if (begin == end) {
        return LITERAL("");
    }
    // Any other substring is a new String, never an interned literal.
    return sb_string_slice(s, begin, end);
}

// A new String of the texts of `parts`, which are Strings.
static string_t *string_join_parts(string_t *const *parts, int count) {
    int64_t total = 0;
    int coder = STRING_LATIN1;
    int ascii = 1;
    for (int i = 0; i < count; i++) {
        total += string_length(parts[i]);
        coder |= string_is_latin1(parts[i]) ? STRING_LATIN1 : STRING_UTF16;
        ascii &= string_is_ascii(parts[i]);
    }
    if (total > 2147483647) {
        spacebound_throw_builtin(
            "java/lang/OutOfMemoryError", "Required length exceeds implementation limit");
        return NULL;
    }
    string_t *out = sb_string_alloc_coder((int)total, coder);
    int at = 0;
    for (int i = 0; i < count; i++) {
        const string_t *part = parts[i];
        int n = string_length(part);
        if (coder == STRING_LATIN1) {
            memcpy(string_latin1_buffer(out) + at, string_latin1(part), (size_t)n);
        } else {
            sb_string_get_units(part, 0, n, string_utf16_buffer(out) + at);
        }
        at += n;
    }
    if (coder == STRING_LATIN1) {
        string_set_ascii(out, ascii);
    }
    return string_finish(out);
}

void *spacebound_string_concat(void *a, void *b) {
    if (!a) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!b) {
        // JDK 21 String.concat begins with str.isEmpty(), so a null argument
        // reports that call rather than concat itself.
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.isEmpty()\" because \"str\" is null");
        return NULL;
    }
    // Concatenation results are fresh values, never interned.
    string_t *parts[2] = {a, b};
    return string_join_parts(parts, 2);
}

int spacebound_string_equals(void *a, void *b) {
    if (a == b) {
        return 1;
    }
    if (!a || !b) {
        return 0;
    }
    string_t *x = a;
    if (x->cls != &spacebound_String_class) {
        return 0;
    }
    string_t *y = b;
    // A non-String argument is never equal (JVM semantics); reading its
    // bytes as a string would also be unsound.
    if (y->cls != &spacebound_String_class) {
        return 0;
    }
    return string_same_text(x, y);
}

// Java String.hashCode: s[0]*31^(n-1) + ... over UTF-16 units.
int spacebound_string_hash(void *v) {
    return v ? sb_string_hash_code(v) : 0;
}

// True when empty or every byte run is Java whitespace: ASCII controls
// plus the multibyte NBSP/Unicode-space sequences Java recognizes.
static int is_java_space(const char *p, int remaining, int *width) {
    unsigned char c = (unsigned char)p[0];
    if (c == ' ' || c == '\t' || c == '\n' || c == '\x0B' || c == '\f' || c == '\r') {
        *width = 1;
        return 1;
    }
    static const char *extras[] = {
        "\xC2\xA0", // U+00A0 no-break space
        "\xE1\x9A\x80", // U+1680 ogham space mark
        "\xE2\x80\x80", "\xE2\x80\x81", "\xE2\x80\x82", "\xE2\x80\x83",
        "\xE2\x80\x84", "\xE2\x80\x85", "\xE2\x80\x86", "\xE2\x80\x87",
        "\xE2\x80\x88", "\xE2\x80\x89", "\xE2\x80\x8A", // U+2000-U+200A
        "\xE2\x80\xA8", "\xE2\x80\xA9", // U+2028/U+2029 line/paragraph separators
        "\xE2\x80\xAF", // U+202F narrow no-break space
        "\xE2\x81\x9F", // U+205F medium mathematical space
        "\xE3\x80\x80", // U+3000 ideographic space
    };
    for (size_t i = 0; i < sizeof(extras) / sizeof(extras[0]); i++) {
        int n = (int)strlen(extras[i]);
        if (remaining >= n && memcmp(p, extras[i], (size_t)n) == 0) {
            *width = n;
            return 1;
        }
    }
    return 0;
}

int sb_unit_is_java_whitespace(int u);

int spacebound_string_isblank(void *v) {
    string_t *s = v;
    if (!s || string_is_empty(s)) {
        return 1;
    }
    int n = string_length(s);
    for (int i = 0; i < n; i++) {
        if (!sb_unit_is_java_whitespace(string_unit_at(s, i))) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_string_valueof_int(int v) {
    char buf[20];
    return sb_new_text(buf, sb_put_decimal(buf, v));
}

void *spacebound_string_valueof_long(long long v) {
    char buf[20];
    return sb_new_text(buf, sb_put_decimal(buf, v));
}

void *spacebound_string_valueof_float(unsigned bits) {
    float f;
    memcpy(&f, &bits, sizeof(f));
    char buf[64];
    sb_format_fp(buf, sizeof(buf), (double)f, 1);
    return sb_new_text(buf, (int)strlen(buf));
}

void *spacebound_string_valueof_double(unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    char buf[64];
    sb_format_fp(buf, sizeof(buf), d, 0);
    return sb_new_text(buf, (int)strlen(buf));
}

void *spacebound_string_valueof_bool(int v) {
    return v ? LITERAL("true") : LITERAL("false");
}

void *spacebound_string_valueof_char(int v) {
    uint16_t unit = (uint16_t)v;
    return sb_string_from_units(&unit, 1);
}

void *spacebound_string_null(void) {
    return LITERAL("null");
}

// Concatenation. The recipe has a letter for each argument, which says what it
// is, and before a constant text a `t` and its length, or a `u` where the text
// is not ASCII. `emitInvokeDynamic` in Codegen.swift writes it.
//
// The new String is the only object that this makes: numbers are written to
// the stack first.
void *spacebound_concat(const char *recipe, const int64_t *args, int count) {
    enum { WIDEST = 32 }; // more than any number needs
    // A piece is ASCII text (`string` NULL, `unit` < 0), one char (`unit`), or
    // a String.
    typedef struct {
        const char *data;
        int len;
        int unit;
        const string_t *string;
    } piece_t;
    piece_t pieces[count + 1];
    char numbers[count * WIDEST + 1];
    int64_t total = 0;
    int used = 0;
    int ascii = 1;
    uint32_t widest = 0;
    for (const char *p = recipe; *p; p++) {
        if (*p == 't' || *p == 'u') {
            size_t length = (unsigned char)p[1];
            if (*p == 't') {
                total += (int64_t)length;
            } else {
                uint32_t wide = 0;
                total += sb_utf8_measure(p + 2, (int)length, &wide);
                widest |= wide;
                ascii = 0;
            }
            p += 1 + length;
            continue;
        }
        int64_t value = args[used];
        char *number = numbers + used * WIDEST;
        piece_t piece = {number, 0, -1, NULL};
        switch (*p) {
        case 'I':
            piece.len = sb_put_decimal(number, (int)value);
            break;
        case 'J':
            piece.len = sb_put_decimal(number, value);
            break;
        case 'C':
            piece.unit = (int)((uint32_t)value & 0xffffu);
            piece.len = 1;
            widest |= (uint32_t)piece.unit;
            ascii &= piece.unit < 0x80;
            break;
        case 'Z':
            piece.data = value & 1 ? "true" : "false";
            piece.len = value & 1 ? 4 : 5;
            break;
        case 'F': {
            uint32_t bits = (uint32_t)value;
            float f;
            memcpy(&f, &bits, sizeof(f));
            sb_format_fp(number, WIDEST, (double)f, 1);
            piece.len = (int)strlen(number);
            break;
        }
        case 'D': {
            double d;
            memcpy(&d, &value, sizeof(d));
            sb_format_fp(number, WIDEST, d, 0);
            piece.len = (int)strlen(number);
            break;
        }
        default: {
            const string_t *s = (const string_t *)(uintptr_t)value;
            if (!s) {
                piece.data = "null";
                piece.len = 4;
            } else {
                piece.string = s;
                piece.len = string_length(s);
                widest |= string_is_latin1(s) ? 0 : 0xFFFF;
                ascii &= string_is_ascii(s);
            }
        }
        }
        pieces[used++] = piece;
        total += piece.len;
    }
    if (total > 2147483647) {
        spacebound_throw_builtin(
            "java/lang/OutOfMemoryError", "Required length exceeds implementation limit");
        return NULL;
    }
    int coder = widest > 0xFF ? STRING_UTF16 : STRING_LATIN1;
    string_t *out = sb_string_alloc_coder((int)total, coder);
    used = 0;
    if (coder == STRING_LATIN1) {
        uint8_t *dst = string_latin1_buffer(out);
        for (const char *p = recipe; *p; p++) {
            if (*p == 't' || *p == 'u') {
                int length = (unsigned char)p[1];
                const char *text = p + 2;
                if (*p == 't') {
                    copy_text((char *)dst, text, (size_t)length);
                    dst += length;
                } else {
                    for (int i = 0; i < length;) {
                        int k = sb_seq_len_at(text + i, length - i);
                        *dst++ = (uint8_t)sb_decode_seq(text + i, k);
                        i += k;
                    }
                }
                p += 1 + length;
                continue;
            }
            const piece_t *piece = &pieces[used++];
            if (piece->string) {
                copy_text((char *)dst, (const char *)string_latin1(piece->string), (size_t)piece->len);
            } else if (piece->unit >= 0) {
                *dst = (uint8_t)piece->unit;
            } else {
                copy_text((char *)dst, piece->data, (size_t)piece->len);
            }
            dst += piece->len;
        }
        string_set_ascii(out, ascii);
        return string_finish(out);
    }
    uint16_t *dst = string_utf16_buffer(out);
    for (const char *p = recipe; *p; p++) {
        if (*p == 't' || *p == 'u') {
            int length = (unsigned char)p[1];
            const char *text = p + 2;
            if (*p == 't') {
                for (int i = 0; i < length; i++) {
                    *dst++ = (unsigned char)text[i];
                }
            } else {
                uint32_t wide = 0;
                int n = sb_utf8_measure(text, length, &wide);
                sb_utf8_decode_units(text, length, dst);
                dst += n;
            }
            p += 1 + length;
            continue;
        }
        const piece_t *piece = &pieces[used++];
        if (piece->string) {
            sb_string_get_units(piece->string, 0, piece->len, dst);
        } else if (piece->unit >= 0) {
            *dst = (uint16_t)piece->unit;
        } else {
            for (int i = 0; i < piece->len; i++) {
                dst[i] = (unsigned char)piece->data[i];
            }
        }
        dst += piece->len;
    }
    // One piece has a unit above 0xFF, so this is canonical.
    return string_finish(out);
}

// ---------------------------------------------------------------------------
// StringBuilder.
// ---------------------------------------------------------------------------

_Static_assert(offsetof(sb_t, buf) == BUILDER_BUFFER_OFFSET, "where the collector finds the buffer");

// Units `begin` to `end` (in range) as a new String.
string_t *sb_slice(const sb_t *sb, int begin, int end) {
    if (sb->coder == STRING_LATIN1) {
        string_t *s = sb_string_alloc_latin1(end - begin);
        memcpy(string_latin1_buffer(s), sb_latin1(sb) + begin, (size_t)(end - begin));
        if (sb->ascii) {
            string_set_ascii(s, 1);
        }
        return string_done(s);
    }
    return sb_string_from_units(sb_utf16(sb) + begin, end - begin);
}

void sb_reject_charsequence(void *obj) {
    const char *name = "unknown";
    if (obj) {
        spacebound_class_t *meta = *(spacebound_class_t **)obj;
        if (meta && meta->name) {
            name = meta->name;
        }
    }
    char buf[256];
    snprintf(buf, sizeof(buf), "unsupported CharSequence %s", name);
    spacebound_throw_builtin("java/lang/InternalError", buf);
}

// A string or builder as it is, and the text of a CharSequence that compiled
// code defines. NULL with an exception pending.
void *sb_cs_text(void *cs) {
    if (!cs) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class || spacebound_is_builder_class(meta)) {
        return cs;
    }
    if (!meta->vtable) {
        sb_reject_charsequence(cs);
        return NULL;
    }
    void *text = spacebound_virtual_tostring(cs);
    return spacebound_pending ? NULL : text;
}

int spacebound_cs_length(void *cs) {
    cs = sb_cs_text(cs);
    if (!cs) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class) {
        return spacebound_string_length(cs);
    }
    if (spacebound_is_builder_class(meta)) {
        return ((sb_t *)cs)->count;
    }
    return 0;
}

int spacebound_cs_charat(void *cs, int index) {
    cs = sb_cs_text(cs);
    if (!cs) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class) {
        return spacebound_string_charat(cs, index);
    }
    if (spacebound_is_builder_class(meta)) {
        return spacebound_sb_charat(cs, index);
    }
    return 0;
}

void *spacebound_cs_subsequence(void *cs, int start, int end) {
    cs = sb_cs_text(cs);
    if (!cs) {
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class) {
        return spacebound_string_substring(cs, start, end);
    }
    if (spacebound_is_builder_class(meta)) {
        sb_t *sb = cs;
        if (start < 0 || start > end || end > sb->count) {
            char buf[96];
            snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", start, end, sb->count);
            spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
            return NULL;
        }
        if (start == end) {
            return LITERAL("");
        }
        return sb_slice(sb, start, end);
    }
    return NULL;
}

void *spacebound_cs_tostring(void *cs) {
    cs = sb_cs_text(cs);
    if (!cs) {
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class) {
        return cs;
    }
    if (spacebound_is_builder_class(meta)) {
        return spacebound_sb_tostring(cs);
    }
    return NULL;
}

void spacebound_reject_utf16(void) {
    spacebound_throw_builtin("java/lang/InternalError", "UTF-16 String value is not representable");
}

void *spacebound_line_separator(void) {
    return LITERAL("\n");
}

typedef struct {
    void *key;
    void *value;
} sysprop_entry_t;

static sysprop_entry_t *sysprop_entries;
static int sysprop_count;
static int sysprop_cap;

// The object that System.getProperties returned, if a program asked for it.
// The properties are in there from then on, and these are its methods.
static void *properties;
static void *(*properties_get)(void *properties, void *key);
static void *(*properties_set)(void *properties, void *key, void *value);
static void *(*properties_remove)(void *properties, void *key);

static void sysprop_grow(void) {
    int need = sysprop_count + 1;
    if (need <= sysprop_cap) {
        return;
    }
    int next = sysprop_cap ? sysprop_cap * 2 : 8;
    while (next < need) {
        next *= 2;
    }
    sysprop_entry_t *grown =
        realloc(sysprop_entries, (size_t)next * sizeof(sysprop_entry_t));
    if (!grown) {
        return;
    }
    sysprop_entries = grown;
    sysprop_cap = next;
}

static void sysprop_require_key(void *key) {
    if (!key) {
        spacebound_throw_builtin("java/lang/NullPointerException", "key can't be null");
        return;
    }
    if (spacebound_string_length(key) == 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "key can't be empty");
    }
}

static int sysprop_ready = 0;

static void sysprop_put_lit(const char *key, const char *value) {
    void *k = spacebound_new_string(key, (int)strlen(key));
    void *v = spacebound_new_string(value, (int)strlen(value));
    spacebound_system_set_property(k, v);
}

#include "sb_host_locale.h"

static spacebound_java_release_t java_release = {"21", "21", "", "", ""};

void spacebound_set_java_release(const spacebound_java_release_t *release) {
    java_release = *release;
    int feature = atoi(release->version);
    sb_select_unicode(feature);
#define CHANGE_PACKAGES(release) \
    change_jdk_packages(jdk_pkgs_##release, sizeof(jdk_pkgs_##release) / sizeof(jdk_pkgs_##release[0]))
    if (feature >= 27) CHANGE_PACKAGES(27);
    else if (feature >= 26) CHANGE_PACKAGES(26);
    else if (feature >= 25) CHANGE_PACKAGES(25);
    else if (feature >= 24) CHANGE_PACKAGES(24);
    else if (feature >= 22) CHANGE_PACKAGES(22);
}

// About the JDK whose classes the program has. The virtual machine is not one
// of the JDK's.
static void sysprop_put_java(void) {
    int feature = atoi(java_release.version);
    char text[32];
    snprintf(text, sizeof(text), "%d", feature);
    sysprop_put_lit("java.specification.version", text);
    sysprop_put_lit("java.vm.specification.version", text);
    snprintf(text, sizeof(text), "%d.0", feature + 44);
    sysprop_put_lit("java.class.version", text);
    sysprop_put_lit("java.specification.name", "Java Platform API Specification");
    sysprop_put_lit("java.specification.vendor", "Oracle Corporation");
    sysprop_put_lit("java.vm.specification.name", "Java Virtual Machine Specification");
    sysprop_put_lit("java.vm.specification.vendor", "Oracle Corporation");
    sysprop_put_lit("java.version", java_release.version);
    sysprop_put_lit("java.version.date", java_release.date);
    sysprop_put_lit("java.runtime.name", "OpenJDK Runtime Environment");
    sysprop_put_lit("java.runtime.version", java_release.runtime_version);
    sysprop_put_lit("java.vendor", java_release.vendor);
    if (java_release.vendor_version[0]) {
        sysprop_put_lit("java.vendor.version", java_release.vendor_version);
    }
    sysprop_put_lit("java.vm.name", "Spacebound");
    sysprop_put_lit("java.vm.vendor", "Spacebound");
    sysprop_put_lit("java.vm.version", java_release.runtime_version);
    sysprop_put_lit("java.home", "/spacebound-jdk");
    sysprop_put_lit("sun.boot.library.path", "/spacebound-jdk/lib");
    // There are no classes to look for outside the program.
    sysprop_put_lit("java.class.path", "");
}

// About the machine, the user and the process, from where a JVM takes them.
static void sysprop_put_system(void) {
    struct utsname machine;
    int known = uname(&machine) == 0;
#ifdef __APPLE__
    sysprop_put_lit("os.name", "Mac OS X");
    char release[64];
    size_t size = sizeof(release);
    sysprop_put_lit("os.version",
        sysctlbyname("kern.osproductversion", release, &size, NULL, 0) == 0 ? release : "Unknown");
#else
    sysprop_put_lit("os.name", known ? machine.sysname : "Unknown");
    sysprop_put_lit("os.version", known ? machine.release : "Unknown");
#endif
#if defined(__aarch64__)
    sysprop_put_lit("os.arch", "aarch64");
#elif defined(__APPLE__)
    sysprop_put_lit("os.arch", "x86_64");
#elif defined(__x86_64__)
    sysprop_put_lit("os.arch", "amd64");
#else
    sysprop_put_lit("os.arch", known ? machine.machine : "Unknown");
#endif
    (void)known;

    struct passwd *user = getpwuid(getuid());
    sysprop_put_lit("user.name", user && user->pw_name ? user->pw_name : "?");
    const char *home = user ? user->pw_dir : NULL;
    if (!home || strlen(home) < 2) {
        home = getenv("HOME");
    }
    sysprop_put_lit("user.home", home && home[0] ? home : "?");
    char path[PATH_MAX];
    if (getcwd(path, sizeof(path))) {
        sysprop_put_lit("user.dir", path);
    }
    const char *temporary = "/tmp";
    const char *libraries = getenv("LD_LIBRARY_PATH");
    const char *standard = "/usr/java/packages/lib:/usr/lib64:/lib64:/lib:/usr/lib";
#ifdef __APPLE__
    if (confstr(_CS_DARWIN_USER_TEMP_DIR, path, sizeof(path)) > 0) {
        temporary = path;
    }
    libraries = getenv("JAVA_LIBRARY_PATH");
    standard = "/Library/Java/Extensions:/Network/Library/Java/Extensions:/System/Library/Java/Extensions:/usr/lib/java:.";
#endif
    sysprop_put_lit("java.io.tmpdir", temporary);
    char *all = malloc((libraries ? strlen(libraries) : 0) + strlen(standard) + 2);
    if (!all) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    sprintf(all, "%s%s%s", libraries ? libraries : "", libraries && libraries[0] ? ":" : "", standard);
    sysprop_put_lit("java.library.path", all);
    free(all);
}

static void sysprop_seed(void) {
    if (sysprop_ready) {
        return;
    }
    sysprop_ready = 1;
    sysprop_put_lit("line.separator", "\n");
    sysprop_put_lit("file.separator", "/");
    sysprop_put_lit("path.separator", ":");
    sysprop_put_lit("file.encoding", "UTF-8");
    sysprop_put_lit("native.encoding", "UTF-8");
    sysprop_put_lit("sun.jnu.encoding", "UTF-8");
    sysprop_put_lit("stdout.encoding", "UTF-8");
    sysprop_put_lit("stderr.encoding", "UTF-8");
    // JDK 25 added it, and from 26 on `StaticProperty` needs it.
    if (atoi(java_release.version) >= 25) {
        sysprop_put_lit("stdin.encoding", "UTF-8");
    }
    sysprop_put_lit("sun.arch.data.model", "64");
    sysprop_put_lit("sun.cpu.endian", "little");
    sysprop_put_lit("sun.io.unicode.encoding", "UnicodeLittle");
    put_host_locale(sysprop_put_lit);
    sysprop_put_java();
    sysprop_put_system();
}

void *spacebound_system_get_property(void *key, void *def) {
    sysprop_require_key(key);
    if (spacebound_pending) {
        return def;
    }
    if (properties) {
        void *value = properties_get(properties, key);
        return value ? value : def;
    }
    sysprop_seed();
    for (int i = 0; i < sysprop_count; i++) {
        if (spacebound_string_equals(sysprop_entries[i].key, key)) {
            return sysprop_entries[i].value;
        }
    }
    return def;
}

void *spacebound_system_get_property0(void *key) {
    return spacebound_system_get_property(key, NULL);
}

void *spacebound_system_properties(
    void *fresh, void *(*get)(void *, void *), void *(*set)(void *, void *, void *),
    void *(*remove)(void *, void *)
) {
    if (properties) {
        return properties;
    }
    sysprop_seed();
    for (int i = 0; i < sysprop_count && !spacebound_pending; i++) {
        set(fresh, sysprop_entries[i].key, sysprop_entries[i].value);
    }
    properties_get = get;
    properties_set = set;
    properties_remove = remove;
    properties = fresh;
    return fresh;
}

void *spacebound_system_clear_property(void *key) {
    sysprop_require_key(key);
    if (spacebound_pending) {
        return NULL;
    }
    if (properties) {
        return properties_remove(properties, key);
    }
    sysprop_seed();
    for (int i = 0; i < sysprop_count; i++) {
        if (spacebound_string_equals(sysprop_entries[i].key, key)) {
            void *old = sysprop_entries[i].value;
            sysprop_entries[i] = sysprop_entries[--sysprop_count];
            return old;
        }
    }
    return NULL;
}

void spacebound_system_set_properties(void *replacement) {
    if (!replacement) {
        spacebound_throw_builtin("java/lang/NullPointerException", "null properties");
        return;
    }
    properties = replacement;
}

void *spacebound_loader_app(void);

int spacebound_preview_feature(void) {
    return 0;
}

long long spacebound_vm_uid(void) {
    return (long long)getuid();
}

long long spacebound_vm_euid(void) {
    return (long long)geteuid();
}

long long spacebound_vm_gid(void) {
    return (long long)getgid();
}

long long spacebound_vm_egid(void) {
    return (long long)getegid();
}

void *spacebound_vm_latest_loader(void) {
    return spacebound_loader_app();
}

void *spacebound_vm_arguments(void) {
    return spacebound_new_objarray(&spacebound_String_class, 0);
}

extern char **environ;

void *spacebound_system_environment(void *map, void *(*put)(void *, void *, void *)) {
    // Backwards, so that the first of two values with one name stays.
    int count = 0;
    while (environ[count]) {
        count++;
    }
    for (int i = count - 1; i >= 0 && !spacebound_pending; i--) {
        const char *entry = environ[i];
        // A name can start with "=".
        const char *equals = entry[0] ? strchr(entry + 1, '=') : NULL;
        if (equals) {
            void *name = spacebound_new_string(entry, (int)(equals - entry));
            put(map, name, spacebound_new_string(equals + 1, (int)strlen(equals + 1)));
        }
    }
    return map;
}

typedef struct {
    spacebound_class_t *cls;
} spacebound_stackwalker_obj_t;

typedef struct {
    spacebound_class_t *cls;
    int empty;
    void *value;
} spacebound_optional_obj_t;

static spacebound_optional_obj_t spacebound_empty_optional = {
    .cls = &spacebound_Optional_class,
    .empty = 1,
    .value = NULL,
};

void *spacebound_stackwalker_new(void) {
    spacebound_stackwalker_obj_t *w = alloc_struct(sizeof(spacebound_stackwalker_obj_t));
    w->cls = &spacebound_StackWalker_class;
    return w;
}

void *spacebound_optional_empty_ref(void) {
    return &spacebound_empty_optional;
}

void *spacebound_stackwalker_walk_empty(void *walker, void *function) {
    (void)walker;
    (void)function;
    return spacebound_optional_empty_ref();
}

void *spacebound_optional_or_else(void *opt, void *other) {
    if (!opt) {
        return other;
    }
    spacebound_optional_obj_t *o = opt;
    if (o->cls != &spacebound_Optional_class) {
        return other;
    }
    return o->empty ? other : o->value;
}

// Commons-logging has no backend in a closed image: every logger is this
// shared no-op instance, level checks answer false in codegen, and all
// write methods are elided there. getLog accepts the Class or String key
// so both LogFactory overloads share one entry point.
typedef struct {
    spacebound_class_t *cls;
} spacebound_log_obj_t;

static spacebound_log_obj_t spacebound_shared_log = {
    .cls = &spacebound_Log_class,
};

void *spacebound_log_get_log(void *key) {
    (void)key;
    return &spacebound_shared_log;
}

void *spacebound_string_format0(void *format, void *args) {
    (void)args;
    if (!format) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return format;
}

void *spacebound_system_set_property(void *key, void *value) {
    sysprop_require_key(key);
    if (spacebound_pending) {
        return NULL;
    }
    if (!value) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (properties) {
        return properties_set(properties, key, value);
    }
    sysprop_seed();
    for (int i = 0; i < sysprop_count; i++) {
        if (spacebound_string_equals(sysprop_entries[i].key, key)) {
            void *old = sysprop_entries[i].value;
            sysprop_entries[i].value = value;
            return old;
        }
    }
    sysprop_grow();
    if (sysprop_count >= sysprop_cap) {
        return NULL;
    }
    sysprop_entries[sysprop_count].key = key;
    sysprop_entries[sysprop_count].value = value;
    sysprop_count++;
    return NULL;
}

// ---------------------------------------------------------------------------
// Arrays.
// ---------------------------------------------------------------------------

// The size of an element of a primitive type, as the JVM stores it, or 0.
static int primitive_width(int code) {
    switch (code) {
    case 'Z':
    case 'B': return 1;
    case 'C':
    case 'S': return 2;
    case 'I':
    case 'F': return 4;
    case 'J':
    case 'D': return 8;
    default: return 0;
    }
}

// An element of an array of any type that fits an int, and the bits of a float.
static int32_t array_int(const void *array, int code, int index) {
    const char *data = ARRAY_DATA(array);
    switch (code) {
    case 'Z':
    case 'B': return ((const int8_t *)data)[index];
    case 'C': return ((const uint16_t *)data)[index];
    case 'S': return ((const int16_t *)data)[index];
    default: return ((const int32_t *)data)[index];
    }
}

#define ARRAY_HASH(type)                                                                                                \
    for (int i = 0; i < length; i++) {                                                                                  \
        hash = hash * 31 + (uint32_t)((const type *)data)[from + i];                                                    \
    }                                                                                                                   \
    break

// ArraysSupport.vectorizedHashCode. The last argument is the code of
// `newarray` for the elements: a boolean stands for a byte without a sign.
int spacebound_vectorized_hash(void *array, int from, int length, int initial, int type) {
    const char *data = ARRAY_DATA(array);
    uint32_t hash = (uint32_t)initial;
    switch (type) {
    case 4: ARRAY_HASH(uint8_t);
    case 5: ARRAY_HASH(uint16_t);
    case 8: ARRAY_HASH(int8_t);
    case 9: ARRAY_HASH(int16_t);
    case 10: ARRAY_HASH(int32_t);
    default: {
        char message[64];
        snprintf(message, sizeof(message), "unrecognized basic type: %d", type);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
    }
    }
    return (int)hash;
}

// The hash of the characters in a byte[] with two for each.
int spacebound_utf16_hash(int initial, void *array, int from, int length) {
    return spacebound_vectorized_hash(array, from, length, initial, 5);
}

static void array_set_int(void *array, int code, int index, int32_t value) {
    char *data = ARRAY_DATA(array);
    switch (code) {
    case 'Z':
    case 'B': ((int8_t *)data)[index] = (int8_t)value; break;
    case 'C':
    case 'S': ((int16_t *)data)[index] = (int16_t)value; break;
    default: ((int32_t *)data)[index] = value; break;
    }
}

void *spacebound_get_suppressed(void *exc) {
    if (!exc) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    exception_record_t *list = exception_record(exc, 0);
    int n = list ? (int)list->suppressed_count : 0;
    void *array = spacebound_new_objarray(&spacebound_Throwable_class, n);
    if (!array || spacebound_pending) {
        return NULL;
    }
    void **slots = (void **)ARRAY_DATA(array);
    for (int i = 0; i < n; i++) {
        slots[i] = list->suppressed[i];
    }
    return array;
}

void *spacebound_string_from_latin1_bytes(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    array_header_t *header = array;
    int length = header->length;
    if (length <= 0) {
        return LITERAL("");
    }
    return sb_string_from_latin1((const uint8_t *)ARRAY_DATA(array), length);
}

void *spacebound_string_join(void *prefix, void *suffix, void *delim, void *elts, int count) {
    if (!prefix || !suffix || !delim || !elts) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    array_header_t *header = elts;
    if (count < 0 || count > header->length) {
        spacebound_throw_aioobe(count, header->length);
        return NULL;
    }
    string_t *pre = prefix;
    string_t *suf = suffix;
    string_t *del = delim;
    void **slots = (void **)ARRAY_DATA(elts);
    for (int i = 0; i < count; i++) {
        if (!slots[i]) {
            spacebound_throw_builtin("java/lang/NullPointerException", NULL);
            return NULL;
        }
    }
    // The collector updates a buffer of references when it moves a String.
    int n = count > 0 ? 2 * count + 1 : 2;
    void **parts = alloc_refs((size_t)n);
    int at = 0;
    parts[at++] = pre;
    for (int i = 0; i < count; i++) {
        if (i > 0) {
            parts[at++] = del;
        }
        parts[at++] = slots[i];
    }
    parts[at++] = suf;
    return string_join_parts((string_t *const *)parts, at);
}

void *spacebound_string_from_bytes_and_coder(void *array, int coder) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (coder == 0) {
        return spacebound_string_from_latin1_bytes(array);
    }
    // UTF-16 in the platform's byte order, as StringUTF16 packs it.
    int length = ((array_header_t *)array)->length / 2;
    uint16_t *units = malloc(sizeof(uint16_t) * (size_t)(length > 0 ? length : 1));
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    memcpy(units, ARRAY_DATA(array), (size_t)length * sizeof(uint16_t));
    string_t *made = sb_string_from_units(units, length);
    free(units);
    return made;
}

void *spacebound_new_primitive_array(int code, int length);

void *spacebound_string_to_chars(void *v) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = v;
    const unsigned char *p = (const unsigned char *)sb_string_utf8(s);
    int units = 0;
    for (int i = 0; i < sb_string_utf8_length(s);) {
        int need = sb_utf8_seq_len(p[i]);
        if (need > sb_string_utf8_length(s) - i) {
            need = 1;
        }
        units += need == 4 ? 2 : 1;
        i += need;
    }
    void *array = spacebound_new_primitive_array('C', units);
    if (!array || spacebound_pending) {
        return NULL;
    }
    uint16_t *elems = (uint16_t *)ARRAY_DATA(array);
    int out = 0;
    for (int i = 0; i < sb_string_utf8_length(s);) {
        int need = sb_utf8_seq_len(p[i]);
        if (need > sb_string_utf8_length(s) - i) {
            need = 1;
        }
        uint32_t cp = 0xFFFD;
        if (need == 1) {
            cp = p[i];
        } else if (need == 2) {
            cp = ((uint32_t)(p[i] & 0x1F) << 6) | (uint32_t)(p[i + 1] & 0x3F);
        } else if (need == 3) {
            cp = ((uint32_t)(p[i] & 0x0F) << 12) | ((uint32_t)(p[i + 1] & 0x3F) << 6)
                | (uint32_t)(p[i + 2] & 0x3F);
        } else {
            cp = ((uint32_t)(p[i] & 0x07) << 18) | ((uint32_t)(p[i + 1] & 0x3F) << 12)
                | ((uint32_t)(p[i + 2] & 0x3F) << 6) | (uint32_t)(p[i + 3] & 0x3F);
        }
        if (need == 4 && cp >= 0x10000 && cp <= 0x10FFFF) {
            uint32_t u = cp - 0x10000;
            elems[out++] = (int32_t)(0xD800 + (u >> 10));
            elems[out++] = (int32_t)(0xDC00 + (u & 0x3FF));
        } else if (cp <= 0xFFFF) {
            elems[out++] = (int32_t)cp;
        } else {
            elems[out++] = 0xFFFD;
        }
        i += need;
    }
    return array;
}

void spacebound_digits_put_latin1(void *array, int index, int value) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    array_header_t *header = array;
    // Assertions are off (desiredAssertionStatus is false). Still refuse
    // an index the array does not have: Unsafe would scribble, and this
    // store is the runtime's stand-in for that scribble.
    if (index < 0 || index >= header->length) {
        spacebound_throw_aioobe(index, header->length);
        return;
    }
    ((int8_t *)ARRAY_DATA(array))[index] = value & 0xff;
}

static spacebound_class_t spacebound_prim_boolean = {CLASS_HEADER, "boolean", NULL, NULL, 0};
static spacebound_class_t spacebound_prim_byte = {CLASS_HEADER, "byte", NULL, NULL, 0};
static spacebound_class_t spacebound_prim_char = {CLASS_HEADER, "char", NULL, NULL, 0};
static spacebound_class_t spacebound_prim_short = {CLASS_HEADER, "short", NULL, NULL, 0};
static spacebound_class_t spacebound_prim_int = {CLASS_HEADER, "int", NULL, NULL, 0};
static spacebound_class_t spacebound_prim_long = {CLASS_HEADER, "long", NULL, NULL, 0};
static spacebound_class_t spacebound_prim_float = {CLASS_HEADER, "float", NULL, NULL, 0};
static spacebound_class_t spacebound_prim_double = {CLASS_HEADER, "double", NULL, NULL, 0};
static spacebound_class_t spacebound_prim_void = {CLASS_HEADER, "void", NULL, NULL, 0};

static void register_primitives(void) {
    register_builtin(&spacebound_prim_boolean);
    register_builtin(&spacebound_prim_byte);
    register_builtin(&spacebound_prim_char);
    register_builtin(&spacebound_prim_short);
    register_builtin(&spacebound_prim_int);
    register_builtin(&spacebound_prim_long);
    register_builtin(&spacebound_prim_float);
    register_builtin(&spacebound_prim_double);
    register_builtin(&spacebound_prim_void);
}

void *spacebound_wrapper_type_class(const char *wrapper) {
    static int ready = 0;
    if (!ready) {
        register_primitives();
        ready = 1;
    }
    static const struct {
        const char *wrapper;
        spacebound_class_t *prim;
    } table[] = {
        {"java/lang/Boolean", &spacebound_prim_boolean},
        {"java/lang/Byte", &spacebound_prim_byte},
        {"java/lang/Character", &spacebound_prim_char},
        {"java/lang/Short", &spacebound_prim_short},
        {"java/lang/Integer", &spacebound_prim_int},
        {"java/lang/Long", &spacebound_prim_long},
        {"java/lang/Float", &spacebound_prim_float},
        {"java/lang/Double", &spacebound_prim_double},
        {"java/lang/Void", &spacebound_prim_void},
    };
  for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        if (strcmp(wrapper, table[i].wrapper) == 0) {
            return table[i].prim;
        }
    }
    return NULL;
}

void *spacebound_primitive_class(void *name) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = name;
    static int ready = 0;
    if (!ready) {
        register_primitives();
        ready = 1;
    }
    struct {
        const char *name;
        spacebound_class_t *cls;
    } table[] = {
        {"boolean", &spacebound_prim_boolean},
        {"byte", &spacebound_prim_byte},
        {"char", &spacebound_prim_char},
        {"short", &spacebound_prim_short},
        {"int", &spacebound_prim_int},
        {"long", &spacebound_prim_long},
        {"float", &spacebound_prim_float},
        {"double", &spacebound_prim_double},
        {"void", &spacebound_prim_void},
    };
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        size_t n = strlen(table[i].name);
        if ((size_t)sb_string_utf8_length(s) == n && memcmp(sb_string_utf8(s), table[i].name, n) == 0) {
            return table[i].cls;
        }
    }
    return NULL;
}

long long spacebound_nano_time(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0;
    }
    return (long long)ts.tv_sec * 1000000000LL + (long long)ts.tv_nsec;
}

// Arrays of one dimension of the primitive types, so that making one needs no
// search. Every other array class is made at its first use.
#define PRIMITIVE_ARRAY(name) {CLASS_HEADER, name, &spacebound_Object_class, NULL, 0}
spacebound_class_t spacebound_boolean_array_class = PRIMITIVE_ARRAY("[Z");
static spacebound_class_t byte_array_class = PRIMITIVE_ARRAY("[B");
static spacebound_class_t char_array_class = PRIMITIVE_ARRAY("[C");
static spacebound_class_t short_array_class = PRIMITIVE_ARRAY("[S");
static spacebound_class_t int_array_class = PRIMITIVE_ARRAY("[I");
static spacebound_class_t long_array_class = PRIMITIVE_ARRAY("[J");
static spacebound_class_t float_array_class = PRIMITIVE_ARRAY("[F");
static spacebound_class_t double_array_class = PRIMITIVE_ARRAY("[D");

static spacebound_class_t *primitive_array_class(int code) {
    switch (code) {
    case 'Z': return &spacebound_boolean_array_class;
    case 'B': return &byte_array_class;
    case 'C': return &char_array_class;
    case 'S': return &short_array_class;
    case 'I': return &int_array_class;
    case 'J': return &long_array_class;
    case 'F': return &float_array_class;
    case 'D': return &double_array_class;
    default: return NULL;
    }
}

static void register_primitive_arrays(void) {
    for (const char *code = "ZBCSIJFD"; *code; code++) {
        register_builtin(primitive_array_class(*code));
    }
}

typedef struct arrayclass {
    spacebound_class_t base;
    struct arrayclass *next;
    uint32_t hash;
    _Atomic(const spacebound_class_t *) element; // that `array_class_of` was asked for
    // "[[J", "[Ljava/lang/String;", ...
    char name[];
} arrayclass_t;

static arrayclass_t **array_classes;

static arrayclass_t *find_array_class(uint32_t hash, const char *elem, size_t elem_length, int is_ref, int dims) {
    size_t length = (size_t)dims + elem_length + (is_ref ? 2 : 0);
    for (arrayclass_t *c = __atomic_load_n(&SB_LAZY_TABLE(array_classes, CLASS_BUCKETS)[hash % CLASS_BUCKETS], __ATOMIC_ACQUIRE); c; c = c->next) {
        if (c->hash == hash && strlen(c->name) == length && c->name[dims - 1] == '[' && c->name[dims] != '['
            && memcmp(c->name + dims + (is_ref ? 1 : 0), elem, elem_length) == 0)
        {
            return c;
        }
    }
    return NULL;
}

// There is one class for each type of array, whichever thread asks first.
static spacebound_class_t *array_class_for(const char *elem, int is_ref, int dims) {
    size_t elem_length = is_ref ? strlen(elem) : 1;
    // An element that is itself an array: "[Ljava/lang/Object;" is one more
    // dimension of java/lang/Object.
    if (is_ref && elem[0] == '[') {
        size_t nested = strspn(elem, "[");
        dims += (int)nested;
        elem += nested;
        elem_length -= nested;
        is_ref = elem[0] == 'L';
        if (is_ref) {
            elem++;
            elem_length -= 2;
        }
    }
    if (!is_ref && dims == 1) {
        return primitive_array_class(elem[0]);
    }
    uint32_t hash = name_hash(NAME_HASH_START + (uint32_t)dims * 31 + (uint32_t)is_ref, elem, elem_length);
    arrayclass_t *c = find_array_class(hash, elem, elem_length, is_ref, dims);
    if (c) {
        return &c->base;
    }
    size_t length = (size_t)dims + elem_length + (is_ref ? 2 : 0);
    c = malloc(sizeof(arrayclass_t) + length + 1);
    if (!c) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    memset(c->name, '[', (size_t)dims);
    snprintf(c->name + dims, length + 1 - (size_t)dims,
        is_ref ? "L%.*s;" : "%.*s", (int)elem_length, elem);
    c->hash = hash;
    c->base = (spacebound_class_t){CLASS_HEADER, c->name, &spacebound_Object_class, NULL, 0};
    atomic_init(&c->element, NULL);
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock);
    arrayclass_t *other = find_array_class(hash, elem, elem_length, is_ref, dims);
    if (other) {
        pthread_mutex_unlock(&lock);
        free(c);
        return &other->base;
    }
    // Type checks look the class up by its name, so it is registered first.
    spacebound_register_class(&c->base);
    c->next = SB_LAZY_TABLE(array_classes, CLASS_BUCKETS)[hash % CLASS_BUCKETS];
    __atomic_store_n(&SB_LAZY_TABLE(array_classes, CLASS_BUCKETS)[hash % CLASS_BUCKETS], c, __ATOMIC_RELEASE);
    pthread_mutex_unlock(&lock);
    return &c->base;
}

// The class of the arrays of `elem`, which most programs make many of.
static spacebound_class_t *array_class_of(const spacebound_class_t *elem) {
    static _Atomic(arrayclass_t *) *known;
    _Atomic(arrayclass_t *) *table = (_Atomic(arrayclass_t *) *)sb_lazy_table(
        &known, 4096 * sizeof(_Atomic(arrayclass_t *)));
    _Atomic(arrayclass_t *) *slot = &table[address_hash(elem) % 4096];
    arrayclass_t *c = atomic_load_explicit(slot, memory_order_acquire);
    if (c && atomic_load_explicit(&c->element, memory_order_relaxed) == elem) {
        return &c->base;
    }
    c = (arrayclass_t *)array_class_for(elem->name, 1, 1);
    const spacebound_class_t *first = NULL;
    if (atomic_compare_exchange_strong(&c->element, &first, elem) || first == elem) {
        atomic_store_explicit(slot, c, memory_order_release);
    }
    return &c->base;
}

static int class_token_is_prim(void *p);

// True for array classes (all have NULL vtables and answer the Object
// defaults for toString/hashCode/equals, matching the JVM).
int spacebound_is_array_class(void *meta) {
    return meta && !class_token_is_prim(meta) && ((spacebound_class_t *)meta)->name
        && ((spacebound_class_t *)meta)->name[0] == '[';
}

static void *new_primitive_array(int code, int length, int nullable) {
    if (length < 0) {
        throw_negative_array_size(length);
        return NULL;
    }
    int elem_size = primitive_width(code);
    if (!elem_size) {
        spacebound_throw_builtin("java/lang/InternalError", "bad primitive array");
        return NULL;
    }
    spacebound_class_t *cls = primitive_array_class(code);
    uint8_t *mem = alloc_checked((int64_t)(sizeof(array_header_t) + (size_t)elem_size * (size_t)length), SB_GC_ATOMIC, nullable);
    if (!mem) {
        return NULL; // OutOfMemoryError
    }
    ((array_header_t *)mem)->cls = cls;
    ((array_header_t *)mem)->length = length;
    sb_publish();
    return mem;
}

void *spacebound_new_primitive_array(int code, int length) {
    return new_primitive_array(code, length, 0);
}

// For newarray in compiled code, which checks for an exception after it:
// NULL with OutOfMemoryError pending when there is no memory for the array.
void *spacebound_newarray(int code, int length) {
    return new_primitive_array(code, length, 1);
}

void *spacebound_new_array(int elem_size, int length) {
    int code = 'I';
    if (elem_size == 1) {
        code = 'Z';
    } else if (elem_size == 8) {
        code = 'J';
    }
    return spacebound_new_primitive_array(code, length);
}

static void *new_objarray(spacebound_class_t *elem, int length, int nullable) {
    if (length < 0) {
        throw_negative_array_size(length);
        return NULL;
    }
    spacebound_class_t *cls = array_class_of(elem ? elem : &spacebound_Object_class);
    uint8_t *mem = alloc_checked((int64_t)(sizeof(array_header_t) + sizeof(void *) * (size_t)length), SB_GC_OBJECT, nullable);
    if (!mem) {
        return NULL; // OutOfMemoryError
    }
    ((array_header_t *)mem)->cls = cls;
    ((array_header_t *)mem)->length = length;
    sb_publish();
    return mem;
}

void *spacebound_new_objarray(spacebound_class_t *elem, int length) {
    return new_objarray(elem, length, 0);
}

// For anewarray in compiled code, like spacebound_newarray.
void *spacebound_anewarray(spacebound_class_t *elem, int length) {
    return new_objarray(elem, length, 1);
}

#include "sb_host_locale_adapter.h"

void *spacebound_main_args(int argc, char **argv) {
    int count = argc > 1 ? argc - 1 : 0;
    uint8_t *array = spacebound_new_objarray(&spacebound_String_class, count);
    void **elements = (void **)(array + sizeof(array_header_t));
    for (int i = 0; i < count; i++) {
        int len = (int)strlen(argv[i + 1]);
        elements[i] = sb_string_from_utf8(argv[i + 1], len);
    }
    sb_publish();
    return array;
}

static char *normalize_class_target_alloc(const char *target) {
    if (!target) {
        return name_copy("");
    }
    size_t len = strlen(target);
    if (len >= 3 && target[0] == 'L' && target[len - 1] == ';') {
        return name_copy_n(target + 1, len - 2);
    }
    return name_copy_n(target, len);
}

int spacebound_object_is_dynamic_proxy(void *obj) {
    if (!obj) {
        return 0;
    }
    return is_proxy_class(*(spacebound_class_t **)obj);
}

int spacebound_class_is_instance(void *class_token, void *obj) {
    if (!class_token) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    spacebound_class_t *cls = class_token;
    if (!cls || !cls->name) {
        return 0;
    }
    if (spacebound_pending) {
        return 0;
    }
    return spacebound_instanceof(obj, cls->name);
}

// Whether an array may stand where another kind of array is expected, by
// their names: "[I", "[[Ljava/lang/String;", ...
static int array_is_assignable(const char *from, const char *to) {
    while (*from == '[' && *to == '[') {
        from++;
        to++;
    }
    if (*to != 'L') {
        return strcmp(from, to) == 0;
    }
    // Strip trailing ';' for the subclass check.
    const char *wanted_start = to + 1;
    const char *wanted_end = strchr(wanted_start, ';');
    size_t wanted_len = wanted_end ? (size_t)(wanted_end - wanted_start) : strlen(wanted_start);
    char *wanted = name_copy_n(wanted_start, wanted_len);
    if (*from == '[') {
        // An array of arrays, where one of objects is expected.
        int result = spacebound_is_subclass(from, wanted);
        free(wanted);
        return result;
    }
    if (*from != 'L') {
        free(wanted);
        return 0;
    }
    const char *element_start = from + 1;
    const char *element_end = strchr(element_start, ';');
    size_t element_len = element_end ? (size_t)(element_end - element_start) : strlen(element_start);
    char *element = name_copy_n(element_start, element_len);
    int result = spacebound_is_subclass(element, wanted);
    free(element);
    free(wanted);
    return result;
}

// `spacebound_instanceof` for a `target` that may not outlive this call.
static int instance_of_name(void *obj, const char *target) {
    if (!obj) {
        return 0;
    }
    char *normalized = normalize_class_target_alloc(target);
    target = normalized;
    int result = 0;
    // Array targets ("[I", "[[Ljava/lang/String;", ...).
    if (target[0] == '[') {
        spacebound_class_t *meta = *(spacebound_class_t **)obj;
        if (meta && meta->name && meta->name[0] == '[') {
            result = array_is_assignable(meta->name, target);
        }
    } else {
        spacebound_class_t *meta = *(spacebound_class_t **)obj;
        if (meta && meta->name) {
            result = spacebound_is_subclass(meta->name, target);
        }
    }
    free(normalized);
    return result;
}

int spacebound_instanceof(void *obj, const char *target) {
    if (!obj) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    if (!meta) {
        return 0;
    }
    int known;
    type_check_t *check = type_check(meta, target, &known);
    if (!known) {
        check->result = instance_of_name(obj, target);
    }
    return check->result;
}

// The two checks that compiled code makes itself for the class that passed
// last, which `seen` has. `obj` is not null.
//
// Each thread notes a class once, when the class at this place is new to its own
// table of checks. So a place that sees many classes doesn't write all the time
// to memory that all threads read, and goes by the table.
static int is_a(void *obj, const char *target, spacebound_class_t **seen) {
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    int known;
    type_check_t *check = type_check(meta, seen, &known);
    if (!known) {
        check->result = instance_of_name(obj, target);
        if (check->result) {
            __atomic_store_n(seen, meta, __ATOMIC_RELAXED);
        }
    }
    return check->result;
}

int spacebound_is_a(void *obj, const char *target, spacebound_class_t **seen) {
    return is_a(obj, target, seen);
}

void spacebound_cast_to(void *obj, const char *target, spacebound_class_t **seen) {
    if (!is_a(obj, target, seen)) {
        spacebound_check_cast(obj, target);
    }
}

static void dotted_binary(const char *binary, char *out, size_t outsz) {
    size_t i = 0;
    if (!binary || outsz == 0) {
        return;
    }
    for (; binary[i] && i + 1 < outsz; i++) {
        out[i] = name_char(binary + i);
    }
    out[i] = '\0';
}

static const char *cast_source_binary(void *obj) {
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    if (meta && meta->name) {
        return meta->name;
    }
    return "java/lang/Object";
}

static void describe_origin(char *out, size_t outsz, const char *dotted, class_origin_t origin) {
    if (origin.module) {
        snprintf(out, outsz, "%s is in module %s of loader '%s'", dotted, origin.module,
                 origin_loader_name(origin.loader));
    } else {
        snprintf(out, outsz, "%s is in unnamed module of loader '%s'", dotted,
                 origin_loader_name(origin.loader));
    }
}

void spacebound_check_cast(void *obj, const char *target) {
    if (!obj) {
        return;
    }
    if (!spacebound_instanceof(obj, target)) {
        char *normalized = normalize_class_target_alloc(target);
        const char *target_binary = normalized[0] ? normalized : (target ? target : "java/lang/Object");
        const char *source = cast_source_binary(obj);
        char *source_dot = dotted_name_copy(source);
        char *target_dot = dotted_name_copy(target_binary);
        class_origin_t source_origin = origin_of_binary(source);
        class_origin_t target_origin = origin_of_binary(target_binary);
        int same_module = source_origin.loader == target_origin.loader
            && ((source_origin.module == NULL && target_origin.module == NULL)
                || (source_origin.module && target_origin.module
                    && strcmp(source_origin.module, target_origin.module) == 0));
        const char *loader_name = origin_loader_name(source_origin.loader);
        size_t cap = strlen(source_dot) + strlen(target_dot) + strlen(loader_name) + 160;
        if (source_origin.module) cap += strlen(source_origin.module) + 8;
        if (target_origin.module) cap += strlen(target_origin.module) + 8;
        if (!same_module) cap *= 2;
        char *message = malloc(cap);
        if (!message) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        if (same_module) {
            if (source_origin.module) {
                snprintf(message, cap, "class %s cannot be cast to class %s (%s and %s are in module %s of loader '%s')",
                         source_dot, target_dot, source_dot, target_dot, source_origin.module, loader_name);
            } else {
                snprintf(message, cap, "class %s cannot be cast to class %s (%s and %s are in unnamed module of loader '%s')",
                         source_dot, target_dot, source_dot, target_dot, loader_name);
            }
        } else {
            const char *source_module = source_origin.module ? source_origin.module : NULL;
            const char *target_module = target_origin.module ? target_origin.module : NULL;
            size_t used = (size_t)snprintf(message, cap, "class %s cannot be cast to class %s (%s is in ",
                                           source_dot, target_dot, source_dot);
            used += (size_t)snprintf(message + used, cap - used, "%s%s of loader '%s'; %s is in ",
                                     source_module ? "module " : "unnamed module", source_module ? source_module : "",
                                     origin_loader_name(source_origin.loader), target_dot);
            snprintf(message + used, cap - used, "%s%s of loader '%s')",
                     target_module ? "module " : "unnamed module", target_module ? target_module : "",
                     origin_loader_name(target_origin.loader));
        }
        spacebound_throw_builtin("java/lang/ClassCastException", message);
        free(message);
        free(source_dot);
        free(target_dot);
        free(normalized);
    }
}

// Whether a non-null `value` may be stored into reference array `array`.
static int array_store_ok(void *array, void *value) {
    spacebound_class_t *meta = *(spacebound_class_t **)array;
    int known;
    type_check_t *check = type_check(*(spacebound_class_t **)value, meta, &known);
    if (known) {
        return check->result;
    }
    // Element descriptor sits after the leading '[' (single dimension here;
    // Nested refs use multianewarray or anewarray of an array type).
    const char *elem = (meta && meta->name && meta->name[0] == '[') ? meta->name + 1 : NULL;
    int ok = 0;
    if (elem && elem[0] == 'L') {
        const char *start = elem + 1;
        const char *semi = strchr(start, ';');
        size_t n = semi ? (size_t)(semi - start) : strlen(start);
        char *en = name_copy_n(start, n);
        spacebound_class_t *vmeta = *(spacebound_class_t **)value;
        ok = spacebound_is_subclass((vmeta && vmeta->name) ? vmeta->name : "", en);
        free(en);
    } else if (elem && elem[0] == '[') {
        // Array of arrays: the value must be an array of the component type
        // (`anewarray` of `[C` stores a `char[]` into a `char[][]`).
        ok = spacebound_instanceof(value, elem);
    } else {
        // Primitive array holding a reference: impossible via checkcast
        // rules, but stay strict.
        ok = 0;
    }
    check->result = ok;
    return ok;
}

void spacebound_check_astore(void *array, void *value) {
    if (!value) {
        return;
    }
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    // Most arrays hold any object, or objects of exactly their class.
    spacebound_class_t *meta = *(spacebound_class_t **)array;
    if (meta->name[1] == 'L') {
        const spacebound_class_t *element =
            atomic_load_explicit(&((arrayclass_t *)meta)->element, memory_order_relaxed);
        if (element && (element == &spacebound_Object_class || element == *(spacebound_class_t **)value)) {
            return;
        }
    }
    if (!array_store_ok(array, value)) {
        // The JVM names the stored value's class: "java.lang.Integer", "[I".
        spacebound_class_t *vmeta = *(spacebound_class_t **)value;
        char *dotted = dotted_name_copy(vmeta && vmeta->name ? vmeta->name : "java/lang/Object");
        spacebound_throw_builtin("java/lang/ArrayStoreException", dotted);
        free(dotted);
    }
}

void *spacebound_object_getclass(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return *(spacebound_class_t **)obj;
}

spacebound_class_t *spacebound_array_class(const char *desc) {
    if (!desc || desc[0] != '[') {
        return NULL;
    }
    int dims = 0;
    const char *p = desc;
    while (*p == '[') {
        dims++;
        p++;
        if (dims > 255) {
            return NULL;
        }
    }
    if (*p == '\0') {
        return NULL;
    }
    if (*p == 'L') {
        const char *start = p + 1;
        const char *semi = strchr(start, ';');
        if (!semi || semi == start) {
            return NULL;
        }
        size_t n = (size_t)(semi - start);
        char *buf = malloc(n + 1);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        memcpy(buf, start, n);
        buf[n] = '\0';
        spacebound_class_t *made = array_class_for(buf, 1, dims);
        free(buf);
        return made;
    }
    char prim[2] = {p[0], '\0'};
    return array_class_for(prim, 0, dims);
}

// JVM Class.getSimpleName. Names here are binary (`java/lang/String`,
// `Outer$Inner`, `[I`, `[[Ljava/util/Map$Entry;`). A nested simple name is
// the last `$` segment with a leading run of ASCII digits removed, so
// `Outer$1` is empty and `Outer$1Local` is `Local`. Arrays append `[]`
// once per dimension. This does not reflect members or load classes.
static const char *primitive_simple_name(char code) {
    switch (code) {
    case 'Z': return "boolean";
    case 'B': return "byte";
    case 'C': return "char";
    case 'S': return "short";
    case 'I': return "int";
    case 'J': return "long";
    case 'F': return "float";
    case 'D': return "double";
    default: return NULL;
    }
}

static int write_simple_name(const char *name, char *buf, size_t cap) {
    if (!name || cap == 0) {
        return -1;
    }
    if (name[0] == '[') {
        int dims = 0;
        const char *p = name;
        while (*p == '[') {
            dims++;
            p++;
            if (dims > 255) {
                return -1;
            }
        }
        if (*p == 'L') {
            const char *start = p + 1;
            const char *semi = strchr(start, ';');
            if (!semi || semi == start) {
                return -1;
            }
            char *elem = name_copy_n(start, (size_t)(semi - start));
            int rc = write_simple_name(elem, buf, cap);
            free(elem);
            if (rc < 0) {
                return -1;
            }
        } else {
            const char *prim = primitive_simple_name(*p);
            if (!prim || p[1] != '\0') {
                return -1;
            }
            if (strlen(prim) >= cap) {
                return -1;
            }
            memcpy(buf, prim, strlen(prim) + 1);
        }
        size_t len = strlen(buf);
        for (int i = 0; i < dims; i++) {
            if (len + 2 >= cap) {
                return -1;
            }
            buf[len++] = '[';
            buf[len++] = ']';
            buf[len] = '\0';
        }
        return (int)len;
    }
    const char *slash = strrchr(name, '/');
    const char *base = slash ? slash + 1 : name;
    const char *dollar = strrchr(base, '$');
    const char *simple = base;
    const char *hidden = hidden_part(base);
    if (hidden) {
        return snprintf(buf, cap, "%.*s/%s", (int)(strchr(hidden, '+') - base), base, strchr(hidden, '+') + 1);
    }
    if (dollar) {
        simple = dollar + 1;
        while (*simple >= '0' && *simple <= '9') {
            simple++;
        }
    }
    size_t n = strlen(simple);
    if (n >= cap) {
        return -1;
    }
    memcpy(buf, simple, n + 1);
    return (int)n;
}

void *spacebound_class_for_name(void *nameStr) {
    if (!nameStr) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = nameStr;
    char *buf = malloc((size_t)sb_string_utf8_length(s) + 1);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    // A binary name has dots. The JVM finds no class by a name with a slash,
    // and none by the name of a primitive type.
    static const char *const primitives[] = {
        "boolean", "byte", "char", "short", "int", "long", "float", "double", "void"};
    int slashed = 0;
    for (int i = 0; i < sb_string_utf8_length(s); i++) {
        slashed |= sb_string_utf8(s)[i] == '/';
        buf[i] = sb_string_utf8(s)[i] == '.' ? '/' : sb_string_utf8(s)[i];
    }
    buf[sb_string_utf8_length(s)] = '\0';
    for (int i = 0; i < (int)(sizeof(primitives) / sizeof(primitives[0])); i++) {
        slashed |= strcmp(buf, primitives[i]) == 0;
    }
    spacebound_class_t *found = slashed ? NULL : sb_lookup_class(buf);
    if (!found && buf[0] == '[') {
        found = spacebound_array_class(buf);
    }
    free(buf);
    if (!found) {
        throw_builtin_message("java/lang/ClassNotFoundException", nameStr);
        return NULL;
    }
    return found;
}

static void initialize_class(spacebound_class_t *cls);

void *spacebound_class_for_name_initialized(void *name) {
    void *found = spacebound_class_for_name(name);
    if (found) {
        initialize_class(found);
    }
    return spacebound_pending ? NULL : found;
}

void *spacebound_loader_app(void) {
    return &spacebound_app_class_loader;
}

void *spacebound_loader_platform(void) {
    return &spacebound_platform_class_loader;
}

void *spacebound_classloader_load_library(void *type, void *argument) {
    (void)type;
    (void)argument;
    spacebound_throw_builtin("java/lang/UnsatisfiedLinkError",
        "a native image loads no libraries");
    return NULL;
}

long long spacebound_classloader_find_native(void *loader, void *name) {
    (void)loader;
    (void)name;
    return 0;
}

void spacebound_process_init(void) {
}

void spacebound_shutdown_before_halt(void) {
}

void spacebound_shutdown_halt(int status) {
    fflush(NULL);
    _exit(status);
}

void *spacebound_throwable_fill_depth(void *exc, int depth) {
    (void)depth;
    return spacebound_throwable_fill(exc);
}

void spacebound_finalizer_report_complete(void *object) {
    (void)object;
}

void *spacebound_reference_get_and_clear(void) {
    return NULL;
}

int spacebound_reference_has_pending(void) {
    return 0;
}

void spacebound_reference_wait_pending(void) {
}

void spacebound_stack_trace_init_elements(void *elements, void *trace, int length) {
    (void)elements;
    (void)trace;
    (void)length;
    spacebound_throw_builtin("java/lang/UnsupportedOperationException",
        "Spacebound creates stack trace elements without JVM backtraces");
}

void spacebound_stack_trace_init_element(void *element, void *frame) {
    (void)element;
    (void)frame;
    spacebound_throw_builtin("java/lang/UnsupportedOperationException",
        "Spacebound creates stack trace elements without JVM frames");
}

int spacebound_stack_check_modes(void) {
    return 1;
}

void *spacebound_stack_call_walk(
    void *walker, long long mode, int max_depth, void *scope, void *continuation,
    int frame_buffer_size, int start_index, void *frames) {
    (void)walker;
    (void)mode;
    (void)max_depth;
    (void)scope;
    (void)continuation;
    (void)frame_buffer_size;
    (void)start_index;
    (void)frames;
    spacebound_throw_builtin("java/lang/UnsupportedOperationException",
        "Spacebound uses its own stack walker and cannot walk JVM frames");
    return NULL;
}

int spacebound_stack_fetch_frames(
    void *walker, long long anchor, long long mode, int frame_buffer_size, int start_index, void *frames) {
    (void)walker;
    (void)anchor;
    (void)mode;
    (void)frame_buffer_size;
    (void)start_index;
    (void)frames;
    return 0;
}

void spacebound_stack_set_continuation(
    void *walker, long long anchor, void *frames, void *continuation) {
    (void)walker;
    (void)anchor;
    (void)frames;
    (void)continuation;
}

void spacebound_layer_iterator_init(void *self, void *loader) {
    (void)self;
    (void)loader;
}

int spacebound_layer_iterator_has_next(void *self) {
    (void)self;
    return 0;
}

void *spacebound_layer_iterator_next(void *self) {
    (void)self;
    spacebound_throw_builtin("java/util/NoSuchElementException", NULL);
    return NULL;
}

void *spacebound_layer_iterator_providers(void *self, void *argument) {
    (void)self;
    (void)argument;
    spacebound_throw_builtin("java/lang/UnsupportedOperationException",
        "Spacebound has no module service providers");
    return NULL;
}

void *spacebound_proxy_system(void *selector, void *protocol, void *host) {
    (void)selector;
    (void)protocol;
    (void)host;
    spacebound_class_t *proxy = spacebound_array_class("Ljava/net/Proxy;");
    return proxy ? spacebound_new_objarray(proxy, 0) : NULL;
}

int spacebound_channel_random_bytes(void *bytes) {
    if (!bytes) {
        return 0;
    }
    int length = ((array_header_t *)bytes)->length;
    char *data = ARRAY_DATA(bytes);
    while (length > 0) {
        int part = length < 256 ? length : 256;
        if (spacebound_random_fill(data, (size_t)part) != 0) {
            return 0;
        }
        data += part;
        length -= part;
    }
    return 1;
}

int spacebound_net_discard_oob(void *fd_address) {
    (void)fd_address;
    return 0;
}

void *spacebound_net_fallback_domain(void) {
    return NULL;
}

int spacebound_sdp_create(void) {
    spacebound_throw_builtin("java/lang/UnsupportedOperationException",
        "Sockets Direct Protocol is not supported in a native image");
    return -1;
}

void spacebound_sdp_convert(int fd) {
    (void)fd;
    spacebound_throw_builtin("java/lang/UnsupportedOperationException",
        "Sockets Direct Protocol is not supported in a native image");
}

void *spacebound_nio_normalize_path(void *chars, int form) {
    (void)form;
    return chars;
}

// The type that macOS knows for the extension of a file, as the JDK's
// UTIFileTypeDetector asks for it. CoreServices is opened at the first call,
// so that no other program loads it.
void *spacebound_nio_probe_type(void *detector, void *extension) {
    (void)detector;
#ifdef __APPLE__
    typedef const void *(*create_t)(const void *, const char *, uint32_t);
    typedef unsigned char (*text_t)(const void *, char *, long, uint32_t);
    typedef const void *(*identifier_t)(const void *, const void *, const void *);
    typedef const void *(*tag_t)(const void *, const void *);
    typedef void (*release_t)(const void *);
    static const uint32_t utf8 = 0x08000100;
    void *services = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY);
    if (!services) {
        return NULL;
    }
    create_t create = (create_t)dlsym(services, "CFStringCreateWithCString");
    text_t text = (text_t)dlsym(services, "CFStringGetCString");
    release_t release = (release_t)dlsym(services, "CFRelease");
    identifier_t identifier = (identifier_t)dlsym(services, "UTTypeCreatePreferredIdentifierForTag");
    tag_t tag = (tag_t)dlsym(services, "UTTypeCopyPreferredTagWithClass");
    const void **of_extension = (const void **)dlsym(services, "kUTTagClassFilenameExtension");
    const void **of_type = (const void **)dlsym(services, "kUTTagClassMIMEType");
    if (!create || !text || !release || !identifier || !tag || !of_extension || !of_type) {
        return NULL;
    }
    string_t *name = extension;
    const void *ending = create(NULL, sb_string_utf8(name), utf8);
    if (!ending) {
        return NULL;
    }
    void *found = NULL;
    const void *type = identifier(*of_extension, ending, NULL);
    const void *mime = type ? tag(type, *of_type) : NULL;
    char buffer[256];
    if (mime && text(mime, buffer, sizeof(buffer), utf8)) {
        found = spacebound_new_string(buffer, (int)strlen(buffer));
    }
    if (mime) {
        release(mime);
    }
    if (type) {
        release(type);
    }
    release(ending);
    return found;
#else
    (void)extension;
    return NULL;
#endif
}

// Modules of the JDK and the unnamed module of the application. Every class
// finds its module here, so the same module is always the same object.
typedef struct module_edge {
    void *target; // NULL means every unnamed module
    struct module_edge *next;
} module_edge_t;

typedef struct module_grant {
    char *pkg; // binary package name with '/'
    void *target; // NULL for an all-unnamed grant
    int kind; // 0 export, 1 open
    int all_named;
    int all_unnamed;
    struct module_grant *next;
} module_grant_t;

typedef struct module_state {
    module_edge_t *reads;
    module_grant_t *grants;
} module_state_t;

typedef struct {
    spacebound_class_t *cls;
    const char *name; // NULL for an unnamed module
    void *loader;
    module_state_t *state;
} module_t;

spacebound_class_t spacebound_Module_class = {CLASS_HEADER, "java/lang/Module", &spacebound_Object_class, NULL, 0};

static module_t app_module = {&spacebound_Module_class, NULL, &spacebound_app_class_loader, NULL};
static pthread_mutex_t module_state_mu = PTHREAD_MUTEX_INITIALIZER;

static module_state_t *module_mutable_state(module_t *module) {
    if (!module->state) {
        module->state = calloc(1, sizeof(module_state_t));
        if (!module->state) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
    }
    return module->state;
}

static int module_has_read_grant(module_t *module, module_t *other) {
    if (!module || !module->state) {
        return 0;
    }
    pthread_mutex_lock(&module_state_mu);
    int found = 0;
    for (module_edge_t *e = module->state->reads; e; e = e->next) {
        if (e->target == other || (e->target == NULL && other && !other->name)) {
            found = 1;
            break;
        }
    }
    pthread_mutex_unlock(&module_state_mu);
    return found;
}

static void module_add_read(void *moduleObj, void *other) {
    if (!moduleObj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    module_t *module = moduleObj;
    module_t *target = other;
    pthread_mutex_lock(&module_state_mu);
    module_state_t *st = module_mutable_state(module);
    for (module_edge_t *e = st->reads; e; e = e->next) {
        if (e->target == target) {
            pthread_mutex_unlock(&module_state_mu);
            return;
        }
    }
    module_edge_t *edge = calloc(1, sizeof(module_edge_t));
    if (!edge) {
        pthread_mutex_unlock(&module_state_mu);
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    edge->target = target;
    edge->next = st->reads;
    st->reads = edge;
    pthread_mutex_unlock(&module_state_mu);
}

static char *module_package_name(void *package) {
    string_t *text = package;
    if (!text) {
        return NULL;
    }
    char *name = malloc((size_t)sb_string_utf8_length(text) + 1);
    if (!name) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < sb_string_utf8_length(text); i++) {
        name[i] = sb_string_utf8(text)[i] == '.' ? '/' : (char)sb_string_utf8(text)[i];
    }
    name[sb_string_utf8_length(text)] = '\0';
    return name;
}

static int module_has_grant(module_t *module, const char *pkg, module_t *other, int kind) {
    if (!module || !module->state) {
        return 0;
    }
    pthread_mutex_lock(&module_state_mu);
    int found = 0;
    for (module_grant_t *g = module->state->grants; g; g = g->next) {
        if (g->kind != kind || strcmp(g->pkg, pkg) != 0) {
            continue;
        }
        if (g->all_named) {
            found = 1;
            break;
        }
        if (other == NULL) {
            continue;
        }
        if (!other->name) {
            if (g->all_unnamed || g->target == other) {
                found = 1;
                break;
            }
        } else if (g->target == other) {
            found = 1;
            break;
        }
    }
    pthread_mutex_unlock(&module_state_mu);
    return found;
}

static void module_add_grant(void *moduleObj, void *package, void *target, int kind, int all_named, int all_unnamed) {
    if (!moduleObj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (!package) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    module_t *module = moduleObj;
    char *pkg = module_package_name(package);
    pthread_mutex_lock(&module_state_mu);
    module_state_t *st = module_mutable_state(module);
    for (module_grant_t *g = st->grants; g; g = g->next) {
        if (g->kind == kind && g->target == target && g->all_named == all_named
            && g->all_unnamed == all_unnamed && strcmp(g->pkg, pkg) == 0)
        {
            pthread_mutex_unlock(&module_state_mu);
            free(pkg);
            return;
        }
    }
    module_grant_t *grant = calloc(1, sizeof(module_grant_t));
    if (!grant) {
        pthread_mutex_unlock(&module_state_mu);
        free(pkg);
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    grant->pkg = pkg;
    grant->target = target;
    grant->kind = kind;
    grant->all_named = all_named;
    grant->all_unnamed = all_unnamed;
    grant->next = st->grants;
    st->grants = grant;
    pthread_mutex_unlock(&module_state_mu);
}

static module_t *named_module(const char *name, unsigned char loader) {
    static module_t modules[128];
    static atomic_int count;
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    module_t *found = NULL;
    pthread_mutex_lock(&lock);
    int n = atomic_load(&count);
    for (int i = 0; i < n && !found; i++) {
        if (strcmp(modules[i].name, name) == 0) {
            found = &modules[i];
        }
    }
    if (!found) {
        found = &modules[n];
        *found = (module_t){
            &spacebound_Module_class, name,
            loader == 0 ? NULL : loader == 1 ? &spacebound_platform_class_loader : &spacebound_app_class_loader};
        atomic_store(&count, n + 1);
    }
    pthread_mutex_unlock(&lock);
    return found;
}

void *spacebound_class_get_module(void *cls) {
    class_origin_t origin = origin_of_binary(((spacebound_class_t *)cls)->name);
    return origin.module ? named_module(origin.module, origin.loader) : &app_module;
}

void *spacebound_module_new(void) {
    module_t *module = alloc_struct(sizeof(module_t));
    module->cls = &spacebound_Module_class;
    return module;
}

void spacebound_module_init(void *module, void *loader) {
    ((module_t *)module)->loader = loader;
}

int spacebound_module_is_named(void *module) {
    return ((module_t *)module)->name != NULL;
}

void *spacebound_module_get_name(void *module) {
    const char *name = ((module_t *)module)->name;
    return name ? spacebound_new_string(name, (int)strlen(name)) : NULL;
}

void *spacebound_module_get_loader(void *module) {
    return ((module_t *)module)->loader;
}

void *spacebound_module_to_string(void *module) {
    const char *name = ((module_t *)module)->name;
    char text[128];
    int n = name ? snprintf(text, sizeof(text), "module %s", name)
                 : snprintf(text, sizeof(text), "unnamed module @%x", (unsigned)spacebound_identity_hash_code(module));
    return sb_new_text(text, n);
}

// The modules of JDK 21, and whether the JVM puts them in the boot layer of a
// program on the class path. The image has classes of a few of them only, but
// a program that asks wants to tell its own modules from these.
static const struct {
    const char *name;
    int in_boot_layer;
} jdk_modules[] = {
    {"java.base", 1}, {"java.compiler", 1}, {"java.datatransfer", 1}, {"java.desktop", 1},
    {"java.instrument", 1}, {"java.logging", 1}, {"java.management", 1}, {"java.management.rmi", 1},
    {"java.naming", 1}, {"java.net.http", 1}, {"java.prefs", 1}, {"java.rmi", 1}, {"java.scripting", 1},
    {"java.se", 0}, {"java.security.jgss", 1}, {"java.security.sasl", 1}, {"java.smartcardio", 1},
    {"java.sql", 1}, {"java.sql.rowset", 1}, {"java.transaction.xa", 1}, {"java.xml", 1},
    {"java.xml.crypto", 1}, {"jdk.accessibility", 1}, {"jdk.attach", 1}, {"jdk.charsets", 1},
    {"jdk.compiler", 1}, {"jdk.crypto.cryptoki", 1}, {"jdk.crypto.ec", 1}, {"jdk.dynalink", 1},
    {"jdk.editpad", 1}, {"jdk.hotspot.agent", 0}, {"jdk.httpserver", 1}, {"jdk.incubator.vector", 0},
    {"jdk.internal.ed", 1}, {"jdk.internal.jvmstat", 1}, {"jdk.internal.le", 1}, {"jdk.internal.opt", 1},
    {"jdk.internal.vm.ci", 0}, {"jdk.internal.vm.compiler", 0}, {"jdk.internal.vm.compiler.management", 0},
    {"jdk.jartool", 1}, {"jdk.javadoc", 1}, {"jdk.jcmd", 0}, {"jdk.jconsole", 1}, {"jdk.jdeps", 1},
    {"jdk.jdi", 1}, {"jdk.jdwp.agent", 1}, {"jdk.jfr", 1}, {"jdk.jlink", 1}, {"jdk.jpackage", 1},
    {"jdk.jshell", 1}, {"jdk.jsobject", 1}, {"jdk.jstatd", 1}, {"jdk.localedata", 1}, {"jdk.management", 1},
    {"jdk.management.agent", 1}, {"jdk.management.jfr", 1}, {"jdk.naming.dns", 1}, {"jdk.naming.rmi", 1},
    {"jdk.net", 1}, {"jdk.nio.mapmode", 1}, {"jdk.random", 1}, {"jdk.sctp", 1}, {"jdk.security.auth", 1},
    {"jdk.security.jgss", 1}, {"jdk.unsupported", 1}, {"jdk.unsupported.desktop", 1}, {"jdk.xml.dom", 1},
    {"jdk.zipfs", 1},
};

// The requires graph of JDK 21's modules, from `java --describe-module`.
// Enough for Module.canRead on the JDK modules a program can name.
static const struct {
    const char *name;
    const char *requires;
} jdk_module_requires[] = {
    {"java.base", ""},
    {"java.compiler", "java.base"},
    {"java.datatransfer", "java.base"},
    {"java.desktop", "java.base,java.prefs,java.xml,java.datatransfer"},
    {"java.instrument", "java.base"},
    {"java.logging", "java.base"},
    {"java.management", "java.base"},
    {"java.management.rmi", "java.rmi,java.management,java.base,java.naming"},
    {"java.naming", "java.base,java.security.sasl"},
    {"java.net.http", "java.base"},
    {"java.prefs", "java.base,java.xml"},
    {"java.rmi", "java.logging,java.base"},
    {"java.scripting", "java.base"},
    {"java.se", "java.sql.rowset,java.management.rmi,java.sql,java.compiler,java.scripting,java.security.sasl,java.prefs,java.security.jgss,java.xml,java.desktop,java.rmi,java.net.http,java.logging,java.xml.crypto,java.datatransfer,java.naming,java.management,java.base,java.transaction.xa,java.instrument"},
    {"java.security.jgss", "java.base,java.naming"},
    {"java.security.sasl", "java.base,java.logging"},
    {"java.smartcardio", "java.base"},
    {"java.sql", "java.base,java.transaction.xa,java.logging,java.xml"},
    {"java.sql.rowset", "java.naming,java.base,java.sql,java.logging"},
    {"java.transaction.xa", "java.base"},
    {"java.xml", "java.base"},
    {"java.xml.crypto", "java.logging,java.base,java.xml"},
    {"jdk.accessibility", "java.desktop,java.base"},
    {"jdk.attach", "jdk.internal.jvmstat,java.base"},
    {"jdk.charsets", "java.base"},
    {"jdk.compiler", "java.base,jdk.zipfs,jdk.internal.opt,java.compiler"},
    {"jdk.crypto.cryptoki", "jdk.crypto.ec,java.base"},
    {"jdk.crypto.ec", "java.base"},
    {"jdk.dynalink", "java.logging,java.base"},
    {"jdk.editpad", "java.desktop,java.base,jdk.internal.ed"},
    {"jdk.hotspot.agent", "java.rmi,java.scripting,java.desktop,java.datatransfer,java.base"},
    {"jdk.httpserver", "java.base"},
    {"jdk.incubator.vector", "java.base"},
    {"jdk.internal.ed", "java.base"},
    {"jdk.internal.jvmstat", "java.base"},
    {"jdk.internal.le", "java.base"},
    {"jdk.internal.opt", "java.base"},
    {"jdk.internal.vm.ci", "java.base"},
    {"jdk.internal.vm.compiler", "jdk.internal.vm.ci,java.base"},
    {"jdk.internal.vm.compiler.management", "jdk.internal.vm.ci,java.base"},
    {"jdk.jartool", "jdk.internal.opt,java.base"},
    {"jdk.javadoc", "java.compiler,java.base,java.xml,jdk.internal.opt,jdk.compiler"},
    {"jdk.jcmd", "java.base,jdk.attach,jdk.internal.jvmstat"},
    {"jdk.jconsole", "java.rmi,java.base,jdk.attach,java.management.rmi,jdk.internal.jvmstat,java.desktop,jdk.management,jdk.management.agent,java.management"},
    {"jdk.jdeps", "java.base,java.compiler,jdk.compiler"},
    {"jdk.jdi", "jdk.jdwp.agent,jdk.attach,java.base"},
    {"jdk.jdwp.agent", "java.base"},
    {"jdk.jfr", "java.base"},
    {"jdk.jlink", "jdk.jdeps,jdk.internal.opt,java.base"},
    {"jdk.jpackage", "jdk.jlink,java.desktop,java.base,jdk.internal.opt"},
    {"jdk.jshell", "jdk.internal.opt,jdk.internal.le,java.prefs,jdk.compiler,jdk.jdi,java.logging,jdk.internal.ed,java.compiler,java.base"},
    {"jdk.jsobject", "java.base"},
    {"jdk.jstatd", "java.base,jdk.internal.jvmstat,java.rmi"},
    {"jdk.localedata", "java.base"},
    {"jdk.management", "java.base,java.management"},
    {"jdk.management.agent", "java.management,java.management.rmi,java.base"},
    {"jdk.management.jfr", "java.management,java.base,jdk.jfr,jdk.management"},
    {"jdk.naming.dns", "java.base,java.naming"},
    {"jdk.naming.rmi", "java.rmi,java.base,java.naming"},
    {"jdk.net", "java.base"},
    {"jdk.nio.mapmode", "java.base"},
    {"jdk.random", "java.base"},
    {"jdk.sctp", "java.base"},
    {"jdk.security.auth", "java.base,java.naming,java.security.jgss"},
    {"jdk.security.jgss", "java.logging,java.security.jgss,java.base,java.security.sasl"},
    {"jdk.unsupported", "java.base"},
    {"jdk.unsupported.desktop", "java.base,java.desktop"},
    {"jdk.xml.dom", "java.xml,java.base"},
    {"jdk.zipfs", "java.base"},
};

static int module_name_in_list(const char *list, const char *name) {
    size_t wanted = strlen(name);
    const char *at = list;
    while (*at) {
        const char *end = strchr(at, ',');
        size_t length = end ? (size_t)(end - at) : strlen(at);
        if (length == wanted && memcmp(at, name, wanted) == 0) {
            return 1;
        }
        if (!end) {
            break;
        }
        at = end + 1;
    }
    return 0;
}

static int module_requires(const char *from, const char *to) {
    for (size_t i = 0; i < sizeof(jdk_module_requires) / sizeof(jdk_module_requires[0]); i++) {
        if (strcmp(jdk_module_requires[i].name, from) == 0) {
            return module_name_in_list(jdk_module_requires[i].requires, to);
        }
    }
    return 0;
}

static spacebound_class_t module_finder_class = {
    CLASS_HEADER, "java/lang/module/SystemModuleFinders$SystemModuleFinder", &spacebound_Object_class, NULL, 0};
static spacebound_class_t module_layer_class = {
    CLASS_HEADER, "java/lang/ModuleLayer", &spacebound_Object_class, NULL, 0};
static spacebound_class_t module_configuration_class = {
    CLASS_HEADER, "java/lang/module/Configuration", &spacebound_Object_class, NULL, 0};
static spacebound_class_t module_reference_class = {
    CLASS_HEADER, "java/lang/module/ModuleReference", &spacebound_Object_class, NULL, 0};
static spacebound_class_t module_descriptor_class = {
    CLASS_HEADER, "java/lang/module/ModuleDescriptor", &spacebound_Object_class, NULL, 0};
static spacebound_class_t resolved_module_class = {
    CLASS_HEADER, "java/lang/module/ResolvedModule", &spacebound_Object_class, NULL, 0};

// A ModuleReference, ModuleDescriptor or ResolvedModule.
typedef struct {
    spacebound_class_t *cls;
    const char *name;
} module_part_t;

static void *module_part(spacebound_class_t *cls, const char *name) {
    module_part_t *part = alloc_struct(sizeof(module_part_t));
    part->cls = cls;
    part->name = name;
    return part;
}

void *spacebound_module_finder(void) {
    static void *finder[] = {&module_finder_class};
    return finder;
}

static void *module_layer_boot = NULL;
static void *module_layer_empty = NULL;
static void *module_configuration_boot = NULL;
static void *module_configuration_empty = NULL;

static void *module_layer_singleton(void **slot) {
    if (!*slot) {
        *slot = alloc_immortal(8);
        *(spacebound_class_t **)*slot = &module_layer_class;
    }
    return *slot;
}

static void *module_configuration_singleton(void **slot) {
    if (!*slot) {
        *slot = alloc_immortal(8);
        *(spacebound_class_t **)*slot = &module_configuration_class;
    }
    return *slot;
}

void *spacebound_module_layer(void) {
    return module_layer_singleton(&module_layer_boot);
}

void *spacebound_module_layer_empty(void) {
    return module_layer_singleton(&module_layer_empty);
}

int spacebound_module_layer_is_boot(void *layer) {
    return layer == spacebound_module_layer();
}

void *spacebound_module_configuration(void *layer) {
    return module_configuration_singleton(
        layer == spacebound_module_layer_empty() ? &module_configuration_empty : &module_configuration_boot);
}

// ModuleLayerMethods.module: a module of the JDK in the boot layer, or null.
void *spacebound_module_of_layer(void *name) {
    const string_t *wanted = name;
    for (size_t i = 0; i < sizeof(jdk_modules) / sizeof(jdk_modules[0]); i++) {
        const char *known = jdk_modules[i].name;
        if (!jdk_modules[i].in_boot_layer || sb_string_utf8_length(wanted) != (int)strlen(known)
            || memcmp(sb_string_utf8(wanted), known, strlen(known)) != 0)
        {
            continue;
        }
        // Its packages say which loader it has.
        for (int p = 0; p < sb_jdk_pkg_count; p++) {
            if (sb_jdk_pkgs[p].module && strcmp(sb_jdk_pkgs[p].module, known) == 0) {
                return named_module(sb_jdk_pkgs[p].module, sb_jdk_pkgs[p].loader);
            }
        }
        return named_module(known, 1);
    }
    return NULL;
}

// Object[] with a part for each module that the receiver knows.
void *spacebound_module_parts(void *receiver) {
    int is_finder = *(spacebound_class_t **)receiver == &module_finder_class;
    int is_empty_configuration = receiver == module_configuration_singleton(&module_configuration_empty);
    int all = (int)(sizeof(jdk_modules) / sizeof(jdk_modules[0]));
    int count = 0;
    for (int i = 0; i < all; i++) {
        count += is_finder || (!is_empty_configuration && jdk_modules[i].in_boot_layer);
    }
    void *array = spacebound_new_objarray(&spacebound_Object_class, count);
    void **parts = (void **)ARRAY_DATA(array);
    int next = 0;
    for (int i = 0; i < all; i++) {
        if (is_finder || (!is_empty_configuration && jdk_modules[i].in_boot_layer)) {
            parts[next++] =
                module_part(is_finder ? &module_reference_class : &resolved_module_class, jdk_modules[i].name);
        }
    }
    return array;
}

// ModuleLayer.toString and Configuration.toString: the names of the modules.
// Null for another object.
void *spacebound_module_layer_to_string(void *obj) {
    const spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (cls != &module_layer_class && cls != &module_configuration_class) {
        return NULL;
    }
    char text[4096];
    size_t length = 0;
    if (obj == module_layer_boot || obj == module_configuration_boot) {
        for (size_t i = 0; i < sizeof(jdk_modules) / sizeof(jdk_modules[0]); i++) {
            size_t name = strlen(jdk_modules[i].name);
            if (!jdk_modules[i].in_boot_layer || length + name + 2 > sizeof(text)) {
                continue;
            }
            if (length > 0) {
                memcpy(text + length, ", ", 2);
                length += 2;
            }
            memcpy(text + length, jdk_modules[i].name, name);
            length += name;
        }
    }
    return sb_new_text(text, (int)length);
}

void *spacebound_module_descriptor(void *reference) {
    return module_part(&module_descriptor_class, ((module_part_t *)reference)->name);
}

void *spacebound_module_part_name(void *part) {
    const char *name = ((module_part_t *)part)->name;
    return spacebound_new_string(name, (int)strlen(name));
}

// Module.getDescriptor: the descriptor that names the module. Only its name
// is needed by the runtime's own ModuleLayer and ServiceLoader readers.
void *spacebound_module_get_descriptor(void *moduleObj) {
    if (!moduleObj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    module_t *module = moduleObj;
    return module->name ? module_part(&module_descriptor_class, module->name) : NULL;
}

int spacebound_module_has_package(void *moduleObj, void *package) {
    if (!package) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!moduleObj) {
        return 0;
    }
    module_t *module = moduleObj;
    if (!module->name) {
        return 1;
    }
    char *name = module_package_name(package);
    const jdk_pkg_t *found = find_jdk_pkg(name);
    int has = found && strcmp(found->module, module->name) == 0;
    free(name);
    return has;
}

static long module_pkg_length(const spacebound_class_t *cls, int loader) {
    if (cls == &spacebound_Log_class) {
        return -1;
    }
    const char *name = cls->name;
    if (name[0] == '[' || primitive_class_name(name) || origin_of_binary(name).loader != loader) {
        return -1;
    }
    const char *last = strrchr(name, '/');
    return last ? last - name : 0;
}

// Module.getPackages: every package the module owns.
void *spacebound_module_packages(void *moduleObj) {
    if (!moduleObj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    module_t *module = moduleObj;
    char **names = NULL;
    int count = 0;
    int capacity = 0;
    if (module->name) {
        for (int i = 0; i < sb_jdk_pkg_count; i++) {
            if (strcmp(sb_jdk_pkgs[i].module, module->name) != 0) {
                continue;
            }
            if (count == capacity) {
                capacity = capacity ? capacity * 2 : 64;
                names = realloc(names, sizeof(char *) * (size_t)capacity);
            }
            const char *pkg = sb_jdk_pkgs[i].pkg;
            size_t length = strlen(pkg);
            char *dotted = malloc(length + 1);
            for (size_t j = 0; j < length; j++) {
                dotted[j] = pkg[j] == '/' ? '.' : pkg[j];
            }
            dotted[length] = '\0';
            names[count++] = dotted;
        }
    } else {
        for (int b = 0; b < CLASS_BUCKETS; b++) {
            for (reg_t *r = SB_LAZY_TABLE(registry, CLASS_BUCKETS)[b]; r; r = r->next) {
                long length = module_pkg_length(r->cls, 2);
                if (length < 0) {
                    continue;
                }
                char pkg[256];
                if (length >= (long)sizeof(pkg)) {
                    continue;
                }
                int duplicate = 0;
                for (int j = 0; j < length; j++) {
                    pkg[j] = r->cls->name[j] == '/' ? '.' : r->cls->name[j];
                }
                pkg[length] = '\0';
                for (int i = 0; i < count; i++) {
                    if (strcmp(names[i], pkg) == 0) {
                        duplicate = 1;
                        break;
                    }
                }
                if (duplicate) {
                    continue;
                }
                if (count == capacity) {
                    capacity = capacity ? capacity * 2 : 16;
                    names = realloc(names, sizeof(char *) * (size_t)capacity);
                }
                names[count++] = strdup(pkg);
            }
        }
    }
    void *array = spacebound_new_objarray(&spacebound_String_class, count);
    if (spacebound_pending) {
        for (int i = 0; i < count; i++) {
            free(names[i]);
        }
        free(names);
        return NULL;
    }
    void **slots = (void **)((uint8_t *)array + sizeof(array_header_t));
    for (int i = 0; i < count; i++) {
        slots[i] = spacebound_new_string(names[i], (int)strlen(names[i]));
        free(names[i]);
    }
    free(names);
    return array;
}

// The module of the class that called a Module method through ModuleMethods.
__attribute__((noinline)) void *spacebound_module_caller(void) {
    call_walk_t walk = WALK_FROM_HERE();
    trace_entry_t entry;
    call_place_t place;
    while (next_call(&walk, &entry, &place)) {
        const call_place_t *f = &place;
        if (is_reflection_get_caller(f)) {
            continue;
        }
        if (strcmp(f->cls, "java.lang.ModuleMethods") == 0 || strcmp(f->cls, "java.lang.Module") == 0) {
            continue;
        }
        char binary[512];
        dotted_to_binary(f->cls, binary, sizeof(binary));
        spacebound_class_t *meta = sb_lookup_class(binary);
        return meta ? spacebound_class_get_module(meta) : NULL;
    }
    return NULL;
}

void spacebound_module_add_reads0(void *moduleObj, void *other) {
    module_add_read(moduleObj, other);
}

void spacebound_module_add_exports0(void *moduleObj, void *package, void *target) {
    module_add_grant(moduleObj, package, target, 0, 0, 0);
}

void spacebound_module_add_opens0(void *moduleObj, void *package, void *target) {
    module_add_grant(moduleObj, package, target, 1, 0, 0);
}

void spacebound_module_add_exports_to_all0(void *moduleObj, void *package) {
    module_add_grant(moduleObj, package, NULL, 0, 1, 1);
}

void spacebound_module_add_exports_to_all_unnamed0(void *moduleObj, void *package) {
    module_add_grant(moduleObj, package, NULL, 0, 0, 1);
}

void spacebound_module_define_module0(
    void *moduleObj, int is_open, void *version, void *location, void *packages) {
    (void)version;
    (void)location;
    (void)packages;
    if (!moduleObj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    (void)is_open;
}

// Packages outside `java` and `javax` that a module of the JDK exports to
// everyone.
static const char *const exported_packages[] = {
    "com/sun/java/accessibility/util", "com/sun/jdi", "com/sun/jdi/connect", "com/sun/jdi/connect/spi",
    "com/sun/jdi/event", "com/sun/jdi/request", "com/sun/management", "com/sun/net/httpserver",
    "com/sun/net/httpserver/spi", "com/sun/nio/file", "com/sun/nio/sctp", "com/sun/security/auth",
    "com/sun/security/auth/callback", "com/sun/security/auth/login", "com/sun/security/auth/module",
    "com/sun/security/jgss", "com/sun/source/doctree", "com/sun/source/tree", "com/sun/source/util",
    "com/sun/tools/attach", "com/sun/tools/attach/spi", "com/sun/tools/javac", "com/sun/tools/jconsole",
    "jdk/dynalink", "jdk/dynalink/beans", "jdk/dynalink/linker", "jdk/dynalink/linker/support",
    "jdk/dynalink/support", "jdk/incubator/vector", "jdk/javadoc/doclet", "jdk/jfr", "jdk/jfr/consumer",
    "jdk/jshell", "jdk/jshell/execution", "jdk/jshell/spi", "jdk/jshell/tool", "jdk/management",
    "jdk/management/jfr", "jdk/net", "jdk/nio", "jdk/nio/mapmode", "jdk/security/jarsigner",
    "jdk/swing/interop", "netscape/javascript", "org/ietf/jgss", "org/w3c/dom", "org/w3c/dom/bootstrap",
    "org/w3c/dom/css", "org/w3c/dom/events", "org/w3c/dom/html", "org/w3c/dom/ls", "org/w3c/dom/ranges",
    "org/w3c/dom/stylesheets", "org/w3c/dom/traversal", "org/w3c/dom/views", "org/w3c/dom/xpath",
    "org/xml/sax", "org/xml/sax/ext", "org/xml/sax/helpers", "sun/misc", "sun/reflect",
};

static int compare_package(const void *a, const void *b) {
    return strcmp(a, *(const char *const *)b);
}

void spacebound_share_package(const char *module, const char *package, int opens) {
    const jdk_pkg_t *found = find_jdk_pkg(package);
    if (found && strcmp(found->module, module) == 0) {
        void *name = spacebound_new_string(package, (int)strlen(package));
        module_add_grant(named_module(found->module, found->loader), name, NULL, opens, 0, 1);
    }
}

// Whether a module exports or opens a package to `other`, or to everyone
// when that is NULL.
static int module_shares(module_t *module, void *package, module_t *other, int opens) {
    if (!package) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!module->name) {
        return 1;
    }
    char name[256];
    string_t *text = package;
    int n = 0;
    for (; n < sb_string_utf8_length(text) && n < (int)sizeof(name) - 1; n++) {
        name[n] = sb_string_utf8(text)[n] == '.' ? '/' : (char)sb_string_utf8(text)[n];
    }
    name[n] = '\0';
    if (other == module) {
        const jdk_pkg_t *own = find_jdk_pkg(name);
        return own && strcmp(own->module, module->name) == 0;
    }
    const jdk_pkg_t *found = find_jdk_pkg(name);
    if (!found || strcmp(found->module, module->name) != 0) {
        return 0;
    }
    // A package that is open is exported too.
    if (module_has_grant(module, name, other, 1) || (!opens && module_has_grant(module, name, other, 0))) {
        return 1;
    }
    if (opens) {
        return strcmp(module->name, "jdk.unsupported") == 0;
    }
    if (strncmp(name, "java/", 5) == 0 || strncmp(name, "javax/", 6) == 0
        || bsearch(
            name, exported_packages, sizeof(exported_packages) / sizeof(exported_packages[0]),
            sizeof(exported_packages[0]), compare_package)) {
        return 1;
    }
    return 0;
}

int spacebound_module_exports(void *module, void *package) {
    return module_shares(module, package, NULL, 0);
}

int spacebound_module_opens(void *module, void *package) {
    return module_shares(module, package, NULL, 1);
}

static int module_shares_with(void *module, void *package, void *other, int opens) {
    if (!other) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return module_shares(module, package, other, opens);
}

int spacebound_module_exports_to(void *module, void *package, void *other) {
    return module_shares_with(module, package, other, 0);
}

int spacebound_module_opens_to(void *module, void *package, void *other) {
    return module_shares_with(module, package, other, 1);
}

int spacebound_module_can_read(void *moduleObj, void *otherObj) {
    if (!otherObj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    module_t *module = moduleObj;
    module_t *other = otherObj;
    if (module == other || !module->name) {
        return 1;
    }
    if (module_has_read_grant(module, other)) {
        return 1;
    }
    if (!other->name) {
        return 0;
    }
    return module_requires(module->name, other->name);
}

// `ClassLoader` is in the image: the runtime's loaders become objects of it.
static int slot_load_class = -1;

void spacebound_adopt_loaders(
    spacebound_class_t *loader_class, int64_t size, int64_t parent, int64_t name, int64_t module, int load_class
) {
    if (size > LOADER_SIZE) {
        fprintf(stderr, "spacebound: internal error: ClassLoader has %lld bytes\n", (long long)size);
        abort();
    }
    spacebound_class_t *classes[] = {&spacebound_AppClassLoader_class, &spacebound_PlatformClassLoader_class};
    const char *names[] = {"app", "platform"};
    for (int i = 0; i < 2; i++) {
        classes[i]->super = loader_class;
        classes[i]->vtable = loader_class->vtable;
        classes[i]->vtable_len = loader_class->vtable_len;
        spacebound_register_class(classes[i]);
        *(void **)(class_loaders[i].fields + name) = spacebound_new_string(names[i], (int)strlen(names[i]));
    }
    *(void **)(class_loaders[0].fields + parent) = &spacebound_platform_class_loader;
    *(void **)(class_loaders[0].fields + module) = &app_module;
    module_t *platform_module = spacebound_module_new();
    platform_module->loader = &spacebound_platform_class_loader;
    *(void **)(class_loaders[1].fields + module) = platform_module;
    slot_load_class = load_class;
}

// How long the name of the package is in the name of a class of this loader,
// or -1 for the class of another loader and for a type without a package.
static long package_length(const spacebound_class_t *cls, int loader) {
    // Every program has this one of the runtime. If its package is in the
    // program, so are other classes of it.
    if (cls == &spacebound_Log_class) {
        return -1;
    }
    const char *name = cls->name;
    if (name[0] == '[' || primitive_class_name(name) || origin_of_binary(name).loader != loader) {
        return -1;
    }
    const char *last = strrchr(name, '/');
    return last ? last - name : 0;
}

// Packages.member and Packages.names.
void *spacebound_package_member(int loader, void *package) {
    const string_t *wanted = package;
    for (int b = 0; b < CLASS_BUCKETS; b++) {
        for (reg_t *each = SB_LAZY_TABLE(registry, CLASS_BUCKETS)[b]; each; each = each->next) {
            long length = package_length(each->cls, loader);
            if (length != sb_string_utf8_length(wanted)) {
                continue;
            }
            long same = 0;
            while (same < length && sb_string_utf8(wanted)[same] == (each->cls->name[same] == '/' ? '.' : each->cls->name[same])) {
                same++;
            }
            if (same == length) {
                return each->cls;
            }
        }
    }
    return NULL;
}

void *spacebound_package_names(int loader) {
    char *text = NULL;
    size_t length = 0;
    FILE *out = open_memstream(&text, &length);
    for (int b = 0; out && b < CLASS_BUCKETS; b++) {
        for (reg_t *each = SB_LAZY_TABLE(registry, CLASS_BUCKETS)[b]; each; each = each->next) {
            long count = package_length(each->cls, loader);
            if (count < 0) {
                continue;
            }
            fputc('=', out);
            for (long i = 0; i < count; i++) {
                fputc(each->cls->name[i] == '/' ? '.' : each->cls->name[i], out);
            }
            fputc('\n', out);
        }
    }
    if (!out || fclose(out) != 0) {
        free(text);
        spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL);
        return NULL;
    }
    void *names = spacebound_new_string(text, (int)length);
    free(text);
    return names;
}

// The class with a name like `java.lang.String` that one of the runtime's
// loaders knows: the application loader knows all of them, the platform
// loader and the JVM itself those of the JDK.
static void *find_loaded(string_t *name, int loader) {
    if (string_is_empty(name) || sb_string_utf8(name)[0] == '[') {
        return NULL;
    }
    for (int i = 0; i < sb_string_utf8_length(name); i++) {
        if (sb_string_utf8(name)[i] == '/') {
            return NULL;
        }
    }
    char *buf = malloc((size_t)sb_string_utf8_length(name) + 1);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < sb_string_utf8_length(name); i++) {
        buf[i] = sb_string_utf8(name)[i] == '.' ? '/' : (char)sb_string_utf8(name)[i];
    }
    buf[sb_string_utf8_length(name)] = '\0';
    spacebound_class_t *found = primitive_class_name(buf) ? NULL : sb_lookup_class(buf);
    free(buf);
    return found && origin_of_binary(found->name).loader <= loader ? found : NULL;
}

void *spacebound_loader_find_loaded(void *loader, void *name) {
    if (loader == &spacebound_app_class_loader) {
        return find_loaded(name, 2);
    }
    return loader == &spacebound_platform_class_loader ? find_loaded(name, 1) : NULL;
}

void *spacebound_loader_find_bootstrap(void *name) {
    return find_loaded(name, 0);
}

// `Class.forName` with a loader.
void *spacebound_class_for_name_with(void *name, int initialize, void *loader) {
    string_t *text = name;
    if (!text || (sb_string_utf8_length(text) > 0 && sb_string_utf8(text)[0] == '[') || loader == &spacebound_app_class_loader) {
        return initialize ? spacebound_class_for_name_initialized(name) : spacebound_class_for_name(name);
    }
    void *found = NULL;
    if (!loader) {
        found = find_loaded(text, 0);
    } else if (loader == &spacebound_platform_class_loader) {
        found = find_loaded(text, 1);
    } else {
        void *(*load)(void *, void *) = (void *(*)(void *, void *))vtable_entry(loader, slot_load_class);
        if (!load) {
            spacebound_trap_unimplemented_jdk("java/lang/Class.forName");
        }
        found = load(loader, name);
        if (spacebound_pending) {
            return NULL;
        }
    }
    if (!found) {
        throw_builtin_message("java/lang/ClassNotFoundException", name);
        return NULL;
    }
    if (initialize) {
        initialize_class(found);
    }
    return spacebound_pending ? NULL : found;
}

static spacebound_class_t *lookup_class_by_name(const char *binary);

// ServiceLoader looks for providers in the JDK's modules first. `provided` are
// the services that have some, in JDK 21 and later, and `known` the providers
// that a program can have. For `java.security.Provider` it goes on with the
// ones of java.base otherwise. JNDI looks for the class of a factory by its name
// if there is no provider.
void *spacebound_service_module_provider(void *service, int index) {
    static const char *const known[][2] = {
        {"java/nio/file/spi/FileSystemProvider", "jdk/nio/zipfs/ZipFileSystemProvider"},
        {"java/nio/charset/spi/CharsetProvider", "sun/nio/cs/ext/ExtendedCharsets"},
        {"sun/management/spi/PlatformMBeanProvider", "com/sun/management/internal/PlatformMBeanProviderImpl"},
        {"java/security/Provider", "sun/security/ec/SunEC"},
        {"java/security/Provider", "com/sun/security/sasl/Provider"},
        {"java/security/Provider", "org/jcp/xml/dsig/internal/dom/XMLDSigRI"},
        {"java/util/random/RandomGenerator", "jdk/random/L32X64MixRandom"},
        {"java/util/random/RandomGenerator", "jdk/random/L64X128MixRandom"},
        {"java/util/random/RandomGenerator", "jdk/random/L64X128StarStarRandom"},
        {"java/util/random/RandomGenerator", "jdk/random/L64X256MixRandom"},
        {"java/util/random/RandomGenerator", "jdk/random/L64X1024MixRandom"},
        {"java/util/random/RandomGenerator", "jdk/random/L128X128MixRandom"},
        {"java/util/random/RandomGenerator", "jdk/random/L128X256MixRandom"},
        {"java/util/random/RandomGenerator", "jdk/random/L128X1024MixRandom"},
        {"java/util/random/RandomGenerator", "jdk/random/Xoroshiro128PlusPlus"},
        {"java/util/random/RandomGenerator", "jdk/random/Xoshiro256PlusPlus"},
        {"java/util/random/RandomGenerator", "java/security/SecureRandom"},
        {"java/util/random/RandomGenerator", "java/util/Random"},
        {"java/util/random/RandomGenerator", "java/util/SplittableRandom"},
    };
    static const char *const provided[] = {
        "com/sun/jdi/connect/Connector", "com/sun/tools/attach/spi/AttachProvider",
        "java/net/ContentHandlerFactory",
        "java/nio/file/spi/FileSystemProvider", "java/util/random/RandomGenerator",
        "java/util/spi/ToolProvider", "javax/management/remote/JMXConnectorProvider",
        "javax/management/remote/JMXConnectorServerProvider",
        "javax/print/PrintServiceLookup", "javax/print/StreamPrintServiceFactory",
        "javax/security/auth/spi/LoginModule", "javax/sound/midi/spi/MidiDeviceProvider",
        "javax/sound/midi/spi/MidiFileReader", "javax/sound/midi/spi/MidiFileWriter",
        "javax/sound/midi/spi/SoundbankReader", "javax/sound/sampled/spi/AudioFileReader",
        "javax/sound/sampled/spi/AudioFileWriter", "javax/sound/sampled/spi/FormatConversionProvider",
        "javax/sound/sampled/spi/MixerProvider", "javax/tools/DocumentationTool", "javax/tools/JavaCompiler",
        "javax/tools/Tool", "jdk/jshell/spi/ExecutionControlProvider"};
    const char *binary = ((spacebound_class_t *)service)->name;
    int seen = 0;
    for (size_t i = 0; i < sizeof(known) / sizeof(known[0]); i++) {
        if (strcmp(binary, known[i][0]) == 0 && lookup_class_by_name(known[i][1]) && seen++ == index) {
            char name[100];
            size_t length = strlen(known[i][1]);
            for (size_t j = 0; j < length; j++) {
                name[j] = known[i][1][j] == '/' ? '.' : known[i][1][j];
            }
            return spacebound_new_string(name, (int)length);
        }
    }
    if (index > 0) {
        return NULL;
    }
    for (size_t i = 0; i < sizeof(provided) / sizeof(provided[0]); i++) {
        if (strcmp(binary, provided[i]) == 0) {
            char what[600];
            snprintf(what, sizeof(what), "java/util/ServiceLoader for %s", binary);
            spacebound_trap_unimplemented_jdk(what);
        }
    }
    return NULL;
}

void spacebound_perf_counter_add(void *counter, int64_t amount) {
    (void)counter;
    (void)amount;
}

void spacebound_perf_counter_increment(void *counter) {
    (void)counter;
}

// What reflection has worked out about a class or a member, as the JVM keeps it
// too. Entries stay for good, and there are no more than the program has
// classes and members with generic types.
typedef struct reflect_memo {
    const spacebound_class_t *cls;
    int kind;
    int index;
    void *value;
    struct reflect_memo *next;
    struct reflect_memo *young_next;
} reflect_memo_t;

enum { MEMO_NAME, MEMO_CLASS, MEMO_METHOD, MEMO_CONSTRUCTOR, MEMO_FIELD, MEMO_METHOD_NAME };

#define REFLECT_MEMOS 16384

static _Atomic(reflect_memo_t *) *reflect_memos;
// Entries kept since the last collection, whose values can be new objects.
static _Atomic(reflect_memo_t *) young_memos = NULL;

static _Atomic(reflect_memo_t *) *reflect_memo_table(void) {
    return (_Atomic(reflect_memo_t *) *)sb_lazy_table(
        &reflect_memos, (size_t)REFLECT_MEMOS * sizeof(_Atomic(reflect_memo_t *)));
}

static _Atomic(reflect_memo_t *) *reflect_memo_bucket(const spacebound_class_t *cls, int kind, int index) {
    uint64_t hash = ((uintptr_t)cls >> 4) * 31 + (uint64_t)(uint32_t)index * 5 + (uint64_t)kind;
    return &reflect_memo_table()[hash * 0x9E3779B97F4A7C15u >> 50];
}

static void *reflect_memo_in(reflect_memo_t *entry, const spacebound_class_t *cls, int kind, int index) {
    for (; entry; entry = entry->next) {
        if (entry->cls == cls && entry->index == index && entry->kind == kind) {
            return entry->value;
        }
    }
    return NULL;
}

static void *reflect_memo(const spacebound_class_t *cls, int kind, int index) {
    return reflect_memo_in(atomic_load_explicit(
        reflect_memo_bucket(cls, kind, index), memory_order_acquire), cls, kind, index);
}

// Keeps the value, or returns the one that another thread kept first.
static void *keep_reflect_memo(const spacebound_class_t *cls, int kind, int index, void *value) {
    _Atomic(reflect_memo_t *) *bucket = reflect_memo_bucket(cls, kind, index);
    reflect_memo_t *entry = value ? malloc(sizeof(reflect_memo_t)) : NULL;
    if (!entry) {
        return value;
    }
    *entry = (reflect_memo_t){cls, kind, index, value, atomic_load(bucket), NULL};
    do {
        void *known = reflect_memo_in(entry->next, cls, kind, index);
        if (known) {
            free(entry);
            return known;
        }
    } while (!atomic_compare_exchange_weak(bucket, &entry->next, entry));
    entry->young_next = atomic_load(&young_memos);
    while (!atomic_compare_exchange_weak(&young_memos, &entry->young_next, entry)) {
    }
    return value;
}

void *spacebound_class_get_name(void *token) {
    if (!token) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *meta = (spacebound_class_t *)token;
    if (!meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    void *known = reflect_memo(meta, MEMO_NAME, 0);
    if (known) {
        return known;
    }
    char *buf = dotted_name_copy(meta->name);
    void *made = keep_reflect_memo(meta, MEMO_NAME, 0, spacebound_new_string(buf, (int)strlen(buf)));
    free(buf);
    return made;
}

void *spacebound_class_simple_name(void *cls) {
    spacebound_class_t *meta = cls;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    size_t name_len = strlen(meta->name);
    size_t cap = name_len + 2 * 256 + 16;
    char *buf = malloc(cap);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int n = write_simple_name(meta->name, buf, cap);
    if (n < 0) {
        free(buf);
        spacebound_throw_builtin("java/lang/InternalError", "bad class name");
        return NULL;
    }
    void *made = spacebound_new_string(buf, n);
    free(buf);
    return made;
}

spacebound_class_t *spacebound_class_component(void *cls) {
    spacebound_class_t *meta = cls;
    if (!meta || !meta->name || meta->name[0] != '[') {
        return NULL;
    }
    const char *rest = meta->name + 1;
    if (rest[0] == '[') {
        return spacebound_array_class(rest);
    }
    if (rest[0] == 'L') {
        const char *start = rest + 1;
        const char *semi = strchr(start, ';');
        if (!semi || semi == start) {
            return NULL;
        }
        char *buf = name_copy_n(start, (size_t)(semi - start));
        // A missing reference class (not registered) yields null, and
        // newInstance then NPEs.
        spacebound_class_t *found = sb_lookup_class(buf);
        free(buf);
        return found;
    }
    // Primitive element: the primitive class token (the JVM answers
    // `int.class` for `[I`, never null).
    if (rest[1] == '\0') {
        switch (rest[0]) {
        case 'Z': return &spacebound_prim_boolean;
        case 'B': return &spacebound_prim_byte;
        case 'C': return &spacebound_prim_char;
        case 'S': return &spacebound_prim_short;
        case 'I': return &spacebound_prim_int;
        case 'J': return &spacebound_prim_long;
        case 'F': return &spacebound_prim_float;
        case 'D': return &spacebound_prim_double;
        default: break;
        }
    }
    return NULL;
}

static void *multianewarray_inner(const char *desc, int ndims, const int *dims) {
    if (ndims <= 0 || !desc || desc[0] != '[') {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return NULL;
    }
    int len = dims[0];
    if (len < 0) {
        throw_negative_array_size(len);
        return NULL;
    }
    if (ndims == 1) {
        switch (desc[1]) {
        case '[': {
            spacebound_class_t *comp = spacebound_array_class(desc + 1);
            return spacebound_array_new_instance(comp, len);
        }
        case 'L': {
            const char *start = desc + 2;
            const char *semi = strchr(start, ';');
            if (!semi) {
                spacebound_throw_builtin("java/lang/InternalError", "bad array descriptor");
                return NULL;
            }
            char *buf = name_copy_n(start, (size_t)(semi - start));
            spacebound_class_t *elem = sb_lookup_class(buf);
            free(buf);
            if (!elem) {
                elem = &spacebound_Object_class;
            }
            return spacebound_new_objarray(elem, len);
        }
        case 'Z':
        case 'B':
        case 'C':
        case 'S':
        case 'I':
        case 'J':
        case 'F':
        case 'D':
            return spacebound_new_primitive_array((int)desc[1], len);
        default:
            spacebound_throw_builtin("java/lang/InternalError", "bad array descriptor");
            return NULL;
        }
    }
    spacebound_class_t *component = spacebound_array_class(desc + 1);
    void *outer = spacebound_array_new_instance(component, len);
    if (spacebound_pending) {
        return NULL;
    }
    void **slots = (void **)((uint8_t *)outer + sizeof(array_header_t));
    for (int i = 0; i < len; i++) {
        slots[i] = multianewarray_inner(desc + 1, ndims - 1, dims + 1);
        if (spacebound_pending) {
            return NULL;
        }
    }
    sb_publish();
    return outer;
}

void *spacebound_multianewarray(const char *desc, int ndims, const int *dims) {
    // Every dimension is checked before allocating (new int[0][-1] throws).
    for (int i = 0; i < ndims; i++) {
        if (dims[i] < 0) {
            throw_negative_array_size(dims[i]);
            return NULL;
        }
    }
    return multianewarray_inner(desc, ndims, dims);
}

void *spacebound_array_new_instance(void *component, int length) {
    if (!component) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (length < 0) {
        throw_negative_array_size(length);
        return NULL;
    }
    spacebound_class_t *meta = component;
    if (!meta->name) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return NULL;
    }
    // An array component adds one dimension. `spacebound_new_objarray` would
    // wrap the name as `L...;`, which is wrong for a component that is
    // already an array (`[Ljava/lang/Object;` → `[[Ljava/lang/Object;`).
    if (meta->name[0] == '[') {
        size_t name_len = strlen(meta->name);
        char *buf = malloc(name_len + 2);
        if (!buf) {
            spacebound_throw_builtin("java/lang/OutOfMemoryError", "array class name");
            return NULL;
        }
        buf[0] = '[';
        memcpy(buf + 1, meta->name, name_len + 1);
        spacebound_class_t *cls = spacebound_array_class(buf);
        free(buf);
        uint8_t *mem = spacebound_alloc(sizeof(array_header_t) + sizeof(void *) * (size_t)length);
        ((array_header_t *)mem)->cls = cls;
        ((array_header_t *)mem)->length = length;
        sb_publish();
        return mem;
    }
    return spacebound_new_objarray(meta, length);
}

// Descriptor letter of a primitive class token, or 0. `void` answers 'V'.
static char primitive_token_code(void *token) {
    static const struct {
        spacebound_class_t *cls;
        char code;
    } table[] = {
        {&spacebound_prim_boolean, 'Z'}, {&spacebound_prim_byte, 'B'},
        {&spacebound_prim_char, 'C'},    {&spacebound_prim_short, 'S'},
        {&spacebound_prim_int, 'I'},     {&spacebound_prim_long, 'J'},
        {&spacebound_prim_float, 'F'},   {&spacebound_prim_double, 'D'},
        {&spacebound_prim_void, 'V'},
    };
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        if (token == (void *)table[i].cls) {
            return table[i].code;
        }
    }
    return 0;
}

// Class.descriptorString: "I", "[I", "Ljava/lang/String;".
void *spacebound_class_descriptor(void *cls) {
    const char *name = ((spacebound_class_t *)cls)->name;
    char code = primitive_token_code(cls);
    if (code) {
        return spacebound_new_string(&code, 1);
    }
    if (name[0] == '[') {
        return spacebound_new_string(name, (int)strlen(name));
    }
    size_t n = strlen(name);
    char *buf = malloc(n + 2);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    buf[0] = 'L';
    memcpy(buf + 1, name, n);
    const char *hidden = hidden_part(name);
    if (hidden) {
        buf[1 + (strchr(hidden, '+') - name)] = '.';
    }
    buf[n + 1] = ';';
    void *made = spacebound_new_string(buf, (int)(n + 2));
    free(buf);
    return made;
}

static int array_component_is_ref(const char *name) {
    return name && name[0] == '[' && (name[1] == 'L' || name[1] == '[');
}

// Stride of one element. A leading '[' of a
// multidimensional array means the element is a reference, not the
// ultimate primitive component (`[[I` stores int[], not int).
static int array_immediate_stride(const char *name) {
    if (!name || name[0] != '[') {
        return -1;
    }
    if (name[1] == 'L' || name[1] == '[') {
        return (int)sizeof(void *);
    }
    int width = primitive_width(name[1]);
    return width ? width : -1;
}

void *spacebound_array_clone(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)array;
    if (!meta || !meta->name || meta->name[0] != '[') {
        spacebound_throw_builtin("java/lang/InternalError", "clone of a non-array");
        return NULL;
    }
    int stride = array_immediate_stride(meta->name);
    int length = ((array_header_t *)array)->length;
    if (stride < 0 || length < 0) {
        spacebound_throw_builtin("java/lang/InternalError", "clone of a corrupt array");
        return NULL;
    }
    int64_t bytes = (int64_t)sizeof(array_header_t) + (int64_t)stride * (int64_t)length;
    void *copy = array_component_is_ref(meta->name) ? spacebound_alloc(bytes) : sb_alloc_atomic(bytes);
    memcpy(copy, array, (size_t)bytes);
    return copy;
}

// Object.clone for an object made by compiled code: a copy of its fields.
void *spacebound_object_clone(void *object) {
    spacebound_class_t *meta = *(spacebound_class_t **)object;
    if (meta && meta->name && meta->name[0] == '[') {
        return spacebound_array_clone(object);
    }
    if (!spacebound_instanceof(object, "java/lang/Cloneable")) {
        char *name = dotted_name_copy(meta && meta->name ? meta->name : "java/lang/Object");
        spacebound_throw_builtin("java/lang/CloneNotSupportedException", name);
        free(name);
        return NULL;
    }
    sb_gc_chunk_t *chunk = sb_gc_chunk_of((uintptr_t)object);
    if (!chunk || (chunk->kind != SB_GC_OBJECT && chunk->kind != SB_GC_STRUCT)) {
        spacebound_throw_builtin("java/lang/InternalError", "clone of an object of the runtime");
        return NULL;
    }
    void *copy = alloc_kind((int64_t)chunk->cell, chunk->kind);
    memcpy(copy, object, chunk->cell);
    return copy;
}

// HotSpot's names in arraycopy messages: "int" for int[], "object array"
// for any reference array.
static const char *arraycopy_type_name(const char *array_name) {
    switch (array_name[1]) {
    case 'Z': return "boolean";
    case 'B': return "byte";
    case 'C': return "char";
    case 'S': return "short";
    case 'I': return "int";
    case 'J': return "long";
    case 'F': return "float";
    case 'D': return "double";
    default: return "object array";
    }
}

static void throw_arraycopy(const char *class_name, const char *fmt, ...) {
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    spacebound_throw_builtin(class_name, buf);
}

void spacebound_arraycopy(void *src, int src_pos, void *dst, int dst_pos, int length) {
    if (!src || !dst) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_class_t *src_meta = *(spacebound_class_t **)src;
    spacebound_class_t *dst_meta = *(spacebound_class_t **)dst;
    const char *aioobe = "java/lang/ArrayIndexOutOfBoundsException";
    const char *ase = "java/lang/ArrayStoreException";
    if (!src_meta || !src_meta->name || src_meta->name[0] != '[') {
        char dotted[256];
        snprintf(dotted, sizeof(dotted), "%s", src_meta && src_meta->name ? src_meta->name : "?");
        for (char *c = dotted; *c; c++) {
            *c = *c == '/' ? '.' : *c;
        }
        throw_arraycopy(ase, "arraycopy: source type %s is not an array", dotted);
        return;
    }
    if (!dst_meta || !dst_meta->name || dst_meta->name[0] != '[') {
        char dotted[256];
        snprintf(dotted, sizeof(dotted), "%s", dst_meta && dst_meta->name ? dst_meta->name : "?");
        for (char *c = dotted; *c; c++) {
            *c = *c == '/' ? '.' : *c;
        }
        throw_arraycopy(ase, "arraycopy: destination type %s is not an array", dotted);
        return;
    }
    int src_ref = array_component_is_ref(src_meta->name);
    int dst_ref = array_component_is_ref(dst_meta->name);
    if (src_ref != dst_ref || (!src_ref && src_meta->name[1] != dst_meta->name[1])) {
        throw_arraycopy(ase, "arraycopy: type mismatch: can not copy %s[] into %s[]",
                        arraycopy_type_name(src_meta->name), arraycopy_type_name(dst_meta->name));
        return;
    }
    const char *type = arraycopy_type_name(src_meta->name);
    const char *dst_type = arraycopy_type_name(dst_meta->name);
    int src_len = ((array_header_t *)src)->length;
    int dst_len = ((array_header_t *)dst)->length;
    if (src_pos < 0) {
        throw_arraycopy(aioobe, "arraycopy: source index %d out of bounds for %s[%d]", src_pos, type, src_len);
        return;
    }
    if (dst_pos < 0) {
        throw_arraycopy(aioobe, "arraycopy: destination index %d out of bounds for %s[%d]", dst_pos, dst_type,
                        dst_len);
        return;
    }
    if (length < 0) {
        throw_arraycopy(aioobe, "arraycopy: length %d is negative", length);
        return;
    }
    if ((int64_t)src_pos + (int64_t)length > (int64_t)src_len) {
        throw_arraycopy(aioobe, "arraycopy: last source index %lld out of bounds for %s[%d]",
                        (long long)src_pos + length, type, src_len);
        return;
    }
    if ((int64_t)dst_pos + (int64_t)length > (int64_t)dst_len) {
        throw_arraycopy(aioobe, "arraycopy: last destination index %lld out of bounds for %s[%d]",
                        (long long)dst_pos + length, dst_type, dst_len);
        return;
    }
    // A reference element is a pointer whatever its dimensionality
    // (`int[][]` holds int[] pointers).
    int stride = array_immediate_stride(src_meta->name);
    if (!src_ref || strcmp(src_meta->name, dst_meta->name) == 0) {
        memmove(
            ARRAY_DATA(dst) + (size_t)stride * (size_t)dst_pos,
            ARRAY_DATA(src) + (size_t)stride * (size_t)src_pos,
            (size_t)stride * (size_t)length);
        if (src_ref) {
            sb_gc_touch_range(ARRAY_DATA(dst) + (size_t)stride * (size_t)dst_pos, (size_t)stride * (size_t)length);
        }
        return;
    }
    // Distinct reference component types: check each stored element.
    // Copy backwards when the ranges overlap so earlier stores are not
    // reread as sources.
    int backward = src == dst && dst_pos > src_pos && dst_pos < src_pos + length;
    for (int i = 0; i < length; i++) {
        int n = backward ? length - 1 - i : i;
        void **slot = (void **)(ARRAY_DATA(src) + sizeof(void *) * (size_t)(src_pos + n));
        void *value = *slot;
        if (value && !array_store_ok(dst, value)) {
            char from[256];
            char to[256];
            snprintf(from, sizeof(from), "%s", src_meta->name);
            snprintf(to, sizeof(to), "%s", dst_meta->name + 1);
            for (char *c = from; *c; c++) {
                *c = *c == '/' ? '.' : *c;
            }
            for (char *c = to; *c; c++) {
                *c = *c == '/' ? '.' : *c;
            }
            // "[Ljava.lang.Object;" -> "java.lang.Object[]"; "Ljava.lang.String;" -> "java.lang.String".
            char from_ext[260];
            if (from[1] == 'L') {
                from[strcspn(from, ";")] = '\0';
                snprintf(from_ext, sizeof(from_ext), "%s[]", from + 2);
            } else {
                snprintf(from_ext, sizeof(from_ext), "%s", from);
            }
            if (to[0] == 'L') {
                to[strcspn(to, ";")] = '\0';
                memmove(to, to + 1, strlen(to));
            }
            throw_arraycopy(ase,
                            "arraycopy: element type mismatch: can not cast one of the elements of %s to the "
                            "type of the destination array, %s",
                            from_ext, to);
            return;
        }
        void **out = (void **)(ARRAY_DATA(dst) + sizeof(void *) * (size_t)(dst_pos + n));
        *out = value;
        sb_gc_touch(out);
    }
}

// ---------------------------------------------------------------------------
// println.
// ---------------------------------------------------------------------------

static spacebound_class_t print_stream_class = {CLASS_HEADER, "java/io/PrintStream", &spacebound_Object_class, NULL, 0};
spacebound_print_stream_t spacebound_system_out = {&print_stream_class, 0};
spacebound_print_stream_t spacebound_system_err = {&print_stream_class, 1};
_Atomic(void *) spacebound_system_out_now = &spacebound_system_out;
_Atomic(void *) spacebound_system_err_now = &spacebound_system_err;

void spacebound_system_set_out(void *stream) {
    atomic_store(&spacebound_system_out_now, stream);
}

void spacebound_system_set_err(void *stream) {
    atomic_store(&spacebound_system_err_now, stream);
}

static FILE *println_file(int stream) {
    return stream == 1 ? stderr : stdout;
}

// Strings may hold U+0000; printf("%.*s") would stop at it. An unpaired
// surrogate prints as '?', as the JVM's UTF-8 encoder does.
static void write_text(FILE *out, const char *data, int len, int newline) {
    int start = 0;
    for (int i = 0; i + 2 < len; i++) {
        if ((unsigned char)data[i] == 0xED && ((unsigned char)data[i + 1] & 0xE0) == 0xA0) {
            fwrite(data + start, 1, (size_t)(i - start), out);
            fputc('?', out);
            i += 2;
            start = i + 1;
        }
    }
    fwrite(data + start, 1, (size_t)(len - start), out);
    if (newline) {
        fputc('\n', out);
    }
}

static void write_line(FILE *out, const char *data, int len) {
    write_text(out, data, len, 1);
}

// Exact |decimal - value| comparison for Java's length-1/2 tie break.
// long double is 64-bit on this Darwin arm64 host, so distances need integers.
// 10^e is 2^e * 5^e, including negative e, so both sides are scaled to a
// common power of two and power of five before subtracting.
#define FP_BIG_LIMBS 128
typedef struct {
    uint32_t w[FP_BIG_LIMBS];
    int n;
} fp_big;

static void fp_big_norm(fp_big *a) {
    while (a->n > 1 && a->w[a->n - 1] == 0) {
        a->n--;
    }
}

static void fp_big_from_u64(fp_big *a, uint64_t v) {
    a->w[0] = (uint32_t)v;
    a->w[1] = (uint32_t)(v >> 32);
    a->n = a->w[1] ? 2 : 1;
}

static void fp_big_mul_u32(fp_big *a, uint32_t m) {
    uint64_t carry = 0;
    for (int i = 0; i < a->n; i++) {
        uint64_t t = (uint64_t)a->w[i] * m + carry;
        a->w[i] = (uint32_t)t;
        carry = t >> 32;
    }
    while (carry && a->n < FP_BIG_LIMBS) {
        a->w[a->n++] = (uint32_t)carry;
        carry >>= 32;
    }
}

static void fp_big_shl(fp_big *a, int bits) {
    while (bits >= 32 && a->n < FP_BIG_LIMBS) {
        int last = a->n < FP_BIG_LIMBS - 1 ? a->n : FP_BIG_LIMBS - 1;
        for (int i = last; i > 0; i--) {
            a->w[i] = a->w[i - 1];
        }
        a->w[0] = 0;
        if (a->n < FP_BIG_LIMBS) {
            a->n++;
        }
        bits -= 32;
    }
    if (bits == 0) {
        fp_big_norm(a);
        return;
    }
    uint32_t carry = 0;
    for (int i = 0; i < a->n; i++) {
        uint32_t next = a->w[i] >> (32 - bits);
        a->w[i] = (a->w[i] << bits) | carry;
        carry = next;
    }
    if (carry && a->n < FP_BIG_LIMBS) {
        a->w[a->n++] = carry;
    }
}

static int fp_big_cmp(const fp_big *a, const fp_big *b) {
    if (a->n != b->n) {
        return a->n < b->n ? -1 : 1;
    }
    for (int i = a->n - 1; i >= 0; i--) {
        if (a->w[i] != b->w[i]) {
            return a->w[i] < b->w[i] ? -1 : 1;
        }
    }
    return 0;
}

static void fp_big_sub(fp_big *a, const fp_big *b) {
    uint64_t borrow = 0;
    for (int i = 0; i < a->n; i++) {
        uint64_t bv = i < b->n ? b->w[i] : 0;
        uint64_t t = (uint64_t)a->w[i] - bv - borrow;
        a->w[i] = (uint32_t)t;
        borrow = (t >> 32) ? 1 : 0;
    }
    fp_big_norm(a);
}

static void fp_big_copy(fp_big *dst, const fp_big *src) {
    *dst = *src;
}

static void fp_big_absdiff(fp_big *out, const fp_big *a, const fp_big *b) {
    if (fp_big_cmp(a, b) >= 0) {
        fp_big_copy(out, a);
        fp_big_sub(out, b);
    } else {
        fp_big_copy(out, b);
        fp_big_sub(out, a);
    }
}

// n * 2^e2 * 5^e5
typedef struct {
    fp_big n;
    int e2;
    int e5;
} fp_term;

static void fp_term_scale(fp_term *t, int e2, int e5) {
    int mul5 = t->e5 - e5;
    for (int i = 0; i < mul5; i++) {
        fp_big_mul_u32(&t->n, 5);
    }
    int sh = t->e2 - e2;
    if (sh > 0) {
        fp_big_shl(&t->n, sh);
    }
    t->e2 = e2;
    t->e5 = e5;
}

static void fp_term_decimal(fp_term *t, uint64_t s, int exp10) {
    fp_big_from_u64(&t->n, s);
    t->e2 = exp10;
    t->e5 = exp10;
}

static void fp_term_double(fp_term *t, double value) {
    uint64_t bits;
    memcpy(&bits, &value, sizeof(bits));
    int exp2 = (int)((bits >> 52) & 0x7ff);
    uint64_t frac = bits & ((1ULL << 52) - 1);
    if (exp2 == 0) {
        fp_big_from_u64(&t->n, frac);
        t->e2 = -1074;
    } else {
        fp_big_from_u64(&t->n, frac | (1ULL << 52));
        t->e2 = exp2 - 1075;
    }
    t->e5 = 0;
}

// Negative if the first decimal is closer to value, positive if the second is,
// zero if the distances are equal. value is finite and non-negative.
static int fp_compare_decimal_distance(uint64_t s1, int exp1, uint64_t s2, int exp2, double value) {
    fp_term v, a, b;
    fp_term_double(&v, value);
    fp_term_decimal(&a, s1, exp1);
    fp_term_decimal(&b, s2, exp2);
    int e2 = v.e2;
    if (a.e2 < e2) {
        e2 = a.e2;
    }
    if (b.e2 < e2) {
        e2 = b.e2;
    }
    int e5 = v.e5;
    if (a.e5 < e5) {
        e5 = a.e5;
    }
    if (b.e5 < e5) {
        e5 = b.e5;
    }
    fp_term_scale(&v, e2, e5);
    fp_term_scale(&a, e2, e5);
    fp_term_scale(&b, e2, e5);
    fp_big d1, d2;
    fp_big_absdiff(&d1, &a.n, &v.n);
    fp_big_absdiff(&d2, &b.n, &v.n);
    return fp_big_cmp(&d1, &d2);
}

static int fp_decimal_significand(const char *sci, uint64_t *s_out, int *exp10_out) {
    char *ep = strchr(sci, 'e');
    if (!ep) {
        ep = strchr(sci, 'E');
    }
    if (!ep) {
        return 0;
    }
    uint64_t s = 0;
    int digits = 0;
    for (const char *q = sci; q != ep; q++) {
        if (*q >= '0' && *q <= '9') {
            s = s * 10 + (uint64_t)(*q - '0');
            digits++;
        }
    }
    int exp10 = atoi(ep + 1) - (digits - 1);
    *s_out = s;
    *exp10_out = exp10;
    return digits;
}

static int fp_roundtrips(const char *sci, double value, int is_float) {
    if (is_float) {
        return strtof(sci, NULL) == (float)value;
    }
    return strtod(sci, NULL) == value;
}

// Step a scientific decimal by one unit in its last digit. Returns 0 at zero.
static int fp_step_sci(const char *sci, int delta, char *out, size_t outn) {
    int neg = sci[0] == '-';
    const char *ep = strchr(sci, 'e');
    if (!ep) {
        ep = strchr(sci, 'E');
    }
    if (!ep) {
        return 0;
    }
    uint64_t s = 0;
    int digits = 0;
    for (const char *q = sci + neg; q != ep; q++) {
        if (*q >= '0' && *q <= '9') {
            s = s * 10 + (uint64_t)(*q - '0');
            digits++;
        }
    }
    if (digits <= 0 || digits > 17) {
        return 0;
    }
    int sci_exp = atoi(ep + 1);
    uint64_t low = 1;
    for (int i = 1; i < digits; i++) {
        low *= 10;
    }
    if (delta > 0) {
        s += 1;
        if (s == low * 10) {
            s = low;
            sci_exp += 1;
        }
    } else if (delta < 0) {
        if (s <= 1 && digits == 1) {
            return 0;
        }
        if (s == low) {
            s = low * 10 - 1;
            sci_exp -= 1;
        } else {
            s -= 1;
        }
    }
    char digs[24];
    for (int i = digits - 1; i >= 0; i--) {
        digs[i] = (char)('0' + (s % 10));
        s /= 10;
    }
    int n = 0;
    if (neg) {
        out[n++] = '-';
    }
    out[n++] = digs[0];
    if (digits > 1) {
        out[n++] = '.';
        memcpy(out + n, digs + 1, (size_t)(digits - 1));
        n += digits - 1;
    }
    n += snprintf(out + n, outn - (size_t)n, "e%d", sci_exp);
    (void)n;
    return 1;
}

// Closest decimal of exactly `digits` significant digits that round-trips.
// The correctly rounded decimal can sit just outside the value's interval
// while a neighbor of the same length still parses back.
static int fp_pick_digits(char *best, size_t bestn, double value, int is_float, int digits) {
    char rounded[64];
    snprintf(rounded, sizeof(rounded), "%.*e", digits - 1, value);
    char cand[3][64];
    int nc = 0;
    if (fp_step_sci(rounded, -1, cand[nc], sizeof(cand[nc]))) {
        nc++;
    }
    snprintf(cand[nc++], sizeof(cand[nc]), "%s", rounded);
    if (fp_step_sci(rounded, 1, cand[nc], sizeof(cand[nc]))) {
        nc++;
    }
    int found = 0;
    uint64_t best_s = 0;
    int best_e = 0;
    for (int i = 0; i < nc; i++) {
        if (!fp_roundtrips(cand[i], value, is_float)) {
            continue;
        }
        uint64_t s = 0;
        int e = 0;
        int got = fp_decimal_significand(cand[i], &s, &e);
        if (!found) {
            snprintf(best, bestn, "%s", cand[i]);
            best_s = s;
            best_e = e;
            found = 1;
            continue;
        }
        int cmp = fp_compare_decimal_distance(s, e, best_s, best_e, fabs(value));
        int even = got > 0 && (s % 2) == 0;
        if (cmp < 0 || (cmp == 0 && even)) {
            snprintf(best, bestn, "%s", cand[i]);
            best_s = s;
            best_e = e;
        }
    }
    return found;
}

// Shortest decimal that round-trips, then Java's plain vs scientific rule.
void sb_format_fp(char *buf, size_t buflen, double value, int is_float) {
    if (isnan(value)) {
        snprintf(buf, buflen, "NaN");
        return;
    }
    if (isinf(value)) {
        snprintf(buf, buflen, "%sInfinity", value < 0 ? "-" : "");
        return;
    }
    if (value == 0.0) {
        snprintf(buf, buflen, "%s0.0", signbit(value) ? "-" : "");
        return;
    }
    int max_sig = is_float ? 9 : 17;
    int min_len = 0;
    char best[64];
    best[0] = '\0';
    int first = 1;
    int sure = is_float ? 6 : 15;
    if (fabs(value) >= (is_float ? (double)FLT_MIN : DBL_MIN)) {
        // A number of so few digits is the only one of them that leads to its
        // value. So it shows as itself, with zeros behind, when written with
        // all of them. Any other value needs more.
        first = sure + 1;
        if (fp_pick_digits(best, sizeof(best), value, is_float, sure)) {
            uint64_t digits = 0;
            int exponent = 0;
            fp_decimal_significand(best, &digits, &exponent);
            for (first = sure; first > 1 && digits % 10 == 0; first--) {
                digits /= 10;
            }
        }
    }
    for (int n = first; n <= max_sig; n++) {
        if (fp_pick_digits(best, sizeof(best), value, is_float, n)) {
            min_len = n;
            break;
        }
    }
    if (min_len == 0) {
        min_len = max_sig;
        snprintf(best, sizeof(best), "%.*e", min_len - 1, value);
    }
    // Tiny subnormals can round-trip a 1-digit decimal even when the closer
    // rendering uses 2 digits. Java's Float/Double.toString does that for
    // float significands below 8 and double significands below 3.
    if (min_len == 1 && max_sig >= 2) {
        char second[64];
        if (fp_pick_digits(second, sizeof(second), value, is_float, 2)) {
            uint64_t s1 = 0, s2 = 0;
            int e1 = 0, e2 = 0;
            fp_decimal_significand(best, &s1, &e1);
            int digits2 = fp_decimal_significand(second, &s2, &e2);
            int even2 = digits2 > 0 && (s2 % 2) == 0;
            int cmp = fp_compare_decimal_distance(s2, e2, s1, e1, fabs(value));
            if (cmp < 0 || (cmp == 0 && even2)) {
                snprintf(best, sizeof(best), "%s", second);
            }
        }
    }
    // Shortest scientific form, then Java plain vs E notation.
    char sci[64];
    snprintf(sci, sizeof(sci), "%s", best);
    char *ep = strchr(sci, 'e');
    if (!ep) {
        ep = strchr(sci, 'E');
    }
    int exp10 = ep ? atoi(ep + 1) : 0;
    char digits[32];
    int nd = 0;
    int neg = sci[0] == '-';
    for (char *q = sci + neg; q != ep && *q; q++) {
        if (*q >= '0' && *q <= '9' && nd < (int)sizeof(digits) - 1) {
            digits[nd++] = *q;
        }
    }
    while (nd > 1 && digits[nd - 1] == '0') {
        nd--;
    }
    digits[nd] = '\0';
    char out[80];
    int n = 0;
    if (neg) {
        out[n++] = '-';
    }
    if (exp10 < -3 || exp10 >= 7) {
        out[n++] = digits[0];
        out[n++] = '.';
        if (nd == 1) {
            out[n++] = '0';
        } else {
            memcpy(out + n, digits + 1, (size_t)(nd - 1));
            n += nd - 1;
        }
        out[n++] = 'E';
        n += snprintf(out + n, sizeof(out) - (size_t)n, "%d", exp10);
    } else if (exp10 >= 0) {
        for (int i = 0; i <= exp10; i++) {
            out[n++] = i < nd ? digits[i] : '0';
        }
        out[n++] = '.';
        if (nd > exp10 + 1) {
            memcpy(out + n, digits + exp10 + 1, (size_t)(nd - exp10 - 1));
            n += nd - exp10 - 1;
        } else {
            out[n++] = '0';
        }
    } else {
        out[n++] = '0';
        out[n++] = '.';
        for (int i = 0; i < -exp10 - 1; i++) {
            out[n++] = '0';
        }
        memcpy(out + n, digits, (size_t)nd);
        n += nd;
    }
    out[n] = '\0';
    snprintf(buf, buflen, "%s", out);
}

static void print_fp(int stream, double value, int is_float, int newline) {
    char buf[64];
    FILE *out = println_file(stream);
    sb_format_fp(buf, sizeof(buf), value, is_float);
    fputs(buf, out);
    if (newline) {
        fputc('\n', out);
    }
    fflush(out);
}

static void println_fp(int stream, double value, int is_float) {
    print_fp(stream, value, is_float, 1);
}

void spacebound_println_void(int stream) {
    FILE *out = println_file(stream);
    fputc('\n', out);
    fflush(out);
}

void spacebound_println_int(int stream, int value) {
    FILE *out = println_file(stream);
    fprintf(out, "%d\n", value);
    fflush(out);
}

void spacebound_println_long(int stream, long long value) {
    FILE *out = println_file(stream);
    fprintf(out, "%lld\n", value);
    fflush(out);
}

void spacebound_println_float(int stream, unsigned bits) {
    float f;
    memcpy(&f, &bits, sizeof(f));
    println_fp(stream, (double)f, 1);
}

void spacebound_println_double(int stream, unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    println_fp(stream, d, 0);
}

// JVMS f2i/d2i/f2l/d2l: NaN → 0, out of range → MAX/MIN, else toward zero.
// The C cast is undefined outside the destination range, so the range is
// checked first.

void spacebound_println_bool(int stream, int value) {
    FILE *out = println_file(stream);
    fprintf(out, "%s\n", value ? "true" : "false");
    fflush(out);
}

void spacebound_println_char(int stream, int value) {
    char buf[4];
    int n = sb_encode_code_point((uint32_t)value & 0xffffu, buf);
    FILE *out = println_file(stream);
    write_line(out, buf, n);
    fflush(out);
}

void spacebound_println_string(int stream, void *s) {
    FILE *out = println_file(stream);
    if (!s) {
        fprintf(out, "null\n");
    } else {
        string_t *x = s;
        write_line(out, sb_string_utf8(x), sb_string_utf8_length(x));
    }
    fflush(out);
}

void spacebound_println_object(int stream, void *o) {
    FILE *out = println_file(stream);
    if (!o) {
        fprintf(out, "null\n");
        fflush(out);
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)o;
    if (meta == &spacebound_String_class) {
        string_t *x = o;
        write_line(out, sb_string_utf8(x), sb_string_utf8_length(x));
    } else if (meta == &spacebound_Integer_class) {
        int32_t v = ((int32_t *)((uint8_t *)o + 8))[0];
        fprintf(out, "%d\n", (int)v);
        fflush(out);
    } else {
        // Virtual toString goes through generated code; here use the default.
        void *s = spacebound_object_tostring(o);
        string_t *x = s;
        write_line(out, sb_string_utf8(x), sb_string_utf8_length(x));
    }
    fflush(out);
}

void spacebound_print_int(int stream, int value) {
    FILE *out = println_file(stream);
    fprintf(out, "%d", value);
    fflush(out);
}

void spacebound_print_long(int stream, long long value) {
    FILE *out = println_file(stream);
    fprintf(out, "%lld", value);
    fflush(out);
}

void spacebound_print_float(int stream, unsigned bits) {
    float f;
    memcpy(&f, &bits, sizeof(f));
    print_fp(stream, (double)f, 1, 0);
}

void spacebound_print_double(int stream, unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    print_fp(stream, d, 0, 0);
}

void spacebound_print_bool(int stream, int value) {
    FILE *out = println_file(stream);
    fputs(value ? "true" : "false", out);
    fflush(out);
}

void spacebound_print_char(int stream, int value) {
    char buf[4];
    int n = sb_encode_code_point((uint32_t)value & 0xffffu, buf);
    FILE *out = println_file(stream);
    write_text(out, buf, n, 0);
    fflush(out);
}

void spacebound_print_string(int stream, void *s) {
    FILE *out = println_file(stream);
    if (!s) {
        fputs("null", out);
    } else {
        string_t *x = s;
        write_text(out, sb_string_utf8(x), sb_string_utf8_length(x), 0);
    }
    fflush(out);
}

static int is_of_type(void *obj, const char *type) {
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    const char *obj_name = (meta && meta->name) ? meta->name : "";
    char *normalized = normalize_class_target_alloc(type);
    if (strcmp(obj_name, normalized) == 0) {
        free(normalized);
        return 1;
    }
    spacebound_class_t *target = sb_lookup_class(normalized);
    int found = 0;
    for (spacebound_class_t *s = meta; s; s = s->super) {
        if (s == target) {
            found = 1;
            break;
        }
    }
    if (!found) {
        found = instance_of_name(obj, normalized);
    }
    free(normalized);
    return found;
}

// The first label from `start` that the object has. Each has a kind and two
// values: 'c' is a class, 's' a string, 'i' a number, 'n' the name of an enum
// constant, and 'e' its class and name.
int spacebound_type_switch(void *obj, int start, const char *kinds, void **labels) {
    if (!obj) {
        return -1;
    }
    int count = (int)strlen(kinds);
    for (int i = start; i < count; i++) {
        void *label = labels[2 * i];
        int found;
        switch (kinds[i]) {
        case 's': found = spacebound_string_equals(label, obj); break;
        case 'i': {
            const char *name = (*(spacebound_class_t **)obj)->name;
            found = (strcmp(name, "java/lang/Integer") == 0 || strcmp(name, "java/lang/Character") == 0
                     || strcmp(name, "java/lang/Short") == 0 || strcmp(name, "java/lang/Byte") == 0)
                && (int32_t)((int64_t *)obj)[1] == (int32_t)(intptr_t)label;
            break;
        }
        case 'n': found = spacebound_string_equals(label, spacebound_enum_name(obj)); break;
        case 'e':
            found = is_of_type(obj, label) && spacebound_string_equals(labels[2 * i + 1], spacebound_enum_name(obj));
            break;
        default: found = is_of_type(obj, label);
        }
        if (found) {
            return i;
        }
    }
    return count;
}

static void *fill_number_box(void *o, spacebound_class_t *meta, int64_t bits) {
    *(spacebound_class_t **)o = meta;
    ((int64_t *)((uint8_t *)o + 8))[0] = bits;
    sb_publish();
    return o;
}

void *sb_alloc_number_box(spacebound_class_t *meta, int64_t bits) {
    return fill_number_box(sb_alloc_atomic(16), meta, bits);
}

static void *cached_number_box(spacebound_class_t *meta, int64_t bits) {
    return fill_number_box(alloc_immortal(16), meta, bits);
}

// Lazily fill one immutable small-value box cache. The box is initialized
// before its pointer is published with release semantics, and readers acquire
// the pointer before using the box. This keeps JLS 5.1.7 identity across
// concurrent first use without a lock on the common path.
void *sb_cached_box_slot(_Atomic(void *) *slot, spacebound_class_t *meta, int64_t bits) {
    void *box = atomic_load_explicit(slot, memory_order_acquire);
    if (box) return box;
    void *fresh = cached_number_box(meta, bits);
    void *expected = NULL;
    if (!atomic_compare_exchange_strong_explicit(
            slot, &expected, fresh, memory_order_release, memory_order_acquire)) {
        return expected;
    }
    return fresh;
}

void *spacebound_integer_valueof(int value) {
    if (value >= -128 && value <= 127) {
        static _Atomic(void *) cache[256];
        return sb_cached_box_slot(&cache[value + 128], &spacebound_Integer_class, (int32_t)value);
    }
    return sb_alloc_number_box(&spacebound_Integer_class, (int32_t)value);
}

int spacebound_integer_intvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return (int)((int32_t *)((uint8_t *)obj + 8))[0];
}

int spacebound_integer_equals(void *recv, void *other) {
    if (!recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!other) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)other;
    if (meta != &spacebound_Integer_class) {
        return 0;
    }
    return spacebound_integer_intvalue(recv) == spacebound_integer_intvalue(other);
}

void *spacebound_long_valueof(long long value) {
    if (value >= -128 && value <= 127) {
        static _Atomic(void *) cache[256];
        return sb_cached_box_slot(&cache[(int)value + 128], &spacebound_Long_class, value);
    }
    return sb_alloc_number_box(&spacebound_Long_class, value);
}

long long spacebound_long_longvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int64_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_byte_valueof(int value) {
    value = (int)(int8_t)value;
    static _Atomic(void *) cache[256];
    return sb_cached_box_slot(&cache[value + 128], &spacebound_Byte_class, (int8_t)value);
}

int spacebound_byte_bytevalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return (int)(int8_t)(int32_t)((int32_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_short_valueof(int value) {
    value = (int)(int16_t)value;
    if (value >= -128 && value <= 127) {
        static _Atomic(void *) cache[256];
        return sb_cached_box_slot(&cache[value + 128], &spacebound_Short_class, (int16_t)value);
    }
    return sb_alloc_number_box(&spacebound_Short_class, (int16_t)value);
}

int spacebound_short_shortvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return (int)(int16_t)(int32_t)((int32_t *)((uint8_t *)obj + 8))[0];
}



void *spacebound_float_valueof(int ieee_bits) {
    return sb_alloc_number_box(&spacebound_Float_class, (int32_t)ieee_bits);
}

int spacebound_float_floatvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int32_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_double_valueof(long long ieee_bits) {
    return sb_alloc_number_box(&spacebound_Double_class, ieee_bits);
}

long long spacebound_double_doublevalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int64_t *)((uint8_t *)obj + 8))[0];
}

typedef struct {
    const char *field;
    const char *name;
    int value;
} level_spec_t;

static level_spec_t level_table[16];
static int level_table_len;
static void *level_instances[16];

static int level_index(const char *field) {
    for (int i = 0; i < level_table_len; i++) {
        if (strcmp(level_table[i].field, field) == 0) {
            return i;
        }
    }
    return -1;
}

static void *materialize_level(int idx) {
    if (level_instances[idx]) {
        return level_instances[idx];
    }
    level_spec_t *s = &level_table[idx];
    void *o = alloc_immortal(24);
    if (!o) {
        return NULL;
    }
    *(spacebound_class_t **)o = &spacebound_LoggingLevel_class;
    void *nm = spacebound_new_string(s->name, (int)strlen(s->name));
    if (spacebound_pending) {
        return NULL;
    }
    ((void **)((uint8_t *)o + 8))[0] = nm;
    ((int32_t *)((uint8_t *)o + 16))[0] = s->value;
    level_instances[idx] = o;
    return o;
}

static void register_builtin_logging_levels(void) {
    static const level_spec_t specs[] = {
        {"OFF", "OFF", INT_MIN},
        {"SEVERE", "SEVERE", 1000},
        {"WARNING", "WARNING", 900},
        {"INFO", "INFO", 800},
        {"CONFIG", "CONFIG", 700},
        {"FINE", "FINE", 500},
        {"FINER", "FINER", 400},
        {"FINEST", "FINEST", 300},
        {"ALL", "ALL", INT_MAX},
    };
    level_table_len = (int)(sizeof(specs) / sizeof(specs[0]));
    for (int i = 0; i < level_table_len; i++) {
        level_table[i] = specs[i];
        level_instances[i] = NULL;
    }
}

void *spacebound_level_constant(const char *field_name) {
    if (!field_name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    int idx = level_index(field_name);
    if (idx < 0) {
        spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
        return NULL;
    }
    return materialize_level(idx);
}

int spacebound_level_intvalue(void *level) {
    if (!level) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int32_t *)((uint8_t *)level + 16))[0];
}

void *spacebound_level_get_name(void *level) {
    if (!level) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return ((void **)((uint8_t *)level + 8))[0];
}

typedef struct {
    const char *field;
    const char *lang;
    const char *country;
    const char *variant;
} locale_spec_t;

#define LOCALE_MAX 32
static locale_spec_t locale_table[LOCALE_MAX];
static int locale_table_len;
static void *locale_instances[LOCALE_MAX];
static void *locale_default;

// The JDK's own Locale has these in its BaseLocale.
static struct {
    spacebound_class_t *cls;
    long long base;
    // The language, country, variant and script.
    long long parts[4];
    // Where a locale has its extensions and these their text, or 0.
    long long extensions;
    long long extension_text;
} jdk_locale;

void spacebound_adopt_locale(
    spacebound_class_t *cls, long long base, long long language, long long country, long long variant,
    long long script, long long extensions, long long extension_text) {
    jdk_locale.cls = cls;
    jdk_locale.base = base;
    jdk_locale.parts[0] = language;
    jdk_locale.parts[1] = country;
    jdk_locale.parts[2] = variant;
    jdk_locale.parts[3] = script;
    jdk_locale.extensions = extensions;
    jdk_locale.extension_text = extension_text;
}

// 0 is the language, 1 the country and 2 the variant.
static void *locale_part(void *locale, int part) {
    if (jdk_locale.cls && *(spacebound_class_t **)locale == jdk_locale.cls) {
        char *base = *(char **)((char *)locale + jdk_locale.base);
        return *(void **)(base + jdk_locale.parts[part]);
    }
    return ((void **)((uint8_t *)locale + 8))[part];
}

// NULL for a locale of the runtime, which has none.
static void *locale_script(void *locale) {
    return *(spacebound_class_t **)locale == jdk_locale.cls ? locale_part(locale, 3) : NULL;
}

// Such as "u-nu-latn", or NULL.
static void *locale_extensions(void *locale) {
    if (!jdk_locale.extensions || !jdk_locale.extension_text || *(spacebound_class_t **)locale != jdk_locale.cls) {
        return NULL;
    }
    char *extensions = *(char **)((char *)locale + jdk_locale.extensions);
    return extensions ? *(void **)(extensions + jdk_locale.extension_text) : NULL;
}

static int locale_index(const char *field) {
    for (int i = 0; i < locale_table_len; i++) {
        if (strcmp(locale_table[i].field, field) == 0) {
            return i;
        }
    }
    return -1;
}

static void *empty_locale_string(const char *s) {
    if (!s || !s[0]) {
        return LITERAL("");
    }
    return spacebound_new_string(s, (int)strlen(s));
}

static void *materialize_locale_spec(const locale_spec_t *s) {
    void *o = alloc_immortal(32);
    if (!o) {
        return NULL;
    }
    *(spacebound_class_t **)o = &spacebound_Locale_class;
    void *lang = empty_locale_string(s->lang);
    void *country = empty_locale_string(s->country);
    void *variant = empty_locale_string(s->variant);
    if (spacebound_pending) {
        return NULL;
    }
    ((void **)((uint8_t *)o + 8))[0] = lang;
    ((void **)((uint8_t *)o + 16))[0] = country;
    ((void **)((uint8_t *)o + 24))[0] = variant;
    return o;
}

static void *materialize_locale(int idx) {
    if (locale_instances[idx]) {
        return locale_instances[idx];
    }
    void *o = materialize_locale_spec(&locale_table[idx]);
    locale_instances[idx] = o;
    return o;
}

static void register_builtin_locales(void) {
    static const locale_spec_t specs[] = {
        {"ROOT", "", "", ""},
        {"ENGLISH", "en", "", ""},
        {"FRENCH", "fr", "", ""},
        {"GERMAN", "de", "", ""},
        {"ITALIAN", "it", "", ""},
        {"JAPANESE", "ja", "", ""},
        {"KOREAN", "ko", "", ""},
        {"CHINESE", "zh", "", ""},
        {"SIMPLIFIED_CHINESE", "zh", "CN", ""},
        {"TRADITIONAL_CHINESE", "zh", "TW", ""},
        {"FRANCE", "fr", "FR", ""},
        {"GERMANY", "de", "DE", ""},
        {"ITALY", "it", "IT", ""},
        {"JAPAN", "ja", "JP", ""},
        {"KOREA", "ko", "KR", ""},
        {"UK", "en", "GB", ""},
        {"US", "en", "US", ""},
        {"CANADA", "en", "CA", ""},
        {"CANADA_FRENCH", "fr", "CA", ""},
        {"CHINA", "zh", "CN", ""},
        {"PRC", "zh", "CN", ""},
        {"TAIWAN", "zh", "TW", ""},
    };
    locale_table_len = (int)(sizeof(specs) / sizeof(specs[0]));
    for (int i = 0; i < locale_table_len; i++) {
        locale_table[i] = specs[i];
        locale_instances[i] = NULL;
    }
    locale_default = NULL;
}

void *spacebound_locale_constant(const char *field_name) {
    if (!field_name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    int idx = locale_index(field_name);
    if (idx < 0) {
        spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
        return NULL;
    }
    return materialize_locale(idx);
}

void *spacebound_locale_get_default(void) {
    if (!locale_default) {
        // Matches the seeded user.language/user.country properties on this host.
        static const locale_spec_t host_default = {"DEFAULT", "en", "MX", ""};
        locale_default = materialize_locale_spec(&host_default);
        if (spacebound_pending) {
            return NULL;
        }
    }
    return locale_default;
}

void *spacebound_locale_new(void) {
    void *locale = alloc_struct(32);
    *(spacebound_class_t **)locale = &spacebound_Locale_class;
    return locale;
}

// Locale's constructors write the language in lower case and the country in
// upper case, and replace the old codes of three languages.
void spacebound_locale_init3(void *locale, void *language, void *country, void *variant) {
    static const char *const renamed[][2] = {{"iw", "he"}, {"in", "id"}, {"ji", "yi"}};
    if (!language || !country || !variant) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    void **fields = (void **)((uint8_t *)locale + 8);
    fields[0] = spacebound_string_lower(language);
    fields[1] = spacebound_string_upper(country);
    fields[2] = variant;
    for (size_t i = 0; i < sizeof(renamed) / sizeof(renamed[0]); i++) {
        if (strcmp(sb_string_utf8(((string_t *)fields[0])), renamed[i][0]) == 0) {
            fields[0] = spacebound_new_string(renamed[i][1], 2);
        }
    }
}

void spacebound_locale_init2(void *locale, void *language, void *country) {
    spacebound_locale_init3(locale, language, country, LITERAL(""));
}

void spacebound_locale_init1(void *locale, void *language) {
    spacebound_locale_init2(locale, language, LITERAL(""));
}

// Locale.of returns the constant if there is one.
void *spacebound_locale_of3(void *language, void *country, void *variant) {
    void *locale = spacebound_locale_new();
    spacebound_locale_init3(locale, language, country, variant);
    if (spacebound_pending) {
        return NULL;
    }
    for (int i = 0; i < locale_table_len; i++) {
        void *constant = materialize_locale(i);
        if (spacebound_locale_equals(locale, constant)) {
            return constant;
        }
    }
    return locale;
}

void *spacebound_locale_of2(void *language, void *country) {
    return spacebound_locale_of3(language, country, LITERAL(""));
}

void *spacebound_locale_of1(void *language) {
    return spacebound_locale_of2(language, LITERAL(""));
}

static int tag_part_is(const char *part, size_t length, size_t least, size_t most, int digits) {
    if (length < least || length > most) {
        return 0;
    }
    for (size_t i = 0; i < length; i++) {
        int letter = (part[i] | 32) >= 'a' && (part[i] | 32) <= 'z';
        if (digits ? part[i] < '0' || part[i] > '9' : !letter) {
            return 0;
        }
    }
    return 1;
}

// A language, a country and nothing else. As in the JDK, what follows a part
// that is not well formed is ignored.
void *spacebound_locale_for_language_tag(void *tag) {
    if (!tag) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *text = sb_string_utf8((string_t *)tag);
    // The JDK uses this one. The variant means the same calendar.
    if (strcmp(text, "ja-JP-u-ca-japanese") == 0) {
        void *country = LITERAL("JP");
        return spacebound_locale_of3(LITERAL("ja"), country, country);
    }
    size_t language = strcspn(text, "-_");
    const char *country = "";
    size_t country_length = 0;
    if (text[language] == '_' || !tag_part_is(text, language, 2, 8, 0)) {
        language = 0;
    } else if (text[language] == '-') {
        country = text + language + 1;
        country_length = strcspn(country, "-");
        if (country[country_length] == '-' || country_length > 3) {
            fprintf(stderr, "spacebound: language tag %s is not supported\n", text);
            abort();
        }
        if (!tag_part_is(country, country_length, 2, 2, 0) && !tag_part_is(country, country_length, 3, 3, 1)) {
            country_length = 0;
        }
    }
    if (language == 3 && strncasecmp(text, "und", 3) == 0) {
        language = 0;
    }
    return spacebound_locale_of2(
        spacebound_new_string(text, (int)language), spacebound_new_string(country, (int)country_length));
}

void *spacebound_locale_to_language_tag(void *locale) {
    string_t *language = spacebound_locale_get_language(locale);
    string_t *country = spacebound_locale_get_country(locale);
    string_t *variant = spacebound_locale_get_variant(locale);
    if (sb_string_utf8_length(variant)) {
        fprintf(stderr, "spacebound: language tag of a locale with variant %s is not supported\n", sb_string_utf8(variant));
        abort();
    }
    int has_language = tag_part_is(sb_string_utf8(language), (size_t)sb_string_utf8_length(language), 2, 8, 0);
    int has_country = tag_part_is(sb_string_utf8(country), (size_t)sb_string_utf8_length(country), 2, 2, 0)
        || tag_part_is(sb_string_utf8(country), (size_t)sb_string_utf8_length(country), 3, 3, 1);
    char tag[16];
    snprintf(tag, sizeof(tag), "%s%s%s", has_language ? sb_string_utf8(language) : "und", has_country ? "-" : "",
        has_country ? sb_string_utf8(country) : "");
    return spacebound_new_string(tag, (int)strlen(tag));
}

void *spacebound_locale_get_script(void *locale) {
    (void)locale;
    return LITERAL("");
}

int spacebound_locale_hash(void *locale) {
    void **fields = (void **)((uint8_t *)locale + 8);
    uint32_t hash = (uint32_t)spacebound_string_hash(fields[0]);
    // The script, which is empty, is between the language and the country.
    hash = 31 * (31 * hash) + (uint32_t)spacebound_string_hash(fields[1]);
    return (int)(31 * hash + (uint32_t)spacebound_string_hash(fields[2]));
}

int spacebound_locale_equals(void *locale, void *other) {
    if (locale == other) {
        return 1;
    }
    if (!other || *(spacebound_class_t **)other != &spacebound_Locale_class) {
        return 0;
    }
    void **a = (void **)((uint8_t *)locale + 8);
    void **b = (void **)((uint8_t *)other + 8);
    return spacebound_string_equals(a[0], b[0]) && spacebound_string_equals(a[1], b[1])
        && spacebound_string_equals(a[2], b[2]);
}

// The classes of java.text that format numbers get the locale itself as its
// resources. There is no adapter to ask.
void *spacebound_no_jre_adapter(void) {
    return NULL;
}

void *spacebound_no_adapter_type(void *type) {
    (void)type;
    return NULL;
}

void *spacebound_locale_resources(void *adapter, void *locale) {
    (void)adapter;
    return locale;
}

#include "sb_languages.h"

int spacebound_locale_static_char(const char *field_name) {
    if (!field_name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (strcmp(field_name, "PRIVATE_USE_EXTENSION") == 0) {
        return 'x';
    }
    if (strcmp(field_name, "UNICODE_LOCALE_EXTENSION") == 0) {
        return 'u';
    }
    spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
    return 0;
}

void *spacebound_locale_get_language(void *locale) {
    if (!locale) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return locale_part(locale, 0);
}

void *spacebound_locale_get_country(void *locale) {
    if (!locale) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return locale_part(locale, 1);
}

void *spacebound_locale_get_variant(void *locale) {
    if (!locale) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return locale_part(locale, 2);
}

void *spacebound_locale_to_string(void *locale) {
    if (!locale) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *language = spacebound_locale_get_language(locale);
    string_t *country = spacebound_locale_get_country(locale);
    string_t *variant = spacebound_locale_get_variant(locale);
    void *sb = spacebound_sb_new();
    spacebound_sb_append_string(sb, language);
    if (sb_string_utf8_length(country) || (sb_string_utf8_length(language) && sb_string_utf8_length(variant))) {
        sb_put(sb, "_", 1);
        spacebound_sb_append_string(sb, country);
    }
    if (sb_string_utf8_length(variant) && (sb_string_utf8_length(language) || sb_string_utf8_length(country))) {
        sb_put(sb, "_", 1);
        spacebound_sb_append_string(sb, variant);
    }
    return spacebound_sb_tostring(sb);
}

void *spacebound_collections_empty(const char *kind) {
    static void *empty_list;
    static void *empty_set;
    static void *empty_map;
    if (!kind) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (strcmp(kind, "EMPTY_LIST") == 0) {
        if (!empty_list) {
            empty_list = alloc_immortal(8);
            *(spacebound_class_t **)empty_list = &spacebound_List_class;
        }
        return empty_list;
    }
    if (strcmp(kind, "EMPTY_SET") == 0) {
        if (!empty_set) {
            empty_set = alloc_immortal(8);
            *(spacebound_class_t **)empty_set = &spacebound_Set_class;
        }
        return empty_set;
    }
    if (strcmp(kind, "EMPTY_MAP") == 0) {
        if (!empty_map) {
            empty_map = alloc_immortal(8);
            *(spacebound_class_t **)empty_map = &spacebound_Map_class;
        }
        return empty_map;
    }
    spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
    return NULL;
}

int spacebound_wrapper_getstatic_int(const char *owner, const char *field) {
    if (!owner || !field) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (strcmp(owner, "java/lang/Integer") == 0) {
        if (strcmp(field, "MIN_VALUE") == 0) {
            return INT_MIN;
        }
        if (strcmp(field, "MAX_VALUE") == 0) {
            return INT_MAX;
        }
        if (strcmp(field, "SIZE") == 0) {
            return 32;
        }
        if (strcmp(field, "BYTES") == 0) {
            return 4;
        }
    }
    if (strcmp(owner, "java/lang/Byte") == 0) {
        if (strcmp(field, "MIN_VALUE") == 0) {
            return -128;
        }
        if (strcmp(field, "MAX_VALUE") == 0) {
            return 127;
        }
        if (strcmp(field, "SIZE") == 0) {
            return 8;
        }
        if (strcmp(field, "BYTES") == 0) {
            return 1;
        }
    }
    if (strcmp(owner, "java/lang/Short") == 0) {
        if (strcmp(field, "MIN_VALUE") == 0) {
            return -32768;
        }
        if (strcmp(field, "MAX_VALUE") == 0) {
            return 32767;
        }
        if (strcmp(field, "SIZE") == 0) {
            return 16;
        }
        if (strcmp(field, "BYTES") == 0) {
            return 2;
        }
    }
    if (strcmp(owner, "java/lang/Character") == 0) {
        if (strcmp(field, "MIN_VALUE") == 0) {
            return 0;
        }
        if (strcmp(field, "MAX_VALUE") == 0) {
            return 65535;
        }
        if (strcmp(field, "SIZE") == 0) {
            return 16;
        }
        if (strcmp(field, "BYTES") == 0) {
            return 2;
        }
    }
    if (strcmp(owner, "java/lang/Long") == 0) {
        if (strcmp(field, "SIZE") == 0) {
            return 64;
        }
        if (strcmp(field, "BYTES") == 0) {
            return 8;
        }
    }
    if (strcmp(owner, "java/lang/Float") == 0) {
        if (strcmp(field, "SIZE") == 0) {
            return 32;
        }
        if (strcmp(field, "BYTES") == 0) {
            return 4;
        }
    }
    if (strcmp(owner, "java/lang/Double") == 0) {
        if (strcmp(field, "SIZE") == 0) {
            return 64;
        }
        if (strcmp(field, "BYTES") == 0) {
            return 8;
        }
    }
    spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
    return 0;
}

long long spacebound_wrapper_getstatic_long(const char *owner, const char *field) {
    if (!owner || !field) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (strcmp(owner, "java/lang/Long") == 0) {
        if (strcmp(field, "MIN_VALUE") == 0) {
            return INT64_MIN;
        }
        if (strcmp(field, "MAX_VALUE") == 0) {
            return INT64_MAX;
        }
    }
    spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
    return 0;
}

static void *boolean_boxed(int value) {
    void *o = alloc_immortal(16);
    if (!o) {
        return NULL;
    }
    *(spacebound_class_t **)o = &spacebound_Boolean_class;
    ((int32_t *)((uint8_t *)o + 8))[0] = value ? 1 : 0;
    return o;
}

static void *boolean_singleton(int value) {
    static _Atomic(void *) true_box;
    static _Atomic(void *) false_box;
    _Atomic(void *) *slot = value ? &true_box : &false_box;
    void *box = atomic_load_explicit(slot, memory_order_acquire);
    if (box) return box;
    void *fresh = boolean_boxed(value ? 1 : 0);
    void *expected = NULL;
    if (!atomic_compare_exchange_strong_explicit(
            slot, &expected, fresh, memory_order_release, memory_order_acquire)) {
        return expected;
    }
    return fresh;
}

int spacebound_boolean_boolean_value(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int32_t *)((uint8_t *)obj + 8))[0] != 0 ? 1 : 0;
}

void *spacebound_boolean_valueof(int v) {
    return boolean_singleton(v != 0);
}

void *spacebound_boolean_constant(const char *field_name) {
    if (!field_name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (strcmp(field_name, "TRUE") == 0) {
        return boolean_singleton(1);
    }
    if (strcmp(field_name, "FALSE") == 0) {
        return boolean_singleton(0);
    }
    spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
    return NULL;
}

void *spacebound_object_require_nonnull(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
    }
    return obj;
}

void spacebound_enum_init(void *recv, void *name, int ordinal) {
    if (!recv) {
        return;
    }
    ((void **)((uint8_t *)recv + 8))[0] = name;
    ((int32_t *)((uint8_t *)recv + 16))[0] = ordinal;
}

int spacebound_enum_ordinal(void *recv) {
    if (!recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int32_t *)((uint8_t *)recv + 16))[0];
}

void *spacebound_enum_name(void *recv) {
    if (!recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return ((void **)((uint8_t *)recv + 8))[0];
}

typedef struct enum_binding {
    spacebound_class_t *cls;
    const char *const_name;
    int ordinal;
    void **global_slot;
    void *cached;
    struct enum_binding *next;
    // The next one in the bucket of the class.
    struct enum_binding *beside;
} enum_binding_t;

static enum_binding_t *enum_bindings = NULL;
static enum_binding_t **enum_binding_buckets;

static enum_binding_t **enum_binding_bucket(const spacebound_class_t *cls) {
    return &SB_LAZY_TABLE(enum_binding_buckets, CLASS_BUCKETS)[address_hash(cls) % CLASS_BUCKETS];
}

static enum_binding_t *find_enum_binding(spacebound_class_t *cls, const char *name) {
    for (enum_binding_t *b = *enum_binding_bucket(cls); b; b = b->beside) {
        if (b->cls == cls && b->const_name && name && strcmp(b->const_name, name) == 0) {
            return b;
        }
    }
    return NULL;
}

static void *materialize_enum(spacebound_class_t *cls, const char *name, int ordinal) {
    void *o = spacebound_alloc(24);
    if (!o) {
        return NULL;
    }
    *(spacebound_class_t **)o = cls;
    size_t len = strlen(name);
    void *nm = spacebound_new_string(name, (int)len);
    if (spacebound_pending) {
        return NULL;
    }
    spacebound_enum_init(o, nm, ordinal);
    return o;
}

static void *enum_binding_value(enum_binding_t *b) {
    if (b->cached) {
        return b->cached;
    }
    if (b->global_slot) {
        void *v = *(void **)b->global_slot;
        if (v) {
            b->cached = v;
            return v;
        }
    }
    void *made = materialize_enum(b->cls, b->const_name, b->ordinal);
    if (spacebound_pending) {
        return NULL;
    }
    b->cached = made;
    if (b->global_slot) {
        *(void **)b->global_slot = made;
    }
    return made;
}

void spacebound_enum_bind_constant(spacebound_class_t *cls, const char *name, int ordinal, void *global_slot) {
    if (!cls || !name) {
        return;
    }
    if (find_enum_binding(cls, name)) {
        return;
    }
    enum_binding_t *b = malloc(sizeof(enum_binding_t));
    if (!b) {
        fprintf(stderr, "spacebound: out of memory in enum registry\n");
        exit(1);
    }
    b->cls = cls;
    b->const_name = name;
    b->ordinal = ordinal;
    b->global_slot = (void **)global_slot;
    b->cached = NULL;
    b->next = enum_bindings;
    enum_bindings = b;
    b->beside = *enum_binding_bucket(cls);
    *enum_binding_bucket(cls) = b;
}

typedef struct enum_init {
    spacebound_class_t *cls;
    void (*guard)(void);
    struct enum_init *next;
} enum_init_t;

static enum_init_t **enum_inits;

void spacebound_enum_bind_init(spacebound_class_t *cls, void (*guard)(void)) {
    enum_init_t *e = malloc(sizeof(enum_init_t));
    if (!e) {
        fprintf(stderr, "spacebound: out of memory in enum registry\n");
        exit(1);
    }
    e->cls = cls;
    e->guard = guard;
    enum_init_t **bucket = &SB_LAZY_TABLE(enum_inits, CLASS_BUCKETS)[address_hash(cls) % CLASS_BUCKETS];
    e->next = *bucket;
    *bucket = e;
}

static void register_lazy_enum(spacebound_class_t *cls, const char *name, int ordinal) {
    spacebound_enum_bind_constant(cls, name, ordinal, NULL);
}

static void register_enum_table(spacebound_class_t *cls, const char *const *names, int count) {
    for (int i = 0; i < count; i++) {
        register_lazy_enum(cls, names[i], i);
    }
}

static void register_builtin_enum_tables(void) {
    static const char *time_unit[] = {
        "NANOSECONDS", "MICROSECONDS", "MILLISECONDS", "SECONDS",
        "MINUTES", "HOURS", "DAYS",
    };
    register_enum_table(&spacebound_TimeUnit_class, time_unit, 7);

    static const char *format_style[] = {"FULL", "LONG", "MEDIUM", "SHORT"};
    register_enum_table(&spacebound_FormatStyle_class, format_style, 4);

    static const char *chrono_unit[] = {
        "NANOS", "MICROS", "MILLIS", "SECONDS", "MINUTES", "HOURS", "HALF_DAYS", "DAYS",
        "WEEKS", "MONTHS", "YEARS", "DECADES", "CENTURIES", "MILLENNIA", "ERAS", "FOREVER",
    };
    register_enum_table(&spacebound_ChronoUnit_class, chrono_unit, 16);

    static const char *access_flag[] = {
        "PUBLIC", "PRIVATE", "PROTECTED", "STATIC", "FINAL", "SUPER", "OPEN", "TRANSITIVE",
        "SYNCHRONIZED", "STATIC_PHASE", "VOLATILE", "BRIDGE", "TRANSIENT", "VARARGS", "NATIVE",
        "INTERFACE", "ABSTRACT", "STRICT", "SYNTHETIC", "ANNOTATION", "ENUM", "MANDATED",
        "MODULE",
    };
    register_enum_table(&spacebound_AccessFlag_class, access_flag, 23);

    static const char *stack_option[] = {
        "RETAIN_CLASS_REFERENCE", "DROP_METHOD_INFO", "SHOW_REFLECT_FRAMES", "SHOW_HIDDEN_FRAMES",
    };
    register_enum_table(&spacebound_StackWalker_Option_class, stack_option, 4);

    static const char *locale_category[] = {"DISPLAY", "FORMAT"};
    register_enum_table(&spacebound_Locale_Category_class, locale_category, 2);
}

static spacebound_class_t *builtin_enum_meta(const char *binary) {
    static const struct {
        const char *name;
        spacebound_class_t *cls;
    } table[] = {
        {"java/util/concurrent/TimeUnit", &spacebound_TimeUnit_class},
        {"java/time/format/FormatStyle", &spacebound_FormatStyle_class},
        {"java/time/temporal/ChronoUnit", &spacebound_ChronoUnit_class},
        {"java/lang/reflect/AccessFlag", &spacebound_AccessFlag_class},
        {"java/lang/StackWalker$Option", &spacebound_StackWalker_Option_class},
        {"java/util/Locale$Category", &spacebound_Locale_Category_class},
    };
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        if (strcmp(binary, table[i].name) == 0) {
            return table[i].cls;
        }
    }
    return NULL;
}

static spacebound_class_t *lookup_class_by_name(const char *binary) {
    if (!binary) {
        return NULL;
    }
    spacebound_class_t *found = sb_lookup_class(binary);
    return found ? found : builtin_enum_meta(binary);
}

void *spacebound_enum_constant_str(const char *enum_binary, const char *field_name) {
    spacebound_class_t *cls = lookup_class_by_name(enum_binary);
    if (!cls) {
        spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
        return NULL;
    }
    enum_binding_t *b = find_enum_binding(cls, field_name);
    if (!b) {
        spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
        return NULL;
    }
    return enum_binding_value(b);
}

static enum_binding_t *find_enum_binding_n(spacebound_class_t *cls, const char *name, int len) {
    for (enum_binding_t *b = *enum_binding_bucket(cls); b; b = b->beside) {
        if (b->cls == cls && b->const_name && (int)strlen(b->const_name) == len
            && memcmp(b->const_name, name, (size_t)len) == 0) {
            return b;
        }
    }
    return NULL;
}

// The guard of a class initializes its superclass first, so the nearest guard
// is enough. An array class has none.
static void initialize_class(spacebound_class_t *cls) {
    for (spacebound_class_t *c = cls; c; c = c->super) {
        for (enum_init_t *e = SB_LAZY_TABLE(enum_inits, CLASS_BUCKETS)[address_hash(c) % CLASS_BUCKETS]; e; e = e->next) {
            if (e->cls == c) {
                if (!e->guard) {
                    char name[512];
                    dotted_binary(c->name, name, sizeof(name));
                    fprintf(stderr,
                        "spacebound: Class.forName or a field read by reflection cannot initialize %s, because the build"
                        " found no use of the class that does. Its static initializer is not in the program.\n", name);
                    abort();
                }
                e->guard();
                return;
            }
        }
    }
}

// The sizes of the objects of compiled classes, for those that are created
// without a constructor or by reflection.
typedef struct instance_size {
    spacebound_class_t *cls;
    int64_t size;
    struct instance_size *next;
} instance_size_t;

static instance_size_t **instance_sizes;

void spacebound_register_instance_size(spacebound_class_t *cls, int64_t size) {
    // Runs in module constructors, before any other thread exists.
    instance_size_t *e = malloc(sizeof(instance_size_t));
    if (!e) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    instance_size_t **bucket = &SB_LAZY_TABLE(instance_sizes, CLASS_BUCKETS)[address_hash(cls) % CLASS_BUCKETS];
    *e = (instance_size_t){cls, size, *bucket};
    *bucket = e;
}

// Or 0, for a class that no compiled module registered.
static int64_t registered_instance_size(const spacebound_class_t *cls) {
    for (instance_size_t *e = SB_LAZY_TABLE(instance_sizes, CLASS_BUCKETS)[address_hash(cls) % CLASS_BUCKETS]; e; e = e->next) {
        if (e->cls == cls) {
            return e->size;
        }
    }
    return 0;
}

// Serialization hooks declared by a class or one of its serializable
// superclasses. Recorded by the compiler because a default image need not
// keep the methods themselves.
typedef struct serial_hooks_entry {
    const char *name;
    int flags;
    struct serial_hooks_entry *next;
} serial_hooks_entry_t;

static serial_hooks_entry_t *serial_hooks_registry = NULL;

void spacebound_register_serialization_hooks(spacebound_class_t *cls, int flags) {
    const char *name = cls && cls->name ? cls->name : "";
    for (serial_hooks_entry_t *e = serial_hooks_registry; e; e = e->next) {
        if (strcmp(e->name, name) == 0) {
            e->flags |= flags;
            return;
        }
    }
    serial_hooks_entry_t *e = malloc(sizeof(serial_hooks_entry_t));
    if (!e) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    *e = (serial_hooks_entry_t){name, flags, serial_hooks_registry};
    serial_hooks_registry = e;
}

int spacebound_serialization_hooks(void *cls) {
    int flags = 0;
    for (spacebound_class_t *c = cls; c; c = c->super) {
        if (!c->name) {
            continue;
        }
        for (serial_hooks_entry_t *e = serial_hooks_registry; e; e = e->next) {
            if (strcmp(e->name, c->name) == 0) {
                flags |= e->flags;
                break;
            }
        }
    }
    return flags;
}

int spacebound_serialization_own_hooks(void *cls) {
    spacebound_class_t *c = cls;
    if (!c || !c->name) {
        return 0;
    }
    for (serial_hooks_entry_t *e = serial_hooks_registry; e; e = e->next) {
        if (strcmp(e->name, c->name) == 0) {
            return e->flags;
        }
    }
    return 0;
}

void spacebound_serialization_check_array(void *recv, void *stream, void *type, int length) {
    (void)recv;
    (void)stream;
    (void)type;
    (void)length;
}

// SpringObjenesis.newInstance. Spring calls the constructor if this throws.
void *spacebound_instance_without_constructor(void *objenesis, void *cls, int use_cache) {
    (void)objenesis;
    (void)use_cache;
    int64_t size = registered_instance_size(cls);
    if (size) {
        initialize_class(cls);
        if (spacebound_pending) {
            return NULL;
        }
        spacebound_obj_t *object = spacebound_alloc(size);
        object->cls = cls;
        return object;
    }
    spacebound_throw_builtin("java/lang/UnsupportedOperationException", "no instance without a constructor");
    return NULL;
}

int spacebound_class_is_enum(void *cls) {
    return (spacebound_class_get_modifiers(cls) & 0x4000) != 0 && meta_is_enum_root(((spacebound_class_t *)cls)->super);
}

// Defined with the reflection tables, where constructor entries live.

// Class.getEnumConstants: a new array in the order of declaration, or NULL
// for a class that is not an enum.
void *spacebound_enum_constants(void *class_token) {
    spacebound_class_t *cls = class_token;
    if (!cls) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    // The class of a constant with a body is not an enum.
    if (!meta_is_enum(cls) || !meta_is_enum_root(cls->super)) {
        return NULL;
    }
    initialize_class(cls);
    if (spacebound_pending) {
        return NULL;
    }
    int count = 0;
    for (enum_binding_t *b = *enum_binding_bucket(cls); b; b = b->beside) {
        count += b->cls == cls;
    }
    void *array = spacebound_new_objarray(cls, count);
    for (enum_binding_t *b = *enum_binding_bucket(cls); b && !spacebound_pending; b = b->beside) {
        if (b->cls == cls && b->ordinal >= 0 && b->ordinal < count) {
            ((void **)ARRAY_DATA(array))[b->ordinal] = enum_binding_value(b);
        }
    }
    return spacebound_pending ? NULL : array;
}

void *spacebound_access_enum_constants(void *access, void *class_token) {
    (void)access;
    return spacebound_enum_constants(class_token);
}

void *spacebound_enum_value_of(void *class_token, void *name) {
    if (!class_token) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"java.lang.Class.enumConstantDirectory()\" because \"enumClass\" is null");
        return NULL;
    }
    spacebound_class_t *cls = class_token;
    char class_dot[512];
    dotted_binary(cls->name ? cls->name : "java/lang/Object", class_dot, sizeof(class_dot));
    if (!meta_is_enum(cls) && !meta_is_enum_root(cls)) {
        char message[640];
        snprintf(message, sizeof(message), "%s is not an enum class", class_dot);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
        return NULL;
    }
    // The JVM reads the constants (initializing the enum) before it checks
    // the name.
    initialize_class(cls);
    if (spacebound_pending) {
        return NULL;
    }
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", "Name is null");
        return NULL;
    }
    string_t *s = name;
    enum_binding_t *b = (s && sb_string_utf8_length(s) >= 0) ? find_enum_binding_n(cls, sb_string_utf8(s), sb_string_utf8_length(s)) : NULL;
    if (!b) {
        // Nested enum names use '$' in the binary name; the JVM message uses the canonical name.
        for (char *c = class_dot; *c; c++) {
            if (*c == '$') {
                *c = '.';
            }
        }
        int name_len = s ? sb_string_utf8_length(s) : 0;
        size_t need = strlen("No enum constant ") + strlen(class_dot) + 1 + (size_t)name_len + 1;
        char *message = malloc(need);
        if (!message) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        int written = snprintf(message, need, "No enum constant %s.", class_dot);
        if (s && name_len > 0) {
            memcpy(message + written, sb_string_utf8(s), (size_t)name_len);
        }
        message[written + name_len] = '\0';
        spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
        free(message);
        return NULL;
    }
    return enum_binding_value(b);
}

void spacebound_thread_run(void *thread);

void spacebound_vtable_invoke_run(void *runnable, int slot) {
    if (!runnable) {
        return;
    }
    if (*(spacebound_class_t **)runnable == &spacebound_Thread_class) {
        spacebound_thread_run(runnable);
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)runnable;
    if (!meta || !meta->vtable || slot < 0 || slot >= meta->vtable_len) {
        spacebound_trap_abstract();
        return;
    }
    void (*fn)(void *) = (void (*)(void *))meta->vtable[slot];
    if (fn) {
        fn(runnable);
    }
}

typedef struct {
    spacebound_thread_obj_t base;
} worker_arg_t;

static void gc_add_thread_locals(sb_gc_thread_t *gc) {
    gc->runs = (void **)&run_calls;
    gc->stack_limit = stack_limit;
    gc->stack_end = stack_end;
    gc->stack_check = &spacebound_stack_limit;
    follow_stop();
    sb_gc_add_thread_root(gc, &pending_obj);
    sb_gc_add_thread_root(gc, &pending_message);
    sb_gc_add_thread_root(gc, &eiie_obj);
    sb_gc_add_thread_root(gc, &eiie_cause_message);
}

// Called by the launcher on the main thread, before any Java code. Module
// constructors allocate earlier; nothing is collected until this runs.
// A write to a closed pipe or socket throws, as on the JVM. A handler and not
// SIG_IGN, which processes that the program starts would inherit.
static void ignore_signal(int number) {
    (void)number;
}

void spacebound_gc_start(void) {
    struct sigaction pipes = {.sa_handler = ignore_signal, .sa_flags = SA_RESTART};
    sigaction(SIGPIPE, &pipes, NULL);
    sb_gc_start(measure_stack());
    gc_add_thread_locals(sb_gc_self);
}

// The one group of threads. Its handler is the default one, or prints.
static struct {
    spacebound_class_t *cls;
} thread_group = {&thread_group_class};
static void *_Atomic default_handler = NULL;

static void call_handler(void *handler, void *thread, void *exception) {
    spacebound_class_t *cls = *(spacebound_class_t **)handler;
    if (cls == &thread_group_class) {
        spacebound_builtin_uncaught(handler, thread, exception);
        return;
    }
    if (!cls->vtable || spacebound_slot_uncaught < 0 || spacebound_slot_uncaught >= cls->vtable_len) {
        spacebound_trap_abstract();
        return;
    }
    ((void (*)(void *, void *, void *))cls->vtable[spacebound_slot_uncaught])(handler, thread, exception);
}

void spacebound_builtin_uncaught(void *recv, void *thread, void *exception) {
    if (*(spacebound_class_t **)recv != &thread_group_class) {
        spacebound_trap_builtin_call(recv, "java/lang/Thread$UncaughtExceptionHandler.uncaughtException");
    }
    void *handler = atomic_load(&default_handler);
    if (handler) {
        call_handler(handler, thread, exception);
        return;
    }
    const char *name = ((spacebound_thread_obj_t *)thread)->name;
    fprintf(stderr, "Exception in thread \"%s\" ", name ? name : "main");
    spacebound_exception_print_stack(exception, 1);
}

void spacebound_thread_set_handler(void *thread, void *handler) {
    ((spacebound_thread_obj_t *)thread)->handler = handler;
}

void *spacebound_thread_handler(void *thread) {
    spacebound_thread_obj_t *t = thread;
    if (spacebound_thread_is_terminated(t)) {
        return NULL;
    }
    return t->handler ? t->handler : group_of(t) ? group_of(t) : &thread_group;
}

void spacebound_thread_set_default_handler(void *handler) {
    atomic_store(&default_handler, handler);
}

void *spacebound_thread_default_handler(void) {
    return atomic_load(&default_handler);
}

// An exception that nothing caught ends its thread.
static void report_uncaught(spacebound_thread_obj_t *t) {
    // What the group of the main thread does is below.
    void *handler = t->handler ? t->handler : t->group ? t->group : atomic_load(&default_handler);
    void *exception = spacebound_catch_value();
    if (!handler || !exception) {
        spacebound_report_thread(t->name ? t->name : "main");
        spacebound_clear_pending();
        return;
    }
    spacebound_clear_pending();
    call_handler(handler, t, exception);
    // Of what a handler throws, the JVM prints only the class.
    if (spacebound_pending) {
        fprintf(stderr, "\nException: ");
        for (const char *c = pending_class; c && *c; c++) {
            fputc(*c == '/' ? '.' : *c, stderr);
        }
        fprintf(stderr, " thrown from the UncaughtExceptionHandler in thread \"%s\"\n", t->name ? t->name : "main");
        spacebound_clear_pending();
    }
}

void spacebound_report(void) {
    report_uncaught(&spacebound_main_thread);
}

// What to run at the end of the threads that ask for it.
static void *_Atomic exit_action;
static _Thread_local int runs_exit_action;

void spacebound_thread_at_exit(void *action) {
    atomic_store(&exit_action, action);
    runs_exit_action = 1;
}

void spacebound_thread_set_exit_action(void *thread, void *action) {
    ((spacebound_thread_obj_t *)thread)->exit_action = action;
}

// What a thread does after its last method.
static void end_thread(spacebound_thread_obj_t *t) {
    if (t->exit_action) {
        spacebound_vtable_invoke_run(t->exit_action, spacebound_slot_run);
        t->exit_action = NULL;
        spacebound_clear_pending();
    }
    if (runs_exit_action) {
        spacebound_vtable_invoke_run(atomic_load(&exit_action), spacebound_slot_run);
        spacebound_clear_pending();
    }
    pthread_mutex_lock(&t->sleep_mu);
    t->finished = 1;
    pthread_cond_broadcast(&t->sleep_cond);
    pthread_mutex_unlock(&t->sleep_mu);
}

static void count_lasting_thread(int change);

// How many threads run, with the main one, and how many did.
static struct {
    pthread_mutex_t mu;
    int live, daemons, peak;
    long long all;
} thread_counts = {PTHREAD_MUTEX_INITIALIZER, 1, 0, 1, 1};

static void count_thread(int is_daemon, int change) {
    pthread_mutex_lock(&thread_counts.mu);
    thread_counts.live += change;
    thread_counts.daemons += is_daemon ? change : 0;
    if (change > 0) {
        thread_counts.all++;
        thread_counts.peak = thread_counts.live > thread_counts.peak ? thread_counts.live : thread_counts.peak;
    }
    pthread_mutex_unlock(&thread_counts.mu);
}

static void leave_java(spacebound_thread_obj_t *t);

static void *thread_trampoline(void *arg) {
    spacebound_thread_obj_t *t = arg;
    sb_gc_thread_t *gc = t->gc_thread;
    void *base = measure_stack();
    gc->stack_end = stack_end; // before the collector can scan this stack
    sb_gc_thread_begin(gc, base);
#ifdef __linux__
    t->task = gettid();
#endif
    // Only now: until it runs, a collection can read this thread's entry.
    gc_add_thread_locals(gc);
    spacebound_cur_thread_obj = t;
    spacebound_vtable_invoke_run(t, spacebound_slot_run);
    if (spacebound_pending) {
        // An uncaught worker exception ends the thread, not the process:
        // report it like the JVM and let join() return normally.
        report_uncaught(t);
    }
    leave_java(t);
    return NULL;
}

// The last that a thread does in Java code or the runtime.
static void leave_java(spacebound_thread_obj_t *t) {
    sb_gc_thread_t *gc = t->gc_thread;
    // Afterwards the collector can move on without the object.
    int lasts = !t->daemon;
    count_thread(!lasts, -1);
    end_thread(t);
    sb_free_text_indexes();
    if (lasts) {
        count_lasting_thread(-1);
    }
    free(captured);
    captured = NULL;
    free(eiie_cause_trace);
    eiie_cause_trace = NULL;
    // `t` can be collected from here on.
    sb_gc_remove_thread(gc);
}

static spacebound_thread_obj_t *spacebound_thread_self(void);
static int main_thread_named = 0;

int spacebound_thread_is_virtual(void *thread) {
    return strcmp((*(spacebound_class_t **)thread)->name, "java/lang/VirtualThread") == 0;
}

// ThreadLocal.createInheritedMap, once a program sets an inheritable value.
static void *(*_Atomic copy_inherited_locals)(void *) = NULL;

void *spacebound_thread_locals(void *thread, int inheritable) {
    return ((spacebound_thread_obj_t *)thread)->locals[inheritable];
}

void spacebound_thread_set_locals(void *thread, void *map, int inheritable, void *(*copier)(void *)) {
    if (copier) {
        atomic_store(&copy_inherited_locals, copier);
    }
    ((spacebound_thread_obj_t *)thread)->locals[inheritable] = map;
}

// Class.classValueMap, for the classes that a ClassValue has a value for.
typedef struct class_value_map {
    void *cls;
    void *map;
    struct class_value_map *next;
} class_value_map_t;

static _Atomic(class_value_map_t *) class_value_maps = NULL;
static pthread_mutex_t class_value_lock = PTHREAD_MUTEX_INITIALIZER;

static class_value_map_t *class_value_entry(void *cls) {
    class_value_map_t *e = atomic_load(&class_value_maps);
    while (e && e->cls != cls) {
        e = e->next;
    }
    return e;
}

void *spacebound_class_value_map(void *cls) {
    class_value_map_t *e = class_value_entry(cls);
    return e ? __atomic_load_n(&e->map, __ATOMIC_ACQUIRE) : NULL;
}

void spacebound_class_set_value_map(void *cls, void *map) {
    pthread_mutex_lock(&class_value_lock);
    class_value_map_t *e = class_value_entry(cls);
    if (e) {
        __atomic_store_n(&e->map, map, __ATOMIC_RELEASE);
    } else {
        e = alloc_immortal(sizeof *e);
        e->cls = cls;
        e->map = map;
        e->next = atomic_load(&class_value_maps);
        atomic_store(&class_value_maps, e);
    }
    pthread_mutex_unlock(&class_value_lock);
}

static _Atomic int64_t next_thread_id = 4;

// `size` includes the fields of a class that extends Thread.
void *spacebound_thread_new(void *cls, long long size) {
    spacebound_thread_obj_t *t = alloc_native(size);
    t->cls = cls;
    t->tid = atomic_fetch_add(&next_thread_id, 1);
    t->context_class_loader = &spacebound_app_class_loader;
    t->priority = 5;
    atomic_init(&t->interrupted, 0);
    pthread_mutex_init(&t->sleep_mu, NULL);
    pthread_cond_init(&t->sleep_cond, NULL);
    sb_publish();
    return t;
}

void *spacebound_thread_new_empty(void) {
    return spacebound_thread_new(&spacebound_Thread_class, sizeof(spacebound_thread_obj_t));
}

// The collector frees the name with the thread object.
static void set_thread_name(spacebound_thread_obj_t *t, void *name) {
    string_t *s = name;
    char *copy = strndup(sb_string_utf8(s), (size_t)(sb_string_utf8_length(s) < 0 ? 0 : sb_string_utf8_length(s)));
    if (!copy) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    free((void *)t->name);
    t->name = copy;
}

static const char *next_thread_name(char text[32]) {
    static _Atomic int64_t next_worker = 0;
    snprintf(text, 32, "Thread-%lld", (long long)atomic_fetch_add(&next_worker, 1));
    return text;
}

void *spacebound_thread_next_name(void) {
    char text[32];
    return sb_string_of(next_thread_name(text));
}

// The constructors. A thread without a name gets the next number.
static void thread_init(spacebound_thread_obj_t *t, void *target, void *name, int inherits_locals) {
    spacebound_thread_obj_t *maker = spacebound_thread_self();
    t->target = target;
    if (!t->group) {
        t->group = maker->group;
    }
    t->daemon = maker->daemon;
    t->priority = allowed_priority(t, maker->priority);
    // A thread that inherits nothing has the loader of the program.
    if (inherits_locals) {
        t->context_class_loader = maker->context_class_loader;
    }
    if (name) {
        set_thread_name(t, name);
    } else {
        char text[32];
        t->name = strdup(next_thread_name(text));
    }
    void *inherited = inherits_locals ? spacebound_thread_self()->locals[1] : NULL;
    if (inherited) {
        t->locals[1] = atomic_load(&copy_inherited_locals)(inherited);
    }
}

static int check_thread_name(void *name) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", "'name' is null");
        return 0;
    }
    return 1;
}

void spacebound_thread_init(void *thread) {
    thread_init(thread, NULL, NULL, 1);
}

void spacebound_thread_init_name(void *thread, void *name) {
    if (check_thread_name(name)) {
        thread_init(thread, NULL, name, 1);
    }
}

void spacebound_thread_init_task(void *thread, void *target) {
    thread_init(thread, target, NULL, 1);
}

void spacebound_thread_init_task_name(void *thread, void *target, void *name) {
    if (check_thread_name(name)) {
        thread_init(thread, target, name, 1);
    }
}

// With the bits of Thread.NO_INHERIT_THREAD_LOCALS and others.
void spacebound_thread_init_builder(
    void *thread, void *group, void *name, int characteristics, void *target, long long stack_size, void *context) {
    (void)context;
    ((spacebound_thread_obj_t *)thread)->group = group;
    ((spacebound_thread_obj_t *)thread)->stack_size = stack_size > 0 ? (size_t)stack_size : 0;
    thread_init(thread, target, name, !(characteristics & 1 << 2));
}

void spacebound_thread_init_characteristics(
    void *thread, void *group, void *name, int characteristics, void *target, long long stack_size) {
    spacebound_thread_init_builder(thread, group, name, characteristics, target, stack_size, NULL);
}

// The size is a minimum, as HotSpot reads it: 0 or less means the default.
void spacebound_thread_init_group(
    void *thread, void *group, void *target, void *name, long long stack_size, int inherits_locals) {
    ((spacebound_thread_obj_t *)thread)->group = group;
    ((spacebound_thread_obj_t *)thread)->stack_size = stack_size > 0 ? (size_t)stack_size : 0;
    if (check_thread_name(name)) {
        thread_init(thread, target, name, inherits_locals);
    }
}

void spacebound_thread_init_group_stack(void *thread, void *group, void *target, void *name, long long stack_size) {
    spacebound_thread_init_group(thread, group, target, name, stack_size, 1);
}

void spacebound_thread_init_group_task_name(void *thread, void *group, void *target, void *name) {
    spacebound_thread_init_group(thread, group, target, name, 0, 1);
}

void spacebound_thread_init_group_name(void *thread, void *group, void *name) {
    spacebound_thread_init_group(thread, group, NULL, name, 0, 1);
}

void spacebound_thread_init_group_task(void *thread, void *group, void *target) {
    ((spacebound_thread_obj_t *)thread)->group = group;
    spacebound_thread_init_task(thread, target);
}

// Thread.run() itself, which a class that extends Thread can inherit or call.
__attribute__((noinline)) void spacebound_thread_run(void *thread) {
    void *target = ((spacebound_thread_obj_t *)thread)->target;
    run_call_t call = {(uintptr_t)__builtin_frame_address(0), run_calls};
    run_calls = &call;
    if (target) {
        spacebound_vtable_invoke_run(target, spacebound_slot_run);
    }
    run_calls = call.outer;
}

void spacebound_thread_set_name(void *thread, void *name) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", "name cannot be null");
        return;
    }
    if (thread == &spacebound_main_thread && !main_thread_named) {
        // The first name is a constant.
        main_thread_named = 1;
        spacebound_main_thread.name = NULL;
    }
    set_thread_name(thread, name);
}

int spacebound_thread_is_daemon(void *thread) {
    return ((spacebound_thread_obj_t *)thread)->daemon;
}

void spacebound_thread_set_daemon(void *thread, int daemon) {
    if (spacebound_thread_is_alive(thread)) {
        spacebound_throw_builtin("java/lang/IllegalThreadStateException", NULL);
        return;
    }
    if (!daemon && spacebound_thread_is_virtual(thread)) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "'false' not legal for virtual threads");
        return;
    }
    ((spacebound_thread_obj_t *)thread)->daemon = daemon;
}

// Only remembered: the JVM's priorities do nothing on Linux either.
void spacebound_thread_set_priority(void *thread, int priority) {
    if (priority < 1 || priority > 10) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return;
    }
    ((spacebound_thread_obj_t *)thread)->priority = allowed_priority(thread, priority);
}

int spacebound_thread_list(void *array) {
    int count = 0;
    pthread_mutex_lock(&sb_gc_world_mu);
    for (sb_gc_thread_t *gc = sb_gc_threads; gc; gc = gc->next) {
        if (gc->object ? spacebound_thread_is_virtual(gc->object) : spacebound_main_thread.finished) {
            continue;
        }
        if (count < ((array_header_t *)array)->length) {
            // The main thread is not in the heap.
            ((void **)ARRAY_DATA(array))[count] = gc->object ? gc->object : &spacebound_main_thread;
        }
        count++;
    }
    pthread_mutex_unlock(&sb_gc_world_mu);
    return count;
}

int spacebound_thread_priority(void *thread) {
    return ((spacebound_thread_obj_t *)thread)->priority;
}

// Every new thread gets at least this much stack. The platform defaults
// differ (512 KiB on macOS, the stack rlimit with glibc, 128 KiB with musl);
// 8 MiB is deeper than HotSpot's default of 1 MiB with its smaller frames. Only
// what a thread uses becomes resident.
#define THREAD_STACK_DEFAULT ((size_t)8 << 20)
// Larger requests fail to map anyway; this keeps the rounding from overflowing.
#define THREAD_STACK_MOST ((size_t)1 << 40)

// The stack size for a thread that asked for `requested` bytes (0: no wish):
// the larger of that and the default, in whole pages.
static size_t thread_stack_size(size_t requested) {
    size_t size = requested > THREAD_STACK_DEFAULT ? requested : THREAD_STACK_DEFAULT;
    if (size > THREAD_STACK_MOST) {
        size = THREAD_STACK_MOST;
    }
    if (size < (size_t)PTHREAD_STACK_MIN) {
        size = PTHREAD_STACK_MIN;
    }
    long page = sysconf(_SC_PAGESIZE);
    size_t unit = page > 0 ? (size_t)page : 16384;
    return (size + unit - 1) / unit * unit;
}

void spacebound_thread_start(void *thread) {
    spacebound_thread_obj_t *t = thread;
    pthread_mutex_lock(&t->sleep_mu);
    int again = t->started;
    t->started = 1;
    pthread_mutex_unlock(&t->sleep_mu);
    if (again) {
        spacebound_throw_builtin("java/lang/IllegalThreadStateException", NULL);
        return;
    }
    t->gc_thread = sb_gc_add_thread(t);
    // It can be one already when it asks, and stays what it was at its start.
    int lasts = !t->daemon;
    if (lasts) {
        count_lasting_thread(1);
    }
    count_thread(!lasts, 1);
    pthread_attr_t attr;
    int made = pthread_attr_init(&attr);
    if (made == 0) {
        made = pthread_attr_setstacksize(&attr, thread_stack_size(t->stack_size));
        if (made == 0) {
            made = pthread_create(&t->pthread, &attr, thread_trampoline, t);
        }
        pthread_attr_destroy(&attr);
    }
    if (made != 0) {
        count_thread(!lasts, -1);
        if (lasts) {
            count_lasting_thread(-1);
        }
        sb_gc_remove_thread(t->gc_thread);
        t->gc_thread = NULL;
        t->started = 0;
        spacebound_throw_builtin("java/lang/OutOfMemoryError",
            "unable to create native thread: possibly out of memory or process/resource limits reached");
    }
}

// Java monitors: an owner and depth guarded by a mutex that is only ever
// held briefly. Holding the mutex for the whole synchronized block would
// make Thread.interrupt, which needs it to wake a waiter, block until the
// block ends. Waiters queue in arrival order, each with its own condition,
// so notify wakes exactly one of them.
typedef struct monitor_waiter {
    pthread_cond_t cond;
    int notified;
    struct monitor_waiter *next;
} monitor_waiter_t;

typedef struct monitor_node {
    void *obj;
    pthread_mutex_t mu;
    pthread_cond_t entry;
    _Atomic(void *) owner;
    int depth;
    _Atomic int users; // threads entering or waiting; keeps the node in the table
    monitor_waiter_t *waiters;
    struct monitor_node *next;
    struct monitor_node *young_next;
} monitor_node_t;

// The table of monitors is split by address into segments that lock on
// their own, so threads that lock different objects rarely wait for each
// other. A collection runs with every other thread stopped, and reads the
// segments without their locks.
#define MONITOR_SEGMENTS 256
typedef struct {
    pthread_mutex_t mu;
    monitor_node_t **table;
    size_t buckets;
    size_t count;
    monitor_node_t *young; // nodes made since the last collection, guarded by mu
} monitor_segment_t;

static monitor_segment_t monitor_segments[MONITOR_SEGMENTS] = {
    [0 ... MONITOR_SEGMENTS - 1] = {.mu = PTHREAD_MUTEX_INITIALIZER},
};

// The top bits of the hash pick the segment, and the low bits the bucket.
static monitor_segment_t *monitor_segment(const void *obj) {
    return &monitor_segments[address_hash(obj) >> (sizeof(size_t) * 8 - 8)];
}

// The node stays valid until the caller's next poll or allocation, and for
// as long as it has an owner or users.
static monitor_node_t *spacebound_monitor_for(void *obj) {
    monitor_segment_t *segment = monitor_segment(obj);
    size_t hash = address_hash(obj);
    pthread_mutex_lock(&segment->mu);
    if (segment->buckets > 0) {
        for (monitor_node_t *n = segment->table[hash & (segment->buckets - 1)]; n; n = n->next) {
            if (n->obj == obj) {
                pthread_mutex_unlock(&segment->mu);
                return n;
            }
        }
    }
    if (segment->count >= segment->buckets) {
        size_t buckets = segment->buckets ? segment->buckets * 2 : 8;
        monitor_node_t **table = calloc(buckets, sizeof(monitor_node_t *));
        if (!table) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        for (size_t i = 0; i < segment->buckets; i++) {
            monitor_node_t *n = segment->table[i];
            while (n) {
                monitor_node_t *next = n->next;
                size_t slot = address_hash(n->obj) & (buckets - 1);
                n->next = table[slot];
                table[slot] = n;
                n = next;
            }
        }
        free(segment->table);
        segment->table = table;
        segment->buckets = buckets;
    }
    monitor_node_t *n = calloc(1, sizeof(monitor_node_t));
    if (!n) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    pthread_mutex_init(&n->mu, NULL);
    pthread_cond_init(&n->entry, NULL);
    n->obj = obj;
    size_t slot = hash & (segment->buckets - 1);
    n->next = segment->table[slot];
    segment->table[slot] = n;
    n->young_next = segment->young;
    segment->young = n;
    segment->count++;
    pthread_mutex_unlock(&segment->mu);
    return n;
}

static spacebound_thread_obj_t *spacebound_thread_self(void) {
    return spacebound_cur_thread_obj ? spacebound_cur_thread_obj : &spacebound_main_thread;
}

static const char *current_thread_name(void) {
    const char *name = spacebound_thread_self()->name;
    return name ? name : "main";
}

// Consume a pending interrupt of the current thread.
static int take_interrupt(spacebound_thread_obj_t *self) {
    int expected = 1;
    return atomic_compare_exchange_strong(&self->interrupted, &expected, 0);
}

static struct timespec deadline_after(long long millis, long nanos) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    ts.tv_sec += (time_t)(millis / 1000);
    ts.tv_nsec += (long)((millis % 1000) * 1000000LL) + nanos;
    if (ts.tv_nsec >= 1000000000L) {
        ts.tv_sec += ts.tv_nsec / 1000000000L;
        ts.tv_nsec %= 1000000000L;
    }
    return ts;
}

// Zero milliseconds wait without a limit.
void spacebound_thread_join_millis(void *thread, long long millis) {
    spacebound_thread_obj_t *t = thread;
    if (millis < 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "timeout value is negative");
        return;
    }
    if (!t || !t->started || t->joined) {
        return;
    }
    // A century is as good as no limit, and does not overflow.
    long long limit = millis < 3155760000000LL ? millis : 0;
    struct timespec end = deadline_after(limit, 0);
    // The trampoline broadcasts on death; timed waits keep the granularity
    // at 10ms so an interrupt of the joiner delivers promptly.
    spacebound_thread_obj_t *self = spacebound_thread_self();
    int interrupted = 0;
    int reap = 0;
    begin_waiting(self, limit ? WAITS_WITH_LIMIT : WAITS);
    pthread_mutex_lock(&self->sleep_mu);
    self->joining = t;
    sb_gc_touch(&self->joining);
    pthread_mutex_unlock(&self->sleep_mu);
    sb_gc_enter_safe();
    pthread_mutex_lock(&t->sleep_mu);
    while (!t->finished && !(interrupted = take_interrupt(self))) {
        struct timespec ts = deadline_after(10, 0);
        if (limit) {
            struct timespec now = deadline_after(0, 0);
            if (now.tv_sec > end.tv_sec || (now.tv_sec == end.tv_sec && now.tv_nsec >= end.tv_nsec)) {
                break;
            }
            if (ts.tv_sec > end.tv_sec || (ts.tv_sec == end.tv_sec && ts.tv_nsec > end.tv_nsec)) {
                ts = end;
            }
        }
        pthread_cond_timedwait(&t->sleep_cond, &t->sleep_mu, &ts);
    }
    if (t->finished && !t->joined && t != &spacebound_main_thread) {
        t->joined = 1; // one joiner reaps the pthread
        reap = 1;
    }
    pthread_mutex_unlock(&t->sleep_mu);
    if (reap) {
        pthread_join(t->pthread, NULL);
    }
    sb_gc_leave_safe();
    pthread_mutex_lock(&self->sleep_mu);
    self->joining = NULL;
    pthread_mutex_unlock(&self->sleep_mu);
    atomic_store(&self->waits, RUNS);
    if (interrupted) {
        spacebound_throw_builtin("java/lang/InterruptedException", NULL);
    }
}

void spacebound_thread_join(void *thread) {
    spacebound_thread_join_millis(thread, 0);
}

void spacebound_thread_interrupt(void *thread) {
    spacebound_thread_obj_t *t = thread;
    if (!t) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    atomic_store(&t->interrupted, 1);
    pthread_mutex_lock(&t->sleep_mu);
    pthread_cond_broadcast(&t->sleep_cond);
    monitor_node_t *n = t->waiting_monitor;
    if (n) {
        // The waiter re-checks the flag under n->mu, so delivery cannot
        // slip between its check and its wait. sleep_mu keeps it, and so
        // the node and the queue entry, in place.
        pthread_mutex_lock(&n->mu);
        pthread_cond_signal(&t->waiter->cond);
        pthread_mutex_unlock(&n->mu);
    }
    void *action = t->on_interrupt;
    pthread_mutex_unlock(&t->sleep_mu);
    // Outside of the lock: closing a channel takes locks of its own.
    if (action) {
        spacebound_vtable_invoke_run(action, spacebound_slot_run);
    }
}

void spacebound_thread_on_interrupt(void *action) {
    spacebound_thread_obj_t *self = spacebound_current_thread();
    pthread_mutex_lock(&self->sleep_mu);
    self->on_interrupt = action;
    pthread_mutex_unlock(&self->sleep_mu);

}

// LockSupport. Consumes the permit, or waits for one, an interrupt (which
// stays pending) or the end of `nanos`. Negative `nanos` never end.
void spacebound_park(long long nanos) {
    spacebound_thread_obj_t *self = spacebound_thread_self();
    struct timespec deadline = {0, 0};
    if (nanos >= 0) {
        deadline = deadline_after(nanos / 1000000LL, (long)(nanos % 1000000LL));
    }
    begin_waiting(self, nanos < 0 ? WAITS : WAITS_WITH_LIMIT);
    sb_gc_enter_safe();
    pthread_mutex_lock(&self->sleep_mu);
    while (!self->permit && !atomic_load(&self->interrupted)) {
        if (nanos < 0) {
            pthread_cond_wait(&self->sleep_cond, &self->sleep_mu);
        } else if (pthread_cond_timedwait(&self->sleep_cond, &self->sleep_mu, &deadline) == ETIMEDOUT) {
            break;
        }
    }
    self->permit = 0;
    pthread_mutex_unlock(&self->sleep_mu);
    sb_gc_leave_safe();
    atomic_store(&self->waits, RUNS);
}

// parkNanos and parkUntil return at once when the time is up already, and
// then leave the permit.
void spacebound_set_blocker(void *blocker) {
    atomic_store_explicit(&spacebound_thread_self()->blocker, blocker, memory_order_relaxed);
}

void *spacebound_get_blocker(void *thread) {
    if (!thread) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return atomic_load_explicit(&((spacebound_thread_obj_t *)thread)->blocker, memory_order_relaxed);
}

void spacebound_park_nanos(long long nanos) {
    if (nanos > 0) {
        spacebound_park(nanos);
    }
}

void spacebound_park_until(long long epoch_millis) {
    struct timespec now;
    clock_gettime(CLOCK_REALTIME, &now);
    long long left = epoch_millis - ((long long)now.tv_sec * 1000LL + now.tv_nsec / 1000000L);
    // The clamp is 292 years; the product must not overflow.
    spacebound_park(left <= 0 ? 0 : left > 9223372036854LL ? INT64_MAX : left * 1000000LL);
}

void spacebound_unsafe_park(int is_absolute, long long time) {
    if (is_absolute) {
        spacebound_park_until(time);
    } else {
        spacebound_park(time == 0 ? -1 : time < 0 ? 0 : time);
    }
}

void spacebound_unpark(void *thread) {
    spacebound_thread_obj_t *t = thread;
    if (!t) {
        return;
    }
    pthread_mutex_lock(&t->sleep_mu);
    t->permit = 1;
    pthread_cond_broadcast(&t->sleep_cond);
    pthread_mutex_unlock(&t->sleep_mu);
}

int spacebound_thread_is_interrupted(void *thread) {
    spacebound_thread_obj_t *t = thread;
    if (!t) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return atomic_load(&t->interrupted);
}

int spacebound_thread_interrupted(void) {
    spacebound_thread_obj_t *self = spacebound_thread_self();
    int expected = 1;
    return atomic_compare_exchange_strong(&self->interrupted, &expected, 0);
}

// The monitors that this thread holds, the last entered last, so that an
// exit or a reentry finds its node without the table. An object locked
// with more held than this has no entry and is found in the table. A held
// object stays (its node pins it) and its node stays (it has an owner).
#define HELD_MONITORS 16
typedef struct {
    void *obj;
    monitor_node_t *node;
} held_monitor_t;
static _Thread_local held_monitor_t held_monitors[HELD_MONITORS];
static _Thread_local int held_count;

static monitor_node_t *held_node(const void *obj) {
    for (int i = held_count - 1; i >= 0; i--) {
        if (held_monitors[i].obj == obj) {
            return held_monitors[i].node;
        }
    }
    return NULL;
}

static void hold(void *obj, monitor_node_t *n) {
    if (held_count < HELD_MONITORS) {
        held_monitors[held_count++] = (held_monitor_t){obj, n};
    }
}

// Bytecode may exit monitors in another order than it entered them.
static void unhold(const void *obj) {
    for (int i = held_count - 1; i >= 0; i--) {
        if (held_monitors[i].obj == obj) {
            for (int j = i + 1; j < held_count; j++) {
                held_monitors[j - 1] = held_monitors[j];
            }
            held_count--;
            return;
        }
    }
}

// Caller holds n->mu and is not the owner. Returns owning the monitor.
static void monitor_acquire(monitor_node_t *n, void *self, int depth) {
    while (atomic_load(&n->owner)) {
        pthread_cond_wait(&n->entry, &n->mu);
    }
    atomic_store(&n->owner, self);
    n->depth = depth;
}

// Caller holds n->mu and is the owner.
static void monitor_release(monitor_node_t *n) {
    n->depth = 0;
    atomic_store(&n->owner, NULL);
    pthread_cond_signal(&n->entry);
}

static void set_wanted_monitor(spacebound_thread_obj_t *self, monitor_node_t *n) {
    pthread_mutex_lock(&self->sleep_mu);
    self->wanted_monitor = n;
    pthread_mutex_unlock(&self->sleep_mu);
}

// The owner of the monitor that a thread waits to enter, or NULL.
void *spacebound_management_monitor_holder(void *thread) {
    spacebound_thread_obj_t *t = thread;
    pthread_mutex_lock(&t->sleep_mu);
    void *owner = t->wanted_monitor ? atomic_load(&t->wanted_monitor->owner) : NULL;
    pthread_mutex_unlock(&t->sleep_mu);
    return owner == t ? NULL : owner;
}

// What a thread waits for: the object whose monitor it waits to enter, whose
// `wait` it called, or the thread whose end it waits for. NULL if nothing.
void *spacebound_management_monitor_awaited(void *thread) {
    spacebound_thread_obj_t *t = thread;
    pthread_mutex_lock(&t->sleep_mu);
    monitor_node_t *n = t->wanted_monitor ? t->wanted_monitor : t->waiting_monitor;
    void *obj = n ? n->obj : t->joining;
    pthread_mutex_unlock(&t->sleep_mu);
    return obj;
}

// The object with this number of those that a thread has locked, or NULL.
void *spacebound_management_monitor_of(void *thread, int index) {
    void *obj = NULL;
    for (size_t k = 0; k < MONITOR_SEGMENTS && !obj; k++) {
        monitor_segment_t *segment = &monitor_segments[k];
        pthread_mutex_lock(&segment->mu);
        for (size_t i = 0; i < segment->buckets && !obj; i++) {
            for (monitor_node_t *n = segment->table[i]; n && !obj; n = n->next) {
                if (atomic_load(&n->owner) == thread && index-- == 0) {
                    obj = n->obj;
                }
            }
        }
        pthread_mutex_unlock(&segment->mu);
    }
    return obj;
}

int64_t spacebound_management_waits(void *thread, int to_lock) {
    spacebound_thread_obj_t *t = thread;
    return atomic_load(to_lock ? &t->blocked_count : &t->waited_count);
}

void spacebound_monitor_enter(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    monitor_node_t *n = held_node(obj);
    if (n) {
        n->depth++;
        return;
    }
    n = spacebound_monitor_for(obj);
    void *self = spacebound_thread_self();
    if (atomic_load(&n->owner) == self) {
        n->depth++;
        return;
    }
    pthread_mutex_lock(&n->mu);
    if (!atomic_load(&n->owner)) {
        monitor_acquire(n, self, 1);
        pthread_mutex_unlock(&n->mu);
        hold(obj, n);
        return;
    }
    n->users++;
    pthread_mutex_unlock(&n->mu);
    begin_waiting(self, WAITS_FOR_MONITOR);
    set_wanted_monitor(self, n);
    sb_gc_enter_safe();
    pthread_mutex_lock(&n->mu);
    monitor_acquire(n, self, 1);
    pthread_mutex_unlock(&n->mu);
    sb_gc_leave_safe();
    set_wanted_monitor(self, NULL);
    atomic_store(&((spacebound_thread_obj_t *)self)->waits, RUNS);
    n->users--; // not before leaving: a collection may be reading it
    hold(obj, n);
}

int spacebound_thread_holds_lock(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return held_node(obj) || atomic_load(&spacebound_monitor_for(obj)->owner) == spacebound_thread_self();
}

// The node if this thread owns the monitor of `obj`. Otherwise throws and
// returns NULL. Only the owner stores its own identity, so no lock.
static monitor_node_t *monitor_owned(void *obj, const char *message) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    monitor_node_t *n = held_node(obj);
    if (n) {
        return n;
    }
    n = spacebound_monitor_for(obj);
    if (atomic_load(&n->owner) != (void *)spacebound_thread_self()) {
        spacebound_throw_builtin("java/lang/IllegalMonitorStateException", message);
        return NULL;
    }
    return n;
}

void spacebound_monitor_exit(void *obj) {
    monitor_node_t *n = monitor_owned(obj, NULL);
    if (!n || --n->depth > 0) {
        return;
    }
    unhold(obj);
    pthread_mutex_lock(&n->mu);
    monitor_release(n);
    pthread_mutex_unlock(&n->mu);
}

void spacebound_monitor_wait(void *obj, long long millis, int nanos) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (millis < 0 || nanos < 0 || nanos > 999999) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "timeout value is negative");
        return;
    }
    monitor_node_t *n = monitor_owned(obj, "current thread is not owner");
    if (!n) {
        return;
    }
    spacebound_thread_obj_t *self = spacebound_thread_self();
    int timed = millis != 0 || nanos != 0;
    struct timespec deadline = deadline_after(millis, nanos);
    monitor_waiter_t waiter = {.notified = 0, .next = NULL};
    pthread_cond_init(&waiter.cond, NULL);

    begin_waiting(self, timed ? WAITS_WITH_LIMIT : WAITS);
    sb_gc_enter_safe();
    pthread_mutex_lock(&self->sleep_mu);
    self->waiting_monitor = n;
    self->waiter = &waiter;
    pthread_mutex_unlock(&self->sleep_mu);

    pthread_mutex_lock(&n->mu);
    int depth = n->depth;
    n->users++;
    monitor_waiter_t **tail = &n->waiters;
    while (*tail) {
        tail = &(*tail)->next;
    }
    *tail = &waiter;
    monitor_release(n);
    while (!waiter.notified && !atomic_load(&self->interrupted)) {
        if (!timed) {
            pthread_cond_wait(&waiter.cond, &n->mu);
        } else if (pthread_cond_timedwait(&waiter.cond, &n->mu, &deadline) == ETIMEDOUT) {
            break;
        }
    }
    if (!waiter.notified) {
        for (monitor_waiter_t **link = &n->waiters; *link; link = &(*link)->next) {
            if (*link == &waiter) {
                *link = waiter.next;
                break;
            }
        }
    }
    atomic_store(&self->waits, WAITS_FOR_MONITOR);
    monitor_acquire(n, self, depth);
    atomic_store(&self->waits, RUNS);
    pthread_mutex_unlock(&n->mu);

    pthread_mutex_lock(&self->sleep_mu);
    self->waiting_monitor = NULL;
    self->waiter = NULL;
    pthread_mutex_unlock(&self->sleep_mu);
    sb_gc_leave_safe();
    n->users--;
    pthread_cond_destroy(&waiter.cond);
    // A notified thread keeps a late interrupt pending, so the notify is
    // never lost with the exception.
    if (!waiter.notified && take_interrupt(self)) {
        spacebound_throw_builtin("java/lang/InterruptedException", NULL);
    }
}

void spacebound_monitor_notify(void *obj, int all) {
    monitor_node_t *n = monitor_owned(obj, "current thread is not owner");
    if (!n) {
        return;
    }
    pthread_mutex_lock(&n->mu);
    while (n->waiters) {
        monitor_waiter_t *w = n->waiters;
        n->waiters = w->next;
        w->notified = 1;
        pthread_cond_signal(&w->cond);
        if (!all) {
            break;
        }
    }
    pthread_mutex_unlock(&n->mu);
}

// Native methods of FileInputStream, FileOutputStream and FileDescriptor. `fd`
// is the number field of the FileDescriptor; -1 means closed.

int spacebound_decode_ascii(void *access, void *bytes, int from, void *chars, int to, int count) {
    (void)access;
    int8_t *in = (int8_t *)ARRAY_DATA(bytes) + from;
    uint16_t *out = (uint16_t *)ARRAY_DATA(chars) + to;
    int i = 0;
    for (; i < count && in[i] >= 0; i++) {
        out[i] = in[i];
    }
    return i;
}

// How many characters at the start take one byte in modified UTF-8.
int spacebound_count_nonzero_ascii(void *access, void *text) {
    (void)access;
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    int length = string_length(text);
    int i = 0;
    while (i < length && (unsigned)(string_unit_at(text, i) - 1) < 0x7f) {
        i++;
    }
    return i;
}

// How many bytes at the start are not negative.
int spacebound_count_positives(void *access, void *bytes, int from, int count) {
    (void)access;
    int8_t *in = (int8_t *)ARRAY_DATA(bytes) + from;
    int i = 0;
    while (i < count && in[i] >= 0) {
        i++;
    }
    return i;
}

// A character of the two bytes of a UTF-16 string, in the order of the targets.
int spacebound_utf16_get_char(void *access, void *bytes, int index) {
    (void)access;
    uint16_t c;
    memcpy(&c, (int8_t *)ARRAY_DATA(bytes) + (size_t)index * 2, sizeof(c));
    return c;
}

void spacebound_utf16_put_char(void *access, void *bytes, int index, int value) {
    (void)access;
    uint16_t c = (uint16_t)value;
    memcpy((int8_t *)ARRAY_DATA(bytes) + (size_t)index * 2, &c, sizeof(c));
}

int spacebound_encode_ascii(void *access, void *chars, int from, void *bytes, int to, int count) {
    (void)access;
    uint16_t *in = (uint16_t *)ARRAY_DATA(chars) + from;
    int8_t *out = (int8_t *)ARRAY_DATA(bytes) + to;
    int i = 0;
    for (; i < count && in[i] < 0x80; i++) {
        out[i] = in[i];
    }
    return i;
}

void spacebound_inflate_bytes(void *access, void *bytes, int from, void *chars, int to, int count) {
    (void)access;
    int8_t *in = (int8_t *)ARRAY_DATA(bytes) + from;
    uint16_t *out = (uint16_t *)ARRAY_DATA(chars) + to;
    for (int i = 0; i < count; i++) {
        out[i] = in[i] & 0xff;
    }
}

// ScopedMemoryAccess and Unsafe on arrays of numbers and, with a NULL array, on
// memory outside the heap. Offsets count bytes as on the JVM, from the base
// that Unsafe.arrayBaseOffset gives here.

#define MEMORY_BASE ((long long)sizeof(array_header_t))

static uint8_t *memory_at(void *array, long long offset) {
    if (!array) {
        return (uint8_t *)(intptr_t)offset;
    }
    const char *name = (*(spacebound_class_t **)array)->name;
    if (name[0] != '[' || !primitive_width(name[1])) {
        fprintf(stderr, "spacebound: buffer access to %s is not supported\n", name);
        abort();
    }
    return (uint8_t *)ARRAY_DATA(array) + (offset - MEMORY_BASE);
}

void spacebound_memory_copy(void *access, void *from_session, void *to_session, void *from, long long from_offset,
    void *to, long long to_offset, long long bytes) {
    (void)access;
    (void)from_session;
    (void)to_session;
    memmove(memory_at(to, to_offset), memory_at(from, from_offset), (size_t)bytes);
}

// The same with the bytes of each `size` in reverse order.
void spacebound_memory_copy_swapped(void *access, void *from_session, void *to_session, void *from,
    long long from_offset, void *to, long long to_offset, long long bytes, long long size) {
    uint8_t part[4096];
    // A copy within one array that starts later must run from the end.
    int backward = from == to && from_offset < to_offset;
    for (long long done = 0; done < bytes; done += (long long)sizeof(part)) {
        long long count = bytes - done < (long long)sizeof(part) ? bytes - done : (long long)sizeof(part);
        long long at = backward ? bytes - done - count : done;
        spacebound_memory_copy(access, from_session, to_session, from, from_offset + at, NULL, (intptr_t)part, count);
        for (long long i = 0; i + size <= count; i += size) {
            for (long long j = 0; j < size / 2; j++) {
                uint8_t swap = part[i + j];
                part[i + j] = part[i + size - 1 - j];
                part[i + size - 1 - j] = swap;
            }
        }
        spacebound_memory_copy(access, to_session, from_session, NULL, (intptr_t)part, to, to_offset + at, count);
    }
}

// The first element that differs, or the complement of how many the caller
// still has to compare, which are none.
int spacebound_memory_mismatch(void *access, void *a_session, void *b_session, void *a, long long a_offset,
    void *b, long long b_offset, int length, int log2_scale) {
    (void)access;
    (void)a_session;
    (void)b_session;
    const uint8_t *left = memory_at(a, a_offset);
    const uint8_t *right = memory_at(b, b_offset);
    long long bytes = (long long)length << log2_scale;
    long long i = 0;
    while (i + 256 <= bytes && memcmp(left + i, right + i, 256) == 0) {
        i += 256;
    }
    while (i < bytes && left[i] == right[i]) {
        i++;
    }
    return i < bytes ? (int)(i >> log2_scale) : ~0;
}

static uint64_t memory_get(void *array, long long offset, int big_endian, int bytes) {
    uint64_t value = 0;
    const uint8_t *raw = memory_at(array, offset);
    for (int i = 0; i < bytes; i++) {
        value = value << 8 | raw[big_endian ? i : bytes - 1 - i];
    }
    return value;
}

static void memory_put(void *array, long long offset, uint64_t value, int big_endian, int bytes) {
    uint8_t *raw = memory_at(array, offset);
    for (int i = 0; i < bytes; i++) {
        raw[big_endian ? bytes - 1 - i : i] = (uint8_t)(value >> (8 * i));
    }
}

// Numbers in the order of the machine, which has the lowest byte first.
int spacebound_memory_get_short(void *access, void *session, void *array, long long offset, int big_endian) {
    (void)access;
    (void)session;
    return (int16_t)memory_get(array, offset, big_endian, 2);
}

int spacebound_memory_get_char(void *access, void *session, void *array, long long offset, int big_endian) {
    (void)access;
    (void)session;
    return (uint16_t)memory_get(array, offset, big_endian, 2);
}

int spacebound_memory_get_int(void *access, void *session, void *array, long long offset, int big_endian) {
    (void)access;
    (void)session;
    return (int32_t)memory_get(array, offset, big_endian, 4);
}

long long spacebound_memory_get_long(
    void *access, void *session, void *array, long long offset, int big_endian) {
    (void)access;
    (void)session;
    return (long long)memory_get(array, offset, big_endian, 8);
}

void spacebound_memory_put_short(
    void *access, void *session, void *array, long long offset, int value, int big_endian) {
    (void)access;
    (void)session;
    memory_put(array, offset, (uint64_t)value, big_endian, 2);
}

void spacebound_memory_put_int(
    void *access, void *session, void *array, long long offset, int value, int big_endian) {
    (void)access;
    (void)session;
    memory_put(array, offset, (uint64_t)value, big_endian, 4);
}

void spacebound_memory_put_long(
    void *access, void *session, void *array, long long offset, long long value, int big_endian) {
    (void)access;
    (void)session;
    memory_put(array, offset, (uint64_t)value, big_endian, 8);
}

// The native methods of Unsafe. The JDK checks the arguments first. An address
// outside the heap is an offset from no object.

long long spacebound_unsafe_allocate(void *access, long long bytes) {
    (void)access;
    return (long long)(intptr_t)malloc((size_t)bytes);
}

long long spacebound_unsafe_reallocate(void *access, long long address, long long bytes) {
    (void)access;
    return (long long)(intptr_t)realloc((void *)(intptr_t)address, (size_t)bytes);
}

void spacebound_unsafe_free(void *access, long long address) {
    (void)access;
    free((void *)(intptr_t)address);
}

void spacebound_unsafe_set_memory(void *access, void *object, long long offset, long long bytes, int value) {
    (void)access;
    memset(memory_at(object, offset), value, (size_t)bytes);
}

void spacebound_bits_set_memory(long long address, long long bytes, int value) {
    spacebound_unsafe_set_memory(NULL, NULL, address, bytes, value);
}

int spacebound_unsafe_get_byte(void *access, long long address) {
    (void)access;
    return *(const int8_t *)(intptr_t)address;
}

void spacebound_unsafe_set_bytes(void *access, long long address, long long bytes, int value) {
    spacebound_unsafe_set_memory(access, NULL, address, bytes, value);
}

void spacebound_unsafe_put_byte(void *access, long long address, int value) {
    (void)access;
    *(int8_t *)(intptr_t)address = (int8_t)value;
}

void spacebound_unsafe_copy_memory(
    void *access, void *from, long long from_offset, void *to, long long to_offset, long long bytes) {
    spacebound_memory_copy(access, NULL, NULL, from, from_offset, to, to_offset, bytes);
}

void spacebound_unsafe_copy_swapped(void *access, void *from, long long from_offset, void *to, long long to_offset,
    long long bytes, long long size) {
    spacebound_memory_copy_swapped(access, NULL, NULL, from, from_offset, to, to_offset, bytes, size);
}

int spacebound_unsafe_array_scale(void *array_class) {
    spacebound_class_t *cls = array_class;
    if (!cls) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (cls->name[0] != '[') {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", cls->name);
        return 0;
    }
    int width = primitive_width(cls->name[1]);
    return width ? width : (int)sizeof(void *);
}

int spacebound_unsafe_should_be_initialized(void *access, void *cls) {
    // It may say yes for any class.
    (void)access;
    (void)cls;
    return 1;
}

void spacebound_unsafe_initialize(void *access, void *cls) {
    (void)access;
    initialize_class(cls);
}

void *spacebound_unsafe_allocate_instance(void *access, void *cls) {
    (void)access;
    return spacebound_instance_without_constructor(NULL, cls, 0);
}

void spacebound_unsafe_throw(void *access, void *throwable) {
    (void)access;
    spacebound_throw_obj(throwable);
}

void spacebound_unsafe_unpark(void *access, void *thread) {
    (void)access;
    spacebound_unpark(thread);
}

int spacebound_unsafe_load_average(void *access, void *into, int count) {
    (void)access;
    return getloadavg((double *)ARRAY_DATA(into), count);
}

int spacebound_unsafe_page_size(void *access) {
    (void)access;
    return (int)sysconf(_SC_PAGESIZE);
}

// Random numbers of the system for java.security.SecureRandom.
void spacebound_secure_random_fill(void *bytes) {
    if (!bytes) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    char *data = ARRAY_DATA(bytes);
    size_t left = (size_t)((array_header_t *)bytes)->length;
    while (left > 0) {
        // It gives at most 256 bytes at a time.
        size_t part = left < 256 ? left : 256;
        if (spacebound_random_fill(data, part) != 0) {
            fprintf(stderr, "spacebound: no random numbers from the system\n");
            abort();
        }
        data += part;
        left -= part;
    }
}

void *spacebound_static_property(const char *name) {
    return spacebound_system_get_property0(sb_string_of(name));
}


// jdk.internal.util.ByteArray: big-endian numbers in a byte[].

#define BYTES_OFFSET MEMORY_BASE

static int check_bytes(void *bytes, int index, int width) {
    if (!bytes) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    int length = ((array_header_t *)bytes)->length;
    if (index < 0 || index > length - width) {
        char text[96];
        snprintf(text, sizeof(text), "Index %d out of bounds for length %d", index, length - width + 1);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", text);
        return 0;
    }
    return 1;
}

int spacebound_bytes_get_short(void *bytes, int index) {
    return check_bytes(bytes, index, 2) ? (int16_t)memory_get(bytes, BYTES_OFFSET + index, 1, 2) : 0;
}

int spacebound_bytes_get_char(void *bytes, int index) {
    return check_bytes(bytes, index, 2) ? (uint16_t)memory_get(bytes, BYTES_OFFSET + index, 1, 2) : 0;
}

int spacebound_bytes_get_int(void *bytes, int index) {
    return check_bytes(bytes, index, 4) ? (int32_t)memory_get(bytes, BYTES_OFFSET + index, 1, 4) : 0;
}

long long spacebound_bytes_get_long(void *bytes, int index) {
    return check_bytes(bytes, index, 8) ? (long long)memory_get(bytes, BYTES_OFFSET + index, 1, 8) : 0;
}

static void bytes_put(void *bytes, int index, uint64_t value, int width) {
    if (check_bytes(bytes, index, width)) {
        memory_put(bytes, BYTES_OFFSET + index, value, 1, width);
    }
}

void spacebound_bytes_put_short(void *bytes, int index, int value) {
    bytes_put(bytes, index, (uint64_t)value, 2);
}

void spacebound_bytes_put_int(void *bytes, int index, int value) {
    bytes_put(bytes, index, (uint64_t)value, 4);
}

void spacebound_bytes_put_long(void *bytes, int index, long long value) {
    bytes_put(bytes, index, (uint64_t)value, 8);
}

void spacebound_bytes_put_float(void *bytes, int index, int bits) {
    bytes_put(bytes, index, (uint64_t)canonical_float_bits(bits), 4);
}

void spacebound_bytes_put_double(void *bytes, int index, long long bits) {
    bytes_put(bytes, index, (uint64_t)canonical_double_bits(bits), 8);
}

// The kind of a VarHandle is the letter of the type, L for any reference, plus
// what the handle leads to.
enum { HANDLE_ARRAY = 256, HANDLE_STATIC = 512, HANDLE_VIEW = 1024, HANDLE_LOWEST_FIRST = 2048, HANDLE_BUFFER = 4096 };

// ArraysSupport.mismatch(byte[], byte[], int): the first index that differs
// below `length`, or -1.
int spacebound_bytes_mismatch(void *a, void *b, int length) {
    if (!a || !b) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    const int8_t *left = (const int8_t *)ARRAY_DATA(a);
    const int8_t *right = (const int8_t *)ARRAY_DATA(b);
    for (int i = 0; i < length; i++) {
        if (left[i] != right[i]) {
            return i;
        }
    }
    return -1;
}

void *spacebound_file_encoding(void) {
    return LITERAL("UTF-8");
}

// Date.toString() of now, which Properties.store writes as a comment.
void *spacebound_formatted_timestamp(void) {
    static const char *const days[] = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
    static const char *const months[] = {
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
    time_t now = time(NULL);
    struct tm at;
    localtime_r(&now, &at);
    char zone[32];
    if (strftime(zone, sizeof(zone), "%Z", &at) == 0) {
        zone[0] = '\0';
    }
    char text[128];
    snprintf(text, sizeof(text), "%s %s %02d %02d:%02d:%02d %s %d", days[at.tm_wday], months[at.tm_mon],
        at.tm_mday, at.tm_hour, at.tm_min, at.tm_sec, zone, at.tm_year + 1900);
    return sb_new_text(text, (int)strlen(text));
}

void *spacebound_property_of(void *properties, void *key) {
    (void)properties;
    return spacebound_system_property(key);
}

void *spacebound_property_of_set(void *properties, void *key, void *value) {
    (void)properties;
    return spacebound_system_set_property(key, value);
}

// Time zones and calendars.

void *spacebound_no_adapter(void *provider, void *locale) {
    (void)provider;
    (void)locale;
    return NULL;
}

void *spacebound_no_calendar_provider(void *adapter) {
    (void)adapter;
    return NULL;
}

// The name of the machine's time zone, or null. As in the JDK, TZ comes first
// and then the link /etc/localtime.
void *spacebound_zone_system_id(void *java_home) {
    (void)java_home;
    const char *zone = getenv("TZ");
    char link[1024];
    if (zone && zone[0] == ':') {
        zone++;
    }
    if (!zone || !zone[0] || strcmp(zone, "localtime") == 0) {
        ssize_t length = readlink("/etc/localtime", link, sizeof(link) - 1);
        if (length < 0) {
            return NULL;
        }
        link[length] = 0;
        zone = strstr(link, "zoneinfo/");
        if (!zone) {
            return NULL;
        }
        zone += strlen("zoneinfo/");
    }
#ifdef __linux__
    if (strncmp(zone, "posix/", 6) == 0) {
        zone += 6;
    }
#endif
    return spacebound_new_string(zone, (int)strlen(zone));
}

void *spacebound_zone_offset_id(void) {
    time_t now = time(NULL);
    struct tm local;
    localtime_r(&now, &local);
    // The standard offset, without daylight saving time.
    long offset = local.tm_gmtoff - (local.tm_isdst > 0 ? 3600 : 0);
    char id[16] = "GMT";
    if (offset) {
        long size = offset < 0 ? -offset : offset;
        snprintf(id, sizeof(id), "GMT%c%02d:%02d", offset < 0 ? '-' : '+', (int)(size / 3600 % 100),
            (int)(size % 3600 / 60));
    }
    return spacebound_new_string(id, (int)strlen(id));
}

static int has_word(const char *words, const string_t *word) {
    size_t length = (size_t)sb_string_utf8_length(word);
    for (const char *at = words; (at = strstr(at, sb_string_utf8(word))); at++) {
        if ((at == words || at[-1] == ' ') && at[length] == ' ') {
            return 1;
        }
    }
    return 0;
}

// The nanoseconds since a second of the epoch.
long long spacebound_time_since(long long second) {
    struct timespec now;
    clock_gettime(CLOCK_REALTIME, &now);
    return ((long long)now.tv_sec - second) * 1000000000LL + now.tv_nsec;
}

// Names of dates and time zones are in runtime/java/sun/util/resources.
void spacebound_no_locale_texts(void *locale) {
    string_t *name = spacebound_locale_to_string(locale);
    fprintf(stderr, "spacebound: texts of locale %.*s are not supported\n", (int)sb_string_utf8_length(name), (const char *)sb_string_utf8(name));
    abort();
}

static int week_data(void *locale, int minimal) {
    string_t *country = spacebound_locale_get_country(locale);
    if (!sb_string_utf8_length(country)) {
        return 1;
    }
    for (size_t i = 0; i < sizeof(sb_week_data) / sizeof(sb_week_data[0]); i++) {
        if (has_word(sb_week_data[i].countries, country)) {
            return minimal ? sb_week_data[i].minimal : sb_week_data[i].first;
        }
    }
    return minimal ? 1 : 2;
}

int spacebound_week_first_day(void *locale) {
    return week_data(locale, 0);
}

int spacebound_week_minimal_days(void *locale) {
    return week_data(locale, 1);
}

int spacebound_locale_has_extensions(void *locale) {
    (void)locale;
    return 0;
}

void *spacebound_locale_unicode_type(void *locale, void *key) {
    (void)locale;
    (void)key;
    return NULL;
}

void *spacebound_no_class(void *name) {
    (void)name;
    return NULL;
}

void *spacebound_zone_provider(void *provider_class) {
    (void)provider_class;
    spacebound_trap_unimplemented_jdk("java.time.zone.DefaultZoneRulesProvider");
    return NULL;
}

void *spacebound_no_loader(void) {
    return NULL;
}

void *spacebound_no_service_loader(void *service, void *loader) {
    (void)service;
    (void)loader;
    return NULL;
}

static void throw_parse_range(string_t *text, int at) {
    size_t size = (size_t)sb_string_utf8_length(text) + 48;
    char *message = malloc(size);
    if (!message) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    snprintf(message, size, "Error at index %d in: \"%s\"", at, sb_string_utf8(text));
    spacebound_throw_builtin("java/lang/NumberFormatException", message);
    free(message);
}

// Long.parseLong(CharSequence, int, int, int)
long long spacebound_long_parse_range(void *chars, int from, int to, int radix) {
    if (!chars) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    void *text = spacebound_cs_tostring(chars);
    if (spacebound_pending) {
        return 0;
    }
    int whole = spacebound_string_length(text);
    if (from < 0 || from > to || to > whole) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", from, to, whole);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    if (radix < 2 || radix > 36) {
        return spacebound_integer_parse_radix(text, radix);
    }
    if (from == to) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "");
        return 0;
    }
    text = spacebound_string_substring(text, from, to);
    int length = to - from;
    int first = spacebound_string_charat(text, 0);
    int at = first == '-' || first == '+' ? 1 : 0;
    long long limit = first == '-' ? INT64_MIN : -INT64_MAX;
    long long value = 0;
    if (at == length) {
        throw_parse_range(text, at);
        return 0;
    }
    for (; at < length; at++) {
        int digit = spacebound_character_digit(spacebound_string_charat(text, at), radix);
        if (digit < 0 || value < limit / radix || value * radix < limit + digit) {
            throw_parse_range(text, at);
            return 0;
        }
        value = value * radix - digit;
    }
    return first == '-' ? value : -value;
}

// java.util.UUID

void *spacebound_uuid_text(void *access, long long low, long long high) {
    (void)access;
    char text[37];
    unsigned long long h = (unsigned long long)high;
    unsigned long long l = (unsigned long long)low;
    snprintf(text, sizeof(text), "%08llx-%04llx-%04llx-%04llx-%012llx", h >> 32, h >> 16 & 0xffff, h & 0xffff,
        l >> 48, l & 0xffffffffffffull);
    return sb_new_text(text, 36);
}

void *spacebound_no_digest(void *algorithm) {
    (void)algorithm;
    return NULL;
}

static void md5_block(uint32_t state[4], const uint8_t *block) {
    static const uint8_t shifts[4][4] = {{7, 12, 17, 22}, {5, 9, 14, 20}, {4, 11, 16, 23}, {6, 10, 15, 21}};
    uint32_t words[16];
    for (int i = 0; i < 16; i++) {
        words[i] = block[4 * i] | (uint32_t)block[4 * i + 1] << 8 | (uint32_t)block[4 * i + 2] << 16
            | (uint32_t)block[4 * i + 3] << 24;
    }
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
    for (int i = 0; i < 64; i++) {
        uint32_t mix;
        int word;
        switch (i / 16) {
        case 0: mix = (b & c) | (~b & d); word = i; break;
        case 1: mix = (d & b) | (~d & c); word = (5 * i + 1) % 16; break;
        case 2: mix = b ^ c ^ d; word = (3 * i + 5) % 16; break;
        default: mix = c ^ (b | ~d); word = 7 * i % 16; break;
        }
        uint32_t sine = (uint32_t)(long long)floor(fabs(sin((double)(i + 1))) * 4294967296.0);
        uint32_t sum = a + mix + sine + words[word];
        int shift = shifts[i / 16][i % 4];
        a = d;
        d = c;
        c = b;
        b += sum << shift | sum >> (32 - shift);
    }
    state[0] += a;
    state[1] += b;
    state[2] += c;
    state[3] += d;
}

// The MD5 digest of a byte[], which UUID.nameUUIDFromBytes uses.
void *spacebound_md5(void *digest, void *bytes) {
    (void)digest;
    if (!bytes) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    int length = ((array_header_t *)bytes)->length;
    void *result = spacebound_new_primitive_array('B', 16);
    if (spacebound_pending) {
        return NULL;
    }
    uint32_t state[4] = {0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476};
    const int8_t *slots = (const int8_t *)ARRAY_DATA(bytes);
    uint8_t block[64];
    int used = 0;
    // The text, the byte 0x80, zeros, and the length in bits.
    long long padded = ((long long)length + 8) / 64 * 64 + 64;
    for (long long i = 0; i < padded; i++) {
        uint8_t byte = 0;
        if (i < length) {
            byte = (uint8_t)slots[i];
        } else if (i == length) {
            byte = 0x80;
        } else if (i >= padded - 8) {
            byte = (uint8_t)((unsigned long long)length * 8 >> 8 * (i - (padded - 8)));
        }
        block[used++] = byte;
        if (used == 64) {
            md5_block(state, block);
            used = 0;
        }
    }
    int8_t *out = (int8_t *)ARRAY_DATA(result);
    for (int i = 0; i < 16; i++) {
        out[i] = (int8_t)(state[i / 4] >> 8 * (i % 4));
    }
    return result;
}

// URLConnection.guessContentTypeFromName: the types in the JDK's
// sun/net/www/content-types.properties, sorted by file extension.
static const char *const content_types[][2] = {
    {".7z", "application/x-7z-compressed"},
    {".a", "application/octet-stream"},
    {".aac", "audio/aac"},
    {".adoc", "text/plain"},
    {".ai", "application/postscript"},
    {".aif", "audio/x-aiff"},
    {".aifc", "audio/x-aiff"},
    {".aiff", "audio/x-aiff"},
    {".arc", "application/octet-stream"},
    {".au", "audio/basic"},
    {".avi", "application/x-troff-msvideo"},
    {".bcpio", "application/x-bcpio"},
    {".bin", "application/octet-stream"},
    {".bmp", "image/bmp"},
    {".bz2", "application/bz2"},
    {".c", "text/plain"},
    {".c++", "text/plain"},
    {".cc", "text/plain"},
    {".cdf", "application/x-netcdf"},
    {".cpio", "application/x-cpio"},
    {".css", "text/css"},
    {".csv", "text/csv"},
    {".doc", "application/msword"},
    {".docx", "application/vnd.openxmlformats-officedocument.wordprocessingml.document"},
    {".dump", "application/octet-stream"},
    {".dvi", "application/x-dvi"},
    {".el", "text/plain"},
    {".eps", "application/postscript"},
    {".etx", "text/x-setext"},
    {".exe", "application/octet-stream"},
    {".flac", "audio/flac"},
    {".fpix", "image/vnd.fpx"},
    {".fpx", "image/vnd.fpx"},
    {".gif", "image/gif"},
    {".gtar", "application/x-gtar"},
    {".gz", "application/gzip"},
    {".h", "text/plain"},
    {".hdf", "application/x-hdf"},
    {".hqx", "application/octet-stream"},
    {".htm", "text/html"},
    {".html", "text/html"},
    {".ief", "image/ief"},
    {".jar", "application/java-archive"},
    {".java", "text/plain"},
    {".jfif", "image/jpeg"},
    {".jfif-tbnl", "image/jpeg"},
    {".jpe", "image/jpeg"},
    {".jpeg", "image/jpeg"},
    {".jpg", "image/jpeg"},
    {".js", "text/javascript"},
    {".json", "application/json"},
    {".latex", "application/x-latex"},
    {".m4a", "audio/mp4"},
    {".m4v", "video/mp4"},
    {".man", "application/x-troff-man"},
    {".markdown", "text/markdown"},
    {".md", "text/markdown"},
    {".me", "application/x-troff-me"},
    {".mime", "message/rfc822"},
    {".mov", "video/quicktime"},
    {".movie", "video/x-sgi-movie"},
    {".mp2", "audio/mpeg"},
    {".mp3", "audio/mpeg"},
    {".mp4", "video/mp4"},
    {".mpe", "video/mpeg"},
    {".mpeg", "video/mpeg"},
    {".mpg", "video/mpeg"},
    {".ms", "application/x-troff-ms"},
    {".mv", "video/x-sgi-movie"},
    {".nc", "application/x-netcdf"},
    {".o", "application/octet-stream"},
    {".oda", "application/oda"},
    {".odp", "application/vnd.oasis.opendocument.presentation"},
    {".ods", "application/vnd.oasis.opendocument.spreadsheet"},
    {".odt", "application/vnd.oasis.opendocument.text"},
    {".oga", "audio/ogg"},
    {".ogg", "audio/ogg"},
    {".ogv", "video/ogg"},
    {".opus", "audio/ogg"},
    {".pbm", "image/x-portable-bitmap"},
    {".pdf", "application/pdf"},
    {".pgm", "image/x-portable-graymap"},
    {".php", "text/plain"},
    {".pl", "text/plain"},
    {".png", "image/png"},
    {".pnm", "image/x-portable-anymap"},
    {".ppm", "image/x-portable-pixmap"},
    {".ppt", "application/vnd.ms-powerpoint"},
    {".pptx", "application/vnd.openxmlformats-officedocument.presentationml.presentation"},
    {".ps", "application/postscript"},
    {".py", "text/plain"},
    {".qt", "video/quicktime"},
    {".rar", "application/vnd.rar"},
    {".ras", "image/x-cmu-rast"},
    {".rgb", "image/x-rgb"},
    {".roff", "application/x-troff"},
    {".rtf", "application/rtf"},
    {".saveme", "application/octet-stream"},
    {".sh", "application/x-shar"},
    {".shar", "application/x-shar"},
    {".snd", "audio/basic"},
    {".spx", "audio/ogg"},
    {".src", "application/x-wais-source"},
    {".sv4cpio", "application/x-sv4cpio"},
    {".sv4crc", "application/x-sv4crc"},
    {".svg", "image/svg+xml"},
    {".svgz", "image/svg+xml"},
    {".t", "application/x-troff"},
    {".tar", "application/x-tar"},
    {".tex", "application/x-tex"},
    {".texi", "application/x-texinfo"},
    {".texinfo", "application/x-texinfo"},
    {".text", "text/plain"},
    {".tif", "image/tiff"},
    {".tiff", "image/tiff"},
    {".tr", "application/x-troff"},
    {".tsv", "text/tab-separated-values"},
    {".txt", "text/plain"},
    {".ustar", "application/x-ustar"},
    {".wasm", "application/wasm"},
    {".wav", "audio/x-wav"},
    {".webm", "video/webm"},
    {".webp", "image/webp"},
    {".wsrc", "application/x-wais-source"},
    {".xbm", "image/x-xbitmap"},
    {".xls", "application/vnd.ms-excel"},
    {".xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"},
    {".xml", "application/xml"},
    {".xpm", "image/x-xbitmap"},
    {".xwd", "image/x-xwindowdump"},
    {".z", "application/octet-stream"},
    {".zip", "application/zip"},
};

static int compare_content_type(const void *key, const void *entry) {
    return strcmp(key, *(const char *const *)entry);
}

static const char *content_type_of(const char *name, size_t length) {
    size_t dot = length;
    while (dot > 0 && !strchr("./?", name[dot - 1])) {
        dot--;
    }
    if (dot == 0 || name[dot - 1] != '.') {
        return NULL;
    }
    char extension[32];
    size_t size = length - (dot - 1);
    if (size >= sizeof(extension)) {
        return NULL;
    }
    for (size_t i = 0; i < size; i++) {
        extension[i] = (char)tolower((unsigned char)name[dot - 1 + i]);
    }
    extension[size] = '\0';
    size_t count = sizeof(content_types) / sizeof(content_types[0]);
    const char *const *found =
        bsearch(extension, content_types, count, sizeof(content_types[0]), compare_content_type);
    return found ? found[1] : NULL;
}

void *spacebound_content_type(void *map, void *name) {
    (void)map;
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = name;
    size_t length = (size_t)sb_string_utf8_length(s);
    size_t anchor = length;
    while (anchor > 0 && sb_string_utf8(s)[anchor - 1] != '#') {
        anchor--;
    }
    const char *type = anchor > 1 ? content_type_of(sb_string_utf8(s), anchor - 1) : NULL;
    if (!type) {
        type = content_type_of(sb_string_utf8(s), length);
    }
    return type ? sb_string_of(type) : NULL;
}

// The date in the headers of a file URL, "EEE, dd MMM yyyy HH:mm:ss 'GMT'".
// One object stands in for the JDK's date and its format.
typedef struct {
    spacebound_class_t *cls;
    long long millis;
} header_date_t;

void *spacebound_header_date_new(void) {
    header_date_t *date = sb_alloc_atomic(sizeof(header_date_t));
    date->cls = &spacebound_Object_class;
    return date;
}

void spacebound_header_date_init(void *date, long long millis) {
    ((header_date_t *)date)->millis = millis;
}

void spacebound_header_format_init(void *format, void *pattern, void *locale) {
    (void)format;
    (void)pattern;
    (void)locale;
}

void spacebound_header_format_set_zone(void *format, void *zone) {
    (void)format;
    (void)zone;
}

void *spacebound_header_zone(void *name) {
    (void)name;
    return NULL;
}

void *spacebound_header_date_format(void *format, void *date) {
    (void)format;
    static const char *const days[] = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
    static const char *const months[] = {
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
    long long millis = ((header_date_t *)date)->millis;
    time_t seconds = (time_t)(millis / 1000 - (millis % 1000 < 0));
    struct tm at;
    gmtime_r(&seconds, &at);
    char text[64];
    snprintf(text, sizeof(text), "%s, %02d %s %04d %02d:%02d:%02d GMT", days[at.tm_wday], at.tm_mday,
        months[at.tm_mon], at.tm_year + 1900, at.tm_hour, at.tm_min, at.tm_sec);
    return sb_new_text(text, (int)strlen(text));
}

void spacebound_store_fence(void *access) {
    (void)access;
    atomic_thread_fence(memory_order_release);
}

void spacebound_load_fence(void *access) {
    (void)access;
    atomic_thread_fence(memory_order_acquire);
}

int spacebound_allow_security_manager(void *access) {
    (void)access;
    return 0;
}






int spacebound_byte_compare(int a, int b) {
    return a - b;
}

void *spacebound_string_new_empty(void) {
    return sb_string_from_latin1((const uint8_t *)"", 0);
}

void *spacebound_string_new_copy(void *text) {
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return sb_string_copy(text);
}

void *spacebound_string_new_from_builder(void *builder) {
    if (!builder) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return spacebound_string_new_copy(spacebound_sb_tostring(builder));
}

typedef struct {
    spacebound_class_t *cls;
    atomic_int value;
} spacebound_atomic_int_t;

static spacebound_class_t spacebound_AtomicInteger_class = {CLASS_HEADER, "java/util/concurrent/atomic/AtomicInteger",
                                                        &spacebound_Number_class, NULL, 0};
spacebound_class_t spacebound_AtomicBoolean_class = {
    CLASS_HEADER, "java/util/concurrent/atomic/AtomicBoolean", &spacebound_Object_class, NULL, 0};
static spacebound_class_t spacebound_AtomicLong_class = {CLASS_HEADER, "java/util/concurrent/atomic/AtomicLong",
                                                      &spacebound_Number_class, NULL, 0};
static spacebound_class_t spacebound_AtomicReference_class = {
    CLASS_HEADER, "java/util/concurrent/atomic/AtomicReference", &spacebound_Object_class, NULL, 0};

void *spacebound_atomic_int_new(void) {
    void *o = spacebound_alloc(sizeof(spacebound_atomic_int_t));
    ((spacebound_atomic_int_t *)o)->cls = &spacebound_AtomicInteger_class;
    return o;
}

void spacebound_atomic_int_init(void *obj, int v) {
    spacebound_atomic_int_t *a = obj;
    atomic_store(&a->value, v);
}

int spacebound_atomic_int_get(void *obj) {
    return atomic_load(&((spacebound_atomic_int_t *)obj)->value);
}

int spacebound_atomic_int_inc(void *obj) {
    return atomic_fetch_add(&((spacebound_atomic_int_t *)obj)->value, 1) + 1;
}

int spacebound_atomic_int_cas(void *obj, int exp, int nw) {
    // Single compare-exchange: the load-then-store form loses updates when
    // two threads read the same current value before either stores.
    int expected = exp;
    return atomic_compare_exchange_strong(&((spacebound_atomic_int_t *)obj)->value, &expected, nw);
}

void spacebound_atomic_int_set(void *obj, int v) {
    atomic_store(&((spacebound_atomic_int_t *)obj)->value, v);
}

int spacebound_atomic_int_swap(void *obj, int v) {
    return atomic_exchange(&((spacebound_atomic_int_t *)obj)->value, v);
}

int spacebound_atomic_int_get_and_add(void *obj, int delta) {
    return atomic_fetch_add(&((spacebound_atomic_int_t *)obj)->value, delta);
}

int spacebound_atomic_int_add(void *obj, int delta) {
    return (int)((unsigned)spacebound_atomic_int_get_and_add(obj, delta) + (unsigned)delta);
}

int spacebound_atomic_int_dec(void *obj) {
    return spacebound_atomic_int_add(obj, -1);
}

int spacebound_atomic_int_get_and_inc(void *obj) {
    return spacebound_atomic_int_get_and_add(obj, 1);
}

int spacebound_atomic_int_get_and_dec(void *obj) {
    return spacebound_atomic_int_get_and_add(obj, -1);
}

// An AtomicBoolean is an AtomicInteger that holds 0 or 1.
void *spacebound_atomic_boolean_new(void) {
    spacebound_atomic_int_t *a = spacebound_alloc(sizeof(spacebound_atomic_int_t));
    a->cls = &spacebound_AtomicBoolean_class;
    return a;
}

void spacebound_atomic_init_zero(void *obj) {
    (void)obj;
}

void *spacebound_atomic_ref_get(void *obj);

static void *atomic_to_string(void *obj, spacebound_class_t *cls) {
    if (cls == &spacebound_AtomicBoolean_class) {
        return spacebound_string_valueof_bool(spacebound_atomic_int_get(obj));
    }
    if (cls == &spacebound_AtomicInteger_class) {
        return spacebound_string_valueof_int(spacebound_atomic_int_get(obj));
    }
    if (cls == &spacebound_AtomicReference_class) {
        void *value = spacebound_atomic_ref_get(obj);
        return value ? spacebound_default_tostring(value) : LITERAL("null");
    }
    return NULL;
}

typedef struct {
    spacebound_class_t *cls;
    atomic_llong value;
} spacebound_atomic_long_t;

void *spacebound_atomic_long_new(void) {
    void *o = spacebound_alloc(sizeof(spacebound_atomic_long_t));
    ((spacebound_atomic_long_t *)o)->cls = &spacebound_AtomicLong_class;
    return o;
}

void spacebound_atomic_long_init(void *obj, long long v) {
    atomic_store(&((spacebound_atomic_long_t *)obj)->value, v);
}

long long spacebound_atomic_long_get(void *obj) {
    return atomic_load(&((spacebound_atomic_long_t *)obj)->value);
}

long long spacebound_atomic_long_add(void *obj, long long delta) {
    return atomic_fetch_add(&((spacebound_atomic_long_t *)obj)->value, delta) + delta;
}

int spacebound_atomic_long_cas(void *obj, long long exp, long long nw) {
    long long expected = exp;
    return atomic_compare_exchange_strong(
        &((spacebound_atomic_long_t *)obj)->value, &expected, nw);
}

void spacebound_atomic_long_set(void *obj, long long v) {
    atomic_store(&((spacebound_atomic_long_t *)obj)->value, v);
}

long long spacebound_atomic_long_swap(void *obj, long long v) {
    return atomic_exchange(&((spacebound_atomic_long_t *)obj)->value, v);
}

long long spacebound_atomic_long_get_and_add(void *obj, long long delta) {
    return atomic_fetch_add(&((spacebound_atomic_long_t *)obj)->value, delta);
}

long long spacebound_atomic_long_inc(void *obj) {
    return spacebound_atomic_long_add(obj, 1);
}

long long spacebound_atomic_long_dec(void *obj) {
    return spacebound_atomic_long_add(obj, -1);
}

long long spacebound_atomic_long_get_and_inc(void *obj) {
    return spacebound_atomic_long_get_and_add(obj, 1);
}

long long spacebound_atomic_long_get_and_dec(void *obj) {
    return spacebound_atomic_long_get_and_add(obj, -1);
}

// The text of an AtomicBoolean, AtomicInteger or AtomicLong, or NULL for any
// other object.
void *spacebound_atomic_to_string(void *obj) {
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (cls == &spacebound_AtomicLong_class) {
        return spacebound_string_valueof_long(spacebound_atomic_long_get(obj));
    }
    return atomic_to_string(obj, cls);
}

typedef struct {
    spacebound_class_t *cls;
    _Atomic(void *) value;
} spacebound_atomic_ref_t;

void *spacebound_atomic_ref_new(void) {
    void *o = spacebound_alloc(sizeof(spacebound_atomic_ref_t));
    ((spacebound_atomic_ref_t *)o)->cls = &spacebound_AtomicReference_class;
    return o;
}

void spacebound_atomic_ref_init(void *obj, void *v) {
    atomic_store(&((spacebound_atomic_ref_t *)obj)->value, v);
    sb_gc_touch(obj);
}

void *spacebound_atomic_ref_get(void *obj) {
    return atomic_load(&((spacebound_atomic_ref_t *)obj)->value);
}

void *spacebound_atomic_ref_swap(void *obj, void *v) {
    void *before = atomic_exchange(&((spacebound_atomic_ref_t *)obj)->value, v);
    sb_gc_touch(obj);
    return before;
}

int spacebound_atomic_ref_cas(void *obj, void *exp, void *nw) {
    // Single compare-exchange: the load-then-store form loses updates when
    // two threads read the same current value before either stores.
    void *expected = exp;
    int done = atomic_compare_exchange_strong(&((spacebound_atomic_ref_t *)obj)->value, &expected, nw);
    if (done) {
        sb_gc_touch(obj);
    }
    return done;
}

typedef struct {
    spacebound_class_t *cls;
    int fd;
    int port;
    int client_fd;
    void *pair;
} spacebound_socket_obj_t;

static spacebound_class_t spacebound_ServerSocket_class = {CLASS_HEADER, "java/net/ServerSocket", &spacebound_Object_class, NULL, 0};
static spacebound_class_t spacebound_Socket_class = {CLASS_HEADER, "java/net/Socket", &spacebound_Object_class, NULL, 0};

static spacebound_class_t spacebound_OutputStream_class = {CLASS_HEADER, "java/io/OutputStream", &spacebound_Object_class, NULL, 0};
static spacebound_class_t spacebound_InputStream_class = {CLASS_HEADER, "java/io/InputStream", &spacebound_Object_class, NULL, 0};

void *spacebound_server_socket_new(void) {
    void *o = alloc_native(sizeof(spacebound_socket_obj_t));
    spacebound_socket_obj_t *s = o;
    s->cls = &spacebound_ServerSocket_class;
    s->fd = -1;
    s->client_fd = -1;
    return o;
}

void spacebound_server_socket_init(void *ss, int port) {
    spacebound_socket_obj_t *s = ss;
    if (port < 0 || port > 65535) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "port out of range");
        return;
    }
    s->fd = socket(AF_INET, SOCK_STREAM, 0);
    int yes = 1;
    setsockopt(s->fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    // Beta binds loopback only; a wildcard bind is future work.
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons((uint16_t)port);
    if (bind(s->fd, (struct sockaddr *)&addr, sizeof(addr)) != 0
        || listen(s->fd, 16) != 0) {
        // A failed bind must be loud: silently reporting port 0 would
        // mislead the caller into using a socket that accepts nothing.
        spacebound_throw_builtin("java/net/BindException", strerror(errno));
        close(s->fd);
        s->fd = -1;
        s->port = 0;
        return;
    }
    socklen_t len = sizeof(addr);
    getsockname(s->fd, (struct sockaddr *)&addr, &len);
    s->port = ntohs(addr.sin_port);
}

void spacebound_server_socket_timeout(void *ss, int millis) {
    (void)ss;
    (void)millis;
}

int spacebound_server_socket_local_port(void *ss) {
    return ((spacebound_socket_obj_t *)ss)->port;
}

void *spacebound_server_socket_accept(void *ss) {
    spacebound_socket_obj_t *srv = ss;
    struct sockaddr_in addr;
    socklen_t len = sizeof(addr);
    sb_gc_enter_safe();
    int cfd = accept(srv->fd, (struct sockaddr *)&addr, &len);
    sb_gc_leave_safe();
    void *sock = spacebound_socket_new();
    spacebound_socket_obj_t *s = sock;
    s->client_fd = cfd;
    s->pair = srv;
    return sock;
}

void *spacebound_socket_new(void) {
    void *o = alloc_native(sizeof(spacebound_socket_obj_t));
    spacebound_socket_obj_t *s = o;
    s->cls = &spacebound_Socket_class;
    s->fd = -1;
    s->client_fd = -1;
    return o;
}

typedef struct {
    spacebound_class_t *cls;
    int port;
    char host[256];
} spacebound_inet_addr_t;

void spacebound_inet_socket_address_init(void *addr, void *host, int port) {
    spacebound_inet_addr_t *a = addr;
    string_t *h = host;
    size_t n = h ? (size_t)(sb_string_utf8_length(h) < 0 ? 0 : sb_string_utf8_length(h)) : 0;
    if (n > sizeof(a->host) - 1) {
        n = sizeof(a->host) - 1;
    }
    if (n > 0) {
        memcpy(a->host, sb_string_utf8(h), n);
    }
    a->host[n] = '\0';
    a->port = port;
}

// Resolve a hostname to its first IPv4 address. Numeric addresses and names
// both work; only IPv4 is attempted in Beta.
static int spacebound_resolve_ipv4(const char *host, int port, struct sockaddr_in *out) {
    char service[16];
    snprintf(service, sizeof(service), "%d", port);
    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    struct addrinfo *res = NULL;
    if (getaddrinfo(host && host[0] ? host : "127.0.0.1", service, &hints, &res) != 0 || !res) {
        return -1;
    }
    memcpy(out, res->ai_addr, sizeof(*out));
    freeaddrinfo(res);
    return 0;
}

static void spacebound_socket_connect_fd(
    spacebound_socket_obj_t *s, const char *host, int port) {
    struct sockaddr_in in;
    memset(&in, 0, sizeof(in));
    if (spacebound_resolve_ipv4(host, port, &in) != 0) {
        spacebound_throw_builtin("java/net/UnknownHostException", host);
        return;
    }
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    // A refused connection must be loud: callers check isConnected, but a
    // silent unconnected socket would only surface far from the cause.
    if (connect(fd, (struct sockaddr *)&in, sizeof(in)) != 0) {
        spacebound_throw_builtin("java/net/ConnectException", strerror(errno));
        close(fd);
        return;
    }
    s->client_fd = fd;
    s->port = port;
}

void spacebound_socket_connect(void *sock, void *addr, int timeout) {
    spacebound_socket_obj_t *s = sock;
    (void)timeout; /* connect timeouts are future work; 0 waits as on the JVM */
    spacebound_inet_addr_t *a = addr;
    int port = a ? a->port : 0;
    if (port > 0 && port <= 65535) {
        spacebound_socket_connect_fd(s, a->host, port);
    }
}

void spacebound_socket_init_host(void *sock, void *host, int port) {
    spacebound_socket_obj_t *s = sock;
    string_t *h = host;
    if (port < 0 || port > 65535) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "port out of range");
        return;
    }
    size_t n = (size_t)(sb_string_utf8_length(h) < 0 ? 0 : sb_string_utf8_length(h));
    char name[256];
    if (n > sizeof(name) - 1) {
        n = sizeof(name) - 1;
    }
    memcpy(name, sb_string_utf8(h), n);
    name[n] = '\0';
    spacebound_socket_connect_fd(s, name, port);
}

int spacebound_socket_is_connected(void *sock) {
    spacebound_socket_obj_t *s = sock;
    return s && s->client_fd >= 0;
}

int spacebound_socket_remote_port(void *sock) {
    spacebound_socket_obj_t *s = sock;
    return s ? s->port : 0;
}

void spacebound_socket_close(void *sock) {
    spacebound_socket_obj_t *s = sock;
    if (s && s->client_fd >= 0) {
        close(s->client_fd);
        s->client_fd = -1;
    }
    if (s && s->fd >= 0) {
        close(s->fd);
        s->fd = -1;
    }
}

void *spacebound_socket_output_stream(void *sock) {
    void *o = spacebound_alloc(16);
    *(spacebound_class_t **)o = &spacebound_OutputStream_class;
    ((void **)((uint8_t *)o + 8))[0] = sock;
    return o;
}

void *spacebound_socket_input_stream(void *sock) {
    void *o = spacebound_alloc(16);
    *(spacebound_class_t **)o = &spacebound_InputStream_class;
    ((void **)((uint8_t *)o + 8))[0] = sock;
    return o;
}

void spacebound_output_stream_write(void *out, int b) {
    void *sock = ((void **)((uint8_t *)out + 8))[0];
    spacebound_socket_obj_t *s = sock;
    unsigned char ch = (unsigned char)b;
    if (s && s->client_fd >= 0) {
        sb_gc_enter_safe();
        send(s->client_fd, &ch, 1, 0);
        sb_gc_leave_safe();
    }
}

int spacebound_input_stream_read(void *in) {
    void *sock = ((void **)((uint8_t *)in + 8))[0];
    spacebound_socket_obj_t *s = sock;
    unsigned char ch;
    if (!s || s->client_fd < 0) {
        return -1;
    }
    sb_gc_enter_safe();
    ssize_t got = recv(s->client_fd, &ch, 1, 0);
    sb_gc_leave_safe();
    return got == 1 ? (int)ch : -1;
}

// `close` through a type such as Closeable. Closing a stream of a socket
// closes the socket.
void spacebound_builtin_close(void *obj) {
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (cls == &spacebound_InputStream_class || cls == &spacebound_OutputStream_class) {
        obj = ((void **)obj)[1];
    } else if (cls != &spacebound_Socket_class && cls != &spacebound_ServerSocket_class) {
        spacebound_trap_builtin_call(obj, "java/io/Closeable.close");
    }
    spacebound_socket_close(obj);
}

void spacebound_builtin_flush(void *obj) {
    if (*(spacebound_class_t **)obj != &spacebound_OutputStream_class) {
        spacebound_trap_builtin_call(obj, "java/io/Flushable.flush");
    }
}

static void *stream_of_kind(void *obj, spacebound_class_t *want, const char *method) {
    if (*(spacebound_class_t **)obj != want) {
        spacebound_trap_builtin_call(obj, method);
    }
    return obj;
}

int spacebound_builtin_read(void *obj) {
    return spacebound_input_stream_read(
        stream_of_kind(obj, &spacebound_InputStream_class, "java/io/InputStream.read"));
}

void spacebound_builtin_write(void *obj, int value) {
    spacebound_output_stream_write(
        stream_of_kind(obj, &spacebound_OutputStream_class, "java/io/OutputStream.write"), value);
}

static spacebound_class_t spacebound_InetSocketAddress_class = {
    CLASS_HEADER, "java/net/InetSocketAddress", &spacebound_Object_class, NULL, 0};

void *spacebound_inet_socket_address_new(void) {
    void *o = sb_alloc_atomic(sizeof(spacebound_inet_addr_t));
    *(spacebound_class_t **)o = &spacebound_InetSocketAddress_class;
    return o;
}

int spacebound_record_equals(void *recv, void *other, const char *class_name, const int *offsets,
                           const int *kinds, int count) {
    if (recv == other) {
        return 1;
    }
    if (!other) {
        return 0;
    }
    if (!spacebound_instanceof(other, class_name)) {
        return 0;
    }
    for (int i = 0; i < count; i++) {
        uint8_t *ra = (uint8_t *)recv + offsets[i];
        uint8_t *rb = (uint8_t *)other + offsets[i];
        if (kinds[i] == 0) {
            if (*(int32_t *)ra != *(int32_t *)rb) {
                return 0;
            }
        } else if (kinds[i] == 5) {
            if (*ra != *rb) {
                return 0;
            }
        } else if (kinds[i] == 6) {
            if (*(int16_t *)ra != *(int16_t *)rb) {
                return 0;
            }
        } else if (kinds[i] == 2) {
            if (*(int64_t *)ra != *(int64_t *)rb) {
                return 0;
            }
        } else if (kinds[i] == 3) {
            // As Float.compare: NaN equals itself, and 0.0 is not -0.0.
            float fa, fb;
            memcpy(&fa, ra, sizeof(fa));
            memcpy(&fb, rb, sizeof(fb));
            if (memcmp(ra, rb, sizeof(fa)) != 0 && !(fa != fa && fb != fb)) {
                return 0;
            }
        } else if (kinds[i] == 4) {
            double da, db;
            memcpy(&da, ra, sizeof(da));
            memcpy(&db, rb, sizeof(db));
            if (memcmp(ra, rb, sizeof(da)) != 0 && !(da != da && db != db)) {
                return 0;
            }
        } else {
            void *pa = *(void **)ra;
            void *pb = *(void **)rb;
            if (!spacebound_virtual_equals(pa, pb)) {
                return 0;
            }
        }
    }
    return 1;
}

// ---------------------------------------------------------------------------
// Closed-image reflection (build-time member tables).
// ---------------------------------------------------------------------------

#define SPACEBOUND_SIG_UNSUPPORTED -1
#define SPACEBOUND_SIG_STATIC_V 1
#define SPACEBOUND_SIG_STATIC_SS 2
#define SPACEBOUND_SIG_INST_II_I 3
#define SPACEBOUND_SIG_INST_V 4
#define SPACEBOUND_SIG_STATIC_I 5
#define SPACEBOUND_SIG_STATIC_II 6
#define SPACEBOUND_SIG_INST_I 7
#define SPACEBOUND_SIG_INST_S_S 8
#define SPACEBOUND_SIG_INST_O_O 9
#define SPACEBOUND_SIG_INIT_V 10
// A constructor of an exception that the runtime makes itself.
#define SPACEBOUND_SIG_THROWABLE 13
#define SPACEBOUND_SIG_STATIC_S_I 11
#define SPACEBOUND_SIG_INST_S_V 12

int spacebound_slot_invocation_handler_invoke = -1;

typedef struct {
    const char *name;
    const char *descriptor;
    uint8_t is_static;
    int8_t sig_id;
    // The place of the method in the table of its class, or one of these.
    int32_t slot;
#define REFLECT_CALLED_DIRECTLY -1
#define REFLECT_NOT_CALLED -2
    // Its code, if the program has it.
    void *fn;
    int32_t modifiers;
    const char **exceptions;
    int32_t nexceptions;
    const char *signature;
} spacebound_reflect_method_entry_t;

typedef struct {
    const char *name;
    const char *descriptor;
    uint8_t is_static;
    int32_t modifiers;
    int32_t index;
    const char *signature;
    // The offset in an object, or the address of a static field.
    void *place;
} spacebound_reflect_field_entry_t;

// One annotation member value. `ivalue` has a primitive ('Z' to 'D'). `svalue`
// has a string ('s'), the descriptor of a class ('c'), `type|name` for an enum
// constant ('e'), and for a nested annotation ('@') or an array ('[') the text
// that `read_annotation` and `read_annotation_array` parse.
typedef struct {
    const char *name;
    char tag;
    const char *svalue;
    int64_t ivalue;
} spacebound_reflect_anno_member_t;

// One annotation usage: the target (class, method/ctor, or field) plus the
// annotation type and its member values. `name`/`descriptor` are NULL for
// class-level usages. An annotation type also has a 'D' row for each of its
// own members, with the default value if there is one.
typedef struct {
    uint8_t target;
    const char *name;
    const char *descriptor;
    const char *anno_type;
    spacebound_reflect_anno_member_t *members;
    int32_t nmembers;
} spacebound_reflect_anno_entry_t;

typedef struct {
    spacebound_class_t *declaring;
    spacebound_reflect_method_entry_t *methods;
    int nmethods;
    spacebound_reflect_method_entry_t *ctors;
    int nctors;
    spacebound_reflect_field_entry_t *fields;
    int nfields;
    // Whether reflection can call the members: see sb_reflect_call.h.
    int32_t calls;
#define REFLECT_CALLS_METHODS 1
#define REFLECT_CALLS_CTORS 2
    // The objects are threads.
#define REFLECT_THREAD 4
    // Runs the initializer of the class, if there is one.
    void (*guard)(void);
    // For a type of which a proxy or the runtime has objects, the function
    // that calls each method on any of them.
    void **dispatch;
    int32_t class_modifiers;
    const char *nest_host;
    spacebound_reflect_anno_entry_t *annos;
    int nannos;
} spacebound_reflect_bundle_t;

typedef struct reflect_reg {
    spacebound_reflect_bundle_t bundle;
    // For a class whose methods the runtime implements, the class that calls
    // them, and its method for each method, constructor and field.
    struct reflect_reg *calls;
    int *call_methods;
    int *call_ctors;
    // Whether these are only the names of members. The numbers above are
    // those of `calls`, or -1.
    int is_list;
    // Whether the program knows nothing of the members.
    int is_outline;
    struct reflect_reg *next;
    // The next ones in the bucket of the class, and in that of its name.
    struct reflect_reg *by_class;
    struct reflect_reg *by_name;
} reflect_reg_t;

static reflect_reg_t *reflect_registry = NULL;
static reflect_reg_t **reflect_by_class;
static reflect_reg_t **reflect_by_name;

static reflect_reg_t **reflect_name_bucket(const char *name) {
    return &SB_LAZY_TABLE(reflect_by_name, CLASS_BUCKETS)[name_hash(NAME_HASH_START, name, strlen(name)) % CLASS_BUCKETS];
}

static void add_reflection(reflect_reg_t *reg) {
    const spacebound_class_t *cls = reg->bundle.declaring;
    reg->next = reflect_registry;
    reflect_registry = reg;
    reflect_reg_t **bucket = &SB_LAZY_TABLE(reflect_by_class, CLASS_BUCKETS)[address_hash(cls) % CLASS_BUCKETS];
    reg->by_class = *bucket;
    *bucket = reg;
    if (cls->name) {
        bucket = reflect_name_bucket(cls->name);
        reg->by_name = *bucket;
        *bucket = reg;
    }
}

typedef struct {
    spacebound_class_t *cls;
    spacebound_class_t *declaring;
    const char *name;
    const char *descriptor;
    uint8_t is_static;
    int8_t sig_id;
    void *fn;
    int32_t index;
    int32_t modifiers;
    uint8_t accessible;
    const char **exceptions;
    int32_t nexceptions;
    const char *signature;
} spacebound_method_obj_t;

typedef struct {
    spacebound_class_t *cls;
    spacebound_class_t *declaring;
    const char *name;
    const char *descriptor;
    uint8_t is_static;
    int32_t modifiers;
    int32_t index;
    uint8_t accessible;
    const char *signature;
    void *place;
} spacebound_field_obj_t;

typedef struct {
    spacebound_class_t *cls;
    spacebound_class_t *declaring;
    const char *descriptor;
    int8_t sig_id;
    void *fn;
    int32_t index;
    int32_t modifiers;
    uint8_t accessible;
    const char **exceptions;
    int32_t nexceptions;
    const char *signature;
} spacebound_ctor_obj_t;

static reflect_reg_t *bundle_for_name(const char *binaryName);

static reflect_reg_t *bundle_for(spacebound_class_t *declaring) {
    for (int attempt = 0; attempt < 2; attempt++) {
        for (reflect_reg_t *r = SB_LAZY_TABLE(reflect_by_class, CLASS_BUCKETS)[address_hash(declaring) % CLASS_BUCKETS];
             r; r = r->by_class) {
            if (r->bundle.declaring == declaring) {
                return r;
            }
        }
        if (!declaring || !declaring->name || attempt > 0) break;
        ensure_registered(declaring->name);
    }
    return NULL;
}

// An object that the runtime makes, such as an AtomicInteger, has a class of
// its own, also in a program that has the compiled one.
static reflect_reg_t *bundle_of(spacebound_class_t *cls) {
    reflect_reg_t *reg = bundle_for(cls);
    return reg || !cls ? reg : bundle_for_name(cls->name);
}

// A few JDK interfaces, such as Comparable, and Object have metadata here and
// in the image. A class literal is the one here, and so is a superclass, but
// the image has the methods. So reflection has to describe both.
static void describe_builtin_twin(const reflect_reg_t *reg) {
    spacebound_class_t *seen = sb_lookup_class(reg->bundle.declaring->name);
    if (!(reg->bundle.calls & REFLECT_CALLS_METHODS) || !seen || bundle_for(seen)
        || ((reg->bundle.class_modifiers & 0x0200) == 0 && seen != &spacebound_Object_class)) {
        return;
    }
    reflect_reg_t *copy = malloc(sizeof(reflect_reg_t));
    if (!copy) {
        fprintf(stderr, "spacebound: out of memory in reflect registry\n");
        exit(1);
    }
    *copy = *reg;
    copy->bundle.declaring = seen;
    add_reflection(copy);
}

static int builtin_class_modifiers(const char *name);

static void *reflect_table(int count, size_t size) {
    void *table = calloc((size_t)count + 1, size);
    if (!table) {
        fprintf(stderr, "spacebound: out of memory in reflect registry\n");
        exit(1);
    }
    return table;
}

static char *reflect_text(const char *text, size_t length, const char *rest) {
    char *copy = reflect_table((int)(length + strlen(rest)), 1);
    memcpy(copy, text, length);
    strcpy(copy + length, rest);
    return copy;
}

static int *no_calls(int count) {
    int *numbers = reflect_table(count, sizeof(int));
    for (int i = 0; i < count; i++) {
        numbers[i] = -1;
    }
    return numbers;
}

// The object for a class that the runtime has the methods of, or makes now.
static spacebound_class_t *described_class(const char *name) {
    spacebound_class_t *target = sb_lookup_class(name);
    if (!target) {
        target = reflect_table(0, sizeof(spacebound_class_t));
        target->cls = &spacebound_Class_class;
        target->name = name;
        target->super = &spacebound_Object_class;
        spacebound_register_class(target);
    }
    return target;
}

// The compiler adds a class for the members of a JDK class that the runtime
// has. See `MemberClass` in the compiler, which makes the names.
static void describe_members(const reflect_reg_t *list) {
    static const char prefix[] = "spacebound/members/";
    const char *name = list->bundle.declaring->name;
    if (strncmp(name, prefix, sizeof(prefix) - 1) != 0 || bundle_for_name(name + sizeof(prefix) - 1)) {
        return;
    }
    reflect_reg_t *reg = reflect_table(0, sizeof(reflect_reg_t));
    reg->bundle = list->bundle;
    reg->bundle.declaring = described_class(name + sizeof(prefix) - 1);
    int modifiers = builtin_class_modifiers(reg->bundle.declaring->name);
    if (modifiers >= 0) {
        reg->bundle.class_modifiers = modifiers;
    }
    reg->is_list = 1;
    reg->call_methods = no_calls(reg->bundle.nmethods);
    reg->call_ctors = no_calls(reg->bundle.nctors);
    // The fields can get other numbers.
    reg->bundle.fields = reflect_table(reg->bundle.nfields, sizeof(*reg->bundle.fields));
    if (reg->bundle.nfields) {
        memcpy(reg->bundle.fields, list->bundle.fields, (size_t)reg->bundle.nfields * sizeof(*reg->bundle.fields));
    }
    for (int i = 0; i < reg->bundle.nfields; i++) {
        reg->bundle.fields[i].index = -1;
    }
    add_reflection(reg);
}

static void link_call(reflect_reg_t *list, reflect_reg_t *calls, const reflect_reg_t *described) {
    list->calls = calls;
    const spacebound_reflect_bundle_t *from = &described->bundle;
    spacebound_reflect_bundle_t *to = &list->bundle;
    for (int i = 0; i < from->nmethods; i++) {
        for (int j = 0; j < to->nmethods; j++) {
            if (strcmp(from->methods[i].name, to->methods[j].name) == 0
                && strcmp(from->methods[i].descriptor, to->methods[j].descriptor) == 0) {
                list->call_methods[j] = described->call_methods[i];
            }
        }
    }
    for (int i = 0; i < from->nctors; i++) {
        for (int j = 0; j < to->nctors; j++) {
            if (strcmp(from->ctors[i].descriptor, to->ctors[j].descriptor) == 0) {
                list->call_ctors[j] = described->call_ctors[i];
            }
        }
    }
    for (int i = 0; i < from->nfields; i++) {
        for (int j = 0; j < to->nfields; j++) {
            if (strcmp(from->fields[i].name, to->fields[j].name) == 0) {
                to->fields[j].index = from->fields[i].index;
            }
        }
    }
}

// The compiler adds a class for the methods of a JDK class that the runtime
// implements and expressions may call. See `CallClass` in the compiler, which
// makes the names. Reflection describes them as methods of the JDK class.
static void describe_calls(reflect_reg_t *calls) {
    static const char prefix[] = "spacebound/calls/";
    const char *name = calls->bundle.declaring->name;
    if (strncmp(name, prefix, sizeof(prefix) - 1) != 0) {
        return;
    }
    name += sizeof(prefix) - 1;
    spacebound_class_t *target = described_class(name);
    reflect_reg_t *known = bundle_for_name(name);
    if (known && !known->is_list) {
        return;
    }
    int count = calls->bundle.nmethods;
    reflect_reg_t *reg = reflect_table(0, sizeof(reflect_reg_t));
    reg->calls = calls;
    reg->bundle.declaring = target;
    int modifiers = builtin_class_modifiers(name);
    reg->bundle.class_modifiers = modifiers >= 0 ? modifiers : calls->bundle.class_modifiers;
    reg->bundle.methods = reflect_table(count, sizeof(*reg->bundle.methods));
    reg->bundle.ctors = reflect_table(count, sizeof(*reg->bundle.ctors));
    reg->bundle.fields = reflect_table(count, sizeof(*reg->bundle.fields));
    reg->call_methods = reflect_table(count, sizeof(int));
    reg->call_ctors = reflect_table(count, sizeof(int));
    for (int i = 0; i < count; i++) {
        const spacebound_reflect_method_entry_t *call = &calls->bundle.methods[i];
        spacebound_reflect_method_entry_t entry = {
            .name = call->name, .descriptor = call->descriptor, .is_static = 1,
            .sig_id = (int8_t)SPACEBOUND_SIG_UNSUPPORTED, .modifiers = 0x0008 | (call->modifiers & 0x0002 ? 0x0002 : 0x0001) | (call->modifiers & 0x0080)};
        const char *suffix = strrchr(call->name, '$');
        if (strncmp(call->name, "get$", 4) == 0) {
            spacebound_reflect_field_entry_t *field = &reg->bundle.fields[reg->bundle.nfields++];
            field->name = call->name + 4;
            field->descriptor = strchr(call->descriptor, ')') + 1;
            field->is_static = 1;
            field->modifiers = 0x0019;
            field->index = i;
        } else if (strcmp(call->name, "new$") == 0) {
            const char *end = strchr(call->descriptor, ')') + 1;
            entry.name = "<init>";
            entry.descriptor = reflect_text(call->descriptor, (size_t)(end - call->descriptor), "V");
            entry.is_static = 0;
            entry.modifiers &= ~0x0008;
            reg->call_ctors[reg->bundle.nctors] = i;
            reg->bundle.ctors[reg->bundle.nctors++] = entry;
        } else {
            if (suffix && strcmp(suffix, "$static") == 0) {
                entry.name = reflect_text(call->name, (size_t)(suffix - call->name), "");
            } else {
                // The first parameter is the receiver.
                entry.descriptor = reflect_text("(", 1, strchr(call->descriptor, ';') + 1);
                entry.is_static = 0;
                entry.modifiers &= ~0x0008;
            }
            reg->call_methods[reg->bundle.nmethods] = i;
            reg->bundle.methods[reg->bundle.nmethods++] = entry;
        }
    }
    if (known) {
        link_call(known, calls, reg);
        return;
    }
    add_reflection(reg);
}

static void *call_method(const reflect_reg_t *reg, int index, void *self, void *args, int exactly);
static void *call_constructor(const reflect_reg_t *reg, int index, void *args);

// Call a method of a class for `describe_calls`, with the receiver before the
// arguments if there is one.
static void *call_described(const reflect_reg_t *calls, int index, void *recv, void *args) {
    if (!(calls->bundle.calls & REFLECT_CALLS_METHODS)) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "reflect invoke not linked");
        return NULL;
    }
    if (!recv) {
        return call_method(calls, index, NULL, args, 0);
    }
    int count = args ? array_length_of(args) : 0;
    void *all = spacebound_new_objarray(&spacebound_Object_class, count + 1);
    if (spacebound_pending) {
        return NULL;
    }
    void **slots = (void **)((uint8_t *)all + sizeof(array_header_t));
    slots[0] = recv;
    if (count > 0) {
        memcpy(slots + 1, (uint8_t *)args + sizeof(array_header_t), (size_t)count * sizeof(void *));
    }
    return call_method(calls, index, NULL, all, 0);
}

void spacebound_reflect_register(spacebound_class_t *declaring, void *methods, int nmethods, void *ctors,
                               int nctors, void *fields, int nfields, int calls, void (*guard)(void),
                               void **dispatch, int class_modifiers, const char *nest_host, void *annos,
                               int nannos) {
    if (!declaring) {
        return;
    }
    reflect_reg_t *reg = calloc(1, sizeof(reflect_reg_t));
    if (!reg) {
        fprintf(stderr, "spacebound: out of memory in reflect registry\n");
        exit(1);
    }
    reg->bundle.declaring = declaring;
    reg->bundle.methods = methods;
    reg->bundle.nmethods = nmethods;
    reg->bundle.ctors = ctors;
    reg->bundle.nctors = nctors;
    reg->bundle.fields = fields;
    reg->bundle.nfields = nfields;
    reg->bundle.calls = calls;
    reg->bundle.guard = guard;
    reg->bundle.dispatch = dispatch;
    reg->bundle.class_modifiers = class_modifiers;
    reg->bundle.nest_host = nest_host;
    reg->bundle.annos = annos;
    reg->bundle.nannos = nannos;
    add_reflection(reg);
    describe_builtin_twin(reg);
}

// The program calls these if it has such classes, once all others registered.
void spacebound_register_members(void) {
    for (reflect_reg_t *r = reflect_registry; r; r = r->next) {
        describe_members(r);
    }
}

void spacebound_register_calls(void) {
    for (reflect_reg_t *r = reflect_registry; r; r = r->next) {
        describe_calls(r);
    }
}

// The built-in classes can register before or after the others.
static void describe_builtin_metadata(void) {
    for (reflect_reg_t *r = reflect_registry; r; r = r->next) {
        describe_builtin_twin(r);
    }
}

// ---------------------------------------------------------------------------
// Closed-image java.lang.Class queries.
//
// The compiler admits these methods as intrinsics keyed on the class token
// (a spacebound_class_t*, never a heap Class), so they need no compiled
// java.lang.Class. Modifiers come from the reflect bundle registered for
// every compiled class; builtin stand-ins use the measured table below;
// arrays, primitives, and void follow the JDK constants (0x411).
// ---------------------------------------------------------------------------

static reflect_reg_t *bundle_for_name(const char *binaryName);

// `Class.getModifiers` for builtin stand-ins, measured from the JDK
// (21 and 25 agree on every row here). TypeVariable (0x601) and
// UnsupportedOperationException (0x1) were added with the stand-ins below
// and match the JDK declarations. The FwClassQuery gate re-verifies the
// rows the subset queries (String, arrays, primitives).
static int builtin_class_modifiers(const char *name) {
    static const struct { const char *name; int mods; } table[] = {
        {"java/io/IOException", 0x1},
        {"java/io/InputStream", 0x401},
        {"java/io/OutputStream", 0x401},
        {"java/io/Serializable", 0x601},
        {"java/io/UnsupportedEncodingException", 0x1},
        {"java/lang/AbstractStringBuilder", 0x400},
        {"java/lang/ArithmeticException", 0x1},
        {"java/lang/ArrayIndexOutOfBoundsException", 0x1},
        {"java/lang/ArrayStoreException", 0x1},
        {"java/lang/AssertionError", 0x1},
        {"java/lang/Boolean", 0x11},
        {"java/lang/Byte", 0x11},
        {"java/lang/CharSequence", 0x601},
        {"java/lang/Character", 0x11},
        {"java/lang/Class", 0x11},
        {"java/lang/ClassCastException", 0x1},
        {"java/lang/ClassNotFoundException", 0x1},
        {"java/lang/Cloneable", 0x601},
        {"java/lang/Comparable", 0x601},
        {"java/lang/Double", 0x11},
        {"java/lang/Enum", 0x401},
        {"java/lang/Error", 0x1},
        {"java/lang/Exception", 0x1},
        {"java/lang/ExceptionInInitializerError", 0x1},
        {"java/lang/Float", 0x11},
        {"java/lang/IllegalAccessException", 0x1},
        {"java/lang/IllegalArgumentException", 0x1},
        {"java/lang/IllegalMonitorStateException", 0x1},
        {"java/lang/IllegalStateException", 0x1},
        {"java/lang/IllegalThreadStateException", 0x1},
        {"java/lang/IndexOutOfBoundsException", 0x1},
        {"java/lang/InstantiationException", 0x1},
        {"java/lang/Integer", 0x11},
        {"java/lang/InternalError", 0x1},
        {"java/lang/InterruptedException", 0x1},
        {"java/lang/LinkageError", 0x1},
        {"java/lang/Long", 0x11},
        {"java/lang/MatchException", 0x11},
        {"java/lang/NegativeArraySizeException", 0x1},
        {"java/lang/NoClassDefFoundError", 0x1},
        {"java/lang/NoSuchFieldException", 0x1},
        {"java/lang/NoSuchMethodException", 0x1},
        {"java/lang/Module", 0x11},
        {"java/lang/System", 0x11},
        {"java/lang/reflect/Array", 0x11},
        {"java/lang/invoke/VarHandle", 0x401},
        {"java/lang/invoke/MethodHandles$Lookup", 0x19},
        {"java/lang/module/ModuleDescriptor", 0x1},
        {"java/lang/module/ResolvedModule", 0x11},
        {"java/lang/module/ModuleReference", 0x401},
        {"java/lang/module/Configuration", 0x11},
        {"java/lang/ModuleLayer", 0x11},
        {"java/lang/ThreadGroup", 0x1},
        {"java/lang/NullPointerException", 0x1},
        {"java/lang/Number", 0x401},
        {"java/lang/NumberFormatException", 0x1},
        {"java/lang/Object", 0x1},
        {"java/lang/OutOfMemoryError", 0x1},
        {"java/lang/ReflectiveOperationException", 0x1},
        {"java/lang/Runtime", 0x1},
        {"java/lang/RuntimeException", 0x1},
        {"java/lang/Short", 0x11},
        {"java/lang/StackOverflowError", 0x1},
        {"java/lang/StackWalker", 0x11},
        {"java/lang/StackWalker$Option", 0x4019},
        {"java/lang/String", 0x11},
        {"java/lang/StringBuilder", 0x11},
        {"java/lang/StringBuffer", 0x11},
        {"java/lang/StringIndexOutOfBoundsException", 0x1},
        {"java/lang/Thread", 0x1},
        {"java/lang/Throwable", 0x1},
        {"java/lang/TypeNotPresentException", 0x1},
        {"java/lang/UnsupportedOperationException", 0x1},
        {"java/lang/VirtualMachineError", 0x401},
        {"java/lang/Void", 0x11},
        {"java/lang/annotation/Annotation", 0x601},
        {"java/lang/reflect/AccessFlag", 0x4011},
        {"java/lang/reflect/AccessibleObject", 0x1},
        {"java/lang/reflect/Constructor", 0x11},
        {"java/lang/reflect/Executable", 0x401},
        {"java/lang/reflect/Field", 0x11},
        {"java/lang/reflect/GenericDeclaration", 0x601},
        {"java/lang/reflect/InvocationTargetException", 0x1},
        {"java/lang/reflect/Method", 0x11},
        {"java/lang/reflect/Parameter", 0x11},
        {"java/lang/reflect/RecordComponent", 0x11},
        {"java/lang/reflect/Type", 0x601},
        {"java/lang/reflect/TypeVariable", 0x601},
        {"java/net/BindException", 0x1},
        {"java/net/ConnectException", 0x1},
        {"java/net/ServerSocket", 0x1},
        {"java/net/Socket", 0x1},
        {"java/net/SocketException", 0x1},
        {"java/io/InterruptedIOException", 0x1},
        {"java/net/SocketTimeoutException", 0x1},
        {"java/net/UnknownHostException", 0x1},
        {"java/nio/charset/Charset", 0x401},
        {"java/nio/file/Path", 0x601},
        {"java/time/format/FormatStyle", 0x4011},
        {"java/time/temporal/ChronoUnit", 0x4011},
        {"java/util/List", 0x601},
        {"java/util/Locale", 0x11},
        {"java/util/Locale$Category", 0x4019},
        {"java/util/Map", 0x601},
        {"java/util/NoSuchElementException", 0x1},
        {"java/util/Optional", 0x11},
        {"java/util/Set", 0x601},
        {"java/util/concurrent/TimeUnit", 0x4011},
        {"java/util/concurrent/atomic/AtomicBoolean", 0x1},
        {"java/util/concurrent/atomic/AtomicInteger", 0x1},
        {"java/util/concurrent/atomic/AtomicLong", 0x1},
        {"java/util/concurrent/atomic/AtomicReference", 0x1},
        {"java/util/logging/Level", 0x1},
        {"java/util/stream/IntStream", 0x601},
        {"java/util/stream/Stream", 0x601},
        {"jdk/internal/loader/ClassLoaders$AppClassLoader", 0xa},
        {"jdk/internal/loader/ClassLoaders$PlatformClassLoader", 0xa},
    };
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        if (strcmp(name, table[i].name) == 0) {
            return table[i].mods;
        }
    }
    return -1;
}

static int class_token_is_prim(void *p) {
    return p == (void *)&spacebound_prim_boolean || p == (void *)&spacebound_prim_byte
        || p == (void *)&spacebound_prim_char || p == (void *)&spacebound_prim_short
        || p == (void *)&spacebound_prim_int || p == (void *)&spacebound_prim_long
        || p == (void *)&spacebound_prim_float || p == (void *)&spacebound_prim_double
        || p == (void *)&spacebound_prim_void;
}

// Reflection.getClassAccessFlags: the flags of the class file, in which a
// nested class is public if it is protected, and has no mark if it is private.
int spacebound_class_access_flags(void *token) {
    int flags = spacebound_class_get_modifiers(token);
    if (flags & 0x0004) {
        flags |= 0x0001;
    }
    return flags & 0x7611;
}

// Class.getClassAccessFlagsRaw0: the class-file access flags, before the
// modifiers masks that Class.getModifiers applies.
int spacebound_class_access_flags_raw(void *token) {
    if (!token) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (class_token_is_prim(token) || spacebound_is_array_class(token)) {
        return spacebound_class_get_modifiers(token);
    }
    spacebound_class_t *meta = token;
    reflect_reg_t *reg = bundle_for(meta);
    if (!reg) {
        reg = bundle_for_name(meta->name);
    }
    if (reg) {
        return reg->bundle.class_modifiers;
    }
    int modifiers = spacebound_class_get_modifiers(token);
    // A class file of a class has ACC_SUPER; runtime stand-ins record only
    // the modifiers that Class.getModifiers shows.
    if ((modifiers & 0x0200) == 0) {
        modifiers |= 0x0020;
    }
    return modifiers;
}

int spacebound_class_get_modifiers(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    // Arrays, primitives, and void are always public, final, abstract.
    if (class_token_is_prim(token) || spacebound_is_array_class(token)) {
        return 0x0411;
    }
    reflect_reg_t *reg = bundle_for(meta);
    if (!reg) {
        reg = bundle_for_name(meta->name);
    }
    if (reg) {
        // Class-file flags; ACC_SUPER is not a Modifier bit.
        return reg->bundle.class_modifiers & 0xFFDF;
    }
    if (is_proxy_class(meta)) {
        return strncmp(meta->name, "jdk/proxy1/", 11) == 0 ? 0x11 : 0x10;
    }
    int builtin = builtin_class_modifiers(meta->name);
    if (builtin >= 0) {
        return builtin;
    }
    return hidden_part(meta->name) ? 0x1010 : 0;
}

int spacebound_class_is_sealed(void *token) {
    reflect_reg_t *reg = bundle_for(token);
    return (reg && (reg->bundle.class_modifiers & 0x10000) != 0) || token == &spacebound_Executable_class;
}

int spacebound_class_is_interface(void *token) {
    return (spacebound_class_get_modifiers(token) & 0x0200) != 0;
}

int spacebound_class_is_annotation(void *token) {
    return (spacebound_class_get_modifiers(token) & 0x2000) != 0;
}

int spacebound_class_is_primitive(void *token) {
    if (!token) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return class_token_is_prim(token);
}

void *spacebound_class_superclass(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    // Interfaces, primitives, and void have no superclass; arrays answer
    // Object (their recorded super) and Object answers null.
    if (class_token_is_prim(token) || spacebound_class_is_interface(token)) {
        return NULL;
    }
    return meta->super;
}

static int class_name_dims(const char *name) {
    int dims = 0;
    while (name[dims] == '[') {
        dims++;
    }
    return dims;
}

int spacebound_class_is_assignable_from(void *a, void *b) {
    if (!a || !b) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (a == b) {
        return 1;
    }
    spacebound_class_t *A = a;
    spacebound_class_t *B = b;
    if (!A->name || !B->name) {
        return 0;
    }
    // Primitives (and void) are assignable only to themselves.
    if (class_token_is_prim(b) || class_token_is_prim(a)) {
        return 0;
    }
    if (A->name[0] == '[') {
        if (B->name[0] != '[') {
            return 0;
        }
        return array_is_assignable(B->name, A->name);
    }
    // A plain class or interface: subclass or interface walk. Array sources
    // reach Object, Cloneable, and Serializable through the subclass check.
    int known;
    type_check_t *check = type_check(B, A, &known);
    if (!known) {
        check->result = spacebound_is_subclass(B->name, A->name);
    }
    return check->result;
}

static char prim_descriptor_code(const char *name) {
    if (strcmp(name, "boolean") == 0) {
        return 'Z';
    }
    if (strcmp(name, "byte") == 0) {
        return 'B';
    }
    if (strcmp(name, "char") == 0) {
        return 'C';
    }
    if (strcmp(name, "short") == 0) {
        return 'S';
    }
    if (strcmp(name, "int") == 0) {
        return 'I';
    }
    if (strcmp(name, "long") == 0) {
        return 'J';
    }
    if (strcmp(name, "float") == 0) {
        return 'F';
    }
    if (strcmp(name, "double") == 0) {
        return 'D';
    }
    return '\0';
}

void *spacebound_class_array_type(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (meta == &spacebound_prim_void) {
        // The JDK message names the forbidden conversion, verbatim.
        spacebound_throw_builtin("java/lang/UnsupportedOperationException",
                                 "java.lang.IllegalArgumentException");
        return NULL;
    }
    size_t name_len = strlen(meta->name);
    char *buf;
    if (class_token_is_prim(token)) {
        char code = prim_descriptor_code(meta->name);
        if (!code) {
            spacebound_throw_builtin("java/lang/InternalError", "bad primitive class");
            return NULL;
        }
        buf = malloc(3);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        buf[0] = '[';
        buf[1] = code;
        buf[2] = '\0';
    } else if (meta->name[0] == '[') {
        buf = malloc(name_len + 2);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        buf[0] = '[';
        memcpy(buf + 1, meta->name, name_len + 1);
    } else {
        buf = malloc(name_len + 5);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        buf[0] = '[';
        buf[1] = 'L';
        memcpy(buf + 2, meta->name, name_len);
        buf[name_len + 2] = ';';
        buf[name_len + 3] = '\0';
    }
    spacebound_class_t *made = spacebound_array_class(buf);
    free(buf);
    return made;
}

void *spacebound_class_get_package_name(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *name = meta->name;
    if (class_token_is_prim(token)) {
        return LITERAL("java.lang");
    }
    const char *binary = name;
    size_t binary_len = strlen(name);
    if (name[0] == '[') {
        const char *e = name + class_name_dims(name);
        if (*e != 'L') {
            return LITERAL("java.lang");
        }
        const char *start = e + 1;
        const char *semi = strchr(start, ';');
        if (!semi || semi == start) {
            spacebound_throw_builtin("java/lang/InternalError", "bad array class name");
            return NULL;
        }
        binary = start;
        binary_len = (size_t)(semi - start);
    }
    const char *slash = binary + binary_len;
    while (slash > binary && slash[-1] != '/') {
        slash--;
    }
    if (slash == binary) {
        return LITERAL("");
    }
    size_t i = (size_t)(slash - binary - 1);
    char *buf = malloc(i + 1);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (size_t j = 0; j < i; j++) {
        buf[j] = binary[j] == '/' ? '.' : binary[j];
    }
    buf[i] = '\0';
    void *made = spacebound_new_string(buf, (int)i);
    free(buf);
    return made;
}

// Type name of one binary name: dotted classes, keyword primitives, and
// `[]` per array dimension. Shared by getTypeName and getCanonicalName.
static int write_type_name(const char *name, char *buf, size_t cap) {
    if (!name || cap == 0) {
        return -1;
    }
    if (name[0] == '[') {
        int dims = class_name_dims(name);
        const char *e = name + dims;
        size_t n = 0;
        if (*e == 'L') {
            const char *start = e + 1;
            const char *semi = strchr(start, ';');
            if (!semi || semi == start) {
                return -1;
            }
            for (const char *p = start; p < semi; p++) {
                if (n + 1 >= cap) {
                    return -1;
                }
                buf[n++] = *p == '/' ? '.' : *p;
            }
        } else {
            const char *prim = primitive_simple_name(*e);
            if (!prim || e[1] != '\0') {
                return -1;
            }
            size_t len = strlen(prim);
            if (n + len >= cap) {
                return -1;
            }
            memcpy(buf, prim, len);
            n += len;
        }
        for (int i = 0; i < dims; i++) {
            if (n + 2 >= cap) {
                return -1;
            }
            buf[n++] = '[';
            buf[n++] = ']';
        }
        buf[n] = '\0';
        return (int)n;
    }
    size_t len = strlen(name);
    if (len + 1 > cap) {
        return -1;
    }
    for (size_t i = 0; i < len; i++) {
        buf[i] = name_char(name + i);
    }
    buf[len] = '\0';
    return (int)len;
}

static void *class_type_name_string(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    size_t cap = strlen(meta->name) + 2 * 256 + 16;
    char *buf = malloc(cap);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    if (write_type_name(meta->name, buf, cap) < 0) {
        free(buf);
        spacebound_throw_builtin("java/lang/InternalError", "bad class name");
        return NULL;
    }
    void *made = spacebound_new_string(buf, (int)strlen(buf));
    free(buf);
    return made;
}

void *spacebound_class_get_type_name(void *token) {
    return class_type_name_string(token);
}

// Classes that are declared inside another one.
typedef struct nesting {
    struct nesting *next;
    spacebound_class_t *cls;
    const char *enclosing;
    int kind; // 0 member, 1 local, 2 anonymous
    const char *method; // around a local or anonymous class, or NULL
    const char *descriptor;
} nesting_t;

static const nesting_t *nesting_of(spacebound_class_t *cls);

// The name with a dot in front of each member class. 0 for a local or
// anonymous class and for a member of one, which have no canonical name.
static int write_canonical_name(const char *binary, char *out, size_t capacity) {
    spacebound_class_t *cls = sb_lookup_class(binary);
    const nesting_t *nesting = cls ? nesting_of(cls) : NULL;
    if (!nesting) {
        snprintf(out, capacity, "%s", binary);
        for (char *c = out; *c; c++) {
            if (*c == '/') {
                *c = '.';
            }
        }
        return 1;
    }
    if (nesting->kind != 0 || !write_canonical_name(nesting->enclosing, out, capacity)) {
        return 0;
    }
    size_t used = strlen(out);
    snprintf(out + used, capacity - used, ".%s", binary + strlen(nesting->enclosing) + 1);
    return 1;
}

void *spacebound_class_get_canonical_name(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *name = meta->name;
    size_t dimensions = strspn(name, "[");
    if (hidden_part(name)) {
        return NULL;
    }
    if (!strchr(name, '$')) {
        return class_type_name_string(token);
    }
    // An array of a class has its descriptor for a name.
    const char *binary_start = dimensions > 0 ? name + dimensions + 1 : name;
    size_t binary_len;
    if (dimensions > 0) {
        const char *semi = strchr(binary_start, ';');
        binary_len = semi ? (size_t)(semi - binary_start) : strlen(binary_start);
    } else {
        binary_len = strlen(name);
    }
    char *binary = name_copy_n(binary_start, binary_len);
    size_t cap = strlen(name) + 2 * dimensions + 16;
    char *text = malloc(cap);
    if (!text) {
        free(binary);
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    if (!write_canonical_name(binary, text, cap - 2 * dimensions)) {
        free(binary);
        free(text);
        return NULL;
    }
    free(binary);
    for (size_t i = 0; i < dimensions; i++) {
        strcat(text, "[]");
    }
    void *made = spacebound_new_string(text, (int)strlen(text));
    free(text);
    return made;
}

void *spacebound_class_cast(void *token, void *obj) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!obj) {
        return NULL;
    }
    if (spacebound_class_is_instance(token, obj)) {
        return obj;
    }
    char message[1100];
    int at = snprintf(message, sizeof(message), "Cannot cast %s to %s", (*(spacebound_class_t **)obj)->name, meta->name);
    for (int i = 0; i < at && message[i]; i++) {
        message[i] = message[i] == '/' ? '.' : message[i];
    }
    spacebound_throw_builtin("java/lang/ClassCastException", message);
    return NULL;
}

// `Class.toString`: "interface " or "class " plus the name; primitives
// (and void) are the bare name with no prefix, per the JDK.
void *spacebound_class_to_string(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (class_token_is_prim(token)) {
        return spacebound_class_get_name(token);
    }
    void *name = spacebound_class_get_name(token);
    if (spacebound_pending) {
        return NULL;
    }
    const char *prefix = spacebound_class_is_interface(token) ? "interface " : "class ";
    if (spacebound_pending) {
        return NULL;
    }
    void *head = spacebound_new_string(prefix, (int)strlen(prefix));
    if (spacebound_pending) {
        return NULL;
    }
    return spacebound_string_concat(head, name);
}

// `Class.asSubclass`: the token itself when assignable, else the JDK's
// ClassCastException carrying this class's toString.
void *spacebound_class_as_subclass(void *token, void *bound) {
    spacebound_class_t *meta = token;
    spacebound_class_t *dst = bound;
    if (!meta || !meta->name || !dst || !dst->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (spacebound_class_is_assignable_from(bound, token)) {
        return token;
    }
    void *ts = spacebound_class_to_string(token);
    if (spacebound_pending || !ts) {
        if (!spacebound_pending) {
            spacebound_throw_builtin("java/lang/ClassCastException", NULL);
        }
        return NULL;
    }
    string_t *s = ts;
    spacebound_throw_builtin_len("java/lang/ClassCastException", sb_string_utf8(s), sb_string_utf8_length(s));
    return NULL;
}

// Direct superinterfaces in declaration order. The compiler registers one
// entry per compiled class (empty classes included); anything without an
// entry (builtins, lambdas) has no direct-interface metadata.
typedef struct direct_iface_reg {
    spacebound_class_t *cls;
    const char **names;
    int count;
    struct direct_iface_reg *next;
    _Atomic(spacebound_class_t **) classes; // for `names`, once asked for
} direct_iface_reg_t;

static direct_iface_reg_t **direct_iface_regs;

static direct_iface_reg_t *direct_interfaces_of(const spacebound_class_t *cls) {
    direct_iface_reg_t *e =
        __atomic_load_n(&SB_LAZY_TABLE(direct_iface_regs, CLASS_BUCKETS)[address_hash(cls) % CLASS_BUCKETS], __ATOMIC_ACQUIRE);
    while (e && e->cls != cls) {
        e = e->next;
    }
    return e;
}

void spacebound_register_direct_interfaces(spacebound_class_t *cls, const char **names, int count) {
    if (!cls) {
        return;
    }
    direct_iface_reg_t *e = malloc(sizeof(direct_iface_reg_t));
    if (!e) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    e->cls = cls;
    e->names = names;
    e->count = count;
    atomic_init(&e->classes, NULL);
    direct_iface_reg_t **bucket = &SB_LAZY_TABLE(direct_iface_regs, CLASS_BUCKETS)[address_hash(cls) % CLASS_BUCKETS];
    e->next = *bucket;
    __atomic_store_n(bucket, e, __ATOMIC_RELEASE);
}

// Open-addressed sets of classes. Filled by module constructors, read-only
// once Java code runs.
typedef struct {
    spacebound_class_t **slots;
    size_t capacity, count;
} class_set_t;

static class_set_t self_comparable; // implements Comparable of itself

static spacebound_class_t **class_set_slot(const class_set_t *set, spacebound_class_t *cls) {
    size_t i = address_hash(cls) & (set->capacity - 1);
    while (set->slots[i] && set->slots[i] != cls) {
        i = (i + 1) & (set->capacity - 1);
    }
    return &set->slots[i];
}

static int class_set_contains(const class_set_t *set, spacebound_class_t *cls) {
    return set->capacity && *class_set_slot(set, cls) != NULL;
}

static void class_set_add(class_set_t *set, spacebound_class_t *cls) {
    if ((set->count + 1) * 2 > set->capacity) {
        class_set_t old = *set;
        set->capacity = old.capacity ? old.capacity * 2 : 64;
        set->slots = calloc(set->capacity, sizeof(*set->slots));
        if (!set->slots) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        for (size_t i = 0; i < old.capacity; i++) {
            if (old.slots[i]) {
                *class_set_slot(set, old.slots[i]) = old.slots[i];
            }
        }
        free(old.slots);
    }
    spacebound_class_t **slot = class_set_slot(set, cls);
    if (!*slot) {
        *slot = cls;
        set->count++;
    }
}

void spacebound_register_self_comparable(spacebound_class_t *cls) {
    class_set_add(&self_comparable, cls);
}

// The generic signatures of classes, for `spacebound_generics_t`.
typedef struct class_signature {
    struct class_signature *next;
    spacebound_class_t *cls;
    const char *text;
} class_signature_t;

static class_signature_t *class_signatures[1024];

// The classes of the runtime have no class file in the image.
static const struct {
    const char *name;
    const char *text;
} builtin_signatures[] = {
    {"java/lang/Boolean",
        "Ljava/lang/Object;Ljava/io/Serializable;Ljava/lang/Comparable<Ljava/lang/Boolean;>;Ljava/lang/constant/Constable;"},
    {"java/lang/Byte", "Ljava/lang/Number;Ljava/lang/Comparable<Ljava/lang/Byte;>;Ljava/lang/constant/Constable;"},
    {"java/lang/Character",
        "Ljava/lang/Object;Ljava/io/Serializable;Ljava/lang/Comparable<Ljava/lang/Character;>;Ljava/lang/constant/Constable;"},
    {"java/lang/Class",
        "<T:Ljava/lang/Object;>Ljava/lang/Object;Ljava/io/Serializable;Ljava/lang/reflect/GenericDeclaration;Ljava/lang/reflect/Type;Ljava/lang/reflect/AnnotatedElement;Ljava/lang/invoke/TypeDescriptor$OfField<Ljava/lang/Class<*>;>;Ljava/lang/constant/Constable;"},
    {"java/lang/Comparable", "<T:Ljava/lang/Object;>Ljava/lang/Object;"},
    {"java/lang/Double",
        "Ljava/lang/Number;Ljava/lang/Comparable<Ljava/lang/Double;>;Ljava/lang/constant/Constable;Ljava/lang/constant/ConstantDesc;"},
    {"java/lang/Enum",
        "<E:Ljava/lang/Enum<TE;>;>Ljava/lang/Object;Ljava/lang/constant/Constable;Ljava/lang/Comparable<TE;>;Ljava/io/Serializable;"},
    {"java/lang/Float",
        "Ljava/lang/Number;Ljava/lang/Comparable<Ljava/lang/Float;>;Ljava/lang/constant/Constable;Ljava/lang/constant/ConstantDesc;"},
    {"java/lang/Integer",
        "Ljava/lang/Number;Ljava/lang/Comparable<Ljava/lang/Integer;>;Ljava/lang/constant/Constable;Ljava/lang/constant/ConstantDesc;"},
    {"java/lang/Long",
        "Ljava/lang/Number;Ljava/lang/Comparable<Ljava/lang/Long;>;Ljava/lang/constant/Constable;Ljava/lang/constant/ConstantDesc;"},
    {"java/lang/Short", "Ljava/lang/Number;Ljava/lang/Comparable<Ljava/lang/Short;>;Ljava/lang/constant/Constable;"},
    {"java/lang/StackWalker$Option", "Ljava/lang/Enum<Ljava/lang/StackWalker$Option;>;"},
    {"java/lang/String",
        "Ljava/lang/Object;Ljava/io/Serializable;Ljava/lang/Comparable<Ljava/lang/String;>;Ljava/lang/CharSequence;Ljava/lang/constant/Constable;Ljava/lang/constant/ConstantDesc;"},
    {"java/lang/StringBuffer",
        "Ljava/lang/AbstractStringBuilder;Ljava/lang/Appendable;Ljava/io/Serializable;Ljava/lang/Comparable<Ljava/lang/StringBuffer;>;Ljava/lang/CharSequence;"},
    {"java/lang/StringBuilder",
        "Ljava/lang/AbstractStringBuilder;Ljava/lang/Appendable;Ljava/io/Serializable;Ljava/lang/Comparable<Ljava/lang/StringBuilder;>;Ljava/lang/CharSequence;"},
    {"java/lang/module/ModuleDescriptor",
        "Ljava/lang/Object;Ljava/lang/Comparable<Ljava/lang/module/ModuleDescriptor;>;"},
    {"java/lang/reflect/AccessFlag", "Ljava/lang/Enum<Ljava/lang/reflect/AccessFlag;>;"},
    {"java/lang/reflect/Constructor", "<T:Ljava/lang/Object;>Ljava/lang/reflect/Executable;"},
    {"java/lang/reflect/TypeVariable",
        "<D::Ljava/lang/reflect/GenericDeclaration;>Ljava/lang/Object;Ljava/lang/reflect/Type;Ljava/lang/reflect/AnnotatedElement;"},
    {"java/time/format/FormatStyle", "Ljava/lang/Enum<Ljava/time/format/FormatStyle;>;"},
    {"java/time/temporal/ChronoUnit",
        "Ljava/lang/Enum<Ljava/time/temporal/ChronoUnit;>;Ljava/time/temporal/TemporalUnit;"},
    {"java/util/List", "<E:Ljava/lang/Object;>Ljava/lang/Object;Ljava/util/SequencedCollection<TE;>;"},
    {"java/util/Locale$Category", "Ljava/lang/Enum<Ljava/util/Locale$Category;>;"},
    {"java/util/Map", "<K:Ljava/lang/Object;V:Ljava/lang/Object;>Ljava/lang/Object;"},
    {"java/util/Optional", "<T:Ljava/lang/Object;>Ljava/lang/Object;"},
    {"java/util/Set", "<E:Ljava/lang/Object;>Ljava/lang/Object;Ljava/util/Collection<TE;>;"},
    {"java/util/concurrent/TimeUnit", "Ljava/lang/Enum<Ljava/util/concurrent/TimeUnit;>;"},
    {"java/util/concurrent/atomic/AtomicReference", "<V:Ljava/lang/Object;>Ljava/lang/Object;Ljava/io/Serializable;"},
    {"java/util/stream/Collector",
        "<T:Ljava/lang/Object;A:Ljava/lang/Object;R:Ljava/lang/Object;>Ljava/lang/Object;"},
    {"java/util/stream/Collector$Characteristics", "Ljava/lang/Enum<Ljava/util/stream/Collector$Characteristics;>;"},
    {"java/util/stream/IntStream",
        "Ljava/lang/Object;Ljava/util/stream/BaseStream<Ljava/lang/Integer;Ljava/util/stream/IntStream;>;"},
    {"java/util/stream/Stream",
        "<T:Ljava/lang/Object;>Ljava/lang/Object;Ljava/util/stream/BaseStream<TT;Ljava/util/stream/Stream<TT;>;>;"},
};

void spacebound_register_class_signature(spacebound_class_t *cls, const char *text) {
    class_signature_t *entry = malloc(sizeof(class_signature_t));
    if (!entry) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    class_signature_t **bucket = &class_signatures[address_hash(cls) & 1023];
    *entry = (class_signature_t){*bucket, cls, text};
    *bucket = entry;
}

static const char *class_signature(spacebound_class_t *cls) {
    for (class_signature_t *entry = class_signatures[address_hash(cls) & 1023]; entry; entry = entry->next) {
        if (entry->cls == cls) {
            return entry->text;
        }
    }
    for (size_t i = 0; i < sizeof(builtin_signatures) / sizeof(builtin_signatures[0]); i++) {
        if (strcmp(builtin_signatures[i].name, cls->name) == 0) {
            return builtin_signatures[i].text;
        }
    }
    return NULL;
}

// Class.getGenericSignature0: the generic signature text, or NULL when the
// class has none. A class whose signature is only in a compiled class has it
// in the signature table; builtin stand-ins use the measured table too.
void *spacebound_class_generic_signature(void *token) {
    if (!token) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *text = class_signature(token);
    return text ? spacebound_new_string(text, (int)strlen(text)) : NULL;
}

// HashMap.comparableClassFor and ConcurrentHashMap's copy of it.
void *spacebound_comparable_class_for(void *key) {
    if (!key) {
        return NULL;
    }
    spacebound_class_t *cls = *(spacebound_class_t **)key;
    if (cls == &spacebound_String_class || cls == &spacebound_Integer_class
        || cls == &spacebound_Long_class || cls == &spacebound_Short_class
        || cls == &spacebound_Byte_class || cls == &spacebound_Character_class
        || cls == &spacebound_Float_class || cls == &spacebound_Double_class
        || cls == &spacebound_Boolean_class)
    {
        return cls;
    }
    return class_set_contains(&self_comparable, cls) ? cls : NULL;
}

// The end of the class type that starts at `text` in a signature.
static const char *signature_type_end(const char *text) {
    int depth = 0;
    while (*text && (*text != ';' || depth > 0)) {
        depth += *text == '<' ? 1 : *text == '>' ? -1 : 0;
        text++;
    }
    return *text ? text + 1 : text;
}

// The interfaces of a class that the runtime defines, from its signature.
// A superclass and the interfaces of the classes that are not generic and
// extend and implement nothing generic, so they have no signature.
static const char *builtin_supertypes(spacebound_class_t *cls) {
    static const struct {
        spacebound_class_t *cls;
        const char *text;
    } table[] = {
        {&spacebound_Throwable_class, "Ljava/lang/Object;Ljava/io/Serializable;"},
        {&spacebound_Number_class, "Ljava/lang/Object;Ljava/io/Serializable;"},
        {&spacebound_LoggingLevel_class, "Ljava/lang/Object;Ljava/io/Serializable;"},
        {&spacebound_DynamicProxy_class, "Ljava/lang/Object;Ljava/io/Serializable;"},
        {&spacebound_Locale_class, "Ljava/lang/Object;Ljava/lang/Cloneable;Ljava/io/Serializable;"},
        {&spacebound_Thread_class, "Ljava/lang/Object;Ljava/lang/Runnable;"},
        {&spacebound_Module_class, "Ljava/lang/Object;Ljava/lang/reflect/AnnotatedElement;"},
        {&spacebound_AccessibleObject_class, "Ljava/lang/Object;Ljava/lang/reflect/AnnotatedElement;"},
        {&spacebound_GenericDeclaration_class, "Ljava/lang/Object;Ljava/lang/reflect/AnnotatedElement;"},
        {&spacebound_Parameter_class, "Ljava/lang/Object;Ljava/lang/reflect/AnnotatedElement;"},
        {&spacebound_RecordComponent_class, "Ljava/lang/Object;Ljava/lang/reflect/AnnotatedElement;"},
        {&spacebound_Module_class, "Ljava/lang/Object;Ljava/lang/reflect/AnnotatedElement;"},
        {&module_descriptor_class, "Ljava/lang/Object;Ljava/lang/Comparable<Ljava/lang/module/ModuleDescriptor;>;"},
        {&var_handle_class, "Ljava/lang/Object;Ljava/lang/constant/Constable;"},
        {&thread_group_class, "Ljava/lang/Object;Ljava/lang/Thread$UncaughtExceptionHandler;"},
        {&AbstractStringBuilder_class, "Ljava/lang/Object;Ljava/lang/Appendable;Ljava/lang/CharSequence;"},
        {&spacebound_Executable_class,
            "Ljava/lang/reflect/AccessibleObject;Ljava/lang/reflect/Member;Ljava/lang/reflect/GenericDeclaration;"},
        {&spacebound_Field_class, "Ljava/lang/reflect/AccessibleObject;Ljava/lang/reflect/Member;"},
        {&spacebound_AppClassLoader_class, "Ljava/lang/ClassLoader;"},
        {&spacebound_PlatformClassLoader_class, "Ljava/lang/ClassLoader;"},
    };
    static spacebound_class_t *const none[] = {
        &spacebound_Object_class, &spacebound_Annotation_class, &spacebound_Serializable_class,
        &spacebound_Cloneable_class, &spacebound_CharSequence_class, &spacebound_Type_class,
        &spacebound_Method_class, &spacebound_Runtime_class, &spacebound_StackWalker_class, &spacebound_Void_class,
        &spacebound_Optional_class, &spacebound_Constructor_class, &spacebound_Comparable_class, &spacebound_Map_class,
        &module_layer_class, &module_configuration_class, &module_reference_class, &resolved_module_class,
        &method_lookup_class,
    };
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        if (table[i].cls == cls) {
            return table[i].text;
        }
    }
    for (size_t i = 0; i < sizeof(none) / sizeof(none[0]); i++) {
        if (none[i] == cls) {
            return "Ljava/lang/Object;";
        }
    }
    // Classes with only static methods, which have no object of a class here.
    if (strcmp(cls->name, "java/lang/System") == 0 || strcmp(cls->name, "java/lang/reflect/Array") == 0) {
        return "Ljava/lang/Object;";
    }
    // No other throwable of the runtime implements an interface.
    return spacebound_is_subclass(cls->name, "java/lang/Throwable") ? "Ljava/lang/Object;" : NULL;
}

static const char *signature_after_parameters(const char *text) {
    int depth = 0;
    if (*text == '<') {
        do {
            depth += *text == '<' ? 1 : *text == '>' ? -1 : 0;
            text++;
        } while (depth > 0);
    }
    return text;
}

// The interface at a place in the declaration of a class, for the caller to
// free. NULL past the last one.
static char *direct_interface_name(spacebound_class_t *cls, int index) {
    direct_iface_reg_t *direct = direct_interfaces_of(cls);
    if (direct) {
        return index < direct->count ? name_copy_n(direct->names[index], strlen(direct->names[index])) : NULL;
    }
    const char *text = class_signature(cls);
    if (!text) {
        text = builtin_supertypes(cls);
    }
    if (!text) {
        return NULL;
    }
    text = signature_type_end(signature_after_parameters(text));
    for (; *text && index > 0; index--) {
        text = signature_type_end(text);
    }
    return *text ? name_copy_n(text + 1, strcspn(text + 1, "<;")) : NULL;
}

// Classes that only the members of others name, sorted by name.
static const spacebound_outline_t *outlines;
static int outline_count;

void spacebound_register_outlines(const spacebound_outline_t *all, int count) {
    outlines = all;
    outline_count = count;
}

static int compare_outline(const void *name, const void *outline) {
    return strcmp(name, ((const spacebound_outline_t *)outline)->name);
}

static void add_all_interfaces(const char *name, const char **all, int *count) {
    for (int i = 0; i < *count; i++) {
        if (strcmp(all[i], name) == 0) {
            return;
        }
    }
    ensure_registered(name);
    reg_t *known = find_registered(name);
    if (!known || *count == 256) {
        return;
    }
    all[(*count)++] = known->cls->name;
    char *next;
    for (int i = 0; (next = direct_interface_name(known->cls, i)); i++) {
        add_all_interfaces(next, all, count);
        free(next);
    }
}

// Makes the class for an outline when something asks for it.
static spacebound_class_t *outlined_class(const char *name) {
    static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
    const spacebound_outline_t *outline = name && outline_count
        ? bsearch(name, outlines, (size_t)outline_count, sizeof(*outlines), compare_outline) : NULL;
    if (!outline) {
        return NULL;
    }
    // Before the lock, because these can be outlines too.
    spacebound_class_t *super = sb_lookup_class(outline->superclass ? outline->superclass : "java/lang/Object");
    int count = 0;
    for (const char *c = outline->interfaces; *c; c++) {
        count += *c == ';';
    }
    const char **direct = reflect_table(count, sizeof(char *));
    const char *text = outline->interfaces;
    for (int i = 0; i < count; i++) {
        size_t length = strcspn(text, ";");
        direct[i] = reflect_text(text, length, "");
        sb_lookup_class(direct[i]);
        text += length + 1;
    }
    pthread_mutex_lock(&mu);
    reg_t *known = find_registered(name);
    if (known) {
        pthread_mutex_unlock(&mu);
        return known->cls;
    }
    spacebound_class_t *cls = reflect_table(0, sizeof(spacebound_class_t));
    cls->cls = &spacebound_Class_class;
    cls->name = outline->name;
    cls->super = super;
    reflect_reg_t *reg = reflect_table(0, sizeof(reflect_reg_t));
    reg->bundle.declaring = cls;
    reg->bundle.class_modifiers = outline->modifiers & 0xFFFF;
    reg->is_outline = outline->modifiers & SPACEBOUND_ANNOTATED ? 2 : 1;
    add_reflection(reg);
    if (outline->enclosing) {
        spacebound_register_nesting(cls, outline->enclosing, 0, NULL, NULL);
    }
    spacebound_register_direct_interfaces(cls, direct, count);
    if (count) {
        // All interfaces, for checks of types.
        const char **all = reflect_table(256, sizeof(char *));
        int total = 0;
        for (int i = 0; i < count; i++) {
            add_all_interfaces(direct[i], all, &total);
        }
        spacebound_register_interfaces(cls, all, total);
    }
    spacebound_register_class(cls);
    pthread_mutex_unlock(&mu);
    return cls;
}

// Reflection would answer that such a class has no members.
static int refuses(void *token, int outline, const char *what) {
    reflect_reg_t *reg = token ? bundle_for(token) : NULL;
    if (!reg || reg->is_outline < outline) {
        return 0;
    }
    char text[700], name[512];
    size_t i = 0;
    for (; reg->bundle.declaring->name[i] && i + 1 < sizeof(name); i++) {
        name[i] = name_char(&reg->bundle.declaring->name[i]);
    }
    name[i] = 0;
    snprintf(text, sizeof(text), "the %s of %s are not in the program, because nothing in it uses the class", what, name);
    spacebound_throw_builtin("java/lang/UnsupportedOperationException", text);
    return 1;
}

static int refuses_members(void *token) { return refuses(token, 1, "members"); }
static int refuses_annotations(void *token) { return refuses(token, 2, "annotations"); }

static void *builtin_class_interfaces(spacebound_class_t *cls) {
    char what[1200];
    const char *text = class_signature(cls);
    if (!text) {
        text = builtin_supertypes(cls);
    }
    if (!text) {
        // A closure or a proxy, or a class whose interfaces are not known.
        snprintf(what, sizeof(what), "java/lang/Class.getInterfaces() for %s", cls->name);
        spacebound_trap_unimplemented_jdk(what);
        return NULL;
    }
    text = signature_type_end(signature_after_parameters(text));
    int count = 0;
    for (const char *at = text; *at; at = signature_type_end(at)) {
        count++;
    }
    void *array = spacebound_new_objarray(&spacebound_Class_class, count);
    for (int i = 0; i < count; i++) {
        char name[512];
        snprintf(name, sizeof(name), "%.*s", (int)strcspn(text + 1, "<;"), text + 1);
        text = signature_type_end(text);
        void *interface = sb_lookup_class(name);
        if (!interface) {
            snprintf(what, sizeof(what), "java/lang/Class.getInterfaces() for %s, whose %s is not in the program",
                cls->name, name);
            spacebound_trap_unimplemented_jdk(what);
        }
        ((void **)ARRAY_DATA(array))[i] = interface;
    }
    return array;
}

void *spacebound_class_get_interfaces(void *token) {
    spacebound_class_t *meta = token;
    if (!meta) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *classTok = sb_lookup_class("java/lang/Class");
    if (!classTok) {
        spacebound_trap_unimplemented_jdk("java/lang/Class.getInterfaces");
        return NULL;
    }
    if (class_token_is_prim(token)) {
        return spacebound_new_objarray(classTok, 0);
    }
    if (spacebound_is_array_class(token)) {
        void *arr = spacebound_new_objarray(classTok, 2);
        if (spacebound_pending) {
            return NULL;
        }
        void **slots = (void **)((uint8_t *)arr + sizeof(array_header_t));
        slots[0] = sb_lookup_class("java/lang/Cloneable");
        slots[1] = sb_lookup_class("java/io/Serializable");
        if (!slots[0] || !slots[1]) {
            spacebound_trap_unimplemented_jdk("java/lang/Class.getInterfaces");
            return NULL;
        }
        return arr;
    }
    direct_iface_reg_t *direct = direct_interfaces_of(meta);
    if (!direct) {
        return builtin_class_interfaces(meta);
    }
    const char **names = direct->names;
    int count = direct->count;
    void *arr = spacebound_new_objarray(classTok, count);
    if (spacebound_pending) {
        return NULL;
    }
    void **slots = (void **)((uint8_t *)arr + sizeof(array_header_t));
    spacebound_class_t **known = atomic_load_explicit(&direct->classes, memory_order_acquire);
    if (known) {
        memcpy(slots, known, (size_t)count * sizeof(void *));
        return arr;
    }
    for (int i = 0; i < count; i++) {
        spacebound_class_t *t = names[i] ? sb_lookup_class(names[i]) : NULL;
        if (!t) {
            // An uncompiled interface: the closed image cannot name it.
            char msg[640];
            snprintf(msg, sizeof(msg), "java/lang/Class.getInterfaces:%s",
                     names[i] ? names[i] : "<null>");
            spacebound_trap_unimplemented_jdk(msg);
            return NULL;
        }
        slots[i] = t;
    }
    spacebound_class_t **found = malloc((size_t)(count ? count : 1) * sizeof(void *));
    if (found) {
        memcpy(found, slots, (size_t)count * sizeof(void *));
        if (!atomic_compare_exchange_strong(&direct->classes, &known, found)) {
            free(found);
        }
    }
    return arr;
}

// A class that a generic signature names. The image may lack one that only
// signatures name.
void *spacebound_class_for_generic_type(void *name, int initialize, void *loader) {
    (void)initialize;
    (void)loader;
    char *binary = strdup(sb_string_utf8((string_t *)name));
    for (char *c = binary; *c; c++) {
        *c = *c == '.' ? '/' : *c;
    }
    spacebound_class_t *cls = sb_lookup_class(binary);
    if (!cls && !origin_of_binary(binary).module) {
        // The inputs do not have it.
        spacebound_throw_builtin("java/lang/ClassNotFoundException", sb_string_utf8((string_t *)name));
    } else if (!cls) {
        char what[600];
        snprintf(what, sizeof(what), "the generic type %s, which is not in the program", binary);
        spacebound_trap_unimplemented_jdk(what);
    }
    free(binary);
    return cls;
}

static const spacebound_generics_t *generics;

void spacebound_register_generics(const spacebound_generics_t *methods) {
    generics = methods;
}

static void require_generics(const char *what) {
    if (!generics) {
        spacebound_trap_unimplemented_jdk(what);
    }
}

static void *signature_string(const char *text) {
    return spacebound_new_string(text, (int)strlen(text));
}

// The ClassRepository of a class with a generic signature, else NULL. Also
// NULL if an exception is pending.
static void *class_generics(spacebound_class_t *cls, const char *what) {
    const char *signature = class_signature(cls);
    if (!signature) {
        return NULL;
    }
    void *known = reflect_memo(cls, MEMO_CLASS, 0);
    if (known) {
        return known;
    }
    require_generics(what);
    void *scope = generics->class_scope(cls);
    void *factory = spacebound_pending ? NULL : generics->factory(cls, scope);
    void *info = spacebound_pending ? NULL : generics->class_info(signature_string(signature), factory);
    return spacebound_pending ? NULL : keep_reflect_memo(cls, MEMO_CLASS, 0, info);
}

static void *no_type_parameters(const char *what) {
    spacebound_class_t *variable = sb_lookup_class("java/lang/reflect/TypeVariable");
    if (!variable) {
        spacebound_trap_unimplemented_jdk(what);
    }
    return spacebound_new_objarray(variable, 0);
}

void *spacebound_class_get_type_parameters(void *token) {
    static const char what[] = "java/lang/Class.getTypeParameters";
    if (!token) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    // Arrays and primitives declare no type variables.
    void *info = class_token_is_prim(token) || spacebound_is_array_class(token) ? NULL : class_generics(token, what);
    if (spacebound_pending) {
        return NULL;
    }
    return info ? generics->type_parameters(info) : no_type_parameters(what);
}

void *spacebound_class_generic_superclass(void *cls) {
    void *info = class_generics(cls, "java/lang/Class.getGenericSuperclass");
    if (spacebound_pending) {
        return NULL;
    }
    if (!info || spacebound_class_is_interface(cls)) {
        return spacebound_class_superclass(cls);
    }
    return generics->superclass(info);
}

void *spacebound_class_generic_interfaces(void *cls) {
    void *info = class_generics(cls, "java/lang/Class.getGenericInterfaces");
    if (spacebound_pending) {
        return NULL;
    }
    return info ? generics->interfaces(info) : spacebound_class_get_interfaces(cls);
}

static void *objarray_get(void *array, int index) {
    if (!array) {
        return NULL;
    }
    int len = array_length_of(array);
    if (index < 0 || index >= len) {
        spacebound_throw_aioobe(index, len);
        return NULL;
    }
    return ((void **)((uint8_t *)array + sizeof(array_header_t)))[index];
}

static int32_t read_int_obj(void *boxed) {
    return spacebound_integer_intvalue(boxed);
}

static void *read_obj_arg(void *boxed) {
    return boxed;
}

static spacebound_method_obj_t *method_from_entry(spacebound_class_t *declaring,
                                                spacebound_reflect_method_entry_t *e, int index) {
    spacebound_method_obj_t *m = alloc_struct(sizeof(spacebound_method_obj_t));
    m->cls = &spacebound_Method_class;
    m->declaring = declaring;
    m->name = e->name;
    m->descriptor = e->descriptor;
    m->is_static = e->is_static;
    m->sig_id = e->sig_id;
    m->fn = e->fn;
    m->index = index;
    m->modifiers = e->modifiers;
    m->accessible = 0;
    m->exceptions = e->exceptions;
    m->nexceptions = e->nexceptions;
    m->signature = e->signature;
    return m;
}

static spacebound_ctor_obj_t *ctor_from_entry(spacebound_class_t *declaring,
                                            spacebound_reflect_method_entry_t *e, int index) {
    spacebound_ctor_obj_t *c = alloc_struct(sizeof(spacebound_ctor_obj_t));
    c->cls = &spacebound_Constructor_class;
    c->declaring = declaring;
    c->descriptor = e->descriptor;
    c->sig_id = e->sig_id;
    c->fn = e->fn;
    c->index = index;
    c->modifiers = e->modifiers;
    c->accessible = 0;
    c->exceptions = e->exceptions;
    c->nexceptions = e->nexceptions;
    c->signature = e->signature;
    return c;
}

static spacebound_field_obj_t *field_from_entry(spacebound_class_t *declaring,
                                              spacebound_reflect_field_entry_t *e) {
    spacebound_field_obj_t *f = alloc_struct(sizeof(spacebound_field_obj_t));
    f->cls = &spacebound_Field_class;
    f->declaring = declaring;
    f->name = e->name;
    f->descriptor = e->descriptor;
    f->is_static = e->is_static;
    f->modifiers = e->modifiers;
    f->index = e->index;
    f->accessible = 0;
    f->signature = e->signature;
    f->place = e->place;
    return f;
}

static void *new_reflect_array(spacebound_class_t *elem, spacebound_class_t *declaring, int len,
                               void *(*make)(spacebound_class_t *, void *, int), void *table,
                               size_t entry_size) {
    void *arr = spacebound_new_objarray(elem, len);
    if (spacebound_pending) {
        return NULL;
    }
    void **slots = (void **)((uint8_t *)arr + sizeof(array_header_t));
    for (int i = 0; i < len; i++) {
        void *entry = (uint8_t *)table + entry_size * (size_t)i;
        slots[i] = make(declaring, entry, i);
        if (spacebound_pending) {
            return NULL;
        }
    }
    return arr;
}

static void *make_method(spacebound_class_t *declaring, void *entry, int index) {
    return method_from_entry(declaring, entry, index);
}

static void *make_ctor(spacebound_class_t *declaring, void *entry, int index) {
    return ctor_from_entry(declaring, entry, index);
}

static void *make_field(spacebound_class_t *declaring, void *entry, int index) {
    (void)index;
    return field_from_entry(declaring, entry);
}

void *spacebound_class_get_declared_methods(void *classToken) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_of(declaring);
    if (!reg || reg->bundle.nmethods == 0) {
        return spacebound_new_objarray(&spacebound_Method_class, 0);
    }
    return new_reflect_array(&spacebound_Method_class, declaring, reg->bundle.nmethods, make_method,
                             reg->bundle.methods, sizeof(spacebound_reflect_method_entry_t));
}

void *spacebound_class_get_declared_constructors(void *classToken) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_of(declaring);
    if (!reg || reg->bundle.nctors == 0) {
        return spacebound_new_objarray(&spacebound_Constructor_class, 0);
    }
    return new_reflect_array(&spacebound_Constructor_class, declaring, reg->bundle.nctors, make_ctor,
                             reg->bundle.ctors, sizeof(spacebound_reflect_method_entry_t));
}

// The JDK does not tell of some of its fields, see `fieldFilterMap` in its
// class Reflection.
static int is_hidden_field(const spacebound_class_t *cls, const char *field) {
    static const char *const all[] = {
        "jdk/internal/reflect/Reflection", "java/lang/reflect/AccessibleObject", "java/lang/ClassLoader",
        "java/lang/reflect/Constructor", "java/lang/reflect/Field", "java/lang/reflect/Method", "java/lang/Module"};
    if (strncmp(cls->name, "java/lang/", 10) != 0 && strncmp(cls->name, "jdk/", 4) != 0) {
        return 0;
    }
    for (size_t i = 0; i < sizeof(all) / sizeof(all[0]); i++) {
        if (strcmp(cls->name, all[i]) == 0) {
            return 1;
        }
    }
    return strcmp(cls->name, "java/lang/Class") == 0
        ? strcmp(field, "classLoader") == 0 || strcmp(field, "classData") == 0
        : strcmp(cls->name, "java/lang/System") == 0 && strcmp(field, "security") == 0;
}

void *spacebound_class_get_declared_fields(void *classToken) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_of(declaring);
    int hidden = 0;
    for (int i = 0; reg && i < reg->bundle.nfields; i++) {
        hidden += is_hidden_field(declaring, reg->bundle.fields[i].name);
    }
    if (!reg || reg->bundle.nfields == hidden) {
        return spacebound_new_objarray(&spacebound_Field_class, 0);
    }
    if (hidden) {
        void *array = spacebound_new_objarray(&spacebound_Field_class, reg->bundle.nfields - hidden);
        for (int i = 0, at = 0; i < reg->bundle.nfields && !spacebound_pending; i++) {
            if (!is_hidden_field(declaring, reg->bundle.fields[i].name)) {
                void *field = make_field(declaring, &reg->bundle.fields[i], i);
                ((void **)((uint8_t *)array + sizeof(array_header_t)))[at++] = field;
            }
        }
        return spacebound_pending ? NULL : array;
    }
    return new_reflect_array(&spacebound_Field_class, declaring, reg->bundle.nfields, make_field,
                             reg->bundle.fields, sizeof(spacebound_reflect_field_entry_t));
}

static nesting_t *nestings[1024];

void spacebound_register_nesting(
    spacebound_class_t *cls, const char *enclosing, int kind, const char *method, const char *descriptor) {
    nesting_t *entry = malloc(sizeof(nesting_t));
    if (!entry) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    nesting_t **bucket = &nestings[address_hash(cls) & 1023];
    *entry = (nesting_t){*bucket, cls, enclosing, kind, method, descriptor};
    *bucket = entry;
}

static const nesting_t *nesting_of(spacebound_class_t *cls) {
    for (nesting_t *entry = nestings[address_hash(cls) & 1023]; entry; entry = entry->next) {
        if (entry->cls == cls) {
            return entry;
        }
    }
    return NULL;
}

void *spacebound_class_enclosing_class(void *cls) {
    const nesting_t *nesting = nesting_of(cls);
    if (!nesting) {
        return NULL;
    }
    void *enclosing = sb_lookup_class(nesting->enclosing);
    if (!enclosing) {
        char what[600];
        snprintf(what, sizeof(what), "java/lang/Class.getEnclosingClass() for %s, which is not in the program",
            nesting->enclosing);
        spacebound_trap_unimplemented_jdk(what);
    }
    return enclosing;
}

typedef struct member_classes {
    struct member_classes *next;
    spacebound_class_t *cls;
    const char *names; // each with a semicolon after it
} member_classes_t;

static member_classes_t *member_classes[1024];

// Named classes of a class: its members, or those that may extend it.
static void add_class_names(member_classes_t **table, spacebound_class_t *cls, const char *names) {
    member_classes_t *entry = malloc(sizeof(member_classes_t));
    if (!entry) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    member_classes_t **bucket = &table[address_hash(cls) & 1023];
    *entry = (member_classes_t){*bucket, cls, names};
    *bucket = entry;
}

void spacebound_register_member_classes(spacebound_class_t *cls, const char *names) {
    add_class_names(member_classes, cls, names);
}

static member_classes_t *permitted_classes[1024];

void spacebound_register_permitted_classes(spacebound_class_t *cls, const char *names) {
    add_class_names(permitted_classes, cls, names);
}

static member_classes_t *nests[1024];

void spacebound_register_nest_members(spacebound_class_t *cls, const char *names) {
    add_class_names(nests, cls, names);
}

// Names with a semicolon after each, or NULL.
static void *class_names(member_classes_t **table, void *cls) {
    const member_classes_t *entry = table[address_hash(cls) & 1023];
    while (entry && entry->cls != cls) {
        entry = entry->next;
    }
    return entry ? spacebound_new_string(entry->names, (int)strlen(entry->names)) : NULL;
}

// The classes that a sealed one permits.
void *spacebound_class_permitted(void *cls) {
    return class_names(permitted_classes, cls);
}

// The other classes of a nest, by its host.
void *spacebound_class_nest_members(void *cls) {
    return class_names(nests, cls);
}

void *spacebound_class_member_classes(void *cls) {
    const member_classes_t *entry = member_classes[address_hash(cls) & 1023];
    while (entry && entry->cls != cls) {
        entry = entry->next;
    }
    const char *names = entry ? entry->names : "";
    int count = 0;
    for (const char *c = names; *c; c++) {
        count += *c == ';';
    }
    void *array = spacebound_new_objarray(&spacebound_Class_class, count);
    for (int i = 0; i < count; i++) {
        int length = (int)strcspn(names, ";");
        char name[1024];
        snprintf(name, sizeof(name), "%.*s", length, names);
        names += length + 1;
        void *member = sb_lookup_class(name);
        if (!member) {
            spacebound_throw_builtin("java/lang/NoClassDefFoundError", name);
            return NULL;
        }
        ((void **)ARRAY_DATA(array))[i] = member;
    }
    return array;
}

int spacebound_class_is_member(void *cls) {
    const nesting_t *nesting = nesting_of(cls);
    return nesting && nesting->kind == 0;
}

int spacebound_class_is_local(void *cls) {
    const nesting_t *nesting = nesting_of(cls);
    return nesting && nesting->kind == 1;
}

int spacebound_class_is_anonymous(void *cls) {
    const nesting_t *nesting = nesting_of(cls);
    return nesting && nesting->kind == 2;
}

void *spacebound_class_declaring_class(void *cls) {
    return spacebound_class_is_member(cls) ? spacebound_class_enclosing_class(cls) : NULL;
}

// The method or constructor around a class. Its class needs metadata of it.
static void *enclosing_executable(void *cls, int constructor) {
    const nesting_t *nesting = nesting_of(cls);
    if (!nesting || !nesting->method || (strcmp(nesting->method, "<init>") == 0) != constructor) {
        return NULL;
    }
    spacebound_class_t *enclosing = spacebound_class_enclosing_class(cls);
    reflect_reg_t *reg = bundle_of(enclosing);
    int count = !reg ? 0 : constructor ? reg->bundle.nctors : reg->bundle.nmethods;
    spacebound_reflect_method_entry_t *entries = !reg ? NULL : constructor ? reg->bundle.ctors : reg->bundle.methods;
    for (int i = 0; i < count; i++) {
        if (strcmp(entries[i].descriptor, nesting->descriptor) == 0
            && (constructor || strcmp(entries[i].name, nesting->method) == 0)) {
            return constructor ? (void *)ctor_from_entry(enclosing, &entries[i], i)
                               : (void *)method_from_entry(enclosing, &entries[i], i);
        }
    }
    char what[600];
    snprintf(what, sizeof(what), "java/lang/Class.getEnclosing%s() for %s.%s, which has no metadata",
        constructor ? "Constructor" : "Method", nesting->enclosing, nesting->method);
    spacebound_trap_unimplemented_jdk(what);
    return NULL;
}

void *spacebound_class_enclosing_method(void *cls) {
    return enclosing_executable(cls, 0);
}

void *spacebound_class_enclosing_constructor(void *cls) {
    return enclosing_executable(cls, 1);
}

static int token_param_type(spacebound_class_t *meta, const char **out_desc) {
    if (!meta || !meta->name) {
        return 0;
    }
    if (meta->name[0] == '[') {
        *out_desc = meta->name;
        return 1;
    }
    if (strcmp(meta->name, "int") == 0) {
        *out_desc = "I";
        return 1;
    }
    if (strcmp(meta->name, "boolean") == 0) {
        *out_desc = "Z";
        return 1;
    }
    if (strcmp(meta->name, "long") == 0) {
        *out_desc = "J";
        return 1;
    }
    if (strcmp(meta->name, "byte") == 0) {
        *out_desc = "B";
        return 1;
    }
    if (strcmp(meta->name, "char") == 0) {
        *out_desc = "C";
        return 1;
    }
    if (strcmp(meta->name, "short") == 0) {
        *out_desc = "S";
        return 1;
    }
    if (strcmp(meta->name, "float") == 0) {
        *out_desc = "F";
        return 1;
    }
    if (strcmp(meta->name, "double") == 0) {
        *out_desc = "D";
        return 1;
    }
    if (strcmp(meta->name, "void") == 0) {
        *out_desc = "V";
        return 1;
    }
    static __thread char *param_buf;
    size_t size = strlen(meta->name) + 3;
    free(param_buf);
    param_buf = malloc(size);
    if (!param_buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    snprintf(param_buf, size, "L%s;", meta->name);
    *out_desc = param_buf;
    return 1;
}

static int match_params(const char *descriptor, void *paramTypes, int paramCount) {
    if (!descriptor || descriptor[0] != '(') {
        return 0;
    }
    const char *p = descriptor + 1;
    for (int i = 0; i < paramCount; i++) {
        void *token = objarray_get(paramTypes, i);
        if (!token) {
            return 0;
        }
        const char *want = NULL;
        if (!token_param_type((spacebound_class_t *)token, &want)) {
            return 0;
        }
        if (want[0] == 'L') {
            if (p[0] != 'L') {
                return 0;
            }
            const char *end = strchr(p, ';');
            size_t length = end ? (size_t)(end + 1 - p) : 0;
            if (!end || strlen(want) != length || memcmp(want, p, length) != 0) {
                return 0;
            }
            p = end + 1;
        } else if (want[0] == '[') {
            if (strncmp(p, want, strlen(want)) != 0) {
                return 0;
            }
            p += strlen(want);
        } else {
            if (*p != want[0]) {
                return 0;
            }
            p++;
        }
    }
    return *p == ')';
}

static int name_equals(void *name, const char *expect) {
    if (!name || !expect) {
        return 0;
    }
    string_t *s = name;
    if ((size_t)sb_string_utf8_length(s) != strlen(expect)) {
        return 0;
    }
    return memcmp(sb_string_utf8(s), expect, (size_t)sb_string_utf8_length(s)) == 0;
}

// Without a name, for a constructor.
static void throw_no_such_method(void *cls, void *name, void *types, int count) {
    char *text = NULL;
    size_t size = 0;
    FILE *out = open_memstream(&text, &size);
    if (!out) {
        spacebound_throw_builtin("java/lang/NoSuchMethodException", NULL);
        return;
    }
    string_t *owner = spacebound_class_get_name(cls);
    string_t *method = name;
    fprintf(out, "%.*s.", sb_string_utf8_length(owner), sb_string_utf8(owner));
    fprintf(out, "%.*s(", method ? sb_string_utf8_length(method) : 6, method ? sb_string_utf8(method) : "<init>");
    for (int i = 0; i < count; i++) {
        void *type = objarray_get(types, i);
        string_t *type_name = type ? spacebound_class_get_name(type) : NULL;
        fprintf(out, "%s%.*s", i ? "," : "", type_name ? sb_string_utf8_length(type_name) : 4, type_name ? sb_string_utf8(type_name) : "null");
    }
    fprintf(out, ")");
    fclose(out);
    spacebound_throw_builtin("java/lang/NoSuchMethodException", text);
    free(text);
}

// Method.invoke and Constructor.newInstance.
void spacebound_throw_argument_count(int given, int expected) {
    char message[80];
    snprintf(message, sizeof(message), "wrong number of arguments: %d expected: %d", given < 0 ? 0 : given, expected);
    spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
}

int spacebound_array_length_or_zero(const void *array) {
    return array ? ((const array_header_t *)array)->length : 0;
}

void *spacebound_class_get_declared_method(void *classToken, void *name, void *paramTypes,
                                         int paramCount) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_of(declaring);
    if (!reg) {
        throw_no_such_method(classToken, name, paramTypes, paramCount);
        return NULL;
    }
    for (int i = 0; i < reg->bundle.nmethods; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.methods[i];
        if (!name_equals(name, e->name)) {
            continue;
        }
        if (!match_params(e->descriptor, paramTypes, paramCount)) {
            continue;
        }
        return method_from_entry(declaring, e, i);
    }
    throw_no_such_method(classToken, name, paramTypes, paramCount);
    return NULL;
}

void *spacebound_class_get_declared_constructor(void *classToken, void *paramTypes, int paramCount) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_of(declaring);
    if (!reg) {
        throw_no_such_method(classToken, NULL, paramTypes, paramCount);
        return NULL;
    }
    for (int i = 0; i < reg->bundle.nctors; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.ctors[i];
        if (!match_params(e->descriptor, paramTypes, paramCount)) {
            continue;
        }
        return ctor_from_entry(declaring, e, i);
    }
    throw_no_such_method(classToken, NULL, paramTypes, paramCount);
    return NULL;
}

void *spacebound_reflect_lookup_method(void *classToken, const char *name, const char *descriptor) {
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_of(declaring);
    if (!reg) {
        return NULL;
    }
    for (int i = 0; i < reg->bundle.nmethods; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.methods[i];
        if (strcmp(e->name, name) == 0 && strcmp(e->descriptor, descriptor) == 0) {
            return method_from_entry(declaring, e, i);
        }
    }
    return NULL;
}

void *spacebound_method_get_name(void *method) {
    spacebound_method_obj_t *m = method;
    if (!m || m->cls != &spacebound_Method_class || !m->name) {
        return LITERAL("");
    }
    if (m->index < 0) {
        return spacebound_new_string(m->name, (int)strlen(m->name));
    }
    void *known = reflect_memo(m->declaring, MEMO_METHOD_NAME, m->index);
    return known ? known : keep_reflect_memo(m->declaring, MEMO_METHOD_NAME, m->index,
        spacebound_new_string(m->name, (int)strlen(m->name)));
}

void *spacebound_ctor_get_name(void *ctor) {
    spacebound_ctor_obj_t *c = ctor;
    if (!c || c->cls != &spacebound_Constructor_class || !c->declaring) {
        return LITERAL("");
    }
    // Constructor.getName() is the declaring class's binary name, not "<init>".
    return spacebound_class_get_name(c->declaring);
}

void *spacebound_method_get_declaring_class(void *method) {
    spacebound_method_obj_t *m = method;
    if (!m || m->cls != &spacebound_Method_class) {
        return NULL;
    }
    return m->declaring;
}

void *spacebound_integer_valueof(int value);
void *spacebound_boolean_valueof(int v);

static void *call_invocation_handler(void *handler, void *proxy, void *method, void *args) {
    if (spacebound_slot_invocation_handler_invoke < 0 || !handler) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "InvocationHandler.invoke not linked");
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)handler;
    if (!meta || !meta->vtable || spacebound_slot_invocation_handler_invoke >= meta->vtable_len) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "InvocationHandler.invoke vtable");
        return NULL;
    }
    void *(*fn)(void *, void *, void *, void *) = (void *(*)(void *, void *, void *, void *))meta->vtable
        [spacebound_slot_invocation_handler_invoke];
    if (!fn) {
        spacebound_throw_builtin("java/lang/AbstractMethodError", NULL);
        return NULL;
    }
    return fn(handler, proxy, method, args);
}

typedef struct proxy_class {
    spacebound_class_t cls;
    int count;
    const char **names; // of the interfaces, in the order of the caller
    struct proxy_class *next;
} proxy_class_t;

static proxy_class_t *proxy_classes = NULL;

static void *proxy_class_alloc(size_t size) {
    void *p = calloc(1, size);
    if (!p) {
        fprintf(stderr, "spacebound: out of memory in proxy class\n");
        exit(1);
    }
    return p;
}

typedef struct {
    int64_t slot;
    void *fn;
} proxy_call_t;

typedef struct proxy_calls {
    spacebound_class_t *type;
    const proxy_call_t *calls;
    int count;
    struct proxy_calls *next;
} proxy_calls_t;

static proxy_calls_t *proxy_calls = NULL;

// The functions that call the methods of a JDK interface on a proxy, by their
// numbers in a vtable. Runs before `main`.
void spacebound_register_proxy_calls(void *type, const void *calls, int count) {
    proxy_calls_t *e = proxy_class_alloc(sizeof(proxy_calls_t));
    e->type = type;
    e->calls = calls;
    e->count = count;
    e->next = proxy_calls;
    proxy_calls = e;
}

static void set_proxy_call(void **table, int count, int slot, void *fn) {
    if (slot >= 0 && slot < count && !table[slot]) {
        table[slot] = fn;
    }
}

// Compiled code asks the handler by the name of the method. The table is for
// the functions here that call a JDK interface. Two methods can share a
// number if no class of the program has both; the first interface wins.
static void fill_proxy_table(spacebound_class_t *cls, const char **names, int count) {
    int size = 0;
    for (proxy_calls_t *e = proxy_calls; e; e = e->next) {
        for (int i = 0; i < e->count; i++) {
            size = e->calls[i].slot >= size ? (int)e->calls[i].slot + 1 : size;
        }
    }
    if (size == 0) {
        return;
    }
    void **table = proxy_class_alloc((size_t)size * sizeof(void *));
    set_proxy_call(table, size, spacebound_slot_tostring, (void *)spacebound_proxy_to_string);
    set_proxy_call(table, size, spacebound_slot_equals, (void *)spacebound_proxy_equals);
    set_proxy_call(table, size, spacebound_slot_hashcode, (void *)spacebound_proxy_hash);
    for (int i = 0; i < count; i++) {
        for (proxy_calls_t *e = proxy_calls; e; e = e->next) {
            for (int j = 0; strcmp(e->type->name, names[i]) == 0 && j < e->count; j++) {
                set_proxy_call(table, size, (int)e->calls[j].slot, e->calls[j].fn);
            }
        }
    }
    for (int i = 0; i < size; i++) {
        set_proxy_call(table, size, i, (void *)spacebound_trap_abstract);
    }
    cls->vtable = table;
    cls->vtable_len = size;
}

// The class of a proxy: one for each list of interfaces, as on the JVM. It
// lives as long as the program.
static spacebound_class_t *proxy_class_for(spacebound_class_t **ifaces, int count) {
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock);
    int made = 0;
    for (proxy_class_t *p = proxy_classes; p; p = p->next, made++) {
        int same = p->count == count;
        for (int i = 0; same && i < count; i++) {
            same = strcmp(p->names[i], ifaces[i]->name) == 0;
        }
        if (same) {
            pthread_mutex_unlock(&lock);
            return &p->cls;
        }
    }
    proxy_class_t *p = proxy_class_alloc(sizeof(proxy_class_t));
    p->count = count;
    p->names = proxy_class_alloc((size_t)count * sizeof(char *));
    // The class is in the package of an interface that is not public.
    const char *package = "jdk/proxy1/";
    int package_len = (int)strlen(package);
    int all = count;
    for (int i = 0; i < count; i++) {
        const char *name = ifaces[i]->name;
        p->names[i] = name;
        if (bundle_for(ifaces[i]) && !(spacebound_class_get_modifiers(ifaces[i]) & 0x0001)) {
            const char *slash = strrchr(name, '/');
            package = name;
            package_len = slash ? (int)(slash - name) + 1 : 0;
        }
        for (iface_reg_t *e = next_interfaces(ifaces[i], NULL); e; e = next_interfaces(ifaces[i], e)) {
            all += e->count;
        }
    }
    size_t size = (size_t)package_len + 24;
    char *name = proxy_class_alloc(size);
    snprintf(name, size, "%.*s$Proxy%d", package_len, package, made);
    // `spacebound_register_interfaces` wants the inherited ones too.
    const char **names = proxy_class_alloc((size_t)all * sizeof(char *));
    int filled = 0;
    for (int i = 0; i < count; i++) {
        names[filled++] = p->names[i];
        for (iface_reg_t *e = next_interfaces(ifaces[i], NULL); e; e = next_interfaces(ifaces[i], e)) {
            for (int j = 0; j < e->count && filled < all; j++) {
                names[filled++] = e->names[j];
            }
        }
    }
    p->cls = (spacebound_class_t){CLASS_HEADER, name, &spacebound_DynamicProxy_class, NULL, 0};
    fill_proxy_table(&p->cls, names, filled);
    spacebound_register_interfaces(&p->cls, names, filled);
    spacebound_register_direct_interfaces(&p->cls, p->names, count);
    register_builtin(&p->cls);
    p->next = proxy_classes;
    proxy_classes = p;
    pthread_mutex_unlock(&lock);
    return &p->cls;
}

/// Validates an interface array for `Proxy.getProxyClass` and
/// `Proxy.newProxyInstance`, then returns the one shared proxy class for it.
/// Sets an exception and returns NULL on invalid input.
static spacebound_class_t *proxy_class_from_array(void *loader, void *interfaceArray) {
    if (!interfaceArray) {
        spacebound_throw_builtin("java/lang/NullPointerException", "interfaces");
        return NULL;
    }
    int n = array_length_of(interfaceArray);
    if (n <= 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "no interfaces");
        return NULL;
    }
    spacebound_class_t **ifaces = calloc((size_t)n, sizeof(spacebound_class_t *));
    if (!ifaces) {
        fprintf(stderr, "spacebound: out of memory in proxy class validation\n");
        exit(1);
    }
    int valid = 0;
    for (int i = 0; i < n; i++) {
        void *tok = objarray_get(interfaceArray, i);
        if (!tok) {
            free(ifaces);
            spacebound_throw_builtin("java/lang/NullPointerException", "interfaces");
            return NULL;
        }
        spacebound_class_t *meta = (spacebound_class_t *)tok;
        if (!meta || !meta->name) {
            free(ifaces);
            spacebound_throw_builtin("java/lang/IllegalArgumentException", "not an interface");
            return NULL;
        }
        char name[512];
        size_t used = 0;
        for (const char *q = meta->name; *q && used + 1 < sizeof(name); q++) {
            name[used++] = *q == '/' ? '.' : *q;
        }
        name[used] = '\0';
        if (!spacebound_class_is_interface(meta)) {
            free(ifaces);
            char message[640];
            snprintf(message, sizeof(message), "%s is not an interface", name);
            spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
            return NULL;
        }
        for (int j = 0; j < valid; j++) {
            if (ifaces[j] == meta) {
                free(ifaces);
                char message[640];
                snprintf(message, sizeof(message), "repeated interface: %s", name);
                spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
                return NULL;
            }
        }
        ifaces[valid++] = meta;
    }
    if (!loader) {
        for (int i = 0; i < valid; i++) {
            if (spacebound_class_get_class_loader(ifaces[i])) {
                char buf[512];
                const char *binary = ifaces[i]->name ? ifaces[i]->name : "interface";
                size_t n = 0;
                for (const char *p = binary; *p && n + 1 < sizeof(buf); p++) {
                    buf[n++] = *p == '/' ? '.' : *p;
                }
                buf[n] = '\0';
                char message[640];
                snprintf(
                    message, sizeof(message),
                    "%s referenced from a method is not visible from class loader: null", buf);
                free(ifaces);
                spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
                return NULL;
            }
        }
    }
    spacebound_class_t *cls = proxy_class_for(ifaces, valid);
    free(ifaces);
    return cls;
}

void *spacebound_proxy_class(void *loader, void *interfaceArray) {
    return proxy_class_from_array(loader, interfaceArray);
}

void *spacebound_proxy_new_instance(void *loader, void *interfaceArray, void *handler) {
    if (!handler) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *cls = proxy_class_from_array(loader, interfaceArray);
    if (!cls || spacebound_pending) {
        return NULL;
    }
    spacebound_dynamic_proxy_t *p = alloc_struct(sizeof(spacebound_dynamic_proxy_t));
    p->cls = cls;
    p->handler = handler;
    p->native_fn = NULL;
    p->native_context = NULL;
    p->native_release = NULL;
    return p;
}

typedef struct {
    const char *name;
    const char *descriptor; // of the member's method, or NULL if the type has none
    char tag;
    const char *text;
    int64_t ivalue;
} annotation_slot_t;

// Annotation instances are proxies with a NULL handler and no native
// callback; the dispatcher is defined with the rest of the annotation
// machinery below. They start as every proxy does, because the code for
// proxies reads them as one.
typedef struct {
    spacebound_dynamic_proxy_t proxy;
    spacebound_class_t *anno_type;
    int nmembers;
    annotation_slot_t *slots; // in the order of the JVM
    void **values; // NULL until a member is read
} spacebound_annotation_t;

static void *annotation_invoke(
    spacebound_annotation_t *a, const char *name, const char *descriptor, void *args);

static int declares_method(spacebound_class_t *cls, const char *name, const char *descriptor) {
    reflect_reg_t *reg = bundle_for(cls);
    for (int i = 0; reg && i < reg->bundle.nmethods; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.methods[i];
        if (!e->is_static && strcmp(e->name, name) == 0 && strcmp(e->descriptor, descriptor) == 0) {
            return 1;
        }
    }
    return 0;
}

// The interface nearest to `cls` that declares the method. The first one
// wins, unless a later one extends it.
static spacebound_class_t *declaring_interface(
    spacebound_class_t *cls, const char *name, const char *descriptor) {
    if (declares_method(cls, name, descriptor)) {
        return cls;
    }
    spacebound_class_t *best = NULL;
    direct_iface_reg_t *direct = direct_interfaces_of(cls);
    for (int i = 0; direct && i < direct->count; i++) {
        spacebound_class_t *parent = sb_lookup_class(direct->names[i]);
        spacebound_class_t *found = parent ? declaring_interface(parent, name, descriptor) : NULL;
        if (found && (!best || (found != best && spacebound_class_is_assignable_from(best, found)))) {
            best = found;
        }
    }
    return best;
}

// The method that a proxy gives its handler: the one of the first of its
// interfaces that has it, wherever the caller found it. NULL if no reflection
// data describes it.
static void *proxy_method(spacebound_class_t *cls, const char *name, const char *descriptor) {
    if (declares_method(&spacebound_Object_class, name, descriptor)) {
        return spacebound_reflect_lookup_method(&spacebound_Object_class, name, descriptor);
    }
    direct_iface_reg_t *direct = direct_interfaces_of(cls);
    for (int i = 0; direct && i < direct->count; i++) {
        spacebound_class_t *type = sb_lookup_class(direct->names[i]);
        spacebound_class_t *found = type ? declaring_interface(type, name, descriptor) : NULL;
        if (found) {
            return spacebound_reflect_lookup_method(found, name, descriptor);
        }
    }
    return NULL;
}

void *spacebound_proxy_invoke(void *proxy, const char *ifaceBinary, const char *name,
                            const char *descriptor, void *args) {
    spacebound_dynamic_proxy_t *p = proxy;
    if (!p || !spacebound_object_is_dynamic_proxy(proxy)) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return NULL;
    }
    if (p->native_fn) {
        // Object's methods have their default identity behavior; the closure
        // answers the interface's own methods.
        if (strcmp(name, "toString") == 0 && strcmp(descriptor, "()Ljava/lang/String;") == 0) {
            char text[64];
            int length = snprintf(text, sizeof text, "spacebound.proxy@%lx", (unsigned long)((uintptr_t)proxy & 0xffffffffu));
            return spacebound_new_string(text, length);
        }
        if (strcmp(name, "hashCode") == 0 && strcmp(descriptor, "()I") == 0) {
            return spacebound_integer_valueof(address_identity_hash(proxy));
        }
        if (strcmp(name, "equals") == 0 && strcmp(descriptor, "(Ljava/lang/Object;)Z") == 0) {
            void *other = args ? objarray_get(args, 0) : NULL;
            return spacebound_boolean_valueof(other == proxy);
        }
        int count = args ? array_length_of(args) : 0;
        void **references = count > 0 ? malloc(sizeof(void *) * (size_t)count) : NULL;
        if (count > 0 && !references) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        for (int i = 0; i < count; i++) {
            references[i] = spacebound_library_reference(objarray_get(args, i));
        }
        void *result_reference = p->native_fn(p->native_context, name, descriptor, references, count);
        for (int i = 0; i < count; i++) {
            spacebound_library_release(references[i]);
        }
        free(references);
        void *result = result_reference ? spacebound_library_object(result_reference) : NULL;
        if (result_reference) {
            spacebound_library_release(result_reference);
        }
        return result;
    }
    if (!p->handler) {
        return annotation_invoke(
            (spacebound_annotation_t *)proxy, name, descriptor, args);
    }
    // As on the JVM, the call has no array when the method has no parameters.
    if (args && array_length_of(args) == 0) {
        args = NULL;
    }
    void *method = proxy_method(p->cls, name, descriptor);
    spacebound_class_t *declaring = method ? NULL : sb_lookup_class(ifaceBinary);
    if (!method && !declaring) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "proxy interface not in image");
        return NULL;
    }
    if (!method) {
        spacebound_method_obj_t *m = alloc_struct(sizeof(spacebound_method_obj_t));
        m->cls = &spacebound_Method_class;
        m->declaring = declaring;
        m->name = name;
        m->descriptor = descriptor;
        m->is_static = 0;
        m->sig_id = SPACEBOUND_SIG_UNSUPPORTED;
        m->fn = NULL;
        m->index = -1;
        method = m;
    }
    return call_invocation_handler(p->handler, proxy, method, args);
}

// What a handler returned for a method whose type is a class other than
// Object.
void *spacebound_proxy_result(void *result, const char *type) {
    if (spacebound_pending) {
        return NULL;
    }
    spacebound_check_cast(result, type);
    return spacebound_pending ? NULL : result;
}

// The same for a primitive type, by its letter in a descriptor.
int64_t spacebound_proxy_primitive(void *result, int kind) {
    static const struct { char kind; const char *box, *method; } boxes[] = {
        {'Z', "java/lang/Boolean", "java.lang.Boolean.booleanValue()"},
        {'B', "java/lang/Byte", "java.lang.Byte.byteValue()"},
        {'C', "java/lang/Character", "java.lang.Character.charValue()"},
        {'S', "java/lang/Short", "java.lang.Short.shortValue()"},
        {'I', "java/lang/Integer", "java.lang.Integer.intValue()"},
        {'J', "java/lang/Long", "java.lang.Long.longValue()"},
        {'F', "java/lang/Float", "java.lang.Float.floatValue()"},
        {'D', "java/lang/Double", "java.lang.Double.doubleValue()"},
    };
    size_t i = 0;
    while (boxes[i].kind != kind) {
        i++;
    }
    if (spacebound_pending) {
        return 0;
    }
    if (!result) {
        char message[256];
        snprintf(message, sizeof(message),
                 "Cannot invoke \"%s\" because the return value of "
                 "\"java.lang.reflect.InvocationHandler.invoke(Object, java.lang.reflect.Method, Object[])\" is null",
                 boxes[i].method);
        spacebound_throw_builtin("java/lang/NullPointerException", message);
        return 0;
    }
    spacebound_check_cast(result, boxes[i].box);
    if (spacebound_pending) {
        return 0;
    }
    return kind == 'J' || kind == 'D' ? box_i64(result) : box_i32(result);
}

// Methods of Object, which the handler answers too.
void *spacebound_proxy_to_string(void *proxy) {
    return spacebound_proxy_invoke(proxy, "java/lang/Object", "toString", "()Ljava/lang/String;", NULL);
}

int spacebound_proxy_equals(void *proxy, void *other) {
    void *args = spacebound_new_objarray(&spacebound_Object_class, 1);
    ((void **)ARRAY_DATA(args))[0] = other;
    void *result = spacebound_proxy_invoke(proxy, "java/lang/Object", "equals", "(Ljava/lang/Object;)Z", args);
    return result ? spacebound_boolean_boolean_value(result) : 0;
}

int spacebound_proxy_hash(void *proxy) {
    void *result = spacebound_proxy_invoke(proxy, "java/lang/Object", "hashCode", "()I", NULL);
    return result ? spacebound_integer_intvalue(result) : 0;
}

// ---- Runtime annotations (RUNTIME retention only) ----

static void throw_type_not_present(const char *binaryName) {
    char buf[512];
    snprintf(buf, sizeof(buf), "%.400s", binaryName ? binaryName : "unknown");
    for (char *p = buf; *p; p++) {
        if (*p == '/') {
            *p = '.';
        }
    }
    spacebound_throw_builtin("java/lang/TypeNotPresentException", buf);
}

// Registry bundle for the class with this binary name, or NULL when the
// type is not in the image.
static reflect_reg_t *bundle_for_name(const char *binaryName) {
    if (!binaryName) {
        return NULL;
    }
    for (int attempt = 0; attempt < 2; attempt++) {
        for (reflect_reg_t *r = *reflect_name_bucket(binaryName); r; r = r->by_name) {
            if (strcmp(r->bundle.declaring->name, binaryName) == 0) {
                return r;
            }
        }
        if (attempt > 0) break;
        ensure_registered(binaryName);
    }
    return NULL;
}

// Visibility of annotations of this type: 1 when the annotation type's
// own @Retention names RUNTIME, 0 for anything else (CLASS, SOURCE, or
// absent, which defaults to CLASS), and -1 when the type is not in the
// image. Callers skip invisible rows like the JVM; only genuinely missing
// member types throw TypeNotPresentException.
static int annotation_visibility(const char *annoType) {
    reflect_reg_t *r = bundle_for_name(annoType);
    if (!r) {
        return -1;
    }
    for (int i = 0; i < r->bundle.nannos; i++) {
        spacebound_reflect_anno_entry_t *row = &r->bundle.annos[i];
        if (row->target != 'C') {
            continue;
        }
        if (strcmp(row->anno_type, "java/lang/annotation/Retention") != 0) {
            continue;
        }
        for (int j = 0; j < row->nmembers; j++) {
            if (strcmp(row->members[j].name, "value") != 0) {
                continue;
            }
            if (row->members[j].tag != 'e' || !row->members[j].svalue) {
                return 0;
            }
            const char *bar = strrchr(row->members[j].svalue, '|');
            const char *constant = bar ? bar + 1 : row->members[j].svalue;
            return strcmp(constant, "RUNTIME") == 0;
        }
        return 0;
    }
    return 0;
}

// Class token for an annotation member `Class` value descriptor.
static void *annotation_class_value(const char *descriptor) {
    if (!descriptor || !*descriptor) {
        throw_type_not_present(descriptor);
        return NULL;
    }
    if (descriptor[0] == 'L') {
        size_t len = strlen(descriptor);
        if (len < 3 || descriptor[len - 1] != ';') {
            throw_type_not_present(descriptor);
            return NULL;
        }
        char *binary = name_copy_n(descriptor + 1, len - 2);
        spacebound_class_t *meta = sb_lookup_class(binary);
        if (!meta) {
            throw_type_not_present(binary);
        }
        free(binary);
        return meta;
    }
    if (descriptor[0] == '[') {
        return spacebound_array_class(descriptor);
    }
    const char *name = NULL;
    switch (descriptor[0]) {
    case 'Z': name = "boolean"; break;
    case 'B': name = "byte"; break;
    case 'C': name = "char"; break;
    case 'S': name = "short"; break;
    case 'I': name = "int"; break;
    case 'J': name = "long"; break;
    case 'F': name = "float"; break;
    case 'D': name = "double"; break;
    case 'V': name = "void"; break;
    default: break;
    }
    if (!name) {
        throw_type_not_present(descriptor);
        return NULL;
    }
    return spacebound_primitive_class(spacebound_new_string(name, (int)strlen(name)));
}

static void *annotation_box(char tag, int64_t bits) {
    switch (tag) {
    case 'Z': return spacebound_boolean_valueof(bits ? 1 : 0);
    case 'B': return spacebound_byte_valueof((int)bits);
    case 'C': return spacebound_character_valueof((int)bits);
    case 'S': return spacebound_short_valueof((int)bits);
    case 'I': return spacebound_integer_valueof((int)bits);
    case 'J': return spacebound_long_valueof(bits);
    case 'F': return spacebound_float_valueof((int)bits);
    default: return spacebound_double_valueof(bits);
    }
}

static void *annotation_enum_value(const char *type, int type_length, const char *name, int name_length) {
    char *binary = name_copy_n(type, (size_t)type_length);
    spacebound_class_t *cls = lookup_class_by_name(binary);
    if (!cls) {
        throw_type_not_present(binary);
    }
    free(binary);
    if (!cls) {
        return NULL;
    }
    return spacebound_enum_value_of(cls, spacebound_new_string(name, name_length));
}

// Parts of the text of a value: `<number>;` and `<length>;<bytes>`.
static int64_t read_annotation_number(const char **at) {
    char *end = NULL;
    int64_t value = strtoll(*at, &end, 10);
    *at = end + 1;
    return value;
}

static const char *read_annotation_text(const char **at, int *length) {
    *length = (int)read_annotation_number(at);
    const char *text = *at;
    *at += *length;
    return text;
}

static void *new_annotation(spacebound_class_t *type, const annotation_slot_t *given, int count);

static annotation_slot_t *alloc_annotation_slots(int count) {
    return alloc_kind((int64_t)sizeof(annotation_slot_t) * count, SB_GC_REFS);
}

static void skip_annotation_value(const char **at) {
    char tag = *(*at)++;
    int length = 0;
    int64_t count = 0;
    switch (tag) {
    case 'e':
        read_annotation_text(at, &length);
        // fall through
    case 's':
    case 'c':
        read_annotation_text(at, &length);
        break;
    case '@':
        read_annotation_text(at, &length);
        count = read_annotation_number(at);
        for (int64_t i = 0; i < count; i++) {
            read_annotation_text(at, &length);
            skip_annotation_value(at);
        }
        break;
    case '[':
        count = read_annotation_number(at);
        for (int64_t i = 0; i < count; i++) {
            skip_annotation_value(at);
        }
        break;
    default:
        read_annotation_number(at);
    }
}

static const char *copy_annotation_text(const char *text, int length) {
    char *copy = sb_alloc_atomic(length + 1);
    memcpy(copy, text, (size_t)length);
    copy[length] = '\0';
    return copy;
}

// `<type><count>;(<name><value>)*`
static void *read_annotation(const char **at) {
    int length = 0;
    const char *name = read_annotation_text(at, &length);
    char *binary = name_copy_n(name, (size_t)length);
    int count = (int)read_annotation_number(at);
    annotation_slot_t *given = alloc_annotation_slots(count + 1);
    for (int i = 0; i < count; i++) {
        annotation_slot_t *slot = &given[i];
        name = read_annotation_text(at, &length);
        slot->name = copy_annotation_text(name, length);
        slot->tag = *(*at)++;
        const char *start = *at;
        if (slot->tag == 's' || slot->tag == 'c') {
            const char *text = read_annotation_text(at, &length);
            slot->text = copy_annotation_text(text, length);
        } else if (slot->tag == 'e') {
            int constant_length = 0;
            const char *type = read_annotation_text(at, &length);
            const char *constant = read_annotation_text(at, &constant_length);
            size_t size = (size_t)length + (size_t)constant_length + 2;
            char *joined = malloc(size);
            if (!joined) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            int n = snprintf(joined, size, "%.*s|%.*s", length, type, constant_length, constant);
            slot->text = copy_annotation_text(joined, n);
            free(joined);
        } else if (slot->tag == '@' || slot->tag == '[') {
            slot->text = start;
            const char *value = start - 1;
            skip_annotation_value(&value);
            *at = value;
        } else {
            slot->ivalue = read_annotation_number(at);
        }
    }
    spacebound_class_t *type = sb_lookup_class(binary);
    if (!type) {
        throw_type_not_present(binary);
    }
    free(binary);
    if (!type) {
        return NULL;
    }
    return new_annotation(type, given, count);
}

// `<count>;<value>*`. The method's result has the type of an empty array.
static void *read_annotation_array(const char **at, const char *descriptor) {
    int count = (int)read_annotation_number(at);
    const char *type = descriptor ? strchr(descriptor, ')') : NULL;
    if (!type || type[1] != '[') {
        spacebound_throw_builtin("java/lang/IllegalStateException", "array for an annotation member of another type");
        return NULL;
    }
    type += 2;
    if (*type != 'L') {
        void *array = spacebound_new_primitive_array(*type, count);
        for (int i = 0; i < count; i++) {
            (*at)++;
            int64_t value = read_annotation_number(at);
            if (*type == 'J' || *type == 'D') {
                ((int64_t *)ARRAY_DATA(array))[i] = value;
            } else {
                array_set_int(array, *type, i, (int32_t)value);
            }
        }
        return array;
    }
    char *binary = name_copy_n(type + 1, strcspn(type + 1, ";"));
    spacebound_class_t *element = lookup_class_by_name(binary);
    if (!element) {
        throw_type_not_present(binary);
    }
    free(binary);
    if (!element) {
        return NULL;
    }
    void *array = spacebound_new_objarray(element, count);
    for (int i = 0; i < count && !spacebound_pending; i++) {
        char tag = *(*at)++;
        int length = 0;
        int name_length = 0;
        void *value = NULL;
        if (tag == '@') {
            value = read_annotation(at);
        } else {
            const char *text = read_annotation_text(at, &length);
            if (tag == 's') {
                value = spacebound_new_string(text, length);
            } else if (tag == 'c') {
                value = annotation_class_value(copy_annotation_text(text, length));
            } else {
                const char *name = read_annotation_text(at, &name_length);
                value = annotation_enum_value(text, length, name, name_length);
            }
        }
        ((void **)ARRAY_DATA(array))[i] = value;
    }
    return spacebound_pending ? NULL : array;
}

static void *annotation_slot_value(const annotation_slot_t *slot) {
    const char *text = slot->text ? slot->text : "";
    switch (slot->tag) {
    case 's': return spacebound_new_string(text, (int)strlen(text));
    case 'c': return annotation_class_value(text);
    case 'e': {
        const char *bar = strrchr(text, '|');
        return annotation_enum_value(text, (int)(bar - text), bar + 1, (int)strlen(bar + 1));
    }
    case '@': return read_annotation(&text);
    case '[': return read_annotation_array(&text, slot->descriptor);
    default: return annotation_box(slot->tag, slot->ivalue);
    }
}

static void fill_annotation_slot(annotation_slot_t *slot, const spacebound_reflect_anno_member_t *member) {
    slot->name = member->name;
    slot->tag = member->tag;
    slot->text = member->svalue;
    slot->ivalue = member->ivalue;
}

// Adds the defaults of the members that are not given. The JVM has the
// members with a default first, in the order of a HashMap, then the others in
// the order they are given.
static void *new_annotation(spacebound_class_t *type, const annotation_slot_t *given, int count) {
    reflect_reg_t *reg = bundle_of(type);
    int ndefaults = 0;
    for (int i = 0; reg && i < reg->bundle.nannos; i++) {
        ndefaults += reg->bundle.annos[i].target == 'D' && reg->bundle.annos[i].nmembers > 0;
    }
    annotation_slot_t *slots = alloc_annotation_slots(ndefaults + count + 1);
    unsigned buckets = 1;
    while (ndefaults > buckets * 3 / 4) {
        buckets *= 2;
    }
    int filled = 0;
    for (unsigned bucket = 0; ndefaults > 0 && bucket < buckets; bucket++) {
        for (int i = 0; i < reg->bundle.nannos; i++) {
            spacebound_reflect_anno_entry_t *row = &reg->bundle.annos[i];
            if (row->target != 'D' || row->nmembers == 0) {
                continue;
            }
            unsigned hash = (unsigned)spacebound_string_hash(spacebound_new_string(row->name, (int)strlen(row->name)));
            if (((hash ^ (hash >> 16)) & (buckets - 1)) == bucket) {
                annotation_slot_t *slot = &slots[filled++];
                fill_annotation_slot(slot, &row->members[0]);
                slot->name = row->name;
                slot->descriptor = row->descriptor;
            }
        }
    }
    for (int i = 0; i < count; i++) {
        int at = 0;
        while (at < filled && strcmp(slots[at].name, given[i].name) != 0) {
            at++;
        }
        const char *descriptor = at < filled ? slots[at].descriptor : NULL;
        for (int j = 0; !descriptor && reg && j < reg->bundle.nannos; j++) {
            spacebound_reflect_anno_entry_t *row = &reg->bundle.annos[j];
            if (row->target == 'D' && strcmp(row->name, given[i].name) == 0) {
                descriptor = row->descriptor;
            }
        }
        slots[at] = given[i];
        slots[at].descriptor = descriptor;
        filled += at == filled;
    }
    void **values = alloc_refs((size_t)filled + 1);
    spacebound_annotation_t *p = alloc_struct(sizeof(spacebound_annotation_t));
    p->proxy.cls = proxy_class_for(&type, 1);
    p->proxy.handler = NULL;
    p->proxy.native_fn = NULL;
    p->proxy.native_context = NULL;
    p->proxy.native_release = NULL;
    p->anno_type = type;
    p->nmembers = filled;
    p->slots = slots;
    p->values = values;
    return p;
}

static void *annotation_new_instance(
    spacebound_class_t *annoType, spacebound_reflect_anno_entry_t *row) {
    annotation_slot_t *given = alloc_annotation_slots(row->nmembers + 1);
    for (int i = 0; i < row->nmembers; i++) {
        fill_annotation_slot(&given[i], &row->members[i]);
    }
    return new_annotation(annoType, given, row->nmembers);
}

// The value of a member, which must not be handed out if it is an array. A
// class that is not in the program throws only when it is read, as on the JVM.
static void *annotation_value(spacebound_annotation_t *a, int index) {
    if (!a->values[index]) {
        a->values[index] = annotation_slot_value(&a->slots[index]);
    }
    return a->values[index];
}

void *spacebound_method_default_value(void *method) {
    spacebound_method_obj_t *m = method;
    reflect_reg_t *reg = bundle_of(m->declaring);
    for (int i = 0; reg && i < reg->bundle.nannos; i++) {
        spacebound_reflect_anno_entry_t *row = &reg->bundle.annos[i];
        if (row->target == 'D' && row->nmembers > 0 && strcmp(row->name, m->name) == 0) {
            annotation_slot_t slot = {0};
            fill_annotation_slot(&slot, &row->members[0]);
            slot.descriptor = row->descriptor;
            return annotation_slot_value(&slot);
        }
    }
    return NULL;
}

// Whether subclasses have the annotations of this type on their superclass.
static int annotation_is_inherited(const char *annoType) {
    reflect_reg_t *r = bundle_for_name(annoType);
    for (int i = 0; r && i < r->bundle.nannos; i++) {
        spacebound_reflect_anno_entry_t *row = &r->bundle.annos[i];
        if (row->target == 'C' && strcmp(row->anno_type, "java/lang/annotation/Inherited") == 0) {
            return 1;
        }
    }
    return 0;
}

// Visible annotation row of this type on the target, or NULL. Throws
// TypeNotPresentException when the annotation type is absent.
static spacebound_reflect_anno_entry_t *annotation_find(
    spacebound_class_t *owner, uint8_t target, const char *name, const char *descriptor,
    spacebound_class_t *annoType) {
    if (!annoType || !annoType->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (annotation_visibility(annoType->name) != 1) {
        return NULL;
    }
    reflect_reg_t *r = bundle_of(owner);
    if (!r) {
        return NULL;
    }
    for (int i = 0; i < r->bundle.nannos; i++) {
        spacebound_reflect_anno_entry_t *row = &r->bundle.annos[i];
        if (row->target != target) {
            continue;
        }
        if (target != 'C') {
            if (!row->name || !name || strcmp(row->name, name) != 0) {
                continue;
            }
            if ((row->descriptor || descriptor)
                && (!row->descriptor || !descriptor || strcmp(row->descriptor, descriptor) != 0)) {
                continue;
            }
        }
        if (strcmp(row->anno_type, annoType->name) != 0) {
            continue;
        }
        return row;
    }
    return NULL;
}

static void *annotation_get(
    spacebound_class_t *owner, uint8_t target, const char *name, const char *descriptor,
    void *annoToken) {
    if (!annoToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *annoType = annoToken;
    spacebound_reflect_anno_entry_t *row = annotation_find(owner, target, name, descriptor, annoType);
    if (!row) {
        return NULL;
    }
    return annotation_new_instance(annoType, row);
}

// The row on the class, or an inherited one on the closest superclass.
static spacebound_reflect_anno_entry_t *class_annotation_find(spacebound_class_t *cls, spacebound_class_t *type) {
    spacebound_reflect_anno_entry_t *row = annotation_find(cls, 'C', NULL, NULL, type);
    if (row || spacebound_pending || !annotation_is_inherited(type->name)) {
        return row;
    }
    while (!row && (cls = spacebound_class_superclass(cls))) {
        row = annotation_find(cls, 'C', NULL, NULL, type);
    }
    return row;
}

static int annotation_row_matches(
    spacebound_reflect_anno_entry_t *row, uint8_t target, const char *name, const char *descriptor) {
    if (row->target != target) {
        return 0;
    }
    if (target != 'C') {
        if (!row->name || !name || strcmp(row->name, name) != 0) {
            return 0;
        }
        if ((row->descriptor || descriptor)
            && (!row->descriptor || !descriptor || strcmp(row->descriptor, descriptor) != 0)) {
            return 0;
        }
    }
    return annotation_visibility(row->anno_type) == 1;
}

static void *annotations_from_rows(spacebound_reflect_anno_entry_t **rows, int count) {
    void *arr = spacebound_new_objarray(&spacebound_Annotation_class, count);
    for (int i = 0; i < count; i++) {
        ((void **)ARRAY_DATA(arr))[i] =
            annotation_new_instance(bundle_for_name(rows[i]->anno_type)->bundle.declaring, rows[i]);
    }
    return arr;
}

static spacebound_reflect_anno_entry_t **annotation_rows(int capacity) {
    spacebound_reflect_anno_entry_t **rows = malloc(sizeof(*rows) * (size_t)(capacity + 1));
    if (!rows) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    return rows;
}

static void *annotation_get_all(
    spacebound_class_t *owner, uint8_t target, const char *name, const char *descriptor) {
    reflect_reg_t *r = bundle_of(owner);
    int count = 0;
    spacebound_reflect_anno_entry_t **rows = annotation_rows(r ? r->bundle.nannos : 0);
    for (int i = 0; r && i < r->bundle.nannos; i++) {
        if (annotation_row_matches(&r->bundle.annos[i], target, name, descriptor)) {
            rows[count++] = &r->bundle.annos[i];
        }
    }
    void *arr = annotations_from_rows(rows, count);
    free(rows);
    return arr;
}

static int class_annotation_count(spacebound_class_t *cls) {
    int count = 0;
    for (; cls; cls = spacebound_class_superclass(cls)) {
        reflect_reg_t *r = bundle_of(cls);
        count += r ? r->bundle.nannos : 0;
    }
    return count;
}

// Those of the class and what it inherits. The JVM keeps them in a map: first
// the inherited ones, each replaced by the class's own of that type.
static int class_annotation_rows(spacebound_class_t *cls, spacebound_reflect_anno_entry_t **rows) {
    spacebound_class_t *superclass = spacebound_class_superclass(cls);
    int count = superclass ? class_annotation_rows(superclass, rows) : 0;
    int kept = 0;
    for (int i = 0; i < count; i++) {
        if (annotation_is_inherited(rows[i]->anno_type)) {
            rows[kept++] = rows[i];
        }
    }
    count = kept;
    reflect_reg_t *r = bundle_of(cls);
    for (int i = 0; r && i < r->bundle.nannos; i++) {
        spacebound_reflect_anno_entry_t *row = &r->bundle.annos[i];
        if (!annotation_row_matches(row, 'C', NULL, NULL)) {
            continue;
        }
        int at = 0;
        while (at < count && strcmp(rows[at]->anno_type, row->anno_type) != 0) {
            at++;
        }
        rows[at] = row;
        count += at == count;
    }
    return count;
}

static void *class_annotations(spacebound_class_t *cls) {
    spacebound_reflect_anno_entry_t **rows = annotation_rows(class_annotation_count(cls));
    int count = class_annotation_rows(cls, rows);
    void *arr = annotations_from_rows(rows, count);
    free(rows);
    return arr;
}

void *spacebound_class_get_annotation(void *classToken, void *annoToken) {
    if (refuses_annotations(classToken)) {
        return NULL;
    }
    if (!classToken || !annoToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_reflect_anno_entry_t *row = class_annotation_find(classToken, annoToken);
    return row ? annotation_new_instance(annoToken, row) : NULL;
}

void *spacebound_class_get_declared_annotation(void *classToken, void *annoToken) {
    return annotation_get(classToken, 'C', NULL, NULL, annoToken);
}

void *spacebound_class_get_annotations(void *classToken) {
    if (refuses_annotations(classToken)) {
        return NULL;
    }
    if (!classToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return class_annotations(classToken);
}

void *spacebound_class_get_declared_annotations(void *classToken) {
    return annotation_get_all(classToken, 'C', NULL, NULL);
}

int spacebound_class_is_annotation_present(void *classToken, void *annoToken) {
    if (!classToken || !annoToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return class_annotation_find(classToken, annoToken) != NULL;
}

void *spacebound_method_get_annotation(void *method, void *annoToken) {
    spacebound_method_obj_t *m = method;
    if (!m || m->cls != &spacebound_Method_class || !m->declaring) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return annotation_get(m->declaring, 'M', m->name, m->descriptor, annoToken);
}

void *spacebound_method_get_annotations(void *method) {
    spacebound_method_obj_t *m = method;
    if (!m || m->cls != &spacebound_Method_class || !m->declaring) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return annotation_get_all(m->declaring, 'M', m->name, m->descriptor);
}

int spacebound_method_is_annotation_present(void *method, void *annoToken) {
    spacebound_method_obj_t *m = method;
    if (!m || m->cls != &spacebound_Method_class || !m->declaring || !annoToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return annotation_find(m->declaring, 'M', m->name, m->descriptor, annoToken) != NULL;
}

void *spacebound_ctor_get_annotation(void *ctor, void *annoToken) {
    spacebound_ctor_obj_t *c = ctor;
    if (!c || c->cls != &spacebound_Constructor_class || !c->declaring) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return annotation_get(c->declaring, 'M', "<init>", c->descriptor, annoToken);
}

void *spacebound_ctor_get_annotations(void *ctor) {
    spacebound_ctor_obj_t *c = ctor;
    if (!c || c->cls != &spacebound_Constructor_class || !c->declaring) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return annotation_get_all(c->declaring, 'M', "<init>", c->descriptor);
}

int spacebound_ctor_is_annotation_present(void *ctor, void *annoToken) {
    spacebound_ctor_obj_t *c = ctor;
    if (!c || c->cls != &spacebound_Constructor_class || !c->declaring || !annoToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return annotation_find(c->declaring, 'M', "<init>", c->descriptor, annoToken) != NULL;
}

void *spacebound_field_get_annotation(void *field, void *annoToken) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class || !f->declaring) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return annotation_get(f->declaring, 'F', f->name, f->descriptor, annoToken);
}

void *spacebound_field_get_annotations(void *field) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class || !f->declaring) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return annotation_get_all(f->declaring, 'F', f->name, f->descriptor);
}

int spacebound_field_is_annotation_present(void *field, void *annoToken) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class || !f->declaring || !annoToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return annotation_find(f->declaring, 'F', f->name, f->descriptor, annoToken) != NULL;
}

static void *annotation_to_string(spacebound_annotation_t *a);

static int is_array_value(void *value) {
    const char *name = (*(spacebound_class_t **)value)->name;
    return name && name[0] == '[';
}

static int annotation_equals(spacebound_annotation_t *a, void *other) {
    spacebound_annotation_t *b = other;
    if (a == b) {
        return 1;
    }
    // A program's own implementation of the annotation type is not equal.
    if (!other || !spacebound_object_is_dynamic_proxy(other) || b->proxy.handler || b->proxy.native_fn
        || b->anno_type != a->anno_type
        || b->nmembers != a->nmembers) {
        return 0;
    }
    for (int i = 0; i < a->nmembers; i++) {
        int j = 0;
        while (j < b->nmembers && strcmp(a->slots[i].name, b->slots[j].name) != 0) {
            j++;
        }
        if (j == b->nmembers) {
            return 0;
        }
        void *left = annotation_value(a, i);
        void *right = spacebound_pending ? NULL : annotation_value(b, j);
        if (spacebound_pending
            || !(is_array_value(left) ? spacebound_arrays_equals(left, right) : spacebound_virtual_equals(left, right))) {
            return 0;
        }
    }
    return 1;
}

static int annotation_hash(spacebound_annotation_t *a) {
    unsigned h = 0;
    for (int i = 0; i < a->nmembers; i++) {
        const char *name = a->slots[i].name;
        unsigned term = 127u * (unsigned)spacebound_string_hash(spacebound_new_string(name, (int)strlen(name)));
        void *value = annotation_value(a, i);
        if (spacebound_pending) {
            return 0;
        }
        h += term ^ (unsigned)(is_array_value(value) ? spacebound_arrays_hash(value) : spacebound_virtual_hash(value));
    }
    return (int)h;
}

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} anno_str_t;

static void anno_str_append(anno_str_t *out, const char *s, size_t n) {
    if (out->len + n + 1 > out->cap) {
        size_t cap = out->cap ? out->cap * 2 : 128;
        while (cap < out->len + n + 1) {
            cap *= 2;
        }
        char *data = realloc(out->data, cap);
        if (!data) {
            fprintf(stderr, "spacebound: out of memory in annotation toString\n");
            exit(1);
        }
        out->data = data;
        out->cap = cap;
    }
    memcpy(out->data + out->len, s, n);
    out->len += n;
    out->data[out->len] = '\0';
}

static void anno_str_text(anno_str_t *out, const char *text) {
    anno_str_append(out, text, strlen(text));
}

static void anno_str_string(anno_str_t *out, void *string) {
    string_t *s = string;
    anno_str_append(out, sb_string_utf8(s), (size_t)sb_string_utf8_length(s));
}

static void anno_str_quoted_char(anno_str_t *out, int c) {
    char text[8];
    switch (c) {
    case '\b': anno_str_text(out, "\\b"); return;
    case '\f': anno_str_text(out, "\\f"); return;
    case '\n': anno_str_text(out, "\\n"); return;
    case '\r': anno_str_text(out, "\\r"); return;
    case '\t': anno_str_text(out, "\\t"); return;
    case '\'': anno_str_text(out, "\\'"); return;
    case '"': anno_str_text(out, "\\\""); return;
    case '\\': anno_str_text(out, "\\\\"); return;
    default:
        snprintf(text, sizeof(text), c >= ' ' && c <= '~' ? "%c" : "\\u%04x", c);
        anno_str_text(out, text);
    }
}

static void anno_str_floating(anno_str_t *out, double value, int is_float) {
    const char *suffix = is_float ? "f" : "";
    char text[64];
    if (value != value) {
        snprintf(text, sizeof(text), "0.0%s/0.0%s", suffix, suffix);
    } else if (value == HUGE_VAL || value == -HUGE_VAL) {
        snprintf(text, sizeof(text), "%s1.0%s/0.0%s", value < 0 ? "-" : "", suffix, suffix);
    } else {
        sb_format_fp(text, sizeof(text), value, is_float);
        strcat(text, suffix);
    }
    anno_str_text(out, text);
}

// A value as in source code. `type` is the letter of a primitive, or 'L'.
static void anno_str_value(anno_str_t *out, char type, int64_t bits, void *value) {
    char text[32];
    switch (type) {
    case 'Z': anno_str_text(out, bits ? "true" : "false"); return;
    case 'B': snprintf(text, sizeof(text), "(byte)0x%02x", (unsigned)bits & 0xffu); break;
    case 'C':
        anno_str_text(out, "'");
        anno_str_quoted_char(out, (int)bits & 0xffff);
        anno_str_text(out, "'");
        return;
    case 'S':
    case 'I': snprintf(text, sizeof(text), "%d", (int)bits); break;
    case 'J': snprintf(text, sizeof(text), "%lldL", (long long)bits); break;
    case 'F': {
        uint32_t half = (uint32_t)bits;
        float number;
        memcpy(&number, &half, sizeof(number));
        anno_str_floating(out, number, 1);
        return;
    }
    case 'D': {
        double number;
        memcpy(&number, &bits, sizeof(number));
        anno_str_floating(out, number, 0);
        return;
    }
    default: {
        spacebound_class_t *cls = *(spacebound_class_t **)value;
        if (cls == &spacebound_String_class) {
            anno_str_text(out, "\"");
            int length = spacebound_string_length(value);
            for (int i = 0; i < length; i++) {
                anno_str_quoted_char(out, spacebound_string_charat(value, i));
            }
            anno_str_text(out, "\"");
        } else if (cls == &spacebound_Class_class) {
            void *name = spacebound_class_get_canonical_name(value);
            if (name) {
                anno_str_string(out, name);
            } else {
                anno_str_text(out, "<no canonical name>");
            }
            anno_str_text(out, ".class");
        } else if (spacebound_object_is_dynamic_proxy(value)) {
            void *nested = annotation_to_string(value);
            if (nested) {
                anno_str_string(out, nested);
            }
        } else {
            anno_str_string(out, spacebound_enum_name(value));
        }
        return;
    }
    }
    anno_str_text(out, text);
}

static void anno_str_member(anno_str_t *out, const annotation_slot_t *slot, void *value) {
    if (!is_array_value(value)) {
        int is_primitive = strchr("ZBCSIJFD", slot->tag) != NULL;
        anno_str_value(out, is_primitive ? slot->tag : 'L', slot->ivalue, value);
        return;
    }
    char type = (*(spacebound_class_t **)value)->name[1];
    anno_str_text(out, "{");
    for (int i = 0; i < array_length_of(value) && !spacebound_pending; i++) {
        if (i > 0) {
            anno_str_text(out, ", ");
        }
        if (type == 'L') {
            anno_str_value(out, type, 0, objarray_get(value, i));
        } else if (type == 'J' || type == 'D') {
            anno_str_value(out, type, ((int64_t *)ARRAY_DATA(value))[i], NULL);
        } else {
            anno_str_value(out, type, array_int(value, type, i), NULL);
        }
    }
    anno_str_text(out, "}");
}

// `@pkg.Type(member=value, ...)`, as the JDK writes it.
static void *annotation_to_string(spacebound_annotation_t *a) {
    anno_str_t out = {NULL, 0, 0};
    void *type = spacebound_class_get_canonical_name(a->anno_type);
    anno_str_text(&out, "@");
    if (type) {
        anno_str_string(&out, type);
    } else {
        anno_str_text(&out, "<no canonical name>");
    }
    anno_str_text(&out, "(");
    for (int i = 0; i < a->nmembers && !spacebound_pending; i++) {
        if (i > 0) {
            anno_str_text(&out, ", ");
        }
        if (a->nmembers > 1 || strcmp(a->slots[i].name, "value") != 0) {
            anno_str_text(&out, a->slots[i].name);
            anno_str_text(&out, "=");
        }
        void *value = annotation_value(a, i);
        if (value) {
            anno_str_member(&out, &a->slots[i], value);
        }
    }
    anno_str_text(&out, ")");
    void *result = spacebound_pending ? NULL : sb_new_text(out.data, (int)out.len);
    free(out.data);
    return result;
}

static void *annotation_invoke(
    spacebound_annotation_t *a, const char *name, const char *descriptor, void *args) {
    (void)descriptor;
    if (strcmp(name, "annotationType") == 0) {
        return a->anno_type;
    }
    if (strcmp(name, "toString") == 0) {
        return annotation_to_string(a);
    }
    if (strcmp(name, "hashCode") == 0) {
        return spacebound_integer_valueof(annotation_hash(a));
    }
    if (strcmp(name, "equals") == 0) {
        void *other = NULL;
        if (args && array_length_of(args) > 0) {
            other = objarray_get(args, 0);
        }
        return spacebound_boolean_valueof(annotation_equals(a, other));
    }
    for (int i = 0; i < a->nmembers; i++) {
        if (strcmp(a->slots[i].name, name) == 0) {
            void *value = annotation_value(a, i);
            return value && is_array_value(value) ? spacebound_array_clone(value) : value;
        }
    }
    spacebound_throw_builtin(
        "java/lang/IllegalStateException", "annotation has no such member");
    return NULL;
}

static const char *nest_host_of(spacebound_class_t *c) {
    if (!c) {
        return NULL;
    }
    const char *hidden = hidden_part(c->name);
    if (hidden) {
        char owner[512];
        snprintf(owner, sizeof(owner), "%.*s", (int)(hidden - c->name), c->name);
        c = sb_lookup_class(owner) ? sb_lookup_class(owner) : c;
    }
    reflect_reg_t *reg = bundle_for(c);
    if (reg && reg->bundle.nest_host) {
        return reg->bundle.nest_host;
    }
    return c->name;
}

// Class.isHidden
int spacebound_class_is_hidden(void *cls) { return hidden_part(((spacebound_class_t *)cls)->name) != NULL; }

static int same_nest(spacebound_class_t *a, spacebound_class_t *b) {
    const char *ha = nest_host_of(a);
    const char *hb = nest_host_of(b);
    if (!ha || !hb) {
        return 0;
    }
    return strcmp(ha, hb) == 0;
}

// Class.getNestHost: a class outside of a nest is its own host.
void *spacebound_class_nest_host(void *cls) {
    const char *host = ((spacebound_class_t *)cls)->name[0] == '[' ? NULL : nest_host_of(cls);
    void *found = host ? lookup_class_by_name(host) : NULL;
    return found ? found : cls;
}

int spacebound_class_are_nest_mates(void *a, void *b) {
    return a == b || same_nest(a, b);
}

// The class that called the function of the runtime which wants to know, or
// NULL. The code that reflection calls methods with is in no trace. Never
// throws: unknown callers simply fail nest checks.
__attribute__((noinline)) static void *reflect_caller_class(void) {
    call_walk_t walk = WALK_FROM_HERE();
    trace_entry_t entry;
    call_place_t place;
    do {
        if (!next_call(&walk, &entry, &place)) {
            return NULL;
        }
    } while (is_reflection_get_caller(&place));
    char binary[512];
    dotted_to_binary(place.cls, binary, sizeof(binary));
    return sb_lookup_class(binary);
}

static int same_package(const char *a, const char *b) {
    const char *sa = strrchr(a, '/');
    const char *sb = strrchr(b, '/');
    size_t la = sa ? (size_t)(sa - a) : 0;
    size_t lb = sb ? (size_t)(sb - b) : 0;
    return la == lb && memcmp(a, b, la) == 0;
}

static int is_subclass_of(spacebound_class_t *c, spacebound_class_t *base) {
    for (; c; c = c->super) {
        if (c == base) {
            return 1;
        }
    }
    return 0;
}

static void member_refused(spacebound_class_t *declaring, int32_t modifiers);

// Class.getPackageName.
static void *package_of(spacebound_class_t *cls) {
    const char *last = strrchr(cls->name, '/');
    char dotted[256];
    snprintf(dotted, sizeof(dotted), "%.*s", last ? (int)(last - cls->name) : 0, cls->name);
    for (char *c = dotted; *c; c++) {
        *c = *c == '/' ? '.' : *c;
    }
    return spacebound_new_string(dotted, (int)strlen(dotted));
}

// Whether the code of one class can name another one: both are in one package,
// or the other one is public and its module exports its package.
static int class_visible(spacebound_class_t *caller, spacebound_class_t *cls) {
    if (!caller || caller == cls || !cls || same_package(caller->name, cls->name)) {
        return 1;
    }
    // A protected nested class is public in its class file.
    if (!(spacebound_class_get_modifiers(cls) & (0x0001 | 0x0004))) {
        return 0;
    }
    module_t *from = spacebound_class_get_module(caller), *module = spacebound_class_get_module(cls);
    // The program is in the unnamed module. The modules of the JDK are open to
    // each other here, as for setAccessible: the image does not have the
    // packages that they export to some modules only.
    return from == module || (from && from->name) || !module || !module->name
        || module_shares(module, package_of(cls), from, 0);
}

static int reflect_member_accessible(
    spacebound_class_t *declaring, int32_t modifiers, uint8_t accessible,
    void *recv, int is_static) {
    if (accessible) {
        return 1;
    }
    if (!class_visible(reflect_caller_class(), declaring)) {
        return 0;
    }
    if ((modifiers & 0x0001) != 0) {
        return 1;
    }
    // Nestmates may touch each other's private members without override.
    if ((modifiers & 0x0002) != 0) {
        void *caller = reflect_caller_class();
        return caller != NULL && same_nest(declaring, caller);
    }
    // Package-private members need the caller's package; protected members
    // additionally pass for callers subclassed from the declaring class.
    void *caller = reflect_caller_class();
    if (!caller) {
        return 0;
    }
    spacebound_class_t *ctok = caller;
    if (!declaring || !declaring->name || !ctok->name) {
        return 0;
    }
    if (same_package(declaring->name, ctok->name)) {
        return 1;
    }
    if ((modifiers & 0x0004) == 0 || !is_subclass_of(ctok, declaring)) {
        return 0;
    }
    // JLS 6.6.2.1: protected instance access through a cross-package
    // subclass needs a receiver of the caller's type. A null receiver
    // defers to the caller's NPE check.
    if (!is_static && recv != NULL && !spacebound_instanceof(recv, ctok->name)) {
        return 0;
    }
    return 1;
}

void spacebound_reflect_wrap_target(void);

// The program has the name of a member, but not its code.
void spacebound_throw_not_kept(spacebound_class_t *owner, const char *name, const char *descriptor) {
    char message[1024];
    snprintf(message, sizeof(message),
        "Spacebound did not keep %s.%s%s for reflection; name it in the reachability metadata, or build with "
        "--reflection=full", owner->name, name, descriptor);
    spacebound_throw_builtin("java/lang/IllegalStateException", message);
}

void *spacebound_reflect_call_without_code(
    spacebound_class_t *owner, const char *name, const char *descriptor, void *recv, void *args);

// A call of a method that has no entry (`index` -1): only a proxy can answer.
static void *call_without_entry(spacebound_method_obj_t *m, void *recv, void *args) {
    if (!recv || !spacebound_object_is_dynamic_proxy(recv) || !spacebound_instanceof(recv, m->declaring->name)) {
        spacebound_throw_not_kept(m->declaring, m->name, m->descriptor);
        return NULL;
    }
    void *result = spacebound_proxy_invoke(recv, m->declaring->name, m->name, m->descriptor, args);
    if (spacebound_pending) {
        spacebound_reflect_wrap_target();
        return NULL;
    }
    return result;
}

// Calls the method itself, also where the class of the receiver overrides it.
// The caller has checked that it may, and that the receiver is not null.
void *spacebound_reflect_call_exactly(void *method, void *recv, void *args) {
    spacebound_method_obj_t *m = method;
    if (m->index < 0) {
        spacebound_throw_not_kept(m->declaring, m->name, m->descriptor);
        return NULL;
    }
    reflect_reg_t *reg = bundle_of(m->declaring);
    if (reg && reg->bundle.calls & REFLECT_CALLS_METHODS) {
        return call_method(reg, m->index, recv, args, 1);
    }
    char text[1024];
    snprintf(text, sizeof(text), "a call of exactly %s.%s%s through reflection", m->declaring->name, m->name, m->descriptor);
    spacebound_throw_builtin("java/lang/UnsupportedOperationException", text);
    return NULL;
}

void *spacebound_reflect_method_invoke(void *method, void *recv, void *args) {
    spacebound_method_obj_t *m = method;
    if (!m || m->cls != &spacebound_Method_class) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return NULL;
    }
    if (!m->is_static && !recv) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException", m->accessible
                ? "Cannot invoke \"Object.getClass()\" because \"o\" is null"
                : "Cannot invoke \"Object.getClass()\" because \"obj\" is null");
        return NULL;
    }
    if (m->index < 0) {
        return call_without_entry(m, recv, args);
    }
    if (!reflect_member_accessible(m->declaring, m->modifiers, m->accessible, recv, m->is_static)) {
        member_refused(m->declaring, m->modifiers);
        return NULL;
    }
    reflect_reg_t *reg = bundle_of(m->declaring);
    if (reg && reg->bundle.calls & REFLECT_CALLS_METHODS) {
        return call_method(reg, m->index, recv, args, 0);
    }
    if (reg && reg->calls) {
        if (!m->is_static && !recv) {
            spacebound_throw_builtin("java/lang/NullPointerException", NULL);
            return NULL;
        }
        int number = reg->call_methods[m->index];
        if (number >= 0) {
            return call_described(reg->calls, number, m->is_static ? NULL : recv, args);
        }
    }
    // The handler of a proxy, or the values of an annotation, answer without
    // code for the method.
    if (recv && spacebound_object_is_dynamic_proxy(recv) && spacebound_instanceof(recv, m->declaring->name)) {
        return spacebound_reflect_call_without_code(m->declaring, m->name, m->descriptor, recv, args);
    }
    if (!m->fn || m->sig_id == SPACEBOUND_SIG_UNSUPPORTED) {
        spacebound_throw_not_kept(m->declaring, m->name, m->descriptor);
        return NULL;
    }
    if (!m->is_static && !recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    char returns = strchr(m->descriptor, ')')[1];
    switch (m->sig_id) {
    case SPACEBOUND_SIG_STATIC_SS: {
        void *arg = objarray_get(args, 0);
        void *(*fn)(void *) = m->fn;
        return fn(arg);
    }
    case SPACEBOUND_SIG_STATIC_V: {
        void (*fn)(void) = m->fn;
        fn();
        return NULL;
    }
    case SPACEBOUND_SIG_INST_II_I: {
        int a = read_int_obj(objarray_get(args, 0));
        int b = read_int_obj(objarray_get(args, 1));
        int32_t (*fn)(void *, int32_t, int32_t) = m->fn;
        return annotation_box(returns, fn(recv, a, b));
    }
    case SPACEBOUND_SIG_INST_V: {
        void (*fn)(void *) = m->fn;
        fn(recv);
        return NULL;
    }
    case SPACEBOUND_SIG_STATIC_I: {
        int32_t (*fn)(void) = m->fn;
        return annotation_box(returns, fn());
    }
    case SPACEBOUND_SIG_STATIC_II: {
        int a = read_int_obj(objarray_get(args, 0));
        int32_t (*fn)(int32_t) = m->fn;
        return annotation_box(returns, fn(a));
    }
    case SPACEBOUND_SIG_INST_I: {
        int32_t (*fn)(void *) = m->fn;
        return annotation_box(returns, fn(recv));
    }
    case SPACEBOUND_SIG_INST_S_S: {
        void *arg = read_obj_arg(objarray_get(args, 0));
        void *(*fn)(void *, void *) = m->fn;
        return fn(recv, arg);
    }
    case SPACEBOUND_SIG_INST_O_O: {
        void *arg = read_obj_arg(objarray_get(args, 0));
        void *(*fn)(void *, void *) = m->fn;
        return fn(recv, arg);
    }
    case SPACEBOUND_SIG_STATIC_S_I: {
        void *arg = read_obj_arg(objarray_get(args, 0));
        int32_t (*fn)(void *) = m->fn;
        return annotation_box(returns, fn(arg));
    }
    case SPACEBOUND_SIG_INST_S_V: {
        void *arg = read_obj_arg(objarray_get(args, 0));
        void (*fn)(void *, void *) = m->fn;
        fn(recv, arg);
        return NULL;
    }
    default:
        spacebound_throw_builtin("java/lang/IllegalStateException", "unsupported reflect signature");
        return NULL;
    }
}

// A ForkJoinTask that failed on another thread throws a new exception with the
// original as its cause. It takes a public constructor with a cause, or one
// without parameters, and looks for them with this. For an exception that the
// runtime makes itself, only that one constructor is in the answer.
void *spacebound_throwable_constructors(void *exception_class) {
    static const char *const with_cause[] = {
        "java/lang/Throwable", "java/lang/Exception", "java/lang/RuntimeException", "java/lang/Error",
        "java/lang/IllegalArgumentException", "java/lang/IllegalStateException",
        "java/lang/UnsupportedOperationException", "java/lang/SecurityException", "java/io/IOException",
        "java/util/ConcurrentModificationException", "java/util/NoSuchElementException"};
    static const char *const without[] = {
        "java/lang/ArithmeticException", "java/lang/NullPointerException", "java/lang/IndexOutOfBoundsException",
        "java/lang/ArrayIndexOutOfBoundsException", "java/lang/StringIndexOutOfBoundsException",
        "java/lang/NegativeArraySizeException", "java/lang/ClassCastException", "java/lang/ArrayStoreException",
        "java/lang/NumberFormatException", "java/lang/IllegalMonitorStateException",
        "java/lang/InterruptedException", "java/lang/AssertionError", "java/lang/StackOverflowError",
        "java/lang/OutOfMemoryError"};
    spacebound_class_t *cls = exception_class;
    reflect_reg_t *reg = bundle_for(cls);
    if (reg) {
        // The JDK gets no access to a class that is not public.
        return (reg->bundle.class_modifiers & 0x0005) ? spacebound_class_get_constructors(cls)
                                                      : spacebound_new_objarray(&spacebound_Constructor_class, 0);
    }
    const char *descriptor = NULL;
    for (size_t i = 0; i < sizeof(with_cause) / sizeof(with_cause[0]); i++) {
        if (strcmp(cls->name, with_cause[i]) == 0) {
            descriptor = "(Ljava/lang/Throwable;)V";
        }
    }
    for (size_t i = 0; i < sizeof(without) / sizeof(without[0]); i++) {
        if (strcmp(cls->name, without[i]) == 0) {
            descriptor = "()V";
        }
    }
    void *found = spacebound_new_objarray(&spacebound_Constructor_class, descriptor ? 1 : 0);
    if (descriptor && !spacebound_pending) {
        spacebound_reflect_method_entry_t entry = {
            .descriptor = descriptor, .sig_id = SPACEBOUND_SIG_THROWABLE, .modifiers = 0x0001};
        *(void **)((uint8_t *)found + sizeof(array_header_t)) = ctor_from_entry(cls, &entry, 0);
    }
    return found;
}

static void *new_wrapping_throwable(const spacebound_ctor_obj_t *ctor, void *args) {
    void *made = spacebound_new_builtin_exception(ctor->declaring->name);
    spacebound_throwable_fill(made);
    if (strcmp(ctor->descriptor, "()V") != 0) {
        void *cause = spacebound_reflect_args_elem(args, 0);
        spacebound_exception_init_msg(made, cause ? spacebound_virtual_tostring(cause) : NULL);
        spacebound_exception_set_cause(made, cause);
    }
    return made;
}

// ObjectInputStream creates an Externalizable instance through its public
// no-argument constructor.
void *spacebound_serialization_allocate_externalizable(void *cls) {
    if (!cls) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    void *object = spacebound_instance_without_constructor(NULL, cls, 0);
    if (!object || spacebound_pending) {
        return NULL;
    }
    spacebound_class_t *meta = (spacebound_class_t *)cls;
    reflect_reg_t *reg = bundle_of(meta);
    spacebound_reflect_method_entry_t *ctor = NULL;
    for (int i = 0; reg && i < reg->bundle.nctors; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.ctors[i];
        if (strcmp(e->descriptor, "()V") == 0) {
            ctor = e;
            break;
        }
    }
    if (!ctor || !ctor->fn) {
        char message[600];
        snprintf(message, sizeof(message), "%s; no valid constructor",
                 meta && meta->name ? meta->name : "?");
        spacebound_throw_builtin("java/io/InvalidClassException", message);
        return NULL;
    }
    void (*construct)(void *) = ctor->fn;
    construct(object);
    if (spacebound_pending) {
        return NULL;
    }
    return object;
}

// ObjectInputStream allocates a Throwable through the runtime's exception
// representation (or the subclass layout when it has fields).
void *spacebound_serialization_allocate_throwable(void *cls) {
    if (!cls) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *meta = (spacebound_class_t *)cls;
    const char *name = meta->name ? meta->name : "";
    spacebound_class_t *registered = sb_lookup_class(name);
    if (!registered) {
        registered = meta;
    }
    int64_t size = registered_instance_size(registered);
    if (!size) {
        size = 16;
    }
    initialize_class(registered);
    if (spacebound_pending) {
        return NULL;
    }
    spacebound_obj_t *object = spacebound_alloc(size);
    object->cls = registered;
    return object;
}

void spacebound_serialization_restore_throwable(void *exc, void *message, void *cause, void *suppressed) {
    if (!exc) {
        return;
    }
    spacebound_exception_init_msg(exc, message);
    spacebound_exception_set_cause(exc, cause);
    if (suppressed) {
        int count = array_length_of(suppressed);
        void **items = (void **)ARRAY_DATA(suppressed);
        for (int i = 0; i < count; i++) {
            spacebound_add_suppressed(exc, items[i]);
        }
    }
}

// Calls a serialization hook declared by `type` on `obj`.
// hook: 1 writeObject, 2 readObject, 3 readObjectNoData, 4 writeReplace,
// 5 readResolve, 6 writeExternal, 7 readExternal.
void *spacebound_serialization_invoke(void *type, void *obj, int hook, void *arg) {
    spacebound_class_t *cls = (spacebound_class_t *)type;
    if (!cls || !cls->name || !obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *name = "";
    const char *descriptor = "";
    switch (hook) {
    case 1: name = "writeObject"; descriptor = "(Ljava/io/ObjectOutputStream;)V"; break;
    case 2: name = "readObject"; descriptor = "(Ljava/io/ObjectInputStream;)V"; break;
    case 3: name = "readObjectNoData"; descriptor = "()V"; break;
    case 4: name = "writeReplace"; descriptor = "()Ljava/lang/Object;"; break;
    case 5: name = "readResolve"; descriptor = "()Ljava/lang/Object;"; break;
    case 6: name = "writeExternal"; descriptor = "(Ljava/io/ObjectOutput;)V"; break;
    case 7: name = "readExternal"; descriptor = "(Ljava/io/ObjectInput;)V"; break;
    default:
        spacebound_throw_builtin("java/lang/InternalError", "unknown serialization hook");
        return NULL;
    }
    reflect_reg_t *reg = bundle_for_name(cls->name);
    spacebound_reflect_method_entry_t *found = NULL;
    for (int i = 0; reg && i < reg->bundle.nmethods; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.methods[i];
        if (strcmp(e->name, name) == 0 && strcmp(e->descriptor, descriptor) == 0) {
            found = e;
            break;
        }
    }
    if (!found || !found->fn) {
        char message[600];
        snprintf(message, sizeof(message), "%s.%s%s is not kept in the image",
                 cls->name, name, descriptor);
        spacebound_throw_builtin("java/lang/InternalError", message);
        return NULL;
    }
    switch (hook) {
    case 1:
    case 2:
    case 6:
    case 7: {
        void (*fn)(void *, void *) = found->fn;
        fn(obj, arg);
        return NULL;
    }
    case 3: {
        void (*fn)(void *) = found->fn;
        fn(obj);
        return NULL;
    }
    case 4:
    case 5: {
        void *(*fn)(void *) = found->fn;
        return fn(obj);
    }
    default:
        return NULL;
    }
}

// ObjectInputStream creates a Serializable instance without running its own
// constructors. Only the no-argument constructor of its first
// non-serializable superclass runs, as on the JVM.
void *spacebound_serialization_allocate(void *cls) {
    if (!cls) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *first = (spacebound_class_t *)cls;
    while (first && first->name && spacebound_is_subclass(first->name, "java/io/Serializable")) {
        first = first->super;
    }
    void *object = spacebound_instance_without_constructor(NULL, cls, 0);
    if (!object || spacebound_pending) {
        return NULL;
    }
    if (!first || !first->name || strcmp(first->name, "java/lang/Object") == 0) {
        return object;
    }
    reflect_reg_t *reg = bundle_of(first);
    spacebound_reflect_method_entry_t *ctor = NULL;
    for (int i = 0; reg && i < reg->bundle.nctors; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.ctors[i];
        if (strcmp(e->descriptor, "()V") == 0) {
            ctor = e;
            break;
        }
    }
    if (!ctor || !ctor->fn) {
        char message[600];
        snprintf(message, sizeof(message), "%s; no valid constructor", first->name);
        spacebound_throw_builtin("java/io/InvalidClassException", message);
        return NULL;
    }
    void (*construct)(void *) = ctor->fn;
    construct(object);
    if (spacebound_pending) {
        return NULL;
    }
    return object;
}

void *spacebound_reflect_ctor_newInstance(void *ctor, void *args) {
    spacebound_ctor_obj_t *c = ctor;
    if (!c || c->cls != &spacebound_Constructor_class) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return NULL;
    }
    // Instantiation checks precede access checks (measured JDK order):
    // abstract and interface classes throw InstantiationException, enums
    // throw IllegalArgumentException, even for private constructors.
    reflect_reg_t *cpreg = bundle_for(c->declaring);
    int32_t cflags = cpreg ? cpreg->bundle.class_modifiers : 0;
    if ((cflags & 0x0400) != 0 || (cflags & 0x0200) != 0) {
        spacebound_throw_builtin("java/lang/InstantiationException", NULL);
        return NULL;
    }
    if ((cflags & 0x4000) != 0) {
        spacebound_throw_builtin(
            "java/lang/IllegalArgumentException", "Cannot reflectively create enum objects");
        return NULL;
    }
    if (!reflect_member_accessible(c->declaring, c->modifiers, c->accessible, NULL, 1)) {
        member_refused(c->declaring, c->modifiers);
        return NULL;
    }
    if (c->sig_id == SPACEBOUND_SIG_THROWABLE) {
        return new_wrapping_throwable(c, args);
    }
    reflect_reg_t *creg = bundle_of(c->declaring);
    if (creg && creg->bundle.calls & REFLECT_CALLS_CTORS) {
        return call_constructor(creg, c->index, args);
    }
    if (creg && creg->calls && creg->call_ctors[c->index] >= 0) {
        return call_described(creg->calls, creg->call_ctors[c->index], NULL, args);
    }
    if (!c->fn || c->sig_id != SPACEBOUND_SIG_INIT_V) {
        spacebound_throw_not_kept(c->declaring, "<init>", c->descriptor);
        return NULL;
    }
    int64_t object_size = registered_instance_size(c->declaring);
    void *o = spacebound_alloc(object_size ? object_size : 8);
    *(spacebound_class_t **)o = c->declaring;
    void (*fn)(void *) = c->fn;
    fn(o);
    if (spacebound_pending) {
        return NULL;
    }
    return o;
}

// ---------------------------------------------------------------------------
// Reflection primitive conversions, shared by Field/Method/Constructor.
// Each `to_*` enforces the exact wrapper set its target accepts (JVM
// widening rules); anything else, including null, is IllegalArgument.
// ---------------------------------------------------------------------------

static void reflect_iae(void) {
    spacebound_throw_builtin("java/lang/IllegalArgumentException", "argument type mismatch");
}

static int reflect_is(void *v, spacebound_class_t *cls) {
    return v != NULL && *(spacebound_class_t **)v == cls;
}

static int32_t reflect_payload32(void *v) {
    return ((int32_t *)((uint8_t *)v + 8))[0];
}

static int64_t reflect_payload64(void *v) {
    return ((int64_t *)((uint8_t *)v + 8))[0];
}

int spacebound_reflect_to_boolean(void *v) {
    if (!reflect_is(v, &spacebound_Boolean_class)) {
        reflect_iae();
        return 0;
    }
    return reflect_payload32(v) != 0 ? 1 : 0;
}

int spacebound_reflect_to_byte(void *v) {
    if (!reflect_is(v, &spacebound_Byte_class)) {
        reflect_iae();
        return 0;
    }
    return (int)(int8_t)reflect_payload32(v);
}

int spacebound_reflect_to_char(void *v) {
    if (!reflect_is(v, &spacebound_Character_class)) {
        reflect_iae();
        return 0;
    }
    return (int)(uint16_t)reflect_payload32(v);
}

int spacebound_reflect_to_short(void *v) {
    if (!reflect_is(v, &spacebound_Byte_class) && !reflect_is(v, &spacebound_Short_class)) {
        reflect_iae();
        return 0;
    }
    if (reflect_is(v, &spacebound_Byte_class)) {
        return (int)(int8_t)reflect_payload32(v);
    }
    return (int)(int16_t)reflect_payload32(v);
}

int spacebound_reflect_to_int(void *v) {
    if (reflect_is(v, &spacebound_Byte_class)) {
        return (int)(int8_t)reflect_payload32(v);
    }
    if (reflect_is(v, &spacebound_Short_class)) {
        return (int)(int16_t)reflect_payload32(v);
    }
    if (reflect_is(v, &spacebound_Character_class)) {
        return (int)(uint16_t)reflect_payload32(v);
    }
    if (reflect_is(v, &spacebound_Integer_class)) {
        return reflect_payload32(v);
    }
    reflect_iae();
    return 0;
}

long long spacebound_reflect_to_long(void *v) {
    if (reflect_is(v, &spacebound_Byte_class)) {
        return (long long)(int8_t)reflect_payload32(v);
    }
    if (reflect_is(v, &spacebound_Short_class)) {
        return (long long)(int16_t)reflect_payload32(v);
    }
    if (reflect_is(v, &spacebound_Character_class)) {
        return (long long)(uint16_t)reflect_payload32(v);
    }
    if (reflect_is(v, &spacebound_Integer_class)) {
        return (long long)reflect_payload32(v);
    }
    if (reflect_is(v, &spacebound_Long_class)) {
        return reflect_payload64(v);
    }
    reflect_iae();
    return 0;
}

int spacebound_reflect_to_float_bits(void *v) {
    float f;
    if (reflect_is(v, &spacebound_Float_class)) {
        return reflect_payload32(v);
    }
    if (reflect_is(v, &spacebound_Byte_class)) {
        f = (float)(int8_t)reflect_payload32(v);
    } else if (reflect_is(v, &spacebound_Short_class)) {
        f = (float)(int16_t)reflect_payload32(v);
    } else if (reflect_is(v, &spacebound_Character_class)) {
        f = (float)(uint16_t)reflect_payload32(v);
    } else if (reflect_is(v, &spacebound_Integer_class)) {
        f = (float)reflect_payload32(v);
    } else if (reflect_is(v, &spacebound_Long_class)) {
        f = (float)reflect_payload64(v);
    } else {
        reflect_iae();
        return 0;
    }
    int bits;
    memcpy(&bits, &f, sizeof(bits));
    return bits;
}

long long spacebound_reflect_to_double_bits(void *v) {
    double d;
    if (reflect_is(v, &spacebound_Double_class)) {
        return reflect_payload64(v);
    }
    if (reflect_is(v, &spacebound_Float_class)) {
        int bits = reflect_payload32(v);
        float f;
        memcpy(&f, &bits, sizeof(f));
        d = (double)f;
    } else if (reflect_is(v, &spacebound_Byte_class)) {
        d = (double)(int8_t)reflect_payload32(v);
    } else if (reflect_is(v, &spacebound_Short_class)) {
        d = (double)(int16_t)reflect_payload32(v);
    } else if (reflect_is(v, &spacebound_Character_class)) {
        d = (double)(uint16_t)reflect_payload32(v);
    } else if (reflect_is(v, &spacebound_Integer_class)) {
        d = (double)reflect_payload32(v);
    } else if (reflect_is(v, &spacebound_Long_class)) {
        d = (double)reflect_payload64(v);
    } else {
        reflect_iae();
        return 0;
    }
    long long bits;
    memcpy(&bits, &d, sizeof(bits));
    return bits;
}

// Null passes through; otherwise the value must be assignable to the
// field type or IllegalArgumentException results.
void *spacebound_reflect_check_ref(void *v, const char *fieldDesc) {
    if (!v) {
        return NULL;
    }
    if (!fieldDesc) {
        reflect_iae();
        return NULL;
    }
    char *target = NULL;
    if (fieldDesc[0] == 'L') {
        size_t n = strlen(fieldDesc);
        if (n < 3 || fieldDesc[n - 1] != ';') {
            reflect_iae();
            return NULL;
        }
        target = name_copy_n(fieldDesc + 1, n - 2);
    } else if (fieldDesc[0] == '[') {
        target = name_copy(fieldDesc);
    } else {
        reflect_iae();
        return NULL;
    }
    if (!instance_of_name(v, target)) {
        free(target);
        reflect_iae();
        return NULL;
    }
    free(target);
    return v;
}

// Class token for a field/method descriptor first slot: primitives map
// to their metadata, `L...;` resolves by binary name, arrays build.
void *spacebound_reflect_token_for_slot(const char *desc) {
    if (!desc) {
        return NULL;
    }
    switch (desc[0]) {
    case 'Z':
        return &spacebound_prim_boolean;
    case 'B':
        return &spacebound_prim_byte;
    case 'C':
        return &spacebound_prim_char;
    case 'S':
        return &spacebound_prim_short;
    case 'I':
        return &spacebound_prim_int;
    case 'J':
        return &spacebound_prim_long;
    case 'F':
        return &spacebound_prim_float;
    case 'D':
        return &spacebound_prim_double;
    case 'V':
        return &spacebound_prim_void;
    case 'L': {
        size_t n = strlen(desc);
        if (n < 3 || desc[n - 1] != ';') {
            return NULL;
        }
        char *name = name_copy_n(desc + 1, n - 2);
        spacebound_class_t *found = sb_lookup_class(name);
        free(name);
        return found;
    }
    case '[':
        return spacebound_array_class(desc);
    default:
        return NULL;
    }
}

static spacebound_field_obj_t *reflect_field_checked(void *field) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class) {
        reflect_iae();
        return NULL;
    }
    return f;
}

static int field_takes(const char *descriptor, void *value) {
    return instance_of_name(value, descriptor);
}

long long spacebound_unsafe_field_offset(void *access, void *field);
int spacebound_class_is_record(void *token);

#include "sb_fields.h"
#include "sb_reflect_call.h"

// The arguments of a call, which has checked them, with numbers of the types
// that the method has.
static void *converted_arguments(const char *descriptor, void *args) {
    int length = args ? array_length_of(args) : 0;
    void *converted = args;
    const char *at = descriptor + 1;
    for (int i = 0; i < length; i++) {
        field_value_t value = value_unboxed(objarray_get(args, i));
        if (*at != 'L' && *at != '[' && value.kind != *at) {
            if (converted == args) {
                converted = spacebound_new_objarray(&spacebound_Object_class, length);
                memcpy(ARRAY_DATA(converted), ARRAY_DATA(args), (size_t)length * sizeof(void *));
                sb_gc_touch_range(ARRAY_DATA(converted), (size_t)length * sizeof(void *));
            }
            void **place = (void **)ARRAY_DATA(converted) + i;
            *place = value_boxed(value_widened(value, *at));
            sb_gc_touch(place);
        }
        while (*at == '[') {
            at++;
        }
        at = *at == 'L' ? strchr(at, ';') + 1 : at + 1;
    }
    return converted;
}

// Calls a method of an object that has no code for it. The handler of a proxy,
// or the values of an annotation, answer without any.
void *spacebound_reflect_call_without_code(
    spacebound_class_t *owner, const char *name, const char *descriptor, void *recv, void *args) {
    if (!spacebound_object_is_dynamic_proxy(recv)) {
        spacebound_throw_not_kept(owner, name, descriptor);
        return NULL;
    }
    void *result = spacebound_proxy_invoke(recv, owner->name, name, descriptor, converted_arguments(descriptor, args));
    const char *type = strchr(descriptor, ')') + 1;
    if (*type == 'V') {
        result = NULL;
    } else if (*type != 'L' && *type != '[') {
        spacebound_proxy_primitive(result, *type);
    } else {
        char text[1024];
        snprintf(text, sizeof(text), "%s", *type == 'L' ? type + 1 : type);
        if (*type == 'L') {
            text[strcspn(text, ";")] = 0;
        }
        result = spacebound_proxy_result(result, text);
    }
    if (spacebound_pending) {
        spacebound_reflect_wrap_target();
        return NULL;
    }
    return result;
}

// Wraps the recorded exception in an InvocationTargetException and
// throws that instead. Call only with pending set; validation failures
// must return before the call so they stay unwrapped.
void spacebound_reflect_wrap_target(void) {
    void *target = pending_obj;
    spacebound_clear_pending();
    void **box = spacebound_alloc(16);
    box[0] = &spacebound_InvocationTargetException_class;
    box[1] = NULL;
    spacebound_exception_init_cause(box, target);
    if (spacebound_pending) {
        return;
    }
    capture("java/lang/reflect/InvocationTargetException", NULL, box);
}

// A dynamic proxy method lets through the exceptions its declaration lists,
// and every RuntimeException and Error. A handler's other checked exceptions
// are wrapped, as the JDK's generated proxy method does.
void spacebound_proxy_check_undeclared(const char **names, int count) {
    if (!spacebound_pending || !pending_class || !pending_obj) {
        return;
    }
    if (spacebound_is_subclass(pending_class, "java/lang/RuntimeException")
        || spacebound_is_subclass(pending_class, "java/lang/Error")) {
        return;
    }
    for (int i = 0; i < count; i++) {
        if (names[i] && spacebound_is_subclass(pending_class, names[i])) {
            return;
        }
    }
    void *cause = pending_obj;
    spacebound_clear_pending();

    spacebound_class_t *ute = sb_lookup_class("java/lang/reflect/UndeclaredThrowableException");
    reflect_reg_t *reg = bundle_of(ute);
    int index = -1;
    if (reg && (reg->bundle.calls & REFLECT_CALLS_CTORS)) {
        for (int i = 0; i < reg->bundle.nctors; i++) {
            const char *descriptor = reg->bundle.ctors[i].descriptor;
            if (descriptor && strcmp(descriptor, "(Ljava/lang/Throwable;)V") == 0) {
                index = i;
                break;
            }
        }
    }
    void *made = NULL;
    if (reg && index >= 0) {
        void *args = spacebound_new_objarray(&spacebound_Object_class, 1);
        if (args && !spacebound_pending) {
            ((void **)ARRAY_DATA(args))[0] = cause;
            sb_gc_touch_range(ARRAY_DATA(args), sizeof(void *));
            made = call_constructor(reg, index, args);
        }
    }
    if (spacebound_pending) {
        spacebound_clear_pending();
    }
    // If the class or its constructor was not kept, the original exception
    // still has to reach the caller.
    spacebound_throw_obj(made ? made : cause);
}

// `Class.newInstance`: the constructor without parameters. What it throws
// goes on as it is, not wrapped as `Constructor.newInstance` does.
void *spacebound_class_new_instance(void *cls) {
    void *ctor = spacebound_class_get_declared_constructor(cls, NULL, 0);
    if (!ctor) {
        void *missing = pending_obj;
        spacebound_clear_pending();
        string_t *name = spacebound_class_get_name(cls);
        spacebound_throw_builtin_len("java/lang/InstantiationException", sb_string_utf8(name), sb_string_utf8_length(name));
        spacebound_exception_set_cause(pending_obj, missing);
        return NULL;
    }
    void *made = spacebound_reflect_ctor_newInstance(ctor, NULL);
    if (pending_obj && *(spacebound_class_t **)pending_obj == &spacebound_InvocationTargetException_class) {
        void *target = spacebound_exception_get_cause(pending_obj);
        spacebound_clear_pending();
        spacebound_throw_obj(target);
        return NULL;
    }
    return made;
}

// ---------------------------------------------------------------------------
// java.lang.reflect.Array. Exceptions and their order match HotSpot: a null
// value for a primitive array fails before the index is checked, a value of
// the wrong type after it, and a bad index has no message.
// ---------------------------------------------------------------------------

// Element kind of `array` ('L' for any reference), or 0 with an exception
// pending when it is not an array.
static char reflect_array_kind(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    const char *name = (*(spacebound_class_t **)array)->name;
    if (!name || name[0] != '[') {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "Argument is not an array");
        return 0;
    }
    return name[1] == '[' ? 'L' : name[1];
}

static int reflect_array_index_ok(void *array, int index) {
    if (index < 0 || index >= array_length_of(array)) {
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", NULL);
        return 0;
    }
    return 1;
}

int spacebound_reflect_array_length(void *array) {
    return reflect_array_kind(array) ? array_length_of(array) : 0;
}

void *spacebound_reflect_array_get(void *array, int index) {
    char kind = reflect_array_kind(array);
    if (!kind || !reflect_array_index_ok(array, index)) {
        return NULL;
    }
    uint8_t *data = (uint8_t *)array + sizeof(array_header_t);
    int32_t narrow = kind == 'L' || kind == 'J' || kind == 'D' ? 0 : array_int(array, kind, index);
    switch (kind) {
    case 'Z': return spacebound_boolean_valueof(narrow ? 1 : 0);
    case 'B': return spacebound_byte_valueof(narrow);
    case 'C': return spacebound_character_valueof(narrow);
    case 'S': return spacebound_short_valueof(narrow);
    case 'I': return spacebound_integer_valueof(narrow);
    case 'F': return spacebound_float_valueof(narrow);
    case 'J': return spacebound_long_valueof(((int64_t *)data)[index]);
    case 'D': return spacebound_double_valueof(((int64_t *)data)[index]);
    default: return ((void **)data)[index];
    }
}

void spacebound_reflect_array_set(void *array, int index, void *value) {
    char kind = reflect_array_kind(array);
    if (!kind) {
        return;
    }
    if (kind != 'L' && !value) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return;
    }
    if (!reflect_array_index_ok(array, index)) {
        return;
    }
    uint8_t *data = (uint8_t *)array + sizeof(array_header_t);
    if (kind == 'L') {
        if (value && !array_store_ok(array, value)) {
            spacebound_throw_builtin(
                "java/lang/IllegalArgumentException", "array element type mismatch");
            return;
        }
        ((void **)data)[index] = value;
        sb_gc_touch((void **)data + index);
        return;
    }
    int32_t narrow = 0;
    int64_t wide = 0;
    switch (kind) {
    case 'Z': narrow = spacebound_reflect_to_boolean(value); break;
    case 'B': narrow = spacebound_reflect_to_byte(value); break;
    case 'C': narrow = spacebound_reflect_to_char(value); break;
    case 'S': narrow = spacebound_reflect_to_short(value); break;
    case 'I': narrow = spacebound_reflect_to_int(value); break;
    case 'F': narrow = spacebound_reflect_to_float_bits(value); break;
    case 'J': wide = spacebound_reflect_to_long(value); break;
    default: wide = spacebound_reflect_to_double_bits(value); break;
    }
    if (spacebound_pending) {
        spacebound_clear_pending();
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "argument type mismatch");
        return;
    }
    if (kind == 'J' || kind == 'D') {
        ((int64_t *)data)[index] = wide;
    } else {
        array_set_int(array, kind, index, narrow);
    }
}

void *spacebound_reflect_array_new(void *component, int length) {
    char code = component ? primitive_token_code(component) : 0;
    if (code == 'V') {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return NULL;
    }
    return code ? spacebound_new_primitive_array(code, length)
                : spacebound_array_new_instance(component, length);
}

void *spacebound_reflect_array_new_dims(void *component, void *dims) {
    if (!component || !dims) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    int count = array_length_of(dims);
    char code = primitive_token_code(component);
    if (count == 0 || count > 255 || code == 'V') {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return NULL;
    }
    const char *name = ((spacebound_class_t *)component)->name;
    size_t cap = (size_t)count + strlen(name) + 3;
    char *desc = malloc(cap);
    if (!desc) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    memset(desc, '[', (size_t)count);
    if (code) {
        snprintf(desc + count, cap - (size_t)count, "%c", code);
    } else {
        snprintf(desc + count, cap - (size_t)count, name[0] == '[' ? "%s" : "L%s;", name);
    }
    void *made = spacebound_multianewarray(
        desc, count, (const int *)((uint8_t *)dims + sizeof(array_header_t)));
    free(desc);
    return made;
}

// ---------------------------------------------------------------------------
// ThreadLocalRandom's per-thread probe: nonzero once initialized.
// ---------------------------------------------------------------------------

static _Thread_local int32_t thread_probe;

int spacebound_thread_probe(void) {
    return thread_probe;
}

void spacebound_thread_probe_init(void) {
    static _Atomic uint32_t generator;
    uint32_t probe = atomic_fetch_add(&generator, 0x9e3779b9u) + 0x9e3779b9u;
    thread_probe = probe ? (int32_t)probe : 1;
}

// ThreadLocalRandom.current, for a caller that needs only the probe.
int64_t spacebound_no_offset(void *unsafe, void *field) {
    (void)unsafe;
    (void)field;
    return 0;
}

void *spacebound_no_field(void *cls, void *name) {
    (void)cls;
    (void)name;
    return NULL;
}

void *spacebound_thread_probe_ready(void) {
    if (!thread_probe) {
        spacebound_thread_probe_init();
    }
    return NULL;
}

int spacebound_thread_probe_advance(int probe) {
    uint32_t p = (uint32_t)probe;
    p ^= p << 13;
    p ^= p >> 17;
    p ^= p << 5;
    thread_probe = (int32_t)p;
    return thread_probe;
}

// ThreadLocalRandom's second generator, for spins and scans.
int spacebound_thread_secondary_seed(void) {
    static _Thread_local uint32_t seed;
    if (seed == 0) {
        static _Atomic uint32_t generator;
        seed = atomic_fetch_add(&generator, 0x9e3779b9u) + 0x9e3779b9u;
        seed |= 1;
    }
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    return (int32_t)seed;
}

void spacebound_thread_erase_locals(void *thread) {
    spacebound_thread_obj_t *t = thread;
    t->locals[0] = NULL;
    t->locals[1] = NULL;
}

void spacebound_thread_yield(void) {
    sched_yield();
}

// ---------------------------------------------------------------------------
// Reflective field/method lookup by name, metadata getters, and
// accessibility flags. Fresh wrapper per lookup, so accessibility
// state is never shared between reflection objects.
// ---------------------------------------------------------------------------

// A copy of a member name, for the caller to free. NULL if `s` is no String.
static char *reflect_string_copy(void *s) {
    string_t *str = s;
    if (!str || str->cls != &spacebound_String_class) {
        return NULL;
    }
    return name_copy_n((const char *)sb_string_utf8(str), (size_t)sb_string_utf8_length(str));
}

// The public field of a name in a class, its interfaces or its superclass, in
// that order, and the class that declares it.
static spacebound_reflect_field_entry_t *public_field_named(spacebound_class_t **cls, const char *name) {
    reflect_reg_t *reg = bundle_of(*cls);
    for (int i = 0; reg && i < reg->bundle.nfields; i++) {
        if ((reg->bundle.fields[i].modifiers & 0x0001) != 0 && strcmp(reg->bundle.fields[i].name, name) == 0) {
            return &reg->bundle.fields[i];
        }
    }
    char *interface;
    spacebound_class_t *of = *cls;
    for (int i = 0; (interface = direct_interface_name(of, i)); i++) {
        spacebound_class_t *next = sb_lookup_class(interface);
        free(interface);
        spacebound_reflect_field_entry_t *entry = next ? public_field_named(&next, name) : NULL;
        if (entry) {
            *cls = next;
            return entry;
        }
    }
    if (!of->super || spacebound_class_is_interface(of)) {
        return NULL;
    }
    *cls = of->super;
    return public_field_named(cls, name);
}

static spacebound_reflect_field_entry_t *field_entry_named(spacebound_class_t *declaring, const char *name) {
    reflect_reg_t *reg = bundle_of(declaring);
    for (int i = 0; reg && i < reg->bundle.nfields; i++) {
        if (strcmp(reg->bundle.fields[i].name, name) == 0) {
            return &reg->bundle.fields[i];
        }
    }
    return NULL;
}
// Fills a private field of a compiled class by its registered offset.
void sb_set_private_ref(spacebound_class_t *cls, void *object, const char *name, void *value) {
    spacebound_reflect_field_entry_t *field = field_entry_named(cls, name);
    if (field && !field->is_static && field->place) {
        void **slot = (void **)((char *)object + (intptr_t)field->place);
        *slot = value;
        sb_gc_touch(slot);
    }
}

void sb_set_private_long(spacebound_class_t *cls, void *object, const char *name, long long value) {
    spacebound_reflect_field_entry_t *field = field_entry_named(cls, name);
    if (field && !field->is_static && field->place) {
        *(long long *)((char *)object + (intptr_t)field->place) = value;
    }
}

#include "sb_watch.h"

void *spacebound_class_get_declared_field(void *classToken, void *name) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    char *text = reflect_string_copy(name);
    if (!text) {
        reflect_iae();
        return NULL;
    }
    spacebound_reflect_field_entry_t *entry =
        is_hidden_field(classToken, text) ? NULL : field_entry_named(classToken, text);
    if (entry) {
        free(text);
        return field_from_entry(classToken, entry);
    }
    spacebound_throw_builtin("java/lang/NoSuchFieldException", text);
    free(text);
    return NULL;
}

// Public field by name, walking loaded superclasses.
void *spacebound_class_get_field(void *classToken, void *name) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    char *nameBuf = reflect_string_copy(name);
    if (!nameBuf) {
        reflect_iae();
        return NULL;
    }
    spacebound_class_t *declaring = classToken;
    spacebound_reflect_field_entry_t *entry = public_field_named(&declaring, nameBuf);
    if (entry) {
        free(nameBuf);
        return field_from_entry(declaring, entry);
    }
    spacebound_throw_builtin("java/lang/NoSuchFieldException", nameBuf);
    free(nameBuf);
    return NULL;
}

typedef struct {
    struct {
        spacebound_class_t *declaring;
        spacebound_reflect_field_entry_t *entry;
    } *found;
    int count, capacity;
} public_fields_t;

// The public fields of a class, then those of its interfaces, then those of
// its superclass. A class can have an interface in more than one way.
static void add_public_fields(public_fields_t *all, spacebound_class_t *cls) {
    reflect_reg_t *reg = bundle_of(cls);
    for (int i = 0; reg && i < reg->bundle.nfields; i++) {
        spacebound_reflect_field_entry_t *entry = &reg->bundle.fields[i];
        int known = (entry->modifiers & 0x0001) == 0;
        for (int j = 0; j < all->count && !known; j++) {
            known = all->found[j].entry == entry;
        }
        if (known) {
            continue;
        }
        if (all->count == all->capacity) {
            all->capacity = all->capacity ? all->capacity * 2 : 16;
            all->found = realloc(all->found, (size_t)all->capacity * sizeof(*all->found));
            if (!all->found) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
        }
        all->found[all->count].declaring = cls;
        all->found[all->count++].entry = entry;
    }
    char *name;
    for (int i = 0; (name = direct_interface_name(cls, i)); i++) {
        spacebound_class_t *interface = sb_lookup_class(name);
        free(name);
        if (interface) {
            add_public_fields(all, interface);
        }
    }
    if (cls->super && !spacebound_class_is_interface(cls)) {
        add_public_fields(all, cls->super);
    }
}

void *spacebound_class_get_fields(void *classToken) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    public_fields_t all = {0};
    add_public_fields(&all, classToken);
    void *arr = spacebound_new_objarray(&spacebound_Field_class, all.count);
    for (int i = 0; i < all.count && !spacebound_pending; i++) {
        void *field = field_from_entry(all.found[i].declaring, all.found[i].entry);
        ((void **)((uint8_t *)arr + sizeof(array_header_t)))[i] = field;
    }
    free(all.found);
    return spacebound_pending ? NULL : arr;
}

// Whether the program may see the member without the checks of the language.
// The modules of the JDK say so with the packages that they export and open.
static int program_may_open(
    const char *caller, spacebound_class_t *declaring, int modifiers, int *opens, void **package
) {
    module_t *module = spacebound_class_get_module(declaring);
    if (!module || !module->name) {
        return 1;
    }
    *package = package_of(declaring);
    int is_public = spacebound_class_get_modifiers(declaring) & 1;
    *opens = !(is_public && modifiers & 1);
    int is_inherited = 0;
    if (modifiers & 4 && modifiers & 8) {
        for (spacebound_class_t *each = sb_lookup_class(caller); each && !is_inherited; each = each->super) {
            is_inherited = each == declaring;
        }
    }
    if (is_public && (modifiers & 1 || is_inherited) && module_shares(module, *package, &app_module, 0)) {
        return 1;
    }
    return module_shares(module, *package, &app_module, 1);
}

// AccessibleObject.setAccessible, called by a class of the program or, if
// `caller` is NULL, by the JDK, whose modules are open to each other. With `tries` a refusal is the result 0.
int spacebound_accessible_set_accessible(void *obj, int flag, const char *caller, int tries) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    spacebound_class_t *cls = *(spacebound_class_t **)obj, *declaring;
    uint8_t *accessible;
    int modifiers;
    if (cls == &spacebound_Field_class) {
        accessible = &((spacebound_field_obj_t *)obj)->accessible;
        declaring = ((spacebound_field_obj_t *)obj)->declaring;
        modifiers = ((spacebound_field_obj_t *)obj)->modifiers;
    } else if (cls == &spacebound_Method_class) {
        accessible = &((spacebound_method_obj_t *)obj)->accessible;
        declaring = ((spacebound_method_obj_t *)obj)->declaring;
        modifiers = ((spacebound_method_obj_t *)obj)->modifiers;
    } else if (cls == &spacebound_Constructor_class) {
        accessible = &((spacebound_ctor_obj_t *)obj)->accessible;
        declaring = ((spacebound_ctor_obj_t *)obj)->declaring;
        modifiers = ((spacebound_ctor_obj_t *)obj)->modifiers;
    } else {
        reflect_iae();
        return 0;
    }
    int opens = 0;
    void *package = NULL;
    if (flag && caller && !program_may_open(caller, declaring, modifiers, &opens, &package)) {
        if (tries) {
            return 0;
        }
        void *texts[] = {
            spacebound_member_to_string(obj), spacebound_module_to_string(spacebound_class_get_module(declaring)),
            package, spacebound_module_to_string(&app_module)};
        int lengths[4];
        const char *parts[4];
        for (int i = 0; i < 4; i++) {
            parts[i] = texts[i] ? sb_string_bytes(texts[i], &lengths[i]) : "";
            lengths[i] = texts[i] ? lengths[i] : 0;
        }
        char message[2048];
        snprintf(
            message, sizeof(message), "Unable to make %s%.*s accessible: %.*s does not \"%s %.*s\" to %.*s",
            cls == &spacebound_Field_class ? "field " : "", lengths[0], parts[0], lengths[1], parts[1],
            opens ? "opens" : "exports", lengths[2], parts[2], lengths[3], parts[3]);
        spacebound_throw_builtin("java/lang/reflect/InaccessibleObjectException", message);
        return 0;
    }
    *accessible = flag ? 1 : 0;
    return 1;
}

// Whether canAccess takes the object of the call.
static int accepts_receiver(void *member, spacebound_class_t *declaring, int needs_object, void *object) {
    char message[2048];
    if (needs_object && object) {
        if (spacebound_class_is_instance(declaring, object)) {
            return 1;
        }
        char name[1024];
        dotted_name(declaring, name, sizeof(name));
        snprintf(message, sizeof(message), "object is not an instance of %s", name);
    } else if (!needs_object && !object) {
        return 1;
    } else {
        int length = 0;
        void *text = spacebound_member_to_string(member);
        const char *bytes = text ? sb_string_bytes(text, &length) : "";
        snprintf(message, sizeof(message), "%s object for %.*s", needs_object ? "null" : "non-null", length, bytes);
    }
    spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
    return 0;
}

int spacebound_accessible_can_access(void *obj, void *recv) {
    if (!obj) {
        return 0;
    }
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (cls == &spacebound_Field_class || cls == &spacebound_Method_class || cls == &spacebound_Constructor_class) {
        int needs_object = cls != &spacebound_Constructor_class && !(spacebound_member_modifiers(obj) & 0x0008);
        if (!accepts_receiver(obj, spacebound_member_declaring_class(obj), needs_object, recv)) {
            return 0;
        }
    }
    if (cls == &spacebound_Field_class) {
        spacebound_field_obj_t *f = obj;
        return reflect_member_accessible(f->declaring, f->modifiers, f->accessible, recv, f->is_static);
    }
    if (cls == &spacebound_Method_class) {
        spacebound_method_obj_t *m = obj;
        return reflect_member_accessible(m->declaring, m->modifiers, m->accessible, recv, m->is_static);
    }
    if (cls == &spacebound_Constructor_class) {
        spacebound_ctor_obj_t *c = obj;
        return reflect_member_accessible(c->declaring, c->modifiers, c->accessible, NULL, 1);
    }
    return 0;
}

void *spacebound_field_get_name(void *field) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class || !f->name) {
        return LITERAL("");
    }
    return spacebound_new_string(f->name, (int)strlen(f->name));
}

// The object for a class that the runtime has the methods of.
void *spacebound_runtime_class(const char *name) {
    static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&mu);
    spacebound_class_t *found = lookup_class_by_name(name);
    if (!found) {
        found = reflect_table(0, sizeof(spacebound_class_t));
        found->cls = &spacebound_Class_class;
        found->name = name;
        found->super = &spacebound_Object_class;
        spacebound_register_class(found);
    }
    pthread_mutex_unlock(&mu);
    return found;
}

// The runtime lays out `Thread` itself, so it has no address in a field table.
// The offset of the fields that the JDK reaches through `Unsafe`, or 0.
static size_t thread_field_offset(const void *cls, const char *name) {
    if (cls != (const void *)&spacebound_Thread_class) {
        return 0;
    }
    if (strcmp(name, "threadLocals") == 0) {
        return offsetof(spacebound_thread_obj_t, locals);
    }
    if (strcmp(name, "inheritableThreadLocals") == 0) {
        return offsetof(spacebound_thread_obj_t, locals) + sizeof(void *);
    }
    if (strcmp(name, "threadLocalRandomProbe") == 0) {
        return offsetof(spacebound_thread_obj_t, probe_place);
    }
    return 0;
}

// Unsafe on a Field: where its value is.
long long spacebound_unsafe_field_offset(void *access, void *field) {
    (void)access;
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return 0;
    }
    if (!f->place) {
        size_t own = thread_field_offset(f->declaring, f->name);
        if (own) {
            return (long long)own;
        }
        char message[600];
        snprintf(message, sizeof(message), "no address is known for the field %s of %s", f->name, f->declaring->name);
        spacebound_throw_builtin("java/lang/UnsupportedOperationException", message);
        return 0;
    }
    return (long long)(intptr_t)f->place;
}

// The offset of a static field is its address.
void *spacebound_unsafe_static_base(void *access, void *field) {
    (void)access;
    (void)field;
    return NULL;
}

// ReflectionFactory.copyMethod and copyConstructor.
void *spacebound_reflect_same_member(void *factory, void *member) {
    (void)factory;
    return member;
}

// jdk.internal.foreign.Utils.checkNonNegativeArgument.
void spacebound_check_non_negative(long long value, void *name) {
    if (value >= 0) {
        return;
    }
    char *text = reflect_string_copy(name);
    char message[256];
    snprintf(message, sizeof(message), "The provided %s is negative: %lld", text ? text : "null", value);
    free(text);
    spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
}

// Unsafe.objectFieldOffset for a class or name that only the running program
// knows.
long long spacebound_unsafe_named_field_offset(void *cls, void *name) {
    if (!cls || !name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    char *text = reflect_string_copy(name);
    // From JDK 24 on, `ForkJoinWorkerThread` asks for fields of `Thread`.
    size_t own = text ? thread_field_offset(cls, text) : 0;
    if (own) {
        free(text);
        return (long long)own;
    }
    spacebound_reflect_field_entry_t *entry = text ? field_entry_named(cls, text) : NULL;
    free(text);
    if (!entry || !entry->place) {
        char message[1100];
        snprintf(message, sizeof(message), "no field offset for %s of %s", entry ? entry->name : "the field",
            ((spacebound_class_t *)cls)->name);
        spacebound_throw_builtin("java/lang/InternalError", message);
        return 0;
    }
    return (long long)(intptr_t)entry->place;
}

long long spacebound_unsafe_named_field_offset0(void *access, void *cls, void *name) {
    (void)access;
    return spacebound_unsafe_named_field_offset(cls, name);
}

int spacebound_unsafe_array_scale0(void *access, void *array_class) {
    (void)access;
    return spacebound_unsafe_array_scale(array_class);
}

int spacebound_unsafe_array_base_offset0(void *access, void *array_class) {
    (void)access;
    if (!array_class) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return 16;
}

void *spacebound_unsafe_get_uncompressed_object(void *access, long long address) {
    (void)access;
    return (void *)(intptr_t)address;
}

void *spacebound_unsafe_define_class(
    void *access, void *name, void *bytes, int offset, int length, void *loader, void *domain
) {
    (void)access;
    (void)bytes;
    (void)offset;
    (void)length;
    (void)loader;
    (void)domain;
    char text[512];
    if (name) {
        const char *utf = name ? sb_string_utf8((string_t *)name) : NULL;
        snprintf(text, sizeof(text), "Spacebound compiles classes ahead of time and cannot define %s", utf ? utf : "a class");
    } else {
        snprintf(text, sizeof(text), "Spacebound compiles classes ahead of time and cannot define a class");
    }
    spacebound_throw_builtin("java/lang/UnsupportedOperationException", text);
    return NULL;
}

void spacebound_unsafe_writeback(void *access, long long address) {
    (void)access;
    (void)address;
}

void spacebound_unsafe_writeback_sync(void *access) {
    (void)access;
}

int spacebound_scoped_close_scope(void *access, void *session) {
    (void)access;
    (void)session;
    return 0;
}

void *spacebound_field_get_type(void *field) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class || !f->descriptor) {
        reflect_iae();
        return NULL;
    }
    void *tok = spacebound_reflect_token_for_slot(f->descriptor);
    if (!tok) {
        spacebound_throw_builtin("java/lang/NoClassDefFoundError", f->descriptor);
        return NULL;
    }
    return tok;
}

int spacebound_field_get_modifiers(void *field) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class) {
        reflect_iae();
        return 0;
    }
    return f->modifiers;
}

void *spacebound_field_get_declaring_class(void *field) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class || !f->declaring) {
        reflect_iae();
        return NULL;
    }
    return f->declaring;
}

int spacebound_field_is_synthetic(void *field) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class) {
        return 0;
    }
    return (f->modifiers & 0x1000) != 0;
}

int spacebound_field_is_enum_constant(void *field) {
    spacebound_field_obj_t *f = field;
    if (!f || f->cls != &spacebound_Field_class) {
        return 0;
    }
    return (f->modifiers & 0x4000) != 0;
}

// ---------------------------------------------------------------------------
// Method/constructor metadata, descriptor parsing, varargs packing.
// ---------------------------------------------------------------------------

// Copies the type at `*at`, in the parentheses of a descriptor, and moves on.
// Returns 0 at the end, and -1 for anything else.
static int next_parameter(const char **at, char slot[SB_TYPE_NAME_MAX]) {
    const char *end = *at + strspn(*at, "[");
    if (*end == ')' && end == *at) {
        return 0;
    }
    if (*end == 'L') {
        end = strchr(end, ';');
        if (!end) {
            return -1;
        }
    } else if (*end == '\0' || !strchr("ZBCSIFJD", *end)) {
        return -1;
    }
    size_t length = (size_t)(end + 1 - *at);
    if (length >= SB_TYPE_NAME_MAX) {
        return -1;
    }
    memcpy(slot, *at, length);
    slot[length] = '\0';
    *at = end + 1;
    return 1;
}

static int parameters_of(const char *descriptor) {
    int count = 0;
    for (const char *p = descriptor + 1; *p && *p != ')'; p++, count++) {
        p += strspn(p, "[");
        if (*p == 'L') {
            p += strcspn(p, ";");
        }
    }
    return count;
}

// The classes of the parameters in a new array.
static void *parameter_types(const char *descriptor) {
    if (!descriptor || descriptor[0] != '(') {
        reflect_iae();
        return NULL;
    }
    void *types = spacebound_new_objarray(&spacebound_Class_class, parameters_of(descriptor));
    if (spacebound_pending) {
        return NULL;
    }
    void **elements = (void **)ARRAY_DATA(types);
    char *slot = name_scratch();
    const char *at = descriptor + 1;
    int more;
    while ((more = next_parameter(&at, slot)) > 0) {
        *elements = spacebound_reflect_token_for_slot(slot);
        if (!*elements) {
            spacebound_throw_builtin("java/lang/NoClassDefFoundError", slot);
            free(slot);
            return NULL;
        }
        elements++;
    }
    free(slot);
    if (more < 0) {
        reflect_iae();
        return NULL;
    }
    return types;
}

// Return-type slot: char after ')', or NULL.
static const char *reflect_return_slot(const char *desc) {
    if (!desc) {
        return NULL;
    }
    const char *close = strchr(desc, ')');
    if (!close || !close[1]) {
        return NULL;
    }
    return close + 1;
}

static spacebound_method_obj_t *reflect_method_checked(void *method) {
    spacebound_method_obj_t *m = method;
    if (!m || m->cls != &spacebound_Method_class) {
        reflect_iae();
        return NULL;
    }
    return m;
}

static spacebound_ctor_obj_t *reflect_ctor_checked(void *ctor) {
    spacebound_ctor_obj_t *c = ctor;
    if (!c || c->cls != &spacebound_Constructor_class) {
        reflect_iae();
        return NULL;
    }
    return c;
}

int spacebound_method_get_modifiers(void *method) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    return m ? m->modifiers : 0;
}

int spacebound_method_get_parameter_count(void *method) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    if (!m || !m->descriptor) {
        return 0;
    }
    return parameters_of(m->descriptor);
}

void *spacebound_method_get_return_type(void *method) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    if (!m) {
        return NULL;
    }
    const char *ret = reflect_return_slot(m->descriptor);
    void *tok = ret ? spacebound_reflect_token_for_slot(ret) : NULL;
    if (!tok) {
        spacebound_throw_builtin("java/lang/NoClassDefFoundError", m->descriptor);
        return NULL;
    }
    return tok;
}

void *spacebound_method_get_parameter_types(void *method) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    if (!m) {
        return NULL;
    }
    return parameter_types(m->descriptor);
}

void *spacebound_method_get_exception_types(void *method) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    if (!m) {
        return NULL;
    }
    void *arr = spacebound_new_objarray(&spacebound_Class_class, m->nexceptions);
    if (spacebound_pending) {
        return NULL;
    }
    if (m->nexceptions == 0) {
        return arr;
    }
    if (!m->exceptions) {
        reflect_iae();
        return NULL;
    }
    void **elems = (void **)((uint8_t *)arr + sizeof(array_header_t));
    for (int i = 0; i < m->nexceptions; i++) {
        void *tok = sb_lookup_class(m->exceptions[i]);
        if (!tok) {
            spacebound_throw_builtin("java/lang/NoClassDefFoundError", m->exceptions[i]);
            return NULL;
        }
        elems[i] = tok;
    }
    return arr;
}

int spacebound_method_is_bridge(void *method) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    return m ? ((m->modifiers & 0x0040) != 0) : 0;
}

int spacebound_method_is_synthetic(void *method) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    return m ? ((m->modifiers & 0x1000) != 0) : 0;
}

int spacebound_method_is_varargs(void *method) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    return m ? ((m->modifiers & 0x0080) != 0) : 0;
}

// `AccessibleObject.isAccessible`: the stored flag, like the JDK.
int spacebound_accessible_is_accessible(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (cls == &spacebound_Field_class) {
        return ((spacebound_field_obj_t *)obj)->accessible;
    }
    if (cls == &spacebound_Method_class) {
        return ((spacebound_method_obj_t *)obj)->accessible;
    }
    if (cls == &spacebound_Constructor_class) {
        return ((spacebound_ctor_obj_t *)obj)->accessible;
    }
    reflect_iae();
    return 0;
}

// `Method.equals`: same declaring class and same bundle entry. Entries are
// shared statics, so entry identity is structural identity. A method that a
// proxy gives its handler can be without an entry (`index` -1).
int spacebound_method_equals(void *method, void *other) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    if (!m || !other) {
        return 0;
    }
    spacebound_method_obj_t *o = other;
    if (o->cls != &spacebound_Method_class) {
        return 0;
    }
    return m->declaring == o->declaring && m->index == o->index
        && (m->index >= 0 || (strcmp(m->name, o->name) == 0 && strcmp(m->descriptor, o->descriptor) == 0));
}

int spacebound_method_hash(void *method) {
    return spacebound_member_hash(method);
}

// `Method.isDefault`: public, non-abstract, non-static, on an interface.
int spacebound_method_is_default(void *method) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    if (!m) {
        return 0;
    }
    if ((m->modifiers & (0x0400 | 0x0001 | 0x0008)) != 0x0001) {
        return 0;
    }
    return spacebound_class_is_interface(m->declaring);
}

// JVM slot descriptor to a getTypeName spelling ("I" -> "int",
// "Ljava/lang/String;" -> "java.lang.String", "[I" -> "int[]").
static int slot_type_name(const char *slot, char *buf, size_t cap) {
    if (!slot || !*slot || cap == 0) {
        return -1;
    }
    if (slot[0] == '[') {
        return write_type_name(slot, buf, cap);
    }
    if (slot[0] == 'L') {
        const char *semi = strchr(slot, ';');
        if (!semi || semi == slot + 1) {
            return -1;
        }
        char *bin = name_copy_n(slot + 1, (size_t)(semi - (slot + 1)));
        for (char *p = bin; *p; p++) {
            if (*p == '/') {
                *p = '.';
            }
        }
        int written = write_type_name(bin, buf, cap);
        free(bin);
        return written;
    }
    if (slot[0] == 'V' && slot[1] == '\0') {
        if (cap < 5) {
            return -1;
        }
        memcpy(buf, "void", 5);
        return 4;
    }
    const char *prim = primitive_simple_name(slot[0]);
    if (!prim || slot[1] != '\0') {
        return -1;
    }
    size_t n = strlen(prim);
    if (n + 1 > cap) {
        return -1;
    }
    memcpy(buf, prim, n + 1);
    return (int)n;
}

typedef struct {
    spacebound_class_t *declaring;
    const char *name; // NULL for a constructor
    const char *descriptor;
    const char *signature;
    int32_t modifiers;
    const char **exceptions;
    int32_t nexceptions;
} executable_view_t;

// What Method and Constructor objects have in common. Throws and returns 0
// for anything else.
static int executable_view(void *executable, executable_view_t *view) {
    spacebound_class_t *cls = executable ? *(spacebound_class_t **)executable : NULL;
    if (cls == &spacebound_Method_class) {
        spacebound_method_obj_t *m = executable;
        *view = (executable_view_t){
            m->declaring, m->name, m->descriptor, m->signature, m->modifiers, m->exceptions, m->nexceptions};
        return 1;
    }
    if (cls == &spacebound_Constructor_class) {
        spacebound_ctor_obj_t *c = executable;
        *view = (executable_view_t){
            c->declaring, NULL, c->descriptor, c->signature, c->modifiers, c->exceptions, c->nexceptions};
        return 1;
    }
    reflect_iae();
    return 0;
}

// `Method.toString` and `Constructor.toString`: the JDK header format, e.g.
// "public static int java.lang.String.valueOf(int)".
static void *executable_to_string(void *executable) {
    executable_view_t view;
    if (!executable_view(executable, &view) || !view.descriptor || !view.declaring || !view.declaring->name) {
        return NULL;
    }
    executable_view_t *m = &view;
    int is_default = m->name && spacebound_method_is_default(executable);
    if (spacebound_pending) {
        return NULL;
    }
    static const struct {
        int modifier;
        const char *word;
    } words[] = {
        {0x0001, "public "}, {0x0004, "protected "}, {0x0002, "private "}, {0x0400, "abstract "}, {0x0008, "static "},
        {0x0010, "final "}, {0x0020, "synchronized "}, {0x0100, "native "}, {0x0800, "strictfp "},
    };
    char *text = NULL;
    size_t length = 0;
    FILE *out = open_memstream(&text, &length);
    if (!out) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL);
        return NULL;
    }
    for (size_t i = 0; i < sizeof(words) / sizeof(words[0]); i++) {
        if (m->modifiers & words[i].modifier) {
            fputs(words[i].word, out);
        }
    }
    if (is_default) {
        fputs("default ", out);
    }
    int valid = 1;
    char *type = name_scratch();
    if (m->name) {
        const char *result = reflect_return_slot(m->descriptor);
        valid = result && slot_type_name(result, type, SB_TYPE_NAME_MAX) >= 0;
        fprintf(out, "%s ", valid ? type : "");
    }
    valid = valid && write_type_name(m->declaring->name, type, SB_TYPE_NAME_MAX) >= 0;
    fprintf(out, "%s%s%s(", valid ? type : "", m->name ? "." : "", m->name ? m->name : "");
    char *slot = name_scratch();
    const char *at = m->descriptor + 1;
    int more;
    for (const char *comma = ""; valid && (more = next_parameter(&at, slot)) != 0; comma = ",") {
        valid = more > 0 && slot_type_name(slot, type, SB_TYPE_NAME_MAX) >= 0;
        fprintf(out, "%s%s", comma, valid ? type : "");
    }
    fputc(')', out);
    for (int i = 0; valid && i < m->nexceptions; i++) {
        valid = m->exceptions && write_type_name(m->exceptions[i], type, SB_TYPE_NAME_MAX) >= 0;
        fprintf(out, "%s%s", i ? "," : " throws ", valid ? type : "");
    }
    fclose(out);
    free(slot);
    free(type);
    void *made = NULL;
    if (valid) {
        made = sb_new_text(text, (int)length);
    } else {
        spacebound_throw_builtin("java/lang/InternalError", "bad method descriptor");
    }
    free(text);
    return made;
}

void *spacebound_method_to_string(void *method) {
    return executable_to_string(method);
}

int spacebound_ctor_get_modifiers(void *ctor) {
    spacebound_ctor_obj_t *c = reflect_ctor_checked(ctor);
    return c ? c->modifiers : 0;
}

int spacebound_ctor_get_parameter_count(void *ctor) {
    spacebound_ctor_obj_t *c = reflect_ctor_checked(ctor);
    if (!c || !c->descriptor) {
        return 0;
    }
    return parameters_of(c->descriptor);
}

void *spacebound_ctor_get_parameter_types(void *ctor) {
    spacebound_ctor_obj_t *c = reflect_ctor_checked(ctor);
    if (!c) {
        return NULL;
    }
    return parameter_types(c->descriptor);
}

void *spacebound_ctor_get_exception_types(void *ctor) {
    spacebound_ctor_obj_t *c = reflect_ctor_checked(ctor);
    if (!c) {
        return NULL;
    }
    void *arr = spacebound_new_objarray(&spacebound_Class_class, c->nexceptions);
    if (spacebound_pending) {
        return NULL;
    }
    if (c->nexceptions == 0) {
        return arr;
    }
    if (!c->exceptions) {
        reflect_iae();
        return NULL;
    }
    void **elems = (void **)((uint8_t *)arr + sizeof(array_header_t));
    for (int i = 0; i < c->nexceptions; i++) {
        void *tok = sb_lookup_class(c->exceptions[i]);
        if (!tok) {
            spacebound_throw_builtin("java/lang/NoClassDefFoundError", c->exceptions[i]);
            return NULL;
        }
        elems[i] = tok;
    }
    return arr;
}

int spacebound_ctor_is_varargs(void *ctor) {
    spacebound_ctor_obj_t *c = reflect_ctor_checked(ctor);
    return c ? ((c->modifiers & 0x0080) != 0) : 0;
}

int spacebound_ctor_is_synthetic(void *ctor) {
    spacebound_ctor_obj_t *c = reflect_ctor_checked(ctor);
    return c ? ((c->modifiers & 0x1000) != 0) : 0;
}

void *spacebound_ctor_get_declaring_class(void *ctor) {
    spacebound_ctor_obj_t *c = reflect_ctor_checked(ctor);
    if (!c || !c->declaring) {
        reflect_iae();
        return NULL;
    }
    return c->declaring;
}

typedef struct {
    spacebound_class_t *declaring;
    spacebound_reflect_method_entry_t *entry;
    int index;
    // Of the name and the descriptor.
    uint32_t hash;
} public_method_t;

typedef struct {
    public_method_t *found;
    int count;
    int capacity;
    // How many are of the class and its superclasses, not of an interface.
    int of_classes;
} public_methods_t;

static uint32_t hash_of_text(const char *text, uint32_t hash) {
    for (; *text; text++) {
        hash = (hash ^ (uint8_t)*text) * 16777619u;
    }
    return hash;
}

static void add_public_method(public_methods_t *all, public_method_t method) {
    if (all->count == all->capacity) {
        all->capacity = all->capacity ? all->capacity * 2 : 16;
        all->found = realloc(all->found, (size_t)all->capacity * sizeof(public_method_t));
        if (!all->found) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
    }
    all->found[all->count++] = method;
}

static void add_public_methods(public_methods_t *all, spacebound_class_t *cls, int of_interface) {
    reflect_reg_t *reg = bundle_of(cls);
    int before = all->count;
    for (int i = 0; reg && i < reg->bundle.nmethods; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.methods[i];
        if ((e->modifiers & 0x0001) == 0 || (of_interface && e->is_static)) {
            continue;
        }
        uint32_t hash = hash_of_text(e->descriptor, hash_of_text(e->name, 2166136261u));
        int hidden = 0;
        for (int j = 0; j < before && !hidden; j++) {
            const spacebound_reflect_method_entry_t *other = all->found[j].entry;
            if (all->found[j].hash != hash || strcmp(other->name, e->name) != 0
                || strcmp(other->descriptor, e->descriptor) != 0) {
                continue;
            }
            spacebound_class_t *declaring = all->found[j].declaring;
            if (j < all->of_classes || declaring == cls || spacebound_class_is_assignable_from(cls, declaring)) {
                hidden = 1;
            } else if (spacebound_class_is_assignable_from(declaring, cls)) {
                // This interface extends the one found before.
                all->found[j] = (public_method_t){cls, e, i, hash};
                hidden = 1;
            }
        }
        if (hidden) {
            continue;
        }
        add_public_method(all, (public_method_t){cls, e, i, hash});
    }
}

static void add_interface_methods(public_methods_t *all, spacebound_class_t *cls) {
    char *name;
    for (int i = 0; (name = direct_interface_name(cls, i)); i++) {
        spacebound_class_t *interface = sb_lookup_class(name);
        free(name);
        if (interface) {
            add_public_methods(all, interface, 1);
            add_interface_methods(all, interface);
        }
    }
}

// The public methods of a class, its superclasses and its interfaces, without
// those that others override.
static public_methods_t public_methods(spacebound_class_t *cls) {
    public_methods_t all = {0};
    for (spacebound_class_t *c = cls; c; c = c->super) {
        add_public_methods(&all, c, 0);
        all.of_classes = all.count;
        if (spacebound_class_is_interface(cls)) {
            break;
        }
    }
    for (spacebound_class_t *c = cls; c; c = c->super) {
        add_interface_methods(&all, c);
    }
    return all;
}

// Adds a method with the same name and parameters as the others, unless one of
// them overrides it. It takes the place of one that it overrides.
static void merge_public_method(public_methods_t *all, public_method_t method) {
    int is_interface = spacebound_class_is_interface(method.declaring);
    for (int i = 0; i < all->count; i++) {
        spacebound_class_t *declaring = all->found[i].declaring;
        if (strcmp(all->found[i].entry->descriptor, method.entry->descriptor) != 0) {
            continue;
        }
        int same_kind = !spacebound_class_is_interface(declaring) == !is_interface;
        if (same_kind ? spacebound_class_is_assignable_from(method.declaring, declaring) : is_interface) {
            return;
        }
        if (!same_kind || spacebound_class_is_assignable_from(declaring, method.declaring)) {
            all->found[i] = method;
            return;
        }
    }
    add_public_method(all, method);
}

// The methods from which `Class.getMethod` takes the one with the most
// specific result, as `Class.getMethodsRecursive` of the JDK finds them.
static public_methods_t methods_named(
    spacebound_class_t *cls, const char *name, void *paramTypes, int paramCount, int with_static) {
    public_methods_t all = {0};
    reflect_reg_t *reg = bundle_of(cls);
    for (int i = 0; reg && i < reg->bundle.nmethods; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.methods[i];
        if ((e->modifiers & 0x0001) != 0 && (with_static || !e->is_static) && strcmp(e->name, name) == 0
            && match_params(e->descriptor, paramTypes, paramCount)) {
            add_public_method(&all, (public_method_t){cls, e, i, 0});
        }
    }
    if (all.count) {
        return all;
    }
    if (cls->super && !spacebound_class_is_interface(cls)) {
        all = methods_named(cls->super, name, paramTypes, paramCount, with_static);
    }
    char *interface_name;
    for (int i = 0; (interface_name = direct_interface_name(cls, i)); i++) {
        spacebound_class_t *interface = sb_lookup_class(interface_name);
        free(interface_name);
        public_methods_t more = interface
            ? methods_named(interface, name, paramTypes, paramCount, 0) : (public_methods_t){0};
        for (int j = 0; j < more.count; j++) {
            merge_public_method(&all, more.found[j]);
        }
        free(more.found);
    }
    return all;
}

void *spacebound_class_get_method(void *classToken, void *name, void *paramTypes, int paramCount) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    char *nameBuf = reflect_string_copy(name);
    if (!nameBuf) {
        reflect_iae();
        return NULL;
    }
    public_methods_t all = methods_named(classToken, nameBuf, paramTypes, paramCount, 1);
    free(nameBuf);
    public_method_t found = all.count ? all.found[0] : (public_method_t){0};
    for (int i = 1; i < all.count; i++) {
        const char *before = strchr(found.entry->descriptor, ')') + 1, *type = strchr(all.found[i].entry->descriptor, ')') + 1;
        if (strcmp(before, type) != 0) {
            void *old = spacebound_reflect_token_for_slot(before), *new = spacebound_reflect_token_for_slot(type);
            if (old && new && spacebound_class_is_assignable_from(old, new)) {
                found = all.found[i];
            }
        }
    }
    free(all.found);
    if (!found.declaring) {
        throw_no_such_method(classToken, name, paramTypes, paramCount);
        return NULL;
    }
    return method_from_entry(found.declaring, found.entry, found.index);
}

void *spacebound_class_get_methods(void *classToken) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    public_methods_t all = public_methods(classToken);
    void *arr = spacebound_new_objarray(&spacebound_Method_class, all.count);
    for (int i = 0; i < all.count && !spacebound_pending; i++) {
        void *method = method_from_entry(all.found[i].declaring, all.found[i].entry, all.found[i].index);
        ((void **)((uint8_t *)arr + sizeof(array_header_t)))[i] = method;
    }
    free(all.found);
    return spacebound_pending ? NULL : arr;
}

void *spacebound_class_get_constructor(void *classToken, void *paramTypes, int paramCount) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_of(declaring);
    if (!reg) {
        throw_no_such_method(classToken, NULL, paramTypes, paramCount);
        return NULL;
    }
    for (int i = 0; i < reg->bundle.nctors; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.ctors[i];
        if ((e->modifiers & 0x0001) == 0) {
            continue;
        }
        if (!match_params(e->descriptor, paramTypes, paramCount)) {
            continue;
        }
        return ctor_from_entry(declaring, e, i);
    }
    throw_no_such_method(classToken, NULL, paramTypes, paramCount);
    return NULL;
}

void *spacebound_class_get_constructors(void *classToken) {
    if (refuses_members(classToken)) {
        return NULL;
    }
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_of(declaring);
    if (!reg) {
        return spacebound_new_objarray(&spacebound_Constructor_class, 0);
    }
    int total = 0;
    for (int i = 0; i < reg->bundle.nctors; i++) {
        if ((reg->bundle.ctors[i].modifiers & 0x0001) != 0) {
            total++;
        }
    }
    void *arr = spacebound_new_objarray(&spacebound_Constructor_class, total);
    if (spacebound_pending || total == 0) {
        return arr;
    }
    void **slots = (void **)((uint8_t *)arr + sizeof(array_header_t));
    int at = 0;
    for (int i = 0; i < reg->bundle.nctors; i++) {
        if ((reg->bundle.ctors[i].modifiers & 0x0001) == 0) {
            continue;
        }
        void *co = ctor_from_entry(declaring, &reg->bundle.ctors[i], i);
        if (spacebound_pending) {
            return NULL;
        }
        slots[at++] = co;
    }
    return arr;
}

void *spacebound_reflect_args_elem(void *argsArray, int32_t index) {
    return ((void **)((uint8_t *)argsArray + sizeof(array_header_t)))[index];
}

// NOTE: Method/Constructor varargs take no packing path. Measured JDK
// behavior is strict: the trailing array actual passes through the
// ordinary reference check, and any other arity is IllegalArgument, so
// nothing repacks them.

// ---------------------------------------------------------------------------
// Ordinary String, builder, Math, box, and exception hooks.
// ---------------------------------------------------------------------------

static int cause_initialized(void *exc) {
    exception_record_t *n = exception_record(exc, 0);
    return n && n->has_cause;
}

void *spacebound_exception_init_cause(void *exc, void *cause) {
    if (!exc) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (cause_initialized(exc)) {
        char buf[256];
        const char *text = "a null";
        char owned[192];
        if (cause) {
            void *rendered = spacebound_default_tostring(cause);
            string_t *s = rendered;
            int n = s && sb_string_utf8_length(s) < (int)sizeof(owned) - 1 ? sb_string_utf8_length(s) : (int)sizeof(owned) - 1;
            if (s) {
                memcpy(owned, sb_string_utf8(s), (size_t)n);
                owned[n] = '\0';
                text = owned;
            }
        }
        snprintf(buf, sizeof(buf), "Can't overwrite cause with %s", text);
        spacebound_throw_builtin("java/lang/IllegalStateException", buf);
        if (pending_obj) {
            spacebound_exception_set_cause(pending_obj, exc);
        }
        return NULL;
    }
    if (cause == exc) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "Self-causation not permitted");
        if (pending_obj) {
            spacebound_exception_set_cause(pending_obj, exc);
        }
        return NULL;
    }
    spacebound_exception_set_cause(exc, cause);
    return exc;
}

static void print_throwable(FILE *out, void *exc) {
    const trace_entry_t *trace = NULL;
    size_t count = 0;
    sb_lookup_exception_trace(exc, &trace, &count);
    report_throwable(out, exc, NULL, NULL, trace, count, 0, 0);
    report_all_attached(out, exc, trace, count);
}

void spacebound_exception_print_stack(void *exc, int stream) {
    if (!exc) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    FILE *out = println_file(stream);
    print_throwable(out, exc);
    fflush(out);
}

void *spacebound_exception_stack_text(void *exc) {
    char *text = NULL;
    size_t size = 0;
    FILE *out = open_memstream(&text, &size);
    if (!out) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL);
        return NULL;
    }
    print_throwable(out, exc);
    fclose(out);
    void *result = sb_new_text(text, size > 0 ? (int)size - 1 : 0);
    free(text);
    return result;
}

int sb_string_unit_len(string_t *s) {
    return string_length(s);
}

int spacebound_string_starts_with(void *v, void *prefix, int offset) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!prefix) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"prefix\" is null");
        return 0;
    }
    string_t *s = v;
    string_t *p = prefix;
    int sl = sb_string_unit_len(s);
    int pl = sb_string_unit_len(p);
    if (offset < 0 || offset > sl - pl) {
        return 0;
    }
    return sb_string_region_equals(s, offset, p, 0, pl);
}

int spacebound_string_ends_with(void *v, void *suffix) {
    if (!suffix) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"suffix\" is null");
        return 0;
    }
    string_t *s = v;
    string_t *p = suffix;
    return spacebound_string_starts_with(v, suffix, sb_string_unit_len(s) - sb_string_unit_len(p));
}

// The first place of `p` in units `from` to `to` of `s`, or -1. Neither is empty.
static int string_find(string_t *s, string_t *p, int from, int to) {
    int pl = sb_string_unit_len(p);
    if (from > to - pl) {
        return -1;
    }
    if (string_is_latin1(s)) {
        // A UTF-16 `p` has a unit that no Latin-1 text has.
        if (!string_is_latin1(p)) {
            return -1;
        }
        const char *text = (const char *)string_latin1(s);
        const char *hit = memmem(text + from, (size_t)(to - from), string_latin1(p), (size_t)pl);
        return hit ? (int)(hit - text) : -1;
    }
    const uint16_t *text = string_utf16(s);
    int first = string_unit_at(p, 0);
    for (int i = from; i + pl <= to; i++) {
        if (text[i] == first && sb_string_region_equals(s, i, p, 0, pl)) {
            return i;
        }
    }
    return -1;
}

// The last place of `p` in `s` that starts at unit `from` or before, or -1.
static int string_find_last(string_t *s, string_t *p, int from) {
    int pl = sb_string_unit_len(p);
    if (from > sb_string_unit_len(s) - pl) {
        from = sb_string_unit_len(s) - pl;
    }
    if (from < 0 || (string_is_latin1(s) && !string_is_latin1(p))) {
        return -1;
    }
    int first = string_unit_at(p, 0);
    for (int i = from; i >= 0; i--) {
        if (string_unit_at(s, i) == first && sb_string_region_equals(s, i, p, 0, pl)) {
            return i;
        }
    }
    return -1;
}

int spacebound_string_indexof_str(void *v, void *part, int from) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    if (!part) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.coder()\" because \"str\" is null");
        return -1;
    }
    string_t *s = v;
    string_t *p = part;
    int sl = sb_string_unit_len(s);
    int pl = sb_string_unit_len(p);
    if (from < 0) {
        from = 0;
    }
    if (pl == 0) {
        return from > sl ? sl : from;
    }
    return string_find(s, p, from, sl);
}

int spacebound_string_contains(void *v, void *part) {
    if (!part) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"java.lang.CharSequence.toString()\" because \"s\" is null");
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)part;
    void *text = part;
    if (meta != &spacebound_String_class) {
        text = spacebound_default_tostring(part);
    }
    return spacebound_string_indexof_str(v, text, 0) >= 0;
}

int spacebound_string_last_indexof_str(void *v, void *part) {
    if (!part) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read field \"value\" because \"tgtStr\" is null");
        return -1;
    }
    string_t *s = v;
    string_t *p = part;
    int sl = sb_string_unit_len(s);
    int pl = sb_string_unit_len(p);
    if (pl == 0) {
        return sl;
    }
    return string_find_last(s, p, sl);
}

int spacebound_string_compare(void *v, void *other) {
    if (!other) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot read field \"value\" because \"anotherString\" is null");
        return 0;
    }
    string_t *s = v;
    string_t *o = other;
    int sl = sb_string_unit_len(s);
    int ol = sb_string_unit_len(o);
    int n = sl < ol ? sl : ol;
    if (string_is_latin1(s) && string_is_latin1(o)) {
        const uint8_t *x = string_latin1(s);
        const uint8_t *y = string_latin1(o);
        for (int i = 0; i < n; i++) {
            if (x[i] != y[i]) {
                return x[i] - y[i];
            }
        }
        return sl - ol;
    }
    for (int i = 0; i < n; i++) {
        int d = string_unit_at(s, i) - string_unit_at(o, i);
        if (d != 0) {
            return d;
        }
    }
    return sl - ol;
}









static int compare_code_point_ci(int cp1, int cp2) {
    cp1 = spacebound_character_upper(cp1);
    cp2 = spacebound_character_upper(cp2);
    if (cp1 != cp2) {
        cp1 = spacebound_character_lower(cp1);
        cp2 = spacebound_character_lower(cp2);
        if (cp1 != cp2) {
            return cp1 - cp2;
        }
    }
    return 0;
}

static int code_point_including(const uint16_t *u, int cp, int index, int start, int end, int *paired) {
    *paired = 0;
    if (cp < 0xD800 || cp > 0xDFFF) {
        return cp;
    }
    if (cp >= 0xDC00) {
        if (index > start) {
            int high = u[index - 1];
            if (high >= 0xD800 && high <= 0xDBFF) {
                return 0x10000 + ((high - 0xD800) << 10) + (cp - 0xDC00);
            }
        }
    } else if (index + 1 < end) {
        int low = u[index + 1];
        if (low >= 0xDC00 && low <= 0xDFFF) {
            *paired = 1;
            return -(0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00));
        }
    }
    return cp;
}

static int string_compare_ci_units(const uint16_t *a, int aoff, int alen,
                                   const uint16_t *b, int boff, int blen) {
    int k1 = aoff;
    int k2 = boff;
    int tlast = aoff + alen;
    int olast = boff + blen;
    while (k1 < tlast && k2 < olast) {
        int cp1 = a[k1];
        int cp2 = b[k2];
        if (cp1 == cp2 || compare_code_point_ci(cp1, cp2) == 0) {
            k1++;
            k2++;
            continue;
        }
        int paired1 = 0;
        int paired2 = 0;
        cp1 = code_point_including(a, cp1, k1, aoff, tlast, &paired1);
        if (cp1 < 0) {
            k1++;
            cp1 = -cp1;
        }
        cp2 = code_point_including(b, cp2, k2, boff, olast, &paired2);
        if (cp2 < 0) {
            k2++;
            cp2 = -cp2;
        }
        int diff = compare_code_point_ci(cp1, cp2);
        if (diff != 0) {
            return diff;
        }
        k1++;
        k2++;
    }
    return alen - blen;
}

static int units_are_latin1(const uint16_t *units, int n) {
    for (int i = 0; i < n; i++) {
        if (units[i] > 0xFF) {
            return 0;
        }
    }
    return 1;
}

// The JDK keeps a text of Latin-1 characters in bytes, and compares one with
// another text unit by unit. Two others it compares by their code points.
static int string_compare_ci_ranges(const uint16_t *a, int an, int aoff, int alen,
                                    const uint16_t *b, int bn, int boff, int blen) {
    if (!units_are_latin1(a, an) && !units_are_latin1(b, bn)) {
        return string_compare_ci_units(a, aoff, alen, b, boff, blen);
    }
    for (int i = 0; i < alen && i < blen; i++) {
        int diff = a[aoff + i] == b[boff + i] ? 0 : compare_code_point_ci(a[aoff + i], b[boff + i]);
        if (diff) {
            return diff;
        }
    }
    return alen - blen;
}

static int string_compare_ci(string_t *s, string_t *o) {
    int sn = 0, on = 0;
    uint16_t *su = sb_string_copy_units(s, &sn);
    uint16_t *ou = sb_string_copy_units(o, &on);
    int diff = string_compare_ci_ranges(su, sn, 0, sn, ou, on, 0, on);
    free(su);
    free(ou);
    return diff;
}

int spacebound_string_equals_ignore_case(void *v, void *other) {
    if (!other) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)other;
    if (meta != &spacebound_String_class) {
        return 0;
    }
    if (v == other) {
        return 1;
    }
    string_t *s = v;
    string_t *o = other;
    if (sb_string_unit_len(s) != sb_string_unit_len(o)) {
        return 0;
    }
    return string_compare_ci(s, o) == 0;
}

int spacebound_string_compare_ignore_case(void *v, void *other) {
    if (!other) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot read field \"value\" because \"s2\" is null");
        return 0;
    }
    return string_compare_ci(v, other);
}

static int unit_is_trim(int u) {
    return u <= 0x20;
}

// Character.isWhitespace: Unicode space except the no-break spaces.
int sb_unit_is_java_whitespace(int u) {
    if (u == 0x20 || (u >= 0x09 && u <= 0x0D) || (u >= 0x1C && u <= 0x1F)
        || u == 0x1680 || u == 0x2028 || u == 0x2029 || u == 0x205F || u == 0x3000) {
        return 1;
    }
    return u >= 0x2000 && u <= 0x200A && u != 0x2007;
}

static int unit_is_strip(int u) {
    return sb_unit_is_java_whitespace(u);
}

static void *string_slice_units(string_t *s, int begin, int end) {
    if (begin == 0 && end == sb_string_unit_len(s) && string_is_ascii(s)) {
        return s;
    }
    return sb_string_slice(s, begin, end);
}

void *spacebound_string_trim(void *v) {
    string_t *s = v;
    int n = sb_string_unit_len(s);
    int begin = 0;
    int end = n;
    while (begin < end && unit_is_trim(string_unit_at(s, begin))) {
        begin++;
    }
    while (end > begin && unit_is_trim(string_unit_at(s, end - 1))) {
        end--;
    }
    if (begin == 0 && end == n) {
        return s;
    }
    return string_slice_units(s, begin, end);
}

void *spacebound_string_strip(void *v) {
    string_t *s = v;
    int n = sb_string_unit_len(s);
    int begin = 0;
    int end = n;
    while (begin < end && unit_is_strip(string_unit_at(s, begin))) {
        begin++;
    }
    while (end > begin && unit_is_strip(string_unit_at(s, end - 1))) {
        end--;
    }
    if (begin == 0 && end == n) {
        return s;
    }
    return string_slice_units(s, begin, end);
}



int sb_case_language_mapping(
    int lithuanian, int upper, const uint16_t *u, int n, int index, int cp, int *out);





// Turkish, Azeri and Lithuanian have their own case rules, those of the JDK's
// ConditionalSpecialCasing.









void *spacebound_string_replace_char(void *v, int old_ch, int new_ch) {
    if (old_ch == new_ch) {
        return v;
    }
    string_t *s = v;
    int n = 0;
    uint16_t *u = sb_string_copy_units(s, &n);
    int changed = 0;
    for (int i = 0; i < n; i++) {
        if (u[i] == (uint16_t)old_ch) {
            u[i] = (uint16_t)new_ch;
            changed = 1;
        }
    }
    if (!changed) {
        free(u);
        return s;
    }
    string_t *out = sb_string_from_units(u, n);
    free(u);
    return out;
}

void *spacebound_string_replace_seq(void *v, void *target, void *replacement) {
    if (!target) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"java.lang.CharSequence.toString()\" because \"target\" is null");
        return NULL;
    }
    if (!replacement) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"java.lang.CharSequence.toString()\" because \"replacement\" is null");
        return NULL;
    }
    string_t *s = v;
    string_t *t = target;
    string_t *r = replacement;
    if (t->cls != &spacebound_String_class) {
        t = spacebound_default_tostring(target);
    }
    if (r->cls != &spacebound_String_class) {
        r = spacebound_default_tostring(replacement);
    }
    int sl = sb_string_unit_len(s);
    int tl = sb_string_unit_len(t);
    if (tl == 0) {
        // Empty target inserts the replacement between every unit, plus both ends.
        int rl = sb_string_unit_len(r);
        int outn = sl + (sl + 1) * rl;
        uint16_t *out = malloc(sizeof(uint16_t) * (size_t)(outn > 0 ? outn : 1));
        if (!out) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        int w = 0;
        for (int i = 0; i <= sl; i++) {
            for (int j = 0; j < rl; j++) {
                out[w++] = (uint16_t)string_unit_at(r, j);
            }
            if (i < sl) {
                out[w++] = (uint16_t)string_unit_at(s, i);
            }
        }
        string_t *made = sb_string_from_units(out, w);
        free(out);
        return made;
    }
    if (string_is_latin1(s) && string_is_latin1(t) && string_is_latin1(r)) {
        const char *text = (const char *)string_latin1(s);
        const char *end = text + sl;
        const char *sought = (const char *)string_latin1(t);
        int rl = sb_string_unit_len(r);
        int64_t length = sl;
        int hits = 0;
        for (const char *at = text; (at = memmem(at, (size_t)(end - at), sought, (size_t)tl)); at += tl) {
            length += rl - tl;
            hits++;
        }
        if (hits == 0) {
            return s;
        }
        if (length > 2147483639) {
            spacebound_throw_builtin("java/lang/OutOfMemoryError", "Required length exceeds implementation limit");
            return NULL;
        }
        string_t *made = sb_string_alloc_latin1((int)length);
        // The allocation can collect, which does not move `s`, `t` or `r`:
        // this frame holds them.
        char *to = (char *)string_latin1_buffer(made);
        const char *from = text;
        const char *hit;
        while ((hit = memmem(from, (size_t)(end - from), sought, (size_t)tl)) != NULL) {
            memcpy(to, from, (size_t)(hit - from));
            to += hit - from;
            memcpy(to, string_latin1(r), (size_t)rl);
            to += rl;
            from = hit + tl;
        }
        memcpy(to, from, (size_t)(end - from));
        return string_done(made);
    }
    int hits = 0;
    for (int i = 0; i <= sl - tl;) {
        int hit = 1;
        for (int j = 0; j < tl; j++) {
            if (string_unit_at(s, i + j) != string_unit_at(t, j)) {
                hit = 0;
                break;
            }
        }
        if (hit) {
            hits++;
            i += tl;
        } else {
            i++;
        }
    }
    if (hits == 0) {
        return s;
    }
    int rl = sb_string_unit_len(r);
    int outn = sl + hits * (rl - tl);
    uint16_t *out = malloc(sizeof(uint16_t) * (size_t)(outn > 0 ? outn : 1));
    if (!out) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int w = 0;
    for (int i = 0; i < sl;) {
        int hit = i <= sl - tl;
        if (hit) {
            for (int j = 0; j < tl; j++) {
                if (string_unit_at(s, i + j) != string_unit_at(t, j)) {
                    hit = 0;
                    break;
                }
            }
        }
        if (hit) {
            for (int j = 0; j < rl; j++) {
                out[w++] = (uint16_t)string_unit_at(r, j);
            }
            i += tl;
        } else {
            out[w++] = (uint16_t)string_unit_at(s, i);
            i++;
        }
    }
    string_t *made = sb_string_from_units(out, w);
    free(out);
    return made;
}

double sb_bits_d(unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    return d;
}

static void throw_for_input(string_t *s, int radix) {
    int n = s ? sb_string_utf8_length(s) : 0;
    const char *data = s ? sb_string_utf8(s) : "";
    size_t cap = (size_t)n + 64;
    char *buf = malloc(cap);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    if (radix == 10) {
        snprintf(buf, cap, "For input string: \"%.*s\"", n, data);
    } else {
        snprintf(buf, cap, "For input string: \"%.*s\" under radix %d", n, data, radix);
    }
    spacebound_throw_builtin("java/lang/NumberFormatException", buf);
    free(buf);
}

static int parse_signed(void *v, int bits, long long *out) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = v;
    if (s->cls != &spacebound_String_class || string_is_empty(s)) {
        throw_for_input(s, 10);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int i = 0;
    int neg = 0;
    if (n > 0 && (units[0] == '+' || units[0] == '-')) {
        neg = units[0] == '-';
        i = 1;
    }
    if (i >= n) {
        free(units);
        throw_for_input(s, 10);
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = bits == 32 ? (neg ? 2147483648ull : 2147483647ull)
                                          : (neg ? 9223372036854775808ull : 9223372036854775807ull);
    for (; i < n; i++) {
        int digit = spacebound_character_digit(units[i], 10);
        if (digit < 0) {
            free(units);
            throw_for_input(s, 10);
            return 0;
        }
        if (acc > (limit - (unsigned)digit) / 10ull) {
            free(units);
            throw_for_input(s, 10);
            return 0;
        }
        acc = acc * 10ull + (unsigned)digit;
    }
    free(units);
    long long value = neg ? -(long long)acc : (long long)acc;
    if (neg && acc == 9223372036854775808ull) {
        value = (-9223372036854775807LL - 1);
    }
    *out = value;
    return 1;
}

int spacebound_integer_parse(void *s) {
    long long v = 0;
    if (!parse_signed(s, 32, &v)) {
        return 0;
    }
    return (int)v;
}

long long spacebound_long_parse(void *s) {
    long long v = 0;
    if (!parse_signed(s, 64, &v)) {
        return 0;
    }
    return v;
}

void *spacebound_integer_tostring(int v) {
    return spacebound_string_valueof_int(v);
}

void *spacebound_integer_tohex(int v) {
    char buf[16];
    snprintf(buf, sizeof(buf), "%x", (unsigned)v);
    return sb_new_text(buf, (int)strlen(buf));
}

int spacebound_boolean_parse(void *v) {
    if (!v) {
        return 0;
    }
    string_t *s = v;
    if (s->cls != &spacebound_String_class || sb_string_utf8_length(s) != 4) {
        return 0;
    }
    const char *t = "true";
    for (int i = 0; i < 4; i++) {
        char c = sb_string_utf8(s)[i];
        if (c >= 'A' && c <= 'Z') {
            c = (char)(c - 'A' + 'a');
        }
        if (c != t[i]) {
            return 0;
        }
    }
    return 1;
}

int spacebound_objects_hash(void *obj) {
    if (!obj) {
        return 0;
    }
    return spacebound_virtual_hash(obj);
}

void *spacebound_objects_tostring(void *obj, void *fallback, int has_fallback) {
    if (!obj) {
        if (has_fallback) {
            return fallback;
        }
        return spacebound_string_null();
    }
    return spacebound_default_tostring(obj);
}

void *spacebound_object_require_nonnull_msg(void *obj, void *msg) {
    if (!obj) {
        if (msg) {
            string_t *s = msg;
            char *buf = malloc((size_t)sb_string_utf8_length(s) + 1);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            memcpy(buf, sb_string_utf8(s), (size_t)sb_string_utf8_length(s));
            buf[sb_string_utf8_length(s)] = '\0';
            spacebound_throw_builtin("java/lang/NullPointerException", buf);
            free(buf);
        } else {
            spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        }
    }
    return obj;
}

void *spacebound_thread_name(void *thread) {
    if (!thread) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_thread_obj_t *t = thread;
    const char *name = (t == &spacebound_main_thread || !t->name) ? "main" : t->name;
    // A Java Thread object built by other means (e.g. a deserialized stub)
    // still reports the main name rather than crashing on a missing one.
    return spacebound_new_string(name, (int)strlen(name));
}

int spacebound_thread_is_alive(void *thread) {
    if (!thread) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    spacebound_thread_obj_t *t = thread;
    pthread_mutex_lock(&t->sleep_mu);
    int alive = t->started && !t->finished;
    pthread_mutex_unlock(&t->sleep_mu);
    return alive;
}

long long spacebound_current_time_millis(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_REALTIME, &ts) != 0) {
        return 0;
    }
    return (long long)ts.tv_sec * 1000LL + (long long)ts.tv_nsec / 1000000LL;
}

// ---------------------------------------------------------------------------
// Remaining ordinary String, builder, Math, Arrays, Optional, and box hooks.
// ---------------------------------------------------------------------------

void *spacebound_optional_of(void *value, int nullable) {
    if (!value && !nullable) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!value) {
        return &spacebound_empty_optional;
    }
    spacebound_optional_obj_t *o = spacebound_alloc(sizeof(spacebound_optional_obj_t));
    o->cls = &spacebound_Optional_class;
    o->empty = 0;
    o->value = value;
    return o;
}

int spacebound_optional_is_present(void *opt) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return !((spacebound_optional_obj_t *)opt)->empty;
}

int spacebound_optional_is_empty(void *opt) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((spacebound_optional_obj_t *)opt)->empty;
}

void *spacebound_optional_get(void *opt) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_optional_obj_t *o = opt;
    if (o->empty) {
        spacebound_throw_builtin("java/util/NoSuchElementException", "No value present");
        return NULL;
    }
    return o->value;
}

int spacebound_string_content_equals(void *sv, void *other) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!other) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"java.lang.CharSequence.length()\" because \"cs\" is null");
        return 0;
    }
    void *text = other;
    spacebound_class_t *meta = *(spacebound_class_t **)other;
    if (spacebound_is_builder_class(meta)) {
        text = spacebound_sb_tostring(other);
    } else if (meta != &spacebound_String_class) {
        text = spacebound_cs_tostring(other);
        if (spacebound_pending) {
            return 0;
        }
    }
    return spacebound_string_equals(sv, text);
}

int spacebound_string_region_matches(void *sv, int toffset, void *other, int ooffset, int len) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!other) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"other\" is null");
        return 0;
    }
    string_t *s = sv;
    string_t *o = other;
    // A negative length matches, as on the JVM.
    if (toffset < 0 || ooffset < 0 || toffset > (long long)sb_string_unit_len(s) - len
        || ooffset > (long long)sb_string_unit_len(o) - len) {
        return 0;
    }
    for (int i = 0; i < len; i++) {
        if (string_unit_at(s, toffset + i) != string_unit_at(o, ooffset + i)) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_string_strip_leading(void *sv) {
    string_t *s = sv;
    int n = sb_string_unit_len(s);
    int begin = 0;
    while (begin < n && unit_is_strip(string_unit_at(s, begin))) {
        begin++;
    }
    return begin == 0 ? sv : string_slice_units(s, begin, n);
}

void *spacebound_string_strip_trailing(void *sv) {
    string_t *s = sv;
    int n = sb_string_unit_len(s);
    int end = n;
    while (end > 0 && unit_is_strip(string_unit_at(s, end - 1))) {
        end--;
    }
    return end == n ? sv : string_slice_units(s, 0, end);
}

int spacebound_string_code_point_at(void *sv, int index) {
    string_t *s = sv;
    int n = sb_string_unit_len(s);
    if (index < 0 || index >= n) {
        sb_throw_string_index(index, n);
        return 0;
    }
    int ch = string_unit_at(s, index);
    if (ch >= 0xD800 && ch <= 0xDBFF && index + 1 < n) {
        int lo = string_unit_at(s, index + 1);
        if (lo >= 0xDC00 && lo <= 0xDFFF) {
            return 0x10000 + ((ch - 0xD800) << 10) + (lo - 0xDC00);
        }
    }
    return ch;
}

void *spacebound_string_join_seq(void *delim, void *parts) {
    if (!delim || !parts) {
        spacebound_throw_builtin("java/lang/NullPointerException", !delim
            ? "Cannot invoke \"java.lang.CharSequence.toString()\" because \"delimiter\" is null"
            : "Cannot read the array length because \"elements\" is null");
        return NULL;
    }
    array_header_t *header = parts;
    void **slots = (void **)ARRAY_DATA(parts);
    string_t *d = delim;
    spacebound_class_t *dm = *(spacebound_class_t **)delim;
    if (dm != &spacebound_String_class) {
        d = spacebound_default_tostring(delim);
    }
    // Each part's text once, in a buffer that the collector updates.
    int count = header->length;
    void **texts = alloc_refs((size_t)(count > 0 ? 2 * count - 1 : 1));
    int at = 0;
    for (int i = 0; i < count; i++) {
        void *part = slots[i];
        void *text = part ? spacebound_default_tostring(part) : spacebound_string_null();
        if (spacebound_pending) {
            return NULL;
        }
        if (i > 0) {
            texts[at++] = d;
        }
        texts[at++] = text;
    }
    return string_join_parts((string_t *const *)texts, at);
}

static void append_bytes(char **buf, int *len, int *cap, const char *text, int n) {
    if (*len + n + 1 > *cap) {
        int next = (*cap ? *cap * 2 : 32);
        while (next < *len + n + 1) {
            next *= 2;
        }
        char *grown = realloc(*buf, (size_t)next);
        if (!grown) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        *buf = grown;
        *cap = next;
    }
    memcpy(*buf + *len, text, (size_t)n);
    *len += n;
    (*buf)[*len] = '\0';
}

void *spacebound_arrays_tostring(void *array) {
    if (!array) {
        return spacebound_string_null();
    }
    array_header_t *header = array;
    const char *name = header->cls && header->cls->name ? header->cls->name : "";
    char *buf = NULL;
    int len = 0;
    int cap = 0;
    append_bytes(&buf, &len, &cap, "[", 1);
    for (int i = 0; i < header->length; i++) {
        if (i) {
            append_bytes(&buf, &len, &cap, ", ", 2);
        }
        char tmp[64];
        int tn = 0;
        if (strcmp(name, "[I") == 0) {
            tn = snprintf(tmp, sizeof(tmp), "%d", array_int(array, 'I', i));
        } else if (strcmp(name, "[J") == 0) {
            tn = snprintf(tmp, sizeof(tmp), "%lld", (long long)((int64_t *)ARRAY_DATA(array))[i]);
        } else if (strcmp(name, "[Z") == 0) {
            const char *t = array_int(array, 'Z', i) ? "true" : "false";
            append_bytes(&buf, &len, &cap, t, (int)strlen(t));
            continue;
        } else if (strcmp(name, "[B") == 0 || strcmp(name, "[S") == 0) {
            tn = snprintf(tmp, sizeof(tmp), "%d", array_int(array, name[1], i));
        } else if (strcmp(name, "[C") == 0) {
            char ch[4];
            int cn = sb_encode_code_point((uint32_t)array_int(array, 'C', i), ch);
            append_bytes(&buf, &len, &cap, ch, cn);
            continue;
        } else if (strcmp(name, "[F") == 0) {
            unsigned bits = (unsigned)((int32_t *)ARRAY_DATA(array))[i];
            float value;
            memcpy(&value, &bits, sizeof(value));
            sb_format_fp(tmp, sizeof(tmp), (double)value, 1);
            tn = (int)strlen(tmp);
        } else if (strcmp(name, "[D") == 0) {
            unsigned long long bits = ((unsigned long long *)ARRAY_DATA(array))[i];
            double value;
            memcpy(&value, &bits, sizeof(value));
            sb_format_fp(tmp, sizeof(tmp), value, 0);
            tn = (int)strlen(tmp);
        } else if (name[0] == '[' && name[1] == 'L') {
            void *elt = ((void **)ARRAY_DATA(array))[i];
            string_t *text = elt ? spacebound_default_tostring(elt) : spacebound_string_null();
            append_bytes(&buf, &len, &cap, sb_string_utf8(text), sb_string_utf8_length(text));
            continue;
        } else {
            tn = snprintf(tmp, sizeof(tmp), "?");
        }
        append_bytes(&buf, &len, &cap, tmp, tn);
    }
    append_bytes(&buf, &len, &cap, "]", 1);
    void *out = sb_new_text(buf, len);
    free(buf);
    return out;
}

int spacebound_arrays_equals(void *a, void *b) {
    if (a == b) {
        return 1;
    }
    if (!a || !b) {
        return 0;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    if (ha->length != hb->length || !ha->cls || !hb->cls || strcmp(ha->cls->name, hb->cls->name) != 0) {
        return 0;
    }
    const char *name = ha->cls->name;
    if (strcmp(name, "[D") == 0) {
        return spacebound_arrays_equals_double(a, b);
    }
    if (strcmp(name, "[F") == 0) {
        unsigned *ea = (unsigned *)ARRAY_DATA(a);
        unsigned *eb = (unsigned *)ARRAY_DATA(b);
        for (int i = 0; i < ha->length; i++) {
            unsigned xa = ea[i];
            unsigned xb = eb[i];
            if ((xa & 0x7f800000u) == 0x7f800000u && (xa & 0x007fffffu) != 0) {
                xa = 0x7fc00000u;
            }
            if ((xb & 0x7f800000u) == 0x7f800000u && (xb & 0x007fffffu) != 0) {
                xb = 0x7fc00000u;
            }
            if (xa != xb) {
                return 0;
            }
        }
        return 1;
    }
    if (name[0] == '[' && name[1] != 'L' && name[1] != '[') {
        int width = primitive_width(name[1]);
        return memcmp(ARRAY_DATA(a), ARRAY_DATA(b), (size_t)width * (size_t)ha->length) == 0;
    }
    void **ea = (void **)ARRAY_DATA(a);
    void **eb = (void **)ARRAY_DATA(b);
    for (int i = 0; i < ha->length; i++) {
        if (ea[i] == eb[i]) {
            continue;
        }
        if (!ea[i] || !eb[i] || !spacebound_virtual_equals(ea[i], eb[i])) {
            return 0;
        }
        if (spacebound_pending) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_arrays_copyof(void *array, int length) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (length < 0) {
        throw_negative_array_size(length);
        return NULL;
    }
    array_header_t *header = array;
    const char *name = header->cls->name;
    void *out = NULL;
    if (name[0] == '[' && name[1] != 'L' && name[1] != '[') {
        out = spacebound_new_primitive_array((unsigned char)name[1], length);
        int width = primitive_width(name[1]);
        int n = header->length < length ? header->length : length;
        memcpy(ARRAY_DATA(out), ARRAY_DATA(array), (size_t)width * (size_t)n);
    } else {
        // Element class is recovered from the array class name.
        out = spacebound_new_objarray(&spacebound_Object_class, length);
        ((array_header_t *)out)->cls = header->cls;
        sb_publish();
        int n = header->length < length ? header->length : length;
        memcpy(ARRAY_DATA(out), ARRAY_DATA(array), sizeof(void *) * (size_t)n);
    }
    return out;
}

void spacebound_arrays_fill_int(void *array, int value) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    array_header_t *header = array;
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    for (int i = 0; i < header->length; i++) {
        slots[i] = value;
    }
}

static int arrays_range_check(int length, int from, int to);

void spacebound_arrays_fill_range_int(void *array, int from, int to, int value) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    array_header_t *header = array;
    if (!arrays_range_check(header->length, from, to)) {
        return;
    }
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    for (int i = from; i < to; i++) {
        slots[i] = value;
    }
}

static int cmp_int(const void *a, const void *b) {
    int32_t x = *(const int32_t *)a;
    int32_t y = *(const int32_t *)b;
    return (x > y) - (x < y);
}

void spacebound_arrays_sort_int(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    array_header_t *header = array;
    qsort(ARRAY_DATA(array), (size_t)header->length, sizeof(int32_t), cmp_int);
}

int spacebound_arrays_binary_search_int(void *array, int key) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    array_header_t *header = array;
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    int lo = 0;
    int hi = header->length - 1;
    while (lo <= hi) {
        int mid = (int)(((unsigned)lo + (unsigned)hi) >> 1);
        int v = slots[mid];
        if (v < key) {
            lo = mid + 1;
        } else if (v > key) {
            hi = mid - 1;
        } else {
            return mid;
        }
    }
    return -lo - 1;
}

void *spacebound_integer_valueof_str(void *s) {
    int v = spacebound_integer_parse(s);
    if (spacebound_pending) {
        return NULL;
    }
    return spacebound_integer_valueof(v);
}

void *spacebound_long_tostring(long long v) {
    return spacebound_string_valueof_long(v);
}

static int fp_digit(char c) {
    return c >= '0' && c <= '9';
}

static int fp_hex_digit(char c) {
    return fp_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

static void throw_fp_input(const char *text, int n) {
    const char *prefix = "For input string: \"";
    int prefix_len = (int)strlen(prefix);
    int total = prefix_len + n + 1;
    char *buf = malloc((size_t)total + 1);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    memcpy(buf, prefix, (size_t)prefix_len);
    if (n > 0) {
        memcpy(buf + prefix_len, text, (size_t)n);
    }
    buf[prefix_len + n] = '"';
    buf[total] = '\0';
    spacebound_throw_builtin_len("java/lang/NumberFormatException", buf, total);
    free(buf);
}

// JDK hex floating syntax, including the optional f/d suffix.
static int fp_hex_ok(const char *p, int n) {
    int i = 0;
    if (i < n && (p[i] == '+' || p[i] == '-')) {
        i++;
    }
    if (i + 1 >= n || p[i] != '0' || (p[i + 1] != 'x' && p[i + 1] != 'X')) {
        return 0;
    }
    i += 2;
    int whole = 0;
    while (i < n && fp_hex_digit(p[i])) {
        whole++;
        i++;
    }
    if (i < n && p[i] == '.') {
        i++;
        int frac = 0;
        while (i < n && fp_hex_digit(p[i])) {
            frac++;
            i++;
        }
        if (whole == 0 && frac == 0) {
            return 0;
        }
    } else if (whole == 0) {
        return 0;
    }
    if (i >= n || (p[i] != 'p' && p[i] != 'P')) {
        return 0;
    }
    i++;
    if (i < n && (p[i] == '+' || p[i] == '-')) {
        i++;
    }
    int exp = 0;
    while (i < n && fp_digit(p[i])) {
        exp++;
        i++;
    }
    if (exp == 0) {
        return 0;
    }
    if (i < n && (p[i] == 'f' || p[i] == 'F' || p[i] == 'd' || p[i] == 'D')) {
        i++;
    }
    return i == n;
}

// Validate the trimmed Java decimal syntax. Returns 1 on success, 0 on a
// generic format error, and 2 when a second decimal point is present.
static int fp_decimal_ok(const char *p, int n) {
    int i = 0;
    if (i < n && (p[i] == '+' || p[i] == '-')) {
        i++;
    }
    int digits = 0;
    int dot = 0;
    while (i < n) {
        char c = p[i];
        if (fp_digit(c)) {
            digits = 1;
            i++;
        } else if (c == '.') {
            if (dot) {
                return 2;
            }
            dot = 1;
            i++;
        } else {
            break;
        }
    }
    if (!digits) {
        return 0;
    }
    if (i < n && (p[i] == 'e' || p[i] == 'E')) {
        i++;
        if (i < n && (p[i] == '+' || p[i] == '-')) {
            i++;
        }
        int exp = 0;
        while (i < n && fp_digit(p[i])) {
            exp++;
            i++;
        }
        if (exp == 0) {
            return 0;
        }
    }
    if (i < n && (p[i] == 'f' || p[i] == 'F' || p[i] == 'd' || p[i] == 'D')) {
        i++;
    }
    return i == n ? 1 : 0;
}

static locale_t fp_c_locale(void) {
    static locale_t loc;
    if (!loc) {
        loc = newlocale(LC_ALL_MASK, "C", NULL);
    }
    return loc;
}

// Parse one Java floating literal. `as_float` selects float rounding.
static int parse_fp(void *sv, double *out_d, float *out_f, int as_float) {
    if (!sv) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.trim()\" because \"in\" is null");
        return 0;
    }
    string_t *s = sv;
    int begin = 0;
    int end = sb_string_utf8_length(s);
    while (begin < end && (unsigned char)sb_string_utf8(s)[begin] <= 0x20) {
        begin++;
    }
    while (end > begin && (unsigned char)sb_string_utf8(s)[end - 1] <= 0x20) {
        end--;
    }
    const char *p = sb_string_utf8(s) + begin;
    int n = end - begin;
    if (n == 0) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "empty String");
        return 0;
    }
    int i = 0;
    int negative = 0;
    if (p[i] == '-' || p[i] == '+') {
        negative = p[i] == '-';
        i++;
    }
    if (i < n && p[i] == 'N') {
        if (n - i == 3 && p[i + 1] == 'a' && p[i + 2] == 'N') {
            if (as_float) {
                *out_f = nanf("");
            } else {
                *out_d = nan("");
            }
            return 1;
        }
        throw_fp_input(p, n);
        return 0;
    }
    if (i < n && p[i] == 'I') {
        if (n - i == 8 && memcmp(p + i, "Infinity", 8) == 0) {
            if (as_float) {
                *out_f = negative ? -INFINITY : INFINITY;
            } else {
                *out_d = negative ? -INFINITY : INFINITY;
            }
            return 1;
        }
        throw_fp_input(p, n);
        return 0;
    }
    int hex = i + 1 < n && p[i] == '0' && (p[i + 1] == 'x' || p[i + 1] == 'X');
    if (hex) {
        if (!fp_hex_ok(p, n)) {
            throw_fp_input(p, n);
            return 0;
        }
    } else {
        int ok = fp_decimal_ok(p, n);
        if (ok == 2) {
            spacebound_throw_builtin("java/lang/NumberFormatException", "multiple points");
            return 0;
        }
        if (ok != 1) {
            throw_fp_input(p, n);
            return 0;
        }
    }
    char stack[128];
    char *buf = stack;
    if (n + 1 > (int)sizeof(stack)) {
        buf = malloc((size_t)n + 1);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
    }
    memcpy(buf, p, (size_t)n);
    buf[n] = '\0';
    int conv = n;
    char last = buf[conv - 1];
    if (last == 'f' || last == 'F' || last == 'd' || last == 'D') {
        buf[conv - 1] = '\0';
    }
    locale_t loc = fp_c_locale();
    if (as_float) {
        *out_f = loc ? strtof_l(buf, NULL, loc) : strtof(buf, NULL);
    } else {
        *out_d = loc ? strtod_l(buf, NULL, loc) : strtod(buf, NULL);
    }
    if (buf != stack) {
        free(buf);
    }
    return 1;
}

double spacebound_double_parse(void *s) {
    double v = 0;
    if (!parse_fp(s, &v, NULL, 0)) {
        return 0;
    }
    return v;
}

float spacebound_float_parse(void *s) {
    float v = 0;
    if (!parse_fp(s, NULL, &v, 1)) {
        return 0;
    }
    return v;
}











void *spacebound_boolean_tostring(int v) {
    return spacebound_string_valueof_bool(v != 0);
}

void spacebound_system_gc(void) {
    sb_gc_collect();
}

void spacebound_thread_sleep(long long millis) {
    if (millis < 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "timeout value is negative");
        return;
    }
    spacebound_thread_obj_t *self = spacebound_thread_self();
    struct timespec deadline = deadline_after(millis, 0);
    int interrupted;
    begin_waiting(self, WAITS_WITH_LIMIT);
    sb_gc_enter_safe();
    pthread_mutex_lock(&self->sleep_mu);
    // An already-interrupted thread throws without sleeping, and the
    // throw clears the flag, matching the JVM.
    while (!(interrupted = take_interrupt(self))) {
        if (pthread_cond_timedwait(&self->sleep_cond, &self->sleep_mu, &deadline) == ETIMEDOUT) {
            break;
        }
    }
    pthread_mutex_unlock(&self->sleep_mu);
    sb_gc_leave_safe();
    atomic_store(&self->waits, RUNS);
    if (interrupted) {
        spacebound_throw_builtin("java/lang/InterruptedException", "sleep interrupted");
    }
}

// ConstantPool methods describe the JVM's class-file constant pool, which a
// native image does not have. Reaching one is an explicit rejection.
static void constant_pool_unsupported(void) {
    spacebound_throw_builtin("java/lang/UnsupportedOperationException",
        "jdk.internal.reflect.ConstantPool is not available in a native image");
}

int spacebound_constant_pool_unsupported_int(void *a, void *b, void *c, void *d) {
    (void)a; (void)b; (void)c; (void)d;
    constant_pool_unsupported();
    return 0;
}

long long spacebound_constant_pool_unsupported_long(void *a, void *b, void *c, void *d) {
    (void)a; (void)b; (void)c; (void)d;
    constant_pool_unsupported();
    return 0;
}

void *spacebound_constant_pool_unsupported_ptr(void *a, void *b, void *c, void *d) {
    (void)a; (void)b; (void)c; (void)d;
    constant_pool_unsupported();
    return NULL;
}

// The name of a Thread.State.
void *spacebound_thread_state(void *thread) {
    spacebound_thread_obj_t *t = thread;
    if (!t->started && t != &spacebound_main_thread) {
        return LITERAL("NEW");
    }
    pthread_mutex_lock(&t->sleep_mu);
    int finished = t->finished;
    pthread_mutex_unlock(&t->sleep_mu);
    if (finished) {
        return LITERAL("TERMINATED");
    }
    switch (atomic_load(&t->waits)) {
        case WAITS: return LITERAL("WAITING");
        case WAITS_WITH_LIMIT: return LITERAL("TIMED_WAITING");
        case WAITS_FOR_MONITOR: return LITERAL("BLOCKED");
        default: return LITERAL("RUNNABLE");
    }
}

// ForkJoinPool.managedBlock in an image without a pool.
void spacebound_managed_block(void *blocker, int releasable_slot, int block_slot) {
    spacebound_class_t *cls = *(spacebound_class_t **)blocker;
    if (!cls->vtable || releasable_slot < 0 || block_slot < 0 || releasable_slot >= cls->vtable_len
        || block_slot >= cls->vtable_len) {
        spacebound_trap_abstract();
        return;
    }
    int (*is_releasable)(void *) = (int (*)(void *))cls->vtable[releasable_slot];
    int (*block)(void *) = (int (*)(void *))cls->vtable[block_slot];
    while (!is_releasable(blocker) && !spacebound_pending && !block(blocker) && !spacebound_pending) {
    }
}

// The container of a pool's threads is null.
void spacebound_container_start(void *container, void *thread) {
    (void)container;
    spacebound_thread_start(thread);
}

void spacebound_container_close(void *container) {
    (void)container;
}

// VarHandle: the place of a field in its object, or the address of a static
// field.
typedef struct {
    spacebound_class_t *cls;
    long long offset;
    int kind;
} var_handle_t;

static spacebound_class_t var_handle_class = {
    CLASS_HEADER, "java/lang/invoke/VarHandle", &spacebound_Object_class, NULL, 0};
static spacebound_class_t method_lookup_class = {
    CLASS_HEADER, "java/lang/invoke/MethodHandles$Lookup", &spacebound_Object_class, NULL, 0};

void *spacebound_var_handle_new(int kind, long long offset) {
    var_handle_t *handle = alloc_struct(sizeof(var_handle_t));
    handle->cls = &var_handle_class;
    handle->offset = offset;
    handle->kind = kind;
    return handle;
}

static int handle_letter(const char *descriptor) {
    return *descriptor == '[' ? 'L' : *descriptor;
}

void *spacebound_var_handle_of_array(void *array_class) {
    spacebound_class_t *cls = array_class;
    if (!cls) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (cls->name[0] != '[') {
        char message[512];
        snprintf(message, sizeof(message), "not an array: %s%s",
            spacebound_class_is_primitive(cls) ? "" : spacebound_class_is_interface(cls) ? "interface " : "class ", cls->name);
        for (char *c = message; *c; c++) {
            *c = *c == '/' ? '.' : *c;
        }
        spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
        return NULL;
    }
    return spacebound_var_handle_new(HANDLE_ARRAY + handle_letter(cls->name + 1), 0);
}

// MethodHandles.byteArrayViewVarHandle and byteBufferViewVarHandle, which
// `shape` tells apart, with a class or byte order that only
// the running program knows. The view type comes from the class name; the
// byte order from the name inside the ByteOrder value.
void *spacebound_var_handle_of_byte_view(void *array_class, void *order, int shape) {
    if (!array_class) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!order) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *view = array_class;
    const char *name = view->name;
    int type = 0;
    if (name && name[0] == '[' && name[1] && name[2] == '\0') {
        if (name[1] == 'S' || name[1] == 'C' || name[1] == 'I' || name[1] == 'J'
            || name[1] == 'F' || name[1] == 'D')
        {
            type = (unsigned char)name[1];
        }
    }
    if (!type) {
        int is_array = name && name[0] == '[';
        spacebound_throw_builtin(
            is_array ? "java/lang/UnsupportedOperationException" : "java/lang/IllegalArgumentException",
            is_array ? NULL : "not an array type");
        return NULL;
    }
    spacebound_class_t *order_class = *(spacebound_class_t **)order;
    if (!order_class || !order_class->name || strcmp(order_class->name, "java/nio/ByteOrder") != 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "not a ByteOrder");
        return NULL;
    }
    // ByteOrder has one instance field, its name, first in the object.
    void *name_text = *(void **)((char *)order + 8);
    if (!name_text) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "empty ByteOrder");
        return NULL;
    }
    string_t *text = name_text;
    int little = sb_string_utf8_length(text) == 13 && memcmp(sb_string_utf8(text), "LITTLE_ENDIAN", 13) == 0;
    if (!little && !(sb_string_utf8_length(text) == 10 && memcmp(sb_string_utf8(text), "BIG_ENDIAN", 10) == 0)) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "unknown ByteOrder");
        return NULL;
    }
    return spacebound_var_handle_new(type + shape + (little ? HANDLE_LOWEST_FIRST : 0), 0);
}

void *spacebound_var_handle_of_field(void *field) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    long long place = f ? spacebound_unsafe_field_offset(NULL, f) : 0;
    if (spacebound_pending) {
        return NULL;
    }
    if (f->is_static) {
        initialize_class(f->declaring);
        if (spacebound_pending) {
            return NULL;
        }
    }
    return spacebound_var_handle_new((f->is_static ? HANDLE_STATIC : 0) + handle_letter(f->descriptor), place);
}

// Lookup.findVarHandle and findStaticVarHandle for names that only the running
// program knows.
void *spacebound_var_handle_find(void *owner, void *name, void *type, int is_static) {
    char *text = owner && type ? reflect_string_copy(name) : NULL;
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    for (spacebound_class_t *cls = owner; cls; cls = cls->super) {
        spacebound_reflect_field_entry_t *entry = field_entry_named(cls, text);
        if (!entry) {
            continue;
        }
        void *field = field_from_entry(cls, entry);
        if (spacebound_field_get_type(field) != type) {
            continue;
        }
        if (!!entry->is_static != is_static) {
            spacebound_throw_builtin(
                "java/lang/IllegalAccessException",
                is_static ? "expected static field, but the field is not" : "the field is static");
            free(text);
            return NULL;
        }
        free(text);
        return spacebound_var_handle_of_field(field);
    }
    char message[1400];
    int length = snprintf(message, sizeof(message), "no such field: %s.%s", ((spacebound_class_t *)owner)->name, text);
    int type_end = length + 1 + snprintf(message + length, sizeof(message) - (size_t)length, "/%s", ((spacebound_class_t *)type)->name);
    free(text);
    for (int i = 0; i < type_end - 1 && message[i]; i++) {
        message[i] = message[i] == '/' && i != length ? '.' : message[i];
    }
    length = (int)strlen(message);
    snprintf(message + length, sizeof(message) - (size_t)length, "/%s", is_static ? "getStatic" : "getField");
    spacebound_throw_builtin("java/lang/NoSuchFieldException", message);
    return NULL;
}

long long spacebound_var_handle_offset(void *object, int kind) {
    var_handle_t *handle = object;
    if (!handle) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (handle->kind != kind) {
        fprintf(stderr, "spacebound: a VarHandle is used with a type other than its own\n");
        abort();
    }
    return handle->offset;
}

// For a null handle the caller goes on to the check of that.
int spacebound_var_handle_matches(void *object, int kind) {
    return !object || ((var_handle_t *)object)->kind == kind;
}

static field_value_t handle_value(char from, int64_t bits, char to) {
    field_value_t value = {from, bits};
    if (from == 'L') {
        if (!bits) {
            spacebound_throw_builtin("java/lang/NullPointerException", NULL);
            return value;
        }
        value = value_unboxed((void *)(intptr_t)bits);
        if (!value.kind || !value_widens(value.kind, to)) {
            spacebound_throw_builtin("java/lang/ClassCastException", NULL);
            return value;
        }
    }
    if (!value_widens(value.kind, to)) {
        fprintf(stderr, "spacebound: a VarHandle is used with a type other than its own\n");
        abort();
    }
    return value_widened(value, to);
}

static int handle_exchange(void *place, field_value_t *expected, field_value_t new) {
    switch (primitive_width(new.kind)) {
    case 1: {
        int8_t old = (int8_t)expected->bits;
        int done = atomic_compare_exchange_strong((_Atomic int8_t *)place, &old, (int8_t)new.bits);
        expected->bits = old;
        return done;
    }
    case 2: {
        int16_t old = (int16_t)expected->bits;
        int done = atomic_compare_exchange_strong((_Atomic int16_t *)place, &old, (int16_t)new.bits);
        expected->bits = new.kind == 'C' ? (uint16_t)old : old;
        return done;
    }
    case 4: {
        int32_t old = (int32_t)expected->bits;
        int done = atomic_compare_exchange_strong((_Atomic int32_t *)place, &old, (int32_t)new.bits);
        expected->bits = old;
        return done;
    }
    default: {
        int64_t old = expected->bits;
        int done = atomic_compare_exchange_strong((_Atomic int64_t *)place, &old, new.bits);
        expected->bits = old;
        return done;
    }
    }
}

static field_value_t handle_updated(int operation, field_value_t old, field_value_t by) {
    switch (operation) {
    case 4: return by;
    case 5:
        if (old.kind == 'F') {
            return value_of_float(value_float(old.bits) + value_float(by.bits));
        }
        if (old.kind == 'D') {
            return value_of_double(value_double(old.bits) + value_double(by.bits));
        }
        return (field_value_t){old.kind, (int64_t)((uint64_t)old.bits + (uint64_t)by.bits)};
    case 6: return (field_value_t){old.kind, old.bits & by.bits};
    case 7: return (field_value_t){old.kind, old.bits | by.bits};
    default: return (field_value_t){old.kind, old.bits ^ by.bits};
    }
}

// A call of VarHandle.get, getAndAdd and so on with other types than those of
// its field: it converts the values as `asType` of a method handle does. The
// letters are the operation, the types of up to two values and that of the
// result, a byte each.
int64_t spacebound_var_handle_convert(
    void *object, void *owner, int shape, int letters, int64_t first, int64_t second) {
    var_handle_t *handle = object;
    char kind = (char)(handle->kind & 0xff);
    int operation = letters & 0xff;
    char result = (char)((unsigned)letters >> 24);
    if ((handle->kind & ~0xff) != shape || kind == 'L') {
        fprintf(stderr, "spacebound: a VarHandle is used with a type other than its own\n");
        abort();
    }
    if (shape == 0 && !owner) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    field_value_t values[2] = {{kind, 0}, {kind, 0}};
    int count = operation == 0 ? 0 : operation == 2 || operation == 3 ? 2 : 1;
    for (int i = 0; i < count; i++) {
        values[i] = handle_value((char)(letters >> (8 * (i + 1)) & 0xff), i ? second : first, kind);
        if (spacebound_pending) {
            return 0;
        }
    }
    void *place = shape == HANDLE_STATIC ? (void *)(intptr_t)handle->offset : (char *)owner + handle->offset;
    field_value_t old = {kind, 0};
    if (operation == 1) {
        value_write(place, values[0], 1);
        return 0;
    }
    if (operation == 0) {
        old = value_read(place, kind, 1);
    } else if (operation == 2 || operation == 3) {
        old = values[0];
        int done = handle_exchange(place, &old, values[1]);
        if (operation == 2) {
            return done;
        }
    } else {
        old = value_read(place, kind, 1);
        while (!handle_exchange(place, &old, handle_updated(operation, old, values[0]))) {
        }
    }
    if (result == 'V') {
        return 0;
    }
    if (result == 'L') {
        return (int64_t)(intptr_t)value_boxed(old);
    }
    if (!value_widens(kind, result)) {
        fprintf(stderr, "spacebound: a VarHandle is used with a type other than its own\n");
        abort();
    }
    return value_widened(old, result).bits;
}

static field_value_t view_value(char kind, uint64_t bits) {
    switch (kind) {
    case 'S': return (field_value_t){kind, (int16_t)bits};
    case 'C': return (field_value_t){kind, (uint16_t)bits};
    case 'I': return (field_value_t){kind, (int32_t)bits};
    case 'F': return (field_value_t){kind, (int64_t)(uint32_t)bits};
    default: return (field_value_t){kind, (int64_t)bits};
    }
}

// The bytes of a number in the other order, if the memory has it so.
static uint64_t view_order(uint64_t bits, int width, int swaps) {
    return !swaps ? bits : width == 2 ? __builtin_bswap16((uint16_t)bits)
        : width == 4 ? __builtin_bswap32((uint32_t)bits) : __builtin_bswap64(bits);
}

// A VarHandle on the numbers in a byte[] or a ByteBuffer. Of a buffer, the
// bytes start at `start` from its array or at that address, and it ends at
// `length`. `letters` are as in spacebound_var_handle_convert; 16 is for an
// operation that is not a plain one and needs a place that is a multiple of the
// size of the number, and 32 for a buffer.
int64_t spacebound_view_access(
    void *object, void *bytes, int64_t start, int length, int read_only, int index, int letters, int64_t first,
    int64_t second, const char *method
) {
    var_handle_t *handle = object;
    int is_buffer = letters & 32, operation = letters & 15;
    if (!handle || (!is_buffer && !bytes)) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    char kind = (char)(handle->kind & 0xff), result = (char)((unsigned)letters >> 24);
    int shape = HANDLE_VIEW | (is_buffer ? HANDLE_BUFFER : 0);
    if ((handle->kind & ~0xff & ~HANDLE_LOWEST_FIRST) != shape) {
        fprintf(stderr, "spacebound: a VarHandle is used with a type other than its own\n");
        abort();
    }
    int width = primitive_width(kind);
    if ((width == 2 && operation > 1) || ((kind == 'F' || kind == 'D') && operation > 4)) {
        spacebound_throw_builtin("java/lang/UnsupportedOperationException", method);
        return 0;
    }
    field_value_t values[2] = {{kind, 0}, {kind, 0}};
    int count = operation == 0 ? 0 : operation == 2 || operation == 3 ? 2 : 1;
    for (int i = 0; i < count; i++) {
        values[i] = handle_value((char)(letters >> (8 * (i + 1)) & 0xff), i ? second : first, kind);
        if (spacebound_pending) {
            return 0;
        }
    }
    if (!is_buffer) {
        start = MEMORY_BASE;
        length = array_length_of(bytes);
    } else if (read_only && operation != 0) {
        spacebound_throw_builtin("java/nio/ReadOnlyBufferException", NULL);
        return 0;
    }
    char text[96];
    if (index < 0 || index > length - width) {
        snprintf(text, sizeof(text), "Index %d out of bounds for length %d", index, length - width + 1);
        spacebound_throw_builtin(
            is_buffer ? "java/lang/IndexOutOfBoundsException" : "java/lang/ArrayIndexOutOfBoundsException", text);
        return 0;
    }
    void *place = memory_at(bytes, start + index);
    if (letters & 16 && (start + index) % width) {
        snprintf(text, sizeof(text), "Misaligned access at index: %d", index);
        spacebound_throw_builtin("java/lang/IllegalStateException", text);
        return 0;
    }
    // The machines that Spacebound compiles for have the lowest byte first.
    int swaps = !(handle->kind & HANDLE_LOWEST_FIRST);
    uint64_t raw = view_order((uint64_t)values[0].bits, width, swaps);
    field_value_t old = {kind, 0};
    if (operation <= 1) {
        if (!(letters & 16)) {
            if (operation) {
                memcpy(place, &raw, (size_t)width);
            } else {
                raw = 0;
                memcpy(&raw, place, (size_t)width);
            }
        } else if (operation) {
            if (width == 2) {
                atomic_store((_Atomic uint16_t *)place, (uint16_t)raw);
            } else if (width == 4) {
                atomic_store((_Atomic uint32_t *)place, (uint32_t)raw);
            } else {
                atomic_store((_Atomic uint64_t *)place, raw);
            }
        } else {
            raw = width == 2 ? atomic_load((_Atomic uint16_t *)place)
                : width == 4 ? atomic_load((_Atomic uint32_t *)place) : atomic_load((_Atomic uint64_t *)place);
        }
        if (operation) {
            return 0;
        }
        old = view_value(kind, view_order(raw, width, swaps));
    } else {
        char whole = width == 4 ? 'I' : 'J';
        int is_exchange = operation <= 3, done;
        field_value_t seen = {whole, (int64_t)raw};
        if (!is_exchange) {
            seen.bits = width == 4 ? (int64_t)atomic_load((_Atomic uint32_t *)place) : (int64_t)atomic_load((_Atomic uint64_t *)place);
        }
        do {
            old = is_exchange ? values[0] : view_value(kind, view_order((uint64_t)seen.bits, width, swaps));
            field_value_t new = is_exchange ? values[1] : handle_updated(operation, old, values[0]);
            done = handle_exchange(place, &seen, (field_value_t){whole, (int64_t)view_order((uint64_t)new.bits, width, swaps)});
        } while (!done && !is_exchange);
        if (operation == 2) {
            return done;
        }
        old = view_value(kind, view_order((uint64_t)seen.bits, width, swaps));
    }
    if (result == 'V') {
        return 0;
    }
    if (result == 'L') {
        return (int64_t)(intptr_t)value_boxed(old);
    }
    if (!value_widens(kind, result)) {
        fprintf(stderr, "spacebound: a VarHandle is used with a type other than its own\n");
        abort();
    }
    return value_widened(old, result).bits;
}

// Only says where fields are looked up, and every field is found here.
void *spacebound_method_lookup(void) {
    void **sb_lookup_class = spacebound_alloc(sizeof(void *));
    *sb_lookup_class = &method_lookup_class;
    return sb_lookup_class;
}

int spacebound_character_digit(int ch, int radix);


// ---------------------------------------------------------------------------
// Next ordinary hooks found by the remaining-hole scan.
// ---------------------------------------------------------------------------



void *spacebound_string_valueof_chars(void *chars) {
    if (!chars) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"value\" is null");
        return NULL;
    }
    array_header_t *header = chars;
    uint16_t *elems = (uint16_t *)ARRAY_DATA(chars);
    uint16_t *units = malloc(sizeof(uint16_t) * (size_t)(header->length > 0 ? header->length : 1));
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < header->length; i++) {
        units[i] = (uint16_t)elems[i];
    }
    string_t *out = sb_string_from_units(units, header->length);
    free(units);
    return out;
}

// NumberFormatException.forCharSequence.
static void throw_for_range(void *text, int index) {
    string_t *s = text;
    size_t cap = (size_t)sb_string_utf8_length(s) + 64;
    char *buf = malloc(cap);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    snprintf(buf, cap, "Error at index %d in: \"%.*s\"", index, sb_string_utf8_length(s), sb_string_utf8(s));
    spacebound_throw_builtin("java/lang/NumberFormatException", buf);
    free(buf);
}

// Integer.parseInt(CharSequence, int, int, int).
int spacebound_integer_parse_range(void *cs, int begin, int end, int radix) {
    void *all = spacebound_cs_tostring(cs);
    if (spacebound_pending) {
        return 0;
    }
    if (begin < 0 || begin > end || end > string_length(all)) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, string_length(all));
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    if (radix < 2 || radix > 36) {
        return spacebound_integer_parse_radix(all, radix);
    }
    if (begin == end) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "For input string: \"\"");
        return 0;
    }
    void *text = spacebound_string_substring(all, begin, end);
    int n = end - begin;
    int first = spacebound_string_charat(text, 0);
    int neg = first == '-';
    int i = neg || first == '+';
    long long limit = neg ? 2147483648ll : 2147483647ll;
    long long acc = 0;
    if (i == n) {
        throw_for_range(text, i);
        return 0;
    }
    for (; i < n; i++) {
        int d = spacebound_character_digit(spacebound_string_charat(text, i), radix);
        if (d < 0 || acc * radix + d > limit) {
            throw_for_range(text, i);
            return 0;
        }
        acc = acc * radix + d;
    }
    return (int)(neg ? -acc : acc);
}


// The number of a handler that compiled code makes, from 1 for http, if it has
// the first `handlers` of these. The JVM has a handler for the others too, so
// failing as if the protocol were unknown would be wrong.
int spacebound_url_protocol(void *protocol, int handlers) {
    static const char *const known[] = {"http", "https", "mailto", "jmod", "ftp"};
    string_t *s = protocol;
    for (int i = 0; i < 5; i++) {
        if ((size_t)sb_string_utf8_length(s) == strlen(known[i]) && memcmp(sb_string_utf8(s), known[i], (size_t)sb_string_utf8_length(s)) == 0) {
            if (i < handlers) {
                return i + 1;
            }
            char what[64];
            snprintf(what, sizeof(what), "java/net/URL for %s", known[i]);
            spacebound_trap_unimplemented_jdk(what);
        }
    }
    return 0;
}

// The JDK's own classes have no loader.
int spacebound_is_system_loader(void *loader) {
    return loader == NULL;
}

void *spacebound_system_property(void *key) {
    return spacebound_system_get_property0(key);
}

void *spacebound_system_property_or(void *key, void *fallback) {
    void *value = spacebound_system_get_property0(key);
    return value ? value : fallback;
}

// For the classes of Spring that make subclasses; see SpringHooks.swift.
int spacebound_uses_made_classes(void) {
    return 1;
}

void *spacebound_property_of_image(void *key) {
    if (key && strcmp(sb_string_utf8((string_t *)key), "org.graalvm.nativeimage.imagecode") == 0) {
        return LITERAL("runtime");
    }
    return spacebound_system_get_property0(key);
}

// What a URLClassLoader finds in its files.
void *spacebound_loader_no_file(void *action, void *context) {
    (void)action;
    (void)context;
    return NULL;
}

void *spacebound_no_protection_domain(void *type) {
    (void)type;
    return NULL;
}

int spacebound_integer_parse_radix(void *sv, int radix) {
    if (radix < 2) {
        char buf[64];
        snprintf(buf, sizeof(buf), "radix %d less than Character.MIN_RADIX", radix);
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    if (radix > 36) {
        char buf[64];
        snprintf(buf, sizeof(buf), "radix %d greater than Character.MAX_RADIX", radix);
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        throw_for_input(s, radix);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int i = 0;
    int neg = 0;
    if (n > 0 && (units[0] == '+' || units[0] == '-')) {
        neg = units[0] == '-';
        i = 1;
    }
    if (i >= n) {
        free(units);
        throw_for_input(s, radix);
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = neg ? 2147483648ull : 2147483647ull;
    for (; i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        if (acc > (limit - (unsigned)d) / (unsigned)radix) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    free(units);
    int value = neg ? -(int)acc : (int)acc;
    if (neg && acc == 2147483648ull) {
        value = -2147483647 - 1;
    }
    return value;
}

// Integer.getInteger: null if the property is not set or has no number.
void *spacebound_integer_property(void *name) {
    void *text = name && sb_string_utf8_length((string_t *)name) > 0 ? spacebound_system_get_property0(name) : NULL;
    if (!text) {
        return NULL;
    }
    int value = spacebound_integer_decode(text);
    if (spacebound_pending) {
        spacebound_clear_pending();
        return NULL;
    }
    return spacebound_integer_valueof(value);
}

void *spacebound_integer_property_or(void *name, int fallback) {
    void *value = spacebound_integer_property(name);
    return value ? value : spacebound_integer_valueof(fallback);
}

long long spacebound_long_parse_radix(void *sv, int radix) {
    // Reuse the int parser's validation by parsing into 64 bits here.
    if (radix < 2 || radix > 36 || !sv) {
        int ignored = spacebound_integer_parse_radix(sv, radix);
        (void)ignored;
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        throw_for_input(s, radix);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int i = 0;
    int neg = 0;
    if (n > 0 && (units[0] == '+' || units[0] == '-')) {
        neg = units[0] == '-';
        i = 1;
    }
    if (i >= n) {
        free(units);
        throw_for_input(s, radix);
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = neg ? 9223372036854775808ull : 9223372036854775807ull;
    for (; i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        if (acc > (limit - (unsigned)d) / (unsigned)radix) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    free(units);
    if (neg && acc == 9223372036854775808ull) {
        return (-9223372036854775807LL - 1);
    }
    long long value = (long long)acc;
    return neg ? -value : value;
}

void *spacebound_integer_to_radix(int v, int radix) {
    if (radix < 2 || radix > 36) {
        radix = 10;
    }
    if (radix == 10) {
        return spacebound_string_valueof_int(v);
    }
    char buf[40];
    char tmp[40];
    unsigned u = v < 0 ? 0u - (unsigned)v : (unsigned)v;
    int n = 0;
    if (u == 0) {
        tmp[n++] = '0';
    }
    while (u) {
        int d = (int)(u % (unsigned)radix);
        tmp[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        u /= (unsigned)radix;
    }
    if (v < 0) {
        tmp[n++] = '-';
    }
    for (int i = 0; i < n; i++) {
        buf[i] = tmp[n - 1 - i];
    }
    return sb_new_text(buf, n);
}

int spacebound_integer_nlz(int v) {
    return v == 0 ? 32 : __builtin_clz((unsigned)v);
}

void *spacebound_double_tostring(unsigned long long bits) {
    return spacebound_string_valueof_double(bits);
}

void *spacebound_float_tostring(unsigned bits) {
    return spacebound_string_valueof_float(bits);
}

int spacebound_boolean_logic(int a, int b, int op) {
    a = a != 0;
    b = b != 0;
    if (op == 1) return a && b;
    if (op == 2) return a || b;
    return a != b;
}

int spacebound_objects_isnull(void *o) { return o == NULL; }
int spacebound_objects_nonnull(void *o) { return o != NULL; }

int spacebound_objects_check_index(int index, int length) {
    if (index < 0 || index >= length) {
        char buf[80];
        snprintf(buf, sizeof(buf), "Index %d out of bounds for length %d", index, length);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    return index;
}

static int cmp_long(const void *a, const void *b) {
    int64_t x = *(const int64_t *)a;
    int64_t y = *(const int64_t *)b;
    return (x > y) - (x < y);
}

void spacebound_arrays_sort_long(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    qsort(ARRAY_DATA(array), (size_t)((array_header_t *)array)->length, sizeof(int64_t), cmp_long);
}

unsigned long long sb_double_to_long_bits(unsigned long long bits) {
    if ((bits & 0x7ff0000000000000ull) == 0x7ff0000000000000ull && (bits & 0x000fffffffffffffull) != 0) {
        return 0x7ff8000000000000ull;
    }
    return bits;
}

int spacebound_arrays_equals_double(void *a, void *b) {
    if (a == b) return 1;
    if (!a || !b) return 0;
    array_header_t *ha = a;
    array_header_t *hb = b;
    if (ha->length != hb->length) return 0;
    unsigned long long *ea = (unsigned long long *)ARRAY_DATA(a);
    unsigned long long *eb = (unsigned long long *)ARRAY_DATA(b);
    for (int i = 0; i < ha->length; i++) {
        if (sb_double_to_long_bits(ea[i]) != sb_double_to_long_bits(eb[i])) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_arrays_copy_range_int(void *array, int from, int to) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    array_header_t *header = array;
    if (from > to) {
        char buf[64];
        snprintf(buf, sizeof(buf), "%d > %d", from, to);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return NULL;
    }
    if (from < 0 || to > header->length) {
        char buf[96];
        int bad = from < 0 ? from : to;
        snprintf(buf, sizeof(buf), "arraycopy: source index %d out of bounds for int[%d]", bad, header->length);
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
        return NULL;
    }
    int n = to - from;
    void *out = spacebound_new_primitive_array('I', n);
    memcpy(ARRAY_DATA(out), (int32_t *)ARRAY_DATA(array) + from, sizeof(int32_t) * (size_t)n);
    return out;
}

void *spacebound_optional_or_else_throw(void *opt) {
    return spacebound_optional_get(opt);
}





int spacebound_string_last_indexof_char(void *sv, int ch, int from) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    string_t *s = sv;
    int n = sb_string_unit_len(s);
    if (from < 0) {
        return -1;
    }
    if (from >= n) {
        from = n - 1;
    }
    if (ch >= 0 && ch < 0x10000) {
        for (int i = from; i >= 0; i--) {
            if (string_unit_at(s, i) == ch) {
                return i;
            }
        }
        return -1;
    }
    if (ch < 0 || ch > 0x10FFFF) {
        return -1;
    }
    int hi = 0xD800 + ((ch - 0x10000) >> 10);
    int lo = 0xDC00 + ((ch - 0x10000) & 0x3FF);
    for (int i = from < n - 1 ? from : n - 2; i >= 0; i--) {
        if (string_unit_at(s, i) == hi && string_unit_at(s, i + 1) == lo) {
            return i;
        }
    }
    return -1;
}

int spacebound_string_region_matches_fold(void *sv, int ignore, int toffset, void *other, int ooffset, int len) {
    if (!ignore) {
        return spacebound_string_region_matches(sv, toffset, other, ooffset, len);
    }
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!other) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"other\" is null");
        return 0;
    }
    string_t *s = sv;
    string_t *o = other;
    // A negative length matches, as on the JVM.
    if (toffset < 0 || ooffset < 0 || toffset > (long long)sb_string_unit_len(s) - len
        || ooffset > (long long)sb_string_unit_len(o) - len) {
        return 0;
    }
    int sn = 0, on = 0;
    uint16_t *su = sb_string_copy_units(s, &sn);
    uint16_t *ou = sb_string_copy_units(o, &on);
    int same = len <= 0 || string_compare_ci_ranges(su, sn, toffset, len, ou, on, ooffset, len) == 0;
    free(su);
    free(ou);
    return same;
}

void *spacebound_string_valueof_chars_range(void *chars, int offset, int count) {
    if (!chars) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"value\" is null");
        return NULL;
    }
    array_header_t *header = chars;
    if (offset < 0 || count < 0 || offset > header->length - count) {
        char buf[128];
        snprintf(buf, sizeof(buf), "Range [%d, %d + %d) out of bounds for length %d",
            offset, offset, count, header->length);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
        return NULL;
    }
    uint16_t *elems = (uint16_t *)ARRAY_DATA(chars);
    uint16_t *units = malloc(sizeof(uint16_t) * (size_t)(count > 0 ? count : 1));
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < count; i++) {
        units[i] = (uint16_t)elems[offset + i];
    }
    string_t *out = sb_string_from_units(units, count);
    free(units);
    return out;
}

void *spacebound_string_indent(void *sv, int n) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = sv;
    int units_n = 0;
    uint16_t *units = sb_string_copy_units(s, &units_n);
    if (units_n == 0) {
        free(units);
        return s;
    }
    // String.lines(): split on \n, \r, or \r\n. A trailing terminator does not
    // add an extra empty line. indent then joins with \n and appends a final \n.
    int extra = n > 0 ? n : 0;
    int out_n = 0;
    int i = 0;
    while (i < units_n) {
        int start = i;
        while (i < units_n && units[i] != '\n' && units[i] != '\r') {
            i++;
        }
        int line_len = i - start;
        int drop = 0;
        if (n < 0) {
            int limit = n == INT_MIN ? line_len : -n;
            while (drop < line_len && drop < limit && sb_unit_is_java_whitespace(units[start + drop])) {
                drop++;
            }
        }
        if (extra > 0 && out_n > INT_MAX - extra) {
            free(units);
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        out_n += extra + (line_len - drop) + 1;
        if (i < units_n) {
            if (units[i] == '\r' && i + 1 < units_n && units[i + 1] == '\n') {
                i += 2;
            } else {
                i++;
            }
            if (i == units_n) {
                break;
            }
        }
    }
    uint16_t *out = malloc(sizeof(uint16_t) * (size_t)(out_n > 0 ? out_n : 1));
    if (!out) {
        free(units);
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int w = 0;
    i = 0;
    while (i < units_n) {
        int start = i;
        while (i < units_n && units[i] != '\n' && units[i] != '\r') {
            i++;
        }
        int line_len = i - start;
        int drop = 0;
        if (n < 0) {
            int limit = n == INT_MIN ? line_len : -n;
            while (drop < line_len && drop < limit && sb_unit_is_java_whitespace(units[start + drop])) {
                drop++;
            }
        }
        for (int k = 0; k < extra; k++) {
            out[w++] = ' ';
        }
        for (int k = drop; k < line_len; k++) {
            out[w++] = units[start + k];
        }
        out[w++] = '\n';
        if (i < units_n) {
            if (units[i] == '\r' && i + 1 < units_n && units[i + 1] == '\n') {
                i += 2;
            } else {
                i++;
            }
            if (i == units_n) {
                break;
            }
        }
    }
    string_t *made = sb_string_from_units(out, w);
    free(out);
    free(units);
    return made;
}

void *spacebound_long_to_hex(long long v) {
    char buf[20];
    int n = snprintf(buf, sizeof(buf), "%llx", (unsigned long long)v);
    return sb_new_text(buf, n);
}

void *spacebound_boolean_valueof_str(void *s) {
    int v = spacebound_boolean_parse(s);
    return spacebound_boolean_valueof(v);
}


int spacebound_arrays_hash_int(void *array) {
    if (!array) {
        return 0;
    }
    array_header_t *header = array;
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    unsigned result = 1;
    for (int i = 0; i < header->length; i++) {
        result = 31u * result + (unsigned)slots[i];
    }
    return (int)result;
}

int spacebound_objects_hash_array(void *array) {
    if (!array) {
        return 0;
    }
    array_header_t *header = array;
    void **slots = (void **)ARRAY_DATA(array);
    unsigned result = 1;
    for (int i = 0; i < header->length; i++) {
        result = 31u * result + (unsigned)spacebound_objects_hash(slots[i]);
    }
    return (int)result;
}

int spacebound_integer_parse_unsigned(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "For input string: \"\"");
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)sb_string_utf8_length(s) + 64;
        char *buf = malloc(cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", sb_string_utf8_length(s), sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        free(buf);
        return 0;
    }
    int i = (n > 0 && units[0] == '+') ? 1 : 0;
    if (i >= n) {
        free(units);
        throw_for_input(s, 10);
        return 0;
    }
    unsigned long long acc = 0;
    for (; i < n; i++) {
        int digit = spacebound_character_digit(units[i], 10);
        if (digit < 0) {
            free(units);
            throw_for_input(s, 10);
            return 0;
        }
        if (acc > (4294967295ull - (unsigned)digit) / 10ull) {
            free(units);
            size_t cap = (size_t)sb_string_utf8_length(s) + 80;
            char *buf = malloc(cap);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            snprintf(buf, cap, "String value %.*s exceeds range of unsigned int.", sb_string_utf8_length(s), sb_string_utf8(s));
            spacebound_throw_builtin("java/lang/NumberFormatException", buf);
            free(buf);
            return 0;
        }
        acc = acc * 10ull + (unsigned)digit;
    }
    free(units);
    return (int)acc;
}

void *spacebound_string_intern(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = sv;
    return intern_insert(s, intern_spread(sb_string_hash_code(s)));
}

int spacebound_string_code_point_before(void *sv, int index) {
    string_t *s = sv;
    int n = sb_string_unit_len(s);
    if (index < 1 || index > n) {
        sb_throw_string_index(index - 1, n);
        return 0;
    }
    int ch = string_unit_at(s, index - 1);
    if (ch >= 0xDC00 && ch <= 0xDFFF && index >= 2) {
        int hi = string_unit_at(s, index - 2);
        if (hi >= 0xD800 && hi <= 0xDBFF) {
            return 0x10000 + ((hi - 0xD800) << 10) + (ch - 0xDC00);
        }
    }
    return ch;
}

int spacebound_string_code_point_count(void *sv, int begin, int end) {
    string_t *s = sv;
    int n = sb_string_unit_len(s);
    if (begin < 0 || end > n || begin > end) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, n);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    int count = 0;
    for (int i = begin; i < end; i++) {
        int ch = string_unit_at(s, i);
        if (ch >= 0xD800 && ch <= 0xDBFF && i + 1 < end) {
            int lo = string_unit_at(s, i + 1);
            if (lo >= 0xDC00 && lo <= 0xDFFF) {
                i++;
            }
        }
        count++;
    }
    return count;
}

int spacebound_string_offset_by_cp(void *sv, int index, int offset) {
    string_t *s = sv;
    int n = sb_string_unit_len(s);
    if (index < 0 || index > n) {
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", NULL);
        return 0;
    }
    int i = index;
    if (offset >= 0) {
        while (offset-- > 0) {
            if (i >= n) {
                spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", NULL);
                return 0;
            }
            int ch = string_unit_at(s, i);
            i++;
            if (ch >= 0xD800 && ch <= 0xDBFF && i < n) {
                int lo = string_unit_at(s, i);
                if (lo >= 0xDC00 && lo <= 0xDFFF) {
                    i++;
                }
            }
        }
    } else {
        while (offset++ < 0) {
            if (i <= 0) {
                spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", NULL);
                return 0;
            }
            i--;
            int ch = string_unit_at(s, i);
            if (ch >= 0xDC00 && ch <= 0xDFFF && i > 0) {
                int hi = string_unit_at(s, i - 1);
                if (hi >= 0xD800 && hi <= 0xDBFF) {
                    i--;
                }
            }
        }
    }
    return i;
}

static void *unsigned_text(unsigned long long v, int radix, int bits) {
    char buf[72];
    char tmp[72];
    int n = 0;
    if (radix < 2 || radix > 36) {
        radix = 10;
    }
    unsigned long long mask = bits == 32 ? 0xffffffffull : ~0ull;
    v &= mask;
    if (v == 0) {
        tmp[n++] = '0';
    }
    while (v) {
        int d = (int)(v % (unsigned)radix);
        tmp[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        v /= (unsigned)radix;
    }
    for (int i = 0; i < n; i++) {
        buf[i] = tmp[n - 1 - i];
    }
    return sb_new_text(buf, n);
}

void *spacebound_integer_to_unsigned(int v, int radix) {
    return unsigned_text((unsigned)v, radix, 32);
}

void *spacebound_long_to_unsigned(long long v, int radix) {
    return unsigned_text((unsigned long long)v, radix, 64);
}

long long spacebound_integer_to_unsigned_long(int v) {
    return (long long)(unsigned)v;
}

int spacebound_integer_div_unsigned(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    return (int)((unsigned)a / (unsigned)b);
}

int spacebound_integer_rem_unsigned(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    return (int)((unsigned)a % (unsigned)b);
}

static void throw_decode_input(const uint16_t *units, int begin, int end, int neg, int radix) {
    // Integer.decode retries Integer.valueOf on the digit tail, with a leading
    // minus when the original text was negative. The thrown message is that retry.
    int tail = end > begin ? end - begin : 0;
    int n = tail + (neg ? 1 : 0);
    uint16_t *buf = malloc(((size_t)n + 1) * sizeof(uint16_t));
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int w = 0;
    if (neg) {
        buf[w++] = '-';
    }
    for (int i = begin; i < end; i++) {
        buf[w++] = units[i];
    }
    string_t *text = sb_string_from_units(buf, w);
    free(buf);
    throw_for_input(text, radix);
}

int spacebound_integer_decode(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.isEmpty()\" because \"nm\" is null");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Zero length string");
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int index = 0;
    int neg = 0;
    if (units[0] == '-' || units[0] == '+') {
        neg = units[0] == '-';
        index = 1;
    }
    int radix = 10;
    if (index + 1 < n && units[index] == '0' && (units[index + 1] == 'x' || units[index + 1] == 'X')) {
        radix = 16;
        index += 2;
    } else if (index < n && units[index] == '#') {
        radix = 16;
        index += 1;
    } else if (index < n && units[index] == '0' && n > index + 1) {
        radix = 8;
        index += 1;
    }
    if (index < n && (units[index] == '-' || units[index] == '+')) {
        free(units);
        spacebound_throw_builtin("java/lang/NumberFormatException", "Sign character in wrong position");
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = neg ? 2147483648ull : 2147483647ull;
    int ok = index < n;
    for (int i = index; ok && i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0 || acc > (limit - (unsigned)d) / (unsigned)radix) {
            ok = 0;
            break;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    if (!ok) {
        throw_decode_input(units, index, n, neg, radix);
        free(units);
        return 0;
    }
    free(units);
    if (neg && acc == 2147483648ull) {
        return INT_MIN;
    }
    int value = (int)acc;
    return neg ? -value : value;
}

int spacebound_integer_parse_unsigned_radix(void *sv, int radix) {
    if (radix < 2 || radix > 36) {
        return spacebound_integer_parse_radix(sv, radix);
    }
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        throw_for_input(s, radix);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)sb_string_utf8_length(s) + 64;
        char *buf = malloc(cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", sb_string_utf8_length(s), sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        free(buf);
        return 0;
    }
    int i = (n > 0 && units[0] == '+') ? 1 : 0;
    if (i >= n) {
        free(units);
        throw_for_input(s, radix);
        return 0;
    }
    unsigned long long acc = 0;
    for (; i < n; i++) {
        int digit = spacebound_character_digit(units[i], radix);
        if (digit < 0) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        if (acc > (4294967295ull - (unsigned)digit) / (unsigned)radix) {
            free(units);
            size_t cap = (size_t)sb_string_utf8_length(s) + 96;
            char *buf = malloc(cap);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            if (radix == 10) {
                snprintf(buf, cap, "String value %.*s exceeds range of unsigned int.", sb_string_utf8_length(s), sb_string_utf8(s));
            } else {
                snprintf(buf, cap, "String value %.*s exceeds range of unsigned int.", sb_string_utf8_length(s), sb_string_utf8(s));
            }
            spacebound_throw_builtin("java/lang/NumberFormatException", buf);
            free(buf);
            return 0;
        }
        acc = acc * (unsigned)radix + (unsigned)digit;
    }
    free(units);
    return (int)acc;
}

long long spacebound_long_parse_unsigned(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        throw_for_input(s, 10);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)sb_string_utf8_length(s) + 64;
        char *buf = malloc(cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", sb_string_utf8_length(s), sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        free(buf);
        return 0;
    }
    int i = (n > 0 && units[0] == '+') ? 1 : 0;
    if (i >= n) {
        free(units);
        throw_for_input(s, 10);
        return 0;
    }
    unsigned long long acc = 0;
    for (; i < n; i++) {
        int digit = spacebound_character_digit(units[i], 10);
        if (digit < 0) {
            free(units);
            throw_for_input(s, 10);
            return 0;
        }
        if (acc > (ULLONG_MAX - (unsigned)digit) / 10ull) {
            free(units);
            size_t cap = (size_t)sb_string_utf8_length(s) + 96;
            char *buf = malloc(cap);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            snprintf(buf, cap, "String value %.*s exceeds range of unsigned long.", sb_string_utf8_length(s), sb_string_utf8(s));
            spacebound_throw_builtin("java/lang/NumberFormatException", buf);
            free(buf);
            return 0;
        }
        acc = acc * 10ull + (unsigned)digit;
    }
    free(units);
    return (long long)acc;
}

int spacebound_boolean_compare(int a, int b) {
    int x = a != 0;
    int y = b != 0;
    return x == y ? 0 : (x ? 1 : -1);
}









int spacebound_arrays_hash(void *array) {
    if (!array) {
        return 0;
    }
    array_header_t *header = array;
    const char *name = header->cls ? header->cls->name : "";
    unsigned result = 1;
    if (strcmp(name, "[Z") == 0) {
        int8_t *slots = (int8_t *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            result = 31u * result + (slots[i] ? 1231u : 1237u);
        }
    } else if (strcmp(name, "[B") == 0 || strcmp(name, "[S") == 0 || strcmp(name, "[C") == 0
        || strcmp(name, "[I") == 0) {
        for (int i = 0; i < header->length; i++) {
            result = 31u * result + (unsigned)array_int(array, name[1], i);
        }
    } else if (strcmp(name, "[J") == 0) {
        long long *slots = (long long *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            unsigned long long v = (unsigned long long)slots[i];
            result = 31u * result + (unsigned)(v ^ (v >> 32));
        }
    } else if (strcmp(name, "[F") == 0) {
        unsigned *slots = (unsigned *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            result = 31u * result + (unsigned)spacebound_float_to_int_bits(slots[i]);
        }
    } else if (strcmp(name, "[D") == 0) {
        unsigned long long *slots = (unsigned long long *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            unsigned long long v = sb_double_to_long_bits(slots[i]);
            result = 31u * result + (unsigned)(v ^ (v >> 32));
        }
    } else {
        void **slots = (void **)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            result = 31u * result + (unsigned)spacebound_objects_hash(slots[i]);
        }
    }
    return (int)result;
}

void spacebound_arrays_sort_byte(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    int8_t *slots = (int8_t *)ARRAY_DATA(array);
    int counts[256] = {0};
    for (int i = 0; i < ((array_header_t *)array)->length; i++) {
        counts[slots[i] + 128]++;
    }
    for (int value = 0; value < 256; value++) {
        memset(slots, value - 128, (size_t)counts[value]);
        slots += counts[value];
    }
}

int spacebound_arrays_binary_search_long(void *array, long long key) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    array_header_t *header = array;
    long long *slots = (long long *)ARRAY_DATA(array);
    int lo = 0;
    int hi = header->length - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        long long v = slots[mid];
        if (v < key) lo = mid + 1;
        else if (v > key) hi = mid - 1;
        else return mid;
    }
    return -lo - 1;
}

void *spacebound_objects_require_else(void *obj, void *fallback) {
    if (obj) {
        return obj;
    }
    if (!fallback) {
        spacebound_throw_builtin("java/lang/NullPointerException", "defaultObj");
        return NULL;
    }
    return fallback;
}

int spacebound_objects_check_from_to(int from, int to, int length) {
    if (from < 0 || from > to || to > length) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", from, to, length);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    return from;
}

int spacebound_objects_check_from_size(int from, int size, int length) {
    if (length < 0 || from < 0 || size < 0 || size > length - from) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d + %d) out of bounds for length %d", from, from, size, length);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    return from;
}

void *spacebound_system_getenv(void *key) {
    if (!key) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.getBytes(java.nio.charset.Charset)\" because \"str\" is null");
        return NULL;
    }
    string_t *s = key;
    const char *value = getenv(sb_string_utf8(s));
    if (!value) {
        return NULL;
    }
    return spacebound_new_string(value, (int)strlen(value));
}

// ---------------------------------------------------------------------------
// Remaining ordinary APIs: indent, charsets, Optional lambdas,
// Arrays deep/compare, Character tables, and Runtime.getRuntime.
// ---------------------------------------------------------------------------










static spacebound_obj_t spacebound_runtime_singleton;

void *spacebound_runtime_get(void) {
    spacebound_runtime_singleton.cls = &spacebound_Runtime_class;
    return &spacebound_runtime_singleton;
}

// Threads to run when the program ends.
typedef struct shutdown_hook {
    struct shutdown_hook *next;
    spacebound_thread_obj_t *thread;
} shutdown_hook_t;

static pthread_mutex_t shutdown_lock = PTHREAD_MUTEX_INITIALIZER;
static shutdown_hook_t *shutdown_hooks;
static int shutting_down;

// What the JDK's own classes do at the end, after the threads: the order is
// that of the numbers.
enum { SYSTEM_HOOKS = 10 };
static void *_Atomic system_hooks[SYSTEM_HOOKS];
static int running_system_hook = -1;

// JavaLangAccess.registerShutdownHook.
void spacebound_runtime_add_system_hook(int number, int even_late, void *task) {
    const char *error = NULL;
    char message[64];
    if (number < 0 || number >= SYSTEM_HOOKS) {
        snprintf(message, sizeof(message), "Index %d out of bounds for length %d", number, SYSTEM_HOOKS);
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", message);
        return;
    }
    pthread_mutex_lock(&shutdown_lock);
    if (atomic_load(&system_hooks[number])) {
        error = "java/lang/InternalError";
        snprintf(message, sizeof(message), "Shutdown hook at slot %d already registered", number);
    } else if (shutting_down && (!even_late || number <= running_system_hook)) {
        error = "java/lang/IllegalStateException";
        snprintf(message, sizeof(message), "Shutdown in progress");
    } else {
        atomic_store(&system_hooks[number], task);
    }
    pthread_mutex_unlock(&shutdown_lock);
    if (error) {
        spacebound_throw_builtin(error, message);
    }
}

void spacebound_runtime_add_hook(void *thread) {
    const char *problem = NULL;
    spacebound_thread_obj_t *t = thread;
    shutdown_hook_t *added = malloc(sizeof(shutdown_hook_t));
    if (!added) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    pthread_mutex_lock(&shutdown_lock);
    if (shutting_down) {
        problem = "Shutdown in progress";
    }
    for (shutdown_hook_t *hook = shutdown_hooks; hook && !problem; hook = hook->next) {
        if (hook->thread == t) {
            problem = "Hook previously registered";
        }
    }
    if (!problem && t->started) {
        problem = "Hook already running";
    }
    if (!problem) {
        *added = (shutdown_hook_t){shutdown_hooks, t};
        shutdown_hooks = added;
    }
    pthread_mutex_unlock(&shutdown_lock);
    if (problem) {
        free(added);
        int late = strcmp(problem, "Shutdown in progress") == 0;
        spacebound_throw_builtin(
            late ? "java/lang/IllegalStateException" : "java/lang/IllegalArgumentException", problem);
    }
}

int spacebound_runtime_remove_hook(void *runtime, void *thread) {
    (void)runtime;
    int removed = 0;
    pthread_mutex_lock(&shutdown_lock);
    int late = shutting_down;
    for (shutdown_hook_t **at = &shutdown_hooks; *at && !late; at = &(*at)->next) {
        if ((*at)->thread == thread) {
            shutdown_hook_t *hook = *at;
            *at = hook->next;
            free(hook);
            removed = 1;
            break;
        }
    }
    pthread_mutex_unlock(&shutdown_lock);
    if (late) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "Shutdown in progress");
    }
    return removed;
}

// Threads that keep the program going: those that are not daemons.
static pthread_mutex_t lasting_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t lasting_done = PTHREAD_COND_INITIALIZER;
static long lasting_threads;

static void count_lasting_thread(int change) {
    pthread_mutex_lock(&lasting_mu);
    lasting_threads += change;
    if (lasting_threads == 0) {
        pthread_cond_broadcast(&lasting_done);
    }
    pthread_mutex_unlock(&lasting_mu);
}

static void end_thread(spacebound_thread_obj_t *t);

// The launcher calls this after main. The thread of main ends like others,
// and the program goes on until the last one that is not a daemon.
void spacebound_main_ended(void) {
    count_thread(0, -1);
    end_thread(&spacebound_main_thread);
    sb_gc_enter_safe();
    pthread_mutex_lock(&lasting_mu);
    while (lasting_threads > 0) {
        pthread_cond_wait(&lasting_done, &lasting_mu);
    }
    pthread_mutex_unlock(&lasting_mu);
    sb_gc_leave_safe();
    spacebound_shutdown();
}

// ThreadMethods.takeTrace: gives an exception the calls of another thread,
// which stands still for a moment.
void spacebound_thread_take_trace(void *thread, void *error) {
    // The JVM keeps no more either.
    enum { MOST = 1024 };
    trace_entry_t *copy = NULL;
    size_t count = 0;
    if (sb_gc_pause_world()) {
        for (sb_gc_thread_t *t = sb_gc_threads; t; t = t->next) {
            void *object = t->object ? t->object : &spacebound_main_thread;
            if (object == thread && t->runs && t->stack_base) {
                free(copy);
                copy = list_calls((call_walk_t){t->frame, t->stack_base, *(run_call_t **)t->runs}, MOST, &count);
            }
        }
        sb_gc_resume_world();
    }
    remember_exception_trace_mode(error, copy, count, 1);
    free(copy);
}

// Runs the hooks side by side and waits for them. The end of the program and
// System.exit call this.
void spacebound_shutdown(void) {
    pthread_mutex_lock(&shutdown_lock);
    int again = shutting_down;
    shutting_down = 1;
    pthread_mutex_unlock(&shutdown_lock);
    if (again) {
        // Another thread ends the program. This one must not go on.
        sb_gc_enter_safe();
        for (;;) {
            pause();
        }
    }
    for (shutdown_hook_t *hook = shutdown_hooks; hook; hook = hook->next) {
        spacebound_thread_start(hook->thread);
    }
    for (shutdown_hook_t *hook = shutdown_hooks; hook; hook = hook->next) {
        spacebound_thread_join(hook->thread);
    }
    for (int i = 0; i < SYSTEM_HOOKS; i++) {
        pthread_mutex_lock(&shutdown_lock);
        running_system_hook = i;
        void *task = atomic_load(&system_hooks[i]);
        pthread_mutex_unlock(&shutdown_lock);
        if (task) {
            spacebound_vtable_invoke_run(task, spacebound_slot_run);
            // The JVM drops what a hook throws, too.
            spacebound_clear_pending();
        }
    }
}

void spacebound_system_exit(int status) {
    spacebound_shutdown();
    exit(status);
}

void spacebound_runtime_exit(void *runtime, int status) {
    (void)runtime;
    spacebound_system_exit(status);
}

void spacebound_runtime_halt(void *runtime, int status) {
    (void)runtime;
    fflush(NULL);
    _exit(status);
}

int spacebound_runtime_available_processors(void *recv) {
    if (!recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    if (n < 1) {
        return 1;
    }
    return (int)n;
}

static void *sam_target(void *fn, int slot) {
    if (!fn) {
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)fn;
    if (!meta || !meta->vtable || slot < 0 || slot >= meta->vtable_len) {
        spacebound_throw_builtin("java/lang/AbstractMethodError", NULL);
        return NULL;
    }
    void *entry = meta->vtable[slot];
    if (!entry) {
        spacebound_throw_builtin("java/lang/AbstractMethodError", NULL);
        return NULL;
    }
    return entry;
}

static void *sam_call_obj(void *fn, int slot, void *arg, int pass_arg);

void spacebound_trap_builtin_call(void *recv, const char *method);
void spacebound_check_astore(void *array, void *value);
int spacebound_integer_intvalue(void *box);

void *spacebound_optional_map(void *opt, void *mapper, int slot) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!mapper) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_optional_obj_t *o = opt;
    if (o->empty) {
        return spacebound_optional_empty_ref();
    }
    void *entry = sam_target(mapper, slot);
    if (!entry || spacebound_pending) {
        return NULL;
    }
    void *(*apply)(void *, void *) = (void *(*)(void *, void *))entry;
    void *mapped = apply(mapper, o->value);
    if (spacebound_pending) {
        return NULL;
    }
    return spacebound_optional_of(mapped, 1);
}

void *spacebound_optional_filter(void *opt, void *predicate, int slot) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!predicate) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_optional_obj_t *o = opt;
    if (o->empty) {
        return opt;
    }
    void *entry = sam_target(predicate, slot);
    if (!entry || spacebound_pending) {
        return NULL;
    }
    int (*test)(void *, void *) = (int (*)(void *, void *))entry;
    int keep = test(predicate, o->value);
    if (spacebound_pending) {
        return NULL;
    }
    return keep ? opt : spacebound_optional_empty_ref();
}

void spacebound_optional_if_present(void *opt, void *action, int slot) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_optional_obj_t *o = opt;
    if (o->empty) {
        return;
    }
    if (!action) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"java.util.function.Consumer.accept(Object)\" because \"action\" is null");
        return;
    }
    void *entry = sam_target(action, slot);
    if (!entry || spacebound_pending) {
        return;
    }
    void (*accept)(void *, void *) = (void (*)(void *, void *))entry;
    accept(action, o->value);
}

void *spacebound_string_transform(void *sv, void *fn, int slot) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!fn) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"java.util.function.Function.apply(Object)\" because \"f\" is null");
        return NULL;
    }
    void *entry = sam_target(fn, slot);
    if (!entry || spacebound_pending) {
        return NULL;
    }
    void *(*apply)(void *, void *) = (void *(*)(void *, void *))entry;
    return apply(fn, sv);
}

static int unit_index_non_ws(const uint16_t *u, int n) {
    int i = 0;
    while (i < n && sb_unit_is_java_whitespace(u[i])) {
        i++;
    }
    return i;
}

static int unit_last_non_ws(const uint16_t *u, int n) {
    int i = n;
    while (i > 0 && sb_unit_is_java_whitespace(u[i - 1])) {
        i--;
    }
    return i;
}

void *spacebound_string_strip_indent(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = sv;
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n == 0) {
        free(units);
        return LITERAL("");
    }
    int opt_out = units[n - 1] == '\n' || units[n - 1] == '\r';
    int lines = 0;
    for (int i = 0; i < n;) {
        while (i < n && units[i] != '\n' && units[i] != '\r') {
            i++;
        }
        lines++;
        if (i < n) {
            if (units[i] == '\r' && i + 1 < n && units[i + 1] == '\n') {
                i += 2;
            } else {
                i++;
            }
        }
    }
    int *start = malloc(sizeof(int) * (size_t)lines);
    int *len = malloc(sizeof(int) * (size_t)lines);
    if (!start || !len) {
        free(units);
        free(start);
        free(len);
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int count = 0;
    int i = 0;
    while (i < n && count < lines) {
        int begin = i;
        while (i < n && units[i] != '\n' && units[i] != '\r') {
            i++;
        }
        start[count] = begin;
        len[count] = i - begin;
        count++;
        if (i < n) {
            if (units[i] == '\r' && i + 1 < n && units[i + 1] == '\n') {
                i += 2;
            } else {
                i++;
            }
        }
    }
    int outdent = 0x7fffffff;
    for (int k = 0; k < count; k++) {
        int lead = unit_index_non_ws(units + start[k], len[k]);
        if (lead != len[k]) {
            if (lead < outdent) {
                outdent = lead;
            }
        }
    }
    if (count > 0) {
        int last = count - 1;
        int lead = unit_index_non_ws(units + start[last], len[last]);
        if (lead == len[last] && len[last] < outdent) {
            outdent = len[last];
        }
    }
    if (opt_out) {
        outdent = 0;
    }
    if (outdent == 0x7fffffff) {
        outdent = 0;
    }
    int out_n = 0;
    for (int k = 0; k < count; k++) {
        int first = unit_index_non_ws(units + start[k], len[k]);
        int last = unit_last_non_ws(units + start[k], len[k]);
        int drop = outdent < first ? outdent : first;
        if (first <= last) {
            out_n += last - drop;
        }
        if (k + 1 < count || opt_out) {
            out_n++;
        }
    }
    uint16_t *out = malloc(sizeof(uint16_t) * (size_t)(out_n > 0 ? out_n : 1));
    if (!out) {
        free(units);
        free(start);
        free(len);
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int w = 0;
    for (int k = 0; k < count; k++) {
        int first = unit_index_non_ws(units + start[k], len[k]);
        int last = unit_last_non_ws(units + start[k], len[k]);
        int drop = outdent < first ? outdent : first;
        if (first <= last) {
            for (int p = drop; p < last; p++) {
                out[w++] = units[start[k] + p];
            }
        }
        if (k + 1 < count || opt_out) {
            out[w++] = '\n';
        }
    }
    string_t *result = sb_string_from_units(out, w);
    free(out);
    free(units);
    free(start);
    free(len);
    return result;
}

void *spacebound_string_translate_escapes(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = sv;
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n == 0) {
        free(units);
        return LITERAL("");
    }
    uint16_t *out = malloc(sizeof(uint16_t) * (size_t)n);
    if (!out) {
        free(units);
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int from = 0;
    int to = 0;
    while (from < n) {
        int ch = units[from++];
        if (ch == '\\') {
            ch = from < n ? units[from++] : 0;
            if (ch == 'b') {
                ch = '\b';
            } else if (ch == 'f') {
                ch = '\f';
            } else if (ch == 'n') {
                ch = '\n';
            } else if (ch == 'r') {
                ch = '\r';
            } else if (ch == 's') {
                ch = ' ';
            } else if (ch == 't') {
                ch = '\t';
            } else if (ch == '\'' || ch == '"' || ch == '\\') {
                // unchanged
            } else if (ch >= '0' && ch <= '7') {
                int limit = from + (ch <= '3' ? 2 : 1);
                if (limit > n) {
                    limit = n;
                }
                int code = ch - '0';
                while (from < limit) {
                    int next = units[from];
                    if (next < '0' || next > '7') {
                        break;
                    }
                    from++;
                    code = (code << 3) | (next - '0');
                }
                ch = code;
            } else if (ch == '\n') {
                continue;
            } else if (ch == '\r') {
                if (from < n && units[from] == '\n') {
                    from++;
                }
                continue;
            } else {
                char msg[96];
                const char *prefix = "Invalid escape sequence: \\";
                int m = (int)strlen(prefix);
                memcpy(msg, prefix, (size_t)m);
                // JDK formats the bad unit with %c, including NUL and non-ASCII.
                m += sb_encode_code_point((uint32_t)(ch & 0xffff), msg + m);
                m += snprintf(msg + m, sizeof(msg) - (size_t)m, " \\\\u%04X", ch & 0xffff);
                free(out);
                free(units);
                spacebound_throw_builtin_len("java/lang/IllegalArgumentException", msg, m);
                return NULL;
            }
        }
        out[to++] = (uint16_t)ch;
    }
    string_t *result = sb_string_from_units(out, to);
    free(out);
    free(units);
    return result;
}

void sb_bytes_add(unsigned char **buf, int *len, int *cap, int b) {
    if (*len == *cap) {
        int next = *cap ? *cap * 2 : 16;
        unsigned char *grown = realloc(*buf, (size_t)next);
        if (!grown) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        *buf = grown;
        *cap = next;
    }
    (*buf)[(*len)++] = (unsigned char)b;
}

typedef struct {
    unsigned char *data;
    int len;
    int cap;
} decoded_t;

static void decoded_put(decoded_t *out, const char *text, int n) {
    for (int i = 0; i < n; i++) {
        sb_bytes_add(&out->data, &out->len, &out->cap, (unsigned char)text[i]);
    }
}

static void append_replacement(decoded_t *out) {
    decoded_put(out, "\xef\xbf\xbd", 3);
}

// Length of the well-formed UTF-8 sequence at `p`, or minus the number of
// bytes that one U+FFFD replaces, as the JDK's decoder counts them.
static int utf8_sequence(const unsigned char *p, int left) {
    int b1 = p[0];
    if (b1 < 0x80) {
        return 1;
    }
    if (b1 >= 0xc2 && b1 <= 0xdf) {
        return left >= 2 && (p[1] & 0xc0) == 0x80 ? 2 : -1;
    }
    if (b1 >= 0xe0 && b1 <= 0xef) {
        int low = b1 == 0xe0 ? 0xa0 : 0x80;
        if (left < 2 || p[1] < low || p[1] > 0xbf) {
            return -1;
        }
        if (left < 3 || (p[2] & 0xc0) != 0x80) {
            return -2;
        }
        // An encoded surrogate is replaced as a whole.
        return b1 == 0xed && p[1] > 0x9f ? -3 : 3;
    }
    if (b1 >= 0xf0 && b1 <= 0xf4) {
        int low = b1 == 0xf0 ? 0x90 : 0x80;
        int high = b1 == 0xf4 ? 0x8f : 0xbf;
        if (left < 2 || p[1] < low || p[1] > high) {
            return -1;
        }
        if (left < 3 || (p[2] & 0xc0) != 0x80) {
            return -2;
        }
        return left >= 4 && (p[3] & 0xc0) == 0x80 ? 4 : -3;
    }
    return -1;
}

void *sb_decode_bytes(void *bytes, int from, int count, int kind) {
    if (!bytes) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    int length = ((array_header_t *)bytes)->length;
    if (from < 0 || count < 0 || from > length - count) {
        char text[96];
        snprintf(text, sizeof(text), "Range [%d, %d + %d) out of bounds for length %d", from, from, count, length);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", text);
        return NULL;
    }
    int8_t *slots = (int8_t *)ARRAY_DATA(bytes) + from;
    unsigned char *in = malloc((size_t)count + 1);
    if (!in) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < count; i++) {
        in[i] = (unsigned char)slots[i];
    }
    decoded_t out = {0};
    if (kind == 1) {
        for (int i = 0; i < count;) {
            int n = utf8_sequence(in + i, count - i);
            if (n > 0) {
                decoded_put(&out, (const char *)in + i, n);
                i += n;
            } else {
                append_replacement(&out);
                i -= n;
            }
        }
    } else if (kind <= 3) {
        for (int i = 0; i < count; i++) {
            char tmp[4];
            if (kind == 3 && in[i] > 0x7f) {
                append_replacement(&out);
            } else {
                decoded_put(&out, tmp, sb_encode_code_point(in[i], tmp));
            }
        }
    } else {
        int i = 0;
        int little = kind == 6;
        if (kind == 4 && count >= 2) {
            int mark = in[0] << 8 | in[1];
            if (mark == 0xfeff || mark == 0xfffe) {
                little = mark == 0xfffe;
                i = 2;
            }
        }
        while (i + 1 < count) {
            uint32_t unit = little ? in[i] | in[i + 1] << 8 : in[i] << 8 | in[i + 1];
            i += 2;
            if (unit >= 0xd800 && unit <= 0xdbff) {
                if (i + 1 >= count) {
                    // A high surrogate and what follows it are one error.
                    append_replacement(&out);
                    i = count;
                    break;
                }
                uint32_t low = little ? in[i] | in[i + 1] << 8 : in[i] << 8 | in[i + 1];
                i += 2;
                if (low < 0xdc00 || low > 0xdfff) {
                    append_replacement(&out);
                    // The JDK reports a length of 4: both units are replaced.
                    continue;
                }
                unit = 0x10000 + ((unit - 0xd800) << 10) + (low - 0xdc00);
            } else if (unit >= 0xdc00 && unit <= 0xdfff) {
                append_replacement(&out);
                continue;
            }
            char tmp[4];
            decoded_put(&out, tmp, sb_encode_code_point(unit, tmp));
        }
        if (i < count) {
            append_replacement(&out);
        }
    }
    free(in);
    string_t *result = sb_string_from_utf8(out.data ? (const char *)out.data : "", out.len);
    free(out.data);
    return result;
}

// The deprecated String constructor that takes the high byte of each char.
void *spacebound_string_from_latin1(void *bytes, int high, int from, int count) {
    if (!bytes) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!high) {
        return sb_decode_bytes(bytes, from, count, 2);
    }
    int length = ((array_header_t *)bytes)->length;
    if (from < 0 || count < 0 || from > length - count) {
        char text[96];
        snprintf(text, sizeof(text), "Range [%d, %d + %d) out of bounds for length %d", from, from, count, length);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", text);
        return NULL;
    }
    const uint8_t *slots = (const uint8_t *)ARRAY_DATA(bytes) + from;
    char *buf = malloc((size_t)(count ? count : 1) * 4);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int n = 0;
    for (int i = 0; i < count; i++) {
        uint32_t unit = ((uint32_t)(high & 0xff) << 8) | slots[i];
        n += sb_encode_code_point(unit, buf + n);
    }
    void *result = sb_new_text(buf, n);
    free(buf);
    return result;
}

void *spacebound_string_from_high_byte(void *bytes, int high) {
    if (!bytes) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return spacebound_string_from_latin1(bytes, high, 0, ((array_header_t *)bytes)->length);
}

void *spacebound_string_from_points(void *points, int from, int count) {
    if (!points) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    int length = ((array_header_t *)points)->length;
    if ((from | count) < 0 || from > length - count) {
        char message[80];
        snprintf(message, sizeof(message), "Range [%d, %d + %d) out of bounds for length %d", from, from, count, length);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", message);
        return NULL;
    }
    const int32_t *at = (const int32_t *)ARRAY_DATA(points) + from;
    uint16_t *units = malloc((size_t)(count ? count : 1) * 2 * sizeof(uint16_t));
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int size = 0;
    for (int i = 0; i < count; i++) {
        int point = at[i];
        if (point < 0 || point > 0x10FFFF) {
            free(units);
            char message[16];
            snprintf(message, sizeof(message), "%d", point);
            spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
            return NULL;
        }
        if (point > 0xFFFF) {
            units[size++] = (uint16_t)(0xD800 + ((point - 0x10000) >> 10));
            point = 0xDC00 + (point & 0x3FF);
        }
        units[size++] = (uint16_t)point;
    }
    void *text = sb_string_from_units(units, size);
    free(units);
    return text;
}

int spacebound_arrays_mismatch(void *a, void *b) {
    if (!a) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return 0;
    }
    if (!b) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"b\" is null");
        return 0;
    }
    if (a == b) {
        return -1;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    const char *name = ha->cls && ha->cls->name ? ha->cls->name : "";
    int n = ha->length < hb->length ? ha->length : hb->length;
    if (strcmp(name, "[J") == 0) {
        int64_t *ea = (int64_t *)ARRAY_DATA(a);
        int64_t *eb = (int64_t *)ARRAY_DATA(b);
        for (int i = 0; i < n; i++) {
            if (ea[i] != eb[i]) {
                return i;
            }
        }
    } else if (strcmp(name, "[D") == 0) {
        unsigned long long *ea = (unsigned long long *)ARRAY_DATA(a);
        unsigned long long *eb = (unsigned long long *)ARRAY_DATA(b);
        for (int i = 0; i < n; i++) {
            if (spacebound_double_compare(ea[i], eb[i]) != 0) {
                return i;
            }
        }
    } else if (strcmp(name, "[F") == 0) {
        int32_t *ea = (int32_t *)ARRAY_DATA(a);
        int32_t *eb = (int32_t *)ARRAY_DATA(b);
        for (int i = 0; i < n; i++) {
            if (spacebound_float_compare((unsigned)ea[i], (unsigned)eb[i]) != 0) {
                return i;
            }
        }
    } else {
        for (int i = 0; i < n; i++) {
            if (array_int(a, name[1], i) != array_int(b, name[1], i)) {
                return i;
            }
        }
    }
    return ha->length == hb->length ? -1 : n;
}

int spacebound_arrays_mismatch_int(void *a, void *b) {
    return spacebound_arrays_mismatch(a, b);
}

int spacebound_arrays_compare(void *a, void *b) {
    if (a == b) {
        return 0;
    }
    if (!a || !b) {
        return a == NULL ? -1 : 1;
    }
    int i = spacebound_arrays_mismatch(a, b);
    if (spacebound_pending) {
        return 0;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    const char *name = ha->cls && ha->cls->name ? ha->cls->name : "";
    int n = ha->length < hb->length ? ha->length : hb->length;
    if (i >= 0 && i < n) {
        if (strcmp(name, "[B") == 0) {
            int x = (signed char)((int8_t *)ARRAY_DATA(a))[i];
            int y = (signed char)((int8_t *)ARRAY_DATA(b))[i];
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[S") == 0) {
            int x = (int16_t)((int16_t *)ARRAY_DATA(a))[i];
            int y = (int16_t)((int16_t *)ARRAY_DATA(b))[i];
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[C") == 0) {
            unsigned x = (unsigned)((uint16_t *)ARRAY_DATA(a))[i] & 0xffffu;
            unsigned y = (unsigned)((uint16_t *)ARRAY_DATA(b))[i] & 0xffffu;
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[J") == 0) {
            int64_t x = ((int64_t *)ARRAY_DATA(a))[i];
            int64_t y = ((int64_t *)ARRAY_DATA(b))[i];
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[F") == 0) {
            return spacebound_float_compare((unsigned)((int32_t *)ARRAY_DATA(a))[i],
                                            (unsigned)((int32_t *)ARRAY_DATA(b))[i]);
        }
        if (strcmp(name, "[D") == 0) {
            return spacebound_double_compare(((unsigned long long *)ARRAY_DATA(a))[i],
                                             ((unsigned long long *)ARRAY_DATA(b))[i]);
        }
        int32_t x = array_int(a, name[1], i);
        int32_t y = array_int(b, name[1], i);
        return (x > y) - (x < y);
    }
    return ha->length - hb->length;
}

int spacebound_arrays_compare_int(void *a, void *b) {
    return spacebound_arrays_compare(a, b);
}

static const char *array_name(void *array) {
    if (!array) {
        return "";
    }
    array_header_t *header = array;
    return header->cls && header->cls->name ? header->cls->name : "";
}

static int array_is_object_array(void *array) {
    const char *name = array_name(array);
    return name[0] == '[' && (name[1] == 'L' || name[1] == '[');
}

static int array_is_primitive_array(void *array) {
    const char *name = array_name(array);
    return name[0] == '[' && name[1] && name[1] != 'L' && name[1] != '[';
}

static int arrays_deep_equals0(void *e1, void *e2);

// The C replacements of the deep Arrays methods recurse once per level. Give
// them the same stack limit as compiled methods, so a cycle or a very deep
// array throws a catchable StackOverflowError instead of exhausting the C
// stack. Callers check spacebound_pending after every recursive call.
static int arrays_recursion_ok(void) {
    if (stack_limit && (const char *)__builtin_frame_address(0) < stack_limit) {
        spacebound_throw_builtin("java/lang/StackOverflowError", NULL);
        return 0;
    }
    return 1;
}

int spacebound_arrays_deep_equals(void *a, void *b) {
    if (a == b) {
        return 1;
    }
    if (!a || !b) {
        return 0;
    }
    if (!arrays_recursion_ok()) {
        return 0;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    if (ha->length != hb->length) {
        return 0;
    }
    void **ea = (void **)ARRAY_DATA(a);
    void **eb = (void **)ARRAY_DATA(b);
    for (int i = 0; i < ha->length; i++) {
        if (ea[i] == eb[i]) {
            continue;
        }
        if (!ea[i]) {
            return 0;
        }
        int equal = arrays_deep_equals0(ea[i], eb[i]);
        if (spacebound_pending) {
            return 0;
        }
        if (!equal) {
            return 0;
        }
    }
    return 1;
}

static int arrays_deep_equals0(void *e1, void *e2) {
    if (!e2) {
        return 0;
    }
    if (!arrays_recursion_ok()) {
        return 0;
    }
    if (array_is_object_array(e1) && array_is_object_array(e2)) {
        int equal = spacebound_arrays_deep_equals(e1, e2);
        return spacebound_pending ? 0 : equal;
    }
    if (array_is_primitive_array(e1) && array_is_primitive_array(e2)
        && strcmp(array_name(e1), array_name(e2)) == 0) {
        return spacebound_arrays_equals(e1, e2);
    }
    if (array_is_object_array(e1) || array_is_primitive_array(e1)
        || array_is_object_array(e2) || array_is_primitive_array(e2)) {
        return 0;
    }
    return spacebound_virtual_equals(e1, e2);
}

int spacebound_arrays_deep_hash(void *a) {
    if (!a) {
        return 0;
    }
    if (!arrays_recursion_ok()) {
        return 0;
    }
    array_header_t *header = a;
    unsigned result = 1;
    void **slots = (void **)ARRAY_DATA(a);
    for (int i = 0; i < header->length; i++) {
        void *element = slots[i];
        int element_hash = 0;
        if (!element) {
            element_hash = 0;
        } else if (array_is_object_array(element)) {
            element_hash = spacebound_arrays_deep_hash(element);
            if (spacebound_pending) {
                return 0;
            }
        } else if (array_is_primitive_array(element)) {
            element_hash = spacebound_arrays_hash(element);
        } else {
            element_hash = spacebound_objects_hash(element);
        }
        result = 31u * result + (unsigned)element_hash;
    }
    return (int)result;
}

static void deep_append_string(char **buf, int *len, int *cap, void *text) {
    string_t *s = text ? text : spacebound_string_null();
    append_bytes(buf, len, cap, sb_string_utf8(s), sb_string_utf8_length(s));
}

static void arrays_deep_tostring_rec(void *a, char **buf, int *len, int *cap, void **seen, int *seen_n, int seen_cap);

void *spacebound_arrays_deep_tostring(void *a) {
    if (!a) {
        return LITERAL("null");
    }
    if (!arrays_recursion_ok()) {
        return NULL;
    }
    char *buf = NULL;
    int len = 0;
    int cap = 0;
    void *seen[64];
    int seen_n = 0;
    arrays_deep_tostring_rec(a, &buf, &len, &cap, seen, &seen_n, 64);
    if (spacebound_pending) {
        free(buf);
        return NULL;
    }
    void *out = sb_new_text(buf ? buf : "", len);
    free(buf);
    return out;
}

static void arrays_deep_tostring_rec(void *a, char **buf, int *len, int *cap, void **seen, int *seen_n, int seen_cap) {
    if (!a) {
        append_bytes(buf, len, cap, "null", 4);
        return;
    }
    if (!arrays_recursion_ok()) {
        return;
    }
    array_header_t *header = a;
    if (header->length == 0) {
        append_bytes(buf, len, cap, "[]", 2);
        return;
    }
    if (*seen_n < seen_cap) {
        seen[(*seen_n)++] = a;
    }
    append_bytes(buf, len, cap, "[", 1);
    void **slots = (void **)ARRAY_DATA(a);
    for (int i = 0; i < header->length; i++) {
        if (i) {
            append_bytes(buf, len, cap, ", ", 2);
        }
        void *element = slots[i];
        if (!element) {
            append_bytes(buf, len, cap, "null", 4);
        } else if (array_is_primitive_array(element)) {
            deep_append_string(buf, len, cap, spacebound_arrays_tostring(element));
        } else if (array_is_object_array(element)) {
            int cyclic = 0;
            for (int s = 0; s < *seen_n; s++) {
                if (seen[s] == element) {
                    cyclic = 1;
                    break;
                }
            }
            if (cyclic) {
                append_bytes(buf, len, cap, "[...]", 5);
            } else {
                arrays_deep_tostring_rec(element, buf, len, cap, seen, seen_n, seen_cap);
                if (spacebound_pending) {
                    return;
                }
            }
        } else {
            deep_append_string(buf, len, cap, spacebound_default_tostring(element));
        }
    }
    append_bytes(buf, len, cap, "]", 1);
    if (*seen_n > 0 && seen[*seen_n - 1] == a) {
        (*seen_n)--;
    }
}


// ---------------------------------------------------------------------------
// Remaining ordinary hooks.
// ---------------------------------------------------------------------------

void sb_throw_range(const char *cls, int begin, int end, int length) {
    char buf[96];
    snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, length);
    spacebound_throw_builtin(cls, buf);
}

// String.getChars checks its destination with checkBoundsOffCount, which
// reports the offset, the count and the length.
static void throw_offset_count(int offset, int count, int length) {
    char buf[128];
    snprintf(buf, sizeof(buf), "Range [%d, %d + %d) out of bounds for length %d",
             offset, offset, count, length);
    spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
}

// string_destination selects the JAVA-004 String.getChars destination
// exception. StringBuilder.getChars passes 0 to keep its historical
// java/lang/IndexOutOfBoundsException destination behavior.
void sb_string_get_chars_impl(void *sv, int begin, int end, void *dst,
                                  int dst_begin, int string_destination) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    string_t *s = sv;
    int n = sb_string_unit_len(s);
    if (begin < 0 || begin > end || end > n) {
        sb_throw_range("java/lang/StringIndexOutOfBoundsException", begin, end, n);
        return;
    }
    if (!dst) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"dst\" is null");
        return;
    }
    array_header_t *header = dst;
    int count = end - begin;
    if (dst_begin < 0 || dst_begin > header->length || count > header->length - dst_begin) {
        if (string_destination) {
            throw_offset_count(dst_begin, count, header->length);
        } else {
            sb_throw_range("java/lang/IndexOutOfBoundsException", dst_begin,
                        dst_begin + count, header->length);
        }
        return;
    }
    uint16_t *slots = (uint16_t *)ARRAY_DATA(dst);
    for (int i = 0; i < count; i++) {
        slots[dst_begin + i] = string_unit_at(s, begin + i);
    }
}

void spacebound_string_get_chars(void *sv, int begin, int end, void *dst, int dst_begin) {
    sb_string_get_chars_impl(sv, begin, end, dst, dst_begin, 1);
}

int spacebound_string_last_indexof_from(void *sv, void *part, int from) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    if (!part) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    string_t *s = sv;
    string_t *p = part;
    int sl = sb_string_unit_len(s);
    int pl = sb_string_unit_len(p);
    if (pl == 0) {
        if (from < 0) {
            return -1;
        }
        return from < sl ? from : sl;
    }
    if (from < 0) {
        return -1;
    }
    return string_find_last(s, p, from);
}

int spacebound_string_indexof_range(void *sv, void *part, int begin, int end) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    if (!part) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"str\" is null");
        return -1;
    }
    string_t *s = sv;
    string_t *p = part;
    int sl = sb_string_unit_len(s);
    if (begin < 0 || begin > end || end > sl) {
        sb_throw_range("java/lang/StringIndexOutOfBoundsException", begin, end, sl);
        return -1;
    }
    int pl = sb_string_unit_len(p);
    if (pl == 0) {
        return begin;
    }
    return string_find(s, p, begin, end);
}

int spacebound_string_indexof_cp_range(void *sv, int ch, int begin, int end) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    string_t *s = sv;
    int sl = sb_string_unit_len(s);
    if (begin < 0 || begin > end || end > sl) {
        sb_throw_range("java/lang/StringIndexOutOfBoundsException", begin, end, sl);
        return -1;
    }
    if (ch < 0 || ch > 0x10FFFF) {
        return -1;
    }
    int n = 0;
    uint16_t *u = sb_string_copy_units(s, &n);
    int found = -1;
    for (int i = begin; i < end && found < 0; i++) {
        if (ch < 0x10000) {
            if (u[i] == ch) {
                found = i;
            }
        } else if (i + 1 < end && u[i] == 0xD800 + ((ch - 0x10000) >> 10)
                   && u[i + 1] == 0xDC00 + ((ch - 0x10000) & 0x3FF)) {
            found = i;
        }
    }
    free(u);
    return found;
}

int sb_float_compare_bits(unsigned ab, unsigned bb) {
    float a, b;
    memcpy(&a, &ab, sizeof(a));
    memcpy(&b, &bb, sizeof(b));
    if (a < b) return -1;
    if (a > b) return 1;
    int ai, bi;
    memcpy(&ai, &ab, sizeof(ai));
    memcpy(&bi, &bb, sizeof(bi));
    if (isnan(a)) ai = 0x7fc00000;
    if (isnan(b)) bi = 0x7fc00000;
    return ai == bi ? 0 : (ai < bi ? -1 : 1);
}

int sb_double_compare_bits(unsigned long long ab, unsigned long long bb) {
    double a = sb_bits_d(ab);
    double b = sb_bits_d(bb);
    if (a < b) return -1;
    if (a > b) return 1;
    unsigned long long ac = sb_double_to_long_bits(ab);
    unsigned long long bc = sb_double_to_long_bits(bb);
    long long ai = (long long)ac;
    long long bi = (long long)bc;
    return ai == bi ? 0 : (ai < bi ? -1 : 1);
}

static int cmp_short(const void *a, const void *b) {
    int x = *(const int16_t *)a;
    int y = *(const int16_t *)b;
    return (x > y) - (x < y);
}

static int cmp_char(const void *a, const void *b) {
    unsigned x = *(const uint16_t *)a;
    unsigned y = *(const uint16_t *)b;
    return (x > y) - (x < y);
}

static int cmp_float_slot(const void *a, const void *b) {
    return sb_float_compare_bits((unsigned)*(const int32_t *)a, (unsigned)*(const int32_t *)b);
}

static int cmp_double_slot(const void *a, const void *b) {
    return sb_double_compare_bits(*(const unsigned long long *)a, *(const unsigned long long *)b);
}

int spacebound_enum_compare(void *recv, void *other);

static void throw_named_npe(const char *invoke, const char *who) {
    char buf[192];
    snprintf(buf, sizeof(buf), "Cannot invoke \"%s\" because \"%s\" is null", invoke, who);
    spacebound_throw_builtin("java/lang/NullPointerException", buf);
}

static void throw_field_npe(const char *field, const char *who) {
    char buf[160];
    snprintf(buf, sizeof(buf), "Cannot read field \"%s\" because \"%s\" is null", field, who);
    spacebound_throw_builtin("java/lang/NullPointerException", buf);
}

static int natural_compare(void *left, void *right, const char *who) {
    if (spacebound_pending) {
        return 0;
    }
    if (!left) {
        throw_named_npe("java.lang.Comparable.compareTo(Object)", who);
        return 0;
    }
    spacebound_check_cast(left, "java/lang/Comparable");
    if (spacebound_pending) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)left;
    if (meta == &spacebound_String_class) {
        if (right) {
            spacebound_check_cast(right, "java/lang/String");
            if (spacebound_pending) {
                return 0;
            }
        }
        return spacebound_string_compare(left, right);
    }
    if (meta == &spacebound_Integer_class) {
        if (!right) {
            throw_field_npe("value", "anotherInteger");
            return 0;
        }
        spacebound_check_cast(right, "java/lang/Integer");
        if (spacebound_pending) {
            return 0;
        }
        return spacebound_integer_compare(spacebound_integer_intvalue(left), spacebound_integer_intvalue(right));
    }
    if (meta == &spacebound_Long_class) {
        if (!right) {
            throw_field_npe("value", "anotherLong");
            return 0;
        }
        spacebound_check_cast(right, "java/lang/Long");
        if (spacebound_pending) {
            return 0;
        }
        return spacebound_long_compare(spacebound_long_longvalue(left), spacebound_long_longvalue(right));
    }
    if (meta == &spacebound_Byte_class) {
        if (!right) {
            throw_field_npe("value", "anotherByte");
            return 0;
        }
        spacebound_check_cast(right, "java/lang/Byte");
        if (spacebound_pending) {
            return 0;
        }
        return spacebound_byte_bytevalue(left) - spacebound_byte_bytevalue(right);
    }
    if (meta == &spacebound_Short_class) {
        if (!right) {
            throw_field_npe("value", "anotherShort");
            return 0;
        }
        spacebound_check_cast(right, "java/lang/Short");
        if (spacebound_pending) {
            return 0;
        }
        return spacebound_short_shortvalue(left) - spacebound_short_shortvalue(right);
    }
    if (meta == &spacebound_Character_class) {
        if (!right) {
            throw_field_npe("value", "anotherCharacter");
            return 0;
        }
        spacebound_check_cast(right, "java/lang/Character");
        if (spacebound_pending) {
            return 0;
        }
        int x = spacebound_character_charvalue(left);
        int y = spacebound_character_charvalue(right);
        return x - y;
    }
    if (meta == &spacebound_Float_class) {
        if (!right) {
            throw_field_npe("value", "anotherFloat");
            return 0;
        }
        spacebound_check_cast(right, "java/lang/Float");
        if (spacebound_pending) {
            return 0;
        }
        return sb_float_compare_bits((unsigned)spacebound_float_floatvalue(left),
                                  (unsigned)spacebound_float_floatvalue(right));
    }
    if (meta == &spacebound_Double_class) {
        if (!right) {
            throw_field_npe("value", "anotherDouble");
            return 0;
        }
        spacebound_check_cast(right, "java/lang/Double");
        if (spacebound_pending) {
            return 0;
        }
        return spacebound_double_compare((unsigned long long)spacebound_double_doublevalue(left),
                                         (unsigned long long)spacebound_double_doublevalue(right));
    }
    if (meta == &spacebound_Boolean_class) {
        if (!right) {
            throw_field_npe("value", "b");
            return 0;
        }
        spacebound_check_cast(right, "java/lang/Boolean");
        if (spacebound_pending) {
            return 0;
        }
        return spacebound_boolean_compare(spacebound_boolean_boolean_value(left),
                                          spacebound_boolean_boolean_value(right));
    }
    if (spacebound_is_builder_class(meta)) {
        if (!right) {
            throw_field_npe("value", "another");
            return 0;
        }
        if (!spacebound_is_builder_class(*(spacebound_class_t **)right)) {
            spacebound_check_cast(right, "java/lang/StringBuilder");
            if (spacebound_pending) {
                return 0;
            }
        }
        return spacebound_sb_compare(left, right);
    }
    if (meta_is_enum(meta)) {
        if (right) {
            spacebound_check_cast(right, meta->name);
            if (spacebound_pending) {
                return 0;
            }
        }
        return spacebound_enum_compare(left, right);
    }
    void *fn = vtable_entry(left, spacebound_slot_compare);
    if (fn) {
        int (*call)(void *, void *) = (int (*)(void *, void *))fn;
        return call(left, right);
    }
    spacebound_check_cast(left, "java/lang/Comparable");
    return 0;
}

// ---------------------------------------------------------------------------
// Interface calls on built-in receivers. Built-in classes have no vtable, so
// an interface call that finds none lands here (see emitDispatchTarget). The
// receiver is never null. Calls without a function here trap.
// ---------------------------------------------------------------------------

int spacebound_slot_run = -1;
int spacebound_slot_uncaught = -1;
int spacebound_slot_finalize = -1;

void spacebound_trap_builtin_call(void *recv, const char *method) {
    spacebound_class_t *meta = *(spacebound_class_t **)recv;
    char what[512];
    snprintf(what, sizeof(what), "%s on %s", method, meta && meta->name ? meta->name : "java/lang/Object");
    spacebound_trap_unimplemented_jdk(what);
}

// Handlers answer for proxies; a call site that cannot reach one must not
// answer with the Object default.
static void reject_proxy(void *recv, const char *method) {
    if (spacebound_object_is_dynamic_proxy(recv)) {
        spacebound_trap_builtin_call(recv, method);
    }
}

void *spacebound_builtin_to_string(void *recv) {
    return spacebound_default_tostring(recv);
}

int spacebound_builtin_equals(void *recv, void *other) {
    return spacebound_object_equals(recv, other);
}

int spacebound_builtin_hash_code(void *recv) {
    return spacebound_object_hash(recv);
}

int spacebound_builtin_compare_to(void *recv, void *other) {
    reject_proxy(recv, "java/lang/Comparable.compareTo");
    return natural_compare(recv, other, "this");
}

// java.lang.Number on the boxes the runtime defines. Doubles and floats
// travel as their bits.
static spacebound_class_t *check_number_receiver(void *recv, const char *method) {
    spacebound_class_t *meta = *(spacebound_class_t **)recv;
    if (!is_box_meta(meta) || meta == &spacebound_Character_class || meta == &spacebound_Boolean_class) {
        spacebound_trap_builtin_call(recv, method);
    }
    return meta;
}

int spacebound_builtin_int_value(void *recv) {
    spacebound_class_t *meta = check_number_receiver(recv, "java/lang/Number.intValue");
    if (meta == &spacebound_Double_class) {
        return spacebound_d2i((unsigned long long)box_i64(recv));
    }
    if (meta == &spacebound_Float_class) {
        return spacebound_f2i((unsigned)box_i32(recv));
    }
    return meta == &spacebound_Long_class ? (int)box_i64(recv) : box_i32(recv);
}

int spacebound_builtin_short_value(void *recv) {
    return (int16_t)spacebound_builtin_int_value(recv);
}

int spacebound_builtin_byte_value(void *recv) {
    return (int8_t)spacebound_builtin_int_value(recv);
}

long long spacebound_builtin_long_value(void *recv) {
    spacebound_class_t *meta = check_number_receiver(recv, "java/lang/Number.longValue");
    if (meta == &spacebound_Double_class) {
        return spacebound_d2l((unsigned long long)box_i64(recv));
    }
    if (meta == &spacebound_Float_class) {
        return spacebound_f2l((unsigned)box_i32(recv));
    }
    return meta == &spacebound_Long_class ? box_i64(recv) : box_i32(recv);
}

long long spacebound_builtin_double_value(void *recv) {
    check_number_receiver(recv, "java/lang/Number.doubleValue");
    return spacebound_reflect_to_double_bits(recv);
}

int spacebound_builtin_float_value(void *recv) {
    if (check_number_receiver(recv, "java/lang/Number.floatValue") != &spacebound_Double_class) {
        return spacebound_reflect_to_float_bits(recv);
    }
    int64_t bits = box_i64(recv);
    double wide;
    memcpy(&wide, &bits, sizeof(wide));
    float narrow = (float)wide;
    int result;
    memcpy(&result, &narrow, sizeof(result));
    return result;
}

static void check_text_receiver(void *recv, const char *method) {
    spacebound_class_t *meta = *(spacebound_class_t **)recv;
    if (meta != &spacebound_String_class && !spacebound_is_builder_class(meta)) {
        spacebound_trap_builtin_call(recv, method);
    }
}

int spacebound_builtin_length(void *recv) {
    check_text_receiver(recv, "java/lang/CharSequence.length");
    return spacebound_cs_length(recv);
}

int spacebound_builtin_char_at(void *recv, int index) {
    check_text_receiver(recv, "java/lang/CharSequence.charAt");
    return spacebound_cs_charat(recv, index);
}

void *spacebound_builtin_sub_sequence(void *recv, int start, int end) {
    check_text_receiver(recv, "java/lang/CharSequence.subSequence");
    return spacebound_cs_subsequence(recv, start, end);
}

void spacebound_builtin_get_chars(void *recv, int begin, int end, void *dst, int dst_begin) {
    check_text_receiver(recv, "java/lang/CharSequence.getChars");
    spacebound_string_get_chars(spacebound_builtin_to_string(recv), begin, end, dst, dst_begin);
}

void *spacebound_builtin_append(void *recv, void *cs) {
    spacebound_sb_append_charsequence(recv, cs);
    return recv;
}

void *spacebound_builtin_append_range(void *recv, void *cs, int start, int end) {
    spacebound_sb_append_subsequence(recv, cs, start, end);
    return recv;
}

void *spacebound_builtin_append_char(void *recv, int ch) {
    spacebound_sb_append_appendable_char(recv, ch);
    return recv;
}

int spacebound_builtin_is_empty(void *recv) {
    spacebound_class_t *meta = *(spacebound_class_t **)recv;
    if (meta != &spacebound_String_class && !spacebound_is_builder_class(meta)) {
        spacebound_trap_builtin_call(recv, "isEmpty");
    }
    return spacebound_cs_length(recv) == 0;
}

void *spacebound_builtin_get_type_name(void *recv) {
    if (*(spacebound_class_t **)recv != &spacebound_Class_class) {
        spacebound_trap_builtin_call(recv, "java/lang/reflect/Type.getTypeName");
    }
    return spacebound_class_get_type_name(recv);
}

// A built-in TypeNotPresentException keeps the type name as its message.
void *spacebound_builtin_type_name(void *recv) {
    if (*(spacebound_class_t **)recv != &spacebound_TypeNotPresentException_class) {
        spacebound_trap_builtin_call(recv, "java/lang/TypeNotPresentException.typeName");
    }
    return ((void **)recv)[1];
}

void spacebound_builtin_run(void *recv) {
    if (*(spacebound_class_t **)recv != &spacebound_Thread_class) {
        spacebound_trap_builtin_call(recv, "java/lang/Runnable.run");
    }
    spacebound_vtable_invoke_run(recv, spacebound_slot_run);
}

enum { CTS_MIN_MERGE = 32, CTS_MIN_GALLOP = 7, CTS_TMP = 256 };

typedef struct {
    void **a;
    int n;
    void **tmp;
    int tmp_len;
    int min_gallop;
    int stack_size;
    int run_base[49];
    int run_len[49];
} cts_t;

static void cts_copy(void **dst, void **src, int n) {
    if (n > 0) {
        memmove(dst, src, sizeof(void *) * (size_t)n);
        sb_gc_touch_range(dst, sizeof(void *) * (size_t)n);
    }
}

static inline void cts_put(void **slot, void *value) {
    *slot = value;
    sb_gc_touch(slot);
}

static int cts_gallop_left(void *key, void **a, int base, int len, int hint) {
    int last = 0;
    int ofs = 1;
    int cmp = natural_compare(key, a[base + hint], "key");
    if (spacebound_pending) {
        return 0;
    }
    if (cmp > 0) {
        int max = len - hint;
        while (ofs < max) {
            cmp = natural_compare(key, a[base + hint + ofs], "key");
            if (spacebound_pending || cmp <= 0) {
                break;
            }
            last = ofs;
            ofs = (int)(((unsigned)ofs << 1) + 1u);
            if (ofs <= 0) {
                ofs = max;
            }
        }
        if (spacebound_pending) {
            return 0;
        }
        if (ofs > max) {
            ofs = max;
        }
        last += hint;
        ofs += hint;
    } else {
        int max = hint + 1;
        while (ofs < max) {
            cmp = natural_compare(key, a[base + hint - ofs], "key");
            if (spacebound_pending || cmp > 0) {
                break;
            }
            last = ofs;
            ofs = (int)(((unsigned)ofs << 1) + 1u);
            if (ofs <= 0) {
                ofs = max;
            }
        }
        if (spacebound_pending) {
            return 0;
        }
        if (ofs > max) {
            ofs = max;
        }
        int tmp = last;
        last = hint - ofs;
        ofs = hint - tmp;
    }
    last++;
    while (last < ofs) {
        int m = last + ((ofs - last) >> 1);
        cmp = natural_compare(key, a[base + m], "key");
        if (spacebound_pending) {
            return 0;
        }
        if (cmp > 0) {
            last = m + 1;
        } else {
            ofs = m;
        }
    }
    return ofs;
}

static int cts_gallop_right(void *key, void **a, int base, int len, int hint) {
    int ofs = 1;
    int last = 0;
    int cmp = natural_compare(key, a[base + hint], "key");
    if (spacebound_pending) {
        return 0;
    }
    if (cmp < 0) {
        int max = hint + 1;
        while (ofs < max) {
            cmp = natural_compare(key, a[base + hint - ofs], "key");
            if (spacebound_pending || cmp >= 0) {
                break;
            }
            last = ofs;
            ofs = (int)(((unsigned)ofs << 1) + 1u);
            if (ofs <= 0) {
                ofs = max;
            }
        }
        if (spacebound_pending) {
            return 0;
        }
        if (ofs > max) {
            ofs = max;
        }
        int tmp = last;
        last = hint - ofs;
        ofs = hint - tmp;
    } else {
        int max = len - hint;
        while (ofs < max) {
            cmp = natural_compare(key, a[base + hint + ofs], "key");
            if (spacebound_pending || cmp < 0) {
                break;
            }
            last = ofs;
            ofs = (int)(((unsigned)ofs << 1) + 1u);
            if (ofs <= 0) {
                ofs = max;
            }
        }
        if (spacebound_pending) {
            return 0;
        }
        if (ofs > max) {
            ofs = max;
        }
        last += hint;
        ofs += hint;
    }
    last++;
    while (last < ofs) {
        int m = last + ((ofs - last) >> 1);
        cmp = natural_compare(key, a[base + m], "key");
        if (spacebound_pending) {
            return 0;
        }
        if (cmp < 0) {
            ofs = m;
        } else {
            last = m + 1;
        }
    }
    return ofs;
}

static void cts_binary_sort(void **a, int lo, int hi, int start) {
    if (start == lo) {
        start++;
    }
    for (; start < hi; start++) {
        void *pivot = a[start];
        int left = lo;
        int right = start;
        while (left < right) {
            int mid = (int)(((unsigned)left + (unsigned)right) >> 1);
            int cmp = natural_compare(pivot, a[mid], "pivot");
            if (spacebound_pending) {
                return;
            }
            if (cmp < 0) {
                right = mid;
            } else {
                left = mid + 1;
            }
        }
        int n = start - left;
        if (n > 0) {
            cts_copy(a + left + 1, a + left, n);
        }
        cts_put(&a[left], pivot);
    }
}

static void cts_reverse(void **a, int lo, int hi) {
    hi--;
    while (lo < hi) {
        void *t = a[lo];
        cts_put(&a[lo++], a[hi]);
        cts_put(&a[hi--], t);
    }
}

static int cts_count_run(void **a, int lo, int hi) {
    int run_hi = lo + 1;
    if (run_hi == hi) {
        return 1;
    }
    int cmp = natural_compare(a[run_hi++], a[lo], "a[runHi]");
    if (spacebound_pending) {
        return 0;
    }
    if (cmp < 0) {
        while (run_hi < hi) {
            cmp = natural_compare(a[run_hi], a[run_hi - 1], "a[runHi]");
            if (spacebound_pending || cmp >= 0) {
                break;
            }
            run_hi++;
        }
        if (spacebound_pending) {
            return 0;
        }
        cts_reverse(a, lo, run_hi);
    } else {
        while (run_hi < hi) {
            cmp = natural_compare(a[run_hi], a[run_hi - 1], "a[runHi]");
            if (spacebound_pending || cmp < 0) {
                break;
            }
            run_hi++;
        }
        if (spacebound_pending) {
            return 0;
        }
    }
    return run_hi - lo;
}

static int cts_min_run(int n) {
    int r = 0;
    while (n >= CTS_MIN_MERGE) {
        r |= n & 1;
        n >>= 1;
    }
    return n + r;
}

static void cts_ensure(cts_t *ts, int min_cap) {
    if (ts->tmp_len >= min_cap) {
        return;
    }
    unsigned bits = (unsigned)min_cap;
    int shift = bits == 0 ? 32 : __builtin_clz(bits);
    int grown = (int)(0xffffffffu >> shift) + 1;
    if (grown < 0) {
        grown = min_cap;
    } else if (grown > ts->n / 2) {
        grown = ts->n / 2;
    }
    ts->tmp = alloc_refs((size_t)grown);
    ts->tmp_len = grown;
}

static void cts_merge_lo(cts_t *ts, int base1, int len1, int base2, int len2) {
    void **a = ts->a;
    cts_ensure(ts, len1);
    void **tmp = ts->tmp;
    cts_copy(tmp, a + base1, len1);
    int cursor1 = 0;
    int cursor2 = base2;
    int dest = base1;
    cts_put(&a[dest++], a[cursor2++]);
    if (--len2 == 0) {
        cts_copy(a + dest, tmp + cursor1, len1);
        return;
    }
    if (len1 == 1) {
        cts_copy(a + dest, a + cursor2, len2);
        cts_put(&a[dest + len2], tmp[cursor1]);
        return;
    }
    int min_gallop = ts->min_gallop;
    for (;;) {
        int count1 = 0;
        int count2 = 0;
        do {
            int cmp = natural_compare(a[cursor2], tmp[cursor1], "a[cursor2]");
            if (spacebound_pending) {
                return;
            }
            if (cmp < 0) {
                cts_put(&a[dest++], a[cursor2++]);
                count2++;
                count1 = 0;
                if (--len2 == 0) {
                    goto done;
                }
            } else {
                cts_put(&a[dest++], tmp[cursor1++]);
                count1++;
                count2 = 0;
                if (--len1 == 1) {
                    goto done;
                }
            }
        } while ((count1 | count2) < min_gallop);
        do {
            count1 = cts_gallop_right(a[cursor2], tmp, cursor1, len1, 0);
            if (spacebound_pending) {
                return;
            }
            if (count1 != 0) {
                cts_copy(a + dest, tmp + cursor1, count1);
                dest += count1;
                cursor1 += count1;
                len1 -= count1;
                if (len1 <= 1) {
                    goto done;
                }
            }
            cts_put(&a[dest++], a[cursor2++]);
            if (--len2 == 0) {
                goto done;
            }
            count2 = cts_gallop_left(tmp[cursor1], a, cursor2, len2, 0);
            if (spacebound_pending) {
                return;
            }
            if (count2 != 0) {
                cts_copy(a + dest, a + cursor2, count2);
                dest += count2;
                cursor2 += count2;
                len2 -= count2;
                if (len2 == 0) {
                    goto done;
                }
            }
            cts_put(&a[dest++], tmp[cursor1++]);
            if (--len1 == 1) {
                goto done;
            }
            min_gallop--;
        } while (count1 >= CTS_MIN_GALLOP || count2 >= CTS_MIN_GALLOP);
        if (min_gallop < 0) {
            min_gallop = 0;
        }
        min_gallop += 2;
    }
done:
    ts->min_gallop = min_gallop < 1 ? 1 : min_gallop;
    if (len1 == 1) {
        cts_copy(a + dest, a + cursor2, len2);
        cts_put(&a[dest + len2], tmp[cursor1]);
    } else if (len1 == 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException",
            "Comparison method violates its general contract!");
    } else {
        cts_copy(a + dest, tmp + cursor1, len1);
    }
}

static void cts_merge_hi(cts_t *ts, int base1, int len1, int base2, int len2) {
    void **a = ts->a;
    cts_ensure(ts, len2);
    void **tmp = ts->tmp;
    cts_copy(tmp, a + base2, len2);
    int cursor1 = base1 + len1 - 1;
    int cursor2 = len2 - 1;
    int dest = base2 + len2 - 1;
    cts_put(&a[dest--], a[cursor1--]);
    if (--len1 == 0) {
        cts_copy(a + dest - (len2 - 1), tmp, len2);
        return;
    }
    if (len2 == 1) {
        dest -= len1;
        cursor1 -= len1;
        cts_copy(a + dest + 1, a + cursor1 + 1, len1);
        cts_put(&a[dest], tmp[cursor2]);
        return;
    }
    int min_gallop = ts->min_gallop;
    for (;;) {
        int count1 = 0;
        int count2 = 0;
        do {
            int cmp = natural_compare(tmp[cursor2], a[cursor1], "tmp[cursor2]");
            if (spacebound_pending) {
                return;
            }
            if (cmp < 0) {
                cts_put(&a[dest--], a[cursor1--]);
                count1++;
                count2 = 0;
                if (--len1 == 0) {
                    goto done;
                }
            } else {
                cts_put(&a[dest--], tmp[cursor2--]);
                count2++;
                count1 = 0;
                if (--len2 == 1) {
                    goto done;
                }
            }
        } while ((count1 | count2) < min_gallop);
        do {
            count1 = len1 - cts_gallop_right(tmp[cursor2], a, base1, len1, len1 - 1);
            if (spacebound_pending) {
                return;
            }
            if (count1 != 0) {
                dest -= count1;
                cursor1 -= count1;
                len1 -= count1;
                cts_copy(a + dest + 1, a + cursor1 + 1, count1);
                if (len1 == 0) {
                    goto done;
                }
            }
            cts_put(&a[dest--], tmp[cursor2--]);
            if (--len2 == 1) {
                goto done;
            }
            count2 = len2 - cts_gallop_left(a[cursor1], tmp, 0, len2, len2 - 1);
            if (spacebound_pending) {
                return;
            }
            if (count2 != 0) {
                dest -= count2;
                cursor2 -= count2;
                len2 -= count2;
                cts_copy(a + dest + 1, tmp + cursor2 + 1, count2);
                if (len2 <= 1) {
                    goto done;
                }
            }
            cts_put(&a[dest--], a[cursor1--]);
            if (--len1 == 0) {
                goto done;
            }
            min_gallop--;
        } while (count1 >= CTS_MIN_GALLOP || count2 >= CTS_MIN_GALLOP);
        if (min_gallop < 0) {
            min_gallop = 0;
        }
        min_gallop += 2;
    }
done:
    ts->min_gallop = min_gallop < 1 ? 1 : min_gallop;
    if (len2 == 1) {
        dest -= len1;
        cursor1 -= len1;
        cts_copy(a + dest + 1, a + cursor1 + 1, len1);
        cts_put(&a[dest], tmp[cursor2]);
    } else if (len2 == 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException",
            "Comparison method violates its general contract!");
    } else {
        cts_copy(a + dest - (len2 - 1), tmp, len2);
    }
}

static void cts_merge_at(cts_t *ts, int i) {
    int base1 = ts->run_base[i];
    int len1 = ts->run_len[i];
    int base2 = ts->run_base[i + 1];
    int len2 = ts->run_len[i + 1];
    ts->run_len[i] = len1 + len2;
    if (i == ts->stack_size - 3) {
        ts->run_base[i + 1] = ts->run_base[i + 2];
        ts->run_len[i + 1] = ts->run_len[i + 2];
    }
    ts->stack_size--;
    int k = cts_gallop_right(ts->a[base2], ts->a, base1, len1, 0);
    if (spacebound_pending) {
        return;
    }
    base1 += k;
    len1 -= k;
    if (len1 == 0) {
        return;
    }
    len2 = cts_gallop_left(ts->a[base1 + len1 - 1], ts->a, base2, len2, len2 - 1);
    if (spacebound_pending || len2 == 0) {
        return;
    }
    if (len1 <= len2) {
        cts_merge_lo(ts, base1, len1, base2, len2);
    } else {
        cts_merge_hi(ts, base1, len1, base2, len2);
    }
}

static void cts_merge_collapse(cts_t *ts) {
    while (ts->stack_size > 1) {
        int n = ts->stack_size - 2;
        if ((n > 0 && ts->run_len[n - 1] <= ts->run_len[n] + ts->run_len[n + 1])
            || (n > 1 && ts->run_len[n - 2] <= ts->run_len[n] + ts->run_len[n - 1])) {
            if (ts->run_len[n - 1] < ts->run_len[n + 1]) {
                n--;
            }
        } else if (n < 0 || ts->run_len[n] > ts->run_len[n + 1]) {
            break;
        }
        cts_merge_at(ts, n);
        if (spacebound_pending) {
            return;
        }
    }
}

static void cts_merge_force(cts_t *ts) {
    while (ts->stack_size > 1) {
        int n = ts->stack_size - 2;
        if (n > 0 && ts->run_len[n - 1] < ts->run_len[n + 1]) {
            n--;
        }
        cts_merge_at(ts, n);
        if (spacebound_pending) {
            return;
        }
    }
}

static void comparable_timsort(void **a, int n) {
    if (n < 2) {
        return;
    }
    if (n < CTS_MIN_MERGE) {
        int init = cts_count_run(a, 0, n);
        if (!spacebound_pending) {
            cts_binary_sort(a, 0, n, init);
        }
        return;
    }
    cts_t ts;
    memset(&ts, 0, sizeof(ts));
    ts.a = a;
    ts.n = n;
    ts.min_gallop = CTS_MIN_GALLOP;
    ts.tmp_len = n < 2 * CTS_TMP ? n / 2 : CTS_TMP;
    ts.tmp = alloc_refs((size_t)ts.tmp_len);
    int min_run = cts_min_run(n);
    int lo = 0;
    int remain = n;
    do {
        int run = cts_count_run(a, lo, n);
        if (spacebound_pending) {
            break;
        }
        if (run < min_run) {
            int force = remain <= min_run ? remain : min_run;
            cts_binary_sort(a, lo, lo + force, lo + run);
            if (spacebound_pending) {
                break;
            }
            run = force;
        }
        ts.run_base[ts.stack_size] = lo;
        ts.run_len[ts.stack_size] = run;
        ts.stack_size++;
        cts_merge_collapse(&ts);
        if (spacebound_pending) {
            break;
        }
        lo += run;
        remain -= run;
    } while (remain != 0);
    if (!spacebound_pending) {
        cts_merge_force(&ts);
    }
}

void spacebound_arrays_sort(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    array_header_t *header = array;
    const char *name = header->cls->name;
    if (strcmp(name, "[S") == 0) {
        qsort(ARRAY_DATA(array), (size_t)header->length, 2, cmp_short);
    } else if (strcmp(name, "[C") == 0) {
        qsort(ARRAY_DATA(array), (size_t)header->length, 2, cmp_char);
    } else if (strcmp(name, "[F") == 0) {
        qsort(ARRAY_DATA(array), (size_t)header->length, 4, cmp_float_slot);
    } else if (strcmp(name, "[D") == 0) {
        qsort(ARRAY_DATA(array), (size_t)header->length, 8, cmp_double_slot);
    } else if (name[0] == '[' && (name[1] == 'L' || name[1] == '[')) {
        comparable_timsort((void **)ARRAY_DATA(array), header->length);
    }
}

void spacebound_arrays_sort_range_int(void *array, int from, int to) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    array_header_t *header = array;
    if (from > to) {
        char buf[64];
        snprintf(buf, sizeof(buf), "fromIndex(%d) > toIndex(%d)", from, to);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    if (from < 0 || to > header->length) {
        char buf[80];
        snprintf(buf, sizeof(buf), "Array index out of range: %d", from < 0 ? from : to);
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
        return;
    }
    qsort((int32_t *)ARRAY_DATA(array) + from, (size_t)(to - from), 4, cmp_int);
}

int spacebound_arrays_binary_search(void *array, long long key, int kind) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    array_header_t *header = array;
    int lo = 0;
    int hi = header->length - 1;
    while (lo <= hi) {
        int mid = (int)(((unsigned)lo + (unsigned)hi) >> 1);
        int cmp = 0;
        if (kind == 'S' || kind == 'C') {
            int v = array_int(array, kind, mid);
            if (kind == 'C') {
                unsigned uv = (unsigned)v & 0xffffu;
                unsigned uk = (unsigned)key & 0xffffu;
                cmp = (uv > uk) - (uv < uk);
            } else {
                cmp = (v > (int)key) - (v < (int)key);
            }
        } else if (kind == 'F') {
            cmp = sb_float_compare_bits((unsigned)((int32_t *)ARRAY_DATA(array))[mid], (unsigned)key);
        } else if (kind == 'D') {
            cmp = sb_double_compare_bits(((unsigned long long *)ARRAY_DATA(array))[mid], (unsigned long long)key);
        }
        if (cmp < 0) lo = mid + 1;
        else if (cmp > 0) hi = mid - 1;
        else return mid;
    }
    return -lo - 1;
}

int spacebound_arrays_binary_search_obj(void *array, void *key) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return -1;
    }
    array_header_t *header = array;
    void **slots = (void **)ARRAY_DATA(array);
    int lo = 0;
    int hi = header->length - 1;
    while (lo <= hi) {
        int mid = (int)(((unsigned)lo + (unsigned)hi) >> 1);
        int cmp = natural_compare(slots[mid], key, "midVal");
        if (spacebound_pending) {
            return -1;
        }
        if (cmp < 0) lo = mid + 1;
        else if (cmp > 0) hi = mid - 1;
        else return mid;
    }
    return -lo - 1;
}

void *spacebound_arrays_copy_range(void *array, int from, int to) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (from > to) {
        char buf[48];
        snprintf(buf, sizeof(buf), "%d > %d", from, to);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return NULL;
    }
    array_header_t *header = array;
    if (from < 0 || from > header->length) {
        char buf[96];
        snprintf(buf, sizeof(buf), "arraycopy: source index %d out of bounds for array length %d", from, header->length);
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
        return NULL;
    }
    int n = to - from;
    const char *name = header->cls->name;
    void *out = NULL;
    if (name[0] == '[' && name[1] != 'L' && name[1] != '[') {
        out = spacebound_new_primitive_array((unsigned char)name[1], n);
        int width = primitive_width(name[1]);
        int avail = header->length - from;
        int copy = avail < n ? avail : n;
        if (copy > 0) {
            memcpy(ARRAY_DATA(out), (char *)ARRAY_DATA(array) + (size_t)from * (size_t)width,
                   (size_t)copy * (size_t)width);
        }
    } else {
        out = spacebound_new_objarray(&spacebound_Object_class, n);
        ((array_header_t *)out)->cls = header->cls;
        sb_publish();
        int avail = header->length - from;
        int copy = avail < n ? avail : n;
        if (copy > 0) {
            memcpy(ARRAY_DATA(out), (void **)ARRAY_DATA(array) + from, sizeof(void *) * (size_t)copy);
        }
    }
    return out;
}

void spacebound_arrays_fill(void *array, long long bits, void *ref, int is_ref) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    array_header_t *header = array;
    const char *name = header->cls->name;
    if (is_ref) {
        spacebound_check_astore(array, ref);
        if (spacebound_pending) {
            return;
        }
        void **slots = (void **)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            slots[i] = ref;
        }
        sb_gc_touch_range(slots, sizeof(void *) * (size_t)header->length);
        return;
    }
    if (strcmp(name, "[J") == 0 || strcmp(name, "[D") == 0) {
        long long *slots = (long long *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            slots[i] = bits;
        }
        return;
    }
    int value = (int)bits;
    if (name[1] == 'Z') {
        value = value ? 1 : 0;
    }
    if (primitive_width(name[1]) == 1) {
        memset(ARRAY_DATA(array), value, (size_t)header->length);
        return;
    }
    for (int i = 0; i < header->length; i++) {
        array_set_int(array, name[1], i, value);
    }
}

static int arrays_range_check(int length, int from, int to) {
    if (from > to) {
        char buf[80];
        snprintf(buf, sizeof(buf), "fromIndex(%d) > toIndex(%d)", from, to);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return 0;
    }
    if (from < 0 || to > length) {
        char buf[64];
        snprintf(buf, sizeof(buf), "Array index out of range: %d", from < 0 ? from : to);
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
        return 0;
    }
    return 1;
}

int spacebound_arrays_equals_range_int(void *a, int a0, int a1, void *b, int b0, int b1) {
    if (!a) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return 0;
    }
    if (!b) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"b\" is null");
        return 0;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    if (!arrays_range_check(ha->length, a0, a1) || !arrays_range_check(hb->length, b0, b1)) {
        return 0;
    }
    if (a1 - a0 != b1 - b0) {
        return 0;
    }
    int32_t *ea = (int32_t *)ARRAY_DATA(a);
    int32_t *eb = (int32_t *)ARRAY_DATA(b);
    for (int i = 0; i < a1 - a0; i++) {
        if (ea[a0 + i] != eb[b0 + i]) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_long_to_radix(long long v, int radix) {
    if (radix < 2 || radix > 36) {
        radix = 10;
    }
    if (radix == 10) {
        return spacebound_string_valueof_long(v);
    }
    char buf[72];
    char tmp[72];
    unsigned long long u = v < 0 ? 0ull - (unsigned long long)v : (unsigned long long)v;
    int n = 0;
    if (u == 0) {
        tmp[n++] = '0';
    }
    while (u) {
        int d = (int)(u % (unsigned)radix);
        tmp[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        u /= (unsigned)radix;
    }
    if (v < 0) {
        tmp[n++] = '-';
    }
    for (int i = 0; i < n; i++) {
        buf[i] = tmp[n - 1 - i];
    }
    return sb_new_text(buf, n);
}

long long spacebound_long_parse_unsigned_radix(void *sv, int radix) {
    if (radix < 2 || radix > 36) {
        char buf[64];
        if (radix < 2) {
            snprintf(buf, sizeof(buf), "radix %d less than Character.MIN_RADIX", radix);
        } else {
            snprintf(buf, sizeof(buf), "radix %d greater than Character.MAX_RADIX", radix);
        }
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)sb_string_utf8_length(s) + 64;
        char *buf = malloc(cap);
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", sb_string_utf8_length(s), sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        free(buf);
        return 0;
    }
    int i = (n > 0 && units[0] == '+') ? 1 : 0;
    if (i >= n) {
        free(units);
        throw_for_input(s, radix);
        return 0;
    }
    unsigned long long acc = 0;
    for (; i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0 || acc > (ULLONG_MAX - (unsigned)d) / (unsigned)radix) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    free(units);
    return (long long)acc;
}

void *spacebound_long_valueof_str(void *s, int radix, int has_radix) {
    long long v = has_radix ? spacebound_long_parse_radix(s, radix) : spacebound_long_parse(s);
    if (spacebound_pending) {
        return NULL;
    }
    return spacebound_long_valueof(v);
}

long long spacebound_long_decode(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.isEmpty()\" because \"nm\" is null");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Zero length string");
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int index = 0;
    int neg = 0;
    if (units[0] == '-' || units[0] == '+') {
        neg = units[0] == '-';
        index = 1;
    }
    int radix = 10;
    if (index + 1 < n && units[index] == '0' && (units[index + 1] == 'x' || units[index + 1] == 'X')) {
        radix = 16;
        index += 2;
    } else if (index < n && units[index] == '#') {
        radix = 16;
        index += 1;
    } else if (index < n && units[index] == '0' && n > index + 1) {
        radix = 8;
        index += 1;
    }
    if (index < n && (units[index] == '-' || units[index] == '+')) {
        free(units);
        spacebound_throw_builtin("java/lang/NumberFormatException", "Sign character in wrong position");
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = neg ? 9223372036854775808ull : 9223372036854775807ull;
    int ok = index < n;
    for (int i = index; ok && i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0 || acc > (limit - (unsigned)d) / (unsigned)radix) {
            ok = 0;
            break;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    if (!ok) {
        throw_decode_input(units, index, n, neg, radix);
        free(units);
        return 0;
    }
    free(units);
    if (neg && acc == 9223372036854775808ull) {
        return LLONG_MIN;
    }
    long long value = (long long)acc;
    return neg ? -value : value;
}

int spacebound_long_nlz(long long v) {
    return v == 0 ? 64 : __builtin_clzll((unsigned long long)v);
}

int spacebound_long_ntz(long long v) {
    return v == 0 ? 64 : __builtin_ctzll((unsigned long long)v);
}

long long spacebound_long_div_unsigned(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    return (long long)((unsigned long long)a / (unsigned long long)b);
}

long long spacebound_long_rem_unsigned(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    return (long long)((unsigned long long)a % (unsigned long long)b);
}

int spacebound_long_hash(long long v) {
    return (int)(v ^ (v >> 32));
}

int spacebound_integer_ntz(int v) {
    return v == 0 ? 32 : __builtin_ctz((unsigned)v);
}

void *spacebound_integer_valueof_radix(void *s, int radix) {
    int v = spacebound_integer_parse_radix(s, radix);
    if (spacebound_pending) {
        return NULL;
    }
    return spacebound_integer_valueof(v);
}

int spacebound_integer_compare_to(void *recv, void *other) {
    if (!recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!other) {
        throw_field_npe("value", "anotherInteger");
        return 0;
    }
    spacebound_check_cast(other, "java/lang/Integer");
    if (spacebound_pending) {
        return 0;
    }
    return spacebound_integer_compare(spacebound_integer_intvalue(recv), spacebound_integer_intvalue(other));
}

static int decode_narrow(void *text, int least, int most) {
    int value = spacebound_integer_decode(text);
    if (!spacebound_pending && (value < least || value > most)) {
        string_t *s = text;
        size_t size = (size_t)sb_string_utf8_length(s) + 64;
        char *message = malloc(size);
        if (!message) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(message, size, "Value %d out of range from input %s", value, sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", message);
        free(message);
    }
    return value;
}

int spacebound_small_int_value(void *box) {
    return spacebound_builtin_int_value(box);
}

void *spacebound_small_int_text(int value) {
    char text[12];
    return sb_new_text(text, snprintf(text, sizeof(text), "%d", value));
}

// `toString` of a number object.
void *spacebound_box_text(void *box) {
    return spacebound_object_tostring(box);
}

void *spacebound_byte_decode(void *text) {
    int value = decode_narrow(text, -128, 127);
    return spacebound_pending ? NULL : spacebound_byte_valueof(value);
}

void *spacebound_short_decode(void *text) {
    int value = decode_narrow(text, -32768, 32767);
    return spacebound_pending ? NULL : spacebound_short_valueof(value);
}

int spacebound_byte_parse(void *s);
int spacebound_short_parse(void *s);

void *spacebound_byte_of_text(void *text) {
    int value = spacebound_byte_parse(text);
    return spacebound_pending ? NULL : spacebound_byte_valueof(value);
}

void *spacebound_short_of_text(void *text) {
    int value = spacebound_short_parse(text);
    return spacebound_pending ? NULL : spacebound_short_valueof(value);
}

int spacebound_byte_parse(void *s) {
    int v = spacebound_integer_parse(s);
    if (spacebound_pending) {
        return 0;
    }
    if (v < -128 || v > 127) {
        string_t *text = s;
        char buf[96];
        snprintf(buf, sizeof(buf), "Value out of range. Value:\"%.*s\" Radix:10", sb_string_utf8_length(text), sb_string_utf8(text));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    return v;
}

int spacebound_short_parse(void *s) {
    int v = spacebound_integer_parse(s);
    if (spacebound_pending) {
        return 0;
    }
    if (v < -32768 || v > 32767) {
        string_t *text = s;
        char buf[96];
        snprintf(buf, sizeof(buf), "Value out of range. Value:\"%.*s\" Radix:10", sb_string_utf8_length(text), sb_string_utf8(text));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    return v;
}

int spacebound_boolean_get(void *name) {
    void *prop = spacebound_system_get_property0(name);
    if (spacebound_pending) {
        spacebound_pending = 0;
        return 0;
    }
    return spacebound_boolean_parse(prop);
}

static void *sam_call_obj(void *fn, int slot, void *arg, int pass_arg) {
    void *entry = sam_target(fn, slot);
    if (!entry || spacebound_pending) {
        return NULL;
    }
    if (pass_arg) {
        void *(*apply)(void *, void *) = (void *(*)(void *, void *))entry;
        return apply(fn, arg);
    }
    void *(*get)(void *) = (void *(*)(void *))entry;
    return get(fn);
}

void *spacebound_optional_or_else_get(void *opt, void *supplier, int slot) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_optional_obj_t *o = opt;
    if (!o->empty) {
        return o->value;
    }
    if (!supplier) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return sam_call_obj(supplier, slot, NULL, 0);
}

void *spacebound_optional_flat_map(void *opt, void *mapper, int slot) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!mapper) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_optional_obj_t *o = opt;
    if (o->empty) {
        return spacebound_optional_empty_ref();
    }
    void *mapped = sam_call_obj(mapper, slot, o->value, 1);
    if (spacebound_pending) {
        return NULL;
    }
    if (!mapped) {
        spacebound_throw_builtin("java/lang/NullPointerException", "null");
        return NULL;
    }
    return mapped;
}

void *spacebound_optional_or(void *opt, void *supplier, int slot) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!supplier) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_optional_obj_t *o = opt;
    if (!o->empty) {
        return opt;
    }
    void *next = sam_call_obj(supplier, slot, NULL, 0);
    if (spacebound_pending) {
        return NULL;
    }
    if (!next) {
        spacebound_throw_builtin("java/lang/NullPointerException", "null");
        return NULL;
    }
    return next;
}

void spacebound_optional_if_else(void *opt, void *action, int action_slot, void *empty, int empty_slot) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_optional_obj_t *o = opt;
    if (!o->empty) {
        if (!action) {
            spacebound_throw_builtin("java/lang/NullPointerException", NULL);
            return;
        }
        void *entry = sam_target(action, action_slot);
        if (!entry || spacebound_pending) return;
        void (*accept)(void *, void *) = (void (*)(void *, void *))entry;
        accept(action, o->value);
        return;
    }
    if (!empty) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    void *entry = sam_target(empty, empty_slot);
    if (!entry || spacebound_pending) return;
    void (*run)(void *) = (void (*)(void *))entry;
    run(empty);
}

int spacebound_optional_equals(void *opt, void *other) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (opt == other) return 1;
    if (!other) return 0;
    spacebound_class_t *meta = *(spacebound_class_t **)other;
    if (meta != &spacebound_Optional_class) return 0;
    spacebound_optional_obj_t *a = opt;
    spacebound_optional_obj_t *b = other;
    if (a->empty || b->empty) return a->empty && b->empty;
    return spacebound_virtual_equals(a->value, b->value);
}

int spacebound_optional_hash(void *opt) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    spacebound_optional_obj_t *o = opt;
    return o->empty ? 0 : spacebound_virtual_hash(o->value);
}

void *spacebound_optional_tostring(void *opt) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_optional_obj_t *o = opt;
    if (o->empty) {
        return LITERAL("Optional.empty");
    }
    string_t *text = spacebound_default_tostring(o->value);
    int n = 9 + sb_string_utf8_length(text) + 1;
    char *buf = malloc((size_t)n);
    memcpy(buf, "Optional[", 9);
    memcpy(buf + 9, sb_string_utf8(text), (size_t)sb_string_utf8_length(text));
    buf[9 + sb_string_utf8_length(text)] = ']';
    void *out = sb_new_text(buf, n);
    free(buf);
    return out;
}

void *spacebound_optional_or_else_throw_sup(void *opt, void *supplier, int slot) {
    if (!opt) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_optional_obj_t *o = opt;
    if (!o->empty) {
        return o->value;
    }
    if (!supplier) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    void *exc = sam_call_obj(supplier, slot, NULL, 0);
    if (spacebound_pending) {
        return NULL;
    }
    spacebound_throw_obj(exc);
    return NULL;
}

int spacebound_objects_deep_equals(void *a, void *b) {
    if (a == b) return 1;
    if (!a || !b) return 0;
    return arrays_deep_equals0(a, b);
}

void *spacebound_objects_require_else_get(void *obj, void *supplier, int slot) {
    if (obj) return obj;
    if (!supplier) {
        spacebound_throw_builtin("java/lang/NullPointerException", "supplier");
        return NULL;
    }
    void *value = sam_call_obj(supplier, slot, NULL, 0);
    if (spacebound_pending) return NULL;
    if (!value) {
        spacebound_throw_builtin("java/lang/NullPointerException", "supplier.get()");
        return NULL;
    }
    return value;
}

void *spacebound_objects_require_msg_sup(void *obj, void *supplier, int slot) {
    if (obj) return obj;
    void *msg = NULL;
    if (supplier) {
        msg = sam_call_obj(supplier, slot, NULL, 0);
        if (spacebound_pending) return NULL;
    }
    if (msg) {
        string_t *s = msg;
        char *buf = malloc((size_t)sb_string_utf8_length(s) + 1);
        memcpy(buf, sb_string_utf8(s), (size_t)sb_string_utf8_length(s));
        buf[sb_string_utf8_length(s)] = 0;
        spacebound_throw_builtin("java/lang/NullPointerException", buf);
        free(buf);
    } else {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
    }
    return NULL;
}

long long spacebound_objects_check_index_l(long long index, long long length) {
    if (index < 0 || index >= length) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Index %lld out of bounds for length %lld", index, length);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    return index;
}

void *spacebound_throwable_fill(void *exc) {
    if (!exc) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    fill_trace_now(exc, 1);
    return exc;
}

int spacebound_enum_compare(void *recv, void *other) {
    if (!recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!other) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"Object.getClass()\" because \"other\" is null");
        return 0;
    }
    spacebound_class_t *a = *(spacebound_class_t **)recv;
    spacebound_class_t *b = *(spacebound_class_t **)other;
    // A constant with a body has a class of its own.
    if (a != b && spacebound_enum_declaring_class(recv) != spacebound_enum_declaring_class(other)) {
        spacebound_throw_builtin("java/lang/ClassCastException", NULL);
        return 0;
    }
    return spacebound_enum_ordinal(recv) - spacebound_enum_ordinal(other);
}

void *spacebound_enum_declaring_class(void *recv) {
    if (!recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)recv;
    while (meta && meta->super && !meta_is_enum_root(meta->super) && meta_is_enum(meta->super)) {
        meta = meta->super;
    }
    return meta;
}

void spacebound_print_chars(int stream, void *chars, int newline) {
    FILE *out = println_file(stream);
    if (!chars) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"cbuf\" is null");
        return;
    }
    array_header_t *header = chars;
    uint16_t *slots = (uint16_t *)ARRAY_DATA(chars);
    for (int i = 0; i < header->length; i++) {
        char buf[4];
        int n = sb_encode_code_point((uint32_t)slots[i] & 0xffffu, buf);
        write_text(out, buf, n, 0);
    }
    if (newline) {
        fputc('\n', out);
    }
    fflush(out);
}

void spacebound_print_flush(int stream) {
    fflush(println_file(stream));
}

// ---------------------------------------------------------------------------
// Garbage collector hooks (sb_gc.h). All run while the world is stopped.
// ---------------------------------------------------------------------------

// Objects in a malloc'ed array. The entries are not roots.
typedef struct {
    void **items;
    size_t count, capacity;
} reference_list_t;

// Weak references met while marking, and cleared ones their queue has not
// heard of. The mutex guards the second list between running threads; none
// can hold it while the world is stopped.
static reference_list_t met_references;
static reference_list_t cleared_references;
static pthread_mutex_t met_references_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t cleared_mu = PTHREAD_MUTEX_INITIALIZER;
static atomic_size_t cleared_count;

typedef struct {
    void *obj;
    int ready;
} finalizer_entry_t;

static finalizer_entry_t *finalizer_entries = NULL;
static size_t finalizer_count = 0;
static size_t finalizer_capacity = 0;
static pthread_mutex_t finalizer_mu = PTHREAD_MUTEX_INITIALIZER;
static int finalizer_ready_new = 0;

void spacebound_register_finalizer0(void *obj) {
    if (!obj) {
        return;
    }
    pthread_mutex_lock(&finalizer_mu);
    if (finalizer_count == finalizer_capacity) {
        size_t capacity = finalizer_capacity ? finalizer_capacity * 2 : 64;
        finalizer_entry_t *grown = realloc(finalizer_entries, capacity * sizeof(*grown));
        if (!grown) {
            pthread_mutex_unlock(&finalizer_mu);
            fprintf(stderr, "spacebound: out of memory in finalizer table\n");
            exit(1);
        }
        finalizer_entries = grown;
        finalizer_capacity = capacity;
    }
    finalizer_entries[finalizer_count++] = (finalizer_entry_t){.obj = obj, .ready = 0};
    pthread_mutex_unlock(&finalizer_mu);
}

int spacebound_process_finalizers(void) {
    void *obj = NULL;
    pthread_mutex_lock(&finalizer_mu);
    for (size_t i = 0; i < finalizer_count; i++) {
        if (finalizer_entries[i].ready) {
            obj = finalizer_entries[i].obj;
            finalizer_entries[i] = finalizer_entries[--finalizer_count];
            break;
        }
    }
    pthread_mutex_unlock(&finalizer_mu);
    if (!obj) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    if (meta && meta->vtable && spacebound_slot_finalize >= 0
        && spacebound_slot_finalize < meta->vtable_len) {
        void (*finalize)(void *) = (void (*)(void *))meta->vtable[spacebound_slot_finalize];
        if (finalize) {
            finalize(obj);
        }
    }
    return 1;
}

static void reference_list_push(reference_list_t *list, void *obj) {
    if (list->count == list->capacity) {
        list->capacity = list->capacity ? list->capacity * 2 : 64;
        list->items = realloc(list->items, list->capacity * sizeof(void *));
        if (!list->items) {
            fprintf(stderr, "spacebound: out of memory while collecting\n");
            exit(1);
        }
    }
    list->items[list->count++] = obj;
}

void *spacebound_next_cleared_reference(void) {
    if (atomic_load(&cleared_count) == 0) {
        return NULL;
    }
    void *obj = NULL;
    pthread_mutex_lock(&cleared_mu);
    if (cleared_references.count > 0) {
        obj = cleared_references.items[--cleared_references.count];
        atomic_store(&cleared_count, cleared_references.count);
    }
    pthread_mutex_unlock(&cleared_mu);
    return obj;
}

// The collector writes a byte for the thread that waits for cleared references.
static int cleared_pipe[2] = {-1, -1};

void spacebound_open_cleared_references(void) {
    int ends[2];
    if (pipe(ends) != 0) {
        fprintf(stderr, "spacebound: cannot wait for references: %s\n", strerror(errno));
        exit(1);
    }
    for (int i = 0; i < 2; i++) {
        fcntl(ends[i], F_SETFD, FD_CLOEXEC);
    }
    fcntl(ends[1], F_SETFL, O_NONBLOCK);
    cleared_pipe[0] = ends[0];
    cleared_pipe[1] = ends[1];
}

void spacebound_wait_for_cleared_reference(void) {
    char bytes[64];
    sb_gc_enter_safe();
    while (read(cleared_pipe[0], bytes, sizeof(bytes)) < 0 && errno == EINTR) {
    }
    sb_gc_leave_safe();
}

// Set in the count of a soft reference's map before it is negated. Must
// match `softReferenceFlag` in Layout.swift.
#define SPACEBOUND_GC_REFS_SOFT 0x40000000

// The two fields of a weak reference the collector treats specially.
static void **weak_field(void *obj, int which) {
    const int32_t *refs = (*(spacebound_class_t **)obj)->gc_refs;
    return (void **)((char *)obj + refs[1 + ((-refs[0]) & ~SPACEBOUND_GC_REFS_SOFT) + which]);
}
#define WEAK_REFERENT 0
#define WEAK_QUEUE 1

// Words of a reference array or of a struct of the runtime. Only those of an
// array are references for sure. Unused cell space is zero.
static void sb_gc_scan_words(const spacebound_class_t *cls, const char *from, const char *to) {
    if (cls && cls->name && cls->name[0] == '[') {
        sb_gc_visit_range(from, to);
    } else {
        sb_gc_mark_range(from, to);
    }
}

static void sb_gc_scan_object(void *obj, size_t cell) {
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    const char *end = (char *)obj + cell;
    if (cls && cls->gc_refs) {
        // Compiled class: a count, then the byte offset of each reference.
        const int32_t *refs = cls->gc_refs;
        int32_t count = refs[0];
        if (count < 0) {
            count = -count;
            // A soft reference is strong, except in a full collection that
            // clears them before the heap runs out.
            int soft = count & SPACEBOUND_GC_REFS_SOFT;
            count &= ~SPACEBOUND_GC_REFS_SOFT;
            if (sb_gc_updating || (soft && (sb_gc_young || !atomic_load(&sb_gc_clearing_soft)))) {
                count += 2; // the referent, too, can have moved
            } else {
                pthread_mutex_lock(&met_references_mu);
                reference_list_push(&met_references, obj);
                pthread_mutex_unlock(&met_references_mu);
                // Marking skips these; an old reference's can point to a new
                // object. Only the serial root and card scans remember.
                sb_gc_remember((char *)obj + refs[count + 1]);
                sb_gc_remember((char *)obj + refs[count + 2]);
            }
        }
        for (int32_t i = 1; i <= count; i++) {
            char *slot = (char *)obj + refs[i];
            if (slot + sizeof(void *) <= end) {
                sb_gc_visit(slot);
            }
        }
        return;
    }
    sb_gc_scan_words(cls, (char *)obj + sizeof(void *), end);
}

static void sb_gc_scan_part(void *obj, size_t cell, const char *from, const char *to) {
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (cls && cls->gc_refs) {
        sb_gc_scan_object(obj, cell);
        return;
    }
    // An array can be much larger than the part that changed.
    const char *first = (char *)obj + sizeof(void *);
    const char *end = (char *)obj + cell;
    sb_gc_scan_words(cls, from > first ? from : first, to < end ? to : end);
}

static const char *sb_gc_name(void *obj) {
    sb_gc_chunk_t *c = sb_gc_chunk_of((uintptr_t)obj);
    if (!c || c->kind == SB_GC_REFS) {
        return "a buffer";
    }
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    return cls && cls->name ? cls->name : "an object";
}

static void library_visit_references(void); // in sb_library.h

static void sb_gc_mark_roots(void) {
    sb_forget_text_places();
    mark_registration_roots();
    for (static_roots_t *e = static_roots; e; e = e->next) {
        for (int i = 0; i < e->count; i++) {
            sb_gc_visit(e->fields[i]);
        }
    }
    for (immortal_t *n = atomic_load(&immortals); n; n = n->next) {
        sb_gc_mark_range(n->data, (char *)n->data + n->size);
    }
    for (enum_binding_t *b = enum_bindings; b; b = b->next) {
        sb_gc_mark((uintptr_t)b->cached);
    }
    _Atomic(reflect_memo_t *) *memos = __atomic_load_n(&reflect_memos, __ATOMIC_ACQUIRE);
    if (sb_gc_young_tables()) {
        for (reflect_memo_t *entry = atomic_load(&young_memos); entry; entry = entry->young_next) {
            sb_gc_visit(&entry->value);
        }
    } else if (memos) { // made on the first memo
        for (int i = 0; i < REFLECT_MEMOS; i++) {
            for (reflect_memo_t *entry = atomic_load(&memos[i]); entry; entry = entry->next) {
                sb_gc_visit(&entry->value);
            }
        }
    }
    for (size_t i = 0; i < kept_count; i++) {
        sb_gc_mark((uintptr_t)kept_strings[i]);
    }
    for (int i = 0; i < sysprop_count; i++) {
        sb_gc_mark((uintptr_t)sysprop_entries[i].key);
        sb_gc_mark((uintptr_t)sysprop_entries[i].value);
    }
    sb_gc_mark((uintptr_t)properties);
    sb_gc_mark((uintptr_t)atomic_load(&spacebound_system_out_now));
    sb_gc_mark((uintptr_t)atomic_load(&spacebound_system_err_now));
    for (shutdown_hook_t *hook = shutdown_hooks; hook; hook = hook->next) {
        sb_gc_mark((uintptr_t)hook->thread);
    }
    for (int i = 0; i < SYSTEM_HOOKS; i++) {
        sb_gc_mark((uintptr_t)atomic_load(&system_hooks[i]));
    }
    for (size_t i = 0; i < finalizer_count; i++) {
        if (finalizer_entries[i].ready) {
            sb_gc_mark((uintptr_t)finalizer_entries[i].obj);
        }
    }
    sb_gc_mark_range(&spacebound_main_thread, &spacebound_main_thread + 1);
    sb_gc_mark((uintptr_t)atomic_load(&main_group));
    sb_gc_mark_range(class_loaders, (char *)class_loaders + sizeof(class_loaders));
    sb_gc_mark((uintptr_t)atomic_load(&default_handler));
    sb_gc_mark((uintptr_t)atomic_load(&exit_action));
    // An owned or contended monitor keeps its object, so that the exit
    // finds the same monitor again.
    int young_monitors = sb_gc_young_tables();
    for (size_t k = 0; k < MONITOR_SEGMENTS; k++) {
        monitor_segment_t *segment = &monitor_segments[k];
        if (young_monitors) {
            for (monitor_node_t *n = segment->young; n; n = n->young_next) {
                if (atomic_load(&n->owner) || n->users > 0) {
                    sb_gc_mark((uintptr_t)n->obj);
                }
            }
            continue;
        }
        for (size_t i = 0; i < segment->buckets; i++) {
            for (monitor_node_t *n = segment->table[i]; n; n = n->next) {
                if (atomic_load(&n->owner) || n->users > 0) {
                    sb_gc_mark((uintptr_t)n->obj);
                }
            }
        }
    }
    library_visit_references();
}

static void visit_exception_record(exception_record_t *n) {
    sb_gc_visit(&n->message);
    sb_gc_visit(&n->cause);
    for (size_t i = 0; i < n->suppressed_count; i++) {
        sb_gc_visit(&n->suppressed[i]);
    }
}

// Whether the collector looks at young_records only.
static int young_records_only(void) {
    return sb_gc_young_tables();
}

// The tables of exceptions and monitors find an object by its address. A
// young collection moves no old object.
static void sb_gc_pin_keys(void) {
    if (young_records_only()) {
        for (exception_record_t *n = young_records; n; n = n->young_next) {
            sb_gc_pin(n->obj);
        }
    } else {
        for (size_t i = 0; i < exception_buckets; i++) {
            for (exception_record_t *n = exception_records[i]; n; n = n->next) {
                sb_gc_pin(n->obj);
            }
        }
    }
    int young_monitors = sb_gc_young_tables();
    for (size_t k = 0; k < MONITOR_SEGMENTS; k++) {
        monitor_segment_t *segment = &monitor_segments[k];
        if (young_monitors) {
            for (monitor_node_t *n = segment->young; n; n = n->young_next) {
                sb_gc_pin(n->obj);
            }
            continue;
        }
        for (size_t i = 0; i < segment->buckets; i++) {
            for (monitor_node_t *n = segment->table[i]; n; n = n->next) {
                sb_gc_pin(n->obj);
            }
        }
    }
}

static void sb_gc_forget_young(void) {
    young_records = NULL;
    for (size_t k = 0; k < MONITOR_SEGMENTS; k++) {
        monitor_segments[k].young = NULL;
    }
    young_interned = NULL;
    atomic_store(&young_memos, NULL);
}

static void sb_gc_visit_weak(void) {
    if (young_records_only()) {
        for (exception_record_t *n = young_records; n; n = n->young_next) {
            visit_exception_record(n);
        }
    } else {
        for (size_t i = 0; i < exception_buckets; i++) {
            for (exception_record_t *n = exception_records[i]; n; n = n->next) {
                visit_exception_record(n);
            }
        }
    }
    for (size_t i = 0; i < cleared_references.count; i++) {
        sb_gc_visit(&cleared_references.items[i]);
    }
    if (sb_gc_young_tables()) {
        for (intern_t *e = young_interned; e; e = e->young_next) {
            sb_gc_visit(&e->s);
        }
    } else {
        for (size_t i = 0; i < interned.size; i++) {
            for (intern_t *e = interned.buckets[i]; e; e = e->next) {
                sb_gc_visit(&e->s);
            }
        }
    }
    for (size_t i = 0; i < finalizer_count; i++) {
        if (finalizer_entries[i].obj && sb_gc_is_live(finalizer_entries[i].obj)) {
            sb_gc_visit(&finalizer_entries[i].obj);
        }
    }
}

static int sb_gc_mark_weak(void) {
    int any = 0;
    // A queue that is still in use will hand out its cleared references.
    for (size_t i = 0; i < cleared_references.count; i++) {
        void *ref = cleared_references.items[i];
        if (!sb_gc_is_live(ref) && sb_gc_is_live(*weak_field(ref, WEAK_QUEUE))) {
            sb_gc_mark((uintptr_t)ref);
            any = 1;
        }
    }
    if (young_records_only()) {
        for (exception_record_t *n = young_records; n; n = n->young_next) {
            if (!n->marked && sb_gc_is_live(n->obj)) {
                n->marked = 1;
                any = 1;
                visit_exception_record(n);
            }
        }
        return any;
    }
    for (size_t i = 0; i < exception_buckets; i++) {
        for (exception_record_t *n = exception_records[i]; n; n = n->next) {
            if (n->marked || !sb_gc_is_live(n->obj)) {
                continue;
            }
            n->marked = 1;
            any = 1;
            visit_exception_record(n);
        }
    }
    return any;
}

static int is_phantom_reference(void *ref) {
    for (spacebound_class_t *cls = *(spacebound_class_t **)ref; cls; cls = cls->super) {
        if (strcmp(cls->name, "java/lang/ref/PhantomReference") == 0) {
            return 1;
        }
    }
    return 0;
}

// Clears a met reference whose referent nothing marked, and hands it to its
// queue.
static void clear_if_unreachable(void *ref) {
    void **referent = weak_field(ref, WEAK_REFERENT);
    if (!*referent || sb_gc_is_live(*referent)) {
        return;
    }
    *referent = NULL;
    // ReferenceQueue$Null stands for "no queue" and "already enqueued".
    void *queue = *weak_field(ref, WEAK_QUEUE);
    if (queue && strcmp((*(spacebound_class_t **)queue)->name, "java/lang/ref/ReferenceQueue$Null") != 0) {
        reference_list_push(&cleared_references, ref);
    }
}

static void sb_gc_clear_references(void) {
    size_t kept = 0;
    for (size_t i = 0; i < cleared_references.count; i++) {
        void *ref = cleared_references.items[i];
        if (sb_gc_is_live(ref)) {
            cleared_references.items[kept++] = ref;
        }
    }
    cleared_references.count = kept;
    for (size_t i = 0; i < met_references.count; i++) {
        clear_if_unreachable(met_references.items[i]);
    }
    met_references.count = 0;
    atomic_store(&cleared_count, cleared_references.count);
    // Full already is as good as another byte.
    if ((cleared_references.count > 0 || finalizer_ready_new)
        && cleared_pipe[1] >= 0 && write(cleared_pipe[1], "", 1) < 0) {
        errno = 0;
    }
    finalizer_ready_new = 0;
}

static void sb_gc_clear_weak(void) {
    // As on the JVM, soft and weak references to an object that only its
    // finalizer will see again are cleared before that keeps it alive. Phantom
    // references wait until it is dead for good.
    for (size_t i = 0; i < finalizer_count; i++) {
        if (!finalizer_entries[i].ready && !sb_gc_is_live(finalizer_entries[i].obj)) {
            for (size_t k = 0; k < met_references.count; k++) {
                if (!is_phantom_reference(met_references.items[k])) {
                    clear_if_unreachable(met_references.items[k]);
                }
            }
            break;
        }
    }
    for (size_t i = 0; i < finalizer_count; i++) {
        if (finalizer_entries[i].ready) {
            continue;
        }
        if (!sb_gc_is_live(finalizer_entries[i].obj)) {
            finalizer_entries[i].ready = 1;
            sb_gc_mark((uintptr_t)finalizer_entries[i].obj);
            finalizer_ready_new = 1;
        }
    }
    if (finalizer_ready_new) {
        do {
            sb_gc_drain();
        } while (sb_gc_mark_weak());
    }
    sb_gc_clear_references();
    // A young collection drops entries from the lists of new ones too, as
    // the lists are walked again when objects move.
    if (young_records_only()) {
        for (exception_record_t **young = &young_records; *young;) {
            exception_record_t *n = *young;
            if (n->marked) {
                n->marked = 0;
                young = &n->young_next;
                continue;
            }
            *young = n->young_next;
            exception_record_t **link = &exception_records[address_hash(n->obj) & (exception_buckets - 1)];
            while (*link != n) {
                link = &(*link)->next;
            }
            *link = n->next;
            exception_count--;
            free(n->trace);
            free(n->suppressed);
            free(n);
        }
        // The check of SPACEBOUND_GC_VERIFY marked old records as well.
        for (size_t i = 0; sb_gc_verify && i < exception_buckets; i++) {
            for (exception_record_t *n = exception_records[i]; n; n = n->next) {
                n->marked = 0;
            }
        }
    } else {
        for (size_t i = 0; i < exception_buckets; i++) {
            exception_record_t **link = &exception_records[i];
            while (*link) {
                exception_record_t *n = *link;
                if (n->marked) {
                    n->marked = 0;
                    link = &n->next;
                    continue;
                }
                *link = n->next;
                exception_count--;
                free(n->trace);
                free(n->suppressed);
                free(n);
            }
        }
    }
    if (sb_gc_young_tables()) {
        for (intern_t **young = &young_interned; *young;) {
            intern_t *e = *young;
            if (sb_gc_is_live(e->s)) {
                young = &e->young_next;
                continue;
            }
            *young = e->young_next;
            intern_t **link = &interned.buckets[e->hash & (interned.size - 1)];
            while (*link != e) {
                link = &(*link)->next;
            }
            *link = e->next;
            interned.count--;
            free(e);
        }
    } else {
        for (size_t i = 0; i < interned.size; i++) {
            intern_t **link = &interned.buckets[i];
            while (*link) {
                intern_t *e = *link;
                if (sb_gc_is_live(e->s)) {
                    link = &e->next;
                    continue;
                }
                *link = e->next;
                interned.count--;
                free(e);
            }
        }
    }
    // A young collection frees only new nodes; their objects are the only
    // ones that can be dead. A full one also forgets the young lists below.
    int young_monitors = sb_gc_young_tables();
    for (size_t k = 0; k < MONITOR_SEGMENTS; k++) {
        monitor_segment_t *segment = &monitor_segments[k];
        if (young_monitors) {
            for (monitor_node_t **young = &segment->young; *young;) {
                monitor_node_t *n = *young;
                if (sb_gc_is_live(n->obj)) {
                    young = &n->young_next;
                    continue;
                }
                *young = n->young_next;
                monitor_node_t **link = &segment->table[address_hash(n->obj) & (segment->buckets - 1)];
                while (*link != n) {
                    link = &(*link)->next;
                }
                *link = n->next;
                segment->count--;
                pthread_mutex_destroy(&n->mu);
                pthread_cond_destroy(&n->entry);
                free(n);
            }
            continue;
        }
        for (size_t i = 0; i < segment->buckets; i++) {
            monitor_node_t **link = &segment->table[i];
            while (*link) {
                monitor_node_t *n = *link;
                if (sb_gc_is_live(n->obj)) {
                    link = &n->next;
                    continue;
                }
                *link = n->next;
                segment->count--;
                pthread_mutex_destroy(&n->mu);
                pthread_cond_destroy(&n->entry);
                free(n);
            }
        }
    }
}

static void sb_gc_release(void *obj) {
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (is_proxy_class(cls)) {
        spacebound_dynamic_proxy_t *p = obj;
        if (p->native_release && p->native_context) {
            p->native_release(p->native_context);
        }
        return;
    }
    if (is_thread_class(cls)) {
        spacebound_thread_obj_t *t = obj;
        if (t->started && !t->joined) {
            pthread_detach(t->pthread);
        }
        pthread_mutex_destroy(&t->sleep_mu);
        pthread_cond_destroy(&t->sleep_cond);
        free((void *)t->name);
    } else if (cls == &spacebound_ServerSocket_class || cls == &spacebound_Socket_class) {
        spacebound_socket_close(obj);
    }
}

void *spacebound_double_to_hex(int64_t bits) {
    double value = 0;
    memcpy(&value, &bits, sizeof(value));
    const char *sign = bits < 0 ? "-" : "";
    char text[40];
    uint64_t mantissa = (uint64_t)bits & 0xFFFFFFFFFFFFFULL;
    int exponent = (int)((uint64_t)bits >> 52) & 0x7FF;
    if (value != value) {
        snprintf(text, sizeof(text), "NaN");
    } else if (exponent == 0x7FF) {
        snprintf(text, sizeof(text), "%sInfinity", sign);
    } else if (exponent == 0 && mantissa == 0) {
        snprintf(text, sizeof(text), "%s0x0.0p0", sign);
    } else {
        char digits[14];
        snprintf(digits, sizeof(digits), "%013llx", (unsigned long long)mantissa);
        for (int i = 12; i > 0 && digits[i] == '0'; i--) {
            digits[i] = 0;
        }
        snprintf(text, sizeof(text), "%s0x%d.%sp%d", sign, exponent != 0, digits,
            exponent == 0 ? -1022 : exponent - 1023);
    }
    return sb_new_text(text, (int)strlen(text));
}


// ---------------------------------------------------------------------------
// java.lang.reflect.Parameter, and calls that name a supertype of the
// reflection objects: Executable, Member and AnnotatedElement.
// ---------------------------------------------------------------------------

typedef struct {
    spacebound_class_t *cls;
    void *executable;
    int32_t index;
} spacebound_parameter_t;

int spacebound_proxy_is_class(void *token) {
    if (!token) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return is_proxy_class(token);
}

static int executable_is_method(void *executable) {
    return *(spacebound_class_t **)executable == &spacebound_Method_class;
}

void *spacebound_executable_parameter_types(void *executable) {
    return executable_is_method(executable)
        ? spacebound_method_get_parameter_types(executable) : spacebound_ctor_get_parameter_types(executable);
}

int spacebound_executable_parameter_count(void *executable) {
    return executable_is_method(executable)
        ? spacebound_method_get_parameter_count(executable) : spacebound_ctor_get_parameter_count(executable);
}

void *spacebound_executable_exception_types(void *executable) {
    return executable_is_method(executable)
        ? spacebound_method_get_exception_types(executable) : spacebound_ctor_get_exception_types(executable);
}

int spacebound_executable_is_varargs(void *executable) {
    executable_view_t view;
    return executable_view(executable, &view) && (view.modifiers & 0x0080) != 0;
}

// The MethodRepository or ConstructorRepository of a method or constructor
// with a generic signature, else NULL. Also NULL if an exception is pending.
static void *executable_generics(void *executable, const char *what) {
    executable_view_t view;
    if (!executable_view(executable, &view) || !view.signature) {
        return NULL;
    }
    int kind = view.name ? MEMO_METHOD : MEMO_CONSTRUCTOR;
    int index = view.name ? ((spacebound_method_obj_t *)executable)->index : ((spacebound_ctor_obj_t *)executable)->index;
    void *known = reflect_memo(view.declaring, kind, index);
    if (known) {
        return known;
    }
    require_generics(what);
    void *scope = view.name ? generics->method_scope(executable) : generics->constructor_scope(executable);
    void *factory = spacebound_pending ? NULL : generics->factory(executable, scope);
    if (spacebound_pending) {
        return NULL;
    }
    void *signature = signature_string(view.signature);
    void *info = view.name ? generics->method_info(signature, factory) : generics->constructor_info(signature, factory);
    return spacebound_pending ? NULL : keep_reflect_memo(view.declaring, kind, index, info);
}

void *spacebound_executable_type_parameters(void *executable) {
    static const char what[] = "java/lang/reflect/Executable.getTypeParameters";
    void *info = executable_generics(executable, what);
    if (spacebound_pending) {
        return NULL;
    }
    return info ? generics->type_parameters(info) : no_type_parameters(what);
}

// Without a Signature attribute the generic types are the plain ones. The
// attribute leaves out parameters that the compiler added, as the ones of the
// constructor of an enum.
void *spacebound_executable_generic_parameter_types(void *executable) {
    void *info = executable_generics(executable, "java/lang/reflect/Executable.getGenericParameterTypes");
    void *types = info && !spacebound_pending ? generics->parameter_types(info) : NULL;
    if (spacebound_pending) {
        return NULL;
    }
    return types ? types : spacebound_executable_parameter_types(executable);
}

void *spacebound_executable_generic_exception_types(void *executable) {
    void *info = executable_generics(executable, "java/lang/reflect/Executable.getGenericExceptionTypes");
    void *types = info && !spacebound_pending ? generics->exception_types(info) : NULL;
    if (spacebound_pending) {
        return NULL;
    }
    return types && ((array_header_t *)types)->length > 0 ? types : spacebound_executable_exception_types(executable);
}

void *spacebound_method_generic_return_type(void *method) {
    if (!reflect_method_checked(method)) {
        return NULL;
    }
    void *info = executable_generics(method, "java/lang/reflect/Method.getGenericReturnType");
    if (spacebound_pending) {
        return NULL;
    }
    return info ? generics->return_type(info) : spacebound_method_get_return_type(method);
}

void *spacebound_field_generic_type(void *field) {
    spacebound_field_obj_t *f = field;
    if (!f->signature) {
        return spacebound_field_get_type(field);
    }
    require_generics("java/lang/reflect/Field.getGenericType");
    void *info = reflect_memo(f->declaring, MEMO_FIELD, f->index);
    if (!info) {
        void *scope = generics->class_scope(f->declaring);
        void *factory = spacebound_pending ? NULL : generics->factory(f->declaring, scope);
        info = spacebound_pending ? NULL : generics->field_info(signature_string(f->signature), factory);
        info = spacebound_pending ? NULL : keep_reflect_memo(f->declaring, MEMO_FIELD, f->index, info);
    }
    return spacebound_pending ? NULL : generics->field_type(info);
}

// For a call through GenericDeclaration.
void *spacebound_declaration_type_parameters(void *declaration) {
    return *(spacebound_class_t **)declaration == &spacebound_Class_class
        ? spacebound_class_get_type_parameters(declaration) : spacebound_executable_type_parameters(declaration);
}

void *spacebound_executable_parameters(void *executable) {
    int count = spacebound_executable_parameter_count(executable);
    void *array = spacebound_new_objarray(&spacebound_Parameter_class, count);
    if (spacebound_pending) {
        return NULL;
    }
    void **elements = (void **)((uint8_t *)array + sizeof(array_header_t));
    for (int i = 0; i < count; i++) {
        spacebound_parameter_t *parameter = alloc_struct(sizeof(spacebound_parameter_t));
        parameter->cls = &spacebound_Parameter_class;
        parameter->executable = executable;
        parameter->index = i;
        elements[i] = parameter;
    }
    return array;
}

// The name under which the annotation table lists a parameter's rows (see
// reflectAnnotationRows).
static void parameter_row_name(const executable_view_t *view, int index, char *out, size_t size) {
    snprintf(out, size, "%d %s", index, view->name ? view->name : "<init>");
}

static void *parameter_annotations(void *executable, int index) {
    executable_view_t view;
    if (!executable_view(executable, &view)) {
        return NULL;
    }
    char row[1024];
    parameter_row_name(&view, index, row, sizeof(row));
    return annotation_get_all(view.declaring, 'P', row, view.descriptor);
}

void *spacebound_executable_parameter_annotations(void *executable) {
    int count = spacebound_executable_parameter_count(executable);
    void *array = spacebound_new_objarray(
        spacebound_reflect_token_for_slot("[Ljava/lang/annotation/Annotation;"), count);
    void **elements = (void **)((uint8_t *)array + sizeof(array_header_t));
    for (int i = 0; i < count && !spacebound_pending; i++) {
        elements[i] = parameter_annotations(executable, i);
    }
    return spacebound_pending ? NULL : array;
}

void *spacebound_parameter_executable(void *parameter) {
    return ((spacebound_parameter_t *)parameter)->executable;
}

void *spacebound_parameter_type(void *parameter) {
    spacebound_parameter_t *p = parameter;
    void *types = spacebound_executable_parameter_types(p->executable);
    return spacebound_pending ? NULL : objarray_get(types, p->index);
}

static int signature_index(spacebound_parameter_t *p, int listed);

void *spacebound_parameter_generic_type(void *parameter) {
    spacebound_parameter_t *p = parameter;
    void *types = spacebound_executable_generic_parameter_types(p->executable);
    if (spacebound_pending) {
        return NULL;
    }
    int at = signature_index(p, ((array_header_t *)types)->length);
    return at < 0 ? spacebound_parameter_type(parameter) : objarray_get(types, at);
}

// The MethodParameters entry, which only classes compiled with `-parameters`
// and a few synthetic parameters have.
static spacebound_reflect_anno_entry_t *parameter_entry(spacebound_parameter_t *p) {
    executable_view_t view;
    if (!executable_view(p->executable, &view)) {
        return NULL;
    }
    reflect_reg_t *r = bundle_of(view.declaring);
    if (!r) {
        return NULL;
    }
    char name[1024];
    parameter_row_name(&view, p->index, name, sizeof(name));
    for (int i = 0; i < r->bundle.nannos; i++) {
        spacebound_reflect_anno_entry_t *row = &r->bundle.annos[i];
        if (row->target == 'N' && strcmp(row->name, name) == 0 && strcmp(row->descriptor, view.descriptor) == 0) {
            return row;
        }
    }
    return NULL;
}

int spacebound_parameter_has_name(void *parameter) {
    spacebound_reflect_anno_entry_t *row = parameter_entry(parameter);
    return row && row->anno_type[0];
}

void *spacebound_parameter_name(void *parameter) {
    spacebound_reflect_anno_entry_t *row = parameter_entry(parameter);
    if (row && row->anno_type[0]) {
        return spacebound_new_string(row->anno_type, (int)strlen(row->anno_type));
    }
    char name[24];
    int n = snprintf(name, sizeof(name), "arg%d", ((spacebound_parameter_t *)parameter)->index);
    return spacebound_new_string(name, n);
}

int spacebound_parameter_modifiers(void *parameter) {
    spacebound_reflect_anno_entry_t *row = parameter_entry(parameter);
    return row ? (int)row->members[0].ivalue : 0;
}

int spacebound_parameter_is_implicit(void *parameter) {
    return (spacebound_parameter_modifiers(parameter) & 0x8000) != 0;
}

int spacebound_parameter_is_synthetic(void *parameter) {
    return (spacebound_parameter_modifiers(parameter) & 0x1000) != 0;
}

int spacebound_parameter_is_varargs(void *parameter) {
    spacebound_parameter_t *p = parameter;
    return spacebound_executable_is_varargs(p->executable)
        && p->index == spacebound_executable_parameter_count(p->executable) - 1;
}

// The place of a parameter among the `listed` ones of the signature, or -1. A
// signature leaves out parameters that the compiler added. Only the
// MethodParameters attribute tells which these are.
static int signature_index(spacebound_parameter_t *p, int listed) {
    if (listed == spacebound_executable_parameter_count(p->executable)) {
        return p->index;
    }
    int at = 0;
    spacebound_parameter_t other = *p;
    for (other.index = 0; other.index <= p->index; other.index++) {
        spacebound_reflect_anno_entry_t *row = parameter_entry(&other);
        int is_added = row && (row->members[0].ivalue & 0x9000) != 0;
        if (other.index == p->index) {
            return !row || is_added || at >= listed ? -1 : at;
        }
        at += !is_added;
    }
    return -1;
}

// Writes the Java name of the type that starts a signature or a descriptor,
// and returns the end of the type there.
static const char *write_signature_type(const char *text, FILE *out) {
    static const char kinds[] = "BCDFIJSVZ";
    static const char *const names[] = {"byte", "char", "double", "float", "int", "long", "short", "void", "boolean"};
    const char *kind = strchr(kinds, *text);
    if (*text && kind) {
        fputs(names[kind - kinds], out);
        return text + 1;
    }
    switch (*text) {
    case '[':
        text = write_signature_type(text + 1, out);
        fputs("[]", out);
        return text;
    case 'T':
        for (text++; *text && *text != ';'; text++) {
            fputc(*text, out);
        }
        return *text ? text + 1 : text;
    case '*':
        fputc('?', out);
        return text + 1;
    case '+':
    case '-':
        fputs(*text == '+' ? "? extends " : "? super ", out);
        return write_signature_type(text + 1, out);
    case 'L':
        for (text++; *text && *text != ';';) {
            if (*text == '<') {
                const char *before = "<";
                for (text++; *text && *text != '>';) {
                    fputs(before, out);
                    text = write_signature_type(text, out);
                    before = ", ";
                }
                fputc('>', out);
                text += *text == '>';
            } else {
                // A dot is before a class nested in a generic one.
                fputc(*text == '/' ? '.' : *text == '.' ? '$' : *text, out);
                text++;
            }
        }
        return *text ? text + 1 : text;
    default:
        return text + strlen(text);
    }
}

static void *signature_type_name(const char *signature) {
    char *text = NULL;
    size_t length = 0;
    FILE *out = open_memstream(&text, &length);
    if (out) {
        write_signature_type(signature, out);
    }
    if (!out || fclose(out) != 0) {
        free(text);
        spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL);
        return NULL;
    }
    void *name = spacebound_new_string(text, (int)length);
    free(text);
    return name;
}

// Where a type that starts here ends.
static const char *skip_signature_type(const char *text) {
    while (*text == '[') {
        text++;
    }
    return *text == 'L' || *text == 'T' ? signature_type_end(text) : *text ? text + 1 : text;
}

// The signature of the type of a parameter, or NULL without one. The
// signature leaves out parameters that the compiler added.
static const char *parameter_signature(const executable_view_t *view, spacebound_parameter_t *p) {
    const char *text = view->signature;
    if (!text) {
        return NULL;
    }
    if (*text == '<') {
        int depth = 0;
        do {
            depth += *text == '<' ? 1 : *text == '>' ? -1 : 0;
            text++;
        } while (*text && depth > 0);
    }
    text += *text == '(';
    int listed = 0;
    for (const char *each = text; *each && *each != ')'; each = skip_signature_type(each)) {
        listed++;
    }
    int index = signature_index(p, listed);
    for (int i = 0; i < index; i++) {
        text = skip_signature_type(text);
    }
    return index < 0 ? NULL : text;
}

static void *parameter_to_string(void *parameter) {
    spacebound_parameter_t *p = parameter;
    executable_view_t view;
    executable_view(p->executable, &view);
    const char *signature = parameter_signature(&view, p);
    void *type = signature ? signature_type_name(signature)
                           : spacebound_class_get_type_name(spacebound_parameter_type(parameter));
    void *name = spacebound_parameter_name(parameter);
    if (spacebound_pending) {
        return NULL;
    }
    void *sb = spacebound_sb_new();
    int modifiers = spacebound_parameter_modifiers(parameter);
    if (modifiers & 0x0010) {
        spacebound_sb_append_string(sb, LITERAL("final "));
    } else if (modifiers && atoi(java_release.version) < 27) {
        // Java has no word for a parameter that the compiler added. Before 27,
        // the JDK leaves the space that would follow one.
        spacebound_sb_append_string(sb, LITERAL(" "));
    }
    if (spacebound_parameter_is_varargs(parameter)) {
        type = spacebound_string_substring(type, 0, spacebound_string_length(type) - 2);
        spacebound_sb_append_string(sb, type);
        spacebound_sb_append_string(sb, LITERAL("..."));
    } else {
        spacebound_sb_append_string(sb, type);
    }
    spacebound_sb_append_string(sb, LITERAL(" "));
    spacebound_sb_append_string(sb, name);
    return spacebound_sb_tostring(sb);
}

static void *field_to_string(spacebound_field_obj_t *f) {
    static const struct {
        int flag;
        const char *word;
    } words[] = {
        {0x0001, "public "}, {0x0004, "protected "}, {0x0002, "private "}, {0x0008, "static "},
        {0x0010, "final "}, {0x0080, "transient "}, {0x0040, "volatile "},
    };
    char *type = name_scratch();
    char *owner = name_scratch();
    char *text = NULL;
    size_t length = 0;
    void *made = NULL;
    if (slot_type_name(f->descriptor, type, SB_TYPE_NAME_MAX) < 0
        || write_type_name(f->declaring->name, owner, SB_TYPE_NAME_MAX) < 0) {
        spacebound_throw_builtin("java/lang/InternalError", "bad field descriptor");
    } else {
        FILE *out = open_memstream(&text, &length);
        if (!out) {
            spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL);
        } else {
            for (size_t i = 0; i < sizeof(words) / sizeof(words[0]); i++) {
                if (f->modifiers & words[i].flag) {
                    fputs(words[i].word, out);
                }
            }
            fprintf(out, "%s %s.%s", type, owner, f->name);
            fclose(out);
            made = sb_new_text(text, (int)length);
        }
    }
    free(text);
    free(type);
    free(owner);
    return made;
}

void *spacebound_member_to_string(void *member) {
    spacebound_class_t *cls = *(spacebound_class_t **)member;
    if (cls == &spacebound_Field_class) {
        return field_to_string(member);
    }
    return cls == &spacebound_Parameter_class ? parameter_to_string(member) : executable_to_string(member);
}

int spacebound_member_equals(void *member, void *other) {
    if (member == other) {
        return 1;
    }
    spacebound_class_t *cls = *(spacebound_class_t **)member;
    if (!other || *(spacebound_class_t **)other != cls) {
        return 0;
    }
    if (cls == &spacebound_Method_class) {
        return spacebound_method_equals(member, other);
    }
    if (cls == &spacebound_Constructor_class) {
        spacebound_ctor_obj_t *a = member;
        spacebound_ctor_obj_t *b = other;
        return a->declaring == b->declaring && a->index == b->index;
    }
    if (cls == &spacebound_Field_class) {
        spacebound_field_obj_t *a = member;
        spacebound_field_obj_t *b = other;
        return a->declaring == b->declaring && a->index == b->index;
    }
    spacebound_parameter_t *a = member;
    spacebound_parameter_t *b = other;
    return a->index == b->index && spacebound_member_equals(a->executable, b->executable);
}

static int text_hash(void *string) {
    return string ? spacebound_string_hash(string) : 0;
}

// The values the JDK computes, so that iteration over a hash map of members
// has its order.
int spacebound_member_hash(void *member) {
    spacebound_class_t *cls = *(spacebound_class_t **)member;
    if (cls == &spacebound_Parameter_class) {
        spacebound_parameter_t *p = member;
        return spacebound_member_hash(p->executable) ^ p->index;
    }
    if (cls == &spacebound_Field_class) {
        spacebound_field_obj_t *f = member;
        return text_hash(spacebound_class_get_name(f->declaring)) ^ text_hash(spacebound_field_get_name(member));
    }
    executable_view_t view;
    if (!executable_view(member, &view)) {
        return 0;
    }
    int hash = text_hash(spacebound_class_get_name(view.declaring));
    return view.name ? hash ^ text_hash(spacebound_method_get_name(member)) : hash;
}

void *spacebound_member_name(void *member) {
    spacebound_class_t *cls = *(spacebound_class_t **)member;
    if (cls == &spacebound_Method_class) {
        return spacebound_method_get_name(member);
    }
    if (cls == &spacebound_Constructor_class) {
        return spacebound_ctor_get_name(member);
    }
    if (cls == &spacebound_Field_class) {
        return spacebound_field_get_name(member);
    }
    spacebound_trap_builtin_call(member, "getName");
    return NULL;
}

void *spacebound_member_declaring_class(void *member) {
    spacebound_class_t *cls = *(spacebound_class_t **)member;
    if (cls == &spacebound_Method_class) {
        return spacebound_method_get_declaring_class(member);
    }
    if (cls == &spacebound_Constructor_class) {
        return spacebound_ctor_get_declaring_class(member);
    }
    if (cls == &spacebound_Field_class) {
        return spacebound_field_get_declaring_class(member);
    }
    spacebound_trap_builtin_call(member, "getDeclaringClass");
    return NULL;
}

int spacebound_member_modifiers(void *member) {
    spacebound_class_t *cls = *(spacebound_class_t **)member;
    if (cls == &spacebound_Method_class) {
        return spacebound_method_get_modifiers(member);
    }
    if (cls == &spacebound_Constructor_class) {
        return spacebound_ctor_get_modifiers(member);
    }
    if (cls == &spacebound_Field_class) {
        return spacebound_field_get_modifiers(member);
    }
    spacebound_trap_builtin_call(member, "getModifiers");
    return 0;
}

int spacebound_member_is_synthetic(void *member) {
    return (spacebound_member_modifiers(member) & 0x1000) != 0;
}

// Where the annotation table lists the rows of an annotated element.
typedef struct {
    spacebound_class_t *owner;
    uint8_t target;
    const char *name;
    const char *descriptor;
    char parameter[1024];
} annotated_t;

typedef struct {
    spacebound_class_t *cls;
    void *field;
} spacebound_component_t;

static void annotated_element(void *element, const char *method, annotated_t *out) {
    if (!element) {
        out->owner = NULL;
        out->target = 'T';
        out->name = NULL;
        out->descriptor = NULL;
        out->parameter[0] = '\0';
        return;
    }
    spacebound_class_t *cls = *(spacebound_class_t **)element;
    executable_view_t view;
    if (cls == &spacebound_RecordComponent_class) {
        annotated_element(((spacebound_component_t *)element)->field, method, out);
        out->target = 'R';
    } else if (cls == &spacebound_Class_class) {
        out->owner = element;
        out->target = 'C';
        out->name = NULL;
        out->descriptor = NULL;
    } else if (cls == &spacebound_Field_class) {
        spacebound_field_obj_t *f = element;
        out->owner = f->declaring;
        out->target = 'F';
        out->name = f->name;
        out->descriptor = f->descriptor;
    } else if (cls == &spacebound_Method_class || cls == &spacebound_Constructor_class) {
        executable_view(element, &view);
        out->owner = view.declaring;
        out->target = 'M';
        out->name = view.name ? view.name : "<init>";
        out->descriptor = view.descriptor;
    } else if (cls == &spacebound_Parameter_class) {
        spacebound_parameter_t *p = element;
        executable_view(p->executable, &view);
        parameter_row_name(&view, p->index, out->parameter, sizeof(out->parameter));
        out->owner = view.declaring;
        out->target = 'P';
        out->name = out->parameter;
        out->descriptor = view.descriptor;
    } else {
        spacebound_trap_builtin_call(element, method);
    }
}

void *spacebound_element_declared_annotation(void *element, void *type) {
    annotated_t at;
    annotated_element(element, "getAnnotation", &at);
    return at.owner ? annotation_get(at.owner, at.target, at.name, at.descriptor, type) : NULL;
}

void *spacebound_element_declared_annotations(void *element) {
    annotated_t at;
    annotated_element(element, "getAnnotations", &at);
    return at.owner ? annotation_get_all(at.owner, at.target, at.name, at.descriptor)
                    : spacebound_new_objarray(&spacebound_Annotation_class, 0);
}

// Only classes inherit annotations.
void *spacebound_element_annotation(void *element, void *type) {
    return *(spacebound_class_t **)element == &spacebound_Class_class
        ? spacebound_class_get_annotation(element, type) : spacebound_element_declared_annotation(element, type);
}

void *spacebound_element_annotations(void *element) {
    return *(spacebound_class_t **)element == &spacebound_Class_class
        ? spacebound_class_get_annotations(element) : spacebound_element_declared_annotations(element);
}

int spacebound_element_has_annotation(void *element, void *type) {
    if (*(spacebound_class_t **)element == &spacebound_Class_class) {
        return spacebound_class_is_annotation_present(element, type);
    }
    annotated_t at;
    annotated_element(element, "isAnnotationPresent", &at);
    return at.owner ? annotation_find(at.owner, at.target, at.name, at.descriptor, type) != NULL : 0;
}

// The annotations on types that a declaration names, as pairs of a text that
// says where and the annotation.
void *spacebound_element_type_annotations(void *element) {
    annotated_t at;
    annotated_element(element, "getAnnotatedType", &at);
    uint8_t target = at.target == 'R' ? 'U' : 'T';
    const char *name = at.name ? at.name : "";
    reflect_reg_t *r = bundle_of(at.owner);
    int rows = r ? r->bundle.nannos : 0;
    int count = 0;
    void *found = spacebound_new_objarray(&spacebound_Object_class, 0);
    for (int pass = 0; pass < 2; pass++) {
        count = 0;
        for (int i = 0; i < rows; i++) {
            spacebound_reflect_anno_entry_t *row = &r->bundle.annos[i];
            if (row->target != target) {
                continue;
            }
            const char *space = strchr(row->name, ' ');
            if (strcmp(space + 1, name) != 0
                || strcmp(row->descriptor ? row->descriptor : "", at.descriptor ? at.descriptor : "") != 0
                || annotation_visibility(row->anno_type) != 1) {
                continue;
            }
            if (pass) {
                void *where = spacebound_new_string(row->name, (int)(space - row->name));
                ((void **)ARRAY_DATA(found))[count * 2] = where;
                void *annotation = annotations_from_rows(&row, 1);
                if (spacebound_pending) {
                    return NULL;
                }
                ((void **)ARRAY_DATA(found))[count * 2 + 1] = ((void **)ARRAY_DATA(annotation))[0];
            }
            count++;
        }
        if (!pass) {
            if (!count) {
                return found;
            }
            found = spacebound_new_objarray(&spacebound_Object_class, count * 2);
        }
    }
    return found;
}

// ---------------------------------------------------------------------------
// Records. The fields of a record's instances are its components, in order.
// ---------------------------------------------------------------------------

int spacebound_class_is_record(void *token) {
    spacebound_class_t *super = ((spacebound_class_t *)token)->super;
    return super && super->name && strcmp(super->name, "java/lang/Record") == 0;
}

void *spacebound_component_to_string(void *component) {
    spacebound_field_obj_t *field = ((spacebound_component_t *)component)->field;
    void *sb = spacebound_sb_new();
    spacebound_sb_append_string(sb, signature_type_name(field->descriptor));
    spacebound_sb_append_string(sb, spacebound_new_string(" ", 1));
    spacebound_sb_append_string(sb, spacebound_new_string(field->name, (int)strlen(field->name)));
    return spacebound_sb_tostring(sb);
}

void *spacebound_component_signature(void *component) {
    const char *signature = ((spacebound_field_obj_t *)((spacebound_component_t *)component)->field)->signature;
    return signature ? spacebound_new_string(signature, (int)strlen(signature)) : NULL;
}

void *spacebound_class_record_components(void *token) {
    if (!spacebound_class_is_record(token)) {
        return NULL;
    }
    reflect_reg_t *reg = bundle_of(token);
    int count = 0;
    for (int i = 0; reg && i < reg->bundle.nfields; i++) {
        count += !reg->bundle.fields[i].is_static;
    }
    void *array = spacebound_new_objarray(&spacebound_RecordComponent_class, count);
    void **elements = (void **)((uint8_t *)array + sizeof(array_header_t));
    for (int i = 0, at = 0; at < count; i++) {
        if (reg->bundle.fields[i].is_static) {
            continue;
        }
        spacebound_component_t *component = alloc_struct(sizeof(spacebound_component_t));
        component->cls = &spacebound_RecordComponent_class;
        elements[at++] = component;
        component->field = field_from_entry(token, &reg->bundle.fields[i]);
    }
    return array;
}

void *spacebound_component_name(void *component) {
    return spacebound_field_get_name(((spacebound_component_t *)component)->field);
}

void *spacebound_component_type(void *component) {
    return spacebound_field_get_type(((spacebound_component_t *)component)->field);
}

void *spacebound_component_generic_type(void *component) {
    return spacebound_field_generic_type(((spacebound_component_t *)component)->field);
}

void *spacebound_component_record(void *component) {
    return spacebound_field_get_declaring_class(((spacebound_component_t *)component)->field);
}

void *spacebound_component_accessor(void *component) {
    return spacebound_class_get_declared_method(
        spacebound_component_record(component), spacebound_component_name(component), NULL, 0);
}

// ---------------------------------------------------------------------------
// Proxies, and numbers from text.
// ---------------------------------------------------------------------------

// NULL for an annotation; ProxyMethods makes a handler for one.
void *spacebound_proxy_invocation_handler(void *proxy) {
    if (!spacebound_object_is_dynamic_proxy(proxy)) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "not a proxy instance");
        return NULL;
    }
    return ((spacebound_dynamic_proxy_t *)proxy)->handler;
}

void *spacebound_float_valueof_string(void *text) {
    float value = spacebound_float_parse(text);
    int bits;
    memcpy(&bits, &value, sizeof(bits));
    return spacebound_pending ? NULL : spacebound_float_valueof(bits);
}

void *spacebound_double_valueof_string(void *text) {
    double value = spacebound_double_parse(text);
    int64_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return spacebound_pending ? NULL : spacebound_double_valueof(bits);
}

// Constructors of the box classes fill the box that `new` allocated.
// All boxes keep their value at offset 8; Float bits sit in the low half.
void spacebound_box_init_text(void *box, void *text, int kind) {
    if (!box) {
        return;
    }
    void *value = NULL;
    switch (kind) {
    case 0: value = spacebound_byte_of_text(text); break;
    case 1: value = spacebound_short_of_text(text); break;
    case 2: value = spacebound_integer_valueof_str(text); break;
    case 3: value = spacebound_long_valueof_str(text, 10, 0); break;
    case 4: value = spacebound_float_valueof_string(text); break;
    case 5: value = spacebound_double_valueof_string(text); break;
    default: return;
    }
    if (!spacebound_pending && value) {
        ((int64_t *)((uint8_t *)box + 8))[0] = ((int64_t *)((uint8_t *)value + 8))[0];
        sb_publish();
    }
}

void spacebound_box_init_float_double(void *box, long long double_bits) {
    if (!box) {
        return;
    }
    double value;
    memcpy(&value, &double_bits, sizeof(value));
    float narrowed = (float)value;
    int32_t bits;
    memcpy(&bits, &narrowed, sizeof(bits));
    ((int64_t *)((uint8_t *)box + 8))[0] = (int64_t)(int32_t)bits;
    sb_publish();
}

// Milliseconds since the last collection, or since the first question. A
// thread of RMI starts a collection after an hour without one.
long long spacebound_collection_age(void) {
    static size_t seen;
    static struct timespec since;
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (since.tv_sec == 0 || seen != sb_gc_cycles) {
        seen = sb_gc_cycles;
        since = now;
    }
    return (long long)(now.tv_sec - since.tv_sec) * 1000 + (now.tv_nsec - since.tv_nsec) / 1000000;
}

#include "sb_process.h"
#include "sb_system.h"
#include "sb_library.h"

// Runtime.totalMemory and freeMemory. The collector next runs when as much as
// the threshold is in use on top of what it left.
// Memory of direct buffers: a quarter of the machine's, like the JVM. Their
// allocation then collects, and frees the memory of dropped ones.
long long spacebound_max_direct_memory(void) {
    return (long long)sysconf(_SC_PHYS_PAGES) / 4 * sysconf(_SC_PAGESIZE);
}

long long spacebound_heap_used(void) {
    size_t used = sb_gc_live + atomic_load(&sb_gc_since);
    if (sb_gc_max_heap && used > sb_gc_max_heap) {
        used = sb_gc_max_heap;
    }
    return (long long)used;
}

long long spacebound_heap_size(void) {
    size_t since = atomic_load(&sb_gc_since);
    size_t size = sb_gc_live + (since > sb_gc_threshold ? since : sb_gc_threshold);
    if (sb_gc_max_heap && size > sb_gc_max_heap) {
        size = sb_gc_max_heap;
    }
    return (long long)size;
}

long long spacebound_max_heap(void) {
    return sb_gc_max_heap ? (long long)sb_gc_max_heap : (long long)LLONG_MAX;
}

// java.security.Security, for the names of algorithms in a certificate.
void *spacebound_no_providers(void) { return spacebound_new_objarray(&spacebound_Object_class, 0); }

int spacebound_is_normalized(void *text, void *form) {
    (void)text;
    (void)form;
    return 1;
}

void *spacebound_normalized(void *text, void *form) {
    (void)form;
    return text;
}
