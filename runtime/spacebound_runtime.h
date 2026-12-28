// Spacebound runtime, phase 5: integers, objects, arrays, strings,
// exceptions (pending-flag model), threads, garbage collection (sb_gc.h).
//
// Object model: every heap value starts with a class-metadata pointer.
#ifndef SPACEBOUND_RUNTIME_H
#define SPACEBOUND_RUNTIME_H

#include <stddef.h>
#include <stdint.h>
#include <stdatomic.h>

// Hot per-thread state used by generated code. One TLS descriptor gives both
// the pending-exception flag and the stack limit (safepoint poll).
typedef struct spacebound_tls_block {
    int pending;
    _Atomic(const char *) stack_limit;
} spacebound_tls_block_t;
extern _Thread_local spacebound_tls_block_t spacebound_tls_block;
#define spacebound_pending (spacebound_tls_block.pending)
#define spacebound_stack_limit (spacebound_tls_block.stack_limit)

// Class metadata: name, superclass link, vtable. Every compiled class
// emits one; builtin JDK stand-ins live in the runtime. It is also the
// java.lang.Class object, so it starts with an object header (always
// spacebound_Class_class) and any code that takes an Object can take it.
// Keeps the registration-record array referenced by generated launchers.
void spacebound_keep_registrations(const void *const *records, size_t count);

typedef struct spacebound_class {
    struct spacebound_class *cls;
    const char *name;
    struct spacebound_class *super;
    void **vtable;
    int vtable_len;
    // Where instances hold references: a count, then byte offsets. NULL
    // makes the collector treat every word as a possible reference. In a
    // weak reference class the count is negated and the byte offsets of the
    // referent and the queue follow the others. A soft reference also sets
    // SPACEBOUND_GC_REFS_SOFT in the count before it is negated.
    const int32_t *gc_refs;
} spacebound_class_t;

// Object header: class pointer first, fields follow.
typedef struct {
    spacebound_class_t *cls;
} spacebound_obj_t;

// System.out and System.err. The number says which: 0 is stdout, 1 is stderr.
typedef struct {
    spacebound_class_t *cls;
    int32_t number;
} spacebound_print_stream_t;

extern spacebound_print_stream_t spacebound_system_out;
extern spacebound_print_stream_t spacebound_system_err;
// What the two fields hold, which System.setOut and System.setErr change.
extern _Atomic(void *) spacebound_system_out_now;
extern _Atomic(void *) spacebound_system_err_now;
void spacebound_system_set_out(void *stream);
void spacebound_system_set_err(void *stream);

// Builtin metadata (used for superclasses and instanceof targets).
extern spacebound_class_t spacebound_Object_class;
extern spacebound_class_t spacebound_Cloneable_class;
extern spacebound_class_t spacebound_Serializable_class;
extern spacebound_class_t spacebound_String_class;
extern spacebound_class_t spacebound_StringBuilder_class;
// Storing into an array of booleans keeps only the lowest bit.
extern spacebound_class_t spacebound_boolean_array_class;
// Called where a program built with --coverage enters a method, or calls one
// that the runtime implements. The text starts with '0' until the first call.
void spacebound_cover(char *place);
extern spacebound_class_t spacebound_Enum_class;
extern spacebound_class_t spacebound_Thread_class;
extern spacebound_class_t spacebound_Integer_class;
extern spacebound_class_t spacebound_Class_class;
extern spacebound_class_t spacebound_ClassNotFoundException_class;
extern spacebound_class_t spacebound_TypeNotPresentException_class;
int spacebound_is_array_class(void *meta);
extern spacebound_class_t spacebound_Throwable_class;
extern spacebound_class_t spacebound_Exception_class;
extern spacebound_class_t spacebound_RuntimeException_class;
extern spacebound_class_t spacebound_ArithmeticException_class;
extern spacebound_class_t spacebound_NullPointerException_class;
extern spacebound_class_t spacebound_IndexOutOfBoundsException_class;
extern spacebound_class_t spacebound_ArrayIndexOutOfBoundsException_class;
extern spacebound_class_t spacebound_StringIndexOutOfBoundsException_class;
extern spacebound_class_t spacebound_NegativeArraySizeException_class;
extern spacebound_class_t spacebound_ClassCastException_class;
extern spacebound_class_t spacebound_ArrayStoreException_class;
extern spacebound_class_t spacebound_IllegalArgumentException_class;
extern spacebound_class_t spacebound_UnsupportedOperationException_class;
extern spacebound_class_t spacebound_NumberFormatException_class;
extern spacebound_class_t spacebound_IllegalStateException_class;
extern spacebound_class_t spacebound_Error_class;
extern spacebound_class_t spacebound_AssertionError_class;
extern spacebound_class_t spacebound_VirtualMachineError_class;
extern spacebound_class_t spacebound_InternalError_class;
extern spacebound_class_t spacebound_OutOfMemoryError_class;
extern spacebound_class_t spacebound_StackOverflowError_class;

// Register a compiled class (called from each module's constructor).
void spacebound_register_class(spacebound_class_t *cls);
// Direct and inherited interface binary names for `cls`. The pointer and
// the name strings stay alive for the process. Checked by instanceof.
void spacebound_register_interfaces(spacebound_class_t *cls, const char **names, int count);
// True when `child` is the same as or a subclass of `parent` (by name;
// covers loaded classes via the registry and builtin JDK stand-ins).
int spacebound_is_subclass(const char *child, const char *parent);
// Closed-image Class: receivers are spacebound_class_t* metadata, not heap Class.
void *spacebound_wrapper_type_class(const char *wrapper);
void *spacebound_class_for_name(void *name);
void *spacebound_class_for_name_initialized(void *name);
void *spacebound_class_get_name(void *classToken);
int spacebound_class_get_modifiers(void *token);
int spacebound_class_is_interface(void *token);
int spacebound_class_is_annotation(void *token);
int spacebound_class_is_primitive(void *token);
void *spacebound_class_superclass(void *token);
int spacebound_class_is_assignable_from(void *a, void *b);
void *spacebound_class_array_type(void *token);
void *spacebound_class_get_package_name(void *token);
void *spacebound_class_get_type_name(void *token);
void *spacebound_class_get_canonical_name(void *token);
void *spacebound_class_cast(void *token, void *obj);
void spacebound_register_direct_interfaces(spacebound_class_t *cls, const char **names, int count);
void *spacebound_class_get_interfaces(void *token);
void spacebound_register_self_comparable(spacebound_class_t *cls);
void *spacebound_comparable_class_for(void *key);
void *spacebound_class_get_type_parameters(void *token);

// Closed-image reflection (Method / Field / Constructor shells).
void spacebound_reflect_register(spacebound_class_t *declaring, void *methods, int nmethods, void *ctors,
                               int nctors, void *fields, int nfields, int calls, void (*guard)(void),
                               void **dispatch, int class_modifiers, const char *nest_host, void *annos,
                               int nannos);
