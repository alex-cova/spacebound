// java.lang.reflect.Field: reads and writes a field at its place, with the
// conversions, checks and messages of JDK 21.

// A value of a primitive type: the letter of the type and its bits. Smaller
// numbers have the bits of an int.
typedef struct {
    char kind;
    int64_t bits;
} field_value_t;

static float value_float(int64_t bits) {
    int32_t part = (int32_t)bits;
    float number;
    memcpy(&number, &part, sizeof(number));
    return number;
}

static double value_double(int64_t bits) {
    double number;
    memcpy(&number, &bits, sizeof(number));
    return number;
}

static field_value_t value_of_float(float number) {
    int32_t bits;
    memcpy(&bits, &number, sizeof(bits));
    return (field_value_t){'F', bits};
}

static field_value_t value_of_double(double number) {
    int64_t bits;
    memcpy(&bits, &number, sizeof(bits));
    return (field_value_t){'D', bits};
}

// The conversions of JLS 5.1.2, and none.
static int value_widens(char from, char to) {
    if (from == to) {
        return 1;
    }
    switch (from) {
    case 'B': return strchr("SIJFD", to) != NULL;
    case 'S':
    case 'C': return strchr("IJFD", to) != NULL;
    case 'I': return strchr("JFD", to) != NULL;
    case 'J': return strchr("FD", to) != NULL;
    case 'F': return to == 'D';
    default: return 0;
    }
}

static field_value_t value_widened(field_value_t value, char to) {
    if (value.kind == to) {
        return value;
    }
    if (to == 'F') {
        return value_of_float((float)value.bits);
    }
    if (to == 'D') {
        return value_of_double(value.kind == 'F' ? (double)value_float(value.bits) : (double)value.bits);
    }
    return (field_value_t){to, value.bits};
}

static void *value_boxed(field_value_t value) {
    switch (value.kind) {
    case 'Z': return spacebound_boolean_valueof((int)value.bits);
    case 'B': return spacebound_byte_valueof((int)value.bits);
    case 'C': return spacebound_character_valueof((int)value.bits);
    case 'S': return spacebound_short_valueof((int)value.bits);
    case 'I': return spacebound_integer_valueof((int)value.bits);
    case 'J': return spacebound_long_valueof(value.bits);
    case 'F': return spacebound_float_valueof((int)value.bits);
    default: return spacebound_double_valueof(value.bits);
    }
}

// The number in a wrapper. The kind is 0 for any other object.
static field_value_t value_unboxed(void *object) {
    static const struct { spacebound_class_t *cls; char kind; } boxes[] = {
        {&spacebound_Boolean_class, 'Z'}, {&spacebound_Byte_class, 'B'}, {&spacebound_Character_class, 'C'},
        {&spacebound_Short_class, 'S'}, {&spacebound_Integer_class, 'I'}, {&spacebound_Long_class, 'J'},
        {&spacebound_Float_class, 'F'}, {&spacebound_Double_class, 'D'},
    };
    for (size_t i = 0; object && i < sizeof(boxes) / sizeof(boxes[0]); i++) {
        if (reflect_is(object, boxes[i].cls)) {
            char kind = boxes[i].kind;
            return (field_value_t){kind, kind == 'J' || kind == 'D' ? reflect_payload64(object) : reflect_payload32(object)};
        }
    }
    return (field_value_t){0, 0};
}

static field_value_t value_read(const void *place, char kind, int is_volatile) {
    int64_t bits;
    int order = is_volatile ? __ATOMIC_SEQ_CST : __ATOMIC_RELAXED;
    switch (sb_primitive_width(kind)) {
    case 1: bits = __atomic_load_n((const int8_t *)place, order); break;
    case 2:
        bits = kind == 'C' ? (int64_t)__atomic_load_n((const uint16_t *)place, order)
                           : (int64_t)__atomic_load_n((const int16_t *)place, order);
        break;
    case 4: bits = __atomic_load_n((const int32_t *)place, order); break;
    default: bits = __atomic_load_n((const int64_t *)place, order); break;
    }
    return (field_value_t){kind, bits};
}

static void value_write(void *place, field_value_t value, int is_volatile) {
    int order = is_volatile ? __ATOMIC_SEQ_CST : __ATOMIC_RELAXED;
    switch (sb_primitive_width(value.kind)) {
    case 1: __atomic_store_n((int8_t *)place, (int8_t)value.bits, order); break;
    case 2: __atomic_store_n((int16_t *)place, (int16_t)value.bits, order); break;
    case 4: __atomic_store_n((int32_t *)place, (int32_t)value.bits, order); break;
    default: __atomic_store_n((int64_t *)place, value.bits, order); break;
    }
}

