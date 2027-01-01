// Java methods for programs that are not Java. `spacebound swift` makes a C
// function for each exported method, and it is built from the functions here.
// Included at the end of spacebound_runtime.c.
//
// Threads. The runtime didn't start the threads that call these functions. A
// thread joins the runtime at its first call and leaves at its end. The time
// between two calls belongs to the program: the thread counts as stopped then,
// so a collection doesn't wait for it, and its stack isn't read.
//
// Memory. Nothing of the heap leaves it. Texts and arrays are copied. For any
// other object, the program gets a reference: a small struct outside of the
// heap that has the object's address. The collector starts from all of them
// and corrects them, so it can move objects as in any other program.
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

// Calls can nest: an exported function can call Java which calls a Swift
// callback that uses another exported function. Each enter saves the frame
// that leave restores.
static _Thread_local void *library_frames[64];
static _Thread_local int library_frame_depth = 0;

// The start of an exported function. `frame` is its frame address: references
// can only be on the stack below it. `start` sets the runtime up, once.
void spacebound_library_enter(void (*start)(void), void *frame) {
    static pthread_once_t started = PTHREAD_ONCE_INIT;
    pthread_once(&started, start);
    if (library_frame_depth < 64) {
        library_frames[library_frame_depth] = sb_gc_self ? (void *)stack_base : NULL;
    }
    library_frame_depth++;
    if (sb_gc_self) {
        library_set_frame(sb_gc_self, frame);
    } else {
        library_join_thread(frame);
    }
}

static void library_out_of_memory(void) {
    fprintf(stderr, "spacebound: out of memory\n");
    exit(1);
}

// What a program has for an object, until it gives it back.
typedef struct library_reference {
    // Which class of the library's Swift types the object has, or -1. The
    // program reads it.
    int32_t type;
    void *object; // NULL while nobody has the reference
    struct library_reference *next; // among those that nobody has
} library_reference_t;

#define LIBRARY_REFERENCES 1000
typedef struct library_block {
    struct library_block *next;
    library_reference_t references[LIBRARY_REFERENCES];
} library_block_t;

// Guards the two below. The threads that take it are in Java, so none has it
// during a collection.
static pthread_mutex_t library_references_mu = PTHREAD_MUTEX_INITIALIZER;
static library_block_t *library_blocks = NULL;
static library_reference_t *library_free_references = NULL;
// Those that the program gave back. It can do so at any time and on any thread,
// also in the middle of a collection, so all that it does is add them here.
static _Atomic(library_reference_t *) library_returned = NULL;

void spacebound_library_release(void *reference) {
    library_reference_t *r = reference;
    if (!r) {
        return;
    }
    r->next = atomic_load_explicit(&library_returned, memory_order_relaxed);
    while (!atomic_compare_exchange_weak_explicit(
        &library_returned, &r->next, r, memory_order_release, memory_order_relaxed)) {
    }
}

// Those that came back are free. The caller has the mutex, or the world is
// stopped.
static void library_take_returned(void) {
    library_reference_t *r = atomic_exchange_explicit(&library_returned, NULL, memory_order_acquire);
    while (r) {
        library_reference_t *next = r->next;
        r->object = NULL;
        r->next = library_free_references;
        library_free_references = r;
        r = next;
    }
}

// The collector starts here too, and comes again when objects have moved.
static void library_visit_references(void) {
    library_take_returned();
    for (library_block_t *block = library_blocks; block; block = block->next) {
        for (int i = 0; i < LIBRARY_REFERENCES; i++) {
            if (block->references[i].object) {
                sb_gc_visit(&block->references[i].object);
            }
        }
    }
}

// The names of the classes and interfaces that are types in Swift, sorted.
static const char *const *library_types = NULL;
static int library_type_count = 0;

void spacebound_library_set_types(const char *const *names, int count) {
    library_types = names;
    library_type_count = count;
}

// The type of an object of this class: that of the class, or of the closest
// superclass that has one.
static int32_t library_type_of(spacebound_class_t *cls) {
    // The class and its type plus one, in the low 16 bits.
    static _Atomic uint64_t known[256];
    _Atomic uint64_t *slot = &known[((uintptr_t)cls >> 4) % 256];
    uint64_t entry = atomic_load_explicit(slot, memory_order_relaxed);
    if (entry >> 16 == (uint64_t)(uintptr_t)cls && entry != 0) {
        return (int32_t)(entry & 0xFFFF) - 1;
    }
    int32_t type = -1;
    for (spacebound_class_t *c = cls; c && c->name && type < 0; c = c->super) {
        int from = 0, to = library_type_count;
        while (from < to) {
            int middle = (from + to) / 2;
            int order = strcmp(library_types[middle], c->name);
            if (order == 0) {
                type = middle;
                break;
            }
            if (order < 0) {
                from = middle + 1;
            } else {
                to = middle;
            }
        }
    }
    atomic_store_explicit(slot, (uint64_t)(uintptr_t)cls << 16 | (uint64_t)(type + 1), memory_order_relaxed);
    return type;
}