void *spacebound_class_get_declared_methods(void *classToken);
void *spacebound_class_get_declared_method(void *classToken, void *name, void *paramTypes, int paramCount);
void *spacebound_class_get_declared_constructors(void *classToken);
void *spacebound_class_get_declared_constructor(void *classToken, void *paramTypes, int paramCount);
void *spacebound_class_get_declared_fields(void *classToken);
void *spacebound_reflect_method_invoke(void *method, void *recv, void *args);
void *spacebound_reflect_ctor_newInstance(void *ctor, void *args);
void *spacebound_class_new_instance(void *cls);
void *spacebound_reflect_field_get(void *field, void *recv);
void spacebound_reflect_field_set(void *field, void *recv, void *value);
int spacebound_reflect_field_get_boolean(void *field, void *recv);
int spacebound_reflect_field_get_byte(void *field, void *recv);
int spacebound_reflect_field_get_char(void *field, void *recv);
int spacebound_reflect_field_get_short(void *field, void *recv);
int spacebound_reflect_field_get_int(void *field, void *recv);
long long spacebound_reflect_field_get_long(void *field, void *recv);
int spacebound_reflect_field_get_float_bits(void *field, void *recv);
long long spacebound_reflect_field_get_double_bits(void *field, void *recv);
void spacebound_reflect_field_set_boolean(void *field, void *recv, int v);
void spacebound_reflect_field_set_byte(void *field, void *recv, int v);
void spacebound_reflect_field_set_char(void *field, void *recv, int v);
void spacebound_reflect_field_set_short(void *field, void *recv, int v);
void spacebound_reflect_field_set_int(void *field, void *recv, int v);
void spacebound_reflect_field_set_long(void *field, void *recv, long long v);
void spacebound_reflect_field_set_float_bits(void *field, void *recv, int bits);
void spacebound_reflect_field_set_double_bits(void *field, void *recv, long long bits);
int spacebound_reflect_to_boolean(void *v);
int spacebound_reflect_to_byte(void *v);
int spacebound_reflect_to_char(void *v);
int spacebound_reflect_to_short(void *v);
int spacebound_reflect_to_int(void *v);
long long spacebound_reflect_to_long(void *v);
int spacebound_reflect_to_float_bits(void *v);
long long spacebound_reflect_to_double_bits(void *v);
void *spacebound_reflect_check_ref(void *v, const char *fieldDesc);
void *spacebound_reflect_token_for_slot(const char *desc);
void spacebound_reflect_wrap_target(void);
int spacebound_method_get_modifiers(void *method);
int spacebound_method_get_parameter_count(void *method);
void *spacebound_method_get_return_type(void *method);
void *spacebound_method_get_parameter_types(void *method);
void *spacebound_method_get_exception_types(void *method);
int spacebound_method_is_bridge(void *method);
int spacebound_method_is_synthetic(void *method);
int spacebound_method_is_varargs(void *method);
int spacebound_ctor_get_modifiers(void *ctor);
int spacebound_ctor_get_parameter_count(void *ctor);
void *spacebound_ctor_get_parameter_types(void *ctor);
void *spacebound_ctor_get_exception_types(void *ctor);
void *spacebound_ctor_get_name(void *ctor);
void *spacebound_ctor_get_declaring_class(void *ctor);
int spacebound_ctor_is_varargs(void *ctor);
int spacebound_ctor_is_synthetic(void *ctor);
void *spacebound_class_get_method(void *classToken, void *name, void *paramTypes, int paramCount);
void *spacebound_class_get_methods(void *classToken);
void *spacebound_class_get_constructor(void *classToken, void *paramTypes, int paramCount);
void *spacebound_class_get_constructors(void *classToken);
void *spacebound_reflect_args_elem(void *argsArray, int32_t index);
void *spacebound_class_get_declared_field(void *classToken, void *name);
void *spacebound_class_get_field(void *classToken, void *name);
void *spacebound_class_get_fields(void *classToken);
int spacebound_accessible_set_accessible(void *obj, int flag, const char *caller, int tries);
int spacebound_accessible_can_access(void *obj, void *recv);
int spacebound_accessible_is_accessible(void *obj);
int spacebound_method_equals(void *method, void *other);
int spacebound_method_hash(void *method);
int spacebound_method_is_default(void *method);
void *spacebound_method_to_string(void *method);
void *spacebound_field_get_name(void *field);
void *spacebound_field_get_type(void *field);
int spacebound_field_get_modifiers(void *field);
void *spacebound_field_get_declaring_class(void *field);
int spacebound_field_is_synthetic(void *field);
int spacebound_field_is_enum_constant(void *field);
void *spacebound_reflect_lookup_method(void *classToken, const char *name, const char *descriptor);
// Runtime annotations (RUNTIME retention only; anything else is invisible).
void *spacebound_class_get_annotation(void *classToken, void *annoToken);
void *spacebound_class_get_annotations(void *classToken);
int spacebound_class_is_annotation_present(void *classToken, void *annoToken);
void *spacebound_method_get_annotation(void *method, void *annoToken);
void *spacebound_method_get_annotations(void *method);
int spacebound_method_is_annotation_present(void *method, void *annoToken);
void *spacebound_ctor_get_annotation(void *ctor, void *annoToken);
void *spacebound_ctor_get_annotations(void *ctor);
int spacebound_ctor_is_annotation_present(void *ctor, void *annoToken);
void *spacebound_field_get_annotation(void *field, void *annoToken);
void *spacebound_field_get_annotations(void *field);
int spacebound_field_is_annotation_present(void *field, void *annoToken);
int spacebound_proxy_is_class(void *token);
void *spacebound_executable_parameter_types(void *executable);
int spacebound_executable_parameter_count(void *executable);
void *spacebound_executable_exception_types(void *executable);
int spacebound_executable_is_varargs(void *executable);
void *spacebound_executable_generic_parameter_types(void *executable);
void *spacebound_method_generic_return_type(void *method);
void *spacebound_field_generic_type(void *field);
void *spacebound_executable_parameters(void *executable);
void *spacebound_executable_parameter_annotations(void *executable);
void *spacebound_parameter_executable(void *parameter);
void *spacebound_parameter_type(void *parameter);
void *spacebound_parameter_generic_type(void *parameter);
int spacebound_parameter_has_name(void *parameter);
void *spacebound_parameter_name(void *parameter);
int spacebound_parameter_modifiers(void *parameter);
int spacebound_parameter_is_implicit(void *parameter);
int spacebound_parameter_is_synthetic(void *parameter);
int spacebound_parameter_is_varargs(void *parameter);
void *spacebound_member_to_string(void *member);
void *spacebound_component_to_string(void *component);
int spacebound_member_equals(void *member, void *other);
int spacebound_member_hash(void *member);
void *spacebound_member_name(void *member);
void *spacebound_member_declaring_class(void *member);
int spacebound_member_modifiers(void *member);
int spacebound_member_is_synthetic(void *member);
void *spacebound_element_annotation(void *element, void *type);
void *spacebound_element_annotations(void *element);
int spacebound_element_has_annotation(void *element, void *type);
void *spacebound_atomic_boolean_new(void);
void spacebound_atomic_init_zero(void *obj);
void spacebound_atomic_int_set(void *obj, int v);
int spacebound_atomic_int_swap(void *obj, int v);
int spacebound_atomic_int_get_and_add(void *obj, int delta);
int spacebound_atomic_int_add(void *obj, int delta);
int spacebound_atomic_int_dec(void *obj);
int spacebound_atomic_int_get_and_inc(void *obj);
int spacebound_atomic_int_get_and_dec(void *obj);
void spacebound_atomic_long_set(void *obj, long long v);
long long spacebound_atomic_long_swap(void *obj, long long v);
long long spacebound_atomic_long_get_and_add(void *obj, long long delta);
long long spacebound_atomic_long_inc(void *obj);
long long spacebound_atomic_long_dec(void *obj);
long long spacebound_atomic_long_get_and_inc(void *obj);
long long spacebound_atomic_long_get_and_dec(void *obj);
void *spacebound_atomic_to_string(void *obj);
void *spacebound_atomic_ref_swap(void *obj, void *v);
void *spacebound_method_get_name(void *method);
void *spacebound_method_get_declaring_class(void *method);
int spacebound_object_is_dynamic_proxy(void *obj);
void *spacebound_proxy_new_instance(void *loader, void *interfaceArray, void *handler);
typedef void *(*spacebound_native_callback_t)(
    void *context, const char *name, const char *descriptor, void **references, int count);
typedef void (*spacebound_native_release_t)(void *context);
void *spacebound_library_new_callback(
    const char *interface_name, void *context, spacebound_native_callback_t function,
    spacebound_native_release_t release);
