// The system properties: the runtime's own table until the program asks for
// its Properties object.

#include "internal/common.h"
#include <sys/utsname.h>
#include <pwd.h>
#include <limits.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif
#include "internal/object.h"
#include "internal/strings.h"
#include "internal/core.h"
#include "internal/properties.h"
#include "internal/locale.h"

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

static struct {
    const char *name;
    const char *value;
} image_properties[4];
static int image_property_count;

void spacebound_set_image_property(const char *name, const char *value) {
    if (image_property_count < 4) {
        image_properties[image_property_count].name = name;
        image_properties[image_property_count++].value = value;
    }
}

static void sysprop_put_lit(const char *key, const char *value) {
    void *k = spacebound_new_string(key, (int)strlen(key));
    void *v = spacebound_new_string(value, (int)strlen(value));
    spacebound_system_set_property(k, v);
}

// About the JDK whose classes the program has. The virtual machine is not one
// of the JDK's.
static void sysprop_put_java(void) {
    int feature = atoi(sb_java_release.version);
    char text[32];
    snprintf(text, sizeof(text), "%d", feature);
    sysprop_put_lit("java.specification.version", text);
    sysprop_put_lit("java.vm.specification.version", text);
    snprintf(text, sizeof(text), "%d.0", feature + 44);
    sysprop_put_lit("java.class.version", text);
    sysprop_put_lit("java.specification.name", "Java Platform API Specification");
    sysprop_put_lit("java.specification.vendor", "Oracle Corporation");
    sysprop_put_lit("java.vm.specification.name", "Java Virtual Machine Specification");
    sysprop_put_lit("java.vm.specification.vendor", "Oracle Corporation");
    sysprop_put_lit("java.version", sb_java_release.version);
    sysprop_put_lit("java.version.date", sb_java_release.date);
    sysprop_put_lit("java.runtime.name", "OpenJDK Runtime Environment");
    sysprop_put_lit("java.runtime.version", sb_java_release.runtime_version);
    sysprop_put_lit("java.vendor", sb_java_release.vendor);
    if (sb_java_release.vendor_version[0]) {
        sysprop_put_lit("java.vendor.version", sb_java_release.vendor_version);
    }
    sysprop_put_lit("java.vm.name", "Spacebound");
    sysprop_put_lit("java.vm.vendor", "Spacebound");
    sysprop_put_lit("java.vm.version", sb_java_release.runtime_version);
    sysprop_put_lit("java.home", "/spacebound-jdk");
    sysprop_put_lit("sun.boot.library.path", "/spacebound-jdk/lib");
    // There are no classes to look for outside the program.
    sysprop_put_lit("java.class.path", "");
}

// About the machine, the user and the process, from where a JVM takes them.
static void sysprop_put_system(void) {
    struct utsname machine;
    int known = uname(&machine) == 0;
#ifdef __APPLE__
    sysprop_put_lit("os.name", "Mac OS X");
    char release[64];
    size_t size = sizeof(release);
    sysprop_put_lit("os.version",
        sysctlbyname("kern.osproductversion", release, &size, NULL, 0) == 0 ? release : "Unknown");
#else
    sysprop_put_lit("os.name", known ? machine.sysname : "Unknown");
    sysprop_put_lit("os.version", known ? machine.release : "Unknown");
#endif
#if defined(__aarch64__)
    sysprop_put_lit("os.arch", "aarch64");
#elif defined(__APPLE__)
    sysprop_put_lit("os.arch", "x86_64");
#elif defined(__x86_64__)
    sysprop_put_lit("os.arch", "amd64");
#else
    sysprop_put_lit("os.arch", known ? machine.machine : "Unknown");
#endif
    (void)known;

    struct passwd *user = getpwuid(getuid());
    sysprop_put_lit("user.name", user && user->pw_name ? user->pw_name : "?");
    const char *home = user ? user->pw_dir : NULL;
    if (!home || strlen(home) < 2) {
        home = getenv("HOME");
    }
    sysprop_put_lit("user.home", home && home[0] ? home : "?");
    char path[PATH_MAX];
    if (getcwd(path, sizeof(path))) {
        sysprop_put_lit("user.dir", path);
    }
    const char *temporary = "/tmp";
    const char *libraries = getenv("LD_LIBRARY_PATH");
    const char *standard = "/usr/java/packages/lib:/usr/lib64:/lib64:/lib:/usr/lib";
#ifdef __APPLE__
    if (confstr(_CS_DARWIN_USER_TEMP_DIR, path, sizeof(path)) > 0) {
        temporary = path;
    }
    libraries = getenv("JAVA_LIBRARY_PATH");
    standard = "/Library/Java/Extensions:/Network/Library/Java/Extensions:/System/Library/Java/Extensions:/usr/lib/java:.";
#endif
    sysprop_put_lit("java.io.tmpdir", temporary);
    char *all = malloc((libraries ? strlen(libraries) : 0) + strlen(standard) + 2);
    if (!all) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    sprintf(all, "%s%s%s", libraries ? libraries : "", libraries && libraries[0] ? ":" : "", standard);
    sysprop_put_lit("java.library.path", all);
    free(all);
}

static void sysprop_seed(void) {
    if (sysprop_ready) {
        return;
    }
    sysprop_ready = 1;
    sysprop_put_lit("line.separator", "\n");
    sysprop_put_lit("file.separator", "/");
    sysprop_put_lit("path.separator", ":");
    sysprop_put_lit("file.encoding", "UTF-8");
    sysprop_put_lit("native.encoding", "UTF-8");
    sysprop_put_lit("sun.jnu.encoding", "UTF-8");
    sysprop_put_lit("stdout.encoding", "UTF-8");
    sysprop_put_lit("stderr.encoding", "UTF-8");
    // JDK 25 added it, and from 26 on `StaticProperty` needs it.
    if (atoi(sb_java_release.version) >= 25) {
        sysprop_put_lit("stdin.encoding", "UTF-8");
    }
    sysprop_put_lit("sun.arch.data.model", "64");
    sysprop_put_lit("sun.cpu.endian", "little");
    sysprop_put_lit("sun.io.unicode.encoding", "UnicodeLittle");
    sb_put_host_locale(sysprop_put_lit);
    sysprop_put_java();
    sysprop_put_system();
    for (int i = 0; i < image_property_count; i++) {
        sysprop_put_lit(image_properties[i].name, image_properties[i].value);
    }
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

void spacebound_system_set_properties(void *replacement) {
    if (!replacement) {
        spacebound_throw_builtin("java/lang/NullPointerException", "null properties");
        return;
    }
    properties = replacement;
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

// The strings that only the properties hold.
void sb_sysprop_roots(void (*mark)(uintptr_t)) {
    for (int i = 0; i < sysprop_count; i++) {
        mark((uintptr_t)sysprop_entries[i].key);
        mark((uintptr_t)sysprop_entries[i].value);
    }
    mark((uintptr_t)properties);
}
