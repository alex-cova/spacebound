// The natives of macOS KeychainStore: there is no keychain backend, so the
// keystore sees an empty keychain.

#include "internal/common.h"

void *spacebound_keychain_encoded_key(void *store, long long ref, void *password) {
    (void)store;
    (void)ref;
    (void)password;
    return NULL;
}

long long spacebound_keychain_add_item(
    void *store, void *label, int is_certificate, void *data, void *password) {
    (void)store;
    (void)label;
    (void)is_certificate;
    (void)data;
    (void)password;
    return -1;
}

int spacebound_keychain_remove_item(void *store, long long ref) {
    (void)store;
    (void)ref;
    return -1;
}

void spacebound_keychain_release_item(void *store, long long ref) {
    (void)store;
    (void)ref;
}

void spacebound_keychain_scan(void *store) {
    (void)store;
}