// Closed-image Class.getClassLoader: null for bootstrap types, otherwise the
// application or platform loader singleton for that class token.
void *spacebound_class_get_class_loader(void *classToken);
void *spacebound_proxy_invoke(void *proxy, const char *ifaceBinary, const char *name,
                            const char *descriptor, void *args);
extern int spacebound_slot_invocation_handler_invoke;

// Collected allocation (zeroed, exits on OOM); for objects pass the full
// instance size including the 8-byte header. Can run a collection.
void *spacebound_alloc(int64_t size);

// Garbage collection. The launcher calls start before any Java code; module
// constructors register the addresses of their static reference fields.
// Compiled loops call poll when stop is nonzero.
extern _Atomic int spacebound_gc_stop;
void spacebound_gc_start(void);
void spacebound_gc_register_statics(void ***fields, int count);
void spacebound_gc_poll(void);
// A reference the collector cleared whose queue has not heard of it, or NULL.
void *spacebound_next_cleared_reference(void);

// Shadow stack for traces.
void spacebound_enter_slow(void);

// Throw paths. All capture the shadow stack and set spacebound_pending.
// - throw_obj: athrow of any heap value (reads class from metadata).
// - throw_builtin: implicit throws by class name with optional message.
// - throw_new: explicit `new XxxException()` intrinsic (message set later
//   by the <init> intrinsic, may stay null).
void *spacebound_throw_obj(void *obj);
void spacebound_throw_builtin(const char *class_name, const char *message);
// Integer division/remainder by zero (message is always "/ by zero").
void spacebound_throw_arith(const char *message);
void *spacebound_new_builtin_exception(const char *class_name);
void spacebound_exception_init_msg(void *exc, void *message);

// Class initialization failure (called by a `<clinit>` guard). A pending
// exception that is not an Error becomes ExceptionInInitializerError with
// it as the cause. Later uses of the erroneous class throw
// NoClassDefFoundError("Could not initialize class <name>").
int spacebound_clinit_begin(void *state);
void spacebound_clinit_end(void *state, int outcome);
void spacebound_clinit_failed(const char *class_name, int is_own);
void spacebound_clinit_erroneous(const char *class_name);
// Resolving a class the build could not find: NoClassDefFoundError with the
// slash name, caused by ClassNotFoundException with the dotted name. For an
// array class the cause names the element class.
void spacebound_throw_missing_class(const char *class_name);

// Handler support.
int spacebound_has_pending(void);
// Recorded exception object (never null when pending is set).
void *spacebound_catch_value(void);
// True when the recorded exception is caught by `catch_name`
// (null matches everything: finally).
int spacebound_catch_matches(const char *catch_name);
// The recorded message (may be null).
void *spacebound_recorded_message(void);
void *spacebound_exception_get_message(void *exc);
void spacebound_exception_set_cause(void *exc, void *cause);
void *spacebound_exception_get_cause(void *exc);
void spacebound_exception_fill_trace(void *obj);
void *spacebound_exception_init_cause(void *exc, void *cause);
void spacebound_exception_print_stack(void *exc, int stream);
// The same text without the last line end, for a PrintWriter.
void *spacebound_exception_stack_text(void *exc);
// Records a suppressed throwable. Null throws NPE; self throws IAE.
void spacebound_add_suppressed(void *exc, void *suppressed);
void *spacebound_get_suppressed(void *exc);
void spacebound_report(void);
// Runs the shutdown hooks. The program ends after this.
void spacebound_shutdown(void);
void spacebound_main_ended(void);
// The names of the files in the inputs that are not classes.

// A file of the inputs that the image holds. `root` is the input. The size is
// -1 for a directory and -2 for the file of a class that is not in the image.
typedef struct {
    const char *root;
    const char *name;
    long long offset;
    long long size;
    long long compressed_size; // Raw DEFLATE length, or zero for directly mapped bytes.
} spacebound_resource_t;

// Methods of sun.reflect.generics, which read generic signatures.
typedef struct {
    void *(*class_scope)(void *cls);
    void *(*method_scope)(void *method);
    void *(*constructor_scope)(void *constructor);
    void *(*factory)(void *declaration, void *scope);
    void *(*class_info)(void *signature, void *factory);
    void *(*method_info)(void *signature, void *factory);
    void *(*constructor_info)(void *signature, void *factory);
    void *(*field_info)(void *signature, void *factory);
    void *(*type_parameters)(void *info);
    void *(*superclass)(void *class_info);
    void *(*interfaces)(void *class_info);
    void *(*return_type)(void *method_info);
    void *(*parameter_types)(void *info);
    void *(*exception_types)(void *info);
    void *(*field_type)(void *field_info);
} spacebound_generics_t;

void spacebound_register_generics(const spacebound_generics_t *generics);

// `StringCharsets`, for the charsets that the runtime does not know itself. The
// last argument is a charset or its name.
void spacebound_register_charsets(void *(*encode)(void *, void *), void *(*decode)(void *, int, int, void *), void *(*find)(void *));
void spacebound_register_calls(void);
void spacebound_register_members(void);
// A class that only the members of others name. `interfaces` has a `;` after
// each name.
typedef struct {
    const char *name, *superclass, *interfaces, *enclosing;
    int modifiers;  // and SPACEBOUND_ANNOTATED
} spacebound_outline_t;
#define SPACEBOUND_ANNOTATED 0x10000
void spacebound_register_nesting(
    spacebound_class_t *cls, const char *enclosing, int kind, const char *method, const char *descriptor);
// A package of the JDK that its module exports, or opens, to the program too.
void spacebound_share_package(const char *module, const char *package, int opens);
void spacebound_register_outlines(const spacebound_outline_t *outlines, int count);
void spacebound_register_resources(const spacebound_resource_t *resources, int count, const unsigned char *data);
void spacebound_report_thread(const char *name);

// Unreachable dispatch (abstract with no override): like AbstractMethodError.
void spacebound_abstract_error(void);
void spacebound_trap_abstract(void);
// A vtable slot whose body exists but reachability left out of the image.
// Reaching it means the closure missed a dispatch; aborts with a message.
void spacebound_trap_omitted(void);
// A reached JDK helper the subset implements only for verified inputs
// (e.g. Class.getGenericInterfaces past HashMap's String fast path).
// Reaching it means unverified input; aborts naming the method.
void spacebound_trap_unimplemented_jdk(const char *method);
// Interface calls whose receiver is a built-in class, which has no vtable.
extern int spacebound_slot_run;
extern int spacebound_slot_uncaught;
extern int spacebound_slot_finalize;
void spacebound_trap_builtin_call(void *recv, const char *method);
void *spacebound_builtin_to_string(void *recv);
int spacebound_builtin_equals(void *recv, void *other);
int spacebound_builtin_hash_code(void *recv);
int spacebound_builtin_int_value(void *recv);
int spacebound_builtin_short_value(void *recv);
int spacebound_builtin_byte_value(void *recv);
long long spacebound_builtin_long_value(void *recv);
long long spacebound_builtin_double_value(void *recv);
int spacebound_builtin_float_value(void *recv);
int spacebound_builtin_compare_to(void *recv, void *other);
int spacebound_builtin_is_empty(void *recv);
void *spacebound_builtin_get_type_name(void *recv);
void spacebound_builtin_run(void *recv);
void spacebound_builtin_uncaught(void *recv, void *thread, void *exception);
int spacebound_is_builder_class(void *cls);
// Byte order probe for Unsafe.isBigEndian: the image has no Unsafe instance,
// but endianness is still a platform fact the JDK initializers need.
int spacebound_is_big_endian(void);

