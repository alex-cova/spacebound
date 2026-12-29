// The native methods of sun.security.ssl.SystemTLS: connections of clients
// over the TLS library of the system. That is OpenSSL on Linux and Secure
// Transport on macOS. Both are opened at the first connection, so a program
// that makes none does not need them.
//
// The library never sees the network. Java code moves the bytes; see
// runtime/java/sun/security/ssl/SSLSocketImpl.java, which also makes sure that
// one thread at a time uses a connection.

#include <dlfcn.h>

#define TLS_DONE 0
#define TLS_NEEDS_INPUT (-1)
#define TLS_CLOSED (-2)
#define TLS_FAILED (-3)

// The kinds of a failure, as in SystemTLS.
enum { TLS_EXPIRED = 1, TLS_UNTRUSTED, TLS_CERTIFICATE, TLS_ALERT, TLS_NOT_TLS, TLS_OTHER };

typedef struct {
    int kind;
    int detail;
    char text[256];
    // Whether the peer has sent anything, and it was not a TLS record.
    char has_input;
    char is_foreign;
} tls_failure_t;

static void tls_fail(tls_failure_t *failure, int kind, int detail, const char *text) {
    if (failure->kind) {
        return;
    }
    failure->kind = kind;
    failure->detail = detail;
    snprintf(failure->text, sizeof(failure->text), "%s", text ? text : "TLS error");
}

// All records of a peer start with their type, 20 to 23.
static void tls_check_input(tls_failure_t *failure, const unsigned char *bytes, int length) {
    if (length > 0 && !failure->has_input) {
        failure->has_input = 1;
        failure->is_foreign = bytes[0] < 20 || bytes[0] > 23;
    }
}

static void *tls_byte_array(const unsigned char *bytes, int length) {
    void *array = spacebound_new_primitive_array('B', length);
    for (int i = 0; i < length; i++) {
        ((int8_t *)ARRAY_DATA(array))[i] = (signed char)bytes[i];
    }
    return array;
}

#ifdef __APPLE__

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// Only the types are used, so the program does not link the frameworks.
#define TLS_FUNCTIONS(X)                                                                                             \
    X(SSLCreateContext) X(SSLSetIOFuncs) X(SSLSetConnection) X(SSLSetPeerDomainName) X(SSLSetSessionOption)          \
    X(SSLSetProtocolVersionMin) X(SSLSetProtocolVersionMax) X(SSLSetEnabledCiphers) X(SSLHandshake) X(SSLRead)       \
    X(SSLWrite) X(SSLClose) X(SSLGetBufferedReadSize) X(SSLGetNegotiatedCipher) X(SSLCopyPeerTrust)                  \
    X(SecPolicyCreateSSL) X(SecTrustSetPolicies) X(SecTrustEvaluateWithError) X(SecTrustCopyCertificateChain)        \
    X(SecTrustSetAnchorCertificates) X(SecTrustSetAnchorCertificatesOnly) X(SecCertificateCreateWithData)            \
    X(SecCertificateCopyData) X(CFRelease) X(CFDataCreate) X(CFDataGetLength) X(CFDataGetBytePtr) X(CFErrorGetCode)  \
    X(CFErrorCopyDescription) X(CFStringGetCString) X(CFArrayGetCount) X(CFArrayGetValueAtIndex)                     \
    X(CFArrayCreateMutable) X(CFArrayAppendValue) X(SSLSetALPNProtocols) X(SSLCopyALPNProtocols)                      \
    X(CFStringCreateWithBytes)

static struct {
#define TLS_DECLARE(name) __typeof__(&name) name;
    TLS_FUNCTIONS(TLS_DECLARE)
#undef TLS_DECLARE
    const CFArrayCallBacks *array_callbacks;
    // The certificates of the file that SSL_CERT_FILE names, or NULL.
    CFMutableArrayRef anchors;
} tls_library;

typedef struct {
    unsigned char *data;
    size_t start;
    size_t end;
    size_t capacity;
} tls_buffer_t;

typedef struct {
    tls_failure_t failure;
    SSLContextRef context;
    SecTrustRef trust;
    tls_buffer_t in;
    tls_buffer_t out;
    char checks_trust;
} tls_t;

