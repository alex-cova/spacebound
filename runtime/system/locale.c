// The locale of the user, and the JDK's texts for each language.

#include "internal/common.h"
#include "internal/object.h"
#include "internal/strings.h"
#include "internal/core.h"
#include "internal/gc.h"
#include <locale.h>
#include "internal/locale.h"
#include "internal/inflate.h"
#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#endif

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
void *sb_locale_part(void *locale, int part) {
    if (jdk_locale.cls && *(spacebound_class_t **)locale == jdk_locale.cls) {
        char *base = *(char **)((char *)locale + jdk_locale.base);
        return *(void **)(base + jdk_locale.parts[part]);
    }
    return ((void **)((uint8_t *)locale + 8))[part];
}

// NULL for a locale of the runtime, which has none.
static void *locale_script(void *locale) {
    return *(spacebound_class_t **)locale == jdk_locale.cls ? sb_locale_part(locale, 3) : NULL;
}

// Such as "u-nu-latn", or NULL.
static void *locale_extensions(void *locale) {
    if (!jdk_locale.extensions || !jdk_locale.extension_text || *(spacebound_class_t **)locale != jdk_locale.cls) {
        return NULL;
    }
    char *extensions = *(char **)((char *)locale + jdk_locale.extensions);
    return extensions ? *(void **)(extensions + jdk_locale.extension_text) : NULL;
}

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
void sb_put_host_locale(void (*put)(const char *name, const char *value)) {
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

// HostLocaleProviderAdapterImpl natives, matching the JDK's macOS Core
// Foundation implementation (src/java.base/macosx/native/libjava/
// HostLocaleProviderAdapter_md.c). The functions are loaded from
// CoreFoundation with dlopen, like the host locale properties.
#ifndef SPACEBOUND_HOST_LOCALE_ADAPTER_H
#define SPACEBOUND_HOST_LOCALE_ADAPTER_H

#ifdef __APPLE__

static void *hla_library(void) {
    static void *library;
    if (!library) {
        library = dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", RTLD_LAZY);
    }
    return library;
}

static void *hla_sym(const char *name) {
    void *library = hla_library();
    return library ? dlsym(library, name) : NULL;
}

static CFStringRef hla_constant(const char *name) {
    void *address = hla_sym(name);
    return address ? *(CFStringRef *)address : NULL;
}

static const char *hla_cstr(void *string, char *buf, size_t capacity) {
    if (!string) {
        return NULL;
    }
    string_t *s = string;
    if (sb_string_utf8_length(s) < 0 || (size_t)sb_string_utf8_length(s) + 1 > capacity) {
        return NULL;
    }
    memcpy(buf, sb_string_utf8(s), (size_t)sb_string_utf8_length(s));
    buf[sb_string_utf8_length(s)] = '\0';
    return buf;
}

static void *hla_cf_string(CFStringRef text) {
    if (!text) {
        return NULL;
    }
    __typeof__(&CFStringGetCString) get = (__typeof__(&CFStringGetCString))hla_sym("CFStringGetCString");
    if (!get) {
        return NULL;
    }
    char buf[1024];
    if (!get(text, buf, (CFIndex)sizeof(buf), kCFStringEncodingUTF8)) {
        return NULL;
    }
    return spacebound_new_string(buf, (int)strlen(buf));
}

static int hla_array_length(void *array) {
    return array ? ((array_header_t *)array)->length : 0;
}

static void hla_array_set(void *array, int index, void *value) {
    if (!array || index < 0 || index >= hla_array_length(array)) {
        return;
    }
    void **slot = (void **)((uint8_t *)array + sizeof(array_header_t)) + index;
    *slot = value;
    sb_gc_touch(slot);
}

static void *hla_string_array_from_cf(CFArrayRef cfarray, int source_start, int count, int capacity) {
    __typeof__(&CFArrayGetCount) get_count = (__typeof__(&CFArrayGetCount))hla_sym("CFArrayGetCount");
    __typeof__(&CFArrayGetValueAtIndex) get_at =
        (__typeof__(&CFArrayGetValueAtIndex))hla_sym("CFArrayGetValueAtIndex");
    if (!cfarray || !get_count || !get_at) {
        return NULL;
    }
    int available = (int)get_count(cfarray);
    int total = capacity > 0 ? capacity : available - source_start;
    if (total < 0) {
        total = 0;
    }
    void *array = spacebound_new_objarray(&spacebound_String_class, total);
    if (spacebound_pending) {
        return NULL;
    }
    for (int i = 0; i < count && source_start + i < available; i++) {
        CFStringRef value = (CFStringRef)get_at(cfarray, (CFIndex)(source_start + i));
        void *text = hla_cf_string(value);
        if (text) {
            hla_array_set(array, i, text);
        }
    }
    return array;
}

static int hla_copy_cf_array(CFArrayRef cfarray, void *target, int source_start, int target_start, int count) {
    __typeof__(&CFArrayGetCount) get_count = (__typeof__(&CFArrayGetCount))hla_sym("CFArrayGetCount");
    __typeof__(&CFArrayGetValueAtIndex) get_at =
        (__typeof__(&CFArrayGetValueAtIndex))hla_sym("CFArrayGetValueAtIndex");
    if (!cfarray || !get_count || !get_at) {
        return 0;
    }
    int available = (int)get_count(cfarray);
    if (count > available - source_start) {
        count = available - source_start;
    }
    for (int i = 0; i < count; i++) {
        CFStringRef value = (CFStringRef)get_at(cfarray, (CFIndex)(source_start + i));
        void *text = hla_cf_string(value);
        if (!text) {
            break;
        }
        hla_array_set(target, target_start + i, text);
    }
    return count;
}

static CFDateFormatterStyle hla_date_style(int style) {
    switch (style) {
        case 0: return kCFDateFormatterFullStyle;
        case 1: return kCFDateFormatterLongStyle;
        case 2: return kCFDateFormatterMediumStyle;
        case 3: return kCFDateFormatterShortStyle;
        default: return kCFDateFormatterNoStyle;
    }
}

static CFNumberFormatterStyle hla_number_style(int style) {
    switch (style) {
        case 1: return kCFNumberFormatterCurrencyStyle;
        case 2: return kCFNumberFormatterPercentStyle;
        case 0:
        case 3: return kCFNumberFormatterDecimalStyle;
        default: return kCFNumberFormatterNoStyle;
    }
}

static void *hla_number_symbol(void *fallback, const char *symbol_name) {
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFNumberFormatterCreate) create =
        (__typeof__(&CFNumberFormatterCreate))hla_sym("CFNumberFormatterCreate");
    __typeof__(&CFNumberFormatterCopyProperty) copy_property =
        (__typeof__(&CFNumberFormatterCopyProperty))hla_sym("CFNumberFormatterCopyProperty");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !create || !copy_property || !release) {
        return fallback;
    }
    CFStringRef key = hla_constant(symbol_name);
    if (!key) {
        return fallback;
    }
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return fallback;
    }
    CFNumberFormatterRef formatter = create(NULL, locale, kCFNumberFormatterNoStyle);
    void *result = fallback;
    if (formatter) {
        CFStringRef value = copy_property(formatter, key);
        if (value) {
            void *text = hla_cf_string(value);
            if (text) {
                result = text;
            }
            release(value);
        }
        release(formatter);
    }
    release(locale);
    return result;
}