// Object defaults for vtable slots no class implements.
void *spacebound_object_tostring(void *obj);
int spacebound_object_hash(void *obj);
int spacebound_identity_hash_code(void *obj);
int spacebound_object_equals(void *a, void *b);
// Single main thread (`Thread.currentThread`); not a general scheduler.
void *spacebound_current_thread(void);
long long spacebound_thread_id(void *thread);
void *spacebound_thread_context_class_loader(void *thread);
// Walks the shadow stack for caller-sensitive JDK code (not full reflection).
void *spacebound_get_caller_class(void);
// toString for intrinsic exception structs (ClassName: message).
void *spacebound_exception_tostring(void *exc);
void spacebound_set_throwable_slots(int message_slot, int localized_slot, int cause_slot, int fill_slot);
void *spacebound_exception_get_localized_message(void *exc);
void *spacebound_virtual_get_message(void *exc);
void *spacebound_virtual_get_localized_message(void *exc);
void *spacebound_virtual_get_cause(void *exc);
// Object.toString, or Throwable.toString when the receiver is a builtin
// exception. Used when the receiver's vtable is null.
void *spacebound_default_tostring(void *obj);
// Virtual slots are assigned for the whole program. -1 means the signature
// is absent, so the builtin default is the only implementation.
extern int spacebound_slot_tostring;
extern int spacebound_slot_equals;
extern int spacebound_slot_hashcode;
extern int spacebound_slot_compare;
void spacebound_set_virtual_slots(int tostring_slot, int equals_slot, int hash_slot, int compare_slot);
void *spacebound_virtual_tostring(void *obj);
int spacebound_virtual_equals(void *a, void *b);
int spacebound_virtual_hash(void *obj);

// Strings: immutable generalized UTF-8 (an unpaired surrogate is a 3-byte
// sequence). Lengths, indexes, and hashCode count UTF-16 units, as in Java.
// Literals are interned.
void *spacebound_new_string(const char *utf8, int len);
void *spacebound_literal(void **slot, const char *utf8, int len);
int spacebound_string_length(void *s);
int spacebound_string_charat(void *s, int index);
void *spacebound_string_concat(void *a, void *b);
int spacebound_string_equals(void *a, void *b);
int spacebound_string_hash(void *s);
int spacebound_string_isblank(void *s);
// UTF-16 index of `ch`; a supplementary `ch` matches its surrogate pair.
// `from < 0` starts at 0.
int spacebound_string_indexof(void *s, int ch, int from);
// Copy of [begin, end). Bad bounds throw StringIndexOutOfBoundsException.
void *spacebound_string_substring(void *s, int begin, int end);
// Latin-1 values. Empty interns "".
void *spacebound_string_from_latin1_bytes(void *array);
// JDK String(byte[], byte coder). Coder 0 is Latin-1, re-encoded as UTF-8.
// Coder 1 is packed UTF-16 and throws InternalError: this runtime does not
// use the JDK value/coder layout.
void *spacebound_string_from_bytes_and_coder(void *array, int coder);
// UTF-16 code units of a Spacebound string.
// JDK String.toCharArray reads the byte[] value field; this is that
// operation on the runtime representation. Unpaired surrogates are
// already replaced when the class file is decoded.
void *spacebound_string_to_chars(void *s);
// DecimalDigits.uncheckedPutCharLatin1 stores one Latin-1 byte through
// Unsafe.
void spacebound_digits_put_latin1(void *array, int index, int value);
void *spacebound_string_valueof_int(int v);
void *spacebound_string_valueof_long(long long v);
void *spacebound_string_valueof_float(unsigned bits);
void *spacebound_string_valueof_double(unsigned long long bits);
// JDK String.repeat. Repeats the UTF-8 bytes. count < 0 throws
// IllegalArgumentException; count == 1 returns the receiver; empty or zero
// returns "". Overflow throws OutOfMemoryError with the JDK message.
void *spacebound_string_repeat(void *s, int count);
int spacebound_string_starts_with(void *s, void *prefix, int offset);
int spacebound_string_ends_with(void *s, void *suffix);
int spacebound_string_contains(void *s, void *part);
int spacebound_string_compare(void *s, void *other);
int spacebound_string_equals_ignore_case(void *s, void *other);
int spacebound_string_compare_ignore_case(void *s, void *other);
void *spacebound_string_trim(void *s);
void *spacebound_string_strip(void *s);
void *spacebound_string_lower(void *s);
void *spacebound_string_case_locale(void *s, void *locale, int upper);
void *spacebound_string_upper(void *s);
int spacebound_string_indexof_str(void *s, void *part, int from);
int spacebound_string_last_indexof_str(void *s, void *part);
void *spacebound_string_replace_char(void *s, int old_ch, int new_ch);
void *spacebound_string_replace_seq(void *s, void *target, void *replacement);
void spacebound_sb_insert_string(void *sb, int offset, void *s);
void spacebound_sb_delete_char(void *sb, int index);
void spacebound_sb_reverse(void *sb);
int spacebound_math_abs_i(int v);
long long spacebound_math_abs_l(long long v);
int spacebound_math_abs_f(unsigned bits);
long long spacebound_math_abs_d(unsigned long long bits);
int spacebound_math_min_i(int a, int b);
int spacebound_math_max_i(int a, int b);
long long spacebound_math_min_l(long long a, long long b);
long long spacebound_math_max_l(long long a, long long b);
long long spacebound_math_min_d(unsigned long long a, unsigned long long b);
long long spacebound_math_max_d(unsigned long long a, unsigned long long b);
long long spacebound_math_sqrt(unsigned long long bits);
long long spacebound_math_round_d(unsigned long long bits);
long long spacebound_math_pow(unsigned long long a, unsigned long long b);
int spacebound_integer_parse(void *s);
long long spacebound_long_parse(void *s);
void *spacebound_integer_tostring(int v);
void *spacebound_integer_tohex(int v);
int spacebound_boolean_parse(void *s);
int spacebound_float_to_int_bits(unsigned bits);
long long spacebound_double_to_long_bits(unsigned long long bits);
int spacebound_float_is_nan(unsigned bits);
int spacebound_double_is_nan(unsigned long long bits);
int spacebound_double_is_infinite(unsigned long long bits);
int spacebound_objects_hash(void *obj);
void *spacebound_objects_tostring(void *obj, void *fallback, int has_fallback);
void *spacebound_object_require_nonnull_msg(void *obj, void *msg);
void *spacebound_thread_name(void *thread);
int spacebound_thread_is_alive(void *thread);
long long spacebound_current_time_millis(void);
void *spacebound_string_valueof_bool(int v);
void *spacebound_string_valueof_char(int v);
void *spacebound_string_null(void);
// recipe: \1 = next arg, \2 = next constant; the rest is literal.
void *spacebound_concat(const char *recipe, const int64_t *args, int count);