// A new reference to the object, or NULL for null.
void *spacebound_library_reference(void *object) {
    if (!object) {
        return NULL;
    }
    int32_t type = library_type_of(*(spacebound_class_t **)object);
    pthread_mutex_lock(&library_references_mu);
    if (!library_free_references) {
        library_take_returned();
    }
    if (!library_free_references) {
        library_block_t *block = calloc(1, sizeof(library_block_t));
        if (!block) {
            library_out_of_memory();
        }
        for (int i = LIBRARY_REFERENCES - 1; i >= 0; i--) {
            block->references[i].next = library_free_references;
            library_free_references = &block->references[i];
        }
        block->next = library_blocks;
        library_blocks = block;
    }
    library_reference_t *r = library_free_references;
    library_free_references = r->next;
    r->object = object;
    r->type = type;
    pthread_mutex_unlock(&library_references_mu);
    return r;
}

// The object of a reference. The thread has to be in Java.
void *spacebound_library_object(void *reference) {
    return reference ? ((library_reference_t *)reference)->object : NULL;
}

static unsigned char *library_copy(const void *data, size_t length, int64_t *copied) {
    unsigned char *copy = malloc(length ? length : 1);
    if (!copy) {
        library_out_of_memory();
    }
    memcpy(copy, data, length);
    *copied = (int64_t)length;
    return copy;
}

// The bytes of a String as UTF-8, or NULL for null.
unsigned char *spacebound_library_text(void *string, int64_t *length) {
    string_t *s = string;
    return s ? library_copy(sb_string_utf8(s), (size_t)sb_string_utf8_length(s), length) : NULL;
}

// The numbers of an array, or NULL for null. The length is in bytes.
unsigned char *spacebound_library_numbers(void *array, char kind, int64_t *length) {
    size_t width = (size_t)sb_primitive_width(kind);
    return array ? library_copy(ARRAY_DATA(array), (size_t)((array_header_t *)array)->length * width, length) : NULL;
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
    return length < 0 || !library_length_fits(length) ? NULL : sb_new_text((const char *)text, (int)length);
}

void *spacebound_library_number_array(const void *numbers, char kind, int64_t length) {
    if (length < 0 || !library_length_fits(length)) {
        return NULL;
    }
    void *array = spacebound_new_primitive_array(kind, (int)length);
    if (length > 0 && array) {
        memcpy(ARRAY_DATA(array), numbers, (size_t)length * (size_t)sb_primitive_width(kind));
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
        library_out_of_memory();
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
    spacebound_library_error_t thrown = {{NULL, 0}, {NULL, 0}, {NULL, 0}, NULL};
    if (spacebound_pending) {
        void *exception = spacebound_catch_value();
        if (error) {
            // Both can call methods of the exception's class.
            void *message = shielded_call(spacebound_virtual_get_message, exception);
            thrown.message.data = spacebound_library_text(message, &thrown.message.length);
            void *trace = shielded_call(spacebound_exception_stack_text, exception);
            thrown.trace.data = spacebound_library_text(trace, &thrown.trace.length);
            thrown.classes.data = library_class_names(exception, &thrown.classes.length);
            thrown.object = library_types ? spacebound_library_reference(exception) : NULL;
        }
        sb_spacebound_clear_pending();
    }
    if (error) {
        *error = thrown;
    }
    if (library_frame_depth > 0) {
        library_frame_depth--;
    }
    void *previous = library_frame_depth > 0 && library_frame_depth <= 64
        ? library_frames[library_frame_depth] : NULL;
    library_set_frame(sb_gc_self, previous);
}

// What Swift does with objects of any class. These are whole calls, with the
// start and the end of the ones above.

// Another reference to an object of this class or interface, which is one of
// the types, or to any object if the type is -1. NULL if it is not of the type.
void *spacebound_library_cast(void (*start)(void), void *reference, int32_t type) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    void *object = spacebound_library_object(reference);
    int fits = object && (type < 0 || spacebound_instanceof(object, library_types[type]));
    void *result = fits ? spacebound_library_reference(object) : NULL;
    spacebound_library_leave(NULL);
    return result;
}

int spacebound_library_same(void (*start)(void), void *a, void *b) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    int same = spacebound_library_object(a) == spacebound_library_object(b);
    spacebound_library_leave(NULL);
    return same;
}