static int hla_number_symbol_char(int fallback, const char *symbol_name) {
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFNumberFormatterCreate) create =
        (__typeof__(&CFNumberFormatterCreate))hla_sym("CFNumberFormatterCreate");
    __typeof__(&CFNumberFormatterCopyProperty) copy_property =
        (__typeof__(&CFNumberFormatterCopyProperty))hla_sym("CFNumberFormatterCopyProperty");
    __typeof__(&CFStringGetLength) get_length =
        (__typeof__(&CFStringGetLength))hla_sym("CFStringGetLength");
    __typeof__(&CFStringGetCharacterAtIndex) get_char =
        (__typeof__(&CFStringGetCharacterAtIndex))hla_sym("CFStringGetCharacterAtIndex");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !create || !copy_property || !get_length || !get_char || !release) {
        return fallback;
    }
    CFStringRef key = hla_constant(symbol_name);
    if (!key) {
        return fallback;
    }
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return fallback;
    }
    CFNumberFormatterRef formatter = create(NULL, locale, kCFNumberFormatterNoStyle);
    int result = fallback;
    if (formatter) {
        CFStringRef value = copy_property(formatter, key);
        if (value) {
            if (get_length(value) > 0) {
                result = (int)get_char(value, 0);
            }
            release(value);
        }
        release(formatter);
    }
    release(locale);
    return result;
}