// StringBuilder.
void *spacebound_sb_new(void);
// StringBuilder(int). Negative capacity throws NegativeArraySizeException
// whose message is the decimal capacity, matching the JDK.
void spacebound_sb_init_capacity(void *sb, int capacity);
// StringBuilder(String). Null throws the JDK length NPE. Capacity is length+16.
void spacebound_sb_init_string(void *sb, void *text);
// char[] elements are UTF-16 units. A high surrogate followed by a
// low one appends one supplementary code point.
void spacebound_sb_append_chars(void *sb, void *chars);
// AbstractStringBuilder.append(char[], int, int). Bounds use the same
// Range message as checkFromToIndex.
void spacebound_sb_append_chars_range(void *sb, void *chars, int offset, int len);
// AbstractStringBuilder.append(CharSequence, int, int). Null appends "null".
// Bad bounds throw IndexOutOfBoundsException: "Range [start, end) out of bounds for length n".
void spacebound_sb_append_subsequence(void *sb, void *cs, int start, int end);
void spacebound_sb_append_string(void *sb, void *s);
void spacebound_sb_append_int(void *sb, int v);
void spacebound_sb_append_long(void *sb, long long v);
void spacebound_sb_append_bool(void *sb, int v);
void spacebound_sb_append_char(void *sb, int v);
void spacebound_sb_append_object(void *sb, void *o);
void *spacebound_sb_tostring(void *sb);
int spacebound_sb_length(void *sb);
// Negative length throws StringIndexOutOfBoundsException: "String index out of range: N".
// Growing fills the new units with U+0000.
void spacebound_sb_set_length(void *sb, int new_length);
// Out of range throws StringIndexOutOfBoundsException: "Index i out of bounds for length n".
int spacebound_sb_charat(void *sb, int index);
// Replaces one UTF-16 unit.
void spacebound_sb_set_charat(void *sb, int index, int ch);
// count < 0 throws IllegalArgumentException. An invalid code point uses the
// JDK's "Not a valid Unicode code point" message.
void spacebound_sb_repeat(void *sb, int code_point, int count);
// CharSequence.length for a String or a StringBuilder. Anything else throws
// InternalError naming the class. Null throws NullPointerException.
int spacebound_cs_length(void *cs);
int spacebound_cs_charat(void *cs, int index);
// String.subSequence and StringBuilder.subSequence. Returns a String.
void *spacebound_cs_subsequence(void *cs, int start, int end);
// CharSequence.toString. String returns itself. StringBuilder returns its
// characters. Any other receiver throws InternalError.
void *spacebound_cs_tostring(void *cs);
// Packed UTF-16 is not this runtime's string layout.
void spacebound_reject_utf16(void);
// JavaLangAccess.join(prefix, suffix, delimiter, elements, count).
// count is how many elements to use. The result is not interned.
void *spacebound_string_join(void *prefix, void *suffix, void *delim, void *elts, int count);
// Shallow copy of a Spacebound array (header, length, and payload).
void *spacebound_array_clone(void *array);
// ArrayIndexOutOfBoundsException(int): "Array index out of range: N".
void spacebound_index_exception_init(void *exc, long long index);
// Implicit array bounds failure: "Index i out of bounds for length n".
void spacebound_throw_aioobe(int index, int length);
void spacebound_throw_null(const char *message);
// Appendable.append for a StringBuilder receiver. A null CharSequence appends
// "null". A String or StringBuilder is appended as bytes. Any other receiver
// or argument throws InternalError naming that class.
void spacebound_sb_append_charsequence(void *sb, void *cs);
void spacebound_sb_append_appendable_char(void *sb, int ch);
// Darwin line separator. System.lineSeparator reads a field set from
// properties during System's initializer; this runtime has no properties.
void *spacebound_line_separator(void);
void *spacebound_system_get_property(void *key, void *def);
void *spacebound_system_get_property0(void *key);
void *spacebound_system_set_property(void *key, void *value);
void *spacebound_stackwalker_new(void);
void *spacebound_optional_empty_ref(void);
void *spacebound_stackwalker_walk_empty(void *walker, void *function);
void *spacebound_optional_or_else(void *opt, void *other);
void *spacebound_optional_of(void *value, int nullable);
int spacebound_optional_is_present(void *opt);
int spacebound_optional_is_empty(void *opt);
void *spacebound_optional_get(void *opt);
void *spacebound_string_split(void *s, void *regex, int limit);
void *spacebound_string_get_bytes(void *s);
int spacebound_string_content_equals(void *s, void *other);
int spacebound_string_region_matches(void *s, int toffset, void *other, int ooffset, int len);
void *spacebound_string_strip_leading(void *s);
void *spacebound_string_strip_trailing(void *s);
int spacebound_string_code_point_at(void *s, int index);
void *spacebound_string_join_seq(void *delim, void *parts);
void *spacebound_sb_substring(void *sb, int begin, int end);
int spacebound_sb_indexof(void *sb, void *part);
void spacebound_sb_delete(void *sb, int begin, int end);
void spacebound_sb_replace(void *sb, int begin, int end, void *text);
void spacebound_sb_insert_int(void *sb, int offset, int value);
int spacebound_sb_capacity(void *sb);
long long spacebound_math_unary(unsigned long long bits, int op);
long long spacebound_math_binary(unsigned long long a, unsigned long long b, int op);
int spacebound_math_round_f(unsigned bits);
void *spacebound_arrays_tostring(void *array);
int spacebound_arrays_equals(void *a, void *b);
void *spacebound_arrays_copyof(void *array, int length);
void spacebound_arrays_fill_int(void *array, int value);
void spacebound_arrays_sort_int(void *array);
int spacebound_arrays_binary_search_int(void *array, int key);
void *spacebound_integer_valueof_str(void *s);
void *spacebound_long_tostring(long long v);
double spacebound_double_parse(void *s);
float spacebound_float_parse(void *s);
int spacebound_integer_bitcount(int v);
int spacebound_character_is_digit(int ch);
int spacebound_character_is_letter(int ch);
int spacebound_character_is_whitespace(int ch);
int spacebound_character_upper(int ch);
int spacebound_character_lower(int ch);
void *spacebound_boolean_tostring(int v);
void spacebound_system_gc(void);
void spacebound_thread_sleep(long long millis);
void *spacebound_uri_quote(void *text, long long low, long long high);
int spacebound_is_system_loader(void *loader);
void *spacebound_url_decode(void *text);
int spacebound_url_protocol(void *protocol, int handlers);
void *spacebound_system_property(void *key);
void *spacebound_system_property_or(void *key, void *fallback);
void *spacebound_uri_decode(void *text, int keep_in_brackets);
int spacebound_character_is_iso_control(int ch);
int spacebound_integer_parse_range(void *cs, int begin, int end, int radix);
int spacebound_integer_parse_radix(void *sv, int radix);

void *spacebound_string_valueof_chars(void *chars);
int spacebound_integer_parse_radix(void *s, int radix);
long long spacebound_long_parse_radix(void *s, int radix);
void *spacebound_integer_to_radix(int v, int radix);
int spacebound_integer_highest_one(int v);
int spacebound_integer_nlz(int v);
int spacebound_integer_signum(int v);
int spacebound_integer_compare(int a, int b);
void *spacebound_double_tostring(unsigned long long bits);
void *spacebound_float_tostring(unsigned bits);
int spacebound_double_is_finite(unsigned long long bits);
int spacebound_boolean_logic(int a, int b, int op);
int spacebound_objects_isnull(void *o);
int spacebound_objects_nonnull(void *o);
int spacebound_objects_check_index(int index, int length);
int spacebound_sb_last_indexof(void *sb, void *part);
int spacebound_sb_indexof_from(void *sb, void *part, int from);
int spacebound_sb_compare(void *sb, void *other);
void spacebound_arrays_sort_long(void *array);
int spacebound_arrays_equals_double(void *a, void *b);
void *spacebound_arrays_copy_range_int(void *array, int from, int to);
void *spacebound_optional_or_else_throw(void *opt);
int spacebound_character_is_upper(int ch);
int spacebound_character_is_lower(int ch);
int spacebound_character_digit(int ch, int radix);
int spacebound_character_numeric(int ch);
unsigned spacebound_math_signum_f(unsigned bits);
unsigned long long spacebound_math_copysign(unsigned long long a, unsigned long long b);
unsigned long long spacebound_math_scalb(unsigned long long bits, int scale);
void *spacebound_log_get_log(void *key);
void *spacebound_class_to_string(void *token);
void *spacebound_class_as_subclass(void *token, void *bound);
void *spacebound_string_format0(void *format, void *args);

// Arrays. Header is {meta, length} (16 bytes), elements follow.
void *spacebound_new_array(int elem_size, int length);
// `code` is the JVM primitive descriptor character ('Z','B','C','S','I','J').
// Stride stays 4 for the sub-word types and 8 for long. The array class
// name uses that character, so char[] is "[C" rather than "[I".
void *spacebound_new_primitive_array(int code, int length);
void *spacebound_new_objarray(spacebound_class_t *elem, int length);
// newarray and anewarray: NULL with OutOfMemoryError pending when no memory is left.
void *spacebound_newarray(int code, int length);
void *spacebound_anewarray(spacebound_class_t *elem, int length);
// main(String[]) argument: argv[1..] as fresh (uninterned) Strings.
void *spacebound_main_args(int argc, char **argv);
// Resolves `obj` against a binary target name ("[I", "[[Lpkg/C;", ...).
int spacebound_class_is_instance(void *class_token, void *obj);
int spacebound_instanceof(void *obj, const char *target);
void spacebound_check_cast(void *obj, const char *target);
int spacebound_is_a(void *obj, const char *target, spacebound_class_t **seen);
void spacebound_cast_to(void *obj, const char *target, spacebound_class_t **seen);
void spacebound_check_astore(void *array, void *value);

