package sun.security.ssl;

import java.io.IOException;
import java.security.cert.CertificateException;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLHandshakeException;

/**
 * One connection of the TLS library of the system, by its address. The library
 * does not see the network: bytes from the peer go in with `input`, and bytes
 * for it come out with `output`.
 */
final class SystemTLS {
    /** Results of `handshake`, `read` and `write`. */
    static final int DONE = 0, NEEDS_INPUT = -1, CLOSED = -2, FAILED = -3;

    /** Kinds of `failure`. */
    private static final int EXPIRED = 1, UNTRUSTED = 2, CERTIFICATE = 3, ALERT = 4, NOT_TLS = 5;

    static final String[] SUITES = {
        "TLS_AES_256_GCM_SHA384", "TLS_AES_128_GCM_SHA256", "TLS_CHACHA20_POLY1305_SHA256",
        "TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384", "TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256",
        "TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256", "TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384",
        "TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256", "TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256",
        "TLS_DHE_RSA_WITH_AES_256_GCM_SHA384", "TLS_DHE_RSA_WITH_CHACHA20_POLY1305_SHA256",
        "TLS_DHE_RSA_WITH_AES_128_GCM_SHA256", "TLS_ECDHE_ECDSA_WITH_AES_256_CBC_SHA384",
        "TLS_ECDHE_RSA_WITH_AES_256_CBC_SHA384", "TLS_ECDHE_ECDSA_WITH_AES_128_CBC_SHA256",
        "TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA256", "TLS_DHE_RSA_WITH_AES_256_CBC_SHA256",
        "TLS_DHE_RSA_WITH_AES_128_CBC_SHA256", "TLS_ECDHE_ECDSA_WITH_AES_256_CBC_SHA",
        "TLS_ECDHE_RSA_WITH_AES_256_CBC_SHA", "TLS_ECDHE_ECDSA_WITH_AES_128_CBC_SHA",
        "TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA", "TLS_DHE_RSA_WITH_AES_256_CBC_SHA",
        "TLS_DHE_RSA_WITH_AES_128_CBC_SHA", "TLS_RSA_WITH_AES_256_GCM_SHA384",
        "TLS_RSA_WITH_AES_128_GCM_SHA256", "TLS_RSA_WITH_AES_256_CBC_SHA256",
        "TLS_RSA_WITH_AES_128_CBC_SHA256", "TLS_RSA_WITH_AES_256_CBC_SHA", "TLS_RSA_WITH_AES_128_CBC_SHA",
    };

    /** The numbers of `SUITES` in the protocol. */
    private static final int[] NUMBERS = {
        0x1302, 0x1301, 0x1303, 0xC02C, 0xC02B, 0xCCA9, 0xC030, 0xCCA8, 0xC02F, 0x009F, 0xCCAA, 0x009E, 0xC024,
        0xC028, 0xC023, 0xC027, 0x006B, 0x0067, 0xC00A, 0xC014, 0xC009, 0xC013, 0x0039, 0x0033, 0x009D, 0x009C,
        0x003D, 0x003C, 0x0035, 0x002F,
    };

    /** The names that the JDK has for alerts. */
    private static final String[] ALERTS = {
        "close_notify", "10 unexpected_message", "20 bad_record_mac", "21 decryption_failed", "22 record_overflow",
        "30 decompression_failure", "40 handshake_failure", "41 no_certificate", "42 bad_certificate",
        "43 unsupported_certificate", "44 certificate_revoked", "45 certificate_expired", "46 certificate_unknown",
        "47 illegal_parameter", "48 unknown_ca", "49 access_denied", "50 decode_error", "51 decrypt_error",
        "60 export_restriction", "70 protocol_version", "71 insufficient_security", "80 internal_error",
        "90 user_canceled", "100 no_renegotiation", "109 missing_extension", "110 unsupported_extension",
        "111 certificate_unobtainable", "112 unrecognized_name", "113 bad_certificate_status_response",
        "114 bad_certificate_hash_value", "116 certificate_required", "120 no_application_protocol",
    };