static void tls_append(tls_buffer_t *buffer, const void *bytes, size_t length) {
    if (buffer->start == buffer->end) {
        buffer->start = buffer->end = 0;
    }
    if (buffer->end + length > buffer->capacity) {
        size_t used = buffer->end - buffer->start;
        if (buffer->start > 0) {
            memmove(buffer->data, buffer->data + buffer->start, used);
            buffer->start = 0;
            buffer->end = used;
        }
        if (used + length > buffer->capacity) {
            buffer->capacity = (used + length) * 2;
            buffer->data = realloc(buffer->data, buffer->capacity);
        }
    }
    memcpy(buffer->data + buffer->end, bytes, length);
    buffer->end += length;
}

static size_t tls_take(tls_buffer_t *buffer, void *bytes, size_t length) {
    size_t used = buffer->end - buffer->start;
    size_t count = length < used ? length : used;
    if (count > 0) {
        memcpy(bytes, buffer->data + buffer->start, count);
        buffer->start += count;
    }
    return count;
}

static OSStatus tls_library_reads(SSLConnectionRef connection, void *bytes, size_t *length) {
    size_t wanted = *length;
    *length = tls_take(&((tls_t *)connection)->in, bytes, wanted);
    return *length < wanted ? errSSLWouldBlock : errSecSuccess;
}

static OSStatus tls_library_writes(SSLConnectionRef connection, const void *bytes, size_t *length) {
    tls_append(&((tls_t *)connection)->out, bytes, *length);
    return errSecSuccess;
}

