// The texts that the JDK has for each language: numbers, dates, time zones,
// and the names of places, languages and currencies. The files in
// runtime/languages have them; scripts/GenerateLanguages.java writes these
// from JDK 21 and says how they look. The linker leaves out those that a
// program has no use for.

#ifdef __APPLE__
#define LANGUAGE_SECTION(name) ".section __TEXT,__const\n"
#define LANGUAGE_SYMBOL(name) "_sb_language_" #name
#define LANGUAGE_SECTION_END ".text\n"
#else
#define LANGUAGE_SECTION(name) ".section .rodata.sb_language_" #name ",\"a\"\n"
#define LANGUAGE_SYMBOL(name) "sb_language_" #name
#define LANGUAGE_SECTION_END ".previous\n"
#endif

#define LANGUAGE_FILE(name)                                                                                          \
    __asm__(LANGUAGE_SECTION(name) ".globl " LANGUAGE_SYMBOL(name) "\n" LANGUAGE_SYMBOL(name) ":\n"                  \
            ".incbin \"languages/" #name ".dat\"\n" LANGUAGE_SECTION_END);                                           \
    extern const char sb_language_##name[];                                                                          \
    static language_file_t language_##name = {.data = sb_language_##name, .lock = PTHREAD_MUTEX_INITIALIZER}

// A language whose block was read. They stay.
typedef struct language_block {
    struct language_block *next;
    const char *text;
    int size;
    char language[12];
} language_block_t;

typedef struct {
    const char *data;
    pthread_mutex_t lock;
    language_block_t *blocks;
} language_file_t;

LANGUAGE_FILE(numbers);
LANGUAGE_FILE(compact);
LANGUAGE_FILE(dates);
LANGUAGE_FILE(zones);
LANGUAGE_FILE(names);
LANGUAGE_FILE(currencies);

static void language_element(void *array, int place, void *element) {
    void **slot = (void **)((char *)array + sizeof(array_header_t)) + place;
    *slot = element;
    sb_gc_touch(slot);
}

enum { LANGUAGE_WINDOW = 32768 };

// The block of a language, or NULL. With the lock of the file.
static const language_block_t *language_block(language_file_t *file, const char *language, size_t length) {
    for (language_block_t *block = file->blocks; block; block = block->next) {
        if (strncmp(block->language, language, length) == 0 && !block->language[length]) {
            return block;
        }
    }
    const char *blocks = strstr(file->data, "\n\n") + 2;
    const char *line = file->data;
    while (strncmp(line, language, length) != 0 || line[length] != ' ') {
        line = strchr(line, '\n') + 1;
        if (*line == '\n') {
            return NULL;
        }
    }
    int start, deflated, size;
    if (length >= sizeof(((language_block_t *)0)->language) || sscanf(line + length, "%d %d %d", &start, &deflated, &size) != 3) {
        return NULL;
    }
    const language_block_t *english = strncmp(line, "en ", 3) == 0 ? NULL : language_block(file, "en", 2);
    int window = !english ? 0 : english->size < LANGUAGE_WINDOW ? english->size : LANGUAGE_WINDOW;
    uint8_t *made = malloc((size_t)window + (size_t)size);
    language_block_t *block = calloc(1, sizeof(*block));
    char *text = malloc((size_t)size + 1);
    if (!made || !block || !text) {
        abort();
    }
    if (window) {
        memcpy(made, english->text, (size_t)window);
    }
    if (!sb_inflate_all(made, (size_t)window + (size_t)size, (size_t)window, (const uint8_t *)blocks + start, (size_t)deflated)) {
        abort();
    }
    memcpy(text, made + window, (size_t)size);
    text[size] = 0;
    free(made);
    block->text = text;
    block->size = size;
    memcpy(block->language, language, length);
    block->next = file->blocks;
    file->blocks = block;
    return block;
}

typedef struct {
    const char *text;
    size_t length;
} language_text_t;

// What follows a line's start, such as "\nde_AT=", or a NULL text.
static language_text_t language_line(const char *from, const char *to, const char *start) {
    const char *found = strstr(from, start);
    if (!found || found >= to) {
        return (language_text_t){NULL, 0};
    }
    found += strlen(start);
    return (language_text_t){found, strcspn(found, "\n")};
}

enum { LOCALE_NAME = 64 };

// The numbering system that a locale names, as `ar-EG-u-nu-latn` does.
static void locale_digits(void *locale, char digits[12]) {
    const string_t *extensions = locale_extensions(locale);
    const char *from = !extensions ? NULL : strncmp(sb_string_utf8(extensions), "u-", 2) == 0 ? sb_string_utf8(extensions) + 1 : strstr(sb_string_utf8(extensions), "-u-");
    const char *type = from ? strstr(from + 1, "-nu-") : NULL;
    size_t length = 0;
    if (from && strncmp(from, "-nu-", 4) == 0) {
        type = from;
    }
    if (type) {
        length = strcspn(type + 4, "-");
        length = length < 12 ? length : 0;
        memcpy(digits, type + 4, length);
    }
    digits[length] = 0;
}

// The language, script, country and variant with "_" between them. Longer
// parts than any that a JDK knows are left out.
static void locale_name(void *locale, int parts, char name[LOCALE_NAME]) {
    string_t *all[] = {locale_part(locale, 0), locale_script(locale), locale_part(locale, 1), locale_part(locale, 2)};
    size_t length = 0;
    for (int i = 0; i < parts; i++) {
        if (all[i] && sb_string_utf8_length(all[i]) && length + (size_t)sb_string_utf8_length(all[i]) + 2 < LOCALE_NAME) {
            if (i) {
                name[length++] = '_';
            }
            memcpy(name + length, sb_string_utf8(all[i]), (size_t)sb_string_utf8_length(all[i]));
            length += (size_t)sb_string_utf8_length(all[i]);
        }
    }
    name[length] = 0;
}

// The names of the parts that have the texts of a locale, with a space after
// each. A locale that has no line has the parts of its language and script,
// or those of its language. One that the JDK doesn't know has only the root.
static void language_parts(language_file_t *file, void *locale, char parts[256]) {
    char name[LOCALE_NAME];
    parts[0] = 0;
    locale_name(locale, 1, name);
    if (name[0]) {
        pthread_mutex_lock(&file->lock);
        const language_block_t *block = language_block(file, name, strlen(name));
        pthread_mutex_unlock(&file->lock);
        if (!block) {
            strcpy(parts, "root ");
            return;
        }
        const char *end = strstr(block->text, "\n@");
        language_text_t found = {NULL, 0};
        for (int count = 4; count && !found.text; count--) {
            char line[LOCALE_NAME + 3] = "\n";
            locale_name(locale, count, line + 1);
            strcat(line, "=");
            found = strncmp(block->text, line + 1, strlen(line + 1)) == 0
                ? (language_text_t){block->text + strlen(line + 1), strcspn(block->text + strlen(line + 1), "\n")}
                : language_line(block->text, end + 1, line);
        }
        snprintf(parts, 256, "%.*s%s", (int)found.length, found.text ? found.text : "", found.length ? " " : "");
    }
    strcat(parts, "root ");
}

// The lines of a part, from the line end before them.
static language_text_t language_part(language_file_t *file, const char *part, size_t length) {
    char start[LOCALE_NAME + 4];
    snprintf(start, sizeof(start), "\n@%.*s\n", (int)length, part);
    pthread_mutex_lock(&file->lock);
    const language_block_t *block = language_block(file, part, strcspn(start + 2, "_\n"));
    pthread_mutex_unlock(&file->lock);
    if (!block) {
        return (language_text_t){NULL, 0};
    }
    // A language without locales of its own starts with its only part.
    const char *lines = strncmp(block->text, start + 1, strlen(start + 1)) == 0 ? block->text - 1 : strstr(block->text, start);
    if (!lines) {
        return (language_text_t){NULL, 0};
    }
    lines += strlen(start) - 1;
    const char *end = strstr(lines, "\n@");
    return (language_text_t){lines, end ? (size_t)(end + 1 - lines) : strlen(lines)};
}

static void *language_parts_string(language_file_t *file, void *locale) {
    char parts[256];
    language_parts(file, locale, parts);
    return spacebound_new_string(parts, (int)strlen(parts));
}

// Each key of a part and its text after it.
static void *language_texts(language_file_t *file, const string_t *part) {
    language_text_t all = language_part(file, sb_string_utf8(part), (size_t)sb_string_utf8_length(part));
    int count = 0;
    for (size_t i = 1; i < all.length; i++) {
        count += all.text[i] == '\n';
    }
    void *array = spacebound_new_objarray(&spacebound_String_class, count * 2);
    const char *line = all.text + 1;
    for (int i = 0; i < count; i++) {
        size_t key = strcspn(line, "=");
        size_t text = strcspn(line + key + 1, "\n");
        void *made = spacebound_new_string(line, (int)key);
        language_element(array, i * 2, made);
        made = spacebound_new_string(line + key + 1, (int)text);
        language_element(array, i * 2 + 1, made);
        line += key + text + 2;
    }
    return array;
}

#define LANGUAGE_NATIVES(name)                                                                                       \
    void *spacebound_language_##name##_parts(void *locale) {                                                         \
        return language_parts_string(&language_##name, locale);                                                      \
    }                                                                                                                \
    void *spacebound_language_##name##_texts(void *part) {                                                           \
        return language_texts(&language_##name, part);                                                               \
    }

LANGUAGE_NATIVES(dates)
LANGUAGE_NATIVES(zones)
LANGUAGE_NATIVES(names)
LANGUAGE_NATIVES(currencies)

// How a locale writes numbers. There is one for each list of parts.
typedef struct locale_numbers {
    struct locale_numbers *next;
    char parts[256];
    const char *symbols;
    const char *patterns;
} locale_numbers_t;

enum { NUMBER_DECIMAL = 0, NUMBER_GROUPING = 1, NUMBER_ZERO = 4, NUMBER_SYMBOLS = 13, NUMBER_PATTERNS = 4, NUMBER_LOCALES = 64 };

// The text of a key in the first part that has it.
static language_text_t language_text(language_file_t *file, const char *parts, const char *key) {
    char start[32];
    snprintf(start, sizeof(start), "\n%s=", key);
    for (const char *part = parts; *part;) {
        size_t length = strcspn(part, " ");
        language_text_t all = language_part(file, part, length);
        language_text_t found = all.text ? language_line(all.text, all.text + all.length, start) : all;
        if (found.text) {
            return found;
        }
        part += length + 1;
    }
    return (language_text_t){NULL, 0};
}

static language_text_t number_text(const char *parts, const char *key) {
    return language_text(&language_numbers, parts, key);
}

// The extension "nu" of a locale names digits.
static language_text_t number_text_of(const char *parts, const char *digits, const char *key) {
    char own[32];
    snprintf(own, sizeof(own), "%s.%s", digits, key);
    language_text_t found = *digits ? number_text(parts, own) : (language_text_t){NULL, 0};
    return found.text ? found : number_text(parts, key);
}

static const char *hold_text(language_text_t text) {
    char *made = malloc(text.length + 1);
    if (!made) {
        abort();
    }
    memcpy(made, text.text, text.length);
    made[text.length] = 0;
    return made;
}

static const locale_numbers_t *locale_numbers(void *locale) {
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    static locale_numbers_t *all;
    // The locales asked for last.
    static struct {
        char name[LOCALE_NAME + 16];
        const locale_numbers_t *numbers;
    } recent[NUMBER_LOCALES];
    char name[LOCALE_NAME + 16] = "", digits[12] = "";
    if (locale) {
        locale_name(locale, 4, name);
        locale_digits(locale, digits);
        strcat(strcat(name, "-"), digits);
    }
    uint32_t hash = 0;
    for (const char *c = name; *c; c++) {
        hash = hash * 31 + (uint8_t)*c;
    }
    pthread_mutex_lock(&lock);
    int place = (int)(hash % NUMBER_LOCALES);
    const locale_numbers_t *numbers = recent[place].numbers;
    if (!numbers || strcmp(recent[place].name, name) != 0) {
        char parts[256] = "root ";
        if (locale) {
            language_parts(&language_numbers, locale, parts);
        }
        size_t length = strlen(parts);
        language_text_t symbols = number_text_of(parts, digits, "symbols");
        language_text_t patterns = number_text_of(parts, digits, "patterns");
        locale_numbers_t *made = all;
        while (made && (strcmp(made->parts, parts) != 0 || strncmp(made->symbols, symbols.text, symbols.length) != 0)) {
            made = made->next;
        }
        if (!made) {
            made = malloc(sizeof(*made));
            if (!made) {
                abort();
            }
            memcpy(made->parts, parts, length + 1);
            made->symbols = hold_text(symbols);
            made->patterns = hold_text(patterns);
            made->next = all;
            all = made;
        }
        numbers = made;
        strcpy(recent[place].name, name);
        recent[place].numbers = numbers;
    }
    pthread_mutex_unlock(&lock);
    return numbers;
}

// Texts that each have a "|" after them.
static void *new_texts(const char *texts, int count, int room) {
    void *array = spacebound_new_objarray(&spacebound_String_class, room);
    for (int i = 0; i < count; i++) {
        size_t length = strcspn(texts, "|");
        void *made = spacebound_new_string(texts, (int)length);
        language_element(array, i, made);
        texts += length + 1;
    }
    return array;
}

static int number_symbol(void *locale, int symbol) {
    const char *text = locale_numbers(locale)->symbols;
    while (symbol--) {
        text = strchr(text, '|') + 1;
    }
    const uint8_t *c = (const uint8_t *)text;
    return c[0] < 0x80 ? c[0] : c[0] < 0xE0 ? (c[0] & 0x1F) << 6 | (c[1] & 0x3F)
                                            : (c[0] & 0xF) << 12 | (c[1] & 0x3F) << 6 | (c[2] & 0x3F);
}

int spacebound_locale_zero_digit(void *locale) {
    return number_symbol(locale, NUMBER_ZERO);
}

int spacebound_locale_decimal_separator(void *locale) {
    return number_symbol(locale, NUMBER_DECIMAL);
}

// 0 if the locale doesn't group digits.
int spacebound_locale_grouping_separator(void *locale) {
    const char *pattern = locale_numbers(locale)->patterns;
    return memchr(pattern, ',', strcspn(pattern, "|")) ? number_symbol(locale, NUMBER_GROUPING) : 0;
}

// The symbols in the order of LocaleResources.getDecimalFormatSymbolsData,
// and room for the currency.
void *spacebound_number_symbols(void *locale) {
    void *symbols = new_texts(locale_numbers(locale)->symbols, NUMBER_SYMBOLS, NUMBER_SYMBOLS);
    void *array = spacebound_new_objarray(&spacebound_Object_class, 3);
    language_element(array, 0, symbols);
    return array;
}

void *spacebound_number_patterns(void *locale) {
    return new_texts(locale_numbers(locale)->patterns, NUMBER_PATTERNS, NUMBER_PATTERNS);
}

static language_text_t compact_text(void *locale, const char *key) {
    char parts[256];
    language_parts(&language_compact, locale, parts);
    return language_text(&language_compact, parts, key);
}

// The patterns of a NumberFormat.Style, for numbers such as "12K".
void *spacebound_compact_patterns(void *locale, void *style) {
    char key[] = {(char)('0' + spacebound_enum_ordinal(style)), 0};
    language_text_t patterns = compact_text(locale, key);
    int count = 0;
    for (size_t i = 0; i < patterns.length; i++) {
        count += patterns.text[i] == '|';
    }
    return new_texts(patterns.text, count, count);
}

// The rules for the forms of a number, and room for those of the day.
void *spacebound_plural_rules(void *locale) {
    language_text_t rules = compact_text(locale, "rules");
    void *array = spacebound_new_objarray(&spacebound_String_class, 2);
    for (int i = 0; i < 2; i++) {
        language_element(array, i, spacebound_new_string(rules.text, i ? 0 : (int)rules.length));
    }
    return array;
}

void *spacebound_currency_symbol(void *code, void *locale) {
    if (!code || !locale) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    language_text_t symbol = number_text(locale_numbers(locale)->parts, sb_string_utf8((string_t *)code));
    return symbol.text ? spacebound_new_string(symbol.text, (int)symbol.length) : code;
}

// The tags of the locales that a JDK has texts for, with a space after each.
void *spacebound_available_locales(void) {
    language_text_t tags = number_text("root ", "locales");
    return spacebound_new_string(tags.text, (int)tags.length);
}