static const char *primitive_name(char kind) {
    switch (kind) {
    case 'Z': return "boolean";
    case 'B': return "byte";
    case 'C': return "char";
    case 'S': return "short";
    case 'I': return "int";
    case 'J': return "long";
    case 'F': return "float";
    default: return "double";
    }
}

// Class.getName of a descriptor.
static void descriptor_name(const char *descriptor, char *into, size_t size) {
    if (sb_primitive_width(descriptor[0])) {
        snprintf(into, size, "%s", primitive_name(descriptor[0]));
        return;
    }
    int is_class = descriptor[0] == 'L';
    snprintf(into, size, "%.*s", (int)strlen(descriptor) - 2 * is_class, descriptor + is_class);
    for (char *c = into; *c; c++) {
        *c = *c == '/' ? '.' : *c;
    }
}

static void dotted_name(spacebound_class_t *cls, char *into, size_t size) {
    snprintf(into, size, "%s", cls->name);
    for (char *c = into; *c; c++) {
        *c = *c == '/' ? '.' : *c;
    }
}

// "Can not set static final int field Owner.name to value".
static void field_refused(const char *exception, spacebound_field_obj_t *f, const char *verb, const char *join, const char *value) {
    char type[512], owner[512], message[2600];
    descriptor_name(f->descriptor, type, sizeof(type));
    dotted_name(f->declaring, owner, sizeof(owner));
    snprintf(message, sizeof(message), "Can not %s %s%s%s field %s.%s %s %s", verb, f->is_static ? "static " : "",
        f->modifiers & 0x0010 ? "final " : "", type, owner, f->name, join, value);
    spacebound_throw_builtin(exception, message);
}

static void field_refused_object(const char *exception, spacebound_field_obj_t *f, void *value) {
    char name[512] = "null value";
    if (value) {
        dotted_name(*(spacebound_class_t **)value, name, sizeof(name));
    }
    field_refused(exception, f, "set", "to", name);
}

static void field_refused_value(const char *exception, spacebound_field_obj_t *f, field_value_t value) {
    char text[128];
    int start = snprintf(text, sizeof(text), "(%s)", primitive_name(value.kind));
    char *end = text + start;
    size_t left = sizeof(text) - (size_t)start;
    if (value.kind == 'Z') {
        snprintf(end, left, "%s", value.bits ? "true" : "false");
    } else {
        void *string = value.kind == 'C' ? spacebound_default_tostring(value_boxed(value))
                                         : spacebound_virtual_tostring(value_boxed(value));
        int length = 0;
        const char *bytes = string ? sb_string_bytes(string, &length) : "";
        snprintf(end, left, "%.*s", length, bytes);
    }
    field_refused(exception, f, "set", "to", text);
}

// The text of a module, after `before`, or nothing for the unnamed one.
static void module_text(spacebound_class_t *cls, const char *before, const char *after, char *into, size_t size) {
    module_t *module = cls ? spacebound_class_get_module(cls) : NULL;
    void *text = module && module->name ? spacebound_module_to_string(module) : NULL;
    int length = 0;
    const char *bytes = text ? sb_string_bytes(text, &length) : "";
    snprintf(into, size, "%s%.*s%s", text ? before : "", length, bytes, text ? after : "");
}

static void member_refused(spacebound_class_t *declaring, int32_t modifiers) {
    char owner[512], caller[512] = "", words[128] = "", message[2600], from[256], in[256];
    spacebound_class_t *asking = reflect_caller_class();
    dotted_name(declaring, owner, sizeof(owner));
    if (asking) {
        dotted_name(asking, caller, sizeof(caller));
    }
    static const struct { int32_t bit; const char *word; } names[] = {
        {0x0001, "public"}, {0x0004, "protected"}, {0x0002, "private"}, {0x0008, "static"}, {0x0010, "final"}};
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        if (modifiers & names[i].bit) {
            size_t used = strlen(words);
            snprintf(words + used, sizeof(words) - used, "%s%s", used ? " " : "", names[i].word);
        }
    }
    module_text(asking, " (in ", ")", from, sizeof(from));
    module_text(declaring, " (in ", ")", in, sizeof(in));
    module_t *module = spacebound_class_get_module(declaring), *other = asking ? spacebound_class_get_module(asking) : NULL;
    const char *kind = spacebound_class_get_modifiers(declaring) & 0x0200 ? "interface" : "class";
    if (other && module && module->name && module != other && !module_shares(module, package_of(declaring), other, 0)) {
        void *texts[] = {
            spacebound_module_to_string(module), package_of(declaring), spacebound_module_to_string(other)};
        int lengths[3] = {0, 0, 0};
        const char *parts[3];
        for (int i = 0; i < 3; i++) {
            parts[i] = texts[i] ? sb_string_bytes(texts[i], &lengths[i]) : "";
        }
        snprintf(message, sizeof(message), "class %s%s cannot access %s %s%s because %.*s does not export %.*s to %.*s",
            caller, from, kind, owner, in, lengths[0], parts[0], lengths[1], parts[1], lengths[2], parts[2]);
    } else {
        snprintf(message, sizeof(message), "class %s%s cannot access a member of %s %s%s with %s%s%s", caller, from, kind,
            owner, in, words[0] ? "modifiers \"" : "package access", words, words[0] ? "\"" : "");
    }
    spacebound_throw_builtin("java/lang/IllegalAccessException", message);
}

