// Calls of compiled methods for `Method.invoke`, `Constructor.newInstance` and
// what builds on them. A compiled method takes each value as an integer or an
// address, a `float` and a `double` as their bits. So one function here can
// call all of them, with the descriptor of the method to go by.

typedef uint64_t word_t;

typedef struct {
    int count;
    // Bytes behind the registers that have values so far.
    size_t stacked;
    word_t *words;
} call_words_t;

// The next value for the callee. On the stack Apple's arm64 packs values by
// their size; every other platform gives each a word.
static void add_word(call_words_t *call, word_t value, size_t size) {
#if defined(__APPLE__) && defined(__aarch64__)
    enum { REGISTERS = 8 };
    if (call->count >= REGISTERS) {
        call->stacked = (call->stacked + size - 1) & ~(size - 1);
        memcpy((uint8_t *)(call->words + REGISTERS) + call->stacked, &value, size);
        call->stacked += size;
        return;
    }
#else
    (void)size;
#endif
    call->words[call->count++] = value;
}

#define WORDS_4(w, i) (w)[i], (w)[(i) + 1], (w)[(i) + 2], (w)[(i) + 3]
#define WORDS_16(w, i) WORDS_4(w, i), WORDS_4(w, (i) + 4), WORDS_4(w, (i) + 8), WORDS_4(w, (i) + 12)
#define WORDS_64(w, i) WORDS_16(w, i), WORDS_16(w, (i) + 16), WORDS_16(w, (i) + 32), WORDS_16(w, (i) + 48)
#define TYPES_4 word_t, word_t, word_t, word_t
#define TYPES_16 TYPES_4, TYPES_4, TYPES_4, TYPES_4
#define TYPES_64 TYPES_16, TYPES_16, TYPES_16, TYPES_16

// How many words `call_with_words` passes for `count` of them. A method
// ignores those that it doesn't know of.
static int passed_words(int count) {
    return count <= 4 ? 4 : count <= 16 ? 16 : count <= 64 ? 64 : 256;
}

static word_t call_with_words(void *fn, const word_t *words, int count) {
    switch (passed_words(count)) {
    case 4: return ((word_t (*)(TYPES_4))fn)(WORDS_4(words, 0));
    case 16: return ((word_t (*)(TYPES_16))fn)(WORDS_16(words, 0));
    case 64: return ((word_t (*)(TYPES_64))fn)(WORDS_64(words, 0));
    default:
        return ((word_t (*)(TYPES_64, TYPES_64, TYPES_64, TYPES_64))fn)(
            WORDS_64(words, 0), WORDS_64(words, 64), WORDS_64(words, 128), WORDS_64(words, 192));
    }
}

// The end of the type that starts here in a descriptor.
static const char *after_type(const char *type) {
    while (*type == '[') {
        type++;
    }
    return *type == 'L' ? strchr(type, ';') + 1 : type + 1;
}

static int parameter_count(const char *descriptor) {
    int count = 0;
    for (const char *type = descriptor + 1; *type != ')'; type = after_type(type)) {
        count++;
    }
    return count;
}

// Whether an object is of the type of a class or an array that starts here in
// a descriptor.
static int fits_type(void *value, const char *type) {
    // The runtime names an array by its descriptor, and a class without the
    // letter and the semicolon.
    int is_array = *type == '[';
    size_t length = (size_t)(after_type(type) - type) - (is_array ? 0 : 2);
    type += !is_array;
    // Most are of just that class.
    const char *actual = (*(spacebound_class_t **)value)->name;
    if (actual && strncmp(actual, type, length) == 0 && actual[length] == '\0') {
        return 1;
    }
    char *name = name_copy_n(type, length);
    int ok = instance_of_name(value, name);
    free(name);
    return ok;
}

// Adds an object as a value of the type, or throws.
static void add_argument(call_words_t *call, void *value, const char *type) {
    switch (*type) {
    case 'Z': add_word(call, (uint32_t)spacebound_reflect_to_boolean(value), 4); return;
    case 'B': add_word(call, (uint32_t)spacebound_reflect_to_byte(value), 4); return;
    case 'C': add_word(call, (uint32_t)spacebound_reflect_to_char(value), 4); return;
    case 'S': add_word(call, (uint32_t)spacebound_reflect_to_short(value), 4); return;
    case 'I': add_word(call, (uint32_t)spacebound_reflect_to_int(value), 4); return;
    case 'F': add_word(call, (uint32_t)spacebound_reflect_to_float_bits(value), 4); return;
    case 'J': add_word(call, (word_t)spacebound_reflect_to_long(value), 8); return;
    case 'D': add_word(call, (word_t)spacebound_reflect_to_double_bits(value), 8); return;
    default: break;
    }
    // An object goes on as it is; null fits every type.
    if (value && !fits_type(value, type)) {
        reflect_iae();
        return;
    }
    add_word(call, (word_t)(uintptr_t)value, 8);
}