static void *hla_ampm(int style, void *existing) {
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFDateFormatterCreate) create =
        (__typeof__(&CFDateFormatterCreate))hla_sym("CFDateFormatterCreate");
    __typeof__(&CFDateFormatterCopyProperty) copy_property =
        (__typeof__(&CFDateFormatterCopyProperty))hla_sym("CFDateFormatterCopyProperty");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    void *result = existing ? existing : spacebound_new_objarray(&spacebound_String_class, 2);
    if (!copy_current || !create || !copy_property || !release) {
        return result;
    }
    CFStringRef am_key = hla_constant("kCFDateFormatterAMSymbol");
    CFStringRef pm_key = hla_constant("kCFDateFormatterPMSymbol");
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return result;
    }
    CFDateFormatterRef formatter = create(NULL, locale, hla_date_style(style), hla_date_style(style));
    if (formatter) {
        if (am_key) {
            CFStringRef am = copy_property(formatter, am_key);
            if (am) {
                void *text = hla_cf_string(am);
                if (text) {
                    hla_array_set(result, 0, text);
                }
                release(am);
            }
        }
        if (pm_key) {
            CFStringRef pm = copy_property(formatter, pm_key);
            if (pm) {
                void *text = hla_cf_string(pm);
                if (text) {
                    hla_array_set(result, 1, text);
                }
                release(pm);
            }
        }
        release(formatter);
    }
    release(locale);
    return result;
}

static void *hla_months(int style, void *existing, const char *property_name) {
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFDateFormatterCreate) create =
        (__typeof__(&CFDateFormatterCreate))hla_sym("CFDateFormatterCreate");
    __typeof__(&CFDateFormatterCopyProperty) copy_property =
        (__typeof__(&CFDateFormatterCopyProperty))hla_sym("CFDateFormatterCopyProperty");
    __typeof__(&CFArrayGetCount) get_count = (__typeof__(&CFArrayGetCount))hla_sym("CFArrayGetCount");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !create || !copy_property || !get_count || !release) {
        return existing;
    }
    CFStringRef key = hla_constant(property_name);
    if (!key) {
        return existing;
    }
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return existing;
    }
    CFDateFormatterRef formatter = create(NULL, locale, hla_date_style(style), hla_date_style(style));
    void *result = existing;
    if (formatter) {
        CFArrayRef values = copy_property(formatter, key);
        if (values) {
            if (!result) {
                result = hla_string_array_from_cf(values, 0, (int)get_count(values), 0);
            } else {
                hla_copy_cf_array(values, result, 0, 0, (int)get_count(values));
            }
            release(values);
        }
        release(formatter);
    }
    release(locale);
    return result;
}