// The name of the object's class, with dots.
unsigned char *spacebound_library_class_name(void (*start)(void), void *reference, int64_t *length) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    void *object = spacebound_library_object(reference);
    const char *name = object ? (*(spacebound_class_t **)object)->name : "";
    unsigned char *copy = library_copy(name, strlen(name), length);
    for (int64_t i = 0; i < *length; i++) {
        copy[i] = copy[i] == '/' ? '.' : copy[i];
    }
    spacebound_library_leave(NULL);
    return copy;
}

void *spacebound_library_new_string(
    void (*start)(void), const unsigned char *text, int64_t length, spacebound_library_error_t *error) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    void *result = spacebound_library_reference(spacebound_library_string(text, length));
    spacebound_library_leave(error);
    return result;
}

// The text of a String, and NULL for any other object.
unsigned char *spacebound_library_string_text(void (*start)(void), void *reference, int64_t *length) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    void *object = spacebound_library_object(reference);
    int is_string = object && *(spacebound_class_t **)object == &spacebound_String_class;
    unsigned char *copy = is_string ? spacebound_library_text(object, length) : NULL;
    spacebound_library_leave(NULL);
    return copy;
}

// `kind` is the letter of a primitive type in descriptors.
void *spacebound_library_box(void (*start)(void), char kind, int64_t bits) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    void *result = spacebound_library_reference(value_boxed((field_value_t){kind, bits}));
    spacebound_library_leave(NULL);
    return result;
}

// The kind of the number in an Integer, a Boolean and so on, or 0.
char spacebound_library_unbox(void (*start)(void), void *reference, int64_t *bits) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    field_value_t value = value_unboxed(spacebound_library_object(reference));
    *bits = value.bits;
    spacebound_library_leave(NULL);
    return value.kind;
}

void *spacebound_library_new_numbers(
    void (*start)(void), char kind, const void *numbers, int64_t length, spacebound_library_error_t *error) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    void *result = spacebound_library_reference(spacebound_library_number_array(numbers, kind, length));
    spacebound_library_leave(error);
    return result;
}

// The numbers of an array of this kind, and NULL for any other object.
unsigned char *spacebound_library_array_numbers(void (*start)(void), void *reference, char kind, int64_t *length) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    void *object = spacebound_library_object(reference);
    int fits = object && *(spacebound_class_t **)object == primitive_array_class(kind);
    unsigned char *copy = fits ? spacebound_library_numbers(object, kind, length) : NULL;
    spacebound_library_leave(NULL);
    return copy;
}

// An array of objects. `descriptor` is that of the array.
void *spacebound_library_new_array(
    void (*start)(void), const char *descriptor, void *const *references, int64_t length,
    spacebound_library_error_t *error) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    void *result = NULL;
    if (library_length_fits(length)) {
        void **array = spacebound_new_objarray(NULL, (int)length);
        ((array_header_t *)array)->cls = spacebound_array_class(descriptor);
        void **elements = (void **)ARRAY_DATA(array);
        for (int64_t i = 0; i < length; i++) {
            elements[i] = spacebound_library_object(references[i]);
        }
        result = spacebound_library_reference(array);
    }
    spacebound_library_leave(error);
    return result;
}

// References to the elements of an array of objects, which the caller releases
// one by one, and then frees the result. NULL for any other object.
void **spacebound_library_elements(void (*start)(void), void *reference, int64_t *length) {
    spacebound_library_enter(start, __builtin_frame_address(0));
    void **result = NULL;
    void *array = spacebound_library_object(reference);
    const char *name = array ? (*(spacebound_class_t **)array)->name : NULL;
    if (name && name[0] == '[' && (name[1] == 'L' || name[1] == '[')) {
        int count = ((array_header_t *)array)->length;
        result = malloc(sizeof(void *) * (size_t)(count ? count : 1));
        if (!result) {
            library_out_of_memory();
        }
        for (int i = 0; i < count; i++) {
            result[i] = spacebound_library_reference(((void **)ARRAY_DATA(array))[i]);
        }
        *length = count;
    }
    spacebound_library_leave(NULL);
    return result;
}

// A Java dynamic proxy whose InvocationHandler is a C function. Each argument
// is a library reference owned by the callback, which releases it. The result
// is a library reference owned by the runtime, or NULL.
void *spacebound_library_new_callback(
    const char *interface_name, void *context, spacebound_native_callback_t function,
    spacebound_native_release_t release) {
    spacebound_class_t *iface = sb_lookup_class(interface_name);
    if (!iface || !spacebound_class_is_interface(iface)) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "not an interface");
        return NULL;
    }
    spacebound_class_t *cls = proxy_class_for(&iface, 1);
    if (!cls) {
        return NULL;
    }
    spacebound_dynamic_proxy_t *p = alloc_native(sizeof(spacebound_dynamic_proxy_t));
    p->cls = cls;
    p->handler = NULL;
    p->native_fn = function;
    p->native_context = context;
    p->native_release = release;
    return p;
}

#endif