static void *boxed_result(word_t result, char type) {
    switch (type) {
    case 'V': return NULL;
    case 'Z': return spacebound_boolean_valueof((int32_t)result);
    case 'B': return spacebound_byte_valueof((int32_t)result);
    case 'C': return spacebound_character_valueof((int32_t)result);
    case 'S': return spacebound_short_valueof((int32_t)result);
    case 'I': return spacebound_integer_valueof((int32_t)result);
    case 'F': return spacebound_float_valueof((int32_t)result);
    case 'J': return spacebound_long_valueof((long long)result);
    case 'D': return spacebound_double_valueof((long long)result);
    default: return (void *)(uintptr_t)result;
    }
}

// Calls `fn` with the objects of `args`, after `self` unless that is null. An
// exception of the method itself arrives in an InvocationTargetException.
static void *call_compiled(void *fn, const char *descriptor, void *self, void *args) {
    int expected = parameter_count(descriptor);
    int given = args ? array_length_of(args) : 0;
    if (given != expected) {
        spacebound_throw_argument_count(given, expected);
        return NULL;
    }
    int passed = passed_words(expected + (self != NULL));
    word_t words[passed];
    memset(words, 0, sizeof(words));
    call_words_t call = {0, 0, words};
    if (self) {
        add_word(&call, (word_t)(uintptr_t)self, 8);
    }
    const char *type = descriptor + 1;
    for (int i = 0; i < expected; i++, type = after_type(type)) {
        add_argument(&call, ((void **)((uint8_t *)args + sizeof(array_header_t)))[i], type);
        if (spacebound_pending) {
            return NULL;
        }
    }
    word_t result = call_with_words(fn, words, passed);
    if (spacebound_pending) {
        spacebound_reflect_wrap_target();
        return NULL;
    }
    return boxed_result(result, type[1]);
}

// The function that a call of the method on `self` reaches, or null if the
// program doesn't have it. With `exactly` that is the method itself, also
// where the class of the object overrides it.
static void *called_function(const spacebound_reflect_bundle_t *bundle, int index, void *self, int exactly) {
    const spacebound_reflect_method_entry_t *method = &bundle->methods[index];
    if (method->slot < 0 || exactly) {
        return method->fn;
    }
    const spacebound_class_t *cls = *(spacebound_class_t **)self;
    // A proxy asks its handler, and an object of the runtime has no table.
    if (!cls->vtable || spacebound_object_is_dynamic_proxy(self)) {
        return bundle->dispatch ? bundle->dispatch[index] : NULL;
    }
    void *fn = cls->vtable[method->slot];
    return fn == (void *)spacebound_trap_omitted ? NULL : fn;
}

// The JVM initializes the class before it looks at the arguments.
static int is_initialized(const spacebound_reflect_bundle_t *bundle) {
    if (bundle->guard) {
        bundle->guard();
    }
    return !spacebound_pending;
}

// What the JDK whose classes the program has says of a receiver of another class.
static void throw_wrong_receiver(const spacebound_class_t *declaring, void *self) {
    if (atoi(sb_java_release.version) < 22) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", "object is not an instance of declaring class");
        return;
    }
    char actual[1024];
    char expected[1024];
    char message[2200];
    dotted_name(*(spacebound_class_t **)self, actual, sizeof(actual));
    dotted_name(declaring, expected, sizeof(expected));
    snprintf(message, sizeof(message), "object of type %s is not an instance of %s", actual, expected);
    spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
}

// Calls a method of a class that has `REFLECT_CALLS_METHODS`.
static void *call_method(const reflect_reg_t *reg, int index, void *self, void *args, int exactly) {
    const spacebound_reflect_bundle_t *bundle = &reg->bundle;
    const spacebound_reflect_method_entry_t *method = &bundle->methods[index];
    if (method->slot == REFLECT_NOT_CALLED) {
        spacebound_throw_builtin("java/lang/InternalError", "reflect dispatch not available");
        return NULL;
    }
    if (method->is_static) {
        return is_initialized(bundle) ? call_compiled(method->fn, method->descriptor, NULL, args) : NULL;
    }
    if (!self) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (*(spacebound_class_t **)self != bundle->declaring && !spacebound_instanceof(self, bundle->declaring->name)) {
        throw_wrong_receiver(bundle->declaring, self);
        return NULL;
    }
    void *fn = called_function(bundle, index, self, exactly);
    if (!fn) {
        spacebound_throw_not_kept(bundle->declaring, method->name, method->descriptor);
        return NULL;
    }
    return call_compiled(fn, method->descriptor, self, args);
}

// Makes an object of a class that has `REFLECT_CALLS_CTORS`.
static void *call_constructor(const reflect_reg_t *reg, int index, void *args) {
    const spacebound_reflect_bundle_t *bundle = &reg->bundle;
    const spacebound_reflect_method_entry_t *ctor = &bundle->ctors[index];
    int64_t size = registered_instance_size(bundle->declaring);
    if (!ctor->fn || !size) {
        spacebound_throw_builtin("java/lang/InternalError", "reflect dispatch not available");
        return NULL;
    }
    if (!is_initialized(bundle)) {
        return NULL;
    }
    void *object = bundle->calls & REFLECT_THREAD ? spacebound_thread_new(bundle->declaring, size)
                                                  : spacebound_alloc(size);
    *(spacebound_class_t **)object = bundle->declaring;
    call_compiled(ctor->fn, ctor->descriptor, object, args);
    return spacebound_pending ? NULL : object;
}
