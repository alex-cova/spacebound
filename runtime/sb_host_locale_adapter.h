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