static void *hla_weekdays(int style, void *existing, const char *property_name) {
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFDateFormatterCreate) create =
        (__typeof__(&CFDateFormatterCreate))hla_sym("CFDateFormatterCreate");
    __typeof__(&CFDateFormatterCopyProperty) copy_property =
        (__typeof__(&CFDateFormatterCopyProperty))hla_sym("CFDateFormatterCopyProperty");
    __typeof__(&CFArrayGetCount) get_count = (__typeof__(&CFArrayGetCount))hla_sym("CFArrayGetCount");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !create || !copy_property || !get_count || !release) {
        return existing;
    }
    CFStringRef key = hla_constant(property_name);
    if (!key) {
        return existing;
    }
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return existing;
    }
    CFDateFormatterRef formatter = create(NULL, locale, hla_date_style(style), hla_date_style(style));
    void *result = existing;
    if (formatter) {
        CFArrayRef values = copy_property(formatter, key);
        if (values) {
            int count = (int)get_count(values);
            if (!result) {
                result = spacebound_new_objarray(&spacebound_String_class, count + 1);
            }
            if (result) {
                hla_copy_cf_array(values, result, 0, 1, count);
            }
            release(values);
        }
        release(formatter);
    }
    release(locale);
    return result;
}

static void *hla_eras(int style, void *existing) {
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFDateFormatterCreate) create =
        (__typeof__(&CFDateFormatterCreate))hla_sym("CFDateFormatterCreate");
    __typeof__(&CFDateFormatterCopyProperty) copy_property =
        (__typeof__(&CFDateFormatterCopyProperty))hla_sym("CFDateFormatterCopyProperty");
    __typeof__(&CFArrayGetCount) get_count = (__typeof__(&CFArrayGetCount))hla_sym("CFArrayGetCount");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !create || !copy_property || !get_count || !release) {
        return existing;
    }
    CFStringRef key = hla_constant("kCFDateFormatterEraSymbols");
    if (!key) {
        return existing;
    }
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return existing;
    }
    CFDateFormatterRef formatter = create(NULL, locale, hla_date_style(style), hla_date_style(style));
    void *result = existing;
    if (formatter) {
        CFArrayRef values = copy_property(formatter, key);
        if (values) {
            int count = (int)get_count(values);
            if (!result) {
                result = spacebound_new_objarray(&spacebound_String_class, count);
            }
            if (result) {
                hla_copy_cf_array(values, result, 0, 0, count);
            }
            release(values);
        }
        release(formatter);
    }
    release(locale);
    return result;
}

void *spacebound_host_locale_get_default(int cat) {
    (void)cat;
    host_locale_t parts = host_locale(0);
    char text[256];
    int n = snprintf(text, sizeof(text), "%s", parts.language);
    if (parts.country[0]) {
        n += snprintf(text + n, sizeof(text) - (size_t)n, "_%s", parts.country);
    }
    if (parts.script[0]) {
        n += snprintf(text + n, sizeof(text) - (size_t)n, "@%s", parts.script);
    }
    return spacebound_new_string(text, n);
}

void *spacebound_host_locale_get_calendar_id(void *langtag) {
    (void)langtag;
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFLocaleGetValue) get_value =
        (__typeof__(&CFLocaleGetValue))hla_sym("CFLocaleGetValue");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !get_value || !release) {
        return LITERAL("gregorian");
    }
    CFStringRef key = hla_constant("kCFLocaleCalendarIdentifier");
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return LITERAL("gregorian");
    }
    void *result = key ? hla_cf_string((CFStringRef)get_value(locale, key)) : NULL;
    release(locale);
    return result ? result : LITERAL("gregorian");
}

void *spacebound_host_locale_get_date_time_pattern(int date_style, int time_style, void *langtag) {
    (void)langtag;
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFDateFormatterCreate) create =
        (__typeof__(&CFDateFormatterCreate))hla_sym("CFDateFormatterCreate");
    __typeof__(&CFDateFormatterGetFormat) get_format =
        (__typeof__(&CFDateFormatterGetFormat))hla_sym("CFDateFormatterGetFormat");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !create || !get_format || !release) {
        return NULL;
    }
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return NULL;
    }
    CFDateFormatterRef formatter =
        create(NULL, locale, hla_date_style(date_style), hla_date_style(time_style));
    void *result = formatter ? hla_cf_string(get_format(formatter)) : NULL;
    if (formatter) {
        release(formatter);
    }
    release(locale);
    return result;
}

