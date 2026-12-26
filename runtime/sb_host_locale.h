// The locale of the user, for the properties `user.language` and so on. This
// follows java_props_md.c and java_props_macosx.c of JDK 21.

#ifdef __APPLE__
#include <dlfcn.h>

// Programs do not link the library.
#define CF_FUNCTIONS(X)                                                                                              \
    X(CFStringGetCString) X(CFLocaleCopyCurrent) X(CFLocaleGetIdentifier) X(CFLocaleCopyPreferredLanguages)          \
    X(CFArrayGetCount) X(CFArrayGetValueAtIndex) X(CFRelease)
#define CF_MEMBER(name) __typeof__(&name) name;
static struct {
    CF_FUNCTIONS(CF_MEMBER)
} cf;
#undef CF_MEMBER

static int open_cf(void) {
    void *library = dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", RTLD_LAZY);
    if (!library) {
        return 0;
    }
#define CF_FIND(name)                                                                                                \
    if (!(cf.name = (__typeof__(&name))dlsym(library, #name))) {                                                     \
        return 0;                                                                                                    \
    }
    CF_FUNCTIONS(CF_FIND)
#undef CF_FIND
    return 1;
}

static int copy_cf_text(CFStringRef text, char *out, size_t size) {
    return text && cf.CFStringGetCString(text, out, (CFIndex)size, kCFStringEncodingUTF8);
}

// The language is the first of those that the user prefers, and the format
// that of the region in the settings.
static int host_locale_name(int is_format, char *out, size_t size) {
    if (!cf.CFRelease && !open_cf()) {
        return 0;
    }
    CFLocaleRef current = cf.CFLocaleCopyCurrent();
    int found = current && copy_cf_text(cf.CFLocaleGetIdentifier(current), out, size);
    if (current) {
        cf.CFRelease(current);
    }
    if (is_format) {
        return found;
    }
    char region[128];
    snprintf(region, sizeof(region), "%s", found ? out : "");
    CFArrayRef languages = cf.CFLocaleCopyPreferredLanguages();
    found = languages && cf.CFArrayGetCount(languages) > 0
        && copy_cf_text((CFStringRef)cf.CFArrayGetValueAtIndex(languages, 0), out, size);
    if (languages) {
        cf.CFRelease(languages);
    }
    if (found && strcmp(out, "pt") == 0 && strcmp(region, "pt_BR") == 0) {
        snprintf(out, size, "%s", region);
    }
    // `zh-Hant-HK` has its script as a modifier in the names of POSIX.
    char *first = found ? strchr(out, '-') : NULL;
    if (first) {
        char *second = strchr(first + 1, '-');
        char name[128];
        if (second) {
            snprintf(name, sizeof(name), "%.*s_%s@%.*s", (int)(first - out), out, second + 1, (int)(second - first - 1), first + 1);
        } else if (strlen(first + 1) == 4) {
            snprintf(name, sizeof(name), "%.*s@%s", (int)(first - out), out, first + 1);
        } else {
            snprintf(name, sizeof(name), "%.*s_%s", (int)(first - out), out, first + 1);
        }
        snprintf(out, size, "%s", name);
    }
    return found;
}
#else
static int host_locale_name(int is_format, char *out, size_t size) {
    const char *names[] = {"LC_ALL", is_format ? "LC_CTYPE" : "LC_MESSAGES", "LANG"};
    const char *name = NULL;
    for (int i = 0; i < 3 && (!name || !*name); i++) {
        name = getenv(names[i]);
    }
    if (!name || !*name) {
        return 0;
    }
    // One that is not installed counts as `C`, as setlocale has it.
    locale_t known = newlocale(LC_ALL_MASK, "", (locale_t)0);
    if (!known) {
        return 0;
    }
    freelocale(known);
    snprintf(out, size, "%s", name);
    return 1;
}
#endif

typedef struct {
    char language[64], script[8], country[64], variant[64];
} host_locale_t;

static host_locale_t host_locale(int is_format) {
    host_locale_t parts = {"en", "", "", ""};
    char name[128];
    if (!host_locale_name(is_format, name, sizeof(name)) || strcmp(name, "C") == 0 || strcmp(name, "POSIX") == 0
        || strncmp(name, "C.", 2) == 0) {
        return parts;
    }
    static const char *const scripts[][2] = {
        {"Arab", "Arab"}, {"Cyrl", "Cyrl"}, {"Deva", "Deva"}, {"Ethi", "Ethi"}, {"Hans", "Hans"}, {"Hant", "Hant"},
        {"Latn", "Latn"}, {"Sund", "Sund"}, {"Syrc", "Syrc"}, {"Tfng", "Tfng"}, {"cyrillic", "Cyrl"},
        {"latin", "Latn"}, {"devanagari", "Deva"}, {"iqtelif", "Latn"}};
    char *modifier = strchr(name, '@');
    if (modifier) {
        *modifier++ = 0;
        for (size_t i = 0; i < sizeof(scripts) / sizeof(scripts[0]); i++) {
            if (strcmp(modifier, scripts[i][0]) == 0) {
                snprintf(parts.script, sizeof(parts.script), "%s", scripts[i][1]);
            }
        }
        if (strcmp(modifier, "euro") == 0) {
            snprintf(parts.variant, sizeof(parts.variant), "EURO");
        } else if (strcmp(modifier, "nynorsk") == 0) {
            snprintf(parts.variant, sizeof(parts.variant), "NY");
        }
    }
    name[strcspn(name, ".")] = 0;
    char *country = strchr(name, '_');
    if (country) {
        *country++ = 0;
        snprintf(parts.country, sizeof(parts.country), "%.63s", country);
    }
    snprintf(parts.language, sizeof(parts.language), "%.63s", name);
    return parts;
}

// The property of the language is that of texts, and one for formats is there
// if it differs.
static void put_host_locale(void (*put)(const char *name, const char *value)) {
    host_locale_t text = host_locale(0), format = host_locale(1);
    const struct {
        const char *name, *format_name, *text, *format;
    } rows[] = {
        {"user.language", "user.language.format", text.language, format.language},
        {"user.script", "user.script.format", text.script, format.script},
        {"user.country", "user.country.format", text.country, format.country},
        {"user.variant", "user.variant.format", text.variant, format.variant},
    };
    for (size_t i = 0; i < sizeof(rows) / sizeof(rows[0]); i++) {
        if (*rows[i].text) {
            put(rows[i].name, rows[i].text);
        }
        if (*rows[i].format && strcmp(rows[i].text, rows[i].format) != 0) {
            put(rows[i].format_name, rows[i].format);
        }
    }
}
