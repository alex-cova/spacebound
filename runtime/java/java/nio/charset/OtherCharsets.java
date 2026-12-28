package java.nio.charset;

import java.nio.charset.spi.CharsetProvider;
import java.util.Iterator;
import java.util.ServiceConfigurationError;
import java.util.ServiceLoader;

/**
 * Finds charsets that are not in java.base, for <code>Charset.lookupViaProviders</code>. Only a program
 * that looks for charsets by name has this class.
 */
final class OtherCharsets {
    private OtherCharsets() {}

    /** Those of the JDK. */
    private static final class Installed {
        static final ServiceLoader<CharsetProvider> PROVIDERS =
                ServiceLoader.load(CharsetProvider.class, ClassLoader.getPlatformClassLoader());
    }

    /**
     * True while a thread looks, because a provider can look for a charset too. In a class of its own:
     * the runtime calls <code>find</code> from C, which does not initialize this class.
     */
    private static final class Looking {
        static final ThreadLocal<Boolean> THREAD = new ThreadLocal<>();
    }

    static Charset find(String name) {
        if (Looking.THREAD.get() != null) {
            return null;
        }
        Looking.THREAD.set(true);
        try {
            Charset found = find(name, Installed.PROVIDERS);
            return found != null
                    ? found
                    : find(name, ServiceLoader.load(CharsetProvider.class, ClassLoader.getSystemClassLoader()));
        } finally {
            Looking.THREAD.remove();
        }
    }

    private static Charset find(String name, ServiceLoader<CharsetProvider> providers) {
        synchronized (providers) {
            Iterator<CharsetProvider> each = providers.iterator();
            while (true) {
                try {
                    if (!each.hasNext()) {
                        return null;
                    }
                    Charset found = each.next().charsetForName(name);
                    if (found != null) {
                        return found;
                    }
                } catch (ServiceConfigurationError e) {
                    if (!(e.getCause() instanceof SecurityException)) {
                        throw e;
                    }
                }
            }
        }
    }
}
