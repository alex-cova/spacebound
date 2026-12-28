// What object streams ask about classes. Included by spacebound_runtime.c.
//
// The streams are the JDK's own. ObjectStreamClassMethods and
// ReflectionFactory, in runtime/java, call these.

// What the compiler registers for a serializable class of the program.
typedef struct serial_form {
    const spacebound_class_t *cls;
    // The bytes whose hash is the number of a class that declares none.
    const uint8_t *members;
    int length;
    int has_initializer;
    struct serial_form *next;
} serial_form_t;

static serial_form_t *serial_forms[1024];

void spacebound_register_serial_form(void *cls, const void *members, int length, int has_initializer) {
    serial_form_t *form = malloc(sizeof *form);
    if (!form) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    serial_form_t **bucket = &serial_forms[address_hash(cls) & 1023];
    *form = (serial_form_t){cls, members, length, has_initializer, *bucket};
    *bucket = form;
}

static const serial_form_t *serial_form_of(const spacebound_class_t *cls) {
    const serial_form_t *form = serial_forms[address_hash(cls) & 1023];
    while (form && form->cls != cls) {
        form = form->next;
    }
    return form;
}

// The serializable lambdas: what the compiler knows of each, a line for each
// part. The types of the captured values come last.
typedef struct lambda_form {
    const spacebound_class_t *cls;
    const char *text;
    struct lambda_form *next;
} lambda_form_t;

static lambda_form_t *lambda_forms[256];

static void *(*describe_lambda)(void *);

static void *write_lambda(int index, void *lambda, void *args) {
    (void)index;
    (void)args;
    return describe_lambda(lambda);
}

// `describe` makes the SerializedLambda of any of them. It answers the method
// writeReplace that reflection finds in the class, as object streams do.
void spacebound_register_lambda_form(void *cls, const char *text, void *(*describe)(void *)) {
    static spacebound_reflect_method_entry_t method = {
        .name = "writeReplace", .descriptor = "()Ljava/lang/Object;", .sig_id = (int8_t)SPACEBOUND_SIG_UNSUPPORTED,
        .modifiers = 0x0012};
    describe_lambda = describe;
    spacebound_reflect_register(cls, &method, 1, NULL, 0, NULL, 0, write_lambda, NULL, 0x1010, NULL, NULL, 0);
    lambda_form_t *form = malloc(sizeof *form);
    if (!form) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    lambda_form_t **bucket = &lambda_forms[address_hash(cls) & 255];
    *form = (lambda_form_t){cls, text, *bucket};
    *bucket = form;
}

static const char *lambda_form_of(const void *cls) {
    for (const lambda_form_t *form = lambda_forms[address_hash(cls) & 255]; form; form = form->next) {
        if (form->cls == cls) {
            return form->text;
        }
    }
    return NULL;
}

// SerializedLambdas.form.
void *spacebound_lambda_form(void *cls) {
    const char *text = lambda_form_of(cls);
    return text ? spacebound_new_string(text, (int)strlen(text)) : NULL;
}

// SerializedLambdas.captured. A lambda has them in slots of eight bytes.
void *spacebound_lambda_captured(void *lambda) {
    const char *types = lambda_form_of(*(spacebound_class_t **)lambda);
    for (int i = 0; types && i < 9; i++) {
        types = strchr(types, '\n');
        types = types ? types + 1 : NULL;
    }
    int count = 0;
    for (const char *t = types; t; count++) {
        t = strchr(t, '\n');
        t = t ? t + 1 : NULL;
    }
    void *values = spacebound_new_objarray(&spacebound_Object_class, count);
    for (int i = 0; i < count && !spacebound_pending; i++) {
        int64_t slot = ((int64_t *)lambda)[1 + i];
        void *value;
        switch (*types) {
        case 'Z': value = spacebound_boolean_valueof((int)slot); break;
        case 'B': value = spacebound_byte_valueof((int)slot); break;
        case 'C': value = spacebound_character_valueof((int)slot); break;
        case 'S': value = spacebound_short_valueof((int)slot); break;
        case 'I': value = spacebound_integer_valueof((int)slot); break;
        case 'J': value = spacebound_long_valueof(slot); break;
        case 'F': value = spacebound_float_valueof((int)slot); break;
        case 'D': value = spacebound_double_valueof(slot); break;
        default: value = (void *)slot; break;
        }
        void **place = (void **)ARRAY_DATA(values) + i;
        *place = value;
        sb_gc_touch(place);
        types = strchr(types, '\n');
        types = types ? types + 1 : NULL;
    }
    return values;
}

