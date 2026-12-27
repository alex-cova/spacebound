package java.net;

/** Methods of <code>URL</code> that the runtime replaces. See the README of these sources. */
final class URLMethods {
    static void checkSpecifyHandler(URL url, SecurityManager manager) {
        // There is no security manager in a native image; no permission to check.
    }
}