// Where the value of a field is, or NULL after an exception.
static void *field_place(spacebound_field_obj_t *f, void *object, const char *verb, const char *join) {
    if (!f->is_static) {
        if (!object) {
            spacebound_throw_builtin(
                "java/lang/NullPointerException", "Cannot invoke \"Object.getClass()\" because \"o\" is null");
            return NULL;
        }
        if (!spacebound_instanceof(object, f->declaring->name)) {
            char name[512];
            dotted_name(*(spacebound_class_t **)object, name, sizeof(name));
            field_refused("java/lang/IllegalArgumentException", f, verb, join, name);
            return NULL;
        }
    }
    if (f->is_static) {
        initialize_class(f->declaring);
        if (spacebound_pending) {
            return NULL;
        }
    }
    long long place = spacebound_unsafe_field_offset(NULL, f);
    return spacebound_pending ? NULL : f->is_static ? (void *)(intptr_t)place : (char *)object + place;
}

// A field that may be read, or NULL after an exception.
static spacebound_field_obj_t *field_allowed(void *field, void *object) {
    spacebound_field_obj_t *f = reflect_field_checked(field);
    if (f && !f->is_static && !f->accessible && !object) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException", "Cannot invoke \"Object.getClass()\" because \"obj\" is null");
        return NULL;
    }
    if (f && !reflect_member_accessible(f->declaring, f->modifiers, f->accessible, object, f->is_static)) {
        member_refused(f->declaring, f->modifiers);
        return NULL;
    }
    return f;
}

static int field_is_volatile(const spacebound_field_obj_t *f) {
    return (f->modifiers & 0x0040) != 0;
}

// A static field whose value the runtime has, or NULL.
static void *runtime_constant(const spacebound_field_obj_t *f) {
    if (!f->is_static || strncmp(f->declaring->name, "java/lang/", 10) != 0) {
        return NULL;
    }
    if (strcmp(f->name, "TYPE") == 0) {
        return spacebound_wrapper_type_class(f->declaring->name);
    }
    if (strcmp(f->declaring->name, "java/lang/Boolean") == 0
        && (strcmp(f->name, "TRUE") == 0 || strcmp(f->name, "FALSE") == 0)) {
        return spacebound_boolean_constant(f->name);
    }
    if (strcmp(f->declaring->name, "java/lang/System") == 0 && strcmp(f->name, "in") != 0) {
        return strcmp(f->name, "out") == 0 ? atomic_load(&spacebound_system_out_now)
            : strcmp(f->name, "err") == 0  ? atomic_load(&spacebound_system_err_now)
                                           : NULL;
    }
    return NULL;
}

void *spacebound_reflect_field_get(void *field, void *object) {
    spacebound_field_obj_t *f = field_allowed(field, object);
    if (!f) {
        return NULL;
    }
    void *constant = runtime_constant(f);
    if (constant) {
        return constant;
    }
    reflect_reg_t *reg = f->place ? NULL : bundle_of(f->declaring);
    if (reg && reg->calls && f->index >= 0) {
        return call_described(reg->calls, f->index, NULL, NULL);
    }
    void *place = field_place(f, object, "get", "on");
    if (!place) {
        return NULL;
    }
    char kind = f->descriptor[0];
    if (sb_primitive_width(kind)) {
        return value_boxed(value_read(place, kind, field_is_volatile(f)));
    }
    return __atomic_load_n((void **)place, __ATOMIC_SEQ_CST);
}

static int64_t field_get_as(void *field, void *object, char wanted) {
    spacebound_field_obj_t *f = field_allowed(field, object);
    if (!f) {
        return 0;
    }
    char kind = f->descriptor[0];
    if (!sb_primitive_width(kind) || !value_widens(kind, wanted)) {
        char type[512], owner[512], message[1700];
        descriptor_name(f->descriptor, type, sizeof(type));
        dotted_name(f->declaring, owner, sizeof(owner));
        snprintf(message, sizeof(message), "Attempt to get %s field \"%s.%s\" with illegal data type conversion to %s", type,
            owner, f->name, primitive_name(wanted));
        spacebound_throw_builtin("java/lang/IllegalArgumentException", message);
        return 0;
    }
    void *place = field_place(f, object, "get", "on");
    return place ? value_widened(value_read(place, kind, field_is_volatile(f)), wanted).bits : 0;
}