static void trap_serial(const spacebound_class_t *cls) {
    char what[600];
    snprintf(what, sizeof what, "java/io/ObjectStreamClass for %s", cls->name);
    spacebound_trap_unimplemented_jdk(what);
}

static uint32_t rotate_left(uint32_t value, int count) { return value << count | value >> (32 - count); }

static void sha1_block(uint32_t state[5], const uint8_t *block) {
    uint32_t w[80];
    for (int i = 0; i < 16; i++) {
        w[i] = (uint32_t)block[4 * i] << 24 | (uint32_t)block[4 * i + 1] << 16 | (uint32_t)block[4 * i + 2] << 8
            | block[4 * i + 3];
    }
    for (int i = 16; i < 80; i++) {
        w[i] = rotate_left(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3], e = state[4];
    for (int i = 0; i < 80; i++) {
        uint32_t mix = i < 20 ? (b & c) | (~b & d) : i < 40 ? b ^ c ^ d : i < 60 ? (b & c) | (b & d) | (c & d) : b ^ c ^ d;
        uint32_t constant = i < 20 ? 0x5A827999 : i < 40 ? 0x6ED9EBA1 : i < 60 ? 0x8F1BBCDC : 0xCA62C1D6;
        uint32_t next = rotate_left(a, 5) + mix + e + constant + w[i];
        e = d;
        d = c;
        c = rotate_left(b, 30);
        b = a;
        a = next;
    }
    state[0] += a;
    state[1] += b;
    state[2] += c;
    state[3] += d;
    state[4] += e;
}

// The first eight bytes of the SHA-1 hash, the last one first.
static long long serial_number(const uint8_t *data, size_t length) {
    uint32_t state[5] = {0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0};
    size_t whole = length / 64 * 64;
    for (size_t at = 0; at < whole; at += 64) {
        sha1_block(state, data + at);
    }
    uint8_t rest[128] = {0};
    size_t left = length - whole;
    memcpy(rest, data + whole, left);
    rest[left] = 0x80;
    size_t end = left + 9 > 64 ? 128 : 64;
    for (int i = 0; i < 8; i++) {
        rest[end - 1 - i] = (uint8_t)((uint64_t)length * 8 >> (8 * i));
    }
    for (size_t at = 0; at < end; at += 64) {
        sha1_block(state, rest + at);
    }
    uint64_t number = 0;
    for (int i = 7; i >= 0; i--) {
        number = number << 8 | (state[i / 4] >> (24 - 8 * (i % 4)) & 0xFF);
    }
    return (long long)number;
}

// ObjectStreamClass.computeDefaultSUID.
long long spacebound_serial_default_number(void *type) {
    spacebound_class_t *cls = type;
    const serial_form_t *form = serial_form_of(cls);
    if (form && form->members) {
        return serial_number(form->members, (size_t)form->length);
    }
    if (!spacebound_is_array_class(cls)) {
        trap_serial(cls);
        return 0;
    }
    // The name of an array, and its modifiers. It has no members.
    size_t length = strlen(cls->name);
    uint8_t *data = malloc(length + 6);
    if (!data) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL);
        return 0;
    }
    data[0] = (uint8_t)(length >> 8);
    data[1] = (uint8_t)length;
    for (size_t i = 0; i < length; i++) {
        data[2 + i] = cls->name[i] == '/' ? '.' : (uint8_t)cls->name[i];
    }
    // It is as public as its elements.
    const char *element = cls->name + strspn(cls->name, "[");
    int flags = 0x0411;
    if (*element == 'L') {
        char name[512];
        snprintf(name, sizeof name, "%.*s", (int)strlen(element) - 2, element + 1);
        spacebound_class_t *found = lookup(name);
        flags = 0x0410 | (found ? spacebound_class_get_modifiers(found) & 0x0001 : 1);
    }
    memcpy(data + 2 + length, (uint8_t[]){0, 0, (uint8_t)(flags >> 8), (uint8_t)flags}, 4);
    long long number = serial_number(data, length + 6);
    free(data);
    return number;
}