void *spacebound_host_locale_get_number_pattern(int style, void *langtag) {
    (void)langtag;
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFNumberFormatterCreate) create =
        (__typeof__(&CFNumberFormatterCreate))hla_sym("CFNumberFormatterCreate");
    __typeof__(&CFNumberFormatterGetFormat) get_format =
        (__typeof__(&CFNumberFormatterGetFormat))hla_sym("CFNumberFormatterGetFormat");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !create || !get_format || !release) {
        return NULL;
    }
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return NULL;
    }
    CFNumberFormatterRef formatter = create(NULL, locale, hla_number_style(style));
    void *result = formatter ? hla_cf_string(get_format(formatter)) : NULL;
    if (formatter) {
        release(formatter);
    }
    release(locale);
    return result;
}

void *spacebound_host_locale_get_am_pm(void *langtag, void *existing) {
    (void)langtag;
    return hla_ampm(0, existing);
}

void *spacebound_host_locale_get_eras(void *langtag, void *existing) {
    (void)langtag;
    return hla_eras(0, existing);
}

void *spacebound_host_locale_get_months(void *langtag, void *existing) {
    (void)langtag;
    return hla_months(0, existing, "kCFDateFormatterMonthSymbols");
}

void *spacebound_host_locale_get_short_months(void *langtag, void *existing) {
    (void)langtag;
    return hla_months(0, existing, "kCFDateFormatterShortMonthSymbols");
}

void *spacebound_host_locale_get_weekdays(void *langtag, void *existing) {
    (void)langtag;
    return hla_weekdays(0, existing, "kCFDateFormatterWeekdaySymbols");
}

void *spacebound_host_locale_get_short_weekdays(void *langtag, void *existing) {
    (void)langtag;
    return hla_weekdays(0, existing, "kCFDateFormatterShortWeekdaySymbols");
}

void *spacebound_host_locale_get_currency_symbol(void *langtag, void *fallback) {
    (void)langtag;
    return hla_number_symbol(fallback, "kCFNumberFormatterCurrencySymbol");
}

int spacebound_host_locale_get_decimal_separator(void *langtag, int fallback) {
    (void)langtag;
    return hla_number_symbol_char(fallback, "kCFNumberFormatterDecimalSeparator");
}

int spacebound_host_locale_get_grouping_separator(void *langtag, int fallback) {
    (void)langtag;
    return hla_number_symbol_char(fallback, "kCFNumberFormatterGroupingSeparator");
}

void *spacebound_host_locale_get_infinity(void *langtag, void *fallback) {
    (void)langtag;
    return hla_number_symbol(fallback, "kCFNumberFormatterInfinitySymbol");
}

void *spacebound_host_locale_get_international_currency_symbol(void *langtag, void *fallback) {
    (void)langtag;
    return hla_number_symbol(fallback, "kCFNumberFormatterInternationalCurrencySymbol");
}

int spacebound_host_locale_get_minus_sign(void *langtag, int fallback) {
    (void)langtag;
    return hla_number_symbol_char(fallback, "kCFNumberFormatterMinusSign");
}

int spacebound_host_locale_get_monetary_decimal_separator(void *langtag, int fallback) {
    (void)langtag;
    return hla_number_symbol_char(fallback, "kCFNumberFormatterCurrencyDecimalSeparator");
}

void *spacebound_host_locale_get_nan(void *langtag, void *fallback) {
    (void)langtag;
    return hla_number_symbol(fallback, "kCFNumberFormatterNaNSymbol");
}

int spacebound_host_locale_get_percent(void *langtag, int fallback) {
    (void)langtag;
    return hla_number_symbol_char(fallback, "kCFNumberFormatterPercentSymbol");
}

int spacebound_host_locale_get_per_mill(void *langtag, int fallback) {
    (void)langtag;
    return hla_number_symbol_char(fallback, "kCFNumberFormatterPerMillSymbol");
}