// Only an accessible field of an object can be final and still change, and not
// one of a record.
static int field_is_read_only(const spacebound_field_obj_t *f) {
    return (f->modifiers & 0x0010)
        && (f->is_static || !f->accessible || spacebound_class_is_record(f->declaring));
}

void spacebound_reflect_field_set(void *field, void *object, void *value) {
    spacebound_field_obj_t *f = field_allowed(field, object);
    // The JDK words it so for a value that it takes out of its box.
    void *place = f ? field_place(f, object, "set", sb_primitive_width(f->descriptor[0]) ? "to" : "on") : NULL;
    if (!place) {
        return;
    }
    if (field_is_read_only(f)) {
        field_refused_object("java/lang/IllegalAccessException", f, value);
        return;
    }
    char kind = f->descriptor[0];
    if (sb_primitive_width(kind)) {
        field_value_t given = value_unboxed(value);
        if (!given.kind || !value_widens(given.kind, kind)) {
            field_refused_object("java/lang/IllegalArgumentException", f, value);
            return;
        }
        value_write(place, value_widened(given, kind), field_is_volatile(f));
        return;
    }
    if (value && !field_takes(f->descriptor, value)) {
        field_refused_object("java/lang/IllegalArgumentException", f, value);
        return;
    }
    __atomic_store_n((void **)place, value, __ATOMIC_SEQ_CST);
    sb_gc_touch(place);
}

static void field_set_as(void *field, void *object, field_value_t value) {
    spacebound_field_obj_t *f = field_allowed(field, object);
    if (!f) {
        return;
    }
    char kind = f->descriptor[0];
    if (!sb_primitive_width(kind) || !value_widens(value.kind, kind)) {
        field_refused_value("java/lang/IllegalArgumentException", f, value);
        return;
    }
    void *place = field_place(f, object, "set", "on");
    if (!place) {
        return;
    }
    field_value_t kept = value_widened(value, kind);
    if (field_is_read_only(f)) {
        field_refused_value("java/lang/IllegalAccessException", f, kept);
        return;
    }
    value_write(place, kept, field_is_volatile(f));
}

int spacebound_reflect_field_get_boolean(void *field, void *object) {
    return (int)field_get_as(field, object, 'Z');
}

int spacebound_reflect_field_get_byte(void *field, void *object) {
    return (int)field_get_as(field, object, 'B');
}

int spacebound_reflect_field_get_char(void *field, void *object) {
    return (int)field_get_as(field, object, 'C');
}

int spacebound_reflect_field_get_short(void *field, void *object) {
    return (int)field_get_as(field, object, 'S');
}

int spacebound_reflect_field_get_int(void *field, void *object) {
    return (int)field_get_as(field, object, 'I');
}

long long spacebound_reflect_field_get_long(void *field, void *object) {
    return field_get_as(field, object, 'J');
}

int spacebound_reflect_field_get_float_bits(void *field, void *object) {
    return (int)field_get_as(field, object, 'F');
}

long long spacebound_reflect_field_get_double_bits(void *field, void *object) {
    return field_get_as(field, object, 'D');
}

void spacebound_reflect_field_set_boolean(void *field, void *object, int value) {
    field_set_as(field, object, (field_value_t){'Z', value});
}

void spacebound_reflect_field_set_byte(void *field, void *object, int value) {
    field_set_as(field, object, (field_value_t){'B', (int8_t)value});
}

void spacebound_reflect_field_set_char(void *field, void *object, int value) {
    field_set_as(field, object, (field_value_t){'C', (uint16_t)value});
}

void spacebound_reflect_field_set_short(void *field, void *object, int value) {
    field_set_as(field, object, (field_value_t){'S', (int16_t)value});
}

void spacebound_reflect_field_set_int(void *field, void *object, int value) {
    field_set_as(field, object, (field_value_t){'I', value});
}

void spacebound_reflect_field_set_long(void *field, void *object, long long value) {
    field_set_as(field, object, (field_value_t){'J', value});
}

void spacebound_reflect_field_set_float_bits(void *field, void *object, int bits) {
    field_set_as(field, object, (field_value_t){'F', bits});
}

void spacebound_reflect_field_set_double_bits(void *field, void *object, long long bits) {
    field_set_as(field, object, (field_value_t){'D', bits});
}
