// Who the user of the process is, for jdk.security.auth.

#include "internal/object.h"
#include <pwd.h>

void *spacebound_user_name(void) {
    struct passwd entry, *found = NULL;
    char text[4096];
    getpwuid_r(getuid(), &entry, text, sizeof(text), &found);
    return found ? spacebound_new_string(found->pw_name, (int)strlen(found->pw_name)) : NULL;
}

// The user, the group, and all groups.
void *spacebound_user_ids(void) {
    int count = getgroups(0, NULL);
    gid_t groups[count > 0 ? count : 1];
    count = count > 0 ? getgroups(count, groups) : 0;
    if (count < 0) {
        count = 0;
    }
    void *made = spacebound_new_primitive_array('J', 2 + count);
    if (made) {
        int64_t *ids = (int64_t *)ARRAY_DATA(made);
        ids[0] = getuid();
        ids[1] = getgid();
        for (int i = 0; i < count; i++) {
            ids[2 + i] = groups[i];
        }
    }
    return made;
}