// Trusts the certificates of a file in the PEM format too, as OpenSSL does.
static void tls_load_anchors(const char *path) {
    FILE *file = fopen(path, "r");
    if (!file) {
        return;
    }
    tls_library.anchors = tls_library.CFArrayCreateMutable(NULL, 0, tls_library.array_callbacks);
    unsigned char *bytes = NULL;
    size_t count = 0;
    size_t capacity = 0;
    unsigned bits = 0;
    int held = 0;
    char in_certificate = 0;
    char line[512];
    while (fgets(line, sizeof(line), file)) {
        if (strncmp(line, "-----BEGIN CERTIFICATE-----", 27) == 0) {
            in_certificate = 1;
            count = 0;
            bits = 0;
            held = 0;
        } else if (strncmp(line, "-----END CERTIFICATE-----", 25) == 0 && in_certificate) {
            in_certificate = 0;
            CFDataRef data = tls_library.CFDataCreate(NULL, bytes, (CFIndex)count);
            SecCertificateRef certificate = tls_library.SecCertificateCreateWithData(NULL, data);
            if (certificate) {
                tls_library.CFArrayAppendValue(tls_library.anchors, certificate);
                tls_library.CFRelease(certificate);
            }
            tls_library.CFRelease(data);
        } else if (in_certificate) {
            for (const char *c = line; *c; c++) {
                static const char digits[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
                const char *digit = strchr(digits, *c);
                if (!digit) {
                    continue;
                }
                bits = bits << 6 | (unsigned)(digit - digits);
                held += 6;
                if (held >= 8) {
                    held -= 8;
                    if (count == capacity) {
                        capacity = capacity ? capacity * 2 : 2048;
                        bytes = realloc(bytes, capacity);
                    }
                    bytes[count++] = (unsigned char)(bits >> held);
                }
            }
        }
    }
    free(bytes);
    fclose(file);
}

static int tls_open_library(void) {
    void *library = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY);
    if (!library) {
        return 0;
    }
#define TLS_FIND(name)                                                                                               \
    if (!(tls_library.name = (__typeof__(&name))dlsym(library, #name))) {                                            \
        return 0;                                                                                                    \
    }
    TLS_FUNCTIONS(TLS_FIND)
#undef TLS_FIND
    tls_library.array_callbacks = dlsym(library, "kCFTypeArrayCallBacks");
    const char *file = getenv("SSL_CERT_FILE");
    if (file) {
        tls_load_anchors(file);
    }
    return 1;
}

static tls_t *tls_open(const char *name, int checks_trust, int has12, int has13, const int32_t *suites, int count) {
    (void)has13;
    tls_t *tls = calloc(1, sizeof(tls_t));
    tls->checks_trust = (char)checks_trust;
    if (!has12) {
        tls_fail(&tls->failure, TLS_OTHER, 0, "The TLS library of macOS does not support TLSv1.3 without TLSv1.2");
        return tls;
    }
    tls->context = tls_library.SSLCreateContext(NULL, kSSLClientSide, kSSLStreamType);
    tls_library.SSLSetIOFuncs(tls->context, tls_library_reads, tls_library_writes);
    tls_library.SSLSetConnection(tls->context, tls);
    tls_library.SSLSetSessionOption(tls->context, kSSLSessionOptionBreakOnServerAuth, true);
    tls_library.SSLSetProtocolVersionMin(tls->context, kTLSProtocol12);
    tls_library.SSLSetProtocolVersionMax(tls->context, kTLSProtocol12);
    if (name) {
        tls_library.SSLSetPeerDomainName(tls->context, name, strlen(name));
    }
    if (suites) {
        SSLCipherSuite *kept = malloc(sizeof(SSLCipherSuite) * (size_t)(count + 1));
        for (int i = 0; i < count; i++) {
            kept[i] = (SSLCipherSuite)suites[i];
        }
        if (tls_library.SSLSetEnabledCiphers(tls->context, kept, (size_t)count) != errSecSuccess) {
            tls_fail(&tls->failure, TLS_OTHER, 0, "None of the cipher suites is available");
        }
        free(kept);
    }
    return tls;
}

// Checks the chain, not the name of the host.
static int tls_is_trusted(tls_t *tls) {
    SecPolicyRef policy = tls_library.SecPolicyCreateSSL(true, NULL);
    tls_library.SecTrustSetPolicies(tls->trust, policy);
    tls_library.CFRelease(policy);
    if (tls_library.anchors) {
        tls_library.SecTrustSetAnchorCertificates(tls->trust, tls_library.anchors);
        tls_library.SecTrustSetAnchorCertificatesOnly(tls->trust, false);
    }
    CFErrorRef error = NULL;
    // It may ask a server about a certificate.
    sb_gc_enter_safe();
    int trusted = tls_library.SecTrustEvaluateWithError(tls->trust, &error);
    sb_gc_leave_safe();
    if (trusted) {
        return 1;
    }
    long code = error ? tls_library.CFErrorGetCode(error) : 0;
    char text[200] = "not trusted";
    if (error) {
        CFStringRef description = tls_library.CFErrorCopyDescription(error);
        if (description) {
            tls_library.CFStringGetCString(description, text, sizeof(text), kCFStringEncodingUTF8);
            tls_library.CFRelease(description);
        }
        tls_library.CFRelease(error);
    }
    int kind = code == errSecCertificateExpired || code == errSecCertificateNotValidYet ? TLS_EXPIRED
        : code == errSecNotTrusted || code == errSecCreateChainFailed ? TLS_UNTRUSTED : TLS_CERTIFICATE;
    tls_fail(&tls->failure, kind, (int)code, text);
    return 0;
}

// The numbers of the alerts behind errSSLPeerUnexpectedMsg and those after it.
static int tls_status(tls_t *tls, OSStatus status) {
    static const unsigned char alerts[] = {10, 20, 21, 22, 30, 40, 42, 43, 44, 45, 46,
                                           47, 48, 49, 50, 51, 60, 70, 71, 80, 90, 100};
    switch (status) {
    case errSecSuccess: return TLS_DONE;
    case errSSLWouldBlock: return TLS_NEEDS_INPUT;
    case errSSLClosedGraceful:
    case errSSLClosedNoNotify:
    case errSSLClosedAbort: return TLS_CLOSED;
    default: break;
    }
    int index = errSSLPeerUnexpectedMsg - status;
    if (index >= 0 && index < (int)sizeof(alerts)) {
        tls_fail(&tls->failure, TLS_ALERT, alerts[index], NULL);
    } else {
        char text[64];
        snprintf(text, sizeof(text), "Secure Transport error %d", (int)status);
        tls_fail(&tls->failure, TLS_OTHER, 0, text);
    }
    return TLS_FAILED;
}

// `names` has the length before each name.
static void tls_offer(tls_t *tls, const unsigned char *names, int length) {
    CFMutableArrayRef list = tls_library.CFArrayCreateMutable(NULL, 0, tls_library.array_callbacks);
    for (int i = 0; i < length; i += names[i] + 1) {
        CFStringRef name = tls_library.CFStringCreateWithBytes(NULL, names + i + 1, names[i], kCFStringEncodingISOLatin1, false);
        tls_library.CFArrayAppendValue(list, name);
        tls_library.CFRelease(name);
    }
    if (tls->context) {
        tls_library.SSLSetALPNProtocols(tls->context, list);
    }
    tls_library.CFRelease(list);
}

static int tls_chosen(tls_t *tls, char *name, int length) {
    CFArrayRef list = NULL;
    int found = 0;
    if (tls_library.SSLCopyALPNProtocols(tls->context, &list) == errSecSuccess && list
        && tls_library.CFArrayGetCount(list) > 0) {
        found = tls_library.CFStringGetCString(tls_library.CFArrayGetValueAtIndex(list, 0), name, length,
                                               kCFStringEncodingISOLatin1);
    }
    if (list) {
        tls_library.CFRelease(list);
    }
    return found;
}

static int tls_handshake(tls_t *tls) {
    while (1) {
        OSStatus status = tls_library.SSLHandshake(tls->context);
        if (status != errSSLServerAuthCompleted) {
            return tls_status(tls, status);
        }
        if (!tls->trust) {
            tls_library.SSLCopyPeerTrust(tls->context, &tls->trust);
        }
        if (tls->checks_trust && !(tls->trust && tls_is_trusted(tls))) {
            tls_fail(&tls->failure, TLS_UNTRUSTED, 0, NULL);
            return TLS_FAILED;
        }
    }
}

static int tls_read(tls_t *tls, unsigned char *bytes, int length) {
    size_t count = 0;
    OSStatus status = tls_library.SSLRead(tls->context, bytes, (size_t)length, &count);
    if (count > 0) {
        return (int)count;
    }
    int result = tls_status(tls, status);
    return result == TLS_DONE ? TLS_NEEDS_INPUT : result;
}

static int tls_write(tls_t *tls, const unsigned char *bytes, int length) {
    size_t count = 0;
    int result = tls_status(tls, tls_library.SSLWrite(tls->context, bytes, (size_t)length, &count));
    return result == TLS_DONE ? result : TLS_FAILED;
}

static int tls_available(tls_t *tls) {
    size_t count = 0;
    tls_library.SSLGetBufferedReadSize(tls->context, &count);
    return (int)count;
}

static void tls_input(tls_t *tls, const unsigned char *bytes, int length) {
    tls_append(&tls->in, bytes, (size_t)length);
}

static int tls_output(tls_t *tls, unsigned char *bytes, int length) {
    return (int)tls_take(&tls->out, bytes, (size_t)length);
}

static int tls_has_output(tls_t *tls) { return tls->out.start < tls->out.end; }

static void tls_close(tls_t *tls) { tls_library.SSLClose(tls->context); }

static void tls_free(tls_t *tls) {
    if (tls->trust) {
        tls_library.CFRelease(tls->trust);
    }
    if (tls->context) {
        tls_library.CFRelease(tls->context);
    }
    free(tls->in.data);
    free(tls->out.data);
}

static int tls_suite(tls_t *tls) {
    SSLCipherSuite suite = 0;
    tls_library.SSLGetNegotiatedCipher(tls->context, &suite);
    return (int)suite;
}

static int tls_version(tls_t *tls) {
    (void)tls;
    return 12;
}

// Secure Transport does not tell it.
static void *tls_session_id(tls_t *tls) {
    (void)tls;
    return tls_byte_array(NULL, 0);
}

static void *tls_certificate(tls_t *tls, int index) {
    CFArrayRef chain = tls->trust ? tls_library.SecTrustCopyCertificateChain(tls->trust) : NULL;
    if (!chain) {
        return NULL;
    }
    void *array = NULL;
    if (index < tls_library.CFArrayGetCount(chain)) {
        SecCertificateRef certificate = (SecCertificateRef)tls_library.CFArrayGetValueAtIndex(chain, index);
        CFDataRef data = tls_library.SecCertificateCopyData(certificate);
        array = tls_byte_array(tls_library.CFDataGetBytePtr(data), (int)tls_library.CFDataGetLength(data));
        tls_library.CFRelease(data);
    }
    tls_library.CFRelease(chain);
    return array;
}

#pragma clang diagnostic pop

#else

// From the headers of OpenSSL, which a system without its files for
// developers does not have. These are the same in 1.1.1 and 3.
#define OPENSSL_VERIFY_PEER 1
#define OPENSSL_CTRL_NAME 55
#define OPENSSL_CTRL_MIN_VERSION 123
#define OPENSSL_CTRL_MAX_VERSION 124
#define OPENSSL_TLS12 0x0303
#define OPENSSL_TLS13 0x0304
#define OPENSSL_ERROR_WANT_READ 2
#define OPENSSL_ERROR_SYSCALL 5
#define OPENSSL_ERROR_ZERO_RETURN 6
#define OPENSSL_REASON_ALERT 1000

#define TLS_FUNCTIONS(X)                                                                                             \
    X(void *, TLS_client_method, (void))                                                                             \
    X(void *, SSL_CTX_new, (void *))                                                                                 \
    X(int, SSL_CTX_set_default_verify_paths, (void *))                                                               \
    X(void *, SSL_new, (void *))                                                                                     \
    X(void, SSL_free, (void *))                                                                                      \
    X(void, SSL_set_verify, (void *, int, void *))                                                                   \
    X(long, SSL_ctrl, (void *, int, long, void *))                                                                   \
    X(int, SSL_set_cipher_list, (void *, const char *))                                                              \
    X(int, SSL_set_ciphersuites, (void *, const char *))                                                             \
    X(void *, SSL_CIPHER_find, (void *, const unsigned char *))                                                      \
    X(const char *, SSL_CIPHER_get_name, (void *))                                                                   \
    X(uint16_t, SSL_CIPHER_get_protocol_id, (void *))                                                                \
    X(void *, SSL_get_current_cipher, (void *))                                                                      \
    X(void, SSL_set_bio, (void *, void *, void *))                                                                   \
    X(void *, BIO_s_mem, (void))                                                                                     \
    X(void *, BIO_new, (void *))                                                                                     \
    X(int, BIO_read, (void *, void *, int))                                                                          \
    X(int, BIO_write, (void *, const void *, int))                                                                   \
    X(size_t, BIO_ctrl_pending, (void *))                                                                            \
    X(int, SSL_connect, (void *))                                                                                    \
    X(int, SSL_read, (void *, void *, int))                                                                          \
    X(int, SSL_write, (void *, const void *, int))                                                                   \
    X(int, SSL_pending, (void *))                                                                                    \
    X(int, SSL_shutdown, (void *))                                                                                   \
    X(int, SSL_version, (void *))                                                                                    \
    X(int, SSL_get_error, (void *, int))                                                                             \
    X(long, SSL_get_verify_result, (void *))                                                                         \
    X(void *, SSL_get_session, (void *))                                                                             \
    X(const unsigned char *, SSL_SESSION_get_id, (void *, unsigned *))                                               \
    X(void *, SSL_get_peer_cert_chain, (void *))                                                                     \
    X(int, OPENSSL_sk_num, (void *))                                                                                 \
    X(void *, OPENSSL_sk_value, (void *, int))                                                                       \
    X(int, i2d_X509, (void *, unsigned char **))                                                                     \
    X(const char *, X509_verify_cert_error_string, (long))                                                           \
    X(unsigned long, ERR_peek_last_error, (void))                                                                    \
    X(void, ERR_clear_error, (void))                                                                                 \
    X(const char *, ERR_reason_error_string, (unsigned long))                                                        \
    X(void, CRYPTO_free, (void *, const char *, int))                                                                \
    X(unsigned long, OpenSSL_version_num, (void))                                                                    \
    X(int, SSL_set_alpn_protos, (void *, const unsigned char *, unsigned))                                           \
    X(void, SSL_get0_alpn_selected, (void *, const unsigned char **, unsigned *))

static struct {
#define TLS_DECLARE(result, name, parameters) result(*name) parameters;
    TLS_FUNCTIONS(TLS_DECLARE)
#undef TLS_DECLARE
    void *context;
} tls_library;

typedef struct {
    tls_failure_t failure;
    void *ssl;
    void *in;
    void *out;
    char checks_trust;
} tls_t;

static int tls_open_library(void) {
    void *library = dlopen("libssl.so.3", RTLD_LAZY | RTLD_LOCAL);
    if (!library) {
        library = dlopen("libssl.so.1.1", RTLD_LAZY | RTLD_LOCAL);
    }
    if (!library) {
        return 0;
    }
#define TLS_FIND(result, name, parameters)                                                                           \
    if (!(tls_library.name = (result(*) parameters)dlsym(library, #name))) {                                         \
        return 0;                                                                                                    \
    }
    TLS_FUNCTIONS(TLS_FIND)
#undef TLS_FIND
    tls_library.context = tls_library.SSL_CTX_new(tls_library.TLS_client_method());
    if (!tls_library.context) {
        return 0;
    }
    // The files that SSL_CERT_FILE and SSL_CERT_DIR name, or those of the system.
    tls_library.SSL_CTX_set_default_verify_paths(tls_library.context);
    tls_library.ERR_clear_error();
    return 1;
}

static tls_t *tls_open(const char *name, int checks_trust, int has12, int has13, const int32_t *suites, int count) {
    tls_t *tls = calloc(1, sizeof(tls_t));
    tls->checks_trust = (char)checks_trust;
    tls->ssl = tls_library.SSL_new(tls_library.context);
    tls->in = tls_library.BIO_new(tls_library.BIO_s_mem());
    tls->out = tls_library.BIO_new(tls_library.BIO_s_mem());
    // They belong to the connection from here on.
    tls_library.SSL_set_bio(tls->ssl, tls->in, tls->out);
    tls_library.SSL_set_verify(tls->ssl, checks_trust ? OPENSSL_VERIFY_PEER : 0, NULL);
    if (name) {
        tls_library.SSL_ctrl(tls->ssl, OPENSSL_CTRL_NAME, 0, (void *)(uintptr_t)name);
    }
    if (suites) {
        // The names of OpenSSL. Those of TLSv1.3 have a list of their own.
        char lists[2][2048] = {"", ""};
        for (int i = 0; i < count; i++) {
            unsigned char number[2] = {(unsigned char)(suites[i] >> 8), (unsigned char)suites[i]};
            void *cipher = tls_library.SSL_CIPHER_find(tls->ssl, number);
            char *list = lists[number[0] == 0x13];
            size_t used = strlen(list);
            if (cipher) {
                snprintf(list + used, sizeof(lists[0]) - used, "%s%s", used ? ":" : "",
                         tls_library.SSL_CIPHER_get_name(cipher));
            }
        }
        tls_library.SSL_set_ciphersuites(tls->ssl, lists[1]);
        has13 = has13 && lists[1][0];
        has12 = has12 && lists[0][0] && tls_library.SSL_set_cipher_list(tls->ssl, lists[0]);
        if (!has12 && !has13) {
            tls_fail(&tls->failure, TLS_OTHER, 0, "None of the cipher suites is available");
        }
    }
    tls_library.SSL_ctrl(tls->ssl, OPENSSL_CTRL_MIN_VERSION, has12 ? OPENSSL_TLS12 : OPENSSL_TLS13, NULL);
    tls_library.SSL_ctrl(tls->ssl, OPENSSL_CTRL_MAX_VERSION, has13 ? OPENSSL_TLS13 : OPENSSL_TLS12, NULL);
    return tls;
}

static int tls_result(tls_t *tls, int result) {
    if (result > 0) {
        return TLS_DONE;
    }
    int error = tls_library.SSL_get_error(tls->ssl, result);
    if (error == OPENSSL_ERROR_WANT_READ) {
        return TLS_NEEDS_INPUT;
    }
    if (error == OPENSSL_ERROR_ZERO_RETURN) {
        return TLS_CLOSED;
    }
    unsigned long code = tls_library.ERR_peek_last_error();
    if (error == OPENSSL_ERROR_SYSCALL && code == 0) {
        return TLS_CLOSED;
    }
    int reason = (int)(tls_library.OpenSSL_version_num() >= 0x30000000 ? code & 0x7FFFFF : code & 0xFFF);
    long verified = tls_library.SSL_get_verify_result(tls->ssl);
    if (tls->checks_trust && verified != 0) {
        // Not valid yet or any more; or no way to a certificate that is trusted.
        int kind = verified == 9 || verified == 10 ? TLS_EXPIRED
            : verified == 2 || (verified >= 18 && verified <= 21) ? TLS_UNTRUSTED : TLS_CERTIFICATE;
        tls_fail(&tls->failure, kind, (int)verified, tls_library.X509_verify_cert_error_string(verified));
    } else if (reason > OPENSSL_REASON_ALERT && reason <= OPENSSL_REASON_ALERT + 255) {
        tls_fail(&tls->failure, TLS_ALERT, reason - OPENSSL_REASON_ALERT, NULL);
    } else {
        tls_fail(&tls->failure, TLS_OTHER, reason, tls_library.ERR_reason_error_string(code));
    }
    return TLS_FAILED;
}

// `names` has the length before each name.
static void tls_offer(tls_t *tls, const unsigned char *names, int length) {
    tls_library.SSL_set_alpn_protos(tls->ssl, names, (unsigned)length);
}

static int tls_chosen(tls_t *tls, char *name, int length) {
    const unsigned char *bytes = NULL;
    unsigned count = 0;
    tls_library.SSL_get0_alpn_selected(tls->ssl, &bytes, &count);
    if (!bytes || count == 0 || (int)count >= length) {
        return 0;
    }
    memcpy(name, bytes, count);
    name[count] = 0;
    return 1;
}

static int tls_handshake(tls_t *tls) {
    tls_library.ERR_clear_error();
    return tls_result(tls, tls_library.SSL_connect(tls->ssl));
}

static int tls_read(tls_t *tls, unsigned char *bytes, int length) {
    tls_library.ERR_clear_error();
    int count = tls_library.SSL_read(tls->ssl, bytes, length);
    return count > 0 ? count : tls_result(tls, count);
}

static int tls_write(tls_t *tls, const unsigned char *bytes, int length) {
    tls_library.ERR_clear_error();
    int result = tls_result(tls, tls_library.SSL_write(tls->ssl, bytes, length));
    if (result == TLS_NEEDS_INPUT) {
        tls_fail(&tls->failure, TLS_OTHER, 0, "The server asked for a new handshake");
    }
    return result == TLS_DONE ? result : TLS_FAILED;
}

static int tls_available(tls_t *tls) { return tls_library.SSL_pending(tls->ssl); }

static void tls_input(tls_t *tls, const unsigned char *bytes, int length) {
    tls_library.BIO_write(tls->in, bytes, length);
}

static int tls_output(tls_t *tls, unsigned char *bytes, int length) {
    int count = tls_library.BIO_read(tls->out, bytes, length);
    return count > 0 ? count : 0;
}

static int tls_has_output(tls_t *tls) { return tls_library.BIO_ctrl_pending(tls->out) > 0; }

static void tls_close(tls_t *tls) {
    tls_library.SSL_shutdown(tls->ssl);
    tls_library.ERR_clear_error();
}

static void tls_free(tls_t *tls) { tls_library.SSL_free(tls->ssl); }

static int tls_suite(tls_t *tls) {
    void *cipher = tls_library.SSL_get_current_cipher(tls->ssl);
    return cipher ? tls_library.SSL_CIPHER_get_protocol_id(cipher) : 0;
}

static int tls_version(tls_t *tls) { return tls_library.SSL_version(tls->ssl) == OPENSSL_TLS13 ? 13 : 12; }

static void *tls_session_id(tls_t *tls) {
    void *session = tls_library.SSL_get_session(tls->ssl);
    unsigned length = 0;
    const unsigned char *id = session ? tls_library.SSL_SESSION_get_id(session, &length) : NULL;
    return tls_byte_array(id, (int)length);
}

static void *tls_certificate(tls_t *tls, int index) {
    void *chain = tls_library.SSL_get_peer_cert_chain(tls->ssl);
    if (!chain || index >= tls_library.OPENSSL_sk_num(chain)) {
        return NULL;
    }
    unsigned char *bytes = NULL;
    int length = tls_library.i2d_X509(tls_library.OPENSSL_sk_value(chain, index), &bytes);
    void *array = tls_byte_array(bytes, length < 0 ? 0 : length);
    tls_library.CRYPTO_free(bytes, __FILE__, __LINE__);
    return array;
}

#endif

static int tls_has_library = 0;

static void tls_find_library(void) { tls_has_library = tls_open_library(); }

int64_t spacebound_tls_open(void *name, int checks_trust, int has12, int has13, void *suites) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, tls_find_library);
    if (!tls_has_library) {
        return 0;
    }
    string_t *text = name;
    char *copy = text ? strndup(text->data, (size_t)text->len) : NULL;
    tls_t *tls = tls_open(copy, checks_trust, has12, has13, suites ? (int32_t *)ARRAY_DATA(suites) : NULL,
                          suites ? ((array_header_t *)suites)->length : 0);
    free(copy);
    return (int64_t)(intptr_t)tls;
}

#define TLS_OF(address) ((tls_t *)(intptr_t)(address))

void spacebound_tls_offer(int64_t address, void *names) {
    int length = ((array_header_t *)names)->length;
    unsigned char *bytes = malloc((size_t)length + 1);
    for (int i = 0; i < length; i++) {
        bytes[i] = (unsigned char)((int8_t *)ARRAY_DATA(names))[i];
    }
    tls_offer(TLS_OF(address), bytes, length);
    free(bytes);
}

void *spacebound_tls_chosen(int64_t address) {
    char name[256];
    return tls_chosen(TLS_OF(address), name, (int)sizeof(name)) ? spacebound_new_string(name, (int)strlen(name)) : NULL;
}

int spacebound_tls_handshake(int64_t address) {
    tls_t *tls = TLS_OF(address);
    if (tls->failure.is_foreign) {
        tls_fail(&tls->failure, TLS_NOT_TLS, 0, NULL);
    }
    return tls->failure.kind ? TLS_FAILED : tls_handshake(tls);
}

int spacebound_tls_read(int64_t address, void *array, int offset, int length) {
    unsigned char bytes[16384];
    int count = tls_read(TLS_OF(address), bytes, length < (int)sizeof(bytes) ? length : (int)sizeof(bytes));
    int8_t *data = (int8_t *)ARRAY_DATA(array) + offset;
    for (int i = 0; i < count; i++) {
        data[i] = (signed char)bytes[i];
    }
    return count;
}

int spacebound_tls_write(int64_t address, void *array, int offset, int length) {
    unsigned char bytes[16384];
    const int8_t *data = (int8_t *)ARRAY_DATA(array) + offset;
    for (int i = 0; i < length; i++) {
        bytes[i] = (unsigned char)data[i];
    }
    return tls_write(TLS_OF(address), bytes, length);
}

int spacebound_tls_available(int64_t address) { return tls_available(TLS_OF(address)); }

void spacebound_tls_input(int64_t address, void *array, int length) {
    unsigned char bytes[4096];
    const int8_t *data = (int8_t *)ARRAY_DATA(array);
    tls_t *tls = TLS_OF(address);
    for (int done = 0; done < length;) {
        int part = length - done < (int)sizeof(bytes) ? length - done : (int)sizeof(bytes);
        for (int i = 0; i < part; i++) {
            bytes[i] = (unsigned char)data[done + i];
        }
        tls_check_input(&tls->failure, bytes, part);
        tls_input(tls, bytes, part);
        done += part;
    }
}

int spacebound_tls_output(int64_t address, void *array) {
    unsigned char bytes[4096];
    int8_t *data = (int8_t *)ARRAY_DATA(array);
    int length = ((array_header_t *)array)->length;
    int done = 0;
    while (done < length) {
        int part = length - done < (int)sizeof(bytes) ? length - done : (int)sizeof(bytes);
        int count = tls_output(TLS_OF(address), bytes, part);
        for (int i = 0; i < count; i++) {
            data[done + i] = (signed char)bytes[i];
        }
        done += count;
        if (count < part) {
            break;
        }
    }
    return done;
}

int spacebound_tls_has_output(int64_t address) { return tls_has_output(TLS_OF(address)); }

void spacebound_tls_close(int64_t address) { tls_close(TLS_OF(address)); }

void spacebound_tls_free(int64_t address) {
    tls_free(TLS_OF(address));
    free(TLS_OF(address));
}

int spacebound_tls_suite(int64_t address) { return tls_suite(TLS_OF(address)); }

int spacebound_tls_version(int64_t address) { return tls_version(TLS_OF(address)); }

void *spacebound_tls_session_id(int64_t address) { return tls_session_id(TLS_OF(address)); }

void *spacebound_tls_certificate(int64_t address, int index) { return tls_certificate(TLS_OF(address), index); }

int spacebound_tls_failure(int64_t address) {
    tls_failure_t *failure = &TLS_OF(address)->failure;
    return failure->kind << 16 | (failure->detail & 0xFFFF);
}

void *spacebound_tls_failure_text(int64_t address) {
    const char *text = TLS_OF(address)->failure.text;
    return spacebound_new_string(text, (int)strlen(text));
}

// java.security.Security, for the names of algorithms in a certificate.
void *spacebound_no_providers(void) { return spacebound_new_objarray(&spacebound_Object_class, 0); }

int spacebound_is_normalized(void *text, void *form) {
    (void)text;
    (void)form;
    return 1;
}

void *spacebound_normalized(void *text, void *form) {
    (void)form;
    return text;
}
