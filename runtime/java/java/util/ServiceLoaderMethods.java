package java.util;

import java.lang.reflect.Method;
import jdk.internal.module.ServicesCatalog.ServiceProvider;

/** What <code>ServiceLoader</code> finds in the modules of the JDK, which the program has no files of. */
final class ServiceLoaderMethods {
    private ServiceLoaderMethods() {}

    /** The providers of a service in the modules of one loader. */
    static Iterator<ServiceProvider> providers(Class<?> service, ClassLoader loader)
            throws ClassNotFoundException {
        List<ServiceProvider> found = new ArrayList<>();
        String name;
        for (int i = 0; (name = provider(service, i)) != null; i++) {
            Class<?> type = Class.forName(name, false, ClassLoader.getSystemClassLoader());
            if (type.getClassLoader() == loader) {
                found.add(new ServiceProvider(type.getModule(), name));
            }
        }
        return found.iterator();
    }

    /** The modules of the JDK are not automatic ones, and the program is in none. */
    static boolean inExplicitModule(ServiceLoader<?> loader, Class<?> type) {
        return type.getModule().isNamed();
    }

    /** None of the providers that {@link #provider} names has a method that makes it. */
    static Method findStaticProviderMethod(ServiceLoader<?> loader, Class<?> type) {
        return null;
    }

    /** Null after the last one. Aborts if the JDK has a provider that the program was built without. */
    private static native String provider(Class<?> service, int index);
}