    private SystemTLS() {}

    /**
     * A connection of a client, or 0 without a library. `name` is the name to
     * send, or null. `suites` are the numbers of the allowed ones, or null.
     */
    static native long open(String name, boolean checksTrust, boolean has12, boolean has13, int[] suites);

    /**
     * Offers protocols for the time after the handshake (ALPN), each as its
     * length and its name.
     */
    static native void offer(long tls, byte[] protocols);

    /** The protocol that the peer chose, or null. */
    static native String chosen(long tls);

    static native int handshake(long tls);

    /** The number of bytes it read, or a result. */
    static native int read(long tls, byte[] bytes, int offset, int length);

    /** `length` is positive and at most `MAX_WRITE`. */
    static native int write(long tls, byte[] bytes, int offset, int length);

    static final int MAX_WRITE = 16384;

    /** Bytes that `read` has without more input. */
    static native int available(long tls);

    static native void input(long tls, byte[] bytes, int length);

    /** Takes bytes for the peer and tells how many. */
    static native int output(long tls, byte[] bytes);

    static native boolean hasOutput(long tls);

    /** Makes the message that tells the peer about the end. */
    static native void close(long tls);

    static native void free(long tls);

    /** The number of the suite, and the version: 12 or 13. */
    static native int suite(long tls);

    static native int version(long tls);

    static native byte[] sessionId(long tls);

    /** The certificates that the peer sent, its own first. Null after the last one. */
    static native byte[] certificate(long tls, int index);

    /** Its kind in the upper half, and a detail in the lower one. */
    private static native int failure(long tls);

    private static native String failureText(long tls);

    static String suiteName(int number) {
        for (int i = 0; i < NUMBERS.length; i++) if (NUMBERS[i] == number) return SUITES[i];
        return "TLS_0x" + Integer.toHexString(number);
    }

    /** Null for all of them. */
    static int[] suiteNumbers(String[] names) {
        if (names == null) return null;
        int[] numbers = new int[names.length];
        for (int i = 0; i < names.length; i++) numbers[i] = suiteNumber(names[i]);
        return numbers;
    }

    static int suiteNumber(String name) {
        for (int i = 0; i < SUITES.length; i++) if (SUITES[i].equals(name)) return NUMBERS[i];
        throw new IllegalArgumentException("Unsupported CipherSuite: " + name);
    }

    /** What the JDK would throw. */
    static IOException exception(long tls, boolean isHandshake) {
        int failure = failure(tls);
        switch (failure >> 16) {
            case EXPIRED:
                return untrusted("certificate_expired", "PKIX path validation failed: "
                    + "java.security.cert.CertPathValidatorException: validity check failed");
            case UNTRUSTED:
                return untrusted("certificate_unknown", "PKIX path building failed: "
                    + "sun.security.provider.certpath.SunCertPathBuilderException: "
                    + "unable to find valid certification path to requested target");
            case CERTIFICATE:
                return untrusted("certificate_unknown", "PKIX path validation failed: "
                    + "java.security.cert.CertPathValidatorException: " + failureText(tls));
            case ALERT:
                String alert = alertName(failure & 0xFFFF);
                String message = "(" + alert + ") Received fatal alert: " + alert;
                return isHandshake ? new SSLHandshakeException(message) : new SSLException(message);
            case NOT_TLS:
                return new SSLException("Unsupported or unrecognized SSL message");
            default:
                String text = failureText(tls);
                return isHandshake ? new SSLHandshakeException(text) : new SSLException(text);
        }
    }

    private static SSLHandshakeException untrusted(String alert, String message) {
        SSLHandshakeException exception = new SSLHandshakeException("(" + alert + ") " + message);
        exception.initCause(new CertificateException(message));
        return exception;
    }

    private static String alertName(int number) {
        String prefix = number + " ";
        for (String alert : ALERTS) if (alert.startsWith(prefix)) return alert.substring(prefix.length());
        return "UNKNOWN ALERT(" + number + ")";
    }
}