int spacebound_host_locale_get_zero_digit(void *langtag, int fallback) {
    (void)langtag;
    __typeof__(&CFLocaleCopyCurrent) copy_current =
        (__typeof__(&CFLocaleCopyCurrent))hla_sym("CFLocaleCopyCurrent");
    __typeof__(&CFNumberFormatterCreate) create =
        (__typeof__(&CFNumberFormatterCreate))hla_sym("CFNumberFormatterCreate");
    __typeof__(&CFNumberFormatterCreateStringWithValue) create_value =
        (__typeof__(&CFNumberFormatterCreateStringWithValue))hla_sym("CFNumberFormatterCreateStringWithValue");
    __typeof__(&CFStringGetLength) get_length =
        (__typeof__(&CFStringGetLength))hla_sym("CFStringGetLength");
    __typeof__(&CFStringGetCharacterAtIndex) get_char =
        (__typeof__(&CFStringGetCharacterAtIndex))hla_sym("CFStringGetCharacterAtIndex");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !create || !create_value || !get_length || !get_char || !release) {
        return fallback;
    }
    CFLocaleRef locale = copy_current();
    if (!locale) {
        return fallback;
    }
    CFNumberFormatterRef formatter = create(NULL, locale, kCFNumberFormatterNoStyle);
    int result = fallback;
    if (formatter) {
        int zero = 0;
        CFStringRef text = create_value(NULL, formatter, kCFNumberIntType, &zero);
        if (text) {
            if (get_length(text) > 0) {
                result = (int)get_char(text, 0);
            }
            release(text);
        }
        release(formatter);
    }
    release(locale);
    return result;
}

void *spacebound_host_locale_get_exponent_separator(void *langtag, void *fallback) {
    (void)langtag;
    return hla_number_symbol(fallback, "kCFNumberFormatterExponentSymbol");
}

int spacebound_host_locale_get_calendar_int(void *langtag, int type) {
    (void)langtag;
    __typeof__(&CFCalendarCopyCurrent) copy_current =
        (__typeof__(&CFCalendarCopyCurrent))hla_sym("CFCalendarCopyCurrent");
    __typeof__(&CFCalendarGetFirstWeekday) first_weekday =
        (__typeof__(&CFCalendarGetFirstWeekday))hla_sym("CFCalendarGetFirstWeekday");
    __typeof__(&CFCalendarGetMinimumDaysInFirstWeek) minimal_days =
        (__typeof__(&CFCalendarGetMinimumDaysInFirstWeek))hla_sym("CFCalendarGetMinimumDaysInFirstWeek");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!copy_current || !first_weekday || !minimal_days || !release) {
        return 0;
    }
    CFCalendarRef calendar = copy_current();
    if (!calendar) {
        return 0;
    }
    int result = 0;
    if (type == 0) {
        result = (int)first_weekday(calendar);
    } else if (type == 1) {
        result = (int)minimal_days(calendar);
    }
    release(calendar);
    return result;
}

void *spacebound_host_locale_get_calendar_display_strings(void *langtag, int field, int style) {
    (void)langtag;
    if (field == 0) {
        return hla_eras(style, NULL);
    }
    if (field == 7) {
        return hla_weekdays(style, NULL, "kCFDateFormatterWeekdaySymbols");
    }
    if (field == 9) {
        return hla_ampm(style, NULL);
    }
    return NULL;
}

