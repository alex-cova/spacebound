// Java methods for programs that are not Java. `spacebound swift` makes a C
// function for each exported method, and it is built from the functions here.
// Included at the end of spacebound_runtime.c.
//
// Threads. The runtime didn't start the threads that call these functions. A
// thread joins the runtime at its first call and leaves at its end. The time
// between two calls belongs to the program: the thread counts as stopped then,
// so a collection doesn't wait for it, and its stack isn't read.
//
// Memory. Nothing of the heap leaves it. Texts and byte arrays are copied, so
// the collector can free and move objects as in any other program.
#ifndef SB_LIBRARY_H
#define SB_LIBRARY_H

#ifdef __APPLE__
#define SB_LIBRARY_ON_MAIN_THREAD() (pthread_main_np() == 1)
// Runs `end` before the thread loses its thread-local variables, which a
// destructor of pthread_key_create does not do here. Clang calls it for the
// destructors of thread_local variables in C++.
extern void _tlv_atexit(void (*end)(void *), void *argument);
#else
#include <sys/syscall.h>
#define SB_LIBRARY_ON_MAIN_THREAD() ((pid_t)syscall(SYS_gettid) == getpid())
#endif

// In place of spacebound_gc_start, on the thread that calls first. The program
// may have its own way with SIGPIPE.
void spacebound_library_start(void) {
    struct sigaction pipes;
    int known = sigaction(SIGPIPE, NULL, &pipes) == 0;
    spacebound_gc_start();
    if (known && ((pipes.sa_flags & SA_SIGINFO) || pipes.sa_handler != SIG_DFL)) {
        sigaction(SIGPIPE, &pipes, NULL);
    }
}

// The runtime is set up. No thread is the main one of a library: the thread
// here joins like all others, with a Thread object of its own.
void spacebound_library_started(void) {
    count_thread(0, -1);
    spacebound_main_thread.finished = 1;
    sb_gc_remove_thread(sb_gc_self);
    // A thread that is alone allocates without the lock of the heap. Only it
    // can start a second one, except here.
    atomic_fetch_add(&sb_gc_multi, 1);
}

// Between two calls, the thread is stopped and nothing on its stack counts.
static void library_set_frame(sb_gc_thread_t *gc, void *frame) {
    pthread_mutex_lock(&sb_gc_world_mu);
    if (frame) {
        sb_gc_wait_for_world();
    }
    gc->stack_base = frame;
    // A trace ends here too: the functions of the program further out may keep
    // something else than their frame in the register for it.
    stack_base = frame;
    sb_gc_set_stopped(gc, frame == NULL);
    pthread_mutex_unlock(&sb_gc_world_mu);
}

static void library_end_thread(void *unused) {
    (void)unused;
    if (!sb_gc_self) {
        return;
    }
    library_set_frame(sb_gc_self, __builtin_frame_address(0));
    leave_java(spacebound_cur_thread_obj);
    spacebound_cur_thread_obj = NULL;
}

#ifndef __APPLE__
static pthread_key_t library_thread_end;
static void library_make_key(void) {
    if (pthread_key_create(&library_thread_end, library_end_thread) != 0) {
        fprintf(stderr, "spacebound: out of thread-specific keys\n");
        exit(1);
    }
}
#endif

static void library_join_thread(void *frame) {
    sb_gc_thread_t *gc = sb_gc_add_thread(NULL);
    measure_stack();
    stack_base = frame;
    sb_gc_thread_begin(gc, frame);
    gc_add_thread_locals(gc);
    spacebound_thread_obj_t *t = spacebound_thread_new_empty();
    gc->object = t;
    t->gc_thread = gc;
    t->pthread = pthread_self();
    t->started = 1;
    t->joined = 1; // Thread.join must not end up in pthread_join
    char name[32];
    t->name = strdup(SB_LIBRARY_ON_MAIN_THREAD() ? "main" : next_thread_name(name));
    spacebound_cur_thread_obj = t;
    count_lasting_thread(1);
    count_thread(0, 1);
#ifdef __APPLE__
    _tlv_atexit(library_end_thread, NULL);
#else
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, library_make_key);
    pthread_setspecific(library_thread_end, gc);