static const struct {
    spacebound_class_t *cls;
    long long number;
    const char *value; // the type of its field, `value`, or `h` of a proxy
} serial_builtins[] = {
    {&spacebound_Number_class, -8742448824652078965LL, NULL},
    {&spacebound_Integer_class, 1360826667806852920LL, "I"},
    {&spacebound_Long_class, 4290774380558885855LL, "J"},
    {&spacebound_Short_class, 7515723908773894738LL, "S"},
    {&spacebound_Byte_class, -7183698231559129828LL, "B"},
    {&spacebound_Character_class, 3786198910865385080LL, "C"},
    {&spacebound_Boolean_class, -3665804199014368530LL, "Z"},
    {&spacebound_Float_class, -2671257302660747028LL, "F"},
    {&spacebound_Double_class, -9172774392245257468LL, "D"},
    {&spacebound_String_class, -6849794470754667710LL, NULL},
    {&spacebound_Enum_class, 1, NULL},
    {&spacebound_DynamicProxy_class, -2222568056686623797LL, "Ljava/lang/reflect/InvocationHandler;"},
    // Exceptions without fields of their own, and Throwable, which ThrowableMethods writes.
    {&spacebound_Throwable_class, -3042686055658047285LL, NULL},
    {&spacebound_Exception_class, -3387516993124229948LL, NULL},
    {&spacebound_RuntimeException_class, -7034897190745766939LL, NULL},
    {&spacebound_NoSuchElementException_class, 6769829250639411880LL, NULL},
    {&spacebound_IOException_class, 7818375828146090155LL, NULL},
    {&spacebound_InterruptedException_class, 6700697376100628473LL, NULL},
    {&spacebound_SocketTimeoutException_class, -8846654841826352300LL, NULL},
    {&spacebound_SocketException_class, -5935874303556886934LL, NULL},
    {&spacebound_BindException_class, -5945005768251722951LL, NULL},
    {&spacebound_ConnectException_class, 3831404271622369215LL, NULL},
    {&spacebound_UnknownHostException_class, -4639126076052875403LL, NULL},
    {&spacebound_ArithmeticException_class, 2256477558314496007LL, NULL},
    {&spacebound_NullPointerException_class, 5162710183389028792LL, NULL},
    {&spacebound_IndexOutOfBoundsException_class, 234122996006267687LL, NULL},
    {&spacebound_ArrayIndexOutOfBoundsException_class, -5116101128118950844LL, NULL},
    {&spacebound_StringIndexOutOfBoundsException_class, -6762910422159637258LL, NULL},
    {&spacebound_NegativeArraySizeException_class, -8960118058596991861LL, NULL},
    {&spacebound_ClassCastException_class, -9223365651070458532LL, NULL},
    {&spacebound_ArrayStoreException_class, -4522193890499838241LL, NULL},
    {&spacebound_IllegalArgumentException_class, -5365630128856068164LL, NULL},
    {&spacebound_UnsupportedOperationException_class, -1242599979055084673LL, NULL},
    {&spacebound_UnsupportedEncodingException_class, -4274276298326136670LL, NULL},
    {&spacebound_NumberFormatException_class, -2848938806368998894LL, NULL},
    {&spacebound_IllegalStateException_class, -1848914673093119416LL, NULL},
    {&spacebound_IllegalMonitorStateException_class, 3713306369498869069LL, NULL},
    {&spacebound_IllegalThreadStateException_class, -7626246362397460174LL, NULL},
    {&spacebound_Error_class, 4980196508277280342LL, NULL},
    {&spacebound_AssertionError_class, -5013299493970297370LL, NULL},
    {&spacebound_VirtualMachineError_class, 4161983926571568670LL, NULL},
    {&spacebound_InternalError_class, -9062593416125562365LL, NULL},
    {&spacebound_OutOfMemoryError_class, 8228564086184010517LL, NULL},
    {&spacebound_StackOverflowError_class, 8609175038441759607LL, NULL},
    {&spacebound_LinkageError_class, 3579600108157160122LL, NULL},
    {&spacebound_ReflectiveOperationException_class, 123456789LL, NULL},
    {&spacebound_NoSuchMethodException_class, 5034388446362600923LL, NULL},
    {&spacebound_NoSuchFieldException_class, -6143714805279938260LL, NULL},
    {&spacebound_InstantiationException_class, -8441929162975509110LL, NULL},
    {&spacebound_IllegalAccessException_class, 6616958222490762034LL, NULL},
    {&spacebound_NoClassDefFoundError_class, 9095859863287012458LL, NULL},
};

static int serial_builtin(const void *cls) {
    for (size_t i = 0; i < sizeof serial_builtins / sizeof serial_builtins[0]; i++) {
        if (serial_builtins[i].cls == cls) {
            return (int)i;
        }
    }
    return -1;
}

// ObjectStreamClassMethods.numberOfBuiltin.
long long spacebound_serial_builtin_number(void *type) {
    int known = serial_builtin(type);
    if (known >= 0) {
        return serial_builtins[known].number;
    }
    if (!serial_form_of(type) && !spacebound_is_array_class(type) && !is_proxy_class(type) && !lambda_form_of(type)) {
        trap_serial(type);
    }
    return 0;
}