void *spacebound_host_locale_get_display_string(void *langtag, int type, void *value) {
    char lang_buf[128];
    char value_buf[256];
    const char *lang = hla_cstr(langtag, lang_buf, sizeof(lang_buf));
    const char *text = hla_cstr(value, value_buf, sizeof(value_buf));
    if (!lang || !text) {
        return NULL;
    }
    __typeof__(&CFStringCreateWithCString) make_string =
        (__typeof__(&CFStringCreateWithCString))hla_sym("CFStringCreateWithCString");
    __typeof__(&CFLocaleCreate) make_locale =
        (__typeof__(&CFLocaleCreate))hla_sym("CFLocaleCreate");
    __typeof__(&CFLocaleCopyDisplayNameForPropertyValue) display_name =
        (__typeof__(&CFLocaleCopyDisplayNameForPropertyValue))hla_sym("CFLocaleCopyDisplayNameForPropertyValue");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!make_string || !make_locale || !display_name || !release) {
        return NULL;
    }
    const char *key_name = NULL;
    switch (type) {
        case 0: key_name = "kCFLocaleLanguageCode"; break;
        case 1: key_name = "kCFLocaleScriptCode"; break;
        case 2: key_name = "kCFLocaleCountryCode"; break;
        case 3: key_name = "kCFLocaleVariantCode"; break;
        case 4: key_name = "kCFLocaleCurrencyCode"; break;
        case 5: key_name = "kCFLocaleCurrencySymbol"; break;
        default: return NULL;
    }
    CFStringRef key = hla_constant(key_name);
    if (!key) {
        return NULL;
    }
    CFStringRef cf_lang = make_string(NULL, lang, kCFStringEncodingUTF8);
    if (!cf_lang) {
        return NULL;
    }
    CFLocaleRef locale = make_locale(NULL, cf_lang);
    release(cf_lang);
    if (!locale) {
        return NULL;
    }
    CFStringRef cf_value = make_string(NULL, text, kCFStringEncodingUTF8);
    void *result = NULL;
    if (cf_value) {
        CFStringRef shown = display_name(locale, key, cf_value);
        if (shown) {
            __typeof__(&CFStringGetCString) get_cstring =
                (__typeof__(&CFStringGetCString))hla_sym("CFStringGetCString");
            if (get_cstring) {
                char buf[1024];
                if (get_cstring(shown, buf, (CFIndex)sizeof(buf), kCFStringEncodingUTF8)) {
                    result = spacebound_new_string(buf, (int)strlen(buf));
                }
            }
            release(shown);
        }
        release(cf_value);
    }
    release(locale);
    return result;
}

void *spacebound_host_locale_get_time_zone_display_string(void *langtag, int type, void *tzid) {
    char lang_buf[128];
    char id_buf[256];
    const char *lang = hla_cstr(langtag, lang_buf, sizeof(lang_buf));
    const char *id = hla_cstr(tzid, id_buf, sizeof(id_buf));
    if (!lang || !id) {
        return NULL;
    }
    __typeof__(&CFStringCreateWithCString) make_string =
        (__typeof__(&CFStringCreateWithCString))hla_sym("CFStringCreateWithCString");
    __typeof__(&CFLocaleCreate) make_locale =
        (__typeof__(&CFLocaleCreate))hla_sym("CFLocaleCreate");
    __typeof__(&CFTimeZoneCreateWithName) make_zone =
        (__typeof__(&CFTimeZoneCreateWithName))hla_sym("CFTimeZoneCreateWithName");
    __typeof__(&CFTimeZoneCopyLocalizedName) zone_name =
        (__typeof__(&CFTimeZoneCopyLocalizedName))hla_sym("CFTimeZoneCopyLocalizedName");
    __typeof__(&CFStringGetCString) get_cstring =
        (__typeof__(&CFStringGetCString))hla_sym("CFStringGetCString");
    __typeof__(&CFRelease) release = (__typeof__(&CFRelease))hla_sym("CFRelease");
    if (!make_string || !make_locale || !make_zone || !zone_name || !get_cstring || !release) {
        return NULL;
    }
    CFStringRef cf_lang = make_string(NULL, lang, kCFStringEncodingUTF8);
    if (!cf_lang) {
        return NULL;
    }
    CFLocaleRef locale = make_locale(NULL, cf_lang);
    release(cf_lang);
    if (!locale) {
        return NULL;
    }
    CFStringRef cf_id = make_string(NULL, id, kCFStringEncodingUTF8);
    void *result = NULL;
    if (cf_id) {
        CFTimeZoneRef zone = make_zone(NULL, cf_id, false);
        if (zone) {
            CFTimeZoneNameStyle style;
            switch (type) {
                case 0: style = kCFTimeZoneNameStyleShortStandard; break;
                case 1: style = kCFTimeZoneNameStyleShortDaylightSaving; break;
                case 2: style = kCFTimeZoneNameStyleStandard; break;
                case 3: style = kCFTimeZoneNameStyleDaylightSaving; break;
                default: style = (CFTimeZoneNameStyle)-1; break;
            }
            if ((int)style >= 0) {
                CFStringRef shown = zone_name(zone, style, locale);
                if (shown) {
                    char buf[1024];
                    if (get_cstring(shown, buf, (CFIndex)sizeof(buf), kCFStringEncodingUTF8)) {
                        result = spacebound_new_string(buf, (int)strlen(buf));
                    }
                    release(shown);
                }
            }
            release(zone);
        }
        release(cf_id);
    }
    release(locale);
    return result;
}