#endif
}

// The start of an exported function. `frame` is its frame address: references
// can only be on the stack below it. `start` sets the runtime up, once.
void spacebound_library_enter(void (*start)(void), void *frame) {
    static pthread_once_t started = PTHREAD_ONCE_INIT;
    pthread_once(&started, start);
    if (sb_gc_self) {
        library_set_frame(sb_gc_self, frame);
    } else {
        library_join_thread(frame);
    }
}

static unsigned char *library_copy(const void *data, size_t length, int64_t *copied) {
    unsigned char *copy = malloc(length ? length : 1);
    if (!copy) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    memcpy(copy, data, length);
    *copied = (int64_t)length;
    return copy;
}

// The bytes of a String as UTF-8, or NULL for null.
unsigned char *spacebound_library_text(void *string, int64_t *length) {
    string_t *s = string;
    return s ? library_copy(s->data, (size_t)s->len, length) : NULL;
}

unsigned char *spacebound_library_bytes(void *array, int64_t *length) {
    return array ? library_copy(ARRAY_DATA(array), (size_t)((array_header_t *)array)->length, length) : NULL;
}

// Whether an argument fits in an object. Throws if not.
static int library_length_fits(int64_t length) {
    if (length > INT32_MAX - 64) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", "Requested array size exceeds VM limit");
        return 0;
    }
    return 1;
}

// The arguments: a length below 0 stands for null.
void *spacebound_library_string(const unsigned char *text, int64_t length) {
    return length < 0 || !library_length_fits(length) ? NULL : new_text((const char *)text, (int)length);
}

void *spacebound_library_byte_array(const unsigned char *bytes, int64_t length) {
    if (length < 0 || !library_length_fits(length)) {
        return NULL;
    }
    void *array = spacebound_new_primitive_array('B', (int)length);
    if (length > 0) {
        memcpy(ARRAY_DATA(array), bytes, (size_t)length);
    }
    return array;
}

// The class of the exception and its superclasses with dots, one per line.
static unsigned char *library_class_names(void *exception, int64_t *length) {
    size_t size = 0;
    spacebound_class_t *first = *(spacebound_class_t **)exception;
    for (spacebound_class_t *cls = first; cls && cls->name; cls = cls->super) {
        size += strlen(cls->name) + 1;
    }
    char *names = malloc(size + 1);
    if (!names) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    char *out = names;
    for (spacebound_class_t *cls = first; cls && cls->name; cls = cls->super) {
        for (const char *c = cls->name; *c; c++) {
            *out++ = *c == '/' ? '.' : *c;
        }
        *out++ = '\n';
    }
    *length = (int64_t)(size ? size - 1 : 0);
    return (unsigned char *)names;
}

// The end of an exported function: what it threw goes to `error`, if the
// caller wants it, and the thread belongs to the program again.
void spacebound_library_leave(spacebound_library_error_t *error) {
    spacebound_library_error_t thrown = {{NULL, 0}, {NULL, 0}, {NULL, 0}};
    if (spacebound_pending) {
        void *exception = spacebound_catch_value();
        if (error) {
            // Both can call methods of the exception's class.
            void *message = shielded_call(spacebound_virtual_get_message, exception);
            thrown.message.data = spacebound_library_text(message, &thrown.message.length);
            void *trace = shielded_call(spacebound_exception_stack_text, exception);
            thrown.trace.data = spacebound_library_text(trace, &thrown.trace.length);
            thrown.classes.data = library_class_names(exception, &thrown.classes.length);
        }
        spacebound_clear_pending();
    }
    if (error) {
        *error = thrown;
    }
    library_set_frame(sb_gc_self, NULL);
}

#endif
