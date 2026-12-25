#include <ctype.h>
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
#include <xlocale.h>
#include <dirent.h>
#include <grp.h>
#include <pwd.h>
#include <sys/random.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#ifdef __APPLE__
#include <sys/attr.h>
#include <sys/clonefile.h>
#endif
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>

#include "spacebound_runtime.h"
#include "sb_jdk21_char.h"
#include "sb_jdk21_case.h"
#include "sb_jdk21_word.h"
#include "sb_jdk21_casepred.h"
#include "sb_jdk21_zones.h"
#include "sb_gc.h"

// Exception and shadow-stack state is per-thread: workers run Java code
// concurrently, so a single global would let one thread's throw unwind
// another's frames. LLVM references @spacebound_pending as a threadlocal
// global (see the module header); everything else here stays in this TU,
// so plain _Thread_local suffices.
_Thread_local int spacebound_pending = 0;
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

void spacebound_set_throwable_slots(int message_slot, int localized_slot, int cause_slot) {
    slot_get_message = message_slot;
    slot_get_localized_message = localized_slot;
    slot_get_cause = cause_slot;
}

static void format_fp(char *buf, size_t buflen, double value, int is_float);

// ---------------------------------------------------------------------------
// Class registry and subclass checks.
// ---------------------------------------------------------------------------

typedef struct reg {
    const char *name;
    spacebound_class_t *cls;
    struct reg *next;
} reg_t;

static reg_t *registry = NULL;

// Every class is itself a java.lang.Class object, so it starts with that class.
#define CLASS_HEADER &spacebound_Class_class

// Object first (others link to it).
spacebound_class_t spacebound_Object_class = {CLASS_HEADER, "java/lang/Object", NULL, NULL, 0};
spacebound_class_t spacebound_Cloneable_class = {CLASS_HEADER, "java/lang/Cloneable", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Serializable_class = {CLASS_HEADER, "java/io/Serializable", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_String_class = {CLASS_HEADER, "java/lang/String", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_StringBuilder_class = {CLASS_HEADER, "java/lang/StringBuilder", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_StringBuffer_class = {CLASS_HEADER, "java/lang/StringBuffer", &spacebound_Object_class, NULL, 0};

int spacebound_is_builder_class(void *cls) {
    return cls == &spacebound_StringBuilder_class || cls == &spacebound_StringBuffer_class;
}
spacebound_class_t spacebound_Thread_class = {CLASS_HEADER, "java/lang/Thread", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_StackWalker_class = {CLASS_HEADER, "java/lang/StackWalker", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Optional_class = {CLASS_HEADER, "java/util/Optional", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Stream_class = {CLASS_HEADER, "java/util/stream/Stream", &spacebound_Object_class, NULL, 0};
static spacebound_class_t spacebound_IntStream_class = {
    CLASS_HEADER, "java/util/stream/IntStream", &spacebound_Object_class, NULL, 0};
// Iterator of a stream, and the consumer that takes elements from a
// spliterator.
static spacebound_class_t stream_iterator_class = {
    CLASS_HEADER, "java/util/Spliterators$1Adapter", &spacebound_Object_class, NULL, 0};
static spacebound_class_t stream_consumer_class = {
    CLASS_HEADER, "java/util/stream/ReferencePipeline$Head", &spacebound_Object_class, NULL, 0};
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
void *spacebound_pattern_text(void *pattern);
void *spacebound_builtin_append(void *recv, void *cs);
spacebound_class_t spacebound_Locale_class = {CLASS_HEADER, "java/util/Locale", &spacebound_Object_class, NULL, 0};
extern spacebound_class_t spacebound_Package_class;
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
spacebound_class_t spacebound_AnnotatedType_class = {
    CLASS_HEADER, "java/lang/reflect/AnnotatedType", &spacebound_Object_class, NULL, 0};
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
spacebound_class_t spacebound_Collector_class = {
    CLASS_HEADER, "java/util/stream/Collector", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Collector_Characteristics_class = {
    CLASS_HEADER, "java/util/stream/Collector$Characteristics", &spacebound_Enum_class, NULL, 0};
spacebound_class_t spacebound_DynamicProxy_class = {
    CLASS_HEADER, "spacebound/internal/DynamicProxy", &spacebound_Object_class, NULL, 0};

typedef struct {
    spacebound_class_t *cls;
    void *handler;
    int nifaces;
    spacebound_class_t **ifaces;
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
    int run_slot;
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
    // Maps of ThreadLocal and InheritableThreadLocal values.
    void *locals[2];
} spacebound_thread_obj_t;

typedef enum { RUNS = 0, WAITS, WAITS_WITH_LIMIT, WAITS_FOR_MONITOR } thread_wait_t;

static spacebound_thread_obj_t spacebound_main_thread = {
    .cls = &spacebound_Thread_class,
    .tid = 3,
    .name = "main",
    .context_class_loader = NULL, /* filled with the application loader on first use */
    .target = NULL,
    .started = 0,
    .joined = 0,
    .run_slot = 0,
    .interrupted = 0,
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
spacebound_class_t spacebound_SocketTimeoutException_class = {CLASS_HEADER, "java/net/SocketTimeoutException", &spacebound_IOException_class,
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
spacebound_class_t spacebound_PatternSyntaxException_class = {CLASS_HEADER, "java/util/regex/PatternSyntaxException", &spacebound_IllegalArgumentException_class, NULL, 0};
spacebound_class_t spacebound_UnsupportedEncodingException_class = {CLASS_HEADER, "java/io/UnsupportedEncodingException", &spacebound_IOException_class, NULL, 0};
spacebound_class_t spacebound_Runtime_class = {CLASS_HEADER, "java/lang/Runtime", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_NumberFormatException_class = {CLASS_HEADER, "java/lang/NumberFormatException", &spacebound_IllegalArgumentException_class, NULL, 0};
spacebound_class_t spacebound_IllegalStateException_class = {CLASS_HEADER, "java/lang/IllegalStateException", &spacebound_RuntimeException_class, NULL, 0};
spacebound_class_t spacebound_IllegalMonitorStateException_class = {CLASS_HEADER, "java/lang/IllegalMonitorStateException",
                                                              &spacebound_RuntimeException_class, NULL, 0};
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

static void register_builtin(spacebound_class_t *cls) {
    reg_t *r = malloc(sizeof(reg_t));
    if (!r) {
        fprintf(stderr, "spacebound: out of memory in registry\n");
        exit(1);
    }
    r->name = cls->name;
    r->cls = cls;
    r->next = registry;
    registry = r;
}

static void register_builtin_enum_tables(void);
static void register_builtin_logging_levels(void);
static void register_builtin_locales(void);
static spacebound_class_t *builtin_enum_meta(const char *binary);

__attribute__((constructor)) static void register_builtins(void) {
    register_builtin(&spacebound_Object_class);
    register_builtin(&spacebound_Cloneable_class);
    register_builtin(&spacebound_Serializable_class);
    register_builtin(&spacebound_String_class);
    register_builtin(&spacebound_StringBuilder_class);
    register_builtin(&spacebound_StringBuffer_class);
    register_builtin(&spacebound_Thread_class);
    register_builtin(&spacebound_StackWalker_class);
    register_builtin(&spacebound_Optional_class);
    register_builtin(&spacebound_Stream_class);
    register_builtin(&spacebound_IntStream_class);
    register_builtin(&stream_iterator_class);
    register_builtin(&stream_consumer_class);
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
    register_builtin(&spacebound_Pattern_class);
    register_builtin(&spacebound_Matcher_class);
    register_builtin_logging_levels();
    register_builtin_locales();
    register_builtin(&spacebound_ClassNotFoundException_class);
    register_builtin(&spacebound_AccessibleObject_class);
    register_builtin(&spacebound_Executable_class);
    register_builtin(&spacebound_Method_class);
    register_builtin(&spacebound_Parameter_class);
    register_builtin(&spacebound_AnnotatedType_class);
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
    register_builtin(&spacebound_Collector_class);
    register_builtin(&spacebound_Collector_Characteristics_class);
    register_builtin(&spacebound_DynamicProxy_class);
    register_builtin(&spacebound_MatchException_class);
    register_builtin(&spacebound_IOException_class);
    register_builtin(&spacebound_InterruptedException_class);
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
    register_builtin(&spacebound_PatternSyntaxException_class);
    register_builtin(&spacebound_UnsupportedEncodingException_class);
    register_builtin(&spacebound_Runtime_class);
    register_builtin_enum_tables();
    // JDK supertypes of the builtin value classes, for instanceof,
    // checkcast, and array stores.
    static const char *string_ifaces[] = {"java/io/Serializable", "java/lang/Comparable", "java/lang/CharSequence"};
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
    static const char *box_ifaces[] = {"java/io/Serializable", "java/lang/Comparable"};
    spacebound_register_interfaces(&spacebound_String_class, string_ifaces, 3);
    spacebound_register_interfaces(&spacebound_Class_class, class_ifaces, 7);
    static const char *stream_ifaces[] = {"java/util/stream/BaseStream", "java/lang/AutoCloseable"};
    static const char *iterator_ifaces[] = {"java/util/Iterator"};
    static const char *consumer_ifaces[] = {"java/util/function/Consumer"};
    spacebound_register_interfaces(&spacebound_Stream_class, stream_ifaces, 2);
    spacebound_register_interfaces(&spacebound_IntStream_class, stream_ifaces, 2);
    spacebound_register_interfaces(&stream_iterator_class, iterator_ifaces, 1);
    spacebound_register_interfaces(&stream_consumer_class, consumer_ifaces, 1);
    spacebound_register_interfaces(&spacebound_AccessibleObject_class, annotated_ifaces, 1);
    spacebound_register_interfaces(&spacebound_Executable_class, executable_ifaces, 3);
    spacebound_register_interfaces(&spacebound_Field_class, field_ifaces, 2);
    spacebound_register_interfaces(&spacebound_Parameter_class, annotated_ifaces, 1);
    spacebound_register_interfaces(&spacebound_AnnotatedType_class, annotated_ifaces, 1);
    spacebound_register_interfaces(&spacebound_Package_class, annotated_ifaces, 1);
    spacebound_register_interfaces(&spacebound_RecordComponent_class, annotated_ifaces, 1);
    spacebound_register_interfaces(&spacebound_StringBuilder_class, builder_ifaces, 4);
    spacebound_register_interfaces(&spacebound_StringBuffer_class, builder_ifaces, 4);
    spacebound_register_interfaces(&spacebound_Enum_class, enum_ifaces, 3);
    spacebound_register_interfaces(&spacebound_Number_class, number_ifaces, 1);
    spacebound_class_t *boxes[] = {&spacebound_Integer_class, &spacebound_Long_class, &spacebound_Byte_class,
                                 &spacebound_Short_class, &spacebound_Character_class, &spacebound_Float_class,
                                 &spacebound_Double_class, &spacebound_Boolean_class};
    for (size_t i = 0; i < sizeof(boxes) / sizeof(boxes[0]); i++) {
        spacebound_register_interfaces(boxes[i], box_ifaces, 2);
    }
}

void spacebound_register_class(spacebound_class_t *cls) {
    // Re-registration (same class linked twice) keeps the first entry.
    for (reg_t *r = registry; r; r = r->next) {
        if (strcmp(r->name, cls->name) == 0) {
            return;
        }
    }
    register_builtin(cls);
}

static spacebound_class_t *lookup(const char *name) {
    for (reg_t *r = registry; r; r = r->next) {
        if (strcmp(r->name, name) == 0) {
            return r->cls;
        }
    }
    return NULL;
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

static iface_reg_t *iface_regs = NULL;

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
    e->next = iface_regs;
    iface_regs = e;
}

static int registered_interface(spacebound_class_t *cls, const char *parent) {
    for (iface_reg_t *e = iface_regs; e; e = e->next) {
        if (e->cls != cls) {
            continue;
        }
        for (int i = 0; i < e->count; i++) {
            if (e->names[i] && strcmp(e->names[i], parent) == 0) {
                return 1;
            }
        }
        return 0;
    }
    return 0;
}

int spacebound_is_subclass(const char *child, const char *parent) {
    if (strcmp(child, parent) == 0) {
        return 1;
    }
    spacebound_class_t *c = lookup(child);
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

static void *alloc_kind(int64_t size, int kind) {
    void *p = sb_gc_alloc((size_t)size, kind);
    if (!p) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    return p;
}

void *spacebound_alloc(int64_t size) {
    return alloc_kind(size, SB_GC_OBJECT);
}

// For values without references: strings and primitive arrays.
static void *alloc_atomic(int64_t size) {
    return alloc_kind(size, SB_GC_ATOMIC);
}

// For objects that own native resources; sb_gc_release frees those. The
// class pointer must be set before the next allocation.
static void *alloc_native(int64_t size) {
    return alloc_kind(size, SB_GC_NATIVE);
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
// Shadow stack and pending exception.
// ---------------------------------------------------------------------------

typedef struct {
    const char *cls;
    const char *method;
    const char *file;
    int line;
} spacebound_frame_t;

static _Thread_local spacebound_frame_t *frames = NULL;
static _Thread_local size_t frame_count = 0;
static _Thread_local size_t frame_capacity = 0;

static void ensure_capacity(void) {
    if (frame_count < frame_capacity) {
        return;
    }
    size_t next = frame_capacity == 0 ? 1024 : frame_capacity * 2;
    spacebound_frame_t *grown = realloc(frames, next * sizeof(spacebound_frame_t));
    if (!grown) {
        fprintf(stderr, "spacebound: out of memory in shadow stack\n");
        exit(1);
    }
    frames = grown;
    frame_capacity = next;
}

static int native_stack_near_overflow(void) {
    pthread_t self = pthread_self();
    char *top = (char *)pthread_get_stackaddr_np(self);
    size_t size = pthread_get_stacksize_np(self);
    volatile char probe = 0;
    char *sp = (char *)&probe;
    (void)probe;
    // Leave a margin so the throw path itself still has stack.
    char *limit = top - (ptrdiff_t)size + 64 * 1024;
    return sp < limit;
}

void spacebound_push_frame(const char *cls, const char *method, const char *file) {
    sb_gc_check();
    ensure_capacity();
    frames[frame_count].cls = cls;
    frames[frame_count].method = method;
    frames[frame_count].file = file;
    frames[frame_count].line = -1;
    frame_count++;
    if (native_stack_near_overflow()) {
        spacebound_throw_builtin("java/lang/StackOverflowError", NULL);
    }
}

void spacebound_pop_frame(void) {
    if (frame_count > 0) {
        frame_count--;
    }
}

void spacebound_set_line(int line) {
    if (frame_count > 0) {
        frames[frame_count - 1].line = line;
    }
}

typedef struct {
    const char *cls;
    const char *method;
    const char *file;
    int line;
} trace_entry_t;

static _Thread_local void *pending_obj = NULL;
static _Thread_local const char *pending_class = NULL;
// The recorded message as a String object (or NULL), never a C string.
static _Thread_local void *pending_message = NULL;
static _Thread_local trace_entry_t *captured = NULL;
static _Thread_local size_t captured_count = 0;
static void *lookup_exception_message(void *obj);
static void remember_exception_message(void *obj, void *msg);
static void remember_exception_trace(void *obj, const trace_entry_t *trace, size_t count);
static int lookup_exception_trace(void *obj, const trace_entry_t **trace, size_t *count);

// Forward declarations (defined below).
static int is_builtin_exception_meta(spacebound_class_t *meta);
void *spacebound_new_string(const char *utf8, int len);

static void capture(const char *class_name, void *message, void *obj) {
    pending_obj = obj;
    pending_class = class_name;
    pending_message = message;
    free(captured);
    captured = NULL;
    captured_count = 0;
    // Rethrow keeps the trace from the first throw, matching the JVM.
    const trace_entry_t *existing = NULL;
    size_t existing_count = 0;
    if (obj && lookup_exception_trace(obj, &existing, &existing_count)) {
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
    if (frame_count > 0) {
        captured = malloc(frame_count * sizeof(trace_entry_t));
        if (captured) {
            for (size_t i = 0; i < frame_count; i++) {
                captured[i].cls = frames[i].cls;
                captured[i].method = frames[i].method;
                captured[i].file = frames[i].file;
                captured[i].line = frames[i].line;
            }
            captured_count = frame_count;
        }
    }
    remember_exception_trace(obj, captured, captured_count);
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
    void *obj = NULL;
    // Allocate a real exception value so handlers can bind and rethrow it.
    spacebound_class_t *meta = lookup(class_name);
    if (meta) {
        // Layout matches the intrinsic struct below: {meta, message object}.
        void **box = spacebound_alloc(16);
        box[0] = meta;
        box[1] = message_obj;
        obj = box;
        remember_exception_message(obj, message_obj);
    }
    capture(class_name, message_obj, obj);
}

void spacebound_throw_builtin(const char *class_name, const char *message) {
    void *message_obj = NULL;
    if (message) {
        message_obj = spacebound_new_string(message, (int)strlen(message));
    }
    throw_builtin_message(class_name, message_obj);
}

static void spacebound_throw_builtin_len(const char *class_name, const char *message, int len) {
    void *message_obj = NULL;
    if (message) {
        message_obj = spacebound_new_string(message, len);
    }
    throw_builtin_message(class_name, message_obj);
}

// Intrinsic exception layout: {meta, message}. Matches what
// spacebound_new_builtin_exception produces.
void spacebound_throw_arith(const char *message) {
    spacebound_throw_builtin("java/lang/ArithmeticException", message);
}

void *spacebound_new_builtin_exception(const char *class_name) {
    spacebound_class_t *meta = lookup(class_name);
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
    int marked; // the collector already visited the references above
    struct exception_record *next;
} exception_record_t;

static exception_record_t **exception_records = NULL;
static size_t exception_buckets = 0;
static size_t exception_count = 0;

// Guards the table shape and first writes. No allocation from the
// collected heap happens under it.
static pthread_mutex_t exception_memo_mu = PTHREAD_MUTEX_INITIALIZER;

static size_t address_hash(const void *p) {
    uint64_t h = (uint64_t)(uintptr_t)p >> 4;
    h *= 0x9E3779B97F4A7C15ull;
    return (size_t)(h ^ (h >> 32));
}

// Caller holds exception_memo_mu.
static exception_record_t *exception_record_locked(void *obj, int create) {
    if (exception_buckets > 0) {
        for (exception_record_t *n = exception_records[address_hash(obj) & (exception_buckets - 1)]; n; n = n->next) {
            if (n->obj == obj) {
                return n;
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
    return n;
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
    if (n->has_trace && !replace) {
        free(copy);
    } else {
        free(n->trace);
        n->trace = copy;
        n->trace_count = count;
        n->has_trace = 1;
    }
    pthread_mutex_unlock(&exception_memo_mu);
}

static void remember_exception_trace(void *obj, const trace_entry_t *trace, size_t count) {
    remember_exception_trace_mode(obj, trace, count, 0);
}

static int lookup_exception_trace(void *obj, const trace_entry_t **trace, size_t *count) {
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
    if (strcmp(frame->method, "<init>") != 0) {
        return 0;
    }
    for (spacebound_class_t *meta = *(spacebound_class_t **)obj; meta && meta->name; meta = meta->super) {
        const char *a = meta->name;
        const char *b = frame->cls;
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
static void fill_trace_now(void *obj, int replace) {
    if (!obj) {
        return;
    }
    const trace_entry_t *existing = NULL;
    size_t existing_count = 0;
    if (!replace && lookup_exception_trace(obj, &existing, &existing_count)) {
        return;
    }
    trace_entry_t *copy = NULL;
    size_t count = 0;
    if (frame_count > 0) {
        copy = malloc(frame_count * sizeof(trace_entry_t));
        if (!copy) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        for (size_t i = 0; i < frame_count; i++) {
            copy[i].cls = frames[i].cls;
            copy[i].method = frames[i].method;
            copy[i].file = frames[i].file;
            copy[i].line = frames[i].line;
        }
        count = frame_count;
        while (count > 0 && is_own_constructor(obj, &copy[count - 1])) {
            count--;
        }
    }
    remember_exception_trace_mode(obj, copy, count, replace);
    free(copy);
}

void spacebound_exception_fill_trace(void *obj) {
    fill_trace_now(obj, 0);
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
        remember_exception_message(exc, message);
    }
}

void spacebound_throw_aioobe(int index, int length) {
    char buf[96];
    snprintf(buf, sizeof(buf), "Index %d out of bounds for length %d", index, length);
    spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
}

static void throw_negative_array_size(int length) {
    char buf[16];
    snprintf(buf, sizeof(buf), "%d", length);
    spacebound_throw_builtin("java/lang/NegativeArraySizeException", buf);
}

void spacebound_aioobe_init_index(void *exc, int index) {
    char buf[64];
    snprintf(buf, sizeof(buf), "Array index out of range: %d", index);
    void *msg = spacebound_new_string(buf, (int)strlen(buf));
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

void spacebound_clinit_failed(void) {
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
    char buf[512];
    int n = snprintf(buf, sizeof(buf), "Could not initialize class %s", class_name);
    for (int i = 0; i < n && i < (int)sizeof(buf); i++) {
        if (buf[i] == '/') {
            buf[i] = '.';
        }
    }
    void *ncdfe = spacebound_new_builtin_exception("java/lang/NoClassDefFoundError");
    void *msg = spacebound_new_string(buf, n);
    spacebound_exception_init_msg(ncdfe, msg);
    // JDK 21 records a fresh ExceptionInInitializerError as the cause.
    // That wrapper's message names the original failure; its own cause is null.
    if (eiie_obj) {
        void *cause = spacebound_exception_get_cause(eiie_obj);
        void *cause_text = cause ? spacebound_default_tostring(cause) : NULL;
        // string_t is declared with the string runtime, below this function.
        typedef struct {
            void *cls;
            int len;
            int units;
            char data[];
        } cause_text_t;
        cause_text_t *text = cause_text;
        int text_len = text ? text->len : 0;
        // "Exception " + cause + " [in thread \"main\"]"
        int cap = text_len + 40;
        char *detail = malloc((size_t)cap);
        if (!detail) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        int dn;
        if (text) {
            dn = snprintf(detail, (size_t)cap, "Exception %.*s [in thread \"main\"]", text->len, text->data);
        } else {
            dn = snprintf(detail, (size_t)cap, "Exception [in thread \"main\"]");
        }
        void *wrapper = spacebound_new_builtin_exception("java/lang/ExceptionInInitializerError");
        spacebound_exception_init_msg(wrapper, spacebound_new_string(detail, dn));
        free(detail);
        spacebound_exception_set_cause(ncdfe, wrapper);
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
        || meta == &spacebound_SocketTimeoutException_class
        || meta == &spacebound_ClassNotFoundException_class
        || meta == &spacebound_NoSuchMethodException_class
        || meta == &spacebound_UnsupportedEncodingException_class
        || meta == &spacebound_PatternSyntaxException_class;
}

static void print_dotted(const char *binary_name) {
    for (const char *p = binary_name; *p; p++) {
        fputc(*p == '/' ? '.' : *p, stderr);
    }
}

static int same_frame(const trace_entry_t *a, const trace_entry_t *b) {
    return a->cls == b->cls && a->method == b->method && a->line == b->line;
}

static void write_trace_indent(int indent) {
    for (int i = 0; i < indent; i++) {
        fputc('\t', stderr);
    }
}

// The head of string_t, which is declared further down.
typedef struct {
    void *cls;
    int32_t len;
    int32_t units;
    char data[];
} string_view_t;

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

static string_view_t *throwable_text(void *obj) {
    return obj ? shielded_call(spacebound_virtual_tostring, obj) : NULL;
}

// `shared` outermost frames are also in the enclosing trace; the JVM folds
// them into "... n more". `indent` is the extra tab depth of a suppressed trace.
// `obj` is null for an exception the runtime threw without an object.
static void report_throwable(void *obj, const char *cls, void *message, const trace_entry_t *trace,
                             size_t count, size_t shared, int indent) {
    string_view_t *text = throwable_text(obj);
    if (text) {
        fprintf(stderr, "%.*s", text->len, text->data);
    } else {
        print_dotted(throwable_class_name(obj, cls));
        if (message) {
            string_view_t *m = message;
            fprintf(stderr, ": %.*s", m->len, m->data);
        }
    }
    fprintf(stderr, "\n");
    for (size_t i = count; i > shared; i--) {
        const trace_entry_t *f = &trace[i - 1];
        write_trace_indent(indent);
        if (f->file && f->line >= 0) {
            fprintf(stderr, "\tat %s.%s(%s:%d)\n", f->cls, f->method, f->file, f->line);
        } else if (f->file) {
            fprintf(stderr, "\tat %s.%s(%s)\n", f->cls, f->method, f->file);
        } else {
            fprintf(stderr, "\tat %s.%s(Unknown Source)\n", f->cls, f->method);
        }
    }
    if (shared > 0) {
        write_trace_indent(indent);
        fprintf(stderr, "\t... %zu more\n", shared);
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

static void report_suppressed(void *obj, const trace_entry_t *enclosing, size_t enclosing_count, int indent) {
    exception_record_t *list = exception_record(obj, 0);
    if (!list) {
        return;
    }
    for (size_t i = 0; i < list->suppressed_count; i++) {
        void *item = list->suppressed[i];
        const trace_entry_t *trace = NULL;
        size_t count = 0;
        lookup_exception_trace(item, &trace, &count);
        size_t shared = shared_frame_count(trace, count, enclosing, enclosing_count);
        write_trace_indent(indent);
        fprintf(stderr, "\tSuppressed: ");
        report_throwable(item, NULL, NULL, trace, count, shared, indent + 1);
        report_suppressed(item, trace, count, indent + 1);
    }
}

static void report_causes(void *obj, const trace_entry_t *enclosing, size_t enclosing_count) {
    // Bounded, so a cycle of causes still ends.
    for (int depth = 0; obj && depth < 64; depth++) {
        void *cause = shielded_call(spacebound_virtual_get_cause, obj);
        if (!cause || cause == obj) {
            return;
        }
        const trace_entry_t *trace = NULL;
        size_t count = 0;
        lookup_exception_trace(cause, &trace, &count);
        size_t shared = shared_frame_count(trace, count, enclosing, enclosing_count);
        fprintf(stderr, "Caused by: ");
        report_throwable(cause, NULL, NULL, trace, count, shared, 0);
        report_suppressed(cause, trace, count, 0);
        obj = cause;
        enclosing = trace;
        enclosing_count = count;
    }
}

void spacebound_report_thread(const char *name) {
    fprintf(stderr, "Exception in thread \"%s\" ", name ? name : "main");
    report_throwable(pending_obj, pending_class, pending_message, captured, captured_count, 0, 0);
    report_suppressed(pending_obj, captured, captured_count, 0);
    if (pending_obj && pending_obj == eiie_obj) {
        // Traces are stored outermost first.
        size_t shared = shared_frame_count(eiie_cause_trace, eiie_cause_count, captured, captured_count);
        fprintf(stderr, "Caused by: ");
        report_throwable(NULL, eiie_cause_class, eiie_cause_message, eiie_cause_trace, eiie_cause_count, shared, 0);
    } else {
        report_causes(pending_obj, captured, captured_count);
    }
}

void spacebound_report(void) {
    spacebound_report_thread("main");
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
    abort();
}

void spacebound_trap_unimplemented_jdk(const char *method) {
    fprintf(stderr, "spacebound: reached JDK method outside the verified subset: %s\n", method);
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
void *spacebound_package_to_string(void *package);
int spacebound_package_hash(void *package);

void *spacebound_object_tostring(void *obj) {
    if (!obj) {
        return spacebound_string_null();
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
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
    if (meta == &spacebound_Pattern_class) {
        return spacebound_pattern_text(obj);
    }
    if (meta == &spacebound_Class_class) {
        return spacebound_class_to_string(obj);
    }
    if (is_reflect_member(meta)) {
        return spacebound_member_to_string(obj);
    }
    if (meta == &spacebound_Module_class) {
        return spacebound_module_to_string(obj);
    }
    if (meta == &spacebound_Package_class) {
        return spacebound_package_to_string(obj);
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
    char buf[256];
    size_t pos = 0;
    for (const char *p = name; *p && pos < sizeof(buf) - 12; p++) {
        buf[pos++] = *p == '/' ? '.' : *p;
    }
    pos += (size_t)snprintf(buf + pos, sizeof(buf) - pos, "@%x", (unsigned)hash);
    return spacebound_new_string(buf, (int)pos);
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
        if (meta == &spacebound_Package_class) {
            return spacebound_package_hash(obj);
        }
    }
    return (int)((uintptr_t)obj & 0x7fffffffu);
}

int spacebound_identity_hash_code(void *obj) {
    if (!obj) {
        return 0;
    }
    return (int)((uintptr_t)obj & 0x7fffffffu);
}

void *spacebound_current_thread(void) {
    if (spacebound_cur_thread_obj) {
        return spacebound_cur_thread_obj;
    }
    return &spacebound_main_thread;
}

long long spacebound_thread_id(void *thread) {
    if (!thread) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)thread;
    if (meta == &spacebound_Thread_class) {
        return ((spacebound_thread_obj_t *)thread)->tid;
    }
    return 1;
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


typedef struct {
    const char *pkg;
    const char *module;
    unsigned char loader; // 0 bootstrap, 1 platform, 2 app
} jdk_pkg_t;

static const jdk_pkg_t jdk_pkgs[] = {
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
static const int jdk_pkg_count = 772;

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

static const jdk_pkg_t *find_jdk_pkg(const char *pkg) {
    int lo = 0;
    int hi = jdk_pkg_count - 1;
    while (lo <= hi) {
        int mid = lo + (hi - lo) / 2;
        int cmp = strcmp(pkg, jdk_pkgs[mid].pkg);
        if (cmp == 0) {
            return &jdk_pkgs[mid];
        }
        if (cmp < 0) {
            hi = mid - 1;
        } else {
            lo = mid + 1;
        }
    }
    return NULL;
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
    char buf[512];
    if (name[0] == 'L') {
        snprintf(buf, sizeof(buf), "%s", name + 1);
        size_t n = strlen(buf);
        if (n > 0 && buf[n - 1] == ';') {
            buf[n - 1] = '\0';
        }
    } else {
        snprintf(buf, sizeof(buf), "%s", name);
    }
    char *slash = strrchr(buf, '/');
    if (!slash) {
        return app;
    }
    *slash = '\0';
    const jdk_pkg_t *found = find_jdk_pkg(buf);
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
    spacebound_class_t *meta = *(spacebound_class_t **)thread;
    if (meta == &spacebound_Thread_class) {
        spacebound_thread_obj_t *obj = thread;
        if (!obj->context_class_loader) {
            obj->context_class_loader = &spacebound_app_class_loader;
        }
        return obj->context_class_loader;
    }
    return NULL;
}

void spacebound_thread_set_context_class_loader(void *thread, void *loader) {
    ((spacebound_thread_obj_t *)thread)->context_class_loader = loader;
}

static int is_reflection_get_caller(const spacebound_frame_t *f) {
    if (!f || !f->cls || !f->method) {
        return 0;
    }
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

void *spacebound_get_caller_class(void) {
    if (frame_count == 0) {
        return NULL;
    }
    size_t idx = frame_count;
    while (idx > 0) {
        idx--;
        if (is_reflection_get_caller(&frames[idx])) {
            continue;
        }
        break;
    }
    if (idx >= frame_count) {
        return NULL;
    }
    const spacebound_frame_t *site = &frames[idx];
    const spacebound_frame_t *pick = site;
    if (is_jdk_frame_class(site->cls) && idx > 0) {
        pick = &frames[idx - 1];
    }
    if (!pick->cls) {
        return NULL;
    }
    char binary[512];
    dotted_to_binary(pick->cls, binary, sizeof(binary));
    spacebound_class_t *meta = lookup(binary);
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
    size_t mlen = stored ? (size_t)((string_view_t *)stored)->len : 0;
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
        string_view_t *sv = stored;
        buf[pos++] = ':';
        buf[pos++] = ' ';
        memcpy(buf + pos, sv->data, (size_t)sv->len);
        pos += (size_t)sv->len;
    }
    buf[pos] = '\0';
    void *s = spacebound_new_string(buf, (int)pos);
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

// Strings and builders hold generalized UTF-8: a supplementary code point
// is one 4-byte sequence (two UTF-16 units) and an unpaired surrogate is a
// 3-byte sequence (one unit). Java indexes, lengths, and hashes count
// UTF-16 units, so every index-taking API maps units to bytes.
typedef struct {
    spacebound_class_t *cls;
    int len; // bytes
    int units; // UTF-16 length, or -1 until first computed
    char data[];
} string_t;

static string_t *string_alloc(int len) {
    string_t *s = alloc_atomic((int64_t)(sizeof(string_t) + (size_t)len + 1));
    s->cls = &spacebound_String_class;
    s->len = len;
    s->units = -1;
    s->data[len] = '\0';
    return s;
}

static int utf8_seq_len(unsigned char b) {
    if ((b & 0x80) == 0) {
        return 1;
    }
    if ((b & 0xE0) == 0xC0) {
        return 2;
    }
    if ((b & 0xF0) == 0xE0) {
        return 3;
    }
    if ((b & 0xF8) == 0xF0) {
        return 4;
    }
    return 1;
}

// Length of the sequence at p, clamped so a truncated tail counts bytewise.
static int seq_len_at(const char *p, int remaining) {
    int n = utf8_seq_len((unsigned char)p[0]);
    return n > remaining ? 1 : n;
}

static uint32_t decode_seq(const char *s, int n) {
    const unsigned char *p = (const unsigned char *)s;
    switch (n) {
    case 2:
        return ((uint32_t)(p[0] & 0x1F) << 6) | (uint32_t)(p[1] & 0x3F);
    case 3:
        return ((uint32_t)(p[0] & 0x0F) << 12) | ((uint32_t)(p[1] & 0x3F) << 6) | (uint32_t)(p[2] & 0x3F);
    case 4:
        return ((uint32_t)(p[0] & 0x07) << 18) | ((uint32_t)(p[1] & 0x3F) << 12)
            | ((uint32_t)(p[2] & 0x3F) << 6) | (uint32_t)(p[3] & 0x3F);
    default:
        return p[0];
    }
}

// Encode a code point (surrogates included) as 1-4 bytes.
static int encode_code_point(uint32_t cp, char *out) {
    if (cp < 0x80) {
        out[0] = (char)cp;
        return 1;
    }
    if (cp < 0x800) {
        out[0] = (char)(0xC0 | (cp >> 6));
        out[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    }
    if (cp < 0x10000) {
        out[0] = (char)(0xE0 | (cp >> 12));
        out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | (cp >> 18));
    out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    out[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

static int utf16_count(const char *p, int n) {
    int units = 0;
    for (int i = 0; i < n;) {
        int k = seq_len_at(p + i, n - i);
        units += k == 4 ? 2 : 1;
        i += k;
    }
    return units;
}

// Decode bytes into a malloc'd UTF-16 unit array; *count gets its length.
static uint16_t *utf16_units(const char *p, int n, int *count) {
    uint16_t *units = malloc(sizeof(uint16_t) * (size_t)(n > 0 ? n : 1));
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int out = 0;
    for (int i = 0; i < n;) {
        int k = seq_len_at(p + i, n - i);
        uint32_t cp = decode_seq(p + i, k);
        if (k == 4 && cp >= 0x10000 && cp <= 0x10FFFF) {
            units[out++] = (uint16_t)(0xD800 + ((cp - 0x10000) >> 10));
            units[out++] = (uint16_t)(0xDC00 + ((cp - 0x10000) & 0x3FF));
        } else {
            units[out++] = (uint16_t)(cp <= 0xFFFF ? cp : 0xFFFD);
        }
        i += k;
    }
    *count = out;
    return units;
}

// Bytes needed for `n` units; a high surrogate followed by a low one
// combines into one 4-byte sequence.
static int units_encode(const uint16_t *units, int n, char *out) {
    int len = 0;
    char tmp[4];
    for (int i = 0; i < n; i++) {
        uint32_t cp = units[i];
        if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < n && units[i + 1] >= 0xDC00 && units[i + 1] <= 0xDFFF) {
            cp = 0x10000 + ((cp - 0xD800) << 10) + (units[i + 1] - 0xDC00);
            i++;
        }
        int k = encode_code_point(cp, out ? out + len : tmp);
        len += k;
    }
    return len;
}

static string_t *string_from_units(const uint16_t *units, int n) {
    string_t *s = string_alloc(units_encode(units, n, NULL));
    units_encode(units, n, s->data);
    s->units = n;
    return s;
}

static int string_units(string_t *s) {
    if (s->units < 0) {
        s->units = utf16_count(s->data, s->len);
    }
    return s->units;
}

// UTF-16 unit `index` of bytes whose unit length is `units` (in range).
static int unit_at(const char *p, int n, int units, int index) {
    if (units == n) {
        return (unsigned char)p[index];
    }
    int u = 0;
    for (int i = 0; i < n;) {
        int k = seq_len_at(p + i, n - i);
        uint32_t cp = decode_seq(p + i, k);
        if (k == 4 && cp >= 0x10000 && cp <= 0x10FFFF) {
            if (u == index) {
                return 0xD800 + (int)((cp - 0x10000) >> 10);
            }
            if (u + 1 == index) {
                return 0xDC00 + (int)((cp - 0x10000) & 0x3FF);
            }
            u += 2;
        } else {
            if (u == index) {
                return cp <= 0xFFFF ? (int)cp : 0xFFFD;
            }
            u += 1;
        }
        i += k;
    }
    return 0;
}

static void throw_string_index(int index, int length) {
    char buf[96];
    snprintf(buf, sizeof(buf), "Index %d out of bounds for length %d", index, length);
    spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
}

// Interned literals (pointer equality matches JVM literal identity).
// The table is weak: the collector drops strings nothing else refers to.
typedef struct intern {
    string_t *s;
    uint32_t hash;
    struct intern *next;
} intern_t;

static intern_t **interned = NULL;
static size_t intern_buckets = 0;
static size_t intern_count = 0;

// Threads intern concurrently (`String.intern`, constant creation on
// first execution), so every find or insert holds this. Nothing under it
// allocates from the collected heap.
static pthread_mutex_t intern_mu = PTHREAD_MUTEX_INITIALIZER;

static uint32_t intern_hash(const char *p, int len) {
    uint32_t h = 2166136261u;
    for (int i = 0; i < len; i++) {
        h = (h ^ (unsigned char)p[i]) * 16777619u;
    }
    return h;
}

// Caller holds intern_mu.
static string_t *intern_find(const char *p, int len, uint32_t hash) {
    if (intern_buckets == 0) {
        return NULL;
    }
    for (intern_t *e = interned[hash & (intern_buckets - 1)]; e; e = e->next) {
        if (e->hash == hash && e->s->len == len && memcmp(e->s->data, p, (size_t)len) == 0) {
            return e->s;
        }
    }
    return NULL;
}

// The interned string equal to `s`, which becomes it if there is none.
static string_t *intern_insert(string_t *s, uint32_t hash) {
    pthread_mutex_lock(&intern_mu);
    string_t *found = intern_find(s->data, s->len, hash);
    if (found) {
        pthread_mutex_unlock(&intern_mu);
        return found;
    }
    if (intern_count >= intern_buckets) {
        size_t buckets = intern_buckets ? intern_buckets * 2 : 1024;
        intern_t **table = calloc(buckets, sizeof(intern_t *));
        if (!table) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        for (size_t i = 0; i < intern_buckets; i++) {
            intern_t *e = interned[i];
            while (e) {
                intern_t *next = e->next;
                e->next = table[e->hash & (buckets - 1)];
                table[e->hash & (buckets - 1)] = e;
                e = next;
            }
        }
        free(interned);
        interned = table;
        intern_buckets = buckets;
    }
    intern_t *e = malloc(sizeof(intern_t));
    if (!e) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    e->s = s;
    e->hash = hash;
    e->next = interned[hash & (intern_buckets - 1)];
    interned[hash & (intern_buckets - 1)] = e;
    intern_count++;
    pthread_mutex_unlock(&intern_mu);
    return s;
}

void *spacebound_new_string(const char *utf8, int len) {
    uint32_t hash = intern_hash(utf8, len);
    pthread_mutex_lock(&intern_mu);
    string_t *found = intern_find(utf8, len, hash);
    pthread_mutex_unlock(&intern_mu);
    if (found) {
        return found;
    }
    string_t *s = string_alloc(len);
    memcpy(s->data, utf8, (size_t)len);
    return intern_insert(s, hash);
}

static void *string_of(const char *cstr) {
    return spacebound_new_string(cstr, (int)strlen(cstr));
}

int spacebound_string_length(void *v) {
    return v ? string_units(v) : 0;
}

int spacebound_string_charat(void *v, int index) {
    string_t *s = v;
    if (!s) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    int units = string_units(s);
    if (index < 0 || index >= units) {
        throw_string_index(index, units);
        return 0;
    }
    return unit_at(s->data, s->len, units, index);
}

// String.indexOf(int ch, int from): a supplementary `ch` matches its
// surrogate pair. Returns a UTF-16 index.
int spacebound_string_indexof(void *v, int ch, int from) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    string_t *s = v;
    int units = string_units(s);
    if (from < 0) {
        from = 0;
    }
    if (from >= units || ch < 0 || ch > 0x10FFFF) {
        return -1;
    }
    if (units == s->len) {
        if (ch > 0x7F) {
            return -1;
        }
        const char *hit = memchr(s->data + from, ch, (size_t)(s->len - from));
        return hit ? (int)(hit - s->data) : -1;
    }
    int n = 0;
    uint16_t *u = utf16_units(s->data, s->len, &n);
    int found = -1;
    for (int i = from; i < n && found < 0; i++) {
        if (ch < 0x10000) {
            if (u[i] == ch) {
                found = i;
            }
        } else if (i + 1 < n && u[i] == 0xD800 + ((ch - 0x10000) >> 10)
                   && u[i + 1] == 0xDC00 + ((ch - 0x10000) & 0x3FF)) {
            found = i;
        }
    }
    free(u);
    return found;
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
    if (s->len == 0 || count == 0) {
        return spacebound_new_string("", 0);
    }
    if (s->len > 2147483647 / count) {
        spacebound_throw_builtin(
            "java/lang/OutOfMemoryError", "Required length exceeds implementation limit");
        return NULL;
    }
    int n = s->len * count;
    string_t *out = string_alloc(n);
    for (int i = 0; i < count; i++) {
        memcpy(out->data + (size_t)i * (size_t)s->len, s->data, (size_t)s->len);
    }
    return out;
}

void *spacebound_string_substring(void *v, int begin, int end) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = v;
    int units = string_units(s);
    if (begin < 0 || end > units || begin > end) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, units);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
        return NULL;
    }
    if (begin == 0 && end == units) {
        return s;
    }
    // A substring is a new String, never an interned literal.
    if (units == s->len) {
        string_t *out = string_alloc(end - begin);
        memcpy(out->data, s->data + begin, (size_t)(end - begin));
        out->units = end - begin;
        return out;
    }
    int n = 0;
    uint16_t *u = utf16_units(s->data, s->len, &n);
    string_t *out = string_from_units(u + begin, end - begin);
    free(u);
    return out;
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
    string_t *x = a;
    string_t *y = b;
    int xl = x->len;
    int yl = y->len;
    string_t *s = string_alloc(xl + yl);
    memcpy(s->data, x->data, (size_t)xl);
    memcpy(s->data + xl, y->data, (size_t)yl);
    // Concatenation results are fresh values; bypass interning by direct alloc.
    // (spacebound_new_string would intern; keep identity simple here.)
    return s;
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
    return x->len == y->len && memcmp(x->data, y->data, (size_t)x->len) == 0;
}

// Java String.hashCode: s[0]*31^(n-1) + ... over UTF-16 units.
int spacebound_string_hash(void *v) {
    string_t *s = v;
    if (!s) {
        return 0;
    }
    uint32_t h = 0;
    if (string_units(s) == s->len) {
        for (int i = 0; i < s->len; i++) {
            h = 31 * h + (unsigned char)s->data[i];
        }
        return (int)h;
    }
    int n = 0;
    uint16_t *u = utf16_units(s->data, s->len, &n);
    for (int i = 0; i < n; i++) {
        h = 31 * h + u[i];
    }
    free(u);
    return (int)h;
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

static int unit_is_java_whitespace(int u);

int spacebound_string_isblank(void *v) {
    string_t *s = v;
    if (!s || s->len == 0) {
        return 1;
    }
    int n = string_units(s);
    for (int i = 0; i < n; i++) {
        if (!unit_is_java_whitespace(unit_at(s->data, s->len, n, i))) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_string_valueof_int(int v) {
    char buf[32];
    snprintf(buf, sizeof(buf), "%d", v);
    return string_of(buf);
}

void *spacebound_string_valueof_long(long long v) {
    char buf[32];
    snprintf(buf, sizeof(buf), "%lld", v);
    return string_of(buf);
}

void *spacebound_string_valueof_float(unsigned bits) {
    float f;
    memcpy(&f, &bits, sizeof(f));
    char buf[64];
    format_fp(buf, sizeof(buf), (double)f, 1);
    return string_of(buf);
}

void *spacebound_string_valueof_double(unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    char buf[64];
    format_fp(buf, sizeof(buf), d, 0);
    return string_of(buf);
}

void *spacebound_string_valueof_bool(int v) {
    return string_of(v ? "true" : "false");
}

void *spacebound_string_valueof_char(int v) {
    char buf[4];
    int n = encode_code_point((uint32_t)v & 0xffffu, buf);
    return spacebound_new_string(buf, n);
}

void *spacebound_string_null(void) {
    return string_of("null");
}

void *spacebound_concat(const char *recipe, void **consts, int nconsts, void **args, int nargs) {
    // First pass: measure.
    size_t total = 0;
    int ai = 0;
    int ci = 0;
    for (const char *p = recipe; *p; p++) {
        if (*p == '\001') {
            string_t *s = ai < nargs ? args[ai++] : NULL;
            total += s ? (size_t)s->len : 4;
        } else if (*p == '\002') {
            string_t *s = ci < nconsts ? consts[ci++] : NULL;
            total += s ? (size_t)s->len : 0;
        } else {
            total += 1;
        }
    }
    string_t *out = string_alloc((int)total);
    char *dst = out->data;
    ai = 0;
    ci = 0;
    for (const char *p = recipe; *p; p++) {
        if (*p == '\001') {
            string_t *s = ai < nargs ? args[ai++] : NULL;
            if (s) {
                memcpy(dst, s->data, (size_t)s->len);
                dst += s->len;
            } else {
                memcpy(dst, "null", 4);
                dst += 4;
            }
        } else if (*p == '\002') {
            string_t *s = ci < nconsts ? consts[ci++] : NULL;
            if (s) {
                memcpy(dst, s->data, (size_t)s->len);
                dst += s->len;
            }
        } else {
            *dst++ = *p;
        }
    }
    *dst = '\0';
    return out;
}

// ---------------------------------------------------------------------------
// StringBuilder.
// ---------------------------------------------------------------------------

// Same generalized UTF-8 as String; `units` tracks the Java length.
typedef struct {
    spacebound_class_t *cls;
    int len; // bytes
    int cap;
    char *buf;
    int units;
    int ascii; // every byte < 0x80, so unit and byte indexes agree
    int ccap; // Java capacity, in UTF-16 units
} sb_t;

static void sb_note_units(sb_t *sb) {
    if (sb->units <= sb->ccap) {
        return;
    }
    int next = sb->ccap * 2 + 2;
    if (next < sb->units) {
        next = sb->units;
    }
    sb->ccap = next;
}

static void sb_recount(sb_t *sb) {
    sb->ascii = 1;
    for (int i = 0; i < sb->len; i++) {
        if ((unsigned char)sb->buf[i] >= 0x80) {
            sb->ascii = 0;
            break;
        }
    }
    sb->units = sb->ascii ? sb->len : utf16_count(sb->buf, sb->len);
}

static void sb_reserve(sb_t *sb, int extra) {
    if (sb->len + extra <= sb->cap) {
        return;
    }
    int next = sb->cap == 0 ? 16 : sb->cap * 2;
    while (next < sb->len + extra) {
        next *= 2;
    }
    char *grown = realloc(sb->buf, (size_t)next);
    if (!grown) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    sb->buf = grown;
    sb->cap = next;
    sb_gc_note_external((size_t)next);
}

static void sb_put(sb_t *sb, const char *bytes, int n) {
    sb_reserve(sb, n);
    memcpy(sb->buf + sb->len, bytes, (size_t)n);
    sb->len += n;
    int ascii = 1;
    for (int i = 0; i < n; i++) {
        if ((unsigned char)bytes[i] >= 0x80) {
            ascii = 0;
            break;
        }
    }
    sb->units += ascii ? n : utf16_count(bytes, n);
    sb->ascii = sb->ascii && ascii;
    sb_note_units(sb);
}

// Replace the contents with `n` UTF-16 units.
static void sb_set_units(sb_t *sb, const uint16_t *units, int n) {
    int bytes = units_encode(units, n, NULL);
    sb->len = 0;
    sb_reserve(sb, bytes);
    units_encode(units, n, sb->buf);
    sb->len = bytes;
    sb_recount(sb);
    sb_note_units(sb);
}

void *spacebound_sb_new(void) {
    sb_t *sb = alloc_native(sizeof(sb_t));
    // Builders carry metadata so Object-typed dynamic dispatch can
    // recognize them; they still have no vtable (see below).
    sb->cls = &spacebound_StringBuilder_class;
    sb->len = 0;
    sb->cap = 16;
    sb->buf = malloc(16);
    if (!sb->buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    sb->units = 0;
    sb->ascii = 1;
    sb->ccap = 16;
    return sb;
}

void *spacebound_string_buffer_new(void) {
    sb_t *sb = spacebound_sb_new();
    sb->cls = &spacebound_StringBuffer_class;
    return sb;
}

void spacebound_sb_init_capacity(void *sb, int capacity) {
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (capacity < 0) {
        char buf[32];
        snprintf(buf, sizeof(buf), "%d", capacity);
        spacebound_throw_builtin("java/lang/NegativeArraySizeException", buf);
        return;
    }
    sb_t *s = sb;
    s->ccap = capacity;
    if (capacity == 0) {
        return;
    }
    if (capacity <= s->cap) {
        return;
    }
    char *buf = realloc(s->buf, (size_t)capacity);
    if (!buf) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", "StringBuilder");
        return;
    }
    s->buf = buf;
    s->cap = capacity;
    sb_gc_note_external((size_t)capacity);
}

void spacebound_sb_init_string(void *sb, void *text) {
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (!text) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"str\" is null");
        return;
    }
    string_t *s = text;
    int units = string_units(s);
    int cap = units < 2147483647 - 16 ? units + 16 : 2147483647;
    sb_t *b = sb;
    b->ccap = cap;
    if (cap > b->cap) {
        char *buf = realloc(b->buf, (size_t)cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        b->buf = buf;
        b->cap = cap;
        sb_gc_note_external((size_t)cap);
    }
    spacebound_sb_append_string(sb, text);
}

void spacebound_sb_append_string(void *v, void *s) {
    sb_t *sb = v;
    string_t *x = s;
    if (!x) {
        sb_put(sb, "null", 4);
    } else {
        sb_put(sb, x->data, x->len);
    }
}

void spacebound_sb_append_int(void *v, int x) {
    char buf[32];
    snprintf(buf, sizeof(buf), "%d", x);
    sb_put(v, buf, (int)strlen(buf));
}

void spacebound_sb_append_long(void *v, long long x) {
    char buf[32];
    snprintf(buf, sizeof(buf), "%lld", x);
    sb_put(v, buf, (int)strlen(buf));
}

void spacebound_sb_append_bool(void *v, int x) {
    sb_put(v, x ? "true" : "false", x ? 4 : 5);
}

void spacebound_sb_append_char(void *v, int x) {
    sb_t *sb = v;
    uint32_t unit = (uint32_t)x & 0xffffu;
    const unsigned char *end = (const unsigned char *)sb->buf + sb->len;
    // A low surrogate after a lone high surrogate completes the pair.
    if (unit >= 0xDC00 && unit <= 0xDFFF && sb->len >= 3 && end[-3] == 0xED && (end[-2] & 0xF0) == 0xA0) {
        uint32_t high = decode_seq((const char *)end - 3, 3);
        sb->len -= 3;
        sb->units -= 1;
        char buf[4];
        int n = encode_code_point(0x10000 + ((high - 0xD800) << 10) + (unit - 0xDC00), buf);
        sb_put(sb, buf, n);
        return;
    }
    char buf[4];
    int n = encode_code_point(unit, buf);
    sb_put(sb, buf, n);
}

void spacebound_sb_append_object(void *v, void *o) {
    if (!o) {
        sb_put(v, "null", 4);
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)o;
    if (meta == &spacebound_String_class) {
        string_t *x = o;
        sb_put(v, x->data, x->len);
        return;
    }
    // Only Object.toString's default shape is reachable here; overrides
    // are dispatched by generated code before falling back to this path.
    void *s = spacebound_object_tostring(o);
    string_t *x = s;
    sb_put(v, x->data, x->len);
}

void *spacebound_sb_tostring(void *v) {
    sb_t *sb = v;
    string_t *s = string_alloc(sb ? sb->len : 0);
    if (sb && sb->len > 0) {
        memcpy(s->data, sb->buf, (size_t)sb->len);
    }
    return s;
}

static void reject_charsequence(void *obj) {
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

int spacebound_sb_length(void *v) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((sb_t *)v)->units;
}

int spacebound_sb_charat(void *v, int index) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    sb_t *sb = v;
    if (index < 0 || index >= sb->units) {
        throw_string_index(index, sb->units);
        return 0;
    }
    return unit_at(sb->buf, sb->len, sb->units, index);
}

void spacebound_sb_set_length(void *v, int new_length) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    sb_t *sb = v;
    if (new_length < 0) {
        char buf[80];
        snprintf(buf, sizeof(buf), "String index out of range: %d", new_length);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
        return;
    }
    if (new_length <= sb->units) {
        if (sb->ascii) {
            sb->len = new_length;
            sb->units = new_length;
            return;
        }
        int n = 0;
        uint16_t *u = utf16_units(sb->buf, sb->len, &n);
        sb_set_units(sb, u, new_length);
        free(u);
        return;
    }
    while (sb->units < new_length) {
        char zero = 0;
        sb_put(sb, &zero, 1);
    }
}

void spacebound_sb_set_charat(void *v, int index, int ch) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    sb_t *sb = v;
    if (index < 0 || index >= sb->units) {
        throw_string_index(index, sb->units);
        return;
    }
    if (sb->ascii && (ch & 0xffff) < 0x80) {
        sb->buf[index] = (char)ch;
        return;
    }
    int n = 0;
    uint16_t *u = utf16_units(sb->buf, sb->len, &n);
    u[index] = (uint16_t)ch;
    sb_set_units(sb, u, n);
    free(u);
}

void spacebound_sb_repeat(void *v, int code_point, int count) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (count < 0) {
        char buf[64];
        snprintf(buf, sizeof(buf), "count is negative: %d", count);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    if (count == 0) {
        return;
    }
    if (code_point < 0 || code_point > 0x10FFFF) {
        char buf[80];
        snprintf(buf, sizeof(buf), "Not a valid Unicode code point: 0x%X", (unsigned)code_point);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    sb_t *sb = v;
    char buf[4];
    int n = encode_code_point((uint32_t)code_point, buf);
    int width = code_point >= 0x10000 ? 2 : 1;
    if ((int64_t)sb->units + (int64_t)count * width > 2147483647 || (int64_t)sb->len + (int64_t)count * n > 2147483647) {
        spacebound_throw_builtin(
            "java/lang/OutOfMemoryError", "Required length exceeds implementation limit");
        return;
    }
    sb_reserve(sb, count * n);
    for (int i = 0; i < count; i++) {
        sb_put(sb, buf, n);
    }
}

// A string or builder as it is, and the text of a CharSequence that compiled
// code defines. NULL with an exception pending.
static void *cs_text(void *cs) {
    if (!cs) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class || spacebound_is_builder_class(meta)) {
        return cs;
    }
    if (!meta->vtable) {
        reject_charsequence(cs);
        return NULL;
    }
    void *text = spacebound_virtual_tostring(cs);
    return spacebound_pending ? NULL : text;
}

int spacebound_cs_length(void *cs) {
    cs = cs_text(cs);
    if (!cs) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class) {
        return spacebound_string_length(cs);
    }
    if (spacebound_is_builder_class(meta)) {
        return ((sb_t *)cs)->units;
    }
    return 0;
}

int spacebound_cs_charat(void *cs, int index) {
    cs = cs_text(cs);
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
    cs = cs_text(cs);
    if (!cs) {
        return NULL;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class) {
        return spacebound_string_substring(cs, start, end);
    }
    if (spacebound_is_builder_class(meta)) {
        sb_t *sb = cs;
        if (start < 0 || start > end || end > sb->units) {
            char buf[96];
            snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", start, end, sb->units);
            spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
            return NULL;
        }
        if (start == end) {
            return spacebound_new_string("", 0);
        }
        if (sb->ascii) {
            string_t *out = string_alloc(end - start);
            memcpy(out->data, sb->buf + start, (size_t)(end - start));
            out->units = end - start;
            return out;
        }
        int n = 0;
        uint16_t *u = utf16_units(sb->buf, sb->len, &n);
        string_t *out = string_from_units(u + start, end - start);
        free(u);
        return out;
    }
    return NULL;
}

void *spacebound_cs_tostring(void *cs) {
    cs = cs_text(cs);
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

void spacebound_sb_append_subsequence(void *sb, void *cs, int start, int end) {
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_class_t *dst_meta = *(spacebound_class_t **)sb;
    if (!spacebound_is_builder_class(dst_meta)) {
        reject_charsequence(sb);
        return;
    }
    cs = cs ? cs_text(cs) : spacebound_new_string("null", 4);
    if (!cs) {
        return;
    }
    int n = spacebound_cs_length(cs);
    if (start < 0 || start > end || end > n) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", start, end, n);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    const char *bytes = meta == &spacebound_String_class ? ((string_t *)cs)->data : ((sb_t *)cs)->buf;
    int len = meta == &spacebound_String_class ? ((string_t *)cs)->len : ((sb_t *)cs)->len;
    if (len == n) {
        sb_put(sb, bytes + start, end - start);
        return;
    }
    int count = 0;
    uint16_t *u = utf16_units(bytes, len, &count);
    for (int i = start; i < end; i++) {
        spacebound_sb_append_char(sb, u[i]);
    }
    free(u);
}

static void sb_append_builder(sb_t *dst, sb_t *src) {
    if (!src || src->len == 0) {
        return;
    }
    if (src == dst) {
        int n = src->len;
        char *tmp = malloc((size_t)n);
        if (!tmp) {
            spacebound_throw_builtin("java/lang/OutOfMemoryError", "StringBuilder append");
            return;
        }
        memcpy(tmp, src->buf, (size_t)n);
        sb_put(dst, tmp, n);
        free(tmp);
        return;
    }
    sb_put(dst, src->buf, src->len);
}

void spacebound_sb_append_charsequence(void *v, void *cs) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_class_t *dst_meta = *(spacebound_class_t **)v;
    if (!spacebound_is_builder_class(dst_meta)) {
        reject_charsequence(v);
        return;
    }
    if (!cs) {
        sb_put(v, "null", 4);
        return;
    }
    cs = cs_text(cs);
    if (!cs) {
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class) {
        spacebound_sb_append_string(v, cs);
        return;
    }
    sb_append_builder(v, cs);
}

void spacebound_sb_append_appendable_char(void *v, int ch) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)v;
    if (!spacebound_is_builder_class(meta)) {
        reject_charsequence(v);
        return;
    }
    spacebound_sb_append_char(v, ch);
}

void *spacebound_line_separator(void) {
    return spacebound_new_string("\n", 1);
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

static void sysprop_seed(void) {
    if (sysprop_ready) {
        return;
    }
    sysprop_ready = 1;
    // Values match the JDK 21 process properties ordinary code reads on
    // this macOS host. user.dir and the temp directory come from the process.
    sysprop_put_lit("line.separator", "\n");
    sysprop_put_lit("file.separator", "/");
    sysprop_put_lit("path.separator", ":");
    sysprop_put_lit("file.encoding", "UTF-8");
    sysprop_put_lit("native.encoding", "UTF-8");
    sysprop_put_lit("sun.jnu.encoding", "UTF-8");
    sysprop_put_lit("stdout.encoding", "UTF-8");
    sysprop_put_lit("stderr.encoding", "UTF-8");
    sysprop_put_lit("os.name", "Mac OS X");
    sysprop_put_lit("os.arch", "aarch64");
    sysprop_put_lit("os.version", "27.3");
    sysprop_put_lit("user.language", "en");
    sysprop_put_lit("user.country", "MX");
    sysprop_put_lit("java.version", "21.0.11");
    sysprop_put_lit("java.class.version", "65.0");
    sysprop_put_lit("java.home", "/Users/alex/.sdkman/candidates/java/21.0.11-oracle");
    char cwd[PATH_MAX];
    if (getcwd(cwd, sizeof(cwd))) {
        sysprop_put_lit("user.dir", cwd);
    }
    const char *home = getenv("HOME");
    if (home) {
        sysprop_put_lit("user.home", home);
    }
    const char *user = getenv("USER");
    if (user) {
        sysprop_put_lit("user.name", user);
    }
    const char *tmp = getenv("TMPDIR");
    if (!tmp || !tmp[0]) {
        tmp = "/tmp";
    }
    sysprop_put_lit("java.io.tmpdir", tmp);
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
    spacebound_stackwalker_obj_t *w = spacebound_alloc(sizeof(spacebound_stackwalker_obj_t));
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

typedef struct {
    spacebound_class_t *cls; // synthesized per (element, dims)
    int32_t length;
    int32_t reserved;
} array_header_t;

#define ARRAY_DATA(a) ((char *)(a) + sizeof(array_header_t))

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
        return spacebound_new_string("", 0);
    }
    char *buf = malloc((size_t)length * 2);
    if (!buf) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", "latin1 string");
        return NULL;
    }
    // Byte arrays use the runtime's 4-byte element stride. The low 8 bits
    // are the Latin-1 value (bastore truncates into an i32 slot); values
    // above 0x7F take two UTF-8 bytes.
    int32_t *elems = (int32_t *)ARRAY_DATA(array);
    int n = 0;
    for (int i = 0; i < length; i++) {
        n += encode_code_point((uint32_t)(elems[i] & 0xff), buf + n);
    }
    void *s = spacebound_new_string(buf, n);
    free(buf);
    return s;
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
    int total = pre->len + suf->len;
    if (count > 0) {
        total += del->len * (count - 1);
    }
    for (int i = 0; i < count; i++) {
        if (!slots[i]) {
            spacebound_throw_builtin("java/lang/NullPointerException", NULL);
            return NULL;
        }
        total += ((string_t *)slots[i])->len;
    }
    string_t *out = string_alloc(total);
    char *p = out->data;
    memcpy(p, pre->data, (size_t)pre->len);
    p += pre->len;
    for (int i = 0; i < count; i++) {
        if (i > 0) {
            memcpy(p, del->data, (size_t)del->len);
            p += del->len;
        }
        string_t *piece = slots[i];
        memcpy(p, piece->data, (size_t)piece->len);
        p += piece->len;
    }
    memcpy(p, suf->data, (size_t)suf->len);
    return out;
}

void *spacebound_string_from_bytes_and_coder(void *array, int coder) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (coder != 0) {
        spacebound_throw_builtin("java/lang/InternalError", "UTF-16 String value is not representable");
        return NULL;
    }
    return spacebound_string_from_latin1_bytes(array);
}

void spacebound_sb_append_chars(void *sb, void *chars) {
    if (!sb || !chars) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    array_header_t *header = chars;
    spacebound_sb_append_chars_range(sb, chars, 0, header->length);
}

void spacebound_sb_append_chars_range(void *sb, void *chars, int offset, int len) {
    if (!sb || !chars) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    array_header_t *header = chars;
    int length = header->length;
    // iadd wraps. checkFromToIndex sees that wrapped end.
    int end = offset + len;
    if (offset < 0 || offset > end || end > length) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", offset, end, length);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return;
    }
    int32_t *elems = (int32_t *)ARRAY_DATA(chars);
    for (int i = offset; i < end; i++) {
        spacebound_sb_append_char(sb, elems[i]);
    }
}

void *spacebound_new_primitive_array(int code, int length);

void *spacebound_string_to_chars(void *v) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = v;
    const unsigned char *p = (const unsigned char *)s->data;
    int units = 0;
    for (int i = 0; i < s->len;) {
        int need = utf8_seq_len(p[i]);
        if (need > s->len - i) {
            need = 1;
        }
        units += need == 4 ? 2 : 1;
        i += need;
    }
    void *array = spacebound_new_primitive_array('C', units);
    if (!array || spacebound_pending) {
        return NULL;
    }
    int32_t *elems = (int32_t *)ARRAY_DATA(array);
    int out = 0;
    for (int i = 0; i < s->len;) {
        int need = utf8_seq_len(p[i]);
        if (need > s->len - i) {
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
    ((int32_t *)ARRAY_DATA(array))[index] = value & 0xff;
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
        if ((size_t)s->len == n && memcmp(s->data, table[i].name, n) == 0) {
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

typedef struct arrayclass {
    spacebound_class_t base;
    struct arrayclass *next;
} arrayclass_t;

static arrayclass_t *array_classes = NULL;

static spacebound_class_t *array_class_for(const char *elem_desc, int is_ref, int dims) {
    // Canonical name: "[I", "[[J", "[Ljava/lang/String;", ...
    char name[512];
    int pos = 0;
    for (int i = 0; i < dims && pos < 500; i++) {
        name[pos++] = '[';
    }
    if (is_ref) {
        pos += snprintf(name + pos, sizeof(name) - (size_t)pos, "L%s;", elem_desc);
    } else {
        name[pos++] = elem_desc[0];
    }
    name[pos] = '\0';
    for (arrayclass_t *c = array_classes; c; c = c->next) {
        if (strcmp(c->base.name, name) == 0) {
            return &c->base;
        }
    }
    arrayclass_t *c = malloc(sizeof(arrayclass_t) + (size_t)pos + 1);
    if (!c) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    char *stored = (char *)(c + 1);
    memcpy(stored, name, (size_t)pos + 1);
    c->base.cls = CLASS_HEADER;
    c->base.name = stored;
    c->base.super = &spacebound_Object_class;
    c->base.vtable = NULL;
    c->base.vtable_len = 0;
    c->base.gc_refs = NULL;
    c->next = array_classes;
    array_classes = c;
    // Register for subclass walks.
    spacebound_register_class(&c->base);
    return &c->base;
}

// True for synthesized array classes (all have NULL vtables and answer
// the Object defaults for toString/hashCode/equals, matching the JVM).
int spacebound_is_array_class(void *meta) {
    for (arrayclass_t *c = array_classes; c; c = c->next) {
        if (meta == &c->base) {
            return 1;
        }
    }
    return 0;
}

void *spacebound_new_primitive_array(int code, int length) {
    if (length < 0) {
        throw_negative_array_size(length);
        return NULL;
    }
    int elem_size = 4;
    switch (code) {
    case 'J':
        elem_size = 8;
        break;
    case 'Z':
    case 'B':
    case 'C':
    case 'S':
    case 'I':
    case 'F':
        elem_size = 4;
        break;
    case 'D':
        elem_size = 8;
        break;
    default:
        spacebound_throw_builtin("java/lang/InternalError", "bad primitive array");
        return NULL;
    }
    char desc[2] = {(char)code, '\0'};
    spacebound_class_t *cls = array_class_for(desc, 0, 1);
    uint8_t *mem = alloc_atomic((int64_t)(sizeof(array_header_t) + (size_t)elem_size * (size_t)length));
    ((array_header_t *)mem)->cls = cls;
    ((array_header_t *)mem)->length = length;
    return mem;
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

void *spacebound_new_objarray(spacebound_class_t *elem, int length) {
    if (length < 0) {
        throw_negative_array_size(length);
        return NULL;
    }
    spacebound_class_t *cls = array_class_for(
        elem ? elem->name : "java/lang/Object", elem != NULL, 1);
    uint8_t *mem = spacebound_alloc(sizeof(array_header_t) + sizeof(void *) * (size_t)length);
    ((array_header_t *)mem)->cls = cls;
    ((array_header_t *)mem)->length = length;
    return mem;
}

void *spacebound_main_args(int argc, char **argv) {
    int count = argc > 1 ? argc - 1 : 0;
    uint8_t *array = spacebound_new_objarray(&spacebound_String_class, count);
    void **elements = (void **)(array + sizeof(array_header_t));
    for (int i = 0; i < count; i++) {
        int len = (int)strlen(argv[i + 1]);
        string_t *s = string_alloc(len);
        memcpy(s->data, argv[i + 1], (size_t)len);
        elements[i] = s;
    }
    return array;
}

static int array_length_of(void *array) {
    return ((array_header_t *)array)->length;
}

static void normalize_class_target(const char *target, char *out, size_t outsz) {
    if (!target || outsz == 0) {
        if (outsz > 0) {
            out[0] = '\0';
        }
        return;
    }
    size_t len = strlen(target);
    if (len >= 3 && target[0] == 'L' && target[len - 1] == ';') {
        size_t n = len - 2;
        if (n >= outsz) {
            n = outsz - 1;
        }
        memcpy(out, target + 1, n);
        out[n] = '\0';
        return;
    }
    strncpy(out, target, outsz - 1);
    out[outsz - 1] = '\0';
}

static int proxy_instanceof(spacebound_dynamic_proxy_t *p, const char *target) {
    if (strcmp(target, "java/lang/Object") == 0) {
        return 1;
    }
    for (int i = 0; i < p->nifaces; i++) {
        spacebound_class_t *iface = p->ifaces[i];
        if (!iface || !iface->name) {
            continue;
        }
        if (strcmp(iface->name, target) == 0) {
            return 1;
        }
        if (spacebound_is_subclass(iface->name, target) || spacebound_is_subclass(target, iface->name)) {
            return 1;
        }
    }
    return 0;
}

int spacebound_object_is_dynamic_proxy(void *obj) {
    if (!obj) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    return meta == &spacebound_DynamicProxy_class;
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

int spacebound_instanceof(void *obj, const char *target) {
    if (!obj) {
        return 0;
    }
    if (spacebound_object_is_dynamic_proxy(obj)) {
        char normalized[512];
        normalize_class_target(target, normalized, sizeof(normalized));
        return proxy_instanceof((spacebound_dynamic_proxy_t *)obj, normalized);
    }
    char normalized[512];
    normalize_class_target(target, normalized, sizeof(normalized));
    target = normalized;
    // Array targets ("[I", "[[Ljava/lang/String;", ...).
    if (target[0] == '[') {
        spacebound_class_t *meta = *(spacebound_class_t **)obj;
        if (!meta || !meta->name || meta->name[0] != '[') {
            return 0;
        }
        // Exact dimensionality required; covariance on the element.
        const char *a = meta->name;
        const char *b = target;
        while (*a == '[' && *b == '[') {
            a++;
            b++;
        }
        if (*a == '[' || *b == '[') {
            return 0;
        }
        if (*a == 'L' && *b == 'L') {
            // Strip trailing ';' for the subclass check.
            char an[512];
            char bn[512];
            snprintf(an, sizeof(an), "%s", a + 1);
            snprintf(bn, sizeof(bn), "%s", b + 1);
            an[strcspn(an, ";")] = '\0';
            bn[strcspn(bn, ";")] = '\0';
            return spacebound_is_subclass(an, bn);
        }
        return strcmp(a, b) == 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    if (!meta || !meta->name) {
        return 0;
    }
    return spacebound_is_subclass(meta->name, target);
}

static void dotted_binary(const char *binary, char *out, size_t outsz) {
    size_t i = 0;
    if (!binary || outsz == 0) {
        return;
    }
    for (; binary[i] && i + 1 < outsz; i++) {
        out[i] = binary[i] == '/' ? '.' : binary[i];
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
        char normalized[512];
        normalize_class_target(target, normalized, sizeof(normalized));
        const char *source = cast_source_binary(obj);
        char source_dot[512];
        char target_dot[512];
        dotted_binary(source, source_dot, sizeof(source_dot));
        dotted_binary(normalized[0] ? normalized : (target ? target : "java/lang/Object"), target_dot,
                      sizeof(target_dot));
        class_origin_t source_origin = origin_of_binary(source);
        class_origin_t target_origin = origin_of_binary(normalized[0] ? normalized : target);
        int same_module = source_origin.loader == target_origin.loader
            && ((source_origin.module == NULL && target_origin.module == NULL)
                || (source_origin.module && target_origin.module
                    && strcmp(source_origin.module, target_origin.module) == 0));
        char detail[1400];
        if (same_module) {
            if (source_origin.module) {
                snprintf(detail, sizeof(detail), "%s and %s are in module %s of loader '%s'", source_dot,
                         target_dot, source_origin.module, origin_loader_name(source_origin.loader));
            } else {
                snprintf(detail, sizeof(detail), "%s and %s are in unnamed module of loader '%s'", source_dot,
                         target_dot, origin_loader_name(source_origin.loader));
            }
        } else {
            char left[640];
            char right[640];
            describe_origin(left, sizeof(left), source_dot, source_origin);
            describe_origin(right, sizeof(right), target_dot, target_origin);
            snprintf(detail, sizeof(detail), "%s; %s", left, right);
        }
        char message[2048];
        snprintf(message, sizeof(message), "class %s cannot be cast to class %s (%s)", source_dot, target_dot,
                 detail);
        spacebound_throw_builtin("java/lang/ClassCastException", message);
    }
}

// Whether a non-null `value` may be stored into reference array `array`.
static int array_store_ok(void *array, void *value) {
    spacebound_class_t *meta = *(spacebound_class_t **)array;
    // Element descriptor sits after the leading '[' (single dimension here;
    // Nested refs use multianewarray or anewarray of an array type).
    const char *elem = (meta && meta->name && meta->name[0] == '[') ? meta->name + 1 : NULL;
    int ok = 0;
    if (elem && elem[0] == 'L') {
        char en[512];
        snprintf(en, sizeof(en), "%s", elem + 1);
        en[strcspn(en, ";")] = '\0';
        spacebound_class_t *vmeta = *(spacebound_class_t **)value;
        ok = spacebound_is_subclass((vmeta && vmeta->name) ? vmeta->name : "", en);
    } else if (elem && elem[0] == '[') {
        // Array of arrays: the value must be an array of the component type
        // (`anewarray` of `[C` stores a `char[]` into a `char[][]`).
        ok = spacebound_instanceof(value, elem);
    } else {
        // Primitive array holding a reference: impossible via checkcast
        // rules, but stay strict.
        ok = 0;
    }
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
    if (!array_store_ok(array, value)) {
        // The JVM names the stored value's class: "java.lang.Integer", "[I".
        spacebound_class_t *vmeta = *(spacebound_class_t **)value;
        char dotted[256];
        snprintf(dotted, sizeof(dotted), "%s", vmeta && vmeta->name ? vmeta->name : "java/lang/Object");
        for (char *c = dotted; *c; c++) {
            *c = *c == '/' ? '.' : *c;
        }
        spacebound_throw_builtin("java/lang/ArrayStoreException", dotted);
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
        if (n >= 500) {
            return NULL;
        }
        char buf[512];
        memcpy(buf, start, n);
        buf[n] = '\0';
        return array_class_for(buf, 1, dims);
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
        char elem[512];
        if (*p == 'L') {
            const char *start = p + 1;
            const char *semi = strchr(start, ';');
            if (!semi || semi == start) {
                return -1;
            }
            size_t n = (size_t)(semi - start);
            if (n >= sizeof(elem)) {
                return -1;
            }
            memcpy(elem, start, n);
            elem[n] = '\0';
            if (write_simple_name(elem, buf, cap) < 0) {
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
    char buf[512];
    int j = 0;
    for (int i = 0; i < s->len && j < (int)sizeof(buf) - 1; i++) {
        char c = s->data[i];
        if (c == '.') {
            c = '/';
        }
        buf[j++] = c;
    }
    buf[j] = '\0';
    spacebound_class_t *found = lookup(buf);
    if (!found && buf[0] == '[') {
        found = spacebound_array_class(buf);
    }
    if (!found) {
        throw_builtin_message("java/lang/ClassNotFoundException", nameStr);
        return NULL;
    }
    return found;
}

void *spacebound_loader_app(void) {
    return &spacebound_app_class_loader;
}

void *spacebound_loader_platform(void) {
    return &spacebound_platform_class_loader;
}

// Modules of the JDK and the unnamed module of the application. Every class
// finds its module here, so the same module is always the same object.
typedef struct {
    spacebound_class_t *cls;
    const char *name; // NULL for an unnamed module
    void *loader;
} module_t;

spacebound_class_t spacebound_Module_class = {CLASS_HEADER, "java/lang/Module", &spacebound_Object_class, NULL, 0};

static module_t app_module = {&spacebound_Module_class, NULL, &spacebound_app_class_loader};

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
    module_t *module = spacebound_alloc(sizeof(module_t));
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
    return spacebound_new_string(text, n);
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
    module_part_t *part = spacebound_alloc(sizeof(module_part_t));
    part->cls = cls;
    part->name = name;
    return part;
}

void *spacebound_module_finder(void) {
    static void *finder[] = {&module_finder_class};
    return finder;
}

void *spacebound_module_layer(void) {
    static void *layer[] = {&module_layer_class};
    return layer;
}

void *spacebound_module_configuration(void *layer) {
    (void)layer;
    static void *configuration[] = {&module_configuration_class};
    return configuration;
}

// Object[] with a part for each module that the receiver knows.
void *spacebound_module_parts(void *receiver) {
    int is_finder = *(spacebound_class_t **)receiver == &module_finder_class;
    int all = (int)(sizeof(jdk_modules) / sizeof(jdk_modules[0]));
    int count = 0;
    for (int i = 0; i < all; i++) {
        count += is_finder || jdk_modules[i].in_boot_layer;
    }
    void *array = spacebound_new_objarray(&spacebound_Object_class, count);
    void **parts = (void **)ARRAY_DATA(array);
    int next = 0;
    for (int i = 0; i < all; i++) {
        if (is_finder || jdk_modules[i].in_boot_layer) {
            parts[next++] =
                module_part(is_finder ? &module_reference_class : &resolved_module_class, jdk_modules[i].name);
        }
    }
    return array;
}

void *spacebound_module_descriptor(void *reference) {
    return module_part(&module_descriptor_class, ((module_part_t *)reference)->name);
}

void *spacebound_module_part_name(void *part) {
    const char *name = ((module_part_t *)part)->name;
    return spacebound_new_string(name, (int)strlen(name));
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
    "jdk/jshell", "jdk/jshell/execution", "jdk/jshell/spi", "jdk/jshell/tool", "jdk/management/jfr",
    "jdk/net", "jdk/nio", "jdk/nio/mapmode", "jdk/security/jarsigner", "jdk/swing/interop",
    "netscape/javascript", "org/ietf/jgss", "org/w3c/dom", "org/w3c/dom/bootstrap", "org/w3c/dom/css",
    "org/w3c/dom/events", "org/w3c/dom/html", "org/w3c/dom/ls", "org/w3c/dom/ranges",
    "org/w3c/dom/stylesheets", "org/w3c/dom/traversal", "org/w3c/dom/views", "org/w3c/dom/xpath",
    "org/xml/sax", "org/xml/sax/ext", "org/xml/sax/helpers", "sun/misc", "sun/reflect",
};

static int compare_package(const void *a, const void *b) {
    return strcmp(a, *(const char *const *)b);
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
    for (; n < text->len && n < (int)sizeof(name) - 1; n++) {
        name[n] = text->data[n] == '.' ? '/' : (char)text->data[n];
    }
    name[n] = '\0';
    const jdk_pkg_t *found = find_jdk_pkg(name);
    if (!found || strcmp(found->module, module->name) != 0) {
        return 0;
    }
    if (other == module) {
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
    if (other && other->name) {
        // The JDK also exports packages to modules that it lists.
        spacebound_trap_unimplemented_jdk("java/lang/Module.isExported between two modules of the JDK");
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

int spacebound_module_can_read(void *module, void *other) {
    if (!other) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (module == other || !((module_t *)module)->name) {
        return 1;
    }
    spacebound_trap_unimplemented_jdk("java/lang/Module.canRead of a module of the JDK");
    return 0;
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

// The class with a name like `java.lang.String` that one of the runtime's
// loaders knows: the application loader knows all of them, the platform
// loader and the JVM itself those of the JDK.
static void *find_loaded(string_t *name, int loader) {
    char buf[512];
    if (name->len >= (int)sizeof(buf) || name->len == 0 || name->data[0] == '[') {
        return NULL;
    }
    for (int i = 0; i < name->len; i++) {
        if (name->data[i] == '/') {
            return NULL;
        }
        buf[i] = name->data[i] == '.' ? '/' : (char)name->data[i];
    }
    buf[name->len] = '\0';
    spacebound_class_t *found = primitive_class_name(buf) ? NULL : lookup(buf);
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

// `Class.forName` with a loader. Whether to initialize the class makes no
// difference here.
void *spacebound_class_for_name_with(void *name, int initialize, void *loader) {
    (void)initialize;
    string_t *text = name;
    if (!text || (text->len > 0 && text->data[0] == '[') || loader == &spacebound_app_class_loader) {
        return spacebound_class_for_name(name);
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
    }
    return found;
}

// Files of the inputs. A program sees them as read-only files below
// IMAGE_HOME, in a directory for each input.
#define IMAGE_HOME "/spacebound-image"

static const spacebound_resource_t *resources;
static const unsigned char *resource_data;
static char **resource_paths;
static int resource_count;

void spacebound_register_resources(const spacebound_resource_t *entries, int count, const unsigned char *data) {
    resource_paths = malloc(sizeof(char *) * (size_t)count);
    for (int i = 0; i < count; i++) {
        size_t size = sizeof(IMAGE_HOME) + strlen(entries[i].root) + strlen(entries[i].name) + 2;
        char *path = resource_paths ? malloc(size) : NULL;
        if (!path) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        const char *separator = *entries[i].name ? "/" : "";
        snprintf(path, size, IMAGE_HOME "/%s%s%s", entries[i].root, separator, entries[i].name);
        resource_paths[i] = path;
    }
    resources = entries;
    resource_data = data;
    resource_count = count;
}

// Whether a path is a file or directory, or something in that directory.
static int is_below(const char *path, const char *name, size_t length) {
    return strncmp(path, name, length) == 0 && (path[length] == '\0' || path[length] == '/');
}

static size_t without_slashes(const char *path) {
    size_t length = strlen(path);
    while (length > 0 && path[length - 1] == '/') {
        length--;
    }
    return length;
}

static void check_resource_data(int index) {
    if (resources[index].size == -2) {
        char what[600];
        snprintf(what, sizeof(what), "java/lang/ClassLoader.getResource(\"%s\") for a class that is not in the program",
            resources[index].name);
        spacebound_trap_unimplemented_jdk(what);
    }
}

// The JVM would find the files and classes of the JDK, so they end the
// program instead.
static void check_no_jdk_resource(const char *name, size_t length) {
    int is_class = length > 6 && strncmp(name + length - 6, ".class", 6) == 0;
    int exists = 0;
    for (int i = 0; i < jdk_pkg_count && !exists; i++) {
        size_t package = strlen(jdk_pkgs[i].pkg);
        exists = is_below(jdk_pkgs[i].pkg, name, length)
            || (is_class && strncmp(name, jdk_pkgs[i].pkg, package) == 0 && name[package] == '/'
                && !memchr(name + package + 1, '/', length - package - 1));
    }
    if (exists) {
        char what[600];
        snprintf(what, sizeof(what), "java/lang/ClassLoader.getResource(\"%s\")", name);
        spacebound_trap_unimplemented_jdk(what);
    }
}

// The path of the file or directory with this name in the input that comes
// at `position` among those that have one. NULL if there are not as many.
static const char *find_resource(const char *name, int position) {
    size_t length = without_slashes(name);
    for (int i = 0; i < resource_count; i++) {
        const char *other = resources[i].name;
        if (strncmp(other, name, length) != 0 || other[length] || (name[length] && resources[i].size != -1)) {
            continue;
        }
        if (position-- == 0) {
            check_resource_data(i);
            return resource_paths[i];
        }
    }
    if (length > 0) {
        check_no_jdk_resource(name, length);
    }
    return NULL;
}

// The name of a resource as a class gives it. Without a leading slash it is
// relative to the package of the class. The caller frees it.
static char *resource_name(spacebound_class_t *cls, const char *name) {
    if (name[0] == '/') {
        return strdup(name + 1);
    }
    const char *binary = cls->name;
    while (*binary == '[') {
        binary++;
    }
    if (*binary == 'L' && binary != cls->name) {
        binary++;
    }
    const char *slash = strrchr(binary, '/');
    int package = slash ? (int)(slash - binary) + 1 : 0;
    size_t size = (size_t)package + strlen(name) + 1;
    char *path = malloc(size);
    if (path) {
        snprintf(path, size, "%.*s%s", package, binary, name);
    }
    return path;
}

// As sun.net.www.ParseUtil.encodePath. A name that ends with a slash keeps it.
static void *resource_url(const char *path, const char *name) {
    static const char digits[] = "0123456789ABCDEF";
    static const char scheme[] = "file:";
    char *text = malloc(sizeof(scheme) + strlen(path) * 3 + 1);
    if (!text) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    strcpy(text, scheme);
    char *out = text + sizeof(scheme) - 1;
    for (const unsigned char *c = (const unsigned char *)path; *c; c++) {
        if ((*c < 0x80 && isalnum(*c)) || strchr("/-_.!~*'():@&=+$,", *c)) {
            *out++ = (char)*c;
        } else {
            *out++ = '%';
            *out++ = digits[*c >> 4];
            *out++ = digits[*c & 15];
        }
    }
    size_t length = strlen(name);
    if (length == 0 || name[length - 1] == '/') {
        *out++ = '/';
    }
    void *url = spacebound_new_string(text, (int)(out - text));
    free(text);
    return url;
}

void *spacebound_loader_resource_url(void *name, int position) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *text = ((string_t *)name)->data;
    const char *path = find_resource(text, position);
    return path ? resource_url(path, text) : NULL;
}

static void *class_resource(void *cls, void *name, int as_url) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    char *text = resource_name(cls, ((string_t *)name)->data);
    if (!text) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    const char *path = find_resource(text, 0);
    void *result = !path ? NULL : as_url ? resource_url(path, text) : spacebound_new_string(path, (int)strlen(path));
    free(text);
    return result;
}

void *spacebound_class_resource_url(void *cls, void *name) {
    return class_resource(cls, name, 1);
}

void *spacebound_class_resource_path(void *cls, void *name) {
    return class_resource(cls, name, 0);
}

static int is_image_path(const char *path) {
    return is_below(path, IMAGE_HOME, sizeof(IMAGE_HOME) - 1);
}

// The index of a file or directory below IMAGE_HOME, -1 for a directory that
// only its contents name, and -2 if there is nothing.
static int image_entry(const char *path) {
    size_t length = without_slashes(path);
    int found = -2;
    for (int i = 0; i < resource_count; i++) {
        if (is_below(resource_paths[i], path, length)) {
            if (!resource_paths[i][length]) {
                return i;
            }
            found = -1;
        }
    }
    return found;
}

// stat and access, for the files of the image too.
static int file_stat(const char *path, struct stat *st) {
    if (!is_image_path(path)) {
        return stat(path, st);
    }
    int entry = image_entry(path);
    if (entry == -2) {
        errno = ENOENT;
        return -1;
    }
    int is_directory = entry == -1 || resources[entry].size == -1;
    memset(st, 0, sizeof(*st));
    st->st_mode = is_directory ? S_IFDIR | 0555 : S_IFREG | 0444;
    st->st_nlink = 1;
    st->st_ino = (ino_t)(entry + 2);
    st->st_size = is_directory || resources[entry].size < 0 ? 0 : (off_t)resources[entry].size;
    return 0;
}

static int file_access(const char *path, int mode) {
    if (!is_image_path(path)) {
        return access(path, mode);
    }
    struct stat st;
    if (file_stat(path, &st) != 0) {
        return -1;
    }
    if ((mode & W_OK) || ((mode & X_OK) && !S_ISDIR(st.st_mode))) {
        errno = mode & W_OK ? EROFS : EACCES;
        return -1;
    }
    return 0;
}

static int compare_names(const void *a, const void *b) {
    return strcmp(*(char *const *)a, *(char *const *)b);
}

typedef struct {
    int count;
    int next;
    char **names;
} listing_t;

static void listing_add(listing_t *list, const char *name, size_t length) {
    if ((list->count & (list->count - 1)) == 0) {
        size_t capacity = list->count ? (size_t)list->count * 2 : 1;
        list->names = realloc(list->names, capacity * sizeof(char *));
    }
    char *copy = strndup(name, length);
    if (!list->names || !copy) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    list->names[list->count++] = copy;
}

static void listing_free(listing_t *list) {
    for (int i = 0; i < list->count; i++) {
        free(list->names[i]);
    }
    free(list->names);
    free(list);
}

// The names in a directory, without "." and "..". NULL and errno if there is
// no such directory.
static listing_t *list_directory(const char *path) {
    struct stat st;
    DIR *dir = NULL;
    if (is_image_path(path)) {
        if (file_stat(path, &st) != 0) {
            return NULL;
        }
        if (!S_ISDIR(st.st_mode)) {
            errno = ENOTDIR;
            return NULL;
        }
    } else if (!(dir = opendir(path))) {
        return NULL;
    }
    listing_t *list = calloc(1, sizeof(listing_t));
    if (!list) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    if (dir) {
        for (struct dirent *entry; (entry = readdir(dir));) {
            if (strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0) {
                listing_add(list, entry->d_name, strlen(entry->d_name));
            }
        }
        closedir(dir);
        return list;
    }
    size_t length = without_slashes(path);
    for (int i = 0; i < resource_count; i++) {
        const char *entry = resource_paths[i];
        if (is_below(entry, path, length) && entry[length] && entry[length + 1]) {
            listing_add(list, entry + length + 1, strcspn(entry + length + 1, "/"));
        }
    }
    qsort(list->names, (size_t)list->count, sizeof(char *), compare_names);
    int kept = 0;
    for (int i = 0; i < list->count; i++) {
        if (kept > 0 && strcmp(list->names[kept - 1], list->names[i]) == 0) {
            free(list->names[i]);
        } else {
            list->names[kept++] = list->names[i];
        }
    }
    list->count = kept;
    return list;
}

// The class of a service stands in for its ServiceLoader. A provider would
// be a class that a file of the inputs or a module of the JDK names.
void *spacebound_service_loader(void *service) {
    if (!service) {
        spacebound_throw_builtin("java/lang/NullPointerException", "Service interface cannot be null");
    }
    return service;
}

void *spacebound_service_loader_with(void *service, void *loader) {
    (void)loader;
    return spacebound_service_loader(service);
}

void spacebound_service_check_providers(void *service) {
    static const char directory[] = "META-INF/services/";
    const char *binary = ((spacebound_class_t *)service)->name;
    if (origin_of_binary(binary).module) {
        char what[600];
        snprintf(what, sizeof(what), "java/util/ServiceLoader.iterator() for %s", binary);
        spacebound_trap_unimplemented_jdk(what);
    }
    size_t size = sizeof(directory) + strlen(binary);
    char *path = malloc(size);
    snprintf(path, size, "%s%s", directory, binary);
    for (char *c = path + sizeof(directory) - 1; *c; c++) {
        *c = *c == '/' ? '.' : *c;
    }
    if (find_resource(path, 0)) {
        char what[600];
        snprintf(what, sizeof(what), "java/util/ServiceLoader.iterator() for the providers in %s", path);
        spacebound_trap_unimplemented_jdk(what);
    }
    free(path);
}

// ---------------------------------------------------------------------------
// java.lang.Package. There is one object for each name.
// ---------------------------------------------------------------------------

typedef struct package {
    spacebound_class_t *cls;
    struct package *next;
    char name[];
} package_t;

spacebound_class_t spacebound_Package_class = {CLASS_HEADER, "java/lang/Package", &spacebound_Object_class, NULL, 0};

// NULL for an array and a primitive type.
void *spacebound_class_get_package(void *cls) {
    static package_t *packages;
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    const char *binary = ((spacebound_class_t *)cls)->name;
    if (binary[0] == '[' || spacebound_class_is_primitive(cls)) {
        return NULL;
    }
    const char *slash = strrchr(binary, '/');
    size_t length = slash ? (size_t)(slash - binary) : 0;
    pthread_mutex_lock(&lock);
    package_t *package = packages;
    while (package && (strncmp(package->name, binary, length) != 0 || package->name[length] != 0)) {
        package = package->next;
    }
    if (!package) {
        package = calloc(1, sizeof(package_t) + length + 1);
        package->cls = &spacebound_Package_class;
        package->next = packages;
        memcpy(package->name, binary, length);
        packages = package;
    }
    pthread_mutex_unlock(&lock);
    return package;
}

void *spacebound_package_name(void *package) {
    const char *binary = ((package_t *)package)->name;
    void *name = spacebound_new_string(binary, (int)strlen(binary));
    return spacebound_string_replace_char(name, '/', '.');
}

int spacebound_package_hash(void *package) {
    return spacebound_string_hash(spacebound_package_name(package));
}

void *spacebound_package_to_string(void *package) {
    return spacebound_string_concat(spacebound_new_string("package ", 8), spacebound_package_name(package));
}

void spacebound_perf_counter_add(void *counter, int64_t amount) {
    (void)counter;
    (void)amount;
}

void spacebound_perf_counter_increment(void *counter) {
    (void)counter;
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
    char buf[512];
    int j = 0;
    for (const char *p = meta->name; *p && j < (int)sizeof(buf) - 1; p++) {
        buf[j++] = (*p == '/') ? '.' : *p;
    }
    return spacebound_new_string(buf, j);
}

void *spacebound_class_simple_name(void *cls) {
    spacebound_class_t *meta = cls;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    char buf[1024];
    int n = write_simple_name(meta->name, buf, sizeof(buf));
    if (n < 0) {
        spacebound_throw_builtin("java/lang/InternalError", "bad class name");
        return NULL;
    }
    return spacebound_new_string(buf, n);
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
        char buf[512];
        snprintf(buf, sizeof(buf), "%s", rest + 1);
        buf[strcspn(buf, ";")] = '\0';
        // A missing reference class (not registered) yields null, and
        // newInstance then NPEs.
        return lookup(buf);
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
            char buf[512];
            snprintf(buf, sizeof(buf), "%s", desc + 2);
            buf[strcspn(buf, ";")] = '\0';
            spacebound_class_t *elem = lookup(buf);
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
        char buf[512];
        int n = snprintf(buf, sizeof(buf), "[%s", meta->name);
        if (n < 0 || n >= (int)sizeof(buf)) {
            spacebound_throw_builtin("java/lang/OutOfMemoryError", "array class name");
            return NULL;
        }
        spacebound_class_t *cls = spacebound_array_class(buf);
        uint8_t *mem = spacebound_alloc(sizeof(array_header_t) + sizeof(void *) * (size_t)length);
        ((array_header_t *)mem)->cls = cls;
        ((array_header_t *)mem)->length = length;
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
    buf[n + 1] = ';';
    void *made = spacebound_new_string(buf, (int)(n + 2));
    free(buf);
    return made;
}

static int array_component_is_ref(const char *name) {
    return name && name[0] == '[' && (name[1] == 'L' || name[1] == '[');
}

// Stride of one element. Unlike array_elem_stride, a leading '[' of a
// multidimensional array means the element is a reference, not the
// ultimate primitive component (`[[I` stores int[], not int).
static int array_immediate_stride(const char *name) {
    if (!name || name[0] != '[') {
        return -1;
    }
    switch (name[1]) {
    case 'L':
    case '[':
        return (int)sizeof(void *);
    case 'J':
    case 'D':
        return 8;
    case 'Z':
    case 'B':
    case 'C':
    case 'S':
    case 'I':
    case 'F':
        return 4;
    default:
        return -1;
    }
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
    void *copy = array_component_is_ref(meta->name) ? spacebound_alloc(bytes) : alloc_atomic(bytes);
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
        char name[512];
        dotted_binary(meta && meta->name ? meta->name : "java/lang/Object", name, sizeof(name));
        spacebound_throw_builtin("java/lang/CloneNotSupportedException", name);
        return NULL;
    }
    sb_gc_chunk_t *chunk = sb_gc_chunk_of((uintptr_t)object);
    if (!chunk || chunk->kind != SB_GC_OBJECT) {
        spacebound_throw_builtin("java/lang/InternalError", "clone of an object of the runtime");
        return NULL;
    }
    void *copy = spacebound_alloc((int64_t)chunk->cell);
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
    }
}

// ---------------------------------------------------------------------------
// println.
// ---------------------------------------------------------------------------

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
static void format_fp(char *buf, size_t buflen, double value, int is_float) {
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
    for (int n = 1; n <= max_sig; n++) {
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
    format_fp(buf, sizeof(buf), value, is_float);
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

int spacebound_f2i(unsigned bits) {
    float f;
    memcpy(&f, &bits, sizeof(f));
    if (!(f > -0x1p31f && f < 0x1p31f)) {
        if (isnan(f)) {
            return 0;
        }
        return f > 0 ? 2147483647 : (-2147483647 - 1);
    }
    return (int)f;
}

long long spacebound_f2l(unsigned bits) {
    float f;
    memcpy(&f, &bits, sizeof(f));
    if (!(f > -0x1p63f && f < 0x1p63f)) {
        if (isnan(f)) {
            return 0;
        }
        return f > 0 ? 9223372036854775807LL : (-9223372036854775807LL - 1);
    }
    return (long long)f;
}

int spacebound_d2i(unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    if (!(d > -0x1p31 && d < 0x1p31)) {
        if (isnan(d)) {
            return 0;
        }
        return d > 0 ? 2147483647 : (-2147483647 - 1);
    }
    return (int)d;
}

long long spacebound_d2l(unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    if (!(d > -0x1p63 && d < 0x1p63)) {
        if (isnan(d)) {
            return 0;
        }
        return d > 0 ? 9223372036854775807LL : (-9223372036854775807LL - 1);
    }
    return (long long)d;
}

void spacebound_println_bool(int stream, int value) {
    FILE *out = println_file(stream);
    fprintf(out, "%s\n", value ? "true" : "false");
    fflush(out);
}

void spacebound_println_char(int stream, int value) {
    char buf[4];
    int n = encode_code_point((uint32_t)value & 0xffffu, buf);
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
        write_line(out, x->data, x->len);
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
        write_line(out, x->data, x->len);
    } else if (meta == &spacebound_Integer_class) {
        int32_t v = ((int32_t *)((uint8_t *)o + 8))[0];
        fprintf(out, "%d\n", (int)v);
        fflush(out);
    } else {
        // Virtual toString goes through generated code; here use the default.
        void *s = spacebound_object_tostring(o);
        string_t *x = s;
        write_line(out, x->data, x->len);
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
    int n = encode_code_point((uint32_t)value & 0xffffu, buf);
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
        write_text(out, x->data, x->len, 0);
    }
    fflush(out);
}

int spacebound_type_switch(void *obj, int start, const char **types, int ntypes) {
    if (!obj) {
        return -1;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)obj;
    const char *obj_name = (meta && meta->name) ? meta->name : "";
    for (int i = start; i < ntypes; i++) {
        if (!types[i]) {
            continue;
        }
        char normalized[512];
        normalize_class_target(types[i], normalized, sizeof(normalized));
        if (strcmp(obj_name, normalized) == 0) {
            return i;
        }
        spacebound_class_t *target = lookup(normalized);
        for (spacebound_class_t *s = meta; s; s = s->super) {
            if (s == target) {
                return i;
            }
        }
        if (spacebound_instanceof(obj, normalized)) {
            return i;
        }
    }
    return ntypes;
}

static void *fill_number_box(void *o, spacebound_class_t *meta, int64_t bits) {
    *(spacebound_class_t **)o = meta;
    ((int64_t *)((uint8_t *)o + 8))[0] = bits;
    return o;
}

static void *alloc_number_box(spacebound_class_t *meta, int64_t bits) {
    return fill_number_box(alloc_atomic(16), meta, bits);
}

static void *cached_number_box(spacebound_class_t *meta, int64_t bits) {
    return fill_number_box(alloc_immortal(16), meta, bits);
}

void *spacebound_integer_valueof(int value) {
    if (value >= -128 && value <= 127) {
        static void *cache[256];
        int idx = value + 128;
        if (!cache[idx]) {
            cache[idx] = cached_number_box(&spacebound_Integer_class, (int32_t)value);
        }
        return cache[idx];
    }
    return alloc_number_box(&spacebound_Integer_class, (int32_t)value);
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

void *spacebound_long_valueof(int64_t value) {
    if (value >= -128 && value <= 127) {
        static void *cache[256];
        int idx = (int)value + 128;
        if (!cache[idx]) {
            cache[idx] = cached_number_box(&spacebound_Long_class, value);
        }
        return cache[idx];
    }
    return alloc_number_box(&spacebound_Long_class, value);
}

int64_t spacebound_long_longvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int64_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_byte_valueof(int value) {
    value = (int)(int8_t)value;
    static void *cache[256];
    int idx = value + 128;
    if (!cache[idx]) {
        cache[idx] = cached_number_box(&spacebound_Byte_class, (int8_t)value);
    }
    return cache[idx];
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
        static void *cache[256];
        int idx = value + 128;
        if (!cache[idx]) {
            cache[idx] = cached_number_box(&spacebound_Short_class, (int16_t)value);
        }
        return cache[idx];
    }
    return alloc_number_box(&spacebound_Short_class, (int16_t)value);
}

int spacebound_short_shortvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return (int)(int16_t)(int32_t)((int32_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_character_valueof(int code) {
    code = (uint16_t)code;
    if (code <= 127) {
        static void *cache[128];
        if (!cache[code]) {
            cache[code] = cached_number_box(&spacebound_Character_class, (uint16_t)code);
        }
        return cache[code];
    }
    return alloc_number_box(&spacebound_Character_class, (uint16_t)code);
}

int spacebound_character_charvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return (int)(uint16_t)(int32_t)((int32_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_float_valueof(int ieee_bits) {
    return alloc_number_box(&spacebound_Float_class, (int32_t)ieee_bits);
}

int spacebound_float_floatvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int32_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_double_valueof(int64_t ieee_bits) {
    return alloc_number_box(&spacebound_Double_class, ieee_bits);
}

int64_t spacebound_double_doublevalue(void *obj) {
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
        return spacebound_new_string("", 0);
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
    void *locale = spacebound_alloc(32);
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
        if (strcmp(((string_t *)fields[0])->data, renamed[i][0]) == 0) {
            fields[0] = spacebound_new_string(renamed[i][1], 2);
        }
    }
}

void spacebound_locale_init2(void *locale, void *language, void *country) {
    spacebound_locale_init3(locale, language, country, spacebound_new_string("", 0));
}

void spacebound_locale_init1(void *locale, void *language) {
    spacebound_locale_init2(locale, language, spacebound_new_string("", 0));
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
    return spacebound_locale_of3(language, country, spacebound_new_string("", 0));
}

void *spacebound_locale_of1(void *language) {
    return spacebound_locale_of2(language, spacebound_new_string("", 0));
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
    const char *text = ((string_t *)tag)->data;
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
    if (variant->len) {
        fprintf(stderr, "spacebound: language tag of a locale with variant %s is not supported\n", variant->data);
        abort();
    }
    int has_language = tag_part_is(language->data, (size_t)language->len, 2, 8, 0);
    int has_country = tag_part_is(country->data, (size_t)country->len, 2, 2, 0)
        || tag_part_is(country->data, (size_t)country->len, 3, 3, 1);
    char tag[16];
    snprintf(tag, sizeof(tag), "%s%s%s", has_language ? language->data : "und", has_country ? "-" : "",
        has_country ? country->data : "");
    return spacebound_new_string(tag, (int)strlen(tag));
}

void *spacebound_locale_get_script(void *locale) {
    (void)locale;
    return spacebound_new_string("", 0);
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

// The numbers of JDK 21's locale data. All of these locales group by three
// digits and count from '0'.
typedef struct {
    const char *lang;
    const char *countries;
    int decimal;
    int grouping;
    const char *percent;
    const char *currency;
    const char *accounting;
    const char *exponent;
    const char *nan;
} locale_numbers_t;

#define NBSP "\xC2\xA0"
#define SIGN "\xC2\xA4"

static const locale_numbers_t *locale_numbers(void *locale) {
    static const char before[] = SIGN "#,##0.00", spaced[] = SIGN NBSP "#,##0.00", after[] = "#,##0.00" NBSP SIGN;
    static const char before_accounting[] = SIGN "#,##0.00;(" SIGN "#,##0.00)";
    static const char after_accounting[] = "#,##0.00" NBSP SIGN ";(#,##0.00" NBSP SIGN ")";
    static const char tight[] = "#,##0%", wide[] = "#,##0" NBSP "%";
    static const locale_numbers_t table[] = {
        {"", "", '.', ',', tight, spaced, "", "E", "NaN"},
        {"en", "US GB CA MX", '.', ',', tight, before, before_accounting, "E", "NaN"},
        {"en", "AU", '.', ',', tight, before, before_accounting, "e", "NaN"},
        {"ja", "JP", '.', ',', tight, before, before_accounting, "E", "NaN"},
        {"ko", "KR", '.', ',', tight, before, before_accounting, "E", "NaN"},
        {"zh", "CN", '.', ',', tight, before, before_accounting, "E", "NaN"},
        {"zh", "TW", '.', ',', tight, before, before_accounting, "E", "\u975E\u6578\u503C"},
        {"fr", "FR", ',', 0x202F, wide, after, after_accounting, "E", "NaN"},
        {"fr", "CA", ',', 0xA0, wide, after, after_accounting, "E", "NaN"},
        {"de", "DE", ',', '.', wide, after, after, "E", "NaN"},
        {"it", "IT", ',', '.', tight, after, after, "E", "NaN"},
        {"es", "ES", ',', '.', wide, after, after, "E", "NaN"},
        {"es", "MX", '.', ',', tight, before, before, "E", "NaN"},
        {"pt", "BR", ',', '.', tight, spaced, spaced, "E", "NaN"},
    };
    if (!locale) {
        return &table[0];
    }
    string_t *lang = ((void **)((uint8_t *)locale + 8))[0];
    string_t *country = ((void **)((uint8_t *)locale + 8))[1];
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        if (strlen(table[i].lang) != (size_t)lang->len
            || memcmp(table[i].lang, lang->data, (size_t)lang->len) != 0) {
            continue;
        }
        int found = country->len == 0;
        for (const char *c = table[i].countries; !found && country->len == 2 && *c; c++) {
            found = memcmp(c, country->data, 2) == 0;
            c += c[2] ? 2 : 1;
        }
        if (found) {
            return &table[i];
        }
    }
    fprintf(stderr, "spacebound: number format of locale %.*s_%.*s is not supported\n",
        (int)lang->len, (const char *)lang->data, (int)country->len, (const char *)country->data);
    abort();
}

int spacebound_locale_zero_digit(void *locale) {
    locale_numbers(locale);
    return '0';
}

int spacebound_locale_decimal_separator(void *locale) {
    return locale_numbers(locale)->decimal;
}

int spacebound_locale_grouping_separator(void *locale) {
    return locale_numbers(locale)->grouping;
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

static void *new_text_array(const char *const *texts, int count) {
    void *array = spacebound_new_objarray(&spacebound_String_class, count);
    void **elements = (void **)((uint8_t *)array + sizeof(array_header_t));
    for (int i = 0; i < count; i++) {
        elements[i] = spacebound_new_string(texts[i], (int)strlen(texts[i]));
    }
    return array;
}

// The symbols in the order of LocaleResources.getDecimalFormatSymbolsData,
// and room for the currency.
void *spacebound_number_symbols(void *locale) {
    const locale_numbers_t *numbers = locale_numbers(locale);
    char decimal[4] = {(char)numbers->decimal};
    char grouping[4] = {(char)numbers->grouping};
    if (numbers->grouping == 0xA0) {
        memcpy(grouping, NBSP, 3);
    } else if (numbers->grouping == 0x202F) {
        memcpy(grouping, "\xE2\x80\xAF", 4);
    }
    const char *texts[] = {decimal, grouping, ";", "%", "0", "#", "-", numbers->exponent,
                           "\xE2\x80\xB0", "\xE2\x88\x9E", numbers->nan, "", ""};
    void *array = spacebound_new_objarray(&spacebound_Object_class, 3);
    ((void **)((uint8_t *)array + sizeof(array_header_t)))[0] = new_text_array(texts, 13);
    return array;
}

void *spacebound_number_patterns(void *locale) {
    const locale_numbers_t *numbers = locale_numbers(locale);
    const char *texts[] = {"#,##0.###", numbers->currency, numbers->percent, numbers->accounting};
    return new_text_array(texts, 4);
}

#undef NBSP
#undef SIGN

// The symbol of a country's own currency in its locale.
void *spacebound_currency_symbol(void *code, void *locale) {
    static const struct {
        const char *locale;
        const char *code;
        const char *symbol;
    } table[] = {
        {"en_US", "USD", "$"}, {"en_GB", "GBP", "\u00A3"}, {"en_CA", "CAD", "$"}, {"en_MX", "MXN", "MX$"},
        {"en_AU", "AUD", "$"}, {"ja_JP", "JPY", "\uFFE5"}, {"ko_KR", "KRW", "\u20A9"}, {"zh_CN", "CNY", "\u00A5"},
        {"zh_TW", "TWD", "$"}, {"fr_FR", "EUR", "\u20AC"}, {"fr_CA", "CAD", "$"}, {"de_DE", "EUR", "\u20AC"},
        {"it_IT", "EUR", "\u20AC"}, {"es_ES", "EUR", "\u20AC"}, {"es_MX", "MXN", "$"}, {"pt_BR", "BRL", "R$"},
    };
    string_t *language = spacebound_locale_get_language(locale);
    string_t *country = spacebound_locale_get_country(locale);
    char name[16];
    snprintf(name, sizeof(name), "%.*s_%.*s", (int)language->len, (const char *)language->data, (int)country->len,
        (const char *)country->data);
    string_t *currency = code;
    if (strcmp(name, "_") == 0) {
        return code;
    }
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        if (strcmp(name, table[i].locale) == 0 && currency->len == 3 && memcmp(currency->data, table[i].code, 3) == 0) {
            return spacebound_new_string(table[i].symbol, (int)strlen(table[i].symbol));
        }
    }
    fprintf(stderr, "spacebound: symbol of currency %.*s in locale %s is not supported\n", (int)currency->len,
        (const char *)currency->data, name);
    abort();
}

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
    return ((void **)((uint8_t *)locale + 8))[0];
}

void *spacebound_locale_get_country(void *locale) {
    if (!locale) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return ((void **)((uint8_t *)locale + 16))[0];
}

void *spacebound_locale_get_variant(void *locale) {
    if (!locale) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return ((void **)((uint8_t *)locale + 24))[0];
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
    if (country->len || (language->len && variant->len)) {
        sb_put(sb, "_", 1);
        spacebound_sb_append_string(sb, country);
    }
    if (variant->len && (language->len || country->len)) {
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

int64_t spacebound_wrapper_getstatic_long(const char *owner, const char *field) {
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
    static void *true_box;
    static void *false_box;
    if (value) {
        if (!true_box) {
            true_box = boolean_boxed(1);
        }
        return true_box;
    }
    if (!false_box) {
        false_box = boolean_boxed(0);
    }
    return false_box;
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
} enum_binding_t;

static enum_binding_t *enum_bindings = NULL;

static enum_binding_t *find_enum_binding(spacebound_class_t *cls, const char *name) {
    for (enum_binding_t *b = enum_bindings; b; b = b->next) {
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
}

typedef struct enum_init {
    spacebound_class_t *cls;
    void (*guard)(void);
    struct enum_init *next;
} enum_init_t;

static enum_init_t *enum_inits = NULL;

void spacebound_enum_bind_init(spacebound_class_t *cls, void (*guard)(void)) {
    enum_init_t *e = malloc(sizeof(enum_init_t));
    if (!e) {
        fprintf(stderr, "spacebound: out of memory in enum registry\n");
        exit(1);
    }
    e->cls = cls;
    e->guard = guard;
    e->next = enum_inits;
    enum_inits = e;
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

    static const char *collector_characteristics[] = {
        "CONCURRENT",
        "UNORDERED",
        "IDENTITY_FINISH",
    };
    register_enum_table(
        &spacebound_Collector_Characteristics_class, collector_characteristics, 3);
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
        {"java/util/stream/Collector$Characteristics",
         &spacebound_Collector_Characteristics_class},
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
    for (reg_t *r = registry; r; r = r->next) {
        if (r->cls && r->cls->name && strcmp(r->cls->name, binary) == 0) {
            return r->cls;
        }
    }
    return builtin_enum_meta(binary);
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
    for (enum_binding_t *b = enum_bindings; b; b = b->next) {
        if (b->cls == cls && b->const_name && (int)strlen(b->const_name) == len
            && memcmp(b->const_name, name, (size_t)len) == 0) {
            return b;
        }
    }
    return NULL;
}

static void initialize_enum(spacebound_class_t *cls) {
    for (enum_init_t *e = enum_inits; e; e = e->next) {
        if (e->cls == cls) {
            e->guard();
            return;
        }
    }
}

// Class.getEnumConstants: a new array in the order of declaration, or NULL
// for a class that is not an enum.
void *spacebound_enum_constants(void *class_token) {
    spacebound_class_t *cls = class_token;
    if (!cls) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!meta_is_enum(cls)) {
        return NULL;
    }
    initialize_enum(cls);
    if (spacebound_pending) {
        return NULL;
    }
    int count = 0;
    for (enum_binding_t *b = enum_bindings; b; b = b->next) {
        count += b->cls == cls;
    }
    void *array = spacebound_new_objarray(cls, count);
    for (enum_binding_t *b = enum_bindings; b && !spacebound_pending; b = b->next) {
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
    initialize_enum(cls);
    if (spacebound_pending) {
        return NULL;
    }
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", "Name is null");
        return NULL;
    }
    string_t *s = name;
    enum_binding_t *b = (s && s->len >= 0) ? find_enum_binding_n(cls, s->data, s->len) : NULL;
    if (!b) {
        // Nested enum names use '$' in the binary name; the JVM message uses the canonical name.
        for (char *c = class_dot; *c; c++) {
            if (*c == '$') {
                *c = '.';
            }
        }
        int name_len = s ? s->len : 0;
        size_t need = strlen("No enum constant ") + strlen(class_dot) + 1 + (size_t)name_len + 1;
        char *message = malloc(need);
        if (!message) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        int written = snprintf(message, need, "No enum constant %s.", class_dot);
        if (s && name_len > 0) {
            memcpy(message + written, s->data, (size_t)name_len);
        }
        message[written + name_len] = '\0';
        spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
        free(message);
        return NULL;
    }
    return enum_binding_value(b);
}

void spacebound_vtable_invoke_run(void *runnable, int slot) {
    // Thread.run() on a plain Thread runs its target on the calling thread.
    while (runnable && *(spacebound_class_t **)runnable == &spacebound_Thread_class) {
        runnable = ((spacebound_thread_obj_t *)runnable)->target;
    }
    if (!runnable) {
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
    sb_gc_add_thread_root(gc, &pending_obj);
    sb_gc_add_thread_root(gc, &pending_message);
    sb_gc_add_thread_root(gc, &eiie_obj);
    sb_gc_add_thread_root(gc, &eiie_cause_message);
}

// Called by the launcher on the main thread, before any Java code. Module
// constructors allocate earlier; nothing is collected until this runs.
void spacebound_gc_start(void) {
    sb_gc_start(pthread_get_stackaddr_np(pthread_self()));
    gc_add_thread_locals(sb_gc_self);
}

static void *thread_trampoline(void *arg) {
    spacebound_thread_obj_t *t = arg;
    sb_gc_thread_t *gc = t->gc_thread;
    sb_gc_thread_begin(gc, pthread_get_stackaddr_np(pthread_self()));
    // Only now: until it runs, a collection can read this thread's entry.
    gc_add_thread_locals(gc);
    spacebound_cur_thread_obj = t;
    if (t->target) {
        spacebound_vtable_invoke_run(t->target, t->run_slot);
    }
    if (spacebound_pending) {
        // An uncaught worker exception ends the thread, not the process:
        // report it like the JVM and let join() return normally.
        spacebound_report_thread(t->name ? t->name : "main");
        spacebound_clear_pending();
    }
    pthread_mutex_lock(&t->sleep_mu);
    t->finished = 1;
    pthread_cond_broadcast(&t->sleep_cond);
    pthread_mutex_unlock(&t->sleep_mu);
    free(frames);
    free(captured);
    free(eiie_cause_trace);
    // `t` can be collected from here on.
    sb_gc_remove_thread(gc);
    return NULL;
}

static spacebound_thread_obj_t *spacebound_thread_self(void);

int spacebound_thread_is_virtual(void *thread) {
    (void)thread;
    return 0;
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

void *spacebound_thread_new_empty(void) {
    void *o = alloc_native(sizeof(spacebound_thread_obj_t));
    spacebound_thread_obj_t *t = o;
    t->cls = &spacebound_Thread_class;
    static int64_t next_tid = 4;
    // Threads are created from any thread; the counter must be atomic.
    t->tid = __sync_fetch_and_add(&next_tid, 1);
    // JVM numbers the first worker Thread-0; match that while no other
    // threads exist. The collector frees the name with the thread object.
    static int64_t next_worker_no = 0;
    int64_t no = __sync_fetch_and_add(&next_worker_no, 1);
    char buf[32];
    snprintf(buf, sizeof(buf), "Thread-%lld", (long long)no);
    t->name = strdup(buf);
    t->context_class_loader = &spacebound_app_class_loader;
    t->target = NULL;
    t->started = 0;
    t->joined = 0;
    atomic_init(&t->interrupted, 0);
    pthread_mutex_init(&t->sleep_mu, NULL);
    pthread_cond_init(&t->sleep_cond, NULL);
    void *inherited = spacebound_thread_self()->locals[1];
    if (inherited) {
        t->locals[1] = atomic_load(&copy_inherited_locals)(inherited);
    }
    return o;
}

void spacebound_thread_init(void *thread, void *target, void *name) {
    spacebound_thread_obj_t *t = thread;
    if (!t) {
        return;
    }
    t->target = target;
    if (name) {
        string_t *s = name;
        free((void *)t->name);
        t->name = strndup(s->data, (size_t)(s->len < 0 ? 0 : s->len));
        if (!t->name) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
    }
}

void spacebound_thread_start(void *thread, int run_slot) {
    spacebound_thread_obj_t *t = thread;
    if (!t || t->started) {
        return;
    }
    t->run_slot = run_slot;
    t->started = 1;
    t->gc_thread = sb_gc_add_thread(t);
    if (pthread_create(&t->pthread, NULL, thread_trampoline, t) != 0) {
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
} monitor_node_t;

static monitor_node_t **monitor_table = NULL;
static size_t monitor_buckets = 0;
static size_t monitor_count = 0;
static pthread_mutex_t spacebound_monitors_mu = PTHREAD_MUTEX_INITIALIZER;

// The node stays valid until the caller's next poll or allocation, and for
// as long as it has an owner or users.
static monitor_node_t *spacebound_monitor_for(void *obj) {
    pthread_mutex_lock(&spacebound_monitors_mu);
    if (monitor_buckets > 0) {
        for (monitor_node_t *n = monitor_table[address_hash(obj) & (monitor_buckets - 1)]; n; n = n->next) {
            if (n->obj == obj) {
                pthread_mutex_unlock(&spacebound_monitors_mu);
                return n;
            }
        }
    }
    if (monitor_count >= monitor_buckets) {
        size_t buckets = monitor_buckets ? monitor_buckets * 2 : 64;
        monitor_node_t **table = calloc(buckets, sizeof(monitor_node_t *));
        if (!table) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        for (size_t i = 0; i < monitor_buckets; i++) {
            monitor_node_t *n = monitor_table[i];
            while (n) {
                monitor_node_t *next = n->next;
                size_t slot = address_hash(n->obj) & (buckets - 1);
                n->next = table[slot];
                table[slot] = n;
                n = next;
            }
        }
        free(monitor_table);
        monitor_table = table;
        monitor_buckets = buckets;
    }
    monitor_node_t *n = calloc(1, sizeof(monitor_node_t));
    if (!n) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    pthread_mutex_init(&n->mu, NULL);
    pthread_cond_init(&n->entry, NULL);
    n->obj = obj;
    size_t slot = address_hash(obj) & (monitor_buckets - 1);
    n->next = monitor_table[slot];
    monitor_table[slot] = n;
    monitor_count++;
    pthread_mutex_unlock(&spacebound_monitors_mu);
    return n;
}

static spacebound_thread_obj_t *spacebound_thread_self(void) {
    return spacebound_cur_thread_obj ? spacebound_cur_thread_obj : &spacebound_main_thread;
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

void spacebound_thread_join(void *thread) {
    spacebound_thread_obj_t *t = thread;
    if (!t || !t->started || t->joined) {
        return;
    }
    // The trampoline broadcasts on death; timed waits keep the granularity
    // at 10ms so an interrupt of the joiner delivers promptly.
    spacebound_thread_obj_t *self = spacebound_thread_self();
    int interrupted = 0;
    int reap = 0;
    atomic_store(&self->waits, WAITS);
    sb_gc_enter_safe();
    pthread_mutex_lock(&t->sleep_mu);
    while (!t->finished && !(interrupted = take_interrupt(self))) {
        struct timespec ts = deadline_after(10, 0);
        pthread_cond_timedwait(&t->sleep_cond, &t->sleep_mu, &ts);
    }
    if (t->finished && !t->joined) {
        t->joined = 1; // one joiner reaps the pthread
        reap = 1;
    }
    pthread_mutex_unlock(&t->sleep_mu);
    if (reap) {
        pthread_join(t->pthread, NULL);
    }
    sb_gc_leave_safe();
    atomic_store(&self->waits, RUNS);
    if (interrupted) {
        spacebound_throw_builtin("java/lang/InterruptedException", NULL);
    }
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
    pthread_mutex_unlock(&t->sleep_mu);
}

// LockSupport. Consumes the permit, or waits for one, an interrupt (which
// stays pending) or the end of `nanos`. Negative `nanos` never end.
void spacebound_park(long long nanos) {
    spacebound_thread_obj_t *self = spacebound_thread_self();
    struct timespec deadline = {0, 0};
    if (nanos >= 0) {
        deadline = deadline_after(nanos / 1000000LL, (long)(nanos % 1000000LL));
    }
    atomic_store(&self->waits, nanos < 0 ? WAITS : WAITS_WITH_LIMIT);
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

void spacebound_monitor_enter(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    monitor_node_t *n = spacebound_monitor_for(obj);
    void *self = spacebound_thread_self();
    if (atomic_load(&n->owner) == self) {
        n->depth++;
        return;
    }
    pthread_mutex_lock(&n->mu);
    if (!atomic_load(&n->owner)) {
        monitor_acquire(n, self, 1);
        pthread_mutex_unlock(&n->mu);
        return;
    }
    n->users++;
    pthread_mutex_unlock(&n->mu);
    _Atomic int *waits = &((spacebound_thread_obj_t *)self)->waits;
    atomic_store(waits, WAITS_FOR_MONITOR);
    sb_gc_enter_safe();
    pthread_mutex_lock(&n->mu);
    monitor_acquire(n, self, 1);
    pthread_mutex_unlock(&n->mu);
    sb_gc_leave_safe();
    atomic_store(waits, RUNS);
    n->users--; // not before leaving: a collection may be reading it
}

int spacebound_thread_holds_lock(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return atomic_load(&spacebound_monitor_for(obj)->owner) == spacebound_thread_self();
}

// The node if this thread owns the monitor of `obj`. Otherwise throws and
// returns NULL. Only the owner stores its own identity, so no lock.
static monitor_node_t *monitor_owned(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    monitor_node_t *n = spacebound_monitor_for(obj);
    if (atomic_load(&n->owner) != (void *)spacebound_thread_self()) {
        spacebound_throw_builtin("java/lang/IllegalMonitorStateException", NULL);
        return NULL;
    }
    return n;
}

void spacebound_monitor_exit(void *obj) {
    monitor_node_t *n = monitor_owned(obj);
    if (!n || --n->depth > 0) {
        return;
    }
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
    monitor_node_t *n = monitor_owned(obj);
    if (!n) {
        return;
    }
    spacebound_thread_obj_t *self = spacebound_thread_self();
    int timed = millis != 0 || nanos != 0;
    struct timespec deadline = deadline_after(millis, nanos);
    monitor_waiter_t waiter = {.notified = 0, .next = NULL};
    pthread_cond_init(&waiter.cond, NULL);

    atomic_store(&self->waits, timed ? WAITS_WITH_LIMIT : WAITS);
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
    monitor_node_t *n = monitor_owned(obj);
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

static void throw_errno(void) {
    spacebound_throw_builtin("java/io/IOException", strerror(errno));
}

static int fd_is_open(const int32_t *fd) {
    if (*fd >= 0) {
        return 1;
    }
    spacebound_throw_builtin("java/io/IOException", "Stream Closed");
    return 0;
}

// Files of the JDK that the image holds. Compiled code names them before the
// JDK's classes open them. An open one has a number that no real file gets.
#define JDK_HOME "/spacebound-jdk"
#define JDK_FD 0x40000000

typedef struct jdk_file {
    struct jdk_file *next;
    const char *path;
    const unsigned char *data;
    long long size;
} jdk_file_t;

typedef struct {
    const jdk_file_t *file;
    long long at;
} jdk_open_t;

static pthread_mutex_t jdk_files_lock = PTHREAD_MUTEX_INITIALIZER;
static jdk_file_t *jdk_files;
static jdk_open_t *jdk_open_files;
static int jdk_open_count;

void spacebound_jdk_file(const char *path, const void *data, long long size) {
    pthread_mutex_lock(&jdk_files_lock);
    jdk_file_t *file = jdk_files;
    while (file && strcmp(file->path, path) != 0) {
        file = file->next;
    }
    if (!file) {
        file = malloc(sizeof(jdk_file_t));
        if (!file) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        *file = (jdk_file_t){jdk_files, path, data, size};
        jdk_files = file;
    }
    pthread_mutex_unlock(&jdk_files_lock);
}

void *spacebound_jdk_home(void) {
    return spacebound_new_string(JDK_HOME, (int)strlen(JDK_HOME));
}

void *spacebound_jdk_currency_path(void) {
    static const char path[] = JDK_HOME "/classes/java/util/currency.data";
    return spacebound_new_string(path, (int)sizeof(path) - 1);
}

// Makes the bytes of a file of the inputs an open file. -1 and errno if there
// is no such file.
static int image_file(const char *path, jdk_file_t *file) {
    int entry = image_entry(path);
    if (entry == -2) {
        errno = ENOENT;
        return -1;
    }
    if (entry == -1 || resources[entry].size == -1) {
        errno = EISDIR;
        return -1;
    }
    check_resource_data(entry);
    *file = (jdk_file_t){NULL, resource_paths[entry], resource_data + resources[entry].offset, resources[entry].size};
    return 0;
}

// The number for an open file of the image, or -1 if there is no such file.
static int jdk_file_open(const char *path) {
    size_t home = strlen(JDK_HOME);
    if (is_image_path(path)) {
        jdk_file_t file;
        if (image_file(path, &file) != 0) {
            return -1;
        }
        spacebound_jdk_file(file.path, file.data, file.size);
        path = file.path;
        home = 0;
    } else if (strncmp(path, JDK_HOME "/", home + 1) != 0) {
        return -1;
    } else {
        home++;
    }
    int fd = -1;
    pthread_mutex_lock(&jdk_files_lock);
    for (jdk_file_t *file = jdk_files; file && fd < 0; file = file->next) {
        if (strcmp(file->path, path + home) != 0) {
            continue;
        }
        int slot = 0;
        while (slot < jdk_open_count && jdk_open_files[slot].file) {
            slot++;
        }
        if (slot == jdk_open_count) {
            jdk_open_t *grown = realloc(jdk_open_files, sizeof(jdk_open_t) * (size_t)(slot + 1));
            if (!grown) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            jdk_open_files = grown;
            jdk_open_count++;
        }
        jdk_open_files[slot] = (jdk_open_t){file, 0};
        fd = JDK_FD + slot;
    }
    pthread_mutex_unlock(&jdk_files_lock);
    return fd;
}

// Moves the position of an open file of the image by up to `count` bytes,
// copies them if `out` is not NULL, and returns how many there were.
static long long jdk_file_take(int fd, unsigned char *out, long long count) {
    pthread_mutex_lock(&jdk_files_lock);
    jdk_open_t *open_file = &jdk_open_files[fd - JDK_FD];
    long long left = open_file->file->size - open_file->at;
    if (count > left) {
        count = left;
    }
    if (out) {
        memcpy(out, open_file->file->data + open_file->at, (size_t)count);
    }
    open_file->at += count;
    pthread_mutex_unlock(&jdk_files_lock);
    return count;
}

static jdk_open_t jdk_file_state(int fd) {
    pthread_mutex_lock(&jdk_files_lock);
    jdk_open_t state = jdk_open_files[fd - JDK_FD];
    pthread_mutex_unlock(&jdk_files_lock);
    return state;
}

static void jdk_file_close(int fd) {
    pthread_mutex_lock(&jdk_files_lock);
    jdk_open_files[fd - JDK_FD].file = NULL;
    pthread_mutex_unlock(&jdk_files_lock);
}

static void fd_open(int32_t *fd, void *path, int flags) {
    string_t *p = path;
    int in_image = flags == O_RDONLY ? jdk_file_open(p->data) : -1;
    if (in_image >= 0) {
        *fd = in_image;
        return;
    }
    sb_gc_enter_safe();
    int got;
    do {
        got = open(p->data, flags | O_CLOEXEC, 0666);
    } while (got < 0 && errno == EINTR);
    int failure = got < 0 ? errno : 0;
    struct stat st;
    if (!failure && fstat(got, &st) == 0 && S_ISDIR(st.st_mode)) {
        close(got);
        failure = EISDIR;
    }
    sb_gc_leave_safe();
    if (!failure) {
        *fd = got;
        return;
    }
    const char *reason = strerror(failure);
    size_t size = (size_t)p->len + strlen(reason) + 4;
    char *text = malloc(size);
    if (!text) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    snprintf(text, size, "%s (%s)", p->data, reason);
    spacebound_throw_builtin("java/io/FileNotFoundException", text);
    free(text);
}

void spacebound_fd_open_read(int32_t *fd, void *path) {
    fd_open(fd, path, O_RDONLY);
}

void spacebound_fd_open_write(int32_t *fd, void *path, int append) {
    fd_open(fd, path, O_WRONLY | O_CREAT | (append ? O_APPEND : O_TRUNC));
}

void spacebound_fd_close(int32_t *fd) {
    int open_fd = *fd;
    if (open_fd < 0) {
        return;
    }
    *fd = -1;
    if (open_fd >= JDK_FD) {
        jdk_file_close(open_fd);
        return;
    }
    if (open_fd <= 2) {
        // The JDK points the standard streams at /dev/null, so that no later
        // file gets their number.
        int null_fd = open("/dev/null", O_WRONLY);
        if (null_fd >= 0) {
            dup2(null_fd, open_fd);
            close(null_fd);
        }
        return;
    }
    sb_gc_enter_safe();
    int failed = close(open_fd) < 0 && errno != EINTR;
    sb_gc_leave_safe();
    if (failed) {
        throw_errno();
    }
}

static int fd_check_range(void *bytes, int from, int count) {
    if (!bytes) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (from < 0 || count < 0 || from > ((array_header_t *)bytes)->length - count) {
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", NULL);
        return 0;
    }
    return 1;
}

// Elements of a byte[] are 32 bits wide, so bytes move through a buffer.
static unsigned char *fd_buffer(int count, unsigned char *small, int small_size) {
    if (count <= small_size) {
        return small;
    }
    unsigned char *buffer = malloc((size_t)count);
    if (!buffer) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL);
    }
    return buffer;
}

int spacebound_fd_read(int32_t *fd, void *bytes, int from, int count) {
    if (!fd_check_range(bytes, from, count) || count == 0) {
        return 0;
    }
    if (!fd_is_open(fd)) {
        return 0;
    }
    unsigned char small[8192];
    unsigned char *buffer = fd_buffer(count, small, sizeof(small));
    if (!buffer) {
        return 0;
    }
    int open_fd = *fd;
    ssize_t got;
    int failure = 0;
    if (open_fd >= JDK_FD) {
        got = (ssize_t)jdk_file_take(open_fd, buffer, count);
    } else {
        sb_gc_enter_safe();
        do {
            got = read(open_fd, buffer, (size_t)count);
        } while (got < 0 && errno == EINTR);
        failure = errno;
        sb_gc_leave_safe();
    }
    int32_t *slots = (int32_t *)ARRAY_DATA(bytes) + from;
    for (ssize_t i = 0; i < got; i++) {
        slots[i] = (signed char)buffer[i];
    }
    if (buffer != small) {
        free(buffer);
    }
    if (got < 0) {
        errno = failure;
        throw_errno();
        return 0;
    }
    return got == 0 ? -1 : (int)got;
}

int spacebound_fd_read_byte(int32_t *fd) {
    if (!fd_is_open(fd)) {
        return 0;
    }
    int open_fd = *fd;
    unsigned char byte = 0;
    if (open_fd >= JDK_FD) {
        return jdk_file_take(open_fd, &byte, 1) ? byte : -1;
    }
    ssize_t got;
    sb_gc_enter_safe();
    do {
        got = read(open_fd, &byte, 1);
    } while (got < 0 && errno == EINTR);
    int failure = errno;
    sb_gc_leave_safe();
    if (got < 0) {
        errno = failure;
        throw_errno();
        return 0;
    }
    return got == 0 ? -1 : byte;
}

static void fd_write_all(int32_t *fd, const unsigned char *buffer, int count) {
    int open_fd = *fd;
    int failure = 0;
    sb_gc_enter_safe();
    for (int done = 0; done < count && !failure;) {
        ssize_t put = write(open_fd, buffer + done, (size_t)(count - done));
        if (put >= 0) {
            done += (int)put;
        } else if (errno != EINTR) {
            failure = errno;
        }
    }
    sb_gc_leave_safe();
    if (failure) {
        errno = failure;
        throw_errno();
    }
}

// `append` needs nothing here: the file is open with O_APPEND.
void spacebound_fd_write(int32_t *fd, void *bytes, int from, int count, int append) {
    (void)append;
    if (!fd_check_range(bytes, from, count) || count == 0 || !fd_is_open(fd)) {
        return;
    }
    unsigned char small[8192];
    unsigned char *buffer = fd_buffer(count, small, sizeof(small));
    if (!buffer) {
        return;
    }
    int32_t *slots = (int32_t *)ARRAY_DATA(bytes) + from;
    for (int i = 0; i < count; i++) {
        buffer[i] = (unsigned char)slots[i];
    }
    fd_write_all(fd, buffer, count);
    if (buffer != small) {
        free(buffer);
    }
}

void spacebound_fd_write_byte(int32_t *fd, int value, int append) {
    (void)append;
    unsigned char byte = (unsigned char)value;
    if (fd_is_open(fd)) {
        fd_write_all(fd, &byte, 1);
    }
}

long long spacebound_fd_length(int32_t *fd) {
    struct stat st;
    if (!fd_is_open(fd)) {
        return 0;
    }
    if (*fd >= JDK_FD) {
        return jdk_file_state(*fd).file->size;
    }
    if (fstat(*fd, &st) < 0) {
        throw_errno();
        return 0;
    }
    return st.st_size;
}

static long long fd_seek(int32_t *fd, long long by, int whence) {
    if (!fd_is_open(fd)) {
        return 0;
    }
    off_t at = lseek(*fd, (off_t)by, whence);
    if (at < 0) {
        throw_errno();
        return 0;
    }
    return at;
}

long long spacebound_fd_position(int32_t *fd) {
    if (*fd >= JDK_FD) {
        return jdk_file_state(*fd).at;
    }
    return fd_seek(fd, 0, SEEK_CUR);
}

long long spacebound_fd_skip(int32_t *fd, long long count) {
    if (*fd >= JDK_FD) {
        return count > 0 ? jdk_file_take(*fd, NULL, count) : 0;
    }
    long long before = fd_seek(fd, 0, SEEK_CUR);
    if (spacebound_pending) {
        return 0;
    }
    long long after = fd_seek(fd, count, SEEK_CUR);
    return spacebound_pending ? 0 : after - before;
}

int spacebound_fd_available(int32_t *fd) {
    if (!fd_is_open(fd)) {
        return 0;
    }
    if (*fd >= JDK_FD) {
        jdk_open_t state = jdk_file_state(*fd);
        return (int)(state.file->size - state.at);
    }
    struct stat st;
    long long left = 0;
    if (fstat(*fd, &st) == 0 && S_ISREG(st.st_mode)) {
        off_t at = lseek(*fd, 0, SEEK_CUR);
        left = at < 0 ? 0 : (long long)st.st_size - at;
    } else {
        int waiting = 0;
        if (ioctl(*fd, FIONREAD, &waiting) == 0) {
            left = waiting;
        }
    }
    return left < 0 ? 0 : left > INT32_MAX ? INT32_MAX : (int)left;
}

void spacebound_fd_sync(int32_t *fd) {
    sb_gc_enter_safe();
    int failed = fsync(*fd) < 0;
    sb_gc_leave_safe();
    if (failed) {
        spacebound_throw_builtin("java/io/IOException", "sync failed");
    }
}

// JavaLangAccess, whose object is null.

int spacebound_decode_ascii(void *access, void *bytes, int from, void *chars, int to, int count) {
    (void)access;
    int32_t *in = (int32_t *)ARRAY_DATA(bytes) + from;
    int32_t *out = (int32_t *)ARRAY_DATA(chars) + to;
    int i = 0;
    for (; i < count && in[i] >= 0; i++) {
        out[i] = in[i];
    }
    return i;
}

int spacebound_encode_ascii(void *access, void *chars, int from, void *bytes, int to, int count) {
    (void)access;
    int32_t *in = (int32_t *)ARRAY_DATA(chars) + from;
    int32_t *out = (int32_t *)ARRAY_DATA(bytes) + to;
    int i = 0;
    for (; i < count && in[i] < 0x80; i++) {
        out[i] = in[i];
    }
    return i;
}

void spacebound_inflate_bytes(void *access, void *bytes, int from, void *chars, int to, int count) {
    (void)access;
    int32_t *in = (int32_t *)ARRAY_DATA(bytes) + from;
    int32_t *out = (int32_t *)ARRAY_DATA(chars) + to;
    for (int i = 0; i < count; i++) {
        out[i] = in[i] & 0xff;
    }
}

// ScopedMemoryAccess and Unsafe on byte[], char[] and, with a NULL array, on
// memory outside the heap. Offsets count bytes as on the JVM, from the base
// that Unsafe.arrayBaseOffset gives here. Elements are 32 bits wide in this
// object model.

static int32_t *memory_slot(void *array, long long offset, int *width) {
    const char *name = (*(spacebound_class_t **)array)->name;
    *width = strcmp(name, "[B") == 0 ? 1 : strcmp(name, "[C") == 0 ? 2 : 0;
    if (!*width) {
        fprintf(stderr, "spacebound: buffer access to %s is not supported\n", name);
        abort();
    }
    return (int32_t *)ARRAY_DATA(array) + (offset - (long long)sizeof(array_header_t)) / *width;
}

static void memory_to_native(const int32_t *in, uint8_t *out, long long bytes, int width) {
    for (long long i = 0; i < bytes / width; i++) {
        if (width == 1) {
            out[i] = (uint8_t)in[i];
        } else {
            uint16_t unit = (uint16_t)in[i];
            memcpy(out + 2 * i, &unit, 2);
        }
    }
}

static void memory_from_native(const uint8_t *in, int32_t *out, long long bytes, int width) {
    for (long long i = 0; i < bytes / width; i++) {
        if (width == 1) {
            out[i] = (int8_t)in[i];
        } else {
            uint16_t unit;
            memcpy(&unit, in + 2 * i, 2);
            out[i] = unit;
        }
    }
}

void spacebound_memory_copy(void *access, void *from_session, void *to_session, void *from, long long from_offset,
    void *to, long long to_offset, long long bytes) {
    (void)access;
    (void)from_session;
    (void)to_session;
    int from_width;
    int to_width;
    if (!from && !to) {
        memmove((void *)(intptr_t)to_offset, (void *)(intptr_t)from_offset, (size_t)bytes);
        return;
    }
    if (!from) {
        int32_t *slots = memory_slot(to, to_offset, &to_width);
        memory_from_native((uint8_t *)(intptr_t)from_offset, slots, bytes, to_width);
        return;
    }
    if (!to) {
        int32_t *slots = memory_slot(from, from_offset, &from_width);
        memory_to_native(slots, (uint8_t *)(intptr_t)to_offset, bytes, from_width);
        return;
    }
    int32_t *in = memory_slot(from, from_offset, &from_width);
    int32_t *out = memory_slot(to, to_offset, &to_width);
    if (from_width != to_width) {
        fprintf(stderr, "spacebound: copying between byte and char buffers is not supported\n");
        abort();
    }
    memmove(out, in, (size_t)(bytes / from_width) * sizeof(int32_t));
}

// "No mismatch in the first elements, `length` still to check": the caller
// then compares them one by one.
int spacebound_memory_mismatch(void *access, void *a_session, void *b_session, void *a, long long a_offset,
    void *b, long long b_offset, int length, int log2_scale) {
    (void)access;
    (void)a_session;
    (void)b_session;
    (void)a;
    (void)a_offset;
    (void)b;
    (void)b_offset;
    (void)log2_scale;
    return ~length;
}

static uint64_t memory_get(void *array, long long offset, int big_endian, int bytes) {
    int width;
    uint64_t value = 0;
    if (!array) {
        const uint8_t *raw = (const uint8_t *)(intptr_t)offset;
        for (int i = 0; i < bytes; i++) {
            value = value << 8 | raw[big_endian ? i : bytes - 1 - i];
        }
        return value;
    }
    int32_t *in = memory_slot(array, offset, &width);
    for (int i = 0; i < bytes; i++) {
        value = value << 8 | (uint8_t)in[big_endian ? i : bytes - 1 - i];
    }
    return value;
}

static void memory_put(void *array, long long offset, uint64_t value, int big_endian, int bytes) {
    int width;
    if (!array) {
        uint8_t *raw = (uint8_t *)(intptr_t)offset;
        for (int i = 0; i < bytes; i++) {
            raw[big_endian ? bytes - 1 - i : i] = (uint8_t)(value >> (8 * i));
        }
        return;
    }
    int32_t *out = memory_slot(array, offset, &width);
    for (int i = 0; i < bytes; i++) {
        out[big_endian ? bytes - 1 - i : i] = (int8_t)(value >> (8 * i));
    }
}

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

int spacebound_memory_get_byte(void *access, void *session, void *array, long long offset) {
    (void)access;
    (void)session;
    return (int8_t)memory_get(array, offset, 0, 1);
}

void spacebound_memory_put_byte(void *access, void *session, void *array, long long offset, int value) {
    (void)access;
    (void)session;
    memory_put(array, offset, (uint64_t)value, 0, 1);
}

// Unsafe on memory outside the heap.

long long spacebound_unsafe_allocate(void *access, long long bytes) {
    (void)access;
    void *memory = malloc((size_t)bytes);
    if (!memory && bytes) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL);
    }
    return (long long)(intptr_t)memory;
}

void spacebound_unsafe_free(void *access, long long address) {
    (void)access;
    free((void *)(intptr_t)address);
}

int spacebound_unsafe_get_byte(void *access, long long address) {
    (void)access;
    return *(int8_t *)(intptr_t)address;
}

void spacebound_unsafe_put_byte(void *access, long long address, int value) {
    (void)access;
    *(int8_t *)(intptr_t)address = (int8_t)value;
}

void spacebound_unsafe_set_memory(void *access, long long address, long long bytes, int value) {
    (void)access;
    memset((void *)(intptr_t)address, value, (size_t)bytes);
}

void spacebound_bits_set_memory(long long address, long long bytes, int value) {
    spacebound_unsafe_set_memory(NULL, address, bytes, value);
}

void spacebound_unsafe_copy_memory(
    void *access, void *from, long long from_offset, void *to, long long to_offset, long long bytes) {
    spacebound_memory_copy(access, NULL, NULL, from, from_offset, to, to_offset, bytes);
}

int spacebound_unsafe_page_size(void *access) {
    (void)access;
    return (int)sysconf(_SC_PAGESIZE);
}

// A Cleaner runs its action when the object is closed, not when the collector
// finds it unreachable. The action stands in for the Cleanable.

void *spacebound_cleaner_register(void *cleaner, void *object, void *action) {
    (void)cleaner;
    (void)object;
    return action;
}

void spacebound_cleaner_clean(void *action) {
    spacebound_vtable_invoke_run(action, spacebound_slot_run);
}

// java.security.SecureRandom, which has no state here.

spacebound_class_t spacebound_SecureRandom_class = {
    CLASS_HEADER, "java/security/SecureRandom", &spacebound_Object_class, NULL, 0};

void *spacebound_secure_random_new(void) {
    void *random = spacebound_alloc(sizeof(spacebound_class_t *));
    *(spacebound_class_t **)random = &spacebound_SecureRandom_class;
    return random;
}

void spacebound_secure_random_init(void *random) {
    (void)random;
}

long long spacebound_secure_random_long(void *random) {
    (void)random;
    long long value;
    if (getentropy(&value, sizeof(value)) != 0) {
        fprintf(stderr, "spacebound: no random numbers from the system\n");
        abort();
    }
    return value;
}

void spacebound_secure_random_bytes(void *random, void *bytes) {
    int32_t *slots = (int32_t *)ARRAY_DATA(bytes);
    int length = ((array_header_t *)bytes)->length;
    long long pool = 0;
    for (int i = 0; i < length; i++) {
        pool = i % 8 ? pool >> 8 : spacebound_secure_random_long(random);
        slots[i] = (int8_t)pool;
    }
}

int spacebound_secure_random_int(void *random) {
    return (int)spacebound_secure_random_long(random);
}

void *spacebound_static_property(const char *name) {
    return spacebound_system_get_property0(string_of(name));
}

// A lone surrogate becomes "?"; the JVM rejects it.
void *spacebound_access_get_bytes(void *access, void *text, void *charset) {
    (void)access;
    return spacebound_string_get_bytes_cs(text, charset);
}

static void *bytes_of(const char *data, size_t length) {
    void *array = spacebound_new_primitive_array('B', (int)length);
    if (!spacebound_pending) {
        memory_from_native((const uint8_t *)data, (int32_t *)ARRAY_DATA(array), (long long)length, 1);
    }
    return array;
}

// sun.nio.fs.UnixNativeDispatcher. Paths are addresses of C strings. A failed
// call leaves its errno for `spacebound_nio_error`, which compiled code turns
// into a UnixException.

static _Thread_local int nio_errno;

int spacebound_nio_error(void) {
    int error = nio_errno;
    nio_errno = 0;
    return error;
}

#define PATH(address) ((const char *)(intptr_t)(address))

// Runs a system call that can block, again after each signal.
#define NIO_CALL(result, call)                     \
    do {                                           \
        sb_gc_enter_safe();                        \
        do {                                       \
            result = (call);                       \
        } while (result == -1 && errno == EINTR);  \
        int nio_error_ = errno;                    \
        sb_gc_leave_safe();                        \
        nio_errno = result == -1 ? nio_error_ : 0; \
    } while (0)

#define NIO_VOID(name, parameters, call) \
    void spacebound_nio_##name parameters { \
        long long result;                \
        NIO_CALL(result, call);          \
    }

NIO_VOID(close, (int fd), close(fd))
NIO_VOID(link, (long long from, long long to), link(PATH(from), PATH(to)))
NIO_VOID(unlink, (long long path), unlink(PATH(path)))
NIO_VOID(rename, (long long from, long long to), rename(PATH(from), PATH(to)))
NIO_VOID(mkdir, (long long path, int mode), mkdir(PATH(path), (mode_t)mode))
NIO_VOID(rmdir, (long long path), rmdir(PATH(path)))
NIO_VOID(symlink, (long long target, long long link), symlink(PATH(target), PATH(link)))
NIO_VOID(chown, (long long path, int uid, int gid), chown(PATH(path), (uid_t)uid, (gid_t)gid))
NIO_VOID(lchown, (long long path, int uid, int gid), lchown(PATH(path), (uid_t)uid, (gid_t)gid))
NIO_VOID(fchown, (int fd, int uid, int gid), fchown(fd, (uid_t)uid, (gid_t)gid))
NIO_VOID(chmod, (long long path, int mode), chmod(PATH(path), (mode_t)mode))
NIO_VOID(fchmod, (int fd, int mode), fchmod(fd, (mode_t)mode))

// A channel needs a file of the system, so it gets a copy without a name.
static int image_copy_open(const char *path, int flags) {
    jdk_file_t file;
    if ((flags & O_ACCMODE) != O_RDONLY) {
        nio_errno = EROFS;
        return -1;
    }
    if (image_file(path, &file) != 0) {
        nio_errno = errno;
        return -1;
    }
    FILE *copy = tmpfile();
    int fd = -1;
    if (copy && fwrite(file.data, 1, (size_t)file.size, copy) == (size_t)file.size && fflush(copy) == 0) {
        fd = fcntl(fileno(copy), F_DUPFD_CLOEXEC, 0);
    }
    nio_errno = fd < 0 || lseek(fd, 0, SEEK_SET) < 0 ? errno : 0;
    if (copy) {
        fclose(copy);
    }
    return fd;
}

int spacebound_nio_open(long long path, int flags, int mode) {
    int fd;
    if (is_image_path(PATH(path))) {
        return image_copy_open(PATH(path), flags);
    }
    NIO_CALL(fd, open(PATH(path), flags | O_CLOEXEC, (mode_t)mode));
    return fd;
}

int spacebound_nio_read(int fd, long long buffer, int length) {
    int count;
    NIO_CALL(count, (int)read(fd, (void *)(intptr_t)buffer, (size_t)length));
    return count;
}

int spacebound_nio_write(int fd, long long buffer, int length) {
    int count;
    NIO_CALL(count, (int)write(fd, (void *)(intptr_t)buffer, (size_t)length));
    return count;
}

// 0 or the errno; not an exception.
int spacebound_nio_access(long long path, int mode) {
    return file_access(PATH(path), mode) == 0 ? 0 : errno;
}

void *spacebound_nio_getcwd(void) {
    char path[PATH_MAX + 1];
    if (!getcwd(path, sizeof(path))) {
        nio_errno = errno;
        return NULL;
    }
    return bytes_of(path, strlen(path));
}

void *spacebound_nio_readlink(long long path) {
    char target[PATH_MAX + 1];
    ssize_t length = readlink(PATH(path), target, sizeof(target));
    if (length < 0) {
        nio_errno = errno;
        return NULL;
    }
    return bytes_of(target, (size_t)length);
}

void *spacebound_nio_realpath(long long path) {
    char resolved[PATH_MAX + 1];
    if (is_image_path(PATH(path)) && image_entry(PATH(path)) != -2) {
        return bytes_of(PATH(path), without_slashes(PATH(path)));
    }
    if (!realpath(PATH(path), resolved)) {
        nio_errno = errno;
        return NULL;
    }
    return bytes_of(resolved, strlen(resolved));
}

void *spacebound_nio_strerror(int error) {
    char text[1024];
#ifdef __APPLE__
    strerror_r(error, text, sizeof(text));
#else
    snprintf(text, sizeof(text), "%s", strerror(error));
#endif
    return bytes_of(text, strlen(text));
}

long long spacebound_nio_opendir(long long path) {
    listing_t *list = list_directory(PATH(path));
    if (!list) {
        nio_errno = errno;
    }
    return (long long)(intptr_t)list;
}

void spacebound_nio_closedir(long long dir) {
    listing_free((listing_t *)(intptr_t)dir);
}

void *spacebound_nio_readdir(long long dir) {
    listing_t *list = (listing_t *)(intptr_t)dir;
    if (list->next == list->count) {
        nio_errno = 0;
        return NULL;
    }
    const char *name = list->names[list->next++];
    return bytes_of(name, strlen(name));
}

// The fields of UnixFileAttributes, in the order that `emitFileAttributes`
// reads them.
static _Thread_local long long nio_attributes[16];

long long *spacebound_nio_attributes(void) {
    return nio_attributes;
}

static int nio_attributes_of(int failed, const struct stat *st) {
    if (failed) {
        return errno;
    }
#ifdef __APPLE__
    struct timespec atime = st->st_atimespec, mtime = st->st_mtimespec, ctime = st->st_ctimespec;
    struct timespec birth = st->st_birthtimespec;
#else
    struct timespec atime = st->st_atim, mtime = st->st_mtim, ctime = st->st_ctim;
    struct timespec birth = {0, 0};
#endif
    long long fields[16] = {st->st_mode, (long long)st->st_ino, (long long)st->st_dev, (long long)st->st_rdev,
        (long long)st->st_nlink, st->st_uid, st->st_gid, (long long)st->st_size, atime.tv_sec, atime.tv_nsec,
        mtime.tv_sec, mtime.tv_nsec, ctime.tv_sec, ctime.tv_nsec, birth.tv_sec, birth.tv_nsec};
    memcpy(nio_attributes, fields, sizeof(fields));
    return 0;
}

// `fields` is the address of the first of the four fields of a
// sun.nio.fs.UnixFileStoreAttributes.
void spacebound_nio_statvfs(long long path, long long *fields) {
    struct statvfs st;
    int result;
    NIO_CALL(result, statvfs(PATH(path), &st));
    if (result == 0) {
        fields[0] = (long long)st.f_frsize;
        fields[1] = (long long)st.f_blocks;
        fields[2] = (long long)st.f_bfree;
        fields[3] = (long long)st.f_bavail;
    }
}

int spacebound_nio_stat(long long path) {
    struct stat st;
    return nio_attributes_of(file_stat(PATH(path), &st) != 0, &st);
}

void spacebound_nio_lstat(long long path) {
    struct stat st;
    nio_errno = nio_attributes_of((is_image_path(PATH(path)) ? file_stat(PATH(path), &st) : lstat(PATH(path), &st)) != 0, &st);
}

void spacebound_nio_fstat(int fd) {
    struct stat st;
    nio_errno = nio_attributes_of(fstat(fd, &st) != 0, &st);
}

static struct timeval micros_to_timeval(long long micros) {
    long long seconds = micros / 1000000;
    long long rest = micros % 1000000;
    if (rest < 0) {
        seconds--;
        rest += 1000000;
    }
    return (struct timeval){.tv_sec = seconds, .tv_usec = (int)rest};
}

static struct timespec nanos_to_timespec(long long nanos) {
    long long seconds = nanos / 1000000000;
    long long rest = nanos % 1000000000;
    if (rest < 0) {
        seconds--;
        rest += 1000000000;
    }
    return (struct timespec){.tv_sec = seconds, .tv_nsec = (long)rest};
}

#define NIO_TIMES(name, parameters, call)                                                  \
    void spacebound_nio_##name parameters {                                                \
        struct timeval times[2] = {micros_to_timeval(accessed), micros_to_timeval(modified)}; \
        int result;                                                                        \
        NIO_CALL(result, call);                                                            \
    }

NIO_TIMES(utimes, (long long path, long long accessed, long long modified), utimes(PATH(path), times))
NIO_TIMES(lutimes, (long long path, long long accessed, long long modified), lutimes(PATH(path), times))
NIO_TIMES(futimes, (int fd, long long accessed, long long modified), futimes(fd, times))

void spacebound_nio_futimens(int fd, long long accessed, long long modified) {
    struct timespec times[2] = {nanos_to_timespec(accessed), nanos_to_timespec(modified)};
    int result;
    NIO_CALL(result, futimens(fd, times));
}

static void *nio_name(const char *name) {
    if (!name || !name[0]) {
        nio_errno = errno ? errno : ENOENT;
        return NULL;
    }
    return bytes_of(name, strlen(name));
}

void *spacebound_nio_getpwuid(int uid) {
    char text[4096];
    struct passwd entry, *found = NULL;
    errno = getpwuid_r((uid_t)uid, &entry, text, sizeof(text), &found);
    return nio_name(found ? found->pw_name : NULL);
}

void *spacebound_nio_getgrgid(int gid) {
    char text[16384];
    struct group entry, *found = NULL;
    errno = getgrgid_r((gid_t)gid, &entry, text, sizeof(text), &found);
    return nio_name(found ? found->gr_name : NULL);
}

// -1 when there is no such name.
int spacebound_nio_getpwnam(long long name) {
    char text[4096];
    struct passwd entry, *found = NULL;
    getpwnam_r(PATH(name), &entry, text, sizeof(text), &found);
    return found ? (int)found->pw_uid : -1;
}

int spacebound_nio_getgrnam(long long name) {
    char text[16384];
    struct group entry, *found = NULL;
    getgrnam_r(PATH(name), &entry, text, sizeof(text), &found);
    return found ? (int)found->gr_gid : -1;
}

// The SUPPORTS_ constants of UnixNativeDispatcher: futimes, futimens and
// lutimes, and on macOS the time a file was made. Not openat, which only a
// SecureDirectoryStream needs, and not extended attributes.
int spacebound_nio_init(void) {
#ifdef __APPLE__
    return 4 | 8 | 16 | 65536;
#else
    return 4 | 8 | 16;
#endif
}

// sun.nio.fs.BsdNativeDispatcher

int spacebound_nio_clonefile(long long from, long long to, int flags) {
#ifdef __APPLE__
    int result;
    NIO_CALL(result, clonefile(PATH(from), PATH(to), (uint32_t)flags));
    return result;
#else
    (void)from;
    (void)to;
    (void)flags;
    nio_errno = ENOTSUP;
    return -1;
#endif
}

#ifdef __APPLE__
static size_t attribute_times(
    struct attrlist *list, struct timespec *times, int which, long long modified, long long accessed,
    long long created) {
    memset(list, 0, sizeof(*list));
    list->bitmapcount = ATTR_BIT_MAP_COUNT;
    list->commonattr = (attrgroup_t)which;
    size_t count = 0;
    if (which & ATTR_CMN_CRTIME) {
        times[count++] = nanos_to_timespec(created);
    }
    if (which & ATTR_CMN_MODTIME) {
        times[count++] = nanos_to_timespec(modified);
    }
    if (which & ATTR_CMN_ACCTIME) {
        times[count++] = nanos_to_timespec(accessed);
    }
    return count * sizeof(struct timespec);
}

void spacebound_nio_setattrlist(
    long long path, int which, long long modified, long long accessed, long long created, long long options) {
    struct attrlist list;
    struct timespec times[3];
    size_t size = attribute_times(&list, times, which, modified, accessed, created);
    int result;
    NIO_CALL(result, setattrlist(PATH(path), &list, times, size, (unsigned int)options));
}

void spacebound_nio_fsetattrlist(
    int fd, int which, long long modified, long long accessed, long long created, long long options) {
    struct attrlist list;
    struct timespec times[3];
    size_t size = attribute_times(&list, times, which, modified, accessed, created);
    int result;
    NIO_CALL(result, fsetattrlist(fd, &list, times, size, (unsigned int)options));
}
#endif

// sun.nio.fs.UnixFileSystem: copies through the memory at `address`.
void spacebound_nio_buffered_copy(int to, int from, long long address, int size, long long cancel) {
    volatile int *cancelled = (volatile int *)(intptr_t)cancel;
    char *buffer = (char *)(intptr_t)address;
    for (;;) {
        ssize_t count;
        NIO_CALL(count, read(from, buffer, (size_t)size));
        if (count <= 0) {
            return;
        }
        if (cancelled && *cancelled) {
            nio_errno = ECANCELED;
            return;
        }
        for (ssize_t done = 0; done < count;) {
            ssize_t written;
            NIO_CALL(written, write(to, buffer + done, (size_t)(count - done)));
            if (written < 0) {
                return;
            }
            done += written;
        }
    }
}

// sun.nio.ch.UnixFileDispatcherImpl, for FileChannel. A FileDescriptor arrives
// as the address of its number.

static long long channel_result(long long result) {
    int error = spacebound_nio_error();
    if (error) {
        errno = error;
        throw_errno();
        return -5; // IOStatus.THROWN
    }
    return result;
}

// IOStatus.EOF
static int channel_read(long long count) {
    return (int)channel_result(count == 0 ? -1 : count);
}

int spacebound_channel_read(int32_t *fd, long long address, int length) {
    ssize_t count;
    NIO_CALL(count, read(*fd, (void *)(intptr_t)address, (size_t)length));
    return channel_read(count);
}

int spacebound_channel_pread(int32_t *fd, long long address, int length, long long position) {
    ssize_t count;
    NIO_CALL(count, pread(*fd, (void *)(intptr_t)address, (size_t)length, (off_t)position));
    return channel_read(count);
}

int spacebound_channel_write(int32_t *fd, long long address, int length) {
    ssize_t count;
    NIO_CALL(count, write(*fd, (void *)(intptr_t)address, (size_t)length));
    return (int)channel_result(count);
}

int spacebound_channel_pwrite(int32_t *fd, long long address, int length, long long position) {
    ssize_t count;
    NIO_CALL(count, pwrite(*fd, (void *)(intptr_t)address, (size_t)length, (off_t)position));
    return (int)channel_result(count);
}

int spacebound_channel_force(int32_t *fd, int metadata) {
    (void)metadata;
    int result;
#ifdef __APPLE__
    NIO_CALL(result, fcntl(*fd, F_FULLFSYNC));
    if (result == -1 && nio_errno == ENOTSUP) {
        NIO_CALL(result, fsync(*fd));
    }
#else
    NIO_CALL(result, fsync(*fd));
#endif
    return (int)channel_result(result);
}

// A negative position asks for the current one.
long long spacebound_channel_seek(int32_t *fd, long long position) {
    long long result;
    NIO_CALL(result, (long long)(position < 0 ? lseek(*fd, 0, SEEK_CUR) : lseek(*fd, (off_t)position, SEEK_SET)));
    return channel_result(result);
}

int spacebound_channel_truncate(int32_t *fd, long long size) {
    int result;
    NIO_CALL(result, ftruncate(*fd, (off_t)size));
    return (int)channel_result(result);
}

long long spacebound_channel_size(int32_t *fd) {
    struct stat st;
    int result;
    NIO_CALL(result, fstat(*fd, &st));
    return channel_result(result == 0 ? (long long)st.st_size : result);
}

// sun.nio.ch.FileKey: which file a descriptor names. `key` is the address of
// its two fields, the device and the inode.
void spacebound_channel_file_key(long long *key, int32_t *fd) {
    struct stat st;
    int result;
    NIO_CALL(result, fstat(*fd, &st));
    if (channel_result(result) == 0) {
        key[0] = (long long)st.st_dev;
        key[1] = (long long)st.st_ino;
    }
}

// jdk.internal.access.JavaNioAccess. No buffer belongs to an arena.
int spacebound_buffer_has_session(void *access, void *buffer) {
    (void)access;
    (void)buffer;
    return 0;
}

void spacebound_buffer_session(void *access, void *buffer) {
    (void)access;
    (void)buffer;
}

long long spacebound_buffer_address(void *access, long long *address) {
    (void)access;
    return *address;
}

static struct flock channel_lock(short type, long long position, long long size) {
    struct flock lock;
    memset(&lock, 0, sizeof(lock));
    lock.l_whence = SEEK_SET;
    lock.l_start = (off_t)position;
    lock.l_len = size == INT64_MAX ? 0 : (off_t)size;
    lock.l_type = type;
    return lock;
}

// 0 locked, -1 held by another process, 2 interrupted.
int spacebound_channel_lock(int32_t *fd, int blocking, long long position, long long size, int shared) {
    struct flock lock = channel_lock(shared ? F_RDLCK : F_WRLCK, position, size);
    sb_gc_enter_safe();
    int failed = fcntl(*fd, blocking ? F_SETLKW : F_SETLK, &lock) < 0;
    int error = errno;
    sb_gc_leave_safe();
    if (!failed) {
        return 0;
    }
    if (!blocking && (error == EAGAIN || error == EACCES)) {
        return -1;
    }
    if (error == EINTR) {
        return 2;
    }
    errno = error;
    throw_errno();
    return 0;
}

void spacebound_channel_release(int32_t *fd, long long position, long long size) {
    struct flock lock = channel_lock(F_UNLCK, position, size);
    int result;
    NIO_CALL(result, fcntl(*fd, F_SETLK, &lock));
    channel_result(result);
}

void spacebound_channel_close(int fd) {
    int result;
    NIO_CALL(result, close(fd));
    channel_result(result);
}

int spacebound_channel_number(int32_t *fd) {
    return *fd;
}

void spacebound_channel_set_number(int32_t *fd, int number) {
    *fd = number;
}

int spacebound_page_size(void) {
    return (int)sysconf(_SC_PAGESIZE);
}

// Frees the memory of a NativeBuffer, whose `address` field this points to.
void spacebound_native_buffer_free(long long *address) {
    free((void *)(intptr_t)*address);
    *address = 0;
}

// java.io.UnixFileSystem. A File arrives as its path.

static const char *path_text(void *path) {
    return ((string_t *)path)->data;
}

int spacebound_ufs_attributes(void *system, void *path) {
    (void)system;
    struct stat st;
    if (file_stat(path_text(path), &st) != 0) {
        return 0;
    }
    return 1 | (S_ISREG(st.st_mode) ? 2 : 0) | (S_ISDIR(st.st_mode) ? 4 : 0);
}

int spacebound_ufs_check_access(void *system, void *path, int access_mode) {
    (void)system;
    int mode = (access_mode & 4 ? R_OK : 0) | (access_mode & 2 ? W_OK : 0) | (access_mode & 1 ? X_OK : 0);
    return file_access(path_text(path), mode) == 0;
}

long long spacebound_ufs_last_modified(void *system, void *path) {
    (void)system;
    struct stat st;
    if (file_stat(path_text(path), &st) != 0) {
        return 0;
    }
#ifdef __APPLE__
    struct timespec at = st.st_mtimespec;
#else
    struct timespec at = st.st_mtim;
#endif
    return (long long)at.tv_sec * 1000 + at.tv_nsec / 1000000;
}

long long spacebound_ufs_length(void *system, void *path) {
    (void)system;
    struct stat st;
    return file_stat(path_text(path), &st) == 0 ? (long long)st.st_size : 0;
}

int spacebound_ufs_set_permission(void *system, void *path, int access_mode, int enable, int owner_only) {
    (void)system;
    int bits = access_mode & 7;
    mode_t change = (mode_t)(owner_only ? bits << 6 : bits << 6 | bits << 3 | bits);
    struct stat st;
    if (file_stat(path_text(path), &st) != 0) {
        return 0;
    }
    mode_t mode = (mode_t)(st.st_mode & 07777);
    return chmod(path_text(path), enable ? mode | change : mode & (mode_t)~change) == 0;
}

int spacebound_ufs_create_exclusively(void *system, void *path) {
    (void)system;
    if (strcmp(path_text(path), "/") == 0) {
        return 0;
    }
    int fd = open(path_text(path), O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0666);
    if (fd < 0) {
        if (errno != EEXIST) {
            throw_errno();
        }
        return 0;
    }
    close(fd);
    return 1;
}

int spacebound_ufs_delete(void *system, void *path) {
    (void)system;
    return remove(path_text(path)) == 0;
}

void *spacebound_ufs_list(void *system, void *path) {
    (void)system;
    listing_t *list = list_directory(path_text(path));
    if (!list) {
        return NULL;
    }
    void *array = spacebound_new_objarray(&spacebound_String_class, list->count);
    for (int i = 0; i < list->count; i++) {
        ((void **)ARRAY_DATA(array))[i] = string_of(list->names[i]);
    }
    listing_free(list);
    return array;
}

int spacebound_ufs_create_directory(void *system, void *path) {
    (void)system;
    return mkdir(path_text(path), 0777) == 0;
}

int spacebound_ufs_rename(void *system, void *from, void *to) {
    (void)system;
    return rename(path_text(from), path_text(to)) == 0;
}

int spacebound_ufs_set_last_modified(void *system, void *path, long long millis) {
    (void)system;
    struct stat st;
    if (file_stat(path_text(path), &st) != 0) {
        return 0;
    }
    struct timeval times[2] = {{.tv_sec = st.st_atime, .tv_usec = 0}, micros_to_timeval(millis * 1000)};
#ifdef __APPLE__
    times[0].tv_usec = (int)(st.st_atimespec.tv_nsec / 1000);
#else
    times[0].tv_usec = st.st_atim.tv_nsec / 1000;
#endif
    return utimes(path_text(path), times) == 0;
}

int spacebound_ufs_set_read_only(void *system, void *path) {
    return spacebound_ufs_set_permission(system, path, 2, 0, 0);
}

// 0 the whole file system, 1 free, 2 free for this user.
long long spacebound_ufs_space(void *system, void *path, int which) {
    (void)system;
    struct statvfs st;
    if (statvfs(path_text(path), &st) != 0) {
        return 0;
    }
    unsigned long long blocks = which == 0 ? st.f_blocks : which == 1 ? st.f_bfree : st.f_bavail;
    return (long long)(blocks * st.f_frsize);
}

long long spacebound_ufs_name_max(void *system, void *path) {
    (void)system;
    long length = pathconf(path_text(path), _PC_NAME_MAX);
    return length == -1 ? 255 : length;
}

// Removes "." and "name/.." from an absolute path.
static void collapse_path(char *path) {
    char *out = path;
    for (char *in = path; *in;) {
        char *end = strchr(in + 1, '/');
        size_t length = end ? (size_t)(end - in) : strlen(in);
        if (length == 3 && memcmp(in, "/..", 3) == 0) {
            while (out > path && *--out != '/') {
            }
        } else if (!(length == 2 && memcmp(in, "/.", 2) == 0) && length > 1) {
            memmove(out, in, length);
            out += length;
        }
        in += length;
    }
    if (out == path) {
        *out++ = '/';
    }
    *out = '\0';
}

// The real path of as much of the path as exists, then the rest.
void *spacebound_ufs_canonicalize(void *system, void *path) {
    (void)system;
    const char *text = path_text(path);
    char resolved[PATH_MAX + 1];
    if (realpath(text, resolved)) {
        return string_of(resolved);
    }
    size_t length = strlen(text);
    if (length >= PATH_MAX) {
        errno = ENAMETOOLONG;
        throw_errno();
        return NULL;
    }
    char prefix[PATH_MAX + 1];
    char whole[2 * PATH_MAX + 2];
    memcpy(prefix, text, length + 1);
    snprintf(whole, sizeof(whole), "%s", text);
    for (size_t cut = length; cut > 0; cut--) {
        if (prefix[cut] != '/') {
            continue;
        }
        prefix[cut] = '\0';
        if (realpath(prefix, resolved)) {
            size_t end = strlen(resolved);
            snprintf(whole, sizeof(whole), "%s%s", end > 0 && resolved[end - 1] == '/' ? "" : resolved, text + cut);
            break;
        }
        if (errno != ENOENT && errno != ENOTDIR && errno != EACCES) {
            throw_errno();
            return NULL;
        }
    }
    collapse_path(whole);
    return string_of(whole);
}

// jdk.internal.util.ByteArray: big-endian numbers in a byte[].

#define BYTES_OFFSET ((long long)sizeof(array_header_t))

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

// ArraysSupport.mismatch(byte[], byte[], int): the first index that differs
// below `length`, or -1.
int spacebound_bytes_mismatch(void *a, void *b, int length) {
    if (!a || !b) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    const int32_t *left = (const int32_t *)ARRAY_DATA(a);
    const int32_t *right = (const int32_t *)ARRAY_DATA(b);
    for (int i = 0; i < length; i++) {
        if (left[i] != right[i]) {
            return i;
        }
    }
    return -1;
}

// ArraysSupport.vectorizedMismatch compares in words, which a `byte[]` here
// does not hold. The answer leaves every element to the caller's own loop.
int spacebound_vectorized_mismatch(
    void *a, long long a_offset, void *b, long long b_offset, int length, int log2_scale) {
    (void)a;
    (void)a_offset;
    (void)b;
    (void)b_offset;
    (void)log2_scale;
    return ~length;
}

// jdk.internal.access.JavaIOFileDescriptorAccess, on the address of a field
// of the descriptor: its number or whether it appends.
int spacebound_fd_access_get(void *access, int32_t *field) {
    (void)access;
    return *field;
}

void spacebound_fd_access_set(void *access, int32_t *field, int value) {
    (void)access;
    *field = value;
}

void spacebound_fd_access_close(void *access, int32_t *fd) {
    (void)access;
    spacebound_fd_close(fd);
}

void spacebound_lines_unmap(void *spliterator) {
    (void)spliterator;
}

void *spacebound_file_encoding(void) {
    return string_of("UTF-8");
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
    return string_of(text);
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
    size_t length = (size_t)word->len;
    for (const char *at = words; (at = strstr(at, word->data)); at++) {
        if ((at == words || at[-1] == ' ') && at[length] == ' ') {
            return 1;
        }
    }
    return 0;
}

// The name of a zone, or null if it has none and TimeZone makes one from the
// offset. Only English names are here.
void *spacebound_zone_display_name(void *id, int summer, int style, void *locale) {
    string_t *language = spacebound_locale_get_language(locale);
    string_t *country = spacebound_locale_get_country(locale);
    if (strcmp(language->data, "en") != 0
        || (country->len && strcmp(country->data, "US") != 0 && strcmp(country->data, "MX") != 0))
    {
        fprintf(stderr, "spacebound: time zone names of locale %s_%s are not supported\n", language->data,
            country->data);
        abort();
    }
    for (size_t i = 0; i < sizeof(sb_zone_names) / sizeof(sb_zone_names[0]); i++) {
        if (((string_t *)id)->len && has_word(sb_zone_names[i][0], id)) {
            const char *name = sb_zone_names[i][1 + (style ? 2 : 0) + (summer ? 1 : 0)];
            return spacebound_new_string(name, (int)strlen(name));
        }
    }
    return NULL;
}

static int week_data(void *locale, int minimal) {
    string_t *country = spacebound_locale_get_country(locale);
    if (!country->len) {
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

// Only a language tag can name another region.
void *spacebound_locale_region(void *locale) {
    return locale;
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
    size_t size = (size_t)text->len + 48;
    char *message = malloc(size);
    if (!message) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    snprintf(message, size, "Error at index %d in: \"%s\"", at, text->data);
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
    if (from < 0 || from > to || to > spacebound_string_length(text)) {
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", NULL);
        return 0;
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
    return spacebound_new_string(text, 36);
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
    const int32_t *slots = (const int32_t *)ARRAY_DATA(bytes);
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
    int32_t *out = (int32_t *)ARRAY_DATA(result);
    for (int i = 0; i < 16; i++) {
        out[i] = (int8_t)(state[i / 4] >> 8 * (i % 4));
    }
    return result;
}

// java.util.zip.CRC32

static uint32_t crc32_step(uint32_t crc, uint8_t byte) {
    crc ^= byte;
    for (int bit = 0; bit < 8; bit++) {
        crc = crc >> 1 ^ (crc & 1 ? 0xedb88320u : 0);
    }
    return crc;
}

int spacebound_crc32_byte(int crc, int byte) {
    return (int)~crc32_step(~(uint32_t)crc, (uint8_t)byte);
}

int spacebound_crc32_bytes(int crc, void *bytes, int from, int count) {
    const int32_t *slots = (const int32_t *)ARRAY_DATA(bytes) + from;
    uint32_t state = ~(uint32_t)crc;
    for (int i = 0; i < count; i++) {
        state = crc32_step(state, (uint8_t)slots[i]);
    }
    return (int)~state;
}

int spacebound_crc32_memory(int crc, long long address, int from, int count) {
    const uint8_t *memory = (const uint8_t *)(intptr_t)address + from;
    uint32_t state = ~(uint32_t)crc;
    for (int i = 0; i < count; i++) {
        state = crc32_step(state, memory[i]);
    }
    return (int)~state;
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
    size_t length = (size_t)s->len;
    size_t anchor = length;
    while (anchor > 0 && s->data[anchor - 1] != '#') {
        anchor--;
    }
    const char *type = anchor > 1 ? content_type_of(s->data, anchor - 1) : NULL;
    if (!type) {
        type = content_type_of(s->data, length);
    }
    return type ? string_of(type) : NULL;
}

// The date in the headers of a file URL, "EEE, dd MMM yyyy HH:mm:ss 'GMT'".
// One object stands in for the JDK's date and its format.
typedef struct {
    spacebound_class_t *cls;
    long long millis;
} header_date_t;

void *spacebound_header_date_new(void) {
    header_date_t *date = alloc_atomic(sizeof(header_date_t));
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
    return string_of(text);
}

void spacebound_store_fence(void *access) {
    (void)access;
    atomic_thread_fence(memory_order_release);
}

int spacebound_character_is_high_surrogate(int c) {
    return c >= 0xd800 && c <= 0xdbff;
}

int spacebound_character_is_low_surrogate(int c) {
    return c >= 0xdc00 && c <= 0xdfff;
}

int spacebound_character_to_code_point(int high, int low) {
    return (high << 10) + low + (0x10000 - (0xd800 << 10) - 0xdc00);
}

int spacebound_character_high_surrogate(int cp) {
    return (uint16_t)(((uint32_t)cp >> 10) + (0xd800 - (0x10000 >> 10)));
}

int spacebound_character_low_surrogate(int cp) {
    return (cp & 0x3ff) + 0xdc00;
}

int spacebound_byte_compare(int a, int b) {
    return a - b;
}

void *spacebound_string_new_empty(void) {
    return string_alloc(0);
}

void *spacebound_string_new_copy(void *text) {
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *copy = string_alloc(((string_t *)text)->len);
    memcpy(copy->data, ((string_t *)text)->data, (size_t)copy->len);
    return copy;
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
                                                        &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_AtomicBoolean_class = {
    CLASS_HEADER, "java/util/concurrent/atomic/AtomicBoolean", &spacebound_Object_class, NULL, 0};
static spacebound_class_t spacebound_AtomicLong_class = {CLASS_HEADER, "java/util/concurrent/atomic/AtomicLong",
                                                      &spacebound_Object_class, NULL, 0};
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
        return value ? spacebound_default_tostring(value) : string_of("null");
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
}

void *spacebound_atomic_ref_get(void *obj) {
    return atomic_load(&((spacebound_atomic_ref_t *)obj)->value);
}

void *spacebound_atomic_ref_swap(void *obj, void *v) {
    return atomic_exchange(&((spacebound_atomic_ref_t *)obj)->value, v);
}

int spacebound_atomic_ref_cas(void *obj, void *exp, void *nw) {
    // Single compare-exchange: the load-then-store form loses updates when
    // two threads read the same current value before either stores.
    void *expected = exp;
    return atomic_compare_exchange_strong(&((spacebound_atomic_ref_t *)obj)->value, &expected, nw);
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
    size_t n = h ? (size_t)(h->len < 0 ? 0 : h->len) : 0;
    if (n > sizeof(a->host) - 1) {
        n = sizeof(a->host) - 1;
    }
    if (n > 0) {
        memcpy(a->host, h->data, n);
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
    size_t n = (size_t)(h->len < 0 ? 0 : h->len);
    char name[256];
    if (n > sizeof(name) - 1) {
        n = sizeof(name) - 1;
    }
    memcpy(name, h->data, n);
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
void spacebound_stream_close(void *stream);

void spacebound_builtin_close(void *obj) {
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (cls == &spacebound_InputStream_class || cls == &spacebound_OutputStream_class) {
        obj = ((void **)obj)[1];
    } else if (cls == &spacebound_Stream_class || cls == &spacebound_IntStream_class) {
        spacebound_stream_close(obj);
        return;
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
    void *o = alloc_atomic(sizeof(spacebound_inet_addr_t));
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
#define SPACEBOUND_SIG_STATIC_S_I 11
#define SPACEBOUND_SIG_INST_S_V 12

int spacebound_slot_invocation_handler_invoke = -1;

typedef struct {
    const char *name;
    const char *descriptor;
    uint8_t is_static;
    int8_t sig_id;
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
} spacebound_reflect_field_entry_t;

// One annotation member value. String/primitive/Class values lower to
// instances; enum, nested, and array shapes parse but throw loudly when
// queried (out of the annotation subset).
typedef struct {
    const char *name;
    char tag;
    const char *svalue;
    int64_t ivalue;
} spacebound_reflect_anno_member_t;

// One annotation usage: the target (class, method/ctor, or field) plus the
// annotation type and its member values. `name`/`descriptor` are NULL for
// class-level usages.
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
    void *rget;
    void *rset;
    void *invoke;
    void *construct;
    int32_t class_modifiers;
    const char *nest_host;
    spacebound_reflect_anno_entry_t *annos;
    int nannos;
} spacebound_reflect_bundle_t;

typedef struct reflect_reg {
    spacebound_reflect_bundle_t bundle;
    struct reflect_reg *next;
} reflect_reg_t;

static reflect_reg_t *reflect_registry = NULL;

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

static reflect_reg_t *bundle_for(spacebound_class_t *declaring) {
    for (reflect_reg_t *r = reflect_registry; r; r = r->next) {
        if (r->bundle.declaring == declaring) {
            return r;
        }
    }
    return NULL;
}

void spacebound_reflect_register(spacebound_class_t *declaring, void *methods, int nmethods, void *ctors,
                               int nctors, void *fields, int nfields, void *rget, void *rset, void *invoke,
                               void *construct, int class_modifiers, const char *nest_host, void *annos,
                               int nannos) {
    if (!declaring) {
        return;
    }
    reflect_reg_t *reg = malloc(sizeof(reflect_reg_t));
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
    reg->bundle.rget = rget;
    reg->bundle.rset = rset;
    reg->bundle.invoke = invoke;
    reg->bundle.construct = construct;
    reg->bundle.class_modifiers = class_modifiers;
    reg->bundle.nest_host = nest_host;
    reg->bundle.annos = annos;
    reg->bundle.nannos = nannos;
    reg->next = reflect_registry;
    reflect_registry = reg;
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
        {"java/lang/reflect/AnnotatedType", 0x601},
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
        {"java/util/regex/Matcher", 0x11},
        {"java/util/regex/Pattern", 0x11},
        {"java/util/regex/PatternSyntaxException", 0x1},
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
        return reg->bundle.class_modifiers & ~0x20;
    }
    int builtin = builtin_class_modifiers(meta->name);
    if (builtin >= 0) {
        return builtin;
    }
    // Lambda and proxy tokens carry no modifiers; understating final and
    // synthetic is the documented fallback (no subset caller observes it).
    return 0;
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
        int da = class_name_dims(A->name);
        int db = class_name_dims(B->name);
        if (da != db) {
            return 0;
        }
        const char *ea = A->name + da;
        const char *eb = B->name + db;
        if (*ea == 'L' && *eb == 'L') {
            // Covariance on the element type.
            char an[512];
            char bn[512];
            snprintf(an, sizeof(an), "%s", ea + 1);
            snprintf(bn, sizeof(bn), "%s", eb + 1);
            an[strcspn(an, ";")] = '\0';
            bn[strcspn(bn, ";")] = '\0';
            return spacebound_is_subclass(bn, an);
        }
        return strcmp(ea, eb) == 0;
    }
    // A plain class or interface: subclass or interface walk. Array sources
    // reach Object, Cloneable, and Serializable through the subclass check.
    return spacebound_is_subclass(B->name, A->name);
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
    char buf[512];
    if (class_token_is_prim(token)) {
        char code = prim_descriptor_code(meta->name);
        if (!code) {
            spacebound_throw_builtin("java/lang/InternalError", "bad primitive class");
            return NULL;
        }
        snprintf(buf, sizeof(buf), "[%c", code);
    } else if (meta->name[0] == '[') {
        snprintf(buf, sizeof(buf), "[%s", meta->name);
    } else {
        snprintf(buf, sizeof(buf), "[L%s;", meta->name);
    }
    return spacebound_array_class(buf);
}

void *spacebound_class_get_package_name(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *name = meta->name;
    if (class_token_is_prim(token)) {
        return spacebound_new_string("java.lang", 9);
    }
    const char *binary = name;
    char elem[512];
    if (name[0] == '[') {
        const char *e = name + class_name_dims(name);
        if (*e != 'L') {
            return spacebound_new_string("java.lang", 9);
        }
        const char *start = e + 1;
        const char *semi = strchr(start, ';');
        if (!semi || semi == start || (size_t)(semi - start) >= sizeof(elem)) {
            spacebound_throw_builtin("java/lang/InternalError", "bad array class name");
            return NULL;
        }
        memcpy(elem, start, (size_t)(semi - start));
        elem[semi - start] = '\0';
        binary = elem;
    }
    const char *slash = strrchr(binary, '/');
    if (!slash) {
        return spacebound_new_string("", 0);
    }
    char buf[512];
    size_t i = 0;
    for (const char *p = binary; p < slash && i + 1 < sizeof(buf); p++) {
        buf[i++] = *p == '/' ? '.' : *p;
    }
    buf[i] = '\0';
    return spacebound_new_string(buf, (int)i);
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
        char elem[512];
        if (*e == 'L') {
            const char *start = e + 1;
            const char *semi = strchr(start, ';');
            if (!semi || semi == start || (size_t)(semi - start) >= sizeof(elem)) {
                return -1;
            }
            size_t n = 0;
            for (const char *p = start; p < semi && n + 1 < sizeof(elem); p++) {
                elem[n++] = *p == '/' ? '.' : *p;
            }
            elem[n] = '\0';
        } else {
            const char *prim = primitive_simple_name(*e);
            if (!prim || e[1] != '\0') {
                return -1;
            }
            snprintf(elem, sizeof(elem), "%s", prim);
        }
        size_t n = strlen(elem);
        if (n >= cap) {
            return -1;
        }
        memcpy(buf, elem, n + 1);
        for (int i = 0; i < dims; i++) {
            if (n + 2 >= cap) {
                return -1;
            }
            buf[n++] = '[';
            buf[n++] = ']';
            buf[n] = '\0';
        }
        return (int)n;
    }
    size_t n = 0;
    for (const char *p = name; *p && n + 1 < cap; p++) {
        buf[n++] = *p == '/' ? '.' : *p;
    }
    buf[n] = '\0';
    return (int)n;
}

static void *class_type_name_string(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    char buf[1024];
    if (write_type_name(meta->name, buf, sizeof(buf)) < 0) {
        spacebound_throw_builtin("java/lang/InternalError", "bad class name");
        return NULL;
    }
    return spacebound_new_string(buf, (int)strlen(buf));
}

void *spacebound_class_get_type_name(void *token) {
    return class_type_name_string(token);
}

void *spacebound_class_get_canonical_name(void *token) {
    spacebound_class_t *meta = token;
    if (!meta || !meta->name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    // Only nested, local, and anonymous classes use `$`; their canonical
    // spelling needs InnerClasses data, which is out of subset.
    if (strchr(meta->name, '$')) {
        spacebound_trap_unimplemented_jdk("java/lang/Class.getCanonicalName");
        return NULL;
    }
    return class_type_name_string(token);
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
    spacebound_check_cast(obj, meta->name);
    if (spacebound_pending) {
        return NULL;
    }
    return obj;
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
    spacebound_throw_builtin_len("java/lang/ClassCastException", s->data, s->len);
    return NULL;
}

// Direct superinterfaces in declaration order. The compiler registers one
// entry per compiled class (empty classes included); anything without an
// entry (builtins, lambdas, proxies) has no direct-interface metadata.
typedef struct direct_iface_reg {
    spacebound_class_t *cls;
    const char **names;
    int count;
    struct direct_iface_reg *next;
} direct_iface_reg_t;

static direct_iface_reg_t *direct_iface_regs = NULL;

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
    e->next = direct_iface_regs;
    direct_iface_regs = e;
}

// Open-addressed sets of classes. Filled by module constructors, read-only
// once Java code runs.
typedef struct {
    spacebound_class_t **slots;
    size_t capacity, count;
} class_set_t;

static class_set_t self_comparable; // implements Comparable of itself
static class_set_t generic_classes; // declares type parameters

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

void spacebound_register_generic_class(spacebound_class_t *cls) {
    class_set_add(&generic_classes, cls);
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

void *spacebound_class_get_interfaces(void *token) {
    spacebound_class_t *meta = token;
    if (!meta) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_class_t *classTok = lookup("java/lang/Class");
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
        slots[0] = lookup("java/lang/Cloneable");
        slots[1] = lookup("java/io/Serializable");
        if (!slots[0] || !slots[1]) {
            spacebound_trap_unimplemented_jdk("java/lang/Class.getInterfaces");
            return NULL;
        }
        return arr;
    }
    const char **names = NULL;
    int count = 0;
    int found = 0;
    for (direct_iface_reg_t *e = direct_iface_regs; e; e = e->next) {
        if (e->cls == meta) {
            names = e->names;
            count = e->count;
            found = 1;
            break;
        }
    }
    if (!found) {
        // Builtins, lambdas, and proxies carry no direct-interface metadata.
        spacebound_trap_unimplemented_jdk("java/lang/Class.getInterfaces");
        return NULL;
    }
    void *arr = spacebound_new_objarray(classTok, count);
    if (spacebound_pending) {
        return NULL;
    }
    void **slots = (void **)((uint8_t *)arr + sizeof(array_header_t));
    for (int i = 0; i < count; i++) {
        spacebound_class_t *t = names[i] ? lookup(names[i]) : NULL;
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
    return arr;
}

// A class that a generic signature names. The image may lack one that only
// signatures name.
void *spacebound_class_for_generic_type(void *name, int initialize, void *loader) {
    (void)initialize;
    (void)loader;
    char *binary = strdup(((string_t *)name)->data);
    for (char *c = binary; *c; c++) {
        *c = *c == '.' ? '/' : *c;
    }
    spacebound_class_t *cls = lookup(binary);
    if (!cls) {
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
    require_generics(what);
    void *scope = generics->class_scope(cls);
    void *factory = spacebound_pending ? NULL : generics->factory(cls, scope);
    return spacebound_pending ? NULL : generics->class_info(signature_string(signature), factory);
}

static void *no_type_parameters(const char *what) {
    spacebound_class_t *variable = lookup("java/lang/reflect/TypeVariable");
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
    spacebound_method_obj_t *m = spacebound_alloc(sizeof(spacebound_method_obj_t));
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
    spacebound_ctor_obj_t *c = spacebound_alloc(sizeof(spacebound_ctor_obj_t));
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
    spacebound_field_obj_t *f = spacebound_alloc(sizeof(spacebound_field_obj_t));
    f->cls = &spacebound_Field_class;
    f->declaring = declaring;
    f->name = e->name;
    f->descriptor = e->descriptor;
    f->is_static = e->is_static;
    f->modifiers = e->modifiers;
    f->index = e->index;
    f->accessible = 0;
    f->signature = e->signature;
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
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_for(declaring);
    if (!reg || reg->bundle.nmethods == 0) {
        return spacebound_new_objarray(&spacebound_Method_class, 0);
    }
    return new_reflect_array(&spacebound_Method_class, declaring, reg->bundle.nmethods, make_method,
                             reg->bundle.methods, sizeof(spacebound_reflect_method_entry_t));
}

void *spacebound_class_get_declared_constructors(void *classToken) {
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_for(declaring);
    if (!reg || reg->bundle.nctors == 0) {
        return spacebound_new_objarray(&spacebound_Constructor_class, 0);
    }
    return new_reflect_array(&spacebound_Constructor_class, declaring, reg->bundle.nctors, make_ctor,
                             reg->bundle.ctors, sizeof(spacebound_reflect_method_entry_t));
}

void *spacebound_class_get_declared_fields(void *classToken) {
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_for(declaring);
    if (!reg || reg->bundle.nfields == 0) {
        return spacebound_new_objarray(&spacebound_Field_class, 0);
    }
    return new_reflect_array(&spacebound_Field_class, declaring, reg->bundle.nfields, make_field,
                             reg->bundle.fields, sizeof(spacebound_reflect_field_entry_t));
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
    void *enclosing = lookup(nesting->enclosing);
    if (!enclosing) {
        char what[600];
        snprintf(what, sizeof(what), "java/lang/Class.getEnclosingClass() for %s, which is not in the program",
            nesting->enclosing);
        spacebound_trap_unimplemented_jdk(what);
    }
    return enclosing;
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
    reflect_reg_t *reg = bundle_for(enclosing);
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
    static __thread char param_buf[512];
    snprintf(param_buf, sizeof(param_buf), "L%s;", meta->name);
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
            char got[512];
            int j = 0;
            p++;
            while (*p && *p != ';' && j < (int)sizeof(got) - 2) {
                got[j++] = *p++;
            }
            got[j] = '\0';
            if (*p == ';') {
                p++;
            }
            char expect[520];
            snprintf(expect, sizeof(expect), "L%s;", got);
            if (strcmp(want, expect) != 0) {
                return 0;
            }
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
    if ((size_t)s->len != strlen(expect)) {
        return 0;
    }
    return memcmp(s->data, expect, (size_t)s->len) == 0;
}

void *spacebound_class_get_declared_method(void *classToken, void *name, void *paramTypes,
                                         int paramCount) {
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_for(declaring);
    if (!reg) {
        spacebound_throw_builtin("java/lang/NoSuchMethodException", NULL);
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
    spacebound_throw_builtin("java/lang/NoSuchMethodException", NULL);
    return NULL;
}

void *spacebound_class_get_declared_constructor(void *classToken, void *paramTypes, int paramCount) {
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_for(declaring);
    if (!reg) {
        spacebound_throw_builtin("java/lang/NoSuchMethodException", NULL);
        return NULL;
    }
    for (int i = 0; i < reg->bundle.nctors; i++) {
        spacebound_reflect_method_entry_t *e = &reg->bundle.ctors[i];
        if (!match_params(e->descriptor, paramTypes, paramCount)) {
            continue;
        }
        return ctor_from_entry(declaring, e, i);
    }
    spacebound_throw_builtin("java/lang/NoSuchMethodException", NULL);
    return NULL;
}

void *spacebound_reflect_lookup_method(void *classToken, const char *name, const char *descriptor) {
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_for(declaring);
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
        return spacebound_new_string("", 0);
    }
    return spacebound_new_string(m->name, (int)strlen(m->name));
}

void *spacebound_ctor_get_name(void *ctor) {
    spacebound_ctor_obj_t *c = ctor;
    if (!c || c->cls != &spacebound_Constructor_class || !c->declaring) {
        return spacebound_new_string("", 0);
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

void *spacebound_proxy_new_instance(void *loader, void *interfaceArray, void *handler) {
    if (!handler) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!interfaceArray) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "null interface array");
        return NULL;
    }
    int n = array_length_of(interfaceArray);
    if (n <= 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "no interfaces");
        return NULL;
    }
    spacebound_class_t **ifaces = calloc((size_t)n, sizeof(spacebound_class_t *));
    if (!ifaces) {
        fprintf(stderr, "spacebound: out of memory in proxy_new_instance\n");
        exit(1);
    }
    int valid = 0;
    for (int i = 0; i < n; i++) {
        void *tok = objarray_get(interfaceArray, i);
        if (!tok) {
            continue;
        }
        spacebound_class_t *meta = (spacebound_class_t *)tok;
        if (!meta || !meta->name) {
            continue;
        }
        ifaces[valid++] = meta;
    }
    if (valid == 0) {
        free(ifaces);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "no interface class tokens");
        return NULL;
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
    spacebound_dynamic_proxy_t *p = alloc_native(sizeof(spacebound_dynamic_proxy_t));
    p->cls = &spacebound_DynamicProxy_class;
    p->handler = handler;
    p->nifaces = valid;
    p->ifaces = ifaces;
    return p;
}

// Annotation instances share the DynamicProxy class with a NULL handler; the
// dispatcher is defined with the rest of the annotation machinery below.
typedef struct {
    spacebound_class_t *cls;
    void *handler;
    int nifaces;
    spacebound_class_t **ifaces;
    spacebound_class_t *anno_type;
    spacebound_reflect_anno_entry_t *row;
    void **values;
} spacebound_annotation_t;

static void *annotation_invoke(
    spacebound_annotation_t *a, const char *name, const char *descriptor, void *args);

void *spacebound_proxy_invoke(void *proxy, const char *ifaceBinary, const char *name,
                            const char *descriptor, void *args) {
    spacebound_dynamic_proxy_t *p = proxy;
    if (!p || !spacebound_object_is_dynamic_proxy(proxy)) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return NULL;
    }
    if (!p->handler) {
        return annotation_invoke(
            (spacebound_annotation_t *)proxy, name, descriptor, args);
    }
    spacebound_class_t *declaring = lookup(ifaceBinary);
    if (!declaring) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "proxy interface not in image");
        return NULL;
    }
    void *method = spacebound_reflect_lookup_method(declaring, name, descriptor);
    if (!method) {
        spacebound_method_obj_t *m = spacebound_alloc(sizeof(spacebound_method_obj_t));
        m->cls = &spacebound_Method_class;
        m->declaring = declaring;
        m->name = name;
        m->descriptor = descriptor;
        m->is_static = 0;
        m->sig_id = SPACEBOUND_SIG_UNSUPPORTED;
        m->fn = NULL;
        method = m;
    }
    return call_invocation_handler(p->handler, proxy, method, args);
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
    for (reflect_reg_t *r = reflect_registry; r; r = r->next) {
        if (r->bundle.declaring && r->bundle.declaring->name
            && strcmp(r->bundle.declaring->name, binaryName) == 0) {
            return r;
        }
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
        char binary[512];
        size_t n = len - 2;
        if (n >= sizeof(binary)) {
            n = sizeof(binary) - 1;
        }
        memcpy(binary, descriptor + 1, n);
        binary[n] = '\0';
        spacebound_class_t *meta = lookup(binary);
        if (!meta) {
            throw_type_not_present(binary);
            return NULL;
        }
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
    default: break;
    }
    if (!name) {
        throw_type_not_present(descriptor);
        return NULL;
    }
    return spacebound_primitive_class(spacebound_new_string(name, (int)strlen(name)));
}

static void *annotation_member_value(
    spacebound_class_t *annoType, spacebound_reflect_anno_member_t *m) {
    switch (m->tag) {
    case 's':
        return spacebound_new_string(
            m->svalue ? m->svalue : "", m->svalue ? (int)strlen(m->svalue) : 0);
    case 'Z': return spacebound_boolean_valueof(m->ivalue ? 1 : 0);
    case 'B': return spacebound_byte_valueof((int)m->ivalue);
    case 'C': return spacebound_character_valueof((int)m->ivalue);
    case 'S': return spacebound_short_valueof((int)m->ivalue);
    case 'I': return spacebound_integer_valueof((int)m->ivalue);
    case 'J': return spacebound_long_valueof(m->ivalue);
    case 'F': return spacebound_float_valueof((int)m->ivalue);
    case 'D': return spacebound_double_valueof(m->ivalue);
    case 'c': return annotation_class_value(m->svalue);
    default: {
        char buf[256];
        snprintf(
            buf, sizeof(buf),
            "%s.%s: annotation members of this kind are not supported",
            annoType && annoType->name ? annoType->name : "annotation",
            m->name ? m->name : "?");
        spacebound_throw_builtin("java/lang/IllegalStateException", buf);
        return NULL;
    }
    }
}

static void *annotation_new_instance(
    spacebound_class_t *annoType, spacebound_reflect_anno_entry_t *row) {
    void **values = NULL;
    if (row->nmembers > 0) {
        values = alloc_refs((size_t)row->nmembers);
        for (int i = 0; i < row->nmembers; i++) {
            values[i] = annotation_member_value(annoType, &row->members[i]);
            if (spacebound_pending) {
                return NULL;
            }
        }
    }
    spacebound_class_t **ifaces = calloc(1, sizeof(spacebound_class_t *));
    if (!ifaces) {
        fprintf(stderr, "spacebound: out of memory in annotation instance\n");
        exit(1);
    }
    ifaces[0] = annoType;
    spacebound_annotation_t *p = alloc_native(sizeof(spacebound_annotation_t));
    p->cls = &spacebound_DynamicProxy_class;
    p->handler = NULL;
    p->nifaces = 1;
    p->ifaces = ifaces;
    p->anno_type = annoType;
    p->row = row;
    p->values = values;
    return p;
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
    reflect_reg_t *r = bundle_for(owner);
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

static void *annotation_get_all(
    spacebound_class_t *owner, uint8_t target, const char *name, const char *descriptor) {
    reflect_reg_t *r = bundle_for(owner);
    int count = 0;
    if (r) {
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
                    && (!row->descriptor || !descriptor
                        || strcmp(row->descriptor, descriptor) != 0)) {
                    continue;
                }
            }
            if (annotation_visibility(row->anno_type) != 1) {
                continue;
            }
            count++;
        }
    }
    void *arr = spacebound_new_objarray(&spacebound_Annotation_class, count);
    if (!r || count == 0) {
        return arr;
    }
    int at = 0;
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
                && (!row->descriptor || !descriptor
                    || strcmp(row->descriptor, descriptor) != 0)) {
                continue;
            }
        }
        if (annotation_visibility(row->anno_type) != 1) {
            continue;
        }
        reflect_reg_t *tb = bundle_for_name(row->anno_type);
        if (!tb) {
            throw_type_not_present(row->anno_type);
            return NULL;
        }
        ((void **)arr)[2 + at++] = annotation_new_instance(tb->bundle.declaring, row);
        if (spacebound_pending) {
            return NULL;
        }
    }
    return arr;
}

void *spacebound_class_get_annotation(void *classToken, void *annoToken) {
    if (!classToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return annotation_get(classToken, 'C', NULL, NULL, annoToken);
}

void *spacebound_class_get_annotations(void *classToken) {
    if (!classToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return annotation_get_all(classToken, 'C', NULL, NULL);
}

int spacebound_class_is_annotation_present(void *classToken, void *annoToken) {
    if (!classToken || !annoToken) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return annotation_find(classToken, 'C', NULL, NULL, annoToken) != NULL;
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

static int annotation_member_hash(spacebound_reflect_anno_member_t *m, void *value) {
    switch (m->tag) {
    case 's':
        return spacebound_string_hash(value);
    case 'Z':
        return m->ivalue ? 1231 : 1237;
    case 'B':
    case 'C':
    case 'S':
    case 'I':
        return (int)m->ivalue;
    case 'J': {
        uint64_t v = (uint64_t)m->ivalue;
        return (int)(v ^ (v >> 32));
    }
    case 'F':
        return (int)m->ivalue;
    case 'D': {
        uint64_t v = (uint64_t)m->ivalue;
        return (int)(v ^ (v >> 32));
    }
    case 'c':
        return (int)((uintptr_t)value & 0x7fffffff);
    default:
        return 0;
    }
}

static int annotation_member_equals(spacebound_reflect_anno_member_t *m, void *a, void *b) {
    if (a == b) {
        return 1;
    }
    if (!a || !b) {
        return 0;
    }
    switch (m->tag) {
    case 's':
        return spacebound_string_equals(a, b);
    case 'c':
        return a == b;
    case 'Z':
    case 'B':
    case 'C':
    case 'S':
    case 'I':
        return spacebound_reflect_to_int(a) == spacebound_reflect_to_int(b);
    case 'J':
        return spacebound_reflect_to_long(a) == spacebound_reflect_to_long(b);
    case 'F':
        return spacebound_reflect_to_float_bits(a) == spacebound_reflect_to_float_bits(b);
    case 'D':
        return spacebound_reflect_to_double_bits(a) == spacebound_reflect_to_double_bits(b);
    default:
        return 0;
    }
}

static int annotation_equals(spacebound_annotation_t *a, void *other) {
    if ((void *)a == other) {
        return 1;
    }
    if (!other || !spacebound_object_is_dynamic_proxy(other)) {
        return 0;
    }
    spacebound_annotation_t *b = other;
    // Value equality only between same-image instances of the same type;
    // anything else is identity-only (documented gap).
    if (!b->handler && b->anno_type == a->anno_type && b->row->nmembers == a->row->nmembers) {
        for (int i = 0; i < a->row->nmembers; i++) {
            if (strcmp(a->row->members[i].name, b->row->members[i].name) != 0) {
                return 0;
            }
            if (!annotation_member_equals(&a->row->members[i], a->values[i], b->values[i])) {
                return 0;
            }
        }
        return 1;
    }
    return 0;
}

static int annotation_hash(spacebound_annotation_t *a) {
    int h = 0;
    for (int i = 0; i < a->row->nmembers; i++) {
        spacebound_reflect_anno_member_t *m = &a->row->members[i];
        void *name = spacebound_new_string(m->name, (int)strlen(m->name));
        int term = 127 * spacebound_string_hash(name);
        h += term ^ annotation_member_hash(m, a->values[i]);
    }
    return h;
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

static void *annotation_member_string(spacebound_reflect_anno_member_t *m, void *value) {
    switch (m->tag) {
    case 's':
        return value;
    case 'Z':
        return spacebound_string_valueof_bool(m->ivalue ? 1 : 0);
    case 'B':
    case 'S':
    case 'I':
        return spacebound_string_valueof_int((int)m->ivalue);
    case 'C':
        return spacebound_string_valueof_char((int)m->ivalue);
    case 'J':
        return spacebound_string_valueof_long(m->ivalue);
    case 'F':
        return spacebound_string_valueof_float((unsigned)m->ivalue);
    case 'D':
        return spacebound_string_valueof_double((unsigned long long)m->ivalue);
    case 'c': {
        spacebound_class_t *meta = value;
        const char *binary = meta && meta->name ? meta->name : "?";
        char buf[512];
        snprintf(buf, sizeof(buf), "class %.*s", 500, binary);
        for (char *p = buf + 6; *p; p++) {
            if (*p == '/') {
                *p = '.';
            }
        }
        return spacebound_new_string(buf, (int)strlen(buf));
    }
    default:
        return spacebound_new_string("?", 1);
    }
}

// `@pkg.Type(member=value, ...)` per the Annotation contract. Class values
// render from their dotted binary name; strings render raw.
static void *annotation_to_string(spacebound_annotation_t *a) {
    char dotted[512];
    snprintf(dotted, sizeof(dotted), "@%.400s",
             a->anno_type && a->anno_type->name ? a->anno_type->name : "annotation");
    for (char *p = dotted; *p; p++) {
        if (*p == '/') {
            *p = '.';
        }
    }
    anno_str_t out = {NULL, 0, 0};
    anno_str_append(&out, dotted, strlen(dotted));
    anno_str_append(&out, "(", 1);
    for (int i = 0; i < a->row->nmembers; i++) {
        if (i > 0) {
            anno_str_append(&out, ", ", 2);
        }
        spacebound_reflect_anno_member_t *m = &a->row->members[i];
        anno_str_append(&out, m->name, strlen(m->name));
        anno_str_append(&out, "=", 1);
        void *text = annotation_member_string(m, a->values[i]);
        string_t *s = text;
        if (s && s->data) {
            anno_str_append(&out, (const char *)s->data, (size_t)s->len);
        }
    }
    anno_str_append(&out, ")", 1);
    void *result = spacebound_new_string(out.data ? out.data : "", (int)out.len);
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
        return spacebound_integer_valueof(annotation_equals(a, other));
    }
    for (int i = 0; i < a->row->nmembers; i++) {
        if (strcmp(a->row->members[i].name, name) == 0) {
            return a->values[i];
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
    reflect_reg_t *reg = bundle_for(c);
    if (reg && reg->bundle.nest_host) {
        return reg->bundle.nest_host;
    }
    return c->name;
}

static int same_nest(spacebound_class_t *a, spacebound_class_t *b) {
    const char *ha = nest_host_of(a);
    const char *hb = nest_host_of(b);
    if (!ha || !hb) {
        return 0;
    }
    return strcmp(ha, hb) == 0;
}

// Caller one frame above generated reflection trampolines (__invoke,
// __construct, __rget, __rset), or NULL when none is found. Never throws:
// unknown callers simply fail nest checks.
static void *reflect_caller_class(void) {
    if (frame_count == 0) {
        return NULL;
    }
    size_t idx = frame_count;
    while (idx > 0) {
        idx--;
        const spacebound_frame_t *f = &frames[idx];
        if (!f || !f->cls || !f->method) {
            return NULL;
        }
        if (is_reflection_get_caller(f)) {
            continue;
        }
        if (strcmp(f->method, "__invoke") == 0 || strcmp(f->method, "__construct") == 0
            || strcmp(f->method, "__rget") == 0 || strcmp(f->method, "__rset") == 0) {
            continue;
        }
        break;
    }
    if (idx >= frame_count || !frames[idx].cls) {
        return NULL;
    }
    char binary[512];
    dotted_to_binary(frames[idx].cls, binary, sizeof(binary));
    return lookup(binary);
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

static int reflect_member_accessible(
    spacebound_class_t *declaring, int32_t modifiers, uint8_t accessible,
    void *recv, int is_static) {
    if (accessible || (modifiers & 0x0001) != 0) {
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

void *spacebound_reflect_method_invoke(void *method, void *recv, void *args) {
    spacebound_method_obj_t *m = method;
    if (!m || m->cls != &spacebound_Method_class) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        return NULL;
    }
    if (!reflect_member_accessible(m->declaring, m->modifiers, m->accessible, recv, m->is_static)) {
        spacebound_throw_builtin("java/lang/IllegalAccessException", NULL);
        return NULL;
    }
    reflect_reg_t *reg = bundle_for(m->declaring);
    if (reg && reg->bundle.invoke) {
        if (!m->is_static && !recv) {
            spacebound_throw_builtin("java/lang/NullPointerException", NULL);
            return NULL;
        }
        void *(*invoke)(int, void *, void *) = reg->bundle.invoke;
        return invoke(m->index, recv, args);
    }
    if (!m->fn || m->sig_id == SPACEBOUND_SIG_UNSUPPORTED) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "reflect invoke not linked");
        return NULL;
    }
    if (!m->is_static && !recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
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
        return spacebound_integer_valueof(fn(recv, a, b));
    }
    case SPACEBOUND_SIG_INST_V: {
        void (*fn)(void *) = m->fn;
        fn(recv);
        return NULL;
    }
    case SPACEBOUND_SIG_STATIC_I: {
        int32_t (*fn)(void) = m->fn;
        return spacebound_integer_valueof(fn());
    }
    case SPACEBOUND_SIG_STATIC_II: {
        int a = read_int_obj(objarray_get(args, 0));
        int32_t (*fn)(int32_t) = m->fn;
        return spacebound_integer_valueof(fn(a));
    }
    case SPACEBOUND_SIG_INST_I: {
        int32_t (*fn)(void *) = m->fn;
        return spacebound_integer_valueof(fn(recv));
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
        return spacebound_integer_valueof(fn(arg));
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
        spacebound_throw_builtin("java/lang/IllegalAccessException", NULL);
        return NULL;
    }
    reflect_reg_t *creg = bundle_for(c->declaring);
    if (creg && creg->bundle.construct) {
        void *(*construct)(int, void *) = creg->bundle.construct;
        return construct(c->index, args);
    }
    if (!c->fn || c->sig_id != SPACEBOUND_SIG_INIT_V) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "reflect constructor not linked");
        return NULL;
    }
    void *o = spacebound_alloc(8);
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
    spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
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
    char target[512];
    if (fieldDesc[0] == 'L') {
        size_t n = strlen(fieldDesc);
        if (n < 3 || fieldDesc[n - 1] != ';' || n - 2 >= sizeof(target)) {
            reflect_iae();
            return NULL;
        }
        memcpy(target, fieldDesc + 1, n - 2);
        target[n - 2] = '\0';
    } else if (fieldDesc[0] == '[') {
        if (strlen(fieldDesc) >= sizeof(target)) {
            reflect_iae();
            return NULL;
        }
        strcpy(target, fieldDesc);
    } else {
        reflect_iae();
        return NULL;
    }
    if (!spacebound_instanceof(v, target)) {
        reflect_iae();
        return NULL;
    }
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
        char name[512];
        if (n - 2 >= sizeof(name)) {
            return NULL;
        }
        memcpy(name, desc + 1, n - 2);
        name[n - 2] = '\0';
        return lookup(name);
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

// Full access control (modules) is a later step; today public,
// nestmate-private, same-package, and subclass-protected members
// (with JLS 6.6.2.1 receiver narrowing) pass, and the rest need
// setAccessible(true).
static int reflect_field_accessible(spacebound_field_obj_t *f, void *recv) {
    return reflect_member_accessible(f->declaring, f->modifiers, f->accessible, recv, f->is_static);
}

typedef void *(*reflect_rget_fn)(int, void *);
typedef void (*reflect_rset_fn)(int, void *, void *);

static reflect_reg_t *reflect_bundle_checked(spacebound_class_t *declaring) {
    reflect_reg_t *reg = bundle_for(declaring);
    if (!reg) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "reflect bundle missing");
        return NULL;
    }
    return reg;
}

void *spacebound_reflect_field_get(void *field, void *recv) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return NULL;
    }
    if (!reflect_field_accessible(f, recv)) {
        spacebound_throw_builtin("java/lang/IllegalAccessException", NULL);
        return NULL;
    }
    if (!f->is_static && !recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    reflect_reg_t *reg = reflect_bundle_checked(f->declaring);
    if (!reg || !reg->bundle.rget) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "reflect field not linked");
        return NULL;
    }
    return ((reflect_rget_fn)reg->bundle.rget)(f->index, recv);
}

void spacebound_reflect_field_set(void *field, void *recv, void *value) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return;
    }
    if (!reflect_field_accessible(f, recv)) {
        spacebound_throw_builtin("java/lang/IllegalAccessException", NULL);
        return;
    }
    if ((f->modifiers & 0x0010) != 0) {
        spacebound_throw_builtin("java/lang/IllegalAccessException", "final field");
        return;
    }
    if (!f->is_static && !recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    reflect_reg_t *reg = reflect_bundle_checked(f->declaring);
    if (!reg || !reg->bundle.rset) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "reflect field not linked");
        return;
    }
    ((reflect_rset_fn)reg->bundle.rset)(f->index, recv, value);
}

// Primitive getters require the exact field kind; setters accept the
// widening source set for their kind. All route through the generated
// accessors so storage stays typed and guarded.
static void *reflect_boxed_field(spacebound_field_obj_t *f, void *recv, char want) {
    if (!reflect_field_accessible(f, recv)) {
        spacebound_throw_builtin("java/lang/IllegalAccessException", NULL);
        return NULL;
    }
    if (!f->descriptor || f->descriptor[0] != want) {
        reflect_iae();
        return NULL;
    }
    if (!f->is_static && !recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    reflect_reg_t *reg = reflect_bundle_checked(f->declaring);
    if (!reg || !reg->bundle.rget) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "reflect field not linked");
        return NULL;
    }
    return ((reflect_rget_fn)reg->bundle.rget)(f->index, recv);
}

static int reflect_set_kind_ok(char fieldKind, const char *from, char exact) {
    if (fieldKind == exact) {
        return 1;
    }
    if (fieldKind == '\0') {
        return 0;
    }
    return strchr(from, fieldKind) != NULL;
}

static void reflect_store(spacebound_field_obj_t *f, void *recv, void *value, const char *widen,
                          char exact) {
    if (!reflect_field_accessible(f, recv)) {
        spacebound_throw_builtin("java/lang/IllegalAccessException", NULL);
        return;
    }
    if ((f->modifiers & 0x0010) != 0) {
        spacebound_throw_builtin("java/lang/IllegalAccessException", "final field");
        return;
    }
    if (!f->descriptor || !reflect_set_kind_ok(f->descriptor[0], widen, exact)) {
        reflect_iae();
        return;
    }
    if (!f->is_static && !recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    reflect_reg_t *reg = reflect_bundle_checked(f->declaring);
    if (!reg || !reg->bundle.rset) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "reflect field not linked");
        return;
    }
    ((reflect_rset_fn)reg->bundle.rset)(f->index, recv, value);
}

int spacebound_reflect_field_get_boolean(void *field, void *recv) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return 0;
    }
    void *box = reflect_boxed_field(f, recv, 'Z');
    if (spacebound_pending || !box) {
        return 0;
    }
    return reflect_payload32(box) != 0 ? 1 : 0;
}

int spacebound_reflect_field_get_byte(void *field, void *recv) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return 0;
    }
    void *box = reflect_boxed_field(f, recv, 'B');
    if (spacebound_pending || !box) {
        return 0;
    }
    return (int)(int8_t)reflect_payload32(box);
}

int spacebound_reflect_field_get_char(void *field, void *recv) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return 0;
    }
    void *box = reflect_boxed_field(f, recv, 'C');
    if (spacebound_pending || !box) {
        return 0;
    }
    return (int)(uint16_t)reflect_payload32(box);
}

int spacebound_reflect_field_get_short(void *field, void *recv) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return 0;
    }
    void *box = reflect_boxed_field(f, recv, 'S');
    if (spacebound_pending || !box) {
        return 0;
    }
    return (int)(int16_t)reflect_payload32(box);
}

int spacebound_reflect_field_get_int(void *field, void *recv) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return 0;
    }
    void *box = reflect_boxed_field(f, recv, 'I');
    if (spacebound_pending || !box) {
        return 0;
    }
    return reflect_payload32(box);
}

long long spacebound_reflect_field_get_long(void *field, void *recv) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return 0;
    }
    void *box = reflect_boxed_field(f, recv, 'J');
    if (spacebound_pending || !box) {
        return 0;
    }
    return reflect_payload64(box);
}

int spacebound_reflect_field_get_float_bits(void *field, void *recv) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return 0;
    }
    void *box = reflect_boxed_field(f, recv, 'F');
    if (spacebound_pending || !box) {
        return 0;
    }
    return reflect_payload32(box);
}

long long spacebound_reflect_field_get_double_bits(void *field, void *recv) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return 0;
    }
    void *box = reflect_boxed_field(f, recv, 'D');
    if (spacebound_pending || !box) {
        return 0;
    }
    return reflect_payload64(box);
}

void spacebound_reflect_field_set_boolean(void *field, void *recv, int v) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return;
    }
    void *box = spacebound_boolean_valueof(v ? 1 : 0);
    if (spacebound_pending) {
        return;
    }
    reflect_store(f, recv, box, "", 'Z');
}

void spacebound_reflect_field_set_byte(void *field, void *recv, int v) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return;
    }
    void *box = spacebound_byte_valueof(v);
    if (spacebound_pending) {
        return;
    }
    reflect_store(f, recv, box, "", 'B');
}

void spacebound_reflect_field_set_char(void *field, void *recv, int v) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return;
    }
    void *box = spacebound_character_valueof(v);
    if (spacebound_pending) {
        return;
    }
    reflect_store(f, recv, box, "", 'C');
}

void spacebound_reflect_field_set_short(void *field, void *recv, int v) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return;
    }
    void *narrow = NULL;
    if (f->descriptor && f->descriptor[0] == 'B') {
        narrow = spacebound_byte_valueof(v);
    } else {
        narrow = spacebound_short_valueof(v);
    }
    if (spacebound_pending) {
        return;
    }
    reflect_store(f, recv, narrow, "B", 'S');
}

void spacebound_reflect_field_set_int(void *field, void *recv, int v) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return;
    }
    char kind = f->descriptor ? f->descriptor[0] : '\0';
    void *box = NULL;
    if (kind == 'B') {
        box = spacebound_byte_valueof(v);
    } else if (kind == 'S') {
        box = spacebound_short_valueof(v);
    } else if (kind == 'C') {
        box = spacebound_character_valueof(v);
    } else {
        box = spacebound_integer_valueof(v);
    }
    if (spacebound_pending) {
        return;
    }
    reflect_store(f, recv, box, "BSC", 'I');
}

void spacebound_reflect_field_set_long(void *field, void *recv, long long v) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return;
    }
    char kind = f->descriptor ? f->descriptor[0] : '\0';
    void *box = NULL;
    if (kind == 'B') {
        box = spacebound_byte_valueof((int)v);
    } else if (kind == 'S') {
        box = spacebound_short_valueof((int)v);
    } else if (kind == 'C') {
        box = spacebound_character_valueof((int)v);
    } else if (kind == 'I') {
        box = spacebound_integer_valueof((int)v);
    } else {
        box = spacebound_long_valueof(v);
    }
    if (spacebound_pending) {
        return;
    }
    reflect_store(f, recv, box, "BSCI", 'J');
}

void spacebound_reflect_field_set_float_bits(void *field, void *recv, int bits) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return;
    }
    char kind = f->descriptor ? f->descriptor[0] : '\0';
    void *box = NULL;
    if (kind == 'B') {
        box = spacebound_byte_valueof((int)(int8_t)bits);
    } else if (kind == 'S') {
        box = spacebound_short_valueof((int)(int16_t)bits);
    } else if (kind == 'C') {
        box = spacebound_character_valueof((int)(uint16_t)bits);
    } else if (kind == 'I') {
        box = spacebound_integer_valueof(bits);
    } else if (kind == 'J') {
        box = spacebound_long_valueof((long long)bits);
    } else {
        box = spacebound_float_valueof(bits);
    }
    if (spacebound_pending) {
        return;
    }
    reflect_store(f, recv, box, "BSCIJ", 'F');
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

void spacebound_reflect_field_set_double_bits(void *field, void *recv, long long bits) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (!f) {
        return;
    }
    char kind = f->descriptor ? f->descriptor[0] : '\0';
    void *box = NULL;
    if (kind == 'B') {
        box = spacebound_byte_valueof((int)(int8_t)bits);
    } else if (kind == 'S') {
        box = spacebound_short_valueof((int)(int16_t)bits);
    } else if (kind == 'C') {
        box = spacebound_character_valueof((int)(uint16_t)bits);
    } else if (kind == 'I') {
        box = spacebound_integer_valueof((int)bits);
    } else if (kind == 'J') {
        box = spacebound_long_valueof(bits);
    } else if (kind == 'F') {
        float fv = (float)bits;
        int fb;
        memcpy(&fb, &fv, sizeof(fb));
        box = spacebound_float_valueof(fb);
    } else {
        box = spacebound_double_valueof(bits);
    }
    if (spacebound_pending) {
        return;
    }
    reflect_store(f, recv, box, "BSCIJF", 'D');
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
    int32_t narrow = kind == 'L' || kind == 'J' || kind == 'D' ? 0 : ((int32_t *)data)[index];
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
        reflect_iae();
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
        ((int32_t *)data)[index] = narrow;
    }
}

void *spacebound_reflect_array_new(void *component, int length) {
    char code = component ? primitive_token_code(component) : 0;
    if (code == 'V') {
        reflect_iae();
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
        reflect_iae();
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

int spacebound_thread_probe_advance(int probe) {
    uint32_t p = (uint32_t)probe;
    p ^= p << 13;
    p ^= p >> 17;
    p ^= p << 5;
    thread_probe = (int32_t)p;
    return thread_probe;
}

void spacebound_thread_yield(void) {
    sched_yield();
}

// ---------------------------------------------------------------------------
// Reflective field/method lookup by name, metadata getters, and
// accessibility flags. Fresh wrapper per lookup, so accessibility
// state is never shared between reflection objects.
// ---------------------------------------------------------------------------

static const char *reflect_string_bytes(void *s, char *buf, size_t cap) {
    if (!s) {
        return NULL;
    }
    string_t *str = s;
    if (str->cls != &spacebound_String_class) {
        return NULL;
    }
    if ((size_t)str->len + 1 > cap) {
        return NULL;
    }
    memcpy(buf, str->data, (size_t)str->len);
    buf[str->len] = '\0';
    return buf;
}

void *spacebound_class_get_declared_field(void *classToken, void *name) {
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    char nameBuf[512];
    if (!reflect_string_bytes(name, nameBuf, sizeof(nameBuf))) {
        reflect_iae();
        return NULL;
    }
    reflect_reg_t *reg = bundle_for(declaring);
    if (reg) {
        for (int i = 0; i < reg->bundle.nfields; i++) {
            if (strcmp(reg->bundle.fields[i].name, nameBuf) == 0) {
                return field_from_entry(declaring, &reg->bundle.fields[i]);
            }
        }
    }
    {
        char dotted[512];
        snprintf(dotted, sizeof(dotted), "%s.%s", declaring ? declaring->name : "?", nameBuf);
        for (char *p = dotted; *p; p++) {
            if (*p == '/') {
                *p = '.';
            }
        }
        spacebound_throw_builtin("java/lang/NoSuchFieldException", dotted);
    }
    return NULL;
}

// Public field by name, walking loaded superclasses.
void *spacebound_class_get_field(void *classToken, void *name) {
    char nameBuf[512];
    if (!reflect_string_bytes(name, nameBuf, sizeof(nameBuf))) {
        reflect_iae();
        return NULL;
    }
    for (spacebound_class_t *c = classToken; c; c = c->super) {
        reflect_reg_t *reg = bundle_for(c);
        if (!reg) {
            continue;
        }
        for (int i = 0; i < reg->bundle.nfields; i++) {
            if ((reg->bundle.fields[i].modifiers & 0x0001) != 0
                && strcmp(reg->bundle.fields[i].name, nameBuf) == 0)
            {
                return field_from_entry(c, &reg->bundle.fields[i]);
            }
        }
    }
    spacebound_throw_builtin("java/lang/NoSuchFieldException", nameBuf);
    return NULL;
}

// All public fields: declared public plus loaded-superclass public.
// Interface members are a later step.
void *spacebound_class_get_fields(void *classToken) {
    int total = 0;
    for (spacebound_class_t *c = classToken; c; c = c->super) {
        reflect_reg_t *reg = bundle_for(c);
        if (!reg) {
            continue;
        }
        for (int i = 0; i < reg->bundle.nfields; i++) {
            if ((reg->bundle.fields[i].modifiers & 0x0001) != 0) {
                total++;
            }
        }
    }
    void *arr = spacebound_new_objarray(&spacebound_Field_class, total);
    if (spacebound_pending || total == 0) {
        return arr;
    }
    void **slots = (void **)((uint8_t *)arr + sizeof(array_header_t));
    int at = 0;
    for (spacebound_class_t *c = classToken; c; c = c->super) {
        reflect_reg_t *reg = bundle_for(c);
        if (!reg) {
            continue;
        }
        for (int i = 0; i < reg->bundle.nfields; i++) {
            if ((reg->bundle.fields[i].modifiers & 0x0001) == 0) {
                continue;
            }
            void *f = field_from_entry(c, &reg->bundle.fields[i]);
            if (spacebound_pending) {
                return NULL;
            }
            slots[at++] = f;
        }
    }
    return arr;
}

void spacebound_accessible_set_accessible(void *obj, int flag) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (cls == &spacebound_Field_class) {
        ((spacebound_field_obj_t *)obj)->accessible = flag ? 1 : 0;
    } else if (cls == &spacebound_Method_class) {
        ((spacebound_method_obj_t *)obj)->accessible = flag ? 1 : 0;
    } else if (cls == &spacebound_Constructor_class) {
        ((spacebound_ctor_obj_t *)obj)->accessible = flag ? 1 : 0;
    } else {
        reflect_iae();
    }
}

int spacebound_accessible_can_access(void *obj, void *recv) {
    if (!obj) {
        return 0;
    }
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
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
        return spacebound_new_string("", 0);
    }
    return spacebound_new_string(f->name, (int)strlen(f->name));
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

// Splits "(...)" into raw slot descriptors. Returns count, or -1.
static int reflect_split_params(const char *desc, char slots[][512], int cap) {
    if (!desc || desc[0] != '(') {
        return -1;
    }
    int n = 0;
    const char *p = desc + 1;
    while (*p && *p != ')') {
        if (n >= cap) {
            return -1;
        }
        char *out = slots[n];
        if (*p == 'L') {
            const char *semi = strchr(p, ';');
            if (!semi || (semi - p) + 1 >= 511) {
                return -1;
            }
            size_t len = (size_t)(semi - p) + 1;
            memcpy(out, p, len);
            out[len] = '\0';
            p = semi + 1;
        } else if (*p == '[') {
            const char *q = p;
            while (*q == '[') {
                q++;
            }
            if (*q == 'L') {
                const char *semi = strchr(q, ';');
                if (!semi) {
                    return -1;
                }
                q = semi + 1;
            } else if (*q == '\0' || strchr("ZBCSIFJD", *q) == NULL) {
                return -1;
            } else {
                q++;
            }
            size_t len = (size_t)(q - p);
            if (len >= 511) {
                return -1;
            }
            memcpy(out, p, len);
            out[len] = '\0';
            p = q;
        } else if (strchr("ZBCSIFJD", *p) != NULL) {
            out[0] = *p;
            out[1] = '\0';
            p++;
        } else {
            return -1;
        }
        n++;
    }
    if (*p != ')') {
        return -1;
    }
    return n;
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
    char slots[64][512];
    int n = reflect_split_params(m->descriptor, slots, 64);
    return n < 0 ? 0 : n;
}

// java.beans resolves a method's types as seen from the bean class. Only a
// generic superclass can make them differ from the erased ones, and there
// are no signatures here to resolve.
static int bean_types_are_erased(void *base, void *method, const char *what) {
    spacebound_class_t *declaring = spacebound_method_get_declaring_class(method);
    if (!base || base == declaring || !class_set_contains(&generic_classes, declaring)) {
        return 1;
    }
    spacebound_trap_unimplemented_jdk(what);
    return 0;
}

void *spacebound_bean_return_type(void *base, void *method) {
    return bean_types_are_erased(base, method, "java/beans/FeatureDescriptor.getReturnType")
        ? spacebound_method_get_return_type(method) : NULL;
}

void *spacebound_bean_parameter_types(void *base, void *method) {
    return bean_types_are_erased(base, method, "java/beans/FeatureDescriptor.getParameterTypes")
        ? spacebound_method_get_parameter_types(method) : NULL;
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
    char slots[64][512];
    int n = m->descriptor ? reflect_split_params(m->descriptor, slots, 64) : -1;
    if (n < 0) {
        reflect_iae();
        return NULL;
    }
    void *arr = spacebound_new_objarray(&spacebound_Class_class, n);
    if (spacebound_pending) {
        return NULL;
    }
    if (n == 0) {
        return arr;
    }
    void **elems = (void **)((uint8_t *)arr + sizeof(array_header_t));
    for (int i = 0; i < n; i++) {
        void *tok = spacebound_reflect_token_for_slot(slots[i]);
        if (!tok) {
            spacebound_throw_builtin("java/lang/NoClassDefFoundError", slots[i]);
            return NULL;
        }
        elems[i] = tok;
    }
    return arr;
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
        void *tok = lookup(m->exceptions[i]);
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
// shared statics, so entry identity is structural identity.
int spacebound_method_equals(void *method, void *other) {
    spacebound_method_obj_t *m = reflect_method_checked(method);
    if (!m || !other) {
        return 0;
    }
    spacebound_method_obj_t *o = other;
    if (o->cls != &spacebound_Method_class) {
        return 0;
    }
    return m->declaring == o->declaring && m->index == o->index;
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
        if (!semi || semi == slot + 1 || (size_t)(semi - (slot + 1)) >= 512) {
            return -1;
        }
        char bin[512];
        size_t n = 0;
        for (const char *p = slot + 1; p < semi && n + 1 < sizeof(bin); p++) {
            bin[n++] = *p == '/' ? '.' : *p;
        }
        bin[n] = '\0';
        return write_type_name(bin, buf, cap);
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
    char buf[4096];
    size_t n = 0;
    const char *words[][2] = {
        {"public ", (m->modifiers & 0x0001) ? "" : NULL},
        {"protected ", (m->modifiers & 0x0004) ? "" : NULL},
        {"private ", (m->modifiers & 0x0002) ? "" : NULL},
        {"abstract ", (m->modifiers & 0x0400) ? "" : NULL},
        {"static ", (m->modifiers & 0x0008) ? "" : NULL},
        {"final ", (m->modifiers & 0x0010) ? "" : NULL},
        {"synchronized ", (m->modifiers & 0x0020) ? "" : NULL},
        {"native ", (m->modifiers & 0x0100) ? "" : NULL},
        {"strictfp ", (m->modifiers & 0x0800) ? "" : NULL},
    };
    for (size_t i = 0; i < sizeof(words) / sizeof(words[0]); i++) {
        if (!words[i][1]) {
            continue;
        }
        size_t w = strlen(words[i][0]);
        if (n + w >= sizeof(buf)) {
            goto overflow;
        }
        memcpy(buf + n, words[i][0], w);
        n += w;
    }
    if (m->name && spacebound_method_is_default(executable)) {
        if (spacebound_pending) {
            return NULL;
        }
        if (n + 8 >= sizeof(buf)) {
            goto overflow;
        }
        memcpy(buf + n, "default ", 8);
        n += 8;
    }
    char part[1024];
    size_t w;
    if (m->name) {
        const char *ret = reflect_return_slot(m->descriptor);
        if (!ret || slot_type_name(ret, part, sizeof(part)) < 0) {
            goto overflow;
        }
        w = strlen(part);
        if (n + w + 1 >= sizeof(buf)) {
            goto overflow;
        }
        memcpy(buf + n, part, w);
        n += w;
        buf[n++] = ' ';
    }
    if (write_type_name(m->declaring->name, part, sizeof(part)) < 0) {
        goto overflow;
    }
    w = strlen(part);
    size_t nl = m->name ? strlen(m->name) : 0;
    if (n + w + 1 + nl + 1 >= sizeof(buf)) {
        goto overflow;
    }
    memcpy(buf + n, part, w);
    n += w;
    if (m->name) {
        buf[n++] = '.';
        memcpy(buf + n, m->name, nl);
        n += nl;
    }
    buf[n++] = '(';
    char slots[64][512];
    int np = reflect_split_params(m->descriptor, slots, 64);
    if (np < 0) {
        goto overflow;
    }
    for (int i = 0; i < np; i++) {
        if (slot_type_name(slots[i], part, sizeof(part)) < 0) {
            goto overflow;
        }
        w = strlen(part);
        if (n + w + (i + 1 < np ? 1 : 0) >= sizeof(buf)) {
            goto overflow;
        }
        memcpy(buf + n, part, w);
        n += w;
        if (i + 1 < np) {
            buf[n++] = ',';
        }
    }
    buf[n++] = ')';
    if (m->nexceptions > 0) {
        if (!m->exceptions) {
            goto overflow;
        }
        const char throws[] = " throws ";
        if (n + sizeof(throws) - 1 >= sizeof(buf)) {
            goto overflow;
        }
        memcpy(buf + n, throws, sizeof(throws) - 1);
        n += sizeof(throws) - 1;
        for (int i = 0; i < m->nexceptions; i++) {
            if (write_type_name(m->exceptions[i], part, sizeof(part)) < 0) {
                goto overflow;
            }
            w = strlen(part);
            if (n + w + (i + 1 < m->nexceptions ? 1 : 0) >= sizeof(buf)) {
                goto overflow;
            }
            memcpy(buf + n, part, w);
            n += w;
            if (i + 1 < m->nexceptions) {
                buf[n++] = ',';
            }
        }
    }
    return spacebound_new_string(buf, (int)n);
overflow:
    spacebound_throw_builtin("java/lang/InternalError", "bad method descriptor");
    return NULL;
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
    char slots[64][512];
    int n = reflect_split_params(c->descriptor, slots, 64);
    return n < 0 ? 0 : n;
}

void *spacebound_ctor_get_parameter_types(void *ctor) {
    spacebound_ctor_obj_t *c = reflect_ctor_checked(ctor);
    if (!c) {
        return NULL;
    }
    char slots[64][512];
    int n = c->descriptor ? reflect_split_params(c->descriptor, slots, 64) : -1;
    if (n < 0) {
        reflect_iae();
        return NULL;
    }
    void *arr = spacebound_new_objarray(&spacebound_Class_class, n);
    if (spacebound_pending) {
        return NULL;
    }
    if (n == 0) {
        return arr;
    }
    void **elems = (void **)((uint8_t *)arr + sizeof(array_header_t));
    for (int i = 0; i < n; i++) {
        void *tok = spacebound_reflect_token_for_slot(slots[i]);
        if (!tok) {
            spacebound_throw_builtin("java/lang/NoClassDefFoundError", slots[i]);
            return NULL;
        }
        elems[i] = tok;
    }
    return arr;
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
        void *tok = lookup(c->exceptions[i]);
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

// Public method lookup across loaded superclasses (getMethod), and the
// array form (getMethods). Interface members are a later step.
void *spacebound_class_get_method(void *classToken, void *name, void *paramTypes, int paramCount) {
    char nameBuf[512];
    if (!reflect_string_bytes(name, nameBuf, sizeof(nameBuf))) {
        reflect_iae();
        return NULL;
    }
    for (spacebound_class_t *c = classToken; c; c = c->super) {
        reflect_reg_t *reg = bundle_for(c);
        if (!reg) {
            continue;
        }
        for (int i = 0; i < reg->bundle.nmethods; i++) {
            spacebound_reflect_method_entry_t *e = &reg->bundle.methods[i];
            if ((e->modifiers & 0x0001) == 0 || strcmp(nameBuf, e->name) != 0) {
                continue;
            }
            if (!match_params(e->descriptor, paramTypes, paramCount)) {
                continue;
            }
            return method_from_entry(c, e, i);
        }
    }
    spacebound_throw_builtin("java/lang/NoSuchMethodException", nameBuf);
    return NULL;
}

void *spacebound_class_get_methods(void *classToken) {
    int total = 0;
    for (spacebound_class_t *c = classToken; c; c = c->super) {
        reflect_reg_t *reg = bundle_for(c);
        if (!reg) {
            continue;
        }
        for (int i = 0; i < reg->bundle.nmethods; i++) {
            if ((reg->bundle.methods[i].modifiers & 0x0001) != 0) {
                total++;
            }
        }
    }
    void *arr = spacebound_new_objarray(&spacebound_Method_class, total);
    if (spacebound_pending || total == 0) {
        return arr;
    }
    void **slots = (void **)((uint8_t *)arr + sizeof(array_header_t));
    int at = 0;
    for (spacebound_class_t *c = classToken; c; c = c->super) {
        reflect_reg_t *reg = bundle_for(c);
        if (!reg) {
            continue;
        }
        for (int i = 0; i < reg->bundle.nmethods; i++) {
            if ((reg->bundle.methods[i].modifiers & 0x0001) == 0) {
                continue;
            }
            void *mo = method_from_entry(c, &reg->bundle.methods[i], i);
            if (spacebound_pending) {
                return NULL;
            }
            slots[at++] = mo;
        }
    }
    return arr;
}

void *spacebound_class_get_constructor(void *classToken, void *paramTypes, int paramCount) {
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_for(declaring);
    if (!reg) {
        spacebound_throw_builtin("java/lang/NoSuchMethodException", NULL);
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
    spacebound_throw_builtin("java/lang/NoSuchMethodException", NULL);
    return NULL;
}

void *spacebound_class_get_constructors(void *classToken) {
    spacebound_class_t *declaring = (spacebound_class_t *)classToken;
    reflect_reg_t *reg = bundle_for(declaring);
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

// Argument-vector accessors for generated __invoke/__construct bodies.
// args_len returns -1 for a null actuals array; args_elem loads one slot
// and assumes the caller already range-checked the index.
int32_t spacebound_reflect_args_len(void *argsArray) {
    if (!argsArray) {
        return -1;
    }
    return ((array_header_t *)argsArray)->length;
}

void *spacebound_reflect_args_elem(void *argsArray, int32_t index) {
    return ((void **)((uint8_t *)argsArray + sizeof(array_header_t)))[index];
}

// NOTE: Method/Constructor varargs take no packing path. Measured JDK
// behavior is strict: the trailing array actual passes through the
// ordinary reference check, and any other arity is IllegalArgument, so
// generated bodies never repack.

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
            int n = s && s->len < (int)sizeof(owned) - 1 ? s->len : (int)sizeof(owned) - 1;
            if (s) {
                memcpy(owned, s->data, (size_t)n);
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

static void print_text(FILE *out, string_view_t *text) {
    if (text) {
        fprintf(out, "%.*s", text->len, text->data);
    }
}

static void print_throwable_file(FILE *out, void *exc, const char *prefix, void **seen, int *nseen) {
    if (!exc) {
        return;
    }
    for (int i = 0; i < *nseen; i++) {
        if (seen[i] == exc) {
            fprintf(out, "%s[CIRCULAR REFERENCE: ", prefix);
            print_text(out, throwable_text(exc));
            fprintf(out, "]\n");
            return;
        }
    }
    if (*nseen < 32) {
        seen[(*nseen)++] = exc;
    }
    fprintf(out, "%s", prefix);
    print_text(out, throwable_text(exc));
    fputc('\n', out);
    const trace_entry_t *trace = NULL;
    size_t count = 0;
    lookup_exception_trace(exc, &trace, &count);
    for (size_t i = count; i > 0; i--) {
        const trace_entry_t *f = &trace[i - 1];
        if (f->file && f->line >= 0) {
            fprintf(out, "\tat %s.%s(%s:%d)\n", f->cls, f->method, f->file, f->line);
        } else if (f->file) {
            fprintf(out, "\tat %s.%s(%s)\n", f->cls, f->method, f->file);
        } else {
            fprintf(out, "\tat %s.%s(Unknown Source)\n", f->cls, f->method);
        }
    }
    void *cause = shielded_call(spacebound_virtual_get_cause, exc);
    if (cause) {
        print_throwable_file(out, cause, "Caused by: ", seen, nseen);
    }
}

void spacebound_exception_print_stack(void *exc, int stream) {
    if (!exc) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    FILE *out = println_file(stream);
    void *seen[32];
    int nseen = 0;
    print_throwable_file(out, exc, "", seen, &nseen);
    fflush(out);
}

static int string_unit_len(string_t *s) {
    return string_units(s);
}

static int string_unit_at_s(string_t *s, int index) {
    return unit_at(s->data, s->len, string_units(s), index);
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
    int sl = string_unit_len(s);
    int pl = string_unit_len(p);
    if (offset < 0 || offset > sl - pl) {
        return 0;
    }
    for (int i = 0; i < pl; i++) {
        if (string_unit_at_s(s, offset + i) != string_unit_at_s(p, i)) {
            return 0;
        }
    }
    return 1;
}

int spacebound_string_ends_with(void *v, void *suffix) {
    if (!suffix) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"suffix\" is null");
        return 0;
    }
    string_t *s = v;
    string_t *p = suffix;
    return spacebound_string_starts_with(v, suffix, string_unit_len(s) - string_unit_len(p));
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
    int sl = string_unit_len(s);
    int pl = string_unit_len(p);
    if (from < 0) {
        from = 0;
    }
    if (pl == 0) {
        return from > sl ? sl : from;
    }
    if (from > sl - pl) {
        return -1;
    }
    for (int i = from; i <= sl - pl; i++) {
        int hit = 1;
        for (int j = 0; j < pl; j++) {
            if (string_unit_at_s(s, i + j) != string_unit_at_s(p, j)) {
                hit = 0;
                break;
            }
        }
        if (hit) {
            return i;
        }
    }
    return -1;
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
    int sl = string_unit_len(s);
    int pl = string_unit_len(p);
    if (pl == 0) {
        return sl;
    }
    for (int i = sl - pl; i >= 0; i--) {
        int hit = 1;
        for (int j = 0; j < pl; j++) {
            if (string_unit_at_s(s, i + j) != string_unit_at_s(p, j)) {
                hit = 0;
                break;
            }
        }
        if (hit) {
            return i;
        }
    }
    return -1;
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
    int sl = string_unit_len(s);
    int ol = string_unit_len(o);
    int n = sl < ol ? sl : ol;
    for (int i = 0; i < n; i++) {
        int d = string_unit_at_s(s, i) - string_unit_at_s(o, i);
        if (d != 0) {
            return d;
        }
    }
    return sl - ol;
}

static int sb_wb_category(int cp) {
    if (cp >= 0 && cp < 0x10000) {
        unsigned idx = sb_wb_indices[cp >> 7];
        return sb_wb_values[idx + (unsigned)(cp & 127)];
    }
    if (cp < 0x10000 || cp > 0x10ffff || sb_wb_supp_n < 2) {
        return -1;
    }
    int i = 0;
    int j = sb_wb_supp_n - 1;
    for (;;) {
        int k = (i + j) / 2;
        int start = sb_wb_supp[k] >> 8;
        int end = sb_wb_supp[k + 1] >> 8;
        if (cp < start) {
            j = k;
        } else if (cp > end - 1) {
            i = k;
        } else {
            int v = sb_wb_supp[k] & 0xff;
            return v == 0xff ? -1 : v;
        }
        if (i == j || k + 1 >= sb_wb_supp_n) {
            return -1;
        }
    }
}

static int wb_code_point_at(const uint16_t *u, int n, int i, int *advance) {
    int c1 = u[i];
    if (c1 >= 0xD800 && c1 <= 0xDBFF && i + 1 < n && u[i + 1] >= 0xDC00 && u[i + 1] <= 0xDFFF) {
        *advance = 2;
        return 0x10000 + ((c1 - 0xD800) << 10) + (u[i + 1] - 0xDC00);
    }
    *advance = 1;
    return c1;
}

static int wb_next_boundary(const uint16_t *u, int n, int offset) {
    if (offset >= n) {
        return n;
    }
    int advance = 1;
    wb_code_point_at(u, n, offset, &advance);
    int result = offset + advance;
    int state = 1;
    int pos = offset;
    while (pos < n && state != 0) {
        int cp = wb_code_point_at(u, n, pos, &advance);
        int cat = sb_wb_category(cp);
        if (cat != -1) {
            int next = sb_wb_state[state * sb_wb_num_categories + cat];
            state = next;
        }
        if (state >= 0 && state < sb_wb_state_n && sb_wb_end[state]) {
            result = pos + advance;
        }
        if (sb_wb_lookahead[state] && state >= 0 && state < sb_wb_state_n) {
            // JDK 21 word tables have no lookahead states. Keep the hook so a
            // regenerated table cannot silently change boundary placement.
        }
        pos += advance;
        if (advance <= 0) {
            break;
        }
    }
    return result;
}

static int wb_is_boundary(const uint16_t *u, int n, int offset) {
    if (offset <= 0 || offset >= n) {
        return 1;
    }
    int pos = 0;
    while (pos < offset) {
        int next = wb_next_boundary(u, n, pos);
        if (next <= pos) {
            return 0;
        }
        if (next == offset) {
            return 1;
        }
        if (next > offset) {
            return 0;
        }
        pos = next;
    }
    return 1;
}

static int case_is_cased(int ch) {
    int type = spacebound_character_get_type(ch);
    if (type == 1 || type == 2 || type == 3) {
        return 1;
    }
    if (ch >= 0x02B0 && ch <= 0x02B8) return 1;
    if (ch >= 0x02C0 && ch <= 0x02C1) return 1;
    if (ch >= 0x02E0 && ch <= 0x02E4) return 1;
    if (ch == 0x0345 || ch == 0x037A) return 1;
    if (ch >= 0x1D2C && ch <= 0x1D61) return 1;
    if (ch >= 0x2160 && ch <= 0x217F) return 1;
    if (ch >= 0x24B6 && ch <= 0x24E9) return 1;
    return 0;
}

static int case_code_point_before(const uint16_t *u, int index, int *start) {
    if (index >= 2 && u[index - 1] >= 0xDC00 && u[index - 1] <= 0xDFFF
        && u[index - 2] >= 0xD800 && u[index - 2] <= 0xDBFF) {
        *start = index - 2;
        return 0x10000 + ((u[index - 2] - 0xD800) << 10) + (u[index - 1] - 0xDC00);
    }
    *start = index - 1;
    return u[index - 1];
}

static int case_is_final_sigma(const uint16_t *u, int n, int index) {
    for (int i = index; i > 0 && !wb_is_boundary(u, n, i);) {
        int start = 0;
        int ch = case_code_point_before(u, i, &start);
        i = start;
        if (!case_is_cased(ch)) {
            continue;
        }
        int advance = 1;
        wb_code_point_at(u, n, index, &advance);
        for (int j = index + advance; j < n && !wb_is_boundary(u, n, j);) {
            int cp = wb_code_point_at(u, n, j, &advance);
            if (case_is_cased(cp)) {
                return 0;
            }
            j += advance;
        }
        return 1;
    }
    return 0;
}

static int case_upper_expansion(int cp, int *out) {
    int lo = 0, hi = sb_upper_exp_n - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        int key = sb_upper_exp[mid][0];
        if (cp < key) hi = mid - 1;
        else if (cp > key) lo = mid + 1;
        else {
            int n = sb_upper_exp[mid][1];
            for (int i = 0; i < n; i++) {
                out[i] = sb_upper_exp[mid][2 + i];
            }
            return n;
        }
    }
    return 0;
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

static int string_compare_ci(string_t *s, string_t *o) {
    int sn = 0, on = 0;
    uint16_t *su = utf16_units(s->data, s->len, &sn);
    uint16_t *ou = utf16_units(o->data, o->len, &on);
    int diff = string_compare_ci_units(su, 0, sn, ou, 0, on);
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
    if (string_unit_len(s) != string_unit_len(o)) {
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
static int unit_is_java_whitespace(int u) {
    if (u == 0x20 || (u >= 0x09 && u <= 0x0D) || (u >= 0x1C && u <= 0x1F)
        || u == 0x1680 || u == 0x2028 || u == 0x2029 || u == 0x205F || u == 0x3000) {
        return 1;
    }
    return u >= 0x2000 && u <= 0x200A && u != 0x2007;
}

static int unit_is_strip(int u) {
    return unit_is_java_whitespace(u);
}

static void *string_slice_units(string_t *s, int begin, int end) {
    if (begin == 0 && end == string_unit_len(s) && s->units == s->len) {
        return s;
    }
    int n = 0;
    uint16_t *u = utf16_units(s->data, s->len, &n);
    string_t *out = string_from_units(u + begin, end - begin);
    free(u);
    return out;
}

void *spacebound_string_trim(void *v) {
    string_t *s = v;
    int n = string_unit_len(s);
    int begin = 0;
    int end = n;
    while (begin < end && unit_is_trim(string_unit_at_s(s, begin))) {
        begin++;
    }
    while (end > begin && unit_is_trim(string_unit_at_s(s, end - 1))) {
        end--;
    }
    if (begin == 0 && end == n) {
        return s;
    }
    return string_slice_units(s, begin, end);
}

void *spacebound_string_strip(void *v) {
    string_t *s = v;
    int n = string_unit_len(s);
    int begin = 0;
    int end = n;
    while (begin < end && unit_is_strip(string_unit_at_s(s, begin))) {
        begin++;
    }
    while (end > begin && unit_is_strip(string_unit_at_s(s, end - 1))) {
        end--;
    }
    if (begin == 0 && end == n) {
        return s;
    }
    return string_slice_units(s, begin, end);
}

static void case_emit_cp(uint16_t *out, int *w, int cp) {
    if (cp > 0xffff) {
        out[(*w)++] = (uint16_t)(0xD800 + ((cp - 0x10000) >> 10));
        out[(*w)++] = (uint16_t)(0xDC00 + ((cp - 0x10000) & 0x3FF));
    } else {
        out[(*w)++] = (uint16_t)cp;
    }
}

static void *string_map_case(void *v, int upper) {
    string_t *s = v;
    int n = 0;
    uint16_t *u = utf16_units(s->data, s->len, &n);
    uint16_t *out = malloc(sizeof(uint16_t) * (size_t)(n * 3 + 2));
    if (!out) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int w = 0;
    int changed = 0;
    for (int i = 0; i < n;) {
        int advance = 1;
        int cp = wb_code_point_at(u, n, i, &advance);
        int mapped[3];
        int mapped_n = 1;
        if (!upper && cp == 0x0130) {
            mapped[0] = 0x0069;
            mapped[1] = 0x0307;
            mapped_n = 2;
        } else if (!upper && cp == 0x03A3 && case_is_final_sigma(u, n, i)) {
            mapped[0] = 0x03C2;
        } else if (upper) {
            int exp = case_upper_expansion(cp, mapped);
            if (exp > 0) {
                mapped_n = exp;
            } else {
                mapped[0] = spacebound_character_upper(cp);
            }
        } else {
            mapped[0] = spacebound_character_lower(cp);
        }
        if (mapped_n != advance || mapped[0] != cp || (mapped_n > 1)) {
            changed = 1;
        } else if (advance == 2) {
            // Supplementary identity still has to be copied as the original units.
        }
        for (int k = 0; k < mapped_n; k++) {
            case_emit_cp(out, &w, mapped[k]);
        }
        i += advance;
    }
    if (!changed) {
        free(u);
        free(out);
        return s;
    }
    string_t *made = string_from_units(out, w);
    free(u);
    free(out);
    return made;
}

void *spacebound_string_lower(void *v) {
    return string_map_case(v, 0);
}

void *spacebound_string_upper(void *v) {
    return string_map_case(v, 1);
}

// Turkish, Azeri and Lithuanian have their own case rules, which this
// runtime does not have.
void *spacebound_string_case_locale(void *v, void *locale, int upper) {
    if (!locale) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *language = spacebound_locale_get_language(locale);
    if (language && language->len == 2
        && (memcmp(language->data, "tr", 2) == 0 || memcmp(language->data, "az", 2) == 0
            || memcmp(language->data, "lt", 2) == 0))
    {
        spacebound_trap_unimplemented_jdk("java/lang/String case mapping for tr, az and lt");
    }
    return string_map_case(v, upper);
}

void *spacebound_string_replace_char(void *v, int old_ch, int new_ch) {
    if (old_ch == new_ch) {
        return v;
    }
    string_t *s = v;
    int n = 0;
    uint16_t *u = utf16_units(s->data, s->len, &n);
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
    string_t *out = string_from_units(u, n);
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
    int sl = string_unit_len(s);
    int tl = string_unit_len(t);
    if (tl == 0) {
        // Empty target inserts the replacement between every unit, plus both ends.
        int rl = string_unit_len(r);
        int outn = sl + (sl + 1) * rl;
        uint16_t *out = malloc(sizeof(uint16_t) * (size_t)(outn > 0 ? outn : 1));
        if (!out) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        int w = 0;
        for (int i = 0; i <= sl; i++) {
            for (int j = 0; j < rl; j++) {
                out[w++] = (uint16_t)string_unit_at_s(r, j);
            }
            if (i < sl) {
                out[w++] = (uint16_t)string_unit_at_s(s, i);
            }
        }
        string_t *made = string_from_units(out, w);
        free(out);
        return made;
    }
    int hits = 0;
    for (int i = 0; i <= sl - tl;) {
        int hit = 1;
        for (int j = 0; j < tl; j++) {
            if (string_unit_at_s(s, i + j) != string_unit_at_s(t, j)) {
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
    int rl = string_unit_len(r);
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
                if (string_unit_at_s(s, i + j) != string_unit_at_s(t, j)) {
                    hit = 0;
                    break;
                }
            }
        }
        if (hit) {
            for (int j = 0; j < rl; j++) {
                out[w++] = (uint16_t)string_unit_at_s(r, j);
            }
            i += tl;
        } else {
            out[w++] = (uint16_t)string_unit_at_s(s, i);
            i++;
        }
    }
    string_t *made = string_from_units(out, w);
    free(out);
    return made;
}

void spacebound_sb_insert_string(void *v, int offset, void *text) {
    sb_t *sb = v;
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (offset < 0 || offset > sb->units) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", offset, sb->units, sb->units);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
        return;
    }
    const char *bytes = "null";
    int blen = 4;
    if (text) {
        string_t *s = text;
        bytes = s->data;
        blen = s->len;
    }
    int n = 0;
    uint16_t *cur = utf16_units(sb->buf, sb->len, &n);
    int add = 0;
    uint16_t *ins = utf16_units(bytes, blen, &add);
    uint16_t *out = malloc(sizeof(uint16_t) * (size_t)(n + add > 0 ? n + add : 1));
    if (!out) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    memcpy(out, cur, sizeof(uint16_t) * (size_t)offset);
    memcpy(out + offset, ins, sizeof(uint16_t) * (size_t)add);
    memcpy(out + offset + add, cur + offset, sizeof(uint16_t) * (size_t)(n - offset));
    sb_set_units(sb, out, n + add);
    free(cur);
    free(ins);
    free(out);
}

void spacebound_sb_delete_char(void *v, int index) {
    sb_t *sb = v;
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (index < 0 || index >= sb->units) {
        throw_string_index(index, sb->units);
        return;
    }
    int n = 0;
    uint16_t *cur = utf16_units(sb->buf, sb->len, &n);
    memmove(cur + index, cur + index + 1, sizeof(uint16_t) * (size_t)(n - index - 1));
    sb_set_units(sb, cur, n - 1);
    free(cur);
}

void spacebound_sb_reverse(void *v) {
    sb_t *sb = v;
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    int n = 0;
    uint16_t *cur = utf16_units(sb->buf, sb->len, &n);
    for (int i = 0, j = n - 1; i < j; i++, j--) {
        uint16_t a = cur[i];
        uint16_t b = cur[j];
        // Keep surrogate pairs together.
        int a_low = a >= 0xDC00 && a <= 0xDFFF;
        int b_high = b >= 0xD800 && b <= 0xDBFF;
        cur[i] = b;
        cur[j] = a;
        (void)a_low;
        (void)b_high;
    }
    // A reversed pair is low then high; swap those back into high-low order
    // only when the pair was valid. JDK reverse keeps pairs as pairs.
    for (int i = 0; i < n - 1; i++) {
        if (cur[i] >= 0xDC00 && cur[i] <= 0xDFFF && cur[i + 1] >= 0xD800 && cur[i + 1] <= 0xDBFF) {
            uint16_t tmp = cur[i];
            cur[i] = cur[i + 1];
            cur[i + 1] = tmp;
            i++;
        }
    }
    sb_set_units(sb, cur, n);
    free(cur);
}

int spacebound_math_abs_i(int v) {
    return v < 0 ? (int)(0u - (unsigned)v) : v;
}

long long spacebound_math_abs_l(long long v) {
    return v < 0 ? (long long)(0ull - (unsigned long long)v) : v;
}

int spacebound_math_abs_f(unsigned bits) {
    return (int)(bits & 0x7fffffffu);
}

long long spacebound_math_abs_d(unsigned long long bits) {
    return (long long)(bits & 0x7fffffffffffffffull);
}

int spacebound_math_min_i(int a, int b) {
    return a <= b ? a : b;
}

int spacebound_math_max_i(int a, int b) {
    return a >= b ? a : b;
}

long long spacebound_math_min_l(long long a, long long b) {
    return a <= b ? a : b;
}

long long spacebound_math_max_l(long long a, long long b) {
    return a >= b ? a : b;
}

static double bits_d(unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    return d;
}

static unsigned long long d_bits(double d) {
    unsigned long long bits;
    memcpy(&bits, &d, sizeof(bits));
    return bits;
}

long long spacebound_math_min_d(unsigned long long ab, unsigned long long bb) {
    double a = bits_d(ab);
    double b = bits_d(bb);
    if (a != a) {
        return (long long)ab;
    }
    if (b != b) {
        return (long long)bb;
    }
    if (a == 0.0 && b == 0.0) {
        return (long long)((ab | bb) & 0x8000000000000000ull ? 0x8000000000000000ull : 0);
    }
    return (long long)d_bits(a <= b ? a : b);
}

long long spacebound_math_max_d(unsigned long long ab, unsigned long long bb) {
    double a = bits_d(ab);
    double b = bits_d(bb);
    if (a != a) {
        return (long long)ab;
    }
    if (b != b) {
        return (long long)bb;
    }
    if (a == 0.0 && b == 0.0) {
        return (long long)((ab & bb) & 0x8000000000000000ull ? 0x8000000000000000ull : 0);
    }
    return (long long)d_bits(a >= b ? a : b);
}

long long spacebound_math_sqrt(unsigned long long bits) {
    return (long long)d_bits(sqrt(bits_d(bits)));
}

long long spacebound_math_round_d(unsigned long long bits) {
    double a = bits_d(bits);
    if (a != a) {
        return 0;
    }
    if (a >= 9223372036854775807.0) {
        return 9223372036854775807LL;
    }
    if (a <= -9223372036854775808.0) {
        return (-9223372036854775807LL - 1);
    }
    return (long long)floor(a + 0.5);
}

long long spacebound_math_pow(unsigned long long ab, unsigned long long bb) {
    return (long long)d_bits(pow(bits_d(ab), bits_d(bb)));
}

static void throw_for_input(string_t *s, int radix) {
    int n = s ? s->len : 0;
    const char *data = s ? s->data : "";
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
    if (s->cls != &spacebound_String_class || s->len == 0) {
        throw_for_input(s, 10);
        return 0;
    }
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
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
    return spacebound_new_string(buf, (int)strlen(buf));
}

int spacebound_boolean_parse(void *v) {
    if (!v) {
        return 0;
    }
    string_t *s = v;
    if (s->cls != &spacebound_String_class || s->len != 4) {
        return 0;
    }
    const char *t = "true";
    for (int i = 0; i < 4; i++) {
        char c = s->data[i];
        if (c >= 'A' && c <= 'Z') {
            c = (char)(c - 'A' + 'a');
        }
        if (c != t[i]) {
            return 0;
        }
    }
    return 1;
}

int spacebound_float_to_int_bits(unsigned bits) {
    if ((bits & 0x7f800000u) == 0x7f800000u && (bits & 0x007fffffu) != 0) {
        return (int)0x7fc00000u;
    }
    return (int)bits;
}

long long spacebound_double_to_long_bits(unsigned long long bits) {
    if ((bits & 0x7ff0000000000000ull) == 0x7ff0000000000000ull
        && (bits & 0x000fffffffffffffull) != 0) {
        return (long long)0x7ff8000000000000ull;
    }
    return (long long)bits;
}

int spacebound_float_is_nan(unsigned bits) {
    return (bits & 0x7f800000u) == 0x7f800000u && (bits & 0x007fffffu) != 0;
}

int spacebound_double_is_nan(unsigned long long bits) {
    return (bits & 0x7ff0000000000000ull) == 0x7ff0000000000000ull
        && (bits & 0x000fffffffffffffull) != 0;
}

int spacebound_double_is_infinite(unsigned long long bits) {
    return (bits & 0x7fffffffffffffffull) == 0x7ff0000000000000ull;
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
            char *buf = malloc((size_t)s->len + 1);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            memcpy(buf, s->data, (size_t)s->len);
            buf[s->len] = '\0';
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
    if (t == &spacebound_main_thread) {
        return 1;
    }
    return t->started && !t->joined;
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

static int regex_meta(int c) {
    return c == '.' || c == '$' || c == '|' || c == '(' || c == ')' || c == '[' || c == '{'
        || c == '^' || c == '?' || c == '*' || c == '+' || c == '\\' || c == '}';
}

enum {
    RX_LIT, RX_ANY, RX_CLASS, RX_BOL, RX_EOL, RX_SEQ, RX_ALT, RX_REP,
    RX_GROUP, RX_BACK, RX_WB, RX_NWB, RX_LOOK, RX_NLOOK, RX_BEHIND, RX_NBEHIND,
    RX_CAPEND, RX_LINEEND, RX_ZEND, RX_PROP, RX_G
};

typedef struct rx_node {
    int kind;
    int a;
    int b;
    int c;
    int nrange;
    int fold;
    int unicode;
    int multi;
    int dotall;
    int unix;
    int uchar;
    int *lo;
    int *hi;
    struct rx_node *x;
    struct rx_node *y;
    struct rx_node *next;
} rx_node;

typedef struct {
    const uint16_t *p;
    int n;
    int i;
    int group;
    int fold;
    int unicode;
    int multi;
    int dotall;
    int unix;
    int uchar;
    int comments;
    char names[64][32];
    int name_group[64];
    int nnames;
    int failed;
    int err_at;
    char err[96];
    const char *src;
    int src_len;
} rx_parse;

static void rx_note_flags(rx_parse *ps, rx_node *n) {
    n->fold = ps->fold;
    n->unicode = ps->unicode || ps->uchar;
    n->multi = ps->multi;
    n->dotall = ps->dotall;
    n->unix = ps->unix;
    n->uchar = ps->uchar;
}

static void rx_fail(rx_parse *ps, const char *msg, int at) {
    if (ps->failed) {
        return;
    }
    ps->failed = 1;
    ps->err_at = at;
    snprintf(ps->err, sizeof(ps->err), "%s", msg);
}

static rx_node *rx_new(int kind) {
    rx_node *n = calloc(1, sizeof(rx_node));
    if (!n) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    n->kind = kind;
    return n;
}

static void rx_free(rx_node *n) {
    if (!n) {
        return;
    }
    rx_free(n->x);
    rx_free(n->y);
    rx_free(n->next);
    free(n->lo);
    free(n->hi);
    free(n);
}

static void rx_add_range(rx_node *n, int lo, int hi) {
    if (lo > hi) {
        int t = lo;
        lo = hi;
        hi = t;
    }
    n->lo = realloc(n->lo, sizeof(int) * (size_t)(n->nrange + 1));
    n->hi = realloc(n->hi, sizeof(int) * (size_t)(n->nrange + 1));
    if (!n->lo || !n->hi) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    n->lo[n->nrange] = lo;
    n->hi[n->nrange] = hi;
    n->nrange++;
}

static int rx_peek(rx_parse *ps) {
    return ps->i < ps->n ? ps->p[ps->i] : -1;
}

static int rx_take(rx_parse *ps) {
    return ps->i < ps->n ? ps->p[ps->i++] : -1;
}

static int rx_line_term(int c) {
    return c == '\n' || c == '\r' || c == 0x85 || c == 0x2028 || c == 0x2029;
}

static int rx_term_len_at(const uint16_t *in, int n, int at, int unix) {
    if (at < 0 || at >= n) {
        return 0;
    }
    int c = in[at];
    if (unix) {
        return c == '\n' ? 1 : 0;
    }
    if (c == '\r') {
        return at + 1 < n && in[at + 1] == '\n' ? 2 : 1;
    }
    return (c == '\n' || c == 0x85 || c == 0x2028 || c == 0x2029) ? 1 : 0;
}

static int rx_after_term(const uint16_t *in, int n, int at, int unix) {
    if (at <= 0) {
        return 0;
    }
    if (!unix && in[at - 1] == '\n' && at >= 2 && in[at - 2] == '\r') {
        return 1;
    }
    if (!unix && in[at - 1] == '\r' && at < n && in[at] == '\n') {
        return 0;
    }
    if (unix) {
        return in[at - 1] == '\n';
    }
    return rx_line_term(in[at - 1]);
}

static void rx_skip_comments(rx_parse *ps) {
    if (!ps->comments) {
        return;
    }
    while (ps->i < ps->n) {
        int c = rx_peek(ps);
        if (c == ' ' || c == '\t' || c == '\n' || c == 0x0B || c == '\f' || c == '\r') {
            rx_take(ps);
            continue;
        }
        if (c == '#') {
            rx_take(ps);
            while (ps->i < ps->n && rx_peek(ps) != '\n') {
                rx_take(ps);
            }
            continue;
        }
        break;
    }
}

static int rx_digit(int c) { return c >= '0' && c <= '9'; }
static int rx_word(int c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || rx_digit(c) || c == '_';
}
static int rx_space(int c) {
    return c == ' ' || c == '\t' || c == '\n' || c == 0x0B || c == '\f' || c == '\r';
}

static void rx_class_escape(rx_parse *ps, rx_node *cls, int e) {
    if (ps->uchar && (e == 'd' || e == 'D' || e == 's' || e == 'S' || e == 'w' || e == 'W')) {
        if (e == 'd') {
            cls->b |= 1;
        } else if (e == 'D') {
            cls->b |= 8;
        } else if (e == 's') {
            cls->b |= 2;
        } else if (e == 'S') {
            cls->b |= 16;
        } else if (e == 'w') {
            cls->b |= 4;
        } else {
            cls->b |= 32;
        }
        return;
    }
    if (e == 'd') {
        rx_add_range(cls, '0', '9');
    } else if (e == 'D') {
        rx_add_range(cls, 0, '0' - 1);
        rx_add_range(cls, '9' + 1, 0xFFFF);
    } else if (e == 's') {
        rx_add_range(cls, '\t', '\r');
        rx_add_range(cls, ' ', ' ');
    } else if (e == 'S') {
        rx_add_range(cls, 0, '\t' - 1);
        rx_add_range(cls, '\r' + 1, ' ' - 1);
        rx_add_range(cls, ' ' + 1, 0xFFFF);
    } else if (e == 'w') {
        rx_add_range(cls, '0', '9');
        rx_add_range(cls, 'A', 'Z');
        rx_add_range(cls, '_', '_');
        rx_add_range(cls, 'a', 'z');
    } else if (e == 'W') {
        rx_add_range(cls, 0, '0' - 1);
        rx_add_range(cls, '9' + 1, 'A' - 1);
        rx_add_range(cls, 'Z' + 1, '_' - 1);
        rx_add_range(cls, '_' + 1, 'a' - 1);
        rx_add_range(cls, 'z' + 1, 0xFFFF);
    } else if (e == 'n') {
        rx_add_range(cls, '\n', '\n');
    } else if (e == 't') {
        rx_add_range(cls, '\t', '\t');
    } else if (e == 'r') {
        rx_add_range(cls, '\r', '\r');
    } else if (e == 'f') {
        rx_add_range(cls, '\f', '\f');
    } else {
        rx_add_range(cls, e, e);
    }
}

static rx_node *rx_parse_alt(rx_parse *ps, int in_group);
static int rx_prop_id(const char *name);
static int rx_hex_value(int ch);

static rx_node *rx_parse_class(rx_parse *ps) {
    int start = ps->i - 1;
    rx_node *cls = rx_new(RX_CLASS);
    rx_note_flags(ps, cls);
    int neg = 0;
    rx_skip_comments(ps);
    if (rx_peek(ps) == '^') {
        neg = 1;
        rx_take(ps);
    }
    int first = 1;
    while (ps->i < ps->n && (rx_peek(ps) != ']' || first)) {
        rx_skip_comments(ps);
        if (!(ps->i < ps->n && (rx_peek(ps) != ']' || first))) {
            break;
        }
        first = 0;
        int a = rx_take(ps);
        if (a < 0) {
            break;
        }
        if (a == '\\') {
            if (ps->i >= ps->n) {
                rx_fail(ps, "Unclosed character class", start);
                return cls;
            }
            a = rx_take(ps);
            if (a == 'd' || a == 'D' || a == 's' || a == 'S' || a == 'w' || a == 'W'
                || a == 'n' || a == 't' || a == 'r' || a == 'f') {
                rx_class_escape(ps, cls, a);
                continue;
            }
            if (a == 'p' || a == 'P') {
                char name[32];
                int nn = 0;
                if (rx_peek(ps) == '{') {
                    rx_take(ps);
                    while (ps->i < ps->n && rx_peek(ps) != '}') {
                        int ch = rx_take(ps);
                        if (nn < 31) {
                            name[nn++] = (char)ch;
                        }
                    }
                    if (rx_peek(ps) == '}') {
                        rx_take(ps);
                    }
                } else if (ps->i < ps->n) {
                    name[nn++] = (char)rx_take(ps);
                }
                name[nn] = 0;
                int id = rx_prop_id(name);
                if (!id) {
                    char msg[80];
                    snprintf(msg, sizeof(msg), "Unknown character property name {%s}", name);
                    rx_fail(ps, msg, ps->i - 1);
                    return cls;
                }
                int bit = id == 1 ? 64 : id == 2 ? 128 : id == 3 ? 256 : id == 4 ? 512
                    : id == 5 ? 1024 : id == 6 ? 2048 : 4096;
                if (a == 'P') {
                    // Negated properties inside a class are uncommon; reject by
                    // leaving the class unmatched rather than inventing a union.
                    rx_fail(ps, "Unknown character property name", ps->i - 1);
                    return cls;
                }
                cls->b |= bit;
                continue;
            }
            if (a == 'x' || a == '0') {
                int v = 0;
                if (a == 'x') {
                    int d1 = rx_hex_value(rx_peek(ps));
                    int d2 = d1 >= 0 && ps->i + 1 < ps->n ? rx_hex_value(ps->p[ps->i + 1]) : -1;
                    if (d1 < 0 || d2 < 0) {
                        rx_fail(ps, "Illegal hexadecimal escape sequence", ps->n);
                        return cls;
                    }
                    rx_take(ps);
                    rx_take(ps);
                    v = (d1 << 4) | d2;
                } else {
                    int digits = 0;
                    while (digits < 3 && rx_peek(ps) >= '0' && rx_peek(ps) <= '7') {
                        v = (v << 3) | (rx_take(ps) - '0');
                        digits++;
                        if (digits == 1 && v > 3) {
                            break;
                        }
                    }
                }
                rx_add_range(cls, v, v);
                continue;
            }
            if (a == 'v' || a == 'h') {
                if (a == 'v') {
                    rx_add_range(cls, 0x0A, 0x0D);
                    rx_add_range(cls, 0x85, 0x85);
                    rx_add_range(cls, 0x2028, 0x2029);
                } else {
                    rx_add_range(cls, 0x09, 0x09);
                    rx_add_range(cls, 0x20, 0x20);
                    rx_add_range(cls, 0xA0, 0xA0);
                    rx_add_range(cls, 0x1680, 0x1680);
                    rx_add_range(cls, 0x180E, 0x180E);
                    rx_add_range(cls, 0x2000, 0x200A);
                    rx_add_range(cls, 0x202F, 0x202F);
                    rx_add_range(cls, 0x205F, 0x205F);
                    rx_add_range(cls, 0x3000, 0x3000);
                }
                continue;
            }
        }
        if (rx_peek(ps) == '-' && ps->i + 1 < ps->n && ps->p[ps->i + 1] != ']') {
            rx_take(ps);
            int b = rx_take(ps);
            if (b == '\\') {
                if (ps->i >= ps->n) {
                    rx_fail(ps, "Unclosed character class", start);
                    return cls;
                }
                b = rx_take(ps);
            }
            if (a > b) {
                rx_fail(ps, "Illegal character range", ps->i - 1);
                return cls;
            }
            rx_add_range(cls, a, b);
        } else {
            rx_add_range(cls, a, a);
        }
    }
    rx_skip_comments(ps);
    if (rx_peek(ps) != ']') {
        rx_fail(ps, "Unclosed character class", start);
        return cls;
    }
    rx_take(ps);
    cls->a = neg;
    return cls;
}

static int rx_parse_number(rx_parse *ps, int *out) {
    if (!rx_digit(rx_peek(ps))) {
        return 0;
    }
    int v = 0;
    while (rx_digit(rx_peek(ps))) {
        v = v * 10 + (rx_take(ps) - '0');
        if (v > 100000) {
            v = 100000;
        }
    }
    *out = v;
    return 1;
}

static int rx_prop_id(const char *name) {
    if (strcmp(name, "L") == 0 || strcmp(name, "IsL") == 0 || strcmp(name, "Letter") == 0) return 1;
    if (strcmp(name, "Lu") == 0 || strcmp(name, "IsLu") == 0) return 2;
    if (strcmp(name, "Ll") == 0 || strcmp(name, "IsLl") == 0) return 3;
    if (strcmp(name, "Lt") == 0 || strcmp(name, "IsLt") == 0) return 4;
    if (strcmp(name, "Nd") == 0 || strcmp(name, "IsNd") == 0 || strcmp(name, "Digit") == 0) return 5;
    if (strcmp(name, "Alpha") == 0 || strcmp(name, "IsAlpha") == 0 || strcmp(name, "Alphabetic") == 0) return 6;
    if (strcmp(name, "ASCII") == 0 || strcmp(name, "IsASCII") == 0) return 7;
    return 0;
}

static int rx_hex_value(int ch) {
    if (ch >= '0' && ch <= '9') return ch - '0';
    if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
    if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
    return -1;
}

static rx_node *rx_parse_atom(rx_parse *ps) {
    rx_skip_comments(ps);
    int c = rx_take(ps);
    if (c < 0) {
        return NULL;
    }
    if (c == '^') {
        rx_node *bol = rx_new(RX_BOL);
        rx_note_flags(ps, bol);
        return bol;
    }
    if (c == '$') {
        rx_node *eol = rx_new(RX_EOL);
        rx_note_flags(ps, eol);
        return eol;
    }
    if (c == '.') {
        rx_node *any = rx_new(RX_ANY);
        rx_note_flags(ps, any);
        return any;
    }
    if (c == '[') {
        return rx_parse_class(ps);
    }
    if (c == '(') {
        int at = ps->i - 1;
        int capturing = 1;
        int look = 0;
        int behind = 0;
        int neg = 0;
        int scoped = 0;
        int saved_fold = ps->fold;
        int saved_unicode = ps->unicode;
        int saved_multi = ps->multi;
        int saved_dotall = ps->dotall;
        int saved_unix = ps->unix;
        int saved_uchar = ps->uchar;
        int saved_comments = ps->comments;
        if (rx_peek(ps) == '?') {
            rx_take(ps);
            int k = rx_take(ps);
            if (k == ':') {
                capturing = 0;
            } else if (k == '=') {
                capturing = 0;
                look = 1;
            } else if (k == '!') {
                capturing = 0;
                look = 1;
                neg = 1;
            } else if (k == '<') {
                int k2 = rx_peek(ps);
                if (k2 == '=' || k2 == '!') {
                    rx_take(ps);
                    capturing = 0;
                    look = 1;
                    behind = 1;
                    neg = k2 == '!';
                } else {
                    int name_at = ps->i;
                    if (!((k2 >= 'A' && k2 <= 'Z') || (k2 >= 'a' && k2 <= 'z'))) {
                        rx_fail(ps, "capturing group name does not start with a Latin letter", name_at);
                        return rx_new(RX_SEQ);
                    }
                    char name[32];
                    int nn = 0;
                    while (ps->i < ps->n) {
                        int ch = rx_peek(ps);
                        int alnum = (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9');
                        if (!alnum) {
                            break;
                        }
                        if (nn < 31) {
                            name[nn++] = (char)ch;
                        }
                        rx_take(ps);
                    }
                    name[nn] = 0;
                    if (rx_peek(ps) != '>') {
                        rx_fail(ps, "named capturing group is missing trailing '>'", ps->i);
                        return rx_new(RX_SEQ);
                    }
                    rx_take(ps);
                    for (int ni = 0; ni < ps->nnames; ni++) {
                        if (strcmp(ps->names[ni], name) == 0) {
                            char msg[80];
                            snprintf(msg, sizeof(msg), "Named capturing group <%s> is already defined", name);
                            rx_fail(ps, msg, ps->i - 1);
                            return rx_new(RX_SEQ);
                        }
                    }
                    if (ps->nnames < 64) {
                        snprintf(ps->names[ps->nnames], sizeof(ps->names[0]), "%s", name);
                        ps->name_group[ps->nnames] = ps->group + 1;
                        ps->nnames++;
                    }
                    capturing = 1;
                }
            } else if (k == '$' || k == '@') {
                rx_fail(ps, "Unknown group type", ps->i - 1);
                return rx_new(RX_SEQ);
            } else if (k == ')') {
                // (?) is an empty inline-flag group.
                return rx_new(RX_SEQ);
            } else {
                int flag = k == 'i' || k == '-' || k == 'm' || k == 's' || k == 'u' || k == 'd'
                    || k == 'x' || k == 'c' || k == 'U';
                if (!flag) {
                    rx_fail(ps, "Unknown inline modifier", ps->i - 1);
                    return rx_new(RX_SEQ);
                }
                int off = 0;
                int f = k;
                for (;;) {
                    if (f == '-') {
                        off = 1;
                    } else if (f == 'i') {
                        ps->fold = !off;
                    } else if (f == 'm') {
                        ps->multi = !off;
                    } else if (f == 's') {
                        ps->dotall = !off;
                    } else if (f == 'd') {
                        ps->unix = !off;
                    } else if (f == 'x') {
                        ps->comments = !off;
                    } else if (f == 'u') {
                        ps->unicode = !off;
                    } else if (f == 'U') {
                        ps->uchar = !off;
                        ps->unicode = !off;
                    }
                    int p = rx_peek(ps);
                    if (p != 'i' && p != '-' && p != 'm' && p != 's' && p != 'u' && p != 'd' && p != 'x'
                        && p != 'c' && p != 'U') {
                        break;
                    }
                    f = rx_take(ps);
                }
                if (rx_peek(ps) == ')') {
                    rx_take(ps);
                    return rx_new(RX_SEQ);
                }
                if (rx_peek(ps) != ':') {
                    rx_fail(ps, "Unknown inline modifier", ps->i);
                    return rx_new(RX_SEQ);
                }
                rx_take(ps);
                capturing = 0;
                scoped = 1;
            }
        }
        int gid = 0;
        if (capturing) {
            gid = ++ps->group;
        }
        rx_node *inner = rx_parse_alt(ps, 1);
        rx_skip_comments(ps);
        if (rx_peek(ps) != ')') {
            rx_fail(ps, "Unclosed group", ps->i);
        } else {
            rx_take(ps);
        }
        rx_node *g = rx_new(look ? (behind ? (neg ? RX_NBEHIND : RX_BEHIND) : (neg ? RX_NLOOK : RX_LOOK)) : RX_GROUP);
        g->a = gid;
        g->x = inner;
        if (scoped) {
            ps->fold = saved_fold;
            ps->unicode = saved_unicode;
            ps->multi = saved_multi;
            ps->dotall = saved_dotall;
            ps->unix = saved_unix;
            ps->uchar = saved_uchar;
            ps->comments = saved_comments;
        }
        return g;
    }
    if (c == ')') {
        // JDK reports cursor-1 after the parser has already stopped, which is
        // the character before this ')'. A leading ')' therefore reports -1.
        rx_fail(ps, "Unmatched closing ')'", ps->i - 2);
        return rx_new(RX_SEQ);
    }
    if (c == '\\') {
        if (ps->i >= ps->n) {
            rx_fail(ps, "Unescaped trailing backslash", ps->i);
            return rx_new(RX_SEQ);
        }
        int e = rx_take(ps);
        if (e == 'Q') {
            rx_node *head = NULL;
            rx_node *tail = NULL;
            while (ps->i < ps->n) {
                if (rx_peek(ps) == '\\' && ps->i + 1 < ps->n && ps->p[ps->i + 1] == 'E') {
                    ps->i += 2;
                    break;
                }
                rx_node *lit = rx_new(RX_LIT);
                rx_note_flags(ps, lit);
                lit->a = rx_take(ps);
                if (!head) {
                    head = lit;
                } else {
                    tail->next = lit;
                }
                tail = lit;
            }
            return head ? head : rx_new(RX_SEQ);
        }
        if (e == 'A') {
            rx_node *bol = rx_new(RX_BOL);
            rx_note_flags(ps, bol);
            bol->multi = 0;
            return bol;
        }
        if (e == 'z') {
            rx_node *eol = rx_new(RX_EOL);
            eol->a = 1;
            return eol;
        }
        if (e == 'Z') {
            rx_node *zend = rx_new(RX_ZEND);
            rx_note_flags(ps, zend);
            return zend;
        }
        if (e == 'R') {
            return rx_new(RX_LINEEND);
        }
        if (e == 'k') {
            if (rx_peek(ps) != '<') {
                rx_fail(ps, "\\k is not followed by '<' for named capturing group", ps->i);
                return rx_new(RX_SEQ);
            }
            rx_take(ps);
            int name_at = ps->i;
            if (ps->i >= ps->n || !((rx_peek(ps) >= 'A' && rx_peek(ps) <= 'Z') || (rx_peek(ps) >= 'a' && rx_peek(ps) <= 'z'))) {
                rx_fail(ps, "capturing group name does not start with a Latin letter", name_at);
                return rx_new(RX_SEQ);
            }
            char name[32];
            int nn = 0;
            while (ps->i < ps->n) {
                int ch = rx_peek(ps);
                int alnum = (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9');
                if (!alnum) {
                    break;
                }
                if (nn < 31) {
                    name[nn++] = (char)ch;
                }
                rx_take(ps);
            }
            name[nn] = 0;
            if (rx_peek(ps) != '>') {
                rx_fail(ps, "named capturing group is missing trailing '>'", ps->i);
                return rx_new(RX_SEQ);
            }
            rx_take(ps);
            int gid = -1;
            for (int ni = 0; ni < ps->nnames; ni++) {
                if (strcmp(ps->names[ni], name) == 0) {
                    gid = ps->name_group[ni];
                    break;
                }
            }
            if (gid < 0) {
                char msg[80];
                snprintf(msg, sizeof(msg), "named capturing group <%s> does not exist", name);
                rx_fail(ps, msg, ps->i - 1);
                return rx_new(RX_SEQ);
            }
            rx_node *b = rx_new(RX_BACK);
            rx_note_flags(ps, b);
            b->a = gid;
            return b;
        }
        if (e == 'b') {
            rx_node *wb = rx_new(RX_WB);
            rx_note_flags(ps, wb);
            return wb;
        }
        if (e == 'B') {
            rx_node *wb = rx_new(RX_NWB);
            rx_note_flags(ps, wb);
            return wb;
        }
        if (e >= '1' && e <= '9') {
            rx_node *b = rx_new(RX_BACK);
            rx_note_flags(ps, b);
            b->a = e - '0';
            return b;
        }
        if (e == 'd' || e == 'D' || e == 's' || e == 'S' || e == 'w' || e == 'W'
            || e == 'v' || e == 'h' || e == 'H' || e == 'V') {
            rx_node *cls = rx_new(RX_CLASS);
            rx_note_flags(ps, cls);
            if (e == 'v' || e == 'V' || e == 'h' || e == 'H') {
                if (e == 'v' || e == 'V') {
                    rx_add_range(cls, 0x0A, 0x0D);
                    rx_add_range(cls, 0x85, 0x85);
                    rx_add_range(cls, 0x2028, 0x2029);
                } else {
                    rx_add_range(cls, 0x09, 0x09);
                    rx_add_range(cls, 0x20, 0x20);
                    rx_add_range(cls, 0xA0, 0xA0);
                    rx_add_range(cls, 0x1680, 0x1680);
                    rx_add_range(cls, 0x180E, 0x180E);
                    rx_add_range(cls, 0x2000, 0x200A);
                    rx_add_range(cls, 0x202F, 0x202F);
                    rx_add_range(cls, 0x205F, 0x205F);
                    rx_add_range(cls, 0x3000, 0x3000);
                }
                if (e == 'V' || e == 'H') {
                    cls->a = 1;
                }
            } else {
                rx_class_escape(ps, cls, e);
            }
            return cls;
        }
        if (e == 'G') {
            return rx_new(RX_G);
        }
        if (e == 'p' || e == 'P') {
            char name[32];
            int nn = 0;
            int prop_at = ps->i - 1;
            if (rx_peek(ps) == '{') {
                rx_take(ps);
                while (ps->i < ps->n && rx_peek(ps) != '}') {
                    int ch = rx_take(ps);
                    if (nn < 31) {
                        name[nn++] = (char)ch;
                    }
                }
                if (rx_peek(ps) != '}') {
                    rx_fail(ps, "Unclosed character family", prop_at);
                    return rx_new(RX_SEQ);
                }
                rx_take(ps);
            } else if (ps->i < ps->n) {
                name[nn++] = (char)rx_take(ps);
            }
            name[nn] = 0;
            int id = rx_prop_id(name);
            if (!id) {
                char msg[80];
                snprintf(msg, sizeof(msg), "Unknown character property name {%s}", name);
                rx_fail(ps, msg, ps->i - 1);
                return rx_new(RX_SEQ);
            }
            rx_node *prop = rx_new(RX_PROP);
            rx_note_flags(ps, prop);
            prop->a = id;
            prop->b = e == 'P';
            return prop;
        }
        if (e == 'x') {
            int hex_at = ps->i;
            int v = 0;
            if (rx_peek(ps) == '{') {
                rx_take(ps);
                int digits = 0;
                while (rx_hex_value(rx_peek(ps)) >= 0) {
                    v = (v << 4) | rx_hex_value(rx_take(ps));
                    digits++;
                }
                if (!digits || rx_peek(ps) != '}') {
                    rx_fail(ps, "Illegal hexadecimal escape sequence", hex_at);
                    return rx_new(RX_SEQ);
                }
                rx_take(ps);
            } else {
                int d1 = rx_hex_value(rx_peek(ps));
                int d2 = d1 >= 0 && ps->i + 1 < ps->n ? rx_hex_value(ps->p[ps->i + 1]) : -1;
                if (d1 < 0 || d2 < 0) {
                    rx_fail(ps, "Illegal hexadecimal escape sequence", ps->n);
                    return rx_new(RX_SEQ);
                }
                rx_take(ps);
                rx_take(ps);
                v = (d1 << 4) | d2;
            }
            e = v;
        } else if (e == '0') {
            int v = 0;
            int digits = 0;
            while (digits < 3 && rx_peek(ps) >= '0' && rx_peek(ps) <= '7') {
                v = (v << 3) | (rx_take(ps) - '0');
                digits++;
                if (digits == 1 && v > 3) {
                    break;
                }
            }
            if (!digits) {
                rx_fail(ps, "Illegal octal escape sequence", ps->i);
                return rx_new(RX_SEQ);
            }
            e = v;
        } else if (e == 'n') {
            e = '\n';
        } else if (e == 't') {
            e = '\t';
        } else if (e == 'r') {
            e = '\r';
        } else if (e == 'f') {
            e = '\f';
        } else if (e == 'u' && ps->i + 4 <= ps->n) {
            int v = 0;
            int ok = 1;
            for (int k = 0; k < 4; k++) {
                int h = rx_take(ps);
                int d = -1;
                if (h >= '0' && h <= '9') d = h - '0';
                else if (h >= 'a' && h <= 'f') d = h - 'a' + 10;
                else if (h >= 'A' && h <= 'F') d = h - 'A' + 10;
                else ok = 0;
                v = (v << 4) | (d < 0 ? 0 : d);
            }
            if (ok) {
                e = v;
            }
        }
        rx_node *lit = rx_new(RX_LIT);
        rx_note_flags(ps, lit);
        lit->a = e;
        return lit;
    }
    if (c == '*' || c == '+' || c == '?' || c == '{') {
        if (c == '{') {
            rx_fail(ps, "Illegal repetition", ps->i);
        } else {
            char msg[40];
            snprintf(msg, sizeof(msg), "Dangling meta character '%c'", c);
            rx_fail(ps, msg, ps->i - 1);
        }
        return rx_new(RX_SEQ);
    }
    rx_node *lit = rx_new(RX_LIT);
    rx_note_flags(ps, lit);
    lit->a = c;
    return lit;
}

static rx_node *rx_parse_piece(rx_parse *ps) {
    rx_node *atom = rx_parse_atom(ps);
    if (!atom) {
        return NULL;
    }
    rx_node *head = atom;
    rx_node *prev = NULL;
    while (atom->next) {
        prev = atom;
        atom = atom->next;
    }
    rx_skip_comments(ps);
    int q = rx_peek(ps);
    if (q != '*' && q != '+' && q != '?' && q != '{') {
        return head;
    }
    int min = 0;
    int max = -1;
    if (q == '*') {
        rx_take(ps);
        min = 0;
        max = -1;
    } else if (q == '+') {
        rx_take(ps);
        min = 1;
        max = -1;
    } else if (q == '?') {
        rx_take(ps);
        min = 0;
        max = 1;
    } else {
        int save = ps->i;
        rx_take(ps);
        if (!rx_parse_number(ps, &min)) {
            ps->i = save;
            return head;
        }
        max = min;
        if (rx_peek(ps) == ',') {
            rx_take(ps);
            if (!rx_parse_number(ps, &max)) {
                max = -1;
            }
        }
        if (rx_peek(ps) != '}') {
            rx_fail(ps, "Illegal repetition", save);
            return head;
        }
        rx_take(ps);
        if (max >= 0 && min > max) {
            rx_fail(ps, "Illegal repetition range", save);
        }
    }
    int greedy = 1;
    if (rx_peek(ps) == '?') {
        rx_take(ps);
        greedy = 0;
    } else if (rx_peek(ps) == '+') {
        rx_take(ps);
        greedy = 2;
    }
    rx_node *rep = rx_new(RX_REP);
    rep->a = min;
    rep->b = max;
    rep->c = greedy;
    rep->x = atom;
    if (prev) {
        prev->next = rep;
        return head;
    }
    return rep;
}

static rx_node *rx_parse_seq(rx_parse *ps, int in_group) {
    rx_node *head = NULL;
    rx_node *tail = NULL;
    while (ps->i < ps->n) {
        rx_skip_comments(ps);
        int c = rx_peek(ps);
        if (c == '|' || (in_group && c == ')')) {
            break;
        }
        rx_node *piece = rx_parse_piece(ps);
        if (!piece) {
            break;
        }
        if (!head) {
            head = piece;
        } else {
            tail->next = piece;
        }
        tail = piece;
        while (tail->next) {
            tail = tail->next;
        }
    }
    if (!head) {
        head = rx_new(RX_SEQ);
    }
    return head;
}

static rx_node *rx_parse_alt(rx_parse *ps, int in_group) {
    rx_node *left = rx_parse_seq(ps, in_group);
    rx_skip_comments(ps);
    if (rx_peek(ps) != '|') {
        return left;
    }
    rx_node *alt = rx_new(RX_ALT);
    alt->x = left;
    rx_node *tail = alt;
    rx_skip_comments(ps);
    while (rx_peek(ps) == '|') {
        rx_take(ps);
        rx_node *right = rx_parse_seq(ps, in_group);
        rx_node *node = rx_new(RX_ALT);
        node->x = right;
        tail->y = node;
        tail = node;
    }
    // Flatten: ALT.x is first branch, ALT.y is next ALT or last branch stored as y.
    // match walks y as the next alternative node; last alternative is a SEQ/piece chain.
    return alt;
}

#define RX_NGROUP 64

typedef struct {
    const uint16_t *in;
    int n;
    int fold;
    int anchor;
    int gs[RX_NGROUP];
    int ge[RX_NGROUP];
    int steps;
} rx_run;

static int rx_match(rx_run *rx, rx_node *node, int at);

static int rx_ascii_lower(int c) {
    return (c >= 'A' && c <= 'Z') ? c - 'A' + 'a' : c;
}

static int rx_ascii_upper(int c) {
    return (c >= 'a' && c <= 'z') ? c - 'a' + 'A' : c;
}

static int rx_unicode_canon(int c) {
    int up = spacebound_character_upper(c);
    return spacebound_character_lower(up);
}

static int rx_ci_eq(int a, int b, int fold, int unicode) {
    if (a == b) {
        return 1;
    }
    if (!fold) {
        return 0;
    }
    if (!unicode) {
        return rx_ascii_lower(a) == rx_ascii_lower(b);
    }
    return rx_unicode_canon(a) == rx_unicode_canon(b);
}

static int rx_in_range(rx_node *n, int ch) {
    for (int i = 0; i < n->nrange; i++) {
        int lo = n->lo[i];
        int hi = n->hi[i];
        if (lo > hi) {
            int t = lo;
            lo = hi;
            hi = t;
        }
        if (ch >= lo && ch <= hi) {
            return 1;
        }
    }
    return 0;
}

static const int rx_alpha_ranges[][2] = {
{65,90},{97,122},{170,170},{181,181},{186,186},{192,214},{216,246},{248,705},
{710,721},{736,740},{748,748},{750,750},{837,837},{880,884},{886,887},{890,893},
{895,895},{902,902},{904,906},{908,908},{910,929},{931,1013},{1015,1153},{1162,1327},
{1329,1366},{1369,1369},{1376,1416},{1456,1469},{1471,1471},{1473,1474},{1476,1477},{1479,1479},
{1488,1514},{1519,1522},{1552,1562},{1568,1623},{1625,1631},{1646,1747},{1749,1756},{1761,1768},
{1773,1775},{1786,1788},{1791,1791},{1808,1855},{1869,1969},{1994,2026},{2036,2037},{2042,2042},
{2048,2071},{2074,2092},{2112,2136},{2144,2154},{2160,2183},{2185,2190},{2208,2249},{2260,2271},
{2275,2281},{2288,2363},{2365,2380},{2382,2384},{2389,2403},{2417,2435},{2437,2444},{2447,2448},
{2451,2472},{2474,2480},{2482,2482},{2486,2489},{2493,2500},{2503,2504},{2507,2508},{2510,2510},
{2519,2519},{2524,2525},{2527,2531},{2544,2545},{2556,2556},{2561,2563},{2565,2570},{2575,2576},
{2579,2600},{2602,2608},{2610,2611},{2613,2614},{2616,2617},{2622,2626},{2631,2632},{2635,2636},
{2641,2641},{2649,2652},{2654,2654},{2672,2677},{2689,2691},{2693,2701},{2703,2705},{2707,2728},
{2730,2736},{2738,2739},{2741,2745},{2749,2757},{2759,2761},{2763,2764},{2768,2768},{2784,2787},
{2809,2812},{2817,2819},{2821,2828},{2831,2832},{2835,2856},{2858,2864},{2866,2867},{2869,2873},
{2877,2884},{2887,2888},{2891,2892},{2902,2903},{2908,2909},{2911,2915},{2929,2929},{2946,2947},
{2949,2954},{2958,2960},{2962,2965},{2969,2970},{2972,2972},{2974,2975},{2979,2980},{2984,2986},
{2990,3001},{3006,3010},{3014,3016},{3018,3020},{3024,3024},{3031,3031},{3072,3084},{3086,3088},
{3090,3112},{3114,3129},{3133,3140},{3142,3144},{3146,3148},{3157,3158},{3160,3162},{3165,3165},
{3168,3171},{3200,3203},{3205,3212},{3214,3216},{3218,3240},{3242,3251},{3253,3257},{3261,3268},
{3270,3272},{3274,3276},{3285,3286},{3293,3294},{3296,3299},{3313,3315},{3328,3340},{3342,3344},
{3346,3386},{3389,3396},{3398,3400},{3402,3404},{3406,3406},{3412,3415},{3423,3427},{3450,3455},
{3457,3459},{3461,3478},{3482,3505},{3507,3515},{3517,3517},{3520,3526},{3535,3540},{3542,3542},
{3544,3551},{3570,3571},{3585,3642},{3648,3654},{3661,3661},{3713,3714},{3716,3716},{3718,3722},
{3724,3747},{3749,3749},{3751,3769},{3771,3773},{3776,3780},{3782,3782},{3789,3789},{3804,3807},
{3840,3840},{3904,3911},{3913,3948},{3953,3971},{3976,3991},{3993,4028},{4096,4150},{4152,4152},
{4155,4159},{4176,4239},{4250,4253},{4256,4293},{4295,4295},{4301,4301},{4304,4346},{4348,4680},
{4682,4685},{4688,4694},{4696,4696},{4698,4701},{4704,4744},{4746,4749},{4752,4784},{4786,4789},
{4792,4798},{4800,4800},{4802,4805},{4808,4822},{4824,4880},{4882,4885},{4888,4954},{4992,5007},
{5024,5109},{5112,5117},{5121,5740},{5743,5759},{5761,5786},{5792,5866},{5870,5880},{5888,5907},
{5919,5939},{5952,5971},{5984,5996},{5998,6000},{6002,6003},{6016,6067},{6070,6088},{6103,6103},
{6108,6108},{6176,6264},{6272,6314},{6320,6389},{6400,6430},{6432,6443},{6448,6456},{6480,6509},
{6512,6516},{6528,6571},{6576,6601},{6656,6683},{6688,6750},{6753,6772},{6823,6823},{6847,6848},
{6860,6862},{6912,6963},{6965,6979},{6981,6988},{7040,7081},{7084,7087},{7098,7141},{7143,7153},
{7168,7222},{7245,7247},{7258,7293},{7296,7304},{7312,7354},{7357,7359},{7401,7404},{7406,7411},
{7413,7414},{7418,7418},{7424,7615},{7655,7668},{7680,7957},{7960,7965},{7968,8005},{8008,8013},
{8016,8023},{8025,8025},{8027,8027},{8029,8029},{8031,8061},{8064,8116},{8118,8124},{8126,8126},
{8130,8132},{8134,8140},{8144,8147},{8150,8155},{8160,8172},{8178,8180},{8182,8188},{8305,8305},
{8319,8319},{8336,8348},{8450,8450},{8455,8455},{8458,8467},{8469,8469},{8473,8477},{8484,8484},
{8486,8486},{8488,8488},{8490,8493},{8495,8505},{8508,8511},{8517,8521},{8526,8526},{8544,8584},
{9398,9449},{11264,11492},{11499,11502},{11506,11507},{11520,11557},{11559,11559},{11565,11565},{11568,11623},
{11631,11631},{11648,11670},{11680,11686},{11688,11694},{11696,11702},{11704,11710},{11712,11718},{11720,11726},
{11728,11734},{11736,11742},{11744,11775},{11823,11823},{12293,12295},{12321,12329},{12337,12341},{12344,12348},
{12353,12438},{12445,12447},{12449,12538},{12540,12543},{12549,12591},{12593,12686},{12704,12735},{12784,12799},
{13312,19903},{19968,42124},{42192,42237},{42240,42508},{42512,42527},{42538,42539},{42560,42606},{42612,42619},
{42623,42735},{42775,42783},{42786,42888},{42891,42954},{42960,42961},{42963,42963},{42965,42969},{42994,43013},
{43015,43047},{43072,43123},{43136,43203},{43205,43205},{43250,43255},{43259,43259},{43261,43263},{43274,43306},
{43312,43346},{43360,43388},{43392,43442},{43444,43455},{43471,43471},{43488,43503},{43514,43518},{43520,43574},
{43584,43597},{43616,43638},{43642,43710},{43712,43712},{43714,43714},{43739,43741},{43744,43759},{43762,43765},
{43777,43782},{43785,43790},{43793,43798},{43808,43814},{43816,43822},{43824,43866},{43868,43881},{43888,44010},
{44032,55203},{55216,55238},{55243,55291},{63744,64109},{64112,64217},{64256,64262},{64275,64279},{64285,64296},
{64298,64310},{64312,64316},{64318,64318},{64320,64321},{64323,64324},{64326,64433},{64467,64829},{64848,64911},
{64914,64967},{65008,65019},{65136,65140},{65142,65276},{65313,65338},{65345,65370},{65382,65470},{65474,65479},
{65482,65487},{65490,65495},{65498,65500},{65536,65547},{65549,65574},{65576,65594},{65596,65597},{65599,65613},
{65616,65629},{65664,65786},{65856,65908},{66176,66204},{66208,66256},{66304,66335},{66349,66378},{66384,66426},
{66432,66461},{66464,66499},{66504,66511},{66513,66517},{66560,66717},{66736,66771},{66776,66811},{66816,66855},
{66864,66915},{66928,66938},{66940,66954},{66956,66962},{66964,66965},{66967,66977},{66979,66993},{66995,67001},
{67003,67004},{67072,67382},{67392,67413},{67424,67431},{67456,67461},{67463,67504},{67506,67514},{67584,67589},
{67592,67592},{67594,67637},{67639,67640},{67644,67644},{67647,67669},{67680,67702},{67712,67742},{67808,67826},
{67828,67829},{67840,67861},{67872,67897},{67968,68023},{68030,68031},{68096,68099},{68101,68102},{68108,68115},
{68117,68119},{68121,68149},{68192,68220},{68224,68252},{68288,68295},{68297,68324},{68352,68405},{68416,68437},
{68448,68466},{68480,68497},{68608,68680},{68736,68786},{68800,68850},{68864,68903},{69248,69289},{69291,69292},
{69296,69297},{69376,69404},{69415,69415},{69424,69445},{69488,69505},{69552,69572},{69600,69622},{69632,69701},
{69745,69749},{69760,69816},{69826,69826},{69840,69864},{69888,69938},{69956,69959},{69968,70002},{70006,70006},
{70016,70079},{70081,70084},{70094,70095},{70106,70106},{70108,70108},{70144,70161},{70163,70196},{70199,70199},
{70206,70209},{70272,70278},{70280,70280},{70282,70285},{70287,70301},{70303,70312},{70320,70376},{70400,70403},
{70405,70412},{70415,70416},{70419,70440},{70442,70448},{70450,70451},{70453,70457},{70461,70468},{70471,70472},
{70475,70476},{70480,70480},{70487,70487},{70493,70499},{70656,70721},{70723,70725},{70727,70730},{70751,70753},
{70784,70849},{70852,70853},{70855,70855},{71040,71093},{71096,71102},{71128,71133},{71168,71230},{71232,71232},
{71236,71236},{71296,71349},{71352,71352},{71424,71450},{71453,71466},{71488,71494},{71680,71736},{71840,71903},
{71935,71942},{71945,71945},{71948,71955},{71957,71958},{71960,71989},{71991,71992},{71995,71996},{71999,72002},
{72096,72103},{72106,72151},{72154,72159},{72161,72161},{72163,72164},{72192,72242},{72245,72254},{72272,72343},
{72349,72349},{72368,72440},{72704,72712},{72714,72758},{72760,72766},{72768,72768},{72818,72847},{72850,72871},
{72873,72886},{72960,72966},{72968,72969},{72971,73014},{73018,73018},{73020,73021},{73023,73025},{73027,73027},
{73030,73031},{73056,73061},{73063,73064},{73066,73102},{73104,73105},{73107,73110},{73112,73112},{73440,73462},
{73472,73488},{73490,73530},{73534,73536},{73648,73648},{73728,74649},{74752,74862},{74880,75075},{77712,77808},
{77824,78895},{78913,78918},{82944,83526},{92160,92728},{92736,92766},{92784,92862},{92880,92909},{92928,92975},
{92992,92995},{93027,93047},{93053,93071},{93760,93823},{93952,94026},{94031,94087},{94095,94111},{94176,94177},
{94179,94179},{94192,94193},{94208,100343},{100352,101589},{101632,101640},{110576,110579},{110581,110587},{110589,110590},
{110592,110882},{110898,110898},{110928,110930},{110933,110933},{110948,110951},{110960,111355},{113664,113770},{113776,113788},
{113792,113800},{113808,113817},{113822,113822},{119808,119892},{119894,119964},{119966,119967},{119970,119970},{119973,119974},
{119977,119980},{119982,119993},{119995,119995},{119997,120003},{120005,120069},{120071,120074},{120077,120084},{120086,120092},
{120094,120121},{120123,120126},{120128,120132},{120134,120134},{120138,120144},{120146,120485},{120488,120512},{120514,120538},
{120540,120570},{120572,120596},{120598,120628},{120630,120654},{120656,120686},{120688,120712},{120714,120744},{120746,120770},
{120772,120779},{122624,122654},{122661,122666},{122880,122886},{122888,122904},{122907,122913},{122915,122916},{122918,122922},
{122928,122989},{123023,123023},{123136,123180},{123191,123197},{123214,123214},{123536,123565},{123584,123627},{124112,124139},
{124896,124902},{124904,124907},{124909,124910},{124912,124926},{124928,125124},{125184,125251},{125255,125255},{125259,125259},
{126464,126467},{126469,126495},{126497,126498},{126500,126500},{126503,126503},{126505,126514},{126516,126519},{126521,126521},
{126523,126523},{126530,126530},{126535,126535},{126537,126537},{126539,126539},{126541,126543},{126545,126546},{126548,126548},
{126551,126551},{126553,126553},{126555,126555},{126557,126557},{126559,126559},{126561,126562},{126564,126564},{126567,126570},
{126572,126578},{126580,126583},{126585,126588},{126590,126590},{126592,126601},{126603,126619},{126625,126627},{126629,126633},
{126635,126651},{127280,127305},{127312,127337},{127344,127369},{131072,173791},{173824,177977},{177984,178205},{178208,183969},
{183984,191456},{194560,195101},{196608,201546},{201552,205743}
};
static const int rx_alpha_ranges_n = (int)(sizeof(rx_alpha_ranges) / sizeof(rx_alpha_ranges[0]));

static int rx_alpha_hit(int ch) {
    int lo = 0;
    int hi = rx_alpha_ranges_n - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        if (ch < rx_alpha_ranges[mid][0]) {
            hi = mid - 1;
        } else if (ch > rx_alpha_ranges[mid][1]) {
            lo = mid + 1;
        } else {
            return 1;
        }
    }
    return 0;
}

static int rx_alpha_hit(int ch);

static int rx_uword(int ch) {
    if (rx_alpha_hit(ch) || ch == 0x200C || ch == 0x200D) {
        return 1;
    }
    int type = spacebound_character_get_type(ch);
    return type == 6 || type == 7 || type == 8 || type == 9 || type == 23;
}

static int rx_uspace(int ch) {
    if ((ch >= 0x09 && ch <= 0x0D) || ch == 0x85) {
        return 1;
    }
    int type = spacebound_character_get_type(ch);
    return type == 12 || type == 13 || type == 14;
}

static int rx_class_has(rx_node *n, int ch, int fold) {
    int hit = rx_in_range(n, ch);
    if (!hit && (n->b & 1) && spacebound_character_is_digit(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 2) && rx_uspace(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 4) && rx_uword(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 8) && !spacebound_character_is_digit(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 16) && !rx_uspace(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 32) && !rx_uword(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 64) && spacebound_character_is_letter(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 128) && spacebound_character_is_upper(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 256) && spacebound_character_is_lower(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 512) && spacebound_character_is_title(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 1024) && spacebound_character_is_digit(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 2048) && rx_alpha_hit(ch)) {
        hit = 1;
    }
    if (!hit && (n->b & 4096) && ch >= 0 && ch <= 0x7F) {
        hit = 1;
    }
    if (!hit && fold && !n->unicode && ch < 128) {
        hit = rx_in_range(n, rx_ascii_upper(ch)) || rx_in_range(n, rx_ascii_lower(ch));
    } else if (!hit && fold && n->unicode) {
        int up = spacebound_character_upper(ch);
        hit = rx_in_range(n, up) || rx_in_range(n, spacebound_character_lower(up));
    }
    return n->a ? !hit : hit;
}

static int rx_match_rep(rx_run *rx, rx_node *node, int at, int count);

static int rx_match_one(rx_run *rx, rx_node *node, int at, int *end) {
    if (++rx->steps > 2000000) {
        return 0;
    }
    switch (node->kind) {
    case RX_SEQ:
        *end = at;
        return 1;
    case RX_LIT: {
        if (at >= rx->n) {
            return 0;
        }
        int ch = rx->in[at];
        if (!rx_ci_eq(ch, node->a, node->fold, node->unicode)) {
            return 0;
        }
        *end = at + 1;
        return 1;
    }
    case RX_ANY:
        if (at >= rx->n) {
            return 0;
        }
        if (!node->dotall) {
            int ch = rx->in[at];
            int blocked = node->unix ? ch == '\n' : rx_line_term(ch);
            if (blocked) {
                return 0;
            }
        }
        *end = at + 1;
        return 1;
    case RX_CLASS:
        if (node->b) {
            int cp = 0;
            int width = 0;
            if (at >= rx->n) {
                return 0;
            }
            int hi = rx->in[at];
            if (hi >= 0xD800 && hi <= 0xDBFF && at + 1 < rx->n
                && rx->in[at + 1] >= 0xDC00 && rx->in[at + 1] <= 0xDFFF) {
                cp = 0x10000 + ((hi - 0xD800) << 10) + (rx->in[at + 1] - 0xDC00);
                width = 2;
            } else {
                cp = hi;
                width = 1;
            }
            if (!rx_class_has(node, cp, node->fold)) {
                return 0;
            }
            *end = at + width;
            return 1;
        }
        if (at >= rx->n || !rx_class_has(node, rx->in[at], node->fold)) {
            return 0;
        }
        *end = at + 1;
        return 1;
    case RX_BOL:
        if (at != 0 && !(node->multi && at < rx->n && rx_after_term(rx->in, rx->n, at, node->unix))) {
            return 0;
        }
        *end = at;
        return 1;
    case RX_EOL:
        if (node->a == 1) {
            if (at != rx->n) {
                return 0;
            }
        } else if (node->multi) {
            int mid_crlf = !node->unix && at > 0 && at < rx->n && rx->in[at - 1] == '\r' && rx->in[at] == '\n';
            if (at != rx->n && (mid_crlf || rx_term_len_at(rx->in, rx->n, at, node->unix) == 0)) {
                return 0;
            }
        } else {
            int tail = rx_term_len_at(rx->in, rx->n, at, node->unix);
            int before_final = tail > 0 && at + tail == rx->n;
            if (!(at > 0 && !node->unix && at < rx->n && rx->in[at - 1] == '\r' && rx->in[at] == '\n')) {
                if (at != rx->n && !before_final) {
                    return 0;
                }
            } else {
                return 0;
            }
        }
        *end = at;
        return 1;
    case RX_ZEND: {
        int tail = rx_term_len_at(rx->in, rx->n, at, node->unix);
        int before_final = tail > 0 && at + tail == rx->n;
        int mid_crlf = !node->unix && at > 0 && at < rx->n && rx->in[at - 1] == '\r' && rx->in[at] == '\n';
        if (mid_crlf || (at != rx->n && !before_final)) {
            return 0;
        }
        *end = at;
        return 1;
    }
    case RX_G:
        if (at != rx->anchor) {
            return 0;
        }
        *end = at;
        return 1;
    case RX_PROP: {
        if (at >= rx->n) {
            return 0;
        }
        int cp = rx->in[at];
        int width = 1;
        if (cp >= 0xD800 && cp <= 0xDBFF && at + 1 < rx->n
            && rx->in[at + 1] >= 0xDC00 && rx->in[at + 1] <= 0xDFFF) {
            cp = 0x10000 + ((cp - 0xD800) << 10) + (rx->in[at + 1] - 0xDC00);
            width = 2;
        }
        int hit = 0;
        if (node->a == 1) hit = spacebound_character_is_letter(cp);
        else if (node->a == 2) hit = spacebound_character_is_upper(cp);
        else if (node->a == 3) hit = spacebound_character_is_lower(cp);
        else if (node->a == 4) hit = spacebound_character_is_title(cp);
        else if (node->a == 5) hit = spacebound_character_is_digit(cp);
        else if (node->a == 6) hit = rx_alpha_hit(cp);
        else if (node->a == 7) hit = cp >= 0 && cp <= 0x7F;
        if (node->b) {
            hit = !hit;
        }
        if (!hit) {
            return 0;
        }
        *end = at + width;
        return 1;
    }
    case RX_LINEEND:
        if (at >= rx->n) {
            return 0;
        }
        if (rx->in[at] == '\r') {
            *end = at + 1 < rx->n && rx->in[at + 1] == '\n' ? at + 2 : at + 1;
            return 1;
        }
        if (rx->in[at] == '\n' || rx->in[at] == 0x0B || rx->in[at] == '\f'
            || rx->in[at] == 0x85 || rx->in[at] == 0x2028 || rx->in[at] == 0x2029) {
            *end = at + 1;
            return 1;
        }
        return 0;
    case RX_WB:
    case RX_NWB: {
        int left_ch = at > 0 ? rx->in[at - 1] : -1;
        int right_ch = at < rx->n ? rx->in[at] : -1;
        if (node->uchar) {
            if (at > 0 && rx->in[at - 1] >= 0xDC00 && rx->in[at - 1] <= 0xDFFF && at >= 2
                && rx->in[at - 2] >= 0xD800 && rx->in[at - 2] <= 0xDBFF) {
                left_ch = 0x10000 + ((rx->in[at - 2] - 0xD800) << 10) + (rx->in[at - 1] - 0xDC00);
            }
            if (at < rx->n && rx->in[at] >= 0xD800 && rx->in[at] <= 0xDBFF && at + 1 < rx->n
                && rx->in[at + 1] >= 0xDC00 && rx->in[at + 1] <= 0xDFFF) {
                right_ch = 0x10000 + ((rx->in[at] - 0xD800) << 10) + (rx->in[at + 1] - 0xDC00);
            }
        }
        int left = left_ch >= 0 && (node->uchar ? rx_uword(left_ch) : rx_word(left_ch));
        int right = right_ch >= 0 && (node->uchar ? rx_uword(right_ch) : rx_word(right_ch));
        int boundary = left != right;
        if (node->kind == RX_NWB) {
            boundary = !boundary;
        }
        if (!boundary) {
            return 0;
        }
        *end = at;
        return 1;
    }
    case RX_GROUP: {
        int save_s = node->a > 0 && node->a < RX_NGROUP ? rx->gs[node->a] : -1;
        int save_e = node->a > 0 && node->a < RX_NGROUP ? rx->ge[node->a] : -1;
        if (node->a > 0 && node->a < RX_NGROUP) {
            rx->gs[node->a] = at;
        }
        int end_inner = rx_match(rx, node->x, at);
        if (end_inner < 0) {
            if (node->a > 0 && node->a < RX_NGROUP) {
                rx->gs[node->a] = save_s;
                rx->ge[node->a] = save_e;
            }
            return 0;
        }
        if (node->a > 0 && node->a < RX_NGROUP) {
            rx->ge[node->a] = end_inner;
        }
        *end = end_inner;
        return 1;
    }
    case RX_BACK: {
        int g = node->a;
        if (g <= 0 || g >= RX_NGROUP || rx->gs[g] < 0) {
            return 0;
        }
        int len = rx->ge[g] - rx->gs[g];
        if (at + len > rx->n) {
            return 0;
        }
        for (int i = 0; i < len; i++) {
            if (!rx_ci_eq(rx->in[at + i], rx->in[rx->gs[g] + i], node->fold, node->unicode)) {
                return 0;
            }
        }
        *end = at + len;
        return 1;
    }
    case RX_LOOK:
    case RX_NLOOK: {
        int end_inner = rx_match(rx, node->x, at);
        int ok = end_inner >= 0;
        if (node->kind == RX_NLOOK) {
            ok = !ok;
        }
        if (!ok) {
            return 0;
        }
        *end = at;
        return 1;
    }
    case RX_BEHIND:
    case RX_NBEHIND: {
        // Fixed-width lookbehind is not measured; try every start that can reach `at`.
        int ok = 0;
        for (int s = at; s >= 0; s--) {
            int end_inner = rx_match(rx, node->x, s);
            if (end_inner == at) {
                ok = 1;
                break;
            }
        }
        if (node->kind == RX_NBEHIND) {
            ok = !ok;
        }
        if (!ok) {
            return 0;
        }
        *end = at;
        return 1;
    }
    case RX_REP: {
        int end_rep = rx_match_rep(rx, node, at, 0);
        if (end_rep < 0) {
            return 0;
        }
        *end = end_rep;
        return 1;
    }
    case RX_ALT: {
        rx_node *branch = node;
        while (branch) {
            rx_node *body = branch->kind == RX_ALT ? branch->x : branch;
            int end_alt = rx_match(rx, body, at);
            if (end_alt >= 0) {
                *end = end_alt;
                return 1;
            }
            branch = branch->kind == RX_ALT ? branch->y : NULL;
        }
        return 0;
    }
    default:
        return 0;
    }
}

static int rx_match(rx_run *rx, rx_node *node, int at) {
    if (!node) {
        return at;
    }
    if (node->kind == RX_ALT) {
        // A branch that matches is not final until the rest of the pattern
        // matches, so a failed continuation tries the next alternative.
        rx_node *branch = node;
        while (branch) {
            rx_node *body = branch->kind == RX_ALT ? branch->x : branch;
            int save_s[RX_NGROUP];
            int save_e[RX_NGROUP];
            memcpy(save_s, rx->gs, sizeof(save_s));
            memcpy(save_e, rx->ge, sizeof(save_e));
            int end_alt = rx_match(rx, body, at);
            if (end_alt >= 0) {
                int rest = rx_match(rx, node->next, end_alt);
                if (rest >= 0) {
                    return rest;
                }
            }
            memcpy(rx->gs, save_s, sizeof(save_s));
            memcpy(rx->ge, save_e, sizeof(save_e));
            branch = branch->kind == RX_ALT ? branch->y : NULL;
        }
        return -1;
    }
    if (node->kind == RX_REP) {
        // The repetition owns backtracking into the rest of this sequence.
        return rx_match_rep(rx, node, at, 0);
    }
    int end = 0;
    if (!rx_match_one(rx, node, at, &end)) {
        return -1;
    }
    return rx_match(rx, node->next, end);
}

static int rx_match_rep(rx_run *rx, rx_node *node, int at, int count) {
    int max = node->b < 0 ? 100000 : node->b;
    if (node->c == 0) {
        // Reluctant: prefer fewer repetitions, but still satisfy the minimum.
        if (count >= node->a) {
            int rest = rx_match(rx, node->next, at);
            if (rest >= 0) {
                return rest;
            }
        }
        if (count >= max) {
            return -1;
        }
        int end = 0;
        if (!rx_match_one(rx, node->x, at, &end)) {
            return -1;
        }
        if (end == at) {
            if (count + 1 < node->a) {
                return -1;
            }
            return rx_match(rx, node->next, at);
        }
        return rx_match_rep(rx, node, end, count + 1);
    }
    // Greedy, including possessive: take as many as possible, then back off.
    int ends[512];
    int nend = 0;
    int pos = at;
    ends[nend++] = pos;
    while (nend - 1 < max && nend < 511) {
        int end = 0;
        if (!rx_match_one(rx, node->x, pos, &end)) {
            break;
        }
        if (end == pos) {
            if (nend - 1 < max) {
                ends[nend++] = pos;
            }
            break;
        }
        pos = end;
        ends[nend++] = pos;
    }
    int taken = nend - 1;
    if (node->c == 2) {
        if (taken < node->a) {
            return -1;
        }
        return rx_match(rx, node->next, ends[taken]);
    }
    for (int k = taken; k >= node->a; k--) {
        int rest = rx_match(rx, node->next, ends[k]);
        if (rest >= 0) {
            return rest;
        }
    }
    return -1;
}

static void throw_pattern_syntax(const char *desc, int index, string_t *pattern, int unmatched) {
    char buf[512];
    (void)unmatched;
    int n = pattern && pattern->len > 200 ? 200 : (pattern ? pattern->len : 0);
    const char *text = pattern ? pattern->data : "";
    if (index >= 0 && index < n) {
        snprintf(buf, sizeof(buf), "%s near index %d\n%.*s\n%*s^", desc, index, n, text, index, "");
    } else if (index >= 0) {
        snprintf(buf, sizeof(buf), "%s near index %d\n%.*s", desc, index, n, text);
    } else {
        snprintf(buf, sizeof(buf), "%s\n%.*s", desc, n, text);
    }
    spacebound_throw_builtin("java/util/regex/PatternSyntaxException", buf);
}

static int pattern_needs_regex(const uint16_t *p, int n) {
    if (n == 1 && !regex_meta(p[0]) && p[0] != '}') {
        return 0;
    }
    if (n == 2 && p[0] == '\\') {
        int ch = p[1];
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z'))) {
            return 0;
        }
    }
    return 1;
}

static int regex_literal_unit(const uint16_t *p, int n, int *unit) {
    if (n == 1) {
        *unit = p[0];
        return 1;
    }
    if (n == 2 && p[0] == '\\') {
        *unit = p[1];
        return 1;
    }
    return 0;
}

static void rx_set_flags(rx_parse *ps, int flags);

static void *string_split(void *sv, void *regex, int flags, int limit) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!regex) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"regex\" is null");
        return NULL;
    }
    string_t *s = sv;
    string_t *r = regex;
    int sn = 0;
    int rn = 0;
    uint16_t *su = utf16_units(s->data, s->len, &sn);
    uint16_t *ru = utf16_units(r->data, r->len, &rn);
    void **parts = NULL;
    int count = 0;
    int cap = 0;
    int index = 0;
    int limited = limit > 0;

    #define SPLIT_ADD(part) do { \
        if (count == cap) { \
            int next = cap ? cap * 2 : 8; \
            parts = grow_refs(parts, (size_t)count, (size_t)next); \
            cap = next; \
        } \
        parts[count++] = (part); \
    } while (0)

    int one = 0;
    if (!flags && !pattern_needs_regex(ru, rn) && regex_literal_unit(ru, rn, &one)) {
        int off = 0;
        int match_count = 0;
        for (int i = 0; i < sn; i++) {
            if (su[i] != one) {
                continue;
            }
            if (!limited || match_count < limit - 1) {
                SPLIT_ADD(string_slice_units(s, off, i));
                off = i + 1;
                match_count++;
            } else {
                SPLIT_ADD(string_slice_units(s, off, sn));
                off = sn;
                match_count++;
                break;
            }
        }
        if (off == 0) {
            free(su);
            free(ru);
            void *array = spacebound_new_objarray(&spacebound_String_class, 1);
            ((void **)ARRAY_DATA(array))[0] = s;
            return array;
        }
        if (!limited || match_count < limit) {
            SPLIT_ADD(string_slice_units(s, off, sn));
        }
    } else {
        rx_parse ps;
        memset(&ps, 0, sizeof(ps));
        ps.p = ru;
        ps.n = rn;
        rx_set_flags(&ps, flags);
        rx_node *root = rx_parse_alt(&ps, 0);
        if (!ps.failed && ps.i != ps.n) {
            rx_fail(&ps, "Unexpected internal error", ps.i);
        }
        if (ps.failed) {
            int unmatched = strcmp(ps.err, "Unmatched closing ')'") == 0;
            throw_pattern_syntax(ps.err, ps.err_at, r, unmatched);
            rx_free(root);
            free(su);
            free(ru);
            return NULL;
        }
        rx_run run;
        memset(&run, 0, sizeof(run));
        run.in = su;
        run.n = sn;
        run.fold = ps.fold;
        for (int g = 0; g < RX_NGROUP; g++) {
            run.gs[g] = -1;
            run.ge[g] = -1;
        }
        int last = 0;
        int first = -1;
        int match_count = 0;
        int search = 0;
        int found_any = 0;
        while (search <= sn) {
            int next = last;
            if (found_any && next == first) {
                next++;
            }
            if (next > sn) {
                break;
            }
            int hit = -1;
            int end = -1;
            run.anchor = next;
            for (int at = next; at <= sn; at++) {
                run.steps = 0;
                int matched = rx_match(&run, root, at);
                if (matched >= 0) {
                    hit = at;
                    end = matched;
                    break;
                }
            }
            if (hit < 0) {
                break;
            }
            found_any = 1;
            first = hit;
            last = end;
            if (!limited || match_count < limit - 1) {
                if (index == 0 && index == hit && hit == end) {
                    continue;
                }
                SPLIT_ADD(string_slice_units(s, index, hit));
                index = end;
                match_count++;
            } else if (match_count == limit - 1) {
                SPLIT_ADD(string_slice_units(s, index, sn));
                index = end;
                match_count++;
            }
            search = last;
        }
        rx_free(root);
        if (index == 0) {
            free(su);
            free(ru);
            void *array = spacebound_new_objarray(&spacebound_String_class, 1);
            ((void **)ARRAY_DATA(array))[0] = s;
            return array;
        }
        if (!limited || match_count < limit) {
            SPLIT_ADD(string_slice_units(s, index, sn));
        }
    }
    if (limit == 0) {
        while (count > 0) {
            string_t *tail = parts[count - 1];
            if (string_unit_len(tail) != 0) {
                break;
            }
            count--;
        }
    }
    void *array = spacebound_new_objarray(&spacebound_String_class, count);
    void **slots = (void **)ARRAY_DATA(array);
    for (int i = 0; i < count; i++) {
        slots[i] = parts[i];
    }
    free(su);
    free(ru);
    #undef SPLIT_ADD
    return array;
}

void *spacebound_string_split(void *sv, void *regex, int limit) {
    return string_split(sv, regex, 0, limit);
}

void *spacebound_string_get_bytes(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = sv;
    void *array = spacebound_new_primitive_array('B', s->len);
    if (!array || spacebound_pending) {
        return NULL;
    }
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    for (int i = 0; i < s->len; i++) {
        slots[i] = (signed char)s->data[i];
    }
    return array;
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
    if (toffset < 0 || ooffset < 0 || len < 0 || toffset > string_unit_len(s) - len
        || ooffset > string_unit_len(o) - len) {
        return 0;
    }
    for (int i = 0; i < len; i++) {
        if (string_unit_at_s(s, toffset + i) != string_unit_at_s(o, ooffset + i)) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_string_strip_leading(void *sv) {
    string_t *s = sv;
    int n = string_unit_len(s);
    int begin = 0;
    while (begin < n && unit_is_strip(string_unit_at_s(s, begin))) {
        begin++;
    }
    return begin == 0 ? sv : string_slice_units(s, begin, n);
}

void *spacebound_string_strip_trailing(void *sv) {
    string_t *s = sv;
    int n = string_unit_len(s);
    int end = n;
    while (end > 0 && unit_is_strip(string_unit_at_s(s, end - 1))) {
        end--;
    }
    return end == n ? sv : string_slice_units(s, 0, end);
}

int spacebound_string_code_point_at(void *sv, int index) {
    string_t *s = sv;
    int n = string_unit_len(s);
    if (index < 0 || index >= n) {
        throw_string_index(index, n);
        return 0;
    }
    int ch = string_unit_at_s(s, index);
    if (ch >= 0xD800 && ch <= 0xDBFF && index + 1 < n) {
        int lo = string_unit_at_s(s, index + 1);
        if (lo >= 0xDC00 && lo <= 0xDFFF) {
            return 0x10000 + ((ch - 0xD800) << 10) + (lo - 0xDC00);
        }
    }
    return ch;
}

void *spacebound_string_join_seq(void *delim, void *parts) {
    if (!delim || !parts) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    array_header_t *header = parts;
    void **slots = (void **)ARRAY_DATA(parts);
    string_t *d = delim;
    spacebound_class_t *dm = *(spacebound_class_t **)delim;
    if (dm != &spacebound_String_class) {
        d = spacebound_default_tostring(delim);
    }
    int total = 0;
    for (int i = 0; i < header->length; i++) {
        void *part = slots[i];
        string_t *text = part ? (spacebound_default_tostring(part)) : spacebound_string_null();
        total += text->len;
        if (i + 1 < header->length) {
            total += d->len;
        }
    }
    string_t *out = string_alloc(total);
    int w = 0;
    for (int i = 0; i < header->length; i++) {
        void *part = slots[i];
        string_t *text = part ? spacebound_default_tostring(part) : spacebound_string_null();
        memcpy(out->data + w, text->data, (size_t)text->len);
        w += text->len;
        if (i + 1 < header->length) {
            memcpy(out->data + w, d->data, (size_t)d->len);
            w += d->len;
        }
    }
    out->data[w] = '\0';
    return out;
}

void *spacebound_sb_substring(void *v, int begin, int end) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    sb_t *sb = v;
    if (begin < 0 || end > sb->units || begin > end) {
        char buf[96];
        snprintf(buf, sizeof(buf), "begin %d, end %d, length %d", begin, end, sb->units);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
        return NULL;
    }
    int n = 0;
    uint16_t *u = utf16_units(sb->buf, sb->len, &n);
    string_t *out = string_from_units(u + begin, end - begin);
    free(u);
    return out;
}

int spacebound_sb_indexof(void *v, void *part) {
    if (!v || !part) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    void *text = spacebound_sb_tostring(v);
    return spacebound_string_indexof_str(text, part, 0);
}

void spacebound_sb_delete(void *v, int begin, int end) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    sb_t *sb = v;
    if (begin < 0 || begin > sb->units) {
        throw_string_index(begin, sb->units);
        return;
    }
    if (end > sb->units) {
        end = sb->units;
    }
    if (begin >= end) {
        return;
    }
    int n = 0;
    uint16_t *u = utf16_units(sb->buf, sb->len, &n);
    memmove(u + begin, u + end, sizeof(uint16_t) * (size_t)(n - end));
    sb_set_units(sb, u, n - (end - begin));
    free(u);
}

void spacebound_sb_replace(void *v, int begin, int end, void *text) {
    spacebound_sb_delete(v, begin, end);
    if (spacebound_pending) {
        return;
    }
    spacebound_sb_insert_string(v, begin, text);
}

void spacebound_sb_insert_int(void *v, int offset, int value) {
    void *text = spacebound_string_valueof_int(value);
    spacebound_sb_insert_string(v, offset, text);
}

int spacebound_sb_capacity(void *v) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    sb_t *sb = v;
    return sb->ccap;
}

long long spacebound_math_unary(unsigned long long bits, int op) {
    double a = bits_d(bits);
    double r = a;
    switch (op) {
    case 1: r = sin(a); break;
    case 2: r = cos(a); break;
    case 3: r = tan(a); break;
    case 4: r = log10(a); break;
    case 5: r = exp(a); break;
    case 6: r = cbrt(a); break;
    case 7: r = a > 0 ? 1.0 : (a < 0 ? -1.0 : a); break;
    case 8: r = a * 3.14159265358979323846 / 180.0; break;
    case 9: r = a * 180.0 / 3.14159265358979323846; break;
    case 10: r = asin(a); break;
    case 11: r = acos(a); break;
    case 12: r = atan(a); break;
    case 13: r = sinh(a); break;
    case 14: r = cosh(a); break;
    case 15: r = tanh(a); break;
    default: break;
    }
    return (long long)d_bits(r);
}

long long spacebound_math_binary(unsigned long long ab, unsigned long long bb, int op) {
    double a = bits_d(ab);
    double b = bits_d(bb);
    double r = op == 1 ? hypot(a, b) : atan2(a, b);
    return (long long)d_bits(r);
}

int spacebound_math_round_f(unsigned bits) {
    float a;
    memcpy(&a, &bits, sizeof(a));
    if (a != a) {
        return 0;
    }
    if (a >= 2147483647.0f) {
        return 2147483647;
    }
    if (a <= -2147483648.0f) {
        return -2147483647 - 1;
    }
    return (int)floorf(a + 0.5f);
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
            tn = snprintf(tmp, sizeof(tmp), "%d", ((int32_t *)ARRAY_DATA(array))[i]);
        } else if (strcmp(name, "[J") == 0) {
            tn = snprintf(tmp, sizeof(tmp), "%lld", (long long)((int64_t *)ARRAY_DATA(array))[i]);
        } else if (strcmp(name, "[Z") == 0) {
            const char *t = ((int32_t *)ARRAY_DATA(array))[i] ? "true" : "false";
            append_bytes(&buf, &len, &cap, t, (int)strlen(t));
            continue;
        } else if (strcmp(name, "[B") == 0 || strcmp(name, "[S") == 0) {
            tn = snprintf(tmp, sizeof(tmp), "%d", ((int32_t *)ARRAY_DATA(array))[i]);
        } else if (strcmp(name, "[C") == 0) {
            char ch[4];
            int cn = encode_code_point((uint32_t)((int32_t *)ARRAY_DATA(array))[i] & 0xffffu, ch);
            append_bytes(&buf, &len, &cap, ch, cn);
            continue;
        } else if (strcmp(name, "[F") == 0) {
            unsigned bits = (unsigned)((int32_t *)ARRAY_DATA(array))[i];
            float value;
            memcpy(&value, &bits, sizeof(value));
            format_fp(tmp, sizeof(tmp), (double)value, 1);
            tn = (int)strlen(tmp);
        } else if (strcmp(name, "[D") == 0) {
            unsigned long long bits = ((unsigned long long *)ARRAY_DATA(array))[i];
            double value;
            memcpy(&value, &bits, sizeof(value));
            format_fp(tmp, sizeof(tmp), value, 0);
            tn = (int)strlen(tmp);
        } else if (name[0] == '[' && name[1] == 'L') {
            void *elt = ((void **)ARRAY_DATA(array))[i];
            string_t *text = elt ? spacebound_default_tostring(elt) : spacebound_string_null();
            append_bytes(&buf, &len, &cap, text->data, text->len);
            continue;
        } else {
            tn = snprintf(tmp, sizeof(tmp), "?");
        }
        append_bytes(&buf, &len, &cap, tmp, tn);
    }
    append_bytes(&buf, &len, &cap, "]", 1);
    void *out = spacebound_new_string(buf, len);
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
        int width = (name[1] == 'J' || name[1] == 'D') ? 8 : 4;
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
        int width = (name[1] == 'J' || name[1] == 'D') ? 8 : 4;
        int n = header->length < length ? header->length : length;
        memcpy(ARRAY_DATA(out), ARRAY_DATA(array), (size_t)width * (size_t)n);
    } else {
        // Element class is recovered from the array class name.
        out = spacebound_new_objarray(&spacebound_Object_class, length);
        ((array_header_t *)out)->cls = header->cls;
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
    int end = s->len;
    while (begin < end && (unsigned char)s->data[begin] <= 0x20) {
        begin++;
    }
    while (end > begin && (unsigned char)s->data[end - 1] <= 0x20) {
        end--;
    }
    const char *p = s->data + begin;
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

int spacebound_integer_bitcount(int v) {
    return __builtin_popcount((unsigned)v);
}

static const int sb_digit_ranges[][2] = {
{48,57},{1632,1641},{1776,1785},{1984,1993},{2406,2415},{2534,2543},{2662,2671},{2790,2799},
{2918,2927},{3046,3055},{3174,3183},{3302,3311},{3430,3439},{3558,3567},{3664,3673},{3792,3801},
{3872,3881},{4160,4169},{4240,4249},{6112,6121},{6160,6169},{6470,6479},{6608,6617},{6784,6793},
{6800,6809},{6992,7001},{7088,7097},{7232,7241},{7248,7257},{42528,42537},{43216,43225},{43264,43273},
{43472,43481},{43504,43513},{43600,43609},{44016,44025},{65296,65305},{66720,66729},{68912,68921},{69734,69743},
{69872,69881},{69942,69951},{70096,70105},{70384,70393},{70736,70745},{70864,70873},{71248,71257},{71360,71369},
{71472,71481},{71904,71913},{72016,72025},{72784,72793},{73040,73049},{73120,73129},{73552,73561},{92768,92777},
{92864,92873},{93008,93017},{120782,120831},{123200,123209},{123632,123641},{124144,124153},{125264,125273},{130032,130041},

};
static const int sb_digit_ranges_n = (int)(sizeof(sb_digit_ranges)/sizeof(sb_digit_ranges[0]));
static const int sb_letter_ranges[][2] = {
{65,90},{97,122},{170,170},{181,181},{186,186},{192,214},{216,246},{248,705},
{710,721},{736,740},{748,748},{750,750},{880,884},{886,887},{890,893},{895,895},
{902,902},{904,906},{908,908},{910,929},{931,1013},{1015,1153},{1162,1327},{1329,1366},
{1369,1369},{1376,1416},{1488,1514},{1519,1522},{1568,1610},{1646,1647},{1649,1747},{1749,1749},
{1765,1766},{1774,1775},{1786,1788},{1791,1791},{1808,1808},{1810,1839},{1869,1957},{1969,1969},
{1994,2026},{2036,2037},{2042,2042},{2048,2069},{2074,2074},{2084,2084},{2088,2088},{2112,2136},
{2144,2154},{2160,2183},{2185,2190},{2208,2249},{2308,2361},{2365,2365},{2384,2384},{2392,2401},
{2417,2432},{2437,2444},{2447,2448},{2451,2472},{2474,2480},{2482,2482},{2486,2489},{2493,2493},
{2510,2510},{2524,2525},{2527,2529},{2544,2545},{2556,2556},{2565,2570},{2575,2576},{2579,2600},
{2602,2608},{2610,2611},{2613,2614},{2616,2617},{2649,2652},{2654,2654},{2674,2676},{2693,2701},
{2703,2705},{2707,2728},{2730,2736},{2738,2739},{2741,2745},{2749,2749},{2768,2768},{2784,2785},
{2809,2809},{2821,2828},{2831,2832},{2835,2856},{2858,2864},{2866,2867},{2869,2873},{2877,2877},
{2908,2909},{2911,2913},{2929,2929},{2947,2947},{2949,2954},{2958,2960},{2962,2965},{2969,2970},
{2972,2972},{2974,2975},{2979,2980},{2984,2986},{2990,3001},{3024,3024},{3077,3084},{3086,3088},
{3090,3112},{3114,3129},{3133,3133},{3160,3162},{3165,3165},{3168,3169},{3200,3200},{3205,3212},
{3214,3216},{3218,3240},{3242,3251},{3253,3257},{3261,3261},{3293,3294},{3296,3297},{3313,3314},
{3332,3340},{3342,3344},{3346,3386},{3389,3389},{3406,3406},{3412,3414},{3423,3425},{3450,3455},
{3461,3478},{3482,3505},{3507,3515},{3517,3517},{3520,3526},{3585,3632},{3634,3635},{3648,3654},
{3713,3714},{3716,3716},{3718,3722},{3724,3747},{3749,3749},{3751,3760},{3762,3763},{3773,3773},
{3776,3780},{3782,3782},{3804,3807},{3840,3840},{3904,3911},{3913,3948},{3976,3980},{4096,4138},
{4159,4159},{4176,4181},{4186,4189},{4193,4193},{4197,4198},{4206,4208},{4213,4225},{4238,4238},
{4256,4293},{4295,4295},{4301,4301},{4304,4346},{4348,4680},{4682,4685},{4688,4694},{4696,4696},
{4698,4701},{4704,4744},{4746,4749},{4752,4784},{4786,4789},{4792,4798},{4800,4800},{4802,4805},
{4808,4822},{4824,4880},{4882,4885},{4888,4954},{4992,5007},{5024,5109},{5112,5117},{5121,5740},
{5743,5759},{5761,5786},{5792,5866},{5873,5880},{5888,5905},{5919,5937},{5952,5969},{5984,5996},
{5998,6000},{6016,6067},{6103,6103},{6108,6108},{6176,6264},{6272,6276},{6279,6312},{6314,6314},
{6320,6389},{6400,6430},{6480,6509},{6512,6516},{6528,6571},{6576,6601},{6656,6678},{6688,6740},
{6823,6823},{6917,6963},{6981,6988},{7043,7072},{7086,7087},{7098,7141},{7168,7203},{7245,7247},
{7258,7293},{7296,7304},{7312,7354},{7357,7359},{7401,7404},{7406,7411},{7413,7414},{7418,7418},
{7424,7615},{7680,7957},{7960,7965},{7968,8005},{8008,8013},{8016,8023},{8025,8025},{8027,8027},
{8029,8029},{8031,8061},{8064,8116},{8118,8124},{8126,8126},{8130,8132},{8134,8140},{8144,8147},
{8150,8155},{8160,8172},{8178,8180},{8182,8188},{8305,8305},{8319,8319},{8336,8348},{8450,8450},
{8455,8455},{8458,8467},{8469,8469},{8473,8477},{8484,8484},{8486,8486},{8488,8488},{8490,8493},
{8495,8505},{8508,8511},{8517,8521},{8526,8526},{8579,8580},{11264,11492},{11499,11502},{11506,11507},
{11520,11557},{11559,11559},{11565,11565},{11568,11623},{11631,11631},{11648,11670},{11680,11686},{11688,11694},
{11696,11702},{11704,11710},{11712,11718},{11720,11726},{11728,11734},{11736,11742},{11823,11823},{12293,12294},
{12337,12341},{12347,12348},{12353,12438},{12445,12447},{12449,12538},{12540,12543},{12549,12591},{12593,12686},
{12704,12735},{12784,12799},{13312,19903},{19968,42124},{42192,42237},{42240,42508},{42512,42527},{42538,42539},
{42560,42606},{42623,42653},{42656,42725},{42775,42783},{42786,42888},{42891,42954},{42960,42961},{42963,42963},
{42965,42969},{42994,43009},{43011,43013},{43015,43018},{43020,43042},{43072,43123},{43138,43187},{43250,43255},
{43259,43259},{43261,43262},{43274,43301},{43312,43334},{43360,43388},{43396,43442},{43471,43471},{43488,43492},
{43494,43503},{43514,43518},{43520,43560},{43584,43586},{43588,43595},{43616,43638},{43642,43642},{43646,43695},
{43697,43697},{43701,43702},{43705,43709},{43712,43712},{43714,43714},{43739,43741},{43744,43754},{43762,43764},
{43777,43782},{43785,43790},{43793,43798},{43808,43814},{43816,43822},{43824,43866},{43868,43881},{43888,44002},
{44032,55203},{55216,55238},{55243,55291},{63744,64109},{64112,64217},{64256,64262},{64275,64279},{64285,64285},
{64287,64296},{64298,64310},{64312,64316},{64318,64318},{64320,64321},{64323,64324},{64326,64433},{64467,64829},
{64848,64911},{64914,64967},{65008,65019},{65136,65140},{65142,65276},{65313,65338},{65345,65370},{65382,65470},
{65474,65479},{65482,65487},{65490,65495},{65498,65500},{65536,65547},{65549,65574},{65576,65594},{65596,65597},
{65599,65613},{65616,65629},{65664,65786},{66176,66204},{66208,66256},{66304,66335},{66349,66368},{66370,66377},
{66384,66421},{66432,66461},{66464,66499},{66504,66511},{66560,66717},{66736,66771},{66776,66811},{66816,66855},
{66864,66915},{66928,66938},{66940,66954},{66956,66962},{66964,66965},{66967,66977},{66979,66993},{66995,67001},
{67003,67004},{67072,67382},{67392,67413},{67424,67431},{67456,67461},{67463,67504},{67506,67514},{67584,67589},
{67592,67592},{67594,67637},{67639,67640},{67644,67644},{67647,67669},{67680,67702},{67712,67742},{67808,67826},
{67828,67829},{67840,67861},{67872,67897},{67968,68023},{68030,68031},{68096,68096},{68112,68115},{68117,68119},
{68121,68149},{68192,68220},{68224,68252},{68288,68295},{68297,68324},{68352,68405},{68416,68437},{68448,68466},
{68480,68497},{68608,68680},{68736,68786},{68800,68850},{68864,68899},{69248,69289},{69296,69297},{69376,69404},
{69415,69415},{69424,69445},{69488,69505},{69552,69572},{69600,69622},{69635,69687},{69745,69746},{69749,69749},
{69763,69807},{69840,69864},{69891,69926},{69956,69956},{69959,69959},{69968,70002},{70006,70006},{70019,70066},
{70081,70084},{70106,70106},{70108,70108},{70144,70161},{70163,70187},{70207,70208},{70272,70278},{70280,70280},
{70282,70285},{70287,70301},{70303,70312},{70320,70366},{70405,70412},{70415,70416},{70419,70440},{70442,70448},
{70450,70451},{70453,70457},{70461,70461},{70480,70480},{70493,70497},{70656,70708},{70727,70730},{70751,70753},
{70784,70831},{70852,70853},{70855,70855},{71040,71086},{71128,71131},{71168,71215},{71236,71236},{71296,71338},
{71352,71352},{71424,71450},{71488,71494},{71680,71723},{71840,71903},{71935,71942},{71945,71945},{71948,71955},
{71957,71958},{71960,71983},{71999,71999},{72001,72001},{72096,72103},{72106,72144},{72161,72161},{72163,72163},
{72192,72192},{72203,72242},{72250,72250},{72272,72272},{72284,72329},{72349,72349},{72368,72440},{72704,72712},
{72714,72750},{72768,72768},{72818,72847},{72960,72966},{72968,72969},{72971,73008},{73030,73030},{73056,73061},
{73063,73064},{73066,73097},{73112,73112},{73440,73458},{73474,73474},{73476,73488},{73490,73523},{73648,73648},
{73728,74649},{74880,75075},{77712,77808},{77824,78895},{78913,78918},{82944,83526},{92160,92728},{92736,92766},
{92784,92862},{92880,92909},{92928,92975},{92992,92995},{93027,93047},{93053,93071},{93760,93823},{93952,94026},
{94032,94032},{94099,94111},{94176,94177},{94179,94179},{94208,100343},{100352,101589},{101632,101640},{110576,110579},
{110581,110587},{110589,110590},{110592,110882},{110898,110898},{110928,110930},{110933,110933},{110948,110951},{110960,111355},
{113664,113770},{113776,113788},{113792,113800},{113808,113817},{119808,119892},{119894,119964},{119966,119967},{119970,119970},
{119973,119974},{119977,119980},{119982,119993},{119995,119995},{119997,120003},{120005,120069},{120071,120074},{120077,120084},
{120086,120092},{120094,120121},{120123,120126},{120128,120132},{120134,120134},{120138,120144},{120146,120485},{120488,120512},
{120514,120538},{120540,120570},{120572,120596},{120598,120628},{120630,120654},{120656,120686},{120688,120712},{120714,120744},
{120746,120770},{120772,120779},{122624,122654},{122661,122666},{122928,122989},{123136,123180},{123191,123197},{123214,123214},
{123536,123565},{123584,123627},{124112,124139},{124896,124902},{124904,124907},{124909,124910},{124912,124926},{124928,125124},
{125184,125251},{125259,125259},{126464,126467},{126469,126495},{126497,126498},{126500,126500},{126503,126503},{126505,126514},
{126516,126519},{126521,126521},{126523,126523},{126530,126530},{126535,126535},{126537,126537},{126539,126539},{126541,126543},
{126545,126546},{126548,126548},{126551,126551},{126553,126553},{126555,126555},{126557,126557},{126559,126559},{126561,126562},
{126564,126564},{126567,126570},{126572,126578},{126580,126583},{126585,126588},{126590,126590},{126592,126601},{126603,126619},
{126625,126627},{126629,126633},{126635,126651},{131072,173791},{173824,177977},{177984,178205},{178208,183969},{183984,191456},
{194560,195101},{196608,201546},{201552,205743},
};
static const int sb_letter_ranges_n = (int)(sizeof(sb_letter_ranges)/sizeof(sb_letter_ranges[0]));

static int sb_in_ranges(const int ranges[][2], int n, int cp) {
    int lo = 0, hi = n - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        if (cp < ranges[mid][0]) hi = mid - 1;
        else if (cp > ranges[mid][1]) lo = mid + 1;
        else return 1;
    }
    return 0;
}

int spacebound_character_is_digit(int ch) {
    return sb_in_ranges(sb_digit_ranges, sb_digit_ranges_n, ch);
}

int spacebound_character_is_letter(int ch) {
    return sb_in_ranges(sb_letter_ranges, sb_letter_ranges_n, ch);
}

int spacebound_character_is_whitespace(int ch) {
    return unit_is_java_whitespace(ch);
}

static const unsigned short sb_upper_from[] = {
97,98,99,100,101,102,103,104,105,106,107,108,109,110,111,112,
113,114,115,116,117,118,119,120,121,122,181,224,225,226,227,228,
229,230,231,232,233,234,235,236,237,238,239,240,241,242,243,244,
245,246,248,249,250,251,252,253,254,255,257,259,261,263,265,267,
269,271,273,275,277,279,281,283,285,287,289,291,293,295,297,299,
301,303,305,307,309,311,314,316,318,320,322,324,326,328,331,333,
335,337,339,341,343,345,347,349,351,353,355,357,359,361,363,365,
367,369,371,373,375,378,380,382,383,384,387,389,392,396,402,405,
409,410,414,417,419,421,424,429,432,436,438,441,445,447,453,454,
456,457,459,460,462,464,466,468,470,472,474,476,477,479,481,483,
485,487,489,491,493,495,498,499,501,505,507,509,511,513,515,517,
519,521,523,525,527,529,531,533,535,537,539,541,543,547,549,551,
553,555,557,559,561,563,572,575,576,578,583,585,587,589,591,592,
593,594,595,596,598,599,601,603,604,608,609,611,613,614,616,617,
618,619,620,623,625,626,629,637,640,642,643,647,648,649,650,651,
652,658,669,670,837,881,883,887,891,892,893,940,941,942,943,945,
946,947,948,949,950,951,952,953,954,955,956,957,958,959,960,961,
962,963,964,965,966,967,968,969,970,971,972,973,974,976,977,981,
982,983,985,987,989,991,993,995,997,999,1001,1003,1005,1007,1008,1009,
1010,1011,1013,1016,1019,1072,1073,1074,1075,1076,1077,1078,1079,1080,1081,1082,
1083,1084,1085,1086,1087,1088,1089,1090,1091,1092,1093,1094,1095,1096,1097,1098,
1099,1100,1101,1102,1103,1104,1105,1106,1107,1108,1109,1110,1111,1112,1113,1114,
1115,1116,1117,1118,1119,1121,1123,1125,1127,1129,1131,1133,1135,1137,1139,1141,
1143,1145,1147,1149,1151,1153,1163,1165,1167,1169,1171,1173,1175,1177,1179,1181,
1183,1185,1187,1189,1191,1193,1195,1197,1199,1201,1203,1205,1207,1209,1211,1213,
1215,1218,1220,1222,1224,1226,1228,1230,1231,1233,1235,1237,1239,1241,1243,1245,
1247,1249,1251,1253,1255,1257,1259,1261,1263,1265,1267,1269,1271,1273,1275,1277,
1279,1281,1283,1285,1287,1289,1291,1293,1295,1297,1299,1301,1303,1305,1307,1309,
1311,1313,1315,1317,1319,1321,1323,1325,1327,1377,1378,1379,1380,1381,1382,1383,
1384,1385,1386,1387,1388,1389,1390,1391,1392,1393,1394,1395,1396,1397,1398,1399,
1400,1401,1402,1403,1404,1405,1406,1407,1408,1409,1410,1411,1412,1413,1414,4304,
4305,4306,4307,4308,4309,4310,4311,4312,4313,4314,4315,4316,4317,4318,4319,4320,
4321,4322,4323,4324,4325,4326,4327,4328,4329,4330,4331,4332,4333,4334,4335,4336,
4337,4338,4339,4340,4341,4342,4343,4344,4345,4346,4349,4350,4351,5112,5113,5114,
5115,5116,5117,7296,7297,7298,7299,7300,7301,7302,7303,7304,7545,7549,7566,7681,
7683,7685,7687,7689,7691,7693,7695,7697,7699,7701,7703,7705,7707,7709,7711,7713,
7715,7717,7719,7721,7723,7725,7727,7729,7731,7733,7735,7737,7739,7741,7743,7745,
7747,7749,7751,7753,7755,7757,7759,7761,7763,7765,7767,7769,7771,7773,7775,7777,
7779,7781,7783,7785,7787,7789,7791,7793,7795,7797,7799,7801,7803,7805,7807,7809,
7811,7813,7815,7817,7819,7821,7823,7825,7827,7829,7835,7841,7843,7845,7847,7849,
7851,7853,7855,7857,7859,7861,7863,7865,7867,7869,7871,7873,7875,7877,7879,7881,
7883,7885,7887,7889,7891,7893,7895,7897,7899,7901,7903,7905,7907,7909,7911,7913,
7915,7917,7919,7921,7923,7925,7927,7929,7931,7933,7935,7936,7937,7938,7939,7940,
7941,7942,7943,7952,7953,7954,7955,7956,7957,7968,7969,7970,7971,7972,7973,7974,
7975,7984,7985,7986,7987,7988,7989,7990,7991,8000,8001,8002,8003,8004,8005,8017,
8019,8021,8023,8032,8033,8034,8035,8036,8037,8038,8039,8048,8049,8050,8051,8052,
8053,8054,8055,8056,8057,8058,8059,8060,8061,8064,8065,8066,8067,8068,8069,8070,
8071,8080,8081,8082,8083,8084,8085,8086,8087,8096,8097,8098,8099,8100,8101,8102,
8103,8112,8113,8115,8126,8131,8144,8145,8160,8161,8165,8179,8526,8560,8561,8562,
8563,8564,8565,8566,8567,8568,8569,8570,8571,8572,8573,8574,8575,8580,9424,9425,
9426,9427,9428,9429,9430,9431,9432,9433,9434,9435,9436,9437,9438,9439,9440,9441,
9442,9443,9444,9445,9446,9447,9448,9449,11312,11313,11314,11315,11316,11317,11318,11319,
11320,11321,11322,11323,11324,11325,11326,11327,11328,11329,11330,11331,11332,11333,11334,11335,
11336,11337,11338,11339,11340,11341,11342,11343,11344,11345,11346,11347,11348,11349,11350,11351,
11352,11353,11354,11355,11356,11357,11358,11359,11361,11365,11366,11368,11370,11372,11379,11382,
11393,11395,11397,11399,11401,11403,11405,11407,11409,11411,11413,11415,11417,11419,11421,11423,
11425,11427,11429,11431,11433,11435,11437,11439,11441,11443,11445,11447,11449,11451,11453,11455,
11457,11459,11461,11463,11465,11467,11469,11471,11473,11475,11477,11479,11481,11483,11485,11487,
11489,11491,11500,11502,11507,11520,11521,11522,11523,11524,11525,11526,11527,11528,11529,11530,
11531,11532,11533,11534,11535,11536,11537,11538,11539,11540,11541,11542,11543,11544,11545,11546,
11547,11548,11549,11550,11551,11552,11553,11554,11555,11556,11557,11559,11565,42561,42563,42565,
42567,42569,42571,42573,42575,42577,42579,42581,42583,42585,42587,42589,42591,42593,42595,42597,
42599,42601,42603,42605,42625,42627,42629,42631,42633,42635,42637,42639,42641,42643,42645,42647,
42649,42651,42787,42789,42791,42793,42795,42797,42799,42803,42805,42807,42809,42811,42813,42815,
42817,42819,42821,42823,42825,42827,42829,42831,42833,42835,42837,42839,42841,42843,42845,42847,
42849,42851,42853,42855,42857,42859,42861,42863,42874,42876,42879,42881,42883,42885,42887,42892,
42897,42899,42900,42903,42905,42907,42909,42911,42913,42915,42917,42919,42921,42933,42935,42937,
42939,42941,42943,42945,42947,42952,42954,42961,42967,42969,42998,43859,43888,43889,43890,43891,
43892,43893,43894,43895,43896,43897,43898,43899,43900,43901,43902,43903,43904,43905,43906,43907,
43908,43909,43910,43911,43912,43913,43914,43915,43916,43917,43918,43919,43920,43921,43922,43923,
43924,43925,43926,43927,43928,43929,43930,43931,43932,43933,43934,43935,43936,43937,43938,43939,
43940,43941,43942,43943,43944,43945,43946,43947,43948,43949,43950,43951,43952,43953,43954,43955,
43956,43957,43958,43959,43960,43961,43962,43963,43964,43965,43966,43967,65345,65346,65347,65348,
65349,65350,65351,65352,65353,65354,65355,65356,65357,65358,65359,65360,65361,65362,65363,65364,
65365,65366,65367,65368,65369,65370,
};
static const unsigned short sb_upper_to[] = {65,66,67,68,69,70,71,72,73,74,75,76,77,78,79,80,81,82,83,84,85,86,87,88,89,90,924,192,193,194,195,196,197,198,199,200,201,202,203,204,205,206,207,208,209,210,211,212,213,214,216,217,218,219,220,221,222,376,256,258,260,262,264,266,268,270,272,274,276,278,280,282,284,286,288,290,292,294,296,298,300,302,73,306,308,310,313,315,317,319,321,323,325,327,330,332,334,336,338,340,342,344,346,348,350,352,354,356,358,360,362,364,366,368,370,372,374,377,379,381,83,579,386,388,391,395,401,502,408,573,544,416,418,420,423,428,431,435,437,440,444,503,452,452,455,455,458,458,461,463,465,467,469,471,473,475,398,478,480,482,484,486,488,490,492,494,497,497,500,504,506,508,510,512,514,516,518,520,522,524,526,528,530,532,534,536,538,540,542,546,548,550,552,554,556,558,560,562,571,11390,11391,577,582,584,586,588,590,11375,11373,11376,385,390,393,394,399,400,42923,403,42924,404,42893,42922,407,406,42926,11362,42925,412,11374,413,415,11364,422,42949,425,42929,430,580,433,434,581,439,42930,42928,921,880,882,886,1021,1022,1023,902,904,905,906,913,914,915,916,917,918,919,920,921,922,923,924,925,926,927,928,929,931,931,932,933,934,935,936,937,938,939,908,910,911,914,920,934,928,975,984,986,988,990,992,994,996,998,1000,1002,1004,1006,922,929,1017,895,917,1015,1018,1040,1041,1042,1043,1044,1045,1046,1047,1048,1049,1050,1051,1052,1053,1054,1055,1056,1057,1058,1059,1060,1061,1062,1063,1064,1065,1066,1067,1068,1069,1070,1071,1024,1025,1026,1027,1028,1029,1030,1031,1032,1033,1034,1035,1036,1037,1038,1039,1120,1122,1124,1126,1128,1130,1132,1134,1136,1138,1140,1142,1144,1146,1148,1150,1152,1162,1164,1166,1168,1170,1172,1174,1176,1178,1180,1182,1184,1186,1188,1190,1192,1194,1196,1198,1200,1202,1204,1206,1208,1210,1212,1214,1217,1219,1221,1223,1225,1227,1229,1216,1232,1234,1236,1238,1240,1242,1244,1246,1248,1250,1252,1254,1256,1258,1260,1262,1264,1266,1268,1270,1272,1274,1276,1278,1280,1282,1284,1286,1288,1290,1292,1294,1296,1298,1300,1302,1304,1306,1308,1310,1312,1314,1316,1318,1320,1322,1324,1326,1329,1330,1331,1332,1333,1334,1335,1336,1337,1338,1339,1340,1341,1342,1343,1344,1345,1346,1347,1348,1349,1350,1351,1352,1353,1354,1355,1356,1357,1358,1359,1360,1361,1362,1363,1364,1365,1366,7312,7313,7314,7315,7316,7317,7318,7319,7320,7321,7322,7323,7324,7325,7326,7327,7328,7329,7330,7331,7332,7333,7334,7335,7336,7337,7338,7339,7340,7341,7342,7343,7344,7345,7346,7347,7348,7349,7350,7351,7352,7353,7354,7357,7358,7359,5104,5105,5106,5107,5108,5109,1042,1044,1054,1057,1058,1058,1066,1122,42570,42877,11363,42950,7680,7682,7684,7686,7688,7690,7692,7694,7696,7698,7700,7702,7704,7706,7708,7710,7712,7714,7716,7718,7720,7722,7724,7726,7728,7730,7732,7734,7736,7738,7740,7742,7744,7746,7748,7750,7752,7754,7756,7758,7760,7762,7764,7766,7768,7770,7772,7774,7776,7778,7780,7782,7784,7786,7788,7790,7792,7794,7796,7798,7800,7802,7804,7806,7808,7810,7812,7814,7816,7818,7820,7822,7824,7826,7828,7776,7840,7842,7844,7846,7848,7850,7852,7854,7856,7858,7860,7862,7864,7866,7868,7870,7872,7874,7876,7878,7880,7882,7884,7886,7888,7890,7892,7894,7896,7898,7900,7902,7904,7906,7908,7910,7912,7914,7916,7918,7920,7922,7924,7926,7928,7930,7932,7934,7944,7945,7946,7947,7948,7949,7950,7951,7960,7961,7962,7963,7964,7965,7976,7977,7978,7979,7980,7981,7982,7983,7992,7993,7994,7995,7996,7997,7998,7999,8008,8009,8010,8011,8012,8013,8025,8027,8029,8031,8040,8041,8042,8043,8044,8045,8046,8047,8122,8123,8136,8137,8138,8139,8154,8155,8184,8185,8170,8171,8186,8187,8072,8073,8074,8075,8076,8077,8078,8079,8088,8089,8090,8091,8092,8093,8094,8095,8104,8105,8106,8107,8108,8109,8110,8111,8120,8121,8124,921,8140,8152,8153,8168,8169,8172,8188,8498,8544,8545,8546,8547,8548,8549,8550,8551,8552,8553,8554,8555,8556,8557,8558,8559,8579,9398,9399,9400,9401,9402,9403,9404,9405,9406,9407,9408,9409,9410,9411,9412,9413,9414,9415,9416,9417,9418,9419,9420,9421,9422,9423,11264,11265,11266,11267,11268,11269,11270,11271,11272,11273,11274,11275,11276,11277,11278,11279,11280,11281,11282,11283,11284,11285,11286,11287,11288,11289,11290,11291,11292,11293,11294,11295,11296,11297,11298,11299,11300,11301,11302,11303,11304,11305,11306,11307,11308,11309,11310,11311,11360,570,574,11367,11369,11371,11378,11381,11392,11394,11396,11398,11400,11402,11404,11406,11408,11410,11412,11414,11416,11418,11420,11422,11424,11426,11428,11430,11432,11434,11436,11438,11440,11442,11444,11446,11448,11450,11452,11454,11456,11458,11460,11462,11464,11466,11468,11470,11472,11474,11476,11478,11480,11482,11484,11486,11488,11490,11499,11501,11506,4256,4257,4258,4259,4260,4261,4262,4263,4264,4265,4266,4267,4268,4269,4270,4271,4272,4273,4274,4275,4276,4277,4278,4279,4280,4281,4282,4283,4284,4285,4286,4287,4288,4289,4290,4291,4292,4293,4295,4301,42560,42562,42564,42566,42568,42570,42572,42574,42576,42578,42580,42582,42584,42586,42588,42590,42592,42594,42596,42598,42600,42602,42604,42624,42626,42628,42630,42632,42634,42636,42638,42640,42642,42644,42646,42648,42650,42786,42788,42790,42792,42794,42796,42798,42802,42804,42806,42808,42810,42812,42814,42816,42818,42820,42822,42824,42826,42828,42830,42832,42834,42836,42838,42840,42842,42844,42846,42848,42850,42852,42854,42856,42858,42860,42862,42873,42875,42878,42880,42882,42884,42886,42891,42896,42898,42948,42902,42904,42906,42908,42910,42912,42914,42916,42918,42920,42932,42934,42936,42938,42940,42942,42944,42946,42951,42953,42960,42966,42968,42997,42931,5024,5025,5026,5027,5028,5029,5030,5031,5032,5033,5034,5035,5036,5037,5038,5039,5040,5041,5042,5043,5044,5045,5046,5047,5048,5049,5050,5051,5052,5053,5054,5055,5056,5057,5058,5059,5060,5061,5062,5063,5064,5065,5066,5067,5068,5069,5070,5071,5072,5073,5074,5075,5076,5077,5078,5079,5080,5081,5082,5083,5084,5085,5086,5087,5088,5089,5090,5091,5092,5093,5094,5095,5096,5097,5098,5099,5100,5101,5102,5103,65313,65314,65315,65316,65317,65318,65319,65320,65321,65322,65323,65324,65325,65326,65327,65328,65329,65330,65331,65332,65333,65334,65335,65336,65337,65338,
};
static const int sb_upper_n = 1190;
static const unsigned short sb_lower_from[] = {
65,66,67,68,69,70,71,72,73,74,75,76,77,78,79,80,
81,82,83,84,85,86,87,88,89,90,192,193,194,195,196,197,
198,199,200,201,202,203,204,205,206,207,208,209,210,211,212,213,
214,216,217,218,219,220,221,222,256,258,260,262,264,266,268,270,
272,274,276,278,280,282,284,286,288,290,292,294,296,298,300,302,
304,306,308,310,313,315,317,319,321,323,325,327,330,332,334,336,
338,340,342,344,346,348,350,352,354,356,358,360,362,364,366,368,
370,372,374,376,377,379,381,385,386,388,390,391,393,394,395,398,
399,400,401,403,404,406,407,408,412,413,415,416,418,420,422,423,
425,428,430,431,433,434,435,437,439,440,444,452,453,455,456,458,
459,461,463,465,467,469,471,473,475,478,480,482,484,486,488,490,
492,494,497,498,500,502,503,504,506,508,510,512,514,516,518,520,
522,524,526,528,530,532,534,536,538,540,542,544,546,548,550,552,
554,556,558,560,562,570,571,573,574,577,579,580,581,582,584,586,
588,590,880,882,886,895,902,904,905,906,908,910,911,913,914,915,
916,917,918,919,920,921,922,923,924,925,926,927,928,929,931,932,
933,934,935,936,937,938,939,975,984,986,988,990,992,994,996,998,
1000,1002,1004,1006,1012,1015,1017,1018,1021,1022,1023,1024,1025,1026,1027,1028,
1029,1030,1031,1032,1033,1034,1035,1036,1037,1038,1039,1040,1041,1042,1043,1044,
1045,1046,1047,1048,1049,1050,1051,1052,1053,1054,1055,1056,1057,1058,1059,1060,
1061,1062,1063,1064,1065,1066,1067,1068,1069,1070,1071,1120,1122,1124,1126,1128,
1130,1132,1134,1136,1138,1140,1142,1144,1146,1148,1150,1152,1162,1164,1166,1168,
1170,1172,1174,1176,1178,1180,1182,1184,1186,1188,1190,1192,1194,1196,1198,1200,
1202,1204,1206,1208,1210,1212,1214,1216,1217,1219,1221,1223,1225,1227,1229,1232,
1234,1236,1238,1240,1242,1244,1246,1248,1250,1252,1254,1256,1258,1260,1262,1264,
1266,1268,1270,1272,1274,1276,1278,1280,1282,1284,1286,1288,1290,1292,1294,1296,
1298,1300,1302,1304,1306,1308,1310,1312,1314,1316,1318,1320,1322,1324,1326,1329,
1330,1331,1332,1333,1334,1335,1336,1337,1338,1339,1340,1341,1342,1343,1344,1345,
1346,1347,1348,1349,1350,1351,1352,1353,1354,1355,1356,1357,1358,1359,1360,1361,
1362,1363,1364,1365,1366,4256,4257,4258,4259,4260,4261,4262,4263,4264,4265,4266,
4267,4268,4269,4270,4271,4272,4273,4274,4275,4276,4277,4278,4279,4280,4281,4282,
4283,4284,4285,4286,4287,4288,4289,4290,4291,4292,4293,4295,4301,5024,5025,5026,
5027,5028,5029,5030,5031,5032,5033,5034,5035,5036,5037,5038,5039,5040,5041,5042,
5043,5044,5045,5046,5047,5048,5049,5050,5051,5052,5053,5054,5055,5056,5057,5058,
5059,5060,5061,5062,5063,5064,5065,5066,5067,5068,5069,5070,5071,5072,5073,5074,
5075,5076,5077,5078,5079,5080,5081,5082,5083,5084,5085,5086,5087,5088,5089,5090,
5091,5092,5093,5094,5095,5096,5097,5098,5099,5100,5101,5102,5103,5104,5105,5106,
5107,5108,5109,7312,7313,7314,7315,7316,7317,7318,7319,7320,7321,7322,7323,7324,
7325,7326,7327,7328,7329,7330,7331,7332,7333,7334,7335,7336,7337,7338,7339,7340,
7341,7342,7343,7344,7345,7346,7347,7348,7349,7350,7351,7352,7353,7354,7357,7358,
7359,7680,7682,7684,7686,7688,7690,7692,7694,7696,7698,7700,7702,7704,7706,7708,
7710,7712,7714,7716,7718,7720,7722,7724,7726,7728,7730,7732,7734,7736,7738,7740,
7742,7744,7746,7748,7750,7752,7754,7756,7758,7760,7762,7764,7766,7768,7770,7772,
7774,7776,7778,7780,7782,7784,7786,7788,7790,7792,7794,7796,7798,7800,7802,7804,
7806,7808,7810,7812,7814,7816,7818,7820,7822,7824,7826,7828,7838,7840,7842,7844,
7846,7848,7850,7852,7854,7856,7858,7860,7862,7864,7866,7868,7870,7872,7874,7876,
7878,7880,7882,7884,7886,7888,7890,7892,7894,7896,7898,7900,7902,7904,7906,7908,
7910,7912,7914,7916,7918,7920,7922,7924,7926,7928,7930,7932,7934,7944,7945,7946,
7947,7948,7949,7950,7951,7960,7961,7962,7963,7964,7965,7976,7977,7978,7979,7980,
7981,7982,7983,7992,7993,7994,7995,7996,7997,7998,7999,8008,8009,8010,8011,8012,
8013,8025,8027,8029,8031,8040,8041,8042,8043,8044,8045,8046,8047,8072,8073,8074,
8075,8076,8077,8078,8079,8088,8089,8090,8091,8092,8093,8094,8095,8104,8105,8106,
8107,8108,8109,8110,8111,8120,8121,8122,8123,8124,8136,8137,8138,8139,8140,8152,
8153,8154,8155,8168,8169,8170,8171,8172,8184,8185,8186,8187,8188,8486,8490,8491,
8498,8544,8545,8546,8547,8548,8549,8550,8551,8552,8553,8554,8555,8556,8557,8558,
8559,8579,9398,9399,9400,9401,9402,9403,9404,9405,9406,9407,9408,9409,9410,9411,
9412,9413,9414,9415,9416,9417,9418,9419,9420,9421,9422,9423,11264,11265,11266,11267,
11268,11269,11270,11271,11272,11273,11274,11275,11276,11277,11278,11279,11280,11281,11282,11283,
11284,11285,11286,11287,11288,11289,11290,11291,11292,11293,11294,11295,11296,11297,11298,11299,
11300,11301,11302,11303,11304,11305,11306,11307,11308,11309,11310,11311,11360,11362,11363,11364,
11367,11369,11371,11373,11374,11375,11376,11378,11381,11390,11391,11392,11394,11396,11398,11400,
11402,11404,11406,11408,11410,11412,11414,11416,11418,11420,11422,11424,11426,11428,11430,11432,
11434,11436,11438,11440,11442,11444,11446,11448,11450,11452,11454,11456,11458,11460,11462,11464,
11466,11468,11470,11472,11474,11476,11478,11480,11482,11484,11486,11488,11490,11499,11501,11506,
42560,42562,42564,42566,42568,42570,42572,42574,42576,42578,42580,42582,42584,42586,42588,42590,
42592,42594,42596,42598,42600,42602,42604,42624,42626,42628,42630,42632,42634,42636,42638,42640,
42642,42644,42646,42648,42650,42786,42788,42790,42792,42794,42796,42798,42802,42804,42806,42808,
42810,42812,42814,42816,42818,42820,42822,42824,42826,42828,42830,42832,42834,42836,42838,42840,
42842,42844,42846,42848,42850,42852,42854,42856,42858,42860,42862,42873,42875,42877,42878,42880,
42882,42884,42886,42891,42893,42896,42898,42902,42904,42906,42908,42910,42912,42914,42916,42918,
42920,42922,42923,42924,42925,42926,42928,42929,42930,42931,42932,42934,42936,42938,42940,42942,
42944,42946,42948,42949,42950,42951,42953,42960,42966,42968,42997,65313,65314,65315,65316,65317,
65318,65319,65320,65321,65322,65323,65324,65325,65326,65327,65328,65329,65330,65331,65332,65333,
65334,65335,65336,65337,65338,
};
static const unsigned short sb_lower_to[] = {97,98,99,100,101,102,103,104,105,106,107,108,109,110,111,112,113,114,115,116,117,118,119,120,121,122,224,225,226,227,228,229,230,231,232,233,234,235,236,237,238,239,240,241,242,243,244,245,246,248,249,250,251,252,253,254,257,259,261,263,265,267,269,271,273,275,277,279,281,283,285,287,289,291,293,295,297,299,301,303,105,307,309,311,314,316,318,320,322,324,326,328,331,333,335,337,339,341,343,345,347,349,351,353,355,357,359,361,363,365,367,369,371,373,375,255,378,380,382,595,387,389,596,392,598,599,396,477,601,603,402,608,611,617,616,409,623,626,629,417,419,421,640,424,643,429,648,432,650,651,436,438,658,441,445,454,454,457,457,460,460,462,464,466,468,470,472,474,476,479,481,483,485,487,489,491,493,495,499,499,501,405,447,505,507,509,511,513,515,517,519,521,523,525,527,529,531,533,535,537,539,541,543,414,547,549,551,553,555,557,559,561,563,11365,572,410,11366,578,384,649,652,583,585,587,589,591,881,883,887,1011,940,941,942,943,972,973,974,945,946,947,948,949,950,951,952,953,954,955,956,957,958,959,960,961,963,964,965,966,967,968,969,970,971,983,985,987,989,991,993,995,997,999,1001,1003,1005,1007,952,1016,1010,1019,891,892,893,1104,1105,1106,1107,1108,1109,1110,1111,1112,1113,1114,1115,1116,1117,1118,1119,1072,1073,1074,1075,1076,1077,1078,1079,1080,1081,1082,1083,1084,1085,1086,1087,1088,1089,1090,1091,1092,1093,1094,1095,1096,1097,1098,1099,1100,1101,1102,1103,1121,1123,1125,1127,1129,1131,1133,1135,1137,1139,1141,1143,1145,1147,1149,1151,1153,1163,1165,1167,1169,1171,1173,1175,1177,1179,1181,1183,1185,1187,1189,1191,1193,1195,1197,1199,1201,1203,1205,1207,1209,1211,1213,1215,1231,1218,1220,1222,1224,1226,1228,1230,1233,1235,1237,1239,1241,1243,1245,1247,1249,1251,1253,1255,1257,1259,1261,1263,1265,1267,1269,1271,1273,1275,1277,1279,1281,1283,1285,1287,1289,1291,1293,1295,1297,1299,1301,1303,1305,1307,1309,1311,1313,1315,1317,1319,1321,1323,1325,1327,1377,1378,1379,1380,1381,1382,1383,1384,1385,1386,1387,1388,1389,1390,1391,1392,1393,1394,1395,1396,1397,1398,1399,1400,1401,1402,1403,1404,1405,1406,1407,1408,1409,1410,1411,1412,1413,1414,11520,11521,11522,11523,11524,11525,11526,11527,11528,11529,11530,11531,11532,11533,11534,11535,11536,11537,11538,11539,11540,11541,11542,11543,11544,11545,11546,11547,11548,11549,11550,11551,11552,11553,11554,11555,11556,11557,11559,11565,43888,43889,43890,43891,43892,43893,43894,43895,43896,43897,43898,43899,43900,43901,43902,43903,43904,43905,43906,43907,43908,43909,43910,43911,43912,43913,43914,43915,43916,43917,43918,43919,43920,43921,43922,43923,43924,43925,43926,43927,43928,43929,43930,43931,43932,43933,43934,43935,43936,43937,43938,43939,43940,43941,43942,43943,43944,43945,43946,43947,43948,43949,43950,43951,43952,43953,43954,43955,43956,43957,43958,43959,43960,43961,43962,43963,43964,43965,43966,43967,5112,5113,5114,5115,5116,5117,4304,4305,4306,4307,4308,4309,4310,4311,4312,4313,4314,4315,4316,4317,4318,4319,4320,4321,4322,4323,4324,4325,4326,4327,4328,4329,4330,4331,4332,4333,4334,4335,4336,4337,4338,4339,4340,4341,4342,4343,4344,4345,4346,4349,4350,4351,7681,7683,7685,7687,7689,7691,7693,7695,7697,7699,7701,7703,7705,7707,7709,7711,7713,7715,7717,7719,7721,7723,7725,7727,7729,7731,7733,7735,7737,7739,7741,7743,7745,7747,7749,7751,7753,7755,7757,7759,7761,7763,7765,7767,7769,7771,7773,7775,7777,7779,7781,7783,7785,7787,7789,7791,7793,7795,7797,7799,7801,7803,7805,7807,7809,7811,7813,7815,7817,7819,7821,7823,7825,7827,7829,223,7841,7843,7845,7847,7849,7851,7853,7855,7857,7859,7861,7863,7865,7867,7869,7871,7873,7875,7877,7879,7881,7883,7885,7887,7889,7891,7893,7895,7897,7899,7901,7903,7905,7907,7909,7911,7913,7915,7917,7919,7921,7923,7925,7927,7929,7931,7933,7935,7936,7937,7938,7939,7940,7941,7942,7943,7952,7953,7954,7955,7956,7957,7968,7969,7970,7971,7972,7973,7974,7975,7984,7985,7986,7987,7988,7989,7990,7991,8000,8001,8002,8003,8004,8005,8017,8019,8021,8023,8032,8033,8034,8035,8036,8037,8038,8039,8064,8065,8066,8067,8068,8069,8070,8071,8080,8081,8082,8083,8084,8085,8086,8087,8096,8097,8098,8099,8100,8101,8102,8103,8112,8113,8048,8049,8115,8050,8051,8052,8053,8131,8144,8145,8054,8055,8160,8161,8058,8059,8165,8056,8057,8060,8061,8179,969,107,229,8526,8560,8561,8562,8563,8564,8565,8566,8567,8568,8569,8570,8571,8572,8573,8574,8575,8580,9424,9425,9426,9427,9428,9429,9430,9431,9432,9433,9434,9435,9436,9437,9438,9439,9440,9441,9442,9443,9444,9445,9446,9447,9448,9449,11312,11313,11314,11315,11316,11317,11318,11319,11320,11321,11322,11323,11324,11325,11326,11327,11328,11329,11330,11331,11332,11333,11334,11335,11336,11337,11338,11339,11340,11341,11342,11343,11344,11345,11346,11347,11348,11349,11350,11351,11352,11353,11354,11355,11356,11357,11358,11359,11361,619,7549,637,11368,11370,11372,593,625,592,594,11379,11382,575,576,11393,11395,11397,11399,11401,11403,11405,11407,11409,11411,11413,11415,11417,11419,11421,11423,11425,11427,11429,11431,11433,11435,11437,11439,11441,11443,11445,11447,11449,11451,11453,11455,11457,11459,11461,11463,11465,11467,11469,11471,11473,11475,11477,11479,11481,11483,11485,11487,11489,11491,11500,11502,11507,42561,42563,42565,42567,42569,42571,42573,42575,42577,42579,42581,42583,42585,42587,42589,42591,42593,42595,42597,42599,42601,42603,42605,42625,42627,42629,42631,42633,42635,42637,42639,42641,42643,42645,42647,42649,42651,42787,42789,42791,42793,42795,42797,42799,42803,42805,42807,42809,42811,42813,42815,42817,42819,42821,42823,42825,42827,42829,42831,42833,42835,42837,42839,42841,42843,42845,42847,42849,42851,42853,42855,42857,42859,42861,42863,42874,42876,7545,42879,42881,42883,42885,42887,42892,613,42897,42899,42903,42905,42907,42909,42911,42913,42915,42917,42919,42921,614,604,609,620,618,670,647,669,43859,42933,42935,42937,42939,42941,42943,42945,42947,42900,642,7566,42952,42954,42961,42967,42969,42998,65345,65346,65347,65348,65349,65350,65351,65352,65353,65354,65355,65356,65357,65358,65359,65360,65361,65362,65363,65364,65365,65366,65367,65368,65369,65370,
};
static const int sb_lower_n = 1173;

static int sb_map_case(const unsigned short *from, const unsigned short *to, int n, int ch) {
    int lo = 0, hi = n - 1;
    unsigned key = (unsigned) ch;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        if (key < from[mid]) hi = mid - 1;
        else if (key > from[mid]) lo = mid + 1;
        else return to[mid];
    }
    return ch;
}

static int sb_map_supp_case(const int table[][2], int n, int ch) {
    int lo = 0, hi = n - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        if (ch < table[mid][0]) hi = mid - 1;
        else if (ch > table[mid][0]) lo = mid + 1;
        else return table[mid][1];
    }
    return ch;
}

int spacebound_character_upper(int ch) {
    if (ch > 0xffff && ch <= 0x10ffff) {
        return sb_map_supp_case(sb_supp_upper, sb_supp_upper_n, ch);
    }
    if (ch < 0 || ch > 0xffff) {
        return ch;
    }
    return sb_map_case(sb_upper_from, sb_upper_to, sb_upper_n, ch);
}

int spacebound_character_lower(int ch) {
    if (ch > 0xffff && ch <= 0x10ffff) {
        return sb_map_supp_case(sb_supp_lower, sb_supp_lower_n, ch);
    }
    if (ch < 0 || ch > 0xffff) {
        return ch;
    }
    return sb_map_case(sb_lower_from, sb_lower_to, sb_lower_n, ch);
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
    atomic_store(&self->waits, WAITS_WITH_LIMIT);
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
        spacebound_throw_builtin("java/lang/InterruptedException", NULL);
    }
}

// The name of a Thread.State.
void *spacebound_thread_state(void *thread) {
    spacebound_thread_obj_t *t = thread;
    if (!t->started && t != &spacebound_main_thread) {
        return string_of("NEW");
    }
    pthread_mutex_lock(&t->sleep_mu);
    int finished = t->finished;
    pthread_mutex_unlock(&t->sleep_mu);
    if (finished) {
        return string_of("TERMINATED");
    }
    switch (atomic_load(&t->waits)) {
        case WAITS: return string_of("WAITING");
        case WAITS_WITH_LIMIT: return string_of("TIMED_WAITING");
        case WAITS_FOR_MONITOR: return string_of("BLOCKED");
        default: return string_of("RUNNABLE");
    }
}

// CompletableFuture asks these about the common ForkJoinPool; there is none.
int spacebound_no_pool_parallelism(void) {
    return 0;
}

void *spacebound_no_pool(void) {
    return NULL;
}

void spacebound_no_pool_help(void *executor, void *blocker) {
    (void)executor;
    (void)blocker;
}

// ForkJoinPool.managedBlock on a thread outside a pool.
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

// VarHandle: the place of a field in its object, or of element 0 in an
// array. `kind` is I, P or R for int, long and reference fields, and the
// letter after it for elements of an array.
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
    var_handle_t *handle = spacebound_alloc(sizeof(var_handle_t));
    handle->cls = &var_handle_class;
    handle->offset = offset;
    handle->kind = kind;
    return handle;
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

// Only says where fields are looked up, and every field is found here.
void *spacebound_method_lookup(void) {
    void **lookup = spacebound_alloc(sizeof(void *));
    *lookup = &method_lookup_class;
    return lookup;
}

int spacebound_character_digit(int ch, int radix);


// ---------------------------------------------------------------------------
// Next ordinary hooks found by the remaining-hole scan.
// ---------------------------------------------------------------------------

static const int sb_upper_ranges[][2] = {
{65,90},{192,214},{216,222},{256,256},{258,258},{260,260},{262,262},{264,264},
{266,266},{268,268},{270,270},{272,272},{274,274},{276,276},{278,278},{280,280},
{282,282},{284,284},{286,286},{288,288},{290,290},{292,292},{294,294},{296,296},
{298,298},{300,300},{302,302},{304,304},{306,306},{308,308},{310,310},{313,313},
{315,315},{317,317},{319,319},{321,321},{323,323},{325,325},{327,327},{330,330},
{332,332},{334,334},{336,336},{338,338},{340,340},{342,342},{344,344},{346,346},
{348,348},{350,350},{352,352},{354,354},{356,356},{358,358},{360,360},{362,362},
{364,364},{366,366},{368,368},{370,370},{372,372},{374,374},{376,377},{379,379},
{381,381},{385,386},{388,388},{390,391},{393,395},{398,401},{403,404},{406,408},
{412,413},{415,416},{418,418},{420,420},{422,423},{425,425},{428,428},{430,431},
{433,435},{437,437},{439,440},{444,444},{452,452},{455,455},{458,458},{461,461},
{463,463},{465,465},{467,467},{469,469},{471,471},{473,473},{475,475},{478,478},
{480,480},{482,482},{484,484},{486,486},{488,488},{490,490},{492,492},{494,494},
{497,497},{500,500},{502,504},{506,506},{508,508},{510,510},{512,512},{514,514},
{516,516},{518,518},{520,520},{522,522},{524,524},{526,526},{528,528},{530,530},
{532,532},{534,534},{536,536},{538,538},{540,540},{542,542},{544,544},{546,546},
{548,548},{550,550},{552,552},{554,554},{556,556},{558,558},{560,560},{562,562},
{570,571},{573,574},{577,577},{579,582},{584,584},{586,586},{588,588},{590,590},
{880,880},{882,882},{886,886},{895,895},{902,902},{904,906},{908,908},{910,911},
{913,929},{931,939},{975,975},{978,980},{984,984},{986,986},{988,988},{990,990},
{992,992},{994,994},{996,996},{998,998},{1000,1000},{1002,1002},{1004,1004},{1006,1006},
{1012,1012},{1015,1015},{1017,1018},{1021,1071},{1120,1120},{1122,1122},{1124,1124},{1126,1126},
{1128,1128},{1130,1130},{1132,1132},{1134,1134},{1136,1136},{1138,1138},{1140,1140},{1142,1142},
{1144,1144},{1146,1146},{1148,1148},{1150,1150},{1152,1152},{1162,1162},{1164,1164},{1166,1166},
{1168,1168},{1170,1170},{1172,1172},{1174,1174},{1176,1176},{1178,1178},{1180,1180},{1182,1182},
{1184,1184},{1186,1186},{1188,1188},{1190,1190},{1192,1192},{1194,1194},{1196,1196},{1198,1198},
{1200,1200},{1202,1202},{1204,1204},{1206,1206},{1208,1208},{1210,1210},{1212,1212},{1214,1214},
{1216,1217},{1219,1219},{1221,1221},{1223,1223},{1225,1225},{1227,1227},{1229,1229},{1232,1232},
{1234,1234},{1236,1236},{1238,1238},{1240,1240},{1242,1242},{1244,1244},{1246,1246},{1248,1248},
{1250,1250},{1252,1252},{1254,1254},{1256,1256},{1258,1258},{1260,1260},{1262,1262},{1264,1264},
{1266,1266},{1268,1268},{1270,1270},{1272,1272},{1274,1274},{1276,1276},{1278,1278},{1280,1280},
{1282,1282},{1284,1284},{1286,1286},{1288,1288},{1290,1290},{1292,1292},{1294,1294},{1296,1296},
{1298,1298},{1300,1300},{1302,1302},{1304,1304},{1306,1306},{1308,1308},{1310,1310},{1312,1312},
{1314,1314},{1316,1316},{1318,1318},{1320,1320},{1322,1322},{1324,1324},{1326,1326},{1329,1366},
{4256,4293},{4295,4295},{4301,4301},{5024,5109},{7312,7354},{7357,7359},{7680,7680},{7682,7682},
{7684,7684},{7686,7686},{7688,7688},{7690,7690},{7692,7692},{7694,7694},{7696,7696},{7698,7698},
{7700,7700},{7702,7702},{7704,7704},{7706,7706},{7708,7708},{7710,7710},{7712,7712},{7714,7714},
{7716,7716},{7718,7718},{7720,7720},{7722,7722},{7724,7724},{7726,7726},{7728,7728},{7730,7730},
{7732,7732},{7734,7734},{7736,7736},{7738,7738},{7740,7740},{7742,7742},{7744,7744},{7746,7746},
{7748,7748},{7750,7750},{7752,7752},{7754,7754},{7756,7756},{7758,7758},{7760,7760},{7762,7762},
{7764,7764},{7766,7766},{7768,7768},{7770,7770},{7772,7772},{7774,7774},{7776,7776},{7778,7778},
{7780,7780},{7782,7782},{7784,7784},{7786,7786},{7788,7788},{7790,7790},{7792,7792},{7794,7794},
{7796,7796},{7798,7798},{7800,7800},{7802,7802},{7804,7804},{7806,7806},{7808,7808},{7810,7810},
{7812,7812},{7814,7814},{7816,7816},{7818,7818},{7820,7820},{7822,7822},{7824,7824},{7826,7826},
{7828,7828},{7838,7838},{7840,7840},{7842,7842},{7844,7844},{7846,7846},{7848,7848},{7850,7850},
{7852,7852},{7854,7854},{7856,7856},{7858,7858},{7860,7860},{7862,7862},{7864,7864},{7866,7866},
{7868,7868},{7870,7870},{7872,7872},{7874,7874},{7876,7876},{7878,7878},{7880,7880},{7882,7882},
{7884,7884},{7886,7886},{7888,7888},{7890,7890},{7892,7892},{7894,7894},{7896,7896},{7898,7898},
{7900,7900},{7902,7902},{7904,7904},{7906,7906},{7908,7908},{7910,7910},{7912,7912},{7914,7914},
{7916,7916},{7918,7918},{7920,7920},{7922,7922},{7924,7924},{7926,7926},{7928,7928},{7930,7930},
{7932,7932},{7934,7934},{7944,7951},{7960,7965},{7976,7983},{7992,7999},{8008,8013},{8025,8025},
{8027,8027},{8029,8029},{8031,8031},{8040,8047},{8120,8123},{8136,8139},{8152,8155},{8168,8172},
{8184,8187},{8450,8450},{8455,8455},{8459,8461},{8464,8466},{8469,8469},{8473,8477},{8484,8484},
{8486,8486},{8488,8488},{8490,8493},{8496,8499},{8510,8511},{8517,8517},{8544,8559},{8579,8579},
{9398,9423},{11264,11311},{11360,11360},{11362,11364},{11367,11367},{11369,11369},{11371,11371},{11373,11376},
{11378,11378},{11381,11381},{11390,11392},{11394,11394},{11396,11396},{11398,11398},{11400,11400},{11402,11402},
{11404,11404},{11406,11406},{11408,11408},{11410,11410},{11412,11412},{11414,11414},{11416,11416},{11418,11418},
{11420,11420},{11422,11422},{11424,11424},{11426,11426},{11428,11428},{11430,11430},{11432,11432},{11434,11434},
{11436,11436},{11438,11438},{11440,11440},{11442,11442},{11444,11444},{11446,11446},{11448,11448},{11450,11450},
{11452,11452},{11454,11454},{11456,11456},{11458,11458},{11460,11460},{11462,11462},{11464,11464},{11466,11466},
{11468,11468},{11470,11470},{11472,11472},{11474,11474},{11476,11476},{11478,11478},{11480,11480},{11482,11482},
{11484,11484},{11486,11486},{11488,11488},{11490,11490},{11499,11499},{11501,11501},{11506,11506},{42560,42560},
{42562,42562},{42564,42564},{42566,42566},{42568,42568},{42570,42570},{42572,42572},{42574,42574},{42576,42576},
{42578,42578},{42580,42580},{42582,42582},{42584,42584},{42586,42586},{42588,42588},{42590,42590},{42592,42592},
{42594,42594},{42596,42596},{42598,42598},{42600,42600},{42602,42602},{42604,42604},{42624,42624},{42626,42626},
{42628,42628},{42630,42630},{42632,42632},{42634,42634},{42636,42636},{42638,42638},{42640,42640},{42642,42642},
{42644,42644},{42646,42646},{42648,42648},{42650,42650},{42786,42786},{42788,42788},{42790,42790},{42792,42792},
{42794,42794},{42796,42796},{42798,42798},{42802,42802},{42804,42804},{42806,42806},{42808,42808},{42810,42810},
{42812,42812},{42814,42814},{42816,42816},{42818,42818},{42820,42820},{42822,42822},{42824,42824},{42826,42826},
{42828,42828},{42830,42830},{42832,42832},{42834,42834},{42836,42836},{42838,42838},{42840,42840},{42842,42842},
{42844,42844},{42846,42846},{42848,42848},{42850,42850},{42852,42852},{42854,42854},{42856,42856},{42858,42858},
{42860,42860},{42862,42862},{42873,42873},{42875,42875},{42877,42878},{42880,42880},{42882,42882},{42884,42884},
{42886,42886},{42891,42891},{42893,42893},{42896,42896},{42898,42898},{42902,42902},{42904,42904},{42906,42906},
{42908,42908},{42910,42910},{42912,42912},{42914,42914},{42916,42916},{42918,42918},{42920,42920},{42922,42926},
{42928,42932},{42934,42934},{42936,42936},{42938,42938},{42940,42940},{42942,42942},{42944,42944},{42946,42946},
{42948,42951},{42953,42953},{42960,42960},{42966,42966},{42968,42968},{42997,42997},{65313,65338},
};
static const int sb_upper_ranges_n = (int)(sizeof(sb_upper_ranges)/sizeof(sb_upper_ranges[0]));
static const int sb_lower_ranges[][2] = {
{97,122},{170,170},{181,181},{186,186},{223,246},{248,255},{257,257},{259,259},
{261,261},{263,263},{265,265},{267,267},{269,269},{271,271},{273,273},{275,275},
{277,277},{279,279},{281,281},{283,283},{285,285},{287,287},{289,289},{291,291},
{293,293},{295,295},{297,297},{299,299},{301,301},{303,303},{305,305},{307,307},
{309,309},{311,312},{314,314},{316,316},{318,318},{320,320},{322,322},{324,324},
{326,326},{328,329},{331,331},{333,333},{335,335},{337,337},{339,339},{341,341},
{343,343},{345,345},{347,347},{349,349},{351,351},{353,353},{355,355},{357,357},
{359,359},{361,361},{363,363},{365,365},{367,367},{369,369},{371,371},{373,373},
{375,375},{378,378},{380,380},{382,384},{387,387},{389,389},{392,392},{396,397},
{402,402},{405,405},{409,411},{414,414},{417,417},{419,419},{421,421},{424,424},
{426,427},{429,429},{432,432},{436,436},{438,438},{441,442},{445,447},{454,454},
{457,457},{460,460},{462,462},{464,464},{466,466},{468,468},{470,470},{472,472},
{474,474},{476,477},{479,479},{481,481},{483,483},{485,485},{487,487},{489,489},
{491,491},{493,493},{495,496},{499,499},{501,501},{505,505},{507,507},{509,509},
{511,511},{513,513},{515,515},{517,517},{519,519},{521,521},{523,523},{525,525},
{527,527},{529,529},{531,531},{533,533},{535,535},{537,537},{539,539},{541,541},
{543,543},{545,545},{547,547},{549,549},{551,551},{553,553},{555,555},{557,557},
{559,559},{561,561},{563,569},{572,572},{575,576},{578,578},{583,583},{585,585},
{587,587},{589,589},{591,659},{661,696},{704,705},{736,740},{837,837},{881,881},
{883,883},{887,887},{890,893},{912,912},{940,974},{976,977},{981,983},{985,985},
{987,987},{989,989},{991,991},{993,993},{995,995},{997,997},{999,999},{1001,1001},
{1003,1003},{1005,1005},{1007,1011},{1013,1013},{1016,1016},{1019,1020},{1072,1119},{1121,1121},
{1123,1123},{1125,1125},{1127,1127},{1129,1129},{1131,1131},{1133,1133},{1135,1135},{1137,1137},
{1139,1139},{1141,1141},{1143,1143},{1145,1145},{1147,1147},{1149,1149},{1151,1151},{1153,1153},
{1163,1163},{1165,1165},{1167,1167},{1169,1169},{1171,1171},{1173,1173},{1175,1175},{1177,1177},
{1179,1179},{1181,1181},{1183,1183},{1185,1185},{1187,1187},{1189,1189},{1191,1191},{1193,1193},
{1195,1195},{1197,1197},{1199,1199},{1201,1201},{1203,1203},{1205,1205},{1207,1207},{1209,1209},
{1211,1211},{1213,1213},{1215,1215},{1218,1218},{1220,1220},{1222,1222},{1224,1224},{1226,1226},
{1228,1228},{1230,1231},{1233,1233},{1235,1235},{1237,1237},{1239,1239},{1241,1241},{1243,1243},
{1245,1245},{1247,1247},{1249,1249},{1251,1251},{1253,1253},{1255,1255},{1257,1257},{1259,1259},
{1261,1261},{1263,1263},{1265,1265},{1267,1267},{1269,1269},{1271,1271},{1273,1273},{1275,1275},
{1277,1277},{1279,1279},{1281,1281},{1283,1283},{1285,1285},{1287,1287},{1289,1289},{1291,1291},
{1293,1293},{1295,1295},{1297,1297},{1299,1299},{1301,1301},{1303,1303},{1305,1305},{1307,1307},
{1309,1309},{1311,1311},{1313,1313},{1315,1315},{1317,1317},{1319,1319},{1321,1321},{1323,1323},
{1325,1325},{1327,1327},{1376,1416},{4304,4346},{4348,4351},{5112,5117},{7296,7304},{7424,7615},
{7681,7681},{7683,7683},{7685,7685},{7687,7687},{7689,7689},{7691,7691},{7693,7693},{7695,7695},
{7697,7697},{7699,7699},{7701,7701},{7703,7703},{7705,7705},{7707,7707},{7709,7709},{7711,7711},
{7713,7713},{7715,7715},{7717,7717},{7719,7719},{7721,7721},{7723,7723},{7725,7725},{7727,7727},
{7729,7729},{7731,7731},{7733,7733},{7735,7735},{7737,7737},{7739,7739},{7741,7741},{7743,7743},
{7745,7745},{7747,7747},{7749,7749},{7751,7751},{7753,7753},{7755,7755},{7757,7757},{7759,7759},
{7761,7761},{7763,7763},{7765,7765},{7767,7767},{7769,7769},{7771,7771},{7773,7773},{7775,7775},
{7777,7777},{7779,7779},{7781,7781},{7783,7783},{7785,7785},{7787,7787},{7789,7789},{7791,7791},
{7793,7793},{7795,7795},{7797,7797},{7799,7799},{7801,7801},{7803,7803},{7805,7805},{7807,7807},
{7809,7809},{7811,7811},{7813,7813},{7815,7815},{7817,7817},{7819,7819},{7821,7821},{7823,7823},
{7825,7825},{7827,7827},{7829,7837},{7839,7839},{7841,7841},{7843,7843},{7845,7845},{7847,7847},
{7849,7849},{7851,7851},{7853,7853},{7855,7855},{7857,7857},{7859,7859},{7861,7861},{7863,7863},
{7865,7865},{7867,7867},{7869,7869},{7871,7871},{7873,7873},{7875,7875},{7877,7877},{7879,7879},
{7881,7881},{7883,7883},{7885,7885},{7887,7887},{7889,7889},{7891,7891},{7893,7893},{7895,7895},
{7897,7897},{7899,7899},{7901,7901},{7903,7903},{7905,7905},{7907,7907},{7909,7909},{7911,7911},
{7913,7913},{7915,7915},{7917,7917},{7919,7919},{7921,7921},{7923,7923},{7925,7925},{7927,7927},
{7929,7929},{7931,7931},{7933,7933},{7935,7943},{7952,7957},{7968,7975},{7984,7991},{8000,8005},
{8016,8023},{8032,8039},{8048,8061},{8064,8071},{8080,8087},{8096,8103},{8112,8116},{8118,8119},
{8126,8126},{8130,8132},{8134,8135},{8144,8147},{8150,8151},{8160,8167},{8178,8180},{8182,8183},
{8305,8305},{8319,8319},{8336,8348},{8458,8458},{8462,8463},{8467,8467},{8495,8495},{8500,8500},
{8505,8505},{8508,8509},{8518,8521},{8526,8526},{8560,8575},{8580,8580},{9424,9449},{11312,11359},
{11361,11361},{11365,11366},{11368,11368},{11370,11370},{11372,11372},{11377,11377},{11379,11380},{11382,11389},
{11393,11393},{11395,11395},{11397,11397},{11399,11399},{11401,11401},{11403,11403},{11405,11405},{11407,11407},
{11409,11409},{11411,11411},{11413,11413},{11415,11415},{11417,11417},{11419,11419},{11421,11421},{11423,11423},
{11425,11425},{11427,11427},{11429,11429},{11431,11431},{11433,11433},{11435,11435},{11437,11437},{11439,11439},
{11441,11441},{11443,11443},{11445,11445},{11447,11447},{11449,11449},{11451,11451},{11453,11453},{11455,11455},
{11457,11457},{11459,11459},{11461,11461},{11463,11463},{11465,11465},{11467,11467},{11469,11469},{11471,11471},
{11473,11473},{11475,11475},{11477,11477},{11479,11479},{11481,11481},{11483,11483},{11485,11485},{11487,11487},
{11489,11489},{11491,11492},{11500,11500},{11502,11502},{11507,11507},{11520,11557},{11559,11559},{11565,11565},
{42561,42561},{42563,42563},{42565,42565},{42567,42567},{42569,42569},{42571,42571},{42573,42573},{42575,42575},
{42577,42577},{42579,42579},{42581,42581},{42583,42583},{42585,42585},{42587,42587},{42589,42589},{42591,42591},
{42593,42593},{42595,42595},{42597,42597},{42599,42599},{42601,42601},{42603,42603},{42605,42605},{42625,42625},
{42627,42627},{42629,42629},{42631,42631},{42633,42633},{42635,42635},{42637,42637},{42639,42639},{42641,42641},
{42643,42643},{42645,42645},{42647,42647},{42649,42649},{42651,42653},{42787,42787},{42789,42789},{42791,42791},
{42793,42793},{42795,42795},{42797,42797},{42799,42801},{42803,42803},{42805,42805},{42807,42807},{42809,42809},
{42811,42811},{42813,42813},{42815,42815},{42817,42817},{42819,42819},{42821,42821},{42823,42823},{42825,42825},
{42827,42827},{42829,42829},{42831,42831},{42833,42833},{42835,42835},{42837,42837},{42839,42839},{42841,42841},
{42843,42843},{42845,42845},{42847,42847},{42849,42849},{42851,42851},{42853,42853},{42855,42855},{42857,42857},
{42859,42859},{42861,42861},{42863,42872},{42874,42874},{42876,42876},{42879,42879},{42881,42881},{42883,42883},
{42885,42885},{42887,42887},{42892,42892},{42894,42894},{42897,42897},{42899,42901},{42903,42903},{42905,42905},
{42907,42907},{42909,42909},{42911,42911},{42913,42913},{42915,42915},{42917,42917},{42919,42919},{42921,42921},
{42927,42927},{42933,42933},{42935,42935},{42937,42937},{42939,42939},{42941,42941},{42943,42943},{42945,42945},
{42947,42947},{42952,42952},{42954,42954},{42961,42961},{42963,42963},{42965,42965},{42967,42967},{42969,42969},
{42994,42996},{42998,42998},{43000,43002},{43824,43866},{43868,43881},{43888,43967},{64256,64262},{64275,64279},
{65345,65370},
};
static const int sb_lower_ranges_n = (int)(sizeof(sb_lower_ranges)/sizeof(sb_lower_ranges[0]));

static int sb_char_in(const int ranges[][2], int n, int ch) {
    return sb_in_ranges(ranges, n, ch);
}

void *spacebound_string_valueof_chars(void *chars) {
    if (!chars) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"value\" is null");
        return NULL;
    }
    array_header_t *header = chars;
    int32_t *elems = (int32_t *)ARRAY_DATA(chars);
    uint16_t *units = malloc(sizeof(uint16_t) * (size_t)(header->length > 0 ? header->length : 1));
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < header->length; i++) {
        units[i] = (uint16_t)elems[i];
    }
    string_t *out = string_from_units(units, header->length);
    free(units);
    return out;
}

// NumberFormatException.forCharSequence.
static void throw_for_range(void *text, int index) {
    string_t *s = text;
    size_t cap = (size_t)s->len + 64;
    char *buf = malloc(cap);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    snprintf(buf, cap, "Error at index %d in: \"%.*s\"", index, s->len, s->data);
    spacebound_throw_builtin("java/lang/NumberFormatException", buf);
    free(buf);
}

// Integer.parseInt(CharSequence, int, int, int).
int spacebound_integer_parse_range(void *cs, int begin, int end, int radix) {
    void *all = spacebound_cs_tostring(cs);
    if (spacebound_pending) {
        return 0;
    }
    if (begin < 0 || begin > end || end > string_units(all)) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, string_units(all));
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

int spacebound_character_is_iso_control(int ch) {
    return ch <= 0x9F && ch >= 0 && (ch >= 0x7F || ch <= 0x1F);
}

static void sb_put_escaped(void *sb, const char *bytes, int n) {
    for (int i = 0; i < n; i++) {
        char text[4];
        snprintf(text, sizeof(text), "%%%02X", (unsigned char)bytes[i]);
        sb_put(sb, text, 3);
    }
}

// URI.quote: percent-encode the ASCII outside the mask and, where the mask
// admits escapes, the spaces and controls beyond ASCII.
void *spacebound_uri_quote(void *text, long long low, long long high) {
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = text;
    void *sb = spacebound_sb_new();
    for (int i = 0; i < s->len;) {
        int k = seq_len_at(s->data + i, s->len - i);
        uint32_t cp = decode_seq(s->data + i, k);
        int plain;
        if (cp < 0x80) {
            unsigned long long mask = (unsigned long long)(cp < 64 ? low : high);
            plain = cp != 0 && (mask >> (cp & 63) & 1);
        } else {
            // The JVM tests UTF-16 units, and no surrogate is a space.
            plain = !(low & 1) || cp > 0xFFFF
                || !(spacebound_character_is_space_char((int)cp) || spacebound_character_is_iso_control((int)cp));
        }
        if (plain) {
            sb_put(sb, s->data + i, k);
        } else {
            sb_put_escaped(sb, s->data + i, k);
        }
        i += k;
    }
    return spacebound_sb_tostring(sb);
}

// URI.encode: percent-encode everything beyond ASCII, after normalizing.
void *spacebound_uri_encode(void *text) {
    string_t *s = text;
    void *sb = spacebound_sb_new();
    for (int i = 0; i < s->len;) {
        int k = seq_len_at(s->data + i, s->len - i);
        if (decode_seq(s->data + i, k) >= 0x300) {
            // Only text below the first combining mark is known to be
            // normalized already.
            spacebound_trap_unimplemented_jdk("java/text/Normalizer.normalize");
            return NULL;
        }
        if (k == 1) {
            sb_put(sb, s->data + i, 1);
        } else {
            sb_put_escaped(sb, s->data + i, k);
        }
        i += k;
    }
    return spacebound_sb_tostring(sb);
}

// Length of the UTF-8 sequence at p, or minus the number of bytes the JDK's
// decoder replaces with one U+FFFD.
static int utf8_decode_step(const unsigned char *p, int left) {
    unsigned b1 = p[0];
    if (b1 < 0x80) {
        return 1;
    }
    if (b1 >= 0xC2 && b1 <= 0xDF) {
        return left < 2 || (p[1] & 0xC0) != 0x80 ? -1 : 2;
    }
    if ((b1 & 0xF0) == 0xE0) {
        if (left > 1 && ((b1 == 0xE0 && (p[1] & 0xE0) == 0x80) || (p[1] & 0xC0) != 0x80)) {
            return -1;
        }
        if (left < 3) {
            return -left;
        }
        if ((p[2] & 0xC0) != 0x80) {
            return -2;
        }
        // An encoded surrogate.
        return b1 == 0xED && p[1] >= 0xA0 ? -3 : 3;
    }
    if ((b1 & 0xF8) == 0xF0) {
        if (left > 1
            && (b1 > 0xF4 || (b1 == 0xF0 && p[1] < 0x90) || (b1 == 0xF4 && p[1] > 0x8F)
                || (p[1] & 0xC0) != 0x80)) {
            return -1;
        }
        if (left > 2 && (p[2] & 0xC0) != 0x80) {
            return -2;
        }
        if (left < 4) {
            return -left;
        }
        return (p[3] & 0xC0) != 0x80 ? -3 : 4;
    }
    return -1;
}

static void sb_put_decoded(void *sb, const unsigned char *p, int n) {
    for (int i = 0; i < n;) {
        int k = utf8_decode_step(p + i, n - i);
        if (k > 0) {
            sb_put(sb, (const char *)p + i, k);
        } else {
            sb_put(sb, "\xEF\xBF\xBD", 3);
            k = -k;
        }
        i += k;
    }
}

// URI.decode: each run of escapes is one UTF-8 text. The parser has checked
// that two hex digits follow every percent sign.
void *spacebound_uri_decode(void *text, int keep_in_brackets) {
    if (!text) {
        return NULL;
    }
    string_t *s = text;
    if (!memchr(s->data, '%', (size_t)s->len)) {
        return s;
    }
    void *sb = spacebound_sb_new();
    unsigned char *run = malloc((size_t)s->len);
    if (!run) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int in_brackets = 0;
    for (int i = 0; i < s->len;) {
        char c = s->data[i];
        in_brackets = c == '[' || (in_brackets && c != ']');
        if (c != '%' || (in_brackets && keep_in_brackets)) {
            sb_put(sb, &c, 1);
            i++;
            continue;
        }
        int n = 0;
        for (; i + 2 < s->len && s->data[i] == '%'; i += 3) {
            run[n++] = (unsigned char)(spacebound_character_digit((unsigned char)s->data[i + 1], 16) << 4
                | spacebound_character_digit((unsigned char)s->data[i + 2], 16));
        }
        sb_put_decoded(sb, run, n);
        if (n == 0) {
            break;
        }
    }
    free(run);
    return spacebound_sb_tostring(sb);
}

// ParseUtil.decode, for the path of a file URL. Unlike URI.decode it meets
// text no parser has checked, and it rejects escapes that are not UTF-8.
void *spacebound_url_decode(void *text) {
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = text;
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
    void *sb = spacebound_sb_new();
    unsigned char *run = malloc((size_t)n + 1);
    if (!run) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < n && !spacebound_pending;) {
        if (units[i] != '%') {
            spacebound_sb_append_char(sb, units[i++]);
            continue;
        }
        int count = 0;
        for (; i < n && units[i] == '%'; i += 3) {
            if (i + 3 > n) {
                char buf[96];
                snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", i + 1, i + 3, n);
                spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
                break;
            }
            // parseInt reads the two characters, so a sign counts as one.
            int first = units[i + 1];
            int high = first == '+' || first == '-' ? 0 : spacebound_character_digit(first, 16);
            int low = spacebound_character_digit(units[i + 2], 16);
            if (high < 0 || low < 0) {
                spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
                break;
            }
            int value = high << 4 | low;
            run[count++] = (unsigned char)(first == '-' ? -value : value);
        }
        for (int k = 0; k < count && !spacebound_pending;) {
            int step = utf8_decode_step(run + k, count - k);
            if (step < 0) {
                spacebound_throw_builtin(
                    "java/lang/IllegalArgumentException", "Error decoding percent encoded characters");
                break;
            }
            sb_put(sb, (const char *)run + k, step);
            k += step;
        }
    }
    free(run);
    free(units);
    return spacebound_pending ? NULL : spacebound_sb_tostring(sb);
}

// URL.lookupViaProviders finds nothing: there is no service loader. The JVM
// has handlers of its own for these protocols, so failing as if the protocol
// were unknown would be wrong.
void *spacebound_url_handler_provider(void *protocol) {
    static const char *const known[] = {"http", "https", "ftp", "mailto", "jmod"};
    string_t *s = protocol;
    for (size_t i = 0; i < sizeof(known) / sizeof(known[0]); i++) {
        if ((size_t)s->len == strlen(known[i]) && memcmp(s->data, known[i], (size_t)s->len) == 0) {
            char what[64];
            snprintf(what, sizeof(what), "java/net/URL for %s", known[i]);
            spacebound_trap_unimplemented_jdk(what);
        }
    }
    return NULL;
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
    if (s->len == 0) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "For input string: \"\"");
        return 0;
    }
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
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

long long spacebound_long_parse_radix(void *sv, int radix) {
    // Reuse the int parser's validation by parsing into 64 bits here.
    if (radix < 2 || radix > 36 || !sv) {
        int ignored = spacebound_integer_parse_radix(sv, radix);
        (void)ignored;
        return 0;
    }
    string_t *s = sv;
    if (s->len == 0) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "For input string: \"\"");
        return 0;
    }
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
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
    return spacebound_new_string(buf, n);
}

int spacebound_integer_highest_one(int v) {
    unsigned u = (unsigned)v;
    if (u == 0) {
        return 0;
    }
    u |= u >> 1;
    u |= u >> 2;
    u |= u >> 4;
    u |= u >> 8;
    u |= u >> 16;
    return (int)(u - (u >> 1));
}

int spacebound_integer_nlz(int v) {
    return v == 0 ? 32 : __builtin_clz((unsigned)v);
}

int spacebound_integer_signum(int v) {
    return (v >> 31) | (int)((unsigned)(-v) >> 31);
}

int spacebound_integer_compare(int a, int b) {
    return (a > b) - (a < b);
}

void *spacebound_double_tostring(unsigned long long bits) {
    return spacebound_string_valueof_double(bits);
}

void *spacebound_float_tostring(unsigned bits) {
    return spacebound_string_valueof_float(bits);
}

int spacebound_double_is_finite(unsigned long long bits) {
    return (bits & 0x7ff0000000000000ull) != 0x7ff0000000000000ull;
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

int spacebound_sb_last_indexof(void *sb, void *part) {
    if (!sb || !part) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    return spacebound_string_last_indexof_str(spacebound_sb_tostring(sb), part);
}

int spacebound_sb_indexof_from(void *sb, void *part, int from) {
    if (!sb || !part) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    return spacebound_string_indexof_str(spacebound_sb_tostring(sb), part, from);
}

int spacebound_sb_compare(void *sb, void *other) {
    if (!other) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read field \"value\" because \"another\" is null");
        return 0;
    }
    spacebound_check_cast(other, "java/lang/StringBuilder");
    if (spacebound_pending) {
        return 0;
    }
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_compare(spacebound_sb_tostring(sb), spacebound_sb_tostring(other));
}

void spacebound_arrays_sort_long(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    array_header_t *header = array;
    int64_t *slots = (int64_t *)ARRAY_DATA(array);
    for (int i = 1; i < header->length; i++) {
        int64_t key = slots[i];
        int j = i - 1;
        while (j >= 0 && slots[j] > key) {
            slots[j + 1] = slots[j];
            j--;
        }
        slots[j + 1] = key;
    }
}

static unsigned long long double_to_long_bits(unsigned long long bits) {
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
        if (double_to_long_bits(ea[i]) != double_to_long_bits(eb[i])) {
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

int spacebound_character_is_upper(int ch) {
    if (ch > 0xffff) {
        return sb_in_ranges(sb_supp_is_upper, sb_supp_is_upper_n, ch);
    }
    return sb_char_in(sb_upper_ranges, sb_upper_ranges_n, ch);
}

int spacebound_character_is_lower(int ch) {
    if (ch > 0xffff) {
        return sb_in_ranges(sb_supp_is_lower, sb_supp_is_lower_n, ch);
    }
    return sb_char_in(sb_lower_ranges, sb_lower_ranges_n, ch);
}

int spacebound_character_digit(int ch, int radix) {
    if (radix < 2 || radix > 36) {
        return -1;
    }
    int v = -1;
    if (ch >= '0' && ch <= '9') v = ch - '0';
    else if (ch >= 'a' && ch <= 'z') v = ch - 'a' + 10;
    else if (ch >= 'A' && ch <= 'Z') v = ch - 'A' + 10;
    else {
        for (int i = 0; i < sb_digit_ranges_n; i++) {
            if (ch >= sb_digit_ranges[i][0] && ch <= sb_digit_ranges[i][1]) {
                v = (ch - sb_digit_ranges[i][0]) % 10;
                break;
            }
        }
    }
    return (v >= 0 && v < radix) ? v : -1;
}

int spacebound_character_numeric(int ch) {
    int d = spacebound_character_digit(ch, 10);
    if (d >= 0) {
        return d;
    }
    ch &= 0xffff;
    if (ch >= 'a' && ch <= 'z') return ch - 'a' + 10;
    if (ch >= 'A' && ch <= 'Z') return ch - 'A' + 10;
    if (ch >= 0xFF41 && ch <= 0xFF5A) return ch - 0xFF41 + 10;
    if (ch >= 0xFF21 && ch <= 0xFF3A) return ch - 0xFF21 + 10;
    return -1;
}

unsigned spacebound_math_signum_f(unsigned bits) {
    float a;
    memcpy(&a, &bits, sizeof(a));
    float r = a > 0 ? 1.0f : (a < 0 ? -1.0f : a);
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

unsigned long long spacebound_math_copysign(unsigned long long ab, unsigned long long bb) {
    double a = bits_d(ab);
    double b = bits_d(bb);
    return d_bits(copysign(a, b));
}

unsigned long long spacebound_math_scalb(unsigned long long bits, int scale) {
    return d_bits(scalbn(bits_d(bits), scale));
}

int spacebound_string_last_indexof_char(void *sv, int ch, int from) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    string_t *s = sv;
    int n = string_unit_len(s);
    if (from < 0) {
        return -1;
    }
    if (from >= n) {
        from = n - 1;
    }
    if (ch >= 0 && ch < 0x10000) {
        for (int i = from; i >= 0; i--) {
            if (string_unit_at_s(s, i) == ch) {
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
    for (int i = from - 1; i >= 0; i--) {
        if (string_unit_at_s(s, i) == hi && i + 1 < n && string_unit_at_s(s, i + 1) == lo) {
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
    if (toffset < 0 || ooffset < 0 || len < 0 || toffset > string_unit_len(s) - len
        || ooffset > string_unit_len(o) - len) {
        return 0;
    }
    int sn = 0, on = 0;
    uint16_t *su = utf16_units(s->data, s->len, &sn);
    uint16_t *ou = utf16_units(o->data, o->len, &on);
    int same = string_compare_ci_units(su, toffset, len, ou, ooffset, len) == 0;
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
    int32_t *elems = (int32_t *)ARRAY_DATA(chars);
    uint16_t *units = malloc(sizeof(uint16_t) * (size_t)(count > 0 ? count : 1));
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < count; i++) {
        units[i] = (uint16_t)elems[offset + i];
    }
    string_t *out = string_from_units(units, count);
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
    uint16_t *units = utf16_units(s->data, s->len, &units_n);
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
            while (drop < line_len && drop < limit && unit_is_java_whitespace(units[start + drop])) {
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
            while (drop < line_len && drop < limit && unit_is_java_whitespace(units[start + drop])) {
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
    string_t *made = string_from_units(out, w);
    free(out);
    free(units);
    return made;
}

int spacebound_math_floor_div_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        return INT_MIN;
    }
    int q = a / b;
    int r = a % b;
    if (r != 0 && ((a < 0) != (b < 0))) {
        q--;
    }
    return q;
}

int spacebound_math_floor_mod_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (b == -1) {
        return 0;
    }
    int r = a % b;
    if (r != 0 && ((a < 0) != (b < 0))) {
        r += b;
    }
    return r;
}

long long spacebound_math_floor_div_l(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == LLONG_MIN && b == -1) {
        return LLONG_MIN;
    }
    long long q = a / b;
    long long r = a % b;
    if (r != 0 && ((a < 0) != (b < 0))) {
        q--;
    }
    return q;
}

long long spacebound_math_floor_mod_l(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (b == -1) {
        return 0;
    }
    long long r = a % b;
    if (r != 0 && ((a < 0) != (b < 0))) {
        r += b;
    }
    return r;
}

int spacebound_math_mul_exact_i(int a, int b) {
    long long r = (long long)a * (long long)b;
    if (r < -2147483647LL - 1 || r > 2147483647LL) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
        return 0;
    }
    return (int)r;
}

void *spacebound_long_to_hex(long long v) {
    char buf[20];
    int n = snprintf(buf, sizeof(buf), "%llx", (unsigned long long)v);
    return spacebound_new_string(buf, n);
}

void *spacebound_boolean_valueof_str(void *s) {
    int v = spacebound_boolean_parse(s);
    return spacebound_boolean_valueof(v);
}

void *spacebound_character_tostring(int ch) {
    return spacebound_string_valueof_char(ch);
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

int spacebound_double_compare(unsigned long long ab, unsigned long long bb) {
    double a = bits_d(ab);
    double b = bits_d(bb);
    if (a < b) return -1;
    if (a > b) return 1;
    long long abit = (long long)double_to_long_bits(ab);
    long long bbit = (long long)double_to_long_bits(bb);
    return (abit == bbit) ? 0 : (abit < bbit ? -1 : 1);
}

int spacebound_integer_parse_unsigned(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    if (s->len == 0) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "For input string: \"\"");
        return 0;
    }
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)s->len + 64;
        char *buf = malloc(cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", s->len, s->data);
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
            size_t cap = (size_t)s->len + 80;
            char *buf = malloc(cap);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            snprintf(buf, cap, "String value %.*s exceeds range of unsigned int.", s->len, s->data);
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
    return intern_insert(s, intern_hash(s->data, s->len));
}

int spacebound_string_code_point_before(void *sv, int index) {
    string_t *s = sv;
    int n = string_unit_len(s);
    if (index < 1 || index > n) {
        throw_string_index(index - 1, n);
        return 0;
    }
    int ch = string_unit_at_s(s, index - 1);
    if (ch >= 0xDC00 && ch <= 0xDFFF && index >= 2) {
        int hi = string_unit_at_s(s, index - 2);
        if (hi >= 0xD800 && hi <= 0xDBFF) {
            return 0x10000 + ((hi - 0xD800) << 10) + (ch - 0xDC00);
        }
    }
    return ch;
}

int spacebound_string_code_point_count(void *sv, int begin, int end) {
    string_t *s = sv;
    int n = string_unit_len(s);
    if (begin < 0 || end > n || begin > end) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, n);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    int count = 0;
    for (int i = begin; i < end; i++) {
        int ch = string_unit_at_s(s, i);
        if (ch >= 0xD800 && ch <= 0xDBFF && i + 1 < end) {
            int lo = string_unit_at_s(s, i + 1);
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
    int n = string_unit_len(s);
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
            int ch = string_unit_at_s(s, i);
            i++;
            if (ch >= 0xD800 && ch <= 0xDBFF && i < n) {
                int lo = string_unit_at_s(s, i);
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
            int ch = string_unit_at_s(s, i);
            if (ch >= 0xDC00 && ch <= 0xDFFF && i > 0) {
                int hi = string_unit_at_s(s, i - 1);
                if (hi >= 0xD800 && hi <= 0xDBFF) {
                    i--;
                }
            }
        }
    }
    return i;
}

void spacebound_sb_insert_char(void *sb, int offset, int ch) {
    void *text = spacebound_string_valueof_char(ch);
    spacebound_sb_insert_string(sb, offset, text);
}

void spacebound_sb_append_code_point(void *sb, int cp) {
    if (cp < 0 || cp > 0x10FFFF) {
        char buf[80];
        snprintf(buf, sizeof(buf), "Not a valid Unicode code point: 0x%X", cp);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    if (cp < 0x10000) {
        spacebound_sb_append_char(sb, cp);
        return;
    }
    spacebound_sb_append_char(sb, 0xD800 + ((cp - 0x10000) >> 10));
    spacebound_sb_append_char(sb, 0xDC00 + ((cp - 0x10000) & 0x3FF));
}

static void throw_overflow(void) {
    spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
}

int spacebound_math_add_exact_i(int a, int b) {
    int r;
    if (__builtin_add_overflow(a, b, &r)) {
        throw_overflow();
        return 0;
    }
    return r;
}

long long spacebound_math_add_exact_l(long long a, long long b) {
    long long r;
    if (__builtin_add_overflow(a, b, &r)) {
        throw_overflow();
        return 0;
    }
    return r;
}

int spacebound_math_sub_exact_i(int a, int b) {
    int r;
    if (__builtin_sub_overflow(a, b, &r)) {
        throw_overflow();
        return 0;
    }
    return r;
}

long long spacebound_math_sub_exact_l(long long a, long long b) {
    long long r;
    if (__builtin_sub_overflow(a, b, &r)) {
        throw_overflow();
        return 0;
    }
    return r;
}

long long spacebound_math_mul_exact_l(long long a, long long b) {
    long long r;
    if (__builtin_mul_overflow(a, b, &r)) {
        throw_overflow();
        return 0;
    }
    return r;
}

int spacebound_math_to_int_exact(long long v) {
    if (v < INT_MIN || v > INT_MAX) {
        throw_overflow();
        return 0;
    }
    return (int)v;
}

int spacebound_math_abs_exact_i(int a) {
    if (a == INT_MIN) {
        spacebound_throw_builtin("java/lang/ArithmeticException",
            "Overflow to represent absolute value of Integer.MIN_VALUE");
        return 0;
    }
    return a < 0 ? -a : a;
}

long long spacebound_math_abs_exact_l(long long a) {
    if (a == LLONG_MIN) {
        spacebound_throw_builtin("java/lang/ArithmeticException",
            "Overflow to represent absolute value of Long.MIN_VALUE");
        return 0;
    }
    return a < 0 ? -a : a;
}

int spacebound_math_inc_exact_i(int a) {
    return spacebound_math_add_exact_i(a, 1);
}

long long spacebound_math_inc_exact_l(long long a) {
    return spacebound_math_add_exact_l(a, 1);
}

int spacebound_math_dec_exact_i(int a) {
    return spacebound_math_sub_exact_i(a, 1);
}

long long spacebound_math_dec_exact_l(long long a) {
    return spacebound_math_sub_exact_l(a, 1);
}

int spacebound_math_neg_exact_i(int a) {
    return spacebound_math_sub_exact_i(0, a);
}

long long spacebound_math_neg_exact_l(long long a) {
    return spacebound_math_sub_exact_l(0, a);
}

int spacebound_math_ceil_div_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        return INT_MIN;
    }
    int q = a / b;
    int r = a % b;
    if (r != 0 && ((a < 0) == (b < 0))) {
        q++;
    }
    return q;
}

int spacebound_math_ceil_mod_i(int a, int b) {
    int q = spacebound_math_ceil_div_i(a, b);
    if (spacebound_pending) {
        return 0;
    }
    // Match Java int multiply wrap, including ceilDiv(MIN_VALUE, -1) * -1.
    return (int)((unsigned)a - (unsigned)q * (unsigned)b);
}

int spacebound_math_clamp_lii(long long v, int lo, int hi) {
    if (lo > hi) {
        char buf[64];
        snprintf(buf, sizeof(buf), "%d > %d", lo, hi);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return 0;
    }
    if (v < lo) return lo;
    if (v > hi) return hi;
    return (int)v;
}

unsigned spacebound_math_copysign_f(unsigned ab, unsigned bb) {
    float a, b;
    memcpy(&a, &ab, sizeof(a));
    memcpy(&b, &bb, sizeof(b));
    float r = copysignf(a, b);
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

unsigned long long spacebound_math_rint(unsigned long long bits) {
    return d_bits(nearbyint(bits_d(bits)));
}

unsigned long long spacebound_math_ulp(unsigned long long bits) {
    double a = bits_d(bits);
    if (isnan(a)) {
        return bits;
    }
    if (isinf(a)) {
        return d_bits(INFINITY);
    }
    if (a == 0.0) {
        return d_bits(0x1.0p-1074);
    }
    int exp = ilogb(a);
    if (exp < -1022) {
        exp = -1022;
    }
    return d_bits(scalbn(1.0, exp - 52));
}

int spacebound_math_get_exponent(unsigned long long bits) {
    // Math.getExponent reads the stored exponent field. Subnormals report -1023.
    return (int)((bits >> 52) & 0x7ff) - 1023;
}

unsigned long long spacebound_math_next_up(unsigned long long bits) {
    return d_bits(nextafter(bits_d(bits), INFINITY));
}

unsigned long long spacebound_math_next_down(unsigned long long bits) {
    return d_bits(nextafter(bits_d(bits), -INFINITY));
}

unsigned long long spacebound_math_next_after(unsigned long long bits, unsigned long long dir) {
    return d_bits(nextafter(bits_d(bits), bits_d(dir)));
}

unsigned long long spacebound_math_fma(unsigned long long a, unsigned long long b, unsigned long long c) {
    return d_bits(fma(bits_d(a), bits_d(b), bits_d(c)));
}

unsigned long long spacebound_math_ieee_rem(unsigned long long a, unsigned long long b) {
    return d_bits(remainder(bits_d(a), bits_d(b)));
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
    return spacebound_new_string(buf, n);
}

void *spacebound_integer_to_unsigned(int v, int radix) {
    return unsigned_text((unsigned)v, radix, 32);
}

void *spacebound_long_to_unsigned(long long v, int radix) {
    return unsigned_text((unsigned long long)v, radix, 64);
}

int spacebound_integer_compare_unsigned(int a, int b) {
    unsigned ua = (unsigned)a;
    unsigned ub = (unsigned)b;
    return ua < ub ? -1 : ua > ub ? 1 : 0;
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

int spacebound_integer_reverse(int v) {
    unsigned x = (unsigned)v;
    x = ((x & 0x55555555u) << 1) | ((x >> 1) & 0x55555555u);
    x = ((x & 0x33333333u) << 2) | ((x >> 2) & 0x33333333u);
    x = ((x & 0x0f0f0f0fu) << 4) | ((x >> 4) & 0x0f0f0f0fu);
    x = (x << 24) | ((x & 0xff00u) << 8) | ((x >> 8) & 0xff00u) | (x >> 24);
    return (int)x;
}

int spacebound_integer_reverse_bytes(int v) {
    unsigned x = (unsigned)v;
    x = (x << 24) | ((x & 0xff00u) << 8) | ((x >> 8) & 0xff00u) | (x >> 24);
    return (int)x;
}

int spacebound_integer_rotate_left(int v, int d) {
    unsigned x = (unsigned)v;
    d &= 31;
    return (int)((x << d) | (x >> ((32 - d) & 31)));
}

int spacebound_integer_rotate_right(int v, int d) {
    unsigned x = (unsigned)v;
    d &= 31;
    return (int)((x >> d) | (x << ((32 - d) & 31)));
}

int spacebound_long_compare_unsigned(long long a, long long b) {
    unsigned long long ua = (unsigned long long)a;
    unsigned long long ub = (unsigned long long)b;
    return ua < ub ? -1 : ua > ub ? 1 : 0;
}

int spacebound_long_bitcount(long long v) {
    return __builtin_popcountll((unsigned long long)v);
}

long long spacebound_long_reverse(long long v) {
    unsigned long long x = (unsigned long long)v;
    x = ((x & 0x5555555555555555ull) << 1) | ((x >> 1) & 0x5555555555555555ull);
    x = ((x & 0x3333333333333333ull) << 2) | ((x >> 2) & 0x3333333333333333ull);
    x = ((x & 0x0f0f0f0f0f0f0f0full) << 4) | ((x >> 4) & 0x0f0f0f0f0f0f0f0full);
    x = ((x & 0x00ff00ff00ff00ffull) << 8) | ((x >> 8) & 0x00ff00ff00ff00ffull);
    x = (x << 48) | ((x & 0xffff0000ull) << 16) | ((x >> 16) & 0xffff0000ull) | (x >> 48);
    return (long long)x;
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
    string_t *text = string_from_units(buf, w);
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
    if (s->len == 0) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Zero length string");
        return 0;
    }
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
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
    if (s->len == 0) {
        throw_for_input(s, radix);
        return 0;
    }
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)s->len + 64;
        char *buf = malloc(cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", s->len, s->data);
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
            size_t cap = (size_t)s->len + 96;
            char *buf = malloc(cap);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            if (radix == 10) {
                snprintf(buf, cap, "String value %.*s exceeds range of unsigned int.", s->len, s->data);
            } else {
                snprintf(buf, cap, "String value %.*s exceeds range of unsigned int.", s->len, s->data);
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
    if (s->len == 0) {
        throw_for_input(s, 10);
        return 0;
    }
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)s->len + 64;
        char *buf = malloc(cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", s->len, s->data);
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
            size_t cap = (size_t)s->len + 96;
            char *buf = malloc(cap);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            snprintf(buf, cap, "String value %.*s exceeds range of unsigned long.", s->len, s->data);
            spacebound_throw_builtin("java/lang/NumberFormatException", buf);
            free(buf);
            return 0;
        }
        acc = acc * 10ull + (unsigned)digit;
    }
    free(units);
    return (long long)acc;
}

int spacebound_float_is_infinite(unsigned bits) {
    return (bits & 0x7fffffffu) == 0x7f800000u;
}

int spacebound_float_is_finite(unsigned bits) {
    return (bits & 0x7f800000u) != 0x7f800000u;
}

int spacebound_boolean_compare(int a, int b) {
    int x = a != 0;
    int y = b != 0;
    return x == y ? 0 : (x ? 1 : -1);
}

void *spacebound_character_tostring_cp(int cp) {
    if (cp < 0 || cp > 0x10FFFF) {
        char buf[80];
        snprintf(buf, sizeof(buf), "Not a valid Unicode code point: 0x%X", cp);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return NULL;
    }
    uint16_t units[2];
    int n = 1;
    if (cp < 0x10000) {
        units[0] = (uint16_t)cp;
    } else {
        units[0] = (uint16_t)(0xD800 + ((cp - 0x10000) >> 10));
        units[1] = (uint16_t)(0xDC00 + ((cp - 0x10000) & 0x3FF));
        n = 2;
    }
    return string_from_units(units, n);
}

int spacebound_character_char_count(int cp) {
    return cp >= 0x10000 ? 2 : 1;
}

int spacebound_character_is_bmp(int cp) {
    return cp >= 0 && cp <= 0xFFFF;
}

int spacebound_character_is_supp(int cp) {
    return cp >= 0x10000 && cp <= 0x10FFFF;
}

int spacebound_character_is_surrogate(int ch) {
    ch &= 0xffff;
    return ch >= 0xD800 && ch <= 0xDFFF;
}

int spacebound_character_is_letter_or_digit(int ch) {
    return spacebound_character_is_letter(ch) || spacebound_character_is_digit(ch);
}

int spacebound_character_compare(int a, int b) {
    return (a & 0xffff) - (b & 0xffff);
}

void *spacebound_character_to_chars(int cp) {
    if (cp < 0 || cp > 0x10FFFF) {
        char buf[80];
        snprintf(buf, sizeof(buf), "Not a valid Unicode code point: 0x%X", cp);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return NULL;
    }
    int n = cp >= 0x10000 ? 2 : 1;
    void *array = spacebound_new_primitive_array('C', n);
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    if (n == 1) {
        slots[0] = cp;
    } else {
        slots[0] = 0xD800 + ((cp - 0x10000) >> 10);
        slots[1] = 0xDC00 + ((cp - 0x10000) & 0x3FF);
    }
    return array;
}

int spacebound_arrays_hash(void *array) {
    if (!array) {
        return 0;
    }
    array_header_t *header = array;
    const char *name = header->cls ? header->cls->name : "";
    unsigned result = 1;
    if (strcmp(name, "[Z") == 0) {
        int32_t *slots = (int32_t *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            result = 31u * result + (slots[i] ? 1231u : 1237u);
        }
    } else if (strcmp(name, "[B") == 0 || strcmp(name, "[S") == 0 || strcmp(name, "[C") == 0
        || strcmp(name, "[I") == 0) {
        int32_t *slots = (int32_t *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            int v = slots[i];
            if (name[1] == 'B') v = (int)(signed char)v;
            if (name[1] == 'S') v = (int)(short)v;
            if (name[1] == 'C') v = v & 0xffff;
            result = 31u * result + (unsigned)v;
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
            unsigned long long v = double_to_long_bits(slots[i]);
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
    array_header_t *header = array;
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    for (int i = 1; i < header->length; i++) {
        int key = (signed char)slots[i];
        int j = i - 1;
        while (j >= 0 && (signed char)slots[j] > key) {
            slots[j + 1] = slots[j];
            j--;
        }
        slots[j + 1] = key;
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
    const char *value = getenv(s->data);
    if (!value) {
        return NULL;
    }
    return spacebound_new_string(value, (int)strlen(value));
}

// ---------------------------------------------------------------------------
// Remaining ordinary APIs: regex replace, indent, charsets, Optional lambdas,
// Arrays deep/compare, Character tables, and Runtime.getRuntime.
// ---------------------------------------------------------------------------

static int sb_title_map(int ch) {
    int lo = 0;
    int hi = sb_title_n - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        if (ch < sb_title_from[mid]) {
            hi = mid - 1;
        } else if (ch > sb_title_from[mid]) {
            lo = mid + 1;
        } else {
            return sb_title_to[mid];
        }
    }
    return -1;
}

int spacebound_character_get_type(int ch) {
    if (ch >= 0 && ch < 65536) {
        return sb_bmp_type[ch];
    }
    if (ch < 0 || ch > 0x10ffff) {
        return 0;
    }
    int lo = 0;
    int hi = sb_supp_type_n - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        if (ch < sb_supp_type[mid][0]) {
            hi = mid - 1;
        } else if (ch > sb_supp_type[mid][1]) {
            lo = mid + 1;
        } else {
            return sb_supp_type[mid][2];
        }
    }
    return 0;
}

int spacebound_character_is_defined(int ch) {
    return spacebound_character_get_type(ch) != 0;
}

int spacebound_character_for_digit(int digit, int radix) {
    if (digit >= radix || digit < 0) {
        return 0;
    }
    if (radix < 2 || radix > 36) {
        return 0;
    }
    if (digit < 10) {
        return '0' + digit;
    }
    return 'a' - 10 + digit;
}

int spacebound_character_is_id_start(int ch) {
    return sb_in_ranges(sb_id_start, sb_id_start_n, ch);
}

int spacebound_character_is_id_part(int ch) {
    return sb_in_ranges(sb_id_part, sb_id_part_n, ch);
}

int spacebound_character_is_space_char(int ch) {
    int type = spacebound_character_get_type(ch);
    return type == 12 || type == 13 || type == 14;
}

int spacebound_character_is_title(int ch) {
    return spacebound_character_get_type(ch) == 3;
}

int spacebound_character_to_title(int ch) {
    if (ch < 0 || ch > 0x10ffff) {
        return ch;
    }
    // A titlecase letter is already its own titlecase mapping.
    if (spacebound_character_get_type(ch) == 3) {
        return ch;
    }
    if (ch > 0xffff) {
        return spacebound_character_upper(ch);
    }
    int mapped = sb_title_map(ch);
    if (mapped >= 0) {
        return mapped;
    }
    return spacebound_character_upper(ch);
}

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

void spacebound_runtime_add_hook(void *runtime, void *thread) {
    (void)runtime;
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
        t->run_slot = spacebound_slot_run;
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

// Runs the hooks side by side and waits for them. The launcher calls this
// after main, and System.exit does.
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
        spacebound_thread_start(hook->thread, hook->thread->run_slot);
    }
    for (shutdown_hook_t *hook = shutdown_hooks; hook; hook = hook->next) {
        spacebound_thread_join(hook->thread);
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

static int sam_call_int(void *fn, int slot, void *arg) {
    void *entry = sam_target(fn, slot);
    if (!entry || spacebound_pending) {
        return 0;
    }
    int (*pred)(void *, void *) = (int (*)(void *, void *))entry;
    return pred(fn, arg);
}

// The IDENTITY_FINISH stand-in singleton, for the characteristics scan.
static void *identity_finish_value(void) {
    struct enum_binding *b = find_enum_binding_n(
        &spacebound_Collector_Characteristics_class, "IDENTITY_FINISH", 15);
    if (!b) {
        return NULL;
    }
    return enum_binding_value(b);
}

void spacebound_trap_builtin_call(void *recv, const char *method);
void spacebound_check_astore(void *array, void *value);
int spacebound_integer_intvalue(void *box);

// ---------------------------------------------------------------------------
// java.util.stream (sequential reference streams).
//
// A stream is a linked list of stages: one source, then one node per
// intermediate operation. Nothing runs until a terminal operation wraps the
// stages in a chain of sinks and pulls elements through it one at a time, so
// callbacks interleave and short-circuit in the JDK's order. As in the JDK,
// a stage can be linked or consumed once; a second use throws
// IllegalStateException.
//
// Every callback can leave an exception pending. Each step checks for it and
// unwinds without touching the remaining elements.
// ---------------------------------------------------------------------------

typedef enum {
    STAGE_EMPTY,
    STAGE_SINGLE,
    STAGE_ARRAY,
    STAGE_COLLECTION,
    STAGE_SPLITERATOR,
    STAGE_FILTER,
    STAGE_MAP,
    STAGE_MAP_TO_INT, // to boxes of the ints
    STAGE_FLAT_MAP,
    STAGE_DISTINCT,
    STAGE_SORTED,
    STAGE_SKIP,
} stream_stage_kind_t;

typedef struct spacebound_stream_obj {
    spacebound_class_t *cls;
    stream_stage_kind_t kind;
    int linked_or_consumed;
    struct spacebound_stream_obj *upstream; // NULL for a source
    void *arg; // element, array, collection, spliterator, or callback
    int slot; // callback slot, Collection.iterator, or Spliterator.tryAdvance
    int has_next_slot;
    int next_slot;
    long long skip;
    struct close_handler *close_handlers; // of a source, last one first
} spacebound_stream_obj_t;

typedef struct close_handler {
    struct close_handler *before;
    void *runnable;
    void *run_slot; // an int, in a word because the collector scans these
} close_handler_t;

static spacebound_stream_obj_t *stream_new(
    stream_stage_kind_t kind, spacebound_stream_obj_t *upstream, void *arg, int slot) {
    spacebound_stream_obj_t *s = spacebound_alloc(sizeof(spacebound_stream_obj_t));
    s->cls = &spacebound_Stream_class;
    s->kind = kind;
    s->upstream = upstream;
    s->arg = arg;
    s->slot = slot;
    return s;
}

// Every Stream in the image comes from this file. A foreign implementation
// (such as a Proxy) has none of these fields, so stop instead of misreading it.
static spacebound_stream_obj_t *stream_check(void *stream) {
    if (!stream) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (*(spacebound_class_t **)stream != &spacebound_Stream_class
        && *(spacebound_class_t **)stream != &spacebound_IntStream_class) {
        spacebound_trap_unimplemented_jdk("a user-defined java/util/stream/Stream");
    }
    return stream;
}

static int stream_claim(spacebound_stream_obj_t *s) {
    if (s->linked_or_consumed) {
        spacebound_throw_builtin(
            "java/lang/IllegalStateException",
            "stream has already been operated upon or closed");
        return 0;
    }
    s->linked_or_consumed = 1;
    return 1;
}

static void *stream_link(void *stream, stream_stage_kind_t kind, void *arg, int slot) {
    spacebound_stream_obj_t *up = stream_check(stream);
    if (!up || !stream_claim(up)) {
        return NULL;
    }
    return stream_new(kind, up, arg, slot);
}

static void *stream_link_callback(void *stream, stream_stage_kind_t kind, void *fn, int slot) {
    if (!stream_check(stream)) {
        return NULL;
    }
    if (!fn) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return stream_link(stream, kind, fn, slot);
}

void *spacebound_stream_empty(void) {
    return stream_new(STAGE_EMPTY, NULL, NULL, -1);
}

void *spacebound_stream_of(void *element) {
    return stream_new(STAGE_SINGLE, NULL, element, -1);
}

void *spacebound_arrays_stream(void *array) {
    if (!array) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot read the array length because \"array\" is null");
        return NULL;
    }
    return stream_new(STAGE_ARRAY, NULL, array, -1);
}

// Body of Collection.stream(). The collection is not read until the terminal
// operation, so elements added in between are seen, as on the JVM.
void *spacebound_collection_stream(
    void *collection, int iterator_slot, int has_next_slot, int next_slot) {
    spacebound_stream_obj_t *s =
        stream_new(STAGE_COLLECTION, NULL, collection, iterator_slot);
    s->has_next_slot = has_next_slot;
    s->next_slot = next_slot;
    return s;
}

// StreamSupport.stream. The runtime reads the spliterator one element at a
// time, which the JDK does too when an operation can stop early.
void *spacebound_spliterator_stream(void *spliterator, int advance_slot) {
    if (!spliterator) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return stream_new(STAGE_SPLITERATOR, NULL, spliterator, advance_slot);
}

// Collection.stream() for a class of the program with a spliterator() of its
// own, or NULL. `owners` lists the classes that define one, each followed by
// a semicolon.
void *spacebound_own_spliterator_stream(void *collection, const char *owners, int slot, int advance_slot) {
    for (spacebound_class_t *cls = *(spacebound_class_t **)collection; cls; cls = cls->super) {
        size_t length = strlen(cls->name);
        for (const char *at = owners; *at; at = strchr(at, ';') + 1) {
            if (strncmp(at, cls->name, length) != 0 || at[length] != ';') {
                continue;
            }
            void *spliterator = sam_call_obj(collection, slot, NULL, 0);
            return spacebound_pending ? NULL : spacebound_spliterator_stream(spliterator, advance_slot);
        }
        // Below a class of the JDK there are only others.
        if (strncmp(cls->name, "java/", 5) == 0) {
            return NULL;
        }
    }
    return NULL;
}

void *spacebound_stream_map_to_int(void *stream, void *function, int slot) {
    spacebound_stream_obj_t *stage = stream_link_callback(stream, STAGE_MAP_TO_INT, function, slot);
    if (stage) {
        stage->cls = &spacebound_IntStream_class;
    }
    return stage;
}

static spacebound_stream_obj_t *stream_source(spacebound_stream_obj_t *stage) {
    while (stage->upstream) {
        stage = stage->upstream;
    }
    return stage;
}

void *spacebound_stream_on_close(void *stream, void *runnable, int run_slot) {
    spacebound_stream_obj_t *s = stream_check(stream);
    if (!s) {
        return NULL;
    }
    if (s->linked_or_consumed) {
        (void)stream_claim(s); // throws
        return NULL;
    }
    if (!runnable) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    close_handler_t *handler = (close_handler_t *)alloc_refs(sizeof(close_handler_t) / sizeof(void *));
    spacebound_stream_obj_t *source = stream_source(s);
    handler->before = source->close_handlers;
    handler->runnable = runnable;
    handler->run_slot = (void *)(intptr_t)run_slot;
    source->close_handlers = handler;
    return stream;
}

// Runs every handler, first one first. The first exception leaves, and
// carries the others.
static void stream_run_handlers(const close_handler_t *handler) {
    if (!handler) {
        return;
    }
    stream_run_handlers(handler->before);
    void *first = spacebound_pending ? pending_obj : NULL;
    if (spacebound_pending) {
        spacebound_clear_pending();
    }
    spacebound_vtable_invoke_run(handler->runnable, (int)(intptr_t)handler->run_slot);
    if (!first) {
        return;
    }
    if (spacebound_pending) {
        void *later = pending_obj;
        spacebound_clear_pending();
        if (later != first) {
            spacebound_add_suppressed(first, later);
        }
    }
    spacebound_throw_obj(first);
}

void spacebound_stream_close(void *stream) {
    spacebound_stream_obj_t *s = stream_check(stream);
    if (!s) {
        return;
    }
    s->linked_or_consumed = 1;
    spacebound_stream_obj_t *source = stream_source(s);
    close_handler_t *handlers = source->close_handlers;
    source->close_handlers = NULL;
    stream_run_handlers(handlers);
}

void *spacebound_stream_filter(void *stream, void *predicate, int slot) {
    return stream_link_callback(stream, STAGE_FILTER, predicate, slot);
}

void *spacebound_stream_map(void *stream, void *function, int slot) {
    return stream_link_callback(stream, STAGE_MAP, function, slot);
}

void *spacebound_stream_flat_map(void *stream, void *function, int slot) {
    return stream_link_callback(stream, STAGE_FLAT_MAP, function, slot);
}

void *spacebound_stream_distinct(void *stream) {
    return stream_link(stream, STAGE_DISTINCT, NULL, -1);
}

void *spacebound_stream_sorted(void *stream, void *comparator, int slot) {
    // The JDK links the stage before it null-checks the comparator.
    void *stage = stream_link(stream, STAGE_SORTED, comparator, slot);
    if (stage && !comparator) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return stage;
}

void *spacebound_stream_sorted_naturally(void *stream) {
    return stream_link(stream, STAGE_SORTED, NULL, -1);
}

void *spacebound_stream_skip(void *stream, long long n) {
    if (!stream_check(stream)) {
        return NULL;
    }
    if (n < 0) {
        char text[32];
        snprintf(text, sizeof(text), "%lld", n);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", text);
        return NULL;
    }
    if (n == 0) {
        return stream; // The JDK returns `this` without linking it.
    }
    spacebound_stream_obj_t *stage = stream_link(stream, STAGE_SKIP, NULL, -1);
    if (stage) {
        stage->skip = n;
    }
    return stage;
}

// Growable element buffer. References to Java objects stay in runtime
// arrays, never in malloc memory, so a collector can find them.
typedef struct {
    void *array; // Object[], or NULL while empty
    int count;
} stream_buffer_t;

static void **stream_buffer_items(const stream_buffer_t *b) {
    return b->array ? (void **)ARRAY_DATA(b->array) : NULL;
}

static int stream_buffer_capacity(const stream_buffer_t *b) {
    return b->array ? ((array_header_t *)b->array)->length : 0;
}

static void stream_buffer_push(stream_buffer_t *b, void *value) {
    int capacity = stream_buffer_capacity(b);
    if (b->count == capacity) {
        if (capacity > INT_MAX / 2) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        void *grown = spacebound_new_objarray(&spacebound_Object_class, capacity ? capacity * 2 : 16);
        if (b->count) {
            memcpy(ARRAY_DATA(grown), ARRAY_DATA(b->array), (size_t)b->count * sizeof(void *));
        }
        b->array = grown;
    }
    stream_buffer_items(b)[b->count++] = value;
}

// Elements seen by distinct(), matched by hashCode then equals like HashSet.
typedef struct {
    stream_buffer_t values;
    int *hashes; // parallel to values
    int hash_capacity;
    int *table; // index + 1, 0 when free
    size_t table_size; // power of two
} stream_seen_t;

static size_t stream_seen_home(int hash, size_t size) {
    uint32_t h = (uint32_t)hash * 0x9e3779b1u;
    return (size_t)(h ^ (h >> 16)) & (size - 1);
}

static void stream_seen_insert(stream_seen_t *seen, int index) {
    size_t at = stream_seen_home(seen->hashes[index], seen->table_size);
    while (seen->table[at]) {
        at = (at + 1) & (seen->table_size - 1);
    }
    seen->table[at] = index + 1;
}

// True when `value` was not seen before. Check for a pending exception after.
static int stream_seen_add(stream_seen_t *seen, void *value) {
    int hash = spacebound_virtual_hash(value);
    if (spacebound_pending) {
        return 0;
    }
    if (seen->table_size) {
        size_t at = stream_seen_home(hash, seen->table_size);
        for (; seen->table[at]; at = (at + 1) & (seen->table_size - 1)) {
            int index = seen->table[at] - 1;
            if (seen->hashes[index] != hash) {
                continue;
            }
            int same = spacebound_virtual_equals(value, stream_buffer_items(&seen->values)[index]);
            if (spacebound_pending || same) {
                return 0;
            }
        }
    }
    stream_buffer_push(&seen->values, value);
    if (seen->hash_capacity < stream_buffer_capacity(&seen->values)) {
        int *grown = alloc_atomic(stream_buffer_capacity(&seen->values) * (int64_t)sizeof(int));
        if (seen->hashes) {
            memcpy(grown, seen->hashes, (size_t)seen->hash_capacity * sizeof(int));
        }
        seen->hashes = grown;
        seen->hash_capacity = stream_buffer_capacity(&seen->values);
    }
    seen->hashes[seen->values.count - 1] = hash;
    if ((size_t)seen->values.count * 2 > seen->table_size) {
        seen->table_size = seen->table_size ? seen->table_size * 2 : 32;
        seen->table = alloc_atomic((int64_t)(seen->table_size * sizeof(int)));
        memset(seen->table, 0, seen->table_size * sizeof(int));
        for (int i = 0; i < seen->values.count; i++) {
            stream_seen_insert(seen, i);
        }
    } else {
        stream_seen_insert(seen, seen->values.count - 1);
    }
    return 1;
}

typedef enum {
    SINK_STAGE, // an intermediate operation; `stage` says which
    SINK_BUFFER, // toList, and the partial traversal of a nested stream
    SINK_FOR_EACH,
    SINK_ANY_MATCH,
    SINK_ALL_MATCH,
    SINK_FIND_FIRST,
    SINK_COLLECT,
    SINK_SUM,
    SINK_FORWARD, // feeds a flatMap element stream into the outer pipeline
} stream_sink_kind_t;

typedef struct {
    spacebound_class_t *cls;
    // Creates the container: a compiled class, else a Supplier, else a
    // string builder for joining.
    spacebound_class_t *container_class;
    int64_t container_size;
    void (*container_init)(void *);
    void *supplier;
    int get_slot;
    // Adds one element: a compiled add, else a BiConsumer, else the
    // container's own Collection.add.
    int (*container_add)(void *, void *);
    void *accumulator;
    int accept_slot;
    int add_slot;
    // NULL when the container is the result.
    void *finisher;
    int apply_slot;
    int joining;
    void *delimiter;
    int has_delimiter;
} spacebound_collector_t;

typedef struct stream_sink {
    stream_sink_kind_t kind;
    struct stream_sink *down;
    spacebound_stream_obj_t *stage;
    int short_circuit;
    long long to_skip;
    stream_seen_t seen;
    stream_buffer_t buffer; // sorted and SINK_BUFFER
    void *scratch; // Object[] the merge sort alternates with
    void *fn; // terminal callback
    int slot;
    unsigned sum;
    int done; // a match or first element settled the result
    void *value; // first element, or the collect container
    spacebound_collector_t *collector;
    void *joined_delimiter;
    int joined_any;
} stream_sink_t;

static void stream_sink_begin(stream_sink_t *s);
static void stream_sink_accept(stream_sink_t *s, void *value);
static void stream_sink_end(stream_sink_t *s);
static void stream_flat_map_accept(stream_sink_t *s, void *value);

static int stream_sink_cancelled(stream_sink_t *s) {
    switch (s->kind) {
    case SINK_STAGE:
        // sorted() needs every element before the first one leaves it.
        return s->stage->kind == STAGE_SORTED ? 0 : stream_sink_cancelled(s->down);
    case SINK_FORWARD:
        return stream_sink_cancelled(s->down);
    default:
        return s->done;
    }
}

static void stream_collect_begin(stream_sink_t *s) {
    spacebound_collector_t *c = s->collector;
    if (c->joining) {
        if (c->has_delimiter) {
            if (!c->delimiter) {
                spacebound_throw_builtin(
                    "java/lang/NullPointerException", "The delimiter must not be null");
                return;
            }
            s->joined_delimiter = spacebound_virtual_tostring(c->delimiter);
            if (spacebound_pending) {
                return;
            }
        }
        s->value = spacebound_sb_new();
        return;
    }
    if (c->container_class) {
        s->value = spacebound_alloc(c->container_size);
        *(spacebound_class_t **)s->value = c->container_class;
        c->container_init(s->value);
        return;
    }
    if (!c->supplier) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    s->value = sam_call_obj(c->supplier, c->get_slot, NULL, 0);
}

static void stream_collect_accept(stream_sink_t *s, void *value) {
    spacebound_collector_t *c = s->collector;
    if (c->joining) {
        void *text = spacebound_virtual_tostring(value);
        if (spacebound_pending) {
            return;
        }
        if (s->joined_any && s->joined_delimiter) {
            spacebound_sb_append_string(s->value, s->joined_delimiter);
        }
        s->joined_any = 1;
        spacebound_sb_append_string(s->value, text);
        return;
    }
    if (c->accumulator) {
        void *entry = sam_target(c->accumulator, c->accept_slot);
        if (entry) {
            ((void (*)(void *, void *, void *))entry)(c->accumulator, s->value, value);
        }
        return;
    }
    if (!s->value) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (c->container_add) {
        c->container_add(s->value, value);
        return;
    }
    sam_call_int(s->value, c->add_slot, value);
}

static void stream_sink_begin(stream_sink_t *s) {
    if (s->kind == SINK_COLLECT) {
        stream_collect_begin(s);
    } else if (s->kind == SINK_STAGE) {
        s->to_skip = s->stage->skip;
        if (s->stage->kind != STAGE_SORTED) {
            stream_sink_begin(s->down);
        }
    }
}

static void stream_sink_accept(stream_sink_t *s, void *value) {
    switch (s->kind) {
    case SINK_STAGE:
        break;
    case SINK_BUFFER:
        stream_buffer_push(&s->buffer, value);
        return;
    case SINK_FOR_EACH: {
        void *entry = sam_target(s->fn, s->slot);
        if (entry) {
            ((void (*)(void *, void *))entry)(s->fn, value);
        }
        return;
    }
    case SINK_ANY_MATCH:
    case SINK_ALL_MATCH:
        if (!s->done) {
            int hit = sam_call_int(s->fn, s->slot, value) != 0;
            s->done = !spacebound_pending && hit == (s->kind == SINK_ANY_MATCH);
        }
        return;
    case SINK_FIND_FIRST:
        if (!s->done) {
            s->done = 1;
            s->value = value;
        }
        return;
    case SINK_COLLECT:
        stream_collect_accept(s, value);
        return;
    case SINK_SUM:
        s->sum += (unsigned)spacebound_integer_intvalue(value);
        return;
    case SINK_FORWARD:
        stream_sink_accept(s->down, value);
        return;
    }
    switch (s->stage->kind) {
    case STAGE_FILTER: {
        int keep = sam_call_int(s->stage->arg, s->stage->slot, value);
        if (!spacebound_pending && keep) {
            stream_sink_accept(s->down, value);
        }
        return;
    }
    case STAGE_MAP: {
        void *mapped = sam_call_obj(s->stage->arg, s->stage->slot, value, 1);
        if (!spacebound_pending) {
            stream_sink_accept(s->down, mapped);
        }
        return;
    }
    case STAGE_MAP_TO_INT: {
        int mapped = sam_call_int(s->stage->arg, s->stage->slot, value);
        if (!spacebound_pending) {
            stream_sink_accept(s->down, spacebound_integer_valueof(mapped));
        }
        return;
    }
    case STAGE_FLAT_MAP:
        stream_flat_map_accept(s, value);
        return;
    case STAGE_DISTINCT:
        if (stream_seen_add(&s->seen, value)) {
            stream_sink_accept(s->down, value);
        }
        return;
    case STAGE_SORTED:
        stream_buffer_push(&s->buffer, value);
        return;
    case STAGE_SKIP:
        if (s->to_skip > 0) {
            s->to_skip--;
        } else {
            stream_sink_accept(s->down, value);
        }
        return;
    default:
        return;
    }
}

// Stable merge sort of the sink's buffer, bottom up. Stops early when the
// comparator throws. The comparator is Java code, so both arrays stay
// reachable from the sink while it runs.
static int natural_compare(void *left, void *right, const char *who);

static void stream_sort(stream_sink_t *s) {
    int n = s->buffer.count;
    if (n < 2) {
        return;
    }
    // Without a comparator, by Comparable.compareTo.
    void *comparator = s->stage->arg;
    void *entry = comparator ? sam_target(comparator, s->stage->slot) : NULL;
    if (comparator && !entry) {
        return;
    }
    int (*compare)(void *, void *, void *) = (int (*)(void *, void *, void *))entry;
    s->scratch = spacebound_new_objarray(&spacebound_Object_class, n);
    for (long long width = 1; width < n; width *= 2) {
        void **from = stream_buffer_items(&s->buffer);
        void **to = (void **)ARRAY_DATA(s->scratch);
        for (long long lo = 0; lo < n; lo += 2 * width) {
            long long mid = lo + width < n ? lo + width : n;
            long long hi = lo + 2 * width < n ? lo + 2 * width : n;
            long long left = lo;
            long long right = mid;
            for (long long out = lo; out < hi; out++) {
                int take_left = right == hi;
                if (!take_left && left < mid) {
                    // Like the JDK's sort, ask about the later one.
                    take_left = compare ? compare(comparator, from[left], from[right]) <= 0
                                        : natural_compare(from[right], from[left], "c1") >= 0;
                    if (spacebound_pending) {
                        return;
                    }
                }
                to[out] = take_left ? from[left++] : from[right++];
            }
        }
        void *swap = s->buffer.array;
        s->buffer.array = s->scratch;
        s->scratch = swap;
    }
}

static void stream_sink_end(stream_sink_t *s) {
    if (s->kind != SINK_STAGE) {
        return;
    }
    if (s->stage->kind == STAGE_SORTED) {
        stream_sort(s);
        if (spacebound_pending) {
            return;
        }
        stream_sink_begin(s->down);
        for (int i = 0; i < s->buffer.count && !spacebound_pending; i++) {
            if (s->short_circuit && stream_sink_cancelled(s->down)) {
                break;
            }
            stream_sink_accept(s->down, stream_buffer_items(&s->buffer)[i]);
        }
        if (spacebound_pending) {
            return;
        }
    }
    stream_sink_end(s->down);
}

// Position in a source stage.
typedef struct {
    spacebound_stream_obj_t *source;
    int index;
    void *iterator;
} stream_cursor_t;

// The consumer that a spliterator gives its next element to.
typedef struct {
    spacebound_class_t *cls;
    void *value;
    int filled;
} stream_consumer_t;

void spacebound_builtin_accept(void *object, void *value) {
    stream_consumer_t *consumer = object;
    if (consumer->cls != &stream_consumer_class) {
        spacebound_trap_builtin_call(object, "java/util/function/Consumer.accept");
    }
    consumer->value = value;
    consumer->filled = 1;
}

static int stream_advance(stream_cursor_t *c, void **out) {
    spacebound_stream_obj_t *src = c->source;
    switch (src->kind) {
    case STAGE_SINGLE:
        if (c->index) {
            return 0;
        }
        c->index = 1;
        *out = src->arg;
        return 1;
    case STAGE_ARRAY:
        if (c->index >= ((array_header_t *)src->arg)->length) {
            return 0;
        }
        *out = ((void **)ARRAY_DATA(src->arg))[c->index++];
        return 1;
    case STAGE_COLLECTION: {
        if (!c->iterator) {
            c->iterator = sam_call_obj(src->arg, src->slot, NULL, 0);
            if (spacebound_pending) {
                return 0;
            }
            if (!c->iterator) {
                spacebound_throw_builtin("java/lang/NullPointerException", NULL);
                return 0;
            }
        }
        void *entry = sam_target(c->iterator, src->has_next_slot);
        if (!entry || !((int (*)(void *))entry)(c->iterator) || spacebound_pending) {
            return 0;
        }
        *out = sam_call_obj(c->iterator, src->next_slot, NULL, 0);
        return !spacebound_pending;
    }
    case STAGE_SPLITERATOR: {
        stream_consumer_t *consumer = c->iterator;
        if (!consumer) {
            consumer = spacebound_alloc(sizeof(stream_consumer_t));
            consumer->cls = &stream_consumer_class;
            c->iterator = consumer;
        }
        // One that skips an element says so by returning true without one.
        consumer->filled = 0;
        while (sam_call_int(src->arg, src->slot, consumer) && !spacebound_pending) {
            if (consumer->filled) {
                *out = consumer->value;
                consumer->value = NULL;
                return 1;
            }
        }
        return 0;
    }
    default:
        return 0;
    }
}

// A chain of sinks for one evaluation of `last` and its upstream stages.
typedef struct {
    stream_sink_t *head;
    stream_sink_t *sinks;
    size_t count;
    stream_cursor_t cursor;
} stream_run_t;

static void stream_run_open(
    stream_run_t *run, spacebound_stream_obj_t *last, stream_sink_t *terminal, int short_circuit) {
    memset(run, 0, sizeof(*run));
    spacebound_stream_obj_t *stage = last;
    for (; stage->upstream; stage = stage->upstream) {
        run->count++;
    }
    run->cursor.source = stage;
    run->head = terminal;
    if (run->count) {
        // No class pointer comes first, so the collector scans every word.
        run->sinks = (stream_sink_t *)alloc_refs(run->count * sizeof(stream_sink_t) / sizeof(void *));
    }
    size_t i = 0;
    for (stage = last; stage->upstream; stage = stage->upstream) {
        stream_sink_t *s = &run->sinks[i++];
        s->kind = SINK_STAGE;
        s->stage = stage;
        s->down = run->head;
        s->short_circuit = short_circuit;
        run->head = s;
    }
}

// Pull the already claimed stream through `terminal`.
static void stream_evaluate(
    spacebound_stream_obj_t *last, stream_sink_t *terminal, int short_circuit) {
    stream_run_t run;
    stream_run_open(&run, last, terminal, short_circuit);
    stream_sink_begin(run.head);
    while (!spacebound_pending) {
        void *value = NULL;
        if (short_circuit && stream_sink_cancelled(run.head)) {
            break;
        }
        if (!stream_advance(&run.cursor, &value)) {
            break;
        }
        stream_sink_accept(run.head, value);
    }
    if (!spacebound_pending) {
        stream_sink_end(run.head);
    }
}

static void stream_flat_map_accept(stream_sink_t *s, void *value) {
    void *result = sam_call_obj(s->stage->arg, s->stage->slot, value, 1);
    if (spacebound_pending || !result) {
        return; // A null element stream counts as empty.
    }
    spacebound_stream_obj_t *inner = stream_check(result);
    if (!inner || !stream_claim(inner)) {
        return;
    }
    if (!s->short_circuit) {
        stream_sink_t forward = {.kind = SINK_FORWARD, .down = s->down};
        stream_evaluate(inner, &forward, 0);
        return;
    }
    // The outer pipeline may stop between any two elements. The JDK then
    // reads the nested stream through a spliterator, which runs one source
    // element at a time through the nested stages into a buffer.
    stream_sink_t buffer = {.kind = SINK_BUFFER};
    stream_run_t run;
    stream_run_open(&run, inner, &buffer, 1);
    int at = 0;
    int started = 0;
    int finished = 0;
    while (!spacebound_pending && !stream_sink_cancelled(s->down)) {
        if (at == buffer.buffer.count) {
            at = buffer.buffer.count = 0;
            if (!started) {
                started = 1;
                stream_sink_begin(run.head);
            }
            while (!spacebound_pending && !finished && buffer.buffer.count == 0) {
                void *element = NULL;
                if (stream_advance(&run.cursor, &element)) {
                    stream_sink_accept(run.head, element);
                } else if (!spacebound_pending) {
                    finished = 1;
                    stream_sink_end(run.head);
                }
            }
            if (spacebound_pending || buffer.buffer.count == 0) {
                break;
            }
        }
        stream_sink_accept(s->down, stream_buffer_items(&buffer.buffer)[at++]);
    }
}

// Terminal operations.

static spacebound_stream_obj_t *stream_terminal(void *stream, void *fn) {
    spacebound_stream_obj_t *s = stream_check(stream);
    if (!s) {
        return NULL;
    }
    if (!fn) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return stream_claim(s) ? s : NULL;
}

void spacebound_stream_for_each(void *stream, void *consumer, int slot) {
    spacebound_stream_obj_t *s = stream_terminal(stream, consumer);
    if (s) {
        stream_sink_t sink = {.kind = SINK_FOR_EACH, .fn = consumer, .slot = slot};
        stream_evaluate(s, &sink, 0);
    }
}

// Object[] of the elements. Generated code wraps it for Stream.toList().
void *spacebound_stream_to_array(void *stream) {
    spacebound_stream_obj_t *s = stream_check(stream);
    if (!s || !stream_claim(s)) {
        return NULL;
    }
    stream_sink_t sink = {.kind = SINK_BUFFER};
    stream_evaluate(s, &sink, 0);
    if (spacebound_pending) {
        return NULL;
    }
    void *array = spacebound_new_objarray(&spacebound_Object_class, sink.buffer.count);
    if (sink.buffer.count) {
        memcpy(
            ARRAY_DATA(array), stream_buffer_items(&sink.buffer),
            (size_t)sink.buffer.count * sizeof(void *));
    }
    return array;
}

// Stream.toArray(generator).
void *spacebound_stream_to_made_array(void *stream, void *generator, int slot) {
    void *elements = spacebound_stream_to_array(stream);
    if (spacebound_pending) {
        return NULL;
    }
    int count = ((array_header_t *)elements)->length;
    void *entry = sam_target(generator, slot);
    if (!entry) {
        if (!spacebound_pending) {
            spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        }
        return NULL;
    }
    void *array = ((void *(*)(void *, int))entry)(generator, count);
    if (spacebound_pending) {
        return NULL;
    }
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (((array_header_t *)array)->length != count) {
        char text[80];
        snprintf(text, sizeof(text), "Begin size %d is not equal to fixed size %d", count,
            ((array_header_t *)array)->length);
        spacebound_throw_builtin("java/lang/IllegalStateException", text);
        return NULL;
    }
    void **from = (void **)ARRAY_DATA(elements);
    void **to = (void **)ARRAY_DATA(array);
    for (int i = 0; i < count; i++) {
        spacebound_check_astore(array, from[i]);
        if (spacebound_pending) {
            return NULL;
        }
        to[i] = from[i];
    }
    return array;
}

int spacebound_int_stream_sum(void *stream) {
    spacebound_stream_obj_t *s = stream_check(stream);
    if (!s || !stream_claim(s)) {
        return 0;
    }
    stream_sink_t sink = {.kind = SINK_SUM};
    stream_evaluate(s, &sink, 0);
    return (int)sink.sum;
}

// Stream.iterator(). As in the JDK, it runs one source element at a time
// through the stages and keeps what comes out.
typedef struct {
    spacebound_class_t *cls;
    stream_sink_t buffer;
    stream_run_t run;
    int at;
    int started;
    int finished;
} stream_iterator_t;

void *spacebound_stream_iterator(void *stream) {
    spacebound_stream_obj_t *s = stream_check(stream);
    if (!s || !stream_claim(s)) {
        return NULL;
    }
    stream_iterator_t *it = spacebound_alloc(sizeof(stream_iterator_t));
    it->cls = &stream_iterator_class;
    it->buffer.kind = SINK_BUFFER;
    stream_run_open(&it->run, s, &it->buffer, 1);
    return it;
}

static stream_iterator_t *stream_iterator_check(void *object, const char *method) {
    if (*(spacebound_class_t **)object != &stream_iterator_class) {
        spacebound_trap_builtin_call(object, method);
    }
    return object;
}

int spacebound_builtin_has_next(void *object) {
    stream_iterator_t *it = stream_iterator_check(object, "java/util/Iterator.hasNext");
    stream_buffer_t *ready = &it->buffer.buffer;
    if (it->at < ready->count) {
        return 1;
    }
    it->at = ready->count = 0;
    if (!it->started) {
        it->started = 1;
        stream_sink_begin(it->run.head);
    }
    while (!spacebound_pending && !it->finished && ready->count == 0) {
        void *element = NULL;
        if (!stream_sink_cancelled(it->run.head) && stream_advance(&it->run.cursor, &element)) {
            stream_sink_accept(it->run.head, element);
        } else if (!spacebound_pending) {
            it->finished = 1;
            stream_sink_end(it->run.head);
        }
    }
    return !spacebound_pending && ready->count > 0;
}

void *spacebound_builtin_next(void *object) {
    stream_iterator_t *it = stream_iterator_check(object, "java/util/Iterator.next");
    if (!spacebound_builtin_has_next(object)) {
        if (!spacebound_pending) {
            spacebound_throw_builtin("java/util/NoSuchElementException", NULL);
        }
        return NULL;
    }
    return stream_buffer_items(&it->buffer.buffer)[it->at++];
}

void spacebound_builtin_remove(void *object) {
    (void)stream_iterator_check(object, "java/util/Iterator.remove");
    spacebound_throw_builtin("java/lang/UnsupportedOperationException", "remove");
}

int spacebound_stream_any_match(void *stream, void *predicate, int slot) {
    spacebound_stream_obj_t *s = stream_terminal(stream, predicate);
    if (!s) {
        return 0;
    }
    stream_sink_t sink = {.kind = SINK_ANY_MATCH, .fn = predicate, .slot = slot};
    stream_evaluate(s, &sink, 1);
    return sink.done;
}

int spacebound_stream_all_match(void *stream, void *predicate, int slot) {
    spacebound_stream_obj_t *s = stream_terminal(stream, predicate);
    if (!s) {
        return 0;
    }
    stream_sink_t sink = {.kind = SINK_ALL_MATCH, .fn = predicate, .slot = slot};
    stream_evaluate(s, &sink, 1);
    return !sink.done;
}

void *spacebound_stream_find_first(void *stream) {
    spacebound_stream_obj_t *s = stream_check(stream);
    if (!s || !stream_claim(s)) {
        return NULL;
    }
    stream_sink_t sink = {.kind = SINK_FIND_FIRST};
    stream_evaluate(s, &sink, 1);
    if (spacebound_pending) {
        return NULL;
    }
    // A null first element throws, as Optional.of does.
    return sink.done ? spacebound_optional_of(sink.value, 0) : spacebound_optional_empty_ref();
}

static spacebound_collector_t *collector_new(void) {
    spacebound_collector_t *c = spacebound_alloc(sizeof(spacebound_collector_t));
    c->cls = &spacebound_Collector_class;
    return c;
}

// Collectors.toList and toSet: codegen passes the compiled ArrayList or
// HashSet class with its constructor and add method.
void *spacebound_collector_container(
    spacebound_class_t *cls, int64_t size, void (*init)(void *), int (*add)(void *, void *)) {
    spacebound_collector_t *c = collector_new();
    c->container_class = cls;
    c->container_size = size;
    c->container_init = init;
    c->container_add = add;
    return c;
}

void *spacebound_collector_joining(void *delimiter, int has_delimiter) {
    spacebound_collector_t *c = collector_new();
    c->joining = 1;
    c->delimiter = delimiter;
    c->has_delimiter = has_delimiter;
    return c;
}

void *spacebound_collector_to_collection(void *supplier, int get_slot, int add_slot) {
    spacebound_collector_t *c = collector_new();
    c->supplier = supplier;
    c->get_slot = get_slot;
    c->add_slot = add_slot;
    return c;
}

// Collector.of. `finisher` is null only for the overload without one; the
// combiner is checked but never needed, because every stream is sequential.
void *spacebound_collector_of(
    void *supplier, int get_slot, void *accumulator, int accept_slot, void *combiner,
    void *finisher, int apply_slot, int has_finisher, void *characteristics) {
    if (!supplier || !accumulator || !combiner || (has_finisher && !finisher) || !characteristics) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    spacebound_collector_t *c = collector_new();
    c->supplier = supplier;
    c->get_slot = get_slot;
    c->accumulator = accumulator;
    c->accept_slot = accept_slot;
    c->finisher = finisher;
    c->apply_slot = apply_slot;
    void *identity = identity_finish_value();
    if (spacebound_pending || !identity) {
        if (!spacebound_pending) {
            spacebound_throw_builtin("java/lang/InternalError", "characteristics");
        }
        return NULL;
    }
    void **flags = (void **)ARRAY_DATA(characteristics);
    for (int i = 0; i < ((array_header_t *)characteristics)->length; i++) {
        if (!flags[i]) {
            spacebound_throw_builtin("java/lang/NullPointerException", NULL);
            return NULL;
        }
        if (flags[i] == identity) {
            c->finisher = NULL; // IDENTITY_FINISH skips the finisher.
        }
    }
    return c;
}

void *spacebound_stream_collect(void *stream, void *collector) {
    if (collector && *(spacebound_class_t **)collector != &spacebound_Collector_class) {
        spacebound_trap_unimplemented_jdk("a user-defined java/util/stream/Collector");
    }
    spacebound_stream_obj_t *s = stream_terminal(stream, collector);
    if (!s) {
        return NULL;
    }
    spacebound_collector_t *c = collector;
    stream_sink_t sink = {.kind = SINK_COLLECT, .collector = c};
    stream_evaluate(s, &sink, 0);
    if (spacebound_pending) {
        return NULL;
    }
    if (c->joining) {
        return spacebound_sb_tostring(sink.value);
    }
    return c->finisher ? sam_call_obj(c->finisher, c->apply_slot, sink.value, 1) : sink.value;
}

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
    while (i < n && unit_is_java_whitespace(u[i])) {
        i++;
    }
    return i;
}

static int unit_last_non_ws(const uint16_t *u, int n) {
    int i = n;
    while (i > 0 && unit_is_java_whitespace(u[i - 1])) {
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
    uint16_t *units = utf16_units(s->data, s->len, &n);
    if (n == 0) {
        free(units);
        return spacebound_new_string("", 0);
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
    string_t *result = string_from_units(out, w);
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
    uint16_t *units = utf16_units(s->data, s->len, &n);
    if (n == 0) {
        free(units);
        return spacebound_new_string("", 0);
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
                m += encode_code_point((uint32_t)(ch & 0xffff), msg + m);
                m += snprintf(msg + m, sizeof(msg) - (size_t)m, " \\\\u%04X", ch & 0xffff);
                free(out);
                free(units);
                spacebound_throw_builtin_len("java/lang/IllegalArgumentException", msg, m);
                return NULL;
            }
        }
        out[to++] = (uint16_t)ch;
    }
    string_t *result = string_from_units(out, to);
    free(out);
    free(units);
    return result;
}

static int charset_eq(const uint16_t *u, int n, const char *name) {
    int i = 0;
    for (; i < n && name[i]; i++) {
        int c = u[i];
        if (c >= 'A' && c <= 'Z') {
            c = c - 'A' + 'a';
        }
        if (c != name[i]) {
            return 0;
        }
    }
    return i == n && name[i] == 0;
}

static void bytes_add(unsigned char **buf, int *len, int *cap, int b) {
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

// 1 UTF-8, 2 ISO-8859-1, 3 US-ASCII, 4 UTF-16, 5 UTF-16BE, 6 UTF-16LE, 0 other.
static int charset_kind(string_t *cs) {
    int cn = 0;
    uint16_t *cu = utf16_units(cs->data, cs->len, &cn);
    int kind = 0;
    if (charset_eq(cu, cn, "utf-8") || charset_eq(cu, cn, "utf8")) {
        kind = 1;
    } else if (charset_eq(cu, cn, "iso-8859-1") || charset_eq(cu, cn, "iso8859-1")
        || charset_eq(cu, cn, "iso8859_1") || charset_eq(cu, cn, "latin1")) {
        kind = 2;
    } else if (charset_eq(cu, cn, "us-ascii") || charset_eq(cu, cn, "ascii")) {
        kind = 3;
    } else if (charset_eq(cu, cn, "utf-16") || charset_eq(cu, cn, "utf_16")
        || charset_eq(cu, cn, "unicode")) {
        kind = 4;
    } else if (charset_eq(cu, cn, "utf-16be") || charset_eq(cu, cn, "utf_16be")
        || charset_eq(cu, cn, "unicodebigunmarked")) {
        kind = 5;
    } else if (charset_eq(cu, cn, "utf-16le") || charset_eq(cu, cn, "utf_16le")
        || charset_eq(cu, cn, "unicodelittleunmarked")) {
        kind = 6;
    }
    free(cu);
    return kind;
}

void *spacebound_string_get_bytes_charset(void *sv, void *charset) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!charset) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *cs = charset;
    int kind = charset_kind(cs);
    if (!kind) {
        spacebound_throw_builtin("java/io/UnsupportedEncodingException", cs->data);
        return NULL;
    }
    string_t *s = sv;
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
    unsigned char *buf = NULL;
    int len = 0;
    int cap = 0;
    if (kind == 4) {
        bytes_add(&buf, &len, &cap, 0xfe);
        bytes_add(&buf, &len, &cap, 0xff);
    }
    for (int i = 0; i < n; i++) {
        uint32_t cp = units[i];
        int pair = 0;
        if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < n && units[i + 1] >= 0xdc00 && units[i + 1] <= 0xdfff) {
            cp = 0x10000 + ((cp - 0xd800) << 10) + (units[i + 1] - 0xdc00);
            pair = 1;
        }
        if (kind == 1) {
            if (!pair && cp >= 0xd800 && cp <= 0xdfff) {
                bytes_add(&buf, &len, &cap, '?');
            } else {
                char tmp[4];
                int k = encode_code_point(cp, tmp);
                for (int b = 0; b < k; b++) {
                    bytes_add(&buf, &len, &cap, (unsigned char)tmp[b]);
                }
            }
        } else if (kind == 2) {
            bytes_add(&buf, &len, &cap, (!pair && cp <= 0xff) ? (int)cp : '?');
            if (pair) {
                // supplementary characters are unmappable in Latin-1
            }
        } else if (kind == 3) {
            bytes_add(&buf, &len, &cap, (!pair && cp <= 0x7f) ? (int)cp : '?');
        } else {
            uint16_t hi = pair ? (uint16_t)(0xd800 + ((cp - 0x10000) >> 10)) : (uint16_t)cp;
            uint16_t lo = pair ? (uint16_t)(0xdc00 + ((cp - 0x10000) & 0x3ff)) : 0;
            int units_out = pair ? 2 : 1;
            for (int u = 0; u < units_out; u++) {
                uint16_t unit = u == 0 ? hi : lo;
                if (kind == 6) {
                    bytes_add(&buf, &len, &cap, unit & 0xff);
                    bytes_add(&buf, &len, &cap, unit >> 8);
                } else {
                    bytes_add(&buf, &len, &cap, unit >> 8);
                    bytes_add(&buf, &len, &cap, unit & 0xff);
                }
            }
        }
        if (pair) {
            i++;
        }
    }
    free(units);
    void *array = spacebound_new_primitive_array('B', len);
    if (!array || spacebound_pending) {
        free(buf);
        return NULL;
    }
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    for (int i = 0; i < len; i++) {
        slots[i] = buf ? (signed char)buf[i] : 0;
    }
    free(buf);
    return array;
}

// The charsets the runtime converts itself, by the class of their object.
static const char *charset_object_name(void *charset) {
    static const char *const names[][2] = {
        {"sun/nio/cs/UTF_8", "UTF-8"}, {"sun/nio/cs/ISO_8859_1", "ISO-8859-1"},
        {"sun/nio/cs/US_ASCII", "US-ASCII"}, {"sun/nio/cs/UTF_16", "UTF-16"},
        {"sun/nio/cs/UTF_16BE", "UTF-16BE"}, {"sun/nio/cs/UTF_16LE", "UTF-16LE"},
    };
    const char *cls = (*(spacebound_class_t **)charset)->name;
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        if (strcmp(cls, names[i][0]) == 0) {
            return names[i][1];
        }
    }
    fprintf(stderr, "spacebound: String conversion with charset %s is not supported\n", cls);
    abort();
}

void *spacebound_string_get_bytes_cs(void *sv, void *charset) {
    if (!sv) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.getBytes(java.nio.charset.Charset)\" because \"null\" is null");
        return NULL;
    }
    if (!charset) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *name = charset_object_name(charset);
    return spacebound_string_get_bytes_charset(sv, string_of(name));
}

typedef struct {
    unsigned char *data;
    int len;
    int cap;
} decoded_t;

static void decoded_put(decoded_t *out, const char *text, int n) {
    for (int i = 0; i < n; i++) {
        bytes_add(&out->data, &out->len, &out->cap, (unsigned char)text[i]);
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

static void *decode_bytes(void *bytes, int from, int count, int kind) {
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
    int32_t *slots = (int32_t *)ARRAY_DATA(bytes) + from;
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
                decoded_put(&out, tmp, encode_code_point(in[i], tmp));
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
            decoded_put(&out, tmp, encode_code_point(unit, tmp));
        }
        if (i < count) {
            append_replacement(&out);
        }
    }
    free(in);
    string_t *result = string_alloc(out.len);
    if (out.len) {
        memcpy(result->data, out.data, (size_t)out.len);
    }
    free(out.data);
    return result;
}

void *spacebound_string_decode(void *bytes) {
    return decode_bytes(bytes, 0, bytes ? ((array_header_t *)bytes)->length : 0, 1);
}

// The deprecated String constructor that takes the high byte of each char.
void *spacebound_string_from_latin1(void *bytes, int high, int from, int count) {
    if (high) {
        fprintf(stderr, "spacebound: String from bytes with a high byte is not supported\n");
        abort();
    }
    return decode_bytes(bytes, from, count, 2);
}

void *spacebound_string_decode_range(void *bytes, int from, int count) {
    return decode_bytes(bytes, from, count, 1);
}

void *spacebound_string_decode_cs(void *bytes, void *charset) {
    if (!charset) {
        spacebound_throw_builtin("java/lang/NullPointerException", "charset");
        return NULL;
    }
    return decode_bytes(bytes, 0, bytes ? ((array_header_t *)bytes)->length : 0,
        charset_kind(string_of(charset_object_name(charset))));
}

void *spacebound_string_decode_range_cs(void *bytes, int from, int count, void *charset) {
    if (!charset) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return decode_bytes(bytes, from, count, charset_kind(string_of(charset_object_name(charset))));
}

void *spacebound_string_decode_range_named(void *bytes, int from, int count, void *name) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", "charsetName");
        return NULL;
    }
    int kind = charset_kind(name);
    if (!kind) {
        spacebound_throw_builtin("java/io/UnsupportedEncodingException", ((string_t *)name)->data);
        return NULL;
    }
    return decode_bytes(bytes, from, count, kind);
}

void *spacebound_string_decode_named(void *bytes, void *name) {
    return spacebound_string_decode_range_named(
        bytes, 0, bytes ? ((array_header_t *)bytes)->length : 0, name);
}

// The flags of java.util.regex.Pattern.
enum { RX_FLAG_LITERAL = 16, RX_FLAG_CANON_EQ = 128 };

static void rx_set_flags(rx_parse *ps, int flags) {
    ps->unix = (flags & 1) != 0;
    ps->fold = (flags & 2) != 0;
    ps->comments = (flags & 4) != 0;
    ps->multi = (flags & 8) != 0;
    ps->dotall = (flags & 32) != 0;
    ps->uchar = (flags & 256) != 0;
    ps->unicode = (flags & 64) != 0 || ps->uchar;
}

static int rx_compile_flags(
    void *regex, int flags, rx_parse *ps, rx_node **root, uint16_t **units_out, int *n_out
) {
    if (!regex) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.isEmpty()\" because \"this.pattern\" is null");
        return 0;
    }
    string_t *r = regex;
    int rn = 0;
    uint16_t *ru = utf16_units(r->data, r->len, &rn);
    memset(ps, 0, sizeof(*ps));
    ps->p = ru;
    ps->n = rn;
    rx_set_flags(ps, flags);
    *root = rx_parse_alt(ps, 0);
    if (!ps->failed && ps->i != ps->n) {
        rx_fail(ps, "Unexpected internal error", ps->i);
    }
    if (ps->failed) {
        int unmatched = strcmp(ps->err, "Unmatched closing ')'") == 0;
        throw_pattern_syntax(ps->err, ps->err_at, r, unmatched);
        rx_free(*root);
        free(ru);
        *root = NULL;
        return 0;
    }
    *units_out = ru;
    *n_out = rn;
    return 1;
}

static int rx_compile(void *regex, rx_parse *ps, rx_node **root, uint16_t **units_out, int *n_out) {
    return rx_compile_flags(regex, 0, ps, root, units_out, n_out);
}

static void rx_prepare(rx_run *run, const uint16_t *in, int n, int fold) {
    memset(run, 0, sizeof(*run));
    run->in = in;
    run->n = n;
    run->fold = fold;
    for (int g = 0; g < RX_NGROUP; g++) {
        run->gs[g] = -1;
        run->ge[g] = -1;
    }
}

static int rx_find(rx_run *run, rx_node *root, int from, int *hit, int *end) {
    run->anchor = from;
    for (int at = from; at <= run->n; at++) {
        run->steps = 0;
        for (int g = 0; g < RX_NGROUP; g++) {
            run->gs[g] = -1;
            run->ge[g] = -1;
        }
        int matched = rx_match(run, root, at);
        if (matched >= 0) {
            *hit = at;
            *end = matched;
            run->gs[0] = at;
            run->ge[0] = matched;
            return 1;
        }
    }
    return 0;
}

static int rx_match_cont(rx_run *rx, rx_node *node, int at, rx_node *cont);

static int rx_chain_cont(rx_node *next, rx_node *cont, rx_node **after) {
    if (next) {
        *after = cont;
        return 0;
    }
    *after = NULL;
    return 1;
}

static int rx_match_rep_cont(rx_run *rx, rx_node *node, int at, int count, rx_node *cont) {
    int max = node->b < 0 ? 100000 : node->b;
    rx_node *after = NULL;
    int use_cont = rx_chain_cont(node->next, cont, &after);
    rx_node *next = use_cont ? cont : node->next;
    if (node->c == 0) {
        if (count >= node->a) {
            int rest = rx_match_cont(rx, next, at, after);
            if (rest >= 0) {
                return rest;
            }
        }
        if (count >= max) {
            return -1;
        }
        int end = 0;
        if (!rx_match_one(rx, node->x, at, &end)) {
            return -1;
        }
        if (end == at) {
            if (count + 1 < node->a) {
                return -1;
            }
            return rx_match_cont(rx, next, at, after);
        }
        return rx_match_rep_cont(rx, node, end, count + 1, cont);
    }
    int ends[512];
    int nend = 0;
    int pos = at;
    ends[nend++] = pos;
    while (nend - 1 < max && nend < 511) {
        int end = 0;
        if (!rx_match_one(rx, node->x, pos, &end)) {
            break;
        }
        if (end == pos) {
            if (nend - 1 < max) {
                ends[nend++] = pos;
            }
            break;
        }
        pos = end;
        ends[nend++] = pos;
    }
    int taken = nend - 1;
    if (node->c == 2) {
        if (taken < node->a) {
            return -1;
        }
        return rx_match_cont(rx, next, ends[taken], after);
    }
    for (int k = taken; k >= node->a; k--) {
        int rest = rx_match_cont(rx, next, ends[k], after);
        if (rest >= 0) {
            return rest;
        }
    }
    return -1;
}

static int rx_match_cont(rx_run *rx, rx_node *node, int at, rx_node *cont) {
    if (!node) {
        return at;
    }
    if (node->kind == RX_ALT) {
        rx_node *after = NULL;
        int use_cont = rx_chain_cont(node->next, cont, &after);
        rx_node *next = use_cont ? cont : node->next;
        rx_node *branch = node;
        while (branch) {
            rx_node *body = branch->kind == RX_ALT ? branch->x : branch;
            int save_s[RX_NGROUP];
            int save_e[RX_NGROUP];
            memcpy(save_s, rx->gs, sizeof(save_s));
            memcpy(save_e, rx->ge, sizeof(save_e));
            int end_alt = rx_match_cont(rx, body, at, next);
            if (end_alt >= 0) {
                int rest = after ? rx_match_cont(rx, after, end_alt, NULL) : end_alt;
                if (rest >= 0) {
                    return rest;
                }
            }
            memcpy(rx->gs, save_s, sizeof(save_s));
            memcpy(rx->ge, save_e, sizeof(save_e));
            branch = branch->kind == RX_ALT ? branch->y : NULL;
        }
        return -1;
    }
    if (node->kind == RX_REP) {
        return rx_match_rep_cont(rx, node, at, 0, cont);
    }
    if (node->kind == RX_CAPEND) {
        // The group body is matched with the following pattern as its
        // continuation, so a backreference in that continuation must see the
        // capture end here, before the continuation runs.
        int capturing = node->a > 0 && node->a < RX_NGROUP;
        int save_e = capturing ? rx->ge[node->a] : -1;
        if (capturing) {
            rx->ge[node->a] = at;
        }
        int rest = rx_match_cont(rx, node->x, at, cont);
        if (rest < 0 && capturing) {
            rx->ge[node->a] = save_e;
        }
        return rest;
    }
    if (node->kind == RX_GROUP) {
        rx_node *after = NULL;
        int use_cont = rx_chain_cont(node->next, cont, &after);
        rx_node *next = use_cont ? cont : node->next;
        int capturing = node->a > 0 && node->a < RX_NGROUP;
        int save_s = capturing ? rx->gs[node->a] : -1;
        int save_e = capturing ? rx->ge[node->a] : -1;
        if (capturing) {
            rx->gs[node->a] = at;
        }
        rx_node cap;
        rx_node *body_cont = next;
        if (capturing) {
            memset(&cap, 0, sizeof(cap));
            cap.kind = RX_CAPEND;
            cap.a = node->a;
            cap.x = next;
            body_cont = &cap;
        }
        int end_inner = rx_match_cont(rx, node->x, at, body_cont);
        if (end_inner < 0) {
            if (capturing) {
                rx->gs[node->a] = save_s;
                rx->ge[node->a] = save_e;
            }
            return -1;
        }
        return after ? rx_match_cont(rx, after, end_inner, NULL) : end_inner;
    }
    int end = 0;
    if (!rx_match_one(rx, node, at, &end)) {
        return -1;
    }
    rx_node *after = NULL;
    int use_cont = rx_chain_cont(node->next, cont, &after);
    rx_node *next = use_cont ? cont : node->next;
    int rest = rx_match_cont(rx, next, end, after);
    return rest;
}

int spacebound_string_matches(void *sv, void *regex) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    rx_parse ps;
    rx_node *root = NULL;
    uint16_t *ru = NULL;
    int rn = 0;
    if (!rx_compile(regex, &ps, &root, &ru, &rn)) {
        return 0;
    }
    string_t *s = sv;
    int sn = 0;
    uint16_t *su = utf16_units(s->data, s->len, &sn);
    rx_node eol;
    memset(&eol, 0, sizeof(eol));
    eol.kind = RX_EOL;
    eol.a = 1;
    rx_run run;
    rx_prepare(&run, su, sn, ps.fold);
    int end = rx_match_cont(&run, root, 0, &eol);
    rx_free(root);
    free(su);
    free(ru);
    return end == sn;
}

spacebound_class_t spacebound_Pattern_class = {CLASS_HEADER, "java/util/regex/Pattern", &spacebound_Object_class, NULL, 0};
spacebound_class_t spacebound_Matcher_class = {CLASS_HEADER, "java/util/regex/Matcher", &spacebound_Object_class, NULL, 0};

typedef struct {
    spacebound_class_t *cls;
    void *pattern;
    // The text that the program gave: `pattern` is a quotation for LITERAL.
    void *text;
    int flags;
    int group_count;
} spacebound_pattern_t;

typedef struct {
    spacebound_class_t *cls;
    void *pattern;
    void *text;
    int flags;
    // Where appendReplacement goes on.
    int append_at;
    int first;
    int last;
    int from;
    int group_count;
    // Capture spans of the last match, -1 where a group took no part in it.
    int group_start[RX_NGROUP];
    int group_end[RX_NGROUP];
} spacebound_matcher_t;

// Pattern.quote: a quotation, with each \E of the text outside of it.
void *spacebound_pattern_quote(void *text) {
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = text;
    void *sb = spacebound_sb_new();
    sb_put(sb, "\\Q", 2);
    const char *at = s->data;
    for (const char *end; (end = strstr(at, "\\E")); at = end + 2) {
        sb_put(sb, at, (int)(end - at));
        sb_put(sb, "\\E\\\\E\\Q", 7);
    }
    sb_put(sb, at, (int)(s->data + s->len - at));
    sb_put(sb, "\\E", 2);
    return spacebound_sb_tostring(sb);
}

void *spacebound_pattern_compile_flags(void *regex, int flags) {
    rx_parse ps;
    rx_node *root = NULL;
    uint16_t *ru = NULL;
    int rn = 0;
    if (flags & ~0x1ff) {
        char message[48];
        snprintf(message, sizeof(message), "Unknown flag 0x%x", (unsigned)flags);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
        return NULL;
    }
    if (flags & RX_FLAG_CANON_EQ) {
        fprintf(stderr, "spacebound: Pattern.CANON_EQ is not supported\n");
        abort();
    }
    void *text = regex;
    if (regex && flags & RX_FLAG_LITERAL) {
        regex = spacebound_pattern_quote(regex);
    }
    if (!rx_compile_flags(regex, flags, &ps, &root, &ru, &rn)) {
        return NULL;
    }
    rx_free(root);
    free(ru);
    void *pattern = spacebound_alloc(sizeof(spacebound_pattern_t));
    ((spacebound_pattern_t *)pattern)->cls = &spacebound_Pattern_class;
    ((spacebound_pattern_t *)pattern)->pattern = regex;
    ((spacebound_pattern_t *)pattern)->text = text;
    ((spacebound_pattern_t *)pattern)->flags = flags | (flags & 256 ? 64 : 0);
    ((spacebound_pattern_t *)pattern)->group_count = ps.group;
    return pattern;
}

void *spacebound_pattern_compile(void *regex) {
    return spacebound_pattern_compile_flags(regex, 0);
}

void *spacebound_pattern_text(void *pattern) {
    return ((spacebound_pattern_t *)pattern)->text;
}

int spacebound_pattern_flags(void *pattern) {
    return ((spacebound_pattern_t *)pattern)->flags;
}

void *spacebound_pattern_split_limit(void *pattern, void *input, int limit) {
    if (!input) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    void *text = spacebound_cs_tostring(input);
    if (spacebound_pending) {
        return NULL;
    }
    spacebound_pattern_t *p = pattern;
    return string_split(text, p->pattern, p->flags, limit);
}

void *spacebound_pattern_split(void *pattern, void *input) {
    return spacebound_pattern_split_limit(pattern, input, 0);
}

void *spacebound_pattern_matcher(void *pattern, void *input) {
    if (!input) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"java.lang.CharSequence.length()\" because \"this.text\" is null");
        return NULL;
    }
    void *text = input;
    spacebound_class_t *meta = *(spacebound_class_t **)input;
    if (meta != &spacebound_String_class) {
        text = spacebound_cs_tostring(input);
        if (spacebound_pending) {
            return NULL;
        }
    }
    void *matcher = spacebound_alloc(sizeof(spacebound_matcher_t));
    spacebound_matcher_t *m = matcher;
    m->cls = &spacebound_Matcher_class;
    m->pattern = ((spacebound_pattern_t *)pattern)->pattern;
    m->text = text;
    m->flags = ((spacebound_pattern_t *)pattern)->flags;
    m->group_count = ((spacebound_pattern_t *)pattern)->group_count;
    m->append_at = 0;
    m->first = -1;
    m->last = 0;
    m->from = 0;
    return matcher;
}

typedef enum { MATCH_FIND, MATCH_ALL, MATCH_START } match_mode_t;

static int matcher_search(spacebound_matcher_t *m, int from, match_mode_t mode) {
    rx_parse ps;
    rx_node *root = NULL;
    uint16_t *ru = NULL;
    int rn = 0;
    if (!rx_compile_flags(m->pattern, m->flags, &ps, &root, &ru, &rn)) {
        return 0;
    }
    string_t *s = m->text;
    int sn = 0;
    uint16_t *su = utf16_units(s->data, s->len, &sn);
    rx_run run;
    rx_prepare(&run, su, sn, ps.fold);
    int hit = 0;
    int end = 0;
    int found = 0;
    if (mode != MATCH_FIND) {
        rx_node eol;
        memset(&eol, 0, sizeof(eol));
        eol.kind = RX_EOL;
        eol.a = 1;
        int matched = mode == MATCH_ALL ? rx_match_cont(&run, root, 0, &eol) : rx_match(&run, root, 0);
        if (mode == MATCH_ALL ? matched == sn : matched >= 0) {
            end = matched;
            found = 1;
            run.gs[0] = 0;
            run.ge[0] = end;
        }
    } else if (from <= sn && rx_find(&run, root, from, &hit, &end)) {
        found = 1;
    }
    rx_free(root);
    free(su);
    free(ru);
    if (!found) {
        m->first = -1;
        return 0;
    }
    m->first = hit;
    m->last = end;
    m->from = end == hit ? end + 1 : end;
    memcpy(m->group_start, run.gs, sizeof(m->group_start));
    memcpy(m->group_end, run.ge, sizeof(m->group_end));
    return 1;
}

int spacebound_matcher_find(void *matcher) {
    spacebound_matcher_t *m = matcher;
    return matcher_search(m, m->from, MATCH_FIND);
}

int spacebound_matcher_matches(void *matcher) {
    spacebound_matcher_t *m = matcher;
    m->from = 0;
    return matcher_search(m, 0, MATCH_ALL);
}

int spacebound_matcher_looking_at(void *matcher) {
    spacebound_matcher_t *m = matcher;
    m->from = 0;
    return matcher_search(m, 0, MATCH_START);
}

void *spacebound_matcher_reset(void *matcher) {
    spacebound_matcher_t *m = matcher;
    m->first = -1;
    m->last = 0;
    m->from = 0;
    m->append_at = 0;
    return m;
}

static void matcher_need_match(spacebound_matcher_t *m) {
    if (m->first < 0) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "No match found");
    }
}

int spacebound_matcher_start(void *matcher) {
    spacebound_matcher_t *m = matcher;
    matcher_need_match(m);
    return spacebound_pending ? -1 : m->first;
}

int spacebound_matcher_end(void *matcher) {
    spacebound_matcher_t *m = matcher;
    matcher_need_match(m);
    return spacebound_pending ? -1 : m->last;
}

void *spacebound_matcher_group(void *matcher) {
    spacebound_matcher_t *m = matcher;
    matcher_need_match(m);
    if (spacebound_pending) {
        return NULL;
    }
    return spacebound_string_substring(m->text, m->first, m->last);
}

int spacebound_matcher_find_from(void *matcher, int from) {
    spacebound_matcher_t *m = matcher;
    int length = spacebound_string_length(m->text);
    if (from < 0 || from > length) {
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", "Illegal start index");
        return 0;
    }
    spacebound_matcher_reset(m);
    return matcher_search(m, from, MATCH_FIND);
}

static int matcher_need_group(spacebound_matcher_t *m, int group) {
    matcher_need_match(m);
    if (spacebound_pending) {
        return 0;
    }
    if (group < 0 || group > m->group_count || group >= RX_NGROUP) {
        char message[32];
        snprintf(message, sizeof(message), "No group %d", group);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", message);
        return 0;
    }
    return 1;
}

int spacebound_matcher_group_start(void *matcher, int group) {
    spacebound_matcher_t *m = matcher;
    return matcher_need_group(m, group) ? m->group_start[group] : -1;
}

int spacebound_matcher_group_end(void *matcher, int group) {
    spacebound_matcher_t *m = matcher;
    return matcher_need_group(m, group) ? m->group_end[group] : -1;
}

void *spacebound_matcher_group_text(void *matcher, int group) {
    spacebound_matcher_t *m = matcher;
    if (!matcher_need_group(m, group) || m->group_start[group] < 0) {
        return NULL;
    }
    return spacebound_string_substring(m->text, m->group_start[group], m->group_end[group]);
}

int spacebound_matcher_group_count(void *matcher) {
    return ((spacebound_matcher_t *)matcher)->group_count;
}

// Without region(), the region is the text.
int spacebound_matcher_region_start(void *matcher) {
    (void)matcher;
    return 0;
}

int spacebound_matcher_region_end(void *matcher) {
    return spacebound_string_length(((spacebound_matcher_t *)matcher)->text);
}

// The number of a named group.
static int matcher_named_group(spacebound_matcher_t *m, void *name) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", "Group name");
        return -1;
    }
    matcher_need_match(m);
    rx_parse ps;
    rx_node *root = NULL;
    uint16_t *ru = NULL;
    int rn = 0;
    if (spacebound_pending || !rx_compile_flags(m->pattern, m->flags, &ps, &root, &ru, &rn)) {
        return -1;
    }
    rx_free(root);
    free(ru);
    for (int i = 0; i < ps.nnames; i++) {
        if (strcmp(ps.names[i], ((string_t *)name)->data) == 0) {
            return ps.name_group[i];
        }
    }
    char message[128];
    snprintf(message, sizeof(message), "No group with name <%s>", ((string_t *)name)->data);
    spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
    return -1;
}

void *spacebound_matcher_named_text(void *matcher, void *name) {
    int group = matcher_named_group(matcher, name);
    return group < 0 ? NULL : spacebound_matcher_group_text(matcher, group);
}

int spacebound_matcher_named_start(void *matcher, void *name) {
    int group = matcher_named_group(matcher, name);
    return group < 0 ? -1 : spacebound_matcher_group_start(matcher, group);
}

int spacebound_matcher_named_end(void *matcher, void *name) {
    int group = matcher_named_group(matcher, name);
    return group < 0 ? -1 : spacebound_matcher_group_end(matcher, group);
}

int spacebound_pattern_matches(void *regex, void *input) {
    void *pattern = spacebound_pattern_compile(regex);
    if (spacebound_pending || !pattern) {
        return 0;
    }
    void *matcher = spacebound_pattern_matcher(pattern, input);
    if (spacebound_pending || !matcher) {
        return 0;
    }
    return spacebound_matcher_matches(matcher);
}

static void units_append(uint16_t **buf, int *len, int *cap, const uint16_t *src, int n) {
    if (n <= 0) {
        return;
    }
    if (*len + n > *cap) {
        int next = *cap ? *cap * 2 : 16;
        while (next < *len + n) {
            next *= 2;
        }
        uint16_t *grown = realloc(*buf, sizeof(uint16_t) * (size_t)next);
        if (!grown) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        *buf = grown;
        *cap = next;
    }
    memcpy(*buf + *len, src, sizeof(uint16_t) * (size_t)n);
    *len += n;
}

static int expand_replacement(rx_run *run, const rx_parse *ps, const uint16_t *repl, int rn,
                              uint16_t **buf, int *len, int *cap) {
    int group_count = ps->group;
    int cursor = 0;
    while (cursor < rn) {
        int next = repl[cursor];
        if (next == '\\') {
            cursor++;
            if (cursor == rn) {
                spacebound_throw_builtin("java/lang/IllegalArgumentException",
                    "character to be escaped is missing");
                return 0;
            }
            uint16_t ch = repl[cursor++];
            units_append(buf, len, cap, &ch, 1);
        } else if (next == '$') {
            cursor++;
            if (cursor == rn) {
                spacebound_throw_builtin("java/lang/IllegalArgumentException",
                    "Illegal group reference: group index is missing");
                return 0;
            }
            next = repl[cursor];
            int ref = -1;
            if (next == '{') {
                cursor++;
                int begin = cursor;
                while (cursor < rn) {
                    int c = repl[cursor];
                    int alnum = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
                    if (!alnum) {
                        break;
                    }
                    cursor++;
                }
                if (begin == cursor) {
                    spacebound_throw_builtin("java/lang/IllegalArgumentException",
                        "named capturing group has 0 length name");
                    return 0;
                }
                if (cursor >= rn || repl[cursor] != '}') {
                    spacebound_throw_builtin("java/lang/IllegalArgumentException",
                        "named capturing group is missing trailing '}'");
                    return 0;
                }
                if (repl[begin] >= '0' && repl[begin] <= '9') {
                    char msg[96];
                    int name_n = cursor - begin;
                    if (name_n > 40) {
                        name_n = 40;
                    }
                    char name[41];
                    for (int i = 0; i < name_n; i++) {
                        name[i] = (char)repl[begin + i];
                    }
                    name[name_n] = 0;
                    snprintf(msg, sizeof(msg), "capturing group name {%s} starts with digit character", name);
                    spacebound_throw_builtin("java/lang/IllegalArgumentException", msg);
                    return 0;
                }
                char msg[96];
                int name_n = cursor - begin;
                if (name_n > 40) {
                    name_n = 40;
                }
                char name[41];
                for (int i = 0; i < name_n; i++) {
                    name[i] = (char)repl[begin + i];
                }
                name[name_n] = 0;
                int group = 0;
                for (int i = 0; i < ps->nnames && !group; i++) {
                    group = strcmp(ps->names[i], name) == 0 ? ps->name_group[i] : 0;
                }
                if (group) {
                    cursor++;
                    if (group < RX_NGROUP && run->gs[group] >= 0 && run->ge[group] >= 0) {
                        units_append(buf, len, cap, run->in + run->gs[group], run->ge[group] - run->gs[group]);
                    }
                    continue;
                }
                snprintf(msg, sizeof(msg), "No group with name {%s}", name);
                spacebound_throw_builtin("java/lang/IllegalArgumentException", msg);
                return 0;
            }
            ref = next - '0';
            if (ref < 0 || ref > 9) {
                spacebound_throw_builtin("java/lang/IllegalArgumentException", "Illegal group reference");
                return 0;
            }
            cursor++;
            while (cursor < rn) {
                int digit = repl[cursor] - '0';
                if (digit < 0 || digit > 9) {
                    break;
                }
                int next_ref = ref * 10 + digit;
                if (group_count < next_ref) {
                    break;
                }
                ref = next_ref;
                cursor++;
            }
            if (ref < 0 || ref > group_count) {
                char msg[32];
                snprintf(msg, sizeof(msg), "No group %d", ref);
                spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", msg);
                return 0;
            }
            if (ref < RX_NGROUP && run->gs[ref] >= 0 && run->ge[ref] >= 0) {
                units_append(buf, len, cap, run->in + run->gs[ref], run->ge[ref] - run->gs[ref]);
            }
        } else {
            uint16_t ch = (uint16_t)next;
            units_append(buf, len, cap, &ch, 1);
            cursor++;
        }
    }
    return 1;
}

static void *string_replace_regex(void *sv, void *regex, int flags, void *replacement, int first_only) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    rx_parse ps;
    rx_node *root = NULL;
    uint16_t *ru = NULL;
    int rn = 0;
    if (!rx_compile_flags(regex, flags, &ps, &root, &ru, &rn)) {
        return NULL;
    }
    if (!replacement) {
        rx_free(root);
        free(ru);
        if (first_only) {
            spacebound_throw_builtin("java/lang/NullPointerException", "replacement");
        } else {
            spacebound_throw_builtin(
                "java/lang/NullPointerException",
                "Cannot invoke \"String.length()\" because \"replacement\" is null");
        }
        return NULL;
    }
    string_t *s = sv;
    string_t *repl_s = replacement;
    int sn = 0;
    int repl_n = 0;
    uint16_t *su = utf16_units(s->data, s->len, &sn);
    uint16_t *repl = utf16_units(repl_s->data, repl_s->len, &repl_n);
    rx_run run;
    rx_prepare(&run, su, sn, ps.fold);
    int last = 0;
    int first = -1;
    int append = 0;
    int replaced = 0;
    uint16_t *out = NULL;
    int out_n = 0;
    int out_cap = 0;
    while (1) {
        int next = last;
        if (next == first) {
            next++;
        }
        if (next > sn) {
            break;
        }
        int hit = 0;
        int end = 0;
        if (!rx_find(&run, root, next, &hit, &end)) {
            break;
        }
        units_append(&out, &out_n, &out_cap, su + append, hit - append);
        if (!expand_replacement(&run, &ps, repl, repl_n, &out, &out_n, &out_cap)) {
            free(out);
            free(su);
            free(repl);
            free(ru);
            rx_free(root);
            return NULL;
        }
        append = end;
        last = end;
        first = hit;
        replaced = 1;
        if (first_only) {
            break;
        }
    }
    void *result;
    if (!replaced) {
        result = s;
    } else {
        units_append(&out, &out_n, &out_cap, su + append, sn - append);
        result = string_from_units(out, out_n);
    }
    free(out);
    free(su);
    free(repl);
    free(ru);
    rx_free(root);
    return result;
}

void *spacebound_string_replace_all(void *sv, void *regex, void *replacement) {
    return string_replace_regex(sv, regex, 0, replacement, 0);
}

void *spacebound_string_replace_first(void *sv, void *regex, void *replacement) {
    return string_replace_regex(sv, regex, 0, replacement, 1);
}

void *spacebound_matcher_replace_all(void *matcher, void *replacement) {
    spacebound_matcher_t *m = spacebound_matcher_reset(matcher);
    return string_replace_regex(m->text, m->pattern, m->flags, replacement, 0);
}

void *spacebound_matcher_replace_first(void *matcher, void *replacement) {
    spacebound_matcher_t *m = spacebound_matcher_reset(matcher);
    return string_replace_regex(m->text, m->pattern, m->flags, replacement, 1);
}

// Matcher.quoteReplacement
void *spacebound_quote_replacement(void *text) {
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = text;
    void *sb = spacebound_sb_new();
    for (int i = 0; i < s->len; i++) {
        if (s->data[i] == '\\' || s->data[i] == '$') {
            sb_put(sb, "\\", 1);
        }
        sb_put(sb, s->data + i, 1);
    }
    return spacebound_sb_tostring(sb);
}

void *spacebound_matcher_append_replacement(void *matcher, void *builder, void *replacement) {
    spacebound_matcher_t *m = matcher;
    if (m->first < 0) {
        spacebound_throw_builtin("java/lang/IllegalStateException", "No match found");
        return NULL;
    }
    if (!replacement || !builder) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    rx_parse ps;
    rx_node *root = NULL;
    uint16_t *ru = NULL;
    int rn = 0;
    if (!rx_compile_flags(m->pattern, m->flags, &ps, &root, &ru, &rn)) {
        return NULL;
    }
    rx_free(root);
    free(ru);
    string_t *s = m->text;
    string_t *repl_s = replacement;
    int sn = 0;
    int repl_n = 0;
    uint16_t *su = utf16_units(s->data, s->len, &sn);
    uint16_t *repl = utf16_units(repl_s->data, repl_s->len, &repl_n);
    rx_run run;
    rx_prepare(&run, su, sn, ps.fold);
    memcpy(run.gs, m->group_start, sizeof(run.gs));
    memcpy(run.ge, m->group_end, sizeof(run.ge));
    uint16_t *out = NULL;
    int out_n = 0;
    int out_cap = 0;
    units_append(&out, &out_n, &out_cap, su + m->append_at, m->first - m->append_at);
    if (expand_replacement(&run, &ps, repl, repl_n, &out, &out_n, &out_cap)) {
        spacebound_builtin_append(builder, string_from_units(out, out_n));
        m->append_at = m->last;
    }
    free(out);
    free(su);
    free(repl);
    return m;
}

void *spacebound_matcher_append_tail(void *matcher, void *builder) {
    spacebound_matcher_t *m = matcher;
    if (!builder) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    int length = spacebound_string_length(m->text);
    return spacebound_builtin_append(builder, spacebound_string_substring(m->text, m->append_at, length));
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
        int32_t *ea = (int32_t *)ARRAY_DATA(a);
        int32_t *eb = (int32_t *)ARRAY_DATA(b);
        for (int i = 0; i < n; i++) {
            if (ea[i] != eb[i]) {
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
            int x = (signed char)((int32_t *)ARRAY_DATA(a))[i];
            int y = (signed char)((int32_t *)ARRAY_DATA(b))[i];
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[S") == 0) {
            int x = (int16_t)((int32_t *)ARRAY_DATA(a))[i];
            int y = (int16_t)((int32_t *)ARRAY_DATA(b))[i];
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[C") == 0) {
            unsigned x = (unsigned)((int32_t *)ARRAY_DATA(a))[i] & 0xffffu;
            unsigned y = (unsigned)((int32_t *)ARRAY_DATA(b))[i] & 0xffffu;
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
        int32_t x = ((int32_t *)ARRAY_DATA(a))[i];
        int32_t y = ((int32_t *)ARRAY_DATA(b))[i];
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

int spacebound_arrays_deep_equals(void *a, void *b) {
    if (a == b) {
        return 1;
    }
    if (!a || !b) {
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
        if (!ea[i] || !arrays_deep_equals0(ea[i], eb[i])) {
            return 0;
        }
    }
    return 1;
}

static int arrays_deep_equals0(void *e1, void *e2) {
    if (!e2) {
        return 0;
    }
    if (array_is_object_array(e1) && array_is_object_array(e2)) {
        return spacebound_arrays_deep_equals(e1, e2);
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
    append_bytes(buf, len, cap, s->data, s->len);
}

static void arrays_deep_tostring_rec(void *a, char **buf, int *len, int *cap, void **seen, int *seen_n, int seen_cap);

void *spacebound_arrays_deep_tostring(void *a) {
    if (!a) {
        return spacebound_new_string("null", 4);
    }
    char *buf = NULL;
    int len = 0;
    int cap = 0;
    void *seen[64];
    int seen_n = 0;
    arrays_deep_tostring_rec(a, &buf, &len, &cap, seen, &seen_n, 64);
    void *out = spacebound_new_string(buf ? buf : "", len);
    free(buf);
    return out;
}

static void arrays_deep_tostring_rec(void *a, char **buf, int *len, int *cap, void **seen, int *seen_n, int seen_cap) {
    if (!a) {
        append_bytes(buf, len, cap, "null", 4);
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

static void throw_range(const char *cls, int begin, int end, int length) {
    char buf[96];
    snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, length);
    spacebound_throw_builtin(cls, buf);
}

void spacebound_string_get_chars(void *sv, int begin, int end, void *dst, int dst_begin) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    string_t *s = sv;
    int n = string_unit_len(s);
    if (begin < 0 || begin > end || end > n) {
        throw_range("java/lang/StringIndexOutOfBoundsException", begin, end, n);
        return;
    }
    if (!dst) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"dst\" is null");
        return;
    }
    array_header_t *header = dst;
    int count = end - begin;
    if (dst_begin < 0 || count > header->length - dst_begin) {
        throw_range("java/lang/IndexOutOfBoundsException", dst_begin, dst_begin + count, header->length);
        return;
    }
    int32_t *slots = (int32_t *)ARRAY_DATA(dst);
    for (int i = 0; i < count; i++) {
        slots[dst_begin + i] = string_unit_at_s(s, begin + i);
    }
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
    int sl = string_unit_len(s);
    int pl = string_unit_len(p);
    if (pl == 0) {
        if (from < 0) {
            return -1;
        }
        return from < sl ? from : sl;
    }
    if (from < 0) {
        return -1;
    }
    int start = from;
    if (start > sl - pl) {
        start = sl - pl;
    }
    for (int i = start; i >= 0; i--) {
        int hit = 1;
        for (int j = 0; j < pl; j++) {
            if (string_unit_at_s(s, i + j) != string_unit_at_s(p, j)) {
                hit = 0;
                break;
            }
        }
        if (hit) {
            return i;
        }
    }
    return -1;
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
    int sl = string_unit_len(s);
    if (begin < 0 || begin > end || end > sl) {
        throw_range("java/lang/StringIndexOutOfBoundsException", begin, end, sl);
        return -1;
    }
    int pl = string_unit_len(p);
    if (pl == 0) {
        return begin;
    }
    for (int i = begin; i + pl <= end; i++) {
        int hit = 1;
        for (int j = 0; j < pl; j++) {
            if (string_unit_at_s(s, i + j) != string_unit_at_s(p, j)) {
                hit = 0;
                break;
            }
        }
        if (hit) {
            return i;
        }
    }
    return -1;
}

int spacebound_string_indexof_cp_range(void *sv, int ch, int begin, int end) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    string_t *s = sv;
    int sl = string_unit_len(s);
    if (begin < 0 || begin > end || end > sl) {
        throw_range("java/lang/StringIndexOutOfBoundsException", begin, end, sl);
        return -1;
    }
    if (ch < 0 || ch > 0x10FFFF) {
        return -1;
    }
    int n = 0;
    uint16_t *u = utf16_units(s->data, s->len, &n);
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

static void split_add_part(void ***parts, int *count, int *cap, void *part) {
    if (*count == *cap) {
        int next = *cap ? *cap * 2 : 8;
        *parts = grow_refs(*parts, (size_t)*count, (size_t)next);
        *cap = next;
    }
    (*parts)[(*count)++] = part;
}

void *spacebound_string_split_delims(void *sv, void *regex, int limit) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!regex) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"regex\" is null");
        return NULL;
    }
    string_t *s = sv;
    string_t *r = regex;
    int sn = 0;
    int rn = 0;
    uint16_t *su = utf16_units(s->data, s->len, &sn);
    uint16_t *ru = utf16_units(r->data, r->len, &rn);
    void **parts = NULL;
    int count = 0;
    int cap = 0;
    int index = 0;
    int limited = limit > 0;
    int match_count = 0;
    int one = 0;
    if (!pattern_needs_regex(ru, rn) && regex_literal_unit(ru, rn, &one)) {
        for (int i = 0; i < sn; i++) {
            if (su[i] != one) {
                continue;
            }
            if (!limited || match_count < limit - 1) {
                split_add_part(&parts, &count, &cap, string_slice_units(s, index, i));
                split_add_part(&parts, &count, &cap, string_slice_units(s, i, i + 1));
                index = i + 1;
                match_count++;
            } else {
                break;
            }
        }
    } else {
        rx_parse ps;
        memset(&ps, 0, sizeof(ps));
        ps.p = ru;
        ps.n = rn;
        rx_node *root = rx_parse_alt(&ps, 0);
        if (!ps.failed && ps.i != ps.n) {
            rx_fail(&ps, "Unexpected internal error", ps.i);
        }
        if (ps.failed) {
            int unmatched = strcmp(ps.err, "Unmatched closing ')'") == 0;
            throw_pattern_syntax(ps.err, ps.err_at, r, unmatched);
            rx_free(root);
            free(su);
            free(ru);
            return NULL;
        }
        rx_run run;
        memset(&run, 0, sizeof(run));
        run.in = su;
        run.n = sn;
        run.fold = ps.fold;
        for (int g = 0; g < RX_NGROUP; g++) {
            run.gs[g] = -1;
            run.ge[g] = -1;
        }
        int search = 0;
        int first = -1;
        int last = 0;
        int found_any = 0;
        while (search <= sn) {
            int next = last;
            if (found_any && next == first) {
                next++;
            }
            if (next > sn) {
                break;
            }
            int hit = -1;
            int end = -1;
            run.anchor = next;
            for (int at = next; at <= sn; at++) {
                run.steps = 0;
                int matched = rx_match(&run, root, at);
                if (matched >= 0) {
                    hit = at;
                    end = matched;
                    break;
                }
            }
            if (hit < 0) {
                break;
            }
            found_any = 1;
            first = hit;
            last = end;
            if (index == 0 && hit == 0 && end == 0) {
                search = last;
                continue;
            }
            if (!limited || match_count < limit - 1) {
                split_add_part(&parts, &count, &cap, string_slice_units(s, index, hit));
                split_add_part(&parts, &count, &cap, string_slice_units(s, hit, end));
                index = end;
                match_count++;
            } else {
                break;
            }
            search = last;
        }
        rx_free(root);
    }
    if (match_count == 0) {
        free(su);
        free(ru);
        void *array = spacebound_new_objarray(&spacebound_String_class, 1);
        ((void **)ARRAY_DATA(array))[0] = s;
        return array;
    }
    split_add_part(&parts, &count, &cap, string_slice_units(s, index, sn));
    if (limit == 0) {
        while (count > 0) {
            string_t *tail = parts[count - 1];
            if (string_unit_len(tail) != 0) {
                break;
            }
            count--;
        }
    }
    void *array = spacebound_new_objarray(&spacebound_String_class, count);
    void **slots = (void **)ARRAY_DATA(array);
    for (int i = 0; i < count; i++) {
        slots[i] = parts[i];
    }
    free(su);
    free(ru);
    return array;
}

void spacebound_sb_ensure_capacity(void *v, int minimum) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (minimum <= 0) {
        return;
    }
    sb_t *sb = v;
    if (minimum <= sb->ccap) {
        return;
    }
    int next = sb->ccap * 2 + 2;
    if (next < minimum) {
        next = minimum;
    }
    if (next < sb->ccap) {
        next = minimum;
    }
    sb->ccap = next;
    if (next > sb->cap) {
        char *buf = realloc(sb->buf, (size_t)next * 4u);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        sb->buf = buf;
        sb->cap = next * 4;
    }
}

void spacebound_sb_trim(void *v) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    sb_t *sb = v;
    sb->ccap = sb->units;
}

void spacebound_sb_get_chars(void *v, int begin, int end, void *dst, int dst_begin) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    void *text = spacebound_sb_tostring(v);
    if (spacebound_pending) {
        return;
    }
    spacebound_string_get_chars(text, begin, end, dst, dst_begin);
}

void spacebound_sb_init_cs(void *sb, void *cs) {
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (!cs) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    void *text = spacebound_cs_tostring(cs);
    if (spacebound_pending) {
        return;
    }
    spacebound_sb_init_string(sb, text);
}

void spacebound_sb_repeat_cs(void *v, void *cs, int count) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (count < 0) {
        char buf[48];
        snprintf(buf, sizeof(buf), "count is negative: %d", count);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    if (count == 0) {
        return;
    }
    void *text = cs ? spacebound_cs_tostring(cs) : spacebound_string_null();
    if (spacebound_pending) {
        return;
    }
    if (count == 1) {
        spacebound_sb_append_string(v, text);
        return;
    }
    string_t *s = text;
    if (string_unit_len(s) == 0) {
        return;
    }
    for (int i = 0; i < count; i++) {
        spacebound_sb_append_string(v, text);
        if (spacebound_pending) {
            return;
        }
    }
}

int spacebound_sb_code_point_at(void *v, int index) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_code_point_at(spacebound_sb_tostring(v), index);
}

int spacebound_sb_code_point_before(void *v, int index) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_code_point_before(spacebound_sb_tostring(v), index);
}

int spacebound_sb_code_point_count(void *v, int begin, int end) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_code_point_count(spacebound_sb_tostring(v), begin, end);
}

int spacebound_sb_offset_by_cp(void *v, int index, int offset) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_offset_by_cp(spacebound_sb_tostring(v), index, offset);
}

int spacebound_sb_last_indexof_from(void *v, void *part, int from) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    return spacebound_string_last_indexof_from(spacebound_sb_tostring(v), part, from);
}

void spacebound_sb_insert_text(void *v, int offset, void *text) {
    spacebound_sb_insert_string(v, offset, text ? text : spacebound_string_null());
}

void spacebound_sb_insert_chars(void *v, int offset, void *chars, int start, int len, int ranged) {
    void *text = ranged ? spacebound_string_valueof_chars_range(chars, start, len)
                        : spacebound_string_valueof_chars(chars);
    if (spacebound_pending) {
        return;
    }
    spacebound_sb_insert_string(v, offset, text);
}

void spacebound_sb_insert_cs_range(void *v, int offset, void *cs, int start, int end) {
    if (!cs) {
        cs = spacebound_string_null();
    }
    void *text = spacebound_cs_subsequence(cs, start, end);
    if (spacebound_pending) {
        return;
    }
    spacebound_sb_insert_string(v, offset, text);
}

static int float_compare_bits(unsigned ab, unsigned bb) {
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

static int double_compare_bits(unsigned long long ab, unsigned long long bb) {
    double a = bits_d(ab);
    double b = bits_d(bb);
    if (a < b) return -1;
    if (a > b) return 1;
    unsigned long long ac = double_to_long_bits(ab);
    unsigned long long bc = double_to_long_bits(bb);
    long long ai = (long long)ac;
    long long bi = (long long)bc;
    return ai == bi ? 0 : (ai < bi ? -1 : 1);
}

static int cmp_short(const void *a, const void *b) {
    int x = *(const int32_t *)a;
    int y = *(const int32_t *)b;
    return (x > y) - (x < y);
}

static int cmp_char(const void *a, const void *b) {
    unsigned x = (unsigned)*(const int32_t *)a & 0xffffu;
    unsigned y = (unsigned)*(const int32_t *)b & 0xffffu;
    return (x > y) - (x < y);
}

static int cmp_float_slot(const void *a, const void *b) {
    return float_compare_bits((unsigned)*(const int32_t *)a, (unsigned)*(const int32_t *)b);
}

static int cmp_double_slot(const void *a, const void *b) {
    return double_compare_bits(*(const unsigned long long *)a, *(const unsigned long long *)b);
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
        return float_compare_bits((unsigned)spacebound_float_floatvalue(left),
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
        spacebound_check_cast(right, "java/lang/StringBuilder");
        if (spacebound_pending) {
            return 0;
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
    reject_proxy(recv, "java/lang/Object.toString");
    return spacebound_default_tostring(recv);
}

int spacebound_builtin_equals(void *recv, void *other) {
    reject_proxy(recv, "java/lang/Object.equals");
    return spacebound_object_equals(recv, other);
}

int spacebound_builtin_hash_code(void *recv) {
    reject_proxy(recv, "java/lang/Object.hashCode");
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
    }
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
            memmove(a + left + 1, a + left, sizeof(void *) * (size_t)n);
        }
        a[left] = pivot;
    }
}

static void cts_reverse(void **a, int lo, int hi) {
    hi--;
    while (lo < hi) {
        void *t = a[lo];
        a[lo++] = a[hi];
        a[hi--] = t;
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
    a[dest++] = a[cursor2++];
    if (--len2 == 0) {
        cts_copy(a + dest, tmp + cursor1, len1);
        return;
    }
    if (len1 == 1) {
        cts_copy(a + dest, a + cursor2, len2);
        a[dest + len2] = tmp[cursor1];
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
                a[dest++] = a[cursor2++];
                count2++;
                count1 = 0;
                if (--len2 == 0) {
                    goto done;
                }
            } else {
                a[dest++] = tmp[cursor1++];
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
            a[dest++] = a[cursor2++];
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
            a[dest++] = tmp[cursor1++];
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
        a[dest + len2] = tmp[cursor1];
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
    a[dest--] = a[cursor1--];
    if (--len1 == 0) {
        cts_copy(a + dest - (len2 - 1), tmp, len2);
        return;
    }
    if (len2 == 1) {
        dest -= len1;
        cursor1 -= len1;
        cts_copy(a + dest + 1, a + cursor1 + 1, len1);
        a[dest] = tmp[cursor2];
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
                a[dest--] = a[cursor1--];
                count1++;
                count2 = 0;
                if (--len1 == 0) {
                    goto done;
                }
            } else {
                a[dest--] = tmp[cursor2--];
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
            a[dest--] = tmp[cursor2--];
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
            a[dest--] = a[cursor1--];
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
        a[dest] = tmp[cursor2];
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
        qsort(ARRAY_DATA(array), (size_t)header->length, 4, cmp_short);
    } else if (strcmp(name, "[C") == 0) {
        qsort(ARRAY_DATA(array), (size_t)header->length, 4, cmp_char);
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
            int v = ((int32_t *)ARRAY_DATA(array))[mid];
            if (kind == 'C') {
                unsigned uv = (unsigned)v & 0xffffu;
                unsigned uk = (unsigned)key & 0xffffu;
                cmp = (uv > uk) - (uv < uk);
            } else {
                cmp = (v > (int)key) - (v < (int)key);
            }
        } else if (kind == 'F') {
            cmp = float_compare_bits((unsigned)((int32_t *)ARRAY_DATA(array))[mid], (unsigned)key);
        } else if (kind == 'D') {
            cmp = double_compare_bits(((unsigned long long *)ARRAY_DATA(array))[mid], (unsigned long long)key);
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
        int width = (name[1] == 'J' || name[1] == 'D') ? 8 : 4;
        int avail = header->length - from;
        int copy = avail < n ? avail : n;
        if (copy > 0) {
            memcpy(ARRAY_DATA(out), (char *)ARRAY_DATA(array) + (size_t)from * (size_t)width,
                   (size_t)copy * (size_t)width);
        }
    } else {
        out = spacebound_new_objarray(&spacebound_Object_class, n);
        ((array_header_t *)out)->cls = header->cls;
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
        return;
    }
    if (strcmp(name, "[J") == 0 || strcmp(name, "[D") == 0) {
        long long *slots = (long long *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            slots[i] = bits;
        }
        return;
    }
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    int value = (int)bits;
    if (strcmp(name, "[Z") == 0) {
        value = value ? 1 : 0;
    } else if (strcmp(name, "[B") == 0) {
        value = (int)(int8_t)value;
    } else if (strcmp(name, "[S") == 0) {
        value = (int)(int16_t)value;
    } else if (strcmp(name, "[C") == 0) {
        value = value & 0xffff;
    }
    for (int i = 0; i < header->length; i++) {
        slots[i] = value;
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
    return spacebound_new_string(buf, n);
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
    uint16_t *units = utf16_units(s->data, s->len, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)s->len + 64;
        char *buf = malloc(cap);
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", s->len, s->data);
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
    if (s->len == 0) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Zero length string");
        return 0;
    }
    int n = 0;
    uint16_t *units = utf16_units(s->data, s->len, &n);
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

int spacebound_long_compare(long long a, long long b) {
    return (a > b) - (a < b);
}

long long spacebound_long_highest_one(long long v) {
    unsigned long long u = (unsigned long long)v;
    if (u == 0) return 0;
    u |= u >> 1;
    u |= u >> 2;
    u |= u >> 4;
    u |= u >> 8;
    u |= u >> 16;
    u |= u >> 32;
    return (long long)(u - (u >> 1));
}

long long spacebound_long_lowest_one(long long v) {
    return v & -v;
}

int spacebound_long_nlz(long long v) {
    return v == 0 ? 64 : __builtin_clzll((unsigned long long)v);
}

int spacebound_long_ntz(long long v) {
    return v == 0 ? 64 : __builtin_ctzll((unsigned long long)v);
}

long long spacebound_long_rotate_left(long long v, int d) {
    unsigned long long u = (unsigned long long)v;
    d &= 63;
    return (long long)((u << d) | (u >> ((64 - d) & 63)));
}

long long spacebound_long_rotate_right(long long v, int d) {
    unsigned long long u = (unsigned long long)v;
    d &= 63;
    return (long long)((u >> d) | (u << ((64 - d) & 63)));
}

long long spacebound_long_reverse_bytes(long long v) {
    return (long long)__builtin_bswap64((unsigned long long)v);
}

int spacebound_long_signum(long long v) {
    return (v > 0) - (v < 0);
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

int spacebound_integer_lowest_one(int v) {
    return v & -v;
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
        size_t size = (size_t)s->len + 64;
        char *message = malloc(size);
        if (!message) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(message, size, "Value %d out of range from input %s", value, s->data);
        spacebound_throw_builtin("java/lang/NumberFormatException", message);
        free(message);
    }
    return value;
}

int spacebound_small_int_value(void *box) {
    return spacebound_builtin_int_value(box);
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
        snprintf(buf, sizeof(buf), "Value out of range. Value:\"%.*s\" Radix:10", text->len, text->data);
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
        snprintf(buf, sizeof(buf), "Value out of range. Value:\"%.*s\" Radix:10", text->len, text->data);
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    return v;
}

int spacebound_float_compare(unsigned a, unsigned b) {
    return float_compare_bits(a, b);
}

int spacebound_boolean_get(void *name) {
    void *prop = spacebound_system_get_property0(name);
    if (spacebound_pending) {
        spacebound_pending = 0;
        return 0;
    }
    return spacebound_boolean_parse(prop);
}

unsigned spacebound_math_min_f(unsigned ab, unsigned bb) {
    float a, b;
    memcpy(&a, &ab, sizeof(a));
    memcpy(&b, &bb, sizeof(b));
    if (isnan(a)) return ab;
    if (isnan(b)) return bb;
    if (a == 0.0f && b == 0.0f) {
        return ((ab | bb) & 0x80000000u) ? 0x80000000u : 0;
    }
    float r = a <= b ? a : b;
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

unsigned spacebound_math_max_f(unsigned ab, unsigned bb) {
    float a, b;
    memcpy(&a, &ab, sizeof(a));
    memcpy(&b, &bb, sizeof(b));
    if (isnan(a)) return ab;
    if (isnan(b)) return bb;
    if (a == 0.0f && b == 0.0f) {
        return ((ab & bb) & 0x80000000u) ? 0x80000000u : 0;
    }
    float r = a >= b ? a : b;
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

long long spacebound_math_clamp_lll(long long v, long long lo, long long hi) {
    if (lo > hi) {
        char buf[80];
        snprintf(buf, sizeof(buf), "%lld > %lld", lo, hi);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return 0;
    }
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

unsigned long long spacebound_math_clamp_ddd(unsigned long long vb, unsigned long long lob, unsigned long long hib) {
    double value = bits_d(vb);
    double min = bits_d(lob);
    double max = bits_d(hib);
    if (!(min < max)) {
        if (isnan(min)) {
            spacebound_throw_builtin("java/lang/IllegalArgumentException", "min is NaN");
            return 0;
        }
        if (isnan(max)) {
            spacebound_throw_builtin("java/lang/IllegalArgumentException", "max is NaN");
            return 0;
        }
        if (double_compare_bits(lob, hib) > 0) {
            char ab[64], bb[64], msg[140];
            format_fp(ab, sizeof(ab), min, 0);
            format_fp(bb, sizeof(bb), max, 0);
            snprintf(msg, sizeof(msg), "%s > %s", ab, bb);
            spacebound_throw_builtin("java/lang/IllegalArgumentException", msg);
            return 0;
        }
    }
    return (unsigned long long)spacebound_math_min_d(
        hib, (unsigned long long)spacebound_math_max_d(vb, lob));
}

unsigned spacebound_math_clamp_fff(unsigned vb, unsigned lob, unsigned hib) {
    float min, max;
    memcpy(&min, &lob, sizeof(min));
    memcpy(&max, &hib, sizeof(max));
    if (!(min < max)) {
        if (isnan(min)) {
            spacebound_throw_builtin("java/lang/IllegalArgumentException", "min is NaN");
            return 0;
        }
        if (isnan(max)) {
            spacebound_throw_builtin("java/lang/IllegalArgumentException", "max is NaN");
            return 0;
        }
        if (float_compare_bits(lob, hib) > 0) {
            char ab[64], bb[64], msg[140];
            format_fp(ab, sizeof(ab), (double)min, 1);
            format_fp(bb, sizeof(bb), (double)max, 1);
            snprintf(msg, sizeof(msg), "%s > %s", ab, bb);
            spacebound_throw_builtin("java/lang/IllegalArgumentException", msg);
            return 0;
        }
    }
    return spacebound_math_min_f(hib, spacebound_math_max_f(vb, lob));
}

static long long java_div_l(long long a, long long b) {
    if (a == LLONG_MIN && b == -1) {
        return LLONG_MIN;
    }
    return a / b;
}

long long spacebound_math_ceil_div_l(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    long long q = java_div_l(a, b);
    long long r = (a == LLONG_MIN && b == -1) ? 0 : a % b;
    if ((a ^ b) >= 0 && r != 0) {
        q++;
    }
    return q;
}

long long spacebound_math_ceil_mod_l(long long a, long long b) {
    long long q = spacebound_math_ceil_div_l(a, b);
    if (spacebound_pending) {
        return 0;
    }
    return a - q * b;
}

long long spacebound_math_mul_exact_li(long long a, int b) {
    __int128 p = (__int128)a * (__int128)b;
    if (p > LLONG_MAX || p < LLONG_MIN) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "long overflow");
        return 0;
    }
    return (long long)p;
}

long long spacebound_math_mul_full(int a, int b) {
    return (long long)a * (long long)b;
}

long long spacebound_math_mul_high(long long a, long long b) {
    return (long long)(((__int128)a * (__int128)b) >> 64);
}

int spacebound_math_div_exact_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
        return 0;
    }
    return a / b;
}

long long spacebound_math_div_exact_l(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == LLONG_MIN && b == -1) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "long overflow");
        return 0;
    }
    return a / b;
}

int spacebound_math_floor_div_exact_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
        return 0;
    }
    return spacebound_math_floor_div_i(a, b);
}

int spacebound_math_ceil_div_exact_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
        return 0;
    }
    return spacebound_math_ceil_div_i(a, b);
}

unsigned spacebound_math_fma_f(unsigned ab, unsigned bb, unsigned cb) {
    float a, b, c;
    memcpy(&a, &ab, sizeof(a));
    memcpy(&b, &bb, sizeof(b));
    memcpy(&c, &cb, sizeof(c));
    float r = fmaf(a, b, c);
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

unsigned spacebound_math_ulp_f(unsigned bits) {
    float a;
    memcpy(&a, &bits, sizeof(a));
    if (isnan(a)) return bits;
    if (isinf(a)) {
        float inf = INFINITY;
        unsigned out;
        memcpy(&out, &inf, sizeof(out));
        return out;
    }
    if (a == 0.0f) {
        float tiny = 0x1.0p-149f;
        unsigned out;
        memcpy(&out, &tiny, sizeof(out));
        return out;
    }
    int exp = ilogbf(a);
    if (exp < -126) exp = -126;
    float r = scalbnf(1.0f, exp - 23);
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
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
        return spacebound_new_string("Optional.empty", 14);
    }
    string_t *text = spacebound_default_tostring(o->value);
    int n = 9 + text->len + 1;
    char *buf = malloc((size_t)n);
    memcpy(buf, "Optional[", 9);
    memcpy(buf + 9, text->data, (size_t)text->len);
    buf[9 + text->len] = ']';
    void *out = spacebound_new_string(buf, n);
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
        char *buf = malloc((size_t)s->len + 1);
        memcpy(buf, s->data, (size_t)s->len);
        buf[s->len] = 0;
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
    int32_t *slots = (int32_t *)ARRAY_DATA(chars);
    for (int i = 0; i < header->length; i++) {
        char buf[4];
        int n = encode_code_point((uint32_t)slots[i] & 0xffffu, buf);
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
static pthread_mutex_t cleared_mu = PTHREAD_MUTEX_INITIALIZER;
static atomic_size_t cleared_count;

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

// The two fields of a weak reference the collector treats specially.
static void **weak_field(void *obj, int which) {
    const int32_t *refs = (*(spacebound_class_t **)obj)->gc_refs;
    return (void **)((char *)obj + refs[1 - refs[0] + which]);
}
#define WEAK_REFERENT 0
#define WEAK_QUEUE 1

static void sb_gc_scan_object(void *obj, size_t cell) {
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    const char *end = (char *)obj + cell;
    if (cls && cls->gc_refs) {
        // Compiled class: a count, then the byte offset of each reference.
        const int32_t *refs = cls->gc_refs;
        int32_t count = refs[0];
        if (count < 0) {
            count = -count;
            reference_list_push(&met_references, obj);
        }
        for (int32_t i = 1; i <= count; i++) {
            const char *slot = (char *)obj + refs[i];
            if (slot + sizeof(void *) <= end) {
                sb_gc_mark(*(const uintptr_t *)slot);
            }
        }
        return;
    }
    // Reference arrays and runtime structs. Unused cell space is zero.
    sb_gc_mark_range((char *)obj + sizeof(void *), end);
}

static void sb_gc_mark_roots(void) {
    for (static_roots_t *e = static_roots; e; e = e->next) {
        for (int i = 0; i < e->count; i++) {
            sb_gc_mark((uintptr_t)*e->fields[i]);
        }
    }
    for (immortal_t *n = atomic_load(&immortals); n; n = n->next) {
        sb_gc_mark_range(n->data, (char *)n->data + n->size);
    }
    for (enum_binding_t *b = enum_bindings; b; b = b->next) {
        sb_gc_mark((uintptr_t)b->cached);
    }
    for (int i = 0; i < sysprop_count; i++) {
        sb_gc_mark((uintptr_t)sysprop_entries[i].key);
        sb_gc_mark((uintptr_t)sysprop_entries[i].value);
    }
    sb_gc_mark((uintptr_t)properties);
    for (shutdown_hook_t *hook = shutdown_hooks; hook; hook = hook->next) {
        sb_gc_mark((uintptr_t)hook->thread);
    }
    sb_gc_mark((uintptr_t)spacebound_main_thread.context_class_loader);
    sb_gc_mark_range(class_loaders, (char *)class_loaders + sizeof(class_loaders));
    sb_gc_mark((uintptr_t)spacebound_main_thread.locals[0]);
    sb_gc_mark((uintptr_t)spacebound_main_thread.locals[1]);
    // An owned or contended monitor keeps its object, so that the exit
    // finds the same monitor again.
    for (size_t i = 0; i < monitor_buckets; i++) {
        for (monitor_node_t *n = monitor_table[i]; n; n = n->next) {
            if (atomic_load(&n->owner) || n->users > 0) {
                sb_gc_mark((uintptr_t)n->obj);
            }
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
    for (size_t i = 0; i < exception_buckets; i++) {
        for (exception_record_t *n = exception_records[i]; n; n = n->next) {
            if (n->marked || !sb_gc_is_live(n->obj)) {
                continue;
            }
            n->marked = 1;
            any = 1;
            sb_gc_mark((uintptr_t)n->message);
            sb_gc_mark((uintptr_t)n->cause);
            for (size_t k = 0; k < n->suppressed_count; k++) {
                sb_gc_mark((uintptr_t)n->suppressed[k]);
            }
        }
    }
    return any;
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
        void *ref = met_references.items[i];
        void **referent = weak_field(ref, WEAK_REFERENT);
        if (!*referent || sb_gc_is_live(*referent)) {
            continue;
        }
        *referent = NULL;
        // ReferenceQueue$Null stands for "no queue" and "already enqueued".
        void *queue = *weak_field(ref, WEAK_QUEUE);
        if (queue && strcmp((*(spacebound_class_t **)queue)->name, "java/lang/ref/ReferenceQueue$Null") != 0) {
            reference_list_push(&cleared_references, ref);
        }
    }
    met_references.count = 0;
    atomic_store(&cleared_count, cleared_references.count);
}

static void sb_gc_clear_weak(void) {
    sb_gc_clear_references();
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
    for (size_t i = 0; i < intern_buckets; i++) {
        intern_t **link = &interned[i];
        while (*link) {
            intern_t *e = *link;
            if (sb_gc_is_live(e->s)) {
                link = &e->next;
                continue;
            }
            *link = e->next;
            intern_count--;
            free(e);
        }
    }
    for (size_t i = 0; i < monitor_buckets; i++) {
        monitor_node_t **link = &monitor_table[i];
        while (*link) {
            monitor_node_t *n = *link;
            if (sb_gc_is_live(n->obj)) {
                link = &n->next;
                continue;
            }
            *link = n->next;
            monitor_count--;
            pthread_mutex_destroy(&n->mu);
            pthread_cond_destroy(&n->entry);
            free(n);
        }
    }
}

static void sb_gc_release(void *obj) {
    spacebound_class_t *cls = *(spacebound_class_t **)obj;
    if (spacebound_is_builder_class(cls)) {
        free(((sb_t *)obj)->buf);
    } else if (cls == &spacebound_Thread_class) {
        spacebound_thread_obj_t *t = obj;
        if (t->started && !t->joined) {
            pthread_detach(t->pthread);
        }
        pthread_mutex_destroy(&t->sleep_mu);
        pthread_cond_destroy(&t->sleep_cond);
        free((void *)t->name);
    } else if (cls == &spacebound_DynamicProxy_class) {
        free(((spacebound_dynamic_proxy_t *)obj)->ifaces);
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
    return spacebound_new_string(text, (int)strlen(text));
}

int spacebound_character_is_code_point(int c) {
    return c >= 0 && c <= 0x10FFFF;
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
    return token == &spacebound_DynamicProxy_class;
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
    require_generics(what);
    void *scope = view.name ? generics->method_scope(executable) : generics->constructor_scope(executable);
    void *factory = spacebound_pending ? NULL : generics->factory(executable, scope);
    if (spacebound_pending) {
        return NULL;
    }
    void *signature = signature_string(view.signature);
    return view.name ? generics->method_info(signature, factory) : generics->constructor_info(signature, factory);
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
// attribute leaves out parameters that the compiler added.
void *spacebound_executable_generic_parameter_types(void *executable) {
    void *info = executable_generics(executable, "java/lang/reflect/Executable.getGenericParameterTypes");
    void *types = info && !spacebound_pending ? generics->parameter_types(info) : NULL;
    if (spacebound_pending) {
        return NULL;
    }
    int count = spacebound_executable_parameter_count(executable);
    return types && ((array_header_t *)types)->length == count ? types : spacebound_executable_parameter_types(executable);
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
    void *scope = generics->class_scope(f->declaring);
    void *factory = spacebound_pending ? NULL : generics->factory(f->declaring, scope);
    void *info = spacebound_pending ? NULL : generics->field_info(signature_string(f->signature), factory);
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
        spacebound_parameter_t *parameter = spacebound_alloc(sizeof(spacebound_parameter_t));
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

void *spacebound_parameter_generic_type(void *parameter) {
    spacebound_parameter_t *p = parameter;
    void *types = spacebound_executable_generic_parameter_types(p->executable);
    return spacebound_pending ? NULL : objarray_get(types, p->index);
}

// The MethodParameters entry, which only classes compiled with `-parameters`
// and a few synthetic parameters have.
static spacebound_reflect_anno_entry_t *parameter_entry(spacebound_parameter_t *p) {
    executable_view_t view;
    if (!executable_view(p->executable, &view)) {
        return NULL;
    }
    reflect_reg_t *r = bundle_for(view.declaring);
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

static void *parameter_to_string(void *parameter) {
    void *type = spacebound_class_get_type_name(spacebound_parameter_type(parameter));
    void *name = spacebound_parameter_name(parameter);
    if (spacebound_pending) {
        return NULL;
    }
    void *sb = spacebound_sb_new();
    if (spacebound_parameter_modifiers(parameter) & 0x0010) {
        spacebound_sb_append_string(sb, spacebound_new_string("final ", 6));
    }
    if (spacebound_parameter_is_varargs(parameter)) {
        type = spacebound_string_substring(type, 0, spacebound_string_length(type) - 2);
        spacebound_sb_append_string(sb, type);
        spacebound_sb_append_string(sb, spacebound_new_string("...", 3));
    } else {
        spacebound_sb_append_string(sb, type);
    }
    spacebound_sb_append_string(sb, spacebound_new_string(" ", 1));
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
    char type[1024];
    char owner[1024];
    if (slot_type_name(f->descriptor, type, sizeof(type)) < 0
        || write_type_name(f->declaring->name, owner, sizeof(owner)) < 0) {
        spacebound_throw_builtin("java/lang/InternalError", "bad field descriptor");
        return NULL;
    }
    char text[4096];
    int n = 0;
    for (size_t i = 0; i < sizeof(words) / sizeof(words[0]); i++) {
        if (f->modifiers & words[i].flag) {
            n += snprintf(text + n, sizeof(text) - (size_t)n, "%s", words[i].word);
        }
    }
    n += snprintf(text + n, sizeof(text) - (size_t)n, "%s %s.%s", type, owner, f->name);
    if ((size_t)n >= sizeof(text)) {
        spacebound_throw_builtin("java/lang/InternalError", "field name too long");
        return NULL;
    }
    return spacebound_new_string(text, n);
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

// The type of a field, a method result or a parameter, with its annotations.
typedef struct {
    spacebound_class_t *cls;
    void *element;
} spacebound_annotated_type_t;

static void annotated_element(void *element, const char *method, annotated_t *out) {
    spacebound_class_t *cls = *(spacebound_class_t **)element;
    executable_view_t view;
    if (cls == &spacebound_Package_class) {
        const char *package = ((package_t *)element)->name;
        snprintf(out->parameter, sizeof(out->parameter), "%s/package-info", package);
        reflect_reg_t *info = bundle_for_name(out->parameter);
        // Package itself has no annotations.
        out->owner = info ? info->bundle.declaring : cls;
        out->target = 'C';
        out->name = NULL;
        out->descriptor = NULL;
        return;
    }
    if (cls == &spacebound_AnnotatedType_class) {
        annotated_element(((spacebound_annotated_type_t *)element)->element, method, out);
        out->target = 'T';
        return;
    }
    if (cls == &spacebound_Class_class) {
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

void *spacebound_element_annotation(void *element, void *type) {
    annotated_t at;
    annotated_element(element, "getAnnotation", &at);
    return annotation_get(at.owner, at.target, at.name, at.descriptor, type);
}

void *spacebound_element_annotations(void *element) {
    annotated_t at;
    annotated_element(element, "getAnnotations", &at);
    return annotation_get_all(at.owner, at.target, at.name, at.descriptor);
}

int spacebound_element_has_annotation(void *element, void *type) {
    annotated_t at;
    annotated_element(element, "isAnnotationPresent", &at);
    return annotation_find(at.owner, at.target, at.name, at.descriptor, type) != NULL;
}

void *spacebound_member_annotated_type(void *element) {
    spacebound_annotated_type_t *type = spacebound_alloc(sizeof(spacebound_annotated_type_t));
    type->cls = &spacebound_AnnotatedType_class;
    type->element = element;
    return type;
}

void *spacebound_annotated_type(void *type) {
    void *element = ((spacebound_annotated_type_t *)type)->element;
    spacebound_class_t *cls = *(spacebound_class_t **)element;
    if (cls == &spacebound_Field_class) {
        return spacebound_field_generic_type(element);
    }
    return cls == &spacebound_Method_class ? spacebound_method_generic_return_type(element)
                                         : spacebound_parameter_generic_type(element);
}

// ---------------------------------------------------------------------------
// Records. The fields of a record's instances are its components, in order.
// ---------------------------------------------------------------------------

typedef struct {
    spacebound_class_t *cls;
    void *field;
} spacebound_component_t;

int spacebound_class_is_record(void *token) {
    spacebound_class_t *super = ((spacebound_class_t *)token)->super;
    return super && super->name && strcmp(super->name, "java/lang/Record") == 0;
}

void *spacebound_class_record_components(void *token) {
    if (!spacebound_class_is_record(token)) {
        return NULL;
    }
    reflect_reg_t *reg = bundle_for(token);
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
        spacebound_component_t *component = spacebound_alloc(sizeof(spacebound_component_t));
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

// NULL for an annotation, whose handler is not a Java object.
void *spacebound_proxy_invocation_handler(void *proxy) {
    if (!proxy || *(spacebound_class_t **)proxy != &spacebound_DynamicProxy_class) {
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