// ObjectStreamClassMethods.onlyField.
void *spacebound_serial_only_field(void *type) {
    int known = serial_builtin(type);
    if (known < 0 || !serial_builtins[known].value) {
        return NULL;
    }
    spacebound_reflect_field_entry_t entry = {
        .name = type == &spacebound_DynamicProxy_class ? "h" : "value", .descriptor = serial_builtins[known].value,
        .modifiers = type == &spacebound_DynamicProxy_class ? 0x0004 : 0x0012,
        .place = (void *)(intptr_t)sizeof(void *)};
    return field_from_entry(type, &entry);
}

// ReflectionFactory.partialConstructor.
void *spacebound_partial_constructor(void *type, void *called) {
    spacebound_ctor_obj_t *constructor = reflect_ctor_checked(called);
    if (!constructor) {
        return NULL;
    }
    spacebound_ctor_obj_t *made = alloc_struct(sizeof *made);
    *made = *constructor;
    made->accessible = 1;
    made->made = type;
    return made;
}

static void *new_partial_object(const spacebound_ctor_obj_t *constructor) {
    if (constructor->declaring != &spacebound_Object_class && strcmp(constructor->declaring->name, "java/lang/Object") != 0
        && (!constructor->fn || constructor->sig_id != SPACEBOUND_SIG_INIT_V))
    {
        if (strcmp(constructor->descriptor, "()V") != 0) {
            // The factory of the JDK also takes a constructor with parameters.
            spacebound_trap_unimplemented_jdk("jdk/internal/reflect/ReflectionFactory.newConstructorForSerialization"
                                              " with a constructor that has parameters");
        }
        spacebound_throw_not_kept(constructor->declaring, "<init>", constructor->descriptor);
        return NULL;
    }
    void *object;
    // Boxes, proxies and the runtime's exceptions have one field.
    if (serial_builtin(constructor->made) >= 0 || is_proxy_class(constructor->made)) {
        object = spacebound_alloc(16);
        *(spacebound_class_t **)object = constructor->made;
    } else {
        object = spacebound_instance_without_constructor(NULL, constructor->made, 0);
    }
    if (object && constructor->fn) {
        ((void (*)(void *))constructor->fn)(object);
    }
    return spacebound_pending ? NULL : object;
}

int spacebound_serial_has_initializer(void *type) {
    const serial_form_t *form = serial_form_of(type);
    if (serial_builtin(type) >= 0) {
        return 0;
    }
    if (is_proxy_class(type)) {
        return 1;
    }
    if (!form) {
        trap_serial(type);
        return 0;
    }
    return form->has_initializer;
}

// FieldReflector writes a field of one or two bytes. The runtime keeps the
// value of a box in four.
void spacebound_serial_put_byte(void *access, void *object, long long offset, int value) {
    (void)access;
    if (*(spacebound_class_t **)object == &spacebound_Byte_class) {
        *(int32_t *)((char *)object + offset) = (int8_t)value;
    } else {
        *((int8_t *)object + offset) = (int8_t)value;
    }
}

void spacebound_serial_put_short(void *access, void *object, long long offset, int value) {
    (void)access;
    if (*(spacebound_class_t **)object == &spacebound_Short_class) {
        *(int32_t *)((char *)object + offset) = (int16_t)value;
    } else {
        *(int16_t *)((char *)object + offset) = (int16_t)value;
    }
}

// ThrowableMethods.serialCause: the exception itself until it gets a cause.
void *spacebound_throwable_serial_cause(void *exc) {
    exception_record_t *record = exception_record(exc, 0);
    return record && record->has_cause ? record->cause : exc;
}

// ThrowableMethods.hasNoSuppressed: whether it was made without a list of
// suppressed exceptions.
int spacebound_throwable_is_unsuppressed(void *exc) {
    exception_record_t *record = exception_record(exc, 0);
    return record && record->is_unsuppressed;
}

// ThrowableMethods.restore: the state of one that was read. A null trace is
// one that nobody can set.
void spacebound_throwable_restore(void *exc, void *message, void *cause, int is_traced, int is_suppressible) {
    spacebound_exception_init_msg(exc, message);
    if (cause != exc) {
        spacebound_exception_set_cause(exc, cause);
    }
    pthread_mutex_lock(&exception_memo_mu);
    exception_record_t *record = exception_record_locked(exc, 1);
    record->is_unsuppressed = !is_suppressible;
    record->has_trace = 1;
    record->is_untraced = !is_traced;
    pthread_mutex_unlock(&exception_memo_mu);
}

void *spacebound_throwable_serial_message(void *exc) { return spacebound_exception_get_message(exc); }