// VM hooks for compiled JDK bytecode. Class tokens are `spacebound_class_t *`
// values (the same pointer `getClass` reads from an object header), not
// Spacebound objects. Array classes are the interned `array_class_for` metas.
void *spacebound_object_getclass(void *obj);
spacebound_class_t *spacebound_array_class(const char *desc);
spacebound_class_t *spacebound_class_component(void *cls);
// JVM Class.getSimpleName from the token's binary name. Not a Class object.
void *spacebound_class_simple_name(void *cls);
void *spacebound_array_new_instance(void *component, int length);
// java.lang.reflect.Array.
int spacebound_reflect_array_length(void *array);
void *spacebound_reflect_array_get(void *array, int index);
void spacebound_reflect_array_set(void *array, int index, void *value);
void *spacebound_reflect_array_new(void *component, int length);
void *spacebound_reflect_array_new_dims(void *component, void *dims);
// ThreadLocalRandom's probe for the current thread, and Thread.yield.
int spacebound_thread_probe(void);
void spacebound_thread_probe_init(void);
int spacebound_thread_probe_advance(int probe);
void spacebound_thread_yield(void);
// LockSupport. Negative nanos park without a limit.
void spacebound_park(long long nanos);
void spacebound_park_nanos(long long nanos);
void spacebound_park_until(long long epoch_millis);
void spacebound_unsafe_park(int is_absolute, long long time);
void spacebound_unpark(void *thread);
void *spacebound_class_descriptor(void *cls);
void *spacebound_multianewarray(const char *desc, int ndims, const int *dims);
int spacebound_type_switch(void *obj, int start, const char *kinds, void **labels);
void *spacebound_integer_valueof(int value);
int spacebound_integer_intvalue(void *obj);
int spacebound_integer_equals(void *recv, void *other);
void *spacebound_long_valueof(long long value);
long long spacebound_long_longvalue(void *obj);
void *spacebound_byte_valueof(int value);
int spacebound_byte_bytevalue(void *obj);
void *spacebound_short_valueof(int value);
int spacebound_short_shortvalue(void *obj);
void *spacebound_character_valueof(int code);
int spacebound_character_charvalue(void *obj);
void *spacebound_float_valueof(int ieee_bits);
int spacebound_float_floatvalue(void *obj);
void *spacebound_double_valueof(long long ieee_bits);
void spacebound_box_init_text(void *box, void *text, int kind);
void spacebound_box_init_float_double(void *box, long long double_bits);
long long spacebound_double_doublevalue(void *obj);
int spacebound_wrapper_getstatic_int(const char *owner, const char *field);
long long spacebound_wrapper_getstatic_long(const char *owner, const char *field);
void *spacebound_collections_empty(const char *field_name);
void *spacebound_level_constant(const char *field_name);
int spacebound_level_intvalue(void *level);
void *spacebound_level_get_name(void *level);
void *spacebound_locale_constant(const char *field_name);
void *spacebound_locale_get_default(void);
int spacebound_locale_equals(void *locale, void *other);
int spacebound_locale_zero_digit(void *locale);
int spacebound_locale_decimal_separator(void *locale);
int spacebound_locale_grouping_separator(void *locale);
int spacebound_locale_static_char(const char *field_name);
void *spacebound_locale_get_language(void *locale);
void *spacebound_locale_get_country(void *locale);
void *spacebound_locale_get_variant(void *locale);
void *spacebound_locale_to_string(void *locale);
void *spacebound_boolean_constant(const char *field_name);
void *spacebound_boolean_valueof(int v);
int spacebound_boolean_boolean_value(void *obj);
void *spacebound_object_require_nonnull(void *obj);
void spacebound_enum_init(void *recv, void *name, int ordinal);
int spacebound_enum_ordinal(void *recv);
void *spacebound_enum_name(void *recv);
void spacebound_enum_bind_constant(spacebound_class_t *cls, const char *name, int ordinal, void *global_slot);
// `guard` runs the enum's initializer once; `Enum.valueOf` calls it.
void spacebound_enum_bind_init(spacebound_class_t *cls, void (*guard)(void));
void *spacebound_enum_constant_str(const char *enum_binary, const char *field_name);
void *spacebound_enum_value_of(void *class_token, void *name);
void spacebound_vtable_invoke_run(void *runnable, int slot);
void *spacebound_thread_new_empty(void);
void *spacebound_thread_new(void *cls, long long size);
void spacebound_thread_init(void *thread);
void spacebound_thread_init_name(void *thread, void *name);
void spacebound_thread_init_task(void *thread, void *target);
void spacebound_thread_init_task_name(void *thread, void *target, void *name);
void spacebound_thread_set_main_group(void *group, long long priority_offset, long long name_offset);
void *spacebound_thread_group(void *thread);
int spacebound_thread_is_terminated(void *thread);
int spacebound_thread_list(void *array);
void spacebound_thread_init_group_stack(void *thread, void *group, void *target, void *name, long long stack_size);
void spacebound_thread_init_group_task_name(void *thread, void *group, void *target, void *name);
void spacebound_thread_init_group_name(void *thread, void *group, void *name);
void spacebound_thread_init_group_task(void *thread, void *group, void *target);
void spacebound_thread_init_group(
    void *thread, void *group, void *target, void *name, long long stack_size, int inherits_locals);
void spacebound_thread_run(void *thread);
void spacebound_thread_start(void *thread);
void spacebound_thread_set_name(void *thread, void *name);
void spacebound_thread_set_daemon(void *thread, int daemon);
int spacebound_thread_is_daemon(void *thread);
void spacebound_thread_set_priority(void *thread, int priority);
int spacebound_thread_priority(void *thread);
void spacebound_thread_join(void *thread);
void spacebound_thread_join_millis(void *thread, long long millis);
void spacebound_thread_interrupt(void *thread);
int spacebound_thread_is_interrupted(void *thread);
int spacebound_thread_interrupted(void);
void spacebound_monitor_enter(void *obj);
void spacebound_monitor_exit(void *obj);
void spacebound_monitor_wait(void *obj, long long millis, int nanos);
void spacebound_monitor_notify(void *obj, int all);
void *spacebound_socket_new(void);
void spacebound_socket_init_host(void *sock, void *host, int port);
int spacebound_socket_is_connected(void *sock);
int spacebound_socket_remote_port(void *sock);
int spacebound_record_equals(void *recv, void *other, const char *class_name, const int *offsets,
                           const int *kinds, int count);
// Element stride matches this runtime: reference and long are 8 bytes,
// boolean/byte/char/short/int are 4 (not the JVM's 1- and 2-byte sizes).
void spacebound_arraycopy(void *src, int src_pos, void *dst, int dst_pos, int length);
// Interned primitive class token ("int", "long", ...). Null name throws NPE.
void *spacebound_primitive_class(void *name);
// CLOCK_MONOTONIC nanoseconds. Used by class initialization, not wall time.
long long spacebound_nano_time(void);