#else

void *spacebound_host_locale_get_default(int cat) { (void)cat; return LITERAL("en_US"); }
void *spacebound_host_locale_get_calendar_id(void *langtag) {
    (void)langtag;
    return LITERAL("gregorian");
}
void *spacebound_host_locale_get_date_time_pattern(int date_style, int time_style, void *langtag) {
    (void)date_style; (void)time_style; (void)langtag; return NULL;
}
void *spacebound_host_locale_get_number_pattern(int style, void *langtag) {
    (void)style; (void)langtag; return NULL;
}
void *spacebound_host_locale_get_am_pm(void *langtag, void *existing) { (void)langtag; return existing; }
void *spacebound_host_locale_get_eras(void *langtag, void *existing) { (void)langtag; return existing; }
void *spacebound_host_locale_get_months(void *langtag, void *existing) { (void)langtag; return existing; }
void *spacebound_host_locale_get_short_months(void *langtag, void *existing) { (void)langtag; return existing; }
void *spacebound_host_locale_get_weekdays(void *langtag, void *existing) { (void)langtag; return existing; }
void *spacebound_host_locale_get_short_weekdays(void *langtag, void *existing) { (void)langtag; return existing; }
void *spacebound_host_locale_get_currency_symbol(void *langtag, void *fallback) { (void)langtag; return fallback; }
int spacebound_host_locale_get_decimal_separator(void *langtag, int fallback) { (void)langtag; return fallback; }
int spacebound_host_locale_get_grouping_separator(void *langtag, int fallback) { (void)langtag; return fallback; }
void *spacebound_host_locale_get_infinity(void *langtag, void *fallback) { (void)langtag; return fallback; }
void *spacebound_host_locale_get_international_currency_symbol(void *langtag, void *fallback) { (void)langtag; return fallback; }
int spacebound_host_locale_get_minus_sign(void *langtag, int fallback) { (void)langtag; return fallback; }
int spacebound_host_locale_get_monetary_decimal_separator(void *langtag, int fallback) { (void)langtag; return fallback; }
void *spacebound_host_locale_get_nan(void *langtag, void *fallback) { (void)langtag; return fallback; }
int spacebound_host_locale_get_percent(void *langtag, int fallback) { (void)langtag; return fallback; }
int spacebound_host_locale_get_per_mill(void *langtag, int fallback) { (void)langtag; return fallback; }
int spacebound_host_locale_get_zero_digit(void *langtag, int fallback) { (void)langtag; return fallback; }
void *spacebound_host_locale_get_exponent_separator(void *langtag, void *fallback) { (void)langtag; return fallback; }
int spacebound_host_locale_get_calendar_int(void *langtag, int type) { (void)langtag; (void)type; return 0; }
void *spacebound_host_locale_get_calendar_display_strings(void *langtag, int field, int style) {
    (void)langtag; (void)field; (void)style; return NULL;
}
void *spacebound_host_locale_get_display_string(void *langtag, int type, void *value) {
    (void)langtag; (void)type; (void)value; return NULL;
}
void *spacebound_host_locale_get_time_zone_display_string(void *langtag, int type, void *tzid) {
    (void)langtag; (void)type; (void)tzid; return NULL;
}

#endif

#endif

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
    string_t *all[] = {sb_locale_part(locale, 0), locale_script(locale), sb_locale_part(locale, 1), sb_locale_part(locale, 2)};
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