// println intrinsics. `stream` is 0 for System.out and 1 for System.err.
void spacebound_println_void(int stream);
void spacebound_println_int(int stream, int value);
void spacebound_println_long(int stream, long long value);
void spacebound_println_float(int stream, unsigned bits);
void spacebound_println_double(int stream, unsigned long long bits);
// JVM float/double to int/long: NaN → 0, overflow → MAX/MIN, else trunc toward 0.
int spacebound_f2i(unsigned bits);
long long spacebound_f2l(unsigned bits);
int spacebound_d2i(unsigned long long bits);
long long spacebound_d2l(unsigned long long bits);
void spacebound_println_bool(int stream, int value);
void spacebound_println_char(int stream, int value);
void spacebound_println_string(int stream, void *s);
void spacebound_println_object(int stream, void *o);
void spacebound_print_int(int stream, int value);
void spacebound_print_long(int stream, long long value);
void spacebound_print_float(int stream, unsigned bits);
void spacebound_print_double(int stream, unsigned long long bits);
void spacebound_print_bool(int stream, int value);
void spacebound_print_char(int stream, int value);
void spacebound_print_string(int stream, void *s);

int spacebound_string_last_indexof_char(void *s, int ch, int from);
int spacebound_string_region_matches_fold(void *s, int ignore, int toffset, void *other, int ooffset, int len);
void *spacebound_string_valueof_chars_range(void *chars, int offset, int count);
void *spacebound_string_indent(void *s, int n);
int spacebound_math_floor_div_i(int a, int b);
int spacebound_math_floor_mod_i(int a, int b);
long long spacebound_math_floor_div_l(long long a, long long b);
long long spacebound_math_floor_mod_l(long long a, long long b);
int spacebound_math_mul_exact_i(int a, int b);
void *spacebound_long_to_hex(long long v);
void *spacebound_double_to_hex(int64_t bits);
int spacebound_character_is_code_point(int c);
void *spacebound_boolean_valueof_str(void *s);
void *spacebound_character_tostring(int ch);
int spacebound_arrays_hash_int(void *array);
int spacebound_objects_hash_array(void *array);
int spacebound_double_compare(unsigned long long a, unsigned long long b);
int spacebound_integer_parse_unsigned(void *s);


void *spacebound_string_intern(void *s);
int spacebound_string_code_point_before(void *s, int index);
int spacebound_string_code_point_count(void *s, int begin, int end);
int spacebound_string_offset_by_cp(void *s, int index, int offset);
void spacebound_sb_insert_char(void *sb, int offset, int ch);
void spacebound_sb_append_code_point(void *sb, int cp);
int spacebound_math_add_exact_i(int a, int b);
long long spacebound_math_add_exact_l(long long a, long long b);
int spacebound_math_sub_exact_i(int a, int b);
long long spacebound_math_sub_exact_l(long long a, long long b);
long long spacebound_math_mul_exact_l(long long a, long long b);
int spacebound_math_to_int_exact(long long v);
int spacebound_math_abs_exact_i(int a);
long long spacebound_math_abs_exact_l(long long a);
int spacebound_math_inc_exact_i(int a);
long long spacebound_math_inc_exact_l(long long a);
int spacebound_math_dec_exact_i(int a);
long long spacebound_math_dec_exact_l(long long a);
int spacebound_math_neg_exact_i(int a);
long long spacebound_math_neg_exact_l(long long a);
int spacebound_math_ceil_div_i(int a, int b);
int spacebound_math_ceil_mod_i(int a, int b);
int spacebound_math_clamp_lii(long long v, int lo, int hi);
unsigned spacebound_math_copysign_f(unsigned a, unsigned b);
unsigned long long spacebound_math_rint(unsigned long long bits);
unsigned long long spacebound_math_ulp(unsigned long long bits);
int spacebound_math_get_exponent(unsigned long long bits);
unsigned long long spacebound_math_next_up(unsigned long long bits);
unsigned long long spacebound_math_next_down(unsigned long long bits);
unsigned long long spacebound_math_next_after(unsigned long long bits, unsigned long long dir);
unsigned long long spacebound_math_fma(unsigned long long a, unsigned long long b, unsigned long long c);
unsigned long long spacebound_math_ieee_rem(unsigned long long a, unsigned long long b);
void *spacebound_integer_to_unsigned(int v, int radix);
void *spacebound_long_to_unsigned(long long v, int radix);
int spacebound_integer_compare_unsigned(int a, int b);
long long spacebound_integer_to_unsigned_long(int v);
int spacebound_integer_div_unsigned(int a, int b);
int spacebound_integer_rem_unsigned(int a, int b);
int spacebound_integer_reverse(int v);
int spacebound_integer_reverse_bytes(int v);
int spacebound_integer_rotate_left(int v, int d);
int spacebound_integer_rotate_right(int v, int d);
int spacebound_long_compare_unsigned(long long a, long long b);
int spacebound_long_bitcount(long long v);
long long spacebound_long_reverse(long long v);
int spacebound_integer_decode(void *s);
int spacebound_integer_parse_unsigned_radix(void *s, int radix);
long long spacebound_long_parse_unsigned(void *s);
int spacebound_float_is_infinite(unsigned bits);
int spacebound_float_is_finite(unsigned bits);
int spacebound_boolean_compare(int a, int b);
void *spacebound_character_tostring_cp(int cp);
int spacebound_character_char_count(int cp);
int spacebound_character_is_bmp(int cp);
int spacebound_character_is_supp(int cp);
int spacebound_character_is_surrogate(int ch);
int spacebound_character_is_letter_or_digit(int ch);
int spacebound_character_compare(int a, int b);
void *spacebound_character_to_chars(int cp);
int spacebound_arrays_hash(void *array);
void spacebound_arrays_sort_byte(void *array);
int spacebound_arrays_binary_search_long(void *array, long long key);
void *spacebound_objects_require_else(void *obj, void *fallback);
int spacebound_objects_check_from_to(int from, int to, int length);
int spacebound_objects_check_from_size(int from, int size, int length);
void *spacebound_system_getenv(void *key);
int spacebound_character_get_type(int ch);
int spacebound_character_is_defined(int ch);
int spacebound_character_for_digit(int digit, int radix);
int spacebound_character_is_id_start(int ch);
int spacebound_character_is_id_part(int ch);
int spacebound_character_is_space_char(int ch);
int spacebound_character_is_title(int ch);
int spacebound_character_to_title(int ch);
void *spacebound_runtime_get(void);
void *spacebound_optional_map(void *opt, void *mapper, int slot);
void *spacebound_optional_filter(void *opt, void *predicate, int slot);
void spacebound_optional_if_present(void *opt, void *action, int slot);
void *spacebound_string_transform(void *s, void *fn, int slot);
void *spacebound_string_strip_indent(void *s);
void *spacebound_string_translate_escapes(void *s);
void *spacebound_string_get_bytes_charset(void *s, void *charset);
void *spacebound_string_get_bytes_cs(void *s, void *charset);
int spacebound_runtime_available_processors(void *runtime);
int spacebound_string_matches(void *s, void *regex);
void *spacebound_pattern_compile(void *regex);
void *spacebound_pattern_matcher(void *pattern, void *input);
int spacebound_matcher_find(void *matcher);
int spacebound_matcher_matches(void *matcher);
int spacebound_matcher_start(void *matcher);
int spacebound_matcher_end(void *matcher);
void *spacebound_matcher_group(void *matcher);
int spacebound_matcher_find_from(void *matcher, int from);
int spacebound_matcher_group_start(void *matcher, int group);
int spacebound_matcher_group_end(void *matcher, int group);
void *spacebound_matcher_group_text(void *matcher, int group);
int spacebound_pattern_matches(void *regex, void *input);
extern spacebound_class_t spacebound_Pattern_class;
extern spacebound_class_t spacebound_Matcher_class;
void *spacebound_string_replace_all(void *s, void *regex, void *replacement);
void *spacebound_string_replace_first(void *s, void *regex, void *replacement);
int spacebound_arrays_compare_int(void *a, void *b);
int spacebound_arrays_mismatch_int(void *a, void *b);
int spacebound_arrays_compare(void *a, void *b);
int spacebound_arrays_mismatch(void *a, void *b);
void spacebound_arrays_fill_range_int(void *array, int from, int to, int value);
int spacebound_arrays_deep_equals(void *a, void *b);
int spacebound_arrays_deep_hash(void *a);
void *spacebound_arrays_deep_tostring(void *a);

void spacebound_string_get_chars(void *s, int begin, int end, void *dst, int dst_begin);
int spacebound_string_last_indexof_from(void *s, void *part, int from);
int spacebound_string_indexof_range(void *s, void *part, int begin, int end);
int spacebound_string_indexof_cp_range(void *s, int ch, int begin, int end);
void *spacebound_string_split_delims(void *s, void *regex, int limit);
void spacebound_sb_ensure_capacity(void *sb, int minimum);
void spacebound_sb_trim(void *sb);
void spacebound_sb_get_chars(void *sb, int begin, int end, void *dst, int dst_begin);
void spacebound_sb_init_cs(void *sb, void *cs);
void spacebound_sb_repeat_cs(void *sb, void *cs, int count);
int spacebound_sb_code_point_at(void *sb, int index);
int spacebound_sb_code_point_before(void *sb, int index);
int spacebound_sb_code_point_count(void *sb, int begin, int end);
int spacebound_sb_offset_by_cp(void *sb, int index, int offset);
int spacebound_sb_last_indexof_from(void *sb, void *part, int from);
void spacebound_sb_insert_text(void *sb, int offset, void *text);
void spacebound_sb_insert_chars(void *sb, int offset, void *chars, int start, int len, int ranged);
void spacebound_sb_insert_cs_range(void *sb, int offset, void *cs, int start, int end);
void spacebound_arrays_sort(void *array);
void spacebound_arrays_sort_range_int(void *array, int from, int to);
int spacebound_arrays_binary_search(void *array, long long key, int kind);
int spacebound_arrays_binary_search_obj(void *array, void *key);
void *spacebound_arrays_copy_range(void *array, int from, int to);
void spacebound_arrays_fill(void *array, long long bits, void *ref, int is_ref);
int spacebound_arrays_equals_range_int(void *a, int a0, int a1, void *b, int b0, int b1);
void *spacebound_long_to_radix(long long v, int radix);
long long spacebound_long_parse_unsigned_radix(void *s, int radix);
void *spacebound_long_valueof_str(void *s, int radix, int has_radix);
long long spacebound_long_decode(void *s);
int spacebound_long_compare(long long a, long long b);
long long spacebound_long_highest_one(long long v);
long long spacebound_long_lowest_one(long long v);
int spacebound_long_nlz(long long v);
int spacebound_long_ntz(long long v);
long long spacebound_long_rotate_left(long long v, int d);
long long spacebound_long_rotate_right(long long v, int d);
long long spacebound_long_reverse_bytes(long long v);
int spacebound_long_signum(long long v);
long long spacebound_long_div_unsigned(long long a, long long b);
long long spacebound_long_rem_unsigned(long long a, long long b);
int spacebound_long_hash(long long v);
int spacebound_integer_lowest_one(int v);
int spacebound_integer_ntz(int v);
void *spacebound_integer_valueof_radix(void *s, int radix);
int spacebound_integer_compare_to(void *recv, void *other);
int spacebound_byte_parse(void *s);
int spacebound_short_parse(void *s);
int spacebound_float_compare(unsigned a, unsigned b);
int spacebound_boolean_get(void *name);
unsigned spacebound_math_min_f(unsigned a, unsigned b);
unsigned spacebound_math_max_f(unsigned a, unsigned b);
long long spacebound_math_clamp_lll(long long v, long long lo, long long hi);
unsigned long long spacebound_math_clamp_ddd(unsigned long long v, unsigned long long lo, unsigned long long hi);
unsigned spacebound_math_clamp_fff(unsigned v, unsigned lo, unsigned hi);
long long spacebound_math_ceil_div_l(long long a, long long b);
long long spacebound_math_ceil_mod_l(long long a, long long b);
long long spacebound_math_mul_exact_li(long long a, int b);
long long spacebound_math_mul_full(int a, int b);
long long spacebound_math_mul_high(long long a, long long b);
int spacebound_math_div_exact_i(int a, int b);
long long spacebound_math_div_exact_l(long long a, long long b);
int spacebound_math_floor_div_exact_i(int a, int b);
int spacebound_math_ceil_div_exact_i(int a, int b);
unsigned spacebound_math_fma_f(unsigned a, unsigned b, unsigned c);
unsigned spacebound_math_ulp_f(unsigned bits);
void *spacebound_optional_or_else_get(void *opt, void *supplier, int slot);
void *spacebound_optional_flat_map(void *opt, void *mapper, int slot);
void *spacebound_optional_or(void *opt, void *supplier, int slot);
void spacebound_optional_if_else(void *opt, void *action, int action_slot, void *empty, int empty_slot);
int spacebound_optional_equals(void *opt, void *other);
int spacebound_optional_hash(void *opt);
void *spacebound_optional_tostring(void *opt);
void *spacebound_optional_or_else_throw_sup(void *opt, void *supplier, int slot);
int spacebound_objects_deep_equals(void *a, void *b);
void *spacebound_objects_require_else_get(void *obj, void *supplier, int slot);
void *spacebound_objects_require_msg_sup(void *obj, void *supplier, int slot);
long long spacebound_objects_check_index_l(long long index, long long length);
void *spacebound_throwable_fill(void *exc);
int spacebound_enum_compare(void *recv, void *other);
void *spacebound_enum_declaring_class(void *recv);
void spacebound_print_chars(int stream, void *chars, int newline);
void spacebound_print_flush(int stream);

/// The JDK that the program was built with; the launcher gives it.
typedef struct {
    const char *version, *runtime_version, *date, *vendor, *vendor_version;
} spacebound_java_release_t;
void spacebound_set_java_release(const spacebound_java_release_t *release);

// What exported functions of a library call; see sb_library.h. The caller frees
// the memory of buffers. In them, NULL data stands for null.
typedef struct {
    unsigned char *data;
    int64_t length;
} spacebound_library_buffer_t;
typedef struct {
    spacebound_library_buffer_t classes, message, trace;
    void *object; // a reference, if the library has types for objects
} spacebound_library_error_t;
void spacebound_library_start(void);
void spacebound_library_started(void);
void spacebound_library_enter(void (*start)(void), void *frame);
void spacebound_library_leave(spacebound_library_error_t *error);
void *spacebound_library_string(const unsigned char *text, int64_t length);
void *spacebound_library_number_array(const void *numbers, char kind, int64_t length);
unsigned char *spacebound_library_text(void *string, int64_t *length);
unsigned char *spacebound_library_numbers(void *array, char kind, int64_t *length);
void spacebound_library_set_types(const char *const *names, int count);
void *spacebound_library_reference(void *object);
void *spacebound_library_object(void *reference);
void spacebound_library_release(void *reference);
void *spacebound_library_cast(void (*start)(void), void *reference, int32_t type);
int spacebound_library_same(void (*start)(void), void *a, void *b);
unsigned char *spacebound_library_class_name(void (*start)(void), void *reference, int64_t *length);
void *spacebound_library_new_string(
    void (*start)(void), const unsigned char *text, int64_t length, spacebound_library_error_t *error);
unsigned char *spacebound_library_string_text(void (*start)(void), void *reference, int64_t *length);
void *spacebound_library_box(void (*start)(void), char kind, int64_t bits);
char spacebound_library_unbox(void (*start)(void), void *reference, int64_t *bits);
void *spacebound_library_new_numbers(
    void (*start)(void), char kind, const void *numbers, int64_t length, spacebound_library_error_t *error);
unsigned char *spacebound_library_array_numbers(void (*start)(void), void *reference, char kind, int64_t *length);
void *spacebound_library_new_array(
    void (*start)(void), const char *descriptor, void *const *references, int64_t length,
    spacebound_library_error_t *error);
void **spacebound_library_elements(void (*start)(void), void *reference, int64_t *length);

#endif
